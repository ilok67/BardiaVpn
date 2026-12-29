import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'backup.dart';
import 'cores.dart';
import 'free_servers.dart';
import 'ikev2.dart';
import 'ping.dart';
import 'profile.dart';
import 'v2ray.dart';

String appVersion = '6.2.2';

Future<bool> _isAdmin() async {
  try {
    final r = await Process.run('fltmc', []);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}

RandomAccessFile? _instanceLock;

void _cleanWarpCache() {
  try {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null) return;
    final packages = Directory('$local\\warp\\packages');
    if (!packages.existsSync()) return;
    final own = File(Platform.resolvedExecutable).parent.path.toLowerCase();
    for (final e in packages.listSync()) {
      if (e is Directory &&
          e.path.toLowerCase() != own &&
          e.uri.pathSegments.where((x) => x.isNotEmpty).last
              .toLowerCase()
              .startsWith('bardia')) {
        try {
          e.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final info = await PackageInfo.fromPlatform();
    if (info.version.isNotEmpty) appVersion = info.version;
  } catch (_) {}
  if (Platform.isWindows && !await _isAdmin()) {
    final exe = Platform.resolvedExecutable.replaceAll("'", "''");
    final r = await Process.run('powershell.exe', [
      '-NoProfile',
      '-WindowStyle',
      'Hidden',
      '-Command',
      "try { Start-Process -FilePath '$exe' -Verb RunAs -ErrorAction Stop } catch { exit 1 }",
    ]);
    if (r.exitCode != 0) {
      await Process.run('powershell.exe', [
        '-NoProfile',
        '-Command',
        "Add-Type -AssemblyName PresentationFramework; "
            "[System.Windows.MessageBox]::Show("
            "'BardiaVpn needs administrator permission to run.', 'BardiaVpn')",
      ]);
    }
    exit(0);
  }

  try {
    final dir = Directory(
        '${Platform.environment['ProgramData'] ?? Directory.systemTemp.path}\\BardiaVpn');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _instanceLock =
        File('${dir.path}\\app.lock').openSync(mode: FileMode.write);
    _instanceLock!.lockSync(FileLock.exclusive);
  } catch (_) {
    exit(0);
  }
  _cleanWarpCache();
  runApp(const BardiaApp());
}

class BardiaApp extends StatelessWidget {
  const BardiaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BardiaVpn',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(

        colorScheme:
            ColorScheme.fromSeed(
              seedColor: const Color(0xFF4ADE80),
              brightness: Brightness.dark,
            ).copyWith(
              primary: const Color(0xFF4ADE80),
              surface: const Color(0xFF0F172A),
              onSurface: const Color(0xFFF1F5F9),
            ),
        scaffoldBackgroundColor: const Color(0xFF020617),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF020617),
          foregroundColor: Color(0xFFF1F5F9),
        ),
        cardTheme: CardThemeData(
          color: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFF334155)),
          ),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: const Color(0xFF0B1730),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: Color(0xFF24364F)),
          ),
        ),
        popupMenuTheme: const PopupMenuThemeData(color: Color(0xFF1E293B)),
      ),
      builder: (context, child) => ValueListenableBuilder<String>(
        valueListenable: appLang,
        builder: (context, lang, _) => Directionality(
          textDirection: lang == 'en' ? TextDirection.ltr : TextDirection.rtl,
          child: child!,
        ),
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WindowListener, TrayListener {
  List<VpnProfile> _profiles = [];
  final Map<String, int?> _pings = {};
  String? _connectedId;
  String? _selectedId;
  String? _busyId;
  bool _busyDisconnect = false;
  String? _closeAction;
  bool _cancelRequested = false;
  int _tab = 0;
  bool _pinging = false;
  bool _fetching = false;

  @override
  void initState() {
    super.initState();
    V2Ray.resetLeftoverProxy();
    Ikev2.restoreWindowsIkeIfNeeded();
    _initTray();
    _loadSettings();
    V2Ray.onUnexpectedExit = () {
      if (!mounted) return;
      final c = _connected;
      if (c != null && c.type == ProfileType.v2ray && _busyId == null) {
        _stopStats();
        setState(() => _connectedId = null);
        _toast(tr('اتصال قطع شد', 'Connection lost'));
        _updateTray();
      }
    };
    _cleanupLeftoverIke();
    ProfileStore.load().then((list) {
      if (!mounted) return;
      setState(() {
        _profiles = list;
        if (_selectedId == null || !_profiles.any((p) => p.id == _selectedId)) {
          final inTab = _tabProfiles;
          _selectedId = inTab.isEmpty ? null : inTab.first.id;
        }
      });
      _updateTray();
    });
  }

  Future<void> _cleanupLeftoverIke() async {
    try {
      if (await Ikev2.isConnected()) await Ikev2.disconnect();
    } catch (_) {}
  }

  int _pingScore(VpnProfile p) {
    if (!_pings.containsKey(p.id)) return 2147483646;
    return _pings[p.id] ?? 2147483647;
  }

  List<VpnProfile> get _tabProfiles {
    final list = _profiles
        .where(
          (p) => p.type == (_tab == 0 ? ProfileType.ikev2 : ProfileType.v2ray),
        )
        .toList();
    list.sort((a, b) {
      final c = _pingScore(a).compareTo(_pingScore(b));
      if (c != 0) return c;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  VpnProfile? get _selected {
    for (final p in _profiles) {
      if (p.id == _selectedId) return p;
    }
    return null;
  }

  VpnProfile? get _connected {
    for (final p in _profiles) {
      if (p.id == _connectedId) return p;
    }
    return null;
  }

  File get _settingsFile {
    final appData =
        Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    final dir = Directory('$appData\\BardiaVpn');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}\\settings.json');
  }

  Future<void> _loadSettings() async {
    try {
      if (!await _settingsFile.exists()) return;
      final j = jsonDecode(
        await _settingsFile.readAsString(),
      ) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        V2Ray.tunMode = j['tun'] as bool? ?? true;
        _tab = j['tab'] == 1 ? 1 : 0;
        _selectedId = j['selected'] as String?;
        appLang.value = j['lang'] == 'fa' ? 'fa' : 'en';
        _closeAction = j['closeAction'] as String?;
      });
      _updateTray();
    } catch (_) {}
  }

  Future<void> _saveSettings() async {
    try {
      await _settingsFile.writeAsString(
        jsonEncode({
          'tun': V2Ray.tunMode,
          'tab': _tab,
          'selected': _selectedId,
          'lang': appLang.value,
          'closeAction': _closeAction,
        }),
      );
    } catch (_) {}
  }

  void _selectTab(int tab) {
    setState(() {
      _tab = tab;
      final inTab = _tabProfiles;
      if (!inTab.any((p) => p.id == _selectedId)) {
        _selectedId = inTab.isEmpty ? null : inTab.first.id;
      }
    });
    _saveSettings();
    _updateTray();
  }

  Future<void> _shareProfile(VpnProfile p) async {
    if (p.type == ProfileType.v2ray) {
      await Clipboard.setData(ClipboardData(text: p.link ?? ''));
      _toast(tr('لینک پروفایل کپی شد', 'Profile link copied'));
      return;
    }
    final o = <String, dynamic>{
      'uuid': '${DateTime.now().microsecondsSinceEpoch}',
      'name': p.name,
      'type': 'ikev2-eap',
      'remote': {
        'addr': p.gateway,
        if (p.port != null) 'port': p.port,
        if (p.remoteId != null && p.remoteId!.isNotEmpty) 'id': p.remoteId,
        if (p.certBase64 != null && p.certBase64!.isNotEmpty)
          'cert': p.certBase64,
      },
      if ((p.username?.isNotEmpty ?? false) ||
          (p.password?.isNotEmpty ?? false))
        'local': {
          if (p.username?.isNotEmpty ?? false) 'eap_id': p.username,
          if (p.password?.isNotEmpty ?? false) 'shared_secret': p.password,
        },
      'split-tunneling': {'block-ipv4': false, 'block-ipv6': p.blockIpv6},
    };
    final base = p.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_');
    final path = await FilePicker.platform.saveFile(
      dialogTitle: tr('اشتراک‌گذاری پروفایل', 'Share profile'),
      fileName: '${base.isEmpty ? 'profile' : base}.bvp',
    );
    if (path == null) return;
    await File(path)
        .writeAsString(const JsonEncoder.withIndent('  ').convert(o));
    _toast(tr('پروفایل ذخیره شد', 'Profile saved'));
  }

  Future<void> _showLog() async {
    Future<String> tail(String name) async {
      try {
        final lines = await File(Cores.path(name)).readAsLines();
        final start = lines.length > 300 ? lines.length - 300 : 0;
        return lines.sublist(start).join('\n');
      } catch (_) {
        return tr('لاگی نیست', 'No log');
      }
    }

    final charon = await tail('charon.log');
    final singbox = await tail('singbox.log');
    if (!mounted) return;
    showDialog<void>(
      context: context,
      builder: (context) => DefaultTabController(
        length: 2,
        child: AlertDialog(
          title: Text(tr('لاگ', 'Log')),
          content: SizedBox(
            width: 640,
            height: 420,
            child: Column(
              children: [
                const TabBar(
                  tabs: [
                    Tab(text: 'IKEv2'),
                    Tab(text: 'sing-box'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      for (final text in [charon, singbox])
                        SingleChildScrollView(
                          child: SelectableText(
                            text,
                            textAlign: TextAlign.start,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('بستن', 'Close')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addManualIkev2() async {
    final name = TextEditingController();
    final gateway = TextEditingController();
    final port = TextEditingController();
    final username = TextEditingController();
    final password = TextEditingController();
    final remoteId = TextEditingController();
    final cert = TextEditingController();
    var blockIpv6 = false;
    Widget field(
      TextEditingController c,
      String label, {
      bool obscure = false,
    }) => TextField(
      controller: c,
      obscureText: obscure,
      textDirection: TextDirection.ltr,
      decoration: InputDecoration(labelText: label),
    );
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(tr('پروفایل دستی IKEv2', 'Manual IKEv2 profile')),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  field(name, tr('نام', 'Name')),
                  field(gateway, tr('سرور (gateway)', 'Server (gateway)')),
                  field(port, tr('پورت (خالی = 500)', 'Port (empty = 500)')),
                  field(username, tr('نام کاربری', 'Username')),
                  field(password, tr('رمز', 'Password'), obscure: true),
                  field(
                    remoteId,
                    tr('Remote ID (اختیاری)', 'Remote ID (optional)'),
                  ),
                  field(
                    cert,
                    tr(
                      'گواهی CA به صورت base64 (اختیاری)',
                      'CA certificate, base64 (optional)',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('لغو', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('افزودن', 'Add')),
            ),
          ],
        ),
      ),
    );
    if (ok != true || gateway.text.trim().isEmpty) return;
    final p = VpnProfile(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.text.trim().isEmpty ? gateway.text.trim() : name.text.trim(),
      type: ProfileType.ikev2,
      gateway: gateway.text.trim(),
      port: int.tryParse(port.text.trim()),
      username: username.text.trim(),
      password: password.text,
      remoteId: remoteId.text.trim(),
      certBase64: cert.text.trim(),
      blockIpv6: blockIpv6,
    );
    setState(() {
      _profiles.add(p);
      _tab = 0;
      _selectedId = p.id;
    });
    await _save();
    await _saveSettings();
  }

  Future<void> _save() => ProfileStore.save(_profiles);

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _importFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['bvp', 'sswan', 'json', 'txt'],
    );
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final text = await File(path).readAsString();
      setState(() => _profiles.add(VpnProfile.fromSswan(text)));
      await _save();
      _toast(tr('پروفایل اضافه شد', 'Profile added'));
    } catch (e) {
      _toast(tr('فایل پروفایل معتبر نیست', 'Invalid profile file'));
    }
  }

  Future<String?> _askText(String title, String hint) async {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          maxLines: 3,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('لغو', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(tr('افزودن', 'Add')),
          ),
        ],
      ),
    );
  }

  Future<void> _addLink() async {
    final link = await _askText(
      tr('افزودن لینک V2Ray', 'Add V2Ray link'),
      'vless://  vmess://  trojan://  ss://',
    );
    if (link == null || link.isEmpty) return;
    try {
      setState(() => _profiles.add(VpnProfile.fromLink(link)));
      await _save();
    } catch (_) {
      _toast(tr('لینک معتبر نیست', 'Invalid link'));
    }
  }

  Future<String?> _pickLocation() async {
    String selected = FreeServers.locationOptions.first.code;
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(tr('دریافت سرور رایگان', 'Get free servers')),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr(
                    'کشور را انتخاب کنید و دریافت را بزنید.',
                    'Choose a country and tap Get.',
                  ),
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  value: selected,
                  items: [
                    for (final o in FreeServers.locationOptions)
                      DropdownMenuItem(
                        value: o.code,
                        child: Text(o.label, textDirection: TextDirection.ltr),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setLocal(() => selected = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('لغو', 'Cancel')),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, selected),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF4ADE80),
                foregroundColor: const Color(0xFF04210F),
                minimumSize: const Size(0, 48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              icon: const Icon(Icons.add),
              label: Text(tr('دریافت سرور رایگان', 'Get free servers')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _fetchServers() async {
    if (_fetching) return;
    final location = await _pickLocation();
    if (location == null) return;
    setState(() => _fetching = true);
    try {
      final fetched = await FreeServers.fetch(location);

      final known = _profiles.map(_dedupKey).toSet();
      var added = 0;
      for (final profile in fetched) {
        if (!known.add(_dedupKey(profile))) continue;
        _profiles.add(profile);
        added++;
      }
      setState(() {});
      await _save();
      _toast(tr('$added سرور اضافه شد', '$added servers added'));
    } catch (e) {
      _toast(tr('گرفتن سرور ناموفق بود: $e', 'Failed to fetch servers: $e'));
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<void> _addSubscription() async {
    final url = await _askText(tr('سابسکریپشن', 'Subscription'), 'https://...');
    if (url == null || url.isEmpty) return;
    try {
      final links = await Backup.fetchSubscription(url);
      final known = _profiles.map((p) => p.link).toSet();
      var added = 0;
      for (final link in links) {
        if (!known.add(link)) continue;
        try {
          _profiles.add(VpnProfile.fromLink(link));
          added++;
        } catch (_) {}
      }
      setState(() {});
      await _save();
      _toast(
        tr(
          '$added پروفایل از سابسکریپشن اضافه شد',
          '$added profiles added from subscription',
        ),
      );
    } catch (e) {
      _toast(tr('گرفتن سابسکریپشن ناموفق بود', 'Failed to fetch subscription'));
    }
  }

  Future<void> _exportBackup() async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: tr('بک‌آپ پروفایل‌ها', 'Back up profiles'),
      fileName: 'bardia-vpn-backup.bv',
    );
    if (path == null) return;
    await File(path).writeAsString(Backup.exportJson(_profiles));
    _toast(tr('بک‌آپ ذخیره شد', 'Backup saved'));
  }

  Future<void> _importBackup() async {
    final result = await FilePicker.platform.pickFiles();
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final imported = Backup.importJson(await File(path).readAsString());
      final known = _profiles.map((p) => p.id).toSet();
      var added = 0;
      for (final p in imported) {
        if (known.add(p.id)) {
          _profiles.add(p);
          added++;
        }
      }
      setState(() {});
      await _save();
      _toast(tr('$added پروفایل برگردانده شد', '$added profiles restored'));
    } catch (e) {
      _toast(tr('فایل بک‌آپ معتبر نیست', 'Invalid backup file'));
    }
  }

  Future<void> _pingAll() async {
    setState(() => _pinging = true);
    final targets = _tabProfiles;
    const batch = 8;
    for (var i = 0; i < targets.length; i += batch) {
      final chunk = targets.skip(i).take(batch);
      await Future.wait(
        chunk.map((p) async {
          _pings[p.id] = await ProfilePing.ping(p);
          if (mounted) setState(() {});
        }),
      );
    }
    if (mounted) setState(() => _pinging = false);
  }

  Future<void> _deleteNoPing() async {
    final before = _profiles.length;
    final removedIds = <String>{};
    final tabType = _tab == 0 ? ProfileType.ikev2 : ProfileType.v2ray;
    _profiles.removeWhere((p) {
      final drop = p.id != _connectedId &&
          p.type == tabType &&
          _pings.containsKey(p.id) &&
          _pings[p.id] == null;
      if (drop) removedIds.add(p.id);
      return drop;
    });
    if (removedIds.contains(_connectedId)) _connectedId = null;
    if (removedIds.contains(_selectedId)) _selectedId = null;
    setState(() {});
    await _save();
    _updateTray();
    _toast(
      tr(
        '${before - _profiles.length} پروفایل بدون پینگ حذف شد',
        '${before - _profiles.length} profiles without ping deleted',
      ),
    );
  }

  String _dedupKey(VpnProfile p) {
    if (p.type == ProfileType.v2ray && p.link != null) {
      return 'link:${p.link}';
    }
    if (p.gateway != null) {
      return '${p.type.name}:${p.gateway}:${p.port}:${p.username ?? ''}';
    }
    return 'id:${p.id}';
  }

  Future<void> _checkUpdate() async {
    try {
      final client = HttpClient();
      final req = await client.getUrl(
        Uri.parse(
          'https://api.github.com/repos/ilok67/BardiaVpn/releases/latest',
        ),
      );
      req.headers.set(HttpHeaders.userAgentHeader, 'BardiaVpn');
      final resp = await req.close();
      if (resp.statusCode != 200) {
        client.close();
        throw Exception('HTTP ${resp.statusCode}');
      }
      final body = await resp.transform(utf8.decoder).join();
      client.close();
      final j = jsonDecode(body) as Map<String, dynamic>;
      final tag = (j['tag_name'] as String? ?? '').replaceFirst('v', '');
      if (tag.isNotEmpty && _isNewer(tag, appVersion)) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('نسخه‌ی جدید', 'New version')),
            content: Text(
              tr(
                'نسخه‌ی $tag منتشر شده (فعلی: $appVersion).',
                'Version $tag is out (current: $appVersion).',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(tr('بستن', 'Close')),
              ),
              FilledButton(
                onPressed: () {
                  Process.run('cmd', ['/c', 'start', '', j['html_url']]);
                  Navigator.pop(context);
                },
                child: Text(tr('دانلود', 'Download')),
              ),
            ],
          ),
        );
      } else {
        _toast(tr('آخرین نسخه را داری', 'You have the latest version'));
      }
    } catch (e) {
      _toast(tr('بررسی آپدیت ناموفق بود', 'Update check failed'));
    }
  }

  bool _isNewer(String a, String b) {
    final x = a.split('.'), y = b.split('.');
    for (var i = 0; i < 3; i++) {
      final n = i < x.length ? int.tryParse(x[i]) ?? 0 : 0;
      final m = i < y.length ? int.tryParse(y[i]) ?? 0 : 0;
      if (n != m) return n > m;
    }
    return false;
  }

  Future<void> _editProfile(VpnProfile p) async {
    final nameC = TextEditingController(text: p.name);
    final gatewayC = TextEditingController(text: p.gateway ?? '');
    final portC = TextEditingController(text: p.port?.toString() ?? '');
    final userC = TextEditingController(text: p.username ?? '');
    final passC = TextEditingController(text: p.password ?? '');
    final remoteIdC = TextEditingController(text: p.remoteId ?? '');
    final certC = TextEditingController(text: p.certBase64 ?? '');
    final linkC = TextEditingController(text: p.link ?? '');
    var blockIpv6 = p.blockIpv6;
    Widget field(TextEditingController c, String label,
            {bool obscure = false, int maxLines = 1}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextField(
            controller: c,
            obscureText: obscure,
            maxLines: maxLines,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: label),
          ),
        );
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(tr('ویرایش پروفایل', 'Edit profile')),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  field(nameC, tr('نام', 'Name')),
                  if (p.type == ProfileType.ikev2) ...[
                    field(gatewayC, tr('سرور (Gateway)', 'Gateway')),
                    field(portC, tr('پورت (خالی = 500)', 'Port (empty = 500)')),
                    field(userC, tr('نام کاربری', 'Username')),
                    field(passC, tr('رمز', 'Password'), obscure: true),
                    field(remoteIdC, 'Remote ID'),
                    field(certC, tr('گواهی CA (base64)', 'CA certificate (base64)'),
                        maxLines: 3),
                  ] else
                    field(linkC, 'Link', maxLines: 3),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('لغو', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('ذخیره', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      setState(() {
        p.name = nameC.text.trim();
        if (p.type == ProfileType.ikev2) {
          p.gateway = gatewayC.text.trim();
          p.port = int.tryParse(portC.text.trim());
          p.username = userC.text.trim();
          p.password = passC.text;
          p.remoteId =
              remoteIdC.text.trim().isEmpty ? null : remoteIdC.text.trim();
          p.certBase64 =
              certC.text.trim().isEmpty ? null : certC.text.trim();
          p.blockIpv6 = blockIpv6;
        } else {
          p.link = linkC.text.trim();
        }
      });
      await _save();
      _updateTray();
    }
  }

  Future<void> _deleteProfile(VpnProfile p) async {
    if (_connectedId == p.id) {
      try {
        if (p.type == ProfileType.ikev2) {
          await Ikev2.disconnect();
        } else {
          await V2Ray.disconnect();
        }
      } catch (_) {}
      _connectedId = null;
      _stopStats();
    }
    if (_selectedId == p.id) _selectedId = null;
    setState(() => _profiles.remove(p));
    await _save();
    _updateTray();
  }

  Future<void> _toggle(VpnProfile p) async {
    if (_busyId != null && _busyId != p.id) {
      final ok = await _confirmSwitch(p);
      if (!ok) return;
      await _cancelConnect();
      while (_busyId != null) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    } else if (_busyId != null) {
      return;
    }
    if (_connectedId != null && _connectedId != p.id) {
      final ok = await _confirmSwitch(p);
      if (!ok) return;
    }
    _cancelRequested = false;
    setState(() {
      _selectedId = p.id;
      _busyId = p.id;
      _busyDisconnect = _connectedId == p.id;
    });
    _saveSettings();
    try {
      if (_connectedId == p.id) {
        if (p.type == ProfileType.ikev2) {
          await Ikev2.disconnect();
        } else {
          await V2Ray.disconnect();
        }
        _stopStats();
        setState(() => _connectedId = null);
        _toast(tr('قطع شد', 'Disconnected'));
      } else {
        if (_connectedId != null) {
          await Ikev2.disconnect();
          await V2Ray.disconnect();
          _stopStats();
          setState(() => _connectedId = null);
        }
        if (_cancelRequested) return;
        if (p.type == ProfileType.ikev2) {
          await Ikev2.connect(p);
        } else {
          await V2Ray.connect(p);
        }
        if (_cancelRequested) {
          if (p.type == ProfileType.ikev2) {
            await Ikev2.disconnect();
          } else {
            await V2Ray.disconnect();
          }
          _stopStats();
          return;
        }
        setState(() => _connectedId = p.id);
        _startStats();
        if (p.type == ProfileType.v2ray && !V2Ray.tunMode) {
          _toast(
            tr(
              'متصل شد؛ پروکسی: 127.0.0.1:${V2Ray.proxyPort}',
              'Connected; proxy: 127.0.0.1:${V2Ray.proxyPort}',
            ),
          );
        } else {
          _toast(tr('متصل شد', 'Connected'));
        }
      }
    } catch (e) {
      if (!_cancelRequested) _toast('$e');
    } finally {
      if (mounted) setState(() => _busyId = null);
      _updateTray();
    }
  }

  Future<bool> _confirmSwitch(VpnProfile p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('تغییر اتصال', 'Switch connection')),
        content: Text(tr(
          'اتصال فعلی قطع و به «${_displayName(p.name)}» وصل شود؟',
          'Disconnect the current connection and connect to "${_displayName(p.name)}"?',
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('لغو', 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('بله', 'Yes')),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _cancelConnect() async {
    if (_cancelRequested) return;
    _cancelRequested = true;
    _stopStats();
    if (mounted) {
      setState(() {
        _connectedId = null;
      });
    }
    _updateTray();
    _toast(tr('اتصال لغو شد', 'Connection cancelled'));
    V2Ray.cancelConnect();
    unawaited(Ikev2.cancelConnect());
  }

  void _openUrl(String url) {
    Process.start('cmd', ['/c', 'start', '', url]);
  }

  void _showAbout() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Directionality(
          textDirection: appLang.value == 'en'
              ? TextDirection.ltr
              : TextDirection.rtl,
          child: _AboutPage(openUrl: _openUrl),
        ),
      ),
    );
  }

  void _showHelp() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Directionality(
          textDirection: appLang.value == 'en'
              ? TextDirection.ltr
              : TextDirection.rtl,
          child: const _HelpPage(),
        ),
      ),
    );
  }

  Future<void> _initTray() async {
    try {
      await windowManager.ensureInitialized();
      await windowManager.setPreventClose(true);
      await windowManager.setMaximizable(false);
      await windowManager.setResizable(false);
      windowManager.addListener(this);
      if (!Cores.dir.existsSync()) {
        Cores.dir.createSync(recursive: true);
      }
      final iconFile = File(Cores.path('app_icon.ico'));
      final iconData = await rootBundle.load('assets/app_icon.ico');
      await iconFile.writeAsBytes(iconData.buffer.asUint8List());
      await trayManager.setIcon(iconFile.path);
      trayManager.addListener(this);
      await _updateTray();
    } catch (_) {}
  }

  Future<void> _updateTray() async {
    try {
      final connected = _connected;
      await trayManager.setToolTip(
        connected != null
            ? tr(
                'بردیا وی‌پی‌ان — متصل: ${connected.name}',
                'Bardia VPN — connected: ${connected.name}',
              )
            : tr(
                'بردیا وی‌پی‌ان — وی‌پی‌ان فعال نیست',
                'Bardia VPN — VPN is off',
              ),
      );
      await trayManager.setContextMenu(
        Menu(
          items: [
            MenuItem(key: 'show', label: tr('نمایش برنامه', 'Show app')),
            MenuItem(
              key: 'toggle',
              label: connected != null
                  ? tr('قطع اتصال', 'Disconnect')
                  : (_selected != null
                        ? tr(
                            'اتصال: ${_selected!.name}',
                            'Connect: ${_selected!.name}',
                          )
                        : tr('اتصال', 'Connect')),
              disabled: connected == null && _selected == null,
            ),
            MenuItem.separator(),
            MenuItem(key: 'exit', label: tr('خروج', 'Exit')),
          ],
        ),
      );
    } catch (_) {}
  }

  Future<void> _exitApp() async {
    try {
      await Ikev2.disconnect();
    } catch (_) {}
    try {
      await V2Ray.disconnect();
    } catch (_) {}
    await trayManager.destroy();
    await windowManager.destroy();
    exit(0);
  }

  @override
  void onWindowClose() async {
    if (_closeAction == 'tray') {
      windowManager.hide();
      return;
    }
    if (_closeAction == 'exit') {
      await _exitApp();
      return;
    }
    var remember = false;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(tr('بستن برنامه', 'Close app')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr(
                'برنامه بسته شود یا به سینی سیستم برود؟',
                'Close the app or minimize to tray?',
              )),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(tr('انتخابم را به خاطر بسپار', 'Remember my choice')),
                value: remember,
                onChanged: (v) => setLocal(() => remember = v ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: Text(tr('لغو', 'Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'tray'),
              child: Text(tr('سینی سیستم', 'Tray')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'exit'),
              child: Text(tr('بستن', 'Close')),
            ),
          ],
        ),
      ),
    );
    if (choice == 'tray' || choice == 'exit') {
      if (remember) {
        _closeAction = choice;
        _saveSettings();
      }
      if (choice == 'tray') {
        windowManager.hide();
      } else {
        await _exitApp();
      }
    }
  }
  @override
  void onTrayIconMouseDown() {
    windowManager.show();
    windowManager.focus();
  }

  @override
  void onTrayIconRightMouseDown() {
    trayManager.popUpContextMenu();
  }

  @override
  void onTrayMenuItemClick(MenuItem menuItem) async {
    switch (menuItem.key) {
      case 'show':
        await windowManager.show();
        await windowManager.focus();
      case 'toggle':
        final target = _connected ?? _selected;
        if (target != null) await _toggle(target);
      case 'exit':
        await _exitApp();
    }
  }

  Timer? _statsTimer;
  DateTime? _connectedAt;
  int? _baseRx;
  int? _baseTx;
  int? _prevRx;
  int? _prevTx;
  DateTime? _prevAt;
  final ValueNotifier<String> _statsLine = ValueNotifier('');
  (int, int)? _lastIo;
  String _lastDownSpeed = '—';
  String _lastUpSpeed = '—';
  bool _statsBusy = false;
  int _statsGen = 0;

  Future<(int, int)?> _readTraffic() async {
    try {
      final r = await Process.run('netstat', ['-e']);
      for (final line in (r.stdout as String).split('\n')) {
        final parts = line.trim().split(RegExp(r'\s+'));

        if (parts.length == 3 && int.tryParse(parts[0]) == null) {
          final rx = int.tryParse(parts[1]);
          final tx = int.tryParse(parts[2]);
          if (rx != null && tx != null) return (rx, tx);
        }
      }
    } catch (_) {}
    return null;
  }

  String _formatBytes(int n) {
    if (n < 0) n = 0;
    if (n < 1024) return '$n B';
    var v = n.toDouble();
    const units = ['KB', 'MB', 'GB', 'TB'];
    var i = -1;
    while (v >= 1024 && i < units.length - 1) {
      v /= 1024;
      i++;
    }
    return '${v.toStringAsFixed(1)} ${units[i]}';
  }

  int _statsTicks = 0;

  Future<void> _statsTick() async {
    if (_statsBusy) return;
    _statsBusy = true;
    final gen = _statsGen;
    try {
      _statsTicks++;
      final c = _connected;
      if (c != null &&
          c.type == ProfileType.ikev2 &&
          _busyId == null &&
          _statsTicks % 10 == 0) {
        try {
          if (!await Ikev2.isConnected() &&
              mounted &&
              _statsGen == gen &&
              _connectedId == c.id &&
              _busyId == null) {
            _stopStats();
            setState(() => _connectedId = null);
            _toast(tr('اتصال قطع شد', 'Connection lost'));
            _updateTray();
            return;
          }
        } catch (_) {}
      }
      if (_connectedId == null || _connectedAt == null) return;
      final fresh = _statsTicks.isOdd || _lastIo == null;
      final io = fresh ? await _readTraffic() : _lastIo;
      if (io != null) _lastIo = io;
      if (!mounted || _statsGen != gen || _connectedId == null) return;
      final now = DateTime.now();
      final connectedAt = _connectedAt;
      if (connectedAt == null) return;
      var downTotal = '—';
      var upTotal = '—';
      if (io != null) {
        _baseRx ??= io.$1;
        _baseTx ??= io.$2;
        downTotal = _formatBytes(io.$1 - _baseRx!);
        upTotal = _formatBytes(io.$2 - _baseTx!);
        if (fresh && _prevRx != null && _prevAt != null) {
          final sec =
              now.difference(_prevAt!).inMilliseconds / 1000.0;
          if (sec >= 0.2) {
            _lastDownSpeed =
                '${_formatBytes(((io.$1 - _prevRx!) / sec).round())}/s';
            _lastUpSpeed =
                '${_formatBytes(((io.$2 - _prevTx!) / sec).round())}/s';
          }
        }
        if (fresh) {
          _prevRx = io.$1;
          _prevTx = io.$2;
          _prevAt = now;
        }
      }
      final elapsed = now.difference(connectedAt).inSeconds;
      final time =
          '${(elapsed ~/ 3600).toString().padLeft(2, '0')}:${((elapsed % 3600) ~/ 60).toString().padLeft(2, '0')}:${(elapsed % 60).toString().padLeft(2, '0')}';
      _statsLine.value = tr(
        'مدت $time\nدانلود $_lastDownSpeed  ·  $downTotal\nآپلود $_lastUpSpeed  ·  $upTotal',
        'Time $time\nDown $_lastDownSpeed  ·  $downTotal\nUp $_lastUpSpeed  ·  $upTotal',
      );
    } finally {
      _statsBusy = false;
    }
  }

  void _startStats() {
    _statsGen++;
    _connectedAt = DateTime.now();
    _baseRx = null;
    _baseTx = null;
    _prevRx = null;
    _prevTx = null;
    _prevAt = null;
    _lastIo = null;
    _lastDownSpeed = '—';
    _lastUpSpeed = '—';
    _statsTicks = 0;
    _statsLine.value = '';
    _statsTimer?.cancel();
    _statsTimer =
        Timer.periodic(const Duration(seconds: 1), (_) => _statsTick());
    _statsTick();
  }

  void _stopStats() {
    _statsGen++;
    _statsTimer?.cancel();
    _statsTimer = null;
    _connectedAt = null;
    _lastIo = null;
    _statsLine.value = '';
  }

  void _showMenuPanel() {
    final items = <(IconData, String, bool, VoidCallback)>[
      (
        Icons.add_circle_outline,
        tr('پروفایل دستی IKEv2', 'Manual IKEv2 profile'),
        false,
        _addManualIkev2,
      ),
      (Icons.link, tr('لینک V2Ray', 'V2Ray link'), false, _addLink),
      (
        Icons.file_open_outlined,
        tr('فایل پروفایل', 'Profile file'),
        false,
        _importFile,
      ),
      (
        Icons.subscriptions_outlined,
        tr('سابسکریپشن', 'Subscription'),
        false,
        _addSubscription,
      ),
      (Icons.backup_outlined, tr('بک‌آپ', 'Backup'), false, _exportBackup),
      (
        Icons.restore,
        tr('برگرداندن بک‌آپ', 'Restore backup'),
        false,
        _importBackup,
      ),
      (
        Icons.delete_sweep_outlined,
        tr('حذف پروفایل‌های بدون پینگ', 'Delete profiles without ping'),
        true,
        _deleteNoPing,
      ),
      (Icons.article_outlined, tr('مشاهده‌ی لاگ', 'View log'), false, _showLog),
      (
        Icons.refresh,
        tr('بررسی آپدیت', 'Check for updates'),
        false,
        _checkUpdate,
      ),
      (Icons.help_outline, tr('راهنما', 'Help'), false, _showHelp),
      (Icons.info_outline, tr('درباره', 'About'), false, _showAbout),
    ];
    showDialog<void>(
      context: context,
      builder: (context) => Directionality(
        textDirection: appLang.value == 'en'
            ? TextDirection.ltr
            : TextDirection.rtl,
        child: Align(
          alignment: AlignmentDirectional.topStart,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 64, 8, 8),
            child: Material(
              color: Colors.transparent,
              child: Container(
                width: 290,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E293B),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF334155)),
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height - 90,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.asset(
                                  'assets/icon.png',
                                  width: 40,
                                  height: 40,
                                ),
                              ),
                              SizedBox(width: 12),
                              Text(
                                tr('بردیا وی‌پی‌ان', 'Bardia VPN'),
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Divider(
                          color: Color(0xFF334155),
                          height: 1,
                          indent: 6,
                          endIndent: 6,
                        ),
                        const SizedBox(height: 6),
                        for (final (icon, title, danger, action) in items)
                          InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              Navigator.pop(context);
                              action();
                            },
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 52),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    icon,
                                    size: 24,
                                    color: danger
                                        ? const Color(0xFFF87171)
                                        : const Color(0xFF4ADE80),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Text(
                                      title,
                                      style: const TextStyle(
                                        color: Color(0xFFF1F5F9),
                                        fontSize: 15,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            appLang.value = appLang.value == 'en' ? 'fa' : 'en';
                            _saveSettings();
                            _updateTray();
                            Navigator.pop(context);
                            setState(() {});
                          },
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 52),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.language,
                                  size: 24,
                                  color: Color(0xFF4ADE80),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Text(
                                    tr('زبان: فارسی', 'Language: English'),
                                    style: const TextStyle(
                                      color: Color(0xFFF1F5F9),
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                Text(
                                  appLang.value == 'en' ? 'فارسی' : 'English',
                                  style: const TextStyle(
                                    color: Color(0xFF94A3B8),
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        StatefulBuilder(
                          builder: (context, setLocal) => Container(
                            constraints: const BoxConstraints(minHeight: 52),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.settings_ethernet,
                                  size: 24,
                                  color: Color(0xFF4ADE80),
                                ),
                                const SizedBox(width: 16),
                                const Expanded(
                                  child: Text(
                                    'TUN (V2Ray)',
                                    style: TextStyle(
                                      color: Color(0xFFF1F5F9),
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                Switch(
                                  value: V2Ray.tunMode,
                                  onChanged: _connectedId != null
                                      ? null
                                      : (v) {
                                          setLocal(() => V2Ray.tunMode = v);
                                          setState(() {});
                                          _saveSettings();
                                        },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const _cyan = Color(0xFF12CFF3);
  static const _muted = Color(0xFF94A3B8);

  Widget _statusCard() {
    final connected = _connected;
    final busy = _busyId != null;
    final String stateText;
    if (busy) {
      stateText = _busyDisconnect
          ? tr('در حال قطع…', 'Disconnecting…')
          : tr('در حال اتصال…', 'Connecting…');
    } else if (connected != null) {
      stateText = tr('متصل', 'Connected');
    } else {
      stateText = tr('وی‌پی‌ان فعال نیست', 'VPN is off');
    }
    final shownProfile = connected ?? _selected;
    final canCancel = busy && !_busyDisconnect;
    final canAct =
        canCancel || (!busy && (connected != null || _selected != null));
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0B1730),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF24364F)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'VPN CONNECTION',
            textDirection: TextDirection.ltr,
            style: TextStyle(
              color: _cyan,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.88,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              SizedBox(
                width: 82,
                child: Text(
                  tr('وضعیت:', 'Status:'),
                  style: TextStyle(color: _muted, fontSize: 13),
                ),
              ),
              Expanded(
                child: Text(
                  stateText,
                  style: TextStyle(
                    color: connected != null && !busy
                        ? const Color(0xFF4ADE80)
                        : const Color(0xFFCBD5E1),
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          if (shownProfile != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox(
                  width: 82,
                  child: Text(
                    tr('پروفایل:', 'Profile:'),
                    style: TextStyle(color: _muted, fontSize: 13),
                  ),
                ),
                Expanded(
                  child: Text(
                    _displayName(shownProfile.name),
                    style: const TextStyle(
                      color: Color(0xFFF8FAFC),
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ],
          ValueListenableBuilder<String>(
            valueListenable: _statsLine,
            builder: (context, statsLine, _) {
              if (connected == null || statsLine.isEmpty) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  statsLine,
                  style: const TextStyle(
                    color: Color(0xFFCBD5E1),
                    fontSize: 13,
                    height: 1.5,
                  ),
                ),
              );
            },
          ),
          if (busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(
              color: _cyan,
              backgroundColor: Color(0xFF071329),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton(
              onPressed: canCancel
                  ? _cancelConnect
                  : canAct
                      ? () => _toggle(connected ?? _selected!)
                      : null,
              style: OutlinedButton.styleFrom(
                backgroundColor: canAct
                    ? const Color(0xFF12344A)
                    : const Color(0xFF253247),
                foregroundColor: Colors.white,
                disabledForegroundColor: _muted,
                disabledBackgroundColor: const Color(0xFF253247),
                side: BorderSide(
                  color: canAct ? _cyan : const Color(0xFF253247),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
              child: Text(
                canCancel
                    ? tr('لغو اتصال', 'Cancel')
                    : connected != null
                        ? tr('قطع اتصال', 'Disconnect')
                        : tr('اتصال', 'Connect'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabs() {
    Widget tab(int index, String label) {
      final selected = _tab == index;
      return Expanded(
        child: GestureDetector(
          onTap: () => _selectTab(index),
          child: Container(
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? const Color(0xFF12344A) : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              border: selected ? Border.all(color: _cyan) : null,
            ),
            child: Text(
              label,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                color: selected ? Colors.white : _muted,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF071329),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF24364F)),
      ),
      child: Row(children: [tab(0, 'IKEv2'), tab(1, 'sing-box')]),
    );
  }


  String? _flagCode(String name) {
    final runes = name.runes.toList();
    if (runes.length >= 2 &&
        runes[0] >= 0x1F1E6 &&
        runes[0] <= 0x1F1FF &&
        runes[1] >= 0x1F1E6 &&
        runes[1] <= 0x1F1FF) {
      return String.fromCharCodes(
          [runes[0] - 0x1F1E6 + 0x41, runes[1] - 0x1F1E6 + 0x41]);
    }
    return null;
  }

  String _displayName(String name) {
    var n = name;
    if (_flagCode(n) != null) {
      n = String.fromCharCodes(n.runes.skip(2));
    }
    return n.replaceFirst(RegExp(r'^\s*🌐\s*'), '').trim();
  }

  Widget _profileCard(VpnProfile p) {
    final connected = _connectedId == p.id;
    final selected = _selectedId == p.id;
    final busy = _busyId == p.id;
    final ping = _pings[p.id];
    final highlighted = connected || selected;
    Widget iconBtn(IconData icon, String tip, VoidCallback? onTap) {
      return IconButton(
        icon: Icon(icon, size: 20),
        color: _muted,
        tooltip: tip,
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        padding: const EdgeInsets.all(8),
        onPressed: onTap,
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: highlighted ? const Color(0xFF163A2A) : const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: highlighted
              ? const Color(0xFF4ADE80)
              : const Color(0xFF334155),
          width: highlighted ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: busy ? null : () => _toggle(p),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _displayName(p.name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFFF1F5F9),
                      ),
                    ),
                  ),
                  if (busy)
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  iconBtn(
                    Icons.share_outlined,
                    tr('اشتراک‌گذاری', 'Share'),
                    busy ? null : () => _shareProfile(p),
                  ),
                  iconBtn(
                    Icons.edit_outlined,
                    tr('ویرایش', 'Edit'),
                    busy ? null : () => _editProfile(p),
                  ),
                  iconBtn(
                    Icons.delete_outline,
                    tr('حذف', 'Delete'),
                    busy ? null : () => _deleteProfile(p),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Directionality(
                textDirection: appLang.value == 'en'
                    ? TextDirection.ltr
                    : TextDirection.rtl,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        p.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: appLang.value == 'en'
                            ? TextAlign.left
                            : TextAlign.right,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(color: _muted, fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      _pings.containsKey(p.id)
                          ? (ping != null
                                ? '$ping ms'
                                : tr('بدون پاسخ', 'No reply'))
                          : '—',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        color: !_pings.containsKey(p.id)
                            ? Colors.white60
                            : (ping != null
                                  ? const Color(0xFF4ADE80)
                                  : const Color(0xFFEF4444)),
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _statsTimer?.cancel();
    _statsLine.dispose();
    windowManager.removeListener(this);
    trayManager.removeListener(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabProfiles = _tabProfiles;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.menu),
          tooltip: tr('منو', 'Menu'),
          onPressed: _showMenuPanel,
        ),
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset('assets/icon.png', width: 32, height: 32),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: _pinging
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.speed),
            tooltip: tr('پینگ', 'Ping'),
            onPressed: _pinging ? null : _pingAll,
          ),
        ],
      ),
      body: Column(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.45,
            ),
            child: SingleChildScrollView(child: _statusCard()),
          ),
          _tabs(),
          Expanded(
            child: tabProfiles.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tr('پروفایلی وجود ندارد.', 'No profiles.'),
                          style: TextStyle(color: _muted),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _fetching ? null : _fetchServers,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF4ADE80),
                            foregroundColor: const Color(0xFF04210F),
                            minimumSize: const Size(0, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          icon: const Icon(Icons.add),
                          label: Text(tr('دریافت سرور', 'Get server')),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(top: 2, bottom: 88),
                    itemCount: tabProfiles.length,
                    itemBuilder: (context, i) => _profileCard(tabProfiles[i]),
                  ),
          ),
        ],
      ),
      floatingActionButton: tabProfiles.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _fetching ? null : _fetchServers,
              backgroundColor: const Color(0xFF4ADE80),
              foregroundColor: const Color(0xFF04210F),
              icon: _fetching
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFF04210F),
                      ),
                    )
                  : const Icon(Icons.add),
              label: Text(
                _fetching
                    ? tr('در حال دریافت سرورها…', 'Fetching servers…')
                    : tr('دریافت سرور', 'Get server'),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
    );
  }
}

Widget _iconCircle(IconData icon, Color accent, {double size = 40}) {
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: accent.withValues(alpha: 0.15),
      shape: BoxShape.circle,
    ),
    child: Icon(icon, color: accent, size: size / 2 + 2),
  );
}

Widget _styledCard({required Widget child}) {
  return Container(
    decoration: BoxDecoration(
      color: const Color(0xFF1E293B),
      borderRadius: BorderRadius.circular(22),
      border: Border.all(color: const Color(0xFF334155)),
    ),
    child: child,
  );
}

Widget _sectionTitle(IconData icon, Color accent, String title) {
  return Padding(
    padding: const EdgeInsets.all(14),
    child: Row(
      children: [
        _iconCircle(icon, accent),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: Color(0xFFF1F5F9),
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    ),
  );
}

class _AboutPage extends StatelessWidget {
  final void Function(String url) openUrl;
  const _AboutPage({required this.openUrl});

  Widget _chip(String text, {bool filled = false}) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 3),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: filled
            ? const Color(0xFF0F3D2A)
            : Colors.white.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: filled ? const Color(0xFFF0FDF4) : const Color(0xFF04210F),
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _infoRow(IconData icon, Color accent, String title, String sub) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      child: Row(
        children: [
          _iconCircle(icon, accent, size: 36),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Color(0xFFF1F5F9),
                    fontSize: 15,
                  ),
                ),
                Text(
                  sub,
                  style: const TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _linkRow(
    IconData icon,
    Color accent,
    String title,
    String sub,
    String url,
  ) {
    return InkWell(
      onTap: () => openUrl(url),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            _iconCircle(icon, accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Color(0xFFF1F5F9),
                      fontSize: 15,
                    ),
                  ),
                  Text(
                    sub,
                    style: const TextStyle(
                      color: Color(0xFF94A3B8),
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.open_in_new, color: Color(0xFF94A3B8), size: 20),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(title: Text(tr('درباره', 'About'))),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF4ADE80), Color(0xFF38BDF8)],
              ),
              borderRadius: BorderRadius.circular(28),
            ),
            child: Column(
              children: [
                Container(
                  width: 104,
                  height: 104,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                  ),
                  child: ClipOval(
                    child: Image.asset(
                      'assets/icon.png',
                      width: 104,
                      height: 104,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                SizedBox(height: 14),
                Text(
                  tr('بردیا وی‌پی‌ان', 'Bardia VPN'),
                  style: TextStyle(
                    color: Color(0xFF04210F),
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  tr(
                    'یک کلاینت وی‌پی‌ان رایگان و متن‌باز',
                    'A free and open-source VPN client',
                  ),
                  style: TextStyle(color: Color(0xFF0B3B2A), fontSize: 14),
                ),
                const SizedBox(height: 14),
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    _chip(
                      tr('نسخه‌ی $appVersion', 'Version $appVersion'),
                      filled: true,
                    ),
                    _chip('IKEv2'),
                    _chip('sing-box'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _styledCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _sectionTitle(
                  Icons.info_outline,
                  Color(0xFF38BDF8),
                  tr('درباره‌ی برنامه', 'About the app'),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Text(
                    tr(
                      'بردیا وی‌پی‌ان دو پروتکل IKEv2 و sing-box را در یک '
                          'برنامه‌ی ساده کنار هم می‌گذارد تا وقتی یکی مسدود شد، '
                          'به پروتکل دیگری بروید.',
                      'Bardia VPN puts IKEv2 and sing-box side by side in '
                          'one simple app, so when one is blocked you can '
                          'switch to the other.',
                    ),
                    style: TextStyle(
                      color: Color(0xFFCBD5E1),
                      fontSize: 14.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _styledCard(
            child: Column(
              children: [
                _sectionTitle(
                  Icons.shield_outlined,
                  Color(0xFFA78BFA),
                  tr('ساخته‌شده با', 'Built with'),
                ),
                _infoRow(
                  Icons.shield_outlined,
                  const Color(0xFF4ADE80),
                  'IKEv2',
                  tr('موتور وی‌پی‌ان IKEv2', 'IKEv2 VPN engine'),
                ),
                _infoRow(
                  Icons.bolt,
                  const Color(0xFFFACC15),
                  'sing-box',
                  tr(
                    'پلتفرم پروکسی همه‌کاره برای VLESS، VMess، Trojan و بیشتر',
                    'Versatile proxy platform for VLESS, VMess, Trojan and more',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _styledCard(
            child: Column(
              children: [
                _sectionTitle(
                  Icons.open_in_new,
                  const Color(0xFFF472B6),
                  tr('ارتباط و سورس', 'Contact and source'),
                ),
                _linkRow(
                  Icons.send,
                  Color(0xFF38BDF8),
                  tr('تلگرام', 'Telegram'),
                  tr('ارتباط با سازنده', 'Contact the developer'),
                  'https://t.me/falconer1367',
                ),
                _linkRow(
                  Icons.code,
                  Color(0xFFA78BFA),
                  tr('گیت‌هاب', 'GitHub'),
                  tr('سورس و نسخه‌های جدید', 'Source and new releases'),
                  'https://github.com/ilok67/BardiaVpn',
                ),
                const SizedBox(height: 6),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF2A2110),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: const Color(0xFF5C4A1A)),
            ),
            child: Row(
              children: [
                _iconCircle(Icons.info_outline, const Color(0xFFFBBF24)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('استفاده با مسئولیت خودتان', 'Use at your own risk'),
                        style: TextStyle(
                          color: Color(0xFFFDE68A),
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        tr(
                          'این نرم‌افزار رایگان به همین شکل و بدون هیچ '
                              'ضمانتی ارائه می‌شود.',
                          'This free software is provided as-is, without '
                              'any warranty.',
                        ),
                        style: TextStyle(
                          color: Color(0xFFE7D8A8),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(0, 20, 0, 8),
            child: Text(
              tr('متن‌باز · GNU GPL', 'Open source · GNU GPL'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

class _HelpPage extends StatefulWidget {
  const _HelpPage();

  @override
  State<_HelpPage> createState() => _HelpPageState();
}

class _HelpPageState extends State<_HelpPage> {
  final Set<int> _open = {0};

  static List<(IconData, Color, String, List<String>)>
  get _sections => <(IconData, Color, String, List<String>)>[
    (
      Icons.bolt,
      Color(0xFF4ADE80),
      tr('شروع سریع', 'Quick start'),
      [
        tr(
          'تب دلخواه را باز کنید: IKEv2 یا sing-box.',
          'Open the tab you want: IKEv2 or sing-box.',
        ),
        tr(
          'با «گرفتن سرور» سرور بگیرید یا لینک و فایل پروفایل خودتان را اضافه کنید.',
          'Get servers with “Get server”, or add your own link or profile file.',
        ),
        tr(
          'روی پروفایل بزنید تا وصل یا قطع شود؛ دکمه‌ی اتصال بالای صفحه هم پروفایل انتخاب‌شده را وصل و قطع می‌کند.',
          'Tap a profile to connect or disconnect; the connect button at the top does the same for the selected profile.',
        ),
        tr(
          'وضعیت اتصال و نام پروفایل بالای صفحه نشان داده می‌شود.',
          'Connection status and profile name are shown at the top.',
        ),
      ],
    ),
    (
      Icons.shield_outlined,
      Color(0xFF38BDF8),
      tr('دو پروتکل برنامه', 'The two protocols'),
      [
        tr(
          'IKEv2: وی‌پی‌ان کلاسیک، سریع و پایدار که همه‌ی ترافیک سیستم را از تونل رد می‌کند.',
          'IKEv2: classic, fast and stable VPN that routes all system traffic through the tunnel.',
        ),
        tr(
          'sing-box: موتور انعطاف‌پذیری که لینک‌هایی مثل VLESS، VMess، Trojan و Shadowsocks را پشتیبانی می‌کند. برای شبکه‌های فیلترشده انتخاب خوبی است.',
          'sing-box: flexible engine supporting VLESS, VMess, Trojan and Shadowsocks links. A good choice for filtered networks.',
        ),
      ],
    ),
    (
      Icons.cloud_download_outlined,
      Color(0xFFA78BFA),
      tr('گرفتن سرور', 'Getting servers'),
      [
        tr(
          'کشور را انتخاب کنید تا سرورهای IKEv2 آن کشور گرفته شوند؛ سروری که از قبل در لیست هست دوباره اضافه نمی‌شود.',
          'Choose a country to fetch its IKEv2 servers; a server already in the list is not added again.',
        ),
        tr(
          'گزینه‌ی V2Ray سرورهای vmess و ss می‌آورد. اگر API آن فیلتر است، اول با IKEv2 وصل شوید و بعد سرور V2Ray بگیرید.',
          'The V2Ray option brings vmess and ss servers. If its API is filtered, connect with IKEv2 first, then fetch V2Ray servers.',
        ),
        tr(
          'از منو می‌توانید سابسکریپشن اضافه کنید یا پروفایل دستی IKEv2 بسازید.',
          'From the menu you can add a subscription or create a manual IKEv2 profile.',
        ),
      ],
    ),
    (
      Icons.speed,
      Color(0xFFFB923C),
      tr('پینگ و پاک‌سازی', 'Ping and cleanup'),
      [
        tr(
          'دکمه‌ی پینگ بالای صفحه همه‌ی سرورهای تب فعلی را می‌سنجد.',
          'The ping button at the top measures all servers in the current tab.',
        ),
        tr(
          'قبل از پینگ اتصال را قطع کنید، وگرنه نتیجه دقیق نیست.',
          'Disconnect before pinging, otherwise results are not accurate.',
        ),
        tr(
          'منو، حذف سرورهای بدون پینگ، سرورهایی را که جواب نداده‌اند پاک می‌کند. اول باید پینگ بزنید.',
          'Menu → Delete profiles without ping removes servers that did not reply. Ping first.',
        ),
      ],
    ),
    (
      Icons.touch_app_outlined,
      Color(0xFFF472B6),
      tr('دکمه‌های روی کارت', 'Card buttons'),
      [
        tr(
          'اشتراک‌گذاری: پروفایل IKEv2 را به صورت فایل .bvp ذخیره می‌کند و لینک sing-box را کپی می‌کند.',
          'Share: saves an IKEv2 profile as a .bvp file and copies a sing-box link.',
        ),
        tr(
          'ویرایش: نام پروفایل را تغییر می‌دهد.',
          'Edit: changes the profile name.',
        ),
        tr('حذف: پروفایل را پاک می‌کند.', 'Delete: removes the profile.'),
      ],
    ),
    (
      Icons.backup_outlined,
      Color(0xFFFACC15),
      tr('پشتیبان‌گیری و بازیابی', 'Backup and restore'),
      [
        tr(
          'منو، بک‌آپ، پروفایل‌ها را در یک فایل ذخیره می‌کند؛ با نسخه‌ی اندروید هم سازگار است.',
          'Menu → Backup saves profiles to a file; it is compatible with the Android version.',
        ),
        tr(
          'برگرداندن بک‌آپ، پروفایل‌های فایل را اضافه می‌کند و موارد تکراری را رد می‌کند.',
          'Restore backup adds the profiles from the file and skips duplicates.',
        ),
        tr(
          'فایل بک‌آپ را جای امنی نگه دارید؛ کلیدها و رمزهای سرورها داخلش است.',
          'Keep the backup file somewhere safe; it contains server keys and passwords.',
        ),
      ],
    ),
    (
      Icons.settings_ethernet,
      Color(0xFF2DD4BF),
      tr('TUN و پروکسی', 'TUN and proxy'),
      [
        tr(
          'سوییچ TUN فقط برای V2Ray است؛ IKEv2 همیشه همه‌ی ترافیک سیستم را از تونل رد می‌کند.',
          'The TUN switch is only for V2Ray; IKEv2 always routes all system traffic through the tunnel.',
        ),
        tr(
          'وقتی TUN روشن است همه‌ی ترافیک سیستم از VPN رد می‌شود.',
          'With TUN on, all system traffic goes through the VPN.',
        ),
        tr(
          'وقتی خاموش است پروکسی سیستمی روی 127.0.0.1:2080 تنظیم می‌شود (SOCKS5 و HTTP روی همین پورت). برنامه‌هایی که پروکسی سیستمی را نمی‌خوانند را دستی روی همین آدرس و پورت بگذارید.',
          'With TUN off, the system proxy is set to 127.0.0.1:2080 (SOCKS5 and HTTP on the same port). Point apps that ignore the system proxy to this address and port manually.',
        ),
        tr(
          'برنامه برای اتصال به دسترسی ادمین نیاز دارد.',
          'The app needs administrator permission to connect.',
        ),
      ],
    ),
    (
      Icons.build_outlined,
      Color(0xFFF87171),
      tr('رفع مشکل', 'Troubleshooting'),
      [
        tr(
          'وصل است ولی اینترنت ندارد: سرور یا پروتکل دیگری را امتحان کنید.',
          'Connected but no internet: try another server or protocol.',
        ),
        tr(
          'روی در حال اتصال می‌ماند: ممکن است سرور خاموش یا UDP روی شبکه‌ی شما مسدود باشد؛ پینگ بزنید و سرور دیگری انتخاب کنید، یا به V2Ray بروید که معمولاً TCP است.',
          'Stuck on connecting: the server may be down or UDP blocked on your network; ping and pick another server, or switch to V2Ray, which is usually TCP.',
        ),
        tr(
          'از منو، مشاهده‌ی لاگ، می‌توانید لاگ IKEv2 و sing-box را ببینید و برای سازنده بفرستید.',
          'From Menu → View log you can see the IKEv2 and sing-box logs and send them to the developer.',
        ),
      ],
    ),
    (
      Icons.lightbulb_outline,
      Color(0xFF818CF8),
      tr('نکته‌های کاربردی', 'Useful tips'),
      [
        tr(
          'سروری را انتخاب کنید که هم پینگ کم و هم پایداری خوب دارد، نه فقط عدد کمتر.',
          'Pick a server with both low ping and good stability, not just the lowest number.',
        ),
        tr(
          'اگر پروتکلی روی شبکه‌ی شما مسدود است، به پروتکل دیگر بروید.',
          'If a protocol is blocked on your network, switch to the other one.',
        ),
        tr(
          'برنامه را از منو، بررسی آپدیت، به‌روز نگه دارید.',
          'Keep the app up to date from Menu → Check for updates.',
        ),
        tr(
          'سرورهای رایگان شلوغ می‌شوند. داشتن چند سرور ذخیره‌شده راه جایگزین می‌دهد.',
          'Free servers get busy. Keeping a few saved servers gives you a fallback.',
        ),
      ],
    ),
  ];

  Widget _section(int index) {
    final (icon, accent, title, lines) = _sections[index];
    final open = _open.contains(index);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _styledCard(
        child: Column(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: () =>
                  setState(() => open ? _open.remove(index) : _open.add(index)),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    _iconCircle(icon, accent),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          color: Color(0xFFF1F5F9),
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Icon(
                      open ? Icons.expand_less : Icons.expand_more,
                      color: const Color(0xFF94A3B8),
                    ),
                  ],
                ),
              ),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  children: [
                    for (final line in lines)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 7),
                              child: Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: accent,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                line,
                                style: const TextStyle(
                                  color: Color(0xFFCBD5E1),
                                  fontSize: 14,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(title: Text(tr('راهنما', 'Help'))),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF4ADE80), Color(0xFF38BDF8)],
              ),
              borderRadius: BorderRadius.circular(26),
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.asset('assets/icon.png', width: 64, height: 64),
                ),
                SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tr('راهنمای بردیا وی‌پی‌ان', 'Bardia VPN guide'),
                        style: TextStyle(
                          color: Color(0xFF04210F),
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        tr(
                          'هر چیزی برای شروع، گرفتن سرور و رفع مشکل لازم است.',
                          'Everything you need to start, get servers and fix problems.',
                        ),
                        style: TextStyle(
                          color: Color(0xFF0B3B2A),
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < _sections.length; i++) _section(i),
          Padding(
            padding: EdgeInsets.fromLTRB(0, 20, 0, 8),
            child: Text(
              tr(
                'بردیا وی‌پی‌ان · نسخه‌ی $appVersion',
                'Bardia VPN · Version $appVersion',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
