import 'dart:convert';

import 'package:flutter/foundation.dart';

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

  /// "userId|deviceId" for every device that existed before this update
  /// (captured once, see [snapshotLegacyDevices]).
  static const String _legacySnapshotPrefsKey = 'key_share_legacy_devices';

  /// Whether pre-update devices are trusted (default on, user can turn off).
  static const String _legacyEnabledPrefsKey = 'key_share_legacy_trust_enabled';

  /// Legacy devices this code trusted (so turning the option off reverts only those).
  static const String _legacyTrustedPrefsKey = 'key_share_legacy_trusted';

  /// Grid does not set up cross-signing, so `crossVerified` would never match.
  /// `directlyVerifiedOnly` matches the manual emoji verification done here.
  static ShareKeysWith shareKeysWith() =>
      kVerifiedOnlyKeySharing ? ShareKeysWith.directlyVerifiedOnly : ShareKeysWith.all;

  /// Users whose devices are all trusted, regardless of verification.
  static Future<Set<String>> exceptions() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_exceptionsPrefsKey);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      return (jsonDecode(raw) as List).cast<String>().toSet();
    } catch (e) {
      // A corrupt list must not break every sync; treat it as empty and log.
      debugPrint('[KeySharing] exception list unreadable: $e');
      return <String>{};
    }
  }

  static Future<void> _saveExceptions(Set<String> users) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_exceptionsPrefsKey, jsonEncode(users.toList()..sort()));
  }

  /// Whether a room key may be forwarded to [device] under the current policy.
  static bool allowsKeyForward(DeviceKeys device, Set<String> exempt) {
    if (!kVerifiedOnlyKeySharing) return true;
    if (device.blocked) return false;
    return device.directVerified || exempt.contains(device.userId);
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
  /// since the last sync, and pre-update devices that are still unverified.
  /// Does nothing while verified-only sharing is off.
  static Future<void> onSyncTick(Client client) async {
    if (!kVerifiedOnlyKeySharing) return;
    await applyExceptions(client);
    await applyLegacyTrust(client);
  }

  /// Records every device the client knows about, once. Must run before the
  /// local Matrix database is cleared (forced re-login), because that clear
  /// removes the device list. Devices seen after this point are not included.
  static Future<void> snapshotLegacyDevices(Client client) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.containsKey(_legacySnapshotPrefsKey)) return;
    final list = <String>[];
    for (final entry in client.userDeviceKeys.entries) {
      for (final device in entry.value.deviceKeys.values) {
        list.add('${entry.key}|${device.deviceId}');
      }
    }
    await prefs.setStringList(_legacySnapshotPrefsKey, list);
  }

  static Future<bool> legacyTrustEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_legacyEnabledPrefsKey) ?? true;
  }

  /// Turning this off reverts the trust this code granted to pre-update devices.
  /// Devices the user verified by hand are not touched.
  static Future<void> setLegacyTrustEnabled(Client client, bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_legacyEnabledPrefsKey, enabled);
    if (enabled) {
      await applyLegacyTrust(client);
    } else {
      await _revokeRecorded(client, _legacyTrustedPrefsKey);
    }
  }

  /// Trusts still-unverified pre-update devices, and records what it changed.
  static Future<void> applyLegacyTrust(Client client) async {
    if (!await legacyTrustEnabled()) return;
    final prefs = await SharedPreferences.getInstance();
    final snapshot = prefs.getStringList(_legacySnapshotPrefsKey) ?? const <String>[];
    if (snapshot.isEmpty) return;
    final recorded = (prefs.getStringList(_legacyTrustedPrefsKey) ?? const <String>[]).toList();
    var changed = false;
    for (final entry in snapshot) {
      if (recorded.contains(entry)) continue;
      final sep = entry.indexOf('|');
      if (sep < 0) continue;
      final device = client.userDeviceKeys[entry.substring(0, sep)]
          ?.deviceKeys[entry.substring(sep + 1)];
      if (device == null || device.verified || device.blocked) continue;
      try {
        await device.setVerified(true, false);
        recorded.add(entry);
        changed = true;
      } catch (e) {
        debugPrint('[KeySharing] could not trust legacy device: $e');
      }
    }
    if (changed) await prefs.setStringList(_legacyTrustedPrefsKey, recorded);
  }

  /// Un-trusts every device recorded under [prefsKey], then clears the record.
  static Future<void> _revokeRecorded(Client client, String prefsKey) async {
    final prefs = await SharedPreferences.getInstance();
    final recorded = (prefs.getStringList(prefsKey) ?? const <String>[]).toList();
    final remaining = <String>[];
    for (final entry in recorded) {
      final sep = entry.indexOf('|');
      final device = sep < 0
          ? null
          : client.userDeviceKeys[entry.substring(0, sep)]?.deviceKeys[entry.substring(sep + 1)];
      if (device != null && device.verified) {
        try {
          await device.setVerified(false, false);
        } catch (e) {
          debugPrint('[KeySharing] could not revoke device: $e');
          remaining.add(entry); // keep the record so a later call can retry
        }
      }
    }
    await prefs.setStringList(prefsKey, remaining);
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
