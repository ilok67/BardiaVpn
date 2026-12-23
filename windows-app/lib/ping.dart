import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'profile.dart';

class ProfilePing {
  static (String, int)? _hostPort(VpnProfile p) {
    final link = p.link ?? '';
    try {
      if (link.startsWith('vmess://')) {
        final raw = utf8.decode(base64Decode(
            base64.normalize(link.substring(8).split('#').first)));
        final j = jsonDecode(raw) as Map<String, dynamic>;
        return ('${j['add']}', int.tryParse('${j['port']}') ?? 443);
      }
      if (link.startsWith('ss://')) {
        var rest = link.substring(5).split('#').first.split('?').first;
        if (!rest.contains('@')) {
          rest = utf8.decode(base64Decode(base64.normalize(rest.replaceAll('-', '+').replaceAll('_', '/'))));
        }
        final hp = rest.substring(rest.lastIndexOf('@') + 1);
        final colon = hp.lastIndexOf(':');
        return (
          hp.substring(0, colon).replaceAll(RegExp(r'^\[|\]$'), ''),
          int.parse(hp.substring(colon + 1))
        );
      }
      final uri = Uri.parse(link);
      if (uri.host.isNotEmpty) return (uri.host, uri.port);
    } catch (_) {}
    return null;
  }

  static Future<int?> ping(VpnProfile p) async {
    if (p.type == ProfileType.ikev2) {
      final host = p.gateway;
      if (host == null || host.isEmpty) return null;
      final ports = (p.port != null && p.port! > 0) ? [p.port!] : [500, 4500];
      return _ikePing(host, ports);
    }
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

  static Future<int?> _ikePing(String host, List<int> ports) async {
    RawDatagramSocket? socket;
    StreamSubscription<RawSocketEvent>? sub;
    Timer? timer;
    try {
      final addrs = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 2));
      if (addrs.isEmpty) return null;
      final addr = addrs.first;

      final rnd = Random.secure();
      final spi =
          Uint8List.fromList(List.generate(8, (_) => rnd.nextInt(256)));
      final ike = _buildIkeSaInit(spi, rnd);
      // Port 4500 expects a 4-byte non-ESP marker in front of the message.
      final natt = Uint8List(ike.length + 4)..setRange(4, ike.length + 4, ike);

      final s = await RawDatagramSocket.bind(
          addr.type == InternetAddressType.IPv6
              ? InternetAddress.anyIPv6
              : InternetAddress.anyIPv4,
          0);
      socket = s;

      final completer = Completer<int?>();
      final sw = Stopwatch()..start();
      timer = Timer(const Duration(milliseconds: 2500), () {
        if (!completer.isCompleted) completer.complete(null);
      });
      sub = s.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? dg;
        while ((dg = s.receive()) != null) {
          if (_isValidResponse(dg!.data, spi) && !completer.isCompleted) {
            completer.complete(sw.elapsedMilliseconds);
            return;
          }
        }
      }, onError: (_) {
        if (!completer.isCompleted) completer.complete(null);
      });

      void sendAll() {
        for (final port in ports) {
          s.send(ike, addr, port);
          s.send(natt, addr, port);
        }
      }

      sendAll();
      // One lost UDP packet must not read as "no answer".
      for (final ms in [800, 1600]) {
        Timer(Duration(milliseconds: ms), () {
          if (!completer.isCompleted) {
            try {
              sendAll();
            } catch (_) {}
          }
        });
      }

      return await completer.future;
    } catch (_) {
      return null;
    } finally {
      timer?.cancel();
      await sub?.cancel();
      socket?.close();
    }
  }

  // Accept only replies that echo our initiator SPI, with or without the
  // NAT-T marker, so unrelated UDP traffic cannot fake a successful ping.
  static bool _isValidResponse(Uint8List data, Uint8List spi) =>
      _looksLikeIke(data, 0, spi) || _looksLikeIke(data, 4, spi);

  static bool _looksLikeIke(Uint8List data, int offset, Uint8List spi) {
    if (data.length < offset + 28) return false;
    for (var i = 0; i < 8; i++) {
      if (data[offset + i] != spi[i]) return false;
    }
    final version = data[offset + 17];
    final exchange = data[offset + 18];
    return (version >> 4) == 2 && (exchange == 34 || exchange == 37);
  }

  static Uint8List _payload(int next, Uint8List body) {
    final bb = BytesBuilder()
      ..addByte(next)
      ..addByte(0)
      ..add(_u16(4 + body.length))
      ..add(body);
    return bb.toBytes();
  }

  static Uint8List _u16(int v) =>
      Uint8List(2)..buffer.asByteData().setUint16(0, v);

  static Uint8List _u32(int v) =>
      Uint8List(4)..buffer.asByteData().setUint32(0, v);

  static Uint8List _transform(bool more, int type, int id, int keyLen) {
    final bb = BytesBuilder()
      ..addByte(more ? 3 : 0)
      ..addByte(0)
      ..add(_u16(keyLen > 0 ? 12 : 8))
      ..addByte(type)
      ..addByte(0)
      ..add(_u16(id));
    if (keyLen > 0) {
      bb
        ..add(_u16(0x800e))
        ..add(_u16(keyLen));
    }
    return bb.toBytes();
  }

  static Uint8List _buildIkeSaInit(Uint8List spi, Random rnd) {
    final nonce =
        Uint8List.fromList(List.generate(32, (_) => rnd.nextInt(256)));
    final keData =
        Uint8List.fromList(List.generate(256, (_) => rnd.nextInt(256)));
    keData[0] = 0;

    final transforms = BytesBuilder()
      ..add(_transform(true, 1, 20, 256)) // ENCR AES-GCM-256
      ..add(_transform(true, 2, 5, 0)) // PRF HMAC-SHA2-256
      ..add(_transform(false, 4, 14, 0)); // DH group 14
    final t = transforms.toBytes();
    final proposal = BytesBuilder()
      ..addByte(0)
      ..addByte(0)
      ..add(_u16(8 + t.length))
      ..addByte(1) // proposal #
      ..addByte(1) // protocol IKE
      ..addByte(0) // SPI size
      ..addByte(3) // transform count
      ..add(t);

    final keBody = BytesBuilder()
      ..add(_u16(14))
      ..add(_u16(0))
      ..add(keData);

    final sa = _payload(34, proposal.toBytes());
    final ke = _payload(40, keBody.toBytes());
    final ni = _payload(0, nonce);
    final length = 28 + sa.length + ke.length + ni.length;

    final bb = BytesBuilder()
      ..add(spi)
      ..add(Uint8List(8)) // responder SPI
      ..addByte(33) // next payload SA
      ..addByte(0x20) // version 2.0
      ..addByte(34) // IKE_SA_INIT
      ..addByte(0x08) // initiator
      ..add(_u32(0)) // message ID
      ..add(_u32(length))
      ..add(sa)
      ..add(ke)
      ..add(ni);
    return bb.toBytes();
  }
}
