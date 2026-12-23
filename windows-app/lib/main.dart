import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'backup.dart';
import 'cores.dart';
import 'free_servers.dart';
import 'ikev2.dart';
import 'ping.dart';
import 'profile.dart';
import 'v2ray.dart';

const appVersion = '6.2.1';

Future<bool> _isAdmin() async {
  try {
    final r = await Process.run('fltmc', []);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows && !await _isAdmin()) {
    final exe = Platform.resolvedExecutable.replaceAll("'", "''");
    final r = await Process.run(
      'powershell.exe',
      [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-Command',
        "try { Start-Process -FilePath '$exe' -Verb RunAs -ErrorAction Stop } catch { exit 1 }",
      ],
    );
    if (r.exitCode != 0) {
      await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-Command',
          "Add-Type -AssemblyName PresentationFramework; "
              "[System.Windows.MessageBox]::Show("
              "'BardiaVpn needs administrator permission to run.', 'BardiaVpn')",
        ],
      );
    }
    exit(0);
  }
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
        // Same palette as the Android app (res/values/colors.xml).
        colorScheme: ColorScheme.fromSeed(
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
        dialogTheme: const DialogThemeData(
          backgroundColor: Color(0xFF1E293B),
        ),
        popupMenuTheme: const PopupMenuThemeData(
          color: Color(0xFF1E293B),
        ),
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: HomePage(),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<VpnProfile> _profiles = [];
  final Map<String, int?> _pings = {};
  String? _connectedId;
  String? _selectedId;
  String? _busyId;
  bool _busyDisconnect = false;
  int _tab = 0; // 0 = IKEv2, 1 = sing-box, like the Android tabs
  AppLifecycleListener? _lifecycle;
  bool _pinging = false;
  bool _fetching = false;

  @override
  void initState() {
    super.initState();
    V2Ray.resetLeftoverProxy();
    Ikev2.restoreWindowsIkeIfNeeded();
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        if (_connectedId != null) {
          try {
            await Ikev2.disconnect();
          } catch (_) {}
          try {
            await V2Ray.disconnect();
          } catch (_) {}
        }
        return AppExitResponse.exit;
      },
    );
    _loadSettings();
    ProfileStore.load().then((list) {
      if (!mounted) return;
      setState(() {
        _profiles = list;
        if (_selectedId == null ||
            !_profiles.any((p) => p.id == _selectedId)) {
          final inTab = _tabProfiles;
          _selectedId = inTab.isEmpty ? null : inTab.first.id;
        }
      });
    });
  }


  List<VpnProfile> get _tabProfiles => _profiles
      .where((p) =>
          p.type == (_tab == 0 ? ProfileType.ikev2 : ProfileType.v2ray))
      .toList();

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
      final j = jsonDecode(await _settingsFile.readAsString())
          as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        V2Ray.tunMode = j['tun'] as bool? ?? true;
        _tab = j['tab'] as int? ?? 0;
        _selectedId = j['selected'] as String?;
      });
    } catch (_) {}
  }

  Future<void> _saveSettings() async {
    try {
      await _settingsFile.writeAsString(jsonEncode({
        'tun': V2Ray.tunMode,
        'tab': _tab,
        'selected': _selectedId,
      }));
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
  }

  /// Share like Android: IKEv2 profiles go out as a .bvp file in the
  /// same JSON format the Android app writes, V2Ray links are copied.
  Future<void> _shareProfile(VpnProfile p) async {
    if (p.type == ProfileType.v2ray) {
      await Clipboard.setData(ClipboardData(text: p.link ?? ''));
      _toast('لینک پروفایل کپی شد');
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
      dialogTitle: 'اشتراک‌گذاری پروفایل',
      fileName: '${base.isEmpty ? 'profile' : base}.bvp',
    );
    if (path == null) return;
    await File(path)
        .writeAsString(const JsonEncoder.withIndent('  ').convert(o));
    _toast('پروفایل ذخیره شد');
  }

  Future<void> _showLog() async {
    Future<String> tail(String name) async {
      try {
        final lines = await File(Cores.path(name)).readAsLines();
        final start = lines.length > 300 ? lines.length - 300 : 0;
        return lines.sublist(start).join('\n');
      } catch (_) {
        return 'لاگی نیست';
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
          title: const Text('لاگ'),
          content: SizedBox(
            width: 640,
            height: 420,
            child: Column(
              children: [
                const TabBar(tabs: [Tab(text: 'IKEv2'), Tab(text: 'sing-box')]),
                Expanded(
                  child: TabBarView(
                    children: [
                      for (final text in [charon, singbox])
                        SingleChildScrollView(
                          child: SelectableText(
                            text,
                            textDirection: TextDirection.ltr,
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
                child: const Text('بستن')),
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
    Widget field(TextEditingController c, String label,
            {bool obscure = false}) =>
        TextField(
          controller: c,
          obscureText: obscure,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: label),
        );
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('پروفایل دستی IKEv2'),
          content: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  field(name, 'نام'),
                  field(gateway, 'سرور (gateway)'),
                  field(port, 'پورت (خالی = 500)'),
                  field(username, 'نام کاربری'),
                  field(password, 'رمز', obscure: true),
                  field(remoteId, 'Remote ID (اختیاری)'),
                  field(cert, 'گواهی CA به صورت base64 (اختیاری)'),
                  CheckboxListTile(
                    title: const Text('Block IPv6'),
                    value: blockIpv6,
                    onChanged: (v) => setLocal(() => blockIpv6 = v ?? false),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('لغو')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('افزودن')),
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
      _toast('پروفایل اضافه شد');
    } catch (e) {
      _toast('فایل پروفایل معتبر نیست');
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
              child: const Text('لغو')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('افزودن')),
        ],
      ),
    );
  }

  Future<void> _addLink() async {
    final link = await _askText(
        'افزودن لینک V2Ray', 'vless://  vmess://  trojan://  ss://');
    if (link == null || link.isEmpty) return;
    setState(() => _profiles.add(VpnProfile.fromLink(link)));
    await _save();
  }

  Future<String?> _pickLocation() async {
    String selected = FreeServers.locationOptions.first.code;
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('گرفتن سرور'),
          content: SizedBox(
            width: 360,
            child: DropdownButtonFormField<String>(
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
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('لغو')),
            FilledButton(
                onPressed: () => Navigator.pop(context, selected),
                child: const Text('دریافت')),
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
      // Like Android: check the current list first and do not add
      // a server that is already there.
      final known = _profiles.map(_dedupKey).toSet();
      var added = 0;
      for (final profile in fetched) {
        if (!known.add(_dedupKey(profile))) continue;
        _profiles.add(profile);
        added++;
      }
      setState(() {});
      await _save();
      _toast('$added سرور اضافه شد');
    } catch (e) {
      _toast('گرفتن سرور ناموفق بود: $e');
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<void> _addSubscription() async {
    final url = await _askText('سابسکریپشن', 'https://...');
    if (url == null || url.isEmpty) return;
    try {
      final links = await Backup.fetchSubscription(url);
      final known = _profiles.map((p) => p.link).toSet();
      var added = 0;
      for (final link in links) {
        if (known.add(link)) {
          _profiles.add(VpnProfile.fromLink(link));
          added++;
        }
      }
      setState(() {});
      await _save();
      _toast('$added پروفایل از سابسکریپشن اضافه شد');
    } catch (e) {
      _toast('گرفتن سابسکریپشن ناموفق بود');
    }
  }

  Future<void> _exportBackup() async {
    final path = await FilePicker.platform.saveFile(
      dialogTitle: 'بک‌آپ پروفایل‌ها',
      fileName: 'bardia-vpn-backup.bv',
    );
    if (path == null) return;
    await File(path).writeAsString(Backup.exportJson(_profiles));
    _toast('بک‌آپ ذخیره شد');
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
      _toast('$added پروفایل برگردانده شد');
    } catch (e) {
      _toast('فایل بک‌آپ معتبر نیست');
    }
  }

  Future<void> _pingAll() async {
    setState(() => _pinging = true);
    final targets = _tabProfiles;
    const batch = 8;
    for (var i = 0; i < targets.length; i += batch) {
      final chunk = targets.skip(i).take(batch);
      await Future.wait(chunk.map((p) async {
        _pings[p.id] = await ProfilePing.ping(p);
        if (mounted) setState(() {});
      }));
    }
    if (mounted) setState(() => _pinging = false);
  }

  Future<void> _deleteNoPing() async {
    final before = _profiles.length;
    final removedIds = <String>{};
    _profiles.removeWhere((p) {
      final drop = _pings.containsKey(p.id) && _pings[p.id] == null;
      if (drop) removedIds.add(p.id);
      return drop;
    });
    if (removedIds.contains(_connectedId)) _connectedId = null;
    setState(() {});
    await _save();
    _toast('${before - _profiles.length} پروفایل بدون پینگ حذف شد');
  }

  /// Identity of a server for duplicate detection: the link for
  /// V2Ray, gateway:port for IKEv2. The profile id alone is not
  /// enough, older fetched profiles got a new id on every fetch.
  String _dedupKey(VpnProfile p) {
    if (p.type == ProfileType.v2ray && p.link != null) {
      return 'link:${p.link}';
    }
    if (p.gateway != null) return '${p.type.name}:${p.gateway}:${p.port}';
    return 'id:${p.id}';
  }

  Future<void> _removeDuplicates() async {
    // Keep the connected copy if there is one, otherwise the last
    // copy, which carries the freshest credentials.
    final keep = <String, VpnProfile>{};
    for (final p in _profiles) {
      final key = _dedupKey(p);
      final old = keep[key];
      if (old == null || old.id != _connectedId) keep[key] = p;
    }
    final before = _profiles.length;
    _profiles.removeWhere((p) => keep[_dedupKey(p)] != p);
    setState(() {});
    await _save();
    _toast('${before - _profiles.length} سرور تکراری حذف شد');
  }

  Future<void> _checkUpdate() async {
    try {
      final client = HttpClient();
      final req = await client.getUrl(Uri.parse(
          'https://api.github.com/repos/ilok67/BardiaVpn/releases/latest'));
      req.headers.set(HttpHeaders.userAgentHeader, 'BardiaVpn');
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      client.close();
      final j = jsonDecode(body) as Map<String, dynamic>;
      final tag = (j['tag_name'] as String? ?? '').replaceFirst('v', '');
      if (tag.isNotEmpty && tag != appVersion) {
        if (!mounted) return;
        showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('نسخه‌ی جدید'),
            content: Text('نسخه‌ی $tag منتشر شده (فعلی: $appVersion).'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('بستن')),
              FilledButton(
                onPressed: () {
                  Process.run('cmd', ['/c', 'start', '', j['html_url']]);
                  Navigator.pop(context);
                },
                child: const Text('دانلود'),
              ),
            ],
          ),
        );
      } else {
        _toast('آخرین نسخه را داری');
      }
    } catch (e) {
      _toast('بررسی آپدیت ناموفق بود');
    }
  }

  Future<void> _editProfile(VpnProfile p) async {
    final nameController = TextEditingController(text: p.name);
    var blockIpv6 = p.blockIpv6;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('ویرایش پروفایل'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'نام')),
              if (p.type == ProfileType.ikev2)
                CheckboxListTile(
                  title: const Text('Block IPv6'),
                  value: blockIpv6,
                  onChanged: (v) => setLocal(() => blockIpv6 = v ?? false),
                ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('لغو')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('ذخیره')),
          ],
        ),
      ),
    );
    if (ok == true) {
      setState(() {
        p.name = nameController.text.trim();
        p.blockIpv6 = blockIpv6;
      });
      await _save();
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
    }
    setState(() => _profiles.remove(p));
    await _save();
  }

  Future<void> _toggle(VpnProfile p) async {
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
        setState(() => _connectedId = null);
        _toast('قطع شد');
      } else {
        if (_connectedId != null) {
          await Ikev2.disconnect();
          await V2Ray.disconnect();
        }
        if (p.type == ProfileType.ikev2) {
          await Ikev2.connect(p);
        } else {
          await V2Ray.connect(p);
        }
        setState(() => _connectedId = p.id);
        if (p.type == ProfileType.v2ray && !V2Ray.tunMode) {
          _toast('متصل شد؛ پروکسی: 127.0.0.1:${V2Ray.proxyPort}');
        } else {
          _toast('متصل شد');
        }
      }
    } catch (e) {
      _toast('$e');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  void _openUrl(String url) {
    Process.start('cmd', ['/c', 'start', '', url]);
  }

  void _showAbout() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('درباره'),
        content: const Text(
          'Bardia VPN (Narouie)\n'
          'نسخه‌ی $appVersion\n\n'
          'کلاینت آزاد و متن‌باز VPN با IKEv2 و V2Ray.\n'
          'استفاده با مسئولیت خودتان است.',
        ),
        actions: [
          TextButton(
            onPressed: () => _openUrl('https://t.me/falconer1367'),
            child: const Text('تلگرام'),
          ),
          TextButton(
            onPressed: () =>
                _openUrl('https://github.com/ilok67/BardiaVpn'),
            child: const Text('گیت‌هاب'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('بستن'),
          ),
        ],
      ),
    );
  }

  void _showHelp() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('راهنما'),
        content: const SingleChildScrollView(
          child: Text(
            'گرفتن سرور: لوکیشن را انتخاب کنید تا سرورهای IKEv2 آن کشور '
            'گرفته شوند؛ گزینه‌ی V2Ray سرورهای vmess و ss می‌آورد.\n\n'
            'لینک V2Ray: لینک vmess یا vless یا trojan یا ss خودتان را '
            'اضافه کنید.\n\n'
            'فایل پروفایل: فایل .bvp یا .sswan را انتخاب کنید.\n\n'
            'سوییچ TUN فقط برای V2Ray است؛ IKEv2 همیشه همه‌ی ترافیک '
            'سیستم را از تونل رد می‌کند. در V2Ray وقتی TUN روشن است '
            'همه‌ی ترافیک سیستم از VPN رد '
            'می‌شود؛ وقتی خاموش است پروکسی سیستمی روی 127.0.0.1:2080 '
            'تنظیم می‌شود (SOCKS5 و HTTP روی همین پورت). برنامه‌هایی '
            'که پروکسی سیستمی را نمی‌خوانند را دستی روی همین آدرس و '
            'پورت بگذارید.\n\n'
            'روی پروفایل بزنید تا وصل یا قطع شود؛ دکمه‌ی اتصال بالای صفحه ''هم پروفایل انتخاب‌شده را وصل و قطع می‌کند. آیکن اشتراک‌گذاری ''پروفایل IKEv2 را به صورت فایل .bvp ذخیره و لینک V2Ray را ''کپی می‌کند. دکمه‌ی سرعت بالای صفحه پینگ پروفایل‌های تب ''فعلی را می‌گیرد. '
            'از منوی سه‌نقطه می‌توانید سابسکریپشن اضافه کنید، بک‌آپ '
            'بگیرید یا برگردانید و آپدیت را بررسی کنید.\n\n'
            'برنامه برای اتصال به دسترسی ادمین نیاز دارد.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('بستن'),
          ),
        ],
      ),
    );
  }

  // Same look as the Android app: status card on top, protocol tabs
  // under it, profile cards below. Colors and sizes come from the
  // Android layouts and drawables (state_card, tabs_container,
  // tab_item_background, profile_card, vpn_action_button).
  static const _cyan = Color(0xFF12CFF3);
  static const _muted = Color(0xFF94A3B8);

  Widget _statusCard() {
    final connected = _connected;
    final busy = _busyId != null;
    final String stateText;
    if (busy) {
      stateText = _busyDisconnect ? 'در حال قطع…' : 'در حال اتصال…';
    } else if (connected != null) {
      stateText = 'متصل';
    } else {
      stateText = 'وی‌پی‌ان فعال نیست';
    }
    final shownProfile = connected ?? _selected;
    final canAct = !busy && (connected != null || _selected != null);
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
              const SizedBox(
                width: 82,
                child: Text('وضعیت:',
                    style: TextStyle(color: _muted, fontSize: 13)),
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
                const SizedBox(
                  width: 82,
                  child: Text('پروفایل:',
                      style: TextStyle(color: _muted, fontSize: 13)),
                ),
                Expanded(
                  child: Text(
                    shownProfile.name,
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
              onPressed: canAct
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
                    color: canAct ? _cyan : const Color(0xFF253247)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                textStyle: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.bold),
              ),
              child: Text(connected != null ? 'قطع اتصال' : 'اتصال'),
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
              color: selected
                  ? const Color(0xFF12344A)
                  : Colors.transparent,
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
        color: highlighted
            ? const Color(0xFF163A2A)
            : const Color(0xFF1E293B),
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
                      p.name,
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
                  iconBtn(Icons.share_outlined, 'اشتراک‌گذاری',
                      busy ? null : () => _shareProfile(p)),
                  iconBtn(Icons.edit_outlined, 'ویرایش',
                      busy ? null : () => _editProfile(p)),
                  iconBtn(Icons.delete_outline, 'حذف',
                      busy ? null : () => _deleteProfile(p)),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      p.subtitle,
                      textDirection: TextDirection.ltr,
                      style:
                          const TextStyle(color: _muted, fontSize: 13),
                    ),
                  ),
                  Text(
                    _pings.containsKey(p.id)
                        ? (ping != null ? '$ping ms' : 'بدون پاسخ')
                        : '—',
                    style: const TextStyle(color: _muted, fontSize: 13),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabProfiles = _tabProfiles;
    return Scaffold(
      appBar: AppBar(
        title: const Text('BardiaVpn'),
        actions: [
          Row(
            children: [
              const Text('TUN (V2Ray)'),
              Switch(
                value: V2Ray.tunMode,
                onChanged: (v) {
                  setState(() => V2Ray.tunMode = v);
                  _saveSettings();
                },
              ),
            ],
          ),
          IconButton(
            icon: _pinging
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.speed),
            tooltip: 'پینگ همه',
            onPressed: _pinging ? null : _pingAll,
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              switch (value) {
                case 'manual':
                  _addManualIkev2();
                case 'subscription':
                  _addSubscription();
                case 'backup':
                  _exportBackup();
                case 'restore':
                  _importBackup();
                case 'delete_no_ping':
                  _deleteNoPing();
                case 'delete_duplicates':
                  _removeDuplicates();
                case 'log':
                  _showLog();
                case 'update':
                  _checkUpdate();
                case 'help':
                  _showHelp();
                case 'about':
                  _showAbout();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                  value: 'manual', child: Text('پروفایل دستی IKEv2')),
              PopupMenuItem(value: 'subscription', child: Text('سابسکریپشن')),
              PopupMenuItem(value: 'backup', child: Text('بک‌آپ')),
              PopupMenuItem(value: 'restore', child: Text('برگرداندن بک‌آپ')),
              PopupMenuItem(
                  value: 'delete_no_ping',
                  child: Text('حذف پروفایل‌های بدون پینگ')),
              PopupMenuItem(
                  value: 'delete_duplicates',
                  child: Text('حذف سرورهای تکراری')),
              PopupMenuItem(value: 'log', child: Text('مشاهده‌ی لاگ')),
              PopupMenuItem(value: 'update', child: Text('بررسی آپدیت')),
              PopupMenuItem(value: 'help', child: Text('راهنما')),
              PopupMenuItem(value: 'about', child: Text('درباره')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          _statusCard(),
          _tabs(),
          Expanded(
            child: tabProfiles.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('پروفایلی نیست.',
                            style: TextStyle(color: _muted)),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _fetching ? null : _fetchServers,
                          child: const Text('گرفتن سرور'),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(top: 2, bottom: 8),
                    itemCount: tabProfiles.length,
                    itemBuilder: (context, i) =>
                        _profileCard(tabProfiles[i]),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _fetching ? null : _fetchServers,
                    icon: _fetching
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child:
                                CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.cloud_download),
                    label: Text(_fetching ? 'در حال دریافت...' : 'گرفتن سرور'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _addLink,
                    icon: const Icon(Icons.link),
                    label: const Text('لینک V2Ray'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _importFile,
                    icon: const Icon(Icons.file_open),
                    label: const Text('فایل پروفایل'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
