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

  /// charon-svc needs a moment after "RUNNING" before the vici socket
  /// accepts connections. Retry only when swanctl could not reach the
  /// daemon, so real errors (bad config, auth failure) fail immediately.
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
      ..writeln('            id = ${_escape(remoteId)}');
    if (hasCert) {
      remoteBlock.writeln('            cacerts = ca.pem');
    }
    remoteBlock.writeln('        }');

    final portLine =
        p.port != null ? '        remote_port = ${p.port}\n' : '';
    final ts = p.blockIpv6 ? '0.0.0.0/0' : '0.0.0.0/0, ::/0';

    // IDi must be the username, not the LAN IP charon falls back to
    // when no local id is configured; servers reject that outright.
    // An empty id line is a config error, so omit both when unset.
    final username = p.username ?? '';
    final localBlock = StringBuffer()
      ..writeln('        local {')
      ..writeln('            auth = eap-mschapv2');
    if (username.isNotEmpty) {
      localBlock
        ..writeln('            id = ${_escape(username)}')
        ..writeln('            eap_id = ${_escape(username)}');
    }
    localBlock.writeln('        }');

    final conf = 'connections {\n'
        '    bardia {\n'
        '        remote_addrs = ${_escape(p.gateway ?? '')}\n'
        '$portLine'
        '        version = 2\n'
        '        mobike = yes\n'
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
        '        id = ${_escape(p.username ?? '')}\n'
        '        secret = "${_escape(p.password ?? '')}"\n'
        '    }\n'
        '}\n';

    await File('${Cores.dir.path}\\swanctl\\swanctl.conf')
        .writeAsString(conf);
  }

  /// Polls `sc query` until the service reaches [want] (e.g. STOPPED,
  /// RUNNING). `sc stop` returns before the service has really stopped,
  /// and starting a service that is still STOP_PENDING fails.
  static Future<bool> _waitForState(String want,
      {int seconds = 10, String service = serviceName}) async {
    for (var i = 0; i < seconds * 2; i++) {
      final r = await _run('sc.exe', ['query', service]);
      // Service does not exist; waiting will not change that.
      if (r.exitCode != 0) return false;
      if (r.stdout.toString().contains(want)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  static const _windowsIke = 'IKEEXT';

  /// Services that depend on IKEEXT and may have to stop with it.
  static const _windowsIkeDependents = ['PolicyAgent'];

  static bool _stoppedWindowsIke = false;

  /// Marker left on disk while IKEEXT is stopped by us, listing the
  /// dependent services that were running. The in-memory flag alone
  /// is lost when the app is closed or crashes while connected, and
  /// IKEEXT would stay stopped; the marker lets the next launch
  /// restore it (see [restoreWindowsIkeIfNeeded]).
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

  /// The built-in Windows IPsec service (IKEEXT) also listens on
  /// UDP 4500. With two sockets on the same port Windows can hand the
  /// server's reply to IKEEXT instead of charon, so IKE_SA_INIT is
  /// retransmitted until it gives up. Stop it while we are connected
  /// and restore it on disconnect.
  static Future<void> _stopWindowsIke() async {
    try {
      if (!await _isRunning(_windowsIke)) {
        // Already stopped. If our marker is there, we stopped it in
        // an earlier session; keep responsibility for restoring it.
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
        // sc stop refuses while a dependent service is running;
        // net stop /y stops the dependents along with it.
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
          // Keep the marker so the next launch retries the restore.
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

  /// Called at app startup: if a previous session stopped IKEEXT and
  /// never restored it (app closed or crashed while connected), put
  /// things back — unless the tunnel is somehow still up.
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
    final query = await _run('sc.exe', ['query', serviceName]);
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
            'نصب سرویس ناموفق بود (احتمالاً نیاز به Run as Administrator):\n${create.stdout}\n${create.stderr}');
      }
    }
    await _ensureFirewallRule();
    await _stopWindowsIke();

    // Restart so the daemon re-reads strongswan.conf and swanctl.conf;
    // a service left running from an older build keeps the old config.
    await _run('sc.exe', ['stop', serviceName]);
    await _waitForState('STOPPED');
    final start = await _run('sc.exe', ['start', serviceName]);
    if (!await _waitForState('RUNNING')) {
      throw Exception(
          'سرویس IKE شروع نشد:\n${start.stdout}\n${start.stderr}');
    }
  }

  /// Allow charon-svc.exe through Windows Firewall; without this the
  /// IKE UDP packets can be silently dropped and the server never
  /// answers. Delete first so repeated connects do not pile up rules.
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
        throw Exception('اتصال ناموفق بود:\n${r.stdout}\n${r.stderr}');
      }
    } catch (_) {
      // A failed connect must not leave charon running or IKEEXT
      // stopped behind it.
      await disconnect();
      rethrow;
    }
  }

  static Future<void> disconnect() async {
    try {
      await _swanctl(['--terminate', '--ike', 'bardia']);
    } catch (_) {}
    try {
      await _run('sc.exe', ['stop', serviceName]);
      // So an immediate reconnect does not race a STOP_PENDING service.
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
