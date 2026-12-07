import 'dart:ui' show PlatformDispatcher, TextDirection;
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum TtsPriority {
  immediate,
  normal,
  guidance,
}

class TtsService with WidgetsBindingObserver {
  static final FlutterTts _flutterTts = FlutterTts();
  static bool _isInitialized = false;
  static bool _isAppForeground = true;
  static bool _observerAdded = false;

  double _speechRate = 0.55;
  double _speechPitch = 1.0;
  final double _speechVolume = 1.0;
  DateTime _lastTalkBackAnnouncement = DateTime.fromMillisecondsSinceEpoch(0);

  TtsService() {
    _ensureObserver();
    _init();
  }

  void _ensureObserver() {
    if (!_observerAdded) {
      try {
        WidgetsBinding.instance.addObserver(this);
        _observerAdded = true;
      } catch (_) {}
    }
  }

  /// True when an OS screen reader such as Android TalkBack or iOS VoiceOver is active.
  bool get isScreenReaderActive {
    try {
      return WidgetsBinding
          .instance.platformDispatcher.accessibilityFeatures.accessibleNavigation;
    } catch (_) {
      return false;
    }
  }

  @override
  void didChangeAccessibilityFeatures() {
    // If TalkBack is turned on mid-session, stop raw FlutterTts immediately
    // so two speech engines never talk over each other.
    if (isScreenReaderActive) {
      stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isAppForeground = true;
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isAppForeground = false;
      stop();
    }
  }

  /// Check whether app is currently active in the foreground
  static bool get isAppForeground => _isAppForeground;

  /// Explicitly update foreground status if controlled by root app observer
  static void setAppForeground(bool foreground) {
    _isAppForeground = foreground;
    if (!foreground) {
      try {
        _flutterTts.stop();
      } catch (_) {}
    }
  }

  Future<void> _init() async {
    if (_isInitialized) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      // Sync with SettingsNotifier keys ('speechRate' 0.5..2.0, 'voicePitch' 0.0..1.0)
      final uiRate = prefs.getDouble('speechRate');
      final uiPitch = prefs.getDouble('voicePitch');
      _speechRate = uiRate != null
          ? (uiRate / 2.0).clamp(0.2, 1.0)
          : (prefs.getDouble('tts_speech_rate') ?? 0.55);
      _speechPitch = uiPitch != null
          ? (0.6 + uiPitch * 0.8).clamp(0.5, 2.0)
          : (prefs.getDouble('tts_speech_pitch') ?? 1.0);

      await _flutterTts.setLanguage('en-US');
      await _flutterTts.setSpeechRate(_speechRate);
      await _flutterTts.setVolume(_speechVolume);
      await _flutterTts.setPitch(_speechPitch);
      await _flutterTts.awaitSpeakCompletion(false);
      _isInitialized = true;
    } catch (_) {
      _isInitialized = true;
    }
  }

  /// Speaks or announces [text] in a TalkBack-cooperative way:
  /// - When TalkBack/VoiceOver is active:
  ///   * Skips [isAutoScreenSummary] messages (TalkBack naturally reads the screen's
  ///     focused header/cards so the user can swipe at their own pace without collision).
  ///   * Skips periodic idle [TtsPriority.guidance] reminders so TalkBack swipe navigation
  ///     across buttons and the bottom navigation bar is never interrupted.
  ///   * Routes dynamic viewfinder/action updates ([TtsPriority.normal] / [TtsPriority.immediate])
  ///     through [SemanticsService.sendAnnouncement] using TalkBack's own voice queue,
  ///     unless [forceCustomTts] is true (e.g., Settings "Test Voice").
  /// - When TalkBack is off:
  ///   * Respects the user's "AI Voice Assistant" toggle in Settings (unless [forceCustomTts]).
  Future<void> speak(
    String text, {
    TtsPriority priority = TtsPriority.normal,
    bool isAutoScreenSummary = false,
    bool forceCustomTts = false,
  }) async {
    if (!_isAppForeground) return;
    final clean = text.trim();
    if (clean.isEmpty) return;

    if (isScreenReaderActive && !forceCustomTts) {
      if (isAutoScreenSummary || priority == TtsPriority.guidance) {
        return;
      }

      final now = DateTime.now();
      if (priority == TtsPriority.normal &&
          now.difference(_lastTalkBackAnnouncement).inMilliseconds < 2500) {
        return;
      }
      _lastTalkBackAnnouncement = now;

      final view = PlatformDispatcher.instance.views.firstOrNull;
      if (view != null) {
        try {
          await SemanticsService.sendAnnouncement(
            view,
            clean,
            TextDirection.ltr,
          );
        } catch (_) {}
      }
      return;
    }

    await _init();
    if (!_isAppForeground) return;

    if (!forceCustomTts) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final aiVoiceEnabled = prefs.getBool('aiVoiceEnabled') ?? true;
        if (!aiVoiceEnabled) return;

        final uiRate = prefs.getDouble('speechRate');
        final uiPitch = prefs.getDouble('voicePitch');
        if (uiRate != null) {
          final mappedRate = (uiRate / 2.0).clamp(0.2, 1.0);
          if ((mappedRate - _speechRate).abs() > 0.02) {
            _speechRate = mappedRate;
            await _flutterTts.setSpeechRate(_speechRate);
          }
        }
        if (uiPitch != null) {
          final mappedPitch = (0.6 + uiPitch * 0.8).clamp(0.5, 2.0);
          if ((mappedPitch - _speechPitch).abs() > 0.02) {
            _speechPitch = mappedPitch;
            await _flutterTts.setPitch(_speechPitch);
          }
        }
      } catch (_) {}
    }

    if (priority == TtsPriority.immediate || forceCustomTts) {
      await _flutterTts.stop();
    }

    try {
      if (_isAppForeground) {
        await _flutterTts.speak(clean);
      }
    } catch (_) {}
  }

  /// Sends a polite screen-reader announcement ONLY when TalkBack/VoiceOver is active
  /// (useful for subtle state confirmations like tab changes or quantity adjustments).
  Future<void> announceForTalkBack(String message) async {
    if (!_isAppForeground || !isScreenReaderActive) return;
    final clean = message.trim();
    if (clean.isEmpty) return;
    final view = PlatformDispatcher.instance.views.firstOrNull;
    if (view != null) {
      try {
        await SemanticsService.sendAnnouncement(
          view,
          clean,
          TextDirection.ltr,
        );
      } catch (_) {}
    }
  }

  /// Stops current speech output
  Future<void> stop() async {
    try {
      await _flutterTts.stop();
    } catch (_) {}
  }

  /// Adjust speech rate (0.1 to 1.0) and persist
  Future<void> setSpeechRate(double rate) async {
    _speechRate = rate.clamp(0.1, 1.0);
    await _flutterTts.setSpeechRate(_speechRate);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('tts_speech_rate', _speechRate);
  }

  /// Adjust pitch (0.5 to 2.0) and persist
  Future<void> setPitch(double pitch) async {
    _speechPitch = pitch.clamp(0.5, 2.0);
    await _flutterTts.setPitch(_speechPitch);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('tts_speech_pitch', _speechPitch);
  }

  double get speechRate => _speechRate;
  double get speechPitch => _speechPitch;
}

final ttsServiceProvider = Provider<TtsService>((ref) {
  return TtsService();
});
