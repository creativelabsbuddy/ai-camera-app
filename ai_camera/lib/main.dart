import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_camera_screen.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // v11.71 Basic HD (on-device x4v3 model + TFLite runtime) notices.
  LicenseRegistry.addLicense(() async* {
    yield const LicenseEntryWithLineBreaks(
      ['Real-ESRGAN (realesr-general-x4v3)'],
      'BSD 3-Clause License\n\nCopyright (c) 2021, Xintao Wang\nAll rights reserved.\n\n'
      'Redistribution and use in source and binary forms, with or without '
      'modification, are permitted provided that the following conditions are met:\n\n'
      '1. Redistributions of source code must retain the above copyright notice, this '
      'list of conditions and the following disclaimer.\n\n'
      '2. Redistributions in binary form must reproduce the above copyright notice, '
      'this list of conditions and the following disclaimer in the documentation '
      'and/or other materials provided with the distribution.\n\n'
      '3. Neither the name of the copyright holder nor the names of its contributors '
      'may be used to endorse or promote products derived from this software without '
      'specific prior written permission.\n\n'
      'THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND '
      'ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED '
      'WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE '
      'DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE '
      'FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL '
      'DAMAGES ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF '
      'THE POSSIBILITY OF SUCH DAMAGE.',
    );
    yield const LicenseEntryWithLineBreaks(
      ['TensorFlow Lite'],
      'Copyright The TensorFlow Authors. Licensed under the Apache License, '
      'Version 2.0 (http://www.apache.org/licenses/LICENSE-2.0).',
    );
  });
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: AppColors.bg,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const AiCameraApp());
}

class AiCameraApp extends StatelessWidget {
  const AiCameraApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AI Camera',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: const HomeCameraScreen(),
    );
  }
}
