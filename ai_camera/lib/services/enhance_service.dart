import 'dart:async';
import 'dart:io';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/ai_config.dart';
import '../config/features_v1169.dart';
import '../config/features_v1170.dart';
import '../config/features_v1171.dart';
import '../models/photo_look.dart';
import '../models/quality_tier.dart';
import '../models/style_preset.dart';
import 'account_service.dart';
import 'ai_call.dart';
import 'entitlements.dart';
import 'fal_seedvr.dart';
import 'image_guard.dart';
import 'clear_ref.dart' show kClearRefLine;
import 'gate_detect.dart' show GateDetect;
import 'macro.dart' show macroCreditsFor, macroInputPlan;
import 'local_filters.dart';
import 'color_match.dart';
import 'mode_prompts.dart';
import 'openrouter_client.dart';
import 'premium_filters.dart';
import 'prompt_builder.dart';
import 'runware_client.dart';
import 'step_timings.dart';
import 'tier_upscale.dart';
import 'server_api_client.dart';
import 'network_check.dart';
import 'zoom_ladder.dart'
    show kLadderImageLong, kLadderMainLong, kLadderMaxRefs;
import 'zoom_source.dart' show kZoomFramingLong, kZoomSourceMainLong;

enum EnhanceBackend { openRouter, server, local }

/// One AI enhance request (auto-enhance after capture, or an AI filter).
class EnhanceJob {
  const EnhanceJob({
    required this.image,
    this.context,
    this.tier = QualityTier.hd,
    this.zoom = 1.0,
    this.opticalLimit = 1.0,
    this.aiFilter,
    this.night = false,
    this.mode = 'photo',
    this.colorFilter,
    this.subject,
    this.part,
    this.macroLevel,
    this.subjectSure = false,
    this.contextBoxed = false,
    this.steps = const [],
    this.zoomLadder = false,
    this.zoomClean = false,
    this.zoomSource,
    this.zoomSourceOnly = false,
    this.gate,
    this.clearRef = false,
    this.photoLook,
  });

  /// v11.69 Pro Photo look (Natural = Sunburst, Studio = Flare). Null =
  /// Flare (older callers, Portrait / Night / Macro).
  final PhotoLook? photoLook;

  /// v11.69 image model for this job (Zoom mode → Sunburst; Pro Photo →
  /// the chosen look; everything else Flare).
  String get model =>
      enhanceModelFor(aiMode: aiMode, zoomJob: isZoomJob, look: sentLook);

  /// The look actually applied: Pro Photo outside Zoom mode, no AI filter
  /// (AI filters / styles keep Flare, unchanged).
  PhotoLook? get sentLook =>
      kProLookToggle && aiMode == 'photo' && !isZoomJob && aiFilter == null
      ? photoLook
      : null;

  /// v11.67 [zoomSource] is the clear reference crop → kClearRefLine.
  final bool clearRef;

  /// v11.67 the 5x / 10x zoom-gate detection of a macro shot (an empty one
  /// = the new flow without a detection, e.g. Macro below 5x). Non-null →
  /// Macro / Close / Microscope use the simple prompts ([simpleMacro]).
  final GateDetect? gate;

  /// v11.67 simple final prompt (Macro, Close, Microscope; never Extreme /
  /// Ultra). Sends the photo (never text-only).
  bool get simpleMacro =>
      aiMode == 'macro' &&
      gate != null &&
      kSimpleMacroLevels.contains(macroLevel);

  /// v11.34 high zoom (2x+ photo): the zoom clean-up prompt, final photo
  /// only (flagships, or a ladder with no matching checkpoint).
  final bool zoomClean;
  bool get isZoomClean =>
      zoomClean && aiMode == 'photo' && !isLadder && !isZoomSource;
  bool get isZoomJob => isLadder || isZoomClean || isZoomSource;

  /// v11.59 sharp-source zoom: [zoomSource] (aligned sharp lower-zoom crop)
  /// is the PRIMARY image; [image] (final zoom) is sent after it, framing
  /// only. Output is checked against the source.
  final File? zoomSource;
  bool get isZoomSource => zoomSource != null && aiMode == 'photo';

  /// v11.62: send ONLY the matched source crop (the final is a digital crop
  /// with no more real detail; its framing came from tracking + alignment).
  /// Same single-image zoom prompt / server zoom-clean path as before.
  final bool zoomSourceOnly;
  bool get isZoomSourceOnly => isZoomSource && zoomSourceOnly;

  /// v11.30 100x zoom ladder: [steps] are boxed lower-zoom references (sent
  /// first), [image] is the final photo (sent last). All at 768 px.
  final bool zoomLadder;

  bool get isLadder => zoomLadder && aiMode != 'macro' && steps.isNotEmpty;

  /// v11.12 Macro: boxed 2x / 3x / 4x step photos (sent before the crop).
  final List<File> steps;

  /// v11.9: [subject] is a clear label (user pick / known label) → the
  /// prompt treats it as true; else the AI identifies the subject itself.
  final bool subjectSure;

  /// v11.9: [context] is the sharp low-zoom snapshot with the zoomed region
  /// boxed in red.
  final bool contextBoxed;

  /// Exact on-screen crop (full resolution) — the image to enhance.
  final File image;

  /// Small full-frame copy, scene context only (digital-zoom shots).
  final File? context;
  final QualityTier tier;
  final double zoom;
  final double opticalLimit;
  final StylePreset? aiFilter;

  /// Pro AI night: appends kNightPrompt right after the locked prompt
  /// (same credits as a normal enhance).
  final bool night;

  /// v11 Pro AI mode add-on: photo | portrait | night | macro. The server
  /// appends its hidden (admin-editable) prompt; only the id is sent.
  final String mode;

  /// v11 premium colour filter rendered by the AI (credits = tier only).
  final PremiumFilter? colorFilter;

  /// Macro: on-device image label of the subject (e.g. "flower").
  final String? subject;

  /// v11.15 Macro: cloud-detected zoomed spot (hint line).
  final String? part;

  /// v11.1 Macro depth level id (macro | close | microscope), decided by the
  /// zoom at shutter time.
  final String? macroLevel;

  /// Effective mode id ([night] = v10 flag).
  String get aiMode => night ? 'night' : mode;

  bool get isNight => aiMode == 'night';

  /// Macro at the Microscope level (8x–10x): its prompt is sent alone.
  /// v11.11 Extreme: simple prompt, spot only, no colour match.
  bool get isExtreme =>
      aiMode == 'macro' && (macroLevel == 'extreme' || macroLevel == 'ultra');

  /// v11.30 Extreme / Ultra: text prompt from the detected spot, no photo.
  /// v11.40: no spot detected → the zoomed view (+ context photos) instead.
  /// v11.47: Microscope too, but only with a detected spot ([part]).
  /// v11.66: never with the zoom-gate photos ([microSteps]) — they go to
  /// the AI with the level prompt.
  bool get deepTextOnly =>
      aiMode == 'macro' &&
      !microSteps &&
      !simpleMacro &&
      macroTextOnly(macroLevel, subject, part);

  /// v11.66 Microscope / Extreme / Ultra with zoom-gate photos (1.5x, 5x)
  /// sent before the final frame.
  bool get microSteps => isMicroscope && steps.isNotEmpty;

  bool get isMicroscope =>
      aiMode == 'macro' &&
      (macroLevel == 'microscope' ||
          macroLevel == 'extreme' ||
          macroLevel == 'ultra');

  /// v11.9: no colour filter at Microscope / Extreme.
  String? get colorFilterId =>
      colorFilter == null || colorFilter!.isOriginal || isMicroscope
      ? null
      : colorFilter!.id;

  /// v11.71: the same shot charged as the HD tier (UHD SeedVR2 failed).
  EnhanceSpec get hdSpec => EnhanceSpec(
    tier: QualityTier.hd,
    zoom: zoom,
    opticalLimit: opticalLimit,
    aiFilter: aiFilter != null,
  );

  EnhanceSpec get spec => EnhanceSpec(
    tier: tier,
    zoom: zoom,
    opticalLimit: opticalLimit,
    aiFilter: aiFilter != null,
    // v11.26: Macro / Close 2, Microscope / Extreme / Ultra 5 credits.
    creditsOverride: aiMode == 'macro'
        ? macroCreditsFor(macroLevel, quality: tier.id)
        : null,
  );

  /// v11.26 AI inputs for this Macro level (crop + label; Microscope adds
  /// at most 2 step photos at 768 px; crop capped at 1536 px).
  ({int maxSteps, int? cropLong, int stepLong}) get macroInputs =>
      macroInputPlan(macroLevel);

  /// Step photos actually sent with this job.
  List<File> get sentSteps => aiMode == 'macro'
      ? (deepTextOnly
            ? const <File>[]
            : steps.take(macroInputs.maxSteps).toList())
      : isZoomSourceOnly
      ? const <File>[] // v11.62: the source crop alone
      : isZoomSource
      ? [image] // v11.59: the final zoom, framing only (after the source)
      : isLadder
      ? steps.take(kLadderMaxRefs).toList()
      : const [];

  /// Long side of the main image upload (null = default).
  int? get mainLong => aiMode == 'macro'
      ? macroInputs.cropLong
      : isZoomSource
      ? kZoomSourceMainLong
      : isLadder
      ? kLadderMainLong
      : null;

  int get stepLong => isZoomSource
      ? kZoomFramingLong
      : isLadder
      ? kLadderImageLong
      : macroInputs.stepLong;

  /// v11.59 the primary image sent to the AI.
  File get primaryImage => isZoomSource ? zoomSource! : image;

  String? get stylePrompt {
    final f = aiFilter?.prompt.trim() ?? '';
    return f.isEmpty ? null : f;
  }

  /// Embedded-key TEST builds only (server builds send ids; release builds
  /// drop this branch at compile time, so the hidden prompts aren't shipped).
  String prompt({required bool hasContext}) {
    // v11.5 Macro: the level prompt explains both images (crop + boxed
    // full frame). Microscope sends ONLY its own prompt.
    if (AiConfig.kHasEmbeddedKey && aiMode == 'macro') {
      // v11.12: the level prompt alone (step photos first, crop last).
      // v11.67: Macro / Close / Microscope simple prompt from the gates.
      final mp = simpleMacro
          ? simpleMacroPrompt(
              macroLevel,
              object: gate!.object,
              part: gate!.part,
              visible: gate!.visible,
            )!
          : macroPrompt(
              subject,
              level: macroLevel ?? 'macro',
              zoom: zoom,
              part: part,
            );
      final cf = colorFilterId;
      final cp = cf == null ? null : kColorFilterPrompts[cf];
      // v11.66: zoom-gate photos → the steps line in front.
      if (microSteps && hasContext && sentSteps.isNotEmpty) {
        return '$kMicroStepsLine $mp';
      }
      // v11.40: wider context photos line (not Microscope: its own prompt).
      final ctx =
          hasContext && sentSteps.isNotEmpty && macroLevel != 'microscope'
          ? ' $kMacroContextLine'
          : '';
      return cp == null ? '$mp$ctx' : '$mp$ctx $cp';
    }
    if (AiConfig.kHasEmbeddedKey && isZoomSource && hasContext) {
      // v11.59: sharp source first, final framing second.
      final cf = colorFilterId;
      final cp = cf == null ? null : kColorFilterPrompts[cf];
      final st = stylePrompt;
      return [
        kZoomSourcePrompt,
        if (clearRef) kClearRefLine, // v11.67
        if (st != null) 'Style: $st',
        if (cp != null) 'Color look: $cp $kColorFilterTail',
      ].join(' ');
    }
    if (AiConfig.kHasEmbeddedKey &&
        (isZoomClean ||
            (isZoomSource && !hasContext) ||
            (isLadder && !hasContext))) {
      // v11.34: the zoom clean-up prompt alone (+ chosen look).
      final cf = colorFilterId;
      final cp = cf == null ? null : kColorFilterPrompts[cf];
      final st = stylePrompt;
      return [
        kZoomCleanPrompt,
        if (st != null) 'Style: $st',
        if (cp != null) 'Color look: $cp $kColorFilterTail',
      ].join(' ');
    }
    if (AiConfig.kHasEmbeddedKey && isLadder && hasContext) {
      // v11.30: the ladder prompt (+ chosen look), nothing else.
      final cf = colorFilterId;
      final cp = cf == null ? null : kColorFilterPrompts[cf];
      final st = stylePrompt;
      return [
        kZoomLadderPrompt,
        if (st != null) 'Style: $st',
        if (cp != null) 'Color look: $cp $kColorFilterTail',
      ].join(' ');
    }
    String? modePrompt;
    String? colorPrompt;
    if (AiConfig.kHasEmbeddedKey) {
      // v11.58: Portrait = the universal prompt's Portrait variant; Night =
      // the universal prompt alone (no night sentence).
      modePrompt = switch (aiMode) {
        'macro' => macroPrompt(
          subject,
          level: macroLevel ?? 'macro',
          part: part,
        ),
        _ => null,
      };
      final cf = colorFilterId;
      colorPrompt = cf == null ? null : kColorFilterPrompts[cf];
    }
    return buildEnhancePrompt(
      hasContextImage: hasContext,
      zoom: zoom,
      opticalLimit: opticalLimit,
      tier: renderTierFor(tier), // v11.71 UHD renders as HD
      stylePrompt: stylePrompt,
      night: isNight,
      modePrompt: modePrompt,
      colorPrompt: colorPrompt,
      contextBoxed: contextBoxed,
      portrait: aiMode == 'portrait',
      colorBoost: colorBoost,
    );
  }

  /// v11.71: boosted colours ONLY for a plain Flare Pro Photo enhance (not
  /// Sunburst, Night, Portrait, Macro, zoom, AI filters or colour looks).
  /// Mirrors main.flare_boost_on on the server.
  bool get colorBoost =>
      kFlareColorBoost &&
      model == AiConfig.model &&
      aiMode == 'photo' &&
      !isZoomJob &&
      aiFilter == null &&
      colorFilterId == null;
}

/// v11.42: the framing check runs only when reference photos were actually
/// sent with the request (cheap-phone 100x ladder). Pure.
bool framingCheckApplies({required bool ladder, required bool contextUsed}) =>
    ladder && contextUsed;

class EnhanceResult {
  const EnhanceResult({
    this.file,
    this.backend,
    this.denied,
    this.fellBackFromAi = false,
    this.aiUnavailable = false,
    this.aiError,
    this.creditsCharged = 0,
    this.trialsUsed = const [],
    this.contextUsed = false,
    this.cancelled = false,
    this.guard,
    this.structure,
    this.rejectedFile,
    this.localCharge,
    this.timings,
    this.recovered = false,
  });

  /// v11.71: delivered after a network drop (the server kept it).
  final bool recovered;

  /// v11.66 test builds: per-step durations for the debug timing line.
  final StepTimings? timings;

  /// v11.58: what a local (test-key) run charged — lets the user get the
  /// credits back for a bad Microscope result. Null for server runs.
  final EnhanceDecision? localCharge;

  /// v11.42 test builds: the AI result a check rejected (still refunded),
  /// viewable from the preview ("Rejected: framing 0.26 — tap to view").
  final File? rejectedFile;

  /// v11 Pro Night guard: [AiFailureKind.tooDark] (AI not called) or
  /// [AiFailureKind.structureChanged] (AI result rejected). Nothing charged;
  /// the photo stays as captured.
  final AiFailureKind? guard;

  /// Structure similarity of the accepted / rejected night result.
  final double? structure;

  /// User cancelled: keep the photo as taken, nothing charged.
  final bool cancelled;

  /// New image to show (null when denied → keep the photo as captured).
  final File? file;
  final EnhanceBackend? backend;

  /// Entitlement refusal (no AI call made, nothing charged).
  final DenyReason? denied;

  /// AI call failed → local filter used, nothing charged.
  final bool fellBackFromAi;

  /// No server URL and no embedded test key → local filter, nothing charged.
  final bool aiUnavailable;
  final String? aiError;
  final int creditsCharged;
  final List<StarterTrial> trialsUsed;
  final bool contextUsed;

  bool get usedAi =>
      backend == EnhanceBackend.openRouter || backend == EnhanceBackend.server;
}

/// Orchestrates gating → AI call → charge-on-success → local fallback.
///
/// Routing: Settings server URL → enhance-server (key + ledger on server);
/// else embedded TEST key → OpenRouter direct + [LocalLedger];
/// else → local filter only (no credits used).
class EnhanceService {
  EnhanceService({
    OpenRouterClient? openRouter,
    ServerApiClient? server,
    AccountService? account,
    Future<Directory> Function()? tempDir,
    NetworkCheck? net,
    RunwareClient? runware,
    FalSeedvrClient? seedvr,
  }) : _openRouter = openRouter ?? OpenRouterClient(),
       _runware = runware,
       _seedvr = seedvr,
       _server = server ?? ServerApiClient(),
       _accountOverride = account,
       _netOverride = net,
       _tempDir = tempDir ?? getTemporaryDirectory;

  final NetworkCheck? _netOverride;
  NetworkCheck get _net => _netOverride ?? NetworkCheck.instance;

  final OpenRouterClient _openRouter;
  final RunwareClient? _runware;
  final FalSeedvrClient? _seedvr;
  final ServerApiClient _server;
  final AccountService? _accountOverride;
  final Future<Directory> Function() _tempDir;

  AccountService get _account => _accountOverride ?? AccountService.instance;

  /// [cancel] aborts the AI request; a cancelled enhance is never charged
  /// and does not fall back to a local filter.
  Future<EnhanceResult> enhance(EnhanceJob job, {AiCancelToken? cancel}) async {
    final spec = job.spec;
    final decision = await _account.precheck(spec);
    if (!decision.allowed) {
      return EnhanceResult(denied: decision.reason);
    }

    final url = await _account.serverUrl();
    // v11.59: no working internet → no AI call, nothing charged, one clear
    // message (bounded multi-endpoint probe; Wi-Fi alone is not proof).
    if (url.isNotEmpty || _openRouter.isConfigured) {
      _net.serverHost = url.isEmpty ? null : Uri.tryParse(url)?.host;
      if (!await _net.online()) return _offline();
    }
    if (url.isNotEmpty) {
      // Server path: the server runs both night guards itself.
      // v11.71: a request id lets the server keep the result if the phone
      // drops off; Retry of the same photo re-uses it (no second AI run).
      final jobKey = _recoveryKey(job);
      final requestId = kResultRecovery
          ? (_keptIds.remove(jobKey) ?? newRequestId())
          : null;
      var live = true;
      String? dev;
      if (requestId != null) {
        cancel?.onCancel(() {
          final d = dev;
          if (live && d != null) {
            unawaited(
              _server.cancelEnhance(
                baseUrl: url,
                deviceId: d,
                requestId: requestId,
              ),
            );
          }
        });
      }
      try {
        final serverSw = Stopwatch()..start();
        dev = await _account.deviceId();
        final r = await runAiCall(
          (tok) async => _server.enhance(
            requestId: requestId,
            baseUrl: url,
            deviceId: dev!,
            image: job.primaryImage,
            // v11.26: Macro sends no wide context photo.
            context: job.aiMode == 'macro' || job.isZoomJob
                ? null
                : job.context,
            tier: job.tier,
            zoom: job.zoom,
            opticalLimit: job.opticalLimit,
            filterId: job.aiFilter?.id,
            night: job.isNight,
            mode: job.aiMode,
            colorFilter: job.colorFilterId,
            subject: job.subject,
            part: job.aiMode == 'macro' ? job.part : null,
            macroLevel: job.aiMode == 'macro' ? job.macroLevel : null,
            subjectSure: job.subjectSure,
            contextBoxed:
                job.aiMode != 'macro' &&
                job.contextBoxed &&
                job.context != null,
            steps: job.sentSteps,
            zoomLadder: job.isLadder,
            // v11.62: source alone → the existing single-image zoom path
            // (zoom_source needs the framing photo on the server).
            zoomClean: job.isZoomClean || job.isZoomSourceOnly,
            zoomSource: job.isZoomSource && !job.isZoomSourceOnly,
            microSteps: job.microSteps && job.sentSteps.isNotEmpty,
            gate: job.simpleMacro ? job.gate : null, // v11.67
            clearRef: job.clearRef && job.isZoomSource, // v11.67
            photoLook: job.sentLook?.id, // v11.69
            mainLong: job.mainLong,
            stepLong: job.stepLong,
            cancel: tok,
          ),
          parent: cancel,
        );
        live = false;
        final serverMs = serverSw.elapsedMilliseconds;
        return _serverResult(r, serverMs);
      } on ServerApiException catch (e) {
        live = false;
        if (e.denyReason != null) {
          await _account.refresh();
          return EnhanceResult(denied: e.denyReason);
        }
        if (e.failureKind == AiFailureKind.tooDark ||
            e.failureKind == AiFailureKind.structureChanged ||
            e.failureKind == AiFailureKind.framingChanged ||
            e.failureKind == AiFailureKind.noSharpSource) {
          return EnhanceResult(guard: e.failureKind, aiError: e.message);
        }
        return _fallback(job, e, cancel);
      } catch (e) {
        live = false;
        // v11.71: connection lost / timed out after the photo was sent →
        // ask the server for the kept result (charged only on delivery).
        final d = dev;
        if (requestId != null &&
            d != null &&
            !(cancel?.isCancelled ?? false) &&
            e is! AiCancelledException &&
            (e is TimeoutException || isOfflineError(e))) {
          try {
            final kept = await _server.fetchKept(
              baseUrl: url,
              deviceId: d,
              requestId: requestId,
              wait: recoveryWait,
              cancel: cancel,
            );
            if (kept != null) return _serverResult(kept, null);
          } on ServerApiException catch (re) {
            if (re.denyReason != null) {
              await _account.refresh();
              return EnhanceResult(denied: re.denyReason);
            }
          } catch (_) {}
          if (!(cancel?.isCancelled ?? false)) _keptIds[jobKey] = requestId;
        }
        return _fallback(job, e, cancel);
      }
    }

    if (_openRouter.isConfigured) {
      // Test-key path: same Pro Night guards as the server, on device.
      Uint8List? src;
      if (job.isNight) {
        try {
          src = await job.image.readAsBytes();
          final sig = await nightSignalOf(src);
          debugPrint('Pro Night signal: $sig');
          if (sig.tooDark) {
            return const EnhanceResult(
              guard: AiFailureKind.tooDark,
              aiError: kTooDarkMessage,
            );
          }
        } catch (e) {
          debugPrint('Night signal failed: $e');
        }
      }
      final macro = job.aiMode == 'macro';
      // v11.39: Macro / Close / Microscope crop with softened colour noise.
      // v11.59: sharp-source zoom → the aligned source is the main image.
      var sendImage = job.primaryImage;
      if (macro && !job.isExtreme && !job.deepTextOnly) {
        try {
          final soft = await softenChroma(await job.image.readAsBytes());
          sendImage = await _writeBytes(soft, 'macro_in');
        } catch (e) {
          debugPrint('Chroma clean-up skipped: $e');
        }
      }
      try {
        final r = await runAiCall(
          (tok) => _openRouter.enhanceImages(
            image: sendImage,
            // Macro: boxed step photos first, then the crop (the boxed
            // shutter frame only when no step photo exists).
            context: macro || job.isZoomJob ? null : job.context,
            // v11.19 Extreme: the zoomed crop only.
            // v11.26: Macro / Close / Extreme / Ultra crop only; Microscope
            // ≤2 step photos at 768 px. Crop capped at 1536 px (not deep).
            leading: job.sentSteps,
            mainLong: job.mainLong,
            leadingLong: job.stepLong,
            // v11.30: Extreme / Ultra send no photo — spot text prompt only.
            textOnly: macro && job.deepTextOnly,
            // v11.31 zoom ladder: final photo first, reference crops after.
            // v11.59 sharp source: the source first, the final (framing) after.
            leadingAfterMain: job.isLadder || job.isZoomSource,
            tier: renderTierFor(job.tier), // v11.71 UHD renders as HD
            promptFor: (hasContext) => job.prompt(hasContext: hasContext),
            model: job.model, // v11.69
            cancel: tok,
          ),
          parent: cancel,
        );
        cancel?.throwIfCancelled();
        double? structure;
        if (job.isNight && src != null) {
          final (ok, sim) = await structureCheck(src, r.bytes);
          structure = sim;
          debugPrint('Pro Night structure: ${sim.toStringAsFixed(3)}');
          if (!ok) {
            return EnhanceResult(
              guard: AiFailureKind.structureChanged,
              aiError: kStructureChangedMessage,
              structure: sim,
              rejectedFile: await _keepRejected(r.bytes),
            );
          }
        }
        if (framingCheckApplies(
          ladder: job.isLadder,
          contextUsed: r.contextUsed,
        )) {
          // v11.31 free framing check: a result framed like a reference
          // (not the final photo) is dropped, nothing charged.
          // v11.42: ONLY when reference photos were sent (cheap-phone 100x
          // ladder) — a single-photo zoom (e.g. the moon at 83x) is never
          // refused by it.
          try {
            final (ok, sim) = await framingCheck(
              await job.image.readAsBytes(),
              r.bytes,
            );
            structure = sim;
            debugPrint('Zoom framing: ${sim.toStringAsFixed(3)}');
            if (!ok) {
              return EnhanceResult(
                guard: AiFailureKind.framingChanged,
                aiError: kFramingChangedMessage,
                structure: sim,
                rejectedFile: await _keepRejected(r.bytes),
              );
            }
          } catch (e) {
            debugPrint('Framing check skipped: $e');
          }
        }
        if (job.isZoomJob && !job.isLadder) {
          // v11.59: every zoom result is checked against its SOURCE area
          // (the aligned sharp source, else the final itself): a result
          // that changed the structure / colours is rejected, no charge.
          final (ok, sim) = await zoomOutputCheck(
            await sendImage.readAsBytes(),
            r.bytes,
            checkColour: job.aiFilter == null && job.colorFilterId == null,
          );
          structure = sim;
          debugPrint('Zoom output check: ${sim.toStringAsFixed(3)} ok=$ok');
          if (!ok) {
            return EnhanceResult(
              guard: AiFailureKind.structureChanged,
              aiError: kStructureChangedMessage,
              structure: sim,
              rejectedFile: await _keepRejected(r.bytes),
            );
          }
        }
        var bytes = r.bytes;
        if (macro &&
            job.colorFilterId == null &&
            !job.isExtreme &&
            !job.deepTextOnly) {
          // v11.5: colours follow the real source crop (server does the same).
          try {
            bytes = await matchColors(bytes, await sendImage.readAsBytes());
          } catch (e) {
            debugPrint('Macro colour match skipped: $e');
          }
        }
        // v11.65: Full HD / Ultra HD → Real-ESRGAN 2x + resize to the tier
        // (fallback: resize only, never fails the shot). HD as-is.
        // v11.70 single tier: delivered exactly as Flare returned it.
        final up = kSingleEnhanceTier
            ? (
                bytes: bytes,
                outcome: UpscaleOutcome.none,
                cost: 0.0,
                upscaleMs: null,
                resizeMs: null,
              )
            : await upscaleForTier(
                bytes,
                job.tier,
                runware: _runware,
                cancel: cancel,
              );
        bytes = up.bytes;
        debugPrint('Tier ${job.tier.id}: upscale ${up.outcome.name}');
        // v11.71 Ultra HD: fal SeedVR2 2x on the enhance result. A SeedVR2
        // failure delivers the HD result and charges only the HD credit.
        var chargeSpec = spec;
        int? uhdMs;
        if (job.aiMode != 'macro' && isUhdJob(job.tier)) {
          final usw = Stopwatch()..start();
          try {
            final sv = await (_seedvr ?? FalSeedvrClient()).upscale(
              bytes,
              cancel: cancel,
            );
            bytes = sv.image;
            debugPrint('UHD SeedVR2 2x ok, cost \$${sv.cost}');
          } on AiCancelledException {
            rethrow;
          } catch (e) {
            cancel?.throwIfCancelled();
            debugPrint('UHD SeedVR2 failed, HD delivered: $e');
            chargeSpec = job.hdSpec;
          }
          uhdMs = usw.elapsedMilliseconds;
        }
        final file = await _writeBytes(bytes, 'flare');
        // Charge only now that the AI result is in hand.
        final charged = await _account.commitLocal(chargeSpec);
        if (r.fellBackToSingleImage) {
          debugPrint('Enhance: context image unsupported, used crop only');
        }
        return EnhanceResult(
          timings: StepTimings(
            netMs: _net.lastProbeMs,
            uploadMs: r.uploadMs,
            flareMs: r.flareMs,
            upscaleMs: uhdMs ?? up.upscaleMs,
            resizeMs: up.resizeMs,
          ),
          file: file,
          backend: EnhanceBackend.openRouter,
          creditsCharged: charged.allowed ? charged.credits : decision.credits,
          trialsUsed: charged.allowed ? charged.trials : decision.trials,
          localCharge: charged.allowed ? charged : null,
          contextUsed: r.contextUsed,
          structure: structure,
        );
      } catch (e) {
        return _fallback(job, e, cancel);
      }
    }

    // No AI configured (release APK without server URL).
    final local = await applyLocalFilter(
      job.image,
      LocalFilter.auto,
      outDir: (await _tempDir()).path,
    );
    return EnhanceResult(
      file: local,
      backend: EnhanceBackend.local,
      aiUnavailable: true,
    );
  }

  Future<EnhanceResult> _fallback(
    EnhanceJob job,
    Object error, [
    AiCancelToken? cancel,
  ]) async {
    if (error is OfflineException) return _offline();
    if ((cancel?.isCancelled ?? false) || error is AiCancelledException) {
      return const EnhanceResult(cancelled: true);
    }
    // v11.59: DNS / socket / TLS = no internet → the clear message and
    // Retry (no local filter pretending the AI ran).
    if (isOfflineError(error)) {
      _net.markOffline();
      return _offline();
    }
    debugPrint('AI enhance failed (nothing charged): $error');
    File? local;
    try {
      local = await applyLocalFilter(
        job.image,
        LocalFilter.auto,
        outDir: (await _tempDir()).path,
      );
    } catch (_) {}
    return EnhanceResult(
      file: local,
      backend: EnhanceBackend.local,
      fellBackFromAi: true,
      aiError: '$error',
    );
  }

  /// v11.71: how long a dropped request polls for its kept result.
  @visibleForTesting
  Duration recoveryWait = const Duration(seconds: 30);

  /// v11.71: request ids of photos whose result may still be kept by the
  /// server (connection lost) → Retry re-uses the id.
  final Map<String, String> _keptIds = {};

  static String _recoveryKey(EnhanceJob job) => [
    job.primaryImage.path,
    job.tier.id,
    job.aiMode,
    job.isNight,
    job.aiFilter?.id,
    job.colorFilterId,
    job.sentLook?.id,
    job.zoom.toStringAsFixed(3),
  ].join('|');

  Future<EnhanceResult> _serverResult(ServerEnhanceResult r, int? ms) async {
    final file = await _writeBytes(r.bytes, 'server');
    await _account.onServerResult(r.account);
    return EnhanceResult(
      timings: ms == null
          ? null
          : StepTimings(netMs: _net.lastProbeMs, serverMs: ms),
      file: file,
      backend: EnhanceBackend.server,
      creditsCharged: r.creditsCharged,
      trialsUsed: r.trialsUsed,
      contextUsed: r.contextUsed,
      structure: r.structure,
      recovered: r.recovered,
    );
  }

  EnhanceResult _offline() => const EnhanceResult(
    guard: AiFailureKind.network,
    aiError: kCheckInternet,
  );

  /// v11.42: keep a rejected AI result on test builds only (never shown as
  /// the result; nothing charged).
  Future<File?> _keepRejected(Uint8List bytes) async {
    if (!AiConfig.hasEmbeddedApiKey) return null;
    try {
      return await _writeBytes(bytes, 'rejected');
    } catch (_) {
      return null;
    }
  }

  Future<File> _writeBytes(Uint8List bytes, String suffix) async {
    final dir = await _tempDir();
    final isPng = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
    final out = File(
      p.join(
        dir.path,
        'ai_camera_${suffix}_${DateTime.now().millisecondsSinceEpoch}'
        '.${isPng ? 'png' : 'jpg'}',
      ),
    );
    await out.writeAsBytes(bytes, flush: true);
    return out;
  }
}

/// v11.71: a random id for one enhance request (server result recovery).
String newRequestId() {
  const chars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  final r = Random.secure();
  return List.generate(24, (_) => chars[r.nextInt(chars.length)]).join();
}
