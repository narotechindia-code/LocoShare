# LocoShare — Development Status & Verification Report

**Application:** LocoShare  
**Developer:** Narotech India  
**Version:** 1.0.0  
**Platforms:** Windows 10/11 (64-bit) & Android  

---

## Completed & Verified

### Branding, Typography & Design System
- Official logo (`Assets/Logo.png`) preserved and bundled in `app/assets/images/logo.png`, converted to Windows `app_icon.ico` and Android `mipmap-*` launcher icons without modification.
- `CalSans-Regular.ttf` bundled locally in `app/assets/fonts/CalSans-Regular.ttf` and configured as the application-wide `fontFamily`.
- Mild yellow & warm white design system (`#FFD54F`, `#FFF1B8`, `#FFFDF7`, `#FFFFFF`, `#171717`, `#686868`, `#EAE6DA`, `#188038`, `#D93025`) with Light, Dark, and System Default appearance modes and dynamic Accent Colour presets + custom hex picker.
- Animated `LoadingScreen` shown during real initialization (SQLite DB, X25519 identity, preferences, discovery & TCP server startup).
- In-button loading states (`LocoLoadingButton`), blurred modal dialogs (`showLocoBlurDialog`), and reduced-motion support.

### Navigation & Screens
- **Windows:** Persistent compact left sidebar (`Home`, `History`, `Devices`, `Hub`, `Clipboard`, `Settings`) + user/device footer + system tray & close-to-tray support.
- **Android:** Left `NavigationDrawer` with hamburger menu, dimmed backdrop, back-button support (`PopScope`), and responsive mobile layout.
- **Home:** Greeting header, quick search, File Transfer hero card (`Send` / `Receive`), 4 pastel category tiles (`Videos`, `Photos`, `History`, `Files`), Connected Devices row, and Recent Transfers.
- **Send:** Drag-and-drop (`desktop_drop` on Windows), `Select Files`, `Select Folder`, selected file list with remove actions, multi-recipient selection, live progress & speed, and cancellation.
- **Receive:** Current device identity, 4-digit discovery code (discovery convenience only, 10-minute refresh/expiry), real scannable QR code (`qr_flutter`) with logo badge, `Share Code`, and Android QR scanner (`mobile_scanner`).
- **Connected Devices & Device Details:** Status indicators, Add Device (4-digit code / Manual IP), Reconnect, Device Info, Transfer Speed, and Forget Device (revokes pairing credentials without deleting files).
- **History:** Persisted in SQLite (`All`, `Sent`, `Received`, `Failed`, `Videos`, `Photos`, `Files`), Open File, Open Folder, Retry Failed Transfer, Remove History Entry (does not delete files).
- **Hub:** Simultaneous multi-device file/folder distribution with Select All / Deselect All, per-device progress, isolated error handling, and per-recipient retry.
- **Clipboard:** Explicit user permission consent dialog before enabling, Pause/Resume, per-device sync toggles, loop-prevention, and session activity list.
- **Settings:** All main cards (Device Name, Speed Control throttling, Appearance, Accent Colour) + all 7 additional options (Clipboard Sync, Auto Receive Trusted Only, Show Transfer Notifications, Receive Location picker, File Conflict Action, Start on System Boot, Minimize to System Tray on Windows) + Language & About Narotech India.

### Security & Transfer Engine
- X25519 ECDH key exchange + HKDF-SHA256 + ChaCha20-Poly1305 authenticated encryption (`SecurityService`).
- Chunked 64 KB streaming (`NetworkService`) with SHA-256 file integrity verification, speed-limit throttling, filename sanitization, and salted pairing token hashing.

---

## Build Deliverables (`dist/`)
- `dist/LocoShare-Setup-x64.exe` — NSIS Windows 64-bit installer (tested compilation; icon, directory selection, Start Menu & Desktop shortcuts, uninstaller).
- `dist/LocoShare-Portable-x64.zip` — Windows 64-bit portable archive with `LocoShare.portable` marker (stores data locally in `data/` without admin rights).
- `dist/LocoShare-Android-Release.apk` — Signed Android release APK (`minSdk 24`, `targetSdk` Flutter default).
- `dist/LocoShare-Android-Release.aab` — Signed Android App Bundle.

---

## Automated Tests Run
- `flutter analyze --no-pub`: 0 errors, 0 warnings.
- `flutter test` (`test/widget_test.dart`): All 3 tests passed:
  1. Filename sanitization (`..`, Windows reserved names).
  2. 4-digit discovery code & salted pairing token hash generation.
  3. End-to-end X25519 + ChaCha20-Poly1305 key exchange and loopback TCP file transfer with SHA-256 verification.
- Windows `LocoShare.exe` launch smoke test: Launched and remained alive cleanly (`PORTABLE_LAUNCH_OK=True`).

---

## Known Limitations / Untested Scenarios
- **Physical Android device / two-device LAN test:** No physical Android device or emulator was attached in this environment, so `LocoShare-Android-Release.apk` installation, Android camera QR scanning, and live Windows-to-Android LAN transfers were not tested on hardware.
- **Windows installer interactive UI:** `LocoShare-Setup-x64.exe` was compiled with NSIS 3.10, and the underlying `LocoShare.exe` binary was launch-tested, but the interactive installer wizard was not clicked through on a separate clean Windows VM.
- **Android background clipboard:** Per Android 10+ OS privacy restrictions, clipboard reading is only available while LocoShare is in the foreground.
