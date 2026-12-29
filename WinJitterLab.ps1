<#
.SYNOPSIS
    WinJitterLab v1.1.0 - Visual Live Bufferbloat, Sub-ms Jitter, Packet Loss & Network Optimizer
    Run directly from PowerShell:
        irm https://raw.githubusercontent.com/WinOptimusPrime/WinJitterLab/main/WinJitterLab.ps1 | iex

.DESCRIPTION
    Single-file, zero-dependency, anti-cheat-safe Windows 10/11 network diagnostic & tuning suite.
    Launches a modern dark-mode visual live dashboard (WPF) by default, or use -CLI for terminal mode.

    Features:
      - Auto-detects Public IP, ISP/ASN, Nearest Cloudflare Edge, Local Router, and ISP Hop 2
      - Auto-discovers & ranks closest DNS + Gaming servers (EU / NA / Asia) by real-time ping
      - Live Speedtest & Bufferbloat Engine: Unloaded -> Full Download Load -> Full Upload Load
        with real-time Mbps, Ping, Avg/RFC3550 Jitter, Packet Loss %, Grade (A+ to F),
        and a live scrolling latency/jitter oscilloscope
      - Live Continuous Monitor mode (20 Hz real-time ping/jitter/loss tracker)
      - Hop-by-hop diagnosis (PC TX Queue vs ISP BNG vs GPON/XGS-PON optical DBA signature)
      - Safe Low-Jitter NIC + OS UDP/AFD profile, Safe Win11 BBRv2 + Loopback Stress-Test & Auto-Rollback,
        2.5GbE <-> 1.0 Gbps ISP-BNG bypass toggle, and 1-click JSON Factory Revert

.NOTES
    License: MIT
    Compatibility: Windows 10 / Windows 11 (PowerShell 5.1 & PowerShell 7+)
    Anti-Cheat Safe: Zero third-party drivers or binaries (native .NET / WPF / netsh / NetAdapter only).
#>

[CmdletBinding()]
param(
    [switch]$CLI,
    [switch]$DiagnosticOnly,
    [switch]$AuditOnly,
    [switch]$Revert,
    [switch]$TestGuiLoad
)

$ErrorActionPreference = 'Continue'
$script:Version    = '1.4.0'
$script:DataDir    = Join-Path $env:USERPROFILE 'WinJitterLab'
$script:BackupPath = Join-Path $script:DataDir 'baseline_backup.json'

if (-not (Test-Path $script:DataDir)) {
    New-Item -Path $script:DataDir -ItemType Directory -Force | Out-Null
}

#region --- Core Helpers & Auto-Detection ---

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-ActiveEthernetAdapter {
    $upNics = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' }
    if (-not $upNics) {
        $upNics = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' }
    }
    $wired = $upNics | Where-Object {
        $_.PhysicalMediaType -match '802\.3|Ethernet' -or
        ($_.InterfaceDescription -notmatch 'Wi-Fi|Wireless|Bluetooth|Virtual|TAP|TUN|WireGuard|ZeroTier')
    } | Select-Object -First 1
    if ($wired) { return $wired }
    return ($upNics | Select-Object -First 1)
}

function Get-NetworkTopology {
    $nic = Get-ActiveEthernetAdapter
    if (-not $nic) {
        return [PSCustomObject]@{ Nic = $null; Gateway = $null; IspHop = $null; IPv4 = $null }
    }
    $ipCfg = Get-NetIPConfiguration -InterfaceIndex $nic.ifIndex -ErrorAction SilentlyContinue
    $gw = $null
    if ($ipCfg -and $ipCfg.IPv4DefaultGateway) {
        $gw = ($ipCfg.IPv4DefaultGateway | Select-Object -First 1).NextHop
    }
    $ipv4 = if ($ipCfg -and $ipCfg.IPv4Address) { ($ipCfg.IPv4Address | Select-Object -First 1).IPAddress } else { $null }

    $ispHop = $null
    $traceLines = & tracert.exe -d -h 4 -w 350 1.1.1.1 2>$null
    foreach ($line in $traceLines) {
        if ($line -match '^\s*([2-4])\s+.*?(\d{1,3}(?:\.\d{1,3}){3})\s*$') {
            $ip = $Matches[2]
            if ($ip -ne $gw -and $ip -ne '1.1.1.1' -and $ip -notmatch '^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)') {
                $ispHop = $ip; break
            }
        }
    }
    if (-not $ispHop) {
        foreach ($line in $traceLines) {
            if ($line -match '^\s*2\s+.*?(\d{1,3}(?:\.\d{1,3}){3})\s*$') {
                $ip = $Matches[1]
                if ($ip -ne $gw) { $ispHop = $ip; break }
            }
        }
    }
    return [PSCustomObject]@{ Nic = $nic; Gateway = $gw; IspHop = $ispHop; IPv4 = $ipv4 }
}

function Get-Stats([double[]]$Samples) {
    if (-not $Samples -or $Samples.Count -lt 2) { return $null }
    $sorted = $Samples | Sort-Object
    $n      = $sorted.Count
    $min    = $sorted[0]
    $max    = $sorted[$n - 1]
    $med    = $sorted[[int]($n * 0.50)]
    $p95    = $sorted[[int]([Math]::Min($n - 1, $n * 0.95))]
    $avg    = ($Samples | Measure-Object -Average).Average
    $diffs  = for ($i = 1; $i -lt $Samples.Count; $i++) { [Math]::Abs($Samples[$i] - $Samples[$i - 1]) }
    $avgJit = ($diffs | Measure-Object -Average).Average
    $rfc    = 0.0
    foreach ($d in $diffs) { $rfc = $rfc + ($d - $rfc) / 16.0 }
    return [PSCustomObject]@{
        Count = $n; Min = $min; Med = $med; Avg = $avg; P95 = $p95; Max = $max
        AvgJit = $avgJit; RfcJit = $rfc; Spread95 = ($p95 - $min)
    }
}

function Get-BufferbloatGrade([double]$DlBloatMs, [double]$UlBloatMs, [double]$LossPct) {
    $worst = [Math]::Max($DlBloatMs, $UlBloatMs)
    if ($LossPct -ge 2.0) { return [PSCustomObject]@{ Grade = 'F';  Color = '#F43F5E' } }
    if ($worst -lt 5.0  -and $LossPct -eq 0) { return [PSCustomObject]@{ Grade = 'A+'; Color = '#10B981' } }
    if ($worst -lt 15.0) { return [PSCustomObject]@{ Grade = 'A';  Color = '#34D399' } }
    if ($worst -lt 30.0) { return [PSCustomObject]@{ Grade = 'B';  Color = '#22D3EE' } }
    if ($worst -lt 60.0) { return [PSCustomObject]@{ Grade = 'C';  Color = '#F59E0B' } }
    if ($worst -lt 120.0){ return [PSCustomObject]@{ Grade = 'D';  Color = '#FB923C' } }
    return [PSCustomObject]@{ Grade = 'F'; Color = '#F43F5E' }
}

function Wait-NicUp([string]$NicName, [int]$TimeoutSeconds = 15) {
    for ($i = 0; $i -lt ($TimeoutSeconds * 2); $i++) {
        Start-Sleep -Milliseconds 500
        $a = Get-NetAdapter -Name $NicName -ErrorAction SilentlyContinue
        if ($a -and $a.Status -eq 'Up') { return $true }
    }
    return $false
}

function Test-LoopbackTcp([System.Net.IPAddress]$Addr, [int]$SizeBytes) {
    $listener = $null; $client = $null; $server = $null
    try {
        $listener = [System.Net.Sockets.TcpListener]::new($Addr, 0)
        $listener.Start()
        $port = $listener.LocalEndpoint.Port
        $client = [System.Net.Sockets.TcpClient]::new($Addr.AddressFamily)
        $client.SendTimeout = 2000; $client.ReceiveTimeout = 2000; $client.NoDelay = $true
        if (-not $client.ConnectAsync($Addr, $port).Wait(2000)) { return $false }
        $server = $listener.AcceptTcpClient()
        $server.ReceiveTimeout = 2000; $server.SendTimeout = 2000
        $payload = New-Object byte[] $SizeBytes
        for ($i = 0; $i -lt $SizeBytes; $i++) { $payload[$i] = ($i % 251) }
        $cStream = $client.GetStream(); $sStream = $server.GetStream()
        $writeTask = $cStream.WriteAsync($payload, 0, $payload.Length)
        $buf = New-Object byte[] $SizeBytes; $read = 0
        while ($read -lt $SizeBytes) {
            $n = $sStream.Read($buf, $read, $SizeBytes - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        if (-not $writeTask.Wait(2000)) { return $false }
        return ($read -eq $SizeBytes)
    } catch { return $false }
    finally {
        if ($server)   { $server.Close() }
        if ($client)   { $client.Close() }
        if ($listener) { $listener.Stop() }
    }
}

#endregion

#region --- Baseline Backup, Tweaks & Factory Revert ---

function Get-NicClassRegPath([string]$InterfaceGuid) {
    if (-not $InterfaceGuid) { return $null }
    $base = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
    $match = Get-ChildItem -Path $base -ErrorAction SilentlyContinue | Where-Object {
        $_.PSChildName -match '^\d{4}$' -and
        ((Get-ItemProperty -Path $_.PSPath -Name 'NetCfgInstanceId' -ErrorAction SilentlyContinue).NetCfgInstanceId -eq $InterfaceGuid)
    } | Select-Object -First 1
    if ($match) { return $match.PSPath }
    return $null
}

function Get-PowerCfgAcIndex([string]$SubGroup, [string]$Setting) {
    $q = (& powercfg.exe /query SCHEME_CURRENT $SubGroup $Setting 2>$null) -join "`n"
    $m = [regex]::Match($q, 'Current AC Power Setting Index:\s*0x([0-9a-fA-F]+)')
    if ($m.Success) { return [Convert]::ToInt32($m.Groups[1].Value, 16) }
    return $null
}

function Save-BaselineOnce([string]$NicName) {
    if (Test-Path $script:BackupPath) { return "Baseline already preserved at $script:BackupPath" }
    $nic = Get-NetAdapter -Name $NicName -ErrorAction SilentlyContinue
    $guid = if ($nic) { [string]$nic.InterfaceGuid } else { $null }
    $pnpId = if ($nic) { [string]$nic.PnPDeviceID } else { $null }
    $nicRegPath = Get-NicClassRegPath -InterfaceGuid $guid
    $nicAffPath = if ($pnpId) { "HKLM:\SYSTEM\CurrentControlSet\Enum\$pnpId\Device Parameters\Interrupt Management\Affinity Policy" } else { $null }

    $advProps = @{}
    Get-NetAdapterAdvancedProperty -Name $NicName -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.RegistryKeyword) { $advProps[$_.RegistryKeyword] = ($_.RegistryValue -join ',') }
    }
    $bindings = @{}
    foreach ($cid in @('ms_pacer','ms_lldp','ms_lltdio','ms_rspndr')) {
        $b = Get-NetAdapterBinding -Name $NicName -ComponentID $cid -ErrorAction SilentlyContinue
        if ($b) { $bindings[$cid] = [bool]$b.Enabled }
    }
    $inet  = Get-NetTCPSetting -SettingName 'Internet' -ErrorAction SilentlyContinue
    $inetC = Get-NetTCPSetting -SettingName 'InternetCustom' -ErrorAction SilentlyContinue
    $tcpGl = (netsh int tcp show global) -join "`n"
    $udpGl = (netsh int udp show global) -join "`n"
    $pacingMatch = [regex]::Match($tcpGl, 'Pacing Profile\s*:\s*(\S+)')
    $rssMatch    = [regex]::Match($tcpGl, 'Receive-Side Scaling State\s*:\s*(\S+)')
    $rscMatch    = [regex]::Match($tcpGl, 'Receive Segment Coalescing State\s*:\s*(\S+)')
    $uroMatch    = [regex]::Match($udpGl, 'Receive Offload State\s*:\s*(\S+)')
    $usoMatch    = [regex]::Match($udpGl, 'Send Offload State\s*:\s*(\S+)')

    $nicClassProps = if ($nicRegPath -and (Test-Path $nicRegPath)) { Get-ItemProperty $nicRegPath -ErrorAction SilentlyContinue } else { $null }
    $nicAffProps   = if ($nicAffPath -and (Test-Path $nicAffPath)) { Get-ItemProperty $nicAffPath -ErrorAction SilentlyContinue } else { $null }
    $tcpIfPath     = if ($guid) { "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid" } else { $null }
    $tcpIfProps    = if ($tcpIfPath -and (Test-Path $tcpIfPath)) { Get-ItemProperty $tcpIfPath -ErrorAction SilentlyContinue } else { $null }
    $tcp6IfPath    = if ($guid) { "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$guid" } else { $null }
    $tcp6IfProps   = if ($tcp6IfPath -and (Test-Path $tcp6IfPath)) { Get-ItemProperty $tcp6IfPath -ErrorAction SilentlyContinue } else { $null }
    $netbtIfPath   = if ($guid) { "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces\Tcpip_$guid" } else { $null }
    $netbtIfProps  = if ($netbtIfPath -and (Test-Path $netbtIfPath)) { Get-ItemProperty $netbtIfPath -ErrorAction SilentlyContinue } else { $null }

    $afdPath     = 'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters'
    $afdProps    = if (Test-Path $afdPath) { Get-ItemProperty $afdPath -ErrorAction SilentlyContinue } else { $null }
    $mmcssPath   = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    $mmcssProps  = if (Test-Path $mmcssPath) { Get-ItemProperty $mmcssPath -ErrorAction SilentlyContinue } else { $null }
    $gamesPath   = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games'
    $gamesProps  = if (Test-Path $gamesPath) { Get-ItemProperty $gamesPath -ErrorAction SilentlyContinue } else { $null }
    $doPath      = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
    $doProps     = if (Test-Path $doPath) { Get-ItemProperty $doPath -ErrorAction SilentlyContinue } else { $null }
    $ptPath      = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'
    $ptProps     = if (Test-Path $ptPath) { Get-ItemProperty $ptPath -ErrorAction SilentlyContinue } else { $null }
    $kernPath    = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel'
    $kernProps   = if (Test-Path $kernPath) { Get-ItemProperty $kernPath -ErrorAction SilentlyContinue } else { $null }

    $dnsStaticV4 = if ($tcpIfProps  -and $tcpIfProps.NameServer)  { ($tcpIfProps.NameServer  -split '[,\s]+' | Where-Object { $_ }) } else { @() }
    $dnsStaticV6 = if ($tcp6IfProps -and $tcp6IfProps.NameServer) { ($tcp6IfProps.NameServer -split '[,\s]+' | Where-Object { $_ }) } else { @() }

    $backup = [ordered]@{
        SavedAt                  = (Get-Date).ToString('o')
        NicName                  = $NicName
        InterfaceGuid            = $guid
        PnPDeviceID              = $pnpId
        AdvancedProperties       = $advProps
        Bindings                 = $bindings
        MsPacerEnabled           = if ($bindings.ContainsKey('ms_pacer')) { $bindings['ms_pacer'] } else { $true }
        PnPCapabilities          = if ($nicClassProps -and $null -ne $nicClassProps.PnPCapabilities) { $nicClassProps.PnPCapabilities } else { $null }
        PowerDownPll             = if ($nicClassProps -and $null -ne $nicClassProps.PowerDownPll)    { [string]$nicClassProps.PowerDownPll } else { $null }
        NicDevicePriority        = if ($nicAffProps   -and $null -ne $nicAffProps.DevicePriority)    { $nicAffProps.DevicePriority } else { $null }
        TcpAckFrequency          = if ($tcpIfProps    -and $null -ne $tcpIfProps.TcpAckFrequency)    { $tcpIfProps.TcpAckFrequency } else { $null }
        TCPNoDelay               = if ($tcpIfProps    -and $null -ne $tcpIfProps.TCPNoDelay)         { $tcpIfProps.TCPNoDelay } else { $null }
        NetbiosOptions           = if ($netbtIfProps  -and $null -ne $netbtIfProps.NetbiosOptions)   { $netbtIfProps.NetbiosOptions } else { $null }
        DnsStaticV4              = @($dnsStaticV4)
        DnsStaticV6              = @($dnsStaticV6)
        InternetCongestion       = if ($inet)  { [string]$inet.CongestionProvider } else { 'CUBIC' }
        InternetCustomCongestion = if ($inetC) { [string]$inetC.CongestionProvider } else { 'CUBIC' }
        AutoTuningLevel          = if ($inet)  { [string]$inet.AutoTuningLevelLocal } else { 'Normal' }
        EcnCapability            = if ($inet)  { [string]$inet.EcnCapability } else { 'Disabled' }
        PacingProfile            = if ($pacingMatch.Success) { $pacingMatch.Groups[1].Value } else { 'off' }
        TcpRss                   = if ($rssMatch.Success)    { $rssMatch.Groups[1].Value } else { 'enabled' }
        TcpRsc                   = if ($rscMatch.Success)    { $rscMatch.Groups[1].Value } else { 'enabled' }
        UdpUro                   = if ($uroMatch.Success)    { $uroMatch.Groups[1].Value } else { 'enabled' }
        UdpUso                   = if ($usoMatch.Success)    { $usoMatch.Groups[1].Value } else { 'enabled' }
        AfdFastSend              = if ($afdProps   -and $null -ne $afdProps.FastSendDatagramThreshold) { $afdProps.FastSendDatagramThreshold } else { $null }
        AfdFastCopy              = if ($afdProps   -and $null -ne $afdProps.FastCopyReceiveThreshold)  { $afdProps.FastCopyReceiveThreshold } else { $null }
        MmcssNetThrottle         = if ($mmcssProps -and $null -ne $mmcssProps.NetworkThrottlingIndex)  { $mmcssProps.NetworkThrottlingIndex } else { $null }
        MmcssSysResp             = if ($mmcssProps -and $null -ne $mmcssProps.SystemResponsiveness)    { $mmcssProps.SystemResponsiveness } else { $null }
        GamesGpuPri              = if ($gamesProps -and $null -ne $gamesProps.'GPU Priority')          { $gamesProps.'GPU Priority' } else { $null }
        GamesPri                 = if ($gamesProps -and $null -ne $gamesProps.Priority)                { $gamesProps.Priority } else { $null }
        GamesSchedCat            = if ($gamesProps -and $null -ne $gamesProps.'Scheduling Category')   { $gamesProps.'Scheduling Category' } else { $null }
        GamesSfioPri             = if ($gamesProps -and $null -ne $gamesProps.'SFIO Priority')         { $gamesProps.'SFIO Priority' } else { $null }
        DoDownloadMode           = if ($doProps    -and $null -ne $doProps.DODownloadMode)             { $doProps.DODownloadMode } else { $null }
        PowerThrottlingOff       = if ($ptProps    -and $null -ne $ptProps.PowerThrottlingOff)         { $ptProps.PowerThrottlingOff } else { $null }
        GlobalTimerRes           = if ($kernProps  -and $null -ne $kernProps.GlobalTimerResolutionRequests) { $kernProps.GlobalTimerResolutionRequests } else { $null }
        PcieAspmAc               = Get-PowerCfgAcIndex -SubGroup 'SUB_PCIEXPRESS' -Setting 'ASPM'
        UsbSuspendAc             = Get-PowerCfgAcIndex -SubGroup '2a737441-1930-4402-8d77-b2bebba308a3' -Setting '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
    }
    $backup | ConvertTo-Json -Depth 5 | Set-Content -Path $script:BackupPath -Encoding UTF8
    return "Saved original baseline to $script:BackupPath"
}

function Resolve-NicEnumValue($Prop, [string]$DisplayPattern, [string]$FallbackRegVal = $null) {
    if ($Prop.ValidDisplayValues -and $Prop.ValidRegistryValues) {
        for ($i = 0; $i -lt $Prop.ValidDisplayValues.Count; $i++) {
            if ($Prop.ValidDisplayValues[$i] -match $DisplayPattern) {
                return [string]$Prop.ValidRegistryValues[$i]
            }
        }
    }
    return $FallbackRegVal
}

function Invoke-LowJitterNicProfileAction {
    if (-not (Test-IsAdmin)) { return "[ADMIN REQUIRED] Reopen PowerShell as Administrator to apply NIC settings." }
    $nic = Get-ActiveEthernetAdapter
    if (-not $nic) { return "[ERROR] No active Ethernet adapter detected." }
    $null = Save-BaselineOnce -NicName $nic.Name

    # Vendor-agnostic universal NIC property matcher (works across Realtek, Intel I219/I225/I226, Killer, Marvell, Broadcom)
    $disableKeywords = @(
        '*InterruptModeration','ITR','*FlowControl','*EEE','EEELinkAdvertisement','AdvancedEEE',
        'EnableGreenEthernet','GreenEthernet','GigaLite','PowerSavingMode','UltraLowPowerMode','ULPMode',
        'ReduceSpeedOnPowerDown','PowerDownPll','*LsoV2IPv4','*LsoV2IPv6','*RscIPv4','*RscIPv6',
        '*PMARPOffload','*PMNSOffload','*WakeOnMagicPacket','WakeOnMagicPacket','*WakeOnPattern','WakeOnPattern',
        'S5WakeOnLan','EnablePME','WakeOnLink'
    )
    $disableNameRegex = 'Interrupt Moderation|Flow Control|Energy.?Efficient|Advanced EEE|Green Ethernet|Gigabit Lite|Power Saving|Ultra Low Power|Reduce Speed On Power|Large Send Offload|Segment Coalescing|ARP Offload|NS Offload|Wake on Magic|Wake on Pattern|Shutdown Wake|Wake on Link'
    $checksumKeywords = @('*IPChecksumOffloadIPv4','*TCPChecksumOffloadIPv4','*TCPChecksumOffloadIPv6','*UDPChecksumOffloadIPv4','*UDPChecksumOffloadIPv6')

    $existing = Get-NetAdapterAdvancedProperty -Name $nic.Name -ErrorAction SilentlyContinue
    $changedCount = 0

    # Check if user has a non-zero VLAN ID before touching Priority & VLAN
    $vlanProp = $existing | Where-Object { $_.RegistryKeyword -eq 'VlanID' -or $_.DisplayName -match '^VLAN ID$' } | Select-Object -First 1
    $hasVlan  = ($vlanProp -and ($vlanProp.DisplayValue -match '^[1-9]\d*$'))

    foreach ($prop in $existing) {
        $kw = [string]$prop.RegistryKeyword
        $dn = [string]$prop.DisplayName
        $curReg = ($prop.RegistryValue -join ',')

        # 1. Optimal TX & RX Buffers -> 512 (clamped & snapped cleanly to any NIC's valid min/max/step)
        if ($kw -in '*TransmitBuffers','*ReceiveBuffers','TransmitBuffers','ReceiveBuffers' -or $dn -match '^(Transmit|Receive)\s+Buffers$') {
            if ($null -ne $prop.NumericParameterMinValue -and $null -ne $prop.NumericParameterMaxValue) {
                $minV  = [int]$prop.NumericParameterMinValue
                $maxV  = [int]$prop.NumericParameterMaxValue
                $stepV = if ($prop.NumericParameterStepValue -and [int]$prop.NumericParameterStepValue -gt 0) { [int]$prop.NumericParameterStepValue } else { 1 }
                $clamped = [Math]::Max($minV, [Math]::Min($maxV, 512))
                $snapped = $minV + ([int][Math]::Round(($clamped - $minV) / $stepV) * $stepV)
                $snapped = [Math]::Max($minV, [Math]::Min($maxV, $snapped))
                if ($curReg -ne [string]$snapped) {
                    Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $snapped -NoRestart -ErrorAction SilentlyContinue
                    $changedCount++
                }
            }
            continue
        }

        # 2. Keep Hardware Checksum Offloads = Rx & Tx Enabled
        if ($kw -in $checksumKeywords -or $dn -match '(IPv4|TCP|UDP)\s+Checksum\s+Offload') {
            $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern 'Rx\s*&\s*Tx\s*Enabled' -FallbackRegVal '3'
            if ($want -and $curReg -ne $want) {
                Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue
                $changedCount++
            }
            continue
        }

        # 3. WOL & Shutdown Link Speed -> Not Speed Down (if supported)
        if ($kw -eq 'WolShutdownLinkSpeed' -or $dn -match 'WOL\s*&\s*Shutdown\s*Link\s*Speed') {
            $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern 'Not\s*Speed\s*Down'
            if ($want -and $curReg -ne $want) {
                Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue
                $changedCount++
            }
            continue
        }

        # 4. Priority & VLAN -> Disabled ONLY when VLAN ID is 0/unset
        if (-not $hasVlan -and ($kw -eq '*PriorityVLANTag' -or $dn -match 'Priority\s*&\s*VLAN')) {
            $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern 'Disabled' -FallbackRegVal '0'
            if ($want -and $curReg -ne $want) {
                Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue
                $changedCount++
            }
            continue
        }

        # 5. Disable all jitter-inducing power saving, coalescing, LSO/RSC & wake offloads
        if ($kw -in $disableKeywords -or $dn -match $disableNameRegex) {
            $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern '^(Disabled|Off)$' -FallbackRegVal '0'
            if ($want -and $curReg -ne $want) {
                Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue
                $changedCount++
            }
        }
    }

    # Disable OS NIC sleep / power management & registry PnPCapabilities/PowerDownPll dynamically
    Disable-NetAdapterPowerManagement -Name $nic.Name -NoRestart -ErrorAction SilentlyContinue
    $guid = [string]$nic.InterfaceGuid
    $nicRegPath = Get-NicClassRegPath -InterfaceGuid $guid
    if ($nicRegPath -and (Test-Path $nicRegPath)) {
        Set-ItemProperty -Path $nicRegPath -Name 'PnPCapabilities' -Value 24 -Type DWord -ErrorAction SilentlyContinue
        $curPll = Get-ItemProperty -Path $nicRegPath -Name 'PowerDownPll' -ErrorAction SilentlyContinue
        if ($curPll) { Set-ItemProperty -Path $nicRegPath -Name 'PowerDownPll' -Value '0' -ErrorAction SilentlyContinue }
    }
    # Set active NIC Interrupt Priority = High (DevicePriority=3) with Default MSI-X routing
    if ($nic.PnPDeviceID) {
        $nicAffPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($nic.PnPDeviceID)\Device Parameters\Interrupt Management\Affinity Policy"
        if (-not (Test-Path $nicAffPath)) { New-Item -Path $nicAffPath -Force -ErrorAction SilentlyContinue | Out-Null }
        Set-ItemProperty -Path $nicAffPath -Name 'DevicePriority' -Value 3 -Type DWord -ErrorAction SilentlyContinue
    }

    # Disable unnecessary NDIS filter drivers on active NIC (removes ms_pacer FIFO & discovery overhead)
    foreach ($cid in @('ms_pacer','ms_lldp','ms_lltdio','ms_rspndr')) {
        $b = Get-NetAdapterBinding -Name $nic.Name -ComponentID $cid -ErrorAction SilentlyContinue
        if ($b -and $b.Enabled) {
            Disable-NetAdapterBinding -Name $nic.Name -ComponentID $cid -ErrorAction SilentlyContinue | Out-Null
            $changedCount++
        }
    }

    # Remove any leftover QoS upload throttle policies
    Get-NetQosPolicy -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'Upload-Bufferbloat-Cap' } | ForEach-Object {
        Remove-NetQosPolicy -Name $_.Name -Confirm:$false -ErrorAction SilentlyContinue
    }

    # OS TCP/UDP/Legacy Tunnels/Per-Interface TCP & NetBIOS/AFD/MMCSS/DO/Timer/Power low-jitter stack
    netsh int tcp set global rss=enabled | Out-Null
    netsh int tcp set global rsc=disabled | Out-Null
    netsh int udp set global uro=disabled | Out-Null
    netsh int udp set global uso=disabled | Out-Null
    netsh int teredo set state disabled | Out-Null
    netsh int isatap set state disabled | Out-Null
    netsh int 6to4 set state disabled | Out-Null

    if ($guid) {
        $tcpIfPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
        if (Test-Path $tcpIfPath) {
            Set-ItemProperty -Path $tcpIfPath -Name 'TcpAckFrequency' -Value 1 -Type DWord -ErrorAction SilentlyContinue
            Set-ItemProperty -Path $tcpIfPath -Name 'TCPNoDelay'      -Value 1 -Type DWord -ErrorAction SilentlyContinue
        }
        $netbtIfPath = "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces\Tcpip_$guid"
        if (Test-Path $netbtIfPath) {
            Set-ItemProperty -Path $netbtIfPath -Name 'NetbiosOptions' -Value 2 -Type DWord -ErrorAction SilentlyContinue
        }
    }

    # Set fast Cloudflare IPv4 + IPv6 DNS on active NIC (exact prior DHCP/static DNS saved in baseline_backup.json)
    Set-DnsClientServerAddress -InterfaceAlias $nic.Name -ServerAddresses ('1.1.1.1','1.0.0.1','2606:4700:4700::1111','2606:4700:4700::1001') -ErrorAction SilentlyContinue

    $afdPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters'
    if (-not (Test-Path $afdPath)) { New-Item -Path $afdPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $afdPath -Name 'FastSendDatagramThreshold' -Value 1500 -Type DWord -ErrorAction SilentlyContinue
    Set-ItemProperty -Path $afdPath -Name 'FastCopyReceiveThreshold'  -Value 1500 -Type DWord -ErrorAction SilentlyContinue

    $mmcssPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    if (Test-Path $mmcssPath) {
        Set-ItemProperty -Path $mmcssPath -Name 'NetworkThrottlingIndex' -Value ([uint32]0xFFFFFFFF) -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $mmcssPath -Name 'SystemResponsiveness'   -Value 10 -Type DWord -ErrorAction SilentlyContinue
    }
    $gamesPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games'
    if (Test-Path $gamesPath) {
        Set-ItemProperty -Path $gamesPath -Name 'GPU Priority'        -Value 8      -Type DWord  -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $gamesPath -Name 'Priority'            -Value 6      -Type DWord  -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $gamesPath -Name 'Scheduling Category' -Value 'High' -Type String -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $gamesPath -Name 'SFIO Priority'       -Value 'High' -Type String -ErrorAction SilentlyContinue
    }

    # Disable Windows Update P2P uploads, Power Throttling & enable Global Timer Resolution Requests
    $doPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
    if (-not (Test-Path $doPath)) { New-Item -Path $doPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $doPath -Name 'DODownloadMode' -Value 0 -Type DWord -ErrorAction SilentlyContinue

    $ptPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'
    if (-not (Test-Path $ptPath)) { New-Item -Path $ptPath -Force -ErrorAction SilentlyContinue | Out-Null }
    Set-ItemProperty -Path $ptPath -Name 'PowerThrottlingOff' -Value 1 -Type DWord -ErrorAction SilentlyContinue

    $kernPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel'
    if (Test-Path $kernPath) {
        Set-ItemProperty -Path $kernPath -Name 'GlobalTimerResolutionRequests' -Value 1 -Type DWord -ErrorAction SilentlyContinue
    }

    # Disable PCIe ASPM & USB Selective Suspend on AC power (keeps Balanced plan intact for CPPC/X3D)
    & powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM 0 2>$null
    & powercfg.exe /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 2>$null
    & powercfg.exe /setactive SCHEME_CURRENT 2>$null

    if ($changedCount -gt 0) {
        Restart-NetAdapter -Name $nic.Name -ErrorAction SilentlyContinue
        $null = Wait-NicUp -NicName $nic.Name
    }
    return "[OK] Applied complete vendor-agnostic CS2 stack (NIC TX/RX=512, offloads/EEE/WoL off, DNS, AFD, MMCSS, Timer, ASPM/USB, BBRv2+Pacing) on '$($nic.Name)'."
}

function Invoke-SafeBbr2Action {
    if (-not (Test-IsAdmin)) { return "[ADMIN REQUIRED] Reopen PowerShell as Administrator to enable Safe BBRv2." }
    $nic = Get-ActiveEthernetAdapter
    if ($nic) { $null = Save-BaselineOnce -NicName $nic.Name }

    netsh int ipv4 set global loopbacklargemtu=disable | Out-Null
    netsh int ipv6 set global loopbacklargemtu=disable | Out-Null
    netsh int tcp set global autotuninglevel=normal | Out-Null
    netsh int tcp set global ecncapability=disabled | Out-Null
    netsh int tcp set global pacingprofile=always | Out-Null
    netsh int tcp set supplemental Template=Internet CongestionProvider=bbr2 | Out-Null
    netsh int tcp set supplemental Template=InternetCustom CongestionProvider=bbr2 | Out-Null

    $allPass = $true
    foreach ($addr in @([System.Net.IPAddress]::Loopback, [System.Net.IPAddress]::IPv6Loopback)) {
        foreach ($sz in @(4096, 65536, 262144)) {
            if (-not (Test-LoopbackTcp -Addr $addr -SizeBytes $sz)) { $allPass = $false }
        }
    }
    if (-not $allPass) {
        netsh int tcp set supplemental Template=Internet CongestionProvider=cubic | Out-Null
        netsh int tcp set supplemental Template=InternetCustom CongestionProvider=cubic | Out-Null
        netsh int ipv4 set global loopbacklargemtu=enable | Out-Null
        netsh int ipv6 set global loopbacklargemtu=enable | Out-Null
        return "[ROLLBACK] Loopback stress test failed - automatically reverted to CUBIC to protect Steam/localhost apps."
    }
    return "[OK] Safe BBRv2 + Kernel Pacing=always active! All 6 IPv4/IPv6 loopback stress tests PASSED (zero disconnect)."
}

function Invoke-OneClickOptimizeAction {
    if (-not (Test-IsAdmin)) { return "[ADMIN REQUIRED] Reopen PowerShell as Administrator to run 1-Click Optimize." }
    $nic = Get-ActiveEthernetAdapter
    if (-not $nic) { return "[ERROR] No active Ethernet adapter detected." }
    $null = Save-BaselineOnce -NicName $nic.Name

    # 1. Complete Low-Jitter NIC (TX/RX=512, offloads/EEE/WoL off) + MMCSS + OS UDP/AFD + ms_pacer off (single reconnect)
    $nicRes = Invoke-LowJitterNicProfileAction

    # 2. Safe BBRv2 + Kernel Pacing=always + Loopback Protection & Stress Test (zero disconnect)
    $bbrRes = Invoke-SafeBbr2Action

    $extra = if ($nic.LinkSpeed -match '2\.5 Gbps|5 Gbps|10 Gbps') {
        " Tip: If on a ~1 Gbps fiber plan with download bloat, click '1G / 2.5G Toggle' too."
    } else { "" }

    if ($bbrRes -match 'ROLLBACK') {
        return "[PARTIAL OK] Low-Jitter CS2 NIC + MMCSS applied; BBRv2 rolled back to CUBIC (loopback safety).$extra"
    }
    return "[1-CLICK OPTIMIZED] Exact optimal CS2 config active: Low-Jitter NIC + TX/RX=512 + MMCSS + ms_pacer Off + Safe BBRv2 + Pacing=always (all loopback tests PASS; backup saved).$extra"
}

function Invoke-ToggleLinkSpeedAction {
    if (-not (Test-IsAdmin)) { return "[ADMIN REQUIRED] Reopen PowerShell as Administrator to toggle link speed." }
    $nic = Get-ActiveEthernetAdapter
    if (-not $nic) { return "[ERROR] No active Ethernet adapter found." }
    $sdProp = Get-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword '*SpeedDuplex' -ErrorAction SilentlyContinue
    if (-not $sdProp) { return "[ERROR] Adapter does not expose *SpeedDuplex." }
    $null = Save-BaselineOnce -NicName $nic.Name

    $isCurrently1G = ($sdProp.DisplayValue -match '1\.0\s*Gbps|1000\s*Mbps')
    $targetPattern = if ($isCurrently1G) { 'Auto' } else { '1\.0\s*Gbps\s*Full|1000\s*Mbps\s*Full' }
    $targetVal = $null
    for ($i = 0; $i -lt $sdProp.ValidDisplayValues.Count; $i++) {
        if ($sdProp.ValidDisplayValues[$i] -match $targetPattern) { $targetVal = $sdProp.ValidRegistryValues[$i]; break }
    }
    if ($null -eq $targetVal) { return "[ERROR] Matching Speed & Duplex option not supported by driver." }

    Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword '*SpeedDuplex' -RegistryValue $targetVal
    $null = Wait-NicUp -NicName $nic.Name
    $after = Get-NetAdapter -Name $nic.Name
    return "[OK] Link Speed switched -> $($after.LinkSpeed)."
}

function Invoke-FactoryRevertAction {
    if (-not (Test-IsAdmin)) { return "[ADMIN REQUIRED] Reopen PowerShell as Administrator to revert settings." }
    if (-not (Test-Path $script:BackupPath)) {
        netsh int tcp set supplemental Template=Internet CongestionProvider=cubic | Out-Null
        netsh int tcp set supplemental Template=InternetCustom CongestionProvider=cubic | Out-Null
        netsh int tcp set global autotuninglevel=normal | Out-Null
        netsh int tcp set global ecncapability=disabled | Out-Null
        netsh int tcp set global pacingprofile=off | Out-Null
        netsh int ipv4 set global loopbacklargemtu=enable | Out-Null
        netsh int ipv6 set global loopbacklargemtu=enable | Out-Null
        netsh int udp set global uro=enabled | Out-Null
        netsh int udp set global uso=enabled | Out-Null
        return "[OK] No backup file found - reset Windows TCP/UDP stack to factory defaults."
    }
    $bak = Get-Content -Path $script:BackupPath -Raw | ConvertFrom-Json
    $nicName = $bak.NicName
    $c1  = if ($bak.InternetCongestion)       { $bak.InternetCongestion.ToLower() }       else { 'cubic' }
    $c2  = if ($bak.InternetCustomCongestion) { $bak.InternetCustomCongestion.ToLower() } else { 'cubic' }
    $at  = if ($bak.AutoTuningLevel)          { $bak.AutoTuningLevel.ToLower() }          else { 'normal' }
    $ec  = if ($bak.EcnCapability)            { $bak.EcnCapability.ToLower() }            else { 'disabled' }
    $pp  = if ($bak.PacingProfile)            { $bak.PacingProfile.ToLower() }            else { 'off' }
    $uro = if ($bak.UdpUro)                   { $bak.UdpUro.ToLower() }                   else { 'enabled' }
    $uso = if ($bak.UdpUso)                   { $bak.UdpUso.ToLower() }                   else { 'enabled' }

    $rss = if ($bak.TcpRss) { $bak.TcpRss.ToLower() } else { 'enabled' }
    $rsc = if ($bak.TcpRsc) { $bak.TcpRsc.ToLower() } else { 'enabled' }
    netsh int tcp set supplemental Template=Internet CongestionProvider=$c1 | Out-Null
    netsh int tcp set supplemental Template=InternetCustom CongestionProvider=$c2 | Out-Null
    netsh int tcp set global autotuninglevel=$at | Out-Null
    netsh int tcp set global ecncapability=$ec | Out-Null
    netsh int tcp set global pacingprofile=$pp | Out-Null
    netsh int tcp set global rss=$rss | Out-Null
    netsh int tcp set global rsc=$rsc | Out-Null
    netsh int ipv4 set global loopbacklargemtu=enable | Out-Null
    netsh int ipv6 set global loopbacklargemtu=enable | Out-Null
    netsh int udp set global uro=$uro | Out-Null
    netsh int udp set global uso=$uso | Out-Null
    netsh int teredo set state default | Out-Null
    netsh int isatap set state default | Out-Null
    netsh int 6to4 set state default | Out-Null

    # Restore exact prior NIC class power keys, Interrupt Priority, Per-Interface TCP/NetBIOS & DNS
    $guid = if ($bak.InterfaceGuid) { [string]$bak.InterfaceGuid } else { $null }
    $nicRegPath = Get-NicClassRegPath -InterfaceGuid $guid
    if ($nicRegPath -and (Test-Path $nicRegPath)) {
        if ($null -eq $bak.PnPCapabilities) { Remove-ItemProperty -Path $nicRegPath -Name 'PnPCapabilities' -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -Path $nicRegPath -Name 'PnPCapabilities' -Value ([int]$bak.PnPCapabilities) -Type DWord -ErrorAction SilentlyContinue }
        if ($null -ne $bak.PowerDownPll) { Set-ItemProperty -Path $nicRegPath -Name 'PowerDownPll' -Value ([string]$bak.PowerDownPll) -ErrorAction SilentlyContinue }
    }
    if ($bak.PnPDeviceID) {
        $nicAffPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($bak.PnPDeviceID)\Device Parameters\Interrupt Management\Affinity Policy"
        if (Test-Path $nicAffPath) {
            if ($null -eq $bak.NicDevicePriority) { Remove-ItemProperty -Path $nicAffPath -Name 'DevicePriority' -ErrorAction SilentlyContinue }
            else { Set-ItemProperty -Path $nicAffPath -Name 'DevicePriority' -Value ([int]$bak.NicDevicePriority) -Type DWord -ErrorAction SilentlyContinue }
        }
    }
    if ($guid) {
        $tcpIfPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
        if (Test-Path $tcpIfPath) {
            if ($null -eq $bak.TcpAckFrequency) { Remove-ItemProperty -Path $tcpIfPath -Name 'TcpAckFrequency' -ErrorAction SilentlyContinue }
            else { Set-ItemProperty -Path $tcpIfPath -Name 'TcpAckFrequency' -Value ([int]$bak.TcpAckFrequency) -Type DWord -ErrorAction SilentlyContinue }
            if ($null -eq $bak.TCPNoDelay) { Remove-ItemProperty -Path $tcpIfPath -Name 'TCPNoDelay' -ErrorAction SilentlyContinue }
            else { Set-ItemProperty -Path $tcpIfPath -Name 'TCPNoDelay' -Value ([int]$bak.TCPNoDelay) -Type DWord -ErrorAction SilentlyContinue }
        }
        $netbtIfPath = "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces\Tcpip_$guid"
        if (Test-Path $netbtIfPath) {
            $nbVal = if ($null -ne $bak.NetbiosOptions) { [int]$bak.NetbiosOptions } else { 0 }
            Set-ItemProperty -Path $netbtIfPath -Name 'NetbiosOptions' -Value $nbVal -Type DWord -ErrorAction SilentlyContinue
        }
    }

    # Restore exact original DNS (DHCP reset if it was DHCP, or exact prior static servers)
    $origDns = @()
    if ($bak.DnsStaticV4) { $origDns += @($bak.DnsStaticV4) }
    if ($bak.DnsStaticV6) { $origDns += @($bak.DnsStaticV6) }
    if ($origDns.Count -gt 0) {
        Set-DnsClientServerAddress -InterfaceAlias $nicName -ServerAddresses $origDns -ErrorAction SilentlyContinue
    } else {
        Set-DnsClientServerAddress -InterfaceAlias $nicName -ResetServerAddresses -ErrorAction SilentlyContinue
    }

    $afdPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters'
    if ($null -eq $bak.AfdFastSend) { Remove-ItemProperty -Path $afdPath -Name 'FastSendDatagramThreshold' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $afdPath -Name 'FastSendDatagramThreshold' -Value ([int]$bak.AfdFastSend) -Type DWord -ErrorAction SilentlyContinue }
    if ($null -eq $bak.AfdFastCopy) { Remove-ItemProperty -Path $afdPath -Name 'FastCopyReceiveThreshold' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $afdPath -Name 'FastCopyReceiveThreshold' -Value ([int]$bak.AfdFastCopy) -Type DWord -ErrorAction SilentlyContinue }

    $mmcssPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    if (Test-Path $mmcssPath) {
        if ($null -ne $bak.MmcssNetThrottle) { Set-ItemProperty -Path $mmcssPath -Name 'NetworkThrottlingIndex' -Value ([uint32]$bak.MmcssNetThrottle) -Type DWord -ErrorAction SilentlyContinue }
        if ($null -ne $bak.MmcssSysResp)     { Set-ItemProperty -Path $mmcssPath -Name 'SystemResponsiveness'   -Value ([int]$bak.MmcssSysResp) -Type DWord -ErrorAction SilentlyContinue }
    }
    $gamesPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile\Tasks\Games'
    if (Test-Path $gamesPath) {
        if ($null -ne $bak.GamesGpuPri)   { Set-ItemProperty -Path $gamesPath -Name 'GPU Priority'        -Value ([int]$bak.GamesGpuPri)      -Type DWord  -ErrorAction SilentlyContinue }
        if ($null -ne $bak.GamesPri)      { Set-ItemProperty -Path $gamesPath -Name 'Priority'            -Value ([int]$bak.GamesPri)         -Type DWord  -ErrorAction SilentlyContinue }
        if ($null -ne $bak.GamesSchedCat) { Set-ItemProperty -Path $gamesPath -Name 'Scheduling Category' -Value ([string]$bak.GamesSchedCat) -Type String -ErrorAction SilentlyContinue }
        if ($null -ne $bak.GamesSfioPri)  { Set-ItemProperty -Path $gamesPath -Name 'SFIO Priority'       -Value ([string]$bak.GamesSfioPri)  -Type String -ErrorAction SilentlyContinue }
    }

    $doPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
    if ($null -eq $bak.DoDownloadMode) { Remove-ItemProperty -Path $doPath -Name 'DODownloadMode' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $doPath -Name 'DODownloadMode' -Value ([int]$bak.DoDownloadMode) -Type DWord -ErrorAction SilentlyContinue }

    $ptPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling'
    if ($null -eq $bak.PowerThrottlingOff) { Remove-ItemProperty -Path $ptPath -Name 'PowerThrottlingOff' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $ptPath -Name 'PowerThrottlingOff' -Value ([int]$bak.PowerThrottlingOff) -Type DWord -ErrorAction SilentlyContinue }

    $kernPath = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\kernel'
    if ($null -eq $bak.GlobalTimerRes) { Remove-ItemProperty -Path $kernPath -Name 'GlobalTimerResolutionRequests' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $kernPath -Name 'GlobalTimerResolutionRequests' -Value ([int]$bak.GlobalTimerRes) -Type DWord -ErrorAction SilentlyContinue }

    if ($null -ne $bak.PcieAspmAc)   { & powercfg.exe /setacvalueindex SCHEME_CURRENT SUB_PCIEXPRESS ASPM ([int]$bak.PcieAspmAc) 2>$null }
    if ($null -ne $bak.UsbSuspendAc) { & powercfg.exe /setacvalueindex SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 ([int]$bak.UsbSuspendAc) 2>$null }
    & powercfg.exe /setactive SCHEME_CURRENT 2>$null

    if ($bak.Bindings) {
        foreach ($bp in $bak.Bindings.PSObject.Properties) {
            $b = Get-NetAdapterBinding -Name $nicName -ComponentID $bp.Name -ErrorAction SilentlyContinue
            if ($b) {
                if ($bp.Value -and -not $b.Enabled) { Enable-NetAdapterBinding  -Name $nicName -ComponentID $bp.Name -ErrorAction SilentlyContinue | Out-Null }
                if (-not $bp.Value -and $b.Enabled) { Disable-NetAdapterBinding -Name $nicName -ComponentID $bp.Name -ErrorAction SilentlyContinue | Out-Null }
            }
        }
    } else {
        $pacer = Get-NetAdapterBinding -Name $nicName -ComponentID 'ms_pacer' -ErrorAction SilentlyContinue
        if ($pacer) {
            if ($bak.MsPacerEnabled -and -not $pacer.Enabled) { Enable-NetAdapterBinding -Name $nicName -ComponentID 'ms_pacer' | Out-Null }
            if (-not $bak.MsPacerEnabled -and $pacer.Enabled) { Disable-NetAdapterBinding -Name $nicName -ComponentID 'ms_pacer' | Out-Null }
        }
    }
    Enable-NetAdapterPowerManagement -Name $nicName -NoRestart -ErrorAction SilentlyContinue
    if ($bak.AdvancedProperties) {
        foreach ($prop in $bak.AdvancedProperties.PSObject.Properties) {
            if ($null -ne $prop.Value -and $prop.Value -ne '') {
                Set-NetAdapterAdvancedProperty -Name $nicName -RegistryKeyword $prop.Name -RegistryValue $prop.Value -NoRestart -ErrorAction SilentlyContinue
            }
        }
        Restart-NetAdapter -Name $nicName -ErrorAction SilentlyContinue
        $null = Wait-NicUp -NicName $nicName
    }
    return "[OK] Restored full original baseline saved on $($bak.SavedAt)!"
}

#endregion

#region --- Visual Dark-Mode WPF Live Panel ---

$script:WpfXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinJitterLab v1.4 - Live 60Hz Bufferbloat, Jitter &amp; Network Optimizer"
        Width="1180" Height="790" MinWidth="980" MinHeight="680"
        WindowStartupLocation="CenterScreen"
        Foreground="#F8FAFC" FontFamily="Segoe UI">
    <Window.Background>
        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
            <GradientStop Color="#060A15" Offset="0.0"/>
            <GradientStop Color="#0D1529" Offset="0.48"/>
            <GradientStop Color="#121A33" Offset="0.82"/>
            <GradientStop Color="#080D1B" Offset="1.0"/>
        </LinearGradientBrush>
    </Window.Background>
    <Window.Resources>
        <Style x:Key="Card" TargetType="Border">
            <Setter Property="Background">
                <Setter.Value>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                        <GradientStop Color="#E6131C32" Offset="0.0"/>
                        <GradientStop Color="#E60D1426" Offset="1.0"/>
                    </LinearGradientBrush>
                </Setter.Value>
            </Setter>
            <Setter Property="BorderBrush" Value="#253452"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="14"/>
            <Setter Property="Padding" Value="15"/>
        </Style>
        <Style x:Key="ActionBtn" TargetType="Button">
            <Setter Property="Background" Value="#182238"/>
            <Setter Property="Foreground" Value="#E2E8F0"/>
            <Setter Property="BorderBrush" Value="#314264"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,8"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="9" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.42"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="PrimaryBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Background">
                <Setter.Value>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                        <GradientStop Color="#0284C7" Offset="0.0"/>
                        <GradientStop Color="#2563EB" Offset="1.0"/>
                    </LinearGradientBrush>
                </Setter.Value>
            </Setter>
            <Setter Property="BorderBrush" Value="#38BDF8"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
        </Style>
        <Style x:Key="MonitorBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Background">
                <Setter.Value>
                    <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                        <GradientStop Color="#059669" Offset="0.0"/>
                        <GradientStop Color="#0D9488" Offset="1.0"/>
                    </LinearGradientBrush>
                </Setter.Value>
            </Setter>
            <Setter Property="BorderBrush" Value="#34D399"/>
            <Setter Property="Foreground" Value="#ECFDF5"/>
        </Style>
    </Window.Resources>

    <Grid Margin="16">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- ROW 0: Header & Public IP / ISP / Grade -->
        <Border Grid.Row="0" Style="{StaticResource Card}" Margin="0,0,0,12" Padding="16,12">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0" VerticalAlignment="Center">
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <TextBlock Text="WinJitterLab" FontSize="22" FontWeight="Bold" Foreground="#38BDF8"/>
                        <TextBlock Text=" v1.4" FontSize="13" Foreground="#64748B" VerticalAlignment="Bottom" Margin="4,0,12,2"/>
                        <Border x:Name="AdminBadge" Background="#1E293B" CornerRadius="6" Padding="8,2" VerticalAlignment="Center">
                            <TextBlock x:Name="AdminBadgeText" Text="CHECKING..." FontSize="11" FontWeight="Bold" Foreground="#94A3B8"/>
                        </Border>
                    </StackPanel>
                    <WrapPanel Margin="0,6,0,0">
                        <TextBlock Text="IP: " Foreground="#6B7280" FontSize="12"/>
                        <TextBlock x:Name="TxtPublicIp" Text="Detecting..." Foreground="#F3F4F6" FontWeight="SemiBold" FontSize="12" Margin="0,0,16,0"/>
                        <TextBlock Text="ISP: " Foreground="#6B7280" FontSize="12"/>
                        <TextBlock x:Name="TxtIsp" Text="Detecting..." Foreground="#E5E7EB" FontSize="12" Margin="0,0,16,0"/>
                        <TextBlock Text="Nearest Edge: " Foreground="#6B7280" FontSize="12"/>
                        <TextBlock x:Name="TxtEdge" Text="Detecting..." Foreground="#22D3EE" FontWeight="SemiBold" FontSize="12" Margin="0,0,16,0"/>
                        <TextBlock Text="NIC: " Foreground="#6B7280" FontSize="12"/>
                        <TextBlock x:Name="TxtNic" Text="Detecting..." Foreground="#A78BFA" FontWeight="SemiBold" FontSize="12"/>
                    </WrapPanel>
                </StackPanel>

                <!-- Grade Badge -->
                <Border Grid.Column="1" x:Name="GradeBox" Background="#0F172A" BorderBrush="#334155" BorderThickness="1.5"
                        CornerRadius="12" Padding="18,6" MinWidth="112" VerticalAlignment="Center">
                    <StackPanel HorizontalAlignment="Center">
                        <TextBlock Text="BLOAT GRADE" FontSize="9.5" FontWeight="Bold" Foreground="#9CA3AF" HorizontalAlignment="Center"/>
                        <TextBlock x:Name="TxtGrade" Text="--" FontSize="30" FontWeight="ExtraBold" Foreground="#64748B" HorizontalAlignment="Center" Margin="0,-2,0,-2"/>
                    </StackPanel>
                </Border>
            </Grid>
        </Border>

        <!-- ROW 1: 4 Hero Live Readout Cards -->
        <Grid Grid.Row="1" Margin="0,0,0,12">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="10"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="10"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="10"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <!-- Live Ping & Jitter Card (Left) -->
            <Border Grid.Column="0" Style="{StaticResource Card}">
                <StackPanel>
                    <TextBlock Text="LIVE PING &amp; JITTER" FontSize="10.5" FontWeight="Bold" Foreground="#9CA3AF"/>
                    <StackPanel Orientation="Horizontal" Margin="0,4,0,2">
                        <TextBlock x:Name="TxtLivePing" Text="--" FontSize="32" FontWeight="Bold" Foreground="#10B981" FontFamily="Consolas"/>
                        <TextBlock Text=" ms" FontSize="13" Foreground="#6B7280" VerticalAlignment="Bottom" Margin="2,0,0,6"/>
                    </StackPanel>
                    <TextBlock x:Name="TxtLiveJitter" Text="Jitter: -- ms  |  RFC: -- ms" FontSize="11.5" Foreground="#F59E0B" FontWeight="SemiBold"/>
                    <TextBlock x:Name="TxtPingRange" Text="Min/Med/P95: -- / -- / -- ms" FontSize="11" Foreground="#9CA3AF" Margin="0,3,0,0"/>
                </StackPanel>
            </Border>

            <!-- Packet Loss & Phase Card (Mid-Left) -->
            <Border Grid.Column="2" Style="{StaticResource Card}">
                <StackPanel>
                    <TextBlock Text="PACKET LOSS &amp; STATUS" FontSize="10.5" FontWeight="Bold" Foreground="#9CA3AF"/>
                    <StackPanel Orientation="Horizontal" Margin="0,4,0,2">
                        <TextBlock x:Name="TxtLossPct" Text="0.0%" FontSize="32" FontWeight="Bold" Foreground="#10B981" FontFamily="Consolas"/>
                        <TextBlock x:Name="TxtLossCounts" Text="  (0 / 0)" FontSize="12" Foreground="#6B7280" VerticalAlignment="Bottom" Margin="2,0,0,6"/>
                    </StackPanel>
                    <TextBlock x:Name="TxtPhase" Text="IDLE - Ready to test" FontSize="11.5" Foreground="#22D3EE" FontWeight="SemiBold"/>
                    <TextBlock x:Name="TxtTargetLabel" Text="Target: Auto-selecting closest..." FontSize="11" Foreground="#9CA3AF" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>

            <!-- Download Card (Mid-Right) -->
            <Border Grid.Column="4" Style="{StaticResource Card}">
                <StackPanel>
                    <TextBlock Text="DOWNLOAD SPEED" FontSize="10.5" FontWeight="Bold" Foreground="#9CA3AF"/>
                    <StackPanel Orientation="Horizontal" Margin="0,4,0,4">
                        <TextBlock x:Name="TxtDlMbps" Text="0.0" FontSize="32" FontWeight="Bold" Foreground="#22D3EE" FontFamily="Consolas"/>
                        <TextBlock Text=" Mbps" FontSize="13" Foreground="#6B7280" VerticalAlignment="Bottom" Margin="2,0,0,6"/>
                    </StackPanel>
                    <ProgressBar x:Name="BarDl" Height="5" Minimum="0" Maximum="1200" Value="0" Background="#1F2937" Foreground="#22D3EE" BorderThickness="0"/>
                    <TextBlock x:Name="TxtDlBloat" Text="DL Active Bloat: --" FontSize="11.5" Foreground="#9CA3AF" Margin="0,6,0,0"/>
                </StackPanel>
            </Border>

            <!-- Upload Card (Far Right) -->
            <Border Grid.Column="6" Style="{StaticResource Card}">
                <StackPanel>
                    <TextBlock Text="UPLOAD SPEED" FontSize="10.5" FontWeight="Bold" Foreground="#9CA3AF"/>
                    <StackPanel Orientation="Horizontal" Margin="0,4,0,4">
                        <TextBlock x:Name="TxtUlMbps" Text="0.0" FontSize="32" FontWeight="Bold" Foreground="#A78BFA" FontFamily="Consolas"/>
                        <TextBlock Text=" Mbps" FontSize="13" Foreground="#6B7280" VerticalAlignment="Bottom" Margin="2,0,0,6"/>
                    </StackPanel>
                    <ProgressBar x:Name="BarUl" Height="5" Minimum="0" Maximum="1200" Value="0" Background="#1F2937" Foreground="#A78BFA" BorderThickness="0"/>
                    <TextBlock x:Name="TxtUlBloat" Text="UL Active Bloat: --" FontSize="11.5" Foreground="#9CA3AF" Margin="0,6,0,0"/>
                </StackPanel>
            </Border>
        </Grid>

        <!-- ROW 2: Main Content (Left: Live Chart + Verdict | Right: Closest Servers) -->
        <Grid Grid.Row="2" Margin="0,0,0,12">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="2.1*"/>
                <ColumnDefinition Width="12"/>
                <ColumnDefinition Width="1*"/>
            </Grid.ColumnDefinitions>

            <!-- Left: Live Oscilloscope + Hop Breakdown -->
            <Border Grid.Column="0" Style="{StaticResource Card}">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <DockPanel Grid.Row="0" Margin="0,0,0,8">
                        <TextBlock Text="REAL-TIME 60Hz LATENCY &amp; JITTER TELEMETRY" FontSize="11" FontWeight="Bold" Foreground="#94A3B8" VerticalAlignment="Center"/>
                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                            <Rectangle Width="12" Height="2.5" Fill="#38BDF8" RadiusX="1" RadiusY="1" VerticalAlignment="Center" Margin="0,0,5,0"/>
                            <TextBlock Text="Ping (ms)" FontSize="11" Foreground="#CBD5E1" Margin="0,0,14,0"/>
                            <Rectangle Width="12" Height="2.5" Fill="#FB923C" RadiusX="1" RadiusY="1" VerticalAlignment="Center" Margin="0,0,5,0"/>
                            <TextBlock Text="Jitter (ms)" FontSize="11" Foreground="#CBD5E1" Margin="0,0,14,0"/>
                            <TextBlock x:Name="TxtChartScale" Text="Scale: 0-20 ms" FontSize="11" Foreground="#64748B" FontFamily="Consolas"/>
                        </StackPanel>
                    </DockPanel>

                    <Border Grid.Row="1" BorderBrush="#1E304F" BorderThickness="1" CornerRadius="10" ClipToBounds="True">
                        <Border.Background>
                            <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
                                <GradientStop Color="#080E1D" Offset="0.0"/>
                                <GradientStop Color="#0B1326" Offset="1.0"/>
                            </LinearGradientBrush>
                        </Border.Background>
                        <Canvas x:Name="ChartCanvas" Background="Transparent" MinHeight="230"/>
                    </Border>

                    <!-- Hop-by-Hop Telemetry Strip -->
                    <Grid Grid.Row="2" Margin="0,10,0,6">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="8"/>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="8"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>
                        <Border Grid.Column="0" Background="#0D1320" BorderBrush="#1F2937" BorderThickness="1" CornerRadius="8" Padding="10,6">
                            <StackPanel>
                                <TextBlock x:Name="LblHop1" Text="ROUTER LAN" FontSize="9.5" FontWeight="Bold" Foreground="#6B7280"/>
                                <TextBlock x:Name="TxtHop1" Text="-- ms" FontSize="13" FontWeight="SemiBold" Foreground="#E5E7EB" FontFamily="Consolas"/>
                            </StackPanel>
                        </Border>
                        <Border Grid.Column="2" Background="#0D1320" BorderBrush="#1F2937" BorderThickness="1" CornerRadius="8" Padding="10,6">
                            <StackPanel>
                                <TextBlock x:Name="LblHop2" Text="ISP HOP 2" FontSize="9.5" FontWeight="Bold" Foreground="#6B7280"/>
                                <TextBlock x:Name="TxtHop2" Text="-- ms" FontSize="13" FontWeight="SemiBold" Foreground="#E5E7EB" FontFamily="Consolas"/>
                            </StackPanel>
                        </Border>
                        <Border Grid.Column="4" Background="#0D1320" BorderBrush="#1F2937" BorderThickness="1" CornerRadius="8" Padding="10,6">
                            <StackPanel>
                                <TextBlock x:Name="LblHop3" Text="CLOSEST TARGET" FontSize="9.5" FontWeight="Bold" Foreground="#6B7280"/>
                                <TextBlock x:Name="TxtHop3" Text="-- ms" FontSize="13" FontWeight="SemiBold" Foreground="#22D3EE" FontFamily="Consolas"/>
                            </StackPanel>
                        </Border>
                    </Grid>

                    <!-- Automated Diagnosis Box -->
                    <Border Grid.Row="3" Background="#0D1525" BorderBrush="#1E3A5F" BorderThickness="1" CornerRadius="8" Padding="10,8">
                        <TextBlock x:Name="TxtVerdict" Text="Click 'Start Full Test' to measure Unloaded -> Download Load -> Upload Load and pinpoint any bufferbloat."
                                   FontSize="12" Foreground="#CBD5E1" TextWrapping="Wrap"/>
                    </Border>
                </Grid>
            </Border>

            <!-- Right: Closest Servers List -->
            <Border Grid.Column="2" Style="{StaticResource Card}">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>
                    <DockPanel Grid.Row="0" Margin="0,0,0,8">
                        <TextBlock Text="CLOSEST SERVERS (AUTO-RANKED)" FontSize="10.5" FontWeight="Bold" Foreground="#9CA3AF" VerticalAlignment="Center"/>
                        <Button x:Name="BtnScanServers" Content="Rescan" Style="{StaticResource ActionBtn}" Padding="8,3" FontSize="11" HorizontalAlignment="Right"/>
                    </DockPanel>

                    <ListBox x:Name="LstServers" Grid.Row="1" Background="#070B12" BorderBrush="#1E293B" BorderThickness="1"
                             Foreground="#E5E7EB" FontFamily="Consolas" FontSize="12" Padding="4"
                             ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                        <ListBox.ItemContainerStyle>
                            <Style TargetType="ListBoxItem">
                                <Setter Property="Padding" Value="8,6"/>
                                <Setter Property="Margin" Value="0,1"/>
                                <Setter Property="Cursor" Value="Hand"/>
                                <Style.Triggers>
                                    <Trigger Property="IsSelected" Value="True">
                                        <Setter Property="Background" Value="#164E63"/>
                                        <Setter Property="Foreground" Value="#FFFFFF"/>
                                    </Trigger>
                                </Style.Triggers>
                            </Style>
                        </ListBox.ItemContainerStyle>
                    </ListBox>

                    <Grid Grid.Row="2" Margin="0,8,0,0">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="6"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <TextBox x:Name="TxtCustomIp" Grid.Column="0" Background="#070B12" Foreground="#F3F4F6"
                                 BorderBrush="#374151" BorderThickness="1" Padding="8,6" FontSize="12"
                                 Text="" ToolTip="Enter custom IP or hostname"/>
                        <Button x:Name="BtnUseCustom" Grid.Column="2" Content="Use IP" Style="{StaticResource ActionBtn}" Padding="10,6" FontSize="11.5"/>
                    </Grid>
                </Grid>
            </Border>
        </Grid>

        <!-- ROW 3: Action Controls & Safe Optimizer Bar -->
        <Border Grid.Row="3" Style="{StaticResource Card}" Padding="12,10" Margin="0,0,0,8">
            <DockPanel>
                <StackPanel Orientation="Horizontal" DockPanel.Dock="Left" VerticalAlignment="Center">
                    <Button x:Name="BtnFullTest" Content="Start Full Test" Style="{StaticResource PrimaryBtn}" Margin="0,0,8,0"/>
                    <CheckBox x:Name="ChkLoopTest" Content="Continuous Loop" Foreground="#CBD5E1" FontSize="12" VerticalAlignment="Center" Margin="0,0,10,0" ToolTip="Continuously repeat Unloaded -> Download -> Upload tests until stopped"/>
                    <Button x:Name="BtnLiveMon"  Content="Live 60Hz Monitor" Style="{StaticResource MonitorBtn}" Margin="0,0,12,0"/>
                </StackPanel>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                    <Button x:Name="BtnOneClick" Content="1-Click Optimize" Style="{StaticResource ActionBtn}" Background="#4F46E5" BorderBrush="#818CF8" Foreground="#FFFFFF" Margin="0,0,6,0" ToolTip="Applies our proven top fixes: Low-Jitter NIC + TX=512 + ms_pacer Off + Safe BBRv2 + Kernel Pacing (auto-backup &amp; loopback test)"/>
                    <Button x:Name="BtnToggle1G" Content="1G / 2.5G Toggle" Style="{StaticResource ActionBtn}" Margin="0,0,6,0" ToolTip="Toggles 1.0 Gbps Full Duplex vs Auto Negotiation (fixes ~1G over-provisioned fiber ISP BNG download bloat)"/>
                    <Button x:Name="BtnRevert"   Content="Factory Revert" Style="{StaticResource ActionBtn}" Foreground="#FBBF24" BorderBrush="#78350F" ToolTip="Restores your exact original settings from baseline_backup.json"/>
                </StackPanel>
            </DockPanel>
        </Border>

        <!-- ROW 4: Live Log Footer -->
        <TextBlock Grid.Row="4" x:Name="TxtFooterLog" Text="Initializing topology &amp; scanning closest servers..."
                   FontSize="11.5" Foreground="#6B7280" FontFamily="Consolas" TextTrimming="CharacterEllipsis"/>
    </Grid>
</Window>
"@

function Start-WinJitterLabGui {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

    $reader = New-Object System.Xml.XmlNodeReader ([xml]$script:WpfXaml)
    $win    = [Windows.Markup.XamlReader]::Load($reader)

    # Bind controls
    $ctl = @{}
    foreach ($name in @(
        'AdminBadge','AdminBadgeText','TxtPublicIp','TxtIsp','TxtEdge','TxtNic','GradeBox','TxtGrade',
        'TxtDlMbps','BarDl','TxtDlBloat','TxtUlMbps','BarUl','TxtUlBloat',
        'TxtLivePing','TxtLiveJitter','TxtPingRange','TxtLossPct','TxtLossCounts','TxtPhase','TxtTargetLabel',
        'ChartCanvas','TxtChartScale','LblHop1','TxtHop1','LblHop2','TxtHop2','LblHop3','TxtHop3','TxtVerdict',
        'BtnScanServers','LstServers','TxtCustomIp','BtnUseCustom',
        'BtnFullTest','ChkLoopTest','BtnLiveMon','BtnOneClick','BtnToggle1G','BtnRevert','TxtFooterLog'
    )) {
        $ctl[$name] = $win.FindName($name)
    }

    $isAdmin = Test-IsAdmin
    if ($isAdmin) {
        $ctl.AdminBadge.Background = [Windows.Media.BrushConverter]::new().ConvertFrom('#064E3B')
        $ctl.AdminBadgeText.Text = 'ADMIN MODE'
        $ctl.AdminBadgeText.Foreground = [Windows.Media.BrushConverter]::new().ConvertFrom('#34D399')
    } else {
        $ctl.AdminBadge.Background = [Windows.Media.BrushConverter]::new().ConvertFrom('#451A03')
        $ctl.AdminBadgeText.Text = 'READ-ONLY (Run as Admin to tune)'
        $ctl.AdminBadgeText.Foreground = [Windows.Media.BrushConverter]::new().ConvertFrom('#FBBF24')
    }

    # Thread-safe shared state between background worker runspace & 100ms WPF DispatcherTimer
    $state = [hashtable]::Synchronized(@{
        Running        = $false
        Mode           = 'IDLE'
        Cancel         = $false
        LoopEnabled    = $false
        RunCount       = 0
        Phase          = 'IDLE - Ready to test'
        PublicIp       = 'Detecting...'
        Isp            = 'Detecting...'
        Edge           = 'Detecting...'
        NicText        = 'Detecting...'
        Gateway        = $null
        IspHop         = $null
        LinkSpeed      = ''
        TargetIp       = '1.1.1.1'
        TargetName     = 'Cloudflare (1.1.1.1)'
        ServersReady   = $false
        ServersList    = @()
        DlMbps         = 0.0
        UlMbps         = 0.0
        DlBloatText    = 'DL Active Bloat: --'
        UlBloatText    = 'UL Active Bloat: --'
        LivePing       = $null
        AvgJit         = $null
        RfcJit         = $null
        MinPing        = $null
        MedPing        = $null
        P95Ping        = $null
        Sent           = 0
        Lost           = 0
        Grade          = '--'
        GradeColor     = '#64748B'
        Hop1Text       = '-- ms'
        Hop2Text       = '-- ms'
        Hop3Text       = '-- ms'
        Verdict        = "Click 'Start Full Test' to measure Unloaded -> Download Load -> Upload Load and pinpoint any bufferbloat."
        Footer         = 'Scanning public IP, topology, and closest servers...'
        PingHistory    = (New-Object System.Collections.ArrayList)   # max 120 points
        JitterHistory  = (New-Object System.Collections.ArrayList)   # max 120 points
        ActiveWorker   = $null
        ActivePs       = $null
    })

    $brushConv = New-Object Windows.Media.BrushConverter

    # Helper to launch background PowerShell runspace cleanly
    $startBgTask = {
        param([scriptblock]$Script, [object[]]$ArgsList)
        $ps = [PowerShell]::Create()
        $null = $ps.AddScript($Script)
        foreach ($a in $ArgsList) { $null = $ps.AddArgument($a) }
        $async = $ps.BeginInvoke()
        return [PSCustomObject]@{ PS = $ps; Async = $async }
    }

    # --- Startup Discovery Task (IP / ISP / Edge / Topology / Closest Servers) ---
    $scanServersBlock = {
        param($S)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $S.Footer = 'Detecting Public IP, ISP, nearest edge & network topology...'

        # 1. NIC & Gateway
        try {
            $upNics = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' }
            if (-not $upNics) { $upNics = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' } }
            $nic = $upNics | Where-Object { $_.PhysicalMediaType -match '802\.3|Ethernet' -or $_.InterfaceDescription -notmatch 'Wi-Fi|Wireless|Virtual|TAP|TUN' } | Select-Object -First 1
            if (-not $nic) { $nic = $upNics | Select-Object -First 1 }
            if ($nic) {
                $S.NicText = "$($nic.Name) ($($nic.LinkSpeed))"
                $S.LinkSpeed = [string]$nic.LinkSpeed
                $cfg = Get-NetIPConfiguration -InterfaceIndex $nic.ifIndex -ErrorAction SilentlyContinue
                if ($cfg -and $cfg.IPv4DefaultGateway) {
                    $S.Gateway = ($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop
                }
            }
        } catch {}

        # 2. Public IP + ISP + Nearest Cloudflare Edge
        try {
            $ipInfo = Invoke-RestMethod -Uri 'https://ipinfo.io/json' -TimeoutSec 4 -ErrorAction Stop
            $S.PublicIp = $ipInfo.ip
            $S.Isp      = "$($ipInfo.org) ($($ipInfo.city), $($ipInfo.country))"
        } catch {
            $S.PublicIp = 'Unavailable'; $S.Isp = 'Unavailable'
        }
        try {
            $req = [System.Net.HttpWebRequest]::Create('https://speed.cloudflare.com/__down?bytes=0')
            $req.UserAgent = 'Mozilla/5.0'; $req.Timeout = 4000
            $r = $req.GetResponse()
            $colo = $r.Headers['colo']; $city = $r.Headers['city']; $ctry = $r.Headers['country']
            $S.Edge = if ($colo) { "$colo ($city, $ctry)" } else { 'Cloudflare Global' }
            $r.Close()
        } catch { $S.Edge = 'Cloudflare Anycast' }

        # 3. ISP Hop 2 via fast tracert
        try {
            $trace = & tracert.exe -d -h 4 -w 300 1.1.1.1 2>$null
            foreach ($line in $trace) {
                if ($line -match '^\s*([2-4])\s+.*?(\d{1,3}(?:\.\d{1,3}){3})\s*$') {
                    $ip = $Matches[2]
                    if ($ip -ne $S.Gateway -and $ip -ne '1.1.1.1' -and $ip -notmatch '^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)') {
                        $S.IspHop = $ip; break
                    }
                }
            }
        } catch {}

        # 4. Auto-scan & rank closest global DNS + Gaming relays in parallel
        $S.Footer = 'Pinging regional DNS & gaming relays to find closest servers...'
        $candidates = @(
            @{ Name = 'Cloudflare Anycast';   IP = '1.1.1.1' }
            @{ Name = 'Google DNS';           IP = '8.8.8.8' }
            @{ Name = 'Quad9 DNS';            IP = '9.9.9.9' }
            @{ Name = 'Valve EU Amsterdam';   IP = '155.133.248.34' }
            @{ Name = 'Valve EU Frankfurt';   IP = '155.133.226.68' }
            @{ Name = 'Valve EU London';      IP = '162.254.196.65' }
            @{ Name = 'Valve EU Vienna';      IP = '146.66.155.1' }
            @{ Name = 'Valve EU Stockholm';   IP = '162.254.199.169' }
            @{ Name = 'Valve EU Warsaw';      IP = '155.133.230.34' }
            @{ Name = 'Valve NA Virginia';    IP = '162.254.192.100' }
            @{ Name = 'Valve NA Chicago';     IP = '162.254.193.46' }
            @{ Name = 'Valve NA Los Angeles'; IP = '162.254.195.44' }
            @{ Name = 'Valve Asia Singapore'; IP = '103.28.54.16' }
            @{ Name = 'Valve Asia Tokyo';     IP = '155.133.245.1' }
        )

        $pool = [RunspaceFactory]::CreateRunspacePool(1, 14)
        $pool.Open()
        $pingOne = {
            param($Name, $IP)
            $p = New-Object System.Net.NetworkInformation.Ping
            $sw = New-Object System.Diagnostics.Stopwatch
            $buf = New-Object byte[] 32
            $opts = New-Object System.Net.NetworkInformation.PingOptions(64, $true)
            $vals = New-Object System.Collections.Generic.List[double]
            for ($i = 0; $i -lt 4; $i++) {
                try {
                    $sw.Restart()
                    $rep = $p.Send($IP, 350, $buf, $opts)
                    $sw.Stop()
                    if ($rep.Status -eq 'Success' -and $i -gt 0) { $vals.Add($sw.Elapsed.TotalMilliseconds) }
                } catch {}
                Start-Sleep -Milliseconds 20
            }
            if ($vals.Count -gt 0) {
                $avg = ($vals | Measure-Object -Average).Average
                return [PSCustomObject]@{ Name = $Name; IP = $IP; PingMs = [Math]::Round($avg, 1) }
            }
            return $null
        }

        $handles = @()
        foreach ($c in $candidates) {
            $ps = [PowerShell]::Create(); $ps.RunspacePool = $pool
            $null = $ps.AddScript($pingOne).AddArgument($c.Name).AddArgument($c.IP)
            $handles += [PSCustomObject]@{ PS = $ps; Async = $ps.BeginInvoke() }
        }
        $ranked = @()
        foreach ($h in $handles) {
            try { $res = $h.PS.EndInvoke($h.Async); if ($res -and $res[0]) { $ranked += $res[0] } } catch {}
            $h.PS.Dispose()
        }
        $pool.Close(); $pool.Dispose()

        $ranked = $ranked | Sort-Object PingMs
        $S.ServersList = @($ranked)
        if ($ranked.Count -gt 0) {
            $best = $ranked[0]
            $S.TargetIp   = $best.IP
            $S.TargetName = "$($best.Name) ($($best.IP))"
            $S.Hop3Text   = "$($best.PingMs) ms"
        }
        $S.ServersReady = $true
        $S.Footer = "Ready! Closest server auto-selected: $($S.TargetName). Click 'Start Full Test' or 'Live Monitor'."
    }

    # --- Full Speedtest + Bufferbloat Worker (Unloaded -> DL Load -> UL Load) ---
    $fullTestBlock = {
        param($S)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        [Net.ServicePointManager]::DefaultConnectionLimit = 64

        $S.Running     = $true
        $S.Mode        = 'FULL'
        $S.Cancel      = $false
        $S.RunCount    = 0

        $calcStats = {
            param([double[]]$Arr)
            if (-not $Arr -or $Arr.Count -lt 2) { return $null }
            $sr = $Arr | Sort-Object; $n = $sr.Count
            $min = $sr[0]; $med = $sr[[int]($n*0.5)]; $p95 = $sr[[int]([Math]::Min($n-1,$n*0.95))]; $max = $sr[$n-1]
            $diffs = for ($i=1;$i -lt $Arr.Count;$i++) { [Math]::Abs($Arr[$i] - $Arr[$i-1]) }
            $aj = ($diffs | Measure-Object -Average).Average
            $rf = 0.0; foreach ($d in $diffs) { $rf = $rf + ($d - $rf)/16.0 }
            return [PSCustomObject]@{ Min=$min; Med=$med; P95=$p95; Max=$max; AvgJit=$aj; RfcJit=$rf; Spread95=($p95-$min) }
        }

        $recordProbe = {
            param([double]$Ms, [ref]$PrevMs, [ref]$RfcVal, $AllList)
            $AllList.Add($Ms)
            $jit = if ($PrevMs.Value -ge 0) { [Math]::Abs($Ms - $PrevMs.Value) } else { 0.0 }
            if ($PrevMs.Value -ge 0) { $RfcVal.Value = $RfcVal.Value + ($jit - $RfcVal.Value) / 16.0 }
            $PrevMs.Value = $Ms
            $S.LivePing = $Ms
            $S.RfcJit   = $RfcVal.Value
            [void]$S.PingHistory.Add($Ms)
            [void]$S.JitterHistory.Add($jit)
            while ($S.PingHistory.Count -gt 180)   { $S.PingHistory.RemoveAt(0) }
            while ($S.JitterHistory.Count -gt 180) { $S.JitterHistory.RemoveAt(0) }
            $st = & $calcStats $AllList.ToArray()
            if ($st) { $S.AvgJit = $st.AvgJit; $S.MinPing = $st.Min; $S.MedPing = $st.Med; $S.P95Ping = $st.P95 }
        }

        $ping    = New-Object System.Net.NetworkInformation.Ping
        $sw      = New-Object System.Diagnostics.Stopwatch
        $buf     = New-Object byte[] 32
        $opts    = New-Object System.Net.NetworkInformation.PingOptions(64, $true)

        do {
        $S.RunCount++
        $runTag = if ($S.LoopEnabled) { "[Run #$($S.RunCount)] " } else { "" }
        $S.DlMbps      = 0.0
        $S.UlMbps      = 0.0
        $S.DlBloatText = 'DL Active Bloat: --'
        $S.UlBloatText = 'UL Active Bloat: --'
        $S.Sent        = 0
        $S.Lost        = 0
        if ($S.RunCount -eq 1) {
            $S.Grade      = '--'
            $S.GradeColor = '#64748B'
            [void]$S.PingHistory.Clear()
            [void]$S.JitterHistory.Clear()
        }

        $target  = $S.TargetIp
        $gw      = $S.Gateway
        $ispHop  = $S.IspHop
        $allTargetRtts = New-Object System.Collections.Generic.List[double]
        $prevMs = -1.0; $rfcVal = 0.0

        # ---- PHASE 1: UNLOADED (4s) ----
        $S.Phase  = "${runTag}1/3 UNLOADED BASELINE"
        $S.Footer = "${runTag}Phase 1/3: Measuring unloaded ping, jitter & packet loss to $target..."
        $uTarget = New-Object System.Collections.Generic.List[double]
        $uGw     = New-Object System.Collections.Generic.List[double]
        $uIsp    = New-Object System.Collections.Generic.List[double]

        $endU = [datetime]::UtcNow.AddSeconds(4)
        $tick = 0
        while ([datetime]::UtcNow -lt $endU -and -not $S.Cancel) {
            $S.Sent++
            try {
                $sw.Restart(); $rep = $ping.Send($target, 800, $buf, $opts); $sw.Stop()
                if ($rep.Status -eq 'Success') {
                    $ms = $sw.Elapsed.TotalMilliseconds
                    $uTarget.Add($ms)
                    & $recordProbe $ms ([ref]$prevMs) ([ref]$rfcVal) $allTargetRtts
                } else { $S.Lost++ }
            } catch { $S.Lost++ }

            # Interleave router & ISP hop checks every 2nd tick
            if (($tick % 2 -eq 0) -and $gw) {
                try { $sw.Restart(); $r1 = $ping.Send($gw, 300, $buf, $opts); $sw.Stop(); if ($r1.Status -eq 'Success') { $uGw.Add($sw.Elapsed.TotalMilliseconds); $S.Hop1Text = ("{0:F2} ms" -f $sw.Elapsed.TotalMilliseconds) } } catch {}
            } elseif (($tick % 2 -eq 1) -and $ispHop) {
                try { $sw.Restart(); $r2 = $ping.Send($ispHop, 300, $buf, $opts); $sw.Stop(); if ($r2.Status -eq 'Success') { $uIsp.Add($sw.Elapsed.TotalMilliseconds); $S.Hop2Text = ("{0:F2} ms" -f $sw.Elapsed.TotalMilliseconds) } } catch {}
            }
            $tick++
            Start-Sleep -Milliseconds 45
        }
        $uTargetStats = & $calcStats $uTarget.ToArray()
        $uGwStats     = & $calcStats $uGw.ToArray()
        $uIspStats    = & $calcStats $uIsp.ToArray()
        if ($uTargetStats) { $S.Hop3Text = ("{0:F1} ms (Jit {1:F2})" -f $uTargetStats.Med, $uTargetStats.AvgJit) }
        if ($S.Cancel) { $S.Running = $false; $S.Phase = 'STOPPED'; return }

        # ---- PHASE 2: FULL DOWNLOAD LOAD (8s, 6 live streaming threads) ----
        $S.Phase  = '2/3 DOWNLOAD SATURATION'
        $S.Footer = 'Phase 2/3: Saturating download (6 parallel streams) while measuring live bufferbloat...'
        $dlCounter = [hashtable]::Synchronized(@{ Bytes = [int64]0; Stop = $false })
        $dlPool = [RunspaceFactory]::CreateRunspacePool(1, 6)
        $dlPool.Open()
        $dlWorker = {
            param($C)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            [Net.ServicePointManager]::DefaultConnectionLimit = 64
            $b = New-Object byte[] 65536
            while (-not $C.Stop) {
                try {
                    $req = [System.Net.HttpWebRequest]::Create('https://speed.cloudflare.com/__down?bytes=50000000')
                    $req.UserAgent = 'Mozilla/5.0'; $req.Timeout = 5000; $req.ReadWriteTimeout = 5000; $req.KeepAlive = $true
                    $resp = $req.GetResponse(); $st = $resp.GetResponseStream()
                    while (-not $C.Stop) {
                        $n = $st.Read($b, 0, $b.Length)
                        if ($n -le 0) { break }
                        $C.Bytes += $n
                    }
                    $st.Close(); $resp.Close()
                } catch { Start-Sleep -Milliseconds 40 }
            }
        }
        $dlHandles = @()
        for ($i = 0; $i -lt 6; $i++) {
            $p = [PowerShell]::Create(); $p.RunspacePool = $dlPool
            $null = $p.AddScript($dlWorker).AddArgument($dlCounter)
            $dlHandles += [PSCustomObject]@{ PS = $p; Async = $p.BeginInvoke() }
        }

        $dlRtts   = New-Object System.Collections.Generic.List[double]
        $dlGwRtts = New-Object System.Collections.Generic.List[double]
        $dlSw     = [Diagnostics.Stopwatch]::StartNew()
        $lastB    = [int64]0; $lastT = 0.0
        $endDl    = [datetime]::UtcNow.AddSeconds(7.5)
        $dlTick   = 0
        while ([datetime]::UtcNow -lt $endDl -and -not $S.Cancel) {
            $el = $dlSw.Elapsed.TotalSeconds
            if (($el - $lastT) -ge 0.25) {
                $curB = $dlCounter.Bytes
                $instMbps = (($curB - $lastB) * 8.0) / (($el - $lastT) * 1000000.0)
                if ($el -gt 0.8) { $S.DlMbps = ($S.DlMbps * 0.45) + ($instMbps * 0.55) } else { $S.DlMbps = $instMbps }
                $lastB = $curB; $lastT = $el
            }
            $S.Sent++
            try {
                $sw.Restart(); $rep = $ping.Send($target, 1000, $buf, $opts); $sw.Stop()
                if ($rep.Status -eq 'Success') {
                    $ms = $sw.Elapsed.TotalMilliseconds
                    if ($el -ge 1.2) { $dlRtts.Add($ms) }
                    & $recordProbe $ms ([ref]$prevMs) ([ref]$rfcVal) $allTargetRtts
                } else { $S.Lost++ }
            } catch { $S.Lost++ }
            if (($dlTick % 3 -eq 0) -and $gw -and $el -ge 1.2) {
                try { $sw.Restart(); $r1 = $ping.Send($gw, 400, $buf, $opts); $sw.Stop(); if ($r1.Status -eq 'Success') { $dlGwRtts.Add($sw.Elapsed.TotalMilliseconds) } } catch {}
            }
            $dlTick++
            Start-Sleep -Milliseconds 45
        }
        $dlCounter.Stop = $true
        $dlTotalSec = [Math]::Max(0.5, $dlSw.Elapsed.TotalSeconds)
        $S.DlMbps = ($dlCounter.Bytes * 8.0) / ($dlTotalSec * 1000000.0)
        foreach ($h in $dlHandles) { try { $null = $h.PS.EndInvoke($h.Async) } catch {}; $h.PS.Dispose() }
        $dlPool.Close(); $dlPool.Dispose()

        $dlStats   = & $calcStats $dlRtts.ToArray()
        $dlGwStats = & $calcStats $dlGwRtts.ToArray()
        $dlBloat   = if ($dlStats -and $uTargetStats) { [Math]::Max(0.0, $dlStats.Med - $uTargetStats.Med) } else { 0.0 }
        $dlP95Bloat = if ($dlStats -and $uTargetStats) { [Math]::Max(0.0, $dlStats.P95 - $uTargetStats.P95) } else { 0.0 }
        $S.DlBloatText = ("DL Active Bloat: +{0:F1} ms (P95 +{1:F1} ms)" -f $dlBloat, $dlP95Bloat)
        if ($S.Cancel) { $S.Running = $false; $S.Phase = 'STOPPED'; return }

        Start-Sleep -Milliseconds 500

        # ---- PHASE 3: FULL UPLOAD LOAD (7.5s, 4 live streaming threads) ----
        $S.Phase  = '3/3 UPLOAD SATURATION'
        $S.Footer = 'Phase 3/3: Saturating upload (4 parallel streams) while measuring live bufferbloat...'
        $ulCounter = [hashtable]::Synchronized(@{ Bytes = [int64]0; Stop = $false })
        $ulPool = [RunspaceFactory]::CreateRunspacePool(1, 4)
        $ulPool.Open()
        $ulWorker = {
            param($C)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            [Net.ServicePointManager]::DefaultConnectionLimit = 64
            $chunk = New-Object byte[] 65536
            (New-Object Random).NextBytes($chunk)
            $totalLen = 4 * 1024 * 1024
            while (-not $C.Stop) {
                try {
                    $req = [System.Net.HttpWebRequest]::Create('https://speed.cloudflare.com/__up')
                    $req.Method = 'POST'; $req.UserAgent = 'Mozilla/5.0'; $req.ContentType = 'application/octet-stream'
                    $req.ContentLength = $totalLen; $req.Timeout = 5000; $req.ReadWriteTimeout = 5000; $req.KeepAlive = $true
                    $st = $req.GetRequestStream()
                    $written = 0
                    while ($written -lt $totalLen -and -not $C.Stop) {
                        $st.Write($chunk, 0, $chunk.Length)
                        $written += $chunk.Length
                        $C.Bytes += $chunk.Length
                    }
                    $st.Close()
                    if (-not $C.Stop) { $resp = $req.GetResponse(); $resp.Close() }
                } catch { Start-Sleep -Milliseconds 40 }
            }
        }
        $ulHandles = @()
        for ($i = 0; $i -lt 4; $i++) {
            $p = [PowerShell]::Create(); $p.RunspacePool = $ulPool
            $null = $p.AddScript($ulWorker).AddArgument($ulCounter)
            $ulHandles += [PSCustomObject]@{ PS = $p; Async = $p.BeginInvoke() }
        }

        $ulRtts   = New-Object System.Collections.Generic.List[double]
        $ulGwRtts = New-Object System.Collections.Generic.List[double]
        $ulSw     = [Diagnostics.Stopwatch]::StartNew()
        $lastB    = [int64]0; $lastT = 0.0
        $endUl    = [datetime]::UtcNow.AddSeconds(7.5)
        $ulTick   = 0
        while ([datetime]::UtcNow -lt $endUl -and -not $S.Cancel) {
            $el = $ulSw.Elapsed.TotalSeconds
            if (($el - $lastT) -ge 0.25) {
                $curB = $ulCounter.Bytes
                $instMbps = (($curB - $lastB) * 8.0) / (($el - $lastT) * 1000000.0)
                if ($el -gt 0.8) { $S.UlMbps = ($S.UlMbps * 0.45) + ($instMbps * 0.55) } else { $S.UlMbps = $instMbps }
                $lastB = $curB; $lastT = $el
            }
            $S.Sent++
            try {
                $sw.Restart(); $rep = $ping.Send($target, 1000, $buf, $opts); $sw.Stop()
                if ($rep.Status -eq 'Success') {
                    $ms = $sw.Elapsed.TotalMilliseconds
                    if ($el -ge 1.2) { $ulRtts.Add($ms) }
                    & $recordProbe $ms ([ref]$prevMs) ([ref]$rfcVal) $allTargetRtts
                } else { $S.Lost++ }
            } catch { $S.Lost++ }
            if (($ulTick % 3 -eq 0) -and $gw -and $el -ge 1.2) {
                try { $sw.Restart(); $r1 = $ping.Send($gw, 400, $buf, $opts); $sw.Stop(); if ($r1.Status -eq 'Success') { $ulGwRtts.Add($sw.Elapsed.TotalMilliseconds) } } catch {}
            }
            $ulTick++
            Start-Sleep -Milliseconds 45
        }
        $ulCounter.Stop = $true
        $ulTotalSec = [Math]::Max(0.5, $ulSw.Elapsed.TotalSeconds)
        $S.UlMbps = ($ulCounter.Bytes * 8.0) / ($ulTotalSec * 1000000.0)
        foreach ($h in $ulHandles) { try { $null = $h.PS.EndInvoke($h.Async) } catch {}; $h.PS.Dispose() }
        $ulPool.Close(); $ulPool.Dispose()

        $ulStats   = & $calcStats $ulRtts.ToArray()
        $ulGwStats = & $calcStats $ulGwRtts.ToArray()
        $ulBloat   = if ($ulStats -and $uTargetStats) { [Math]::Max(0.0, $ulStats.Med - $uTargetStats.Med) } else { 0.0 }
        $ulP95Bloat = if ($ulStats -and $uTargetStats) { [Math]::Max(0.0, $ulStats.P95 - $uTargetStats.P95) } else { 0.0 }
        $S.UlBloatText = ("UL Active Bloat: +{0:F1} ms (P95 +{1:F1} ms)" -f $ulBloat, $ulP95Bloat)

        # ---- FINAL GRADE & HOP-BY-HOP VERDICT ----
        $lossPct = if ($S.Sent -gt 0) { ($S.Lost * 100.0) / $S.Sent } else { 0.0 }
        $worst   = [Math]::Max($dlBloat, $ulBloat)
        if ($lossPct -ge 2.0)       { $S.Grade = 'F';  $S.GradeColor = '#F43F5E' }
        elseif ($worst -lt 5.0 -and $lossPct -eq 0) { $S.Grade = 'A+'; $S.GradeColor = '#10B981' }
        elseif ($worst -lt 15.0)    { $S.Grade = 'A';  $S.GradeColor = '#34D399' }
        elseif ($worst -lt 30.0)    { $S.Grade = 'B';  $S.GradeColor = '#22D3EE' }
        elseif ($worst -lt 60.0)    { $S.Grade = 'C';  $S.GradeColor = '#F59E0B' }
        elseif ($worst -lt 120.0)   { $S.Grade = 'D';  $S.GradeColor = '#FB923C' }
        else                        { $S.Grade = 'F';  $S.GradeColor = '#F43F5E' }

        $notes = New-Object System.Collections.Generic.List[string]
        if ($uGwStats -and $uIspStats -and $uGwStats.Spread95 -lt 1.0 -and $uIspStats.Spread95 -ge 1.4 -and $uIspStats.Spread95 -le 3.5) {
            $notes.Add(("PON DBA detected (LAN {0:F2} ms -> ISP Hop {1:F2} ms spread: normal ~1-2 ms optical fiber scheduling)." -f $uGwStats.Spread95, $uIspStats.Spread95))
        }
        if ($dlP95Bloat -gt 12 -and $dlGwStats -and $uGwStats -and ($dlGwStats.P95 - $uGwStats.P95) -lt 3) {
            if ($S.LinkSpeed -match '2\.5 Gbps|5 Gbps|10 Gbps' -and $S.DlMbps -gt 950 -and $S.DlMbps -lt 1300) {
                $notes.Add(("Download bloat (+{0:F0} ms P95) is inside ISP BNG! Try '1G / 2.5G Toggle' to bypass ISP BNG." -f $dlP95Bloat))
            } else {
                $notes.Add(("Download bloat (+{0:F0} ms P95) is inside your ISP/router - an OpenWrt CAKE SQM router fixes it permanently." -f $dlP95Bloat))
            }
        }
        if ($ulGwStats -and $uGwStats -and ($ulGwStats.Med - $uGwStats.Med) -gt 8) {
            $notes.Add(("Upload bloat (+{0:F1} ms to Router) is inside your PC TX queue - try 'Safe BBRv2 + Pacing'." -f ($ulGwStats.Med - $uGwStats.Med)))
        }
        if ($notes.Count -eq 0) {
            $notes.Add(("Clean result! Grade {0}: Unloaded {1:F1} ms, DL +{2:F1} ms @ {3:F0} Mbps, UL +{4:F1} ms @ {5:F0} Mbps, Loss {6:F1}%." -f $S.Grade, $uTargetStats.Med, $dlBloat, $S.DlMbps, $ulBloat, $S.UlMbps, $lossPct))
        }
        $S.Verdict = ($notes -join ' ')
        $S.Phase   = "${runTag}COMPLETE - Grade $($S.Grade)"
        $S.Footer  = "${runTag}Finished against $($S.TargetName)."
        if ($S.LoopEnabled -and -not $S.Cancel) {
            $S.Footer = "${runTag}Grade $($S.Grade) - starting next continuous loop pass in 2s..."
            for ($w = 0; $w -lt 20; $w++) { if ($S.Cancel -or -not $S.LoopEnabled) { break }; Start-Sleep -Milliseconds 100 }
        }
        } while ($S.LoopEnabled -and -not $S.Cancel)
        $S.Running = $false
        $S.Mode    = 'IDLE'
    }

    # --- Live Continuous Monitor Worker (60 Hz Ping / Jitter / Packet Loss) ---
    $liveMonBlock = {
        param($S)
        $S.Running = $true
        $S.Mode    = 'MONITOR'
        $S.Cancel  = $false
        $S.Phase   = 'LIVE MONITOR (60 Hz)'
        $S.Sent    = 0; $S.Lost = 0
        [void]$S.PingHistory.Clear(); [void]$S.JitterHistory.Clear()

        $target = $S.TargetIp
        $ping   = New-Object System.Net.NetworkInformation.Ping
        $sw     = New-Object System.Diagnostics.Stopwatch
        $frameSw = New-Object System.Diagnostics.Stopwatch
        $buf    = New-Object byte[] 32
        $opts   = New-Object System.Net.NetworkInformation.PingOptions(64, $true)
        $window = New-Object System.Collections.Generic.List[double]
        $prevMs = -1.0; $rfc = 0.0

        $S.Footer = "Live 60Hz monitoring $target (smooth line telemetry). Click 'Stop' anytime."
        while (-not $S.Cancel) {
            $frameSw.Restart()
            $S.Sent++
            try {
                $sw.Restart(); $rep = $ping.Send($target, 500, $buf, $opts); $sw.Stop()
                if ($rep.Status -eq 'Success') {
                    $ms = $sw.Elapsed.TotalMilliseconds
                    $window.Add($ms)
                    while ($window.Count -gt 180) { $window.RemoveAt(0) }
                    $jit = if ($prevMs -ge 0) { [Math]::Abs($ms - $prevMs) } else { 0.0 }
                    if ($prevMs -ge 0) { $rfc = $rfc + ($jit - $rfc) / 16.0 }
                    $prevMs = $ms
                    $S.LivePing = $ms; $S.RfcJit = $rfc
                    [void]$S.PingHistory.Add($ms); [void]$S.JitterHistory.Add($jit)
                    while ($S.PingHistory.Count -gt 180)   { $S.PingHistory.RemoveAt(0) }
                    while ($S.JitterHistory.Count -gt 180) { $S.JitterHistory.RemoveAt(0) }
                    if ($window.Count -ge 2) {
                        $sr = $window.ToArray() | Sort-Object; $n = $sr.Count
                        $diffs = for ($i=1;$i -lt $window.Count;$i++) { [Math]::Abs($window[$i] - $window[$i-1]) }
                        $S.AvgJit  = ($diffs | Measure-Object -Average).Average
                        $S.MinPing = $sr[0]
                        $S.MedPing = $sr[[int]($n*0.5)]
                        $S.P95Ping = $sr[[int]([Math]::Min($n-1,$n*0.95))]
                        $S.Hop3Text = ("{0:F1} ms (Jit {1:F2})" -f $S.MedPing, $S.AvgJit)
                    }
                } else { $S.Lost++ }
            } catch { $S.Lost++ }
            $remainMs = [int](16 - $frameSw.Elapsed.TotalMilliseconds)
            if ($remainMs -gt 1) { Start-Sleep -Milliseconds $remainMs }
        }
        $S.Phase   = 'IDLE - Monitor stopped'
        $S.Running = $false
        $S.Mode    = 'IDLE'
    }

    # --- Wire up UI Buttons ---
    $ctl.BtnScanServers.Add_Click({
        if ($state.Running) { return }
        $state.ServersReady = $false
        $null = & $startBgTask $scanServersBlock @($state)
    })

    $ctl.LstServers.Add_SelectionChanged({
        $idx = $ctl.LstServers.SelectedIndex
        if ($idx -ge 0 -and $idx -lt $state.ServersList.Count) {
            $sel = $state.ServersList[$idx]
            $state.TargetIp   = $sel.IP
            $state.TargetName = "$($sel.Name) ($($sel.IP))"
            $state.Footer     = "Selected target: $($state.TargetName)"
        }
    })

    $ctl.BtnUseCustom.Add_Click({
        $ip = $ctl.TxtCustomIp.Text.Trim()
        if ($ip) {
            $state.TargetIp   = $ip
            $state.TargetName = "Custom ($ip)"
            $state.Footer     = "Target switched to custom host: $ip"
        }
    })

    $ctl.BtnFullTest.Add_Click({
        if ($state.Running) {
            $state.Cancel = $true
            $state.Footer = 'Stopping active test...'
        } else {
            $state.ActiveWorker = & $startBgTask $fullTestBlock @($state)
        }
    })

    $ctl.BtnLiveMon.Add_Click({
        if ($state.Running) {
            $state.Cancel = $true
            $state.Footer = 'Stopping live monitor...'
        } else {
            $state.ActiveWorker = & $startBgTask $liveMonBlock @($state)
        }
    })

    $ctl.ChkLoopTest.Add_Checked({   $state.LoopEnabled = $true })
    $ctl.ChkLoopTest.Add_Unchecked({ $state.LoopEnabled = $false })

    $ctl.BtnOneClick.Add_Click({
        if ($state.Running) { return }
        $state.Footer = 'Running 1-Click Optimize (Low-Jitter NIC + TX=512 + Safe BBRv2 + Pacing)...'
        $res = Invoke-OneClickOptimizeAction
        $state.Footer = $res; $state.Verdict = $res
        $nic = Get-ActiveEthernetAdapter
        if ($nic) { $state.NicText = "$($nic.Name) ($($nic.LinkSpeed))"; $state.LinkSpeed = [string]$nic.LinkSpeed }
    })

    $ctl.BtnToggle1G.Add_Click({
        if ($state.Running) { return }
        $state.Footer = 'Toggling Ethernet link speed (~3s reconnect)...'
        $res = Invoke-ToggleLinkSpeedAction
        $state.Footer = $res; $state.Verdict = $res
        $nic = Get-ActiveEthernetAdapter
        if ($nic) { $state.NicText = "$($nic.Name) ($($nic.LinkSpeed))"; $state.LinkSpeed = [string]$nic.LinkSpeed }
    })

    $ctl.BtnRevert.Add_Click({
        if ($state.Running) { return }
        $state.Footer = 'Restoring baseline backup...'
        $res = Invoke-FactoryRevertAction
        $state.Footer = $res; $state.Verdict = $res
        $nic = Get-ActiveEthernetAdapter
        if ($nic) { $state.NicText = "$($nic.Name) ($($nic.LinkSpeed))"; $state.LinkSpeed = [string]$nic.LinkSpeed }
    })

    # --- Pre-allocate Smooth 60Hz Cloudflare-Style Chart Visuals (Zero GC Churn) ---
    $canvas = $ctl.ChartCanvas
    $gridLines = @(); $gridLabels = @()
    for ($g = 0; $g -le 4; $g++) {
        $ln = New-Object Windows.Shapes.Line
        $ln.Stroke = $brushConv.ConvertFrom('#1C2B47'); $ln.StrokeThickness = 1
        $dash = New-Object Windows.Media.DoubleCollection
        [void]$dash.Add(3.0); [void]$dash.Add(4.0)
        $ln.StrokeDashArray = $dash
        [void]$canvas.Children.Add($ln)
        $gridLines += $ln

        $lbl = New-Object Windows.Controls.TextBlock
        $lbl.FontSize = 9.5; $lbl.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
        $lbl.Foreground = $brushConv.ConvertFrom('#64748B')
        [void]$canvas.Children.Add($lbl)
        $gridLabels += $lbl
    }

    # Subtle vertical gradient fills under Ping & Jitter lines
    $pingFillBrush = New-Object Windows.Media.LinearGradientBrush
    $pingFillBrush.StartPoint = New-Object Windows.Point(0, 0); $pingFillBrush.EndPoint = New-Object Windows.Point(0, 1)
    [void]$pingFillBrush.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(62, 56, 189, 248), 0.0)))
    [void]$pingFillBrush.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(0,  56, 189, 248), 1.0)))

    $jitFillBrush = New-Object Windows.Media.LinearGradientBrush
    $jitFillBrush.StartPoint = New-Object Windows.Point(0, 0); $jitFillBrush.EndPoint = New-Object Windows.Point(0, 1)
    [void]$jitFillBrush.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(42, 251, 146, 60), 0.0)))
    [void]$jitFillBrush.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(0,  251, 146, 60), 1.0)))

    $pingArea = New-Object Windows.Shapes.Polygon;  $pingArea.Fill = $pingFillBrush
    $jitArea  = New-Object Windows.Shapes.Polygon;  $jitArea.Fill  = $jitFillBrush
    $jitLine  = New-Object Windows.Shapes.Polyline; $jitLine.Stroke  = $brushConv.ConvertFrom('#FB923C'); $jitLine.StrokeThickness  = 1.9; $jitLine.StrokeLineJoin  = 'Round'
    $pingLine = New-Object Windows.Shapes.Polyline; $pingLine.Stroke = $brushConv.ConvertFrom('#38BDF8'); $pingLine.StrokeThickness = 2.4; $pingLine.StrokeLineJoin = 'Round'

    $pingDot = New-Object Windows.Shapes.Ellipse; $pingDot.Width = 7; $pingDot.Height = 7; $pingDot.Fill = $brushConv.ConvertFrom('#38BDF8'); $pingDot.Visibility = 'Collapsed'
    $jitDot  = New-Object Windows.Shapes.Ellipse; $jitDot.Width  = 6; $jitDot.Height  = 6; $jitDot.Fill  = $brushConv.ConvertFrom('#FB923C'); $jitDot.Visibility  = 'Collapsed'

    foreach ($el in @($pingArea, $jitArea, $jitLine, $pingLine, $jitDot, $pingDot)) { [void]$canvas.Children.Add($el) }

    # --- 60Hz (16ms) WPF DispatcherTimer: Smooth Live Redraw Engine ---
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(16)
    $serversPopulated = $false
    $dispDl = 0.0; $dispUl = 0.0; $smoothYMax = 20.0

    $timer.Add_Tick({
        $ctl.TxtPublicIp.Text = $state.PublicIp
        $ctl.TxtIsp.Text      = $state.Isp
        $ctl.TxtEdge.Text     = $state.Edge
        $ctl.TxtNic.Text      = $state.NicText

        if ($state.Gateway) { $ctl.LblHop1.Text = "ROUTER ($($state.Gateway))" }
        if ($state.IspHop)  { $ctl.LblHop2.Text = "ISP HOP ($($state.IspHop))" }
        $ctl.TxtHop1.Text = $state.Hop1Text
        $ctl.TxtHop2.Text = $state.Hop2Text
        $ctl.TxtHop3.Text = $state.Hop3Text

        # Populate ranked servers list once scan completes
        if ($state.ServersReady -and -not $serversPopulated) {
            $ctl.LstServers.Items.Clear()
            $rank = 1
            foreach ($srv in $state.ServersList) {
                $prefix = if ($rank -eq 1) { '* ' } else { '  ' }
                [void]$ctl.LstServers.Items.Add(("{0}{1,5:F1} ms  {2}" -f $prefix, $srv.PingMs, $srv.Name))
                $rank++
            }
            if ($ctl.LstServers.Items.Count -gt 0) { $ctl.LstServers.SelectedIndex = 0 }
            $serversPopulated = $true
        } elseif (-not $state.ServersReady) {
            $serversPopulated = $false
        }

        # Smooth 60Hz interpolated speed readouts
        $dispDl = $dispDl + ($state.DlMbps - $dispDl) * 0.22
        $dispUl = $dispUl + ($state.UlMbps - $dispUl) * 0.22
        if ([Math]::Abs($dispDl) -lt 0.05) { $dispDl = 0.0 }
        if ([Math]::Abs($dispUl) -lt 0.05) { $dispUl = 0.0 }
        $ctl.TxtDlMbps.Text  = ("{0:F1}" -f $dispDl)
        $ctl.BarDl.Value     = [Math]::Min(1200, [Math]::Max(0, $dispDl))
        $ctl.TxtDlBloat.Text = $state.DlBloatText
        $ctl.TxtUlMbps.Text  = ("{0:F1}" -f $dispUl)
        $ctl.BarUl.Value     = [Math]::Min(1200, [Math]::Max(0, $dispUl))
        $ctl.TxtUlBloat.Text = $state.UlBloatText

        # Ping & Jitter card
        if ($null -ne $state.LivePing) {
            $ctl.TxtLivePing.Text = ("{0:F1}" -f $state.LivePing)
        }
        if ($null -ne $state.AvgJit) {
            $ctl.TxtLiveJitter.Text = ("Jitter: {0:F2} ms  |  RFC: {1:F2} ms" -f $state.AvgJit, $state.RfcJit)
            $ctl.TxtPingRange.Text  = ("Min/Med/P95: {0:F1} / {1:F1} / {2:F1} ms" -f $state.MinPing, $state.MedPing, $state.P95Ping)
        }

        # Loss & Phase card
        $lossPct = if ($state.Sent -gt 0) { ($state.Lost * 100.0) / $state.Sent } else { 0.0 }
        $ctl.TxtLossPct.Text    = ("{0:F1}%" -f $lossPct)
        $ctl.TxtLossPct.Foreground = $brushConv.ConvertFrom($(if ($lossPct -gt 0) { '#F43F5E' } else { '#10B981' }))
        $ctl.TxtLossCounts.Text = "  ($($state.Lost) / $($state.Sent))"
        $ctl.TxtPhase.Text      = $state.Phase
        $ctl.TxtTargetLabel.Text = "Target: $($state.TargetName)"

        # Grade Badge
        $ctl.TxtGrade.Text        = $state.Grade
        $ctl.TxtGrade.Foreground  = $brushConv.ConvertFrom($state.GradeColor)
        $ctl.GradeBox.BorderBrush = $brushConv.ConvertFrom($state.GradeColor)

        # Verdict & Footer
        $ctl.TxtVerdict.Text   = $state.Verdict
        $ctl.TxtFooterLog.Text = $state.Footer

        # Button labels
        if ($state.Running) {
            $ctl.BtnFullTest.Content   = if ($state.Mode -eq 'FULL') { 'Stop Test' } else { 'Start Full Test' }
            $ctl.BtnLiveMon.Content    = if ($state.Mode -eq 'MONITOR') { 'Stop Monitor' } else { 'Live 60Hz Monitor' }
            $ctl.BtnOneClick.IsEnabled = $false
            $ctl.BtnToggle1G.IsEnabled = $false
            $ctl.BtnRevert.IsEnabled   = $false
        } else {
            $ctl.BtnFullTest.Content   = 'Start Full Test'
            $ctl.BtnLiveMon.Content    = 'Live 60Hz Monitor'
            $ctl.BtnOneClick.IsEnabled = $true
            $ctl.BtnToggle1G.IsEnabled = $true
            $ctl.BtnRevert.IsEnabled   = $true
        }

        # --- Redraw 60Hz Smooth Line + Gradient Area Telemetry ---
        $w = $canvas.ActualWidth; $h = $canvas.ActualHeight
        if ($w -gt 40 -and $h -gt 40) {
            $pings = @($state.PingHistory.ToArray())
            $jits  = @($state.JitterHistory.ToArray())

            $peak = 16.0
            foreach ($v in $pings) { if ($v -gt $peak) { $peak = $v } }
            foreach ($v in $jits)  { if ($v -gt $peak) { $peak = $v } }
            $targetYMax = [Math]::Ceiling(($peak * 1.15) / 5.0) * 5.0
            $smoothYMax = $smoothYMax + ($targetYMax - $smoothYMax) * 0.15
            $yMax = [Math]::Max(10.0, $smoothYMax)
            $ctl.TxtChartScale.Text = "Scale: 0-$([int][Math]::Round($yMax)) ms"

            $padL = 44.0; $padR = 12.0; $padT = 10.0; $padB = 10.0
            $plotW = [Math]::Max(10.0, $w - $padL - $padR)
            $plotH = [Math]::Max(10.0, $h - $padT - $padB)
            $baseY = $padT + $plotH

            for ($g = 0; $g -le 4; $g++) {
                $y = $baseY - ($g / 4.0) * $plotH
                $gridLines[$g].X1 = $padL; $gridLines[$g].X2 = $w - $padR
                $gridLines[$g].Y1 = $y;    $gridLines[$g].Y2 = $y
                $gridLabels[$g].Text = ("{0,3}ms" -f [int][Math]::Round($yMax * $g / 4.0))
                [Windows.Controls.Canvas]::SetLeft($gridLabels[$g], 4)
                [Windows.Controls.Canvas]::SetTop($gridLabels[$g], $y - 7)
            }

            if ($pings.Count -ge 2) {
                $stepX = $plotW / 179.0
                $pLinePts = New-Object Windows.Media.PointCollection
                $pAreaPts = New-Object Windows.Media.PointCollection
                $jLinePts = New-Object Windows.Media.PointCollection
                $jAreaPts = New-Object Windows.Media.PointCollection

                $pAreaPts.Add((New-Object Windows.Point($padL, $baseY)))
                $jAreaPts.Add((New-Object Windows.Point($padL, $baseY)))
                $lastX = $padL; $lastPy = $baseY; $lastJy = $baseY

                for ($i = 0; $i -lt $pings.Count; $i++) {
                    $x  = $padL + ($i * $stepX)
                    $pv = [Math]::Min($yMax, [Math]::Max(0.0, [double]$pings[$i]))
                    $py = $baseY - (($pv / $yMax) * $plotH)
                    $ptP = New-Object Windows.Point($x, $py)
                    $pLinePts.Add($ptP); $pAreaPts.Add($ptP)

                    $jv = if ($i -lt $jits.Count) { [Math]::Min($yMax, [Math]::Max(0.0, [double]$jits[$i])) } else { 0.0 }
                    $jy = $baseY - (($jv / $yMax) * $plotH)
                    $ptJ = New-Object Windows.Point($x, $jy)
                    $jLinePts.Add($ptJ); $jAreaPts.Add($ptJ)
                    $lastX = $x; $lastPy = $py; $lastJy = $jy
                }
                $pAreaPts.Add((New-Object Windows.Point($lastX, $baseY)))
                $jAreaPts.Add((New-Object Windows.Point($lastX, $baseY)))

                $pingLine.Points = $pLinePts; $pingArea.Points = $pAreaPts
                $jitLine.Points  = $jLinePts; $jitArea.Points  = $jAreaPts

                $pingDot.Visibility = 'Visible'; $jitDot.Visibility = 'Visible'
                [Windows.Controls.Canvas]::SetLeft($pingDot, $lastX - 3.5); [Windows.Controls.Canvas]::SetTop($pingDot, $lastPy - 3.5)
                [Windows.Controls.Canvas]::SetLeft($jitDot,  $lastX - 3.0); [Windows.Controls.Canvas]::SetTop($jitDot,  $lastJy - 3.0)
            } else {
                $pingLine.Points = New-Object Windows.Media.PointCollection
                $pingArea.Points = New-Object Windows.Media.PointCollection
                $jitLine.Points  = New-Object Windows.Media.PointCollection
                $jitArea.Points  = New-Object Windows.Media.PointCollection
                $pingDot.Visibility = 'Collapsed'; $jitDot.Visibility = 'Collapsed'
            }
        }
    })

    $win.Add_Closing({
        $state.Cancel = $true
        $timer.Stop()
    })

    if ($TestGuiLoad) {
        Write-Host "WPF Full Init (XAML + Controls + 60Hz Chart Objects): PASS!"
        $win.Close()
        return
    }

    # Start background server discovery & UI refresh timer immediately
    $null = & $startBgTask $scanServersBlock @($state)
    $timer.Start()
    $null = $win.ShowDialog()
}

#endregion

#region --- Headless / CLI Fallback ---

function Show-CliAudit {
    $nic = Get-ActiveEthernetAdapter
    Write-Host "`n=== WinJitterLab v$($script:Version) System Audit ===" -ForegroundColor Cyan
    if ($nic) {
        Write-Host ("  NIC          : {0} ({1} | {2})" -f $nic.Name, $nic.InterfaceDescription, $nic.LinkSpeed)
        $pacer = Get-NetAdapterBinding -Name $nic.Name -ComponentID 'ms_pacer' -ErrorAction SilentlyContinue
        Write-Host ("  ms_pacer QoS : {0}" -f $(if ($pacer) { $pacer.Enabled } else { 'N/A' }))
        Get-NetAdapterAdvancedProperty -Name $nic.Name -ErrorAction SilentlyContinue | Where-Object {
            $_.RegistryKeyword -in '*SpeedDuplex','*TransmitBuffers','*ReceiveBuffers','*InterruptModeration','*FlowControl','*EEE','*LsoV2IPv4','*RscIPv4'
        } | Format-Table DisplayName, DisplayValue -AutoSize | Out-String | Write-Host
    }
    Get-NetTCPSetting | Where-Object { $_.SettingName -in 'Internet','InternetCustom' } |
        Format-Table SettingName, CongestionProvider, AutoTuningLevelLocal, EcnCapability -AutoSize | Out-String | Write-Host
    netsh int tcp show global | Select-String 'Pacing|Auto-Tuning|ECN' | ForEach-Object { Write-Host "  $_" }
}

if ($AuditOnly) { Show-CliAudit; return }
if ($Revert)    { Write-Host (Invoke-FactoryRevertAction); return }
if ($CLI -or $DiagnosticOnly) {
    Show-CliAudit
    Write-Host "`nTip: Run without -CLI to launch the full visual live dashboard!" -ForegroundColor Cyan
    return
}

# Default: Launch Visual Dark-Mode WPF Panel
Start-WinJitterLabGui
#endregion
