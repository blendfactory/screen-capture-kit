import 'dart:io';

import 'package:screen_capture_kit/screen_capture_kit.dart';
import 'package:test/test.dart';

void main() {
  test('microphone is lazy and single subscription on AppKit', () {
    final kit = ScreenCaptureKit();
    if (Platform.isMacOS) {
      expect(kit.captureMicrophone().isBroadcast, isFalse);
    } else {
      expect(kit.captureMicrophone, throwsUnsupportedError);
    }
  });
}
