import 'dart:convert';
import 'dart:io';

import 'cores.dart';
import 'profile.dart';

class V2Ray {
  static Process? _process;
  static bool tunMode = true;
  static const proxyPort = 2080;
  static String? _lastError;
  static void Function()? onUnexpectedExit;
  static bool _cancelled = false;

  static void cancelConnect() {
    _cancelled = true;
    final proc = _process;
    if (proc != null) {
      try {
        proc.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
  }

  static Map<String, dynamic> _outboundFromLink(String link) {
    final uri = Uri.parse(link);
    switch (uri.scheme) {
      case 'vmess':
        final raw = utf8.decode(base64Decode(base64.normalize(
            link.substring('vmess://'.length).split('#').first)));
        final j = jsonDecode(raw) as Map<String, dynamic>;
        final out = <String, dynamic>{
          'type': 'vmess',
          'tag': 'proxy',
          'server': j['add'],
          'server_port': int.tryParse('${j['port']}') ?? 443,
          'uuid': j['id'],
          'security':
              (j['scy'] as String?)?.isNotEmpty == true ? j['scy'] : 'auto',
          'alter_id': int.tryParse('${j['aid']}') ?? 0,
        };
        if (j['tls'] == 'tls') {
          out['tls'] = {
            'enabled': true,
            'server_name': (j['sni'] as String?)?.isNotEmpty == true
                ? j['sni']
                : ((j['host'] as String?)?.isNotEmpty == true
                    ? j['host']
                    : j['add']),
            'insecure': false,
          };
        }
        if (j['net'] == 'httpupgrade') {
          out['transport'] = {
            'type': 'httpupgrade',
            'host': j['host'] ?? '',
            'path': j['path'] ?? '/',
          };
        } else if (j['net'] == 'xhttp' || j['net'] == 'splithttp') {
          throw Exception('xhttp transport is not supported by sing-box');
        } else if (j['net'] == 'ws') {
          out['transport'] = {
            'type': 'ws',
            'path': j['path'] ?? '/',
            'headers': {'Host': j['host'] ?? ''},
          };
        } else if (j['net'] == 'grpc') {
          out['transport'] = {
            'type': 'grpc',
            'service_name': j['path'] ?? '',
          };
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
        final security =
            q['security'] ?? (uri.scheme == 'trojan' ? 'tls' : '');
        if (security == 'tls' || security == 'reality') {
          final tls = <String, dynamic>{
            'enabled': true,
            'server_name': q['sni'] ?? uri.host,
            'insecure': q['allowInsecure'] == '1',
          };
          final fp = (q['fp'] ?? '').isNotEmpty
              ? q['fp']!
              : (security == 'reality' ? 'chrome' : '');
          if (fp.isNotEmpty) {
            tls['utls'] = {'enabled': true, 'fingerprint': fp};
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
        if (q['type'] == 'httpupgrade') {
          out['transport'] = {
            'type': 'httpupgrade',
            'host': q['host'] ?? '',
            'path': q['path'] ?? '/',
          };
        } else if (q['type'] == 'xhttp' || q['type'] == 'splithttp') {
          throw Exception('xhttp transport is not supported by sing-box');
        } else if (q['type'] == 'ws') {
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
        late String method, password, host;
        late int port;
        if (rest.contains('@')) {
          final at = rest.lastIndexOf('@');
          var userInfo = Uri.decodeComponent(rest.substring(0, at));
          if (!userInfo.contains(':')) {
            userInfo =
                utf8.decode(base64Decode(base64.normalize(userInfo.replaceAll('-', '+').replaceAll('_', '/'))));
          }
          final colon = userInfo.indexOf(':');
          method = userInfo.substring(0, colon);
          password = userInfo.substring(colon + 1);
          final hp = rest.substring(at + 1).split('?').first;
          host = hp.substring(0, hp.lastIndexOf(':'));
          port = int.parse(hp.substring(hp.lastIndexOf(':') + 1));
        } else {
          final decoded = utf8
              .decode(base64Decode(base64.normalize(rest.split('?').first)));
          final at = decoded.lastIndexOf('@');
          final userInfo = decoded.substring(0, at);
          final colon = userInfo.indexOf(':');
          method = userInfo.substring(0, colon);
          password = userInfo.substring(colon + 1);
          final hp = decoded.substring(at + 1);
          host = hp.substring(0, hp.lastIndexOf(':'));
          port = int.parse(hp.substring(hp.lastIndexOf(':') + 1));
        }
        final out = <String, dynamic>{
          'type': 'shadowsocks',
          'tag': 'proxy',
          'server': host,
          'server_port': port,
          'method': method,
          'password': password,
        };
        final plugin = uri.queryParameters['plugin'] ?? '';
        if (plugin.isNotEmpty) {
          final semi = plugin.indexOf(';');
          out['plugin'] = semi < 0 ? plugin : plugin.substring(0, semi);
          if (semi >= 0) out['plugin_opts'] = plugin.substring(semi + 1);
        }
        return out;
      default:
        throw Exception(tr('لینک پشتیبانی نمی‌شود: ${uri.scheme}', 'Unsupported link: ${uri.scheme}'));
    }
  }

  static Future<void> connect(VpnProfile p) async {
    _cancelled = false;
    await Cores.ensureExtracted();
    if (_cancelled) throw Exception('V2Ray cancelled');
    final config = {
      'log': {'level': 'warn'},
      'dns': {
        'servers': [
          {
            'type': 'https',
            'tag': 'remote',
            'server': '1.1.1.1',
            'path': '/dns-query',
            'detour': 'proxy'
          },
          {'type': 'udp', 'tag': 'local', 'server': '223.5.5.5'},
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
      'route': {
        'rules': [
          {'action': 'sniff'},
          {'protocol': 'dns', 'action': 'hijack-dns'},
        ],
        'final': 'proxy',
        'auto_detect_interface': true,
        'default_domain_resolver': 'local',
      },
    };
    final file = File('${Cores.dir.path}\\singbox.json');
    await file.writeAsString(jsonEncode(config));
    await disconnect();
    if (_cancelled) throw Exception('V2Ray cancelled');
    final logFile = File('${Cores.dir.path}\\singbox.log');
    _lastError = null;
    final proc = await Process.start(
      Cores.path('sing-box.exe'),
      ['run', '-c', file.path],
      workingDirectory: Cores.dir.path,
    );
    _process = proc;
    if (_cancelled) {
      try {
        proc.kill(ProcessSignal.sigkill);
      } catch (_) {}
      if (identical(_process, proc)) _process = null;
      throw Exception('V2Ray cancelled');
    }
    proc.stdout.transform(utf8.decoder).listen((line) {
      try {
        logFile.writeAsStringSync('$line\n', mode: FileMode.append);
      } catch (_) {}
    });
    proc.stderr.transform(utf8.decoder).listen((line) {
      _lastError = line;
      try {
        logFile.writeAsStringSync('ERR: $line\n', mode: FileMode.append);
      } catch (_) {}
    });
    proc.exitCode.then((code) async {

      if (!identical(_process, proc)) return;
      if (code != 0) {
        _lastError ??= 'sing-box exited with code $code';
        try {
          logFile.writeAsStringSync(
              'EXIT: code=$code\n', mode: FileMode.append);
        } catch (_) {}
      }
      _process = null;
      await _clearOwnProxy();
      onUnexpectedExit?.call();
    });
    await Future.any<void>([
      Future<void>.delayed(const Duration(seconds: 3)),
      proc.exitCode.then((_) {}),
    ]);
    if (!identical(_process, proc)) {
      final msg = _lastError ?? 'sing-box crashed immediately';
      throw Exception('V2Ray failed: $msg');
    }
    if (!tunMode) await _setSystemProxy(true);
  }

  static Future<void> disconnect() async {
    final p = _process;
    _process = null;
    try {
      p?.kill(ProcessSignal.sigkill);
      if (p != null) {
        try {
          await Process.run('taskkill.exe', ['/F', '/PID', '${p.pid}']);
        } catch (_) {}
      }
    } catch (_) {}
    await _clearOwnProxy();
  }

  static bool get isRunning => _process != null;

  static Future<void> resetLeftoverProxy() async {
    try {
      const key =
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
      final r = await Process.run(
          'reg.exe', ['query', key, '/v', 'ProxyServer']);
      if (r.stdout.toString().contains('127.0.0.1:$proxyPort')) {
        await _setSystemProxy(false);
      }
    } catch (_) {}
  }

  static Future<void> _clearOwnProxy() async {
    try {
      const key =
          r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
      final r =
          await Process.run('reg.exe', ['query', key, '/v', 'ProxyServer']);
      if (r.stdout.toString().contains('127.0.0.1:$proxyPort')) {
        await _setSystemProxy(false);
      }
    } catch (_) {}
  }

  static Future<void> _setSystemProxy(bool enable) async {
    const key =
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
    await Process.run('reg.exe', [
      'add',
      key,
      '/v',
      'ProxyEnable',
      '/t',
      'REG_DWORD',
      '/d',
      enable ? '1' : '0',
      '/f',
    ]);
    if (enable) {
      await Process.run('reg.exe', [
        'add',
        key,
        '/v',
        'ProxyServer',
        '/t',
        'REG_SZ',
        '/d',
        '127.0.0.1:$proxyPort',
        '/f',
      ]);
      await Process.run('reg.exe', [
        'add',
        key,
        '/v',
        'ProxyOverride',
        '/t',
        'REG_SZ',
        '/d',
        '<local>;localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*',
        '/f',
      ]);
    }
    await _notifyWinInet();
  }

  static Future<void> _notifyWinInet() async {
    try {
      await Process.run('powershell.exe', [
        '-NoProfile',
        '-Command',
        r'''
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class WinInet {
  [DllImport("wininet.dll", SetLastError=true)]
  public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);
}
"@
[WinInet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
[WinInet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
''',
      ]);
    } catch (_) {}
  }
}
