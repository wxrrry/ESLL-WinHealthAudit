# Security Policy

## Architecture & Privacy Guarantees

**WinHealthAudit \\ ESLL** is built as a local, transparent Windows diagnostics and control suite:

- **Read-Only Audit Engine**: The core health audit (`WinHealthAudit.Core.exe`) inspects hardware, event logs, drivers, disks, and boot metrics in strict read-only mode without altering system state.
- **No Telemetry or External Tracking**: Zero analytics, zero crash-reporting beacons, zero account requirements. All diagnostics and UI state stay locally in `%LOCALAPPDATA%\WinHealthAudit`.
- **Localhost-Only Backend**: The embedded PowerShell API server binds strictly to `127.0.0.1` on an ephemeral local port, serving only the local `WebView2` window.
- **Strict External URL Allowlist**: `/api/open-url` only permits opening verified HTTPS URLs under `https://github.com/wxrrry/ESLL-WinHealthAudit` and official GitHub release asset domains.
- **No Background Services or Kernel Drivers**: No always-on background daemon or kernel-mode driver is installed. Scheduled tasks are created only if you explicitly configure them in the **Automation** module.
- **Reversible Actions**: Cleanup, uninstaller leftovers, and driver operations support Quarantine, Recycle Bin deletion, and one-click Windows System Restore Point creation.

---

## Verifying Release Integrity (SHA-256)

Every official GitHub release starting from `v2.1.9` includes a `SHA256SUMS.txt` file generated directly in GitHub Actions.

To verify `WinHealthAudit-Setup.exe` in PowerShell before running:

```powershell
Get-FileHash .\WinHealthAudit-Setup.exe -Algorithm SHA256
```

Compare the resulting hash against `SHA256SUMS.txt` on the [Releases](https://github.com/wxrrry/ESLL-WinHealthAudit/releases) page.

---

## Windows SmartScreen Notice

Because open-source releases are not signed with a commercial Authenticode certificate, Windows SmartScreen may display *"Windows protected your PC"* on first launch. You can:
1. Verify the binary SHA-256 hash against `SHA256SUMS.txt`, or build directly from source via `build.cmd` using the built-in Windows `.NET Framework` compiler.
2. Click **More info → Run anyway** if the checksum matches.

---

## Reporting a Vulnerability

If you discover a security issue (for example, command injection, privilege escalation, or unsafe path handling):

1. **Do not** open a public issue with exploit details.
2. Report it privately via [GitHub Security Advisories](https://github.com/wxrrry/ESLL-WinHealthAudit/security/advisories/new) or contact the maintainer through GitHub.
3. Please include the version, reproduction steps, and affected file/module.
