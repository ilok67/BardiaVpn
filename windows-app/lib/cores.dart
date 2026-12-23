import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'profile.dart';

class Cores {
  static const _files = [
    'charon-svc.exe',
    'swanctl.exe',
    'libgcc_s_seh-1.dll',
    'libwinpthread-1.dll',
    'sing-box.exe',
    'wintun.dll',
  ];

  static Directory get dir {
    final programData =
        Platform.environment['ProgramData'] ?? r'C:\ProgramData';
    return Directory('$programData\\BardiaVpn\\cores');
  }

  static String path(String name) => '${dir.path}\\$name';

  static Future<void> ensureExtracted() async {
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await _restrictAcl();
    for (final name in _files) {
      late final List<int> bytes;
      try {
        final data = await rootBundle.load('assets/cores/$name');
        bytes = data.buffer.asUint8List();
      } catch (_) {
        throw Exception(
            tr('فایل core پیدا نشد: $name\nلطفاً نسخه‌ی کامل را نصب کنید.', 'Core file not found: $name\nPlease install the full version.'));
      }
      try {
        final file = File(path(name));
        // Hash, not just size: a same-size tampered core that the
        // SYSTEM service runs must be replaced.
        final ok = file.existsSync() &&
            file.lengthSync() == bytes.length &&
            sha256.convert(await file.readAsBytes()) ==
                sha256.convert(bytes);
        if (!ok) await file.writeAsBytes(bytes, flush: true);
      } catch (e) {
        throw Exception(
            tr('نوشتن فایل core ناموفق بود: $name\nممکن است فایل قفل باشد؛ برنامه را ببندید و دوباره تلاش کنید.\n$e', 'Could not write core file: $name\nIt may be locked; close the app and try again.\n$e'));
      }
    }
    final conf = File(path('strongswan.conf'));
    final logPath = path('charon.log').replaceAll('\\', '/');
    final confText = [
      'charon-svc {',
      '    filelog {',
      '        charon_log {',
      '            path = "$logPath"',
      '            default = 1',
      '            ike = 2',
      '            cfg = 2',
      '            append = no',
      '            flush_line = yes',
      '        }',
      '    }',
      '    start-scripts {',
      '        swanctl-creds = swanctl --load-creds --noprompt',
      '        swanctl-conns = swanctl --load-conns',
      '    }',
      '}',
      '',
    ].join('\n');
    await conf.writeAsString(confText);
    Directory('${dir.path}\\swanctl\\x509ca').createSync(recursive: true);
  }

  // The IKE service runs these files as SYSTEM, so only
  // administrators and SYSTEM may write in the cores folder.
  static Future<void> _restrictAcl() async {
    try {
      await Process.run('icacls.exe', [
        dir.parent.path,
        '/inheritance:r',
        '/grant:r',
        '*S-1-5-32-544:F', // Administrators
        '*S-1-5-18:F', // SYSTEM
        '/T',
        '/C',
        '/Q',
      ]);
    } catch (_) {}
  }
}
