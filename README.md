<div align="center">
  <img src="Assets/Logofinal.png" alt="LocoShare Logo" width="110" />
  <h1>LocoShare</h1>
  <p><strong>Cross-Device File Sharing &amp; Synchronization for Windows &amp; Android</strong></p>
  <p>Built by <strong>Narotech India</strong></p>

  <p>
    <a href="https://locoshare-web.narotechindia.workers.dev">
      <img src="https://img.shields.io/badge/Website-LocoShare%20Live-FFD54F?style=for-the-badge&logo=cloudflare&logoColor=171717" alt="Website" />
    </a>
    <a href="https://github.com/narotechindia-code/LocoShare/releases/latest">
      <img src="https://img.shields.io/github/v/release/narotechindia-code/LocoShare?style=for-the-badge&color=188038" alt="Latest Release" />
    </a>
    <img src="https://img.shields.io/badge/Platforms-Windows%2010%2F11%20%7C%20Android-171717?style=for-the-badge" alt="Platforms" />
    <img src="https://img.shields.io/badge/Crypto-X25519%20%2B%20ChaCha20-2563EB?style=for-the-badge" alt="Encryption" />
  </p>
</div>

---

## Downloads

Visit the official **[LocoShare Download Portal](https://locoshare-web.narotechindia.workers.dev)** or grab the latest binaries directly from **[GitHub Releases](https://github.com/narotechindia-code/LocoShare/releases/latest)**:

| Platform | Package | Description |
| :--- | :--- | :--- |
| **Windows 10/11 (x64)** | `LocoShare-Setup-x64.exe` | Full NSIS installer with Start Menu & Desktop shortcuts |
| **Windows 10/11 (x64)** | `LocoShare-Portable-x64.zip` | Zero-install portable package (stores data locally) |
| **Android (7.0+ / API 24+)** | `LocoShare-Android-Release.apk` | Signed release APK with One Click Share & QR scanner |

---

## Key Features

- **Encrypted Local-Network Transfers:** X25519 ECDH key exchange + HKDF-SHA256 + ChaCha20-Poly1305 authenticated streaming with SHA-256 file integrity checks.
- **Quick Discovery & Pairing:** Automatic LAN discovery, scannable QR codes, 4-digit convenience discovery codes, and manual IP fallback.
- **One Click Share & Whitelist Devices (Android):** Share directly from Android's system Share Sheet to send silently in the background to whitelisted devices.
- **Quick Drag & Drop (Windows):** Large drop zone on the Home dashboard with file previews and optional auto-send to connected devices.
- **Multi-Device Hub:** Distribute files and folders concurrently to multiple connected devices with isolated per-device progress and retry.
- **In-App Media Browser & Viewer:** Browse device Videos, Photos, and Files with folder filtering & sorting, and preview/play media directly inside LocoShare.
- **Permission-Based Clipboard Sync:** Explicit user-consent clipboard sharing with per-device toggles and loop prevention.
- **Persistent History & Settings:** SQLite-backed transfer history, speed throttling, Light/Dark/System themes, custom accent colors, and Windows system tray integration.

---

## Project Structure

```text
LocoShare/
├── Assets/                 # Official LocoShare logos & Cal Sans font
├── app/                    # Flutter application (Windows x64 + Android)
│   ├── lib/
│   │   ├── models/         # Device, transfer, hub, and settings models
│   │   ├── screens/        # Home, Send, Receive, Devices, Hub, History, Clipboard, Settings
│   │   ├── services/       # SQLite, X25519/ChaCha20 security, TCP/UDP networking, platform hooks
│   │   ├── state/          # AppState coordinator & Share Sheet / CLI launch handlers
│   │   ├── theme/          # Mild Yellow & Warm White design system (Cal Sans)
│   │   └── widgets/        # Reusable loading buttons, blur dialogs, in-app media viewer
│   ├── android/            # Native Kotlin ShareProxyActivity, MainActivity, Manifest, Gradle
│   └── windows/            # Native Win32 runner, ICO resources, CMake configuration
├── packaging/windows/      # NSIS installer script (locoshare.nsi)
└── web/                    # Public landing page & dynamic GitHub Releases portal (Cloudflare Workers)
```

---

## Building from Source

### Prerequisites
- Flutter SDK (`3.50+`) & Dart (`3.11+`)
- Visual Studio Build Tools 2022 + NSIS 3.10 (for Windows installer)
- Android SDK & JDK 17+ (for Android APK/AAB)

### Commands

```bash
# Run unit & encrypted loopback transfer tests
cd app
flutter test

# Build Windows Release
flutter build windows --release

# Build Android Signed Release APK
flutter build apk --release
```

---

## License

Copyright (c) 2026 **Narotech India**. Licensed under the [MIT License](LICENSE).
