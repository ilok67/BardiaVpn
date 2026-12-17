import 'dart:convert';
import 'dart:io';

enum ProfileType { ikev2, v2ray }

class VpnProfile {
  String id;
  String name;
  ProfileType type;

  // IKEv2
  String? gateway;
  int? port;
  String? username;
  String? password;
  String? certBase64; // CA certificate, base64 DER
  String? remoteId;
  bool blockIpv6;

  // V2Ray
  String? link;

  VpnProfile({
    required this.id,
    required this.name,
    required this.type,
    this.gateway,
    this.port,
    this.username,
    this.password,
    this.certBase64,
    this.remoteId,
    this.blockIpv6 = false,
    this.link,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'type': type.name,
        'gateway': gateway,
        'port': port,
        'username': username,
        'password': password,
        'cert': certBase64,
        'remoteId': remoteId,
        'blockIpv6': blockIpv6,
        'link': link,
      };

  factory VpnProfile.fromJson(Map<String, dynamic> j) => VpnProfile(
        id: j['id'] as String,
        name: j['name'] as String? ?? 'profile',
        type: j['type'] == 'v2ray' ? ProfileType.v2ray : ProfileType.ikev2,
        gateway: j['gateway'] as String?,
        port: j['port'] as int?,
        username: j['username'] as String?,
        password: j['password'] as String?,
        certBase64: j['cert'] as String?,
        remoteId: j['remoteId'] as String?,
        blockIpv6: j['blockIpv6'] as bool? ?? false,
        link: j['link'] as String?,
      );

  /// Parse a .sswan / .bvp profile (strongSwan JSON format).
  factory VpnProfile.fromSswan(String text) {
    final o = jsonDecode(text) as Map<String, dynamic>;
    final remote = (o['remote'] as Map?)?.cast<String, dynamic>() ?? {};
    final local = (o['local'] as Map?)?.cast<String, dynamic>() ?? {};
    final split = (o['split-tunneling'] as Map?)?.cast<String, dynamic>();
    return VpnProfile(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: o['name'] as String? ?? remote['addr'] as String? ?? 'IKEv2',
      type: ProfileType.ikev2,
      gateway: remote['addr'] as String?,
      port: remote['port'] as int?,
      username: local['eap_id'] as String?,
      password: local['shared_secret'] as String?,
      certBase64: remote['cert'] as String?,
      remoteId: remote['id'] as String?,
      blockIpv6: split?['block-ipv6'] == true,
    );
  }

  factory VpnProfile.fromLink(String link) {
    var name = 'V2Ray';
    final hash = link.indexOf('#');
    if (hash >= 0 && hash + 1 < link.length) {
      name = Uri.decodeComponent(link.substring(hash + 1));
    }
    return VpnProfile(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name,
      type: ProfileType.v2ray,
      link: link.trim(),
    );
  }

  String get subtitle => type == ProfileType.ikev2
      ? 'IKEv2  ${gateway ?? ''}${port != null ? ':$port' : ''}'
      : 'V2Ray  ${(link ?? '').split('://').first}';
}

class ProfileStore {
  static File get _file {
    final appData = Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    final dir = Directory('$appData\\BardiaVpn');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}\\profiles.json');
  }

  static Future<List<VpnProfile>> load() async {
    try {
      if (!await _file.exists()) return [];
      final list = jsonDecode(await _file.readAsString()) as List;
      return list
          .map((e) => VpnProfile.fromJson((e as Map).cast<String, dynamic>()))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<VpnProfile> profiles) async {
    await _file.writeAsString(
        jsonEncode(profiles.map((p) => p.toJson()).toList()));
  }
}
