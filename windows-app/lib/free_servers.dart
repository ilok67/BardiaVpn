import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

import 'profile.dart';

class FreeServers {
  static const baseUrls = [
    'https://www.supervpn.cc',
    'https://d3nrxxff6afmoi.cloudfront.net',
    'https://api.ttsw557.app',
    'https://api.kingyt6761.cc',
    'https://api.wuli009821.net',
    'https://geckovpn.xyz',
    'https://getip.supervpn.cc',
    'https://64.177.65.1',
    'https://45.77.55.192',
    'https://108.61.176.133',
  ];

  static const appVersion = '3.1.6';
  static const appVersionCode = '146';
  static const packageName = 'com.jrzheng.supervpnfree';
  static const secretSalt = '2y6w498L2I';
  static const appSignatureSha256 =
      '5200D5E89B55D901033896DB249503EFB28479279158101A6A0D3BEA4C7AB906';
  static const fixedAlias = 'en';
  static const fixedChannel = 'play';
  static const fixedGeo = 'IR';

  static const secondaryApi =
      'https://prod-api.mobilejump.mobi/be-data/v7/server_list';
  static const secondaryApp = 'com.free.vpn.super.hotspot.open';
  static final secondaryAesKey =
      Uint8List.fromList(utf8.encode('01fb3864e37eb5d4ada3a50a1f1a373e'));
  static const secondaryUser = 'myvpn';
  static const secondaryRemoteId = 'node.mobilejump.mobi';
  static const secondaryMax = 100;
  static const secondaryRegions = ['IR', 'US', 'DE', 'TR', 'RU', 'IN'];
  static const vipValues = ['true', 'false'];

  static const secondaryCa =
      'MIIE8DCCAtigAwIBAgIIEFM70t29i5EwDQYJKoZIhvcNAQEMBQAwFjEUMBIGA1UE'
      'AxMLRGlnaUNlciBpbmMwHhcNMjIwMjE2MDk1NzMwWhcNMzIwMjE0MDk1NzMwWjAW'
      'MRQwEgYDVQQDEwtEaWdpQ2VyIGluYzCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCC'
      'AgoCggIBAPLpxg63CovLEfeB5py7ajcoHGL8t9QIubghIw6phVAMZAvAe1BpF2i9'
      'hyoCU2WTnQq5nmVkBVns9q5unTTDO64J3CrPELjoc+QX1YU4UgGoMs87TZFnvP9U'
      'UREZoGZ7MkefozX/l8CrsKdcgggo9KRf3aJEn711pgsoGp+3UlA2omSLqV/2makU'
      'FEglYUqFjjwxPCXslPodpjCiqFONf1GrgL0SD5AWxHqnaUshZ9iQWahCAVAso9iX'
      'zS1CAnotgcPij2fwEB6OosaVN+WfgSqcEB/fNTqTyt63nWorSIrJrGVXvd4z4kdl'
      'iP74t5l6Yl/Vb7HUkN6tjrjRTyBoWT3jK/Q3/lMCVZpBobJs+4RPf0XhJiCOJzuu'
      '7iIcb/P82Rdsb7HCpccnJbWEKTvPZbW8tanJ6BmMnJ9YSyQFJkBh/5Tj8vNVd0qM'
      'l2gisV9xw/GKpf7uXmmHP1Qpd5hKMIHIsiNtIHHLaDNxwTHbixFYZn/4xgZSMp5m'
      '0YZWQKV1Zmnxh7dG1cMWP8f/Zbxz+huYo9FPI+m7AMbXItLnKq9CyOhiAcasUoDG'
      'gJqBNU9Zk7+qWUiUapWalDXWoEMYMEJdaEblc7gTn4BtL8wel5exb8kX44ITqosA'
      'PIT9Y7yM+lzgyZ79NZv3C9vresgTcpjRAfIYSRNSl9eAZBVgdLvxAgMBAAGjQjBA'
      'MA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMB0GA1UdDgQWBBQZWeuU'
      '8ViQUKaHGsIRo5OxFgS86zANBgkqhkiG9w0BAQwFAAOCAgEAL+H10cJU2EoCILBn'
      'cS8OX6vsO5NzNYYtE7b7kA3D5mKq9aTVLhP7FSWmCu748ams3f1WEMg6DExHXxDI'
      '/lByaQvt/L1UQRfPmbuEYM6RytPvDDhIgvGoCueUC0G/VE8Bmi/y/V6VNcju2irI'
      '0XtR8IcAFi7Sr5maUhImjRs5lSj2WFJzEBB2ObhslxQDUVyqxzJ01lSknsDem3KX'
      'Iv7hvUkmRrM/4kEp5wFgRjeDPf/bqSTK0WAdB2Vr3l1UMx3zTVFQBbu7n8CQEwK6'
      'ifuRxMpcU0ZTmajNBZkipMpgwsxjh6rook/Yz4c2XuDyvjPecfRHpsv7ftIFaxsG'
      '7bRle+oUR5yd4XR9OVBTPuP8fdLqUwp2TbMCt2Lnl65P1M2HLIF8ZezdgUy2zNXs'
      '9soBkr7f6BuIHq+e3K+hsQQjZxGw+rNGtgjr3d/BD4ataVqa7zswKrhbOgFYZE41'
      'YwIDdFowZA6AYQ5lbvj4I9nR0xfMgHZJIw3kL0t/gJOPP72ohWYl6TRR2y32pwG8'
      'I9RRKysndpktfmx+elC2V9d9eqbNyUpjs7LW2lOy1pC+fYT+qV3h09kOdE/9TrE2'
      'qB6g1ja4MebyXEPA7WdiwIC7Rf8vGhWiZYFLoJxpBl4nXUJ326oYByldoumDrHWc'
      'hXlrFaFbBESv5BDF/oPIhZYMaqk=';

  static const devices = [
    ['Google', 'Pixel 8', 'UP1A.231005.007'],
    ['Google', 'Pixel 7', 'TQ3A.230901.001'],
    ['Samsung', 'SM-S918B', 'UP1A.231005.007'],
    ['Xiaomi', '22111317G', 'TKQ1.221114.001'],
    ['OnePlus', 'CPH2449', 'TP1A.220905.001'],
  ];

  static const locationOptions = <({String code, String label})>[
    (code: 'nl', label: '🇳🇱 Netherlands'),
    (code: 'de', label: '🇩🇪 Germany'),
    (code: 'fr', label: '🇫🇷 France'),
    (code: 'uk', label: '🇬🇧 United Kingdom'),
    (code: 'us', label: '🇺🇸 United States'),
    (code: 'ca', label: '🇨🇦 Canada'),
    (code: 'pl', label: '🇵🇱 Poland'),
    (code: 'sgp', label: '🇸🇬 Singapore'),
    (code: 'jp', label: '🇯🇵 Japan'),
    (code: 'in', label: '🇮🇳 India'),
    (code: 'es', label: '🇪🇸 Spain'),
    (code: 'it', label: '🇮🇹 Italy'),
    (code: 'cz', label: '🇨🇿 Czech Republic'),
    (code: 'special', label: 'ikev2-auto(filtred)'),
    (code: 'v2ray', label: 'V2Ray (filtred)'),
  ];

  
  static final familyMap = <String, String>{
    'supx_v1': 'vmess',
    'supx_v3': 'vmess',
    'supx_v5': 'vless',
    'supx_v7': 'vless',
    'supx_v10': 'ss',
    'supx_v20': 'ss',
    'supx_v21': 'vmess',
    'supx_v22': 'vmess',
    'supx_v23': 'vless',
  };

  static String md5Hex(String input) =>
      md5.convert(utf8.encode(input)).toString();

  static String _randomHex() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    return b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _pick(List<String> values) =>
      values[Random.secure().nextInt(values.length)];

  static String normalizeCountry(String? code) {
    final c = (code ?? '').trim().toUpperCase();
    if (c == 'UK') return 'GB';
    if (c == 'SGP') return 'SG';
    return c;
  }

  static String flagFor(String code) {
    final c = normalizeCountry(code);
    if (!RegExp(r'^[A-Z]{2}$').hasMatch(c)) return '🌐';
    final base = 0x1F1E6 - 0x41;
    return String.fromCharCodes(
        [base + c.codeUnitAt(0), base + c.codeUnitAt(1)]);
  }

  static String countryName(String code) {
    final c = normalizeCountry(code);
    const names = {
      'BG': 'Bulgaria',
      'DE': 'Germany',
      'NL': 'Netherlands',
      'US': 'United States',
      'GB': 'United Kingdom',
      'FR': 'France',
      'TR': 'Turkey',
      'SG': 'Singapore',
      'JP': 'Japan',
      'CA': 'Canada',
      'PL': 'Poland',
      'IN': 'India',
      'ES': 'Spain',
      'IT': 'Italy',
      'CZ': 'Czech Republic',
      'IR': 'Iran',
      'RU': 'Russia',
      'AT': 'Austria',
    };
    return names[c] ?? (c.isEmpty ? 'Unknown' : c);
  }

  static String _stableId(String seed) {
    final dig = md5.convert(utf8.encode(seed)).bytes;
    final hex = dig.map((e) => e.toRadixString(16).padLeft(2, '0')).join();
    return '\( {hex.substring(0, 8)}- \){hex.substring(8, 12)}-\( {hex.substring(12, 16)}- \){hex.substring(16, 20)}-${hex.substring(20, 32)}';
  }

  static String _cleanCert(String? cert) {
    if (cert == null || cert.isEmpty || cert == 'none') return '';
    return cert
        .replaceAll('-----BEGIN CERTIFICATE-----', '')
        .replaceAll('-----END CERTIFICATE-----', '')
        .replaceAll(RegExp(r'\s'), '');
  }

  static Future<List<VpnProfile>> fetch(String location) async {
    final loc = location.trim().isEmpty ? 'nl' : location.trim();
    if (loc == 'v2ray') return _fetchV2Ray();
    if (loc == 'special') return _fetchSecondaryIkev2();
    return _fetchPrimary(loc);
  }

  static Future<List<VpnProfile>> _fetchPrimary(String location) async {
    final deviceId = md5Hex(_randomHex());
    final rawUsername = 'suvpn_${md5Hex(deviceId)}';
    final sign =
        md5Hex(appSignatureSha256.replaceAll(':', '').toLowerCase());
    final device = devices[Random.secure().nextInt(devices.length)];

    final registration = await _apiRequest('/api/register.json', {
      'username': rawUsername,
      'platform': 'a',
      'channel': fixedChannel,
      'alias': fixedAlias,
      'deviceId': deviceId,
      'manufacturer': device[0],
      'model': device[1],
      'display': device[2],
      'imsi': deviceId,
      'serial': 'unknown',
      'appVersionCode': appVersionCode,
      'appVersion': appVersion,
      'androidVersion': '34',
      'secret': md5Hex('$rawUsername$deviceId$secretSalt'),
      'package': packageName,
      'sign': sign,
      'localGeo': fixedGeo,
    });
    if (registration['status'] != 0) {
      throw Exception('register failed: $registration');
    }
    final user = (registration['data'] as Map)['user'] as Map;
    final username = '${user['username']}';
    final password = '${user['password']}';

    final response = await _apiRequest('/api/acquire.json', {
      'username': username,
      'password': password,
      'signInUsername': '',
      'signInPassword': '',
      'loginType': '0',
      'platform': 'a',
      'location': location,
      'alias': fixedAlias,
      'channel': fixedChannel,
      'appVersionCode': appVersionCode,
      'deviceId': deviceId,
      'imsi': deviceId,
      'package': packageName,
      'sign': sign,
      'localGeo': fixedGeo,
      'tcp': 'false',
      'hy2': 'false',
      'tcpOnly': 'false',
      'configVersion': '0',
    });

    final data = (response['data'] as Map?) ?? {};
    final result = <VpnProfile>[];
    final seen = <String>{};
    for (final key in ['gateways', 'relayGateways']) {
      final gateways = data[key] as List? ?? [];
      for (final raw in gateways) {
        if (raw is! Map) continue;
        final g = raw.cast<String, dynamic>();
        final ip = '${g['ip'] ?? ''}';
        final port = int.tryParse('${g['port']}') ?? 0;
        if (ip.isEmpty || port <= 0) continue;
        if (!seen.add('$ip:$port')) continue;
        var loc = '${g['location'] ?? ''}';
        if (loc.isEmpty || loc.toLowerCase() == 'auto') loc = location;
        final cert = _cleanCert('${g['cert'] ?? ''}');
        result.add(VpnProfile(
          id: _stableId('primary:$ip:$port'),
          name: '${flagFor(loc)} ${result.length + 1} ${countryName(loc)}',
          type: ProfileType.ikev2,
          gateway: ip,
          port: port,
          username: username,
          password: password,
          certBase64: cert.isEmpty ? null : cert,
          blockIpv6: true,
        ));
      }
    }
    if (result.isEmpty) throw Exception('no servers found try again');
    return result;
  }

  static Future<Map<String, dynamic>> _fetchServerListJson() async {
    final url =
        '\( secondaryApi?platform=android&vip= \){_pick(vipValues)}&region=${_pick(secondaryRegions)}&app=$secondaryApp';
    final blob = await _httpBytes(url, 'GET', null, 20000, 20000);
    return _decryptBlob(blob);
  }

  static Future<List<VpnProfile>> _fetchSecondaryIkev2() async {
    final data = await _fetchServerListJson();
    final rows = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final sRaw in data['servers'] as List? ?? []) {
      if (sRaw is! Map) continue;
      final server = sRaw.cast<String, dynamic>();
      final services = server['services'] as List? ?? [];
      final srvHost = '${server['host'] ?? ''}';
      final loc = server['location'];
      final country = loc is Map ? '${loc['country'] ?? ''}' : '';
      final city = loc is Map ? '${loc['city'] ?? ''}' : '';
      final load = int.tryParse('${server['load']}') ?? 999999;
      final apiPassword = '${server['password'] ?? ''}';
      for (final svcRaw in services) {
        if (svcRaw is! Map) continue;
        final svc = svcRaw.cast<String, dynamic>();
        if (!'${svc['id'] ?? ''}'.startsWith('ikev2')) continue;
        var gateway = '${svc['inbound_ip'] ?? srvHost}'.trim();
        if (gateway.isEmpty) gateway = srvHost.trim();
        if (gateway.isEmpty) continue;
        final ports = <int>[];
        for (final p in svc['ports'] as List? ?? []) {
          final n = int.tryParse('$p') ?? 0;
          if (n > 0) ports.add(n);
        }
        if (ports.isEmpty) ports.add(4500);
        for (final port in ports) {
          if (port > 65535) continue;
          if (!seen.add('$gateway:$port')) continue;
          rows.add({
            'gateway': gateway,
            'port': port,
            'serverHost': srvHost.isEmpty ? gateway : srvHost,
            'apiPassword': apiPassword,
            'country': country,
            'city': city,
            'load': load,
          });
        }
      }
    }
    rows.sort((a, b) => (a['load'] as int).compareTo(b['load'] as int));
    final result = <VpnProfile>[];
    final limit = rows.length < secondaryMax ? rows.length : secondaryMax;
    for (var i = 0; i < limit; i++) {
      final r = rows[i];
      final cc = '${r['country']}'.toUpperCase();
      var name =
          '${flagFor(cc)} ${i + 1} ${cc.isEmpty ? 'Unknown' : countryName(cc)}';
      if ('${r['city']}'.isNotEmpty) name += ' – ${r['city']}';
      name += ' :${r['port']}';
      result.add(VpnProfile(
        id: _stableId('secondary:\( {r['gateway']}: \){r['port']}'),
        name: name,
        type: ProfileType.ikev2,
        gateway: '${r['gateway']}',
        port: r['port'] as int,
        username: secondaryUser,
        password: md5Hex('\( {r['apiPassword']} \){r['serverHost']}'),
        certBase64: secondaryCa,
        remoteId: secondaryRemoteId,
        blockIpv6: true,
      ));
    }
    if (result.isEmpty) throw Exception('no servers found try again');
    return result;
  }

  static Future<List<VpnProfile>> _fetchV2Ray() async {
    final data = await _fetchServerListJson();
    final links = V2RaySecondaryBuilder.buildLinks(data, secondaryMax, 'all');
    if (links.isEmpty) throw Exception('no v2ray servers found try again');
    return links.map(VpnProfile.fromLink).toList();
  }

  static Future<Map<String, dynamic>> _apiRequest(
      String path, Map<String, String> form) async {
    Object? lastError;
    final body = form.entries
        .map((e) =>
            '\( {Uri.encodeQueryComponent(e.key)}= \){Uri.encodeQueryComponent(e.value)}')
        .join('&');
    final bodyBytes = utf8.encode(body);
    for (final base in baseUrls) {
      try {
        final bytes = await _httpBytes(
          '\( {base.replaceAll(RegExp(r'/ \)'), '')}$path',
          'POST',
          bodyBytes,
          5000,
          8000,
        );
        return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      } catch (e) {
        lastError = e;
      }
    }
    throw Exception('All hosts failed: $lastError');
  }

  static Future<Uint8List> _httpBytes(String urlSpec, String method,
      List<int>? body, int connectMs, int readMs) async {
    try {
      return await _httpBytesOnce(urlSpec, method, body, connectMs, readMs);
    } catch (e) {
      final uri = Uri.parse(urlSpec);
      if (uri.host != Uri.parse(secondaryApi).host) rethrow;
      if (e is! SocketException &&
          e is! TimeoutException &&
          e is! HandshakeException) {
        rethrow;
      }
      final addresses = await _resolveViaDoh(uri.host);
      Object? lastError = e;
      for (final address in addresses.take(3)) {
        try {
          return await _httpBytesOnce(urlSpec, method, body, connectMs, readMs,
              connectTo: address);
        } catch (err) {
          lastError = err;
        }
      }
      throw Exception('mobilejump API unreachable: $lastError');
    }
  }

  static Future<List<InternetAddress>> _resolveViaDoh(String host) async {
    const dohUrls = [
      'https://1.1.1.1/dns-query',
      'https://8.8.8.8/resolve',
    ];
    for (final doh in dohUrls) {
      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 5);
      client.badCertificateCallback = (cert, host, port) => true;
      try {
        final uri = Uri.parse('$doh?name=$host&type=A');
        final req = await client.getUrl(uri);
        req.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
        final resp = await req.close().timeout(const Duration(seconds: 5));
        if (resp.statusCode != 200) continue;
        final text = await resp.transform(utf8.decoder).join();
        final json = jsonDecode(text) as Map<String, dynamic>;
        final answers = json['Answer'] as List? ?? [];
        final addresses = <InternetAddress>[];
        for (final a in answers) {
          if (a is Map && a['type'] == 1) {
            final ip = InternetAddress.tryParse('${a['data']}');
            if (ip != null) addresses.add(ip);
          }
        }
        if (addresses.isNotEmpty) return addresses;
      } catch (_) {
      } finally {
        client.close(force: true);
      }
    }
    return [];
  }

  static Future<Uint8List> _httpBytesOnce(String urlSpec, String method,
      List<int>? body, int connectMs, int readMs,
      {InternetAddress? connectTo}) async {
    final client = HttpClient();
    client.connectionTimeout = Duration(milliseconds: connectMs);
    client.badCertificateCallback = (cert, host, port) => true;
    if (connectTo != null) {
      client.connectionFactory = (uri, proxyHost, proxyPort) {
        final port =
            uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
        return Socket.startConnect(connectTo, port);
      };
    }
    try {
      final uri = Uri.parse(urlSpec);
      final req = method == 'GET'
          ? await client.getUrl(uri)
          : await client.postUrl(uri);
      req.headers.set(HttpHeaders.userAgentHeader, 'okhttp/4.12.0');
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
      if (body != null) {
        req.headers.set(HttpHeaders.contentTypeHeader,
            'application/x-www-form-urlencoded');
        req.add(body);
      }
      final resp = await req.close().timeout(Duration(milliseconds: readMs));
      if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  static Map<String, dynamic> _decryptBlob(Uint8List blob) {
    if (blob.length < 33 || blob[0] != 0x10) {
      throw Exception('unexpected server list format');
    }
    final iv = blob.sublist(1, 17);
    final body = blob.sublist(17);
    if (body.length % 16 != 0) throw Exception('bad ciphertext length');

    final cipher = CBCBlockCipher(AESEngine())
      ..init(false, ParametersWithIV(KeyParameter(secondaryAesKey), iv));
    final out = Uint8List(body.length);
    var offset = 0;
    while (offset < body.length) {
      offset += cipher.processBlock(body, offset, out, offset);
    }

    var len = out.length;
    final pad = out[len - 1];
    if (pad >= 1 && pad <= 16 && pad <= len) {
      var valid = true;
      for (var i = len - pad; i < len; i++) {
        if (out[i] != pad) {
          valid = false;
          break;
        }
      }
      if (!valid) throw Exception('bad padding in server list');
      len -= pad;
    } else {
      throw Exception('bad padding in server list');
    }

    final inflated = zlib.decode(out.sublist(0, len));
    return jsonDecode(utf8.decode(inflated)) as Map<String, dynamic>;
  }
}

class V2RaySecondaryBuilder {
  
  static List<String> buildLinks(
      Map<String, dynamic> data, int max, String filter) {
    if (max <= 0) return [];
    var want = filter.toLowerCase();
    if (want != 'vmess' && want != 'ss' && want != 'vless') want = 'all';

    final tpl = _Templates.extract(data);
    final servers = <Map<String, dynamic>>[];
    void collect(List? arr) {
      if (arr == null) return;
      for (final o in arr) {
        if (o is Map) servers.add(o.cast<String, dynamic>());
      }
    }

    collect(data['servers'] as List?);
    collect(data['vip_servers'] as List?);
    servers.sort((a, b) => (int.tryParse('${a['load']}') ?? 999999)
        .compareTo(int.tryParse('${b['load']}') ?? 999999));

    final out = <String>[];
    for (final server in servers) {
      if (out.length >= max) break;
      final serverHost = '${server['host'] ?? ''}';
      final loc = server['location'];
      final country = loc is Map ? '${loc['country'] ?? ''}' : '';
      final city = loc is Map ? '${loc['city'] ?? ''}' : '';
      final services = server['services'] as List? ?? [];
      if (services.isEmpty) continue;

      for (final svcRaw in services) {
        if (out.length >= max) break;
        if (svcRaw is! Map) continue;
        final svc = svcRaw.cast<String, dynamic>();
        final id = '${svc['id'] ?? ''}';
        final family = FreeServers.familyMap[id];
        if (family == null || !_match(want, family)) continue;
        var inbound = '${svc['inbound_ip'] ?? serverHost}'.trim();
        if (inbound.isEmpty) inbound = serverHost;
        if (inbound.isEmpty) continue;
        _add(out, tpl, id, family, inbound, svc['ports'] as List?, country,
            city, max);
      }
    }
    return out;
  }

  static bool _match(String want, String family) {
    if (want == 'all') return true;
    return want == family;
  }

  static void _add(
    List<String> out,
    _Templates tpl,
    String id,
    String family,
    String host,
    List? ports,
    String country,
    String city,
    int max,
  ) {
    if (host.isEmpty || ports == null || ports.isEmpty) return;
    for (final pRaw in ports) {
      if (out.length >= max) break;
      final port = int.tryParse('$pRaw') ?? 0;
      if (port < 1 || port > 65535) continue;

      final remark =
          '${FreeServers.flagFor(country)} ${out.length + 1} \( {FreeServers.countryName(country)} \){city.isNotEmpty ? ' – $city' : ''} [$id]';

      if (family == 'ss') {
        final pass = tpl.ssPassword(id);
        final method = tpl.ssMethod(id);
        if (pass.isEmpty || method.isEmpty) continue;
        final ui = base64Encode(utf8.encode('$method:$pass'))
            .replaceAll('=', '');
        out.add('ss://$ui@$host:\( port# \){Uri.encodeComponent(remark)}');
        continue;
      }

      if (family == 'vmess') {
        final uuid = tpl.uuid(id);
        if (uuid.isEmpty) continue;
        final o = <String, dynamic>{
          'v': '2',
          'ps': remark,
          'add': host,
          'port': '$port',
          'id': uuid,
          'aid': '0',
          'scy': tpl.security(id).isEmpty ? 'auto' : tpl.security(id),
          'net': tpl.network(id).isEmpty ? 'tcp' : tpl.network(id),
          'type': 'none',
          'host': tpl.host(id),
          'path': tpl.path(id),
          'tls': tpl.tls(id).isEmpty ? 'tls' : tpl.tls(id),
          'sni': tpl.sni(id),
          'alpn': '',
        };
        out.add('vmess://${base64Encode(utf8.encode(jsonEncode(o)))}');
        continue;
      }

      if (family == 'vless') {
        final uuid = tpl.vlessId(id);
        if (uuid.isEmpty) continue;
        final params = <String, String>{
          'encryption': 'none',
          'type': tpl.network(id).isEmpty ? 'tcp' : tpl.network(id),
        };
        final flow = tpl.flow(id);
        if (flow.isNotEmpty) params['flow'] = flow;

        final security = tpl.tls(id);
        if (security == 'reality') {
          params['security'] = 'reality';
          final sni = tpl.sni(id);
          final pbk = tpl.publicKey(id);
          final sid = tpl.shortId(id);
          final fp = tpl.fingerprint(id);
          if (sni.isNotEmpty) params['sni'] = sni;
          if (pbk.isNotEmpty) params['pbk'] = pbk;
          if (sid.isNotEmpty) params['sid'] = sid;
          params['fp'] = fp.isEmpty ? 'random' : fp;
        } else if (security == 'tls') {
          params['security'] = 'tls';
          final sni = tpl.sni(id);
          if (sni.isNotEmpty) params['sni'] = sni;
        } else {
          params['security'] = 'none';
        }

        final q = params.entries
            .map((e) =>
                '\( {Uri.encodeQueryComponent(e.key)}= \){Uri.encodeQueryComponent(e.value)}')
            .join('&');
        out.add(
            'vless://$uuid@$host:$port?\( q# \){Uri.encodeComponent(remark)}');
      }
    }
  }
}

class _Templates {
  final ssMethods = <String, String>{};
  final ssPasswords = <String, String>{};
  final uuids = <String, String>{};
  final securities = <String, String>{};
  final networks = <String, String>{};
  final tlsMap = <String, String>{};
  final snis = <String, String>{};
  final hosts = <String, String>{};
  final paths = <String, String>{};
  final flows = <String, String>{};
  final publicKeys = <String, String>{};
  final shortIds = <String, String>{};
  final fingerprints = <String, String>{};
  final vlessIds = <String, String>{};

  static _Templates extract(Map<String, dynamic> data) {
    final t = _Templates();
    final tpls = data['templates'];
    if (tpls is! Map) return t;

    for (final entry in tpls.entries) {
      final key = '${entry.key}';
      Map<String, dynamic>? tpl;
      try {
        if (entry.value is String) {
          tpl = jsonDecode(entry.value as String) as Map<String, dynamic>;
        } else if (entry.value is Map) {
          tpl = (entry.value as Map).cast<String, dynamic>();
        }
      } catch (_) {
        continue;
      }
      if (tpl == null) continue;

      for (final obRaw in tpl['outbounds'] as List? ?? []) {
        if (obRaw is! Map) continue;
        final ob = obRaw.cast<String, dynamic>();
        final proto = '${ob['protocol'] ?? ''}'.toLowerCase();
        final st = ob['settings'];
        if (st is! Map) continue;
        final settings = st.cast<String, dynamic>();
        final ss = ob['streamSettings'];

        if (proto == 'shadowsocks') {
          final srv = settings['servers'] as List? ?? [];
          if (srv.isEmpty || srv[0] is! Map) continue;
          final s0 = (srv[0] as Map).cast<String, dynamic>();
          t.ssMethods[key] = '${s0['method'] ?? 'aes-256-gcm'}';
          t.ssPasswords[key] = '${s0['password'] ?? ''}';
          continue;
        }

        if (proto == 'vmess') {
          final vn = settings['vnext'] as List? ?? [];
          if (vn.isEmpty || vn[0] is! Map) continue;
          final v0 = (vn[0] as Map).cast<String, dynamic>();
          final users = v0['users'] as List? ?? [];
          if (users.isEmpty || users[0] is! Map) continue;
          final u = (users[0] as Map).cast<String, dynamic>();
          t.uuids[key] = '${u['id'] ?? ''}';
          t.securities[key] = '${u['security'] ?? 'auto'}';
          _fillStream(t, key, ss);
          continue;
        }

        if (proto == 'vless') {
          final vn = settings['vnext'] as List? ?? [];
          if (vn.isEmpty || vn[0] is! Map) continue;
          final v0 = (vn[0] as Map).cast<String, dynamic>();
          final users = v0['users'] as List? ?? [];
          if (users.isEmpty || users[0] is! Map) continue;
          final u = (users[0] as Map).cast<String, dynamic>();
          t.vlessIds[key] = '${u['id'] ?? ''}';
          t.flows[key] = '${u['flow'] ?? ''}';
          _fillStream(t, key, ss);
        }
      }
    }
    return t;
  }

  static void _fillStream(_Templates t, String key, dynamic ss) {
    if (ss is! Map) return;
    final stream = ss.cast<String, dynamic>();
    t.networks[key] = '${stream['network'] ?? 'tcp'}';
    final sec = '${stream['security'] ?? ''}';
    t.tlsMap[key] = sec;

    final tlsSet = stream['tlsSettings'];
    if (tlsSet is Map) {
      t.snis[key] = '${tlsSet['serverName'] ?? ''}';
    }

    final reality = stream['realitySettings'];
    if (reality is Map) {
      t.snis[key] = '${reality['serverName'] ?? t.snis[key] ?? ''}';
      t.publicKeys[key] = '${reality['publicKey'] ?? ''}';
      t.shortIds[key] = '${reality['shortId'] ?? ''}';
      t.fingerprints[key] = '${reality['fingerprint'] ?? 'random'}';
    }

    final ws = stream['wsSettings'];
    if (ws is Map) {
      t.paths[key] = '${ws['path'] ?? ''}';
      final headers = ws['headers'];
      if (headers is Map) {
        t.hosts[key] = '${headers['Host'] ?? headers['host'] ?? ''}';
      }
    }
    final grpc = stream['grpcSettings'];
    if (grpc is Map) {
      t.paths[key] = '${grpc['serviceName'] ?? ''}';
    }
    final httpUp = stream['httpupgradeSettings'];
    if (httpUp is Map) {
      t.paths[key] = '${httpUp['path'] ?? ''}';
      t.hosts[key] = '${httpUp['host'] ?? ''}';
    }
  }

  String ssMethod(String id) => ssMethods[id] ?? '';
  String ssPassword(String id) => ssPasswords[id] ?? '';
  String uuid(String id) => uuids[id] ?? '';
  String vlessId(String id) => vlessIds[id] ?? '';
  String security(String id) => securities[id] ?? '';
  String network(String id) => networks[id] ?? '';
  String tls(String id) => tlsMap[id] ?? '';
  String sni(String id) => snis[id] ?? '';
  String host(String id) => hosts[id] ?? '';
  String path(String id) => paths[id] ?? '';
  String flow(String id) => flows[id] ?? '';
  String publicKey(String id) => publicKeys[id] ?? '';
  String shortId(String id) => shortIds[id] ?? '';
  String fingerprint(String id) => fingerprints[id] ?? '';
}
