import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'backup.dart';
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
        scaffoldBackgroundColor: const Color(0xFF0F172A),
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
  String? _busyId;
  bool _pinging = false;
  bool _fetching = false;

  @override
  void initState() {
    super.initState();
    V2Ray.resetLeftoverProxy();
    Ikev2.restoreWindowsIkeIfNeeded();
    ProfileStore.load().then((list) {
      if (mounted) setState(() => _profiles = list);
    });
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
      final existing = <String, VpnProfile>{};
      for (final p in _profiles) {
        existing.putIfAbsent(_dedupKey(p), () => p);
      }
      var added = 0;
      var updated = 0;
      for (final profile in fetched) {
        final old = existing[_dedupKey(profile)];
        if (old != null) {
          // Same server already in the list: refresh its credentials
          // instead of adding a duplicate. A fresh account is
          // registered on every fetch, so the old ones may expire.
          if (old.id != _connectedId) {
            old.name = profile.name;
            old.username = profile.username;
            old.password = profile.password;
            old.certBase64 = profile.certBase64;
            old.remoteId = profile.remoteId;
            old.blockIpv6 = profile.blockIpv6;
            updated++;
          }
          continue;
        }
        existing[_dedupKey(profile)] = profile;
        _profiles.add(profile);
        added++;
      }
      setState(() {});
      await _save();
      _toast(updated > 0
          ? '$added سرور اضافه شد، $updated سرور تکراری به‌روز شد'
          : '$added سرور اضافه شد');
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
    const batch = 8;
    for (var i = 0; i < _profiles.length; i += batch) {
      final chunk = _profiles.skip(i).take(batch);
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
    setState(() => _busyId = p.id);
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
            'دکمه‌ی سرعت بالای صفحه پینگ همه‌ی پروفایل‌ها را می‌گیرد. '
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('BardiaVpn'),
        actions: [
          Row(
            children: [
              const Text('TUN (V2Ray)'),
              Switch(
                value: V2Ray.tunMode,
                onChanged: (v) => setState(() => V2Ray.tunMode = v),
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
                case 'update':
                  _checkUpdate();
                case 'help':
                  _showHelp();
                case 'about':
                  _showAbout();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'subscription', child: Text('سابسکریپشن')),
              PopupMenuItem(value: 'backup', child: Text('بک‌آپ')),
              PopupMenuItem(value: 'restore', child: Text('برگرداندن بک‌آپ')),
              PopupMenuItem(
                  value: 'delete_no_ping',
                  child: Text('حذف پروفایل‌های بدون پینگ')),
              PopupMenuItem(
                  value: 'delete_duplicates',
                  child: Text('حذف سرورهای تکراری')),
              PopupMenuItem(value: 'update', child: Text('بررسی آپدیت')),
              PopupMenuItem(value: 'help', child: Text('راهنما')),
              PopupMenuItem(value: 'about', child: Text('درباره')),
            ],
          ),
        ],
      ),
      body: _profiles.isEmpty
          ? const Center(
              child: Text(
                  'پروفایلی نیست.\nفایل پروفایل یا لینک V2Ray اضافه کن.',
                  textAlign: TextAlign.center),
            )
          : ListView.builder(
              itemCount: _profiles.length,
              itemBuilder: (context, i) {
                final p = _profiles[i];
                final connected = _connectedId == p.id;
                final busy = _busyId == p.id;
                final ping = _pings[p.id];
                return Card(
                  color: connected ? const Color(0xFF163A2A) : null,
                  shape: connected
                      ? RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: Color(0xFF4ADE80)),
                        )
                      : null,
                  margin:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: ListTile(
                    leading: Icon(
                      p.type == ProfileType.ikev2
                          ? Icons.vpn_key
                          : Icons.bolt,
                      color: connected ? const Color(0xFF4ADE80) : null,
                    ),
                    title: Text(p.name),
                    subtitle: Text(
                      '${p.subtitle}${_pings.containsKey(p.id) ? '   ${ping != null ? '$ping ms' : 'بدون پاسخ'}' : ''}',
                      textDirection: TextDirection.ltr,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: busy ? null : () => _editProfile(p),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: busy ? null : () => _deleteProfile(p),
                        ),
                        FilledButton(
                          onPressed: busy ? null : () => _toggle(p),
                          child: busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : Text(connected ? 'قطع' : 'اتصال'),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton.extended(
            heroTag: 'fetch',
            onPressed: _fetching ? null : _fetchServers,
            icon: _fetching
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.cloud_download),
            label: Text(_fetching ? 'در حال دریافت...' : 'گرفتن سرور'),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.extended(
            heroTag: 'link',
            onPressed: _addLink,
            icon: const Icon(Icons.link),
            label: const Text('لینک V2Ray'),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.extended(
            heroTag: 'file',
            onPressed: _importFile,
            icon: const Icon(Icons.file_open),
            label: const Text('فایل پروفایل'),
          ),
        ],
      ),
    );
  }
}
