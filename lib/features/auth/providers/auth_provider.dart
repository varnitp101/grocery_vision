import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../../../services/firestore_service.dart';
import '../../../services/local_history_service.dart';

final authStateProvider = StreamProvider<User?>((ref) {
  return FirebaseAuth.instance.authStateChanges();
});

final authControllerProvider = Provider<AuthController>((ref) {
  return AuthController(
    localHistoryService: ref.read(localHistoryServiceProvider),
  );
});

class AuthController {
  AuthController({LocalHistoryService? localHistoryService})
      : _localHistory = localHistoryService ?? LocalHistoryService();

  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GoogleSignIn _googleSignIn = GoogleSignIn.instance;
  final FirestoreService _firestore = FirestoreService();
  final LocalHistoryService _localHistory;

  bool _isGoogleSignInInitialized = false;

  // Google Web Client ID from Firebase configuration
  static const String _serverClientId =
      '1093584945572-a9urhmgnk9a8qaf5she31eu9fuqi3f5r.apps.googleusercontent.com';

  Future<void> _ensureGoogleInitialized() async {
    if (kIsWeb || _isGoogleSignInInitialized) return;
    await _googleSignIn.initialize(
      serverClientId: _serverClientId,
    );
    _isGoogleSignInInitialized = true;
  }

  Future<UserCredential?> signInWithGoogle() async {
    try {
      if (kIsWeb) {
        return await _auth.signInWithPopup(GoogleAuthProvider());
      }

      await _ensureGoogleInitialized();

      final googleUser = await _googleSignIn.authenticate();
      final googleAuth = googleUser.authentication;

      if (googleAuth.idToken == null) {
        throw FirebaseAuthException(
          code: 'ERROR_MISSING_GOOGLE_AUTH_TOKEN',
          message: 'Could not retrieve Google authentication tokens.',
        );
      }

      final AuthCredential credential = GoogleAuthProvider.credential(
        idToken: googleAuth.idToken,
      );

      return await _auth.signInWithCredential(credential);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        // User closed the Google account selector
        return null;
      }
      rethrow;
    }
  }

  Future<UserCredential> signInWithEmail(String email, String password) async {
    return await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<UserCredential> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {
    final credential = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    if (displayName != null && displayName.trim().isNotEmpty) {
      await credential.user?.updateDisplayName(displayName.trim());
      await credential.user?.reload();
    }
    return credential;
  }

  Future<void> sendPasswordResetEmail(String email) async {
    await _auth.sendPasswordResetEmail(email: email.trim());
  }

  Future<void> reauthenticateWithPassword(String password) async {
    final user = _auth.currentUser;
    final email = user?.email;
    if (user == null || email == null || email.isEmpty) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'No signed-in email user found for re-authentication.',
      );
    }

    final credential = EmailAuthProvider.credential(
      email: email,
      password: password,
    );
    await user.reauthenticateWithCredential(credential);
  }

  Future<bool> reauthenticateWithGoogle() async {
    final user = _auth.currentUser;
    if (user == null) {
      throw FirebaseAuthException(
        code: 'user-not-found',
        message: 'No signed-in user found for re-authentication.',
      );
    }

    try {
      if (kIsWeb) {
        await user.reauthenticateWithPopup(GoogleAuthProvider());
        return true;
      }

      await _ensureGoogleInitialized();
      final googleUser = await _googleSignIn.authenticate();
      final googleAuth = googleUser.authentication;
      if (googleAuth.idToken == null) {
        throw FirebaseAuthException(
          code: 'ERROR_MISSING_GOOGLE_AUTH_TOKEN',
          message: 'Could not retrieve Google authentication tokens.',
        );
      }

      final credential = GoogleAuthProvider.credential(
        idToken: googleAuth.idToken,
      );
      await user.reauthenticateWithCredential(credential);
      return true;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        return false;
      }
      rethrow;
    }
  }

  /// Complies with Firebase DPA & store account-deletion procedures:
  /// 1. Ensures the session is fresh (`requires-recent-login` check BEFORE wiping data).
  /// 2. Deletes all user-scoped Firestore data (`cart`, `scanHistory`, root user doc)
  ///    and local SQLite history while still authenticated.
  /// 3. Deletes the Firebase Auth account and signs out cleanly.
  Future<void> deleteAccount({bool skipFreshnessPrecheck = false}) async {
    final user = _auth.currentUser;
    if (user == null) return;

    if (!skipFreshnessPrecheck) {
      final lastSignIn = user.metadata.lastSignInTime;
      final isStaleSession = lastSignIn == null ||
          DateTime.now().difference(lastSignIn) > const Duration(minutes: 4);
      if (isStaleSession) {
        throw FirebaseAuthException(
          code: 'requires-recent-login',
          message:
              'Please verify your identity before permanently deleting your account.',
        );
      }
    }

    final uid = user.uid;

    // Step 1: Purge user-owned cloud and local data while authenticated
    await _firestore.deleteAllUserData(uid: uid);
    await _localHistory.clearHistory();

    // Step 2: Delete Firebase Auth user record and clean up local session
    await user.delete();
    await signOut();
  }

  Future<void> signOut() async {
    if (!kIsWeb && _isGoogleSignInInitialized) {
      try {
        await _googleSignIn.signOut();
      } catch (e) {
        debugPrint('GoogleSignIn signOut warning: $e');
      }
    }
    await _auth.signOut();
  }
}
