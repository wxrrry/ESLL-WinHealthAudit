> **v3.0.0 · Read-only diagnostics / Только диагностика.** [Release notes / Что изменилось](docs/release-notes/v3.0.0.md) · [Технический аудит и тесты](docs/REVISION-RU.md)

<div align="center">

<img src="gui/logo.png" alt="WinHealthAudit logo" width="140">

# WinHealthAudit

**WINHEALTHAUDIT \\ ESLL**

A standalone Windows 10/11 health audit & diagnostic dashboard — monochrome editorial UI, EN/RU interface, one installer.

![platform](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?style=flat-square&logo=windows&logoColor=white)
![runtime](https://img.shields.io/badge/runtime-.NET%20Framework%204.8%20%2B%20WebView2-512BD4?style=flat-square)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE?style=flat-square&logo=powershell&logoColor=white)
![version](https://img.shields.io/badge/version-3.0.0-blue?style=flat-square)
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
   - Close the previous version before upgrading. Existing settings and history formats are preserved.
3. **Requirements**: Windows with .NET Framework 4.8, Windows PowerShell 5.1 and Microsoft Edge WebView2 Runtime. Tested on Windows 11 Pro.

> **SmartScreen note**: Open-source binaries are unsigned, so Windows SmartScreen may show *"Windows protected your PC"*. You can verify the file's SHA-256 hash against `SHA256SUMS.txt` on the release page and click **More info → Run anyway**.

---

## What's Inside

- **Standalone Desktop Window (`WinHealthAudit.exe`)** — runs in a native Windows `WebView2` window with a dark titlebar, system tray icon, orbital splash screen, and local release notes.
- **Read-Only Audit Engine (`WinHealthAudit.Core.exe`)** — runs 11 non-destructive Windows health checks and can also be invoked standalone from the CLI (`--days`, `--json`, exit code = critical count).
- **11 Integrated Modules** — Overview (with live hardware & peripherals detection), Health Audit, Live Monitor, Drivers, Multi-Drive Programs & Games Hub, Storage Analyzer, Optimizer, Privacy, Benchmark, Device Tester, and Automation.
- **EN / RU Interface & Accessibility** — instant language switch, `Ctrl+K` command palette, Release History & Changelog viewer, and optional subtle UI sound feedback.

---

## Screenshots

Earlier UI screenshots are archived under [docs/screenshots](docs/screenshots). Some actions shown in 2.x were removed in 3.0.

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
| **Monitor** | Local CPU, RAM, GPU, drive, network and process readings. |
| **Drivers** | Driver inventory, problem devices and existing backups. |
| **Programs** | Installed software, games on fixed drives and quarantine inventory. |
| **Storage** | Drive usage, folder sizes, large files and duplicate detection. |
| **Optimizer** | Cache sizes, startup entries, services and performance settings. |
| **Privacy** | Security status, open ports, permissions and tracking settings. |
| **Benchmark** | CPU estimate, WebGL rendering, memory bandwidth and previous results. |
| **Tester** | Keyboard actuation visualizer, dead pixel screen test, L/R/Stereo speaker test, microphone level meter, camera preview, mouse CPS test & gamepad visualizer. |
| **Automation** | Review existing tasks, restore points and backups. |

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

**WinHealthAudit \\ ESLL** — автономный центр аудита, мониторинга и диагностики Windows 10/11 в монохромном стиле с русским и английским интерфейсом.

### Быстрая установка
1. Скачайте [**`WinHealthAudit-Setup.exe`**](https://github.com/wxrrry/ESLL-WinHealthAudit/releases/latest/download/WinHealthAudit-Setup.exe) со страницы [последнего релиза](https://github.com/wxrrry/ESLL-WinHealthAudit/releases/latest).
2. Закройте предыдущую версию. Запустите установщик (поддерживается тихая установка `/S /D=C:\Path` и обновление поверх текущей версии с сохранением настроек).
3. При желании проверьте контрольную сумму файла по `SHA256SUMS.txt` из релиза:
   ```powershell
   Get-FileHash .\WinHealthAudit-Setup.exe -Algorithm SHA256
   ```

### Основные возможности
- **Самостоятельное окно (`WinHealthAudit.exe`)** на базе встроенного `WebView2` с треем, окном обновлений «Что нового» и полной историей версий.
- **Главная (Overview)** — сводка по ПК, живые графики нагрузки, карточки компонентов (GPU, CPU, RAM, Накопители, Экраны, Сеть) с переходом в целевые разделы, а также блок **Периферия** (*Наушники*, *Микрофон*, *Мышка*, *Клавиатура*) с векторными карточками устройств.
- **Аудит** — 11 read-only проверок, формула оценки `100 − (8 × Critical) − (2 × Warning)` со шкалой состояния, история запусков и отчёты в Markdown/JSON.
- **Разделы диагностики** — *Монитор*, *Драйверы*, *Программы* (с локальных дисков включая Steam и Epic Games), *Диски* (интерактивный анализатор места и дубликаты), *Оптимизация*, *Приватность*, *Тест ПК*, *Тестер устройств* и *Задачи*.
- **Безопасность** — без телеметрии, драйверов и скрытых служб; подробнее в [SECURITY.md](SECURITY.md).
