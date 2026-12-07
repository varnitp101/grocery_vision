import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';
import 'core/theme/theme_provider.dart';
import 'core/theme/app_theme.dart';
import 'features/onboarding/screens/onboarding_screen.dart';
import 'features/dashboard/screens/dashboard_screen.dart';
import 'services/gemini_service.dart';
import 'services/remote_config_service.dart';
import 'services/tts_service.dart';

final RouteObserver<ModalRoute<void>> appRouteObserver =
    RouteObserver<ModalRoute<void>>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // Client-side App Check is opt-in (--dart-define=ENABLE_APP_CHECK=true).
  // Kept disabled by default so standalone APKs run on any Android device without
  // per-device debug tokens or Play Store installation while backend enforcement is off.
  const enableAppCheck = bool.fromEnvironment('ENABLE_APP_CHECK', defaultValue: false);
  const appCheckDebugToken = String.fromEnvironment('APP_CHECK_DEBUG_TOKEN');
  if (enableAppCheck) {
    try {
      await FirebaseAppCheck.instance.activate(
        providerAndroid: kDebugMode
            ? AndroidDebugProvider(
                debugToken: appCheckDebugToken.isEmpty ? null : appCheckDebugToken,
              )
            : const AndroidPlayIntegrityProvider(),
        providerApple: kDebugMode
            ? AppleDebugProvider(
                debugToken: appCheckDebugToken.isEmpty ? null : appCheckDebugToken,
              )
            : const AppleAppAttestWithDeviceCheckFallbackProvider(),
      );
    } catch (e) {
      debugPrint('Firebase App Check activation warning: $e');
    }
  }

  // Register FirebaseAuth instance on the default FirebaseApp before AI Logic binds services
  final currentUser = FirebaseAuth.instance.currentUser;

  await RemoteConfigService().initialize(
    onModelChanged: () => GeminiService().refreshModel(),
  );
  GeminiService().initialize();

  final prefs = await SharedPreferences.getInstance();

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: GroceryEyeApp(isLoggedIn: currentUser != null),
    ),
  );
}

class GroceryEyeApp extends ConsumerStatefulWidget {
  final bool isLoggedIn;
  const GroceryEyeApp({super.key, required this.isLoggedIn});

  @override
  ConsumerState<GroceryEyeApp> createState() => _GroceryEyeAppState();
}

class _GroceryEyeAppState extends ConsumerState<GroceryEyeApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      TtsService.setAppForeground(true);
    } else if (state == AppLifecycleState.paused ||
               state == AppLifecycleState.inactive ||
               state == AppLifecycleState.hidden ||
               state == AppLifecycleState.detached) {
      TtsService.setAppForeground(false);
      ref.read(ttsServiceProvider).stop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeProvider);

    return MaterialApp(
      title: 'Grocery Eye',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      home: widget.isLoggedIn ? const DashboardScreen() : const OnboardingScreen(),
    );
  }
}
