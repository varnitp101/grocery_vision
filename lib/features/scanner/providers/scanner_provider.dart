import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:camera/camera.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/product_model.dart';
import '../../../models/yolo_detection.dart';
import '../../../services/barcode_product_repository.dart';
import '../../../services/barcode_service.dart';
import '../../../services/firestore_service.dart';
import '../../../services/gemini_service.dart';
import '../../../services/haptic_service.dart';
import '../../../services/local_history_service.dart';
import '../../../services/tts_service.dart';
import '../../../services/yolo_service.dart';
import '../../../services/mall_catalog_service.dart';
import '../../dashboard/providers/mall_provider.dart';
import '../../../utils/image_converter.dart';

enum ScanPhase {
  idle,
  capturing,
  barcodeProcessing,
  barcodeChoicePrompt,
  geminiProcessing,
  productFound,
  notFound,
  error,
}

class ScannerState {
  final CameraController? controller;
  final bool isInitialized;
  final ScanPhase phase;
  final String statusMessage;
  final Product? scannedProduct;
  final List<YoloDetection> detections;
  final double captureProgress;
  final Uint8List? capturedImageBytes;
  final String? capturedImagePath;

  ScannerState({
    this.controller,
    this.isInitialized = false,
    this.phase = ScanPhase.idle,
    this.statusMessage = 'DOUBLE TAP TO RECOGNIZE PRODUCT',
    this.scannedProduct,
    this.detections = const [],
    this.captureProgress = 0.0,
    this.capturedImageBytes,
    this.capturedImagePath,
  });

  ScannerState copyWith({
    CameraController? controller,
    bool? isInitialized,
    ScanPhase? phase,
    String? statusMessage,
    Product? scannedProduct,
    bool clearProduct = false,
    List<YoloDetection>? detections,
    double? captureProgress,
    Uint8List? capturedImageBytes,
    String? capturedImagePath,
    bool clearImage = false,
  }) {
    return ScannerState(
      controller: controller ?? this.controller,
      isInitialized: isInitialized ?? this.isInitialized,
      phase: phase ?? this.phase,
      statusMessage: statusMessage ?? this.statusMessage,
      scannedProduct: clearProduct ? null : (scannedProduct ?? this.scannedProduct),
      detections: detections ?? this.detections,
      captureProgress: captureProgress ?? this.captureProgress,
      capturedImageBytes: clearImage ? null : (capturedImageBytes ?? this.capturedImageBytes),
      capturedImagePath: clearImage ? null : (capturedImagePath ?? this.capturedImagePath),
    );
  }
}

class ScannerControllerNotifier extends StateNotifier<ScannerState> {
  final Ref _ref;
  ScannerControllerNotifier(this._ref) : super(ScannerState());

  final GeminiService _gemini = GeminiService();
  final FirestoreService _firestore = FirestoreService();
  CameraDescription? _cameraDescription;

  bool _isBusy = false;
  bool _isStreaming = false;
  bool _isProcessingFrame = false;
  int _streamGeneration = 0;
  DateTime _lastFrameInferenceTime = DateTime.fromMillisecondsSinceEpoch(0);
  static const int inferenceThrottleMs = 150;

  Timer? _silenceTimer;
  Completer<CameraImage>? _frameCaptureCompleter;

  /// Set when the scanner screen is left. Blocks every async path (camera
  /// re-creation, stream restart, silence reminders) from reviving the camera.
  bool _isShutDown = false;
  int _session = 0;

  YoloService get _yolo => _ref.read(yoloServiceProvider);
  BarcodeService get _barcode => _ref.read(barcodeServiceProvider);
  BarcodeProductRepository get _barcodeRepo => _ref.read(barcodeProductRepositoryProvider);
  TtsService get _tts => _ref.read(ttsServiceProvider);
  HapticService get _haptic => _ref.read(hapticServiceProvider);
  LocalHistoryService get _localHistory => _ref.read(localHistoryServiceProvider);

  Future<void> initializeCamera({bool forceRecreate = false}) async {
    if (!forceRecreate) {
      // Fresh request from a newly opened ScannerScreen.
      _isShutDown = false;
    } else if (_isShutDown) {
      return;
    }
    final int session = ++_session;
    bool isStale() => !mounted || _isShutDown || session != _session;

    if (!forceRecreate &&
        state.isInitialized &&
        state.controller != null &&
        state.controller!.value.isInitialized) {
      await _startLiveStream();
      if (!isStale()) _startSilenceChecker();
      return;
    }

    try {
      await _stopLiveStream();
      final oldCtrl = state.controller;
      if (oldCtrl != null) {
        try {
          await oldCtrl.dispose();
        } catch (_) {}
      }
    } catch (_) {}

    try {
      await _yolo.initialize();
      await _barcodeRepo.initialize();
      if (isStale()) return;

      if (_cameraDescription == null) {
        final cameras = await availableCameras();
        if (isStale()) return;
        if (cameras.isEmpty) {
          state = state.copyWith(statusMessage: 'No cameras found');
          return;
        }
        _cameraDescription = cameras.firstWhere(
          (cam) => cam.lensDirection == CameraLensDirection.back,
          orElse: () => cameras.first,
        );
      }

      final controller = CameraController(
        _cameraDescription!,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.yuv420 : ImageFormatGroup.bgra8888,
      );

      await controller.initialize();
      if (isStale()) {
        // User left while the camera was opening: release it immediately.
        try {
          await controller.dispose();
        } catch (_) {}
        return;
      }
      try {
        await controller.setFocusMode(FocusMode.auto);
      } catch (_) {}
      try {
        await controller.setExposureMode(ExposureMode.auto);
      } catch (_) {}
      if (isStale()) {
        try {
          await controller.dispose();
        } catch (_) {}
        return;
      }

      state = state.copyWith(
        controller: controller,
        isInitialized: true,
        phase: ScanPhase.idle,
        statusMessage: 'DOUBLE TAP TO RECOGNIZE PRODUCT',
      );

      await _startLiveStream();
      if (!isStale()) _startSilenceChecker();
    } catch (e, stack) {
      debugPrint('initializeCamera error: $e\n$stack');
      if (!mounted) return;
      state = state.copyWith(
        isInitialized: false,
        statusMessage: 'Camera error — reopen scanner',
      );
    }
  }

  void _startSilenceChecker() {
    if (_isShutDown) return;
    _silenceTimer?.cancel();
    _silenceTimer = Timer.periodic(const Duration(seconds: 4), (timer) {
      if (!mounted || _isShutDown) {
        timer.cancel();
        return;
      }
      if (state.phase == ScanPhase.idle && _isStreaming) {
        if (_yolo.shouldTriggerSilenceReminder()) {
          _tts.speak(
            'Looking for grocery items. Move closer or adjust angle.',
            priority: TtsPriority.guidance,
          );
        }
      }
    });
  }

  Future<void> _startLiveStream() async {
    if (_isShutDown) return;
    final int gen = ++_streamGeneration;
    final ctrl = state.controller;
    if (ctrl == null || !ctrl.value.isInitialized) {
      debugPrint('_startLiveStream: controller not initialized, skipping');
      return;
    }

    try {
      // If controller is already streaming images, stop it first to ensure clean state
      if (ctrl.value.isStreamingImages) {
        debugPrint('_startLiveStream: stopping lingering stream first...');
        try {
          await ctrl.stopImageStream();
        } catch (_) {}
      }

      if (!mounted || gen != _streamGeneration) return;

      // Try to resume preview if paused by Android ImageCapture
      try {
        await ctrl.resumePreview();
      } catch (_) {}

      if (!mounted || gen != _streamGeneration) return;

      _isStreaming = true;
      _isProcessingFrame = false;
      debugPrint('Starting camera image stream...');
      await ctrl.startImageStream((CameraImage image) {
        _onFrameReceived(image);
      });
      if (!mounted || gen != _streamGeneration) {
        _isStreaming = false;
        try {
          await ctrl.stopImageStream();
        } catch (_) {}
        return;
      }
      debugPrint('Camera image stream started successfully!');
    } catch (e, stack) {
      debugPrint('ERROR in startImageStream: $e\n$stack');
      _isStreaming = false;
      if (!mounted || _isShutDown || gen != _streamGeneration) return;
      // If startImageStream failed (e.g. surface lost), recreate camera cleanly
      debugPrint('Recreating camera to restore live video feed...');
      await initializeCamera(forceRecreate: true);
    }
  }

  Future<void> _stopLiveStream() async {
    _streamGeneration++;
    _isStreaming = false;
    final ctrl = state.controller;
    if (ctrl != null && ctrl.value.isInitialized) {
      try {
        if (ctrl.value.isStreamingImages) {
          debugPrint('Stopping camera image stream...');
          await ctrl.stopImageStream();
          debugPrint('Camera image stream stopped successfully.');
        }
      } catch (e) {
        debugPrint('Error stopping image stream: $e');
      }
    }
  }

  void _onFrameReceived(CameraImage image) async {
    final sensorOrientation = _cameraDescription?.sensorOrientation ?? 90;

    // Instant zero-copy frame handoff when double-tap capture is requested
    if (_frameCaptureCompleter != null && !_frameCaptureCompleter!.isCompleted) {
      _frameCaptureCompleter!.complete(image);
    }

    // Drop frame immediately if previous inference is still active
    if (_isShutDown || _isProcessingFrame || state.phase != ScanPhase.idle || !_isStreaming) return;

    final now = DateTime.now();
    if (now.difference(_lastFrameInferenceTime).inMilliseconds < inferenceThrottleMs) {
      return;
    }
    _isProcessingFrame = true;
    _lastFrameInferenceTime = now;

    try {
      final detections = await _yolo.detectFromCameraImage(
        image,
        sensorOrientation: sensorOrientation,
        confidenceThreshold: 0.25,
      );

      if (!mounted || _isShutDown || state.phase != ScanPhase.idle) {
        _isProcessingFrame = false;
        return;
      }

      state = state.copyWith(detections: detections);

      final productName = _yolo.processTemporalStability(detections);
      if (productName != null) {
        _haptic.detectionStable();
        _tts.speak(productName, priority: TtsPriority.normal);
      }
    } catch (e, stack) {
      debugPrint('Error in _onFrameReceived: $e\n$stack');
    } finally {
      _isProcessingFrame = false;
    }
  }

  /// Pause all active scanning, camera stream, speech, and silence guidance
  Future<void> pauseScanning() async {
    _silenceTimer?.cancel();
    _silenceTimer = null;
    await _stopLiveStream();
    _tts.stop();
    _yolo.resetStability();
    _isProcessingFrame = false;
    if (mounted) {
      state = state.copyWith(detections: []);
    }
  }

  /// Fully stops the scanner when the user leaves the scanner screen:
  /// cancels reminders, stops the image stream, silences speech and releases
  /// the camera so nothing keeps running behind the Home screen.
  Future<void> shutdown() async {
    if (_isShutDown) return;
    _isShutDown = true;
    _session++;
    _streamGeneration++;
    _isStreaming = false;
    _isProcessingFrame = false;
    _isBusy = false;
    _silenceTimer?.cancel();
    _silenceTimer = null;
    if (_frameCaptureCompleter != null && !_frameCaptureCompleter!.isCompleted) {
      _frameCaptureCompleter!.completeError(StateError('Scanner closed'));
    }
    _frameCaptureCompleter = null;
    _tts.stop();
    _yolo.resetStability();

    final ctrl = state.controller;
    if (mounted) {
      // Detach the controller from the UI first so CameraPreview never
      // renders a disposed controller during the exit transition.
      state = ScannerState();
    }
    if (ctrl != null) {
      try {
        if (ctrl.value.isInitialized && ctrl.value.isStreamingImages) {
          await ctrl.stopImageStream();
        }
      } catch (_) {}
      try {
        await ctrl.dispose();
      } catch (_) {}
    }
  }

  /// Resume scanning when screen becomes active
  void resumeScanning() {
    if (_isShutDown) return;
    if (state.phase == ScanPhase.idle && state.isInitialized) {
      _startLiveStream();
      _startSilenceChecker();
    }
  }

  /// Triggered by accessible double-tap gesture on the camera screen
  Future<void> handleDoubleTap() async {
    if (_isBusy || state.phase != ScanPhase.idle) return;
    _isBusy = true;

    try {
      await _haptic.captureTriggered();
      await _tts.speak('Checking product...', priority: TtsPriority.immediate);

      state = state.copyWith(
        phase: ScanPhase.barcodeProcessing,
        statusMessage: 'SCANNING BARCODE...',
        detections: [],
        clearProduct: true,
        captureProgress: 0.4,
      );

      final sensorOrientation = _cameraDescription?.sensorOrientation ?? 90;
      CameraImage? lastFrame;
      String? barcodeValue;

      // Ultra-fast 2-frame direct NV21 scan (~30ms per frame, zero JPEG overhead):
      // resolves immediately if a barcode is in view, or reaches the OCR choice screen
      // in ~150-250ms when no barcode is present.
      for (int attempt = 0; attempt < 2; attempt++) {
        if (_isShutDown) return;
        if (attempt > 0) {
          await Future.delayed(const Duration(milliseconds: 80));
        }

        CameraImage? rawFrame;
        _frameCaptureCompleter = Completer<CameraImage>();
        try {
          rawFrame = await _frameCaptureCompleter!.future.timeout(
            const Duration(milliseconds: 250),
          );
        } catch (_) {
          debugPrint('Live CameraImage capture attempt ${attempt + 1} timed out');
        } finally {
          _frameCaptureCompleter = null;
        }

        if (rawFrame == null) continue;
        lastFrame = rawFrame;

        barcodeValue = await _barcode.scanCameraImage(
          rawFrame,
          sensorOrientation: sensorOrientation,
        );
        debugPrint(
          'MLKit fast NV21 attempt ${attempt + 1}/2 detected: "$barcodeValue"',
        );
        if (barcodeValue != null && barcodeValue.isNotEmpty) {
          break;
        }
      }

      Uint8List? bytes;
      String? imagePath;

      // User left the scanner mid-capture: abandon this scan silently.
      if (_isShutDown || !mounted) return;

      if (lastFrame != null) {
        // Encode a single JPEG in a background isolate for OCR / result preview
        bytes = await ImageConverter.convertCameraImageToJpegAsync(
          lastFrame,
          sensorOrientation: sensorOrientation,
        );
      } else {
        // Fallback: take picture via controller only if live stream was inactive
        final ctrl = state.controller;
        if (ctrl != null && ctrl.value.isInitialized) {
          await pauseScanning();
          await Future.delayed(const Duration(milliseconds: 100));
          final XFile photo = await ctrl.takePicture();
          bytes = await photo.readAsBytes();
          imagePath = photo.path;
          barcodeValue = await _barcode.scanImage(imagePath);
          debugPrint('MLKit Barcode fallback photo detected: "$barcodeValue"');
        }
      }

      if (bytes == null || bytes.isEmpty) {
        state = state.copyWith(
          phase: ScanPhase.error,
          statusMessage: 'CAMERA CAPTURE ERROR',
        );
        _isBusy = false;
        return;
      }

      state = state.copyWith(
        capturedImageBytes: bytes,
        capturedImagePath: imagePath,
        captureProgress: 0.6,
      );

      if (barcodeValue != null && barcodeValue.isNotEmpty) {
        final product = await _barcodeRepo.getProductByBarcode(barcodeValue);
        debugPrint('Product from repository: ${product?.name}');
        if (product != null) {
          await _onProductSuccessfullyIdentified(product);
          _isBusy = false;
          return;
        }
      }

      await _haptic.failureOrRetry();
      state = state.copyWith(
        phase: ScanPhase.barcodeChoicePrompt,
        statusMessage: 'BARCODE NOT FOUND — CHOOSE OPTION',
        captureProgress: 0.7,
      );

      await _tts.speak(
        'Barcode not recognized. Double tap on the left side to scan barcode again, or double tap on the right side to search through OCR.',
        priority: TtsPriority.immediate,
      );
    } catch (e) {
      state = state.copyWith(
        phase: ScanPhase.error,
        statusMessage: 'SCAN ERROR',
      );
      _tts.speak('Scan failed. Please try again.', priority: TtsPriority.immediate);
    } finally {
      _isBusy = false;
    }
  }

  Future<void> scanBarcodeAgain() async {
    _tts.stop();
    resetScanner();
  }

  Future<void> searchThroughOcr() async {
    if (_isBusy || state.capturedImageBytes == null) return;
    _isBusy = true;

    try {
      await _haptic.captureTriggered();
      await _tts.speak('Extracting packaging text and details through OCR...', priority: TtsPriority.immediate);

      state = state.copyWith(
        phase: ScanPhase.geminiProcessing,
        statusMessage: 'SEARCHING THROUGH OCR...',
        captureProgress: 0.85,
      );

      _gemini.initialize();
      final product = await _gemini.identifyProduct(state.capturedImageBytes!);

      if (product != null) {
        await _onProductSuccessfullyIdentified(product);
      } else {
        await _haptic.failureOrRetry();
        state = state.copyWith(
          phase: ScanPhase.notFound,
          statusMessage: 'PRODUCT NOT RECOGNIZED',
        );
        await _tts.speak(
          'Product could not be recognized. Try another angle or lighting.',
          priority: TtsPriority.immediate,
        );
      }
    } catch (e) {
      state = state.copyWith(
        phase: ScanPhase.error,
        statusMessage: 'OCR EXTRACTION ERROR',
      );
      _tts.speak('Could not extract details. Please try again.', priority: TtsPriority.immediate);
    } finally {
      _isBusy = false;
    }
  }

  // Alias for backward compatibility
  Future<void> getDetailsFromWeb() => searchThroughOcr();

  Future<void> _onProductSuccessfullyIdentified(Product product) async {
    final catalogService = _ref.read(mallCatalogServiceProvider);
    final activeMall = _ref.read(mallProvider).displayName;
    final calibratedProduct = catalogService.calibrateProductWithCsv(product, activeMall);

    await _haptic.productFound();
    await _localHistory.saveScan(calibratedProduct);
    _firestore.logScan(calibratedProduct);

    state = state.copyWith(
      phase: ScanPhase.productFound,
      statusMessage: 'PRODUCT FOUND!',
      scannedProduct: calibratedProduct,
      captureProgress: 1.0,
    );

    final priceSpeech = calibratedProduct.displayPrice.isNotEmpty
        ? 'Price ${calibratedProduct.displayPrice} in $activeMall.'
        : '';

    final brandSpeech = calibratedProduct.brand.isNotEmpty && calibratedProduct.brand != 'Unknown Brand'
        ? 'by ${calibratedProduct.brand}.'
        : '';

    final summary = '${calibratedProduct.name} $brandSpeech $priceSpeech Double tap Add to Cart or Scan Another.';
    await _tts.speak(
      summary,
      priority: TtsPriority.immediate,
      isAutoScreenSummary: true,
    );
  }

  Future<void> resetScanner() async {
    if (_isShutDown || !mounted) return;
    _isBusy = false;
    _isProcessingFrame = false;
    _yolo.resetStability();
    state = state.copyWith(
      phase: ScanPhase.idle,
      statusMessage: 'DOUBLE TAP TO RECOGNIZE PRODUCT',
      clearProduct: true,
      clearImage: true,
      captureProgress: 0.0,
      detections: [],
    );

    final ctrl = state.controller;
    if (ctrl == null || !ctrl.value.isInitialized) {
      debugPrint('resetScanner: Controller uninitialized, recreating camera...');
      await initializeCamera(forceRecreate: true);
      return;
    }

    try {
      if (ctrl.value.isStreamingImages) {
        try {
          await ctrl.stopImageStream();
        } catch (_) {}
      }

      try {
        await ctrl.resumePreview();
      } catch (_) {}

      await _startLiveStream();
      _startSilenceChecker();
    } catch (e) {
      debugPrint('resetScanner error: $e. Recreating camera...');
      await initializeCamera(forceRecreate: true);
    }
  }

  @override
  void dispose() {
    _isShutDown = true;
    _session++;
    _silenceTimer?.cancel();
    _silenceTimer = null;
    _isStreaming = false;
    _stopLiveStream();
    _tts.stop();
    _yolo.resetStability();
    state.controller?.dispose();
    super.dispose();
  }
}

final scannerControllerProvider =
    StateNotifierProvider.autoDispose<ScannerControllerNotifier, ScannerState>((ref) {
  return ScannerControllerNotifier(ref);
});
