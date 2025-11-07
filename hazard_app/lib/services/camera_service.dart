import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

class CameraService {
  CameraController? _controller;
  Size? _previewSize;
  Size? get previewSize => _previewSize;

  Future<void> initialize() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        // No camera available — leave controller null
        return;
      }

      _controller = CameraController(cameras.first, ResolutionPreset.medium);
      await _controller!.initialize();

      // previewSize may be null until after initialize; check it
      final pv = _controller!.value.previewSize;
      if (pv != null) {
        _previewSize = Size(pv.width, pv.height);
      } else {
        _previewSize = Size(0, 0); // fallback or handle as needed
      }
    } catch (e) {
      // optionally log or rethrow
      // print('Camera init failed: $e');
    }
  }

  bool get isInitialized => _controller?.value.isInitialized == true;
  CameraController? get controller => _controller;

  Future<void> startImageStream(Function(CameraImage) onImage) async {
    if (_controller == null || !_controller!.value.isInitialized) {
      throw StateError('Camera not initialized');
    }
    await _controller!.startImageStream(onImage);
  }

  Future<void> stopImageStream() async {
    if (_controller?.value.isStreamingImages == true) {
      await _controller!.stopImageStream();
    }
  }

  // Utility to convert YUV420 to RGB bytes for TFLite input (simplified placeholder)
  Uint8List yuv420toRgb(CameraImage image) {
    final int width = image.width;
    final int height = image.height;

    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    final yRowStride = yPlane.bytesPerRow;
    final uvRowStride = uPlane.bytesPerRow;
    final uvPixelStride = uPlane.bytesPerPixel ?? 1;

    final yBuffer = yPlane.bytes;
    final uBuffer = uPlane.bytes;
    final vBuffer = vPlane.bytes;

    final rgb = Uint8List(width * height * 3);
    int outIndex = 0;

    for (int y = 0; y < height; y++) {
      final int yOffset = y * yRowStride;
      final int uvRowOffset = (y >> 1) * uvRowStride;
      for (int x = 0; x < width; x++) {
        final int yIndex = yOffset + x;
        final int uvIndex = uvRowOffset + (x >> 1) * uvPixelStride;

        final int yVal = yBuffer[yIndex] & 0xff;
        final int uVal = uBuffer[uvIndex] & 0xff;
        final int vVal = vBuffer[uvIndex] & 0xff;

        // YUV -> RGB conversion (BT.601)
        int r = (yVal + 1.402 * (vVal - 128)).round();
        int g = (yVal - 0.344136 * (uVal - 128) - 0.714136 * (vVal - 128)).round();
        int b = (yVal + 1.772 * (uVal - 128)).round();

        // clamp
        if (r < 0)
          r = 0;
        else if (r > 255) r = 255;
        if (g < 0)
          g = 0;
        else if (g > 255) g = 255;
        if (b < 0)
          b = 0;
        else if (b > 255) b = 255;

        rgb[outIndex++] = r;
        rgb[outIndex++] = g;
        rgb[outIndex++] = b;
      }
    }

    return rgb;
  }

  Future<void> dispose() async {
    await _controller?.dispose();
    _controller = null;
  }
}
