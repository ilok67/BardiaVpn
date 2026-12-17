import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'profile.dart';

/// TCP connect latency to the profile server (same idea as Android ping).
class ProfilePing {
  static (String, int)? _hostPort(VpnProfile p) {
    if (p.type == ProfileType.ikev2) {
      if (p.gateway == null) return null;
      return (p.gateway!, p.port ?? 500);
    }
    final link = p.link ?? '';
    try {
      if (link.startsWith('vmess://')) {
        final raw = utf8.decode(base64Decode(
            base64.normalize(link.substring(8).split('#').first)));
        final j = jsonDecode(raw) as Map<String, dynamic>;
        return ('${j['add']}', int.tryParse('${j['port']}') ?? 443);
      }
      final uri = Uri.parse(link);
      if (uri.host.isNotEmpty) return (uri.host, uri.port);
    } catch (_) {}
    return null;
  }

  /// Returns latency in ms, or null if unreachable.
  static Future<int?> ping(VpnProfile p) async {
    final hp = _hostPort(p);
    if (hp == null) return null;
    final sw = Stopwatch()..start();
    try {
      final socket = await Socket.connect(hp.$1, hp.$2,
          timeout: const Duration(seconds: 4));
      sw.stop();
      socket.destroy();
      return sw.elapsedMilliseconds;
    } catch (_) {
      return null;
    }
  }
}
