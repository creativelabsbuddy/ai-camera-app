import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../config/ai_config.dart';
import 'ai_call.dart';

/// v11.71 Ultra HD (UHD): fal SeedVR2 on the enhance result. Factor is
/// ALWAYS 2 (never above), noise 0.1, PNG. Key TEST builds call fal
/// directly with the dart-define FAL_KEY (never logged); server builds do
/// it on the server (env UHD_TIER).
const String kFalSeedvrUrl = 'https://fal.run/fal-ai/seedvr/upscale/image';
const int kUhdFactor = 2;
const double kUhdNoise = 0.1;
const Duration kUhdTimeout = Duration(seconds: 120);

Map<String, Object?> buildSeedvrBody(String imageDataUrl) => {
  'image_url': imageDataUrl,
  'upscale_mode': 'factor',
  'upscale_factor': kUhdFactor,
  'noise_scale': kUhdNoise,
  'output_format': 'png',
};

typedef SeedvrResult = ({Uint8List image, double cost});

class FalSeedvrClient {
  FalSeedvrClient({http.Client? client, String? apiKey})
    : _client = client ?? http.Client(),
      _key = apiKey ?? AiConfig.falApiKey;

  final http.Client _client;
  final String _key;

  bool get isConfigured => _key.isNotEmpty;

  /// Upscales [bytes] 2x. Throws on any failure (caller delivers HD).
  Future<SeedvrResult> upscale(Uint8List bytes, {AiCancelToken? cancel}) async {
    if (!isConfigured) {
      throw const AiFailure(AiFailureKind.other, 'fal is not set up');
    }
    final isPng = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
    final url =
        'data:image/${isPng ? 'png' : 'jpeg'};base64,${base64Encode(bytes)}';
    final r = await _client
        .post(
          Uri.parse(kFalSeedvrUrl),
          headers: {
            'Authorization': 'Key $_key',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(buildSeedvrBody(url)),
        )
        .timeout(kUhdTimeout);
    cancel?.throwIfCancelled();
    if (r.statusCode != 200) {
      throw AiFailure(AiFailureKind.other, 'SeedVR2 HTTP ${r.statusCode}');
    }
    final js = jsonDecode(r.body);
    final img = js is Map ? js['image'] : null;
    final out = img is Map ? img['url'] as String? : null;
    if (out == null || out.isEmpty) {
      throw const AiFailure(AiFailureKind.noImage, 'SeedVR2 returned no image');
    }
    Uint8List data;
    if (out.startsWith('data:')) {
      data = base64Decode(out.substring(out.indexOf(',') + 1));
    } else {
      final g = await _client.get(Uri.parse(out)).timeout(kUhdTimeout);
      if (g.statusCode != 200) {
        throw AiFailure(AiFailureKind.other, 'SeedVR2 download ${g.statusCode}');
      }
      data = g.bodyBytes;
    }
    cancel?.throwIfCancelled();
    final units =
        double.tryParse(r.headers['x-fal-billable-units'] ?? '') ?? 0.0;
    return (image: data, cost: units * 0.001);
  }
}
