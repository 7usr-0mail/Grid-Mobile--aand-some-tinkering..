import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// OFF: room keys go to every device (current behaviour).
/// ON:  room keys go only to verified devices, plus devices of contacts that
///      have an explicit exception.
///
/// Stays OFF until the verification flow has been tested on devices. Flip
/// this constant to activate the whole policy; nothing else changes.
const bool kVerifiedOnlyKeySharing = false;

class KeySharingPolicy {
  KeySharingPolicy._();

  static const String _exceptionsPrefsKey = 'key_share_exception_users';

  static ShareKeysWith shareKeysWith() =>
      kVerifiedOnlyKeySharing ? ShareKeysWith.crossVerified : ShareKeysWith.all;

  /// Users whose devices are all trusted, regardless of verification.
  static Future<Set<String>> exceptions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_exceptionsPrefsKey);
    if (raw == null || raw.isEmpty) return <String>{};
    return (jsonDecode(raw) as List).cast<String>().toSet();
  }

  static Future<void> _saveExceptions(Set<String> users) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_exceptionsPrefsKey, jsonEncode(users.toList()..sort()));
  }

  /// Whether a room key may be forwarded to [device] under the current policy.
  static bool allowsKeyForward(DeviceKeys device, Set<String> exempt) {
    if (!kVerifiedOnlyKeySharing) return true;
    if (device.blocked) return false;
    return device.verified || exempt.contains(device.userId);
  }

  /// Adds [userId] to the exceptions and trusts all of their current devices.
  static Future<void> addException(Client client, String userId) async {
    final users = await exceptions();
    users.add(userId);
    await _saveExceptions(users);
    await _trustDevicesOf(client, userId);
  }

  /// Removes the exception. Devices already trusted stay trusted; revoking
  /// trust is a separate, per-device decision.
  static Future<void> removeException(String userId) async {
    final users = await exceptions();
    users.remove(userId);
    await _saveExceptions(users);
  }

  /// Trusts devices that appeared since the last check for excepted users.
  static Future<void> applyExceptions(Client client) async {
    for (final userId in await exceptions()) {
      await _trustDevicesOf(client, userId);
    }
  }

  static Future<void> _trustDevicesOf(Client client, String userId) async {
    final devices = client.userDeviceKeys[userId]?.deviceKeys.values ?? const <DeviceKeys>[];
    for (final device in devices) {
      if (device.verified || device.blocked) continue;
      try {
        await device.setVerified(true, false);
      } catch (e) {
        debugPrint('[KeySharing] could not trust device of $userId: $e');
      }
    }
  }
}
