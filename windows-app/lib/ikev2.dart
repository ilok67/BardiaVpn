import 'dart:io';

import 'cores.dart';
import 'profile.dart';

class Ikev2 {
  static const serviceName = 'BardiaVpnIKE';
  static const _firewallRule = 'BardiaVpnIKE';
  static const _legacyFirewallRule = 'BardiaVpn IKE';

  static Future<ProcessResult> _run(String exe, List<String> args) {
    return Process.run(exe, args, workingDirectory: Cores.dir.path);
  }

  static Future<ProcessResult> _swanctl(List<String> args) =>
      _run(Cores.path('swanctl.exe'), args);

  
  static Future<ProcessResult> _swanctlRetry(List<String> args) async {
    var r = await _swanctl(args);
    for (var i = 0; i < 8 && r.exitCode != 0 && _viciNotReady(r); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      r = await _swanctl(args);
    }
    return r;
  }

  static bool _viciNotReady(ProcessResult r) {
    final t = '${r.stdout} ${r.stderr}'.toLowerCase();
    return t.contains('connecting to');
  }

  static String _escape(String s) => s
      .replaceAll('\\', '\\\\')
      .replaceAll('"', '\\"')
      .replaceAll('\n', '\\n')
      .replaceAll('\r', '\\r');

  static String _pem(String base64Der) {
    final clean = base64Der.replaceAll(RegExp(r'\s'), '');
    final lines = <String>[];
    for (var i = 0; i < clean.length; i += 64) {
      lines.add(clean.substring(
          i, i + 64 > clean.length ? clean.length : i + 64));
    }
    return '-----BEGIN CERTIFICATE-----\n${lines.join('\n')}\n-----END CERTIFICATE-----\n';
  }

  static Future<void> _writeConfig(VpnProfile p) async {
    final caDir = Directory('${Cores.dir.path}\\swanctl\\x509ca');
    if (!caDir.existsSync()) caDir.createSync(recursive: true);

    final hasCert = p.certBase64 != null && p.certBase64!.isNotEmpty;
    if (hasCert) {
      await File('${caDir.path}\\ca.pem').writeAsString(_pem(p.certBase64!));
    } else {
      final caFile = File('${caDir.path}\\ca.pem');
      if (caFile.existsSync()) {
        try {
          caFile.deleteSync();
        } catch (_) {}
      }
    }

    final remoteId = (p.remoteId != null && p.remoteId!.isNotEmpty)
        ? p.remoteId!
        : (p.gateway ?? '');

    final remoteBlock = StringBuffer()
      ..writeln('        remote {')
      ..writeln('            auth = pubkey')
      ..writeln('            id = "${_escape(remoteId)}"');
    if (hasCert) {
      remoteBlock.writeln('            cacerts = ca.pem');
    }
    remoteBlock.writeln('        }');

    final portLine =
        p.port != null ? '        remote_port = ${p.port}\n' : '';
    final ts = p.blockIpv6 ? '0.0.0.0/0' : '0.0.0.0/0, ::/0';

    final username = p.username ?? '';
    final localBlock = StringBuffer()
      ..writeln('        local {')
      ..writeln('            auth = eap-mschapv2');
    if (username.isNotEmpty) {
      localBlock
        ..writeln('            id = "${_escape(username)}"')
        ..writeln('            eap_id = "${_escape(username)}"');
    }
    localBlock.writeln('        }');

    final conf = 'connections {\n'
        '    bardia {\n'
        '        remote_addrs = "${_escape(p.gateway ?? '')}"\n'
        '$portLine'
        '        version = 2\n'
        '        mobike = yes\n'
        '        dpd_delay = 30s\n'
        '        vips = 0.0.0.0, ::\n'
        '\n'
        '${localBlock.toString()}\n'
        '\n'
        '${remoteBlock.toString()}\n'
        '        children {\n'
        '            net {\n'
        '                remote_ts = $ts\n'
        '                start_action = none\n'
        '                dpd_action = restart\n'
        '            }\n'
        '        }\n'
        '    }\n'
        '}\n'
        '\n'
        'secrets {\n'
        '    eap {\n'
        '        id = "${_escape(p.username ?? '')}"\n'
        '        secret = "${_escape(p.password ?? '')}"\n'
        '    }\n'
        '}\n';

    final confFile = File('${Cores.dir.path}\\swanctl\\swanctl.conf');
    await confFile.writeAsString(conf);
    try {
      await Process.run('icacls.exe', [
        confFile.path,
        '/inheritance:r',
        '/grant:r',
        '*S-1-5-32-544:F', // Administrators
        '*S-1-5-18:F', // SYSTEM
      ]);
    } catch (_) {}
  }

  static Future<bool> _waitForState(String want,
      {int seconds = 10, String service = serviceName}) async {
    for (var i = 0; i < seconds * 2; i++) {
      final r = await _run('sc.exe', ['query', service]);
      if (r.exitCode != 0) return false;
      if (r.stdout.toString().contains(want)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  static const _windowsIke = 'IKEEXT';

  static const _windowsIkeDependents = ['PolicyAgent'];

  static bool _stoppedWindowsIke = false;

  static File get _windowsIkeMarker =>
      File(Cores.path('ikeext-stopped-by-bardia.txt'));

  static Future<bool> _isRunning(String service) async {
    try {
      final q = await _run('sc.exe', ['query', service]);
      return q.stdout.toString().contains('RUNNING');
    } catch (_) {
      return false;
    }
  }

  static Future<void> _stopWindowsIke() async {
    try {
      if (!await _isRunning(_windowsIke)) {
        if (_windowsIkeMarker.existsSync()) _stoppedWindowsIke = true;
        return;
      }
      final dependents = <String>[];
      for (final dep in _windowsIkeDependents) {
        if (await _isRunning(dep)) dependents.add(dep);
      }
      await _run('sc.exe', ['stop', _windowsIke]);
      var stopped =
          await _waitForState('STOPPED', seconds: 5, service: _windowsIke);
      if (!stopped) {
        await _run('net.exe', ['stop', _windowsIke, '/y']);
        stopped =
            await _waitForState('STOPPED', seconds: 5, service: _windowsIke);
      }
      if (stopped) {
        _stoppedWindowsIke = true;
        try {
          await _windowsIkeMarker.writeAsString(dependents.join('\n'));
        } catch (_) {}
      }
    } catch (_) {}
  }

  static Future<void> _restoreWindowsIke() async {
    if (!_stoppedWindowsIke && !_windowsIkeMarker.existsSync()) return;
    try {
      var dependents = <String>[];
      try {
        dependents = (await _windowsIkeMarker.readAsString())
            .split('\n')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
      } catch (_) {}
      if (!await _isRunning(_windowsIke)) {
        await _run('sc.exe', ['start', _windowsIke]);
        if (!await _waitForState('RUNNING', service: _windowsIke)) {
          return;
        }
      }
      for (final dep in dependents) {
        if (!await _isRunning(dep)) {
          await _run('sc.exe', ['start', dep]);
        }
      }
      _stoppedWindowsIke = false;
      try {
        await _windowsIkeMarker.delete();
      } catch (_) {}
    } catch (_) {}
  }

  static Future<void> restoreWindowsIkeIfNeeded() async {
    try {
      if (!_windowsIkeMarker.existsSync()) return;
      if (await isConnected()) return;
      await _run('sc.exe', ['stop', serviceName]);
      await _waitForState('STOPPED', seconds: 5);
      await _restoreWindowsIke();
    } catch (_) {}
  }

  static Future<void> _ensureService() async {
    var query = await _run('sc.exe', ['query', serviceName]);
    if (query.exitCode == 0) {
      // If the cores folder moved, the installed service still
      // points at the old charon-svc.exe; recreate it.
      final qc = await _run('sc.exe', ['qc', serviceName]);
      if (!qc.stdout
          .toString()
          .toLowerCase()
          .contains(Cores.path('charon-svc.exe').toLowerCase())) {
        await _run('sc.exe', ['stop', serviceName]);
        await _waitForState('STOPPED', seconds: 5);
        await _run('sc.exe', ['delete', serviceName]);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        query = await _run('sc.exe', ['query', serviceName]);
      }
    }
    if (query.exitCode != 0) {
      final create = await _run('sc.exe', [
        'create',
        serviceName,
        'binPath=',
        Cores.path('charon-svc.exe'),
        'start=',
        'demand',
        'DisplayName=',
        'BardiaVpn IKE service',
      ]);
      if (create.exitCode != 0) {
        throw Exception(
            tr('نصب سرویس ناموفق بود (احتمالاً نیاز به Run as Administrator):\n${create.stdout}\n${create.stderr}', 'Service install failed (probably needs Run as Administrator):\n${create.stdout}\n${create.stderr}'));
      }
    }
    await _ensureFirewallRule();
    await _stopWindowsIke();

    await _run('sc.exe', ['stop', serviceName]);
    await _waitForState('STOPPED');
    final start = await _run('sc.exe', ['start', serviceName]);
    if (!await _waitForState('RUNNING')) {
      throw Exception(
          tr('سرویس IKE شروع نشد:\n${start.stdout}\n${start.stderr}', 'IKE service did not start:\n${start.stdout}\n${start.stderr}'));
    }
  }

  static Future<void> _ensureFirewallRule() async {
    try {
      for (final name in [_firewallRule, _legacyFirewallRule]) {
        await _run('netsh.exe', [
          'advfirewall', 'firewall', 'delete', 'rule', 'name=$name',
        ]);
      }
      for (final dir in ['in', 'out']) {
        await _run('netsh.exe', [
          'advfirewall', 'firewall', 'add', 'rule',
          'name=$_firewallRule',
          'dir=$dir',
          'action=allow',
          'program=${Cores.path('charon-svc.exe')}',
          'enable=yes',
          'profile=any',
        ]);
      }
    } catch (_) {}
  }

  static const _blockIpv6Rule = 'BardiaVpnBlockIPv6';

  // Android blocks IPv6 in the OS when block-ipv6 is on. On Windows
  // merely leaving ::/0 out of remote_ts would let IPv6 go direct
  // with the real address, so block outbound IPv6 while connected.
  static Future<void> _setBlockIpv6(bool enable) async {
    try {
      await Process.run('powershell.exe', [
        '-NoProfile',
        '-Command',
        "Remove-NetFirewallRule -DisplayName '$_blockIpv6Rule' -ErrorAction SilentlyContinue",
      ]);
      if (enable) {
        await Process.run('powershell.exe', [
          '-NoProfile',
          '-Command',
          "New-NetFirewallRule -DisplayName '$_blockIpv6Rule' -Direction Outbound -Action Block -RemoteAddress '::/0' -Profile Any | Out-Null",
        ]);
      }
    } catch (_) {}
  }

  static Future<void> connect(VpnProfile p) async {
    try {
      await Cores.ensureExtracted();
      await _writeConfig(p);
      await _ensureService();
      var r = await _swanctlRetry(['--load-creds', '--noprompt']);
      if (r.exitCode != 0) {
        throw Exception('load-creds: ${r.stdout} ${r.stderr}');
      }
      r = await _swanctlRetry(['--load-conns']);
      if (r.exitCode != 0) {
        throw Exception('load-conns: ${r.stdout} ${r.stderr}');
      }
      r = await _swanctlRetry(['--initiate', '--child', 'net']);
      if (r.exitCode != 0) {
        throw Exception(tr('اتصال ناموفق بود:\n${r.stdout}\n${r.stderr}', 'Connection failed:\n${r.stdout}\n${r.stderr}'));
      }
      await _setBlockIpv6(p.blockIpv6);
    } catch (_) {
      await disconnect();
      rethrow;
    }
  }

  static Future<void> disconnect() async {
    await _setBlockIpv6(false);
    try {
      await _swanctl(['--terminate', '--ike', 'bardia']);
    } catch (_) {}
    try {
      await _run('sc.exe', ['stop', serviceName]);
      await _waitForState('STOPPED', seconds: 5);
    } catch (_) {}
    await _restoreWindowsIke();
  }

  static Future<bool> isConnected() async {
    try {
      final r = await _swanctl(['--list-sas']);
      return r.stdout.toString().contains('ESTABLISHED');
    } catch (_) {
      return false;
    }
  }
}
