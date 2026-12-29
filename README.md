# WinJitterLab — Fix CS2 Jitter, Packet Loss & Bufferbloat Without an SQM Router

**A free, open-source 60Hz live tactical telemetry dashboard, global route map, bufferbloat speedtest & 1-click Windows 10/11 network optimizer — built specifically to fix Counter-Strike 2 (CS2) jitter, packet loss, high ping spikes, and bufferbloat without buying an SQM router.**

Single-file, zero-install dark-mode desktop dashboard launched straight from PowerShell. Zero third-party binaries or kernel drivers — **100% safe with VAC, FACEIT AC, Vanguard, EAC, and BattlEye**, automatically scanning and saving your machine's original values before touching anything so you can roll back with one click of **Restore**.

---

## Quick Start (One-Liner)

Open **PowerShell as Administrator** (for **1-Click Optimize**; standard PowerShell works for all live 60Hz tests) and paste:

```powershell
irm https://raw.githubusercontent.com/WinOptimusPrime/WinJitterLab/main/WinJitterLab.ps1 | iex
```

---

## Real-World Results — KPN NL 1 Gbps Fiber Example (No SQM Router)

Measured on **Windows 11 + Realtek 2.5GbE + KPN Box 14 (stock ISP router, zero SQM)** before and after **WinJitterLab**:

```mermaid
xychart-beta
    title "KPN NL 1 Gbps Fiber — Latency & Jitter Reduction (Lower is Better, ms)"
    x-axis ["DL Bloat (1G Load)", "Unloaded Jitter", "UL Queue Med", "UL Max Spike"]
    y-axis "Latency / Jitter (ms)" 0 --> 90
    bar [30.0, 3.4, 32.9, 86.1]
    bar [0.3, 0.9, 8.8, 17.8]
```

*(First bar = Stock Windows Defaults · Second bar = After WinJitterLab)*

```text
KPN NL 1 Gbps Fiber — Before vs. After WinJitterLab
==============================================================================
Download Bloat (1 Gbps load)   Before  ██████████████████████████████  +30.0 ms
                               After   ▏                                +0.3 ms  (-99% / +0 ms Waveform!)

Unloaded Jitter (Waveform)     Before  █████████████████                3.40 ms  (8 ms ping)
                               After   ████                             0.90 ms  (5 ms ping, -73%)

Local LAN Jitter (200 pings)   Before  ██████                           ~1.2 ms  (coalesced/EEE)
                               After   ▉                                0.18 ms  (0.51 ms Med, 0% loss)

Upload Queue Bloat (4 streams) Before  ██████████████████████████████   32.9 ms  (86.1 ms max spike)
                               After   ████████                          8.8 ms  (17.8 ms max, -75%)

CS2 In-Game Telemetry (DM/EU)  After   ↓0 ms / ↑1 ms  |  0.0% Loss  |  0.0% Miss  |  5.3 ms AMS
==============================================================================
```

```mermaid
xychart-beta
    title "Realtek TX Ring Curve Benchmark (KPN NL Upload P95 Latency, ms)"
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

## Features Inside the 60Hz Tactical Dashboard (v3.2)

### 1. Auto-Zoom Regional Map — Live FACEIT & Valve CS2 Relays
- **Smart Regional Auto-Zoom:** Automatically zooms the vector map into your continent (**Europe**, **North America**, or **Asia-Pacific**) so nearby servers, city names, and live pings are clearly readable — with a 1-click **`World` / `Region`** toggle (and automatic World zoom-out if you click a cross-continent server).
- **22 Live-Verified FACEIT & Valve CS2 Servers:** Plots **your real geolocation** (pulsing green beacon) alongside **FACEIT servers** (orange `[F]` markers — Amsterdam, Rotterdam, Frankfurt, London, Helsinki, Virginia) and **Valve CS2 SDR relays** (cyan `[V]` markers — Amsterdam, Paris, Frankfurt, London, Helsinki, Vienna, Stockholm, Warsaw, Madrid, Virginia, Chicago, Los Angeles, Singapore, Tokyo) with instant **`All` / `FACEIT` / `Valve`** filter buttons.
- Draws a **curved glowing route arc** to any selected server with a **60Hz animated packet pulse**, real **Haversine distance (km)**, and **theoretical glass-fiber speed-of-light RTT floor**.

### 2. 60Hz Smooth UI + 5Hz Rate-Limit-Safe ICMP Probing, Percentile Whiskers & Quality Ratings
- **Top Priority Layout:** **Live Ping & Jitter** (left) -> **Packet Loss & Status** -> **Download Speed (Mbps)** -> **Upload Speed (Mbps)** (right).
- **60Hz Rendering, 5Hz Clean Probing:** UI charts, gauges, and route animations render at silky-smooth **60Hz**, while ICMP probes run at a rate-limit-proof **~5 pings/sec** (`185–200 ms`) so Google DNS, FACEIT, and Valve servers never trigger DDoS ICMP policer drops (eliminating false packet loss).
- **Network Quality Ratings + Bufferbloat Grade:** Live **`CS2 Gaming`**, **`Streaming`**, and **`Voice / RTC`** quality badges (`Great` / `Good` / `Average` / `Poor` / `Bad`) alongside your **`A+` to `F`** Bufferbloat Grade.
- **3-Phase Live Stepper + Smooth 60Hz Dual-Line Waveform:** Native C# async `SpeedEngine` runs **`1. Unloaded`** -> **`2. Download Load`** (6 async streams) -> **`3. Upload Load`** (4 async streams, 16 MB smooth chunks) with phase-colored background bands, smooth cyan Ping & orange Jitter lines, and glowing live tip dots.
- **Latency Spread Distribution Strip:** Interactive **Min / IQR (25th–75th) / Median / P95 whisker bars** comparing Unloaded, Download Active, and Upload Active spread side-by-side.
- **Continuous Testing:** Toggle **Continuous Loop** to keep cycling full Unloaded -> Download -> Upload runs, or launch **Live 60Hz Monitor** on a second monitor.

### 3. True `1-Click Optimize (CS2 Optimal)` + 1-Click `Restore`
Before changing **anything**, WinJitterLab automatically scans and saves **every single original Windows, NIC, DNS, registry, binding, and power value** of your machine into `%USERPROFILE%\WinJitterLab\original_machine_defaults.json` (never overwritten), so clicking **`Restore`** puts every single setting right back to your PC's exact original state.

Auto-detects your active wired Ethernet adapter **regardless of adapter name or vendor** (**Realtek, Intel I219/I225/I226, Killer, Marvell/Aquantia, Broadcom**), then applies:
- **Universal Low-Jitter NIC Profile:** Sets **both `Transmit Buffers = 512` and `Receive Buffers = 512`** (auto-snapped to your driver's valid step), disables `Interrupt Moderation`, `Flow Control`, `EEE / Advanced EEE / Green Ethernet / Gigabit Lite / Power Saving`, `LSOv2 (IPv4/IPv6)`, `RSC (IPv4/IPv6)`, `ARP/NS Offload`, `Wake-on-LAN`, OS NIC Power Management, dynamic `PnPCapabilities = 24` / `PowerDownPll = 0`, and sets NIC Interrupt Priority = **High** (`DevicePriority = 3`, keeping default MSI-X routing) while keeping Hardware Checksum Offloads (`Rx & Tx Enabled`).
- **Smart Auto ISP-BNG Bypass:** If your Full Test detects a multi-gig NIC (`2.5G+`) hitting an over-provisioned ~1 Gbps ISP BNG with heavy download bloat, `1-Click Optimize` automatically locks `1.0 Gbps Full Duplex` too (safely leaving 2+ Gbps plans untouched, and fully reversible with **`Restore`**).
- **Clean OS Gaming, NDIS & Power Stack:** Disables unnecessary NDIS filters (`ms_pacer`, `ms_lldp`, `ms_lltdio`, `ms_rspndr`), switches active NIC to fast **Cloudflare IPv4/IPv6 DNS (`1.1.1.1` / `1.0.0.1`)**, disables `UDP URO/USO`, `TCP RSC`, NetBIOS, and legacy tunnels (`teredo`/`isatap`/`6to4`), sets per-interface `TcpAckFrequency = 1` & `TCPNoDelay = 1`, `AFD` Fast I/O = `1500` MTU, `MMCSS NetworkThrottlingIndex = 0xFFFFFFFF` + High `Games` priority, disables Windows Update P2P (`DODownloadMode = 0`) & `PowerThrottling`, enables `GlobalTimerResolutionRequests = 1`, and disables AC `PCIe ASPM` & `USB Selective Suspend` (keeping your Balanced plan intact for X3D/CPPC).
- **Safe Windows 11 BBRv2 + Kernel TCP Pacing (`pacingprofile=always`):** Disables IPv4 & IPv6 `loopbacklargemtu` **first** (prevents Win11 24H2/25H2 Steam `steamwebhelper` crashes), runs 6 live `127.0.0.1` + `::1` stress tests, and **auto-rolls back to CUBIC** if any test fails.

---

## Honest Engineering Notes (BBRv2, Browser Tests & Fiber Limits)

- **Why Waveform / browser tests can look inconsistent with Windows 11 BBRv2:** Browser-based bufferbloat sites like Waveform run inside JavaScript / browser HTTP2 layers rather than direct native sockets — adding browser scheduling/GC jitter and occasionally triggering a Windows 11 `BBR2` browser-upload quirk (showing ~3–15 Mbps upload on Waveform even while native multi-stream tests and Speedtest.net run at full **800–900+ Mbps**). **WinJitterLab** bypasses browser overhead completely using a native compiled C# async `HttpClient` engine + QPC sub-millisecond ICMP probing against your actual closest gaming relays, which is why **Safe BBRv2 + Kernel Pacing (`always`)** stays the default in `1-Click Optimize` for the lowest overall jitter. *(If you ever want to revert to stock Windows `CUBIC`, click **`Restore`** anytime.)*
- **Why CS2 can still show `↑1–2 ms` upload jitter on fiber (`↓0 ms` download):** Residential **GPON / XGS-PON** fiber uses shared TDMA upstream scheduling (DBA), which adds an unavoidable ~1–2 ms polling window between your fiber ONT and ISP Hop 2. WinJitterLab automatically detects and flags this PON DBA signature so you don't waste hours chasing ISP fiber physics in Windows.
- **When you still need an SQM router:** If multiple devices in your house saturate upload/download simultaneously while you play CS2, only a router running **OpenWrt CAKE / FQ-CoDel SQM** (e.g., GL.iNet Flint 2 or an x86 mini-PC) can enforce network-wide `+0 ms / +0 ms` Grade A+ isolation across all devices.

---

## Safety & Transparency

- **Single auditable `.ps1` file** — inspect every line on GitHub before running.
- **Anti-Cheat Safe** — zero unsigned drivers, zero WinDivert/NDIS hooks, zero process injection.
- **Non-Destructive** — automatic pre-change snapshot (`original_machine_defaults.json`) + 1-click **`Restore`** (`.\WinJitterLab.ps1 -Revert`).

## License

[MIT](LICENSE)
