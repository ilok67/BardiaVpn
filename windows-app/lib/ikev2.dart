import 'dart:io';

import 'cores.dart';
import 'profile.dart';

/// IKEv2 via strongSwan charon-svc (Windows service) + swanctl.
/// Supports custom IKE ports and EAP username/password with CA validation,
/// which the built-in Windows IKEv2 client cannot do.
class Ikev2 {
  static const serviceName = 'BardiaVpnIKE';

  static Future<ProcessResult> _run(String exe, List<String> args) {
    return Process.run(exe, args, workingDirectory: Cores.dir.path);
  }

  static Future<ProcessResult> _swanctl(List<String> args) =>
      _run(Cores.path('swanctl.exe'), args);

  static String _pem(String base64Der) {
    final clean = base64Der.replaceAll(RegExp(r'\s'), '');
    final lines = <String>[];
    for (var i = 0; i < clean.length; i += 64) {
      lines.add(clean.substring(i, i + 64 > clean.length ? clean.length : i + 64));
    }
    return '-----BEGIN CERTIFICATE-----\n${lines.join('\n')}\n-----END CERTIFICATE-----\n';
  }

  static Future<void> _writeConfig(VpnProfile p) async {
    final caDir = Directory('${Cores.dir.path}\\swanctl\\x509ca');
    if (!caDir.existsSync()) caDir.createSync(recursive: true);
    if (p.certBase64 != null && p.certBase64!.isNotEmpty) {
      await File('${caDir.path}\\ca.pem').writeAsString(_pem(p.certBase64!));
    }
    final remoteId = (p.remoteId != null && p.remoteId!.isNotEmpty)
        ? p.remoteId!
        : (p.gateway ?? '');
    final conf = '''
connections {
    bardia {
        remote_addrs = ${p.gateway}
        ${p.port != null ? 'remote_port = ${p.port}' : ''}
        version = 2
        mobike = yes
        vips = 0.0.0.0, ::

        local {
            auth = eap-mschapv2
            eap_id = ${p.username}
        }

        remote {
            auth = pubkey
            id = $remoteId
            cacerts = ca.pem
        }

        children {
            net {
                remote_ts = 0.0.0.0/0${p.blockIpv6 ? '' : ', ::/0'}
                start_action = none
                dpd_action = restart
            }
        }
    }
}

secrets {
    eap {
        id = ${p.username}
        secret = "${p.password}"
    }
}
''';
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
        throw Exception('نصب سرویس ناموفق بود: ${create.stdout} ${create.stderr}');
      }
    }
    // start if not running (exit code 1056 = already running, ignore)
    await _run('sc.exe', ['start', serviceName]);
    // give charon-svc a moment to open the vici socket
    await Future<void>.delayed(const Duration(seconds: 2));
  }

  static Future<void> connect(VpnProfile p) async {
    await Cores.ensureExtracted();
    await _writeConfig(p);
    await _ensureService();
    var r = await _swanctl(['--load-creds', '--noprompt']);
    if (r.exitCode != 0) throw Exception('load-creds: ${r.stdout} ${r.stderr}');
    r = await _swanctl(['--load-conns']);
    if (r.exitCode != 0) throw Exception('load-conns: ${r.stdout} ${r.stderr}');
    r = await _swanctl(['--initiate', '--child', 'net']);
    if (r.exitCode != 0) {
      throw Exception('اتصال ناموفق بود:\n${r.stdout}\n${r.stderr}');
    }
  }

  static Future<void> disconnect() async {
    await _swanctl(['--terminate', '--ike', 'bardia']);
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
