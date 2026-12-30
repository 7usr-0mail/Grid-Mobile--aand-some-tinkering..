import 'dart:async';

import 'package:flutter/material.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'package:grid_frontend/l10n/l10n.dart';
import 'package:grid_frontend/screens/settings/device_verification_screen.dart';
import 'package:grid_frontend/services/in_app_notifier.dart';
import 'package:grid_frontend/services/key_sharing_policy.dart';
import 'package:grid_frontend/services/root_navigator.dart';

/// Listens for verification requests that other devices send to us and shows
/// an in-app notification that opens the emoji comparison.
class DeviceVerificationService {
  DeviceVerificationService._();
  static final DeviceVerificationService instance = DeviceVerificationService._();

  StreamSubscription<KeyVerification>? _subscription;

  void start(Client client) {
    _subscription?.cancel();
    _subscription = client.onKeyVerificationRequest.stream.listen(_onRequest);
    // Trust devices of excepted contacts as they show up (no-op while the flag is off).
    _syncSubscription?.cancel();
    _syncSubscription = client.onSync.stream.listen((_) {
      unawaited(KeySharingPolicy.onSyncTick(client).catchError(
          (e) => debugPrint('[KeySharing] sync tick failed: $e')));
    });
  }

  StreamSubscription<SyncUpdate>? _syncSubscription;

  void _onRequest(KeyVerification request) {
    final l10n = L10n.current;
    InAppNotifier.instance.show(
      title: l10n.deviceVerificationIncomingTitle,
      message: l10n.deviceVerificationIncomingBody,
      variant: InAppNotificationVariant.info,
      duration: const Duration(seconds: 15),
      action: InAppNotificationAction(
        label: l10n.deviceVerificationOpen,
        onTap: () => _open(request),
      ),
    );
  }

  void _open(KeyVerification request) {
    rootNavigatorKey.currentState?.push(
      MaterialPageRoute(
        builder: (_) => VerificationFlowScreen(verification: request),
      ),
    );
  }
}
