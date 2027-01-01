// lib/screens/settings/device_verification_screen.dart

import 'package:flutter/material.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:grid_frontend/l10n/l10n.dart';
import 'package:grid_frontend/services/in_app_notifier.dart';
import 'package:grid_frontend/services/key_sharing_policy.dart';

/// Lists the devices of one user and lets the user verify them.
class DeviceVerificationScreen extends StatefulWidget {
  final String userId;
  final String title;

  const DeviceVerificationScreen({super.key, required this.userId, required this.title});

  @override
  State<DeviceVerificationScreen> createState() => _DeviceVerificationScreenState();
}

class _DeviceVerificationScreenState extends State<DeviceVerificationScreen> {
  List<DeviceKeys> _devices(Client client) {
    final list = client.userDeviceKeys[widget.userId]?.deviceKeys.values.toList() ?? [];
    list.sort((a, b) => (a.deviceId ?? '').compareTo(b.deviceId ?? ''));
    return list;
  }

  String _status(DeviceKeys device, AppLocalizations l10n) {
    if (device.blocked) return l10n.deviceVerificationStatusBlocked;
    if (device.directVerified) return l10n.deviceVerificationStatusVerified;
    return l10n.deviceVerificationStatusUnverified;
  }

  Future<void> _verifyWithEmoji(DeviceKeys device) async {
    final l10n = context.l10n;
    try {
      final verification = await device.startVerification();
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => VerificationFlowScreen(verification: verification)),
      );
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('[DeviceVerification] start failed: $e');
      InAppNotifier.instance.show(
        title: l10n.commonError,
        message: l10n.deviceVerificationFailed,
        variant: InAppNotificationVariant.error,
      );
    }
  }

  Future<void> _trustWithoutCheck(DeviceKeys device) async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.deviceVerificationSkipWarningTitle),
        content: Text(l10n.deviceVerificationSkipWarningBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.deviceVerificationTrustConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await device.setVerified(true, false);
    } catch (e) {
      debugPrint('[DeviceVerification] trust failed: $e');
      InAppNotifier.instance.show(
        title: l10n.commonError,
        variant: InAppNotificationVariant.error,
      );
    }
    if (mounted) setState(() {});
  }

  void _showOptions(DeviceKeys device) {
    final l10n = context.l10n;
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.emoji_emotions_outlined),
              title: Text(l10n.deviceVerificationOptionEmoji),
              onTap: () {
                Navigator.pop(ctx);
                _verifyWithEmoji(device);
              },
            ),
            ListTile(
              leading: const Icon(Icons.warning_amber_rounded),
              title: Text(l10n.deviceVerificationOptionSkip),
              onTap: () {
                Navigator.pop(ctx);
                _trustWithoutCheck(device);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    // Trust devices of excepted contacts that appeared since the last check.
    KeySharingPolicy.applyExceptions(Provider.of<Client>(context, listen: false));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final client = Provider.of<Client>(context, listen: false);
    final devices = _devices(client);

    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: devices.isEmpty
          ? Center(child: Text(l10n.deviceVerificationNoDevices))
          : ListView(
              children: [
                for (final device in devices)
                  ListTile(
                    leading: Icon(
                      device.verified ? Icons.verified_user : Icons.gpp_maybe_outlined,
                    ),
                    title: Text(
                      device.deviceDisplayName ?? device.deviceId ?? l10n.deviceVerificationUnnamedDevice,
                    ),
                    subtitle: Text(_status(device, l10n)),
                    onTap: (device.verified || device.blocked) ? null : () => _showOptions(device),
                  ),
              ],
            ),
    );
  }
}

/// Lists everyone we share a room with, to open their device list.
class DeviceVerificationOverviewScreen extends StatelessWidget {
  const DeviceVerificationOverviewScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final client = Provider.of<Client>(context, listen: false);
    final userIds = client.userDeviceKeys.keys
        .where((id) => id != client.userID)
        .toList()
      ..sort();

    return Scaffold(
      appBar: AppBar(title: Text(l10n.deviceVerificationTitle)),
      body: ListView(
        children: [
          if (kVerifiedOnlyKeySharing) const LegacyTrustTile(),
          if (userIds.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(child: Text(l10n.deviceVerificationNoDevices)),
            )
          else
            for (final id in userIds)
              ListTile(
                leading: const Icon(Icons.devices_outlined),
                title: Text(id),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => DeviceVerificationScreen(userId: id, title: id),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// Turns trust for devices from before this update on or off.
class LegacyTrustTile extends StatefulWidget {
  const LegacyTrustTile({super.key});

  @override
  State<LegacyTrustTile> createState() => _LegacyTrustTileState();
}

class _LegacyTrustTileState extends State<LegacyTrustTile> {
  bool _on = true;

  @override
  void initState() {
    super.initState();
    KeySharingPolicy.legacyTrustEnabled().then((v) {
      if (mounted) setState(() => _on = v);
    });
  }

  Future<void> _toggle(bool value) async {
    final client = Provider.of<Client>(context, listen: false);
    try {
      await KeySharingPolicy.setLegacyTrustEnabled(client, value);
      if (mounted) setState(() => _on = value);
    } catch (e) {
      debugPrint('[KeySharing] legacy toggle failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      title: Text(context.l10n.deviceVerificationLegacyTitle),
      subtitle: Text(context.l10n.deviceVerificationLegacyBody),
      value: _on,
      onChanged: _toggle,
    );
  }
}

/// Runs one verification: accept (incoming), compare emoji, confirm.
class VerificationFlowScreen extends StatefulWidget {
  final KeyVerification verification;

  const VerificationFlowScreen({super.key, required this.verification});

  @override
  State<VerificationFlowScreen> createState() => _VerificationFlowScreenState();
}

class _VerificationFlowScreenState extends State<VerificationFlowScreen> {
  @override
  void initState() {
    super.initState();
    widget.verification.onUpdate = _onUpdate;
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    final v = widget.verification;
    v.onUpdate = null;
    // Leaving mid-way must not leave the other device hanging.
    if (!v.isDone && !v.canceled) {
      v.cancel().catchError((_) {});
    } else {
      // Finished or cancelled: drop the SDK's secrets. Not done while a cancel is in flight.
      v.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      debugPrint('[DeviceVerification] step failed: $e');
    }
    if (mounted) setState(() {});
  }

  Widget _centerText(String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(text, textAlign: TextAlign.center),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final v = widget.verification;

    Widget body;
    if (v.canceled || v.state == KeyVerificationState.error) {
      body = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _centerText(l10n.deviceVerificationFailed),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.commonClose),
          ),
        ],
      );
    } else if (v.state == KeyVerificationState.done) {
      body = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.verified_user, size: 56),
          _centerText(l10n.deviceVerificationDone),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.commonDone),
          ),
        ],
      );
    } else if (v.state == KeyVerificationState.askAccept) {
      body = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _centerText(l10n.deviceVerificationAcceptRequest),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: () => _run(v.rejectVerification),
                child: Text(l10n.commonDecline),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: () => _run(v.acceptVerification),
                child: Text(l10n.commonAccept),
              ),
            ],
          ),
        ],
      );
    } else if (v.state == KeyVerificationState.askSas) {
      body = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _centerText(l10n.deviceVerificationEmojiPrompt),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final e in v.sasEmojis)
                SizedBox(
                  width: 72,
                  child: Column(
                    children: [
                      Text(e.emoji, style: const TextStyle(fontSize: 32)),
                      Text(e.name, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: () => _run(v.rejectSas),
                child: Text(l10n.deviceVerificationEmojiNoMatch),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: () => _run(v.acceptSas),
                child: Text(l10n.deviceVerificationEmojiMatch),
              ),
            ],
          ),
        ],
      );
    } else {
      body = Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          _centerText(l10n.deviceVerificationWaiting),
          TextButton(
            onPressed: () => _run(v.cancel),
            child: Text(l10n.commonCancel),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(l10n.deviceVerificationTitle)),
      body: Padding(padding: const EdgeInsets.all(16), child: body),
    );
  }
}

/// Per-contact exception: share keys with all of this contact's devices.
/// Not placed on any screen yet; add it to the contact profile to activate.
class KeyShareExceptionTile extends StatefulWidget {
  final String userId;

  const KeyShareExceptionTile({super.key, required this.userId});

  @override
  State<KeyShareExceptionTile> createState() => _KeyShareExceptionTileState();
}

class _KeyShareExceptionTileState extends State<KeyShareExceptionTile> {
  bool _on = false;

  @override
  void initState() {
    super.initState();
    KeySharingPolicy.exceptions().then((users) {
      if (mounted) setState(() => _on = users.contains(widget.userId));
    });
  }

  Future<void> _toggle(bool value) async {
    final client = Provider.of<Client>(context, listen: false);
    try {
      if (value) {
        await KeySharingPolicy.addException(client, widget.userId);
      } else {
        await KeySharingPolicy.removeException(client, widget.userId);
      }
      if (mounted) setState(() => _on = value);
    } catch (e) {
      debugPrint('[KeySharing] toggle failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      title: Text(context.l10n.deviceVerificationExceptionTitle),
      value: _on,
      onChanged: _toggle,
    );
  }
}
