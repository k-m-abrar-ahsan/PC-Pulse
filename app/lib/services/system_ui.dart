import 'dart:io';

import 'package:flutter/services.dart';

import '../state/app_settings.dart';

List<DeviceOrientation> orientationsFor(OrientationLock lock) => switch (lock) {
      OrientationLock.auto => const [],
      OrientationLock.portrait => const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown],
      OrientationLock.landscape => const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    };

/// The app's normal orientation and system bars (Android only).
void applySystemUi(AppSettings s) {
  if (!Platform.isAndroid) return;
  SystemChrome.setPreferredOrientations(orientationsFor(s.orientation));
  SystemChrome.setEnabledSystemUIMode(s.immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
}

/// Display mode: no status or navigation bar, and its own orientation (Android only).
void applyDisplaySystemUi(DisplaySettings d) {
  if (!Platform.isAndroid) return;
  SystemChrome.setPreferredOrientations(orientationsFor(d.orientation));
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
}
