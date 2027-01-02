# Changelog

All notable changes to **WinJitterLab** are documented in this file.

## [v4.7.1] - 2027-01-02
### Fixed
- Never modifies or restarts phone-tethering (iPhone/Android USB tethering) or cellular network adapters; USB Ethernet dongles are still tuned. Adapter selection, NIC tuning, DNS changes, link-speed lock and adapter restarts skip them, and Restore / Factory Revert never touches them even if an older backup names one.

## [v4.7.0] - 2027-01-02
### Added
- **Wi-Fi Low-Jitter Driver Tuning:** Safely tunes Roaming Aggressiveness, MIMO Power Save, U-APSD, and Packet Coalescing on active physical Wi-Fi adapters (desktop-only Interrupt Moderation) while keeping WlanSvc untouched and 100% reversible.
- **Topology-Aware PCIe Ethernet RSS Tuning:** Configures ClosestStatic RSS queues avoiding Core 0 on 8C/16T+ / 8P+ CPUs for lower UDP jitter and cache bouncing.
- **Opt-In DSCP EF 46 QoS (CAKE/SQM Routers Only):** Optional Customize checkbox (OFF by default) keeping ms_pacer enabled, setting Tcpip\QoS Do not use NLA, and tagging cs2.exe & VALORANT-Win64-Shipping.exe UDP packets with DSCP 46.
- **Subtle TCP Control-Plane Hygiene & AFD Parity:** Snapshots and tunes timestamps=disabled, nonsackrttresiliency=disabled, initialrto=2000, maxsynretransmissions=2, plus AFD\Parameters fast-send/receive thresholds.
- **Repository Governance & CI:** Added GitHub Actions CI (windows-latest), Issue Forms, SECURITY.md, CONTRIBUTING.md, and Recommended Windows 11 Debloating Tool link ([Raphire/Win11Debloat](https://github.com/Raphire/Win11Debloat)).

### Fixed
- Anonymized fiber benchmark references in documentation and cleaned unused publishing scratch notes.

## [v4.6.0] - 2027-01-01
### Added
- **One-Way UDP/123 Engine** separating true Upload (↑) and Download (↓) UDP jitter with zero false ICMP packet loss.
- Automatic Dark Mode and **Apple Silver Light Mode** (-LightTheme / -DarkTheme).
- Unified Green/Orange audit pills, Get-AnyPhysicalEthernetAdapter, phone USB tethering exclusion, offline DNS registry fallback (9/9 PASS 100%), persistent optimized_state.json, and locked immutable original_machine_defaults.json.