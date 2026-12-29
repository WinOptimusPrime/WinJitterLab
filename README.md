# WinJitterLab — Stop Bufferbloat Without an SQM Router

**Visual Live Bufferbloat, Sub-Millisecond Jitter, Packet Loss & 1-Click Windows Network Optimizer.**

Single-file, zero-install dark-mode desktop dashboard launched straight from PowerShell. Built to slash bufferbloat and jitter on Windows **without buying an SQM router**. No sketchy kernel drivers, 100% readable PowerShell — safe with **FACEIT AC, Vanguard, EAC, and BattlEye**, with automatic JSON baseline backup and 1-click factory revert.

---

## Quick Start (One-Liner)

Open **PowerShell** (run as **Administrator** to enable 1-Click Optimize; standard PowerShell works for all live diagnostics & speed tests) and run:

```powershell
irm https://raw.githubusercontent.com/WinOptimusPrime/WinJitterLab/main/WinJitterLab.ps1 | iex
```

---

## What the Visual Panel Does

### 1. Auto-Discovery & Live Telemetry Header
- Automatically detects your **Public IP**, **ISP / ASN & City**, **Nearest Cloudflare Edge Colo**, **Active Ethernet NIC & Link Speed**, **Local Router Gateway**, and **First ISP Hop**.
- Automatically scans and ranks the **closest DNS & Gaming relay servers** (Cloudflare, Google, Quad9, and Valve EU / NA / Asia relays) by real-time ping — click any server or enter a custom IP.

### 2. Live Speedtest, Bufferbloat & Continuous Testing
- **Start Full Test (`Unloaded -> Download Load -> Upload Load`):**
  - Live **Download Mbps** (6 streaming threads) & **Upload Mbps** (4 streaming threads)
  - Live **Ping (ms)**, **Avg & RFC 3550 Jitter (ms)**, **Packet Loss (%)**, and **Bufferbloat Grade (`A+` to `F`)**
  - Real-time scrolling **Latency & Jitter Oscilloscope**
  - Automatic hop-by-hop diagnosis that separates **PC TX Queue bloat**, **ISP BNG bloat**, and **GPON/XGS-PON optical upstream DBA jitter (~1–2 ms)**
- **Continuous Loop Toggle:** Check **Continuous Loop** to repeat Unloaded -> Download -> Upload runs back-to-back until you click Stop.
- **Live 20 Hz Monitor:** Continuous real-time Ping, Jitter, and Packet Loss oscilloscope on your selected server (great on a second monitor).

### 3. 1-Click Optimize (Our Proven High-Impact Fixes)
Saves your full original baseline to `%USERPROFILE%\WinJitterLab\baseline_backup.json` first (never overwritten), then applies:
- **Safe Low-Jitter NIC + OS UDP/AFD Profile:** Disables `Interrupt Moderation`, `Flow Control`, `EEE / Green Ethernet / Power Saving`, `LSOv2`, `RSC`, OS `UDP URO/USO`, and `ms_pacer` (removes Windows FIFO QoS stalls), sets optimal `TX = 512` (when supported) and `AFD` Fast I/O = `1500` MTU while keeping hardware Checksum Offloads enabled.
- **Safe Windows 11 BBRv2 + Kernel TCP Pacing (`pacingprofile=always`):** Disables IPv4 & IPv6 `loopbacklargemtu` **first** (prevents the Win11 24H2/25H2 loopback bug that crashes Steam `steamwebhelper`, Electron apps, and local servers), runs 6 live `127.0.0.1` + `::1` stress tests, and **auto-rolls back to CUBIC** if anything fails.
- **1G / 2.5G Toggle:** One-click toggle for users on 2.5GbE+ NICs with ~1 Gbps over-provisioned fiber plans whose ISP BNG causes +25–35 ms download bloat (keeps downloads below the ISP BNG shaper).
- **Factory Revert:** 1-click full restore from `%USERPROFILE%\WinJitterLab\baseline_backup.json`.

---

## Honest Limits (What Windows Can & Cannot Fix)

- **Windows CAN fix:** NIC coalescing/power-wake jitter, local PC TX queue microbursts (`BBR2` + `pacing=always` + optimal TX ring), and over-provisioned 1G fiber BNG download bloat (via `1.0 Gbps` link negotiation).
- **Windows CANNOT fix:** Full-network `+0 ms / +0 ms` Grade A+ bufferbloat across all devices (requires an **OpenWrt CAKE / FQ-CoDel SQM** router) or the **~1–2 ms upstream DBA polling floor** built into GPON/XGS-PON shared fiber.

---

## CLI Flags (Optional)
- `.\WinJitterLab.ps1` — Launches the dark-mode visual live panel (default)
- `.\WinJitterLab.ps1 -AuditOnly` — Prints NIC & TCP/UDP audit in terminal
- `.\WinJitterLab.ps1 -Revert` — Restores saved baseline from terminal

## License

[MIT](LICENSE)
