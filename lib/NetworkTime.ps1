#Requires -Version 5.1
Set-StrictMode -Version 2.0

function Get-AegisNetworkTimeStatus {
    param([string]$ObservedCountry = '')

    $tzId = ''
    try {
        $tz = Get-TimeZone -ErrorAction Stop
        $tzId = [string]$tz.Id
    } catch {
        try {
            $tzExe = Join-Path $env:SystemRoot 'System32\tzutil.exe'
            if (Test-Path -LiteralPath $tzExe) {
                $tzId = (& $tzExe /g 2>$null | Select-Object -First 1).Trim()
            }
        } catch {
        }
    }

    $sensitiveTzPatterns = @(
        'Russian', 'Russia', 'Moscow', 'Ekaterinburg', 'Novosibirsk', 'Krasnoyarsk', 'Irkutsk', 'Yakutsk', 'Vladivostok', 'Kaliningrad', 'Samara', 'Saratov', 'Volgograd', 'Omsk', 'Tomsk', 'Altai', 'Astrakhan', 'Magadan', 'Sakhalin', 'Kamchatka',
        'Belarus', 'Minsk',
        'China Standard Time', 'Asia/Shanghai', 'Asia/Urumqi',
        'Iran Standard Time', 'Korea Standard Time'
    )
    $sensitiveSystemTz = $false
    foreach ($pat in $sensitiveTzPatterns) {
        if ($tzId -like "*$pat*") {
            if ($pat -eq 'Korea Standard Time') { continue } # South Korea is supported; only DPRK blocked
            $sensitiveSystemTz = $true
            break
        }
    }

    $ntpEnabled = $false
    $syncType = 'Unknown'
    $policyDetected = $false
    $serviceRunning = $false

    try {
        $polPath = 'HKLM:\SOFTWARE\Policies\Microsoft\W32Time\TimeProviders\NtpClient'
        if (Test-Path -LiteralPath $polPath) {
            $polProps = Get-ItemProperty -LiteralPath $polPath -ErrorAction SilentlyContinue
            if ($null -ne $polProps) {
                $polEn = Get-AegisProp $polProps 'Enabled' $null
                if ($null -ne $polEn -and [int]$polEn -eq 0) {
                    $policyDetected = $true
                }
            }
        }
    } catch {
    }

    try {
        $ntpPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\TimeProviders\NtpClient'
        if (Test-Path -LiteralPath $ntpPath) {
            $ntpProps = Get-ItemProperty -LiteralPath $ntpPath -ErrorAction SilentlyContinue
            $ntpEnabled = ([int](Get-AegisProp $ntpProps 'Enabled' 0) -eq 1)
        }
        $paramPath = 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters'
        if (Test-Path -LiteralPath $paramPath) {
            $paramProps = Get-ItemProperty -LiteralPath $paramPath -ErrorAction SilentlyContinue
            $syncType = [string](Get-AegisProp $paramProps 'Type' 'Unknown')
        }
        $svc = Get-Service -Name 'W32Time' -ErrorAction SilentlyContinue
        if ($null -ne $svc -and $svc.Status -eq 'Running') {
            $serviceRunning = $true
        }
    } catch {
    }

    $ntpHealthy = ($ntpEnabled -and ($syncType -in @('NTP', 'AllSync', 'NT5DS')) -and -not $policyDetected)

    $tzRegionMismatch = $false
    if ($sensitiveSystemTz -and -not [string]::IsNullOrWhiteSpace($ObservedCountry) -and $ObservedCountry -notin @('RU', 'BY', 'CN', 'IR')) {
        $tzRegionMismatch = $true
    }

    return [PSCustomObject]@{
        SystemTimeZone     = $tzId
        SensitiveTimeZone  = $sensitiveSystemTz
        TimeZoneMismatch   = $tzRegionMismatch
        NtpClientEnabled   = $ntpEnabled
        SyncType           = $syncType
        ServiceRunning     = $serviceRunning
        PolicyBlocked      = $policyDetected
        NtpHealthy         = $ntpHealthy
    }
}

function Repair-AegisNetworkTime {
    param(
        $BackupSession = $null,
        [switch]$NoElevationPrompt
    )
    $status = Get-AegisNetworkTimeStatus
    if ($status.PolicyBlocked) {
        return [PSCustomObject]@{ Ok = $false; Skipped = $true; Reason = 'windows_policy_detected' }
    }
    if ($status.SyncType -eq 'NT5DS') {
        return [PSCustomObject]@{ Ok = $true; Skipped = $true; Reason = 'domain_sync_active' }
    }
    if ($status.NtpHealthy) {
        return [PSCustomObject]@{ Ok = $true; Skipped = $true; Reason = 'already_healthy' }
    }
    if ($NoElevationPrompt) {
        return [PSCustomObject]@{ Ok = $false; Skipped = $true; Reason = 'elevation_skipped_by_force' }
    }

    if ($null -ne $BackupSession) {
        [void](Save-AegisStateSnapshot -Session $BackupSession -Name 'network-time-transition-v1' -Payload @{
            before_enabled = $(if ($status.NtpClientEnabled) { 1 } else { 0 })
            before_type    = $status.SyncType
        })
    }

    $scriptCmd = @'
& reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\W32Time\TimeProviders\NtpClient" /v Enabled /t REG_DWORD /d 1 /f | Out-Null
& reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\W32Time\Parameters" /v Type /t REG_SZ /d NTP /f | Out-Null
& sc.exe config w32time start= demand | Out-Null
& net.exe start w32time 2>$null | Out-Null
& w32tm.exe /config /update 2>$null | Out-Null
& w32tm.exe /resync /rediscover 2>$null | Out-Null
'@
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($scriptCmd))
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

    try {
        $proc = Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded) -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
        $after = Get-AegisNetworkTimeStatus
        return [PSCustomObject]@{ Ok = $after.NtpHealthy; Skipped = $false; Reason = $(if ($after.NtpHealthy) { 'repaired' } else { "exit_$($proc.ExitCode)" }) }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Skipped = $true; Reason = 'uac_canceled_or_denied' }
    }
}

function Restore-AegisNetworkTimeState {
    param($StateData)
    $beforeEnabled = [int](Get-AegisProp $StateData 'before_enabled' 1)
    $beforeType = [string](Get-AegisProp $StateData 'before_type' 'NTP')
    if ($beforeType -notin @('NTP', 'NoSync', 'AllSync', 'NT5DS')) { return }

    $scriptCmd = @"
& reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\W32Time\TimeProviders\NtpClient" /v Enabled /t REG_DWORD /d $beforeEnabled /f | Out-Null
& reg.exe add "HKLM\SYSTEM\CurrentControlSet\Services\W32Time\Parameters" /v Type /t REG_SZ /d $beforeType /f | Out-Null
& w32tm.exe /config /update 2>`$null | Out-Null
"@
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($scriptCmd))
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    try {
        Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded) -Verb RunAs -WindowStyle Hidden -Wait -ErrorAction SilentlyContinue | Out-Null
    } catch {
    }
}
