# WinJitterLab — Fix CS2 Jitter, Packet Loss & Bufferbloat Without an SQM Router

**A free, open-source 60Hz visual latency/jitter speedtest & 1-click Windows 10/11 network optimizer — built specifically to fix Counter-Strike 2 (CS2) jitter, packet loss, high ping spikes, and bufferbloat without buying an SQM router.**

Single-file, zero-install dark-mode desktop dashboard launched straight from PowerShell. Zero third-party binaries or kernel drivers — **100% safe with VAC, FACEIT AC, Vanguard, EAC, and BattlEye**, with automatic JSON baseline backup and 1-click factory revert.

---

## Quick Start (One-Liner)

Open **PowerShell** (run as **Administrator** to use **1-Click Optimize**; standard PowerShell works for all live 60Hz tests) and paste:

```powershell
irm https://raw.githubusercontent.com/WinOptimusPrime/WinJitterLab/main/WinJitterLab.ps1 | iex
```

---

## Why This Tool Was Created (Counter-Strike 2 Focus)

After CS2's network telemetry update exposed live **`↓Jitter` / `↑Jitter`** and **packet misdelivery / loss**, thousands of players on fast fiber connections still suffer from:
- **CS2 jitter spikes & rubber-banding** even with low ping and high FPS
- **+25 to +35 ms bufferbloat** on Speedtest.net / Waveform whenever anything downloads or uploads in the background
- **Broken Windows "ping booster" scripts** that blindly apply registry hacks or enable Windows 11 `BBRv2` without fixing the `loopbacklargemtu` bug (which crashes Steam `steamwebhelper`, Discord, and localhost apps)

**WinJitterLab was created specifically to solve CS2 jitter, packet loss, and bufferbloat scientifically on Windows** — measuring every hop before and after so you can *see* your real ping, jitter, and packet loss improve live at **60 Hz**.

---

## Features Inside the 60Hz Visual Panel

### 1. Live 60Hz Cloudflare-Style Telemetry Dashboard
- **Left-to-right priority layout:** **Live Ping & Jitter** -> **Packet Loss & Status** -> **Download Speed (Mbps)** -> **Upload Speed (Mbps)** + **Bufferbloat Grade (`A+` to `F`)**.
- **Smooth 60Hz Dual-Line Area Graph:** Real-time **Ping (cyan)** and **Jitter (orange)** smooth lines with translucent gradient fills and live tip indicators (zero clunky bars).
- **Auto-Detection Header:** Displays your **Public IP**, **ISP / ASN & City**, **Nearest Cloudflare Edge**, **Active Ethernet NIC & Link Speed**, **Local Router Gateway**, and **First ISP Hop**.

### 2. Auto-Discovered Closest CS2 & DNS Servers
- Automatically pings and ranks **Valve CS2 SDR relays** (Amsterdam, Frankfurt, London, Vienna, Stockholm, Warsaw, Virginia, Chicago, Los Angeles, Singapore, Tokyo) + Cloudflare/Google/Quad9 on startup.
- Auto-selects your **#1 lowest-ping server**, or click any server / type a custom CS2 server IP.

### 3. Unloaded, Full-Load & Continuous Testing
- **Start Full Test (`Unloaded -> Download Load -> Upload Load`):** Measures idle ping/jitter, 6-stream download saturation bloat, and 4-stream upload saturation bloat with live Mbps and **Bufferbloat Grade (`A+` to `F`)**.
- **Continuous Loop:** Toggle **Continuous Loop** to continuously cycle Unloaded -> Download -> Upload tests back-to-back while tuning.
- **Live 60Hz Monitor:** Run a continuous 60Hz Ping, Jitter, and Packet Loss telemetry graph against your closest CS2 server on a second monitor.

### 4. 1-Click Optimize (Complete Universal CS2 & Bufferbloat Stack + Exact 1-Click Rollback)
Before changing **anything**, WinJitterLab reads and snapshots **every single original Windows, NIC, DNS, registry, binding, and power value** into `%USERPROFILE%\WinJitterLab\baseline_backup.json` (never overwritten), so **`Factory Revert`** can restore your exact pre-optimization Windows state in 1 click.

Auto-detects your active wired Ethernet adapter **regardless of adapter name or vendor** (works dynamically across **Realtek, Intel I219/I225/I226, Killer, Marvell/Aquantia, Broadcom**, etc. using multi-vendor registry keywords + display-name fallbacks), then applies:
- **Universal Low-Jitter NIC Profile:** Sets **both `Transmit Buffers = 512` and `Receive Buffers = 512`** (auto-snapped to your driver's valid step), disables `Interrupt Moderation`, `Flow Control`, `EEE / Advanced EEE / Green Ethernet / Gigabit Lite / Power Saving`, `LSOv2 (IPv4/IPv6)`, `RSC (IPv4/IPv6)`, `ARP/NS Offload`, `Wake-on-LAN`, OS NIC Power Management, dynamic `PnPCapabilities = 24` / `PowerDownPll = 0`, and sets NIC Interrupt Priority = **High** (`DevicePriority = 3`, keeping default MSI-X routing) while keeping Hardware Checksum Offloads (`Rx & Tx Enabled`).
- **Clean OS Gaming, NDIS & Power Stack:** Disables unnecessary NDIS filters (`ms_pacer`, `ms_lldp`, `ms_lltdio`, `ms_rspndr`), switches active NIC to fast **Cloudflare IPv4/IPv6 DNS (`1.1.1.1` / `1.0.0.1`)**, disables `UDP URO/USO`, `TCP RSC`, NetBIOS, and legacy tunnels (`teredo`/`isatap`/`6to4`), sets per-interface `TcpAckFrequency = 1` & `TCPNoDelay = 1`, `AFD` Fast I/O = `1500` MTU, `MMCSS NetworkThrottlingIndex = 0xFFFFFFFF` + High `Games` priority, disables Windows Update P2P uploads (`DODownloadMode = 0`) & `PowerThrottling`, enables `GlobalTimerResolutionRequests = 1`, and disables AC `PCIe ASPM` & `USB Selective Suspend` (keeping your Balanced plan intact for X3D/CPPC).
- **Safe Windows 11 BBRv2 + Kernel TCP Pacing (`pacingprofile=always`):** Disables IPv4 & IPv6 `loopbacklargemtu` **first** (prevents Win11 24H2/25H2 Steam `steamwebhelper` crashes), runs 6 live `127.0.0.1` + `::1` stress tests, and **auto-rolls back to CUBIC** if any test fails.
- **1G / 2.5G ISP-BNG Bypass Toggle:** For players on **2.5GbE+ NICs with ~1 Gbps over-provisioned fiber** (where downloads hit ~1.05–1.15 Gbps and trigger a +30 ms ISP BNG buffer), locking the NIC to `1.0 Gbps Full Duplex` keeps downloads below the ISP shaper and can drop download bufferbloat from **+30 ms to ~0 ms** without buying an SQM router!
- **1-Click Factory Revert:** Reads `%USERPROFILE%\WinJitterLab\baseline_backup.json` and restores every single original NIC property, NDIS binding, DNS (DHCP or prior static), TCP/UDP/AFD/MMCSS/Timer/PowerThrottling/DO registry value, and AC PCIe/USB power index in 1 click.

---

## Real-World Verified Results (1 Gbps Fiber, No SQM Router)

| Metric | Before (Windows Defaults) | After WinJitterLab |
| :--- | :--- | :--- |
| **Download Bufferbloat (1 Gbps load)** | +30 ms (ISP BNG queue) | **+0 ms** (Waveform) / **+0.3 ms** Med |
| **Unloaded Jitter (Waveform)** | 3.4 ms (`8 ms` ping) | **0.9 ms** (`5 ms` ping) |
| **Local LAN Jitter (200 pings)** | Coalesced / power-saving | **0.18 ms** (`0.51 ms` Med, 0% loss) |
| **Upload TX Queue Bloat (4 streams)** | 32.9 ms Med / 86.1 ms Max | **8.8 ms Med / 17.8 ms Max** |
| **CS2 In-Game Telemetry** | Spiky upload jitter | **`↓0 ms / ↑1 ms`**, **0.0% loss / miss** |

---

## Honest Engineering Notes (CS2 Upload Jitter & Hardware Limits)

- **Why CS2 can still show `↑1–2 ms` upload jitter on fiber (`↓0 ms` download):** Residential **GPON / XGS-PON** fiber uses shared TDMA upstream scheduling (DBA), which adds an unavoidable ~1–2 ms polling window between your fiber ONT and ISP Hop 2. WinJitterLab automatically detects and flags this PON DBA signature so you don't waste hours chasing ISP fiber physics in Windows.
- **When you still need an SQM router:** If multiple devices in your house saturate upload/download simultaneously while you play CS2, only a router running **OpenWrt CAKE / FQ-CoDel SQM** (e.g., GL.iNet Flint 2 or an x86 mini-PC) can enforce network-wide `+0 ms / +0 ms` Grade A+ isolation across all devices.

---

## Safety & Transparency

- **Single auditable `.ps1` file** — inspect every line on GitHub before running.
- **Anti-Cheat Safe** — zero unsigned drivers, zero WinDivert/NDIS hooks, zero process injection.
- **Non-Destructive** — full JSON baseline backup + 1-click Factory Revert (`.\WinJitterLab.ps1 -Revert`).

## License

[MIT](LICENSE)
