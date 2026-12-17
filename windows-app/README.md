# BardiaVpn Windows — نسخه‌ی exe واحد

کاربر فقط `BardiaVpn.exe` را اجرا می‌کند. هسته‌ها (charon-svc و swanctl برای IKEv2، sing-box برای V2Ray) داخل خود exe جاسازی شده‌اند و موقع اولین اجرا خودکار در `%ProgramData%\BardiaVpn\cores` باز می‌شوند.

## ساختار

```
windows-app/
  pubspec.yaml
  lib/
    main.dart      رابط کاربری و لیست پروفایل‌ها
    profile.dart   مدل پروفایل و ذخیره‌سازی
    cores.dart     استخراج هسته‌های جاسازی‌شده
    ikev2.dart     اتصال IKEv2 با charon-svc (پورت سفارشی و گواهی CA)
    v2ray.dart     اتصال V2Ray با sing-box و پروکسی سیستم
  assets/cores/    هسته‌ها موقع بیلد اینجا قرار می‌گیرند
.github/workflows/windows-build.yml
```

## بیلد

پوشه‌ی `windows-app` و ورک‌فلوی `windows-build.yml` را در ریپو بگذار. با هر push روی `windows-app` یا اجرای دستی، خروجی یک `BardiaVpn.exe` واحد است (Artifact به اسم BardiaVpn-windows). با تگ نسخه، همان exe به ریلیز وصل می‌شود.

برنامه با دسترسی ادمین اجرا می‌شود (برای نصب سرویس IKE و پروکسی سیستم لازم است)؛ ویندوز موقع اجرا تأیید می‌خواهد.

## وضعیت

- IKEv2: ایمپورت فایل `.bvp`/`.sswan`، اتصال/قطع، block-ipv6 از روی پروفایل.
- V2Ray: افزودن لینک vmess/vless/trojan/ss، اتصال با پروکسی سیستم.
- هنوز تست نشده روی ویندوز واقعی؛ اولین بیلد و اتصال را باید روی سیستم خودت بزنی.
