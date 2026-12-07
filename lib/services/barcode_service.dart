import 'dart:io';
import 'dart:ui';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';

class BarcodeService {
  BarcodeScanner? _scanner;
  Uint8List? _nv21Buffer;

  BarcodeScanner get _barcodeScanner {
    return _scanner ??= BarcodeScanner(
      formats: const [
        BarcodeFormat.ean13,
        BarcodeFormat.ean8,
        BarcodeFormat.upca,
        BarcodeFormat.upce,
        BarcodeFormat.code128,
        BarcodeFormat.code39,
        BarcodeFormat.code93,
        BarcodeFormat.itf,
        BarcodeFormat.qrCode,
      ],
    );
  }

  /// Ultra-fast (~25ms) zero-JPEG barcode scan directly from a live [CameraImage].
  /// Extracts raw 8-bit luma (Y) directly into a reusable NV21 buffer on Android
  /// (or BGRA8888 on iOS), avoiding expensive Dart image encode/decode/resize passes.
  Future<String?> scanCameraImage(
    CameraImage cameraImage, {
    required int sensorOrientation,
  }) async {
    try {
      final rotation =
          InputImageRotationValue.fromRawValue(sensorOrientation) ??
              InputImageRotation.rotation90deg;
      final int width = cameraImage.width;
      final int height = cameraImage.height;

      if (Platform.isAndroid &&
          cameraImage.format.group == ImageFormatGroup.yuv420 &&
          cameraImage.planes.isNotEmpty) {
        final Plane yPlane = cameraImage.planes[0];
        final Uint8List yBytes = yPlane.bytes;
        final int yRowStride = yPlane.bytesPerRow;
        final int yPixelStride = yPlane.bytesPerPixel ?? 1;

        final int ySize = width * height;
        final int uvSize = ((width + 1) ~/ 2) * ((height + 1) ~/ 2) * 2;
        final int totalSize = ySize + uvSize;

        Uint8List nv21 = _nv21Buffer != null && _nv21Buffer!.length == totalSize
            ? _nv21Buffer!
            : (_nv21Buffer = Uint8List(totalSize)..fillRange(ySize, totalSize, 128));

        if (yPixelStride == 1 && yRowStride == width && yBytes.length >= ySize) {
          nv21.setRange(0, ySize, yBytes, 0);
        } else if (yPixelStride == 1) {
          int dstOffset = 0;
          int srcOffset = 0;
          for (int row = 0; row < height; row++) {
            if (srcOffset + width <= yBytes.length) {
              nv21.setRange(dstOffset, dstOffset + width, yBytes, srcOffset);
            }
            dstOffset += width;
            srcOffset += yRowStride;
          }
        } else {
          int dstIdx = 0;
          for (int row = 0; row < height; row++) {
            final int rowStart = row * yRowStride;
            for (int col = 0; col < width; col++) {
              final int srcIdx = rowStart + col * yPixelStride;
              nv21[dstIdx++] = srcIdx < yBytes.length ? yBytes[srcIdx] : 0;
            }
          }
        }

        final inputImage = InputImage.fromBytes(
          bytes: nv21,
          metadata: InputImageMetadata(
            size: Size(width.toDouble(), height.toDouble()),
            rotation: rotation,
            format: InputImageFormat.nv21,
            bytesPerRow: width,
          ),
        );

        return await _extractFirstBarcode(inputImage);
      }

      if (Platform.isIOS &&
          cameraImage.format.group == ImageFormatGroup.bgra8888 &&
          cameraImage.planes.isNotEmpty) {
        final plane = cameraImage.planes[0];
        final inputImage = InputImage.fromBytes(
          bytes: plane.bytes,
          metadata: InputImageMetadata(
            size: Size(width.toDouble(), height.toDouble()),
            rotation: rotation,
            format: InputImageFormat.bgra8888,
            bytesPerRow: plane.bytesPerRow,
          ),
        );
        return await _extractFirstBarcode(inputImage);
      }

      return null;
    } catch (e) {
      debugPrint('BarcodeService.scanCameraImage error: $e');
      return null;
    }
  }

  /// Scans an image file on disk (used only as fallback when live stream is unavailable).
  Future<String?> scanImage(String imagePath) async {
    final file = File(imagePath);
    if (!file.existsSync()) return null;

    try {
      return await _extractFirstBarcode(InputImage.fromFilePath(imagePath));
    } catch (e) {
      debugPrint('BarcodeService.scanImage error: $e');
      return null;
    }
  }

  Future<String?> _extractFirstBarcode(InputImage inputImage) async {
    final List<Barcode> barcodes = await _barcodeScanner.processImage(inputImage);
    for (final barcode in barcodes) {
      final rawValue = barcode.rawValue ?? barcode.displayValue;
      if (rawValue != null && rawValue.trim().isNotEmpty) {
        return rawValue.trim();
      }
    }
    return null;
  }

  void dispose() {
    _scanner?.close();
    _scanner = null;
    _nv21Buffer = null;
  }
}

final barcodeServiceProvider = Provider<BarcodeService>((ref) {
  final service = BarcodeService();
  ref.onDispose(() => service.dispose());
  return service;
});
