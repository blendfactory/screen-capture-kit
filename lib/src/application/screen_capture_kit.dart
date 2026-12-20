/// @docImport 'package:screen_capture_kit/src/domain/value_objects/capture/capture_stream_delegate_event.dart';
library;

import 'dart:isolate';

import 'package:screen_capture_kit/src/domain/entities/display.dart';
import 'package:screen_capture_kit/src/domain/entities/shareable_content.dart';
import 'package:screen_capture_kit/src/domain/entities/window.dart';
import 'package:screen_capture_kit/src/domain/errors/screen_capture_kit_exception.dart';
import 'package:screen_capture_kit/src/domain/value_objects/capture/capture_resolution.dart';
import 'package:screen_capture_kit/src/domain/value_objects/capture/captured_audio.dart';
import 'package:screen_capture_kit/src/domain/value_objects/capture/captured_frame.dart';
import 'package:screen_capture_kit/src/domain/value_objects/capture/captured_image.dart';
import 'package:screen_capture_kit/src/domain/value_objects/capture/content_sharing_picker_mode.dart';
import 'package:screen_capture_kit/src/domain/value_objects/capture/frame_rate.dart';
import 'package:screen_capture_kit/src/domain/value_objects/capture/queue_depth.dart';
import 'package:screen_capture_kit/src/domain/value_objects/geometry/frame_size.dart'
    show FrameSize;
import 'package:screen_capture_kit/src/domain/value_objects/geometry/pixel_rect.dart';
import 'package:screen_capture_kit/src/domain/value_objects/identifiers/filter_id.dart';
import 'package:screen_capture_kit/src/infrastructure/screen_capture_kit_stub.dart'
    if (dart.library.io) 'package:screen_capture_kit/src/infrastructure/screen_capture_kit_macos.dart';
import 'package:screen_capture_kit/src/presentation/capture_stream.dart';

/// Client for macOS ScreenCaptureKit API.
///
/// Use this class for dependency injection; tests can substitute a fake with
/// `implements ScreenCaptureKit` or a mocking package.
///
/// Example:
/// ```dart
/// final kit = ScreenCaptureKit();
/// final content = await kit.getShareableContent();
/// ```
class ScreenCaptureKit {
  /// Streams microphone PCM in a macOS 15+ AppKit host with microphone access.
  ///
  /// Listening creates a hidden window. No screen or system audio output is
  /// registered. Cancel the subscription to stop and release the window.
  /// Pausing drops incoming buffers while the microphone remains active.
  Stream<CapturedAudio> captureMicrophone() => captureMicrophoneImpl();

  /// Retrieves the shareable content (displays, apps, windows) available for
  /// capture.
  ///
  /// Requires Screen Recording permission. On non-macOS platforms, throws
  /// [UnsupportedError].
  ///
  /// Ref: https://developer.apple.com/documentation/screencapturekit/scshareablecontent
  Future<ShareableContent> getShareableContent({
    bool excludeDesktopWindows = false,
    bool onScreenWindowsOnly = true,
  }) {
    return Isolate.run(
      () => getShareableContentImpl(
        excludeDesktopWindows: excludeDesktopWindows,
        onScreenWindowsOnly: onScreenWindowsOnly,
      ),
    );
  }

  /// Creates a native content filter for capturing the given window.
  ///
  /// Returns a [FilterId] that must be released with [releaseFilter]
  /// when no longer needed. The handle will be used when implementing capture
  /// streams.
  ///
  /// Requires Screen Recording permission.
  ///
  /// Ref: https://developer.apple.com/documentation/screencapturekit/sccontentfilter/3944912-init
  Future<FilterId> createWindowFilter(Window window) {
    return Isolate.run(() => createWindowFilterImpl(window));
  }

  /// Creates a native content filter for capturing the entire display.
  ///
  /// [excludingWindows] optionally excludes specific windows from capture.
  /// Maps to `SCContentFilter(display:excludingWindows:)` when non-empty.
  ///
  /// Returns a [FilterId] that must be released with [releaseFilter]
  /// when no longer needed.
  ///
  /// Requires Screen Recording permission.
  ///
  /// Ref: https://developer.apple.com/documentation/screencapturekit/sccontentfilter/3944911-init
  Future<FilterId> createDisplayFilter(
    Display display, {
    List<Window>? excludingWindows,
  }) {
    return Isolate.run(
      () => createDisplayFilterImpl(
        display,
        excludingWindows: excludingWindows,
      ),
    );
  }

  /// Releases a content filter created by [createWindowFilter] or
  /// [createDisplayFilter].
  void releaseFilter(FilterId handle) {
    releaseFilterImpl(handle);
  }

  /// Presents the system content-sharing picker (macOS 14+).
  ///
  /// Returns a [FilterId] for the selected content when the user
  /// confirms, or `null` when the user cancels. The handle must be released
  /// with [releaseFilter] when no longer needed.
  ///
  /// [allowedModes] optionally restricts selection to specific modes (e.g.
  /// only [ContentSharingPickerMode.singleDisplay]).
  ///
  /// Requires Screen Recording permission. On macOS &lt; 14, throws
  /// [ScreenCaptureKitException].
  ///
  /// Ref: https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker
  ///
  /// **Threading:** Native blocks the calling thread (sleep-polling) until
  /// the picker is dismissed (see `picker_start` in `native/picker.m`).
  Future<FilterId?> presentContentSharingPicker({
    List<ContentSharingPickerMode>? allowedModes,
  }) {
    return presentContentSharingPickerImpl(allowedModes: allowedModes);
  }

  /// Captures a single screenshot using the given content filter.
  ///
  /// Returns PNG-encoded image data. Requires macOS 14.0 or newer.
  /// On older macOS, throws [ScreenCaptureKitException].
  ///
  /// [frameSize] optionally sets output dimensions; use [FrameSize.zero] to
  /// let the native layer choose.
  ///
  /// [captureResolution] sets
  /// [`SCStreamConfiguration.captureResolution`](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/captureresolution)
  /// on the configuration passed to the screenshot API (macOS 14+). Ignored on
  /// older systems where screenshot capture is unavailable.
  ///
  /// Ref: https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager/captureimage(contentfilter:configuration:completionhandler:)
  Future<CapturedImage> captureScreenshot(
    FilterId filterHandle, {
    FrameSize frameSize = const FrameSize.zero(),
    CaptureResolution captureResolution = CaptureResolution.automatic,
  }) {
    return Isolate.run(
      () => captureScreenshotImpl(
        filterHandle,
        frameSize: frameSize,
        captureResolution: captureResolution,
      ),
    );
  }

  /// Starts a capture stream yielding [CapturedFrame]s (BGRA pixel data).
  ///
  /// Completes when the native stream has started. Permission dialogs can
  /// hold that wait for up to 30 seconds; the wait runs in [Isolate.run]
  /// so the calling isolate is not blocked.
  ///
  /// [frameRate] sets the target fps (1–120).
  /// [sourceRect] optionally crops to a region (x, y, width, height) in screen
  /// points. Use with display filter for region capture.
  /// [scalesToFit] controls `SCStreamConfiguration.scalesToFit`. When `null`,
  /// native defaults remain unchanged.
  /// [destinationRect] specifies `SCStreamConfiguration.destinationRect` in
  /// *pixel* coordinates. When `null`, native defaults remain unchanged.
  /// [preservesAspectRatio] controls
  /// `SCStreamConfiguration.preservesAspectRatio` (macOS 14+). When `null`,
  /// native defaults remain unchanged.
  /// [showsCursor] includes the system cursor in capture when true (default).
  /// [queueDepth] sets the frame queue depth (1–8).
  /// [capturesAudio] when true, system audio is captured (use with
  /// [startCaptureStreamWithUpdater] to get [CaptureStream.audioStream]).
  /// [excludesCurrentProcessAudio] excludes this app's audio from capture.
  /// [captureMicrophone] includes microphone in the audio capture.
  /// [pixelFormat] optional `CVPixelFormatType` as `int`; null = default.
  /// See [Pixel format identifiers](https://developer.apple.com/documentation/corevideo/pixel-format-identifiers)
  /// and [CVPixelFormatType](https://developer.apple.com/documentation/corevideo/cvpixelformattype).
  /// [colorSpaceName] optional color space name (e.g. kCGColorSpaceSRGB);
  /// null = default.
  /// [captureResolution] sets
  /// [`SCStreamConfiguration.captureResolution`](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration/captureresolution)
  /// for the live stream (macOS 14+), same as [captureScreenshot].
  /// Cancel the stream subscription to stop capture.
  ///
  /// Ref: https://developer.apple.com/documentation/screencapturekit/scstream
  Future<Stream<CapturedFrame>> startCaptureStream(
    FilterId filterHandle, {
    FrameSize frameSize = const FrameSize.zero(),
    FrameRate frameRate = const FrameRate.fps60(),
    PixelRect? sourceRect,
    bool? scalesToFit,
    PixelRect? destinationRect,
    bool? preservesAspectRatio,
    bool showsCursor = true,
    QueueDepth queueDepth = const QueueDepth.depth5(),
    bool capturesAudio = false,
    bool excludesCurrentProcessAudio = false,
    bool captureMicrophone = false,
    int? pixelFormat,
    String? colorSpaceName,
    CaptureResolution captureResolution = CaptureResolution.automatic,
  }) {
    return startCaptureStreamImpl(
      filterHandle,
      frameSize: frameSize,
      frameRate: frameRate,
      sourceRect: sourceRect,
      scalesToFit: scalesToFit,
      destinationRect: destinationRect,
      preservesAspectRatio: preservesAspectRatio,
      showsCursor: showsCursor,
      queueDepth: queueDepth,
      capturesAudio: capturesAudio,
      excludesCurrentProcessAudio: excludesCurrentProcessAudio,
      captureMicrophone: captureMicrophone,
      pixelFormat: pixelFormat,
      colorSpaceName: colorSpaceName,
      captureResolution: captureResolution,
    );
  }

  /// Starts a capture stream and returns a [CaptureStream] that supports
  /// [CaptureStream.updateConfiguration] for changing config at runtime.
  ///
  /// Completes when the native stream has started. Permission dialogs can
  /// hold that wait for up to 30 seconds; the wait runs in [Isolate.run]
  /// so the calling isolate is not blocked.
  ///
  /// Use [CaptureStream.stream] for frames. When [capturesAudio] is true,
  /// [CaptureStream.audioStream] yields [CapturedAudio] buffers. Cancel the
  /// video subscription to stop capture.
  ///
  /// [scalesToFit], [destinationRect], and [preservesAspectRatio] control
  /// the corresponding `SCStreamConfiguration` layout properties (see
  /// [startCaptureStream]).
  ///
  /// [pixelFormat], [colorSpaceName], and [captureResolution] match
  /// [startCaptureStream].
  ///
  /// [emitDelegateEvents] when true, delivers [CaptureStream.delegateEvents]
  /// for [CaptureStreamDelegateEvent] values (Apple `SCStreamDelegate`;
  /// e.g. stream stopped with error, Presenter Overlay on macOS 14+). See
  /// https://developer.apple.com/documentation/screencapturekit/scstreamdelegate
  ///
  /// Ref: https://developer.apple.com/documentation/screencapturekit/scstream/3944914-updateconfiguration
  Future<CaptureStream> startCaptureStreamWithUpdater(
    FilterId filterHandle, {
    FrameSize frameSize = const FrameSize.zero(),
    FrameRate frameRate = const FrameRate.fps60(),
    PixelRect? sourceRect,
    bool? scalesToFit,
    PixelRect? destinationRect,
    bool? preservesAspectRatio,
    bool showsCursor = true,
    QueueDepth queueDepth = const QueueDepth.depth5(),
    bool capturesAudio = false,
    bool excludesCurrentProcessAudio = false,
    bool captureMicrophone = false,
    int? pixelFormat,
    String? colorSpaceName,
    CaptureResolution captureResolution = CaptureResolution.automatic,
    bool emitDelegateEvents = false,
  }) {
    return startCaptureStreamWithUpdaterImpl(
      filterHandle,
      frameSize: frameSize,
      frameRate: frameRate,
      sourceRect: sourceRect,
      scalesToFit: scalesToFit,
      destinationRect: destinationRect,
      preservesAspectRatio: preservesAspectRatio,
      showsCursor: showsCursor,
      queueDepth: queueDepth,
      capturesAudio: capturesAudio,
      excludesCurrentProcessAudio: excludesCurrentProcessAudio,
      captureMicrophone: captureMicrophone,
      pixelFormat: pixelFormat,
      colorSpaceName: colorSpaceName,
      captureResolution: captureResolution,
      emitDelegateEvents: emitDelegateEvents,
    );
  }
}
