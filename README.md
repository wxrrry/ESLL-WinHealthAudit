<div align="center">

<img src="gui/logo.png" alt="WinHealthAudit logo" width="140">

# WinHealthAudit

**WINHEALTHAUDIT \\ ESLL**

A standalone Windows 10/11 health audit & PC control center — monochrome editorial UI, EN/RU interface, one installer.

![platform](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?style=flat-square&logo=windows&logoColor=white)
![runtime](https://img.shields.io/badge/runtime-.NET%20Framework%204.8%20%2B%20WebView2-512BD4?style=flat-square)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE?style=flat-square&logo=powershell&logoColor=white)
![version](https://img.shields.io/badge/version-2.1.10-blue?style=flat-square)
![license](https://img.shields.io/badge/license-MIT-green?style=flat-square)
[![build](https://github.com/wxrrry/ESLL-WinHealthAudit/actions/workflows/build.yml/badge.svg)](https://github.com/wxrrry/ESLL-WinHealthAudit/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/wxrrry/ESLL-WinHealthAudit?style=flat-square&logo=github)](https://github.com/wxrrry/ESLL-WinHealthAudit/releases/latest)
[![discussions](https://img.shields.io/github/discussions/wxrrry/ESLL-WinHealthAudit?style=flat-square&logo=github)](https://github.com/wxrrry/ESLL-WinHealthAudit/discussions)
![views](https://komarev.com/ghpvc/?username=wxrrry-ESLL-WinHealthAudit&label=views&style=flat-square&color=111111)

**No account. No subscription. No telemetry. Localhost-only desktop window.**

<p align="center">
  <a href="https://github.com/wxrrry/ESLL-WinHealthAudit/releases/latest/download/WinHealthAudit-Setup.exe">
    <img src="https://img.shields.io/badge/Download-WinHealthAudit--Setup.exe-000000?style=for-the-badge&logo=windows&logoColor=white" alt="Download WinHealthAudit-Setup.exe">
  </a>
</p>

<img src="docs/screenshots/demo.gif" alt="WinHealthAudit Live Demo" width="780">

</div>

---

## Contents

- [Download & Quick Start](#download--quick-start)
- [What's Inside](#whats-inside)
- [Screenshots](#screenshots)
- [Health Audit & Scoring](#health-audit--scoring)
- [Modules](#modules)
- [Security & Checksums](#security--checksums)
- [Build from Source](#build-from-source)
- [Community & Feedback](#community--feedback)
- [Русская версия](#русская-версия)

---

## Download & Quick Start

1. **Download** [**`WinHealthAudit-Setup.exe`**](https://github.com/wxrrry/ESLL-WinHealthAudit/releases/latest/download/WinHealthAudit-Setup.exe) from the [Latest Release](https://github.com/wxrrry/ESLL-WinHealthAudit/releases/latest).
2. **Run the installer** — it installs `WinHealthAudit.exe` and `WinHealthAudit.Core.exe`, creates Start Menu & Desktop shortcuts, and registers the app in Windows Search.
   - Supports silent installation: `WinHealthAudit-Setup.exe /S /D=C:\Path\To\Folder`
   - Existing installations are updated cleanly while preserving your settings and audit history.
3. **Requirements**: Windows 10 or Windows 11 (uses built-in `.NET Framework 4.8` and `Microsoft Edge WebView2` — no external runtimes required).

> **SmartScreen note**: Open-source binaries are unsigned, so Windows SmartScreen may show *"Windows protected your PC"*. You can verify the file's SHA-256 hash against `SHA256SUMS.txt` on the release page and click **More info → Run anyway**.

---

## What's Inside

- **Standalone Desktop Window (`WinHealthAudit.exe`)** — runs in a native Windows `WebView2` window with a dark titlebar, system tray icon, orbital splash screen, and automatic in-app update notifications.
- **Read-Only Audit Engine (`WinHealthAudit.Core.exe`)** — runs 11 non-destructive Windows health checks and can also be invoked standalone from the CLI (`--days`, `--json`, exit code = critical count).
- **11 Integrated Modules** — Overview (with live hardware & peripherals detection), Health Audit, Live Monitor, Drivers, Multi-Drive Programs & Games Hub, Storage Analyzer, Optimizer, Privacy, Benchmark, Device Tester, and Automation.
- **EN / RU Interface & Accessibility** — instant language switch, `Ctrl+K` command palette, Release History & Changelog viewer, and optional subtle UI sound feedback.

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/overview.png" alt="Overview Bento Dashboard with live telemetry and trends" width="800">
</p>
<p align="center">
  <em>Overview — hardware Bento tiles with monochrome SVG art, live telemetry, peripherals detection (headphones, mic, mouse, keyboard), system health ring, and audit trends.</em>
</p>

<p align="center">
  <img src="docs/screenshots/main.png" alt="Audit tab with scoring criteria and findings" width="800">
</p>
<p align="center">
  <em>Audit — 11 read-only checks, health score (0–100) with status grade, scoring criteria, severity filters, and Markdown/JSON reports.</em>
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/programs.png" alt="Programs Hub" width="100%"><br><sub><b>Programs</b> — multi-drive app &amp; game scanner (C:, D:, Steam, Epic), extracted icons, detail cards, leftover quarantine &amp; <code>winget</code> updater</sub></td>
    <td width="50%"><img src="docs/screenshots/automation.png" alt="Automation and Backups" width="100%"><br><sub><b>Automation</b> — scheduled maintenance tasks, Windows restore points, driver backups &amp; quarantine</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/settings.png" alt="Settings Popover" width="100%"><br><sub><b>Settings</b> — floating popover menu: language (EN/RU), startup, auto-repeat, UI sounds, reports folder &amp; release history</sub></td>
    <td width="50%"><img src="docs/screenshots/history.png" alt="History Sparkline" width="100%"><br><sub><b>History</b> — health score over time, per-run snapshots &amp; trend sparklines</sub></td>
  </tr>
</table>

---

## Health Audit & Scoring

The core engine (`WinHealthAudit.Core.exe`) runs **11 read-only checks** (`SystemInfo`, `Hardware`, `SystemState`, `EventLog`, `Disk`, `DeviceManager`, `Performance`, `Boot`, `Processes`, `WheaErrors`, `Gaming`) and computes a **Health Score (0–100)**:

- **Formula**: `100 − (8 × Critical) − (2 × Warning)` (`Info` findings carry `0` penalty)
- **Status Scale**:
  - `90–100` — **Excellent**
  - `75–89` — **Good**
  - `50–74` — **Fair**
  - `0–49` — **Critical**

---

## Modules

| Module | Capabilities |
| :--- | :--- |
| **Overview** | PC model, OS, uptime, KPIs, live telemetry bars, clickable hardware cards (GPU, CPU, RAM, Storage, Displays, Network), connected **Peripherals** (`Headphones`, `Microphone`, `Mouse`, `Keyboard` with SVG device cards), System Health ring & Audit Trends. |
| **Audit** | 11 read-only health checks, findings with `NEW` delta badges, expandable details, rule hiding, History sparkline, live Log, Markdown & JSON export. |
| **Monitor** | Live CPU, RAM, GPU (`nvidia-smi` / DXGI / WMI with `Sysnative` support), SMART disk health, Wi-Fi/Ethernet, DNS latency test & presets, active processes with End Process / Open Location. |
| **Drivers** | Signed driver inventory, problem devices, Windows Update driver scan, `pnputil` backup export, System Restore Point creation. |
| **Programs** | Multi-drive discovery across all drives (`C:`..`Z:`, Steam, Epic Games, Standalone), real app icons, detail cards, leftover scanner + Quarantine/Restore, `winget` Updater, App Hangar catalog. |
| **Storage** | Drive usage overview, fast interactive folder breakdown with real-time progress & drill-down navigation, largest files, SHA-256 duplicate finder, Recycle Bin deletion. |
| **Optimizer** | Temp & shader cache cleanup, Startup apps, Services manager, Power plans, Game Mode / HAGS, Debloat tweaks, SFC / DISM / Network / WU repairs. |
| **Privacy** | Security score (Defender, Firewall, UAC, Secure Boot, TPM), Windows tracking toggles, open listening ports, Camera/Mic/Location permissions, persistence audit. |
| **Benchmark** | CPU single/multi-core, GPU WebGL shader, memory bandwidth, disk sequential read/write benchmarks & saved history. |
| **Tester** | Keyboard actuation visualizer, dead pixel screen test, L/R/Stereo speaker test, microphone level meter, camera preview, mouse CPS test & gamepad visualizer. |
| **Automation** | Scheduled Windows Task Scheduler maintenance presets, System Restore Points, driver backups & quarantine overview. |

---

## Security & Checksums

- **Zero Telemetry & Localhost-Only**: No external tracking, no background daemons, no kernel drivers. The embedded API binds exclusively to `127.0.0.1`.
- **SHA-256 Release Checksums**: Every release includes `SHA256SUMS.txt` generated by GitHub Actions. Verify your download in PowerShell:
  ```powershell
  Get-FileHash .\WinHealthAudit-Setup.exe -Algorithm SHA256
  ```
- Read the full [Security Policy (`SECURITY.md`)](SECURITY.md) for architecture details and vulnerability reporting.

---

## Build from Source

Only Windows 10/11 and the built-in `.NET Framework 4.x` compiler (`csc.exe`) are required:

```cmd
build.cmd
```

Outputs to `bin\`: `WinHealthAudit-Setup.exe`, `WinHealthAudit.exe`, and `WinHealthAudit.Core.exe`.

---

## Community & Feedback

- 💬 **Questions & Ideas**: [GitHub Discussions](https://github.com/wxrrry/ESLL-WinHealthAudit/discussions)
- 🐛 **Bug Reports & Feature Requests**: [Open an Issue](https://github.com/wxrrry/ESLL-WinHealthAudit/issues/new/choose)

---

## Русская версия

**WinHealthAudit \\ ESLL** — автономный центр аудита, мониторинга и управления Windows 10/11 в монохромном стиле с русским и английским интерфейсом.

### Быстрая установка
1. Скачайте [**`WinHealthAudit-Setup.exe`**](https://github.com/wxrrry/ESLL-WinHealthAudit/releases/latest/download/WinHealthAudit-Setup.exe) со страницы [последнего релиза](https://github.com/wxrrry/ESLL-WinHealthAudit/releases/latest).
2. Запустите установщик (поддерживается тихая установка `/S /D=C:\Path` и обновление поверх текущей версии с сохранением настроек).
3. При желании проверьте контрольную сумму файла по `SHA256SUMS.txt` из релиза:
   ```powershell
   Get-FileHash .\WinHealthAudit-Setup.exe -Algorithm SHA256
   ```

### Основные возможности
- **Самостоятельное окно (`WinHealthAudit.exe`)** на базе встроенного `WebView2` с треем, окном обновлений «Что нового» и полной историей версий.
- **Главная (Overview)** — сводка по ПК, живые графики нагрузки, карточки компонентов (GPU, CPU, RAM, Накопители, Экраны, Сеть) с переходом в целевые разделы, а также блок **Периферия** (*Наушники*, *Микрофон*, *Мышка*, *Клавиатура*) с векторными карточками устройств.
- **Аудит** — 11 read-only проверок, формула оценки `100 − (8 × Critical) − (2 × Warning)` со шкалой состояния, история запусков и отчёты в Markdown/JSON.
- **Все модули управления** — *Монитор*, *Драйверы*, *Программы* (со всех дисков включая Steam и Epic Games), *Диски* (интерактивный анализатор места и дубликаты), *Оптимизация*, *Приватность*, *Тест ПК*, *Тестер устройств* и *Задачи*.
- **Безопасность** — без телеметрии, драйверов и скрытых служб; подробнее в [SECURITY.md](SECURITY.md).
