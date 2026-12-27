/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Passcode-protected hotel settings.
 */
import 'dart:async';

import 'package:flauncher/flauncher_channel.dart';
import 'package:flauncher/models/app.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'amadi_bridge.dart';
import 'app_installer_page.dart';
import 'amadi_home.dart' show resolveDockApp;
import 'amadi_settings.dart';
import 'guest_service.dart';
import 'promo_service.dart';
import 'tv_list.dart';
import 'weather_service.dart';

final FLauncherChannel _channel = FLauncherChannel();

Future<bool> showPasscodeDialog(BuildContext context) async {
  final ok = await showDialog<bool>(context: context, builder: (_) => const _PasscodeDialog());
  return ok ?? false;
}

class _PasscodeDialog extends StatefulWidget {
  const _PasscodeDialog();
  @override
  State<_PasscodeDialog> createState() => _PasscodeDialogState();
}

class _PasscodeDialogState extends State<_PasscodeDialog> {
  String _entered = '';
  String? _error;

  void _add(String d) {
    if (_entered.length >= kSettingsPasscode.length) return;
    setState(() {
      _error = null;
      _entered += d;
    });
    if (_entered.length == kSettingsPasscode.length) {
      if (_entered == kSettingsPasscode) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _error = 'Wrong code';
          _entered = '';
        });
      }
    }
  }

  void _clear() => setState(() {
        _entered = '';
        _error = null;
      });

  static final Map<LogicalKeyboardKey, String> _digitKeys = {
    LogicalKeyboardKey.digit0: '0', LogicalKeyboardKey.digit1: '1', LogicalKeyboardKey.digit2: '2',
    LogicalKeyboardKey.digit3: '3', LogicalKeyboardKey.digit4: '4', LogicalKeyboardKey.digit5: '5',
    LogicalKeyboardKey.digit6: '6', LogicalKeyboardKey.digit7: '7', LogicalKeyboardKey.digit8: '8',
    LogicalKeyboardKey.digit9: '9', LogicalKeyboardKey.numpad0: '0', LogicalKeyboardKey.numpad1: '1',
    LogicalKeyboardKey.numpad2: '2', LogicalKeyboardKey.numpad3: '3', LogicalKeyboardKey.numpad4: '4',
    LogicalKeyboardKey.numpad5: '5', LogicalKeyboardKey.numpad6: '6', LogicalKeyboardKey.numpad7: '7',
    LogicalKeyboardKey.numpad8: '8', LogicalKeyboardKey.numpad9: '9',
  };

  @override
  Widget build(BuildContext context) {
    final keys = ['1', '2', '3', '4', '5', '6', '7', '8', '9', 'C', '0', '<'];
    return Focus(
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && _digitKeys.containsKey(event.logicalKey)) {
          _add(_digitKeys[event.logicalKey]!);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: AlertDialog(
        title: const Text('Staff settings'),
        content: SizedBox(
          width: 260,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < kSettingsPasscode.length; i++)
                  Container(
                    margin: const EdgeInsets.all(6),
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i < _entered.length ? Colors.white : Colors.transparent,
                      border: Border.all(color: Colors.white70),
                    ),
                  ),
              ],
            ),
            SizedBox(
              height: 20,
              child: Text(_error ?? '', style: const TextStyle(color: Color(0xFFF09595))),
            ),
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.8,
              children: [
                for (var i = 0; i < keys.length; i++)
                  OutlinedButton(
                    autofocus: i == 0,
                    onPressed: () {
                      final k = keys[i];
                      if (k == 'C') {
                        _clear();
                      } else if (k == '<') {
                        Navigator.of(context).pop(false);
                      } else {
                        _add(k);
                      }
                    },
                    child: Text(keys[i] == '<' ? 'Close' : keys[i], style: const TextStyle(fontSize: 18)),
                  ),
              ],
            ),
          ]),
        ),
      ),
    );
  }
}

class AmadiSettingsPage extends StatefulWidget {
  const AmadiSettingsPage({super.key, this.onShowWelcome});

  /// Plays the power-on welcome again (closes settings first).
  final VoidCallback? onShowWelcome;
  @override
  State<AmadiSettingsPage> createState() => _AmadiSettingsPageState();
}

class _AmadiSettingsPageState extends State<AmadiSettingsPage> with WidgetsBindingObserver {
  Map<String, dynamic> _owner = {};
  Map<String, String>? _net;
  Map<String, dynamic> _update = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadBootScreens();
    // The launcher sets this up by itself: show how far it is while the page is open.
    _bootTimer = Timer.periodic(const Duration(seconds: 3), (_) => _loadBootScreens());
    _loadOwner();
    _loadNetwork();
    _loadUpdate();
  }

  Future<void> _loadUpdate() async {
    final u = await AmadiBridge.updateStatus();
    if (mounted) setState(() => _update = u);
  }

  String _updateSummary() {
    final installed = _update['installed'] ?? 0;
    final latest = _update['latest'] ?? 0;
    final result = '${_update['result'] ?? ''}';
    final head = 'This TV: build $installed${latest is int && latest > 0 ? '  ·  latest released: $latest' : ''}';
    return result.isEmpty ? '$head\nNew builds install automatically when the TV is turned on. Press OK to check now.' : '$head\n$result. Press OK to check now.';
  }

  Future<void> _loadNetwork() async {
    setState(() => _net = null);
    final n = await AmadiBridge.networkInfo();
    if (mounted) setState(() => _net = n);
  }

  String _netValue(String key, {String empty = 'Unknown'}) {
    final n = _net;
    if (n == null) return 'Checking…';
    if (n['error'] != null) return n['error']!;
    final v = n[key] ?? '';
    return v.isEmpty ? empty : v;
  }

  String _connectedNetwork() {
    final n = _net;
    if (n == null) return 'Checking…';
    if (n['error'] != null) return n['error']!;
    final type = n['type'] ?? '';
    final ssid = n['ssid'] ?? '';
    if (type == 'Wi-Fi') return ssid.isEmpty ? 'Wi-Fi' : 'Wi-Fi: $ssid';
    if (type.startsWith('Ethernet') && ssid.isNotEmpty) return '$type  ·  Wi-Fi also on $ssid';
    return type.isEmpty ? 'Unknown' : type;
  }

  @override
  void dispose() {
    _bootTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    AmadiBridge.setSettingsHidden(true);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Android settings: hide it from guests again.
    if (state == AppLifecycleState.resumed) {
      AmadiBridge.setSettingsHidden(true);
      _loadOwner();
      _loadNetwork();
    }
  }

  String _bootScreens = '';
  Timer? _bootTimer;
  bool _bootRunning = false;

  Future<void> _loadBootScreens() async {
    final r = await AmadiBridge.bootScreens();
    if (mounted && !_bootRunning && r != _bootScreens) setState(() => _bootScreens = r);
  }

  Future<void> _loadOwner() async {
    final m = await AmadiBridge.ownerStatus();
    if (mounted) setState(() => _owner = m);
  }

  /// Unhides Android settings just long enough for staff to use it.
  Future<void> _openSystem(Future<void> Function() open) async {
    await AmadiBridge.setSettingsHidden(false);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await open();
  }

  Future<void> _editText(String title, String current, Future<void> Function(String) save,
      {bool obscure = false, TextInputType keyboard = TextInputType.text}) async {
    final controller = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: controller,
            autofocus: true,
            obscureText: obscure,
            keyboardType: keyboard,
            onSubmitted: (v) => Navigator.of(ctx).pop(v),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.of(ctx).pop(controller.text), child: const Text('Save')),
        ],
      ),
    );
    if (result != null) await save(result);
  }

  Future<void> _pickDockApp(DockSlot slot) async {
    final apps = context.read<AppsService>().applications;
    final settings = context.read<AmadiSettings>();
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('App for ${slot.label}'),
        content: SizedBox(
          width: 420,
          height: 420,
          child: ListView(children: [
            ListTile(
              autofocus: true,
              title: const Text('Detect automatically'),
              onTap: () => Navigator.of(ctx).pop(''),
            ),
            for (final App a in apps)
              ListTile(
                title: Text(a.name),
                subtitle: Text('${a.packageName}  ${a.version}'),
                onTap: () => Navigator.of(ctx).pop(a.packageName),
              ),
          ]),
        ),
      ),
    );
    if (picked == null) return;
    await settings.setDockPackage(slot.id, picked.isEmpty ? null : picked);
  }

  String _lastSignOut() {
    final ms = _owner['lastSignOut'];
    if (ms is! int || ms == 0) return 'not yet';
    return DateFormat('d MMM, h:mm a').format(DateTime.fromMillisecondsSinceEpoch(ms));
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
        child: Text(title, style: const TextStyle(color: Color(0xFF9FE1CB), fontSize: 16, fontWeight: FontWeight.w500)),
      );

  Widget _row(String title, String value, VoidCallback onTap, {bool autofocus = false}) => ListTile(
        autofocus: autofocus,
        title: Text(title),
        subtitle: value.isEmpty ? null : Text(value),
        trailing: const Icon(Icons.chevron_right),
        focusColor: Colors.white24,
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AmadiSettings>();
    final guests = context.watch<GuestService>();
    final apps = context.watch<AppsService>().applications;
    final last = guests.lastFetch;

    // Larger text so staff can read the settings from the bed or the doorway.
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
      child: Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(title: const Text('Hotel settings')),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 8),
        children: [
          _section('Guest checkout'),
          ListTile(
            autofocus: true,
            leading: const Icon(Icons.logout),
            title: const Text('Log guest out of all streaming apps'),
            subtitle: Text('YouTube, Apple TV, Prime Video and JioHotstar. Also happens automatically when the guest changes. Last: ${_lastSignOut()}'),
            focusColor: Colors.white24,
            onTap: () async {
              final ok = await AmadiBridge.signOutNow();
              await _loadOwner();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(ok
                    ? 'Signed out of all streaming apps'
                    : 'Could not sign out. Check that network debugging is on and allowed for this app.'),
              ));
            },
          ),
          if (widget.onShowWelcome != null)
            ListTile(
              leading: const Icon(Icons.waving_hand_outlined),
              title: const Text('Show welcome screen'),
              subtitle: const Text('Plays the power-on greeting again. Or press 0 four times on the home screen.'),
              focusColor: Colors.white24,
              onTap: widget.onShowWelcome,
            ),
          SwitchListTile(
            secondary: const Icon(Icons.campaign_outlined),
            title: const Text('Test promo'),
            subtitle: const Text('Shows a sample promo on this TV only. Turns off by itself after 30 minutes.'),
            value: context.watch<PromoService>().testing,
            onChanged: (on) => context.read<PromoService>().setTest(on),
          ),
          ValueListenableBuilder(
            valueListenable: AppInstallerPage.background,
            builder: (_, apps, __) => apps.isEmpty
                ? const SizedBox()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 24, 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Installing missing apps in the background', style: TextStyle(fontSize: 16)),
                      for (final a in apps) ...[
                        const SizedBox(height: 10),
                        Text(a.status == 'Waiting' ? '${a.label}: waiting' : (a.status.contains(a.label) ? a.status : '${a.label}: ${a.status}'),
                            maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: a.failed ? Colors.redAccent : Colors.white70)),
                        const SizedBox(height: 4),
                        LinearProgressIndicator(
                            value: a.progress, minHeight: 6, backgroundColor: Colors.white12, color: a.failed ? Colors.redAccent : Colors.white),
                      ],
                    ]),
                  ),
          ),
          ListTile(
            leading: const Icon(Icons.system_update_alt),
            title: const Text('Install / update apps'),
            subtitle: const Text('Downloads the dock apps from Google Drive if missing or out of date'),
            focusColor: Colors.white24,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AppInstallerPage())),
          ),
          // Not shown to staff: volume at power-on, quiet hours times, restaurant reminder, idle
          // turn-off and display zoom. Their values are in AmadiSettings.
          _section('This TV'),
          _row('Quiet hours volume limit', s.quietVolume.isEmpty ? 'Off' : s.quietVolume,
              () => _editText('Highest volume during quiet hours (empty = off)', s.quietVolume, s.setQuietVolume)),
          _row('Room number', s.roomNumber.isEmpty ? 'Not set' : s.roomNumber,
              () => _editText('Room number (also sets the TV name, e.g. 212 TV)', s.roomNumber, s.setRoomNumber)),
          _row(
            'Guest name',
            '${guests.guest?.display ?? 'No guest checked in'}  ·  ${guests.status}'
                '${last == null ? '' : '  ·  checked ${DateFormat('h:mm a').format(last)}'}',
            () => guests.refresh(),
          ),

          _section('Network'),
          _row('Connected network', _connectedNetwork(), _loadNetwork),
          _row('IP address', _netValue('ip', empty: 'None'), _loadNetwork),
          _row('Wi-Fi MAC address', _netValue('wifiMac'), _loadNetwork),
          _row('Ethernet MAC address', _netValue('ethMac', empty: 'None'), _loadNetwork),
          _row(
              'Send this TV to the sheet (TVs tab)',
              TvList.lastResult.isNotEmpty
                  ? TvList.lastResult
                  : (s.tvListSent.isNotEmpty ? 'Sent ${s.tvListSent.split('T').first}' : 'Not sent yet'), () async {
            await TvList.send(s);
            if (mounted) setState(() {});
          }),
          _row('Open Wi-Fi settings', '', () => _openSystem(() => _channel.openWifiSettings())),

          _section('Date and time'),
          _row('Open date and time settings', 'Time is set automatically from the internet when available',
              () => _openSystem(() => _channel.launchActivityFromAction('android.settings.DATE_SETTINGS'))),

          _section('System'),
          if (_bootScreens.isNotEmpty)
            _row('Start-up logo, animation and sound', '$_bootScreens\nDone by itself after every start. Seen from the next restart. Press OK to run it now.', () async {
              if (_bootRunning) return;
              _bootRunning = true;
              setState(() => _bootScreens = 'Working…');
              final r = await AmadiBridge.bootScreens(run: true);
              _bootRunning = false;
              if (mounted) setState(() => _bootScreens = r);
            }),
          _row('Open Android settings', '', () => _openSystem(() => _channel.openSettings())),
          // "Remove device owner" is deliberately not offered here: removing it can only be done over ADB.
          _section('About and updates'),
          _row('Amadi TV launcher', _updateSummary(), () async {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('Checking for a new build… the launcher restarts if it updates.')));
            final r = await AmadiBridge.updateNow();
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r)));
            _loadUpdate();
          }),
          const SizedBox(height: 24),
        ],
      ),
      ),
    );
  }
}
