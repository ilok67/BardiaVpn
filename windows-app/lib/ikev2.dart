import 'dart:io';

import 'cores.dart';
import 'profile.dart';

class Ikev2 {
  static const serviceName = 'BardiaVpnIKE';

  static Future<ProcessResult> _run(String exe, List<String> args) {
    return Process.run(exe, args, workingDirectory: Cores.dir.path);
  }

  static Future<ProcessResult> _swanctl(List<String> args) =>
      _run(Cores.path('swanctl.exe'), args);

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

    final conf = 'connections {\n'
        '    bardia {\n'
        '        remote_addrs = ${_escape(p.gateway ?? '')}\n'
        '$portLine'
        '        version = 2\n'
        '        mobike = yes\n'
        '        vips = 0.0.0.0, ::\n'
        '\n'
        '        local {\n'
        '            auth = eap-mschapv2\n'
        '            eap_id = ${_escape(p.username ?? '')}\n'
        '        }\n'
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
    // Restart so the daemon re-reads strongswan.conf and swanctl.conf;
    // a service left running from an older build keeps the old config.
    await _run('sc.exe', ['stop', serviceName]);
    await Future<void>.delayed(const Duration(seconds: 1));
    await _run('sc.exe', ['start', serviceName]);
    await Future<void>.delayed(const Duration(seconds: 2));
  }

  /// Allow charon-svc.exe through Windows Firewall; without this the
  /// IKE UDP packets can be silently dropped and the server never
  /// answers. Delete first so repeated connects do not pile up rules.
  static Future<void> _ensureFirewallRule() async {
    const ruleName = 'BardiaVpn IKE';
    try {
      await _run('netsh.exe', [
        'advfirewall', 'firewall', 'delete', 'rule', 'name=$ruleName',
      ]);
      for (final dir in ['in', 'out']) {
        await _run('netsh.exe', [
          'advfirewall', 'firewall', 'add', 'rule',
          'name=$ruleName',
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
    await Cores.ensureExtracted();
    await _writeConfig(p);
    await _ensureService();
    var r = await _swanctl(['--load-creds', '--noprompt']);
    if (r.exitCode != 0) {
      throw Exception('load-creds: ${r.stdout} ${r.stderr}');
    }
    r = await _swanctl(['--load-conns']);
    if (r.exitCode != 0) {
      throw Exception('load-conns: ${r.stdout} ${r.stderr}');
    }
    r = await _swanctl(['--initiate', '--child', 'net']);
    if (r.exitCode != 0) {
      throw Exception('اتصال ناموفق بود:\n${r.stdout}\n${r.stderr}');
    }
  }

  static Future<void> disconnect() async {
    try {
      await _swanctl(['--terminate', '--ike', 'bardia']);
    } catch (_) {}
    try {
      await _run('sc.exe', ['stop', serviceName]);
    } catch (_) {}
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
