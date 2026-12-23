import 'dart:convert';
import 'dart:io';

import 'profile.dart';

class Backup {
  // AWG profiles from an Android backup are kept verbatim so a
  // restore + re-export round trip does not lose them, even though
  // the Windows app has no AWG engine.
  static File get _awgFile {
    final appData =
        Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    return File('$appData\\BardiaVpn\\awg-backup.json');
  }

  static List<dynamic> _preservedAwg() {
    try {
      if (_awgFile.existsSync()) {
        return jsonDecode(_awgFile.readAsStringSync()) as List;
      }
    } catch (_) {}
    return [];
  }

  static String exportJson(List<VpnProfile> profiles) {
    final ike = <Map<String, dynamic>>[];
    final links = <String>[];
    for (final p in profiles) {
      if (p.type == ProfileType.v2ray) {
        if (p.link != null && p.link!.isNotEmpty) links.add(p.link!);
        continue;
      }
      final o = <String, dynamic>{
        'uuid': p.id,
        'name': p.name,
        'gateway': p.gateway,
        'vpn_type': 'ikev2-eap',
        'username': p.username,
        'password': p.password,
      };
      if (p.port != null) o['port'] = p.port;
      if (p.blockIpv6) {
        o['split'] = 2;
        o['block_ipv6'] = true;
        o['block_ipv4'] = false;
      }
      if (p.remoteId != null && p.remoteId!.isNotEmpty) {
        o['remote_id'] = p.remoteId;
      }
      if (p.certBase64 != null && p.certBase64!.isNotEmpty) {
        o['cert'] = p.certBase64;
      }
      ike.add(o);
    }
    return jsonEncode({
      'version': 3,
      'profiles': ike,
      'links': links,
      'awg': _preservedAwg(),
    });
  }

  static List<VpnProfile> importJson(String text) {
    final root = jsonDecode(text) as Map<String, dynamic>;
    try {
      final awg = root['awg'];
      if (awg is List && awg.isNotEmpty) {
        _awgFile.parent.createSync(recursive: true);
        _awgFile.writeAsStringSync(jsonEncode(awg));
      }
    } catch (_) {}
    final result = <VpnProfile>[];
    final profiles = root['profiles'] as List? ?? [];
    var index = 0;
    for (final e in profiles) {
      index++;
      final o = (e as Map).cast<String, dynamic>();
      final split = o['split'] as int?;
      result.add(VpnProfile(
        id: o['uuid'] as String? ??
            '${DateTime.now().microsecondsSinceEpoch}-$index',
        name: o['name'] as String? ?? 'IKEv2',
        type: ProfileType.ikev2,
        gateway: o['gateway'] as String?,
        port: o['port'] as int?,
        username: o['username'] as String?,
        password: o['password'] as String?,
        certBase64: o['cert'] as String?,
        remoteId: o['remote_id'] as String?,
        blockIpv6: split != null ? (split & 2) != 0 : o['block_ipv6'] == true,
      ));
    }
    final links = root['links'] as List? ?? [];
    for (final link in links) {
      if (link is String && link.isNotEmpty) {
        result.add(VpnProfile.fromLink(link));
      }
    }
    return result;
  }

  static Future<List<VpnProfile>> fetchIkev2Subscription(String url) async {
    final client = HttpClient();
    try {
      client.connectionTimeout = const Duration(seconds: 15);
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      request.headers.set(HttpHeaders.userAgentHeader, 'BardiaVpn');
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}');
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 20));
      final decoded = jsonDecode(body);
      final list = decoded is List ? decoded : [];
      return list.map((e) {
        final o = (e as Map).cast<String, dynamic>();
        final profile = VpnProfile.fromSswan(jsonEncode(o));
        if (o['uuid'] is String) profile.id = o['uuid'] as String;
        return profile;
      }).toList();
    } finally {
      client.close();
    }
  }

  static Future<List<String>> fetchSubscription(String url) async {
    final client = HttpClient();
    try {
      client.connectionTimeout = const Duration(seconds: 15);
      final request = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 20));
      request.headers.set(HttpHeaders.userAgentHeader, 'BardiaVpn');
      final response =
          await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode}');
      }
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 20));
      var text = body.trim();
      if (!text.contains('://')) {
        try {
          text = utf8.decode(base64Decode(
              base64.normalize(text.replaceAll(RegExp(r'\s'), ''))));
        } catch (_) {}
      }
      return text
          .split(RegExp(r'[\r\n]+'))
          .map((l) => l.trim())
          .where((l) =>
              l.startsWith('vmess://') ||
              l.startsWith('vless://') ||
              l.startsWith('trojan://') ||
              l.startsWith('ss://'))
          .toList();
    } finally {
      client.close();
    }
  }
}
