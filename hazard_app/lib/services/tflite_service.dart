import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

class TFLiteService {
  static const double defaultConfidenceThreshold = 0.80;

  Interpreter? _interpreter;
  List<String> _labels = const [];
  bool _isLoading = false;
  bool get isLoaded => _interpreter != null && _labels.isNotEmpty;

  /// Load a model from asset. By default this will enable NNAPI on Android
  /// which can sometimes fail when multiple interpreters try to use the same
  /// delegate. Use [useNnApi] = false to disable NNAPI for this load.
  Future<void> loadModel({
    String modelAsset = 'assets/best.tflite',
    String labelsAsset = 'assets/labels.txt',
    bool useNnApi = true,
    int threads = 2,
  }) async {
    if (_isLoading) return;
    _isLoading = true;
    try {
      _interpreter = await Interpreter.fromAsset(modelAsset, options: _createInterpreterOptions(useNnApi: useNnApi, threads: threads));
      final String rawLabels = await rootBundle.loadString(labelsAsset);
      _labels = rawLabels.split('\n').where((e) => e.trim().isNotEmpty).toList(growable: false);
    } catch (e) {
      debugPrint('TFLite load error (asset=$modelAsset useNnApi=$useNnApi): $e');
      rethrow;
    } finally {
      _isLoading = false;
    }
  }

  InterpreterOptions _createInterpreterOptions({bool useNnApi = true, int threads = 2}) {
    final options = InterpreterOptions();
    // Configure threads and NNAPI usage
    options.threads = threads;
    options.useNnApiForAndroid = useNnApi;
    return options;
  }

  bool _running = false;
  bool get isRunning => _running;

  // Expects RGB bytes and width/height; returns list of detections
  Future<List<DetectionResult>> runOnImageBytes({
    required Uint8List rgbBytes,
    required int width,
    required int height,
    double confidenceThreshold = defaultConfidenceThreshold,
  }) async {
    if (_interpreter == null) {
      throw StateError('Interpreter not loaded');
    }
    if (_running) return const [];
    _running = true;
    try {
      // Determine model input shape
      final inputTensors = _interpreter!.getInputTensors();
      if (inputTensors.isEmpty) return const [];
      final inputTensor = inputTensors[0];
      final List<int> inShape = inputTensor.shape;

      // common shape is [1, H, W, 3]
      final int targetH = inShape.length >= 4 ? inShape[1] : height;
      final int targetW = inShape.length >= 4 ? inShape[2] : width;

      // Resize rgb bytes if needed (nearest neighbour simple resize)
      Uint8List prepared = rgbBytes;
      if (targetW != width || targetH != height) {
        prepared = _resizeRgbNearest(rgbBytes, width, height, targetW, targetH);
      }

      // Prepare input buffer according to tensor type
      final inputType = inputTensor.type;
      final String inputTypeName = inputType.toString().toLowerCase();
      dynamic inputBuffer;
      // Some tflite_flutter versions expose different TfLiteType identifiers. Check the
      // runtime name for 'float' and fallback to raw bytes otherwise.
      if (inputTypeName.contains('float')) {
        // float32: normalize to 0..1 and provide a 4-D nested List [1,H,W,3]
        final Float32List f = Float32List(prepared.length);
        for (int i = 0; i < prepared.length; i++) {
          f[i] = prepared[i] / 255.0;
        }

        // Build nested list: [batch=1][H][W][3]
        final List<List<List<List<double>>>> nested = List.generate(1, (_) {
          return List.generate(targetH, (y) {
            return List.generate(targetW, (x) {
              final int base = (y * targetW + x) * 3;
              return List<double>.from([f[base], f[base + 1], f[base + 2]]);
            });
          });
        });
        inputBuffer = nested;
      } else {
        // Provide uint8 as nested List [1,H,W,3] to preserve rank information
        final List<List<List<List<int>>>> nested = List.generate(1, (_) {
          return List.generate(targetH, (y) {
            return List.generate(targetW, (x) {
              final int base = (y * targetW + x) * 3;
              return List<int>.from([prepared[base], prepared[base + 1], prepared[base + 2]]);
            });
          });
        });
        inputBuffer = nested;
      }


      // Prepare outputs map using interpreter output tensors
      final outputs = <int, Object>{};
      final outTensors = _interpreter!.getOutputTensors();
      for (int i = 0; i < outTensors.length; i++) {
        final t = outTensors[i];
        final shape = t.shape;
        final String outTypeName = t.type.toString().toLowerCase();
        if (outTypeName.contains('float')) {
          outputs[i] = _createNestedList(shape, 0.0);
        } else {
          outputs[i] = _createNestedList(shape, 0);
        }
      }

      // Run inference
      try {
        _interpreter!.runForMultipleInputs([inputBuffer], outputs);
      } catch (e) {
        debugPrint('Interpreter run error: $e');
        return const [];
      }

      // After running, debug-print flattened outputs for inspection
      for (final entry in outputs.entries) {
        try {
          final flat = _flattenToDoubleList(entry.value);
          // debugPrint('Output[${entry.key}] flattened len=${flat.length} sample=${flat.take(8).toList()}');
        } catch (e) {
          debugPrint('Failed to flatten output[${entry.key}]: $e');
        }
      }

      // Try to parse outputs. Many TFLite detectors use 3-4 outputs:
      // boxes [1,num,4], classes [1,num], scores [1,num], num [1]
      final List<DetectionResult> results = [];
      if (outputs.isEmpty) return results;

      if (outputs.length >= 3) {
        // Cast outputs to float lists where possible
        final dynamic out0 = outputs[0];
        final dynamic out1 = outputs[1];
        final dynamic out2 = outputs[2];

        // Flatten nested output buffers to double lists for parsing
        final List<double> boxes = _flattenToDoubleList(out0);
        final List<double> classes = _flattenToDoubleList(out1);
        final List<double> scores = _flattenToDoubleList(out2);

        final int possibleN = boxes.length ~/ 4;
        final int n = max(0, min(possibleN, scores.length));
        for (int i = 0; i < n; i++) {
          final double ymin = boxes[i * 4 + 0];
          final double xmin = boxes[i * 4 + 1];
          final double ymax = boxes[i * 4 + 2];
          final double xmax = boxes[i * 4 + 3];
          final double score = scores.length > i ? scores[i] : 0.0;
          final int cls = classes.length > i ? classes[i].toInt() : 0;
          if (score >= confidenceThreshold) {
            final label = labelByIndex(cls);
            results.add(DetectionResult(
              box: RectF(xmin, ymin, xmax, ymax),
              label: label,
              confidence: score,
            ));
          }
        }
        return results;
      }

      // Fallback: single-output models. Handle formats like [1, C, N]
      if (outputs.length == 1) {
        final dynamic nested = outputs[0];
        final List<double> flat = _flattenToDoubleList(nested);
        final outTensor = outTensors[0];
        final List<int> oshape = outTensor.shape;
        // If shape is [1, C, N] (common for some YOLO exports), parse per-anchor
        if (oshape.length == 3 && oshape[0] == 1) {
          final int C = oshape[1];
          final int N = oshape[2];
          if (flat.length >= C * N) {
            for (int n = 0; n < N; n++) {
              // bbox channels assumed at 0..3 as [cx,cy,w,h] normalized
              final double cx = flat[0 * N + n];
              final double cy = flat[1 * N + n];
              final double w = flat[2 * N + n];
              final double h = flat[3 * N + n];
              // remaining channels are class scores/probs
              int bestCls = 0;
              double bestScore = -double.maxFinite;
              for (int c = 4; c < C; c++) {
                final double sc = flat[c * N + n];
                if (sc > bestScore) {
                  bestScore = sc;
                  bestCls = c - 4; // class index offset
                }
              }
              if (bestScore >= confidenceThreshold) {
                final double left = cx - w / 2.0;
                final double top = cy - h / 2.0;
                final double right = cx + w / 2.0;
                final double bottom = cy + h / 2.0;
                final String label = labelByIndex(bestCls);
                results.add(DetectionResult(
                  box: RectF(left, top, right, bottom),
                  label: label,
                  confidence: bestScore,
                ));
              }
            }
            return results;
          }
        }

        // Fallback: treat flat as class scores (classification model)
        if (flat.isNotEmpty) {
          double best = -double.maxFinite;
          int bestIdx = 0;
          for (int i = 0; i < flat.length; i++) {
            if (flat[i] > best) {
              best = flat[i];
              bestIdx = i;
            }
          }
          if (best >= confidenceThreshold) {
            results.add(DetectionResult(
              box: const RectF(0, 0, 1, 1),
              label: labelByIndex(bestIdx),
              confidence: best,
            ));
          }
        }
      }

      return const [];
    } catch (e) {
      debugPrint('Inference error: $e');
      return const [];
    } finally {
      _running = false;
    }
  }

  // Simple nearest-neighbour resize for RGB bytes (interleaved 3 channels)
  Uint8List _resizeRgbNearest(Uint8List src, int srcW, int srcH, int dstW, int dstH) {
    final out = Uint8List(dstW * dstH * 3);
    for (int y = 0; y < dstH; y++) {
      final int srcY = (y * srcH / dstH).floor();
      for (int x = 0; x < dstW; x++) {
        final int srcX = (x * srcW / dstW).floor();
        final int dstIdx = (y * dstW + x) * 3;
        final int srcIdx = (srcY * srcW + srcX) * 3;
        out[dstIdx] = src[srcIdx];
        out[dstIdx + 1] = src[srcIdx + 1];
        out[dstIdx + 2] = src[srcIdx + 2];
      }
    }
    return out;
  }

  // Create a nested list matching the tensor shape. shape is a list of dims.
  dynamic _createNestedList(List<int> shape, dynamic fill) {
    if (shape.isEmpty) return fill;
    final int dim = shape[0];
    if (shape.length == 1) {
      return List.filled(dim, fill);
    }
    return List.generate(dim, (_) => _createNestedList(shape.sublist(1), fill));
  }

  // Flatten a nested list (of arbitrary depth) into a List<double>
  List<double> _flattenToDoubleList(dynamic nested) {
    final List<double> out = [];
    void recurse(dynamic v) {
      if (v is List) {
        for (final e in v) recurse(e);
      } else if (v is num) {
        out.add(v.toDouble());
      } else {
        // try to convert
        try {
          out.add((v as num).toDouble());
        } catch (_) {}
      }
    }

    recurse(nested);
    return out;
  }

  String labelByIndex(int index) => index >= 0 && index < _labels.length ? _labels[index] : 'unknown';

  /// Returns the model input spatial size as [height, width]. If the interpreter
  /// is not loaded, returns null.
  List<int>? getModelInputShape() {
    if (_interpreter == null) return null;
    final inputs = _interpreter!.getInputTensors();
    if (inputs.isEmpty) return null;
    final shape = inputs[0].shape;
    if (shape.length >= 4) {
      return [shape[1], shape[2]];
    }
    return null;
  }

  /// Return the model input width/height if available as [width, height].
  List<int>? getInputSize() {
    if (_interpreter == null) return null;
    final inputs = _interpreter!.getInputTensors();
    if (inputs.isEmpty) return null;
    final shape = inputs[0].shape;
    if (shape.length >= 4) {
      return [shape[2], shape[1]]; // width, height
    }
    return null;
  }

  /// Public resize helper exposing the internal nearest-neighbour resize.
  Uint8List resizeRgbTo(int srcW, int srcH, Uint8List srcRgb, int dstW, int dstH) {
    return _resizeRgbNearest(srcRgb, srcW, srcH, dstW, dstH);
  }

  /// Public wrapper to resize an interleaved RGB `Uint8List` from [srcW,srcH]
  /// to the model input size using nearest-neighbour. Returns a new `Uint8List`.
  Uint8List resizeRgbToModel(Uint8List src, int srcW, int srcH) {
    final modelShape = getModelInputShape();
    if (modelShape == null) return src;
    final int dstH = modelShape[0];
    final int dstW = modelShape[1];
    if (dstW == srcW && dstH == srcH) return src;
    return _resizeRgbNearest(src, srcW, srcH, dstW, dstH);
  }
}

class DetectionResult {
  final RectF box;
  final String label;
  final double confidence;
  const DetectionResult({required this.box, required this.label, required this.confidence});
}

class RectF {
  final double left;
  final double top;
  final double right;
  final double bottom;
  const RectF(this.left, this.top, this.right, this.bottom);
}
