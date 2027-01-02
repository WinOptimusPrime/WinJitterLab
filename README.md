<div align="center">

# WinJitterLab

**Fix CS2 Jitter, Packet Loss &amp; Bufferbloat Without an SQM Router — 60Hz Live Telemetry Dashboard, Regional FACEIT/Valve Map &amp; Live Network Auditor**

[![Version](https://img.shields.io/badge/version-v4.7.1-6366F1?style=flat-square)](https://github.com/WinOptimusPrime/WinJitterLab)
[![Platform](https://img.shields.io/badge/Windows_10%2F11-PowerShell_5.1%2B-18181B?style=flat-square&logo=windows11&logoColor=white)](https://github.com/WinOptimusPrime/WinJitterLab)
[![Anti-Cheat](https://img.shields.io/badge/FACEIT_%7C_VAC_%7C_Vanguard-100%25_Safe-10B981?style=flat-square)](#safety--transparency)
[![License](https://img.shields.io/badge/License-MIT-27272A?style=flat-square)](LICENSE)

**[Launch Installer Website](https://winoptimusprime.github.io/WinJitterLab/)** &nbsp;&middot;&nbsp; **[Inspect Source Code](WinJitterLab.ps1)** &nbsp;&middot;&nbsp; **[WindowsHero (All-in-One Flagship)](https://winoptimusprime.github.io/WindowsHero/)** &nbsp;&middot;&nbsp; **[WinCS2Lab (CS2 Legacy)](https://winoptimusprime.github.io/WinCS2Lab/)** &nbsp;&middot;&nbsp; **[Changelog](CHANGELOG.md)**

<br/><br/>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./assets/winjitterlab-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="./assets/winjitterlab-light.png">
  <img alt="WinJitterLab One-Way UDP Dashboard" src="./assets/winjitterlab-dark.png">
</picture>

*Real lossless capture — adapts automatically to Dark Mode or Apple-style Silver Light Mode.*

</div>

---

## Quick Start (One-Liner)

Press **Win + X** &rarr; **Terminal** (or **Terminal (Admin)** for **1-Click Optimize** — clicking Optimize in non-admin mode automatically prompts to elevate) and paste:

```powershell
irm https://raw.githubusercontent.com/WinOptimusPrime/WinJitterLab/main/WinJitterLab.ps1 | iex
```

> All **7 verifiable CS2 network modules** are enabled by default for instant **1-Click Optimize (CS2 Optimal)** — or click **Customize (7/7)** anytime to uncheck anything (such as Cloudflare DNS). Automatically scans & saves your exact machine defaults before touching anything so **Restore** puts everything right back.

---

## Realistic Expectations — Enthusiast Fine-Tuning, Not Magic

A clean Windows 11 PC on wired Ethernet already performs well at idle, though real-world setups with default NIC power-saving/coalescing, background Windows Update P2P uploads, or over-provisioned multi-gig ISP BNGs often suffer avoidable jitter spikes. **WinJitterLab is NOT a magic "0 ms ping" fix and will not replace an OpenWrt CAKE / FQ-CoDel SQM router for multi-device household bufferbloat.**

Instead, it is designed for **enthusiasts looking for transparent telemetry and incremental, PC-dependent consistency gains**:
- **Measure first, tweak second:** Benchmark your real unloaded ping/jitter, loaded download/upload bufferbloat, router vs. ISP hop latency, and live FACEIT / Valve CS2 server routes before changing anything.
- **Incremental, measurable gains:** Depending on your NIC, driver defaults, and ISP, expect roughly **0.2–1.0 ms** cleaner local NIC pacing (disabling coalescing/EEE), smoother background TCP upload queues (`BBRv2` + `TX/RX = 512`), lower Wi-Fi roaming/sleep spikes, and a major download bloat drop **only if** your `2.5GbE+` NIC is hitting an over-provisioned ~1 Gbps ISP BNG queue (like the 1 Gbps fiber example below).
- **Full transparency on impact:** We separate **measurable hardware/protocol tweaks** from **low/minimal, PC-dependent OS edge-case settings** — every module can be toggled in **`Customize (7/7)`** and rolled back completely with **`Restore`**.

### Expected Impact Breakdown (What Moves the Needle vs. Minimal/PC-Dependent)

| Setting | Expected Impact | Technical Explanation & Trade-Off |
| :--- | :--- | :--- |
| **Smart Auto `1.0 Gbps` BNG Bypass** | **High (ISP-specific)** | Only triggers if your Full Test detects heavy download bloat (`>12 ms P95`) on a `2.5G+` NIC hitting a ~1 Gbps ISP BNG. Never touches true 2+ Gbps plans. |
| **NIC `Interrupt Moderation`, `EEE`, `Flow Control`, `LSOv2`, `RSC` Off** | **Small / Measurable** | Removes ~0.2–1.0 ms of NIC packet coalescing and link power-state wake jitter. *Trade-off:* slightly higher CPU interrupt rate at 1 Gbps bulk loads (negligible on modern CPUs). HW Checksums stay **ON**. |
| **`TX = 512` / `RX = 512` Ring Buffers** | **Small / Measurable** | Empirically verified U-curve sweet spot on Realtek RTL8125D with `LSOv2` off — avoids both NDIS software queue stalls (`TX=64`) and deep hardware queues (`TX=1024`). |
| **Safe Win11 `BBRv2` + Kernel Pacing (`always`)** | **Moderate (under load)** | **Note:** CS2 uses **UDP**, not TCP. `BBRv2` does not change CS2 UDP directly — it prevents *background TCP traffic* (Steam updates, browser streams, cloud sync) from stuffing your ISP/router FIFO and spiking CS2 ping. Disables IPv4/IPv6 `loopbacklargemtu` first & runs 6 loopback tests with auto-rollback to CUBIC. |
| **`UDP URO/USO`, `ms_pacer` & Update P2P Off** | **Low / Consistency** | Prevents OS-level UDP coalescing, removes unused QoS FIFO overhead, and stops background Windows Update P2P uploads mid-match. |
| **`TcpAckFrequency`, `TCPNoDelay`, `AFD=1500`, `NetworkThrottlingIndex`** | **Minimal / PC-Dependent** | Purely network-related edge-case keys kept for completeness (toggleable in **Customize**). CS2 uses UDP (`<1024 B`), so Nagle/AFD won't lower CS2 ping on their own — results are subtle and system-dependent. |

**Strictly Network-Only Scope (Zero Non-Network OS Changes):** WinJitterLab ONLY modifies network adapter, NDIS, TCP/UDP, DNS, and network-throttling/P2P settings — never touching CPU/GPU power plans, timers, services, Windows shell, VBS/HVCI/Defender, MPO, or unsafe NIC core pinning. *(For full Windows 11 PC fine-tuning, debloat & NVIDIA Auto-OC, see our sister tool **[WinCS2Lab](https://winoptimusprime.github.io/WinCS2Lab/)**.)*

---

## Real-World Results — 1 Gbps Fiber ISP Example (No SQM Router)

Measured on **Windows 11 + Realtek 2.5GbE + stock 1 Gbps Fiber ISP router (zero SQM)** before and after **WinJitterLab**:

```mermaid
xychart-beta
    title "1 Gbps Fiber ISP — Latency & Jitter Reduction (Lower is Better, ms)"
    x-axis ["DL Bloat (1G Load)", "Unloaded Jitter", "UL Queue Med", "UL Max Spike"]
    y-axis "Latency / Jitter (ms)" 0 --> 90
    bar [30.0, 3.4, 32.9, 86.1]
    bar [0.3, 0.9, 8.8, 17.8]
```

*(First bar = Stock Windows Defaults · Second bar = After WinJitterLab)*

```text
1 Gbps Fiber ISP — Before vs. After WinJitterLab
==============================================================================
Download Bloat (1 Gbps load)   Before  ██████████████████████████████  +30.0 ms
                               After   ▏                                +0.3 ms  (-99% / +0 ms Waveform!)

Unloaded Jitter (Waveform)     Before  █████████████████                3.40 ms  (8 ms ping)
                               After   ████                             0.90 ms  (5 ms ping, -73%)

Local LAN Jitter (200 pings)   Before  ██████                           ~1.2 ms  (coalesced/EEE)
                               After   ▉                                0.18 ms  (0.51 ms Med, 0% loss)

Upload Queue Bloat (4 streams) Before  ██████████████████████████████   32.9 ms  (86.1 ms max spike)
                               After   ████████                          8.8 ms  (17.8 ms max, -75%)

CS2 In-Game Telemetry (DM/EU)  After   ↓0 ms / ↑1 ms  |  0.0% Loss  |  0.0% Miss  |  5.3 ms EU
==============================================================================
```

```mermaid
xychart-beta
    title "Realtek TX Ring Curve Benchmark (1 Gbps Fiber Upload P95 Latency, ms)"
    x-axis ["TX 64", "TX 256", "TX 512 (Optimal)", "TX 1024"]
    y-axis "Router P95 Under Load (ms)" 0 --> 36
    line [30.9, 23.4, 15.7, 31.6]
```

> Why **TX=512 / RX=512** won our empirical U-curve: below `512`, disabling `LSOv2` starves the NIC hardware ring into Windows' slower NDIS software queue (`31 ms` P95); above `512`, the hardware ring itself deepens (`32 ms` P95). `512 / 512` hits the exact floor (`15.7 ms` P95, `833 Mbps`).

---

## Why This Tool Was Created (Counter-Strike 2 Focus)

After CS2's network telemetry update exposed live **`↓Jitter` / `↑Jitter`** and **packet misdelivery / loss**, thousands of players on fast fiber connections still suffer from:
- **CS2 jitter spikes & rubber-banding** even with low ping and high FPS
- **+25 to +35 ms bufferbloat** on Speedtest.net / Waveform whenever anything downloads or uploads in the background
- **Broken Windows "ping booster" scripts** that blindly apply registry hacks or enable Windows 11 `BBRv2` without fixing the `loopbacklargemtu` bug (which crashes Steam `steamwebhelper`, Discord, and localhost apps)

**WinJitterLab was created specifically to solve CS2 jitter, packet loss, and bufferbloat scientifically on Windows** — running a real 3-phase test (**`1. Unloaded` -> `2. Download Load` -> `3. Upload Load`**) with a live global relay route map, percentile spread whiskers, and real-time **Network Quality Ratings** + **Bufferbloat Grade**.

---

## Features Inside the v4.7 Minimalist Top-Menu Dashboard

### 1. Live 9-Point Network & Bufferbloat Auditor + Readiness Score
- **Live `NET AUDIT` Readiness Badge (`0–100%`):** Locale-independent real-time audit checking **strictly network settings**: NIC TX/RX buffers (`512/512`), offloads/EEE/IntMod, NIC power, PCI MSI Mode & High IRQ priority, `ms_pacer`/NDIS bindings, Safe `BBRv2` + `pacingprofile=always` + `loopbacklargemtu=disable`, UDP URO/USO & TCP RSC, optional Cloudflare DNS & TCP NoDelay, Network Throttling / Update P2P / AFD, and pre-change backup snapshot.
- **Color-Coded `[OK]` / `[TODO]` Checklist + Live Execution Log:** Click **`Live Network Audit`** (or the header `NET AUDIT` badge) to inspect every setting in real time and watch timestamped optimization/restore logs stream live — or run `.\WinJitterLab.ps1 -AuditOnly` in terminal.

### 2. Auto-Zoom Regional Map — Live FACEIT & Valve CS2 Relays
- **Smart Regional Auto-Zoom:** Automatically zooms the vector map into your continent (**Europe**, **North America**, or **Asia-Pacific**) with collision-free city & ping labels — plus a 1-click **`World` / `Region`** toggle.
- **22 Live-Verified FACEIT & Valve CS2 Servers:** Plots **your real geolocation** (pulsing green beacon) alongside **FACEIT servers** (orange `[F]` markers — Amsterdam, Rotterdam, Frankfurt, London, Helsinki, Virginia) and **Valve CS2 SDR relays** (cyan `[V]` markers — Amsterdam, Paris, Frankfurt, London, Helsinki, Vienna, Stockholm, Warsaw, Madrid, Virginia, Chicago, Los Angeles, Singapore, Tokyo) with **`All` / `FACEIT` / `Valve`** filter pills.
- Draws a **curved glowing route arc** with a **60Hz animated packet pulse**, real **Haversine distance (km)**, and **theoretical glass-fiber speed-of-light RTT floor**.

### 3. Native One-Way UDP/123 Engine (`↑` Upload vs `↓` Download) + 60 FPS Interpolated Waveform
- **True Separate One-Way UDP Jitter (`T2−T1` Upload / `T4−T3` Download):** Replaces combined ICMP RTT as the primary measurement engine with a compiled C# **RFC 5905 UDP/123** probe (`Cloudflare 162.159.200.1` + auto-failover `Google 216.239.35.12`, fixed CS2-range source port `27017`), separating **true one-way Upload (`↑`)** from **one-way Download (`↓`)** UDP jitter while subtracting server processing time (`T3−T2`) — matching CS2's own `↑ / ↓` telemetry.
- **Top Priority Layout:** **Live UDP Ping & One-Way Jitter (`↑ UL` / `↓ DL`)** (left) -> **Packet Loss & Status** (separates idle packet loss from 100%-saturation tail-drops) -> **Download Speed (Mbps + `↓` Jit)** -> **Upload Speed (Mbps + `↑` Jit)** (right).
- **60 FPS Visuals, 10Hz Pure UDP Probing:** **Live 60Hz Monitor** glides as a continuous **360-frame 60 FPS oscilloscope**, and **Start Full Test** renders smooth **60 FPS Catmull-Rom splines** — while running **10Hz pure UDP/123** (with automatic companion probing when inspecting any FACEIT/Valve relay, and graceful ICMP fallback if a corporate firewall blocks UDP/123).
- **Zero False-Positive Packet Loss (Valve Germany &amp; FACEIT Safe):** Measures real packet loss strictly over pure **One-Way `UDP/123`**, so ICMP CoPP rate-limiting on **Valve Frankfurt (`155.133.226.68`)** and **FACEIT** servers never causes fake `2–10%` loss warnings or `F` grades.
- **Minimalist Top-Menu UI (Zero Bottom Repetition):** All tabs, test controls, and 1-Click Optimize/Customize/Restore buttons live cleanly on top — no redundant bottom action bar.
- **Direct GPON/XGS-PON DBA Proof:** Instantly separates continuous optical download (`↓ ~0.02 ms`) from shared upstream TDMA/DBA polling (`↑ ~0.4–1.4 ms`) without guessing.
- **Network Quality Ratings + Bufferbloat Grade:** Live **`CS2 Gaming`**, **`Streaming`**, and **`Voice / RTC`** quality badges alongside your **`A+` to `F`** Bufferbloat Grade and **Min / Med / P95** whisker distribution bars.

### 4. Modular `1-Click Optimize (CS2 Optimal)` + `Customize (7/7)` + `Restore`
Before changing **anything**, WinJitterLab automatically scans and saves **every original network, NIC, DNS, TCP/UDP, binding, and network-registry value** of your machine into `%USERPROFILE%\WinJitterLab\original_machine_defaults.json` (never overwritten), so clicking **`Restore`** puts every single network setting right back without ever touching unrelated CPU/GPU/power-plan settings.

Auto-detects your active wired Ethernet adapter **regardless of adapter name or vendor** (**Realtek, Intel I219/I225/I226, Killer, Marvell/Aquantia, Broadcom**), then applies:
- **Universal Low-Jitter NIC Profile:** Sets **both `Transmit Buffers = 512` and `Receive Buffers = 512`** (auto-snapped to your driver's valid step), disables `Interrupt Moderation`, `Flow Control`, `EEE / Advanced EEE / Green Ethernet / Gigabit Lite / Power Saving`, `LSOv2 (IPv4/IPv6)`, `RSC (IPv4/IPv6)`, `ARP/NS Offload`, `Wake-on-LAN`, OS NIC Power Management, dynamic `PnPCapabilities = 24` / `PowerDownPll = 0`, enables hardware-safe NIC **PCI MSI Mode** (`MSISupported = 1` where supported) and sets NIC Interrupt Priority = **High** (`DevicePriority = 3`, keeping default MSI-X routing) while keeping Hardware Checksum Offloads (`Rx & Tx Enabled`).
- **Smart Auto ISP-BNG Bypass:** If your Full Test detects a multi-gig NIC (`2.5G+`) hitting an over-provisioned ~1 Gbps ISP BNG with heavy download bloat, `1-Click Optimize` automatically locks `1.0 Gbps Full Duplex` too (safely leaving 2+ Gbps plans untouched, and fully reversible with **`Restore`**).
- **Pure Network OS Stack (Zero Non-Network Bloat):** Disables unnecessary NDIS filters (`ms_pacer`, `ms_lldp`, `ms_lltdio`, `ms_rspndr`), optional **Cloudflare IPv4/IPv6 DNS (`1.1.1.1` / `1.0.0.1`)**, disables `UDP URO/USO`, `TCP RSC`, NetBIOS, legacy tunnels (`teredo`/`isatap`/`6to4`), Windows Update P2P (`DODownloadMode = 0`), and `NetworkThrottlingIndex = 0xFFFFFFFF` — plus optional low/PC-dependent network keys (`TcpAckFrequency`, `TCPNoDelay`, `AFD=1500`), all toggleable in **`Customize (7/7)`** and 100% reversible via **`Restore`**.
- **Safe Windows 11 BBRv2 + Kernel TCP Pacing (`pacingprofile=always`):** Disables IPv4 & IPv6 `loopbacklargemtu` **first** (prevents Win11 24H2/25H2 Steam `steamwebhelper` crashes), runs 6 live `127.0.0.1` + `::1` stress tests, and **auto-rolls back to CUBIC** if any test fails.
- **v4.7.0 Net Stability Upgrades:** Adds **Wi-Fi Low-Jitter Driver Tuning** (`Roaming Aggressiveness=Lowest`, `MIMO Power Save=No SMPS`, `U-APSD`/`Packet Coalescing=Off` while keeping `WlanSvc` intact), **Topology-Aware PCIe Ethernet RSS** (avoiding Core 0 on 8C/16T+ CPUs), subtle TCP control-plane hygiene (`timestamps=disabled`, `initialrto=2000`, `maxsynretransmissions=2`), and an opt-in Customize checkbox for **DSCP EF 46 QoS (CAKE/SQM Routers Only)** on `cs2.exe` &amp; `VALORANT-Win64-Shipping.exe` (all 100% backed up and reverted on **Restore All**).

---

## Technical Engineering Notes (BBRv2, Browser Tests & Fiber Limits)

- **Why Waveform / browser tests can look inconsistent with Windows 11 BBRv2:** Browser-based bufferbloat sites like Waveform run inside JavaScript / browser HTTP2 layers rather than direct native sockets — adding browser scheduling/GC jitter and occasionally triggering a Windows 11 `BBR2` browser-upload quirk (showing ~3–15 Mbps upload on Waveform even while native multi-stream tests and Speedtest.net run at full **800–900+ Mbps**). **WinJitterLab** bypasses browser overhead completely using a native compiled C# async `HttpClient` engine + QPC sub-microsecond **One-Way UDP/123 (`T2−T1` Upload / `T4−T3` Download)** probing, which is why **Safe BBRv2 + Kernel Pacing (`always`)** stays the default in `1-Click Optimize` for the lowest overall jitter. *(If you ever want to revert to stock Windows `CUBIC`, click **`Restore`** anytime.)*
- **Why CS2 can still show `↑1–2 ms` upload jitter on fiber (`↓0 ms` download):** Residential **GPON / XGS-PON** fiber uses shared TDMA upstream scheduling (DBA), which adds an unavoidable ~1–2 ms polling window between your fiber ONT and ISP Hop 2. WinJitterLab automatically detects and flags this PON DBA signature so you don't waste hours chasing ISP fiber physics in Windows.
- **When you still need an SQM router:** If multiple devices in your house saturate upload/download simultaneously while you play CS2, only a router running **OpenWrt CAKE / FQ-CoDel SQM** (e.g., GL.iNet Flint 2 or an x86 mini-PC) can enforce network-wide `+0 ms / +0 ms` Grade A+ isolation across all devices.

---

## Why 3 Repositories Exist (Ecosystem Overview)

| Tool | Role | What It Does |
| :--- | :--- | :--- |
| **[WindowsHero](https://winoptimusprime.github.io/WindowsHero/)** *(Flagship All-in-One)* | **Complete Windows 11 Gaming Suite** | Full Windows 11 optimizer for all competitive FPS titles, **built-in One-Way UDP Network &amp; Bufferbloat Lab**, BIOS/RAM Inspector, Penalty Software audit &amp; Native Multi-GPU Auto-OC. |
| **[WinJitterLab](https://winoptimusprime.github.io/WinJitterLab/)** *(this tool — Standalone)* | **Strictly Network-Only Tweaks &amp; One-Way UDP Lab** | Dedicated standalone **network-only** optimizer + 60Hz One-Way `UDP/123` Upload (`↑`) / Download (`↓`) telemetry with **zero** OS, CPU, GPU, or service changes. |
| **[WinCS2Lab](https://winoptimusprime.github.io/WinCS2Lab/)** *(CS2 Legacy — Maintained)* | **Counter-Strike 2 Specific Only** | Dedicated legacy CS2 &amp; FACEIT preset (`cs2_video.txt`, Reflex, Steam No-Core-0, CS2 DRS). Kept up to date alongside **WindowsHero**. |

**Recommended 3-Step Workflow:**
1. **Measure Baseline in WinJitterLab:** Run a 3-phase test to capture your initial unloaded ping/jitter, download/upload bloat, and closest FACEIT/Valve servers.
2. **Optimize:** Click **WinCS2Lab (PC &amp; FPS)** right from WinJitterLab's top header to optimize your full PC + network in one go — or use WinJitterLab's **1-Click Optimize** if you strictly want network changes only.
3. **Re-Test &amp; Verify in WinJitterLab:** Run the 3-phase test or Live 60Hz Monitor again to confirm lower jitter and bloat. *(Safe rollback guarantee: WinJitterLab's `Restore` only reverts network settings and never touches WinCS2Lab's Windows/CPU/GPU tweaks.)*

---

## Recommended Windows 11 Debloating Tool

Because WinJitterLab is strictly **network-only**, if you want full Windows 11 OS debloating, Copilot/AI removal, and UI cleanup alongside low-jitter networking, check out **[Raphire/Win11Debloat](https://github.com/Raphire/Win11Debloat)** (open-source PowerShell debloater) or our all-in-one suite **[WindowsHero](https://winoptimusprime.github.io/WindowsHero/)**.

---

## Safety & Transparency

- **Single auditable `.ps1` file** — inspect every line on GitHub before running.
- **Anti-Cheat Safe** — zero unsigned drivers, zero WinDivert/NDIS hooks, zero process injection.
- **Non-Destructive** — automatic pre-change snapshot (`original_machine_defaults.json`) + 1-click **`Restore`** (`.\WinJitterLab.ps1 -Revert`).

## License

[MIT](LICENSE)

---

<div align="center">
  <sub>MIT License &middot; Sister project: <a href="https://winoptimusprime.github.io/WinCS2Lab/">WinCS2Lab</a> (All-in-One Windows 11 CS2 FPS, Latency &amp; Smart NVIDIA Auto-OC Suite)</sub>
</div>
