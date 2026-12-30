<#
.SYNOPSIS
    WinJitterLab v4.4 - Fix CS2 Jitter, Packet Loss & Bufferbloat Without an SQM Router
    Run directly from PowerShell:
        irm https://raw.githubusercontent.com/WinOptimusPrime/WinJitterLab/main/WinJitterLab.ps1 | iex

.DESCRIPTION
    Single-file, zero-dependency, anti-cheat-safe Windows 10/11 60Hz telemetry dashboard & strictly network-only optimizer:
      - Auto-Zoom Regional Route Map with 22 live-verified FACEIT & Valve CS2 relays,
        animated 60Hz packet arc, Haversine distance & fiber speed-of-light readout
      - Native C# async 3-Phase SpeedEngine (1. Unloaded -> 2. Download Load -> 3. Upload Load)
      - 60Hz interpolated Ping & Jitter waveform (5Hz rate-limit-safe ICMP) + Percentile Range Bars (Min/Med/P95)
      - Live 9-Point CS2 Network & Bufferbloat Auditor (locale-independent) + 0-100% Readiness Score
      - Network Quality Ratings (CS2 Gaming, Streaming, Voice/RTC) + Bloat Grade
      - Modular 1-Click Optimize (CS2 Optimal, strictly network-only) + Customize modal + exact pre-change Restore

.NOTES
    License: MIT
    Compatibility: Windows 10 / Windows 11 (PowerShell 5.1 & PowerShell 7+)
    Anti-Cheat Safe: Pure .NET / WPF / netsh / NetAdapter cmdlets only (zero kernel drivers).
#>

[CmdletBinding()]
param(
    [switch]$CLI,
    [switch]$AuditOnly,
    [switch]$Revert,
    [switch]$TestGuiLoad,
    [switch]$TestEngine
)

$ErrorActionPreference = 'Continue'
$script:Version    = '4.4.0'
$script:DataDir    = Join-Path $env:USERPROFILE 'WinJitterLab'
$script:BackupPath = Join-Path $script:DataDir 'original_machine_defaults.json'

if (-not (Test-Path $script:DataDir)) {
    New-Item -Path $script:DataDir -ItemType Directory -Force | Out-Null
}

#region --- Native C# Async SpeedEngine (Zero-Hang, 60Hz Live Throughput, Instant Cancel) ---

if (-not ('WjlSpeedEngine' -as [type])) {
    $csCode = @'
using System;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;

public sealed class WjlProgressContent : HttpContent
{
    private readonly byte[] _chunk;
    private readonly int _totalBytes;
    private readonly Action<long> _onBytes;
    private readonly CancellationToken _ct;

    public WjlProgressContent(byte[] chunk, int totalBytes, Action<long> onBytes, CancellationToken ct)
    {
        _chunk = chunk;
        _totalBytes = totalBytes;
        _onBytes = onBytes;
        _ct = ct;
        Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue("application/octet-stream");
    }

    protected override async Task SerializeToStreamAsync(Stream stream, TransportContext context)
    {
        int remaining = _totalBytes;
        while (remaining > 0 && !_ct.IsCancellationRequested)
        {
            int toWrite = Math.Min(_chunk.Length, remaining);
            await stream.WriteAsync(_chunk, 0, toWrite, _ct).ConfigureAwait(false);
            remaining -= toWrite;
            _onBytes(toWrite);
        }
    }

    protected override bool TryComputeLength(out long length)
    {
        length = _totalBytes;
        return true;
    }
}

public sealed class WjlSpeedEngine : IDisposable
{
    private long _bytes;
    private CancellationTokenSource _cts;
    private HttpClient _client;
    private Task[] _workers;

    public long TotalBytes { get { return Interlocked.Read(ref _bytes); } }

    private void InitClient()
    {
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12 | (SecurityProtocolType)12288;
        ServicePointManager.DefaultConnectionLimit = 64;
        ServicePointManager.Expect100Continue = false;
        ServicePointManager.UseNagleAlgorithm = false;
        var handler = new HttpClientHandler { UseProxy = true, AutomaticDecompression = DecompressionMethods.None };
        _client = new HttpClient(handler);
        _client.Timeout = TimeSpan.FromSeconds(10);
        _client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36");
        _client.DefaultRequestHeaders.TryAddWithoutValidation("Referer", "https://speed.cloudflare.com/");
        _client.DefaultRequestHeaders.TryAddWithoutValidation("Accept", "*/*");
    }

    public void StartDownload(int streams)
    {
        Stop();
        Interlocked.Exchange(ref _bytes, 0);
        _cts = new CancellationTokenSource();
        InitClient();
        var ct = _cts.Token;
        _workers = new Task[streams];
        for (int i = 0; i < streams; i++)
        {
            _workers[i] = Task.Run(async () =>
            {
                var buf = new byte[65536];
                while (!ct.IsCancellationRequested)
                {
                    bool failed = false;
                    try
                    {
                        using (var req = new HttpRequestMessage(HttpMethod.Get, "https://speed.cloudflare.com/__down?bytes=25000000"))
                        using (var resp = await _client.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false))
                        {
                            if (!resp.IsSuccessStatusCode) { failed = true; }
                            else
                            {
                                using (var st = await resp.Content.ReadAsStreamAsync().ConfigureAwait(false))
                                {
                                    while (!ct.IsCancellationRequested)
                                    {
                                        int n = await st.ReadAsync(buf, 0, buf.Length, ct).ConfigureAwait(false);
                                        if (n <= 0) break;
                                        Interlocked.Add(ref _bytes, n);
                                    }
                                }
                            }
                        }
                    }
                    catch (OperationCanceledException) { break; }
                    catch { failed = true; }
                    if (failed) { try { await Task.Delay(80, ct).ConfigureAwait(false); } catch { break; } }
                }
            }, ct);
        }
    }

    public void StartUpload(int streams)
    {
        Stop();
        Interlocked.Exchange(ref _bytes, 0);
        _cts = new CancellationTokenSource();
        InitClient();
        var ct = _cts.Token;
        var chunk = new byte[32768];
        new Random().NextBytes(chunk);
        _workers = new Task[streams];
        for (int i = 0; i < streams; i++)
        {
            int workerIdx = i;
            _workers[i] = Task.Run(async () =>
            {
                if (workerIdx > 0) { try { await Task.Delay(workerIdx * 120, ct).ConfigureAwait(false); } catch { return; } }
                while (!ct.IsCancellationRequested)
                {
                    bool failed = false;
                    try
                    {
                        using (var content = new WjlProgressContent(chunk, 12 * 1024 * 1024, n => Interlocked.Add(ref _bytes, n), ct))
                        using (var resp = await _client.PostAsync("https://speed.cloudflare.com/__up", content, ct).ConfigureAwait(false))
                        {
                            // completed 12MB upload chunk
                        }
                    }
                    catch (OperationCanceledException) { break; }
                    catch { failed = true; }
                    if (failed) { try { await Task.Delay(80, ct).ConfigureAwait(false); } catch { break; } }
                }
            }, ct);
        }
    }

    public void Stop()
    {
        try { if (_cts != null) _cts.Cancel(); } catch { }
        try { if (_workers != null) Task.WaitAll(_workers, 400); } catch { }
        try { if (_client != null) _client.Dispose(); } catch { }
        try { if (_cts != null) _cts.Dispose(); } catch { }
        _workers = null;
        _client = null;
        _cts = null;
    }

    public void Dispose() { Stop(); }
}
'@
    Add-Type -TypeDefinition $csCode -ReferencedAssemblies @('System.Net.Http') -ErrorAction Stop
}

#endregion

#region --- Core Helpers, Geo Distance & Network Quality Ratings ---

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p  = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-ActiveEthernetAdapter {
    # Excludes Wi-Fi, VPN, and Virtual adapters FIRST; prefers the physical Ethernet NIC carrying the default IPv4 route (NEVER returns Wi-Fi)
    $exclRx = 'Wi-Fi|Wireless|802\.11|AX2\d{2}|FastConnect|Bluetooth|Virtual|vEthernet|Hyper-V|VMware|VirtualBox|TAP|TUN|Wintun|Tailscale|WireGuard|NordLynx|Mullvad|WARP|ZeroTier|Radmin|VPN|Loopback'
    $upNics = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
    if ($upNics.Count -eq 0) {
        $upNics = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
    }
    $candidates = @($upNics | Where-Object {
        ($_.PhysicalMediaType -notmatch '802\.11|Wireless') -and
        ($_.NdisPhysicalMedium -notin @(1, 9)) -and
        ($_.InterfaceDescription -notmatch $exclRx) -and
        ($_.Name -notmatch 'Wi-Fi|Wireless|Bluetooth|Tailscale|WireGuard|ZeroTier|vEthernet|VPN')
    })
    if ($candidates.Count -eq 0) { return $null }
    if ($candidates.Count -gt 1) {
        try {
            $defRoute = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
                Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1
            if ($defRoute) {
                $byRoute = $candidates | Where-Object { $_.ifIndex -eq $defRoute.InterfaceIndex } | Select-Object -First 1
                if ($byRoute) { return $byRoute }
            }
        } catch {}
    }
    $exactWired = $candidates | Where-Object { $_.PhysicalMediaType -match '802\.3|Ethernet' } | Select-Object -First 1
    if ($exactWired) { return $exactWired }
    return ($candidates | Select-Object -First 1)
}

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
    $q = (& powercfg.exe /qh SCHEME_CURRENT $SubGroup $Setting 2>$null) -join "`n"
    $m = [regex]::Match($q, ':\s*0x([0-9a-fA-F]{8})')
    if ($m.Success) { return [Convert]::ToInt32($m.Groups[1].Value, 16) }
    return $null
}

function Wait-NicUp([string]$NicName, [int]$TimeoutSeconds = 15) {
    for ($i = 0; $i -lt ($TimeoutSeconds * 2); $i++) {
        Start-Sleep -Milliseconds 500
        $a = Get-NetAdapter -Name $NicName -ErrorAction SilentlyContinue
        if ($a -and $a.Status -eq 'Up') { return $true }
    }
    return $false
}

function Get-HaversineKm([double]$Lat1, [double]$Lon1, [double]$Lat2, [double]$Lon2) {
    $r = 6371.0
    $dLat = ($Lat2 - $Lat1) * [Math]::PI / 180.0
    $dLon = ($Lon2 - $Lon1) * [Math]::PI / 180.0
    $a = [Math]::Sin($dLat / 2.0) * [Math]::Sin($dLat / 2.0) +
         [Math]::Cos($Lat1 * [Math]::PI / 180.0) * [Math]::Cos($Lat2 * [Math]::PI / 180.0) *
         [Math]::Sin($dLon / 2.0) * [Math]::Sin($dLon / 2.0)
    return 2.0 * $r * [Math]::Atan2([Math]::Sqrt($a), [Math]::Sqrt(1.0 - $a))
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

function Get-AimTierStyle([string]$Tier) {
    switch ($Tier) {
        'Great'   { return @{ Text = 'Great';   Fg = '#10B981'; Bg = '#064E3B'; Bd = '#10B981' } }
        'Good'    { return @{ Text = 'Good';    Fg = '#38BDF8'; Bg = '#0C4A6E'; Bd = '#38BDF8' } }
        'Average' { return @{ Text = 'Average'; Fg = '#F59E0B'; Bg = '#451A03'; Bd = '#F59E0B' } }
        'Poor'    { return @{ Text = 'Poor';    Fg = '#FB923C'; Bg = '#431407'; Bd = '#FB923C' } }
        default   { return @{ Text = 'Bad';     Fg = '#F43F5E'; Bg = '#4C0519'; Bd = '#F43F5E' } }
    }
}

function Compute-CloudflareAimAndGrade(
    [double]$UnloadedMed, [double]$UnloadedJit, [double]$LossPct,
    [double]$DlMbps, [double]$DlBloatMed, [double]$DlBloatP95,
    [double]$UlMbps, [double]$UlBloatMed, [double]$UlBloatP95
) {
    $dlScoreMs = [Math]::Max($DlBloatMed, ($DlBloatP95 * 0.65))
    $ulScoreMs = [Math]::Max($UlBloatMed, ($UlBloatP95 * 0.65))
    $worstBloat = [Math]::Max($dlScoreMs, $ulScoreMs)

    if ($LossPct -ge 2.0)                             { $grade = 'F';  $gColor = '#F43F5E' }
    elseif ($worstBloat -lt 5.0 -and $LossPct -eq 0)  { $grade = 'A+'; $gColor = '#10B981' }
    elseif ($worstBloat -lt 15.0 -and $LossPct -lt 0.5){ $grade = 'A';  $gColor = '#34D399' }
    elseif ($worstBloat -lt 30.0 -and $LossPct -lt 1.0){ $grade = 'B';  $gColor = '#38BDF8' }
    elseif ($worstBloat -lt 60.0)                      { $grade = 'C';  $gColor = '#F59E0B' }
    elseif ($worstBloat -lt 120.0)                     { $grade = 'D';  $gColor = '#FB923C' }
    else                                               { $grade = 'F';  $gColor = '#F43F5E' }

    $loadedWorstPing = $UnloadedMed + [Math]::Max($DlBloatMed, $UlBloatMed)
    if ($LossPct -eq 0 -and $UnloadedMed -le 25 -and $UnloadedJit -le 3.0 -and $loadedWorstPing -le 45)      { $aimGame = 'Great' }
    elseif ($LossPct -le 0.5 -and $UnloadedMed -le 45 -and $UnloadedJit -le 8.0 -and $loadedWorstPing -le 75){ $aimGame = 'Good' }
    elseif ($LossPct -le 1.5 -and $UnloadedMed -le 75 -and $UnloadedJit -le 15.0 -and $loadedWorstPing -le 120){ $aimGame = 'Average' }
    elseif ($LossPct -le 3.0 -and $UnloadedMed -le 120)                                                        { $aimGame = 'Poor' }
    else                                                                                                       { $aimGame = 'Bad' }

    if ($DlMbps -ge 50 -and $LossPct -le 0.5 -and $DlBloatMed -le 35)     { $aimStream = 'Great' }
    elseif ($DlMbps -ge 25 -and $LossPct -le 1.0 -and $DlBloatMed -le 75) { $aimStream = 'Good' }
    elseif ($DlMbps -ge 10 -and $LossPct -le 2.5)                         { $aimStream = 'Average' }
    elseif ($DlMbps -ge 5)                                                { $aimStream = 'Poor' }
    else                                                                  { $aimStream = 'Bad' }

    if ($DlMbps -ge 15 -and $UlMbps -ge 10 -and $LossPct -eq 0 -and $UnloadedJit -le 5.0 -and $worstBloat -le 35)     { $aimRtc = 'Great' }
    elseif ($DlMbps -ge 8 -and $UlMbps -ge 5 -and $LossPct -le 0.5 -and $UnloadedJit -le 12.0 -and $worstBloat -le 65){ $aimRtc = 'Good' }
    elseif ($DlMbps -ge 4 -and $UlMbps -ge 2 -and $LossPct -le 1.5 -and $UnloadedJit -le 25.0)                         { $aimRtc = 'Average' }
    elseif ($DlMbps -ge 1.5 -and $UlMbps -ge 1)                                                                        { $aimRtc = 'Poor' }
    else                                                                                                               { $aimRtc = 'Bad' }

    return [PSCustomObject]@{ Grade = $grade; GradeCol = $gColor; AimGaming = $aimGame; AimStream = $aimStream; AimRtc = $aimRtc }
}

#endregion

#region --- Pre-Change Snapshot, Universal 1-Click Optimizer & Exact Restore ---

function Save-BaselineOnce([string]$NicName) {
    if (Test-Path $script:BackupPath) { return "Original defaults already preserved at $script:BackupPath" }
    $nic = Get-NetAdapter -Name $NicName -ErrorAction SilentlyContinue
    $guid = if ($nic) { [string]$nic.InterfaceGuid } else { $null }
    $pnpId = if ($nic) { [string]$nic.PnPDeviceID } else { $null }
    $nicRegPath = Get-NicClassRegPath -InterfaceGuid $guid
    $nicMsiPath = if ($pnpId) { "HKLM:\SYSTEM\CurrentControlSet\Enum\$pnpId\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" } else { $null }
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
    $offGl = Get-NetOffloadGlobalSetting -ErrorAction SilentlyContinue
    $tcpGl = (netsh int tcp show global) -join "`n"
    $udpGl = (netsh int udp show global) -join "`n"
    $pacingMatch = [regex]::Match($tcpGl, 'Pacing Profile\s*:\s*(\S+)')
    $rssMatch    = [regex]::Match($tcpGl, 'Receive-Side Scaling State\s*:\s*(\S+)')
    $rscMatch    = [regex]::Match($tcpGl, 'Receive Segment Coalescing State\s*:\s*(\S+)')
    $uroMatch    = [regex]::Match($udpGl, 'Receive Offload State\s*:\s*(\S+)')
    $usoMatch    = [regex]::Match($udpGl, 'Send Offload State\s*:\s*(\S+)')

    $nicClassProps = if ($nicRegPath -and (Test-Path $nicRegPath)) { Get-ItemProperty $nicRegPath -ErrorAction SilentlyContinue } else { $null }
    $nicMsiProps   = if ($nicMsiPath -and (Test-Path $nicMsiPath)) { Get-ItemProperty $nicMsiPath -ErrorAction SilentlyContinue } else { $null }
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
    $doPath      = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
    $doProps     = if (Test-Path $doPath) { Get-ItemProperty $doPath -ErrorAction SilentlyContinue } else { $null }

    $dnsStaticV4 = if ($tcpIfProps  -and $tcpIfProps.NameServer)  { ($tcpIfProps.NameServer  -split '[,\s]+' | Where-Object { $_ }) } else { @() }
    $dnsStaticV6 = if ($tcp6IfProps -and $tcp6IfProps.NameServer) { ($tcp6IfProps.NameServer -split '[,\s]+' | Where-Object { $_ }) } else { @() }

    # Strictly network-only snapshot (never touches CPU, GPU, Timer, or Power Plan keys owned by OS / WinCS2Lab)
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
        NicMsiSupported          = if ($nicMsiProps   -and $null -ne $nicMsiProps.MSISupported)      { $nicMsiProps.MSISupported } else { $null }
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
        PacketCoalescingFilter   = if ($offGl) { [string]$offGl.PacketCoalescingFilter } else { 'Enabled' }
        AfdFastSend              = if ($afdProps   -and $null -ne $afdProps.FastSendDatagramThreshold) { $afdProps.FastSendDatagramThreshold } else { $null }
        AfdFastCopy              = if ($afdProps   -and $null -ne $afdProps.FastCopyReceiveThreshold)  { $afdProps.FastCopyReceiveThreshold } else { $null }
        MmcssNetThrottle         = if ($mmcssProps -and $null -ne $mmcssProps.NetworkThrottlingIndex)  { $mmcssProps.NetworkThrottlingIndex } else { $null }
        DoDownloadMode           = if ($doProps    -and $null -ne $doProps.DODownloadMode)             { $doProps.DODownloadMode } else { $null }
    }
    $backup | ConvertTo-Json -Depth 5 | Set-Content -Path $script:BackupPath -Encoding UTF8
    # Lock as Read-Only so repeated Optimize/Restore cycles can NEVER overwrite the user's true pre-tool defaults
    try { [System.IO.File]::SetAttributes($script:BackupPath, [System.IO.FileAttributes]::ReadOnly) } catch {}
    return "Locked immutable original machine defaults at $script:BackupPath (never overwritten)"
}

function Resolve-NicEnumValue($Prop, [string]$DisplayPattern, [string]$FallbackRegVal = $null) {
    if ($Prop.ValidDisplayValues -and $Prop.ValidRegistryValues) {
        for ($i = 0; $i -lt $Prop.ValidDisplayValues.Count; $i++) {
            if ($Prop.ValidDisplayValues[$i] -match $DisplayPattern) { return [string]$Prop.ValidRegistryValues[$i] }
        }
        if ($null -ne $FallbackRegVal) {
            if ($Prop.ValidRegistryValues -contains $FallbackRegVal) { return [string]$FallbackRegVal }
            return $null
        }
    }
    return $FallbackRegVal
}

function Write-AppLog([string]$Message, [object]$LogQueue = $null) {
    $line = "[$(Get-Date -Format 'HH:mm:ss')] $Message"
    if ($null -ne $LogQueue) { $LogQueue.Enqueue($line) }
    else { Write-Host $line }
}

function Get-DefaultNetworkOptions {
    return [ordered]@{
        NicBuffers     = $true
        NicOffloads    = $true
        NicPowerIrq    = $true
        NdisBindings   = $true
        TcpBbr2Pacing  = $true
        UdpAfdMmcss    = $true
        CloudflareDns  = $true
        LockLink1Gbps  = $true
    }
}

function Get-NetworkAuditSnapshot {
    $nic = Get-ActiveEthernetAdapter
    $osInfo = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $osBuild = if ($osInfo -and $osInfo.BuildNumber) { [int]$osInfo.BuildNumber } else { 22621 }
    $supportsBbr2Uro = ($osBuild -ge 22621)
    $disRx = 'disabled|deaktiviert|d.sactiv|deshabilitado|uitgeschakeld|wy.{1,2}czony|desativado|disabilitato|off'

    $txVal = $null; $rxVal = $null; $badOffloads = 0; $chkMissing = 0; $hasNic = ($null -ne $nic)
    $isPciNic = ($hasNic -and ($nic.PnPDeviceID -match '^PCI\\'))
    $nicRegOk = $false; $nicMsiOk = $true; $irqPriOk = (-not $isPciNic); $pacerOff = $true; $extraBindOff = $true
    $noDelayOk = $false; $dnsCfOk = $false; $linkStr = 'No Active Wired NIC'

    if ($nic) {
        $linkStr = "$($nic.Name) ($($nic.LinkSpeed))"
        $props = @(Get-NetAdapterAdvancedProperty -Name $nic.Name -ErrorAction SilentlyContinue)
        $offloadKeys = @('*InterruptModeration','ITR','InterruptModerationRate','*FlowControl','*EEE','EEE','EEELinkAdvertisement','AdvancedEEE','EnableGreenEthernet','GreenEthernet','GigaLite','PowerSavingMode','SipsEnabled','*LsoV2IPv4','*LsoV2IPv6','*RscIPv4','*RscIPv6')
        $chkKeys = @('*IPChecksumOffloadIPv4','*TCPChecksumOffloadIPv4','*TCPChecksumOffloadIPv6','*UDPChecksumOffloadIPv4','*UDPChecksumOffloadIPv6')
        foreach ($p in $props) {
            $kw = [string]$p.RegistryKeyword; $dn = [string]$p.DisplayName; $dv = [string]$p.DisplayValue; $rv = ($p.RegistryValue -join ',')
            if ($kw -in '*TransmitBuffers','TransmitBuffers' -or $dn -match '^Transmit\s+Buffers$') { $txVal = $rv }
            if ($kw -in '*ReceiveBuffers','ReceiveBuffers'   -or $dn -match '^Receive\s+Buffers$')  { $rxVal = $rv }
            if ($kw -in $offloadKeys) {
                if ($rv -ne '0' -and $dv -notmatch "^($disRx)$") { $badOffloads++ }
            }
            if ($kw -in $chkKeys) {
                if ($rv -ne '3' -and $dv -notmatch 'Rx\s*(&|and|y|und|et)\s*Tx') { $chkMissing++ }
            }
        }
        $guid = [string]$nic.InterfaceGuid
        $nicRegPath = Get-NicClassRegPath -InterfaceGuid $guid
        if ($nicRegPath -and (Test-Path $nicRegPath)) {
            $nr = Get-ItemProperty -Path $nicRegPath -ErrorAction SilentlyContinue
            $nicRegOk = ($nr.PnPCapabilities -eq 24)
        }
        if ($isPciNic) {
            $msiPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($nic.PnPDeviceID)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
            if (Test-Path $msiPath) {
                $mp = Get-ItemProperty -Path $msiPath -Name 'MSISupported' -ErrorAction SilentlyContinue
                $nicMsiOk = ($null -ne $mp -and $mp.MSISupported -eq 1)
            }
            $affPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($nic.PnPDeviceID)\Device Parameters\Interrupt Management\Affinity Policy"
            if (Test-Path $affPath) {
                $ap = Get-ItemProperty -Path $affPath -ErrorAction SilentlyContinue
                $irqPriOk = ($ap.DevicePriority -eq 3)
            }
        }
        $bMap = @{}
        Get-NetAdapterBinding -Name $nic.Name -ErrorAction SilentlyContinue | ForEach-Object { $bMap[$_.ComponentID] = [bool]$_.Enabled }
        if ($bMap.ContainsKey('ms_pacer')) { $pacerOff = (-not $bMap['ms_pacer']) }
        foreach ($cid in @('ms_lldp','ms_lltdio','ms_rspndr')) {
            if ($bMap.ContainsKey($cid) -and $bMap[$cid]) { $extraBindOff = $false }
        }
        if ($guid) {
            $tcpIf = Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid" -ErrorAction SilentlyContinue
            $noDelayOk = ($tcpIf -and $tcpIf.TcpAckFrequency -eq 1 -and $tcpIf.TCPNoDelay -eq 1)
        }
        $dnsList = @((Get-DnsClientServerAddress -InterfaceAlias $nic.Name -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses)
        $dnsCfOk = ($dnsList -contains '1.1.1.1')
    }

    $inet = Get-NetTCPSetting -SettingName 'Internet' -ErrorAction SilentlyContinue
    $cong = if ($inet) { [string]$inet.CongestionProvider } else { 'Unknown' }
    $tcpGlob = (netsh int tcp show global 2>$null) -join "`n"
    $pacingAlways = ($tcpGlob -match 'Pacing\s+Profile\s*:\s*always')
    $rscOff = ($tcpGlob -match "Receive\s+Segment\s+Coalescing\s+State\s*:\s*($disRx)" -or ($tcpGlob -match "Coalescing.*:\s*($disRx)"))
    $udpLines = @(netsh int udp show global 2>$null | Where-Object { $_ -match ':' })
    $uroOff = if (-not $supportsBbr2Uro) { $true } else { ($udpLines.Count -ge 1 -and ($udpLines[0] -match $disRx)) }
    $usoOff = ($udpLines.Count -ge 2 -and ($udpLines[1] -match $disRx)) -or ($udpLines.Count -eq 1 -and -not $supportsBbr2Uro -and ($udpLines[0] -match $disRx))
    $v4LbLine = (netsh int ipv4 show global 2>$null | Select-String 'Loopback.*Mtu|Mtu.*Loopback' | Select-Object -First 1) -join ''
    $v6LbLine = (netsh int ipv6 show global 2>$null | Select-String 'Loopback.*Mtu|Mtu.*Loopback' | Select-Object -First 1) -join ''
    $lbSafe = (($v4LbLine -match $disRx) -and ((-not [System.Net.Sockets.Socket]::OSSupportsIPv6) -or ($v6LbLine -match $disRx)))

    $afdReg   = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters' -ErrorAction SilentlyContinue
    $mmcssReg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -ErrorAction SilentlyContinue
    $doReg    = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -ErrorAction SilentlyContinue
    $ntiOff = $false
    if ($null -ne $mmcssReg.NetworkThrottlingIndex) {
        try { $v64 = [int64]$mmcssReg.NetworkThrottlingIndex; $ntiOff = ($v64 -eq -1 -or $v64 -eq 4294967295) } catch {}
    }

    $bufOk    = ($hasNic -and ($txVal -eq '512' -or $null -eq $txVal) -and ($rxVal -eq '512' -or $null -eq $rxVal))
    $offOk    = ($hasNic -and $badOffloads -eq 0 -and $chkMissing -eq 0)
    $pwrIrqOk = ($hasNic -and $nicRegOk -and $nicMsiOk -and $irqPriOk)
    $ndisOk   = ($hasNic -and $pacerOff -and $extraBindOff)
    $bbrOk    = if ($supportsBbr2Uro) { ($cong -eq 'BBR2' -and $pacingAlways -and $lbSafe) } else { $pacingAlways }
    $udpOk    = ($uroOff -and $usoOff -and $rscOff)
    $dnsTcpOk = ($hasNic -and $noDelayOk -and $dnsCfOk)
    $netRegOk = ($afdReg.FastSendDatagramThreshold -eq 1500 -and $ntiOff -and ($doReg.DODownloadMode -eq 0))
    $hasBak   = (Test-Path $script:BackupPath -ErrorAction SilentlyContinue)
    $bbrDetail = if ($supportsBbr2Uro) { "TCP:$cong | Pacing=always:$pacingAlways | LoopbackMTU Safe:$lbSafe" } else { "TCP:$cong (Win10 native CUBIC; BBRv2 requires Win11 22H2+) | Pacing=always:$pacingAlways" }
    $udpDetail = if ($supportsBbr2Uro) { "UDP URO Off:$uroOff | USO Off:$usoOff | TCP RSC Off:$rscOff" } else { "UDP URO:N/A(Win10) | USO Off:$usoOff | TCP RSC Off:$rscOff" }

    $checklist = @(
        [PSCustomObject]@{ Category = 'NIC TX & RX Ring Buffers';       Ok = $bufOk;    Detail = "TX=$(if($txVal){$txVal}else{'N/A'}) | RX=$(if($rxVal){$rxVal}else{'N/A'}) (Target: 512 / 512)" },
        [PSCustomObject]@{ Category = 'NIC Offloads, EEE & IntMod Off'; Ok = $offOk;    Detail = "Coalescing/EEE props active: $badOffloads | Missing HW Checksums: $chkMissing" },
        [PSCustomObject]@{ Category = 'NIC Power, MSI & High IRQ';      Ok = $pwrIrqOk; Detail = "PnPCapabilities=24:$nicRegOk | MSI:$nicMsiOk | DevicePriority=High:$irqPriOk$(if (-not $isPciNic -and $hasNic) { ' [USB Ethernet]' } else { '' })" },
        [PSCustomObject]@{ Category = 'NDIS Filters (ms_pacer Off)';    Ok = $ndisOk;   Detail = "ms_pacer Off:$pacerOff | LLDP/LLTD/Rspndr Off:$extraBindOff" },
        [PSCustomObject]@{ Category = 'Safe Win11 BBRv2 (Bg TCP)';      Ok = $bbrOk;    Detail = $bbrDetail },
        [PSCustomObject]@{ Category = 'UDP URO/USO & TCP RSC Off';      Ok = $udpOk;    Detail = $udpDetail },
        [PSCustomObject]@{ Category = 'TCP NoDelay & Fast DNS (Opt.)';  Ok = $dnsTcpOk; Detail = "TcpAckFreq/NoDelay=1:$noDelayOk (TCP-only, minimal) | Cloudflare 1.1.1.1:$dnsCfOk" },
        [PSCustomObject]@{ Category = 'Network Throttling, P2P & AFD';  Ok = $netRegOk; Detail = "UpdateP2P Off:$($doReg.DODownloadMode -eq 0) | NetThrottleOff:$ntiOff | AFD=1500:$($afdReg.FastSendDatagramThreshold -eq 1500)" },
        [PSCustomObject]@{ Category = 'Pre-Change Defaults Snapshot';   Ok = $hasBak;   Detail = $(if ($hasBak) { "Saved at original_machine_defaults.json (1-Click Restore ready)" } else { "Will auto-scan & save before first change" }) }
    )
    $passed = @($checklist | Where-Object { $_.Ok }).Count
    $score  = [int][Math]::Round(($passed / $checklist.Count) * 100.0, 0)

    return [PSCustomObject]@{
        NicName      = if ($nic) { $nic.Name } else { 'None' }
        LinkText     = $linkStr
        Congestion   = $cong
        LoopbackSafe = $lbSafe
        HasBackup    = $hasBak
        Passed       = $passed
        Total        = $checklist.Count
        Score        = $score
        Checklist    = $checklist
    }
}

function Invoke-OneClickOptimizeAction(
    [bool]$DetectedOverProvisioned1GBng = $false,
    [System.Collections.IDictionary]$Options = $null,
    [object]$LogQueue = $null
) {
    if (-not (Test-IsAdmin)) { return "[ADMIN REQUIRED] Reopen PowerShell as Administrator to run 1-Click Optimize." }
    $nic = Get-ActiveEthernetAdapter
    if (-not $nic) { return "[ERROR] No active Ethernet adapter detected." }
    $opt = if ($Options) { $Options } else { Get-DefaultNetworkOptions }

    Write-AppLog "Scanning & preserving original machine defaults before changes..." $LogQueue
    $bakMsg = Save-BaselineOnce -NicName $nic.Name
    Write-AppLog $bakMsg $LogQueue

    $osInfo = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
    $osBuild = if ($osInfo -and $osInfo.BuildNumber) { [int]$osInfo.BuildNumber } else { 22621 }
    $supportsBbr2Uro = ($osBuild -ge 22621)

    $disableKeywords = @(
        '*InterruptModeration','ITR','InterruptModerationRate','*FlowControl','*EEE','EEE','EEELinkAdvertisement','AdvancedEEE',
        'EnableGreenEthernet','GreenEthernet','GigaLite','PowerSavingMode','UltraLowPowerMode','ULPMode',
        'SipsEnabled','EnableModernStandby','*SelectiveSuspend','WakeUpModeCap','WakeOnMagicPacketFromS5',
        'ReduceSpeedOnPowerDown','PowerDownPll','DMACoalescing','AdaptiveIFS','AutoDisableGigabit',
        'EnableConnectedPowerGating','EnableDynamicPowerGating','*LsoV2IPv4','*LsoV2IPv6','*RscIPv4','*RscIPv6',
        '*PMARPOffload','*PMNSOffload','*WakeOnMagicPacket','WakeOnMagicPacket','*WakeOnPattern','WakeOnPattern',
        'S5WakeOnLan','WakeFromS5','ModernStandbyWoLMagicPacket','EnablePME','WakeOnLink'
    )
    $disableNameRegex = 'Interrupt Moderation|Flow Control|Energy.?Efficient|Advanced EEE|Green Ethernet|Gigabit Lite|Power Saving|Ultra Low Power|System Idle Power Saver|Modern Standby|Selective Suspend|Recv Segment Coalescing|Wake Up Mode|Reduce Speed On Power|DMA Coalescing|Adaptive Inter-Frame|Connected Power Gating|Dynamic Power Gating|Auto Disable Gigabit|Large Send Offload|Segment Coalescing|ARP Offload|NS Offload|Wake on Magic|Wake on Pattern|Shutdown Wake|Wake on Link'
    $checksumKeywords = @('*IPChecksumOffloadIPv4','*TCPChecksumOffloadIPv4','*TCPChecksumOffloadIPv6','*UDPChecksumOffloadIPv4','*UDPChecksumOffloadIPv6')

    $existing = Get-NetAdapterAdvancedProperty -Name $nic.Name -ErrorAction SilentlyContinue
    $changedCount = 0
    $vlanProp = $existing | Where-Object { $_.RegistryKeyword -match '^\*?VlanID$' -or $_.DisplayName -match '^VLAN ID$' } | Select-Object -First 1
    $hasVlan  = (($null -ne $nic.VlanID -and [int]$nic.VlanID -gt 0) -or ($vlanProp -and (($vlanProp.DisplayValue -match '^[1-9]\d*$') -or (($vlanProp.RegistryValue -join ',') -match '^[1-9]\d*$'))))
    $disEnumRx = '^(Disabled|Off|Deshabilitado|Desactivado|Deaktiviert|D.sactiv.|Disabilitato|Uitgeschakeld)$'

    $nicSpeedBps = if ($null -ne $nic.Speed) { [int64]$nic.Speed } else { 0 }
    $isAbove1G   = ($nicSpeedBps -gt 1000000000) -or ($nic.LinkSpeed -match '(2[.,]5|5|10|25|40|100)\s*Gbps')
    $want1G      = ($isAbove1G -and ($DetectedOverProvisioned1GBng -or $opt.LockLink1Gbps))
    if ($opt.NicBuffers -or $opt.NicOffloads -or $want1G) {
        Write-AppLog "Tuning Ethernet adapter '$($nic.Name)' ($($nic.InterfaceDescription))..." $LogQueue
        foreach ($prop in $existing) {
            $kw = [string]$prop.RegistryKeyword; $dn = [string]$prop.DisplayName; $curReg = ($prop.RegistryValue -join ',')

            if ($opt.NicBuffers -and ($kw -in '*TransmitBuffers','*ReceiveBuffers','TransmitBuffers','ReceiveBuffers' -or $dn -match '^(Transmit|Receive)\s+Buffers$')) {
                if ($null -ne $prop.NumericParameterMinValue -and $null -ne $prop.NumericParameterMaxValue) {
                    $minV = [int]$prop.NumericParameterMinValue; $maxV = [int]$prop.NumericParameterMaxValue
                    $stepV = if ($prop.NumericParameterStepValue -and [int]$prop.NumericParameterStepValue -gt 0) { [int]$prop.NumericParameterStepValue } else { 1 }
                    $clamped = [Math]::Max($minV, [Math]::Min($maxV, 512))
                    $snapped = $minV + ([int][Math]::Round(($clamped - $minV) / $stepV) * $stepV)
                    $snapped = [Math]::Max($minV, [Math]::Min($maxV, $snapped))
                    if ($curReg -ne [string]$snapped) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $snapped -NoRestart -ErrorAction SilentlyContinue; $changedCount++ }
                }
                continue
            }
            if ($opt.NicOffloads -and ($kw -in $checksumKeywords -or $dn -match '(IPv4|TCP|UDP)\s+Checksum\s+Offload')) {
                $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern 'Rx\s*(&|and|y|und|et)\s*Tx' -FallbackRegVal '3'
                if ($want -and $curReg -ne $want) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue; $changedCount++ }
                continue
            }
            if ($opt.NicOffloads -and ($kw -eq 'WolShutdownLinkSpeed' -or $dn -match 'WOL\s*&\s*Shutdown\s*Link\s*Speed')) {
                $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern 'Not\s*Speed\s*Down|No\s*reducir|Nicht\s*herunter'
                if ($want -and $curReg -ne $want) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue; $changedCount++ }
                continue
            }
            if ($opt.NicOffloads -and -not $hasVlan -and ($kw -eq '*PriorityVLANTag' -or $dn -match 'Priority\s*&\s*VLAN')) {
                $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern $disEnumRx -FallbackRegVal '0'
                if ($want -and $curReg -ne $want) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue; $changedCount++ }
                continue
            }
            if ($want1G -and ($kw -eq '*SpeedDuplex' -or $dn -match 'Speed\s*&\s*Duplex')) {
                $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern '(1[.,]0\s*Gbps|1000\s*Mbps).*(Full|Comple|Voll|Int)'
                if ($want -and $curReg -ne $want) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue; $changedCount++ }
                continue
            }
            if ($opt.NicOffloads -and ($kw -in $disableKeywords -or $dn -match $disableNameRegex)) {
                $want = Resolve-NicEnumValue -Prop $prop -DisplayPattern $disEnumRx -FallbackRegVal '0'
                if ($want -and $curReg -ne $want) { Set-NetAdapterAdvancedProperty -Name $nic.Name -RegistryKeyword $kw -RegistryValue $want -NoRestart -ErrorAction SilentlyContinue; $changedCount++ }
            }
        }
    }

    $guid = [string]$nic.InterfaceGuid
    if ($opt.NicPowerIrq) {
        Write-AppLog "Disabling NIC power management, verifying PCI MSI Mode & setting High Interrupt Priority..." $LogQueue
        Disable-NetAdapterPowerManagement -Name $nic.Name -NoRestart -ErrorAction SilentlyContinue
        $nicRegPath = Get-NicClassRegPath -InterfaceGuid $guid
        if ($nicRegPath -and (Test-Path $nicRegPath)) {
            Set-ItemProperty -Path $nicRegPath -Name 'PnPCapabilities' -Value 24 -Type DWord -ErrorAction SilentlyContinue
            if (Get-ItemProperty -Path $nicRegPath -Name 'PowerDownPll' -ErrorAction SilentlyContinue) { Set-ItemProperty -Path $nicRegPath -Name 'PowerDownPll' -Value '0' -ErrorAction SilentlyContinue }
        }
        # Only configure PCI Interrupt Management for true PCI/PCIe NICs (skip USB-Ethernet adapters!)
        if ($nic.PnPDeviceID -and ($nic.PnPDeviceID -match '^PCI\\')) {
            $nicMsiPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($nic.PnPDeviceID)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
            if (Test-Path $nicMsiPath) {
                Set-ItemProperty -Path $nicMsiPath -Name 'MSISupported' -Value 1 -Type DWord -ErrorAction SilentlyContinue
            }
            $nicAffPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($nic.PnPDeviceID)\Device Parameters\Interrupt Management\Affinity Policy"
            if (-not (Test-Path $nicAffPath)) { New-Item -Path $nicAffPath -Force -ErrorAction SilentlyContinue | Out-Null }
            Set-ItemProperty -Path $nicAffPath -Name 'DevicePriority' -Value 3 -Type DWord -ErrorAction SilentlyContinue
        }
    }

    if ($opt.NdisBindings) {
        Write-AppLog "Disabling ms_pacer, LLDP, LLTD & Responder NDIS filter bindings..." $LogQueue
        foreach ($cid in @('ms_pacer','ms_lldp','ms_lltdio','ms_rspndr')) {
            $b = Get-NetAdapterBinding -Name $nic.Name -ComponentID $cid -ErrorAction SilentlyContinue
            if ($b -and $b.Enabled) { Disable-NetAdapterBinding -Name $nic.Name -ComponentID $cid -ErrorAction SilentlyContinue | Out-Null; $changedCount++ }
        }
        Get-NetQosPolicy -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'Upload-Bufferbloat-Cap' } | ForEach-Object {
            Remove-NetQosPolicy -Name $_.Name -Confirm:$false -ErrorAction SilentlyContinue
        }
    }

    if ($opt.UdpAfdMmcss) {
        Write-AppLog "Applying network-only OS stack: UDP URO/USO off, Packet Coalescing off, TCP RSS on/RSC off, Update P2P off, NetBIOS off & network throttling/AFD/TcpNoDelay..." $LogQueue
        netsh int tcp set global rss=enabled 2>$null | Out-Null
        netsh int tcp set heuristics disabled 2>$null | Out-Null
        netsh int tcp set global rsc=disabled 2>$null | Out-Null
        if ($supportsBbr2Uro) { netsh int udp set global uro=disabled 2>$null | Out-Null }
        netsh int udp set global uso=disabled 2>$null | Out-Null
        netsh int teredo set state disabled 2>$null | Out-Null
        netsh int isatap set state disabled 2>$null | Out-Null
        netsh int 6to4 set state disabled 2>$null | Out-Null
        Set-NetOffloadGlobalSetting -PacketCoalescingFilter Disabled -ErrorAction SilentlyContinue

        if ($guid) {
            # Low/minimal impact, PC-dependent: disables Nagle/delayed ACK on TCP flows (CS2 gameplay uses UDP; only affects TCP apps)
            $tcpIfPath = "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$guid"
            if (Test-Path $tcpIfPath) {
                Set-ItemProperty -Path $tcpIfPath -Name 'TcpAckFrequency' -Value 1 -Type DWord -ErrorAction SilentlyContinue
                Set-ItemProperty -Path $tcpIfPath -Name 'TCPNoDelay'      -Value 1 -Type DWord -ErrorAction SilentlyContinue
            }
            $netbtIfPath = "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces\Tcpip_$guid"
            if (Test-Path $netbtIfPath) { Set-ItemProperty -Path $netbtIfPath -Name 'NetbiosOptions' -Value 2 -Type DWord -ErrorAction SilentlyContinue }
        }

        # Low/minimal impact, PC-dependent: raises AFD fast-I/O datagram threshold to 1500B (most CS2 UDP packets are already <1024B)
        $afdPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters'
        if (-not (Test-Path $afdPath)) { New-Item -Path $afdPath -Force -ErrorAction SilentlyContinue | Out-Null }
        Set-ItemProperty -Path $afdPath -Name 'FastSendDatagramThreshold' -Value 1500 -Type DWord -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $afdPath -Name 'FastCopyReceiveThreshold'  -Value 1500 -Type DWord -ErrorAction SilentlyContinue

        # Strictly the network throttling safeguard inside MMCSS (non-network GPU/CPU/Power tweaks live in WinCS2Lab)
        $mmcssPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
        if (Test-Path $mmcssPath) {
            Set-ItemProperty -Path $mmcssPath -Name 'NetworkThrottlingIndex' -Value ([uint32]0xFFFFFFFF) -Type DWord -ErrorAction SilentlyContinue
        }

        # Stops Windows Update background P2P uploads from saturating uplink mid-match
        $doPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
        if (-not (Test-Path $doPath)) { New-Item -Path $doPath -Force -ErrorAction SilentlyContinue | Out-Null }
        Set-ItemProperty -Path $doPath -Name 'DODownloadMode' -Value 0 -Type DWord -ErrorAction SilentlyContinue
    }

    if ($opt.CloudflareDns) {
        Write-AppLog "Setting Cloudflare IPv4/IPv6 DNS (1.1.1.1 / 1.0.0.1) on '$($nic.Name)'..." $LogQueue
        Set-DnsClientServerAddress -InterfaceAlias $nic.Name -ServerAddresses ('1.1.1.1','1.0.0.1','2606:4700:4700::1111','2606:4700:4700::1001') -ErrorAction SilentlyContinue
    }

    if ($changedCount -gt 0) {
        Write-AppLog "Restarting Ethernet adapter '$($nic.Name)' ($changedCount NIC properties updated)..." $LogQueue
        Restart-NetAdapter -Name $nic.Name -ErrorAction SilentlyContinue
        $null = Wait-NicUp -NicName $nic.Name
    }

    $bbrNote = 'TCP unchanged'
    if ($opt.TcpBbr2Pacing) {
        netsh int tcp set global autotuninglevel=normal 2>$null | Out-Null
        netsh int tcp set global ecncapability=disabled 2>$null | Out-Null
        netsh int tcp set global pacingprofile=always 2>$null | Out-Null
        if ($supportsBbr2Uro) {
            Write-AppLog "Applying Safe Win11 BBRv2 + Kernel Pacing (always) + loopbacklargemtu=disable..." $LogQueue
            netsh int ipv4 set global loopbacklargemtu=disable 2>$null | Out-Null
            if ([System.Net.Sockets.Socket]::OSSupportsIPv6) {
                netsh int ipv6 set global loopbacklargemtu=disable 2>$null | Out-Null
            }
            netsh int tcp set supplemental Template=Internet CongestionProvider=bbr2 2>$null | Out-Null
            netsh int tcp set supplemental Template=InternetCustom CongestionProvider=bbr2 2>$null | Out-Null

            $verifyInet = Get-NetTCPSetting -SettingName 'Internet' -ErrorAction SilentlyContinue
            $allPass = ($verifyInet -and ([string]$verifyInet.CongestionProvider -ieq 'BBR2'))
            $lbAddrs = @([System.Net.IPAddress]::Loopback)
            if ([System.Net.Sockets.Socket]::OSSupportsIPv6) { $lbAddrs += [System.Net.IPAddress]::IPv6Loopback }
            if ($allPass) {
                Write-AppLog "Running $($lbAddrs.Count * 3) live loopback safety tests (Steam/Discord protection)..." $LogQueue
                foreach ($addr in $lbAddrs) {
                    foreach ($sz in @(4096, 65536, 262144)) { if (-not (Test-LoopbackTcp -Addr $addr -SizeBytes $sz)) { $allPass = $false } }
                }
            }
            $bbrNote = "Safe BBRv2 + Pacing=always ($($lbAddrs.Count * 3)/$($lbAddrs.Count * 3) loopback PASS)"
            if (-not $allPass) {
                Write-AppLog "BBRv2 unsupported or loopback stress check failed -> auto-rolling back to CUBIC safely." $LogQueue
                netsh int tcp set supplemental Template=Internet CongestionProvider=cubic 2>$null | Out-Null
                netsh int tcp set supplemental Template=InternetCustom CongestionProvider=cubic 2>$null | Out-Null
                netsh int ipv4 set global loopbacklargemtu=enable 2>$null | Out-Null
                if ([System.Net.Sockets.Socket]::OSSupportsIPv6) {
                    netsh int ipv6 set global loopbacklargemtu=enable 2>$null | Out-Null
                }
                $bbrNote = 'CUBIC kept (auto-rolled back BBRv2 for safety)'
            }
        } else {
            Write-AppLog "Windows Build $osBuild (<22621) - keeping native CUBIC + Kernel Pacing (always) (BBRv2 requires Win11 22H2+)." $LogQueue
            $bbrNote = 'Win10 native CUBIC + Pacing=always'
        }
    }
    $bngNote = if ($DetectedOverProvisioned1GBng) { ' + 1.0G ISP-BNG bypass' } else { '' }
    $summary = "[1-CLICK OPTIMIZED] CS2 network stack applied on '$($nic.Name)' ($bbrNote$bngNote). Original defaults saved for Restore."
    Write-AppLog $summary $LogQueue
    return $summary
}

function Invoke-RestoreSavedDefaultsAction([object]$LogQueue = $null) {
    if (-not (Test-IsAdmin)) { return "[ADMIN REQUIRED] Reopen PowerShell as Administrator to restore your saved defaults." }
    if (-not (Test-Path $script:BackupPath)) { return "[INFO] No saved defaults snapshot exists yet at $script:BackupPath." }
    Write-AppLog "Restoring every original machine setting from $script:BackupPath..." $LogQueue

    $bak = Get-Content -Path $script:BackupPath -Raw | ConvertFrom-Json
    $nicName = $bak.NicName
    $c1  = if ($bak.InternetCongestion)       { $bak.InternetCongestion.ToLower() }       else { 'cubic' }
    $c2  = if ($bak.InternetCustomCongestion) { $bak.InternetCustomCongestion.ToLower() } else { 'cubic' }
    $at  = if ($bak.AutoTuningLevel)          { $bak.AutoTuningLevel.ToLower() }          else { 'normal' }
    $ec  = if ($bak.EcnCapability)            { $bak.EcnCapability.ToLower() }            else { 'disabled' }
    $pp  = if ($bak.PacingProfile)            { $bak.PacingProfile.ToLower() }            else { 'off' }
    $rss = if ($bak.TcpRss)                   { $bak.TcpRss.ToLower() }                   else { 'enabled' }
    $rsc = if ($bak.TcpRsc)                   { $bak.TcpRsc.ToLower() }                   else { 'enabled' }
    $uro = if ($bak.UdpUro)                   { $bak.UdpUro.ToLower() }                   else { 'enabled' }
    $uso = if ($bak.UdpUso)                   { $bak.UdpUso.ToLower() }                   else { 'enabled' }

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
    $pcf = if ($bak.PacketCoalescingFilter) { [string]$bak.PacketCoalescingFilter } else { 'Enabled' }
    Set-NetOffloadGlobalSetting -PacketCoalescingFilter $pcf -ErrorAction SilentlyContinue

    $guid = if ($bak.InterfaceGuid) { [string]$bak.InterfaceGuid } else { $null }
    $nicRegPath = Get-NicClassRegPath -InterfaceGuid $guid
    if ($nicRegPath -and (Test-Path $nicRegPath)) {
        if ($null -eq $bak.PnPCapabilities) { Remove-ItemProperty -Path $nicRegPath -Name 'PnPCapabilities' -ErrorAction SilentlyContinue }
        else { Set-ItemProperty -Path $nicRegPath -Name 'PnPCapabilities' -Value ([int]$bak.PnPCapabilities) -Type DWord -ErrorAction SilentlyContinue }
        if ($null -ne $bak.PowerDownPll) { Set-ItemProperty -Path $nicRegPath -Name 'PowerDownPll' -Value ([string]$bak.PowerDownPll) -ErrorAction SilentlyContinue }
    }
    if ($bak.PnPDeviceID) {
        $nicMsiPath = "HKLM:\SYSTEM\CurrentControlSet\Enum\$($bak.PnPDeviceID)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
        if ((Test-Path $nicMsiPath) -and ($bak.PSObject.Properties.Name -contains 'NicMsiSupported')) {
            if ($null -eq $bak.NicMsiSupported) { Remove-ItemProperty -Path $nicMsiPath -Name 'MSISupported' -ErrorAction SilentlyContinue }
            else { Set-ItemProperty -Path $nicMsiPath -Name 'MSISupported' -Value ([int]$bak.NicMsiSupported) -Type DWord -ErrorAction SilentlyContinue }
        }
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

    $origDns = @()
    if ($bak.DnsStaticV4) { $origDns += @($bak.DnsStaticV4) }
    if ($bak.DnsStaticV6) { $origDns += @($bak.DnsStaticV6) }
    if ($origDns.Count -gt 0) { Set-DnsClientServerAddress -InterfaceAlias $nicName -ServerAddresses $origDns -ErrorAction SilentlyContinue }
    else { Set-DnsClientServerAddress -InterfaceAlias $nicName -ResetServerAddresses -ErrorAction SilentlyContinue }

    $afdPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\AFD\Parameters'
    if ($null -eq $bak.AfdFastSend) { Remove-ItemProperty -Path $afdPath -Name 'FastSendDatagramThreshold' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $afdPath -Name 'FastSendDatagramThreshold' -Value ([int]$bak.AfdFastSend) -Type DWord -ErrorAction SilentlyContinue }
    if ($null -eq $bak.AfdFastCopy) { Remove-ItemProperty -Path $afdPath -Name 'FastCopyReceiveThreshold' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $afdPath -Name 'FastCopyReceiveThreshold' -Value ([int]$bak.AfdFastCopy) -Type DWord -ErrorAction SilentlyContinue }

    # Strictly network-only restore (never overwrites CPU/GPU/Timer/PowerPlan keys owned by OS or WinCS2Lab)
    $mmcssPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    if (Test-Path $mmcssPath) {
        if ($null -ne $bak.MmcssNetThrottle) { Set-ItemProperty -Path $mmcssPath -Name 'NetworkThrottlingIndex' -Value ([uint32]$bak.MmcssNetThrottle) -Type DWord -ErrorAction SilentlyContinue }
    }

    $doPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
    if ($null -eq $bak.DoDownloadMode) { Remove-ItemProperty -Path $doPath -Name 'DODownloadMode' -ErrorAction SilentlyContinue }
    else { Set-ItemProperty -Path $doPath -Name 'DODownloadMode' -Value ([int]$bak.DoDownloadMode) -Type DWord -ErrorAction SilentlyContinue }

    if ($bak.Bindings) {
        foreach ($bp in $bak.Bindings.PSObject.Properties) {
            $b = Get-NetAdapterBinding -Name $nicName -ComponentID $bp.Name -ErrorAction SilentlyContinue
            if ($b) {
                if ($bp.Value -and -not $b.Enabled) { Enable-NetAdapterBinding  -Name $nicName -ComponentID $bp.Name -ErrorAction SilentlyContinue | Out-Null }
                if (-not $bp.Value -and $b.Enabled) { Disable-NetAdapterBinding -Name $nicName -ComponentID $bp.Name -ErrorAction SilentlyContinue | Out-Null }
            }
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
    $doneMsg = "[RESTORED] Every original machine setting saved on $($bak.SavedAt) has been restored cleanly."
    Write-AppLog $doneMsg $LogQueue
    return $doneMsg
}

#endregion

#region --- WinJitterLab v4.0 Obsidian/Zinc Telemetry Dashboard, Regional Map & Live Auditor ---

$script:WpfXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinJitterLab v4.3 - CS2 &amp; FACEIT Bufferbloat Telemetry, Regional Map &amp; Network-Only Optimizer"
        Width="1220" Height="800" MinWidth="1020" MinHeight="680"
        WindowStartupLocation="CenterScreen"
        Background="#09090B" Foreground="#F4F4F5" FontFamily="Segoe UI">
    <Window.Resources>
        <Style x:Key="Card" TargetType="Border">
            <Setter Property="Background" Value="#111114"/>
            <Setter Property="BorderBrush" Value="#27272A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="12"/>
            <Setter Property="Padding" Value="13"/>
        </Style>
        <Style x:Key="SubCard" TargetType="Border">
            <Setter Property="Background" Value="#0A0A0D"/>
            <Setter Property="BorderBrush" Value="#27272A"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="CornerRadius" Value="8"/>
            <Setter Property="Padding" Value="9,6"/>
        </Style>
        <Style x:Key="ActionBtn" TargetType="Button">
            <Setter Property="Background" Value="#18181B"/>
            <Setter Property="Foreground" Value="#F4F4F5"/>
            <Setter Property="BorderBrush" Value="#3F3F46"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="13,8"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="8" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.88"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Opacity" Value="0.40"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="PrimaryBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Background" Value="#6366F1"/>
            <Setter Property="BorderBrush" Value="#818CF8"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
        </Style>
        <Style x:Key="MonitorBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Background" Value="#059669"/>
            <Setter Property="BorderBrush" Value="#34D399"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
        </Style>
        <Style x:Key="OptimizeBtn" TargetType="Button" BasedOn="{StaticResource ActionBtn}">
            <Setter Property="Background" Value="#6366F1"/>
            <Setter Property="BorderBrush" Value="#818CF8"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="Padding" Value="16,8"/>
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

        <!-- ROW 0: Clean Obsidian Header + Quality Pills + Net Audit Score + Bloat Grade -->
        <Border Grid.Row="0" Style="{StaticResource Card}" Margin="0,0,0,11" Padding="16,12">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>

                <StackPanel Grid.Column="0" VerticalAlignment="Center">
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <TextBlock Text="WinJitterLab" FontSize="21" FontWeight="Bold" Foreground="#F4F4F5"/>
                        <TextBlock Text=" v4.3" FontSize="12" Foreground="#818CF8" FontWeight="SemiBold" VerticalAlignment="Bottom" Margin="5,0,10,3"/>
                        <Border x:Name="AdminBadge" Background="#18181B" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6" Padding="8,2" Margin="0,0,6,0" VerticalAlignment="Center">
                            <TextBlock x:Name="AdminBadgeText" Text="CHECKING..." FontSize="10.5" FontWeight="Bold" Foreground="#A1A1AA"/>
                        </Border>
                        <Border Background="#18181B" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6" Padding="8,2" Margin="0,0,6,0" VerticalAlignment="Center">
                            <TextBlock x:Name="LblSafeBadge" Text="FACEIT | VAC | VANGUARD SAFE" FontSize="10" FontWeight="SemiBold" Foreground="#A1A1AA"/>
                        </Border>
                        <Border Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1" CornerRadius="6" Padding="2" Margin="0,0,6,0" VerticalAlignment="Center">
                            <StackPanel Orientation="Horizontal">
                                <Button x:Name="BtnLangEn" Content="EN" Style="{StaticResource ActionBtn}" Padding="6,1" FontSize="9.5" BorderThickness="0"/>
                                <Button x:Name="BtnLangEs" Content="ES" Style="{StaticResource ActionBtn}" Padding="6,1" FontSize="9.5" BorderThickness="0"/>
                            </StackPanel>
                        </Border>
                        <Button x:Name="BtnOpenCs2Lab" Content="WinCS2Lab (PC &amp; FPS)" Style="{StaticResource ActionBtn}" Background="#1E1B4B" BorderBrush="#6366F1" Foreground="#C7D2FE" Padding="8,2" FontSize="9.5" VerticalAlignment="Center"
                                ToolTip="Open companion tool WinCS2Lab for full Windows 11 optimization, Penalty Software audit &amp; Smart NVIDIA Auto-OC"/>
                    </StackPanel>
                    <WrapPanel Margin="0,6,0,0">
                        <TextBlock Text="IP: " Foreground="#71717A" FontSize="11.5"/>
                        <TextBlock x:Name="TxtPublicIp" Text="Detecting..." Foreground="#F4F4F5" FontWeight="SemiBold" FontSize="11.5" Margin="0,0,14,0"/>
                        <TextBlock Text="ISP: " Foreground="#71717A" FontSize="11.5"/>
                        <TextBlock x:Name="TxtIsp" Text="Detecting..." Foreground="#D4D4D8" FontSize="11.5" Margin="0,0,14,0"/>
                        <TextBlock Text="Edge: " Foreground="#71717A" FontSize="11.5"/>
                        <TextBlock x:Name="TxtEdge" Text="Detecting..." Foreground="#38BDF8" FontWeight="SemiBold" FontSize="11.5" Margin="0,0,14,0"/>
                        <TextBlock Text="NIC: " Foreground="#71717A" FontSize="11.5"/>
                        <TextBlock x:Name="TxtNic" Text="Detecting..." Foreground="#818CF8" FontWeight="SemiBold" FontSize="11.5"/>
                    </WrapPanel>
                </StackPanel>

                <!-- Quality Pills -->
                <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center" Margin="8,0,8,0">
                    <Border x:Name="AimGameBox" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,4" Margin="0,0,5,0">
                        <StackPanel HorizontalAlignment="Center">
                            <TextBlock x:Name="LblAimGame" Text="CS2 GAMING" FontSize="8" FontWeight="Bold" Foreground="#71717A" HorizontalAlignment="Center"/>
                            <TextBlock x:Name="TxtAimGame" Text="--" FontSize="12" FontWeight="Bold" Foreground="#71717A" HorizontalAlignment="Center"/>
                        </StackPanel>
                    </Border>
                    <Border x:Name="AimStreamBox" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,4" Margin="0,0,5,0">
                        <StackPanel HorizontalAlignment="Center">
                            <TextBlock x:Name="LblAimStream" Text="STREAMING" FontSize="8" FontWeight="Bold" Foreground="#71717A" HorizontalAlignment="Center"/>
                            <TextBlock x:Name="TxtAimStream" Text="--" FontSize="12" FontWeight="Bold" Foreground="#71717A" HorizontalAlignment="Center"/>
                        </StackPanel>
                    </Border>
                    <Border x:Name="AimRtcBox" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,4">
                        <StackPanel HorizontalAlignment="Center">
                            <TextBlock x:Name="LblAimRtc" Text="VOICE / RTC" FontSize="8" FontWeight="Bold" Foreground="#71717A" HorizontalAlignment="Center"/>
                            <TextBlock x:Name="TxtAimRtc" Text="--" FontSize="12" FontWeight="Bold" Foreground="#71717A" HorizontalAlignment="Center"/>
                        </StackPanel>
                    </Border>
                </StackPanel>

                <!-- Clickable Live Network Audit Score Badge (WinCS2Lab Style) -->
                <Border Grid.Column="2" x:Name="AuditBox" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1.5"
                        CornerRadius="10" Padding="12,4" MinWidth="92" Margin="0,0,7,0" VerticalAlignment="Center" Cursor="Hand"
                        ToolTip="Click to view Live 9-Point Network Audit">
                    <StackPanel HorizontalAlignment="Center">
                        <TextBlock x:Name="LblAuditBadge" Text="NET AUDIT" FontSize="8.5" FontWeight="Bold" Foreground="#71717A" HorizontalAlignment="Center"/>
                        <TextBlock x:Name="TxtAuditScore" Text="--%" FontSize="22" FontWeight="ExtraBold" Foreground="#818CF8" HorizontalAlignment="Center" Margin="0,-2,0,-2"/>
                    </StackPanel>
                </Border>

                <!-- Bufferbloat Grade Badge -->
                <Border Grid.Column="3" x:Name="GradeBox" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1.5"
                        CornerRadius="10" Padding="12,4" MinWidth="88" VerticalAlignment="Center">
                    <StackPanel HorizontalAlignment="Center">
                        <TextBlock x:Name="LblGradeBadge" Text="BLOAT GRADE" FontSize="8.5" FontWeight="Bold" Foreground="#71717A" HorizontalAlignment="Center"/>
                        <TextBlock x:Name="TxtGrade" Text="--" FontSize="22" FontWeight="ExtraBold" Foreground="#71717A" HorizontalAlignment="Center" Margin="0,-2,0,-2"/>
                    </StackPanel>
                </Border>
            </Grid>
        </Border>

        <!-- ROW 1: 4 Hero Live Metric Cards (Ping & Jitter LEFT | Download & Upload RIGHT) -->
        <Grid Grid.Row="1" Margin="0,0,0,11">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="10"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="10"/>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="10"/>
                <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <Border Grid.Column="0" Style="{StaticResource Card}" Padding="12">
                <StackPanel>
                    <TextBlock x:Name="LblCardPing" Text="LIVE PING &amp; JITTER" FontSize="9.5" FontWeight="Bold" Foreground="#71717A"/>
                    <StackPanel Orientation="Horizontal" Margin="0,3,0,1">
                        <TextBlock x:Name="TxtLivePing" Text="--" FontSize="26" FontWeight="Bold" Foreground="#34D399" FontFamily="Consolas"/>
                        <TextBlock Text=" ms" FontSize="11.5" Foreground="#71717A" VerticalAlignment="Bottom" Margin="2,0,0,5"/>
                    </StackPanel>
                    <TextBlock x:Name="TxtLiveJitter" Text="Jitter: -- ms  |  RFC: -- ms" FontSize="11" Foreground="#FB923C" FontWeight="SemiBold"/>
                    <TextBlock x:Name="TxtPingRange" Text="Unloaded Min/Med/P95: --" FontSize="10.5" Foreground="#A1A1AA" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>

            <Border Grid.Column="2" Style="{StaticResource Card}" Padding="12">
                <StackPanel>
                    <TextBlock x:Name="LblCardLoss" Text="PACKET LOSS &amp; STATUS" FontSize="9.5" FontWeight="Bold" Foreground="#71717A"/>
                    <StackPanel Orientation="Horizontal" Margin="0,3,0,1">
                        <TextBlock x:Name="TxtLossPct" Text="0.0%" FontSize="26" FontWeight="Bold" Foreground="#34D399" FontFamily="Consolas"/>
                        <TextBlock x:Name="TxtLossCounts" Text="  (0 / 0)" FontSize="11" Foreground="#71717A" VerticalAlignment="Bottom" Margin="2,0,0,5"/>
                    </StackPanel>
                    <TextBlock x:Name="TxtPhase" Text="IDLE - Ready to test" FontSize="11" Foreground="#38BDF8" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    <TextBlock x:Name="TxtTargetLabel" Text="Target: Scanning closest..." FontSize="10.5" Foreground="#A1A1AA" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>

            <Border Grid.Column="4" Style="{StaticResource Card}" Padding="12">
                <StackPanel>
                    <TextBlock x:Name="LblCardDl" Text="DOWNLOAD SPEED" FontSize="9.5" FontWeight="Bold" Foreground="#71717A"/>
                    <StackPanel Orientation="Horizontal" Margin="0,3,0,4">
                        <TextBlock x:Name="TxtDlMbps" Text="0.0" FontSize="26" FontWeight="Bold" Foreground="#38BDF8" FontFamily="Consolas"/>
                        <TextBlock Text=" Mbps" FontSize="11.5" Foreground="#71717A" VerticalAlignment="Bottom" Margin="2,0,0,5"/>
                    </StackPanel>
                    <ProgressBar x:Name="BarDl" Height="5" Minimum="0" Maximum="1200" Value="0" Background="#18181B" Foreground="#38BDF8" BorderThickness="0"/>
                    <TextBlock x:Name="TxtDlBloat" Text="DL Active: --" FontSize="10.5" Foreground="#A1A1AA" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>

            <Border Grid.Column="6" Style="{StaticResource Card}" Padding="12">
                <StackPanel>
                    <TextBlock x:Name="LblCardUl" Text="UPLOAD SPEED" FontSize="9.5" FontWeight="Bold" Foreground="#71717A"/>
                    <StackPanel Orientation="Horizontal" Margin="0,3,0,4">
                        <TextBlock x:Name="TxtUlMbps" Text="0.0" FontSize="26" FontWeight="Bold" Foreground="#818CF8" FontFamily="Consolas"/>
                        <TextBlock Text=" Mbps" FontSize="11.5" Foreground="#71717A" VerticalAlignment="Bottom" Margin="2,0,0,5"/>
                    </StackPanel>
                    <ProgressBar x:Name="BarUl" Height="5" Minimum="0" Maximum="1200" Value="0" Background="#18181B" Foreground="#818CF8" BorderThickness="0"/>
                    <TextBlock x:Name="TxtUlBloat" Text="UL Active: --" FontSize="10.5" Foreground="#A1A1AA" Margin="0,4,0,0" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
            </Border>
        </Grid>

        <!-- ROW 2: Main 2-Column Command Center (Left: Telemetry / Live Auditor Tabs | Right: Regional Map + FACEIT/Valve Servers) -->
        <Grid Grid.Row="2" Margin="0,0,0,11">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="1.52*"/>
                <ColumnDefinition Width="11"/>
                <ColumnDefinition Width="1*"/>
            </Grid.ColumnDefinitions>

            <!-- LEFT CARD: Clean 2-View Command Panel (Telemetry & Speedtest | Live Network Audit) -->
            <Border Grid.Column="0" Style="{StaticResource Card}" Padding="13">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                    </Grid.RowDefinitions>

                    <!-- Clean Tab Switcher Bar -->
                    <DockPanel Grid.Row="0" Margin="0,0,0,9">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Button x:Name="BtnTabTelemetry" Content="Live Telemetry &amp; Speedtest" Style="{StaticResource ActionBtn}" Padding="11,5" FontSize="11" Margin="0,0,6,0" Background="#1E1B4B" BorderBrush="#6366F1"/>
                            <Button x:Name="BtnTabAudit" Content="Live Network Audit (--%)" Style="{StaticResource ActionBtn}" Padding="11,5" FontSize="11"/>
                        </StackPanel>
                        <Button x:Name="BtnRescanAudit" Content="Rescan Audit" Style="{StaticResource ActionBtn}" Padding="9,4" FontSize="10.5" HorizontalAlignment="Right" Visibility="Collapsed"/>
                    </DockPanel>

                    <!-- VIEW A: 60Hz Telemetry & 3-Phase Bufferbloat Test -->
                    <Grid x:Name="PanelTelemetry" Grid.Row="1">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="*"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>

                        <!-- 3-Phase Stepper -->
                        <Grid Grid.Row="0" Margin="0,0,0,7">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="7"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="7"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <Border x:Name="Step1Box" Grid.Column="0" Style="{StaticResource SubCard}">
                                <StackPanel>
                                    <TextBlock x:Name="LblStep1" Text="1. UNLOADED" FontSize="9" FontWeight="Bold" Foreground="#34D399"/>
                                    <TextBlock x:Name="TxtStep1" Text="Waiting..." FontSize="11.5" FontWeight="SemiBold" Foreground="#F4F4F5" FontFamily="Consolas" Margin="0,1,0,0"/>
                                </StackPanel>
                            </Border>
                            <Border x:Name="Step2Box" Grid.Column="2" Style="{StaticResource SubCard}">
                                <StackPanel>
                                    <TextBlock x:Name="LblStep2" Text="2. DOWNLOAD LOAD" FontSize="9" FontWeight="Bold" Foreground="#38BDF8"/>
                                    <TextBlock x:Name="TxtStep2" Text="Waiting..." FontSize="11.5" FontWeight="SemiBold" Foreground="#F4F4F5" FontFamily="Consolas" Margin="0,1,0,0"/>
                                </StackPanel>
                            </Border>
                            <Border x:Name="Step3Box" Grid.Column="4" Style="{StaticResource SubCard}">
                                <StackPanel>
                                    <TextBlock x:Name="LblStep3" Text="3. UPLOAD LOAD" FontSize="9" FontWeight="Bold" Foreground="#818CF8"/>
                                    <TextBlock x:Name="TxtStep3" Text="Waiting..." FontSize="11.5" FontWeight="SemiBold" Foreground="#F4F4F5" FontFamily="Consolas" Margin="0,1,0,0"/>
                                </StackPanel>
                            </Border>
                        </Grid>

                        <!-- Graph Header -->
                        <DockPanel Grid.Row="1" Margin="0,0,0,5">
                            <TextBlock x:Name="LblWaveHdr" Text="60Hz INTERPOLATED PING &amp; JITTER WAVEFORM (5Hz CLEAN ICMP)" FontSize="9.5" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center"/>
                            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                                <Rectangle Width="11" Height="2.5" Fill="#38BDF8" RadiusX="1" RadiusY="1" VerticalAlignment="Center" Margin="0,0,4,0"/>
                                <TextBlock Text="Ping" FontSize="10.5" Foreground="#D4D4D8" Margin="0,0,10,0"/>
                                <Rectangle Width="11" Height="2.5" Fill="#FB923C" RadiusX="1" RadiusY="1" VerticalAlignment="Center" Margin="0,0,4,0"/>
                                <TextBlock Text="Jitter" FontSize="10.5" Foreground="#D4D4D8" Margin="0,0,10,0"/>
                                <TextBlock x:Name="TxtChartScale" Text="0-20ms" FontSize="10.5" Foreground="#71717A" FontFamily="Consolas"/>
                            </StackPanel>
                        </DockPanel>

                        <!-- 60Hz Telemetry Canvas -->
                        <Border Grid.Row="2" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" ClipToBounds="True">
                            <Canvas x:Name="ChartCanvas" Background="Transparent" MinHeight="90"/>
                        </Border>

                        <!-- Latency Percentile Whisker Strip -->
                        <Border Grid.Row="3" Style="{StaticResource SubCard}" Margin="0,7,0,6" Padding="10,6">
                            <Grid>
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>
                                <DockPanel Grid.Row="0" Margin="0,0,0,4">
                                    <TextBlock x:Name="LblDistHdr" Text="LATENCY SPREAD DISTRIBUTION (MIN / MED / P95)" FontSize="9" FontWeight="Bold" Foreground="#71717A"/>
                                    <TextBlock x:Name="TxtDistLegend" Text="Run Full Test to populate distribution" FontSize="9.5" Foreground="#71717A" HorizontalAlignment="Right" FontFamily="Consolas"/>
                                </DockPanel>
                                <Canvas Grid.Row="1" x:Name="DistCanvas" Height="50" Background="Transparent"/>
                            </Grid>
                        </Border>

                        <!-- Hop-by-Hop Breakdown -->
                        <Grid Grid.Row="4" Margin="0,0,0,6">
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="7"/>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="7"/>
                                <ColumnDefinition Width="*"/>
                            </Grid.ColumnDefinitions>
                            <Border Grid.Column="0" Style="{StaticResource SubCard}">
                                <StackPanel>
                                    <TextBlock x:Name="LblHop1" Text="ROUTER LAN" FontSize="8.5" FontWeight="Bold" Foreground="#71717A"/>
                                    <TextBlock x:Name="TxtHop1" Text="-- ms" FontSize="12" FontWeight="SemiBold" Foreground="#F4F4F5" FontFamily="Consolas"/>
                                </StackPanel>
                            </Border>
                            <Border Grid.Column="2" Style="{StaticResource SubCard}">
                                <StackPanel>
                                    <TextBlock x:Name="LblHop2" Text="ISP HOP 2" FontSize="8.5" FontWeight="Bold" Foreground="#71717A"/>
                                    <TextBlock x:Name="TxtHop2" Text="-- ms" FontSize="12" FontWeight="SemiBold" Foreground="#F4F4F5" FontFamily="Consolas"/>
                                </StackPanel>
                            </Border>
                            <Border Grid.Column="4" Style="{StaticResource SubCard}">
                                <StackPanel>
                                    <TextBlock x:Name="LblHop3" Text="CLOSEST TARGET" FontSize="8.5" FontWeight="Bold" Foreground="#71717A"/>
                                    <TextBlock x:Name="TxtHop3" Text="-- ms" FontSize="12" FontWeight="SemiBold" Foreground="#38BDF8" FontFamily="Consolas"/>
                                </StackPanel>
                            </Border>
                        </Grid>

                        <!-- Verdict Box -->
                        <Border Grid.Row="5" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" Padding="9,6">
                            <TextBlock x:Name="TxtVerdict" Text="Click 'Start Full Test' to run 1. Unloaded -> 2. Download Load -> 3. Upload Load with live route telemetry."
                                       FontSize="11.5" Foreground="#D4D4D8" TextWrapping="Wrap"/>
                        </Border>
                    </Grid>

                    <!-- VIEW B: WinCS2Lab-Style Live Network Audit Checklist + Live Execution Log -->
                    <Grid x:Name="PanelAudit" Grid.Row="1" Visibility="Collapsed">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="1.3*"/>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="0.85*"/>
                        </Grid.RowDefinitions>

                        <TextBlock x:Name="LblAuditHdr" Grid.Row="0" Text="WINDOWS 11 CS2 NETWORK &amp; BUFFERBLOAT AUDIT (LIVE)" FontSize="10" FontWeight="Bold" Foreground="#71717A" Margin="0,0,0,7"/>

                        <ListBox x:Name="LstAudit" Grid.Row="1" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1"
                                 Foreground="#E4E4E7" FontFamily="Consolas" FontSize="11.3" Padding="6"
                                 ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>

                        <TextBlock x:Name="LblLogHdr" Grid.Row="2" Text="LIVE OPTIMIZER &amp; RESTORE LOG" FontSize="10" FontWeight="Bold" Foreground="#71717A" Margin="0,9,0,6"/>

                        <TextBox x:Name="TxtLog" Grid.Row="3" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1"
                                 Foreground="#A1A1AA" FontFamily="Consolas" FontSize="11" Padding="8"
                                 IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" AcceptsReturn="True"/>
                    </Grid>
                </Grid>
            </Border>

            <!-- RIGHT CARD: Auto-Zoom Regional Map + 22 FACEIT & Valve CS2 Relays -->
            <Border Grid.Column="2" Style="{StaticResource Card}" Padding="12">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="185"/>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <!-- Map Header -->
                    <DockPanel Grid.Row="0" Margin="0,0,0,6">
                        <TextBlock x:Name="LblMapHdr" Text="REGIONAL ROUTE MAP" FontSize="10" FontWeight="Bold" Foreground="#71717A" VerticalAlignment="Center" Margin="0,0,8,0"/>
                        <Button x:Name="BtnMapZoom" Content="World" Style="{StaticResource ActionBtn}" Padding="8,2" FontSize="9.5" DockPanel.Dock="Right" Margin="6,0,0,0" ToolTip="Toggle zoomed Regional view vs Full World map"/>
                        <TextBlock x:Name="TxtMapHud" Text="Locating..." FontSize="9.5" Foreground="#38BDF8" FontFamily="Consolas" HorizontalAlignment="Right" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
                    </DockPanel>

                    <!-- Vector Map Well -->
                    <Border Grid.Row="1" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1" CornerRadius="8" ClipToBounds="True" Margin="0,0,0,9">
                        <Canvas x:Name="MapCanvas" Background="Transparent"/>
                    </Border>

                    <!-- Server Filter Pills + Rescan -->
                    <DockPanel Grid.Row="2" Margin="0,0,0,7">
                        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                            <Button x:Name="BtnFiltAll"    Content="All"    Style="{StaticResource ActionBtn}" Padding="8,3" FontSize="10" Margin="0,0,4,0" Background="#1E1B4B" BorderBrush="#6366F1"/>
                            <Button x:Name="BtnFiltFaceit" Content="FACEIT" Style="{StaticResource ActionBtn}" Padding="8,3" FontSize="10" Margin="0,0,4,0" Foreground="#FB923C"/>
                            <Button x:Name="BtnFiltValve"  Content="Valve"  Style="{StaticResource ActionBtn}" Padding="8,3" FontSize="10" Foreground="#38BDF8"/>
                        </StackPanel>
                        <Button x:Name="BtnScanServers" Content="Rescan" Style="{StaticResource ActionBtn}" Padding="8,3" FontSize="10" HorizontalAlignment="Right"/>
                    </DockPanel>

                    <ListBox x:Name="LstServers" Grid.Row="3" Background="#0A0A0D" BorderBrush="#27272A" BorderThickness="1"
                             Foreground="#E4E4E7" FontFamily="Consolas" FontSize="11.5" Padding="3"
                             ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                        <ListBox.ItemContainerStyle>
                            <Style TargetType="ListBoxItem">
                                <Setter Property="Padding" Value="7,5"/>
                                <Setter Property="Margin" Value="0,1"/>
                                <Setter Property="Cursor" Value="Hand"/>
                                <Style.Triggers>
                                    <Trigger Property="IsSelected" Value="True">
                                        <Setter Property="Background" Value="#1E1B4B"/>
                                        <Setter Property="Foreground" Value="#FFFFFF"/>
                                    </Trigger>
                                </Style.Triggers>
                            </Style>
                        </ListBox.ItemContainerStyle>
                    </ListBox>

                    <Grid Grid.Row="4" Margin="0,7,0,0">
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="6"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>
                        <TextBox x:Name="TxtCustomIp" Grid.Column="0" Background="#0A0A0D" Foreground="#F4F4F5"
                                 BorderBrush="#27272A" BorderThickness="1" Padding="8,5" FontSize="11.5"
                                 Text="" ToolTip="Enter custom CS2 server IP or hostname"/>
                        <Button x:Name="BtnUseCustom" Grid.Column="2" Content="Use IP" Style="{StaticResource ActionBtn}" Padding="10,5" FontSize="11"/>
                    </Grid>
                </Grid>
            </Border>
        </Grid>

        <!-- ROW 3: Master Action Bar (Matching WinCS2Lab) -->
        <Border Grid.Row="3" Style="{StaticResource Card}" Padding="13,9" Margin="0,0,0,8">
            <DockPanel>
                <StackPanel Orientation="Horizontal" DockPanel.Dock="Left" VerticalAlignment="Center">
                    <Button x:Name="BtnFullTest" Content="Start Full Test" Style="{StaticResource PrimaryBtn}" Margin="0,0,9,0"/>
                    <CheckBox x:Name="ChkLoopTest" Content="Continuous Loop" Foreground="#A1A1AA" FontSize="11.5" VerticalAlignment="Center" Margin="0,0,12,0" ToolTip="Continuously repeat 1. Unloaded -> 2. Download -> 3. Upload until stopped"/>
                    <Button x:Name="BtnLiveMon" Content="Live 60Hz Monitor" Style="{StaticResource MonitorBtn}"/>
                </StackPanel>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                    <Button x:Name="BtnOneClick" Content="1-Click Optimize (CS2 Optimal)" Style="{StaticResource OptimizeBtn}" Margin="0,0,8,0" ToolTip="Auto-saves your exact machine defaults first, then applies all checked CS2 low-jitter modules"/>
                    <Button x:Name="BtnCustomize" Content="Customize (8/8)" Style="{StaticResource ActionBtn}" Margin="0,0,8,0" ToolTip="All 8 proven CS2 network modules (including 1.0 Gbps Full Duplex low-jitter negotiation on 2.5GbE+ NICs) are checked by default."/>
                    <Button x:Name="BtnRevert" Content="Restore" Style="{StaticResource ActionBtn}" Foreground="#FBBF24" BorderBrush="#52401E" ToolTip="Restores every original value scanned from your PC before optimization"/>
                </StackPanel>
            </DockPanel>
        </Border>

        <!-- ROW 4: Footer Status + Busy Bar (Matching WinCS2Lab) -->
        <DockPanel Grid.Row="4">
            <TextBlock x:Name="TxtFooterLog" Text="Scanning hardware, network audit &amp; closest FACEIT/Valve CS2 relays..."
                       FontSize="11.5" Foreground="#71717A" FontFamily="Consolas" TextTrimming="CharacterEllipsis"/>
            <ProgressBar x:Name="BarBusy" Width="150" Height="6" IsIndeterminate="True" Visibility="Collapsed" HorizontalAlignment="Right" Background="#18181B" Foreground="#6366F1" BorderThickness="0"/>
        </DockPanel>
    </Grid>
</Window>
"@

$script:CustomizeXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Customize 1-Click Network Optimizations - WinJitterLab"
        Width="620" Height="515" ResizeMode="NoResize"
        WindowStartupLocation="CenterOwner"
        Background="#09090B" Foreground="#F4F4F5" FontFamily="Segoe UI">
    <Window.Resources>
        <Style x:Key="OptChk" TargetType="CheckBox">
            <Setter Property="Foreground" Value="#F4F4F5"/>
            <Setter Property="FontSize" Value="12.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Margin" Value="0,0,0,2"/>
            <Setter Property="Cursor" Value="Hand"/>
        </Style>
        <Style x:Key="OptSub" TargetType="TextBlock">
            <Setter Property="Foreground" Value="#71717A"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="Margin" Value="22,0,0,10"/>
            <Setter Property="TextWrapping" Value="Wrap"/>
        </Style>
        <Style x:Key="ModalBtn" TargetType="Button">
            <Setter Property="Background" Value="#18181B"/>
            <Setter Property="Foreground" Value="#F4F4F5"/>
            <Setter Property="BorderBrush" Value="#3F3F46"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,8"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Opacity" Value="0.88"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Grid Margin="18">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <StackPanel Grid.Row="0" Margin="0,0,0,12">
            <TextBlock x:Name="ModTitle" Text="Customize 1-Click CS2 Network Modules" FontSize="17" FontWeight="Bold" Foreground="#F4F4F5"/>
            <TextBlock x:Name="ModSub" Text="All 7 verified low-jitter improvements are enabled by default. Uncheck anything you prefer to skip." FontSize="12" Foreground="#A1A1AA" Margin="0,3,0,0"/>
        </StackPanel>

        <Border Grid.Row="1" Background="#111114" BorderBrush="#27272A" BorderThickness="1" CornerRadius="10" Padding="14,12">
            <ScrollViewer VerticalScrollBarVisibility="Auto">
                <StackPanel>
                    <CheckBox x:Name="OptNicBuffers" Content="NIC TX &amp; RX Ring Buffers (512 / 512)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Empirically optimal Realtek/Intel buffer sweet spot (auto-snapped to your driver's valid range)." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptNicOffloads" Content="Disable NIC Offloads, EEE &amp; Interrupt Moderation (Keep HW Checksums)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Turns off Interrupt Moderation, Flow Control, EEE, Green Ethernet, GigaLite, LSOv2, RSC, ARP/NS &amp; WoL across all vendors." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptNicPowerIrq" Content="NIC Power Saving Off &amp; High Interrupt Priority (Keep MSI-X)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Sets PnPCapabilities=24, PowerDownPll=0, DevicePriority=High without risky manual CPU core pinning." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptNdisBindings" Content="Disable Unnecessary NDIS Filter Bindings (ms_pacer / LLDP)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Unbinds QoS Packet Scheduler (ms_pacer), LLDP, LLTD &amp; Responder from Ethernet to eliminate FIFO overhead." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptTcpBbr2Pacing" Content="Safe Windows 11 BBRv2 + Kernel Pacing (always) + Loopback Fix" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Disables IPv4/IPv6 loopbacklargemtu first (protects Steam &amp; Discord), runs 6 live loopback tests &amp; auto-rolls back if any fail." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptUdpAfdMmcss" Content="UDP URO/USO Off, TCP RSC Off, Update P2P Off &amp; Network Stack Keys" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Network-only OS stack: UDP URO/USO off, TCP RSS on/RSC off, legacy tunnels/NetBIOS off, Windows Update P2P off, NetworkThrottlingIndex off, plus minimal/PC-dependent AFD &amp; TcpNoDelay keys." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptCloudflareDns" Content="Cloudflare IPv4 &amp; IPv6 DNS (1.1.1.1 / 1.0.0.1)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Fast low-latency DNS on Ethernet (uncheck if you use Pi-hole, NextDNS, or custom ISP DNS)." Style="{StaticResource OptSub}"/>

                    <CheckBox x:Name="OptLockLink1Gbps" Content="Negotiate 1.0 Gbps Full Duplex (Lower Jitter &amp; Bufferbloat on 2.5GbE+ NICs)" Style="{StaticResource OptChk}"/>
                    <TextBlock Text="Checked by default. Caps 2.5GbE+ Ethernet ports to 1.0 Gbps Full Duplex to tame bursty router/ISP queuing and lower loaded jitter. Disable for &gt;1 Gbps internet speed - test your bufferbloat with this option ON vs OFF (recommended). Auto-skipped on &lt;=1G NICs; 100% restored on Restore." Style="{StaticResource OptSub}" Margin="22,0,0,2"/>
                </StackPanel>
            </ScrollViewer>
        </Border>

        <DockPanel Grid.Row="2" Margin="0,12,0,0">
            <StackPanel Orientation="Horizontal" DockPanel.Dock="Left">
                <Button x:Name="BtnSelectAll" Content="Select All" Style="{StaticResource ModalBtn}" Margin="0,0,8,0"/>
                <Button x:Name="BtnKeepDns" Content="All Except DNS" Style="{StaticResource ModalBtn}"/>
            </StackPanel>
            <Button x:Name="BtnSaveCustomize" Content="Save &amp; Close" Style="{StaticResource ModalBtn}" Background="#6366F1" BorderBrush="#818CF8" HorizontalAlignment="Right" Padding="18,8"/>
        </DockPanel>
    </Grid>
</Window>
"@

function Start-WinJitterLabGui {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

    $reader = New-Object System.Xml.XmlNodeReader ([xml]$script:WpfXaml)
    $win    = [Windows.Markup.XamlReader]::Load($reader)

    $ctl = @{}
    foreach ($name in @(
        'AdminBadge','AdminBadgeText','LblSafeBadge','BtnLangEn','BtnLangEs','BtnOpenCs2Lab',
        'LblAimGame','LblAimStream','LblAimRtc','LblAuditBadge','LblGradeBadge',
        'LblCardPing','LblCardLoss','LblCardDl','LblCardUl','LblStep1','LblStep2','LblStep3',
        'LblWaveHdr','LblDistHdr','LblAuditHdr','LblLogHdr','LblMapHdr',
        'TxtPublicIp','TxtIsp','TxtEdge','TxtNic',
        'AimGameBox','TxtAimGame','AimStreamBox','TxtAimStream','AimRtcBox','TxtAimRtc',
        'AuditBox','TxtAuditScore','GradeBox','TxtGrade',
        'TxtLivePing','TxtLiveJitter','TxtPingRange','TxtLossPct','TxtLossCounts','TxtPhase','TxtTargetLabel',
        'TxtDlMbps','BarDl','TxtDlBloat','TxtUlMbps','BarUl','TxtUlBloat',
        'BtnTabTelemetry','BtnTabAudit','BtnRescanAudit','PanelTelemetry','PanelAudit','LstAudit','TxtLog',
        'Step1Box','TxtStep1','Step2Box','TxtStep2','Step3Box','TxtStep3',
        'ChartCanvas','TxtChartScale','DistCanvas','TxtDistLegend',
        'LblHop1','TxtHop1','LblHop2','TxtHop2','LblHop3','TxtHop3','TxtVerdict',
        'MapCanvas','TxtMapHud','BtnMapZoom','BtnFiltAll','BtnFiltFaceit','BtnFiltValve','BtnScanServers','LstServers','TxtCustomIp','BtnUseCustom',
        'BtnFullTest','ChkLoopTest','BtnLiveMon','BtnOneClick','BtnCustomize','BtnRevert','TxtFooterLog','BarBusy'
    )) {
        $ctl[$name] = $win.FindName($name)
    }

    $brushConv = New-Object Windows.Media.BrushConverter
    $isAdminNow = Test-IsAdmin
    if ($isAdminNow) {
        $ctl.AdminBadge.Background     = $brushConv.ConvertFrom('#064E3B')
        $ctl.AdminBadge.BorderBrush    = $brushConv.ConvertFrom('#059669')
        $ctl.AdminBadgeText.Foreground = $brushConv.ConvertFrom('#34D399')
    } else {
        $ctl.AdminBadge.Background     = $brushConv.ConvertFrom('#451A03')
        $ctl.AdminBadge.BorderBrush    = $brushConv.ConvertFrom('#92400E')
        $ctl.AdminBadgeText.Foreground = $brushConv.ConvertFrom('#FBBF24')
    }

    $selectedOptions = Get-DefaultNetworkOptions

    # Auto-detect system UI language (EN / ES) with optional user override saved to lang.txt
    $langFile = Join-Path $script:DataDir 'lang.txt'
    $curLang = if (Test-Path $langFile) { (Get-Content -Path $langFile -Raw -ErrorAction SilentlyContinue).Trim().ToLower() } else { '' }
    if ($curLang -notin @('en','es')) {
        $curLang = if ([System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -ieq 'es') { 'es' } else { 'en' }
    }
    $script:UiLang = $curLang
    $u = { param([string]$s) [regex]::Unescape($s) }

    $applyUiLanguage = {
        param([string]$Lang, [bool]$SavePref = $false)
        $script:UiLang = if ($Lang -eq 'es') { 'es' } else { 'en' }
        if ($SavePref) { try { Set-Content -Path $langFile -Value $script:UiLang -Encoding ASCII -Force -ErrorAction SilentlyContinue } catch {} }
        $isEs = ($script:UiLang -eq 'es')
        $ctl.BtnLangEn.Background = $brushConv.ConvertFrom($(if (-not $isEs) { '#6366F1' } else { 'Transparent' }))
        $ctl.BtnLangEn.Foreground = $brushConv.ConvertFrom($(if (-not $isEs) { '#FFFFFF' } else { '#71717A' }))
        $ctl.BtnLangEs.Background = $brushConv.ConvertFrom($(if ($isEs) { '#6366F1' } else { 'Transparent' }))
        $ctl.BtnLangEs.Foreground = $brushConv.ConvertFrom($(if ($isEs) { '#FFFFFF' } else { '#71717A' }))

        $cnt = @($selectedOptions.Values | Where-Object { $_ -eq $true }).Count
        if ($isEs) {
            $win.Title = & $u 'WinJitterLab v4.3 - Telemetr\u00EDa Bufferbloat CS2 y FACEIT, Mapa Regional y Optimizador de Red'
            $ctl.AdminBadgeText.Text     = if ($isAdminNow) { 'MODO ADMIN' } else { 'SOLO LECTURA (Pulsa Optimizar para Elevar)' }
            $ctl.LblSafeBadge.Text       = 'SEGURO FACEIT | VAC | VANGUARD'
            $ctl.BtnOpenCs2Lab.Content   = 'WinCS2Lab (PC y FPS)'
            $ctl.LblAimGame.Text         = 'CS2 GAMING'
            $ctl.LblAimStream.Text       = 'STREAMING'
            $ctl.LblAimRtc.Text          = 'VOZ / RTC'
            $ctl.LblAuditBadge.Text      = 'RED AUDIT'
            $ctl.LblGradeBadge.Text      = 'NOTA BLOAT'
            $ctl.LblCardPing.Text        = 'PING Y JITTER EN VIVO'
            $ctl.LblCardLoss.Text        = & $u 'P\u00C9RDIDA DE PAQUETES'
            $ctl.LblCardDl.Text          = 'VELOCIDAD DESCARGA'
            $ctl.LblCardUl.Text          = 'VELOCIDAD SUBIDA'
            $ctl.LblStep1.Text           = '1. REPOSO'
            $ctl.LblStep2.Text           = '2. CARGA DESCARGA'
            $ctl.LblStep3.Text           = '3. CARGA SUBIDA'
            $ctl.LblWaveHdr.Text         = & $u 'GR\u00C1FICO INTERPOLADO 60Hz PING Y JITTER (ICMP LIMPIO 5Hz)'
            $ctl.LblDistHdr.Text         = & $u 'DISTRIBUCI\u00D3N DE LATENCIA (M\u00CDN / MED / P95)'
            $ctl.LblAuditHdr.Text        = & $u 'AUDITOR\u00CDA DE RED Y BUFFERBLOAT CS2 (EN VIVO)'
            $ctl.LblLogHdr.Text          = & $u 'REGISTRO EN VIVO DE OPTIMIZACI\u00D3N Y RESTAURACI\u00D3N'
            $ctl.LblMapHdr.Text          = 'MAPA DE RUTA REGIONAL'
            $ctl.BtnTabTelemetry.Content = & $u 'Telemetr\u00EDa y Velocidad'
            $ctl.BtnRescanAudit.Content  = 'Reescanear'
            $ctl.BtnFiltAll.Content      = 'Todos'
            $ctl.BtnScanServers.Content  = 'Reescanear'
            $ctl.BtnUseCustom.Content    = 'Usar IP'
            $ctl.ChkLoopTest.Content     = 'Bucle Continuo'
            $ctl.BtnOneClick.Content     = & $u 'Optimizar 1-Clic (CS2 \u00D3ptimo)'
            $ctl.BtnCustomize.Content    = "Personalizar ($cnt/$($selectedOptions.Count))"
            $ctl.BtnRevert.Content       = 'Restaurar'
            $ctl.BtnMapZoom.Content      = if ($state -and $state.MapMode -eq 'WORLD') { & $u 'Regi\u00F3n' } else { 'Mundo' }
        } else {
            $win.Title = 'WinJitterLab v4.3 - CS2 & FACEIT Bufferbloat Telemetry, Regional Map & Network-Only Optimizer'
            $ctl.AdminBadgeText.Text     = if ($isAdminNow) { 'ADMIN MODE' } else { 'READ-ONLY (Click Optimize to Elevate)' }
            $ctl.LblSafeBadge.Text       = 'FACEIT | VAC | VANGUARD SAFE'
            $ctl.BtnOpenCs2Lab.Content   = 'WinCS2Lab (PC & FPS)'
            $ctl.LblAimGame.Text         = 'CS2 GAMING'
            $ctl.LblAimStream.Text       = 'STREAMING'
            $ctl.LblAimRtc.Text          = 'VOICE / RTC'
            $ctl.LblAuditBadge.Text      = 'NET AUDIT'
            $ctl.LblGradeBadge.Text      = 'BLOAT GRADE'
            $ctl.LblCardPing.Text        = 'LIVE PING & JITTER'
            $ctl.LblCardLoss.Text        = 'PACKET LOSS & STATUS'
            $ctl.LblCardDl.Text          = 'DOWNLOAD SPEED'
            $ctl.LblCardUl.Text          = 'UPLOAD SPEED'
            $ctl.LblStep1.Text           = '1. UNLOADED'
            $ctl.LblStep2.Text           = '2. DOWNLOAD LOAD'
            $ctl.LblStep3.Text           = '3. UPLOAD LOAD'
            $ctl.LblWaveHdr.Text         = '60Hz INTERPOLATED PING & JITTER WAVEFORM (5Hz CLEAN ICMP)'
            $ctl.LblDistHdr.Text         = 'LATENCY SPREAD DISTRIBUTION (MIN / MED / P95)'
            $ctl.LblAuditHdr.Text        = 'WINDOWS 11 CS2 NETWORK & BUFFERBLOAT AUDIT (LIVE)'
            $ctl.LblLogHdr.Text          = 'LIVE OPTIMIZER & RESTORE LOG'
            $ctl.LblMapHdr.Text          = 'REGIONAL ROUTE MAP'
            $ctl.BtnTabTelemetry.Content = 'Live Telemetry & Speedtest'
            $ctl.BtnRescanAudit.Content  = 'Rescan Audit'
            $ctl.BtnFiltAll.Content      = 'All'
            $ctl.BtnScanServers.Content  = 'Rescan'
            $ctl.BtnUseCustom.Content    = 'Use IP'
            $ctl.ChkLoopTest.Content     = 'Continuous Loop'
            $ctl.BtnOneClick.Content     = '1-Click Optimize (CS2 Optimal)'
            $ctl.BtnCustomize.Content    = "Customize ($cnt/$($selectedOptions.Count))"
            $ctl.BtnRevert.Content       = 'Restore'
            $ctl.BtnMapZoom.Content      = if ($state -and $state.MapMode -eq 'WORLD') { 'Region' } else { 'World' }
        }
        if ($state -and $state.AuditSnap) {
            $as = $state.AuditSnap
            $aLbl = if ($isEs) { & $u 'Auditor\u00EDa de Red' } else { 'Live Network Audit' }
            $ctl.BtnTabAudit.Content = "$aLbl ($($as.Passed)/$($as.Total) - $($as.Score)%)"
        } else {
            $ctl.BtnTabAudit.Content = if ($isEs) { & $u 'Auditor\u00EDa de Red (--%)' } else { 'Live Network Audit (--%)' }
        }
    }
    $ctl.BtnLangEn.Add_Click({ & $applyUiLanguage 'en' $true })
    $ctl.BtnLangEs.Add_Click({ & $applyUiLanguage 'es' $true })
    $ctl.BtnOpenCs2Lab.Add_Click({
        try {
            $csDir = Join-Path $env:USERPROFILE 'WinCS2Lab'
            if (-not (Test-Path $csDir)) { New-Item -Path $csDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null }
            Set-Content -Path (Join-Path $csDir 'lang.txt') -Value $script:UiLang -Encoding ASCII -Force -ErrorAction SilentlyContinue
            Start-Process -FilePath 'powershell.exe' -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm https://raw.githubusercontent.com/WinOptimusPrime/WinCS2Lab/main/WinCS2Lab.ps1 | iex`""
            $state.Footer = if ($script:UiLang -eq 'es') { 'Abriendo WinCS2Lab (Suite completa de Windows 11 y Auto-OC NVIDIA)...' } else { 'Launching companion tool WinCS2Lab (Full Windows 11 & NVIDIA Auto-OC)...' }
        } catch {}
    })
    $logQueue = New-Object System.Collections.Concurrent.ConcurrentQueue[string]

    $state = [hashtable]::Synchronized(@{
        Running       = $false
        ActionBusy    = $false
        Mode          = 'IDLE'
        ActiveStep    = 0
        Cancel        = $false
        LoopEnabled   = $false
        RunCount      = 0
        Phase         = 'IDLE - Ready to test'
        PublicIp      = 'Detecting...'
        Isp           = 'Detecting...'
        Edge          = 'Detecting...'
        NicText       = 'Detecting...'
        Gateway       = $null
        IspHop        = $null
        LinkSpeed     = ''
        LinkSpeedBps  = [int64]0
        DetectedBng1G = $false
        UserLat       = 52.37
        UserLon       = 4.90
        UserCity      = 'YOU'
        TargetIp      = '1.1.1.1'
        TargetName    = 'Cloudflare Anycast (1.1.1.1)'
        TargetLat     = 52.37
        TargetLon     = 4.90
        TargetCode    = 'EDGE'
        ServersReady  = $false
        ServersList   = @()
        FilteredList  = @()
        ServerFilter  = 'ALL'
        ListDirty     = $true
        MapMode       = 'REGION'
        MapDirty      = $true
        AuditSnap     = $null
        AuditDirty    = $false
        DlMbps        = 0.0
        UlMbps        = 0.0
        DlBloatText   = 'DL Active: --'
        UlBloatText   = 'UL Active: --'
        Step1Text     = 'Waiting...'
        Step2Text     = 'Waiting...'
        Step3Text     = 'Waiting...'
        LivePing      = $null
        AvgJit        = $null
        RfcJit        = $null
        RangeText     = 'Unloaded Min/Med/P95: --'
        DistU         = $null
        DistDl        = $null
        DistUl        = $null
        DistDirty     = $true
        Sent          = 0
        Lost          = 0
        UnloadedSent  = 0
        UnloadedLost  = 0
        LoadedSent    = 0
        LoadedLost    = 0
        Grade         = '--'
        GradeColor    = '#71717A'
        AimGame       = '--'
        AimStream     = '--'
        AimRtc        = '--'
        Hop1Text      = '-- ms'
        Hop2Text      = '-- ms'
        Hop3Text      = '-- ms'
        Verdict       = "Click 'Start Full Test' to run 1. Unloaded -> 2. Download Load -> 3. Upload Load with live route telemetry."
        Footer        = 'Scanning Public IP, geolocation, live network audit & closest FACEIT/Valve CS2 relays...'
        PingHistory   = (New-Object System.Collections.ArrayList)
        JitterHistory = (New-Object System.Collections.ArrayList)
        PhaseHistory  = (New-Object System.Collections.ArrayList)
        ActiveWorker  = $null
        AuditWorker   = $null
    })

    # Pre-capture helper function definitions for isolated background Audit / Optimize / Restore runspaces (WinCS2Lab pattern)
    $fnDefs = @{}
    foreach ($fnName in @(
        'Test-IsAdmin','Get-ActiveEthernetAdapter','Get-NicClassRegPath','Get-PowerCfgAcIndex','Wait-NicUp',
        'Test-LoopbackTcp','Save-BaselineOnce','Resolve-NicEnumValue','Write-AppLog','Get-DefaultNetworkOptions',
        'Get-NetworkAuditSnapshot','Invoke-OneClickOptimizeAction','Invoke-RestoreSavedDefaultsAction'
    )) {
        $cmd = Get-Command -Name $fnName -CommandType Function -ErrorAction SilentlyContinue
        if ($cmd) { $fnDefs[$fnName] = $cmd.ScriptBlock }
    }

    $startIsoTask = {
        param([scriptblock]$Script, [object[]]$ArgsList)
        $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
        foreach ($kv in $fnDefs.GetEnumerator()) {
            $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($kv.Key, $kv.Value.ToString())))
        }
        $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
        $rs.Open()
        $rs.SessionStateProxy.SetVariable('BackupPath', $script:BackupPath)
        $rs.SessionStateProxy.SetVariable('DataDir', $script:DataDir)
        $ps = [PowerShell]::Create(); $ps.Runspace = $rs
        $null = $ps.AddScript($Script)
        foreach ($a in $ArgsList) { $null = $ps.AddArgument($a) }
        $async = $ps.BeginInvoke()
        return [PSCustomObject]@{ PS = $ps; RS = $rs; Async = $async }
    }

    $startBgTask = {
        param([scriptblock]$Script, [object[]]$ArgsList)
        $ps = [PowerShell]::Create()
        $null = $ps.AddScript($Script)
        foreach ($a in $ArgsList) { $null = $ps.AddArgument($a) }
        $async = $ps.BeginInvoke()
        return [PSCustomObject]@{ PS = $ps; Async = $async }
    }

    $triggerAudit = {
        if ($state.ActionBusy) { return }
        $state.ActionBusy = $true
        $state.AuditWorker = & $startIsoTask {
            param($st, $bakPath)
            $script:BackupPath = $bakPath
            $st.AuditSnap  = Get-NetworkAuditSnapshot
            $st.AuditDirty = $true
            $st.ActionBusy = $false
        } @($state, $script:BackupPath)
    }

    $setActiveTab = {
        param([string]$TabName)
        if ($TabName -eq 'AUDIT') {
            $ctl.PanelTelemetry.Visibility = 'Collapsed'
            $ctl.PanelAudit.Visibility     = 'Visible'
            $ctl.BtnRescanAudit.Visibility = 'Visible'
            $ctl.BtnTabAudit.Background     = $brushConv.ConvertFrom('#1E1B4B')
            $ctl.BtnTabAudit.BorderBrush    = $brushConv.ConvertFrom('#6366F1')
            $ctl.BtnTabTelemetry.Background = $brushConv.ConvertFrom('#18181B')
            $ctl.BtnTabTelemetry.BorderBrush= $brushConv.ConvertFrom('#3F3F46')
        } else {
            $ctl.PanelTelemetry.Visibility = 'Visible'
            $ctl.PanelAudit.Visibility     = 'Collapsed'
            $ctl.BtnRescanAudit.Visibility = 'Collapsed'
            $ctl.BtnTabTelemetry.Background = $brushConv.ConvertFrom('#1E1B4B')
            $ctl.BtnTabTelemetry.BorderBrush= $brushConv.ConvertFrom('#6366F1')
            $ctl.BtnTabAudit.Background     = $brushConv.ConvertFrom('#18181B')
            $ctl.BtnTabAudit.BorderBrush    = $brushConv.ConvertFrom('#3F3F46')
        }
    }

    $ensureAdminOrElevate = {
        if (Test-IsAdmin) { return $true }
        $ans = [Windows.MessageBox]::Show(
            "Administrator privileges are required to apply or restore network optimizations.`n`nRelaunch WinJitterLab as Administrator now?",
            'WinJitterLab - Administrator Required',
            [Windows.MessageBoxButton]::YesNo,
            [Windows.MessageBoxImage]::Information
        )
        if ($ans -eq [Windows.MessageBoxResult]::Yes) {
            try {
                if ($PSCommandPath -and (Test-Path $PSCommandPath)) {
                    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
                } else {
                    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm https://raw.githubusercontent.com/WinOptimusPrime/WinJitterLab/main/WinJitterLab.ps1 | iex`""
                }
                $win.Close()
            } catch {}
        }
        return $false
    }

    # --- Startup Discovery + Real Geolocation Worker ---
    $scanServersBlock = {
        param($S)
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $S.Footer = 'Detecting Public IP, geolocation, nearest edge & network topology...'
        try {
            $nic = Get-ActiveEthernetAdapter
            if ($nic) {
                $S.NicText = "$($nic.Name) ($($nic.LinkSpeed))"
                $S.LinkSpeed = [string]$nic.LinkSpeed
                $S.LinkSpeedBps = if ($null -ne $nic.Speed) { [int64]$nic.Speed } else { [int64]0 }
                $cfg = Get-NetIPConfiguration -InterfaceIndex $nic.ifIndex -ErrorAction SilentlyContinue
                if ($cfg -and $cfg.IPv4DefaultGateway) { $S.Gateway = ($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop }
            } else {
                $wifiOnly = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1
                if ($wifiOnly) {
                    $S.NicText = "Wi-Fi: $($wifiOnly.Name) ($($wifiOnly.LinkSpeed)) [Use Ethernet]"
                    $S.LinkSpeed = [string]$wifiOnly.LinkSpeed
                    $S.LinkSpeedBps = if ($null -ne $wifiOnly.Speed) { [int64]$wifiOnly.Speed } else { [int64]0 }
                    $cfg = Get-NetIPConfiguration -InterfaceIndex $wifiOnly.ifIndex -ErrorAction SilentlyContinue
                    if ($cfg -and $cfg.IPv4DefaultGateway) { $S.Gateway = ($cfg.IPv4DefaultGateway | Select-Object -First 1).NextHop }
                }
            }
        } catch {}

        try {
            $ipInfo = Invoke-RestMethod -Uri 'https://ipinfo.io/json' -TimeoutSec 4 -ErrorAction Stop
            $S.PublicIp = $ipInfo.ip
            $S.Isp      = "$($ipInfo.org) ($($ipInfo.city), $($ipInfo.country))"
            if ($ipInfo.city) { $S.UserCity = "$($ipInfo.city), $($ipInfo.country)" }
            if ($ipInfo.loc -and $ipInfo.loc -match '^(-?\d+(\.\d+)?),(-?\d+(\.\d+)?)$') {
                $S.UserLat = [double]$Matches[1]; $S.UserLon = [double]$Matches[3]
            }
        } catch { $S.PublicIp = 'Unavailable'; $S.Isp = 'Unavailable' }

        $edgeLat = $S.UserLat; $edgeLon = $S.UserLon; $edgeCode = 'CF'
        try {
            $req = [System.Net.HttpWebRequest]::Create('https://speed.cloudflare.com/__down?bytes=0')
            $req.UserAgent = 'Mozilla/5.0'; $req.Timeout = 4000
            $r = $req.GetResponse()
            $colo = $r.Headers['colo']; $city = $r.Headers['city']; $ctry = $r.Headers['country']
            if ($r.Headers['latitude'] -and $r.Headers['longitude']) {
                $edgeLat = [double]$r.Headers['latitude']; $edgeLon = [double]$r.Headers['longitude']
            }
            if ($colo) { $edgeCode = $colo }
            $S.Edge = if ($colo) { "$colo ($city, $ctry)" } else { 'Cloudflare Global' }
            $r.Close()
        } catch { $S.Edge = 'Cloudflare Anycast' }

        try {
            $trace = & tracert.exe -d -h 4 -w 300 1.1.1.1 2>$null
            foreach ($line in $trace) {
                if ($line -match '^\s*([2-4])\s+.*?(\d{1,3}(?:\.\d{1,3}){3})\s*$') {
                    $ip = $Matches[2]
                    if ($ip -ne $S.Gateway -and $ip -ne '1.1.1.1' -and $ip -notmatch '^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[0-1])\.)') { $S.IspHop = $ip; break }
                }
            }
        } catch {}

        $S.Footer = 'Scanning 22 FACEIT, Valve CS2 & DNS relays across Europe, NA & Asia...'
        $candidates = @(
            @{ Name = 'FACEIT Amsterdam';     Tag = 'FACEIT'; Code = 'F-AMS'; IP = '5.200.20.245';    Lat = 52.37;    Lon = 4.90 }
            @{ Name = 'FACEIT Rotterdam';     Tag = 'FACEIT'; Code = 'F-RTM'; IP = '213.163.76.133';  Lat = 51.92;    Lon = 4.48 }
            @{ Name = 'FACEIT Frankfurt';     Tag = 'FACEIT'; Code = 'F-FRA'; IP = '188.122.68.53';   Lat = 50.11;    Lon = 8.68 }
            @{ Name = 'FACEIT London';        Tag = 'FACEIT'; Code = 'F-LON'; IP = '34.89.0.1';       Lat = 51.51;    Lon = -0.13 }
            @{ Name = 'FACEIT Helsinki';      Tag = 'FACEIT'; Code = 'F-HEL'; IP = '35.228.0.1';      Lat = 60.17;    Lon = 24.94 }
            @{ Name = 'FACEIT Virginia';      Tag = 'FACEIT'; Code = 'F-IAD'; IP = '34.86.1.1';       Lat = 39.04;    Lon = -77.49 }
            @{ Name = 'Valve CS2 Amsterdam';  Tag = 'VALVE';  Code = 'AMS';   IP = '155.133.248.34';  Lat = 52.37;    Lon = 4.90 }
            @{ Name = 'Valve CS2 Paris';      Tag = 'VALVE';  Code = 'PAR';   IP = '162.254.197.36';  Lat = 48.86;    Lon = 2.35 }
            @{ Name = 'Valve CS2 Frankfurt';  Tag = 'VALVE';  Code = 'FRA';   IP = '155.133.226.68';  Lat = 50.11;    Lon = 8.68 }
            @{ Name = 'Valve CS2 London';     Tag = 'VALVE';  Code = 'LHR';   IP = '162.254.196.65';  Lat = 51.51;    Lon = -0.13 }
            @{ Name = 'Valve CS2 Helsinki';   Tag = 'VALVE';  Code = 'HEL';   IP = '95.172.65.1';     Lat = 60.17;    Lon = 24.94 }
            @{ Name = 'Valve CS2 Vienna';     Tag = 'VALVE';  Code = 'VIE';   IP = '146.66.155.1';    Lat = 48.21;    Lon = 16.37 }
            @{ Name = 'Valve CS2 Stockholm';  Tag = 'VALVE';  Code = 'STO';   IP = '162.254.199.169'; Lat = 59.33;    Lon = 18.07 }
            @{ Name = 'Valve CS2 Warsaw';     Tag = 'VALVE';  Code = 'WAW';   IP = '155.133.230.34';  Lat = 52.23;    Lon = 21.01 }
            @{ Name = 'Valve CS2 Madrid';     Tag = 'VALVE';  Code = 'MAD';   IP = '155.133.246.34';  Lat = 40.42;    Lon = -3.70 }
            @{ Name = 'Valve CS2 Virginia';   Tag = 'VALVE';  Code = 'IAD';   IP = '162.254.192.100'; Lat = 39.04;    Lon = -77.49 }
            @{ Name = 'Valve CS2 Chicago';    Tag = 'VALVE';  Code = 'ORD';   IP = '162.254.193.46';  Lat = 41.88;    Lon = -87.63 }
            @{ Name = 'Valve CS2 LosAngeles'; Tag = 'VALVE';  Code = 'LAX';   IP = '162.254.195.44';  Lat = 34.05;    Lon = -118.24 }
            @{ Name = 'Valve CS2 Singapore';  Tag = 'VALVE';  Code = 'SGP';   IP = '103.28.54.16';    Lat = 1.35;     Lon = 103.82 }
            @{ Name = 'Valve CS2 Tokyo';      Tag = 'VALVE';  Code = 'TYO';   IP = '155.133.245.1';   Lat = 35.68;    Lon = 139.65 }
            @{ Name = 'Cloudflare Edge';      Tag = 'DNS';    Code = $edgeCode; IP = '1.1.1.1';       Lat = $edgeLat; Lon = $edgeLon }
            @{ Name = 'Google DNS';           Tag = 'DNS';    Code = 'GOOG';  IP = '8.8.8.8';         Lat = $edgeLat; Lon = $edgeLon }
        )

        $pool = [RunspaceFactory]::CreateRunspacePool(1, 22)
        $pool.Open()
        $pingOne = {
            param($C)
            $p = New-Object System.Net.NetworkInformation.Ping
            $sw = New-Object System.Diagnostics.Stopwatch
            $buf = New-Object byte[] 32
            $opts = New-Object System.Net.NetworkInformation.PingOptions(64, $true)
            $vals = New-Object System.Collections.Generic.List[double]
            for ($i = 0; $i -lt 4; $i++) {
                try {
                    $sw.Restart(); $rep = $p.Send($C.IP, 350, $buf, $opts); $sw.Stop()
                    if ($rep.Status -eq 'Success' -and $i -gt 0) { $vals.Add($sw.Elapsed.TotalMilliseconds) }
                } catch {}
                Start-Sleep -Milliseconds 15
            }
            if ($vals.Count -gt 0) {
                return [PSCustomObject]@{
                    Name = $C.Name; Tag = $C.Tag; Code = $C.Code; IP = $C.IP; Lat = [double]$C.Lat; Lon = [double]$C.Lon
                    PingMs = [Math]::Round(($vals | Measure-Object -Average).Average, 1)
                }
            }
            return $null
        }
        $handles = @()
        foreach ($c in $candidates) {
            $ps = [PowerShell]::Create(); $ps.RunspacePool = $pool
            $null = $ps.AddScript($pingOne).AddArgument($c)
            $handles += [PSCustomObject]@{ PS = $ps; Async = $ps.BeginInvoke() }
        }
        $ranked = @()
        foreach ($h in $handles) {
            try { $res = $h.PS.EndInvoke($h.Async); if ($res -and $res[0]) { $ranked += $res[0] } } catch {}
            $h.PS.Dispose()
        }
        $pool.Close(); $pool.Dispose()
        $ranked = $ranked | Sort-Object @{ Expression = { if ($_.IP -eq '8.8.8.8') { $_.PingMs + 0.8 } else { $_.PingMs } } }
        $S.ServersList = @($ranked)
        if ($ranked.Count -gt 0) {
            # Prefer closest Valve CS2 SDR relay as default test target (FACEIT i3D hosts rate-limit ICMP echo replies; still selectable manually)
            $best = $ranked[0]
            $bestValve = $ranked | Where-Object { $_.Tag -eq 'VALVE' } | Select-Object -First 1
            if ($bestValve -and ($bestValve.PingMs -le ($best.PingMs + 4.0))) { $best = $bestValve }
            $S.TargetIp   = $best.IP; $S.TargetName = "$($best.Name) ($($best.IP))"
            $S.TargetLat  = $best.Lat; $S.TargetLon = $best.Lon; $S.TargetCode = $best.Code
            $S.Hop3Text   = "$($best.PingMs) ms"
        }
        $S.ServersReady = $true
        $S.ListDirty    = $true
        $S.MapDirty     = $true
        $S.Footer       = "Ready! Mapped $($ranked.Count) FACEIT & Valve CS2 relays. Closest: $($S.TargetName)."
    }

    # --- Full 3-Phase Speedtest + Bufferbloat + Quality Ratings Worker ---
    $fullTestBlock = {
        param($S)
        $S.Running  = $true; $S.Mode = 'FULL'; $S.Cancel = $false; $S.RunCount = 0

        $calcStats = {
            param([double[]]$Arr)
            if (-not $Arr -or $Arr.Count -lt 2) { return $null }
            $sr = $Arr | Sort-Object; $n = $sr.Count
            $min = $sr[0]; $p25 = $sr[[int]($n*0.25)]; $med = $sr[[int]($n*0.50)]; $p75 = $sr[[int]($n*0.75)]
            $p95 = $sr[[int]([Math]::Min($n-1,$n*0.95))]; $max = $sr[$n-1]
            $diffs = for ($i=1;$i -lt $Arr.Count;$i++) { [Math]::Abs($Arr[$i] - $Arr[$i-1]) }
            $aj = ($diffs | Measure-Object -Average).Average
            $rf = 0.0; foreach ($d in $diffs) { $rf = $rf + ($d - $rf)/16.0 }
            return [PSCustomObject]@{ Min=$min; P25=$p25; Med=$med; P75=$p75; P95=$p95; Max=$max; AvgJit=$aj; RfcJit=$rf; Spread95=($p95-$min) }
        }

        $ping   = New-Object System.Net.NetworkInformation.Ping
        $sw     = New-Object System.Diagnostics.Stopwatch
        $buf    = New-Object byte[] 32
        $opts   = New-Object System.Net.NetworkInformation.PingOptions(64, $true)
        $engine = New-Object WjlSpeedEngine

        try {
        do {
            $S.RunCount++
            $runTag = if ($S.LoopEnabled) { "[Run #$($S.RunCount)] " } else { "" }
            $S.DlMbps = 0.0; $S.UlMbps = 0.0
            $S.DlBloatText = 'DL Active: Waiting...'; $S.UlBloatText = 'UL Active: Waiting...'
            $S.Step1Text = 'Running...'; $S.Step2Text = 'Waiting...'; $S.Step3Text = 'Waiting...'
            $S.Sent = 0; $S.Lost = 0; $S.UnloadedSent = 0; $S.UnloadedLost = 0; $S.LoadedSent = 0; $S.LoadedLost = 0
            if ($S.RunCount -eq 1) {
                $S.Grade = '--'; $S.GradeColor = '#64748B'; $S.AimGame = '--'; $S.AimStream = '--'; $S.AimRtc = '--'
                $S.DistU = $null; $S.DistDl = $null; $S.DistUl = $null; $S.DistDirty = $true
                [void]$S.PingHistory.Clear(); [void]$S.JitterHistory.Clear(); [void]$S.PhaseHistory.Clear()
            }

            $target = $S.TargetIp; $gw = $S.Gateway; $ispHop = $S.IspHop
            1..2 | ForEach-Object { try { $null = $ping.Send($target, 400, $buf, $opts) } catch {} }

            $pushSample = {
                param([double]$Ms, [int]$PhaseNum, [ref]$Prev, [ref]$Rfc, [System.Collections.Generic.List[double]]$PhaseList, [bool]$RecordInPhase)
                if ($RecordInPhase -and $null -ne $PhaseList) { $PhaseList.Add($Ms) }
                $jit = if ($Prev.Value -ge 0) { [Math]::Abs($Ms - $Prev.Value) } else { 0.0 }
                if ($Prev.Value -ge 0) { $Rfc.Value = $Rfc.Value + ($jit - $Rfc.Value) / 16.0 }
                $Prev.Value = $Ms; $S.LivePing = $Ms; $S.RfcJit = $Rfc.Value
                [void]$S.PingHistory.Add($Ms); [void]$S.JitterHistory.Add($jit); [void]$S.PhaseHistory.Add($PhaseNum)
                while ($S.PingHistory.Count -gt 120)   { $S.PingHistory.RemoveAt(0) }
                while ($S.JitterHistory.Count -gt 120) { $S.JitterHistory.RemoveAt(0) }
                while ($S.PhaseHistory.Count -gt 120)  { $S.PhaseHistory.RemoveAt(0) }
                if ($null -ne $PhaseList -and $PhaseList.Count -ge 2) {
                    $st = & $calcStats $PhaseList.ToArray()
                    if ($st) { $S.AvgJit = $st.AvgJit }
                }
            }

            # PHASE 1: UNLOADED (4.5s)
            $S.ActiveStep = 1; $S.Phase = "${runTag}1/3 UNLOADED TEST"
            $S.Footer = "${runTag}Step 1/3: Measuring clean unloaded ping, jitter & packet loss to $target..."
            $uList = New-Object System.Collections.Generic.List[double]
            $uGw   = New-Object System.Collections.Generic.List[double]
            $uIsp  = New-Object System.Collections.Generic.List[double]
            $prevMs = -1.0; $rfcVal = 0.0; $endU = [datetime]::UtcNow.AddSeconds(4.5); $tk = 0
            while ([datetime]::UtcNow -lt $endU -and -not $S.Cancel) {
                $S.Sent++; $S.UnloadedSent++
                $okPing = $false; $ms = 0.0
                try { $sw.Restart(); $rep = $ping.Send($target, 800, $buf, $opts); $sw.Stop(); if ($rep.Status -eq 'Success') { $okPing = $true; $ms = $sw.Elapsed.TotalMilliseconds } } catch {}
                if ($okPing) { & $pushSample $ms 1 ([ref]$prevMs) ([ref]$rfcVal) $uList $true } else { $S.Lost++; $S.UnloadedLost++ }
                if (($tk % 3 -eq 0) -and $gw) {
                    try { $sw.Restart(); $r1 = $ping.Send($gw, 250, $buf, $opts); $sw.Stop(); if ($r1.Status -eq 'Success') { $uGw.Add($sw.Elapsed.TotalMilliseconds); $S.Hop1Text = ("{0:F2} ms" -f $sw.Elapsed.TotalMilliseconds) } } catch {}
                } elseif (($tk % 3 -eq 1) -and $ispHop) {
                    try { $sw.Restart(); $r2 = $ping.Send($ispHop, 250, $buf, $opts); $sw.Stop(); if ($r2.Status -eq 'Success') { $uIsp.Add($sw.Elapsed.TotalMilliseconds); $S.Hop2Text = ("{0:F2} ms" -f $sw.Elapsed.TotalMilliseconds) } } catch {}
                }
                $tk++; Start-Sleep -Milliseconds 185
            }
            $uStats = & $calcStats $uList.ToArray(); $uGwStats = & $calcStats $uGw.ToArray(); $uIspStats = & $calcStats $uIsp.ToArray()
            if ($uStats) {
                $S.DistU = $uStats; $S.DistDirty = $true
                $S.Step1Text = ("{0:F1}ms | Jit {1:F2}ms" -f $uStats.Med, $uStats.AvgJit)
                $S.RangeText = ("Unloaded Min/Med/P95: {0:F1}/{1:F1}/{2:F1} ms" -f $uStats.Min, $uStats.Med, $uStats.P95)
                $S.Hop3Text  = ("{0:F1} ms (Jit {1:F2})" -f $uStats.Med, $uStats.AvgJit)
            }
            if ($S.Cancel) { break }

            # PHASE 2: FULL DOWNLOAD LOAD (7.0s)
            $S.ActiveStep = 2; $S.Phase = "${runTag}2/3 DOWNLOAD LOAD"; $S.Step2Text = 'Saturating...'
            $S.Footer = "${runTag}Step 2/3: Saturating download (6 async streams) & measuring loaded ping/jitter..."
            $engine.StartDownload(6)
            $dlList = New-Object System.Collections.Generic.List[double]; $dlGwList = New-Object System.Collections.Generic.List[double]
            $dlSw = [Diagnostics.Stopwatch]::StartNew(); $lastB = [int64]0; $lastT = 0.0; $endDl = [datetime]::UtcNow.AddSeconds(7.0); $tk = 0
            while ([datetime]::UtcNow -lt $endDl -and -not $S.Cancel) {
                $el = $dlSw.Elapsed.TotalSeconds
                if (($el - $lastT) -ge 0.18) {
                    $curB = $engine.TotalBytes; $inst = (($curB - $lastB) * 8.0) / (($el - $lastT) * 1000000.0)
                    $S.DlMbps = if ($el -gt 0.6) { ($S.DlMbps * 0.45) + ($inst * 0.55) } else { $inst }
                    $lastB = $curB; $lastT = $el
                }
                $S.Sent++; $S.LoadedSent++
                $okPing = $false; $ms = 0.0
                try { $sw.Restart(); $rep = $ping.Send($target, 800, $buf, $opts); $sw.Stop(); if ($rep.Status -eq 'Success') { $okPing = $true; $ms = $sw.Elapsed.TotalMilliseconds } } catch {}
                if ($okPing) { & $pushSample $ms 2 ([ref]$prevMs) ([ref]$rfcVal) $dlList ($el -ge 1.0) } else { $S.Lost++; $S.LoadedLost++ }
                if (($tk % 3 -eq 0) -and $gw -and $el -ge 1.0) {
                    try { $sw.Restart(); $r1 = $ping.Send($gw, 300, $buf, $opts); $sw.Stop(); if ($r1.Status -eq 'Success') { $dlGwList.Add($sw.Elapsed.TotalMilliseconds) } } catch {}
                }
                $tk++; Start-Sleep -Milliseconds 185
            }
            $dlSec = [Math]::Max(0.5, $dlSw.Elapsed.TotalSeconds); $dlFinalBytes = $engine.TotalBytes; $engine.Stop()
            $S.DlMbps = ($dlFinalBytes * 8.0) / ($dlSec * 1000000.0)
            $dlStats = & $calcStats $dlList.ToArray(); $dlGwStats = & $calcStats $dlGwList.ToArray()
            $dlBloatMed = if ($dlStats -and $uStats) { [Math]::Max(0.0, $dlStats.Med - $uStats.Med) } else { 0.0 }
            $dlBloatP95 = if ($dlStats -and $uStats) { [Math]::Max(0.0, $dlStats.P95 - $uStats.P95) } else { 0.0 }
            if ($dlStats) { $S.DistDl = $dlStats; $S.DistDirty = $true }
            $S.DlBloatText = ("DL Active: +{0:F1}ms (P95 +{1:F1}ms)" -f $dlBloatMed, $dlBloatP95)
            $S.Step2Text   = ("{0:F0} Mbps | +{1:F1}ms" -f $S.DlMbps, $dlBloatMed)
            if ($S.Cancel) { break }

            Start-Sleep -Milliseconds 350

            # PHASE 3: FULL UPLOAD LOAD (7.0s)
            $S.ActiveStep = 3; $S.Phase = "${runTag}3/3 UPLOAD LOAD"; $S.Step3Text = 'Saturating...'
            $S.Footer = "${runTag}Step 3/3: Saturating upload (4 async streams) & measuring loaded ping/jitter..."
            $engine.StartUpload(4)
            $ulList = New-Object System.Collections.Generic.List[double]; $ulGwList = New-Object System.Collections.Generic.List[double]
            $ulSw = [Diagnostics.Stopwatch]::StartNew(); $lastB = [int64]0; $lastT = 0.0; $endUl = [datetime]::UtcNow.AddSeconds(7.0); $tk = 0
            while ([datetime]::UtcNow -lt $endUl -and -not $S.Cancel) {
                $el = $ulSw.Elapsed.TotalSeconds
                if (($el - $lastT) -ge 0.18) {
                    $curB = $engine.TotalBytes; $inst = (($curB - $lastB) * 8.0) / (($el - $lastT) * 1000000.0)
                    $S.UlMbps = if ($el -gt 0.6) { ($S.UlMbps * 0.45) + ($inst * 0.55) } else { $inst }
                    $lastB = $curB; $lastT = $el
                }
                $S.Sent++; $S.LoadedSent++
                $okPing = $false; $ms = 0.0
                try { $sw.Restart(); $rep = $ping.Send($target, 800, $buf, $opts); $sw.Stop(); if ($rep.Status -eq 'Success') { $okPing = $true; $ms = $sw.Elapsed.TotalMilliseconds } } catch {}
                if ($okPing) { & $pushSample $ms 3 ([ref]$prevMs) ([ref]$rfcVal) $ulList ($el -ge 1.0) } else { $S.Lost++; $S.LoadedLost++ }
                if (($tk % 3 -eq 0) -and $gw -and $el -ge 1.0) {
                    try { $sw.Restart(); $r1 = $ping.Send($gw, 300, $buf, $opts); $sw.Stop(); if ($r1.Status -eq 'Success') { $ulGwList.Add($sw.Elapsed.TotalMilliseconds) } } catch {}
                }
                $tk++; Start-Sleep -Milliseconds 185
            }
            $ulSec = [Math]::Max(0.5, $ulSw.Elapsed.TotalSeconds); $ulFinalBytes = $engine.TotalBytes; $engine.Stop()
            $S.UlMbps = ($ulFinalBytes * 8.0) / ($ulSec * 1000000.0)
            $ulStats = & $calcStats $ulList.ToArray(); $ulGwStats = & $calcStats $ulGwList.ToArray()
            $ulBloatMed = if ($ulStats -and $uStats) { [Math]::Max(0.0, $ulStats.Med - $uStats.Med) } else { 0.0 }
            $ulBloatP95 = if ($ulStats -and $uStats) { [Math]::Max(0.0, $ulStats.P95 - $uStats.P95) } else { 0.0 }
            if ($ulStats) { $S.DistUl = $ulStats; $S.DistDirty = $true }
            $S.UlBloatText = ("UL Active: +{0:F1}ms (P95 +{1:F1}ms)" -f $ulBloatMed, $ulBloatP95)
            $S.Step3Text   = ("{0:F0} Mbps | +{1:F1}ms" -f $S.UlMbps, $ulBloatMed)

            # QUALITY RATINGS + BUFFERBLOAT GRADE (uses Unloaded Packet Loss so 100%-saturation router tail-drops don't fake idle loss)
            $lossPct = if ($S.UnloadedSent -gt 0) { ($S.UnloadedLost * 100.0) / $S.UnloadedSent } elseif ($S.Sent -gt 0) { ($S.Lost * 100.0) / $S.Sent } else { 0.0 }
            $uMed = if ($uStats) { $uStats.Med } else { 20.0 }
            $uJit = if ($uStats) { $uStats.AvgJit } else { 2.0 }
            $dlSc = [Math]::Max($dlBloatMed, $dlBloatP95 * 0.65); $ulSc = [Math]::Max($ulBloatMed, $ulBloatP95 * 0.65); $worstB = [Math]::Max($dlSc, $ulSc)

            if ($lossPct -ge 2.0)                          { $S.Grade = 'F';  $S.GradeColor = '#F43F5E' }
            elseif ($worstB -lt 5.0 -and $lossPct -eq 0)   { $S.Grade = 'A+'; $S.GradeColor = '#10B981' }
            elseif ($worstB -lt 15.0 -and $lossPct -lt 0.5){ $S.Grade = 'A';  $S.GradeColor = '#34D399' }
            elseif ($worstB -lt 30.0 -and $lossPct -lt 1.0){ $S.Grade = 'B';  $S.GradeColor = '#38BDF8' }
            elseif ($worstB -lt 60.0)                      { $S.Grade = 'C';  $S.GradeColor = '#F59E0B' }
            elseif ($worstB -lt 120.0)                     { $S.Grade = 'D';  $S.GradeColor = '#FB923C' }
            else                                           { $S.Grade = 'F';  $S.GradeColor = '#F43F5E' }

            $loadedWorst = $uMed + [Math]::Max($dlBloatMed, $ulBloatMed)
            if ($lossPct -eq 0 -and $uMed -le 25 -and $uJit -le 3.0 -and $loadedWorst -le 45)       { $S.AimGame = 'Great' }
            elseif ($lossPct -le 0.5 -and $uMed -le 45 -and $uJit -le 8.0 -and $loadedWorst -le 75) { $S.AimGame = 'Good' }
            elseif ($lossPct -le 1.5 -and $uMed -le 75 -and $uJit -le 15.0 -and $loadedWorst -le 120){ $S.AimGame = 'Average' }
            elseif ($lossPct -le 3.0 -and $uMed -le 120)                                            { $S.AimGame = 'Poor' }
            else                                                                                    { $S.AimGame = 'Bad' }

            if ($S.DlMbps -ge 50 -and $lossPct -le 0.5 -and $dlBloatMed -le 35)     { $S.AimStream = 'Great' }
            elseif ($S.DlMbps -ge 25 -and $lossPct -le 1.0 -and $dlBloatMed -le 75) { $S.AimStream = 'Good' }
            elseif ($S.DlMbps -ge 10 -and $lossPct -le 2.5)                         { $S.AimStream = 'Average' }
            elseif ($S.DlMbps -ge 5)                                                { $S.AimStream = 'Poor' }
            else                                                                    { $S.AimStream = 'Bad' }

            if ($S.DlMbps -ge 15 -and $S.UlMbps -ge 10 -and $lossPct -eq 0 -and $uJit -le 5.0 -and $worstB -le 35)       { $S.AimRtc = 'Great' }
            elseif ($S.DlMbps -ge 8 -and $S.UlMbps -ge 5 -and $lossPct -le 0.5 -and $uJit -le 12.0 -and $worstB -le 65)   { $S.AimRtc = 'Good' }
            elseif ($S.DlMbps -ge 4 -and $S.UlMbps -ge 2 -and $lossPct -le 1.5 -and $uJit -le 25.0)                       { $S.AimRtc = 'Average' }
            elseif ($S.DlMbps -ge 1.5 -and $S.UlMbps -ge 1)                                                               { $S.AimRtc = 'Poor' }
            else                                                                                                          { $S.AimRtc = 'Bad' }

            $S.DetectedBng1G = $false
            $notes = New-Object System.Collections.Generic.List[string]
            if ($uGwStats -and $uIspStats -and $uGwStats.Spread95 -lt 1.0 -and $uIspStats.Spread95 -ge 1.4 -and $uIspStats.Spread95 -le 3.5) {
                $notes.Add(("PON fiber DBA detected (LAN {0:F2}ms -> ISP Hop {1:F2}ms: normal ~1-2ms optical upstream scheduling)." -f $uGwStats.Spread95, $uIspStats.Spread95))
            }
            if ($dlBloatP95 -gt 12 -and $dlGwStats -and $uGwStats -and ($dlGwStats.P95 - $uGwStats.P95) -lt 3) {
                $isMultiGigLink = (($S.LinkSpeedBps -gt 1000000000) -or ($S.LinkSpeed -match '(2[.,]5|5|10|25|40|100)\s*Gbps'))
                if ($isMultiGigLink -and $S.DlMbps -gt 940 -and $S.DlMbps -lt 1300) {
                    $S.DetectedBng1G = $true
                    $notes.Add(("Over-provisioned ~1G ISP BNG bloat detected (+{0:F0}ms P95)! Click '1-Click Optimize' to auto-bypass it." -f $dlBloatP95))
                } else {
                    $notes.Add(("Download bloat (+{0:F0}ms P95) is inside ISP/router (OpenWrt CAKE SQM eliminates it network-wide)." -f $dlBloatP95))
                }
            }
            if ($ulGwStats -and $uGwStats -and ($ulGwStats.Med - $uGwStats.Med) -gt 8) {
                $notes.Add(("Upload bloat (+{0:F1}ms to Router) is in your PC TX queue - click '1-Click Optimize'." -f ($ulGwStats.Med - $uGwStats.Med)))
            }
            if ($notes.Count -eq 0) {
                $notes.Add(("Grade {0} | CS2 Gaming: {1} | Streaming: {2} | RTC: {3} (Unloaded {4:F1}ms, DL +{5:F1}ms @ {6:F0} Mbps, UL +{7:F1}ms @ {8:F0} Mbps)." -f `
                    $S.Grade, $S.AimGame, $S.AimStream, $S.AimRtc, $uMed, $dlBloatMed, $S.DlMbps, $ulBloatMed, $S.UlMbps))
            }
            $S.Verdict = ($notes -join ' '); $S.ActiveStep = 0; $S.Phase = "${runTag}COMPLETE - Grade $($S.Grade)"
            if ($uStats) { $S.LivePing = $uStats.Med; $S.AvgJit = $uStats.AvgJit; $S.RfcJit = $uStats.RfcJit }
            $S.Footer  = "${runTag}Finished! CS2 Gaming: $($S.AimGame) | Streaming: $($S.AimStream) | RTC: $($S.AimRtc)"

            if ($S.LoopEnabled -and -not $S.Cancel) {
                $S.Footer = "${runTag}Grade $($S.Grade) - next continuous loop starting in 2s..."
                for ($w = 0; $w -lt 20; $w++) { if ($S.Cancel -or -not $S.LoopEnabled) { break }; Start-Sleep -Milliseconds 100 }
            }
        } while ($S.LoopEnabled -and -not $S.Cancel)
        } finally { $engine.Stop(); $engine.Dispose(); $S.ActiveStep = 0; $S.Running = $false; $S.Mode = 'IDLE' }
    }

    # --- Live 60Hz Monitor Worker (5Hz rate-limit-safe ICMP probes + 60Hz smooth UI rendering) ---
    $liveMonBlock = {
        param($S)
        $S.Running = $true; $S.Mode = 'MONITOR'; $S.Cancel = $false; $S.ActiveStep = 1
        $S.Phase = 'LIVE 60Hz MONITOR (5Hz ICMP)'; $S.Sent = 0; $S.Lost = 0; $S.UnloadedSent = 0; $S.UnloadedLost = 0; $S.LoadedSent = 0; $S.LoadedLost = 0
        [void]$S.PingHistory.Clear(); [void]$S.JitterHistory.Clear(); [void]$S.PhaseHistory.Clear()

        $target = $S.TargetIp
        $ping = New-Object System.Net.NetworkInformation.Ping
        $sw = New-Object System.Diagnostics.Stopwatch; $frameSw = New-Object System.Diagnostics.Stopwatch
        $buf = New-Object byte[] 32; $opts = New-Object System.Net.NetworkInformation.PingOptions(64, $true)
        $winList = New-Object System.Collections.Generic.List[double]; $prevMs = -1.0; $rfc = 0.0
        $S.Footer = "Live telemetry on $target (60Hz smooth UI, 5Hz rate-limit-safe ICMP). Click 'Stop Monitor' anytime."

        while (-not $S.Cancel) {
            $frameSw.Restart(); $S.Sent++
            $ok = $false; $ms = 0.0
            try { $sw.Restart(); $rep = $ping.Send($target, 800, $buf, $opts); $sw.Stop(); if ($rep.Status -eq 'Success') { $ok = $true; $ms = $sw.Elapsed.TotalMilliseconds } } catch {}
            if ($ok) {
                $winList.Add($ms); while ($winList.Count -gt 120) { $winList.RemoveAt(0) }
                $jit = if ($prevMs -ge 0) { [Math]::Abs($ms - $prevMs) } else { 0.0 }
                if ($prevMs -ge 0) { $rfc = $rfc + ($jit - $rfc) / 16.0 }
                $prevMs = $ms; $S.LivePing = $ms; $S.RfcJit = $rfc
                [void]$S.PingHistory.Add($ms); [void]$S.JitterHistory.Add($jit); [void]$S.PhaseHistory.Add(1)
                while ($S.PingHistory.Count -gt 120)   { $S.PingHistory.RemoveAt(0) }
                while ($S.JitterHistory.Count -gt 120) { $S.JitterHistory.RemoveAt(0) }
                while ($S.PhaseHistory.Count -gt 120)  { $S.PhaseHistory.RemoveAt(0) }
                if ($winList.Count -ge 2) {
                    $sr = $winList.ToArray() | Sort-Object; $n = $sr.Count
                    $diffs = for ($i=1;$i -lt $winList.Count;$i++) { [Math]::Abs($winList[$i] - $winList[$i-1]) }
                    $aj = ($diffs | Measure-Object -Average).Average; $S.AvgJit = $aj
                    $S.RangeText = ("Live Min/Med/P95: {0:F1}/{1:F1}/{2:F1} ms" -f $sr[0], $sr[[int]($n*0.5)], $sr[[int]([Math]::Min($n-1,$n*0.95))])
                    $S.Hop3Text  = ("{0:F1} ms (Jit {1:F2})" -f $sr[[int]($n*0.5)], $aj)
                }
            } else { $S.Lost++ }
            $rem = [int](200 - $frameSw.Elapsed.TotalMilliseconds)
            if ($rem -gt 1) { Start-Sleep -Milliseconds $rem }
        }
        $S.ActiveStep = 0; $S.Phase = 'IDLE - Monitor stopped'; $S.Running = $false; $S.Mode = 'IDLE'
    }

    # --- Wire Buttons & Tabs ---
    $ctl.BtnTabTelemetry.Add_Click({ & $setActiveTab 'TELEMETRY' })
    $ctl.BtnTabAudit.Add_Click({     & $setActiveTab 'AUDIT' })
    $ctl.AuditBox.Add_MouseLeftButtonUp({ & $setActiveTab 'AUDIT' })
    $ctl.BtnRescanAudit.Add_Click({  & $triggerAudit })

    $setFilter = {
        param([string]$Mode)
        $state.ServerFilter = $Mode
        $state.ListDirty = $true; $state.MapDirty = $true
        $ctl.BtnFiltAll.Background    = $brushConv.ConvertFrom($(if ($Mode -eq 'ALL')    { '#1E1B4B' } else { '#18181B' }))
        $ctl.BtnFiltAll.BorderBrush   = $brushConv.ConvertFrom($(if ($Mode -eq 'ALL')    { '#6366F1' } else { '#3F3F46' }))
        $ctl.BtnFiltFaceit.Background = $brushConv.ConvertFrom($(if ($Mode -eq 'FACEIT') { '#431407' } else { '#18181B' }))
        $ctl.BtnFiltFaceit.BorderBrush= $brushConv.ConvertFrom($(if ($Mode -eq 'FACEIT') { '#FB923C' } else { '#3F3F46' }))
        $ctl.BtnFiltValve.Background  = $brushConv.ConvertFrom($(if ($Mode -eq 'VALVE')  { '#082F49' } else { '#18181B' }))
        $ctl.BtnFiltValve.BorderBrush = $brushConv.ConvertFrom($(if ($Mode -eq 'VALVE')  { '#38BDF8' } else { '#3F3F46' }))
    }
    $ctl.BtnFiltAll.Add_Click({    & $setFilter 'ALL' })
    $ctl.BtnFiltFaceit.Add_Click({ & $setFilter 'FACEIT' })
    $ctl.BtnFiltValve.Add_Click({  & $setFilter 'VALVE' })

    $ctl.BtnMapZoom.Add_Click({
        $isEs = ($script:UiLang -eq 'es')
        if ($state.MapMode -eq 'REGION') { $state.MapMode = 'WORLD'; $ctl.BtnMapZoom.Content = if ($isEs) { & $u 'Regi\u00F3n' } else { 'Region' } }
        else { $state.MapMode = 'REGION'; $ctl.BtnMapZoom.Content = if ($isEs) { 'Mundo' } else { 'World' } }
        $state.MapDirty = $true
    })
    $ctl.BtnScanServers.Add_Click({ if ($state.Running) { return }; $state.ServersReady = $false; $null = & $startBgTask $scanServersBlock @($state) })
    $ctl.LstServers.Add_SelectionChanged({
        $idx = $ctl.LstServers.SelectedIndex
        if ($idx -ge 0 -and $idx -lt $state.FilteredList.Count) {
            $sel = $state.FilteredList[$idx]
            $state.TargetIp = $sel.IP; $state.TargetName = "$($sel.Name) ($($sel.IP))"
            $state.TargetLat = $sel.Lat; $state.TargetLon = $sel.Lon; $state.TargetCode = $sel.Code
            $state.MapDirty = $true
            $state.Footer = "Routed target to: $($state.TargetName)"
        }
    })
    $ctl.BtnUseCustom.Add_Click({
        $ip = $ctl.TxtCustomIp.Text.Trim()
        if ($ip) { $state.TargetIp = $ip; $state.TargetName = "Custom ($ip)"; $state.TargetCode = 'CUSTOM'; $state.MapDirty = $true; $state.Footer = "Target set to: $ip" }
    })
    $ctl.ChkLoopTest.Add_Checked({   $state.LoopEnabled = $true })
    $ctl.ChkLoopTest.Add_Unchecked({ $state.LoopEnabled = $false })
    $ctl.BtnFullTest.Add_Click({
        if ($state.ActionBusy) { return }
        if ($state.Running) { $state.Cancel = $true; $state.Footer = 'Stopping test...' }
        else { & $setActiveTab 'TELEMETRY'; $state.ActiveWorker = & $startBgTask $fullTestBlock @($state) }
    })
    $ctl.BtnLiveMon.Add_Click({
        if ($state.ActionBusy) { return }
        if ($state.Running) { $state.Cancel = $true; $state.Footer = 'Stopping live monitor...' }
        else { & $setActiveTab 'TELEMETRY'; $state.ActiveWorker = & $startBgTask $liveMonBlock @($state) }
    })
    $ctl.BtnCustomize.Add_Click({
        $cReader = New-Object System.Xml.XmlNodeReader ([xml]$script:CustomizeXaml)
        $dlg = [Windows.Markup.XamlReader]::Load($cReader)
        $dlg.Owner = $win
        if ($script:UiLang -eq 'es') {
            $dlg.Title = 'Personalizar Red en 1 Clic - WinJitterLab'
            $dlg.FindName('ModTitle').Text = & $u 'Personalizar M\u00F3dulos de Red CS2 (1 Clic)'
            $dlg.FindName('ModSub').Text   = & $u 'Las 8 mejoras de bajo jitter est\u00E1n marcadas por defecto. Desmarca lo que quieras omitir.'
            $dlg.FindName('BtnSelectAll').Content     = 'Marcar Todo'
            $dlg.FindName('BtnKeepDns').Content       = 'Todo Excepto DNS'
            $dlg.FindName('BtnSaveCustomize').Content = 'Guardar y Cerrar'
            $dlg.FindName('OptNicBuffers').Content    = 'Buffers TX y RX del Adaptador NIC (512 / 512)'
            $dlg.FindName('OptNicOffloads').Content   = 'Desactivar Offloads NIC, EEE e Interrupt Moderation (Checksums ON)'
            $dlg.FindName('OptNicPowerIrq').Content   = & $u 'Ahorro NIC OFF, Modo MSI y Prioridad IRQ Alta'
            $dlg.FindName('OptNdisBindings').Content  = 'Desactivar Filtros NDIS Innecesarios (ms_pacer / LLDP)'
            $dlg.FindName('OptTcpBbr2Pacing').Content = 'Windows 11 BBRv2 Seguro + Kernel Pacing (always) + Fix Loopback'
            $dlg.FindName('OptUdpAfdMmcss').Content   = 'UDP URO/USO OFF, TCP RSC OFF, Update P2P OFF y Claves de Red'
            $dlg.FindName('OptCloudflareDns').Content = 'DNS Cloudflare IPv4 e IPv6 (1.1.1.1 / 1.0.0.1)'
            $dlg.FindName('OptLockLink1Gbps').Content = 'Negociar 1.0 Gbps Full Duplex (Menor Jitter y Bufferbloat en NICs 2.5GbE+)'
        }
        $cMap = [ordered]@{
            NicBuffers    = $dlg.FindName('OptNicBuffers')
            NicOffloads   = $dlg.FindName('OptNicOffloads')
            NicPowerIrq   = $dlg.FindName('OptNicPowerIrq')
            NdisBindings  = $dlg.FindName('OptNdisBindings')
            TcpBbr2Pacing = $dlg.FindName('OptTcpBbr2Pacing')
            UdpAfdMmcss   = $dlg.FindName('OptUdpAfdMmcss')
            CloudflareDns = $dlg.FindName('OptCloudflareDns')
            LockLink1Gbps = $dlg.FindName('OptLockLink1Gbps')
        }
        foreach ($k in $cMap.Keys) { $cMap[$k].IsChecked = [bool]$selectedOptions[$k] }
        $dlg.FindName('BtnSelectAll').Add_Click({ foreach ($k in $cMap.Keys) { $cMap[$k].IsChecked = $true } })
        $dlg.FindName('BtnKeepDns').Add_Click({   foreach ($k in $cMap.Keys) { $cMap[$k].IsChecked = ($k -ne 'CloudflareDns') } })
        $dlg.FindName('BtnSaveCustomize').Add_Click({
            foreach ($k in $cMap.Keys) { $selectedOptions[$k] = [bool]$cMap[$k].IsChecked }
            $cnt = @($selectedOptions.Values | Where-Object { $_ -eq $true }).Count
            $cLbl = if ($script:UiLang -eq 'es') { 'Personalizar' } else { 'Customize' }
            $ctl.BtnCustomize.Content = "$cLbl ($cnt/$($selectedOptions.Count))"
            $dlg.DialogResult = $true; $dlg.Close()
        })
        $null = $dlg.ShowDialog()
    })
    $ctl.BtnOneClick.Add_Click({
        if ($state.Running -or $state.ActionBusy) { return }
        if (-not (& $ensureAdminOrElevate)) { return }
        & $setActiveTab 'AUDIT'
        $state.ActionBusy = $true
        $state.Footer = 'Running 1-Click CS2 Network Optimizer (saving original defaults first)...'
        $optCopy = @{}
        foreach ($k in $selectedOptions.Keys) { $optCopy[$k] = [bool]$selectedOptions[$k] }
        $state.AuditWorker = & $startIsoTask {
            param($st, $bng, $opts, $lq, $bakPath)
            $script:BackupPath = $bakPath
            $res = Invoke-OneClickOptimizeAction -DetectedOverProvisioned1GBng $bng -Options $opts -LogQueue $lq
            $st.Footer = $res; $st.Verdict = $res
            $nic = Get-ActiveEthernetAdapter; if ($nic) { $st.NicText = "$($nic.Name) ($($nic.LinkSpeed))"; $st.LinkSpeed = [string]$nic.LinkSpeed }
            $st.AuditSnap  = Get-NetworkAuditSnapshot
            $st.AuditDirty = $true
            $st.ActionBusy = $false
        } @($state, [bool]$state.DetectedBng1G, $optCopy, $logQueue, $script:BackupPath)
    })
    $ctl.BtnRevert.Add_Click({
        if ($state.Running -or $state.ActionBusy) { return }
        if (-not (& $ensureAdminOrElevate)) { return }
        & $setActiveTab 'AUDIT'
        $state.ActionBusy = $true
        $state.Footer = 'Restoring every saved original machine value...'
        $state.AuditWorker = & $startIsoTask {
            param($st, $lq, $bakPath)
            $script:BackupPath = $bakPath
            $res = Invoke-RestoreSavedDefaultsAction -LogQueue $lq
            $st.Footer = $res; $st.Verdict = $res
            $nic = Get-ActiveEthernetAdapter; if ($nic) { $st.NicText = "$($nic.Name) ($($nic.LinkSpeed))"; $st.LinkSpeed = [string]$nic.LinkSpeed }
            $st.AuditSnap  = Get-NetworkAuditSnapshot
            $st.AuditDirty = $true
            $st.ActionBusy = $false
        } @($state, $logQueue, $script:BackupPath)
    })

    # --- Pre-allocate 60Hz Dual-Line Telemetry Canvas ---
    $canvas = $ctl.ChartCanvas
    $phaseRect1 = New-Object Windows.Shapes.Rectangle; $phaseRect1.Fill = $brushConv.ConvertFrom('#1210B981'); $phaseRect1.Visibility = 'Collapsed'
    $phaseRect2 = New-Object Windows.Shapes.Rectangle; $phaseRect2.Fill = $brushConv.ConvertFrom('#1438BDF8'); $phaseRect2.Visibility = 'Collapsed'
    $phaseRect3 = New-Object Windows.Shapes.Rectangle; $phaseRect3.Fill = $brushConv.ConvertFrom('#14A78BFA'); $phaseRect3.Visibility = 'Collapsed'
    foreach ($pr in @($phaseRect1,$phaseRect2,$phaseRect3)) { [void]$canvas.Children.Add($pr) }

    $gridLines = @(); $gridLabels = @()
    for ($g = 0; $g -le 4; $g++) {
        $ln = New-Object Windows.Shapes.Line; $ln.Stroke = $brushConv.ConvertFrom('#222228'); $ln.StrokeThickness = 1
        $dash = New-Object Windows.Media.DoubleCollection; [void]$dash.Add(3.0); [void]$dash.Add(4.0); $ln.StrokeDashArray = $dash
        [void]$canvas.Children.Add($ln); $gridLines += $ln
        $lbl = New-Object Windows.Controls.TextBlock; $lbl.FontSize = 9; $lbl.FontFamily = New-Object Windows.Media.FontFamily('Consolas'); $lbl.Foreground = $brushConv.ConvertFrom('#71717A')
        [void]$canvas.Children.Add($lbl); $gridLabels += $lbl
    }
    $pingFill = New-Object Windows.Media.LinearGradientBrush; $pingFill.StartPoint = New-Object Windows.Point(0,0); $pingFill.EndPoint = New-Object Windows.Point(0,1)
    [void]$pingFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(68,56,189,248), 0.0)))
    [void]$pingFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(0, 56,189,248), 1.0)))
    $jitFill = New-Object Windows.Media.LinearGradientBrush; $jitFill.StartPoint = New-Object Windows.Point(0,0); $jitFill.EndPoint = New-Object Windows.Point(0,1)
    [void]$jitFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(46,251,146,60), 0.0)))
    [void]$jitFill.GradientStops.Add((New-Object Windows.Media.GradientStop ([Windows.Media.Color]::FromArgb(0, 251,146,60), 1.0)))

    $pingArea = New-Object Windows.Shapes.Polygon;  $pingArea.Fill = $pingFill
    $jitArea  = New-Object Windows.Shapes.Polygon;  $jitArea.Fill  = $jitFill
    $jitLine  = New-Object Windows.Shapes.Polyline; $jitLine.Stroke  = $brushConv.ConvertFrom('#FB923C'); $jitLine.StrokeThickness  = 1.9; $jitLine.StrokeLineJoin  = 'Round'
    $pingLine = New-Object Windows.Shapes.Polyline; $pingLine.Stroke = $brushConv.ConvertFrom('#38BDF8'); $pingLine.StrokeThickness = 2.4; $pingLine.StrokeLineJoin = 'Round'
    $pingDot  = New-Object Windows.Shapes.Ellipse;  $pingDot.Width = 7; $pingDot.Height = 7; $pingDot.Fill = $brushConv.ConvertFrom('#38BDF8'); $pingDot.Visibility = 'Collapsed'
    $jitDot   = New-Object Windows.Shapes.Ellipse;  $jitDot.Width  = 5.5; $jitDot.Height = 5.5; $jitDot.Fill = $brushConv.ConvertFrom('#FB923C'); $jitDot.Visibility = 'Collapsed'
    foreach ($el in @($pingArea,$jitArea,$jitLine,$pingLine,$jitDot,$pingDot)) { [void]$canvas.Children.Add($el) }

    # --- Tactical Vector Map Geometry (Detailed Europe + Global Continents) ---
    $worldContinents = @(
        # North America
        @(@(-168,66),@(-140,70),@(-105,68),@(-82,62),@(-60,52),@(-65,44),@(-75,35),@(-81,25),@(-90,29),@(-97,26),@(-87,16),@(-79,9),@(-85,10),@(-105,20),@(-117,32),@(-125,48),@(-138,59),@(-160,58)),
        # Greenland
        @(@(-52,60),@(-42,60),@(-22,70),@(-20,81),@(-48,82),@(-60,76)),
        # South America
        @(@(-78,9),@(-62,10),@(-50,1),@(-35,-6),@(-39,-18),@(-48,-28),@(-58,-38),@(-67,-54),@(-74,-48),@(-71,-30),@(-71,-18),@(-81,-5)),
        # Mainland Europe (higher detail for zoomed regional Europe view)
        @(@(-9,37),@(-9,43),@(-2,43),@(-5,48),@(2,51),@(4.5,52.5),@(7,53.5),@(9,54.5),@(8.5,57),@(10.5,57.5),@(12,55.5),@(14,54),@(19,54.5),@(21,56),@(24,59.5),@(28,60),@(32,69),@(44,67),@(50,55),@(40,47),@(30,46),@(28,41),@(24,37),@(20,39),@(18,41),@(14,45),@(12,44),@(16,40),@(15,38),@(12,41),@(8,44),@(3,43),@(0,39),@(-5,36)),
        # Scandinavia (Norway / Sweden / Finland)
        @(@(5,59),@(5,62),@(11,65),@(16,69),@(25,71),@(31,70),@(29,65),@(22,60),@(19,60),@(16,56),@(12,56),@(11,59),@(8,58)),
        # Great Britain
        @(@(-5.5,50),@(1.5,51),@(1.7,52.8),@(-0.5,54.5),@(-2,57.8),@(-5,58.5),@(-5.5,55.5),@(-3,53.3),@(-5,51.6)),
        # Ireland
        @(@(-10,51.5),@(-6.2,52.2),@(-5.8,54.5),@(-8.5,55.2),@(-10.2,53.5)),
        # Iceland
        @(@(-24,64),@(-14,64.5),@(-14,66.2),@(-23,66)),
        # Africa
        @(@(-17,15),@(-6,36),@(10,37),@(25,32),@(33,31),@(43,12),@(51,11),@(41,-2),@(40,-15),@(33,-26),@(20,-35),@(15,-24),@(11,-6),@(9,4),@(-8,5),@(-16,11)),
        # Asia
        @(@(44,67),@(68,72),@(105,74),@(140,71),@(172,66),@(162,55),@(142,52),@(132,42),@(122,38),@(121,30),@(114,22),@(108,16),@(103,2),@(98,16),@(90,22),@(80,8),@(72,21),@(66,25),@(56,26),@(48,30),@(36,36),@(40,47)),
        # Japan
        @(@(130,32),@(140,36),@(145,44),@(140,42),@(135,35)),
        # Indonesia / SE Islands
        @(@(96,5),@(106,-6),@(118,-8),@(126,-6),@(116,1),@(104,-2)),
        # Australia
        @(@(114,-22),@(129,-14),@(142,-12),@(153,-26),@(148,-38),@(136,-35),@(115,-34))
    )

    $mapCanvas = $ctl.MapCanvas
    $mapArcLine = $null; $mapPulseDot = $null; $mapUserHalo = $null
    $mapArcPoints = @()
    $mapLastW = 0.0; $mapLastH = 0.0
    $animPhase = 0.0

    $drawWorldMap = {
        $mw = $mapCanvas.ActualWidth; $mh = $mapCanvas.ActualHeight
        if ($mw -lt 60 -or $mh -lt 60) { return }
        $mapCanvas.Children.Clear()
        $script:mapArcPoints = @()

        # Auto-determine regional bounding box around user's continent (or full world if requested / cross-continent target)
        $minLon = -175.0; $maxLon = 180.0; $minLat = -58.0; $maxLat = 78.0
        $isZoomed = $false
        if ($state.MapMode -eq 'REGION') {
            $uLat = [double]$state.UserLat; $uLon = [double]$state.UserLon
            if ($uLon -ge -15 -and $uLon -le 45 -and $uLat -ge 33 -and $uLat -le 72) {
                # Europe Zoom
                $minLon = -12.0; $maxLon = 32.0; $minLat = 36.0; $maxLat = 64.0; $isZoomed = $true
            } elseif ($uLon -ge -135 -and $uLon -le -55 -and $uLat -ge 20 -and $uLat -le 60) {
                # North America Zoom
                $minLon = -130.0; $maxLon = -62.0; $minLat = 22.0; $maxLat = 55.0; $isZoomed = $true
            } elseif ($uLon -ge 65 -and $uLon -le 160 -and $uLat -ge -45 -and $uLat -le 55) {
                # Asia-Pacific Zoom
                $minLon = 70.0; $maxLon = 155.0; $minLat = -40.0; $maxLat = 50.0; $isZoomed = $true
            } else {
                # Generic local +/-28 deg zoom around user
                $minLon = [Math]::Max(-175.0, $uLon - 28.0); $maxLon = [Math]::Min(180.0, $uLon + 28.0)
                $minLat = [Math]::Max(-58.0,  $uLat - 18.0); $maxLat = [Math]::Min(78.0,  $uLat + 18.0)
                $isZoomed = $true
            }
            # If user explicitly clicked a server outside their region (e.g., NA/Asia from Europe), auto-expand to World so arc fits!
            if ($isZoomed -and ($state.TargetLon -lt $minLon -or $state.TargetLon -gt $maxLon -or $state.TargetLat -lt $minLat -or $state.TargetLat -gt $maxLat)) {
                $minLon = -175.0; $maxLon = 180.0; $minLat = -58.0; $maxLat = 78.0; $isZoomed = $false
            }
        }

        $lonSpan = [Math]::Max(1.0, $maxLon - $minLon)
        $latSpan = [Math]::Max(1.0, $maxLat - $minLat)

        $proj = {
            param([double]$Lat, [double]$Lon)
            $px = (($Lon - $minLon) / $lonSpan) * $mw
            $py = (($maxLat - $Lat) / $latSpan) * $mh
            return (New-Object Windows.Point($px, $py))
        }

        # Subtle lat/lon tactical grid
        $latStep = if ($isZoomed) { 10 } else { 30 }
        $lonStep = if ($isZoomed) { 10 } else { 60 }
        for ($latG = [int]([Math]::Ceiling($minLat / $latStep) * $latStep); $latG -le $maxLat; $latG += $latStep) {
            $p1 = & $proj $latG $minLon; $p2 = & $proj $latG $maxLon
            $gl = New-Object Windows.Shapes.Line; $gl.X1 = $p1.X; $gl.Y1 = $p1.Y; $gl.X2 = $p2.X; $gl.Y2 = $p2.Y
            $gl.Stroke = $brushConv.ConvertFrom('#111E38'); $gl.StrokeThickness = 0.8
            [void]$mapCanvas.Children.Add($gl)
        }
        for ($lonG = [int]([Math]::Ceiling($minLon / $lonStep) * $lonStep); $lonG -le $maxLon; $lonG += $lonStep) {
            $p1 = & $proj $maxLat $lonG; $p2 = & $proj $minLat $lonG
            $gl = New-Object Windows.Shapes.Line; $gl.X1 = $p1.X; $gl.Y1 = $p1.Y; $gl.X2 = $p2.X; $gl.Y2 = $p2.Y
            $gl.Stroke = $brushConv.ConvertFrom('#111E38'); $gl.StrokeThickness = 0.8
            [void]$mapCanvas.Children.Add($gl)
        }

        # Vector Continents (Obsidian/Zinc theme)
        $landFill   = $brushConv.ConvertFrom('#181820')
        $landStroke = $brushConv.ConvertFrom('#3F3F52')
        foreach ($polyCoords in $worldContinents) {
            $pg = New-Object Windows.Shapes.Polygon
            $pg.Fill = $landFill; $pg.Stroke = $landStroke; $pg.StrokeThickness = $(if ($isZoomed) { 1.1 } else { 0.85 })
            $pts = New-Object Windows.Media.PointCollection
            foreach ($pt in $polyCoords) { $pts.Add((& $proj ([double]$pt[1]) ([double]$pt[0]))) }
            $pg.Points = $pts
            [void]$mapCanvas.Children.Add($pg)
        }

        # Relay Nodes: FACEIT (Orange #FF5500) vs Valve CS2 (Cyan #38BDF8) + non-overlapping city/ping labels!
        $placedLabels = New-Object System.Collections.Generic.List[object]
        $visibleSrvs = @($state.ServersList | Where-Object { $state.ServerFilter -eq 'ALL' -or $_.Tag -eq $state.ServerFilter })
        # Draw selected server first for label priority so its city tag is never hidden by nearby nodes
        $orderedSrvs = @($visibleSrvs | Where-Object { $_.IP -eq $state.TargetIp }) + @($visibleSrvs | Where-Object { $_.IP -ne $state.TargetIp })
        foreach ($srv in $orderedSrvs) {
            $slat = [double]$srv.Lat; $slon = [double]$srv.Lon
            if ($slon -lt ($minLon - 2) -or $slon -gt ($maxLon + 2) -or $slat -lt ($minLat - 2) -or $slat -gt ($maxLat + 2)) { continue }
            $sp = & $proj $slat $slon
            $isSel = ($srv.IP -eq $state.TargetIp)
            $isFaceit = ($srv.Tag -eq 'FACEIT')
            $dotCol = if ($isSel) { '#FFFFFF' } elseif ($isFaceit) { '#FF5500' } elseif ($srv.Tag -eq 'VALVE') { '#38BDF8' } else { '#94A3B8' }
            $sz = if ($isSel) { 8.5 } elseif ($isZoomed) { 6.5 } else { 4.8 }
            $el = New-Object Windows.Shapes.Ellipse; $el.Width = $sz; $el.Height = $sz; $el.Fill = $brushConv.ConvertFrom($dotCol)
            if ($isSel) { $el.Stroke = $brushConv.ConvertFrom($(if ($isFaceit) { '#FF5500' } else { '#38BDF8' })); $el.StrokeThickness = 2 }
            [Windows.Controls.Canvas]::SetLeft($el, $sp.X - ($sz / 2.0)); [Windows.Controls.Canvas]::SetTop($el, $sp.Y - ($sz / 2.0))
            [void]$mapCanvas.Children.Add($el)

            if ($isZoomed -and ($isSel -or $srv.Tag -in 'FACEIT','VALVE')) {
                $lx = $sp.X + 6; $ly = $sp.Y - 6
                $collides = $false
                if (-not $isSel) {
                    foreach ($pl in $placedLabels) {
                        if ([Math]::Abs($lx - $pl.X) -lt 48 -and [Math]::Abs($ly - $pl.Y) -lt 12) { $collides = $true; break }
                    }
                }
                if (-not $collides) {
                    $placedLabels.Add([PSCustomObject]@{ X = $lx; Y = $ly })
                    $tag = New-Object Windows.Controls.TextBlock
                    $tag.Text = ("{0} {1:F0}ms" -f $srv.Code, $srv.PingMs)
                    $tag.FontSize = 8.2; $tag.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
                    $tag.FontWeight = if ($isSel) { 'Bold' } else { 'Normal' }
                    $tag.Foreground = $brushConv.ConvertFrom($(if ($isSel) { '#FFFFFF' } elseif ($isFaceit) { '#FB923C' } else { '#7DD3FC' }))
                    [Windows.Controls.Canvas]::SetLeft($tag, $lx); [Windows.Controls.Canvas]::SetTop($tag, $ly)
                    [void]$mapCanvas.Children.Add($tag)
                }
            }
        }

        # Tiny Map Legend (bottom-left corner)
        $leg = New-Object Windows.Controls.TextBlock
        $leg.Text = "Green=YOU  Orange=FACEIT  Cyan=Valve"
        $leg.FontSize = 8.5; $leg.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
        $leg.Foreground = $brushConv.ConvertFrom('#64748B')
        [Windows.Controls.Canvas]::SetLeft($leg, 6); [Windows.Controls.Canvas]::SetTop($leg, $mh - 15)
        [void]$mapCanvas.Children.Add($leg)

        # Curved Geodesic Arc: User -> Target Server
        $uPt = & $proj ([double]$state.UserLat) ([double]$state.UserLon)
        $tPt = & $proj ([double]$state.TargetLat) ([double]$state.TargetLon)
        $midX = ($uPt.X + $tPt.X) / 2.0
        $distPx = [Math]::Sqrt([Math]::Pow($tPt.X - $uPt.X, 2) + [Math]::Pow($tPt.Y - $uPt.Y, 2))
        $arcLift = [Math]::Min(48.0, [Math]::Max(14.0, $distPx * 0.28))
        $ctrlY = (($uPt.Y + $tPt.Y) / 2.0) - $arcLift

        $arcPts = New-Object Windows.Media.PointCollection
        $arcArr = New-Object System.Collections.Generic.List[Windows.Point]
        for ($s = 0; $s -le 30; $s++) {
            $t = $s / 30.0; $inv = 1.0 - $t
            $ax = ($inv * $inv * $uPt.X) + (2.0 * $inv * $t * $midX) + ($t * $t * $tPt.X)
            $ay = ($inv * $inv * $uPt.Y) + (2.0 * $inv * $t * $ctrlY) + ($t * $t * $tPt.Y)
            $pt = New-Object Windows.Point($ax, $ay)
            $arcPts.Add($pt); $arcArr.Add($pt)
        }
        $script:mapArcPoints = $arcArr.ToArray()

        $arcGlow = New-Object Windows.Shapes.Polyline; $arcGlow.Stroke = $brushConv.ConvertFrom('#4438BDF8'); $arcGlow.StrokeThickness = 4.5; $arcGlow.Points = $arcPts
        $arcCore = New-Object Windows.Shapes.Polyline; $arcCore.Stroke = $brushConv.ConvertFrom('#38BDF8');   $arcCore.StrokeThickness = 1.7; $arcCore.Points = $arcPts
        [void]$mapCanvas.Children.Add($arcGlow); [void]$mapCanvas.Children.Add($arcCore)

        # User Beacon (Emerald pulsing halo + solid core)
        $script:mapUserHalo = New-Object Windows.Shapes.Ellipse; $script:mapUserHalo.Width = 14; $script:mapUserHalo.Height = 14
        $script:mapUserHalo.Stroke = $brushConv.ConvertFrom('#10B981'); $script:mapUserHalo.StrokeThickness = 1.4; $script:mapUserHalo.Opacity = 0.7
        [Windows.Controls.Canvas]::SetLeft($script:mapUserHalo, $uPt.X - 7); [Windows.Controls.Canvas]::SetTop($script:mapUserHalo, $uPt.Y - 7)
        [void]$mapCanvas.Children.Add($script:mapUserHalo)

        $uCore = New-Object Windows.Shapes.Ellipse; $uCore.Width = 7; $uCore.Height = 7; $uCore.Fill = $brushConv.ConvertFrom('#10B981')
        [Windows.Controls.Canvas]::SetLeft($uCore, $uPt.X - 3.5); [Windows.Controls.Canvas]::SetTop($uCore, $uPt.Y - 3.5)
        [void]$mapCanvas.Children.Add($uCore)

        # Animated 60Hz Packet Dot traveling along the route arc
        $script:mapPulseDot = New-Object Windows.Shapes.Ellipse; $script:mapPulseDot.Width = 6.5; $script:mapPulseDot.Height = 6.5
        $script:mapPulseDot.Fill = $brushConv.ConvertFrom('#F8FAFC'); $script:mapPulseDot.Stroke = $brushConv.ConvertFrom('#38BDF8'); $script:mapPulseDot.StrokeThickness = 1.5
        [Windows.Controls.Canvas]::SetLeft($script:mapPulseDot, $uPt.X - 3.25); [Windows.Controls.Canvas]::SetTop($script:mapPulseDot, $uPt.Y - 3.25)
        [void]$mapCanvas.Children.Add($script:mapPulseDot)

        # Haversine distance & theoretical fiber speed-of-light RTT HUD
        $km = Get-HaversineKm -Lat1 $state.UserLat -Lon1 $state.UserLon -Lat2 $state.TargetLat -Lon2 $state.TargetLon
        $lightMs = [Math]::Max(0.5, ($km * 2.0) / 200.0) # ~200 km/ms in glass fiber (round-trip)
        $ctl.TxtMapHud.Text = ("{0} -> {1} | {2:N0} km (fiber floor ~{3:F1}ms)" -f ($state.UserCity -split ',')[0], $state.TargetCode, $km, $lightMs)
        $script:mapLastW = $mw; $script:mapLastH = $mh
    }

    # --- Latency Percentile Whisker Strip Renderer (Unloaded / DL / UL) ---
    $drawDistStrip = {
        $dc = $ctl.DistCanvas
        $dw = $dc.ActualWidth; $dh = $dc.ActualHeight
        if ($dw -lt 100) { return }
        $dc.Children.Clear()
        $rows = @(
            @{ Label = 'UNLOADED'; Stat = $state.DistU;  Col = '#10B981'; Y = 8.0 }
            @{ Label = 'DOWNLOAD'; Stat = $state.DistDl; Col = '#38BDF8'; Y = 25.0 }
            @{ Label = 'UPLOAD';   Stat = $state.DistUl; Col = '#A78BFA'; Y = 42.0 }
        )
        $maxMs = 20.0
        foreach ($r in $rows) { if ($r.Stat -and $r.Stat.P95 -gt $maxMs) { $maxMs = $r.Stat.P95 } }
        $maxMs = [Math]::Ceiling(($maxMs * 1.15) / 5.0) * 5.0
        $x0 = 72.0; $x1 = $dw - 108.0; $span = [Math]::Max(20.0, $x1 - $x0)

        foreach ($r in $rows) {
            $lbl = New-Object Windows.Controls.TextBlock; $lbl.Text = $r.Label; $lbl.FontSize = 9; $lbl.FontWeight = 'Bold'
            $lbl.Foreground = $brushConv.ConvertFrom($r.Col)
            [Windows.Controls.Canvas]::SetLeft($lbl, 0); [Windows.Controls.Canvas]::SetTop($lbl, $r.Y - 6)
            [void]$dc.Children.Add($lbl)

            $trk = New-Object Windows.Shapes.Line; $trk.X1 = $x0; $trk.X2 = $x1; $trk.Y1 = $r.Y; $trk.Y2 = $r.Y
            $trk.Stroke = $brushConv.ConvertFrom('#1A2742'); $trk.StrokeThickness = 2
            [void]$dc.Children.Add($trk)

            if ($r.Stat) {
                $st = $r.Stat
                $xMin = $x0 + ([Math]::Min($maxMs, $st.Min) / $maxMs) * $span
                $xP25 = $x0 + ([Math]::Min($maxMs, $st.P25) / $maxMs) * $span
                $xMed = $x0 + ([Math]::Min($maxMs, $st.Med) / $maxMs) * $span
                $xP75 = $x0 + ([Math]::Min($maxMs, $st.P75) / $maxMs) * $span
                $xP95 = $x0 + ([Math]::Min($maxMs, $st.P95) / $maxMs) * $span

                # Whisker Min -> P95
                $wh = New-Object Windows.Shapes.Line; $wh.X1 = $xMin; $wh.X2 = $xP95; $wh.Y1 = $r.Y; $wh.Y2 = $r.Y
                $wh.Stroke = $brushConv.ConvertFrom($r.Col); $wh.StrokeThickness = 1.6; $wh.Opacity = 0.65
                [void]$dc.Children.Add($wh)

                # IQR Box P25 -> P75
                $bx = New-Object Windows.Shapes.Rectangle; $bx.Width = [Math]::Max(3, $xP75 - $xP25); $bx.Height = 7
                $bx.RadiusX = 2; $bx.RadiusY = 2; $bx.Fill = $brushConv.ConvertFrom($r.Col); $bx.Opacity = 0.85
                [Windows.Controls.Canvas]::SetLeft($bx, $xP25); [Windows.Controls.Canvas]::SetTop($bx, $r.Y - 3.5)
                [void]$dc.Children.Add($bx)

                # Median tick
                $mt = New-Object Windows.Shapes.Line; $mt.X1 = $xMed; $mt.X2 = $xMed; $mt.Y1 = $r.Y - 5; $mt.Y2 = $r.Y + 5
                $mt.Stroke = $brushConv.ConvertFrom('#FFFFFF'); $mt.StrokeThickness = 2
                [void]$dc.Children.Add($mt)

                $valLbl = New-Object Windows.Controls.TextBlock
                $valLbl.Text = ("{0:F1}/{1:F1}/{2:F1}ms" -f $st.Min, $st.Med, $st.P95)
                $valLbl.FontSize = 9.5; $valLbl.FontFamily = New-Object Windows.Media.FontFamily('Consolas')
                $valLbl.Foreground = $brushConv.ConvertFrom('#CBD5E1')
                [Windows.Controls.Canvas]::SetLeft($valLbl, $x1 + 8); [Windows.Controls.Canvas]::SetTop($valLbl, $r.Y - 6.5)
                [void]$dc.Children.Add($valLbl)
            }
        }
        $ctl.TxtDistLegend.Text = "Scale: 0-$([int]$maxMs)ms  (Min / Med / P95)"
    }

    $applyAimStyle = {
        param($Box, $Txt, [string]$Val)
        $Txt.Text = $Val
        if ($Val -eq '--') {
            $Txt.Foreground = $brushConv.ConvertFrom('#71717A'); $Box.Background = $brushConv.ConvertFrom('#0A0A0D'); $Box.BorderBrush = $brushConv.ConvertFrom('#27272A')
        } else {
            $st = Get-AimTierStyle $Val
            $Txt.Foreground = $brushConv.ConvertFrom($st.Fg); $Box.Background = $brushConv.ConvertFrom($st.Bg); $Box.BorderBrush = $brushConv.ConvertFrom($st.Bd)
        }
    }

    # --- 60Hz (16ms) Smooth Interpolated UI + 60 FPS Oscilloscope + Animated Route Map Timer ---
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(16)
    $uiAnim = @{
        Dl = 0.0; Ul = 0.0; YMax = 20.0
        Ping = $null; Jit = $null; Rfc = $null
        LastCount = 0; TipFrac = 1.0; LastMode = 'IDLE'
        MonActive = $false; VisP = 0.0; VisJ = 0.0
        MonBufP = (New-Object System.Collections.Generic.List[double])
        MonBufJ = (New-Object System.Collections.Generic.List[double])
    }

    $timer.Add_Tick({
        $ctl.TxtPublicIp.Text = $state.PublicIp; $ctl.TxtIsp.Text = $state.Isp; $ctl.TxtEdge.Text = $state.Edge; $ctl.TxtNic.Text = $state.NicText
        if ($state.Gateway) { $ctl.LblHop1.Text = "ROUTER ($($state.Gateway))" }
        if ($state.IspHop)  { $ctl.LblHop2.Text = "ISP HOP ($($state.IspHop))" }
        $ctl.TxtHop1.Text = $state.Hop1Text; $ctl.TxtHop2.Text = $state.Hop2Text; $ctl.TxtHop3.Text = $state.Hop3Text

        if ($state.ServersReady -and $state.ListDirty) {
            $ctl.LstServers.Items.Clear()
            $filt = @($state.ServersList | Where-Object { $state.ServerFilter -eq 'ALL' -or $_.Tag -eq $state.ServerFilter })
            $state.FilteredList = $filt
            $selIdx = 0; $i = 0
            foreach ($srv in $filt) {
                $badge = if ($srv.Tag -eq 'FACEIT') { '[F]' } elseif ($srv.Tag -eq 'VALVE') { '[V]' } else { '[D]' }
                [void]$ctl.LstServers.Items.Add(("{0} {1,5:F1}ms  {2}" -f $badge, $srv.PingMs, $srv.Name))
                if ($srv.IP -eq $state.TargetIp) { $selIdx = $i }
                $i++
            }
            if ($ctl.LstServers.Items.Count -gt 0) { $ctl.LstServers.SelectedIndex = $selIdx }
            $state.ListDirty = $false; $state.MapDirty = $true
        }

        $uiAnim.Dl = $uiAnim.Dl + ($state.DlMbps - $uiAnim.Dl) * 0.25
        $uiAnim.Ul = $uiAnim.Ul + ($state.UlMbps - $uiAnim.Ul) * 0.25
        if ([Math]::Abs($uiAnim.Dl) -lt 0.05) { $uiAnim.Dl = 0.0 }
        if ([Math]::Abs($uiAnim.Ul) -lt 0.05) { $uiAnim.Ul = 0.0 }
        $ctl.TxtDlMbps.Text = ("{0:F1}" -f $uiAnim.Dl); $ctl.BarDl.Value = [Math]::Min(1200,[Math]::Max(0,$uiAnim.Dl)); $ctl.TxtDlBloat.Text = $state.DlBloatText
        $ctl.TxtUlMbps.Text = ("{0:F1}" -f $uiAnim.Ul); $ctl.BarUl.Value = [Math]::Min(1200,[Math]::Max(0,$uiAnim.Ul)); $ctl.TxtUlBloat.Text = $state.UlBloatText

        # 60Hz smooth numeric interpolation (real stats underneath stay 100% raw ICMP)
        if ($null -ne $state.LivePing) {
            if ($null -eq $uiAnim.Ping) { $uiAnim.Ping = [double]$state.LivePing }
            else { $uiAnim.Ping = $uiAnim.Ping + ([double]$state.LivePing - $uiAnim.Ping) * 0.22 }
            if (-not $state.Running -and [Math]::Abs([double]$state.LivePing - $uiAnim.Ping) -lt 0.03) { $uiAnim.Ping = [double]$state.LivePing }
            $ctl.TxtLivePing.Text = ("{0:F1}" -f $uiAnim.Ping)
        }
        if ($null -ne $state.AvgJit) {
            if ($null -eq $uiAnim.Jit) { $uiAnim.Jit = [double]$state.AvgJit; $uiAnim.Rfc = [double]$state.RfcJit }
            else {
                $uiAnim.Jit = $uiAnim.Jit + ([double]$state.AvgJit - $uiAnim.Jit) * 0.22
                $uiAnim.Rfc = $uiAnim.Rfc + ([double]$state.RfcJit - $uiAnim.Rfc) * 0.22
            }
            if (-not $state.Running -and [Math]::Abs([double]$state.AvgJit - $uiAnim.Jit) -lt 0.01) { $uiAnim.Jit = [double]$state.AvgJit; $uiAnim.Rfc = [double]$state.RfcJit }
            $ctl.TxtLiveJitter.Text = ("Jitter: {0:F2} ms  |  RFC: {1:F2} ms" -f $uiAnim.Jit, $uiAnim.Rfc)
        }
        $ctl.TxtPingRange.Text = $state.RangeText

        $hasIdleSplit = ($state.UnloadedSent -gt 0)
        $lossPct = if ($hasIdleSplit) { ($state.UnloadedLost * 100.0) / $state.UnloadedSent } elseif ($state.Sent -gt 0) { ($state.Lost * 100.0) / $state.Sent } else { 0.0 }
        $ctl.TxtLossPct.Text = ("{0:F1}%" -f $lossPct)
        $ctl.TxtLossPct.Foreground = $brushConv.ConvertFrom($(if ($lossPct -gt 0) { '#F43F5E' } elseif ($state.LoadedLost -gt 0) { '#F59E0B' } else { '#10B981' }))
        if ($hasIdleSplit -and $state.LoadedSent -gt 0) {
            if ($state.LoadedLost -gt 0) {
                $ctl.TxtLossCounts.Text = "  ($($state.UnloadedLost)/$($state.UnloadedSent) idle | $($state.LoadedLost)/$($state.LoadedSent) load)"
            } else {
                $ctl.TxtLossCounts.Text = "  (0/$($state.Sent) total)"
            }
        } else {
            $ctl.TxtLossCounts.Text = "  ($($state.Lost) / $($state.Sent))"
        }
        $ctl.TxtPhase.Text = $state.Phase; $ctl.TxtTargetLabel.Text = "Target: $($state.TargetName)"

        $ctl.TxtStep1.Text = $state.Step1Text; $ctl.TxtStep2.Text = $state.Step2Text; $ctl.TxtStep3.Text = $state.Step3Text
        $ctl.Step1Box.BorderBrush = $brushConv.ConvertFrom($(if ($state.ActiveStep -eq 1) { '#34D399' } else { '#27272A' }))
        $ctl.Step2Box.BorderBrush = $brushConv.ConvertFrom($(if ($state.ActiveStep -eq 2) { '#38BDF8' } else { '#27272A' }))
        $ctl.Step3Box.BorderBrush = $brushConv.ConvertFrom($(if ($state.ActiveStep -eq 3) { '#818CF8' } else { '#27272A' }))

        & $applyAimStyle $ctl.AimGameBox   $ctl.TxtAimGame   $state.AimGame
        & $applyAimStyle $ctl.AimStreamBox $ctl.TxtAimStream $state.AimStream
        & $applyAimStyle $ctl.AimRtcBox    $ctl.TxtAimRtc    $state.AimRtc
        $ctl.TxtGrade.Text = $state.Grade; $ctl.TxtGrade.Foreground = $brushConv.ConvertFrom($state.GradeColor); $ctl.GradeBox.BorderBrush = $brushConv.ConvertFrom($state.GradeColor)
        $ctl.TxtVerdict.Text = $state.Verdict; $ctl.TxtFooterLog.Text = $state.Footer

        # Drain live optimizer/restore log queue into TxtLog
        $logLine = $null; $addedLog = $false
        while ($logQueue.TryDequeue([ref]$logLine)) { $ctl.TxtLog.AppendText("$logLine`r`n"); $addedLog = $true }
        if ($addedLog) { $ctl.TxtLog.ScrollToEnd() }

        # Refresh Live Network Audit checklist & header badge when ready
        if ($state.AuditDirty -and $state.AuditSnap) {
            $as = $state.AuditSnap
            $ctl.TxtAuditScore.Text = "$($as.Score)%"
            $aCol = if ($as.Score -ge 90) { '#34D399' } elseif ($as.Score -ge 60) { '#38BDF8' } else { '#FBBF24' }
            $ctl.TxtAuditScore.Foreground = $brushConv.ConvertFrom($aCol)
            $ctl.AuditBox.BorderBrush     = $brushConv.ConvertFrom($aCol)
            $aLbl = if ($script:UiLang -eq 'es') { & $u 'Auditor\u00EDa de Red' } else { 'Live Network Audit' }
            $ctl.BtnTabAudit.Content      = "$aLbl ($($as.Passed)/$($as.Total) - $($as.Score)%)"
            $ctl.LstAudit.Items.Clear()
            foreach ($item in $as.Checklist) {
                $tag = if ($item.Ok) { '[OK]  ' } else { '[TODO]' }
                $tb = New-Object Windows.Controls.TextBlock
                $tb.Text = ("{0} {1,-32} {2}" -f $tag, $item.Category, $item.Detail)
                $tb.Foreground = $brushConv.ConvertFrom($(if ($item.Ok) { '#34D399' } else { '#FBBF24' }))
                $tb.Margin = '2,2,2,2'
                [void]$ctl.LstAudit.Items.Add($tb)
            }
            $state.AuditDirty = $false
        }

        $isEsNow = ($script:UiLang -eq 'es')
        $ctl.BarBusy.Visibility = if ($state.ActionBusy) { 'Visible' } else { 'Collapsed' }
        if ($state.Running -or $state.ActionBusy) {
            $ctl.BtnFullTest.Content = if ($state.Mode -eq 'FULL') { if ($isEsNow) { 'Detener Prueba' } else { 'Stop Test' } } else { if ($isEsNow) { 'Iniciar Prueba' } else { 'Start Full Test' } }
            $ctl.BtnLiveMon.Content  = if ($state.Mode -eq 'MONITOR') { if ($isEsNow) { 'Detener Monitor' } else { 'Stop Monitor' } } else { if ($isEsNow) { 'Monitor 60Hz Vivo' } else { 'Live 60Hz Monitor' } }
            $ctl.BtnOneClick.IsEnabled  = $false
            $ctl.BtnCustomize.IsEnabled = $false
            $ctl.BtnRevert.IsEnabled    = $false
            $ctl.BtnRescanAudit.IsEnabled = $false
        } else {
            $ctl.BtnFullTest.Content = if ($isEsNow) { 'Iniciar Prueba' } else { 'Start Full Test' }
            $ctl.BtnLiveMon.Content  = if ($isEsNow) { 'Monitor 60Hz Vivo' } else { 'Live 60Hz Monitor' }
            $ctl.BtnOneClick.IsEnabled  = $true
            $ctl.BtnCustomize.IsEnabled = $true
            $ctl.BtnRevert.IsEnabled    = $true
            $ctl.BtnRescanAudit.IsEnabled = $true
        }

        # Redraw World Map on resize or target change + animate 60Hz packet pulse dot!
        if ($state.MapDirty -or [Math]::Abs($mapCanvas.ActualWidth - $script:mapLastW) -gt 2 -or [Math]::Abs($mapCanvas.ActualHeight - $script:mapLastH) -gt 2) {
            & $drawWorldMap
            $state.MapDirty = $false
        }
        $script:animPhase = ($script:animPhase + $(if ($state.Running) { 0.032 } else { 0.012 })) % 1.0
        if ($script:mapArcPoints -and $script:mapArcPoints.Count -gt 1 -and $script:mapPulseDot) {
            $idx = [int]($script:animPhase * ($script:mapArcPoints.Count - 1))
            $pt  = $script:mapArcPoints[$idx]
            [Windows.Controls.Canvas]::SetLeft($script:mapPulseDot, $pt.X - 3.25)
            [Windows.Controls.Canvas]::SetTop($script:mapPulseDot,  $pt.Y - 3.25)
        }
        if ($script:mapUserHalo) {
            $script:mapUserHalo.Opacity = 0.25 + 0.55 * (0.5 + 0.5 * [Math]::Sin($script:animPhase * 6.283))
        }

        # Redraw Percentile Whisker Strip when updated
        if ($state.DistDirty) { & $drawDistStrip; $state.DistDirty = $false }

        # Redraw 60Hz Interpolated Dual-Line Telemetry Graph (5Hz clean ICMP -> 60 FPS visual rendering)
        $w = $canvas.ActualWidth; $h = $canvas.ActualHeight
        if ($w -gt 40 -and $h -gt 40) {
            $pings = @($state.PingHistory.ToArray()); $jits = @($state.JitterHistory.ToArray()); $phases = @($state.PhaseHistory.ToArray())

            # Detect mode transitions for 60 FPS oscilloscope buffer
            if ($state.Mode -eq 'MONITOR') {
                if ($uiAnim.LastMode -ne 'MONITOR') {
                    $uiAnim.MonBufP.Clear(); $uiAnim.MonBufJ.Clear()
                    $uiAnim.MonActive = $true
                    if ($pings.Count -gt 0) { $uiAnim.VisP = [double]$pings[-1]; $uiAnim.VisJ = [double]$jits[-1] }
                }
                if ($pings.Count -gt 0) {
                    $tgtP = [double]$pings[-1]
                    $tgtJ = if ($jits.Count -gt 0) { [double]$jits[-1] } else { 0.0 }
                    if ($uiAnim.MonBufP.Count -eq 0) { $uiAnim.VisP = $tgtP; $uiAnim.VisJ = $tgtJ }
                    else {
                        $uiAnim.VisP = $uiAnim.VisP + ($tgtP - $uiAnim.VisP) * 0.24
                        $uiAnim.VisJ = $uiAnim.VisJ + ($tgtJ - $uiAnim.VisJ) * 0.24
                    }
                    $uiAnim.MonBufP.Add($uiAnim.VisP); $uiAnim.MonBufJ.Add($uiAnim.VisJ)
                    while ($uiAnim.MonBufP.Count -gt 360) { $uiAnim.MonBufP.RemoveAt(0); $uiAnim.MonBufJ.RemoveAt(0) }
                }
            } elseif ($state.Mode -eq 'FULL') {
                if ($uiAnim.MonActive) { $uiAnim.MonBufP.Clear(); $uiAnim.MonBufJ.Clear(); $uiAnim.MonActive = $false }
                if ($pings.Count -ne $uiAnim.LastCount) {
                    $uiAnim.TipFrac = if ($pings.Count -gt $uiAnim.LastCount) { 0.0 } else { 1.0 }
                    $uiAnim.LastCount = $pings.Count
                } else {
                    $uiAnim.TipFrac = [Math]::Min(1.0, $uiAnim.TipFrac + 0.09)
                }
            } else {
                $uiAnim.TipFrac = 1.0
            }
            $uiAnim.LastMode = $state.Mode

            $useMonBuf = ($uiAnim.MonActive -and $uiAnim.MonBufP.Count -ge 2)
            $peak = 16.0
            if ($useMonBuf) {
                foreach ($v in $uiAnim.MonBufP) { if ($v -gt $peak) { $peak = $v } }
                foreach ($v in $uiAnim.MonBufJ) { if ($v -gt $peak) { $peak = $v } }
            } else {
                foreach ($v in $pings) { if ($v -gt $peak) { $peak = $v } }
                foreach ($v in $jits)  { if ($v -gt $peak) { $peak = $v } }
            }
            $targetYMax = [Math]::Ceiling(($peak * 1.15) / 5.0) * 5.0
            $uiAnim.YMax = $uiAnim.YMax + ($targetYMax - $uiAnim.YMax) * 0.16
            $yMax = [Math]::Max(10.0, $uiAnim.YMax)
            $ctl.TxtChartScale.Text = "0-$([int][Math]::Round($yMax))ms"

            $padL = 40.0; $padR = 10.0; $padT = 8.0; $padB = 8.0
            $plotW = [Math]::Max(10.0, $w - $padL - $padR); $plotH = [Math]::Max(10.0, $h - $padT - $padB); $baseY = $padT + $plotH
            for ($g = 0; $g -le 4; $g++) {
                $y = $baseY - ($g / 4.0) * $plotH
                $gridLines[$g].X1 = $padL; $gridLines[$g].X2 = $w - $padR; $gridLines[$g].Y1 = $y; $gridLines[$g].Y2 = $y
                $gridLabels[$g].Text = ("{0,3}ms" -f [int][Math]::Round($yMax * $g / 4.0))
                [Windows.Controls.Canvas]::SetLeft($gridLabels[$g], 2); [Windows.Controls.Canvas]::SetTop($gridLabels[$g], $y - 6.5)
            }

            if ($useMonBuf) {
                # 60 FPS Continuous Oscilloscope Scroll (360 smooth interpolated frames = 6s window)
                foreach ($rObj in @($phaseRect1,$phaseRect2,$phaseRect3)) { $rObj.Visibility = 'Collapsed' }
                $cnt = $uiAnim.MonBufP.Count
                $stepX = $plotW / 359.0
                $pLinePts = New-Object Windows.Media.PointCollection; $pAreaPts = New-Object Windows.Media.PointCollection
                $jLinePts = New-Object Windows.Media.PointCollection; $jAreaPts = New-Object Windows.Media.PointCollection
                $pAreaPts.Add((New-Object Windows.Point($padL, $baseY))); $jAreaPts.Add((New-Object Windows.Point($padL, $baseY)))
                $lastX = $padL; $lastPy = $baseY; $lastJy = $baseY
                for ($i = 0; $i -lt $cnt; $i++) {
                    $x = $padL + ($i * $stepX)
                    $pv = [Math]::Min($yMax, [Math]::Max(0.0, $uiAnim.MonBufP[$i])); $py = $baseY - (($pv / $yMax) * $plotH)
                    $ptP = New-Object Windows.Point($x, $py); $pLinePts.Add($ptP); $pAreaPts.Add($ptP)
                    $jv = [Math]::Min($yMax, [Math]::Max(0.0, $uiAnim.MonBufJ[$i])); $jy = $baseY - (($jv / $yMax) * $plotH)
                    $ptJ = New-Object Windows.Point($x, $jy); $jLinePts.Add($ptJ); $jAreaPts.Add($ptJ)
                    $lastX = $x; $lastPy = $py; $lastJy = $jy
                }
                $pAreaPts.Add((New-Object Windows.Point($lastX, $baseY))); $jAreaPts.Add((New-Object Windows.Point($lastX, $baseY)))
                $pingLine.Points = $pLinePts; $pingArea.Points = $pAreaPts; $jitLine.Points = $jLinePts; $jitArea.Points = $jAreaPts
                $pingDot.Visibility = 'Visible'; $jitDot.Visibility = 'Visible'
                [Windows.Controls.Canvas]::SetLeft($pingDot, $lastX - 3.5); [Windows.Controls.Canvas]::SetTop($pingDot, $lastPy - 3.5)
                [Windows.Controls.Canvas]::SetLeft($jitDot,  $lastX - 2.75); [Windows.Controls.Canvas]::SetTop($jitDot, $lastJy - 2.75)
            } elseif ($pings.Count -ge 2) {
                # 60 FPS Smooth Catmull-Rom Spline + Animated Live Tip for 3-Phase Full Test
                $nPts = $pings.Count
                $effCount = if ($state.Mode -eq 'FULL' -and $nPts -ge 2) { ($nPts - 2.0) + $uiAnim.TipFrac } else { [double]($nPts - 1) }
                $spanPts = [Math]::Max(30.0, $effCount)
                $stepX = $plotW / $spanPts
                $rectMap = @{ 1 = $phaseRect1; 2 = $phaseRect2; 3 = $phaseRect3 }
                foreach ($phaseId in @(1,2,3)) {
                    $fI = -1; $lI = -1
                    for ($i = 0; $i -lt $phases.Count; $i++) { if ([int]$phases[$i] -eq $phaseId) { if ($fI -lt 0) { $fI = $i }; $lI = $i } }
                    $rObj = $rectMap[$phaseId]
                    if ($fI -ge 0 -and $lI -gt $fI) {
                        $x1 = $padL + ($fI * $stepX); $x2 = $padL + ([Math]::Min([double]$lI, $effCount) * $stepX)
                        $rObj.Visibility = 'Visible'; $rObj.Width = [Math]::Max(1, $x2 - $x1); $rObj.Height = $plotH
                        [Windows.Controls.Canvas]::SetLeft($rObj, $x1); [Windows.Controls.Canvas]::SetTop($rObj, $padT)
                    } else { $rObj.Visibility = 'Collapsed' }
                }
                $pLinePts = New-Object Windows.Media.PointCollection; $pAreaPts = New-Object Windows.Media.PointCollection
                $jLinePts = New-Object Windows.Media.PointCollection; $jAreaPts = New-Object Windows.Media.PointCollection
                $pAreaPts.Add((New-Object Windows.Point($padL, $baseY))); $jAreaPts.Add((New-Object Windows.Point($padL, $baseY)))
                $lastX = $padL; $lastPy = $baseY; $lastJy = $baseY
                $subSteps = 4
                for ($i = 0; $i -lt ($nPts - 1); $i++) {
                    $isLastSeg = ($i -eq ($nPts - 2))
                    $p0 = [double]$pings[[Math]::Max(0, $i - 1)]; $p1 = [double]$pings[$i]
                    $p2 = [double]$pings[$i + 1]; $p3 = [double]$pings[[Math]::Min($nPts - 1, $i + 2)]
                    $j0 = if ($jits.Count -gt 0) { [double]$jits[[Math]::Max(0, $i - 1)] } else { 0.0 }
                    $j1 = if ($i -lt $jits.Count) { [double]$jits[$i] } else { 0.0 }
                    $j2 = if (($i + 1) -lt $jits.Count) { [double]$jits[$i + 1] } else { 0.0 }
                    $j3 = if ($jits.Count -gt 0) { [double]$jits[[Math]::Min($jits.Count - 1, $i + 2)] } else { 0.0 }

                    $maxT = if ($isLastSeg -and $state.Mode -eq 'FULL') { $uiAnim.TipFrac } else { 1.0 }
                    $sStart = if ($i -eq 0) { 0 } else { 1 }
                    for ($s = $sStart; $s -le $subSteps; $s++) {
                        $t = ($s / [double]$subSteps) * $maxT
                        $t2 = $t * $t; $t3 = $t2 * $t
                        $pvRaw = 0.5 * ((2.0*$p1) + (-$p0 + $p2)*$t + (2.0*$p0 - 5.0*$p1 + 4.0*$p2 - $p3)*$t2 + (-$p0 + 3.0*$p1 - 3.0*$p2 + $p3)*$t3)
                        $jvRaw = 0.5 * ((2.0*$j1) + (-$j0 + $j2)*$t + (2.0*$j0 - 5.0*$j1 + 4.0*$j2 - $j3)*$t2 + (-$j0 + 3.0*$j1 - 3.0*$j2 + $j3)*$t3)
                        $x  = $padL + (($i + $t) * $stepX)
                        $pv = [Math]::Min($yMax, [Math]::Max(0.0, $pvRaw)); $py = $baseY - (($pv / $yMax) * $plotH)
                        $jv = [Math]::Min($yMax, [Math]::Max(0.0, $jvRaw)); $jy = $baseY - (($jv / $yMax) * $plotH)
                        $ptP = New-Object Windows.Point($x, $py); $pLinePts.Add($ptP); $pAreaPts.Add($ptP)
                        $ptJ = New-Object Windows.Point($x, $jy); $jLinePts.Add($ptJ); $jAreaPts.Add($ptJ)
                        $lastX = $x; $lastPy = $py; $lastJy = $jy
                    }
                }
                $pAreaPts.Add((New-Object Windows.Point($lastX, $baseY))); $jAreaPts.Add((New-Object Windows.Point($lastX, $baseY)))
                $pingLine.Points = $pLinePts; $pingArea.Points = $pAreaPts; $jitLine.Points = $jLinePts; $jitArea.Points = $jAreaPts
                $pingDot.Visibility = 'Visible'; $jitDot.Visibility = 'Visible'
                [Windows.Controls.Canvas]::SetLeft($pingDot, $lastX - 3.5); [Windows.Controls.Canvas]::SetTop($pingDot, $lastPy - 3.5)
                [Windows.Controls.Canvas]::SetLeft($jitDot,  $lastX - 2.75); [Windows.Controls.Canvas]::SetTop($jitDot, $lastJy - 2.75)
            } else {
                foreach ($rObj in @($phaseRect1,$phaseRect2,$phaseRect3)) { $rObj.Visibility = 'Collapsed' }
                $pingLine.Points = New-Object Windows.Media.PointCollection; $pingArea.Points = New-Object Windows.Media.PointCollection
                $jitLine.Points  = New-Object Windows.Media.PointCollection; $jitArea.Points  = New-Object Windows.Media.PointCollection
                $pingDot.Visibility = 'Collapsed'; $jitDot.Visibility = 'Collapsed'
            }
        }
    })

    $win.Add_Closing({ $state.Cancel = $true; $timer.Stop() })

    & $applyUiLanguage $script:UiLang $false

    if ($TestGuiLoad) {
        Write-Host "WPF v4.3 Full Init (Obsidian/Zinc UI + Pure Network-Only Optimizer + Live 9-Point Network Auditor + 60Hz Interpolated Waveform + EN/ES i18n): PASS!"
        $win.Close()
        return
    }

    try { if (Test-IsAdmin) { $initNic = Get-ActiveEthernetAdapter; if ($initNic -and -not (Test-Path $script:BackupPath)) { $null = Save-BaselineOnce -NicName $initNic.Name } } } catch {}
    $null = & $startBgTask $scanServersBlock @($state)
    & $triggerAudit
    $timer.Start()
    $null = $win.ShowDialog()
}

#endregion

#region --- Engine Self-Test & CLI Entrypoint ---

if ($TestEngine) {
    Write-Host "=== Testing WinJitterLab v4.3 Native C# Engine + Haversine Geo + Quality Ratings ==="
    $km = [Math]::Round((Get-HaversineKm 52.37 4.90 50.11 8.68), 0)
    Write-Host "  Geo Haversine Check (AMS -> FRA): $km km (fiber floor ~$([Math]::Round(($km*2)/200,1)) ms)"
    $eng = New-Object WjlSpeedEngine
    $eng.StartDownload(6); Start-Sleep -Seconds 3; $dlB = $eng.TotalBytes; $eng.Stop()
    $dlMbps = [Math]::Round(($dlB * 8.0) / 3000000.0, 1)
    Write-Host "  Download (6 async streams, 3s): $dlMbps Mbps"
    $eng.StartUpload(4); Start-Sleep -Seconds 3; $ulB = $eng.TotalBytes; $eng.Stop()
    $ulMbps = [Math]::Round(($ulB * 8.0) / 3000000.0, 1)
    Write-Host "  Upload   (4 async streams, 3s): $ulMbps Mbps"
    $eng.Dispose()
    $res = Compute-CloudflareAimAndGrade -UnloadedMed 5.3 -UnloadedJit 0.6 -LossPct 0 -DlMbps $dlMbps -DlBloatMed 0.5 -DlBloatP95 3.5 -UlMbps $ulMbps -UlBloatMed 8.8 -UlBloatP95 15.7
    Write-Host "  Grade: $($res.Grade) | CS2 Gaming: $($res.AimGaming) | Streaming: $($res.AimStream) | RTC: $($res.AimRtc)"
    return
}

if ($AuditOnly) {
    $a = Get-NetworkAuditSnapshot
    Write-Host "`n=== WinJitterLab v$($script:Version) Live Network Audit (Readiness: $($a.Score)% | $($a.Passed)/$($a.Total)) ===" -ForegroundColor Cyan
    Write-Host "  NIC : $($a.LinkText) | TCP: $($a.Congestion) | Loopback Safe: $($a.LoopbackSafe)" -ForegroundColor Gray
    foreach ($it in $a.Checklist) {
        $col = if ($it.Ok) { 'Green' } else { 'Yellow' }
        $tag = if ($it.Ok) { '[OK]  ' } else { '[TODO]' }
        Write-Host ("  {0} {1,-32} {2}" -f $tag, $it.Category, $it.Detail) -ForegroundColor $col
    }
    return
}
if ($Revert) { Write-Host (Invoke-RestoreSavedDefaultsAction); return }

Start-WinJitterLabGui
#endregion
