<div align="center">

<img src="resources/Assets/MuraGram__Card@2x.png" alt="MuraGram Mobile" width="128" height="128" />

# MuraGram Mobile

**A native, ultra-lightweight unofficial Telegram client for iOS 5.1 through iOS 27.**  
Built in pure **C99** + programmatic **Objective-C (MRC)** — zero Storyboards, zero heavy frameworks, universal `armv7` + `arm64`.

[![Platform](https://img.shields.io/badge/iOS-5.1_–_27-000000?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/murordev/MuraGram-Mobile-iOS/releases)
[![Core](https://img.shields.io/badge/Core-Pure_C99-00599C?style=for-the-badge&logo=c&logoColor=white)](#%EF%B8%8F-architecture)
[![UI](https://img.shields.io/badge/UI-UIKit_+_MRC-2CA5E0?style=for-the-badge&logo=swift&logoColor=white)](#%EF%B8%8F-architecture)
[![Arch](https://img.shields.io/badge/Arch-armv7_%7C_arm64-2ECC71?style=for-the-badge)](#-compatibility)
[![MTProto](https://img.shields.io/badge/MTProto_2.0-Layer_229-0088CC?style=for-the-badge&logo=telegram&logoColor=white)](#%EF%B8%8F-architecture)

<br>

### 🔗 Quick Links

| Resource | Link | Description |
| :--- | :--- | :--- |
| 📦 **Releases** | [GitHub Releases](https://github.com/murordev/MuraGram-Mobile-iOS/releases) | Download the latest `.ipa` build |
| 🌐 **MuraGram Web** | [murordev/MuraGram-Web](https://github.com/murordev/MuraGram-Web) | Companion lightweight web client |
| 👤 **Author** | [@murordev](https://t.me/murordev) | Project updates & contact |

---

</div>

## 📖 About The Project

**MuraGram Mobile** is an independent, unofficial Telegram client designed to keep older iPhones and iPads fast and usable while looking crisp and modern on the latest versions of iOS.

Modern messaging clients routinely drop older iOS releases and consume hundreds of megabytes of RAM. **MuraGram Mobile takes the opposite route:** a compact, host-testable C99 MTProto core paired with hand-tuned, Manual Reference Counting (`-fno-objc-arc`) programmatic UIKit that scales gracefully from an iPhone 4S / iPhone 5 all the way to current hardware.

> **Disclaimer:** **MuraGram Mobile** is an **unofficial** third-party client powered by the Telegram API and is **not** affiliated with or endorsed by Telegram Messenger Inc. Never commit or publish your own `api_id` / `api_hash` (`local/credentials.env`).

---

## ✨ Key Features

- **⚡ Pure C99 MTProto 2.0 Engine** — Custom binary TL Layer 229 codec with arena allocation, Pollard-rho `pq` factorization, 2048-bit DH handshake, `obfuscated2` transport, and 2FA SRP authentication.
- **🔐 Hardened Local Storage** — SQLite tuned for flash storage (`WAL`, `synchronous=NORMAL`) plus `ChaCha20-Poly1305` sealed `session.bin` protected by a hardware-backed Keychain master key (`ThisDeviceOnly`).
- **🧊 Adaptive Telegram-Style UI** — Programmatic UIKit with zero XIBs/Storyboards/Auto Layout:
  - **iOS 26–27:** Native `UIGlassEffect` floating pills, tab bar, and navigation bars.
  - **iOS 8–25:** Crisp translucent glass surfaces with specular rims and smooth animations.
  - **iOS 5.1–7.x & low-RAM devices:** Lightweight CoreGraphics Lite Mode (`MG_TIER_LOW`) tuned to preserve RAM.
- **💬 Rich Messaging** — Real-time updates, replies, forwards, edits, deletions, reactions, typing indicators, drafts, pinned messages, folders, archive, and global search.
- **🎨 Media, Stickers & Emoji** — Persistent **on-disk** caching for stickers, sticker sets, saved GIFs, photos, and pre-scaled thumbnails (built with flash storage in mind to keep RAM usage minimal). Bundled WebP, Opus, FFmpeg, and rlottie support.
- **🌍 Bilingual Interface** — Full English and Russian localization (`en.lproj` / `ru.lproj`), plus built-in themes and custom wallpapers.
- **🛡️ Version Gate & Offline Read-Only Mode** — Server-checked version status (`mg_version_gate.c`) with HMAC-sealed state: when offline, cached chats remain readable in read-only mode while MTProto requests stay paused.
- **🔄 Built-in Update Flow** — Downloads the latest `.ipa` with live progress, opens compatible installers/file managers (TrollStore, Filza, AltStore, SideStore) when present, or directs users to [GitHub Releases](https://github.com/murordev/MuraGram-Mobile-iOS/releases).

---

## 📱 Compatibility

| iOS Version | Architecture | UI Mode |
| :--- | :--- | :--- |
| **iOS 5.1 – 7.x** | `armv7` | Lightweight CoreGraphics surfaces (`MG_TIER_LOW`) |
| **iOS 8.x – 18.x** | `armv7` / `arm64` | Full Telegram-inspired translucent UI |
| **iOS 26 – 27** | `arm64` | Native `UIGlassEffect` Liquid Glass |

> **Installing:** Grab the latest universal `.ipa` from [Releases](https://github.com/murordev/MuraGram-Mobile-iOS/releases) and install via TrollStore, AltStore, SideStore, Filza (jailbroken devices), or your preferred sideloading tool.

---

## 🏗️ Architecture

```text
MuraGramMobile/
├── core/                  # Pure C99 engine (zero UIKit/ObjC dependencies)
│   ├── base/              # Status codes, byte buffers, arena allocator, CSPRNG
│   ├── crypto/            # CommonCrypto wrappers, Knuth big-int, ChaCha20-Poly1305
│   ├── tl/                # TL Layer 229 codec + generated schema tables
│   ├── mtproto/           # Handshake, keys, obfuscated2 transport, RPC client
│   ├── storage/           # SQLite WAL store + encrypted session blob
│   ├── client/            # High-level client API, version gate, Opus/WAV helpers
│   └── layout/            # Device tier rules & QR code encoder
├── app/                   # Programmatic UIKit (MRC: -fno-objc-arc)
│   ├── platform/          # iOS 5–27 compatibility shims & localization
│   ├── theme/             # Day/Night/OLED/custom themes & auto-night mode
│   ├── ui/                # Reusable controls, glass views, emoji, media viewers
│   ├── bridge/            # MGSession Objective-C <-> C99 bridge & disk caches
│   ├── features/          # Auth, Tabs, Chats, Chat, Profile, Contacts, Calls, Settings, Gate
│   └── lifecycle/         # AppDelegate & entry point
├── resources/             # Info.plist, Localizable.strings (en/ru), icons, assets, wallpapers
├── schemas/               # TL schemas (api.tl, mtproto.tl)
├── scripts/               # Credential embedding & brand asset generators
├── tests/                 # Host-side C99 unit tests
├── third_party/           # Vendored opus, libwebp, rlottie, ffmpeg headers/libs
└── tools/                 # tlgen.py TL schema generator
```

---

## 🛠️ Build & Test

### 1. Configure Local Credentials (Required for Login)
Copy the template and add your own Telegram API credentials from [my.telegram.org](https://my.telegram.org):
```bash
cp credentials.env.example local/credentials.env
```
> Keep `local/credentials.env` private — never commit or share it.

### 2. Run C99 Core Unit Tests (macOS)
```bash
make test
```

### 3. Build Universal Fat IPA (`armv7` + `arm64`)
Requires [Theos](https://theos.dev) installed at `$HOME/theos` with `iPhoneOS9.3.sdk`:
```bash
export THEOS="$HOME/theos"
make package ipa
```
The compiled `.ipa` is written to `packages/dev.muror.muragram.mobile_<version>.ipa`.

### 4. Optional Generators
```bash
# Regenerate TL Layer 229 tables
make tlgen

# Regenerate app icons and brand assets
python3 scripts/gen_brand_assets.py
```

---

## 🙏 Credits & Third-Party Notices

Parts of the C99 core architecture, TL Layer 229 schemas, `tlgen.py` approach, RSA DC fingerprints, and legacy iOS optimization patterns were inspired by or adapted from:

- **[Exteria](https://github.com/sqmrak/exteria)** — C99 core design, Layer 229 schemas, `tlgen.py`, DC RSA pins, SQLite WAL & `ChaCha20-Poly1305` session sealing, and legacy iOS MRC patterns.
- **[Onegram](https://github.com/IllyaGIF/Onegram)** — Layered platform/UI isolation and Theos legacy iOS compatibility notes.
- **Official Telegram for iOS** — UI icon proportions, wallpaper patterns, and modern design language adapted for **MuraGram Mobile**.
- **Vendored libraries (`third_party/`):** `libwebp`, `opus` / `opusfile` / `libogg`, `rlottie`, and `FFmpeg` (under their respective original licenses).

---

## 📄 License

This project is distributed under the custom **MuraGram Mobile Source Code License**.  
You may read, study, build, and run it locally for personal educational or testing purposes. Creating derivative products or redistributing the code requires written permission from the author, and any public mention must credit **murordev** with a link to this repository.

See the full bilingual [LICENSE](LICENSE) file for details.

---

<div align="center">

Crafted with care by **[@murordev](https://t.me/murordev)**

</div>
