import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cores.dart';
import 'profile.dart';

class Ikev2 {
  static const serviceName = 'BardiaVpnIKE';
  static const _firewallRule = 'BardiaVpnIKE';
  static const _legacyFirewallRule = 'BardiaVpn IKE';

  static final Set<Process> _activeCancelable = {};
  static bool _cancelled = false;
  static int _cancelGen = 0;
  static Completer<void> _cancelSignal = Completer<void>();

  static void _resetCancel() {
    _cancelled = false;
    _cancelGen++;
    _cancelSignal = Completer<void>();
  }

  static void _markCancelled() {
    _cancelled = true;
    for (final p in _activeCancelable.toList()) {
      try {
        p.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
    if (!_cancelSignal.isCompleted) _cancelSignal.complete();
  }

  static void _throwIfCancelled() {
    if (_cancelled) {
      throw TimeoutException(
          tr('اتصال لغو شد', 'Connection cancelled'));
    }
  }

  static Future<ProcessResult> _run(
    String exe,
    List<String> args, {
    Duration timeout = const Duration(seconds: 90),
    bool cancelable = false,
  }) async {
    if (cancelable) _throwIfCancelled();
    final workDir = Cores.dir.existsSync() ? Cores.dir.path : null;
    final proc = await Process.start(exe, args, workingDirectory: workDir);
    final out = BytesBuilder(copy: false);
    final err = BytesBuilder(copy: false);
    final outDone = proc.stdout.listen(out.add).asFuture<void>();
    final errDone = proc.stderr.listen(err.add).asFuture<void>();
    var cancelled = false;
    var timedOut = false;
    var finished = false;
    void kill() {
      if (finished) return;
      try {
        proc.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }

    final timer = Timer(timeout, () {
      timedOut = true;
      kill();
    });
    if (cancelable) {
      _activeCancelable.add(proc);
      _cancelSignal.future.then((_) {
        cancelled = true;
        kill();
      });
    }
    int code;
    try {
      code = await proc.exitCode;
    } finally {
      finished = true;
      timer.cancel();
      if (cancelable) _activeCancelable.remove(proc);
    }
    try {
      await Future.wait([outDone, errDone])
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
    if (cancelable && _cancelled) cancelled = true;
    if (cancelled) {
      throw TimeoutException(tr('اتصال لغو شد', 'Connection cancelled'));
    }
    if (timedOut) {
      throw TimeoutException(tr('سرور پاسخ نداد؛ اتصال لغو شد',
          'Server did not respond; connection cancelled'));
    }
    return ProcessResult(
      proc.pid,
      code,
      systemEncoding.decode(out.takeBytes()),
      systemEncoding.decode(err.takeBytes()),
    );
  }

  static Future<ProcessResult> _swanctl(List<String> args,
          {bool cancelable = false, Duration timeout = const Duration(seconds: 90)}) =>
      _run(Cores.path('swanctl.exe'), args,
          cancelable: cancelable, timeout: timeout);

  static Future<ProcessResult> _swanctlRetry(List<String> args,
      {bool cancelable = false,
      Duration timeout = const Duration(seconds: 90)}) async {
    var r = await _swanctl(args, cancelable: cancelable, timeout: timeout);
    for (var i = 0; i < 8 && r.exitCode != 0 && _viciNotReady(r); i++) {
      if (cancelable) _throwIfCancelled();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (cancelable) _throwIfCancelled();
      r = await _swanctl(args, cancelable: cancelable, timeout: timeout);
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

  static Future<void> _writeConfig(VpnProfile p, {String? vip}) async {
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

    final remoteBlock = StringBuffer()
      ..writeln('        remote {')
      ..writeln('            auth = pubkey');
    if (p.remoteId != null && p.remoteId!.isNotEmpty) {
      remoteBlock.writeln('            id = "${_escape(p.remoteId!)}"');
    }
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
      ..writeln('            auth = eap');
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
        '        encap = ${p.port == 4500 ? 'yes' : 'no'}\n'
        '        dpd_delay = 30s\n'
        '        vips = 0.0.0.0, ::\n'
        '\n'
        '${localBlock.toString()}\n'
        '\n'
        '${remoteBlock.toString()}\n'
        '        children {\n'
        '            net {\n'
        '${vip != null ? '                local_ts = ${vip.split('.').take(2).join('.')}.0.0/16\n' : ''}'
        '                remote_ts = $ts\n'
        '                esp_proposals = aes256-sha256, aes128-sha256\n'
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
      await _run('icacls.exe', [
        confFile.path,
        '/inheritance:r',
        '/grant:r',
        '*S-1-5-32-544:F',
        '*S-1-5-18:F',
      ], timeout: const Duration(seconds: 30));
    } catch (_) {}
  }

  static Future<bool> _waitForState(String want,
      {int seconds = 10,
      String service = serviceName,
      bool cancelable = false}) async {
    final deadline = DateTime.now().add(Duration(seconds: seconds));
    var delayMs = 250;
    while (true) {
      if (cancelable) _throwIfCancelled();
      final r =
          await _run('sc.exe', ['query', service], cancelable: cancelable);
      if (r.exitCode != 0) return false;
      if (r.stdout.toString().contains(want)) return true;
      if (!DateTime.now().isBefore(deadline)) return false;
      await Future<void>.delayed(Duration(milliseconds: delayMs));
      if (delayMs < 500) delayMs += 50;
    }
  }

  static const _windowsIke = 'IKEEXT';

  static const _windowsIkeDependents = ['PolicyAgent'];

  static bool _stoppedWindowsIke = false;

  static File get _windowsIkeMarker =>
      File(Cores.path('ikeext-stopped-by-bardia.txt'));

  static Future<bool> _isRunning(String service) async {
    try {
      final q = await _run('sc.exe', ['query', service],
          timeout: const Duration(seconds: 10));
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
      if (!await isConnected()) {
        await _setBlockIpv6(false);
        await _removeVipAlias();
      }
      if (!_windowsIkeMarker.existsSync()) return;
      if (await isConnected()) return;
      await _run('sc.exe', ['stop', serviceName]);
      await _waitForState('STOPPED', seconds: 5);
      await _restoreWindowsIke();
    } catch (_) {}
  }

  static Future<void> _ensureService() async {
    _throwIfCancelled();
    var query = await _run('sc.exe', ['query', serviceName], cancelable: true);
    if (query.exitCode == 0) {

      final qc = await _run('sc.exe', ['qc', serviceName], cancelable: true);
      if (!qc.stdout
          .toString()
          .toLowerCase()
          .contains(Cores.path('charon-svc.exe').toLowerCase())) {
        await _run('sc.exe', ['stop', serviceName], cancelable: true);
        await _waitForState('STOPPED', seconds: 5, cancelable: true);
        await _run('sc.exe', ['delete', serviceName], cancelable: true);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        _throwIfCancelled();
        query =
            await _run('sc.exe', ['query', serviceName], cancelable: true);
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
      ], cancelable: true);
      if (create.exitCode != 0) {
        throw Exception(
            tr('نصب سرویس ناموفق بود (احتمالاً نیاز به Run as Administrator):\n${create.stdout}\n${create.stderr}', 'Service install failed (probably needs Run as Administrator):\n${create.stdout}\n${create.stderr}'));
      }
    }
    _throwIfCancelled();
    await _ensureFirewallRule();
    _throwIfCancelled();
    await _stopWindowsIke();
    _throwIfCancelled();

    await _run('sc.exe', ['stop', serviceName], cancelable: true);
    await _waitForState('STOPPED', cancelable: true);
    _throwIfCancelled();
    var start =
        await _run('sc.exe', ['start', serviceName], cancelable: true);
    if (!await _waitForState('RUNNING', seconds: 20, cancelable: true)) {
      final q =
          await _run('sc.exe', ['queryex', serviceName], cancelable: true);
      final pid = RegExp(r'PID\s*:\s*(\d+)').firstMatch(q.stdout.toString());
      if (pid != null && pid.group(1) != '0') {
        await _run('taskkill.exe', ['/F', '/PID', pid.group(1)!],
            cancelable: true);
      }
      await _waitForState('STOPPED', seconds: 10, cancelable: true);
      _throwIfCancelled();
      start =
          await _run('sc.exe', ['start', serviceName], cancelable: true);
      if (!await _waitForState('RUNNING', seconds: 20, cancelable: true)) {
        throw Exception(
            tr('سرویس IKE شروع نشد:\n${start.stdout}\n${start.stderr}', 'IKE service did not start:\n${start.stdout}\n${start.stderr}'));
      }
    }
  }

  static Future<void> _ensureFirewallRule() async {
    try {
      for (final name in [_firewallRule, _legacyFirewallRule]) {
        await _run('netsh.exe', [
          'advfirewall', 'firewall', 'delete', 'rule', 'name=$name',
        ], cancelable: true, timeout: const Duration(seconds: 30));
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
        ], cancelable: true, timeout: const Duration(seconds: 30));
      }
    } catch (_) {}
  }

  static const _blockIpv6Rule = 'BardiaVpnBlockIPv6';

  static File get _ipv6Marker => File(Cores.path('ipv6-disabled.txt'));
  static File get _ipv6Log => File(Cores.path('ipv6-block.log'));

  static Future<String> _ps(String cmd) async {
    final r = await _run('powershell.exe', ['-NoProfile', '-Command', cmd],
        timeout: const Duration(seconds: 30));
    return '${r.stdout}${r.stderr}'.trim();
  }

  static Future<void> _setBlockIpv6(bool enable) async {
    final log = StringBuffer();
    try {
      if (enable) {
        final out = await _ps(
            "Remove-NetFirewallRule -DisplayName '$_blockIpv6Rule' -ErrorAction SilentlyContinue; "
            "try { New-NetFirewallRule -DisplayName '$_blockIpv6Rule' -Direction Outbound "
            "-Action Block -RemoteAddress '::/1','8000::/1' -Profile Any -ErrorAction Stop | Out-Null } "
            "catch { Write-Output (\"rule-error: \$(\$_.Exception.Message)\"); }; "
            "Get-NetAdapter | Where-Object { \$_.Status -eq 'Up' } | ForEach-Object { "
            "\$b = Get-NetAdapterBinding -Name \$_.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue; "
            "if (\$b -and \$b.Enabled) { Write-Output (\"ADAPTER:\" + \$_.Name) } }");
        final names = out
            .split('\n')
            .map((s) => s.trim())
            .where((s) => s.startsWith('ADAPTER:'))
            .map((s) => s.substring('ADAPTER:'.length).trim())
            .where((s) => s.isNotEmpty)
            .toList();
        for (final line in out.split('\n')) {
          final t = line.trim();
          if (t.isNotEmpty && !t.startsWith('ADAPTER:')) log.writeln(t);
        }
        if (names.isNotEmpty) {
          await _ipv6Marker.writeAsString(names.join('\n'));
          final quoted =
              names.map((n) => "'${n.replaceAll("'", "''")}'").join(',');
          log.writeln(await _ps(
              "foreach (\$n in @($quoted)) { try { "
              "Disable-NetAdapterBinding -Name \$n -ComponentID ms_tcpip6 -ErrorAction Stop; "
              "Write-Output \"disable \$n: ok\" } catch { "
              "Write-Output \"disable \$n: \$(\$_.Exception.Message)\" } }"));
        }
      } else {
        final names = _ipv6Marker.existsSync()
            ? (await _ipv6Marker.readAsString())
                .split('\n')
                .map((s) => s.trim())
                .where((s) => s.isNotEmpty)
                .toList()
            : <String>[];
        final quoted =
            names.map((n) => "'${n.replaceAll("'", "''")}'").join(',');
        final restore = names.isEmpty
            ? ''
            : " foreach (\$n in @($quoted)) { "
                "Enable-NetAdapterBinding -Name \$n -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue }";
        log.writeln(await _ps(
            "Remove-NetFirewallRule -DisplayName '$_blockIpv6Rule' -ErrorAction SilentlyContinue;$restore"));
        if (_ipv6Marker.existsSync()) {
          try {
            await _ipv6Marker.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      log.writeln('error: $e');
    }
    try {
      await _ipv6Log.writeAsString(log.toString());
    } catch (_) {}
  }

  static File get _vipMarker => File(Cores.path('vip-alias.txt'));

  static int _logStart = 0;

  static Future<String?> _readVipFromLog() async {
    try {
      final log = File(Cores.path('charon.log'));
      if (!log.existsSync()) return null;
      final len = await log.length();
      final start = _logStart <= len ? _logStart : 0;
      final raf = await log.open();
      await raf.setPosition(start);
      final text =
          utf8.decode(await raf.read(len - start), allowMalformed: true);
      await raf.close();
      final matches = RegExp(r'installing new virtual IP (\d+\.\d+\.\d+\.\d+)')
          .allMatches(text)
          .toList();
      if (matches.isEmpty) return null;
      return matches.last.group(1);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _powershell(String command) async {
    try {
      await _run('powershell.exe', ['-NoProfile', '-Command', command],
          timeout: const Duration(seconds: 30));
    } catch (_) {}
  }

  static Future<void> _addVipAlias(String vip) async {
    await _removeVipAlias();
    final r = await _run('powershell.exe', [
      '-NoProfile',
      '-Command',
      "\$idx = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Where-Object { \$_.NextHop -ne '0.0.0.0' } | Sort-Object RouteMetric | Select-Object -First 1).InterfaceIndex; "
          "\$phys = (Get-NetIPAddress -InterfaceIndex \$idx -AddressFamily IPv4 | Where-Object { \$_.IPAddress -ne '$vip' -and \$_.PrefixOrigin -ne 'WellKnown' -and \$_.PrefixLength -ne 32 } | Sort-Object { if (\$_.PrefixOrigin -eq 'Dhcp') { 0 } else { 1 } } | Select-Object -First 1).IPAddress; "
          "Add-Type -Namespace Bardia -Name Ip -MemberDefinition '[DllImport(\"iphlpapi.dll\")] public static extern uint AddIPAddress(uint addr, uint mask, uint ifIndex, out uint ctx, out uint inst); [DllImport(\"iphlpapi.dll\")] public static extern uint DeleteIPAddress(uint ctx);'; "
          "\$b = [System.Net.IPAddress]::Parse('$vip').GetAddressBytes(); \$a = [BitConverter]::ToUInt32(\$b, 0); "
          "\$ctx = 0; \$inst = 0; \$rc = [Bardia.Ip]::AddIPAddress(\$a, 4294967295, \$idx, [ref]\$ctx, [ref]\$inst); "
          "\$dns = ((Get-DnsClientServerAddress -InterfaceIndex \$idx -AddressFamily IPv4).ServerAddresses -join ','); "
          "\$static = \$false; if (\$phys) { \$static = ((Get-NetIPAddress -IPAddress \$phys | Select-Object -First 1).PrefixOrigin -ne 'Dhcp') }; "
          "Set-DnsClientServerAddress -InterfaceIndex \$idx -ServerAddresses 1.1.1.1,8.8.8.8; "
          "Write-Output \"\$ctx|\$phys|\$rc|\$(if (\$static) { \$dns } else { '' })\"",
    ], timeout: const Duration(seconds: 30));
    try {
      await _vipMarker.writeAsString('$vip|${r.stdout.toString().trim()}');
    } catch (_) {}
  }

  static Future<void> _removeVipAlias() async {
    try {
      if (!_vipMarker.existsSync()) return;
      final parts = (await _vipMarker.readAsString()).trim().split('|');
      final vip = parts.isNotEmpty ? parts[0] : '';
      final ctx = parts.length > 1 ? parts[1] : '0';
      final phys = parts.length > 2 ? parts[2] : '';
      final dns = parts.length > 4 ? parts[4] : '';
      final dnsCmd = dns.isNotEmpty
          ? "Set-DnsClientServerAddress -InterfaceIndex \$idx -ServerAddresses ${dns.split(',').map((d) => "'$d'").join(',')}"
          : "Set-DnsClientServerAddress -InterfaceIndex \$idx -ResetServerAddresses";
      if (vip.isNotEmpty) {
        await _powershell(
            "\$idx = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Where-Object { \$_.NextHop -ne '0.0.0.0' } | Sort-Object RouteMetric | Select-Object -First 1).InterfaceIndex; "
            "Add-Type -Namespace Bardia -Name Ip -MemberDefinition '[DllImport(\"iphlpapi.dll\")] public static extern uint DeleteIPAddress(uint ctx);'; "
            "if ($ctx -ne 0) { [Bardia.Ip]::DeleteIPAddress($ctx) | Out-Null }; "
            "Remove-NetIPAddress -IPAddress $vip -Confirm:\$false -ErrorAction SilentlyContinue; "
            "${phys.isNotEmpty ? "Set-NetIPAddress -IPAddress $phys -SkipAsSource \$false -ErrorAction SilentlyContinue; " : ''}"
            "$dnsCmd");
      }
      await _vipMarker.delete();
    } catch (_) {}
  }

  static Future<void> _forceVipSource() async {
    try {
      if (!_vipMarker.existsSync()) return;
      final parts = (await _vipMarker.readAsString()).trim().split('|');
      final phys = parts.length > 2 ? parts[2] : '';
      if (phys.isEmpty) return;
      await _powershell(
          "Set-NetIPAddress -IPAddress $phys -SkipAsSource \$true -ErrorAction SilentlyContinue");
    } catch (_) {}
  }

  static Future<void> cancelConnect() async {
    final gen = _cancelGen;
    _markCancelled();
    if (gen != _cancelGen) return;
    try {
      await _swanctl(['--terminate', '--ike', 'bardia'],
          timeout: const Duration(seconds: 2));
    } catch (_) {}
  }

  static Future<void> connect(VpnProfile p) async {
    _resetCancel();
    try {
      await Cores.ensureExtracted();
      _throwIfCancelled();
      await _removeVipAlias();
      _throwIfCancelled();
      await _writeConfig(p);
      _throwIfCancelled();
      await _ensureService();
      _throwIfCancelled();
      final lf = File(Cores.path('charon.log'));
      _logStart = lf.existsSync() ? lf.lengthSync() : 0;
      var r =
          await _swanctlRetry(['--load-creds', '--noprompt'], cancelable: true);
      if (r.exitCode != 0) {
        throw Exception('load-creds: ${r.stdout} ${r.stderr}');
      }
      _throwIfCancelled();
      r = await _swanctlRetry(['--load-conns'], cancelable: true);
      if (r.exitCode != 0) {
        throw Exception('load-conns: ${r.stdout} ${r.stderr}');
      }
      _throwIfCancelled();
      r = await _swanctlRetry(['--initiate', '--child', 'net'],
          cancelable: true);
      String? triedVip;
      for (var attempt = 0;
          r.exitCode != 0 && attempt < 10 && !_cancelled;
          attempt++) {
        _throwIfCancelled();
        final vip = await _readVipFromLog();
        if (vip == null) break;
        if (vip != triedVip) {
          triedVip = vip;
          await _addVipAlias(vip);
          await _writeConfig(p, vip: vip);
        }
        _throwIfCancelled();
        try {
          await _swanctl(['--terminate', '--ike', 'bardia'],
              cancelable: true);
        } catch (_) {}
        _throwIfCancelled();
        await Future<void>.delayed(const Duration(seconds: 1));
        _throwIfCancelled();
        await _swanctlRetry(['--load-creds', '--noprompt'], cancelable: true);
        await _swanctlRetry(['--load-conns'], cancelable: true);
        _throwIfCancelled();
        r = await _swanctlRetry(['--initiate', '--child', 'net'],
            cancelable: true);
      }
      _throwIfCancelled();
      if (r.exitCode != 0) {
        final lines = '${r.stdout}\n${r.stderr}'
            .split('\n')
            .map((e) => e.trim())
            .where((e) =>
                e.contains('AUTH_FAILED') ||
                e.contains('no MD4') ||
                e.contains('certificate') ||
                e.contains('failed') ||
                e.contains('no acceptable'))
            .toList();
        final detail = lines.isEmpty ? '' : '\n${lines.last}';
        throw Exception(tr(
            'اتصال ناموفق بود.$detail\nجزئیات در لاگ برنامه است.',
            'Connection failed.$detail\nDetails are in the app log.'));
      }
      _throwIfCancelled();
      final actualVip = await _readVipFromLog();
      if (actualVip != null && actualVip != triedVip) {
        await _addVipAlias(actualVip);
      }
      _throwIfCancelled();
      final sas =
          await _swanctl(['--list-sas'], cancelable: true);
      if (!sas.stdout.toString().contains('ESTABLISHED')) {
        throw Exception(tr('اتصال برقرار نشد. جزئیات در لاگ برنامه است.',
            'Connection was not established. Details are in the app log.'));
      }
      await _forceVipSource();
      _throwIfCancelled();
      await _setBlockIpv6(true);
      _throwIfCancelled();
    } catch (_) {
      await disconnect();
      rethrow;
    }
  }

  static Future<void> disconnect() async {
    await Future.wait([
      _setBlockIpv6(false),
      _removeVipAlias(),
      () async {
        try {
          await _swanctl(['--terminate', '--ike', 'bardia'],
              timeout: const Duration(seconds: 10));
        } catch (_) {}
      }(),
    ]);
    try {
      await _run('sc.exe', ['stop', serviceName],
          timeout: const Duration(seconds: 15));
    } catch (_) {}
    await Future.wait([
      _waitForState('STOPPED', seconds: 3),
      _restoreWindowsIke(),
    ]);
  }

  static Future<bool> isConnected() async {
    try {
      final r = await _swanctl(['--list-sas'],
          timeout: const Duration(seconds: 10));
      return r.stdout.toString().contains('ESTABLISHED');
    } catch (_) {
      return false;
    }
  }
}
