<#
.SYNOPSIS
    Abdool Tweaks Engine, System Helpers & Complete Catalog
    Safe, reversible Windows 10/11 optimizer tweaks with backup & undo support.
#>

# ==============================================================================
# Configuration (Easy to rebrand in one place)
# ==============================================================================
$script:AppBrand = @{
    Name       = 'VoltX'
    AuthorAr   = 'عبدول'
    AuthorEn   = 'Abdool'
    SubtitleAr = 'تصميم وتطوير: عبدول'
    SubtitleEn = 'Created by Abdool'
    Version    = '2.0.0'
    CliName    = 'voltx'
    DataDir    = (Join-Path $env:LOCALAPPDATA 'VoltX')
}

if (-not (Test-Path $script:AppBrand.DataDir)) {
    try {
        New-Item -Path $script:AppBrand.DataDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
    } catch {
        $fallbackDir = Join-Path $PSScriptRoot 'data'
        $script:AppBrand.DataDir = $fallbackDir
        if (-not (Test-Path $fallbackDir)) { New-Item -Path $fallbackDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null }
    }
}
$script:BackupPath = Join-Path $script:AppBrand.DataDir 'backup.json'
$script:LogPath    = Join-Path $script:AppBrand.DataDir 'voltx.log'

# ==============================================================================
# Native Memory API (Live RAM & Working Set Trimming)
# ==============================================================================
if (-not ([System.Management.Automation.PSTypeName]'Abdool.MemoryNative').Type) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

namespace Abdool {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    public class MEMORYSTATUSEX {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
        public MEMORYSTATUSEX() {
            this.dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX));
        }
    }

    public static class MemoryNative {
        [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GlobalMemoryStatusEx([In, Out] MEMORYSTATUSEX lpBuffer);

        [DllImport("psapi.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool EmptyWorkingSet(IntPtr hProcess);

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        public static extern int SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
    }
}
"@ -ErrorAction SilentlyContinue
}

function Get-MemoryStats {
    $mem = New-Object Abdool.MEMORYSTATUSEX
    if ([Abdool.MemoryNative]::GlobalMemoryStatusEx($mem)) {
        $totalGB = [math]::Round($mem.ullTotalPhys / 1GB, 1)
        $availGB = $mem.ullAvailPhys / 1GB
        $usedGB  = [math]::Round($totalGB - $availGB, 1)
        $pct     = if ($totalGB -gt 0) { [math]::Min(100, [math]::Max(0, [math]::Round(($usedGB / $totalGB) * 100, 1))) } else { 0 }
        return [PSCustomObject]@{
            TotalGB = $totalGB
            UsedGB  = $usedGB
            AvailGB = [math]::Round($availGB, 1)
            Percent = $pct
        }
    }
    return [PSCustomObject]@{ TotalGB = 0; UsedGB = 0; AvailGB = 0; Percent = 0 }
}

function Invoke-FreeRam {
    $before = (Get-MemoryStats).UsedGB
    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
    $count = 0
    foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
        try {
            if ($p.Id -ne 0 -and $p.Id -ne 4 -and $p.Handle -ne [IntPtr]::Zero) {
                if ([Abdool.MemoryNative]::EmptyWorkingSet($p.Handle)) { $count++ }
            }
        } catch {}
    }
    Start-Sleep -Milliseconds 150
    $after = (Get-MemoryStats).UsedGB
    $freedMB = [math]::Max(0, [math]::Round(($before - $after) * 1024, 0))
    return "Trimmed $count processes. Freed approx. ${freedMB} MB (Used: $before -> $after GB)"
}

function Get-LiveNetworkSummary {
    $res = [PSCustomObject]@{ Mode = 'Offline'; Label = 'Offline'; Signal = -1; SSID = '' }
    try {
        $wlan = & netsh wlan show interfaces 2>$null
        if ($wlan) {
            $stateLine = ($wlan | Select-String '^\s*State\s*:\s*(.+)$' | Select-Object -First 1)
            if ($stateLine -and $stateLine.Matches[0].Groups[1].Value.Trim() -eq 'connected') {
                $ssid = ''
                $sig  = -1
                $sLine = ($wlan | Select-String '^\s*SSID\s*:\s*(.+)$' | Select-Object -First 1)
                if ($sLine) { $ssid = $sLine.Matches[0].Groups[1].Value.Trim() }
                $gLine = ($wlan | Select-String '^\s*Signal\s*:\s*(\d+)%' | Select-Object -First 1)
                if ($gLine) { $sig = [int]$gLine.Matches[0].Groups[1].Value }
                $res.Mode = 'Wi-Fi'
                $res.SSID = $ssid
                $res.Signal = $sig
                $res.Label = if ($sig -ge 0) { "Wi-Fi • $sig%" } else { 'Wi-Fi' }
                return $res
            }
        }
    } catch {}
    try {
        $up = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' } | Select-Object -First 1
        if ($up) {
            $res.Mode = 'Ethernet'
            $res.Label = 'Ethernet • Up'
            $res.SSID = $up.Name
        }
    } catch {}
    return $res
}

function Get-SystemHardwareInfo {
    $mem = Get-MemoryStats
    $ramRounded = [math]::Round($mem.TotalGB)
    $diskType = 'SSD'
    try {
        $sysDrive = ($env:SystemDrive -replace ':', '')
        $part = Get-Partition -DriveLetter $sysDrive -ErrorAction Stop | Select-Object -First 1
        $phys = Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq $part.DiskNumber } | Select-Object -First 1
        if ($phys -and $phys.MediaType) {
            if ($phys.MediaType -eq 'HDD') { $diskType = 'HDD' }
            elseif ($phys.MediaType -eq 'SSD') { $diskType = 'SSD' }
        }
    } catch {}
    return [PSCustomObject]@{
        RamGB    = $ramRounded
        DiskType = $diskType
    }
}

# ==============================================================================
# Backup / Restore Helpers (for Real Undo Mode)
# ==============================================================================
function Load-BackupStore {
    if (Test-Path $script:BackupPath) {
        try {
            $raw = Get-Content -Path $script:BackupPath -Raw -Encoding UTF8
            if ($raw) {
                $obj = $raw | ConvertFrom-Json
                $ht = @{}
                foreach ($prop in $obj.PSObject.Properties) {
                    $ht[$prop.Name] = $prop.Value
                }
                return $ht
            }
        } catch {}
    }
    return @{}
}

function Save-BackupStore([hashtable]$Store) {
    try {
        $Store | ConvertTo-Json -Depth 6 | Set-Content -Path $script:BackupPath -Encoding UTF8
    } catch {}
}

function Backup-RegValue([string]$Key, [string]$Path, [string]$Name) {
    $store = Load-BackupStore
    $entryKey = "reg|$Key|$Path|$Name"
    if ($store.ContainsKey($entryKey)) { return }
    $exists = $false
    $val = $null
    $kind = 'DWord'
    try {
        if (Test-Path $Path) {
            $item = Get-Item -Path $Path -ErrorAction Stop
            if ($item.Property -contains $Name) {
                $exists = $true
                $val = $item.GetValue($Name)
                $kind = $item.GetValueKind($Name).ToString()
            }
        }
    } catch {}
    $store[$entryKey] = @{ Exists = $exists; Value = $val; Kind = $kind }
    Save-BackupStore $store
}

function Set-AbdReg([string]$Key, [string]$Path, [string]$Name, $Value, [string]$Type = 'DWord') {
    Backup-RegValue -Key $Key -Path $Path -Name $Name
    if (-not (Test-Path $Path)) {
        New-Item -Path $Path -Force | Out-Null
    }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

function Restore-AbdReg([string]$Key, [string]$Path, [string]$Name, $FallbackValue = $null, [string]$FallbackType = 'DWord', [switch]$RemoveIfNoBackup) {
    $store = Load-BackupStore
    $entryKey = "reg|$Key|$Path|$Name"
    if ($store.ContainsKey($entryKey)) {
        $entry = $store[$entryKey]
        if ($entry.Exists) {
            if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
            New-ItemProperty -Path $Path -Name $Name -Value $entry.Value -PropertyType $entry.Kind -Force | Out-Null
        } else {
            Remove-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
        }
        $store.Remove($entryKey) | Out-Null
        Save-BackupStore $store
    } elseif ($RemoveIfNoBackup) {
        Remove-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
    } elseif ($null -ne $FallbackValue) {
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
        New-ItemProperty -Path $Path -Name $Name -Value $FallbackValue -PropertyType $FallbackType -Force | Out-Null
    }
}

function Set-AbdService([string]$Key, [string]$ServiceName, [string]$StartupType = 'Disabled', [switch]$StopNow) {
    $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if (-not $svc) { return "Service '$ServiceName' not found (skipped)" }
    $store = Load-BackupStore
    $entryKey = "svc|$Key|$ServiceName"
    if (-not $store.ContainsKey($entryKey)) {
        $oldStart = (Get-CimInstance Win32_Service -Filter "Name='$ServiceName'" -ErrorAction SilentlyContinue).StartMode
        if (-not $oldStart) { $oldStart = 'Manual' }
        $store[$entryKey] = @{ StartMode = $oldStart }
        Save-BackupStore $store
    }
    Set-Service -Name $ServiceName -StartupType $StartupType -ErrorAction Stop
    if ($StopNow -and $svc.Status -eq 'Running') {
        Stop-Service -Name $ServiceName -Force -ErrorAction SilentlyContinue
    }
    return "Service '$ServiceName' -> $StartupType"
}

function Restore-AbdService([string]$Key, [string]$ServiceName, [string]$FallbackStart = 'Manual') {
    $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if (-not $svc) { return "Service '$ServiceName' not found (skipped)" }
    $store = Load-BackupStore
    $entryKey = "svc|$Key|$ServiceName"
    $target = $FallbackStart
    if ($store.ContainsKey($entryKey)) {
        $mode = $store[$entryKey].StartMode
        switch ($mode) {
            'Auto'     { $target = 'Automatic' }
            'Manual'   { $target = 'Manual' }
            'Disabled' { $target = 'Disabled' }
            default    { $target = $FallbackStart }
        }
        $store.Remove($entryKey) | Out-Null
        Save-BackupStore $store
    }
    Set-Service -Name $ServiceName -StartupType $target -ErrorAction SilentlyContinue
    return "Service '$ServiceName' restored -> $target"
}

function New-AbdWallpaper([string]$OutPath) {
    Add-Type -AssemblyName System.Drawing
    $w = 1920; $h = 1080
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
    $g.Clear([System.Drawing.Color]::FromArgb(255, 5, 13, 14))

    # Central deep royal purple radial glow
    $gp = New-Object System.Drawing.Drawing2D.GraphicsPath
    $gp.AddEllipse(260, -80, 1400, 1240)
    $pgb = New-Object System.Drawing.Drawing2D.PathGradientBrush($gp)
    $pgb.CenterColor = [System.Drawing.Color]::FromArgb(135, 16, 185, 129)
    $pgb.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 5, 13, 14))
    $g.FillPath($pgb, $gp)

    # Secondary lower-right accent glow
    $gp2 = New-Object System.Drawing.Drawing2D.GraphicsPath
    $gp2.AddEllipse(1050, 420, 980, 760)
    $pgb2 = New-Object System.Drawing.Drawing2D.PathGradientBrush($gp2)
    $pgb2.CenterColor = [System.Drawing.Color]::FromArgb(90, 20, 184, 166)
    $pgb2.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 5, 13, 14))
    $g.FillPath($pgb2, $gp2)

    # Upper-left subtle indigo glow
    $gp3 = New-Object System.Drawing.Drawing2D.GraphicsPath
    $gp3.AddEllipse(-240, -180, 920, 780)
    $pgb3 = New-Object System.Drawing.Drawing2D.PathGradientBrush($gp3)
    $pgb3.CenterColor = [System.Drawing.Color]::FromArgb(75, 6, 95, 70)
    $pgb3.SurroundColors = @([System.Drawing.Color]::FromArgb(0, 5, 13, 14))
    $g.FillPath($pgb3, $gp3)

    $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
    $pgb.Dispose(); $gp.Dispose()
    $pgb2.Dispose(); $gp2.Dispose()
    $pgb3.Dispose(); $gp3.Dispose()
    $g.Dispose(); $bmp.Dispose()
}

function Invoke-RestorePointCreate {
    Enable-ComputerRestore -Drive "$($env:SystemDrive)\" -ErrorAction SilentlyContinue
    # Allow multiple restore points per day temporarily
    $rpPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    if (Test-Path $rpPath) {
        New-ItemProperty -Path $rpPath -Name 'SystemRestorePointCreationFrequency' -Value 0 -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null
    }
    Checkpoint-Computer -Description 'VoltX Backup' -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
    return 'System Restore Point "VoltX Backup" created.'
}

function Invoke-WingetInstall([string]$PackageId, [string]$DisplayName) {
    $wg = Get-Command winget -ErrorAction SilentlyContinue
    if (-not $wg) { throw 'winget is not available on this Windows installation.' }
    $out = & winget install --id $PackageId -e --silent --accept-package-agreements --accept-source-agreements 2>&1
    if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne -1978335189) {
        throw "winget failed for $DisplayName ($PackageId): $($out -join ' ')"
    }
    return "$DisplayName installed/up-to-date via winget."
}

function Invoke-WingetUninstall([string]$PackageId, [string]$DisplayName) {
    $wg = Get-Command winget -ErrorAction SilentlyContinue
    if (-not $wg) { throw 'winget is not available.' }
    $null = & winget uninstall --id $PackageId -e --silent 2>&1
    return "$DisplayName uninstall requested via winget."
}

function Set-ActiveDns([string[]]$Servers) {
    $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' }
    if (-not $adapters) { $adapters = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' } }
    $store = Load-BackupStore
    foreach ($a in $adapters) {
        $ek = "dns|$($a.InterfaceIndex)"
        if (-not $store.ContainsKey($ek)) {
            $cur = Get-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            $store[$ek] = @{ Servers = @($cur.ServerAddresses) }
        }
        if ($Servers -and $Servers.Count -gt 0) {
            Set-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -ServerAddresses $Servers -ErrorAction SilentlyContinue
        } else {
            Set-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -ResetServerAddresses -ErrorAction SilentlyContinue
        }
    }
    Save-BackupStore $store
    Clear-DnsClientCache -ErrorAction SilentlyContinue
}

function Restore-ActiveDns {
    $store = Load-BackupStore
    $adapters = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' }
    foreach ($a in $adapters) {
        $ek = "dns|$($a.InterfaceIndex)"
        if ($store.ContainsKey($ek) -and $store[$ek].Servers -and $store[$ek].Servers.Count -gt 0) {
            Set-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -ServerAddresses @($store[$ek].Servers) -ErrorAction SilentlyContinue
            $store.Remove($ek) | Out-Null
        } else {
            Set-DnsClientServerAddress -InterfaceIndex $a.InterfaceIndex -ResetServerAddresses -ErrorAction SilentlyContinue
        }
    }
    Save-BackupStore $store
    Clear-DnsClientCache -ErrorAction SilentlyContinue
}

# ==============================================================================
# Categories & Localized Strings
# ==============================================================================
$script:Categories = @(
    @{ Id = 'presets';     Ar = 'الإعدادات الجاهزة';                  En = 'Presets';                            SubAr = 'اختيارات بنقرة واحدة. اختر إعداداً، راجع التعديلات، ثم اضغط تشغيل.';      SubEn = 'One-click selections. Pick a preset, review the tweaks, then click Run.' }
    @{ Id = 'performance'; Ar = 'الأداء';                             En = 'Performance';                        SubAr = 'الطاقة والمؤثرات والإقلاع وسلوك القرص مضبوطة للسرعة.';                    SubEn = 'Power, visuals, boot, and disk behavior tuned for speed.' }
    @{ Id = 'gaming';      Ar = 'الألعاب';                            En = 'Gaming';                             SubAr = 'زمن استجابة أقل، وثبات أفضل بالإطارات، وانقطاعات أقل.';                    SubEn = 'Lower latency, smoother frame pacing, and fewer interruptions.' }
    @{ Id = 'network';     Ar = 'الشبكة والـ DNS';                    En = 'Network & DNS';                      SubAr = 'Ping أقل، أفضل DNS للألعاب وحجب الإعلانات، وتحسين TCP.';                 SubEn = 'Lower ping, gaming/ad-blocking DNS, and TCP tuning.' }
    @{ Id = 'wifi';        Ar = 'الواي فاي والإنترنت Pro';            En = 'Wi-Fi & Internet Pro';               SubAr = 'تقوية إشارة الواي فاي، تقليل التقطيع، فحص Ping وعرض كلمة السر المحفوظة.'; SubEn = 'Boost Wi-Fi stability, cut lag spikes, ping test & saved Wi-Fi key viewer.' }
    @{ Id = 'ram';         Ar = 'الذاكرة (RAM)';                      En = 'Memory (RAM)';                       SubAr = 'قلّل استهلاك الذاكرة بالخلفية. اختر بالضبط شنو تريد تطفي.';                SubEn = 'Reduce background memory usage. Choose exactly what to turn off.' }
    @{ Id = 'privacy';     Ar = 'الخصوصية وإزالة الزوائد';            En = 'Privacy & Debloat';                  SubAr = 'أزِل التتبع والإعلانات والتطبيقات الجاهزة الزايدة.';                       SubEn = 'Remove telemetry, ads, suggestions, and preinstalled bloat.' }
    @{ Id = 'services';    Ar = 'الخدمات والتحديثات';                 En = 'Services & Updates';                 SubAr = 'خلّي ويندوز هادي ويمكن التنبؤ بسلوكه.';                                   SubEn = 'Keep Windows quiet and predictable.' }
    @{ Id = 'appearance';  Ar = 'المظهر (بدون تأثير على الأداء)';     En = 'Appearance (Zero Perf Cost)';        SubAr = 'الشكل والإحساس بألوان VoltX — تصميم وتطوير: عبدول. ولا واحد يكلف أداء.';  SubEn = 'VoltX cyber emerald look & feel — Created by Abdool. Zero perf cost.' }
    @{ Id = 'tools';       Ar = 'الأدوات والصيانة';                   En = 'Tools & Maintenance';                SubAr = 'تنظيف وإصلاح وأدوات نظام. هذي إجراءات تُنفّذ مرة واحدة.';                  SubEn = 'Cleanup, repair, and system utilities. These are one-shot actions.' }
    @{ Id = 'apps';        Ar = 'التطبيقات';                          En = 'Apps';                               SubAr = 'تثبت تطبيقات مشهورة عبر winget.';                                          SubEn = 'Install popular applications via winget.' }
)

# ==============================================================================
# Presets (matching screenshot 1 exactly)
# ==============================================================================
$script:Presets = @(
    @{
        Id     = 'low_end'
        NameAr = 'جهاز ضعيف'
        NameEn = 'Low-End PC'
        DescAr = 'للأجهزة الضعيفة (رام 4-8 جيجا، HDD): مؤثرات أخف، عمليات خلفية أقل، Defender ألطف، وبدون تغييرات خطرة.'
        DescEn = 'For weak PCs (4-8 GB RAM, HDD): lighter visuals, fewer background processes, gentler Defender, no risky changes.'
        Tweaks = @(
            'perf_powerplan','perf_visual','perf_transparency','perf_fastshutdown','perf_ntfs_lastaccess','perf_defender_light',
            'game_gamemode','game_stickykeys',
            'net_tcp','net_do_p2p',
            'ram_free_now','ram_wsearch','ram_svchost','ram_browser_sleep','ram_cdp',
            'priv_telemetry','priv_ads','priv_bing','priv_search_hl','priv_copilot_widgets','priv_bg_apps','priv_activity_recall','priv_wer','priv_edge_bg','priv_smbv1',
            'svc_unnecessary','svc_no_autoreboot'
        )
    }
    @{
        Id     = 'full_gaming'
        NameAr = 'ألعاب كامل'
        NameEn = 'Full Gaming'
        DescAr = 'الأداء والألعاب والشبكة والخصوصية وإزالة الزوائد. يتخطى العناصر المعلمة بتحذير.'
        DescEn = 'Performance, gaming, network, privacy & debloat. Skips items marked with a warning.'
        Tweaks = @(
            'perf_powerplan','perf_nopowersave','perf_hibernate','perf_visual','perf_transparency','perf_fastshutdown','perf_ntfs_lastaccess','perf_defender_light',
            'game_gamemode','game_hags','game_mmcss','game_mouseaccel','game_stickykeys',
            'net_tcp','net_nagle','net_dns_cf','net_nic_powersave','net_qos','net_do_p2p',
            'ram_free_now','ram_browser_sleep',
            'priv_telemetry','priv_ads','priv_bing','priv_search_hl','priv_copilot_widgets','priv_bg_apps','priv_activity_recall','priv_wer','priv_edge_bg','priv_debloat_apps','priv_smbv1','priv_remote_assist',
            'svc_unnecessary','svc_no_autoreboot','svc_no_gpudrivers'
        )
    }
    @{
        Id     = 'safe_balanced'
        NameAr = 'آمن ومتوازن'
        NameEn = 'Safe & Balanced'
        DescAr = 'مجموعة قليلة المخاطر. بدون حذف تطبيقات وبدون تغيير خدمات.'
        DescEn = 'Low-risk selection. No app removals and no service changes.'
        Tweaks = @(
            'perf_powerplan','perf_visual','perf_fastshutdown','perf_ntfs_lastaccess','perf_defender_light',
            'game_gamemode','game_mouseaccel','game_stickykeys',
            'net_tcp','net_do_p2p',
            'priv_telemetry','priv_ads','priv_bing','priv_search_hl','priv_activity_recall','priv_smbv1',
            'svc_no_autoreboot'
        )
    }
    @{
        Id     = 'low_ram'
        NameAr = 'رام قليل'
        NameEn = 'Low RAM'
        DescAr = 'كل شي يقلل استهلاك الذاكرة بالخلفية بدون ما يخرب ميزات.'
        DescEn = 'Everything that cuts background RAM usage without breaking features.'
        Tweaks = @(
            'ram_free_now','ram_wsearch','ram_svchost','ram_browser_sleep','ram_cdp','ram_location',
            'priv_copilot_widgets','priv_bg_apps','priv_edge_bg','priv_wer',
            'perf_transparency'
        )
    }
    @{
        Id     = 'appearance_pack'
        NameAr = 'حزمة المظهر'
        NameEn = 'Appearance Pack'
        DescAr = 'وضع داكن، لون زمردي-سيان، خلفية VoltX، وشريط مهام أنظف.'
        DescEn = 'Dark mode, emerald-cyan accent, VoltX wallpaper, and cleaner taskbar.'
        Tweaks = @(
            'app_darkmode','app_purple_accent','app_wallpaper','app_ext_hidden','app_explorer_thispc','app_classic_ctx','app_clean_taskbar','app_desktop_icons','app_cleartype'
        )
    }
    @{
        Id     = 'wifi_boost'
        NameAr = 'تسريع الواي فاي والإنترنت'
        NameEn = 'Wi-Fi & Ping Boost'
        DescAr = 'إيقاف توفير طاقة الواي فاي، DNS سريع، إيقاف تقييد الشبكة، TCP وتحسين Ping بدون تقطيع.'
        DescEn = 'Disable Wi-Fi power saving, fast DNS, remove throttling, TCP & Nagle optimization for low ping.'
        Tweaks = @(
            'net_tcp','net_dns_cf','net_nic_powersave','net_qos','net_do_p2p','net_throttle_off',
            'wifi_power_perf','wifi_roaming_low','wifi_sense_off','wifi_prefer_5ghz','wifi_refresh_cache','wifi_ping_test'
        )
    }
)

# ==============================================================================
# Complete Tweaks Catalog (77 items matching screenshots 2-15)
# ==============================================================================
$script:Tweaks = @(
    # --- PERFORMANCE (9) ---
    @{
        Id = 'perf_powerplan'; Cat = 'performance'; Badge = 'safe'; Rec = $true
        NameAr = 'خطة طاقة الأداء الأقصى'; NameEn = 'Ultimate Performance Power Plan'
        DescAr = 'خطة بأعلى أداء بدون خنق المعالج'; DescEn = 'Highest-performance power plan with no CPU throttling'
    }
    @{
        Id = 'perf_nopowersave'; Cat = 'performance'; Badge = ''; Rec = $false
        NameAr = 'تعطيل توفير الطاقة (PCIe / USB / إيقاف أنوية المعالج)'; NameEn = 'Disable Power Saving (PCIe / USB / Core Parking)'
        DescAr = 'بدون إيقاف USB أو توفير طاقة PCIe أو إيقاف أنوية المعالج'; DescEn = 'No USB suspend, PCIe power saving, or CPU core parking'
    }
    @{
        Id = 'perf_hibernate'; Cat = 'performance'; Badge = ''; Rec = $false
        NameAr = 'تعطيل السبات'; NameEn = 'Disable Hibernation'
        DescAr = 'يوفر مساحة على القرص. على HDD اتركه شغّال لأن Fast Startup يسرّع الإقلاع'; DescEn = 'Frees disk space. Leave ON on HDD so Fast Startup keeps boot fast'
    }
    @{
        Id = 'perf_visual'; Cat = 'performance'; Badge = 'safe'; Rec = $true
        NameAr = 'المؤثرات البصرية: أفضل أداء'; NameEn = 'Visual Effects: Best Performance'
        DescAr = 'إيقاف الحركات مع الإبقاء على نعومة الخطوط'; DescEn = 'Turn off animations while keeping smooth screen fonts'
    }
    @{
        Id = 'perf_transparency'; Cat = 'performance'; Badge = ''; Rec = $false
        NameAr = 'تعطيل الشفافية'; NameEn = 'Disable Transparency'
        DescAr = 'حمل أقل على كرت الشاشة والمعالج من تأثير التمويه'; DescEn = 'Less GPU and CPU load from acrylic blur effects'
    }
    @{
        Id = 'perf_fastshutdown'; Cat = 'performance'; Badge = 'safe'; Rec = $true
        NameAr = 'إيقاف تشغيل أسرع وبدون تأخير عند البدء'; NameEn = 'Faster Shutdown & No Startup Delay'
        DescAr = 'مهلة أقصر لإغلاق الخدمات والتطبيقات، وبرامج البدء تشتغل فوراً'; DescEn = 'Shorter wait timeout for closing apps/services; startup apps launch immediately'
    }
    @{
        Id = 'perf_fgpriority'; Cat = 'performance'; Badge = ''; Rec = $false
        NameAr = 'أولوية أعلى للتطبيق النشط'; NameEn = 'Higher Foreground App Priority'
        DescAr = 'الأدلة متضاربة. اختياري وتأثيره صغير'; DescEn = 'Mixed evidence. Optional with small impact'
    }
    @{
        Id = 'perf_ntfs_lastaccess'; Cat = 'performance'; Badge = 'safe'; Rec = $true
        NameAr = 'NTFS: إيقاف تحديث وقت آخر وصول'; NameEn = 'NTFS: Disable Last Access Timestamp'
        DescAr = 'كتابات أقل على القرص عند كل قراءة ملف'; DescEn = 'Fewer disk writes every time a file is read'
    }
    @{
        Id = 'perf_defender_light'; Cat = 'performance'; Badge = 'safe'; Rec = $true
        NameAr = 'Defender: فحص أخف بالخلفية'; NameEn = 'Defender: Lighter Background Scans'
        DescAr = 'الحماية تبقى شغّالة. الفحص يشتغل بأولوية واطئة وحمل أقل على المعالج'; DescEn = 'Protection stays ON. Scans run at lower priority with less CPU load'
    }

    # --- GAMING (7) ---
    @{
        Id = 'game_gamemode'; Cat = 'gaming'; Badge = 'safe'; Rec = $true
        NameAr = 'تشغيل Game Mode وإيقاف Game Bar / DVR'; NameEn = 'Enable Game Mode & Disable Game Bar / DVR'
        DescAr = 'Game Mode شغّال، بدون تسجيل بالخلفية، وبدون تحسينات ملء الشاشة'; DescEn = 'Game Mode ON, no background capture, no fullscreen optimizations'
    }
    @{
        Id = 'game_hags'; Cat = 'gaming'; Badge = ''; Rec = $false
        NameAr = 'جدولة GPU بالعتاد'; NameEn = 'Hardware-Accelerated GPU Scheduling (HAGS)'
        DescAr = 'زمن استجابة أقل على كروت الشاشة المدعومة (يحتاج إعادة تشغيل)'; DescEn = 'Lower latency on supported GPUs (restart required)'
    }
    @{
        Id = 'game_mmcss'; Cat = 'gaming'; Badge = ''; Rec = $false
        NameAr = 'أولوية الألعاب للمعالج والكرت (MMCSS)'; NameEn = 'MMCSS Gaming CPU & GPU Priority'
        DescAr = 'الأدلة متضاربة. الفائدة صغيرة أو غير ملموسة على كثير من الأجهزة'; DescEn = 'Mixed evidence. Small or negligible benefit on many systems'
    }
    @{
        Id = 'game_mouseaccel'; Cat = 'gaming'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل تسارع الماوس'; NameEn = 'Disable Mouse Acceleration'
        DescAr = 'حركة ماوس 1:1 (إيقاف تحسين دقة المؤشر)'; DescEn = '1:1 raw mouse movement (turns off Enhance Pointer Precision)'
    }
    @{
        Id = 'game_stickykeys'; Cat = 'gaming'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل نوافذ Sticky / Filter Keys'; NameEn = 'Disable Sticky / Filter Keys Popups'
        DescAr = 'ما تظهر نافذة إذا ضغطت Shift خمس مرات داخل اللعبة'; DescEn = 'Stops the popup when pressing Shift five times in-game'
    }
    @{
        Id = 'game_hvci'; Cat = 'gaming'; Badge = 'warn'; Rec = $false
        NameAr = 'تعطيل Memory Integrity (VBS / HVCI)'; NameEn = 'Disable Memory Integrity (VBS / HVCI)'
        DescAr = 'قد يزيد FPS على المعالجات القديمة لكنه يقلل الأمان. مايكروسوفت تنصح بتركه شغّال، والتحديثات قد ترجعه'; DescEn = 'May boost FPS on older CPUs but lowers security. Microsoft recommends leaving it ON'
    }
    @{
        Id = 'game_vmp'; Cat = 'gaming'; Badge = 'warn'; Rec = $false
        NameAr = 'تعطيل Virtual Machine Platform'; NameEn = 'Disable Virtual Machine Platform'
        DescAr = 'مايكروسوفت تذكره كعامل مؤثر على الألعاب. يعطّل WSL2 وتطبيقات أندرويد وبعض المحاكيات'; DescEn = 'Microsoft cites it as impacting games. Disables WSL2, Android apps, and some emulators'
    }

    # --- NETWORK (7) ---
    @{
        Id = 'net_tcp'; Cat = 'network'; Badge = 'safe'; Rec = $true
        NameAr = 'تحسين TCP'; NameEn = 'TCP Optimization'
        DescAr = 'Autotuning طبيعي، RSS شغّال، وإيقاف ECN والطوابع الزمنية وheuristics'; DescEn = 'Normal autotuning, RSS enabled; ECN, timestamps, and heuristics off'
    }
    @{
        Id = 'net_nagle'; Cat = 'network'; Badge = ''; Rec = $false
        NameAr = 'تعطيل خوارزمية Nagle (تقليل Ping)'; NameEn = 'Disable Nagle Algorithm (Lower Ping)'
        DescAr = 'يفيد فقط تطبيقات TCP اللحظية اللي ما تضبطها بنفسها. تأثيره صغير'; DescEn = 'Helps only real-time TCP apps that do not set TCPNoDelay themselves'
    }
    @{
        Id = 'net_dns_cf'; Cat = 'network'; Badge = ''; Rec = $false; Group = 'dns'
        NameAr = 'DNS: Cloudflare (1.1.1.1)'; NameEn = 'DNS: Cloudflare (1.1.1.1)'
        DescAr = 'DNS سريع ومحترم للخصوصية على الكروت الفعّالة'; DescEn = 'Fast, privacy-respecting DNS on active adapters'
    }
    @{
        Id = 'net_dns_google'; Cat = 'network'; Badge = ''; Rec = $false; Group = 'dns'
        NameAr = 'DNS: Google (8.8.8.8)'; NameEn = 'DNS: Google (8.8.8.8)'
        DescAr = 'بديل عن Cloudflare. لا تختار الاثنين'; DescEn = 'Alternative to Cloudflare. Do not select both'
    }
    @{
        Id = 'net_nic_powersave'; Cat = 'network'; Badge = ''; Rec = $false
        NameAr = 'تعطيل توفير الطاقة لكرت الشبكة'; NameEn = 'Disable Network Adapter Power Saving'
        DescAr = 'الكرت ما ينام، فما تصير قفزات Ping عشوائية'; DescEn = 'Prevents NIC sleep and random ping spikes'
    }
    @{
        Id = 'net_qos'; Cat = 'network'; Badge = ''; Rec = $false
        NameAr = 'إزالة حجز عرض النطاق (QoS)'; NameEn = 'Remove QoS Bandwidth Reservation'
        DescAr = 'يخلي برامجك تستخدم 100% من عرض النطاق'; DescEn = 'Allows applications to utilize 100% of available bandwidth'
    }
    @{
        Id = 'net_do_p2p'; Cat = 'network'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل Delivery Optimization (P2P)'; NameEn = 'Disable Delivery Optimization (P2P)'
        DescAr = 'يمنع رفع تحديثات ويندوز لأجهزة ثانية'; DescEn = 'Stops uploading Windows updates to other PCs'
    }
    @{
        Id = 'net_dns_quad9'; Cat = 'network'; Badge = 'safe'; Rec = $false; Group = 'dns'
        NameAr = 'DNS: Quad9 (9.9.9.9) — أمان وحماية'; NameEn = 'DNS: Quad9 (9.9.9.9) — Security'
        DescAr = 'DNS آمن يحمي من المواقع الضارة والتصيد (بديل عن Cloudflare/Google)'; DescEn = 'Security-focused DNS blocking malicious domains (alternative to Cloudflare/Google)'
    }
    @{
        Id = 'net_dns_adguard'; Cat = 'network'; Badge = 'safe'; Rec = $false; Group = 'dns'
        NameAr = 'DNS: AdGuard (94.140.14.14) — حجب الإعلانات'; NameEn = 'DNS: AdGuard (94.140.14.14) — Ad Block'
        DescAr = 'يقلل الإعلانات والمتتبعات على مستوى الشبكة بالكامل'; DescEn = 'Blocks ads and trackers network-wide (alternative DNS)'
    }
    @{
        Id = 'net_throttle_off'; Cat = 'network'; Badge = 'safe'; Rec = $true
        NameAr = 'إيقاف تقييد الشبكة أثناء الألعاب (NetworkThrottling)'; NameEn = 'Disable Network Throttling Index'
        DescAr = 'يرفع حد معالجة حزم الشبكة وقت اللعب والبث المباشر'; DescEn = 'Removes MMCSS background network throttling during gaming & streaming'
    }

    # --- WI-FI & INTERNET PRO (10) ---
    @{
        Id = 'wifi_power_perf'; Cat = 'wifi'; Badge = 'safe'; Rec = $true
        NameAr = 'تحسين كرت الواي فاي للألعاب (منع النوم)'; NameEn = 'Wi-Fi Adapter Max Performance (No Sleep)'
        DescAr = 'يمنع ويندوز من فصل أو إضعاف كرت الواي فاي لتوفير الطاقة (يقلل قفزات Ping)'; DescEn = 'Stops Windows from putting the Wi-Fi card to sleep (prevents ping spikes)'
    }
    @{
        Id = 'wifi_roaming_low'; Cat = 'wifi'; Badge = 'safe'; Rec = $true
        NameAr = 'تقليل تقطيع التنقل (Wi-Fi Roaming)'; NameEn = 'Lower Wi-Fi Roaming Aggressiveness'
        DescAr = 'يثبت الاتصال بالشبكة الحالية بدل البحث والتبديل المتكرر (إذا كان الكرت يدعمها)'; DescEn = 'Stays locked on current AP to avoid micro-drops while gaming (if supported)'
    }
    @{
        Id = 'wifi_prefer_5ghz'; Cat = 'wifi'; Badge = 'safe'; Rec = $true
        NameAr = 'تفضيل تردد 5GHz السريع (إذا مدعوم)'; NameEn = 'Prefer Fast 5GHz Wi-Fi Band'
        DescAr = 'يجبر كرت الواي فاي على تفضيل شبكة 5GHz لسرعة أعلى وتشويش أقل'; DescEn = 'Prefers 5GHz over crowded 2.4GHz when supported by your adapter'
    }
    @{
        Id = 'wifi_sense_off'; Cat = 'wifi'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل Wi-Fi Sense والمشاركة التلقائية'; NameEn = 'Disable Wi-Fi Sense & Auto-Connect Sharing'
        DescAr = 'يمنع الاتصال التلقائي بشبكات مفتوحة أو مشاركة بيانات الاتصال'; DescEn = 'Prevents auto-joining open hotspots and sharing Wi-Fi credentials'
    }
    @{
        Id = 'wifi_ping_test'; Cat = 'wifi'; Badge = ''; Rec = $true
        NameAr = 'فحص سرعة الاستجابة والـ Ping الفوري'; NameEn = 'Run Live Ping Test (1.1.1.1 & 8.8.8.8)'
        DescAr = 'يقيس أقل/متوسط/أعلى Ping ويسجّل النتيجة فوراً داخل السجل'; DescEn = 'Measures min/avg/max latency to Cloudflare & Google and logs results'
    }
    @{
        Id = 'wifi_info_key'; Cat = 'wifi'; Badge = ''; Rec = $false
        NameAr = 'عرض تفاصيل الواي فاي وكلمة السر المحفوظة'; NameEn = 'Show Wi-Fi Signal Info & Saved Password'
        DescAr = 'يعرض اسم الشبكة، قوة الإشارة، التردد، السرعة، وكلمة السر في السجل'; DescEn = 'Prints SSID, signal %, band, link speed, and saved Wi-Fi key in Log'
    }
    @{
        Id = 'wifi_refresh_cache'; Cat = 'wifi'; Badge = ''; Rec = $false
        NameAr = 'إنعاش إشارة الواي فاي ومسح DNS و ARP'; NameEn = 'Refresh Wi-Fi Signal, Flush DNS & ARP'
        DescAr = 'ينظّف كاش DNS وARP ويجدّد عنوان الشبكة لحل التهنيج المؤقت'; DescEn = 'Flushes DNS/ARP caches and refreshes active network configuration'
    }
    @{
        Id = 'wifi_restart_adapter'; Cat = 'wifi'; Badge = ''; Rec = $false
        NameAr = 'إعادة تشغيل كرت الواي فاي (حل التقطيع)'; NameEn = 'Restart Wi-Fi Adapter (Fix Stuttering)'
        DescAr = 'يفصل كرت الواي فاي ويعيد تشغيله خلال ثوانٍ لحل مشاكل الاتصال المعلّق'; DescEn = 'Cycles the Wi-Fi adapter off and back on to fix stuck connections'
    }
    @{
        Id = 'wifi_disable_ipv6'; Cat = 'wifi'; Badge = 'warn'; Rec = $false
        NameAr = 'تعطيل IPv6 مؤقتاً (حل بطء بعض الراوترات)'; NameEn = 'Disable IPv6 on Active Adapters'
        DescAr = 'يساعد مع بعض الراوترات القديمة أو الألعاب التي تهنّج على IPv6 (قابل للتراجع)'; DescEn = 'Fixes lag/timeouts on some older routers or games (reversible via Undo)'
    }
    @{
        Id = 'wifi_open_settings'; Cat = 'wifi'; Badge = ''; Rec = $false
        NameAr = 'فتح إعدادات الواي فاي والشبكة'; NameEn = 'Open Windows Wi-Fi Settings'
        DescAr = 'يفتح صفحة الشبكة والواي فاي مباشرة في إعدادات ويندوز'; DescEn = 'Opens Windows Wi-Fi settings page directly'
    }

    # --- RAM (10) ---
    @{
        Id = 'ram_free_now'; Cat = 'ram'; Badge = ''; Rec = $true
        NameAr = 'تفريغ الرام الآن'; NameEn = 'Free RAM Now'
        DescAr = 'يحرر الذاكرة المخزنة فوراً. تأثيره مؤقت بطبيعته'; DescEn = 'Releases cached working sets immediately. Naturally temporary'
    }
    @{
        Id = 'ram_sysmain'; Cat = 'ram'; Badge = ''; Rec = $false
        NameAr = 'تعطيل SysMain (Superfetch) و Prefetch'; NameEn = 'Disable SysMain (Superfetch) & Prefetch'
        DescAr = 'الاختبارات متضاربة: يوفر حوالي 100 ميغا كاش لكن بعض التطبيقات تفتح أبطأ. فقط إذا SysMain نفسه يرفع المعالج أو القرص'; DescEn = 'Mixed tests: saves ~100 MB cache but may slow app launch. Only if SysMain spikes CPU/disk'
    }
    @{
        Id = 'ram_wsearch'; Cat = 'ram'; Badge = ''; Rec = $false
        NameAr = 'تعطيل فهرسة بحث ويندوز'; NameEn = 'Disable Windows Search Indexing'
        DescAr = 'يوفر حوالي 50-300 ميغا ويقلل نشاط القرص على HDD. البحث بالملفات يصير أبطأ'; DescEn = 'Saves ~50-300 MB RAM and reduces HDD activity. File search becomes slower'
    }
    @{
        Id = 'ram_svchost'; Cat = 'ram'; Badge = ''; Rec = $false
        NameAr = 'دمج عمليات svchost (عمليات أقل)'; NameEn = 'Merge svchost Processes (Fewer Processes)'
        DescAr = 'عمليات خدمات أقل. WinUtil يقترحه للأجهزة بـ 12 جيجا رام أو أقل. يحتاج إعادة تشغيل'; DescEn = 'Fewer service host processes. Suggested for <= 12 GB RAM. Restart required'
    }
    @{
        Id = 'ram_browser_sleep'; Cat = 'ram'; Badge = ''; Rec = $true
        NameAr = 'توفير ذاكرة المتصفح (Edge + Chrome)'; NameEn = 'Browser Memory Saver (Edge + Chrome)'
        DescAr = 'التبويبات الخاملة تنام بعد 5 دقائق وتحرر ذاكرتها'; DescEn = 'Idle tabs sleep after 5 minutes and release memory'
    }
    @{
        Id = 'ram_spooler'; Cat = 'ram'; Badge = 'warn'; Rec = $false
        NameAr = 'تعطيل Print Spooler'; NameEn = 'Disable Print Spooler'
        DescAr = 'فقط إذا ما تطبع أبداً. الطباعة تتوقف'; DescEn = 'Only if you never print. Disables printing'
    }
    @{
        Id = 'ram_bt_touch'; Cat = 'ram'; Badge = 'warn'; Rec = $false
        NameAr = 'تعطيل خدمات البلوتوث ولوحة اللمس'; NameEn = 'Disable Bluetooth & Touch Keyboard Services'
        DescAr = 'فقط إذا ما تستخدم البلوتوث أو اللمس'; DescEn = 'Only if you do not use Bluetooth or touch input'
    }
    @{
        Id = 'ram_cdp'; Cat = 'ram'; Badge = ''; Rec = $false
        NameAr = 'تعطيل Connected Devices Platform'; NameEn = 'Disable Connected Devices Platform'
        DescAr = 'يوقف خدمة الخلفية الخاصة بالمشاركة بين الأجهزة'; DescEn = 'Stops the background cross-device sharing service'
    }
    @{
        Id = 'ram_location'; Cat = 'ram'; Badge = ''; Rec = $false
        NameAr = 'تعطيل خدمة الموقع'; NameEn = 'Disable Location Service'
        DescAr = 'التطبيقات ما تكدر تقرأ موقعك'; DescEn = 'Prevents apps from reading your location'
    }
    @{
        Id = 'ram_xbox'; Cat = 'ram'; Badge = 'warn'; Rec = $false
        NameAr = 'تعطيل خدمات Xbox بالخلفية'; NameEn = 'Disable Background Xbox Services'
        DescAr = 'يعطّل تطبيق Xbox و Game Pass. لا تختاره إذا تستخدمهم'; DescEn = 'Breaks Xbox app and Game Pass. Skip if you use them'
    }

    # --- PRIVACY & DEBLOAT (13) ---
    @{
        Id = 'priv_telemetry'; Cat = 'privacy'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل التتبع وجمع البيانات'; NameEn = 'Disable Telemetry & Data Collection'
        DescAr = 'سياسة + خدمة DiagTrack + مهام التتبع المجدولة'; DescEn = 'Policy + DiagTrack service + scheduled telemetry tasks'
    }
    @{
        Id = 'priv_ads'; Cat = 'privacy'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل الإعلانات والاقتراحات والتثبيت التلقائي'; NameEn = 'Disable Ads, Suggestions & Auto-Installs'
        DescAr = 'بدون تطبيقات مروّجة أو نصائح أو إعلانات شاشة القفل'; DescEn = 'No promoted apps, tips, or lock-screen suggestions'
    }
    @{
        Id = 'priv_bing'; Cat = 'privacy'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل نتائج Bing والويب بقائمة ابدأ'; NameEn = 'Disable Bing & Web Results in Start Menu'
        DescAr = 'البحث بقائمة ابدأ يبقى محلي وأسرع'; DescEn = 'Keeps Start Menu search local and faster'
    }
    @{
        Id = 'priv_search_hl'; Cat = 'privacy'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل Search highlights'; NameEn = 'Disable Search Highlights'
        DescAr = 'بدون لوحات ديناميكية أو محتوى ويب بصندوق البحث'; DescEn = 'Removes dynamic illustrations and web content in search box'
    }
    @{
        Id = 'priv_copilot_widgets'; Cat = 'privacy'; Badge = ''; Rec = $false
        NameAr = 'تعطيل Copilot و Widgets والأخبار'; NameEn = 'Disable Copilot, Widgets & News'
        DescAr = 'يزيل لوحات الذكاء الاصطناعي والأخبار (ويوفر رام أيضاً)'; DescEn = 'Removes AI and news panels (also frees RAM)'
    }
    @{
        Id = 'priv_bg_apps'; Cat = 'privacy'; Badge = ''; Rec = $false
        NameAr = 'تعطيل تطبيقات الخلفية'; NameEn = 'Disable Background Store Apps'
        DescAr = 'تطبيقات Store تتوقف عن الاشتغال بعد إغلاقها'; DescEn = 'Store apps stop running after you close them'
    }
    @{
        Id = 'priv_activity_recall'; Cat = 'privacy'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل سجل النشاط و Recall / الذكاء الاصطناعي'; NameEn = 'Disable Activity History & AI Recall'
        DescAr = 'بدون رفع الخط الزمني وبدون تحليل البيانات بالذكاء الاصطناعي'; DescEn = 'No timeline uploads and no AI screen analysis'
    }
    @{
        Id = 'priv_wer'; Cat = 'privacy'; Badge = ''; Rec = $false
        NameAr = 'تعطيل تقارير أخطاء ويندوز'; NameEn = 'Disable Windows Error Reporting'
        DescAr = 'ما ترسل تقارير الأعطال، والخدمة معطلة'; DescEn = 'Stops sending crash reports and disables the WER service'
    }
    @{
        Id = 'priv_edge_bg'; Cat = 'privacy'; Badge = ''; Rec = $false
        NameAr = 'Edge: بدون Startup Boost أو وضع الخلفية'; NameEn = 'Edge: No Startup Boost or Background Mode'
        DescAr = 'Edge يتوقف عن التحميل المسبق والاشتغال بالخلفية'; DescEn = 'Stops Edge from preloading and staying alive in the background'
    }
    @{
        Id = 'priv_debloat_apps'; Cat = 'privacy'; Badge = ''; Rec = $false
        NameAr = 'حذف التطبيقات الزايدة'; NameEn = 'Remove Bloatware Apps'
        DescAr = 'الأخبار والطقس و Clipchamp و Skype و Teams و Solitaire وغيرها'; DescEn = 'News, Weather, Clipchamp, Skype, Teams, Solitaire, etc.'
    }
    @{
        Id = 'priv_onedrive'; Cat = 'privacy'; Badge = 'warn'; Rec = $false
        NameAr = 'إزالة OneDrive'; NameEn = 'Uninstall OneDrive'
        DescAr = 'يحذف تطبيق OneDrive. ملفاتك تبقى على القرص'; DescEn = 'Removes the OneDrive app. Your local files stay intact'
    }
    @{
        Id = 'priv_smbv1'; Cat = 'privacy'; Badge = 'safe'; Rec = $true
        NameAr = 'تعطيل SMBv1 (أمان)'; NameEn = 'Disable SMBv1 (Security)'
        DescAr = 'يغلق بروتوكول مشاركة ملفات قديم وضعيف'; DescEn = 'Closes a legacy, insecure file-sharing protocol'
    }
    @{
        Id = 'priv_remote_assist'; Cat = 'privacy'; Badge = ''; Rec = $false
        NameAr = 'تعطيل المساعدة عن بعد'; NameEn = 'Disable Remote Assistance'
        DescAr = 'بدون اتصالات مساعدة عن بعد واردة'; DescEn = 'Blocks incoming Remote Assistance connections'
    }

    # --- SERVICES & UPDATES (3) ---
    @{
        Id = 'svc_unnecessary'; Cat = 'services'; Badge = ''; Rec = $false
        NameAr = 'تعطيل الخدمات غير الضرورية'; NameEn = 'Disable Unnecessary Services'
        DescAr = 'الخرائط والفاكس والعرض التجريبي والهاتف والرقابة الأبوية و NFC ومشاركة WMP'; DescEn = 'Maps, Fax, Retail Demo, Phone, Parental Controls, NFC, WMP sharing'
    }
    @{
        Id = 'svc_no_autoreboot'; Cat = 'services'; Badge = 'safe'; Rec = $true
        NameAr = 'بدون إعادة تشغيل إجبارية بعد التحديث'; NameEn = 'No Forced Reboot After Updates'
        DescAr = 'ويندوز ما يعيد التشغيل وانت مسجل دخول'; DescEn = 'Windows will not auto-restart while you are signed in'
    }
    @{
        Id = 'svc_no_gpudrivers'; Cat = 'services'; Badge = ''; Rec = $false
        NameAr = 'منع Windows Update من استبدال تعريف كرت الشاشة'; NameEn = 'Block Windows Update GPU Driver Replacement'
        DescAr = 'يحافظ على تعريف NVIDIA / AMD. تحدثه أنت يدوياً'; DescEn = 'Keeps your NVIDIA / AMD driver intact until you update manually'
    }

    # --- APPEARANCE (9) ---
    @{
        Id = 'app_darkmode'; Cat = 'appearance'; Badge = ''; Rec = $true
        NameAr = 'الوضع الداكن (التطبيقات + النظام)'; NameEn = 'Dark Mode (Apps + System)'
        DescAr = 'ثيم داكن بكل مكان'; DescEn = 'Dark theme everywhere'
    }
    @{
        Id = 'app_purple_accent'; Cat = 'appearance'; Badge = ''; Rec = $true
        NameAr = 'لون VoltX الزمردي-سيان'; NameEn = 'عبدول Emerald Accent'
        DescAr = 'Emerald Teal على قائمة ابدأ وشريط المهام وأشرطة العنوان والحواف'; DescEn = 'Emerald teal across Start, Taskbar, title bars, and borders'
    }
    @{
        Id = 'app_wallpaper'; Cat = 'appearance'; Badge = ''; Rec = $true
        NameAr = 'خلفية VoltX'; NameEn = 'عبدول Wallpaper'
        DescAr = 'خلفية داكنة بتوهج زمردي تُولّد تلقائياً (يمكن استرجاع القديمة)'; DescEn = 'Auto-generated obsidian wallpaper with emerald glow (reversible)'
    }
    @{
        Id = 'app_ext_hidden'; Cat = 'appearance'; Badge = ''; Rec = $true
        NameAr = 'إظهار امتدادات الملفات والملفات المخفية'; NameEn = 'Show File Extensions & Hidden Files'
        DescAr = 'تشوف .png / .bat / .exe والعناصر المخفية'; DescEn = 'See .png / .bat / .exe extensions and hidden items'
    }
    @{
        Id = 'app_explorer_thispc'; Cat = 'appearance'; Badge = ''; Rec = $true
        NameAr = 'Explorer يفتح على This PC مع عرض مضغوط'; NameEn = 'Open Explorer to This PC (Compact View)'
        DescAr = 'مدير ملفات أنظف وأكثر كثافة'; DescEn = 'Cleaner, denser File Explorer layout'
    }
    @{
        Id = 'app_classic_ctx'; Cat = 'appearance'; Badge = ''; Rec = $false
        NameAr = 'قائمة كليك يمين الكلاسيكية (ويندوز 11)'; NameEn = 'Classic Right-Click Menu (Windows 11)'
        DescAr = 'القائمة الكاملة بدون "إظهار المزيد من الخيارات"'; DescEn = 'Full context menu without "Show more options"'
    }
    @{
        Id = 'app_clean_taskbar'; Cat = 'appearance'; Badge = ''; Rec = $false
        NameAr = 'شريط مهام نظيف (يسار، بدون Widgets / Chat / Task View)'; NameEn = 'Clean Taskbar (Left, no Widgets / Chat / Task View)'
        DescAr = 'محاذاة لليسار مع أيقونة بحث فقط'; DescEn = 'Left-aligned with search icon only'
    }
    @{
        Id = 'app_desktop_icons'; Cat = 'appearance'; Badge = ''; Rec = $false
        NameAr = 'أيقونات سطح المكتب: This PC والمستخدم ولوحة التحكم'; NameEn = 'Desktop Icons: This PC, User & Control Panel'
        DescAr = 'أيقونات سطح المكتب الكلاسيكية المفيدة'; DescEn = 'Useful classic desktop icons'
    }
    @{
        Id = 'app_cleartype'; Cat = 'appearance'; Badge = ''; Rec = $false
        NameAr = 'خطوط ClearType أوضح'; NameEn = 'Sharper ClearType Fonts'
        DescAr = 'عرض نصوص أحدّ وأوضح'; DescEn = 'Crisper, sharper text rendering'
    }

    # --- TOOLS & MAINTENANCE (12) ---
    @{
        Id = 'tool_temp'; Cat = 'tools'; Badge = ''; Rec = $true
        NameAr = 'تنظيف الملفات المؤقتة وسلة المحذوفات'; NameEn = 'Clean Temp Files & Recycle Bin'
        DescAr = 'Temp وتقارير الأخطاء وكاش المصغرات وسلة المحذوفات'; DescEn = 'Temp, error reports, thumbnail cache, and Recycle Bin'
    }
    @{
        Id = 'tool_wu_cache'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'مسح كاش تحميل Windows Update'; NameEn = 'Clear Windows Update Download Cache'
        DescAr = 'يحذف ملفات التحديث القديمة المحملة'; DescEn = 'Removes old downloaded update files'
    }
    @{
        Id = 'tool_reserved_storage'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'تعطيل التخزين المحجوز (يحرر حوالي 7 جيجا)'; NameEn = 'Disable Reserved Storage (~7 GB Freed)'
        DescAr = 'يرجّع المساحة. التحديثات تحتاج مساحة فارغة فخلّي شوية'; DescEn = 'Reclaims reserved space. Keep some free space for updates'
    }
    @{
        Id = 'tool_dism_cleanup'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'تنظيف Component Store (DISM)'; NameEn = 'Component Store Cleanup (DISM)'
        DescAr = 'يقلل حجم WinSxS. قد ياخذ عدة دقائق'; DescEn = 'Shrinks WinSxS folder. May take several minutes'
    }
    @{
        Id = 'tool_repair'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'إصلاح ويندوز (DISM + SFC)'; NameEn = 'Repair Windows (DISM + SFC)'
        DescAr = 'يفحص ويصلح ملفات النظام التالفة. ياخذ وقت'; DescEn = 'Scans and repairs corrupted system files. Takes a while'
    }
    @{
        Id = 'tool_defrag_trim'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'تحسين الأقراص (SSD TRIM / Defrag لـ HDD)'; NameEn = 'Optimize Drives (SSD TRIM / HDD Defrag)'
        DescAr = 'يختار الطريقة المناسبة لكل نوع قرص تلقائياً'; DescEn = 'Automatically picks the right method per drive type'
    }
    @{
        Id = 'tool_net_reset'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'إعادة ضبط حزمة الشبكة'; NameEn = 'Reset Network Stack'
        DescAr = 'Winsock وإعادة ضبط IP مع مسح DNS. أعد التشغيل بعدها'; DescEn = 'Winsock + IP reset and DNS flush. Reboot afterwards'
    }
    @{
        Id = 'tool_startup_mgr'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'فتح مدير برامج بدء التشغيل'; NameEn = 'Open Startup Apps Manager'
        DescAr = 'عطل البرامج اللي ما تحتاجها وقت الإقلاع (يوفر رام)'; DescEn = 'Disable apps you do not need at boot (saves RAM)'
    }
    @{
        Id = 'tool_restart_explorer'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'إعادة تشغيل Explorer'; NameEn = 'Restart Explorer'
        DescAr = 'يطبق تغييرات شريط المهام والثيم فوراً'; DescEn = 'Applies taskbar and theme changes immediately'
    }
    @{
        Id = 'tool_restore_point'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'إنشاء نقطة استعادة'; NameEn = 'Create Restore Point'
        DescAr = 'لقطة أمان قبل ما تجرب'; DescEn = 'Safety snapshot before tweaking'
    }
    @{
        Id = 'tool_sysinfo'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'عرض معلومات الجهاز (RAM / CPU / GPU / الأقراص)'; NameEn = 'Show System Info (RAM / CPU / GPU / Disks)'
        DescAr = 'ملخص سريع للمواصفات بالسجل'; DescEn = 'Quick hardware summary printed to the log'
    }
    @{
        Id = 'tool_install_shortcut'; Cat = 'tools'; Badge = ''; Rec = $false
        NameAr = 'تثبيت أمر voltx واختصار سطح المكتب'; NameEn = 'Install voltx Command & Desktop Shortcut'
        DescAr = 'شغل الأداة من أي تيرمنال أو من أيقونة سطح المكتب'; DescEn = 'Launch from any terminal or desktop icon'
    }

    # --- APPS (7 exact winget apps from screenshot 15) ---
    @{
        Id = 'pkg_brave'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'Brave.Brave'
        NameAr = 'Brave Browser'; NameEn = 'Brave Browser'
        DescAr = 'winget: Brave.Brave'; DescEn = 'winget: Brave.Brave'
    }
    @{
        Id = 'pkg_firefox'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'Mozilla.Firefox'
        NameAr = 'Firefox'; NameEn = 'Firefox'
        DescAr = 'winget: Mozilla.Firefox'; DescEn = 'winget: Mozilla.Firefox'
    }
    @{
        Id = 'pkg_chrome'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'Google.Chrome'
        NameAr = 'Google Chrome'; NameEn = 'Google Chrome'
        DescAr = 'winget: Google.Chrome'; DescEn = 'winget: Google.Chrome'
    }
    @{
        Id = 'pkg_7zip'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = '7zip.7zip'
        NameAr = '7-Zip'; NameEn = '7-Zip'
        DescAr = 'winget: 7zip.7zip'; DescEn = 'winget: 7zip.7zip'
    }
    @{
        Id = 'pkg_vlc'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'VideoLAN.VLC'
        NameAr = 'VLC media player'; NameEn = 'VLC media player'
        DescAr = 'winget: VideoLAN.VLC'; DescEn = 'winget: VideoLAN.VLC'
    }
    @{
        Id = 'pkg_notepadpp'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'Notepad++.Notepad++'
        NameAr = 'Notepad++'; NameEn = 'Notepad++'
        DescAr = 'winget: Notepad++.Notepad++'; DescEn = 'winget: Notepad++.Notepad++'
    }
    @{
        Id = 'pkg_vscode'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'Microsoft.VisualStudioCode'
        NameAr = 'Visual Studio Code'; NameEn = 'Visual Studio Code'
        DescAr = 'winget: Microsoft.VisualStudioCode'; DescEn = 'winget: Microsoft.VisualStudioCode'
    }
    @{
        Id = 'pkg_discord'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'Discord.Discord'
        NameAr = 'Discord'; NameEn = 'Discord'
        DescAr = 'winget: Discord.Discord'; DescEn = 'winget: Discord.Discord'
    }
    @{
        Id = 'pkg_steam'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'Valve.Steam'
        NameAr = 'Steam'; NameEn = 'Steam'
        DescAr = 'winget: Valve.Steam'; DescEn = 'winget: Valve.Steam'
    }
    @{
        Id = 'pkg_obs'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'OBSProject.OBSStudio'
        NameAr = 'OBS Studio'; NameEn = 'OBS Studio'
        DescAr = 'winget: OBSProject.OBSStudio'; DescEn = 'winget: OBSProject.OBSStudio'
    }
    @{
        Id = 'pkg_git'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'Git.Git'
        NameAr = 'Git'; NameEn = 'Git'
        DescAr = 'winget: Git.Git'; DescEn = 'winget: Git.Git'
    }
    @{
        Id = 'pkg_everything'; Cat = 'apps'; Badge = ''; Rec = $false; PkgId = 'voidtools.Everything'
        NameAr = 'Everything Search'; NameEn = 'Everything Search'
        DescAr = 'winget: voidtools.Everything'; DescEn = 'winget: voidtools.Everything'
    }
)

# ==============================================================================
# Unified Execution Dispatcher (Apply & Undo)
# ==============================================================================
function Invoke-AbdTweak {
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][ValidateSet('apply','undo')][string]$Mode,
        [string]$AppScriptPath = ''
    )

    $apply = ($Mode -eq 'apply')

    switch ($Id) {
        # --- PERFORMANCE ---
        'perf_powerplan' {
            if ($apply) {
                $existing = powercfg /list | Select-String 'e9a42b02-d5df-448d-aa00-03f14749eb61'
                if (-not $existing) {
                    $null = powercfg -duplicatescheme e9a42b02-d5df-448d-aa00-03f14749eb61 2>&1
                }
                $guid = (powercfg /list | Select-String -Pattern 'Ultimate Performance' | Select-Object -First 1)
                if ($guid -and $guid.Line -match '([0-9a-fA-F-]{36})') {
                    powercfg /setactive $matches[1] | Out-Null
                    return "Ultimate Performance activated ($($matches[1]))."
                }
                powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c | Out-Null
                return 'High Performance plan activated.'
            } else {
                powercfg /setactive 381b4222-f694-41f0-9685-ff5bb260df2e | Out-Null
                return 'Balanced power plan restored.'
            }
        }
        'perf_nopowersave' {
            if ($apply) {
                powercfg -setacvalueindex scheme_current sub_pciexpress ee12f906-d277-404b-b6da-e5fa1a576df5 0 | Out-Null
                powercfg -setacvalueindex scheme_current 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 0 | Out-Null
                powercfg -setacvalueindex scheme_current sub_processor 0cc5b647-c1df-4637-891a-dec35c318583 100 | Out-Null
                powercfg /setactive scheme_current | Out-Null
                return 'Disabled PCIe ASPM, USB selective suspend, and CPU core parking.'
            } else {
                powercfg -setacvalueindex scheme_current sub_pciexpress ee12f906-d277-404b-b6da-e5fa1a576df5 1 | Out-Null
                powercfg -setacvalueindex scheme_current 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 1 | Out-Null
                powercfg -setacvalueindex scheme_current sub_processor 0cc5b647-c1df-4637-891a-dec35c318583 5 | Out-Null
                powercfg /setactive scheme_current | Out-Null
                return 'Restored default PCIe, USB, and core parking power policies.'
            }
        }
        'perf_hibernate' {
            if ($apply) {
                powercfg /h off | Out-Null
                return 'Hibernation disabled.'
            } else {
                powercfg /h on | Out-Null
                return 'Hibernation re-enabled.'
            }
        }
        'perf_visual' {
            $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects'
            $d = 'HKCU:\Control Panel\Desktop'
            if ($apply) {
                Set-AbdReg $Id $p 'VisualFXSetting' 3
                Set-AbdReg $Id $d 'FontSmoothing' '2' 'String'
                Set-AbdReg $Id $d 'UserPreferencesMask' ([byte[]](0x90,0x12,0x03,0x80,0x10,0x00,0x00,0x00)) 'Binary'
                Set-AbdReg $Id 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '0' 'String'
                Set-AbdReg $Id 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 0
                return 'Visual effects set for best performance (smooth fonts kept).'
            } else {
                Restore-AbdReg $Id $p 'VisualFXSetting' 0
                Restore-AbdReg $Id $d 'UserPreferencesMask' ([byte[]](0x9E,0x3E,0x07,0x80,0x12,0x00,0x00,0x00)) 'Binary'
                Restore-AbdReg $Id 'HKCU:\Control Panel\Desktop\WindowMetrics' 'MinAnimate' '1' 'String'
                Restore-AbdReg $Id 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 1
                return 'Visual effects restored.'
            }
        }
        'perf_transparency' {
            $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
            if ($apply) { Set-AbdReg $Id $p 'EnableTransparency' 0; return 'Transparency disabled.' }
            else        { Restore-AbdReg $Id $p 'EnableTransparency' 1; return 'Transparency enabled.' }
        }
        'perf_fastshutdown' {
            $d = 'HKCU:\Control Panel\Desktop'
            $s = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize'
            if ($apply) {
                Set-AbdReg $Id $d 'WaitToKillAppTimeout' '2000' 'String'
                Set-AbdReg $Id $d 'HungAppTimeout' '1000' 'String'
                Set-AbdReg $Id $d 'AutoEndTasks' '1' 'String'
                Set-AbdReg $Id 'HKLM:\SYSTEM\CurrentControlSet\Control' 'WaitToKillServiceTimeout' '2000' 'String'
                Set-AbdReg $Id $s 'StartupDelayInMSec' 0
                return 'Faster shutdown timeouts and zero startup delay applied.'
            } else {
                Restore-AbdReg $Id $d 'WaitToKillAppTimeout' '20000' 'String'
                Restore-AbdReg $Id $d 'HungAppTimeout' '5000' 'String'
                Restore-AbdReg $Id $d 'AutoEndTasks' '0' 'String'
                Restore-AbdReg $Id 'HKLM:\SYSTEM\CurrentControlSet\Control' 'WaitToKillServiceTimeout' '5000' 'String'
                Restore-AbdReg $Id $s 'StartupDelayInMSec' -RemoveIfNoBackup
                return 'Default shutdown timeouts and startup delay restored.'
            }
        }
        'perf_fgpriority' {
            $p = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'
            if ($apply) { Set-AbdReg $Id $p 'Win32PrioritySeparation' 38; return 'Win32PrioritySeparation set to 0x26.' }
            else        { Restore-AbdReg $Id $p 'Win32PrioritySeparation' 2; return 'Win32PrioritySeparation restored to default (2).' }
        }
        'perf_ntfs_lastaccess' {
            if ($apply) { fsutil behavior set disablelastaccess 1 | Out-Null; return 'NTFS Last Access timestamp disabled.' }
            else        { fsutil behavior set disablelastaccess 2 | Out-Null; return 'NTFS Last Access restored (system managed).' }
        }
        'perf_defender_light' {
            if ($apply) {
                Set-MpPreference -ScanAvgCPULoadFactor 20 -EnableLowCpuPriority $true -ErrorAction Stop
                return 'Defender background scans limited to 20% CPU (low priority). Protection remains ON.'
            } else {
                Set-MpPreference -ScanAvgCPULoadFactor 50 -EnableLowCpuPriority $false -ErrorAction SilentlyContinue
                return 'Defender scan CPU load restored to default (50%).'
            }
        }

        # --- GAMING ---
        'game_gamemode' {
            $gm = 'HKCU:\Software\Microsoft\GameBar'
            $gc = 'HKCU:\System\GameConfigStore'
            $gp = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\GameDVR'
            if ($apply) {
                Set-AbdReg $Id $gm 'AutoGameModeEnabled' 1
                Set-AbdReg $Id $gm 'AllowAutoGameMode' 1
                Set-AbdReg $Id $gm 'UseNexusForGameBarEnabled' 0
                Set-AbdReg $Id $gc 'GameDVR_Enabled' 0
                Set-AbdReg $Id $gc 'GameDVR_FSEBehaviorMode' 2
                Set-AbdReg $Id $gp 'AllowGameDVR' 0
                return 'Game Mode ON; Game Bar/DVR capture & FSE disabled.'
            } else {
                Restore-AbdReg $Id $gm 'UseNexusForGameBarEnabled' 1
                Restore-AbdReg $Id $gc 'GameDVR_Enabled' 1
                Restore-AbdReg $Id $gc 'GameDVR_FSEBehaviorMode' 0
                Restore-AbdReg $Id $gp 'AllowGameDVR' -RemoveIfNoBackup
                return 'Game Bar/DVR settings restored.'
            }
        }
        'game_hags' {
            $p = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'
            if ($apply) { Set-AbdReg $Id $p 'HwSchMode' 2; return 'HAGS enabled (restart required).' }
            else        { Restore-AbdReg $Id $p 'HwSchMode' 1; return 'HAGS restored to default (restart required).' }
        }
        'game_mmcss' {
            $sys = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
            $gam = "$sys\Tasks\Games"
            if ($apply) {
                Set-AbdReg $Id $sys 'SystemResponsiveness' 10
                Set-AbdReg $Id $gam 'GPU Priority' 8
                Set-AbdReg $Id $gam 'Priority' 6
                Set-AbdReg $Id $gam 'Scheduling Category' 'High' 'String'
                Set-AbdReg $Id $gam 'SFIO Priority' 'High' 'String'
                return 'MMCSS gaming priority configured.'
            } else {
                Restore-AbdReg $Id $sys 'SystemResponsiveness' 20
                Restore-AbdReg $Id $gam 'GPU Priority' 8
                Restore-AbdReg $Id $gam 'Priority' 2
                Restore-AbdReg $Id $gam 'Scheduling Category' 'Medium' 'String'
                Restore-AbdReg $Id $gam 'SFIO Priority' 'Normal' 'String'
                return 'MMCSS gaming priority restored.'
            }
        }
        'game_mouseaccel' {
            $p = 'HKCU:\Control Panel\Mouse'
            if ($apply) {
                Set-AbdReg $Id $p 'MouseSpeed' '0' 'String'
                Set-AbdReg $Id $p 'MouseThreshold1' '0' 'String'
                Set-AbdReg $Id $p 'MouseThreshold2' '0' 'String'
                return 'Mouse acceleration disabled (1:1).'
            } else {
                Restore-AbdReg $Id $p 'MouseSpeed' '1' 'String'
                Restore-AbdReg $Id $p 'MouseThreshold1' '6' 'String'
                Restore-AbdReg $Id $p 'MouseThreshold2' '10' 'String'
                return 'Mouse acceleration restored.'
            }
        }
        'game_stickykeys' {
            if ($apply) {
                Set-AbdReg $Id 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' '506' 'String'
                Set-AbdReg $Id 'HKCU:\Control Panel\Accessibility\Keyboard Response' 'Flags' '122' 'String'
                Set-AbdReg $Id 'HKCU:\Control Panel\Accessibility\ToggleKeys' 'Flags' '58' 'String'
                return 'Sticky/Filter/Toggle keys popups disabled.'
            } else {
                Restore-AbdReg $Id 'HKCU:\Control Panel\Accessibility\StickyKeys' 'Flags' '510' 'String'
                Restore-AbdReg $Id 'HKCU:\Control Panel\Accessibility\Keyboard Response' 'Flags' '126' 'String'
                Restore-AbdReg $Id 'HKCU:\Control Panel\Accessibility\ToggleKeys' 'Flags' '62' 'String'
                return 'Accessibility key prompts restored.'
            }
        }
        'game_hvci' {
            $p = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'
            if ($apply) { Set-AbdReg $Id $p 'Enabled' 0; return 'Memory Integrity (HVCI) disabled (restart required).' }
            else        { Restore-AbdReg $Id $p 'Enabled' 1; return 'Memory Integrity (HVCI) enabled (restart required).' }
        }
        'game_vmp' {
            if ($apply) {
                $null = dism /online /disable-feature /featurename:VirtualMachinePlatform /norestart 2>&1
                return 'Virtual Machine Platform disabled (restart required).'
            } else {
                $null = dism /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart 2>&1
                return 'Virtual Machine Platform enabled (restart required).'
            }
        }

        # --- NETWORK ---
        'net_tcp' {
            if ($apply) {
                netsh int tcp set global autotuninglevel=normal | Out-Null
                netsh int tcp set global rss=enabled | Out-Null
                netsh int tcp set global ecncapability=disabled | Out-Null
                netsh int tcp set global timestamps=disabled | Out-Null
                netsh int tcp set heuristics disabled | Out-Null
                return 'TCP stack optimized (autotuning normal, RSS on, ECN/timestamps/heuristics off).'
            } else {
                netsh int tcp set global autotuninglevel=normal | Out-Null
                netsh int tcp set global rss=enabled | Out-Null
                netsh int tcp set heuristics default | Out-Null
                return 'TCP heuristics restored to default.'
            }
        }
        'net_nagle' {
            $ifRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
            $active = Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -ne '127.0.0.1' }
            foreach ($ip in $active) {
                $guid = (Get-NetAdapter -InterfaceIndex $ip.InterfaceIndex -ErrorAction SilentlyContinue).InterfaceGuid
                if ($guid) {
                    $kp = Join-Path $ifRoot $guid
                    if ($apply) {
                        Set-AbdReg $Id $kp 'TcpAckFrequency' 1
                        Set-AbdReg $Id $kp 'TCPNoDelay' 1
                    } else {
                        Restore-AbdReg $Id $kp 'TcpAckFrequency' -RemoveIfNoBackup
                        Restore-AbdReg $Id $kp 'TCPNoDelay' -RemoveIfNoBackup
                    }
                }
            }
            return $(if ($apply) { 'Nagle algorithm disabled on active interfaces.' } else { 'Nagle algorithm restored to default.' })
        }
        'net_dns_cf' {
            if ($apply) { Set-ActiveDns @('1.1.1.1','1.0.0.1'); return 'DNS set to Cloudflare (1.1.1.1 / 1.0.0.1).' }
            else        { Restore-ActiveDns; return 'DNS restored to previous/DHCP settings.' }
        }
        'net_dns_google' {
            if ($apply) { Set-ActiveDns @('8.8.8.8','8.8.4.4'); return 'DNS set to Google (8.8.8.8 / 8.8.4.4).' }
            else        { Restore-ActiveDns; return 'DNS restored to previous/DHCP settings.' }
        }
        'net_nic_powersave' {
            $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue
            $count = 0
            foreach ($a in $adapters) {
                try {
                    if ($apply) { Disable-NetAdapterPowerManagement -Name $a.Name -ErrorAction Stop }
                    else        { Enable-NetAdapterPowerManagement -Name $a.Name -ErrorAction Stop }
                    $count++
                } catch {}
            }
            return $(if ($apply) { "Disabled power saving on $count NIC(s)." } else { "Enabled power saving on $count NIC(s)." })
        }
        'net_qos' {
            $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Psched'
            if ($apply) { Set-AbdReg $Id $p 'NonBestEffortLimit' 0; return 'QoS reserved bandwidth limit set to 0%.' }
            else        { Restore-AbdReg $Id $p 'NonBestEffortLimit' -RemoveIfNoBackup; return 'QoS reserved bandwidth restored.' }
        }
        'net_do_p2p' {
            $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization'
            if ($apply) { Set-AbdReg $Id $p 'DODownloadMode' 0; return 'Delivery Optimization P2P disabled.' }
            else        { Restore-AbdReg $Id $p 'DODownloadMode' -RemoveIfNoBackup; return 'Delivery Optimization P2P restored.' }
        }
        'net_dns_quad9' {
            if ($apply) { Set-ActiveDns @('9.9.9.9','149.112.112.112'); return 'DNS set to Quad9 (9.9.9.9 / 149.112.112.112).' }
            else        { Restore-ActiveDns; return 'DNS restored to previous/DHCP settings.' }
        }
        'net_dns_adguard' {
            if ($apply) { Set-ActiveDns @('94.140.14.14','94.140.15.15'); return 'DNS set to AdGuard (94.140.14.14 / 94.140.15.15).' }
            else        { Restore-ActiveDns; return 'DNS restored to previous/DHCP settings.' }
        }
        'net_throttle_off' {
            $p = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
            if ($apply) { Set-AbdReg $Id $p 'NetworkThrottlingIndex' ([int]-1); return 'NetworkThrottlingIndex disabled (0xFFFFFFFF).' }
            else        { Restore-AbdReg $Id $p 'NetworkThrottlingIndex' 10; return 'NetworkThrottlingIndex restored to default (10).' }
        }

        # --- WI-FI & INTERNET PRO ---
        'wifi_power_perf' {
            $wifiAdapters = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -match 'Wi-Fi|Wireless|802\.11|WLAN' -or $_.PhysicalMediaType -match '802\.11|Wireless' }
            $count = 0
            foreach ($a in $wifiAdapters) {
                try {
                    if ($apply) { Disable-NetAdapterPowerManagement -Name $a.Name -ErrorAction SilentlyContinue }
                    else        { Enable-NetAdapterPowerManagement -Name $a.Name -ErrorAction SilentlyContinue }
                    $count++
                } catch {}
            }
            $clsRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
            if (Test-Path $clsRoot) {
                Get-ChildItem $clsRoot -ErrorAction SilentlyContinue | ForEach-Object {
                    try {
                        $props = Get-ItemProperty -Path $_.PSPath -ErrorAction SilentlyContinue
                        if ($props.DriverDesc -match 'Wi-Fi|Wireless|802\.11|WLAN') {
                            if ($apply) { Set-AbdReg $Id $_.PSPath 'PnPCapabilities' 24 }
                            else        { Restore-AbdReg $Id $_.PSPath 'PnPCapabilities' 0 }
                        }
                    } catch {}
                }
            }
            return $(if ($apply) { "Wi-Fi max performance enabled on $count adapter(s) (no sleep)." } else { "Wi-Fi power management restored on $count adapter(s)." })
        }
        'wifi_roaming_low' {
            $wifiAdapters = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -match 'Wi-Fi|Wireless|802\.11|WLAN' -or $_.PhysicalMediaType -match '802\.11|Wireless' }
            $changed = 0
            foreach ($a in $wifiAdapters) {
                $prop = Get-NetAdapterAdvancedProperty -Name $a.Name -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Roaming' } | Select-Object -First 1
                if ($prop) {
                    try {
                        if ($apply) {
                            $target = ($prop.ValidDisplayValues | Where-Object { $_ -match 'Lowest|Low|Medium-Low|1\.|2\.' } | Select-Object -First 1)
                            if ($target) { Set-NetAdapterAdvancedProperty -Name $a.Name -DisplayName $prop.DisplayName -DisplayValue $target -ErrorAction Stop; $changed++ }
                        } else {
                            $target = ($prop.ValidDisplayValues | Where-Object { $_ -match 'Medium|Default|3\.' } | Select-Object -First 1)
                            if ($target) { Set-NetAdapterAdvancedProperty -Name $a.Name -DisplayName $prop.DisplayName -DisplayValue $target -ErrorAction Stop; $changed++ }
                        }
                    } catch {}
                }
            }
            return $(if ($changed -gt 0) { "Wi-Fi Roaming updated on $changed adapter(s)." } else { 'No compatible Roaming setting found on current adapter(s).' })
        }
        'wifi_prefer_5ghz' {
            $wifiAdapters = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -match 'Wi-Fi|Wireless|802\.11|WLAN' -or $_.PhysicalMediaType -match '802\.11|Wireless' }
            $changed = 0
            foreach ($a in $wifiAdapters) {
                $prop = Get-NetAdapterAdvancedProperty -Name $a.Name -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Preferred Band|Band' } | Select-Object -First 1
                if ($prop) {
                    try {
                        if ($apply) {
                            $target = ($prop.ValidDisplayValues | Where-Object { $_ -match '5\s*GHz|5G' } | Select-Object -First 1)
                            if ($target) { Set-NetAdapterAdvancedProperty -Name $a.Name -DisplayName $prop.DisplayName -DisplayValue $target -ErrorAction Stop; $changed++ }
                        } else {
                            $target = ($prop.ValidDisplayValues | Where-Object { $_ -match 'No Preference|Auto|Default' } | Select-Object -First 1)
                            if ($target) { Set-NetAdapterAdvancedProperty -Name $a.Name -DisplayName $prop.DisplayName -DisplayValue $target -ErrorAction Stop; $changed++ }
                        }
                    } catch {}
                }
            }
            return $(if ($changed -gt 0) { "Preferred 5GHz band applied on $changed adapter(s)." } else { 'Adapter does not expose Preferred Band setting (or no Wi-Fi card).' })
        }
        'wifi_sense_off' {
            $p = 'HKLM:\SOFTWARE\Microsoft\PolicyManager\default\WiFi\AllowWiFiHotSpotReporting'
            $a = 'HKLM:\SOFTWARE\Microsoft\PolicyManager\default\WiFi\AllowAutoConnectToWiFiSenseHotspots'
            if ($apply) {
                Set-AbdReg $Id $p 'value' 0
                Set-AbdReg $Id $a 'value' 0
                return 'Wi-Fi Sense and hotspot sharing disabled.'
            } else {
                Restore-AbdReg $Id $p 'value' 1
                Restore-AbdReg $Id $a 'value' 1
                return 'Wi-Fi Sense policies restored.'
            }
        }
        'wifi_ping_test' {
            if (-not $apply) { return 'Diagnostic tool (nothing to undo).' }
            $results = @()
            foreach ($target in @('1.1.1.1','8.8.8.8')) {
                try {
                    $pings = Test-Connection -ComputerName $target -Count 4 -ErrorAction Stop | Select-Object -ExpandProperty ResponseTime
                    $min = ($pings | Measure-Object -Minimum).Minimum
                    $avg = [math]::Round(($pings | Measure-Object -Average).Average, 1)
                    $max = ($pings | Measure-Object -Maximum).Maximum
                    $results += "$target => min ${min}ms / avg ${avg}ms / max ${max}ms"
                } catch {
                    $results += "$target => unreachable"
                }
            }
            return "Ping Test: " + ($results -join ' | ')
        }
        'wifi_info_key' {
            if (-not $apply) { return 'Read-only diagnostic (nothing to undo).' }
            $iface = & netsh wlan show interfaces 2>$null
            if (-not $iface) { return 'No Wi-Fi interface detected on this PC.' }
            $ssidLine = ($iface | Select-String '^\s*SSID\s*:\s*(.+)$' | Select-Object -First 1)
            $sigLine  = ($iface | Select-String '^\s*Signal\s*:\s*(.+)$' | Select-Object -First 1)
            $rateLine = ($iface | Select-String '^\s*Receive rate.*:\s*(.+)$' | Select-Object -First 1)
            $bandLine = ($iface | Select-String '^\s*Radio type\s*:\s*(.+)$' | Select-Object -First 1)
            $chanLine = ($iface | Select-String '^\s*Channel\s*:\s*(.+)$' | Select-Object -First 1)
            $ssid = if ($ssidLine) { $ssidLine.Matches[0].Groups[1].Value.Trim() } else { '' }
            if (-not $ssid) { return 'Wi-Fi is not currently connected.' }
            $prof = & netsh wlan show profile name="$ssid" key=clear 2>$null
            $keyLine = ($prof | Select-String '^\s*Key Content\s*:\s*(.+)$' | Select-Object -First 1)
            $pw = if ($keyLine) { $keyLine.Matches[0].Groups[1].Value.Trim() } else { '(hidden/none)' }
            $sig  = if ($sigLine) { $sigLine.Matches[0].Groups[1].Value.Trim() } else { '?' }
            $rate = if ($rateLine) { $rateLine.Matches[0].Groups[1].Value.Trim() + ' Mbps' } else { '?' }
            $band = if ($bandLine) { $bandLine.Matches[0].Groups[1].Value.Trim() } else { '?' }
            $chan = if ($chanLine) { $chanLine.Matches[0].Groups[1].Value.Trim() } else { '?' }
            return "SSID: $ssid | Signal: $sig | Speed: $rate | Radio: $band | Ch: $chan | Password: $pw"
        }
        'wifi_refresh_cache' {
            if (-not $apply) { return 'One-shot refresh action.' }
            ipconfig /flushdns | Out-Null
            arp -d * 2>$null | Out-Null
            ipconfig /registerdns | Out-Null
            return 'DNS cache flushed, ARP cleared, and DNS registration refreshed.'
        }
        'wifi_restart_adapter' {
            if (-not $apply) { return 'One-shot restart action.' }
            $wifiAdapters = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceDescription -match 'Wi-Fi|Wireless|802\.11|WLAN' -or $_.PhysicalMediaType -match '802\.11|Wireless' }
            if (-not $wifiAdapters) { return 'No Wi-Fi adapter found to restart.' }
            foreach ($a in $wifiAdapters) {
                Disable-NetAdapter -Name $a.Name -Confirm:$false -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 2
                Enable-NetAdapter -Name $a.Name -Confirm:$false -ErrorAction SilentlyContinue
            }
            return "Restarted $($wifiAdapters.Count) Wi-Fi adapter(s)."
        }
        'wifi_disable_ipv6' {
            $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue
            $count = 0
            foreach ($a in $adapters) {
                try {
                    if ($apply) { Disable-NetAdapterBinding -Name $a.Name -ComponentID 'ms_tcpip6' -ErrorAction Stop }
                    else        { Enable-NetAdapterBinding -Name $a.Name -ComponentID 'ms_tcpip6' -ErrorAction Stop }
                    $count++
                } catch {}
            }
            return $(if ($apply) { "IPv6 disabled on $count physical adapter(s)." } else { "IPv6 re-enabled on $count physical adapter(s)." })
        }
        'wifi_open_settings' {
            if (-not $apply) { return 'Launcher action.' }
            Start-Process 'ms-settings:network-wifi'
            return 'Opened Windows Wi-Fi settings.'
        }

        # --- RAM ---
        'ram_free_now' {
            if ($apply) { return Invoke-FreeRam }
            else        { return 'Free RAM is a one-shot action (nothing to undo).' }
        }
        'ram_sysmain' {
            $pf = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters'
            if ($apply) {
                $r = Set-AbdService $Id 'SysMain' 'Disabled' -StopNow
                Set-AbdReg $Id $pf 'EnablePrefetcher' 0
                return "$r; Prefetcher disabled."
            } else {
                $r = Restore-AbdService $Id 'SysMain' 'Automatic'
                Restore-AbdReg $Id $pf 'EnablePrefetcher' 3
                return "$r; Prefetcher restored."
            }
        }
        'ram_wsearch' {
            if ($apply) { return Set-AbdService $Id 'WSearch' 'Disabled' -StopNow }
            else        { return Restore-AbdService $Id 'WSearch' 'Automatic' }
        }
        'ram_svchost' {
            $p = 'HKLM:\SYSTEM\CurrentControlSet\Control'
            if ($apply) { Set-AbdReg $Id $p 'SvcHostSplitThresholdInKB' 67108864; return 'svchost merge threshold set (restart required).' }
            else        { Restore-AbdReg $Id $p 'SvcHostSplitThresholdInKB' 3670016; return 'svchost split threshold restored (restart required).' }
        }
        'ram_browser_sleep' {
            $edge = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
            $chr  = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
            if ($apply) {
                Set-AbdReg $Id $edge 'SleepingTabsEnabled' 1
                Set-AbdReg $Id $edge 'SleepingTabsTimeout' 300
                Set-AbdReg $Id $chr  'HighEfficiencyModeEnabled' 1
                return 'Browser sleeping tabs / Memory Saver enabled (Edge + Chrome).'
            } else {
                Restore-AbdReg $Id $edge 'SleepingTabsEnabled' -RemoveIfNoBackup
                Restore-AbdReg $Id $edge 'SleepingTabsTimeout' -RemoveIfNoBackup
                Restore-AbdReg $Id $chr  'HighEfficiencyModeEnabled' -RemoveIfNoBackup
                return 'Browser memory saver policies removed.'
            }
        }
        'ram_spooler' {
            if ($apply) { return Set-AbdService $Id 'Spooler' 'Disabled' -StopNow }
            else        { return Restore-AbdService $Id 'Spooler' 'Automatic' }
        }
        'ram_bt_touch' {
            $svcs = @('bthserv','BTAGService','TabletInputService')
            $msgs = @()
            foreach ($s in $svcs) {
                if ($apply) { $msgs += Set-AbdService $Id $s 'Disabled' -StopNow }
                else        { $msgs += Restore-AbdService $Id $s 'Manual' }
            }
            return ($msgs -join '; ')
        }
        'ram_cdp' {
            if ($apply) { return Set-AbdService $Id 'CDPSvc' 'Disabled' -StopNow }
            else        { return Restore-AbdService $Id 'CDPSvc' 'Automatic' }
        }
        'ram_location' {
            if ($apply) { return Set-AbdService $Id 'lfsvc' 'Disabled' -StopNow }
            else        { return Restore-AbdService $Id 'lfsvc' 'Manual' }
        }
        'ram_xbox' {
            $svcs = @('XblAuthManager','XblGameSave','XboxGipSvc','XboxNetApiSvc')
            $msgs = @()
            foreach ($s in $svcs) {
                if ($apply) { $msgs += Set-AbdService $Id $s 'Disabled' -StopNow }
                else        { $msgs += Restore-AbdService $Id $s 'Manual' }
            }
            return ($msgs -join '; ')
        }

        # --- PRIVACY & DEBLOAT ---
        'priv_telemetry' {
            $dc = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
            $tasks = @(
                '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
                '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
                '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
                '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip'
            )
            if ($apply) {
                Set-AbdReg $Id $dc 'AllowTelemetry' 0
                $null = Set-AbdService $Id 'DiagTrack' 'Disabled' -StopNow
                $null = Set-AbdService $Id 'dmwappushservice' 'Disabled' -StopNow
                foreach ($t in $tasks) {
                    schtasks /Change /TN $t /Disable 2>$null | Out-Null
                }
                return 'Telemetry policy, DiagTrack service, and scheduled tasks disabled.'
            } else {
                Restore-AbdReg $Id $dc 'AllowTelemetry' -RemoveIfNoBackup
                $null = Restore-AbdService $Id 'DiagTrack' 'Automatic'
                $null = Restore-AbdService $Id 'dmwappushservice' 'Manual'
                foreach ($t in $tasks) {
                    schtasks /Change /TN $t /Enable 2>$null | Out-Null
                }
                return 'Telemetry settings restored.'
            }
        }
        'priv_ads' {
            $cdm = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
            $cc  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'
            if ($apply) {
                Set-AbdReg $Id $cdm 'SilentInstalledAppsEnabled' 0
                Set-AbdReg $Id $cdm 'SystemPaneSuggestionsEnabled' 0
                Set-AbdReg $Id $cdm 'SubscribedContent-338388Enabled' 0
                Set-AbdReg $Id $cdm 'SubscribedContent-338389Enabled' 0
                Set-AbdReg $Id $cdm 'SubscribedContent-310093Enabled' 0
                Set-AbdReg $Id $cdm 'RotatingLockScreenOverlayEnabled' 0
                Set-AbdReg $Id $cc 'DisableWindowsConsumerFeatures' 1
                Set-AbdReg $Id $cc 'DisableSoftLanding' 1
                return 'Ads, suggestions, and silent app installs disabled.'
            } else {
                Restore-AbdReg $Id $cdm 'SilentInstalledAppsEnabled' 1
                Restore-AbdReg $Id $cdm 'SystemPaneSuggestionsEnabled' 1
                Restore-AbdReg $Id $cdm 'RotatingLockScreenOverlayEnabled' 1
                Restore-AbdReg $Id $cc 'DisableWindowsConsumerFeatures' -RemoveIfNoBackup
                Restore-AbdReg $Id $cc 'DisableSoftLanding' -RemoveIfNoBackup
                return 'Ads and suggestions policies restored.'
            }
        }
        'priv_bing' {
            $ep = 'HKCU:\Software\Policies\Microsoft\Windows\Explorer'
            $sr = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'
            if ($apply) {
                Set-AbdReg $Id $ep 'DisableSearchBoxSuggestions' 1
                Set-AbdReg $Id $sr 'BingSearchEnabled' 0
                Set-AbdReg $Id $sr 'CortanaConsent' 0
                return 'Start Menu Bing & web search disabled.'
            } else {
                Restore-AbdReg $Id $ep 'DisableSearchBoxSuggestions' -RemoveIfNoBackup
                Restore-AbdReg $Id $sr 'BingSearchEnabled' -RemoveIfNoBackup
                Restore-AbdReg $Id $sr 'CortanaConsent' -RemoveIfNoBackup
                return 'Start Menu web search restored.'
            }
        }
        'priv_search_hl' {
            $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings'
            $pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'
            if ($apply) {
                Set-AbdReg $Id $p 'IsDynamicSearchBoxEnabled' 0
                Set-AbdReg $Id $pol 'EnableDynamicContentInWSB' 0
                return 'Search highlights disabled.'
            } else {
                Restore-AbdReg $Id $p 'IsDynamicSearchBoxEnabled' 1
                Restore-AbdReg $Id $pol 'EnableDynamicContentInWSB' -RemoveIfNoBackup
                return 'Search highlights restored.'
            }
        }
        'priv_copilot_widgets' {
            $cp = 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'
            $wd = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh'
            $adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
            if ($apply) {
                Set-AbdReg $Id $cp 'TurnOffWindowsCopilot' 1
                Set-AbdReg $Id $wd 'AllowNewsAndInterests' 0
                Set-AbdReg $Id $adv 'TaskbarDa' 0
                Set-AbdReg $Id $adv 'ShowCopilotButton' 0
                return 'Copilot, Widgets, and News disabled.'
            } else {
                Restore-AbdReg $Id $cp 'TurnOffWindowsCopilot' -RemoveIfNoBackup
                Restore-AbdReg $Id $wd 'AllowNewsAndInterests' -RemoveIfNoBackup
                Restore-AbdReg $Id $adv 'TaskbarDa' 1
                Restore-AbdReg $Id $adv 'ShowCopilotButton' 1
                return 'Copilot and Widgets restored.'
            }
        }
        'priv_bg_apps' {
            $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications'
            $pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy'
            if ($apply) {
                Set-AbdReg $Id $p 'GlobalUserDisabled' 1
                Set-AbdReg $Id $pol 'LetAppsRunInBackground' 2
                return 'Background Store apps disabled.'
            } else {
                Restore-AbdReg $Id $p 'GlobalUserDisabled' 0
                Restore-AbdReg $Id $pol 'LetAppsRunInBackground' -RemoveIfNoBackup
                return 'Background Store apps restored.'
            }
        }
        'priv_activity_recall' {
            $sys = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
            $ai  = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'
            if ($apply) {
                Set-AbdReg $Id $sys 'EnableActivityFeed' 0
                Set-AbdReg $Id $sys 'PublishUserActivities' 0
                Set-AbdReg $Id $sys 'UploadUserActivities' 0
                Set-AbdReg $Id $ai 'DisableAIDataAnalysis' 1
                return 'Activity History and AI Recall disabled.'
            } else {
                Restore-AbdReg $Id $sys 'EnableActivityFeed' -RemoveIfNoBackup
                Restore-AbdReg $Id $sys 'PublishUserActivities' -RemoveIfNoBackup
                Restore-AbdReg $Id $sys 'UploadUserActivities' -RemoveIfNoBackup
                Restore-AbdReg $Id $ai 'DisableAIDataAnalysis' -RemoveIfNoBackup
                return 'Activity History and AI Recall policies restored.'
            }
        }
        'priv_wer' {
            $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting'
            if ($apply) {
                Set-AbdReg $Id $p 'Disabled' 1
                $r = Set-AbdService $Id 'WerSvc' 'Disabled' -StopNow
                return "WER policy disabled; $r"
            } else {
                Restore-AbdReg $Id $p 'Disabled' -RemoveIfNoBackup
                $r = Restore-AbdService $Id 'WerSvc' 'Manual'
                return "WER policy restored; $r"
            }
        }
        'priv_edge_bg' {
            $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
            if ($apply) {
                Set-AbdReg $Id $p 'StartupBoostEnabled' 0
                Set-AbdReg $Id $p 'BackgroundModeEnabled' 0
                return 'Edge Startup Boost & Background Mode disabled.'
            } else {
                Restore-AbdReg $Id $p 'StartupBoostEnabled' -RemoveIfNoBackup
                Restore-AbdReg $Id $p 'BackgroundModeEnabled' -RemoveIfNoBackup
                return 'Edge Startup Boost & Background Mode policies removed.'
            }
        }
        'priv_debloat_apps' {
            $patterns = @(
                '*BingNews*','*BingWeather*','*Clipchamp*','*SkypeApp*',
                '*MicrosoftSolitaireCollection*','*GetHelp*','*Getstarted*',
                '*MicrosoftOfficeHub*','*People*','*YourPhone*','*ZuneVideo*','*FeedbackHub*'
            )
            if ($apply) {
                $removed = 0
                foreach ($pat in $patterns) {
                    $pkgs = Get-AppxPackage -Name $pat -ErrorAction SilentlyContinue
                    foreach ($pkg in $pkgs) {
                        try { Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop; $removed++ } catch {}
                    }
                }
                return "Removed $removed bloatware app package(s)."
            } else {
                return 'Removed Appx bloatware can be reinstalled from Microsoft Store.'
            }
        }
        'priv_onedrive' {
            if ($apply) {
                Stop-Process -Name 'OneDrive' -Force -ErrorAction SilentlyContinue
                $setup = @("$env:SystemRoot\SysWOW64\OneDriveSetup.exe", "$env:SystemRoot\System32\OneDriveSetup.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
                if ($setup) {
                    Start-Process -FilePath $setup -ArgumentList '/uninstall' -Wait -ErrorAction SilentlyContinue
                }
                Set-AbdReg $Id 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' 'DisableFileSyncNGSC' 1
                return 'OneDrive uninstalled (local files kept).'
            } else {
                Restore-AbdReg $Id 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' 'DisableFileSyncNGSC' -RemoveIfNoBackup
                return 'OneDrive policy restored. Reinstall OneDrive via Microsoft Store or winget.'
            }
        }
        'priv_smbv1' {
            if ($apply) {
                Set-SmbServerConfiguration -EnableSMB1Protocol $false -Force -ErrorAction SilentlyContinue
                $null = dism /online /disable-feature /featurename:SMB1Protocol /norestart 2>&1
                return 'SMBv1 disabled.'
            } else {
                return 'Keeping SMBv1 disabled is recommended for security (skipped auto-enable).'
            }
        }
        'priv_remote_assist' {
            $p = 'HKLM:\SYSTEM\CurrentControlSet\Control\Remote Assistance'
            if ($apply) { Set-AbdReg $Id $p 'fAllowToGetHelp' 0; return 'Remote Assistance disabled.' }
            else        { Restore-AbdReg $Id $p 'fAllowToGetHelp' 1; return 'Remote Assistance restored.' }
        }

        # --- SERVICES & UPDATES ---
        'svc_unnecessary' {
            $svcs = @('MapsBroker','Fax','RetailDemo','PhoneSvc','WpcMonSvc','SEMgrSvc','WMPNetworkSvc')
            $msgs = @()
            foreach ($s in $svcs) {
                if ($apply) { $msgs += Set-AbdService $Id $s 'Disabled' -StopNow }
                else        { $msgs += Restore-AbdService $Id $s 'Manual' }
            }
            return ($msgs -join '; ')
        }
        'svc_no_autoreboot' {
            $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
            if ($apply) {
                Set-AbdReg $Id $p 'NoAutoRebootWithLoggedOnUsers' 1
                return 'Auto-reboot while signed in disabled.'
            } else {
                Restore-AbdReg $Id $p 'NoAutoRebootWithLoggedOnUsers' -RemoveIfNoBackup
                return 'Windows Update auto-reboot policy restored.'
            }
        }
        'svc_no_gpudrivers' {
            $p = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
            if ($apply) {
                Set-AbdReg $Id $p 'ExcludeWUDriversInQualityUpdate' 1
                return 'Excluded driver replacements from Windows Update.'
            } else {
                Restore-AbdReg $Id $p 'ExcludeWUDriversInQualityUpdate' -RemoveIfNoBackup
                return 'Driver updates via Windows Update restored.'
            }
        }

        # --- APPEARANCE ---
        'app_darkmode' {
            $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
            if ($apply) {
                Set-AbdReg $Id $p 'AppsUseLightTheme' 0
                Set-AbdReg $Id $p 'SystemUsesLightTheme' 0
                return 'Dark mode enabled (apps + system).'
            } else {
                Restore-AbdReg $Id $p 'AppsUseLightTheme' 1
                Restore-AbdReg $Id $p 'SystemUsesLightTheme' 1
                return 'Theme light/dark setting restored.'
            }
        }
        'app_purple_accent' {
            $dwm = 'HKCU:\Software\Microsoft\Windows\DWM'
            $acc = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent'
            $prs = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
            if ($apply) {
                # Emerald Teal ABGR = 0xFF81B910 (#9333EA)
                Set-AbdReg $Id $dwm 'AccentColor' ([int]0xFF81B910)
                Set-AbdReg $Id $dwm 'ColorizationColor' ([int]0xC410B981)
                Set-AbdReg $Id $dwm 'ColorPrevalence' 1
                Set-AbdReg $Id $acc 'AccentColorMenu' ([int]0xFF81B910)
                Set-AbdReg $Id $prs 'ColorPrevalence' 1
                return 'عبدول Emerald Teal accent applied.'
            } else {
                Restore-AbdReg $Id $dwm 'AccentColor' -RemoveIfNoBackup
                Restore-AbdReg $Id $dwm 'ColorizationColor' -RemoveIfNoBackup
                Restore-AbdReg $Id $dwm 'ColorPrevalence' 0
                Restore-AbdReg $Id $acc 'AccentColorMenu' -RemoveIfNoBackup
                Restore-AbdReg $Id $prs 'ColorPrevalence' 0
                return 'Accent color restored.'
            }
        }
        'app_wallpaper' {
            $wpPath = Join-Path $script:AppBrand.DataDir 'voltx_wallpaper.png'
            $desk = 'HKCU:\Control Panel\Desktop'
            if ($apply) {
                Backup-RegValue $Id $desk 'Wallpaper'
                New-AbdWallpaper -OutPath $wpPath
                [Abdool.MemoryNative]::SystemParametersInfo(20, 0, $wpPath, 3) | Out-Null
                New-ItemProperty -Path $desk -Name 'Wallpaper' -Value $wpPath -PropertyType String -Force | Out-Null
                return "عبدول wallpaper generated and applied ($wpPath)."
            } else {
                $store = Load-BackupStore
                $ek = "reg|$Id|$desk|Wallpaper"
                if ($store.ContainsKey($ek) -and $store[$ek].Exists -and $store[$ek].Value) {
                    $old = $store[$ek].Value
                    [Abdool.MemoryNative]::SystemParametersInfo(20, 0, $old, 3) | Out-Null
                    New-ItemProperty -Path $desk -Name 'Wallpaper' -Value $old -PropertyType String -Force | Out-Null
                    $store.Remove($ek) | Out-Null
                    Save-BackupStore $store
                    return "Previous wallpaper restored ($old)."
                }
                return 'No previous wallpaper backup found.'
            }
        }
        'app_ext_hidden' {
            $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
            if ($apply) {
                Set-AbdReg $Id $p 'HideFileExt' 0
                Set-AbdReg $Id $p 'Hidden' 1
                return 'Showing file extensions and hidden files.'
            } else {
                Restore-AbdReg $Id $p 'HideFileExt' 1
                Restore-AbdReg $Id $p 'Hidden' 2
                return 'File extension and hidden file visibility restored.'
            }
        }
        'app_explorer_thispc' {
            $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
            if ($apply) {
                Set-AbdReg $Id $p 'LaunchTo' 1
                Set-AbdReg $Id $p 'UseCompactMode' 1
                return 'Explorer opens to This PC with compact view.'
            } else {
                Restore-AbdReg $Id $p 'LaunchTo' 2
                Restore-AbdReg $Id $p 'UseCompactMode' 0
                return 'Explorer view restored.'
            }
        }
        'app_classic_ctx' {
            $k = 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32'
            if ($apply) {
                New-Item -Path $k -Force | Out-Null
                Set-ItemProperty -Path $k -Name '(Default)' -Value '' -Force | Out-Null
                return 'Classic right-click menu enabled (restart Explorer to apply).'
            } else {
                Remove-Item -Path 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}' -Recurse -Force -ErrorAction SilentlyContinue
                return 'Windows 11 modern context menu restored.'
            }
        }
        'app_clean_taskbar' {
            $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
            $s = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search'
            if ($apply) {
                Set-AbdReg $Id $p 'TaskbarAl' 0
                Set-AbdReg $Id $p 'TaskbarDa' 0
                Set-AbdReg $Id $p 'TaskbarMn' 0
                Set-AbdReg $Id $p 'ShowTaskViewButton' 0
                Set-AbdReg $Id $s 'SearchboxTaskbarMode' 1
                return 'Clean taskbar applied (left, search icon only).'
            } else {
                Restore-AbdReg $Id $p 'TaskbarAl' 1
                Restore-AbdReg $Id $p 'TaskbarDa' 1
                Restore-AbdReg $Id $p 'TaskbarMn' 1
                Restore-AbdReg $Id $p 'ShowTaskViewButton' 1
                Restore-AbdReg $Id $s 'SearchboxTaskbarMode' 2
                return 'Taskbar layout restored.'
            }
        }
        'app_desktop_icons' {
            $p = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel'
            if ($apply) {
                Set-AbdReg $Id $p '{20D04FE0-3AEA-1069-A2D8-08002B30309D}' 0  # This PC
                Set-AbdReg $Id $p '{59031a47-3f72-44a7-89c5-5595fe6b30ee}' 0  # User Files
                Set-AbdReg $Id $p '{5399E694-6CE5-4D6C-8FCE-1D8870FDCBA0}' 0  # Control Panel
                return 'Desktop icons enabled (This PC, User, Control Panel).'
            } else {
                Restore-AbdReg $Id $p '{20D04FE0-3AEA-1069-A2D8-08002B30309D}' 1
                Restore-AbdReg $Id $p '{59031a47-3f72-44a7-89c5-5595fe6b30ee}' 1
                Restore-AbdReg $Id $p '{5399E694-6CE5-4D6C-8FCE-1D8870FDCBA0}' 1
                return 'Desktop icons restored.'
            }
        }
        'app_cleartype' {
            $d = 'HKCU:\Control Panel\Desktop'
            if ($apply) {
                Set-AbdReg $Id $d 'FontSmoothing' '2' 'String'
                Set-AbdReg $Id $d 'FontSmoothingType' 2
                Set-AbdReg $Id $d 'FontSmoothingGamma' 1200
                return 'ClearType font smoothing tuned.'
            } else {
                Restore-AbdReg $Id $d 'FontSmoothingGamma' 1400
                return 'ClearType gamma restored.'
            }
        }

        # --- TOOLS & MAINTENANCE ---
        'tool_temp' {
            if (-not $apply) { return 'Cleanup is a one-shot action.' }
            $paths = @($env:TEMP, "$env:SystemRoot\Temp", "$env:LOCALAPPDATA\Microsoft\Windows\Explorer")
            $removed = 0
            foreach ($tp in $paths) {
                if (Test-Path $tp) {
                    Get-ChildItem -Path $tp -Force -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
                        try { Remove-Item -LiteralPath $_.FullName -Force -Recurse -ErrorAction Stop; $removed++ } catch {}
                    }
                }
            }
            Clear-RecycleBin -Force -ErrorAction SilentlyContinue
            return "Cleaned temp files ($removed items removed) and emptied Recycle Bin."
        }
        'tool_wu_cache' {
            if (-not $apply) { return 'One-shot cleanup action.' }
            Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
            $dl = "$env:SystemRoot\SoftwareDistribution\Download"
            if (Test-Path $dl) {
                Get-ChildItem -Path $dl -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            }
            Start-Service wuauserv, bits -ErrorAction SilentlyContinue
            return 'Windows Update download cache cleared.'
        }
        'tool_reserved_storage' {
            if ($apply) {
                $null = dism /Online /Set-ReservedStorageState /State:Disabled 2>&1
                return 'Reserved storage disabled (~7 GB freed).'
            } else {
                $null = dism /Online /Set-ReservedStorageState /State:Enabled 2>&1
                return 'Reserved storage re-enabled.'
            }
        }
        'tool_dism_cleanup' {
            if (-not $apply) { return 'One-shot maintenance action.' }
            $out = dism /Online /Cleanup-Image /StartComponentCleanup 2>&1
            return "DISM Component Store cleanup finished (exit $LASTEXITCODE)."
        }
        'tool_repair' {
            if (-not $apply) { return 'One-shot repair action.' }
            $null = dism /Online /Cleanup-Image /RestoreHealth 2>&1
            $dExit = $LASTEXITCODE
            $null = sfc /scannow 2>&1
            $sExit = $LASTEXITCODE
            return "DISM RestoreHealth (exit $dExit) + SFC /scannow (exit $sExit) completed."
        }
        'tool_defrag_trim' {
            if (-not $apply) { return 'One-shot optimization action.' }
            $vols = Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' }
            foreach ($v in $vols) {
                Optimize-Volume -DriveLetter $v.DriveLetter -ErrorAction SilentlyContinue
            }
            return "Optimized $($vols.Count) fixed drive(s) (TRIM/Defrag)."
        }
        'tool_net_reset' {
            if (-not $apply) { return 'One-shot network reset action.' }
            netsh winsock reset | Out-Null
            netsh int ip reset | Out-Null
            ipconfig /flushdns | Out-Null
            return 'Winsock, TCP/IP reset and DNS flushed (restart recommended).'
        }
        'tool_startup_mgr' {
            if (-not $apply) { return 'Launcher action.' }
            Start-Process 'ms-settings:startupapps'
            return 'Opened Startup Apps settings.'
        }
        'tool_restart_explorer' {
            if (-not $apply) { return 'One-shot action.' }
            Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 700
            if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) {
                Start-Process explorer.exe
            }
            return 'Windows Explorer restarted.'
        }
        'tool_restore_point' {
            if (-not $apply) { return 'One-shot action.' }
            return Invoke-RestorePointCreate
        }
        'tool_sysinfo' {
            if (-not $apply) { return 'Read-only action.' }
            $cpu = (Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1).Name
            $gpu = (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) -join ', '
            $mem = Get-MemoryStats
            $disks = (Get-PhysicalDisk -ErrorAction SilentlyContinue | ForEach-Object { "$($_.FriendlyName) [$($_.MediaType), $([math]::Round($_.Size/1GB))GB]" }) -join ' | '
            return "CPU: $cpu | GPU: $gpu | RAM: $($mem.UsedGB)/$($mem.TotalGB) GB | Disks: $disks"
        }
        'tool_install_shortcut' {
            $deskLnk = Join-Path ([Environment]::GetFolderPath('Desktop')) "$($script:AppBrand.Name).lnk"
            $binDir  = Join-Path $script:AppBrand.DataDir 'bin'
            $cmdFile = Join-Path $binDir "$($script:AppBrand.CliName).cmd"
            if ($apply) {
                if (-not (Test-Path $binDir)) { New-Item -Path $binDir -ItemType Directory -Force | Out-Null }
                if (-not $AppScriptPath) { throw 'Script path missing.' }
                "@echo off`r`npowershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File `"$AppScriptPath`" %*" | Set-Content -Path $cmdFile -Encoding ASCII
                $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
                if ($userPath -notlike "*$binDir*") {
                    [Environment]::SetEnvironmentVariable('Path', "$userPath;$binDir", 'User')
                }
                $ws = New-Object -ComObject WScript.Shell
                $sc = $ws.CreateShortcut($deskLnk)
                $sc.TargetPath = 'powershell.exe'
                $sc.Arguments  = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$AppScriptPath`""
                $sc.WorkingDirectory = Split-Path $AppScriptPath -Parent
                $sc.Description = "$($script:AppBrand.Name) Windows Optimizer"
                $sc.Save()
                return "Installed '$($script:AppBrand.CliName)' command & desktop shortcut."
            } else {
                Remove-Item $deskLnk -Force -ErrorAction SilentlyContinue
                Remove-Item $cmdFile -Force -ErrorAction SilentlyContinue
                return "Removed desktop shortcut and '$($script:AppBrand.CliName)' command."
            }
        }

        # --- APPS (winget) ---
        default {
            $tweak = $script:Tweaks | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
            if ($tweak -and $tweak.PkgId) {
                if ($apply) { return Invoke-WingetInstall -PackageId $tweak.PkgId -DisplayName $tweak.NameEn }
                else        { return Invoke-WingetUninstall -PackageId $tweak.PkgId -DisplayName $tweak.NameEn }
            }
            return "No handler defined for $Id."
        }
    }
}
