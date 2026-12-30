import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// OFF: room keys go to every device (current behaviour).
/// ON:  room keys go only to verified devices, plus devices of contacts that
///      have an explicit exception.
///
/// ON (enabled by the maintainer). Unverified devices no longer receive our
/// room keys, and forwarding to them is refused. Contacts who should still
/// receive keys need a per-contact exception or verification.
/// To roll back, set this back to false.
const bool kVerifiedOnlyKeySharing = true;

class KeySharingPolicy {
  KeySharingPolicy._();

  static const String _exceptionsPrefsKey = 'key_share_exception_users';

  /// "userId|deviceId" for devices that an exception trusted (not the user).
  /// Lets removing the exception revoke exactly that trust again.
  static const String _autoTrustedPrefsKey = 'key_share_auto_trusted';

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

  /// Removes the exception and revokes the trust that the exception itself
  /// granted. Devices the user verified by hand are not touched. Caveat: if
  /// the user verifies a device by hand after the exception already trusted
  /// it, removing the exception revokes it too.
  static Future<void> removeException(Client client, String userId) async {
    final users = await exceptions();
    users.remove(userId);
    await _saveExceptions(users);

    final prefs = await SharedPreferences.getInstance();
    final recorded = (prefs.getStringList(_autoTrustedPrefsKey) ?? const <String>[]).toList();
    final prefix = '$userId|';
    final mine = recorded.where((e) => e.startsWith(prefix)).toList();
    for (final entry in mine) {
      final deviceId = entry.substring(prefix.length);
      final device = client.userDeviceKeys[userId]?.deviceKeys[deviceId];
      if (device != null && device.verified) {
        try {
          await device.setVerified(false, false);
        } catch (e) {
          debugPrint('[KeySharing] could not revoke device of $userId: $e');
          continue; // keep the record so a later call can retry
        }
      }
      recorded.remove(entry);
    }
    await prefs.setStringList(_autoTrustedPrefsKey, recorded);
  }

  /// Called after every sync. Trusts devices of excepted contacts that appeared
  /// since the last sync. Does nothing while verified-only sharing is off.
  static Future<void> onSyncTick(Client client) async {
    if (!kVerifiedOnlyKeySharing) return;
    await applyExceptions(client);
  }

  /// Trusts devices that appeared since the last check for excepted users.
  static Future<void> applyExceptions(Client client) async {
    for (final userId in await exceptions()) {
      await _trustDevicesOf(client, userId);
    }
  }

  static Future<void> _trustDevicesOf(Client client, String userId) async {
    final devices = client.userDeviceKeys[userId]?.deviceKeys.values ?? const <DeviceKeys>[];
    final newlyTrusted = <String>[];
    for (final device in devices) {
      if (device.verified || device.blocked) continue;
      try {
        await device.setVerified(true, false);
        newlyTrusted.add('$userId|${device.deviceId}');
      } catch (e) {
        debugPrint('[KeySharing] could not trust device of $userId: $e');
      }
    }
    if (newlyTrusted.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final recorded = (prefs.getStringList(_autoTrustedPrefsKey) ?? const <String>[]).toList();
    recorded.addAll(newlyTrusted.where((e) => !recorded.contains(e)));
    await prefs.setStringList(_autoTrustedPrefsKey, recorded);
  }
}
