import 'dart:async';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

class RemoteConfigService {
  static final RemoteConfigService _instance = RemoteConfigService._internal();
  factory RemoteConfigService() => _instance;
  RemoteConfigService._internal();

  static const String geminiModelKey = 'gemini_model';
  static const String defaultGeminiModel = 'gemini-4-carbon';

  bool _initialized = false;
  StreamSubscription<RemoteConfigUpdate>? _configUpdateSub;

  Future<void> initialize({VoidCallback? onModelChanged}) async {
    if (_initialized) return;

    try {
      final remoteConfig = FirebaseRemoteConfig.instance;
      await remoteConfig.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 15),
          minimumFetchInterval: kDebugMode
              ? const Duration(minutes: 5)
              : const Duration(hours: 12),
        ),
      );

      await remoteConfig.setDefaults(const {
        geminiModelKey: defaultGeminiModel,
      });

      // Activate previously fetched values immediately without blocking app launch
      await remoteConfig.activate();
      _initialized = true;

      // Refresh config in the background for subsequent requests
      unawaited(
        remoteConfig.fetchAndActivate().then((changed) {
          if (changed) onModelChanged?.call();
        }).catchError((Object e) {
          debugPrint('RemoteConfig background fetch warning: $e');
        }),
      );

      if (kIsWeb ||
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS) {
        _configUpdateSub = remoteConfig.onConfigUpdated.listen(
          (event) async {
            await remoteConfig.activate();
            if (event.updatedKeys.contains(geminiModelKey)) {
              onModelChanged?.call();
            }
          },
          onError: (Object e) {
            debugPrint('RemoteConfig stream warning: $e');
          },
        );
      }
    } catch (e) {
      debugPrint('RemoteConfig initialization warning: $e');
      _initialized = true;
    }
  }

  String get activeGeminiModel {
    try {
      final candidate =
          FirebaseRemoteConfig.instance.getString(geminiModelKey).trim();
      if (isSupportedGeminiModel(candidate)) {
        return candidate;
      }
    } catch (_) {}
    return defaultGeminiModel;
  }

  /// Guards against retired/shutdown model strings (1.0, 1.5, and 2.0 families).
  static bool isSupportedGeminiModel(String model) {
    if (model.isEmpty) return false;
    final normalized = model.toLowerCase();
    if (normalized.contains('gemini-1.0') ||
        normalized.contains('gemini-1.5') ||
        normalized.contains('gemini-2.0') ||
        normalized == 'gemini-pro' ||
        normalized == 'gemini-pro-vision') {
      return false;
    }
    return true;
  }

  void dispose() {
    _configUpdateSub?.cancel();
    _configUpdateSub = null;
  }
}
