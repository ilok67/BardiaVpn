import 'dart:convert';
import 'dart:io';

import 'cores.dart';
import 'profile.dart';

/// V2Ray profiles via sing-box core + Windows system proxy.
class V2Ray {
  static Process? _process;
  static bool tunMode = false;
  static const proxyPort = 2080;

  static Map<String, dynamic> _outboundFromLink(String link) {
    final uri = Uri.parse(link);
    switch (uri.scheme) {
      case 'vmess':
        final raw = utf8.decode(base64Decode(
            base64.normalize(link.substring('vmess://'.length).split('#').first)));
        final j = jsonDecode(raw) as Map<String, dynamic>;
        final out = <String, dynamic>{
          'type': 'vmess',
          'tag': 'proxy',
          'server': j['add'],
          'server_port': int.tryParse('${j['port']}') ?? 443,
          'uuid': j['id'],
          'security': (j['scy'] as String?)?.isNotEmpty == true ? j['scy'] : 'auto',
          'alter_id': int.tryParse('${j['aid']}') ?? 0,
        };
        if (j['tls'] == 'tls') {
          out['tls'] = {
            'enabled': true,
            'server_name': (j['sni'] as String?)?.isNotEmpty == true
                ? j['sni']
                : j['host'],
            'insecure': false,
          };
        }
        if (j['net'] == 'ws') {
          out['transport'] = {
            'type': 'ws',
            'path': j['path'] ?? '/',
            'headers': {'Host': j['host'] ?? ''},
          };
        } else if (j['net'] == 'grpc') {
          out['transport'] = {'type': 'grpc', 'service_name': j['path'] ?? ''};
        }
        return out;
      case 'vless':
      case 'trojan':
        final q = uri.queryParameters;
        final out = <String, dynamic>{
          'type': uri.scheme,
          'tag': 'proxy',
          'server': uri.host,
          'server_port': uri.port,
        };
        if (uri.scheme == 'vless') {
          out['uuid'] = Uri.decodeComponent(uri.userInfo);
          if ((q['flow'] ?? '').isNotEmpty) out['flow'] = q['flow'];
        } else {
          out['password'] = Uri.decodeComponent(uri.userInfo);
        }
        final security = q['security'] ?? (uri.scheme == 'trojan' ? 'tls' : '');
        if (security == 'tls' || security == 'reality') {
          final tls = <String, dynamic>{
            'enabled': true,
            'server_name': q['sni'] ?? uri.host,
            'insecure': q['allowInsecure'] == '1',
          };
          if ((q['fp'] ?? '').isNotEmpty) {
            tls['utls'] = {'enabled': true, 'fingerprint': q['fp']};
          }
          if (security == 'reality') {
            tls['reality'] = {
              'enabled': true,
              'public_key': q['pbk'] ?? '',
              'short_id': q['sid'] ?? '',
            };
          }
          out['tls'] = tls;
        }
        if (q['type'] == 'ws') {
          out['transport'] = {
            'type': 'ws',
            'path': q['path'] ?? '/',
            'headers': {'Host': q['host'] ?? ''},
          };
        } else if (q['type'] == 'grpc') {
          out['transport'] = {
            'type': 'grpc',
            'service_name': q['serviceName'] ?? '',
          };
        }
        return out;
      case 'ss':
        var rest = link.substring('ss://'.length).split('#').first;
        String method, password, host;
        int port;
        if (rest.contains('@')) {
          final at = rest.lastIndexOf('@');
          final userInfo = utf8.decode(base64Decode(base64.normalize(
              Uri.decodeComponent(rest.substring(0, at)))));
          final colon = userInfo.indexOf(':');
          method = userInfo.substring(0, colon);
          password = userInfo.substring(colon + 1);
          final hp = rest.substring(at + 1).split('?').first;
          host = hp.substring(0, hp.lastIndexOf(':'));
          port = int.parse(hp.substring(hp.lastIndexOf(':') + 1));
        } else {
          final decoded =
              utf8.decode(base64Decode(base64.normalize(rest.split('?').first)));
          final at = decoded.lastIndexOf('@');
          final userInfo = decoded.substring(0, at);
          final colon = userInfo.indexOf(':');
          method = userInfo.substring(0, colon);
          password = userInfo.substring(colon + 1);
          final hp = decoded.substring(at + 1);
          host = hp.substring(0, hp.lastIndexOf(':'));
          port = int.parse(hp.substring(hp.lastIndexOf(':') + 1));
        }
        return {
          'type': 'shadowsocks',
          'tag': 'proxy',
          'server': host,
          'server_port': port,
          'method': method,
          'password': password,
        };
      default:
        throw Exception('لینک پشتیبانی نمی‌شود: ${uri.scheme}');
    }
  }

  static Future<void> connect(VpnProfile p) async {
    await Cores.ensureExtracted();
    final config = {
      'log': {'level': 'warn'},
      'dns': {
        'servers': [
          {'tag': 'remote', 'address': 'https://1.1.1.1/dns-query', 'detour': 'proxy'},
          {'tag': 'local', 'address': '223.5.5.5', 'detour': 'direct'},
        ],
        'final': 'remote',
      },
      'inbounds': [
        if (tunMode)
          {
            'type': 'tun',
            'tag': 'tun-in',
            'address': ['172.19.0.1/30'],
            'auto_route': true,
            'strict_route': true,
            'stack': 'mixed',
          }
        else
          {
            'type': 'mixed',
            'tag': 'mixed-in',
            'listen': '127.0.0.1',
            'listen_port': proxyPort,
          }
      ],
      'outbounds': [
        _outboundFromLink(p.link!),
        {'type': 'direct', 'tag': 'direct'},
      ],
      'route': {'final': 'proxy', 'auto_detect_interface': true},
    };
    final file = File('${Cores.dir.path}\\singbox.json');
    await file.writeAsString(jsonEncode(config));
    await disconnect();
    _process = await Process.start(
      Cores.path('sing-box.exe'),
      ['run', '-c', file.path],
      workingDirectory: Cores.dir.path,
    );
    await Future<void>.delayed(const Duration(seconds: 1));
    if (!tunMode) await _setSystemProxy(true);
  }

  static Future<void> disconnect() async {
    _process?.kill();
    _process = null;
    await _setSystemProxy(false);
  }

  static bool get isRunning => _process != null;

  static Future<void> _setSystemProxy(bool enable) async {
    const key =
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
    await Process.run('reg.exe', [
      'add', key, '/v', 'ProxyEnable', '/t', 'REG_DWORD',
      '/d', enable ? '1' : '0', '/f',
    ]);
    if (enable) {
      await Process.run('reg.exe', [
        'add', key, '/v', 'ProxyServer', '/t', 'REG_SZ',
        '/d', '127.0.0.1:$proxyPort', '/f',
      ]);
    }
  }
}
