import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:grid_frontend/services/secure_storage_provider.dart';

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
  /// Set when a legacy session was signed out; the splash screen shows a
  /// one-time notice and clears it.
  static const String reloginNoticeFlag = 'session_relogin_notice_pending';

  static final FlutterSecureStorage _storage = SecureStorageProvider.instance();

  static Future<String?> readAccessToken() => _storage.read(key: _accessKey);

  static Future<String?> readLoginToken() => _storage.read(key: _loginKey);

  static Future<void> writeAccessToken(String token) =>
      _storage.write(key: _accessKey, value: token);

  static Future<void> writeLoginToken(String jwt) =>
      _storage.write(key: _loginKey, value: jwt);

  static Future<void> clear() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _loginKey);
  }

  /// One-time forced sign-out for installs that still have plaintext tokens.
  /// Safe to call on every boot; it does nothing after the first run.
  static Future<void> migrateLegacySessionTokens(
    Client client,
    SharedPreferences prefs,
  ) async {
    if (prefs.getBool(migratedFlag) ?? false) return;

    final legacy = prefs.getString('token');
    if (legacy != null && legacy.isNotEmpty) {
      // Revoke the old access token on the server so a copy of it is useless.
      try {
        final customHomeserver = prefs.getString('custom_homeserver');
        final uri = (customHomeserver != null && customHomeserver.isNotEmpty)
            ? Uri.https(customHomeserver, '/_matrix/client/v3/logout')
            : Uri.parse('${dotenv.env['MATRIX_SERVER_URL']}/_matrix/client/v3/logout');
        await http
            .post(uri, headers: {'Authorization': 'Bearer $legacy'})
            .timeout(const Duration(seconds: 10));
      } catch (e) {
        // Offline or already revoked. The local wipe below still runs.
        print('[Session] Could not revoke legacy session on server: $e');
      }
    }

    // Drop the local Matrix session so the restored DB state can't resurrect it.
    try {
      if (client.isLogged()) await client.clear();
    } catch (e) {
      print('[Session] Local Matrix clear failed: $e');
    }

    final hadLegacySession = legacy != null && legacy.isNotEmpty;
    await prefs.remove('token');
    await prefs.remove('loginToken');
    await prefs.remove('access_token');
    if (hadLegacySession) await prefs.setBool(reloginNoticeFlag, true);
    await prefs.setBool('isLoggedIn', false);
    await clear();
    await prefs.setBool(migratedFlag, true);
    print('[Session] Legacy plaintext session removed; sign-in required.');
  }
}
