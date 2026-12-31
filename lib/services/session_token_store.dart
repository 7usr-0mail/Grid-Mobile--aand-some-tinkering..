import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grid_frontend/services/secure_storage_provider.dart';
import 'package:grid_frontend/services/key_sharing_policy.dart';

/// Holds the two long-lived session credentials:
///   * the Matrix access token (restores the Synapse session on launch)
///   * the GAUTH JWT (used for subscriptions, passkeys, avatar uploads)
///
/// Both live in the platform keystore/keychain, never in SharedPreferences.
///
/// Older builds stored them in plaintext SharedPreferences. On first launch
/// after this change, [migrateLegacySessionTokens] revokes that session on
/// the server, deletes the plaintext copies and forces a fresh sign-in. There
/// is deliberately no in-place upgrade: a stolen plaintext token must not
/// stay valid.
class SessionTokenStore {
  SessionTokenStore._();

  static const String _accessKey = 'session.accessToken';
  static const String _loginKey = 'session.loginToken';
  static const String migratedFlag = 'session_tokens_secure_v1';
  /// Set when a legacy session was signed out; the logged-out start (AppInitializer)
  /// shows a one-time notice and clears it.
  static const String reloginNoticeFlag = 'session_relogin_notice_pending';

  static final FlutterSecureStorage _storage = SecureStorageProvider.instance();

  static Future<String?> readAccessToken() => _storage.read(key: _accessKey);

  static Future<String?> readLoginToken() => _storage.read(key: _loginKey);

  static Future<void> writeAccessToken(String token) =>
      _storage.write(key: _accessKey, value: token);

  static Future<void> writeLoginToken(String jwt) =>
      _storage.write(key: _loginKey, value: jwt);

  /// Best-effort: a secure-storage failure must never block sign-out, or the
  /// Matrix session would stay alive after the user asked to leave.
  static Future<void> clear() async {
    try {
      await _storage.delete(key: _accessKey);
      await _storage.delete(key: _loginKey);
    } catch (e) {
      print('[Session] Could not clear secure session tokens: $e');
    }
  }

  /// One-time forced sign-out for installs that still have plaintext tokens.
  ///
  /// The old session is revoked on the server first. If that fails (offline,
  /// server down), the plaintext token is kept and the step is retried on the
  /// next launch, so a revoke is never silently skipped. Once the server has
  /// accepted the revoke (or already rejects the token), everything local is
  /// removed and the user is asked to sign in again.
  static Future<void> migrateLegacySessionTokens(
    Client client,
    SharedPreferences prefs,
  ) async {
    if (prefs.getBool(migratedFlag) ?? false) return;

    // Both keys have held the live Synapse token: 'token' (JWT login) and
    // 'access_token' (the old sign-up path). Revoke every one of them.
    final legacyTokens = <String>{
      prefs.getString('token') ?? '',
      prefs.getString('access_token') ?? '',
    }.where((t) => t.isNotEmpty).toList();
    if (legacyTokens.isNotEmpty) {
      var allRevoked = true;
      for (final t in legacyTokens) {
        if (!await _revokeLegacySession(t, prefs)) allRevoked = false;
      }
      if (!allRevoked) {
        print('[Session] Legacy session not yet revoked; will retry on next launch.');
        return;
      }

      // Drop the local Matrix session so the restored DB state can't resurrect it.
      // The clear below removes the device list. Keep the pre-update devices
      // so their trust can be restored after the user signs in again.
      try {
        await KeySharingPolicy.snapshotLegacyDevices(client);
      } catch (e) {
        print('[Session] Device snapshot failed: $e');
      }
      try {
        if (client.isLogged()) await client.clear();
      } catch (e) {
        print('[Session] Local Matrix clear failed: $e');
      }
      await prefs.setBool(reloginNoticeFlag, true);
    }

    await prefs.remove('token');
    await prefs.remove('loginToken');
    await prefs.remove('access_token');
    await prefs.setBool('isLoggedIn', false);
    await clear();
    await prefs.setBool(migratedFlag, true);
    print('[Session] Legacy plaintext session removed; sign-in required.');
  }

  /// Returns true when the server no longer accepts [token] (revoked now, or
  /// already rejected). Returns false on network or server errors.
  static Future<bool> _revokeLegacySession(String token, SharedPreferences prefs) async {
    try {
      final customHomeserver = prefs.getString('custom_homeserver');
      final uri = (customHomeserver != null && customHomeserver.isNotEmpty)
          ? Uri.https(customHomeserver, '/_matrix/client/v3/logout')
          : Uri.parse('${dotenv.env['MATRIX_SERVER_URL']}/_matrix/client/v3/logout');
      final response = await http
          .post(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) return true;
      if (response.statusCode == 401 || response.statusCode == 403) return true;
      print('[Session] Revoke returned HTTP ${response.statusCode}; will retry.');
      return false;
    } catch (e) {
      print('[Session] Could not revoke legacy session: $e');
      return false;
    }
  }
}
