import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// App language: 'fa' or 'en', like the Android values / values-fa.
final appLang = ValueNotifier<String>('fa');

String tr(String fa, String en) => appLang.value == 'en' ? en : fa;

enum ProfileType { ikev2, v2ray }

class VpnProfile {
  String id;
  String name;
  ProfileType type;
  String? gateway;
  int? port;
  String? username;
  String? password;
  String? certBase64;
  String? remoteId;
  bool blockIpv6;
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

  factory VpnProfile.fromSswan(String text) {
    final o = jsonDecode(text) as Map<String, dynamic>;
    if (o.containsKey('gateway') && !o.containsKey('remote')) {
      final split = o['split'] as int?;
      return VpnProfile(
        id: o['uuid'] as String? ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        name: o['name'] as String? ?? o['gateway'] as String? ?? 'IKEv2',
        type: ProfileType.ikev2,
        gateway: o['gateway'] as String?,
        port: o['port'] as int?,
        username: o['username'] as String?,
        password: o['password'] as String?,
        certBase64: o['cert'] as String?,
        remoteId: o['remote_id'] as String?,
        blockIpv6:
            split != null ? (split & 2) != 0 : o['block_ipv6'] == true,
      );
    }
    final remote = (o['remote'] as Map?)?.cast<String, dynamic>() ?? {};
    final local = (o['local'] as Map?)?.cast<String, dynamic>() ?? {};
    final split = (o['split-tunneling'] as Map?)?.cast<String, dynamic>();
    return VpnProfile(
      id: o['uuid'] as String? ??
          DateTime.now().microsecondsSinceEpoch.toString(),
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
    final trimmed = link.trim();
    const schemes = ['vmess://', 'vless://', 'trojan://', 'ss://'];
    if (!schemes.any(trimmed.startsWith)) {
      throw const FormatException('unsupported link');
    }
    var name = 'V2Ray';
    final hash = trimmed.indexOf('#');
    if (hash >= 0 && hash + 1 < trimmed.length) {
      name = Uri.decodeComponent(trimmed.substring(hash + 1));
    } else if (trimmed.startsWith('vmess://')) {
      try {
        final raw = utf8.decode(base64Decode(base64.normalize(
            trimmed.substring(8).split('#').first)));
        final j = jsonDecode(raw) as Map<String, dynamic>;
        if ((j['ps'] as String?)?.isNotEmpty == true) name = j['ps'];
      } catch (_) {}
    }
    final body = hash >= 0 ? trimmed.substring(0, hash) : trimmed;
    // Same link under two names must stay two profiles.
    final idSeed = '$body#$name';
    final id = md5.convert(utf8.encode(idSeed)).toString().substring(0, 16);
    return VpnProfile(
      id: id,
      name: name,
      type: ProfileType.v2ray,
      link: trimmed,
    );
  }

  String get subtitle => type == ProfileType.ikev2
      ? 'IKEv2  ${gateway ?? ''}${port != null ? ':$port' : ''}'
      : 'V2Ray  ${(link ?? '').split('://').first}';
}

class ProfileStore {
  static File get _file {
    final appData =
        Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    final dir = Directory('$appData\\BardiaVpn');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}\\profiles.json');
  }

  static Future<List<VpnProfile>> load() async {
    try {
      if (!await _file.exists()) return [];
      final list = jsonDecode(await _file.readAsString()) as List;
      final result = <VpnProfile>[];
      for (final e in list) {
        try {
          result.add(
              VpnProfile.fromJson((e as Map).cast<String, dynamic>()));
        } catch (_) {}
      }
      return result;
    } catch (_) {
      // Keep the corrupt file for recovery instead of letting the
      // next save overwrite every profile.
      try {
        if (await _file.exists()) await _file.copy('${_file.path}.bak');
      } catch (_) {}
      return [];
    }
  }

  static Future<void> save(List<VpnProfile> profiles) async {
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(
        jsonEncode(profiles.map((p) => p.toJson()).toList()),
        flush: true);
    await tmp.rename(_file.path);
  }
}
