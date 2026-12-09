/// v11.71 feature switches. Every v11.71 change can be undone by flipping
/// one constant here and rebuilding (no data migration needed).
library;

/// Ultra HD (UHD) tier: the normal HD enhance, then fal SeedVR2 2x
/// (factor ALWAYS 2, noise 0.1, PNG) on the enhance result. Label "Ultra
/// HD" / "UHD", never "4K". Credits = the existing Ultra HD tier
/// ([QualityTier.ultraHd]) — needs Ankush's yes before turning on.
/// Server builds: also env UHD_TIER=1 on the server (FAL_KEY in .env).
/// Key test builds: dart-define FAL_KEY. False → single HD tier (v11.70).
const bool kUhdTier = false;

/// Test phase: video is OFF for users — no video styles (quick row,
/// Styles sheet Video tab), no AI Video in Custom, no image-to-video, no
/// video credits / options fetched. Images, styles and every other image
/// feature stay. Server: env VIDEO_ENABLED (default off). True → v11.70.
const bool kVideoEnabled = false;

/// No Auto Tone / Adjust / Reset pills and no tone-preset chip rows after a
/// Normal capture (the camera chips are already off: kNoToneChips). The
/// photo is shown exactly as captured; Edit (Crop · Adjust · Retouch · Skin
/// Tone) is the place for free changes. False → the v11.70 tone bar.
const bool kNoToneBar = true;

/// Retouch eye / under-eye fix: the protected eye area is grown to cover
/// lids and lashes (smooth skin / face light no longer blur the eyes), and
/// Under-eye only lifts skin-coloured pixels below the lash line inside a
/// feathered patch, capped near the cheek brightness (no white circles, no
/// blur on lashes). False → the v11.70 retouch maths.
const bool kRetouchEyeFix = true;

/// Editor Adjust: a "None" preset FIRST in the preset row; it zeros every
/// slider. False → the v11.70 row (Clear, Bright, Punchy, Soft, saved).
const bool kAdjustNone = true;

/// Editor Retouch: "Auto Retouch" is an on/off toggle, OFF by default (a
/// photo opens with no retouch); on = the moderate Auto amounts, off = all
/// face sliders back to zero (tapped blemish spots kept). False → the
/// v11.70 one-shot button.
const bool kAutoRetouchToggle = true;

/// Zoom mode + Bright spot chips sit in the TOP BAR (next to Flash, where
/// there is empty space) instead of over the viewfinder. False → v11.70.
const bool kZoomChipsInTopBar = true;

/// Custom prompt (AI Photo): no HD / Full HD chips — every custom change is
/// the one HD tier (Flare low, the existing HD credit), like Pro AI
/// enhance since v11.70. False → the v11.70 HD / Full HD chips.
const bool kNoCustomTierChips = true;

/// Result recovery after a network drop (server path): each enhance sends a
/// request_id. If the phone loses the connection (or times out) after the
/// photo was sent, the app asks the server for the kept result; Retry
/// re-uses the same id so a finished photo is delivered (charged once,
/// only when it arrives) instead of running the AI again. Cancel tells the
/// server to drop it (no charge). False → v11.70 behaviour.
const bool kResultRecovery = true;

/// HD (Flare) Pro Photo uses the approved boosted-colour prompt
/// (kFlareBoostPrompt). Sunburst (Natural look, Zoom mode), Night,
/// Portrait, Macro, filters and colour looks are unchanged. False → the
/// v11.68 restore prompt everywhere. Server: env FLARE_COLOR_BOOST.
const bool kFlareColorBoost = true;

/// Normal-mode HDR through the CameraX HDR Extension (vendored plugin fork,
/// HdrExtension.java). Only Normal + Photo (not Pro/AI, Night, Portrait,
/// Macro, Pose, video); only where the phone's vendor HDR extension exists
/// AND the live analysis stream still works in HDR; any bind failure falls
/// back to the plain camera. False → never requested (the v11.70 path).
const bool kNormalHdrExtension = true;

/// Normal Night multiframe: tile alignment (native TileAlign.kt). Each
/// 32 px tile is matched around the frame's global shift; unmatched tiles
/// and moving / ghost pixels take the reference frame, blurry or mostly
/// unmatched frames are dropped (no double edges). Tested offline on
/// synthetic bursts only. False → the v11.70 one-shift-per-frame merge.
const bool kNightTileAlign = true;

/// Pro Night (AI): no multiframe merge — the burst is still taken, but only
/// the sharpest single frame is kept (darker / noisier is fine, the AI
/// cleans it). False → the v11.70 merge for Pro Night too.
const bool kProNightSharpestFrame = true;

/// Pro photo enhance (PreviewScreen): after the 3 s AiGate countdown, the
/// mid-process Cancel button on the wave overlay is hidden. The start-window
/// Cancel (and the "Ask before enhancing" Cross) is unchanged. Styles /
/// Looks keep their Cancel. False → the v11.70 button during processing.
const bool kHideMidProcessCancel = true;

/// After a Style result, the small style cards under the photo (LookScreen
/// "Try another" strip) show styles related to the one just used, from the
/// admin style fields that actually exist: same [AiStyle.category] first
/// (admin "Category", e.g. Travel / Outfit). There is no sub-category and
/// no tags in the app or admin data, so those steps are skipped. If too
/// few (see kRelatedStyleFillBelow), fill with the same [AiStyle.uiCategory]
/// (admin "App category" chip). If nothing related exists, the general
/// catalog list is shown (the style just used is still excluded). False →
/// the v11.70 full list, including the style just used.
const bool kRelatedStyleCards = true;

/// Full Styles sheet ("See all"): stacked category sections (heading with
/// emoji + "See all >" + a horizontal row of tall style cards), Trending
/// first. The chip row stays for jumping; a section's "See all" opens the
/// old category grid. Photo only (video keeps the grid). False → the
/// v11.70 chip + grid sheet exactly.
const bool kStyleCategoryRows = true;

/// Pro / credits bottom sheet redesign: compact header with the credit
/// balance, balance chips (Free today / Plan / Top-up & bonus), two plan
/// cards (Pro ₹99 = 30, Pro Plus ₹199 = 60), the ₹49 = 12 top-up card and a
/// "What credits cost" table; smaller TEST MODE banner. False → the
/// v11.70 sheet layout (list + dot line), with the final credit values.
const bool kProSheetV2 = true;

/// TEST BUILD: "Basic HD (test)" in Pro photo — a free on-device pipeline
/// (Auto Tone → bilateral denoise → boost → realesr-general-x4v3 2x via
/// TFLite GPU/NNAPI/CPU, JPEG q95). No credits, no server, no AI call. A
/// timing sheet shows per-step ms so the real phone speed can be measured.
/// The Pro sheet has an on/off + "Skip x4v3" + backend option.
/// False → no Basic HD option anywhere (v11.70 Pro capture).
const bool kBasicHdOnDevice = true;
