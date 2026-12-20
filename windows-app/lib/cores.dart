import 'dart:io';

import 'package:flutter/services.dart';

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
    for (final name in _files) {
      try {
        final data = await rootBundle.load('assets/cores/$name');
        final bytes = data.buffer.asUint8List();
        final file = File(path(name));
        if (!file.existsSync() || file.lengthSync() != bytes.length) {
          await file.writeAsBytes(bytes, flush: true);
        }
      } catch (e) {
        throw Exception(
            'فایل core پیدا نشد: $name\nلطفاً نسخه‌ی کامل را نصب کنید.');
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
}
