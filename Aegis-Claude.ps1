#Requires -Version 5.1
<#
.SYNOPSIS
  Aegis Claude v2.0 — Identity Reset, Network Leak Diagnostic & Process Runtime Guard.

.DESCRIPTION
  Interactive console TUI (when launched without action flags) and non-interactive CLI
  for inspecting Anthropic route availability, IPv6/UDP-STUN/DNS leaks, IP/ASN reputation,
  applying process-scoped timezone/locale/proxy isolation for Claude Code & Claude Desktop,
  auditing settings.json/MCP configs, and resetting local device identifiers.

.EXAMPLE
  .\Aegis-Claude.bat

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Check -Network

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\Aegis-Claude.ps1 -Repair -Network -Route auto -Apply
#>
[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$Repair,
    [string]$Restore = '',
    [switch]$ResetIdentity,
    [switch]$LaunchDesktop,
    [switch]$LaunchBrowser,
    [string]$BrowserUrl = 'https://claude.ai',
    [switch]$Network,
    [ValidateSet('auto', 'system', 'direct')]
    [string]$Route = 'auto',
    [string]$Project = '',
    [switch]$DesktopShortcut,
    [switch]$BrowserShortcut,
    [switch]$RepairTime,
    [switch]$Apply,
    [switch]$Force,
    [switch]$Json,
    [ValidateSet('', 'ru', 'en')]
    [string]$Lang = ''
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'

$libRoot = Join-Path $PSScriptRoot 'lib'
. (Join-Path $libRoot 'ConsoleUI.ps1')
. (Join-Path $libRoot 'SafeFsBackup.ps1')
. (Join-Path $libRoot 'SystemProxy.ps1')
. (Join-Path $libRoot 'NetworkTime.ps1')
. (Join-Path $libRoot 'ConfigAudit.ps1')
. (Join-Path $libRoot 'NetworkCheck.ps1')
. (Join-Path $libRoot 'RuntimeProfile.ps1')

Initialize-AegisConsole
Initialize-AegisLanguage -RequestedLang $Lang

$script:LastNetworkReport = $null

function Show-AegisNetworkReport {
    param($Net)
    Write-AegisSection (Select-Text 'Сетевой выход и доступность Anthropic' 'Network Egress & Anthropic Route')

    $routeLabel = Select-Text 'Маршрут к Anthropic' 'Anthropic API Route'
    if ($Net.RouteVerified) {
        Write-AegisBadge -Status 'ok' -Label $routeLabel -Detail (
            Select-Text `
                "Разрешён ($($Net.AnthropicDetail)) · Политика: $($Net.SelectedRoute.ToUpperInvariant()) · Выход: $($Net.CountryCode) ($($Net.CloudflareColo)) · IP: $($Net.MaskedEgressIp)" `
                "Allowed ($($Net.AnthropicDetail)) · Policy: $($Net.SelectedRoute.ToUpperInvariant()) · Egress: $($Net.CountryCode) ($($Net.CloudflareColo)) · IP: $($Net.MaskedEgressIp)"
        )
    } elseif ($Net.AnthropicStatus -eq 'blocked_by_anthropic') {
        Write-AegisBadge -Status 'err' -Label $routeLabel -Detail (
            Select-Text `
                "ЗАБЛОКИРОВАН ($($Net.AnthropicDetail)) · Регион выхода: $($Net.CountryCode)" `
                "BLOCKED ($($Net.AnthropicDetail)) · Egress country: $($Net.CountryCode)"
        )
    } else {
        Write-AegisBadge -Status 'err' -Label $routeLabel -Detail (
            Select-Text `
                "Недоступен ($($Net.AnthropicDetail)) · Direct: $($Net.DirectAnthropicDetail) · System: $($Net.SystemAnthropicDetail)" `
                "Unreachable ($($Net.AnthropicDetail)) · Direct: $($Net.DirectAnthropicDetail) · System: $($Net.SystemAnthropicDetail)"
        )
    }

    if ($Net.ProxyOnlySplit) {
        Write-AegisBadge -Status 'warn' -Label (Select-Text 'Режим VPN / Прокси' 'VPN / Proxy Mode') -Detail (
            Select-Text `
                "Прокси-режим без TUN (System=$($Net.SystemCountry), Direct=$($Net.DirectCountry)). Обязательна изоляция System!" `
                "Proxy-only split (System=$($Net.SystemCountry), Direct=$($Net.DirectCountry)). System proxy policy required!"
        )
    } elseif ($Net.ProxyConfigured) {
        Write-AegisBadge -Status 'info' -Label (Select-Text 'Системный прокси' 'System Proxy') -Detail "$($Net.ProxyDisplay) ($($Net.ProxySource))"
    }

    if ($Net.RegionDisagreement) {
        Write-AegisBadge -Status 'warn' -Label (Select-Text 'Сверка региона' 'Region Consistency') -Detail (
            Select-Text `
                "Расхождение маршрутов: Cloudflare=$($Net.CountryCode), GeoIP=$($Net.GeoCountry) (возможна ошибка раздельной маршрутизации split-routing)" `
                "Route disagreement: Cloudflare=$($Net.CountryCode), GeoIP=$($Net.GeoCountry) (split-routing detected!)"
        )
    } else {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Профиль региона' 'Regional Profile') -Detail "TZ=$($Net.RecommendedTimezone) · Locale=$($Net.RecommendedLocale)"
    }

    # Reputation
    $repLabel = Select-Text 'Репутация IP / ASN' 'IP / ASN Reputation'
    $asnInfo = ("$($Net.Asn) $($Net.Org)").Trim()
    $asnSuffix = if (-not [string]::IsNullOrWhiteSpace($asnInfo)) { " · $asnInfo" } else { '' }
    if ($Net.IsTor -or $Net.IsAbuser) {
        Write-AegisBadge -Status 'err' -Label $repLabel -Detail (
            (Select-Text 'Высокий риск блокировки (Tor / Abuse)' 'High ban risk (Tor / Abuser flagged)') + $asnSuffix
        )
    } elseif ($Net.IsDatacenter) {
        Write-AegisBadge -Status 'warn' -Label $repLabel -Detail (
            (Select-Text 'Хостинг / Дата-центр — резидентский ISP безопаснее' 'Datacenter / Hosting — residential ISP is safer') + $asnSuffix
        )
    } elseif ($Net.NetworkType -in @('isp', 'mobile')) {
        Write-AegisBadge -Status 'ok' -Label $repLabel -Detail (
            (Select-Text "Чистый тип сети ($($Net.NetworkType.ToUpperInvariant()))" "Clean network type ($($Net.NetworkType.ToUpperInvariant()))") + $asnSuffix
        )
    } else {
        Write-AegisBadge -Status 'muted' -Label $repLabel -Detail (Select-Text 'Не удалось определить ASN' 'ASN lookup unavailable')
    }

    # Stability
    $stabLabel = Select-Text 'Стабильность IP' 'Egress Stability'
    switch ($Net.StabilityStatus) {
        'same_egress_as_previous_observation' {
            Write-AegisBadge -Status 'ok' -Label $stabLabel -Detail (Select-Text 'IP не менялся с прошлой проверки' 'Same egress IP as previous check')
        }
        'egress_changed_since_previous_observation' {
            $countryWarn = if ($Net.ChangedCountry) {
                Select-Text " (сменилась страна: $($Net.PreviousCountry) -> $($Net.CountryCode)!)" " (country changed: $($Net.PreviousCountry) -> $($Net.CountryCode)!)"
            } else { '' }
            Write-AegisBadge -Status 'warn' -Label $stabLabel -Detail ((Select-Text 'Выходной IP изменился с прошлой проверки' 'Egress IP changed since previous check') + $countryWarn)
        }
        default {
            Write-AegisBadge -Status 'info' -Label $stabLabel -Detail (Select-Text 'Первое наблюдение (сырой IP не сохраняется на диск)' 'First observation (raw IP is never stored on disk)')
        }
    }

    Write-AegisSection (Select-Text 'Проверка утечек (IPv6 · UDP WebRTC · DNS)' 'Leak Audit (IPv6 · UDP WebRTC · DNS)')

    # IPv6
    switch ($Net.IPv6Status) {
        'not_available' {
            Write-AegisBadge -Status 'ok' -Label 'IPv6 Egress' -Detail (Select-Text 'Отключён / не маршрутизируется (утечки нет)' 'Not routed (no IPv6 leak)')
        }
        'same_as_https' {
            Write-AegisBadge -Status 'ok' -Label 'IPv6 Egress' -Detail (Select-Text "Совпадает с основным маршрутом ($($Net.IPv6Country))" "Matches primary HTTPS route ($($Net.IPv6Country))")
        }
        'same_country_dualstack' {
            Write-AegisBadge -Status 'ok' -Label 'IPv6 Egress' -Detail (Select-Text "Тот же регион ($($Net.IPv6Country)), dual-stack" "Same country ($($Net.IPv6Country)), dual-stack")
        }
        default {
            Write-AegisBadge -Status 'err' -Label 'IPv6 Egress' -Detail (
                Select-Text "УТЕЧКА IPv6! Трафик IPv6 выходит через $($Net.IPv6Country) (основной: $($Net.CountryCode))" "IPv6 LEAK! IPv6 exits via $($Net.IPv6Country) (HTTPS: $($Net.CountryCode))"
            )
        }
    }

    # UDP STUN
    switch ($Net.UdpStunStatus) {
        'not_available' {
            Write-AegisBadge -Status 'ok' -Label 'UDP / WebRTC (STUN)' -Detail (Select-Text 'Прямой UDP закрыт (утечки нет)' 'Direct UDP blocked (no leak)')
        }
        'same_as_https' {
            Write-AegisBadge -Status 'ok' -Label 'UDP / WebRTC (STUN)' -Detail (Select-Text "Завёрнут в VPN-туннель ($($Net.UdpStunMaskedIp))" "Routed through VPN tunnel ($($Net.UdpStunMaskedIp))")
        }
        default {
            Write-AegisBadge -Status 'warn' -Label 'UDP / WebRTC (STUN)' -Detail (
                Select-Text "Прямой UDP идёт мимо прокси ($($Net.UdpStunMaskedIp))! Запускайте Claude Desktop через защищённый лаунчер [3]" "UDP bypasses proxy ($($Net.UdpStunMaskedIp))! Launch Claude Desktop via Protected Mode [3]"
            )
        }
    }

    # DNS
    switch ($Net.DnsStatus) {
        'same_country' {
            Write-AegisBadge -Status 'ok' -Label 'System DNS' -Detail (Select-Text "Резолвер в стране выхода ($($Net.DnsResolverCountry) · $($Net.DnsMaskedResolver))" "Resolver matches egress country ($($Net.DnsResolverCountry) · $($Net.DnsMaskedResolver))")
        }
        'country_mismatch' {
            Write-AegisBadge -Status 'err' -Label 'System DNS' -Detail (
                Select-Text "УТЕЧКА DNS! Резолвер в $($Net.DnsResolverCountry) ($($Net.DnsMaskedResolver)) — включите TUN/Fake-IP или DoH в VPN" "DNS LEAK! Resolver in $($Net.DnsResolverCountry) ($($Net.DnsMaskedResolver)) — enable TUN/Fake-IP or DoH in VPN"
            )
        }
        'different_country_non_blocked' {
            Write-AegisBadge -Status 'info' -Label 'System DNS' -Detail (Select-Text "Глобальный резолвер ($($Net.DnsResolverCountry) · $($Net.DnsMaskedResolver))" "Global Anycast resolver ($($Net.DnsResolverCountry) · $($Net.DnsMaskedResolver))")
        }
        'observed' {
            Write-AegisBadge -Status 'ok' -Label 'System DNS' -Detail (Select-Text "Резолвер проверен ($($Net.DnsMaskedResolver))" "Resolver verified ($($Net.DnsMaskedResolver))")
        }
        default {
            Write-AegisBadge -Status 'muted' -Label 'System DNS' -Detail (Select-Text 'TXT-проверка резолвера недоступна' 'Resolver TXT probe unavailable')
        }
    }
}

function Show-AegisLocalAudit {
    param(
        [string]$ProjectDir = '',
        [string]$ObservedCountry = ''
    )
    Write-AegisSection (Select-Text 'Локальная среда, прокси и конфигурация Claude' 'Local Environment, Proxy & Claude Configs')

    $rt = Get-AegisRuntimeProfileStatus
    if ($rt.Active -and $rt.PathIntegrated) {
        Write-AegisBadge -Status 'ok' -Label 'Runtime Profile (CLI)' -Detail "Active · TZ=$($rt.Timezone) · $($rt.Locale) · Policy=$($rt.NetworkPolicy)"
    } elseif ($rt.Active) {
        Write-AegisBadge -Status 'warn' -Label 'Runtime Profile (CLI)' -Detail (Select-Text 'Создан, но не стоит первым в HKCU PATH' 'Created, but not first in user PATH')
    } else {
        Write-AegisBadge -Status 'muted' -Label 'Runtime Profile (CLI)' -Detail (Select-Text 'Не включён (выберите пункт [2] для защиты)' 'Not enabled (use option [2] to enable)')
    }

    $desk = Find-AegisClaudeDesktop
    if ($desk.Installed) {
        $launcherReady = (-not [string]::IsNullOrWhiteSpace($rt.DesktopLauncher))
        Write-AegisBadge -Status $(if ($launcherReady) { 'ok' } else { 'info' }) -Label 'Claude Desktop' -Detail (
            Select-Text `
                "Установлен ($($desk.Kind)) · Защищённый лаунчер: $(if ($launcherReady) { 'готов' } else { 'будет создан в [2]' })" `
                "Installed ($($desk.Kind)) · Protected launcher: $(if ($launcherReady) { 'ready' } else { 'created via [2]' })"
        )
    } else {
        Write-AegisBadge -Status 'muted' -Label 'Claude Desktop' -Detail (Select-Text 'Не обнаружен' 'Not installed')
    }

    $nt = Get-AegisNetworkTimeStatus -ObservedCountry $ObservedCountry
    if ($nt.NtpHealthy) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Синхронизация NTP' 'System Clock (NTP)') -Detail "W32Time $($nt.SyncType)"
    } else {
        Write-AegisBadge -Status 'warn' -Label (Select-Text 'Синхронизация NTP' 'System Clock (NTP)') -Detail (
            Select-Text "Выключена ($($nt.SyncType)) — может ломать TLS/OAuth" "Disabled ($($nt.SyncType)) — may break TLS/OAuth"
        )
    }

    if ($nt.SensitiveTimeZone) {
        $tzState = if ($rt.Active) { 'info' } else { 'warn' }
        $tzMsg = if ($rt.Active) {
            Select-Text "$($nt.SystemTimeZone) (перекрыт в Runtime Profile -> $($rt.Timezone))" "$($nt.SystemTimeZone) (masked by Runtime Profile -> $($rt.Timezone))"
        } else {
            Select-Text "$($nt.SystemTimeZone) — открыт для Node.js/Electron без Runtime Profile!" "$($nt.SystemTimeZone) — visible to Node.js/Electron without Runtime Profile!"
        }
        Write-AegisBadge -Status $tzState -Label (Select-Text 'Часовой пояс ОС' 'OS Timezone') -Detail $tzMsg
    } else {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Часовой пояс ОС' 'OS Timezone') -Detail $nt.SystemTimeZone
    }

    $hiddenProxies = @(Get-AegisHiddenProxyAudit)
    if ($hiddenProxies.Count -eq 0) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Скрытые прокси' 'Hidden Proxy Configs') -Detail (Select-Text 'Не найдены в .gitconfig / .npmrc / профилях' 'Clean (.gitconfig / .npmrc / shell profiles)')
    } else {
        Write-AegisBadge -Status 'warn' -Label (Select-Text 'Скрытые прокси' 'Hidden Proxy Configs') -Detail (
            Select-Text "Найдено записей: $($hiddenProxies.Count) (изолируются в Runtime Profile)" "Found $($hiddenProxies.Count) declaration(s) (isolated by Runtime Profile)"
        )
        foreach ($hp in @($hiddenProxies | Select-Object -First 5)) {
            $locStr = if ($hp.Line -gt 0) { "$($hp.Location):$($hp.Line)" } else { $hp.Location }
            Write-AegisLine "      · $locStr -> $($hp.Summary)" 'muted'
        }
    }

    $cfgAudit = Test-AegisClaudeConfigs -ProjectDir $ProjectDir
    if ($cfgAudit.Healthy) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Конфиги Claude & MCP' 'Claude & MCP Configs') -Detail (
            Select-Text "Проверено файлов: $($cfgAudit.ScannedFiles.Count) · Проблем нет" "Checked $($cfgAudit.ScannedFiles.Count) file(s) · Healthy"
        )
    } else {
        foreach ($iss in $cfgAudit.Issues) {
            $msg = Select-Text $iss.MessageRu $iss.MessageEn
            $st = if ($iss.Severity -in @('err', 'warn', 'info')) { $iss.Severity } else { 'warn' }
            Write-AegisBadge -Status $st -Label 'Config Audit' -Detail $msg
        }
    }
}

function Render-AegisDashboard {
    Write-AegisHeader
    $rt = Get-AegisRuntimeProfileStatus
    $sysProxy = Get-AegisSystemProxy
    $obsCountry = if ($null -ne $script:LastNetworkReport) { $script:LastNetworkReport.CountryCode } else { $rt.ObservedCountry }
    $nt = Get-AegisNetworkTimeStatus -ObservedCountry $obsCountry
    $cfg = Test-AegisClaudeConfigs -ProjectDir $Project

    Write-Host ''
    if ($null -ne $script:LastNetworkReport) {
        $n = $script:LastNetworkReport
        $st = if ($n.RouteVerified) { 'ok' } else { 'err' }
        $leakWarn = ($n.IPv6Status -eq 'different_from_https' -or $n.DnsStatus -eq 'country_mismatch' -or $n.UdpStunStatus -eq 'different_from_https')
        Write-AegisBadge -Status $st -Label (Select-Text 'Сеть Anthropic' 'Anthropic Route') -Detail (
            Select-Text `
                "$(if ($n.RouteVerified) { 'Разрешён' } else { 'Блок/Ошибка' }) ($($n.CountryCode) · $($n.SelectedRoute.ToUpperInvariant()) · $($n.NetworkType.ToUpperInvariant()))" `
                "$(if ($n.RouteVerified) { 'Allowed' } else { 'Blocked/Err' }) ($($n.CountryCode) · $($n.SelectedRoute.ToUpperInvariant()) · $($n.NetworkType.ToUpperInvariant()))"
        )
        Write-AegisBadge -Status $(if ($leakWarn) { 'warn' } else { 'ok' }) -Label (Select-Text 'Утечки трафика' 'Traffic Leaks') -Detail (
            "IPv6: $($n.IPv6Status) · UDP: $($n.UdpStunStatus) · DNS: $($n.DnsStatus)"
        )
    } else {
        $pxText = if ($sysProxy.Configured) { "$($sysProxy.Display) ($($sysProxy.Source))" } else { Select-Text 'Прямое соединение / TUN (запустите [1] для проверки)' 'Direct / TUN (run [1] for live leak check)' }
        Write-AegisBadge -Status 'info' -Label (Select-Text 'Сетевой маршрут' 'Network Route') -Detail $pxText
    }

    if ($rt.Active -and $rt.PathIntegrated) {
        Write-AegisBadge -Status 'active' -Label (Select-Text 'Защита Runtime' 'Runtime Guard') -Detail (
            Select-Text "Активна (TZ=$($rt.Timezone) · Маршрут: $($rt.NetworkPolicy.ToUpperInvariant()))" "Active (TZ=$($rt.Timezone) · Policy: $($rt.NetworkPolicy.ToUpperInvariant()))"
        )
    } else {
        Write-AegisBadge -Status 'muted' -Label (Select-Text 'Защита Runtime' 'Runtime Guard') -Detail (
            Select-Text 'Выключена — нажмите [2] для изоляции TZ, прокси и телеметрии' 'Inactive — choose [2] to isolate TZ, proxy & telemetry'
        )
    }

    $envOk = ($nt.NtpHealthy -and $cfg.Healthy -and (-not $nt.SensitiveTimeZone -or $rt.Active))
    $envSummary = if ($envOk) {
        Select-Text "NTP в норме · Конфиги чистые · Пояс ОС: $($nt.SystemTimeZone)" "NTP healthy · Configs clean · OS TZ: $($nt.SystemTimeZone)"
    } else {
        $parts = New-Object System.Collections.Generic.List[string]
        if (-not $nt.NtpHealthy) { [void]$parts.Add((Select-Text 'NTP выключен' 'NTP disabled')) }
        if ($nt.SensitiveTimeZone -and -not $rt.Active) { [void]$parts.Add((Select-Text "Пояс ОС: $($nt.SystemTimeZone)" "OS TZ: $($nt.SystemTimeZone)")) }
        if (-not $cfg.Healthy) { [void]$parts.Add((Select-Text 'Есть замечания к settings.json' 'Config warnings found')) }
        ($parts -join ' · ')
    }
    Write-AegisBadge -Status $(if ($envOk) { 'ok' } else { 'warn' }) -Label (Select-Text 'Гигиена системы' 'System Hygiene') -Detail $envSummary
}

function Invoke-ActionCheck {
    param([bool]$WithNetwork = $true, [bool]$AsJson = $false)
    if (-not $AsJson) {
        Write-AegisHeader -Subtitle (Select-Text 'Полная диагностика среды и утечек' 'Full Environment & Leak Diagnostic')
        Write-Host ''
    }

    $netRep = $null
    if ($WithNetwork) {
        $stepCb = if ($AsJson) { $null } else {
            { param([string]$msg) Write-AegisLine "  ◌ $msg" 'muted' }
        }
        $netRep = Invoke-AegisNetworkCheck -PreferredRoute $Route -PersistObservation $false -OnStep $stepCb
        $script:LastNetworkReport = $netRep
    }

    if ($AsJson) {
        $obsCountry = if ($null -ne $netRep) { $netRep.CountryCode } else { '' }
        $payload = [ordered]@{
            version        = '2.0.0'
            runtime        = Get-AegisRuntimeProfileStatus
            system_proxy   = Get-AegisSystemProxy
            hidden_proxies = @(Get-AegisHiddenProxyAudit)
            network_time   = Get-AegisNetworkTimeStatus -ObservedCountry $obsCountry
            config_audit   = Test-AegisClaudeConfigs -ProjectDir $Project
            network        = $netRep
        }
        [Console]::Out.WriteLine(($payload | ConvertTo-Json -Depth 12))
        return 0
    }

    if ($null -ne $netRep) {
        Show-AegisNetworkReport -Net $netRep
    } else {
        Write-AegisLine (Select-Text '  ℹ Сетевые пробы пропущены (передайте -Network для полной проверки маршрута и утечек).' '  ℹ Live network probes skipped (pass -Network for full route & leak checks).') 'muted'
    }

    $obsC = if ($null -ne $netRep) { $netRep.CountryCode } else { '' }
    Show-AegisLocalAudit -ProjectDir $Project -ObservedCountry $obsC
    return 0
}

function Invoke-ActionRepair {
    param(
        [bool]$InteractiveMode = $false
    )
    Write-AegisHeader -Subtitle (Select-Text 'Настройка защиты среды (Runtime Profile & Hygiene)' 'Configure Runtime Guard & Config Hygiene')
    Write-Host ''

    $stepCb = { param([string]$msg) Write-AegisLine "  ◌ $msg" 'muted' }
    $netRep = if ($Network -or $InteractiveMode -or $null -eq $script:LastNetworkReport) {
        Invoke-AegisNetworkCheck -PreferredRoute $Route -PersistObservation $Apply -OnStep $stepCb
    } else {
        $script:LastNetworkReport
    }
    $script:LastNetworkReport = $netRep

    Show-AegisNetworkReport -Net $netRep

    $cliTargets = @(Find-AegisCliTargets -Names @('claude'))
    $deskInfo   = Find-AegisClaudeDesktop
    $brInfo     = Find-AegisChromiumBrowser
    $cfgAudit   = Test-AegisClaudeConfigs -ProjectDir $Project
    $ntStatus   = Get-AegisNetworkTimeStatus -ObservedCountry $netRep.CountryCode

    Write-AegisSection (Select-Text 'План изменений' 'Planned Protection Actions')
    if ($cliTargets.Count -gt 0) {
        foreach ($t in $cliTargets) {
            Write-AegisBadge -Status 'active' -Label "CLI Wrapper ($($t.Name))" -Detail "TZ=$($netRep.RecommendedTimezone) · $($netRep.RecommendedLocale) · Route=$($netRep.SelectedRoute.ToUpperInvariant()) -> $($t.Executable)"
        }
    } else {
        Write-AegisBadge -Status 'info' -Label 'CLI Wrapper (claude)' -Detail (Select-Text 'Claude Code CLI не найден в PATH (будет сохранён профиль и защита Desktop)' 'Claude Code CLI not found in PATH (profile & Desktop guard will still be saved)')
    }

    if ($deskInfo.Installed) {
        Write-AegisBadge -Status 'active' -Label 'Desktop Guard' -Detail (
            Select-Text `
                "Создать защищённый лаунчер Claude Desktop (TZ=$($netRep.RecommendedTimezone) + блок WebRTC UDP)" `
                "Create protected Claude Desktop launcher (TZ=$($netRep.RecommendedTimezone) + WebRTC UDP block)"
        )
    }
    if ($brInfo.Found) {
        Write-AegisBadge -Status 'active' -Label "Clean Browser ($($brInfo.Name))" -Detail (
            Select-Text `
                "Изолированный профиль для claude.ai (чистые куки + TZ=$($netRep.RecommendedTimezone) + блок WebRTC UDP)" `
                "Isolated profile for claude.ai (clean cookies + TZ=$($netRep.RecommendedTimezone) + WebRTC UDP block)"
        )
    }
    if (-not $cfgAudit.Healthy) {
        Write-AegisBadge -Status 'active' -Label 'Config Hygiene' -Detail (
            Select-Text 'Восстановить проверку TLS и безопасные HTTPS MCP в settings.json' 'Re-enable TLS verification & upgrade verified HTTPS MCP URLs'
        )
    }

    if (-not $netRep.RouteVerified) {
        Write-Host ''
        Write-AegisLine (Select-Text '  ⚠ Внимание: маршрут к api.anthropic.com сейчас заблокирован или недоступен! Проверьте ваш VPN перед входом.' '  ⚠ Warning: route to api.anthropic.com is currently blocked or unreachable! Check your VPN before signing in.') 'warn'
    }

    $makeShortcut = [bool]$DesktopShortcut
    $makeBrowserShortcut = [bool]$BrowserShortcut
    $fixNtp = [bool]$RepairTime

    if ($InteractiveMode -and -not $Apply) {
        $confirmed = Read-AegisConfirm `
            -PromptRu 'Применить защиту (с созданием точки отката Backup)?' `
            -PromptEn 'Apply protection now (creates a transactional Backup)?' `
            -DefaultYes $true
        if (-not $confirmed) {
            Write-AegisLine (Select-Text '  Отменено без изменений.' '  Canceled without changes.') 'muted'
            return 0
        }
        if ($deskInfo.Installed -and -not $makeShortcut) {
            $makeShortcut = Read-AegisConfirm `
                -PromptRu 'Создать ярлык «Claude (Aegis Protected)» на Рабочем столе?' `
                -PromptEn 'Create a "Claude (Aegis Protected)" shortcut on your Desktop?' `
                -DefaultYes $true
        }
        if ($brInfo.Found -and -not $makeBrowserShortcut) {
            $makeBrowserShortcut = Read-AegisConfirm `
                -PromptRu "Создать отдельный ярлык «Claude Web (Aegis Browser)» ($($brInfo.Name)) для чистого входа в claude.ai?" `
                -PromptEn "Create a separate 'Claude Web (Aegis Browser)' ($($brInfo.Name)) shortcut on your Desktop?" `
                -DefaultYes $true
        }
        if (-not $ntStatus.NtpHealthy -and -not $ntStatus.PolicyBlocked) {
            $fixNtp = Read-AegisConfirm `
                -PromptRu 'Включить системную синхронизацию времени NTP (потребуется окно UAC)?' `
                -PromptEn 'Enable Windows NTP time sync (requires Administrator UAC prompt)?' `
                -DefaultYes $false
        }
    } elseif (-not $Apply) {
        Write-Host ''
        Write-AegisLine (Select-Text '  Режим PREVIEW: ничего не изменено. Передайте -Apply для записи.' '  PREVIEW mode: nothing modified. Pass -Apply to commit changes.') 'info'
        return 0
    }

    # Transactional execution
    $session = New-AegisBackupSession -Reason 'runtime-guard'
    $sysPxNow = Get-AegisSystemProxy
    $quickTrace = Invoke-AegisCloudflareTrace -RouteMode $netRep.SelectedRoute -SysProxy $sysPxNow
    if ($quickTrace.Ok) {
        [void](Get-AegisIPStability -RawIP $quickTrace.Ip -CountryCode $quickTrace.Loc -PersistObservation $true)
    }

    $rtResult = Install-AegisRuntimeProfile -NetworkReport $netRep -BackupSession $session -CreateDesktopShortcut $makeShortcut -CreateBrowserShortcut $makeBrowserShortcut
    $repairedConfigs = @(Repair-AegisClaudeConfigs -BackupSession $session -ProjectDir $Project)

    if ($fixNtp) {
        $ntpRes = Repair-AegisNetworkTime -BackupSession $session -NoElevationPrompt:($Apply -and $Force)
        if ($ntpRes.Ok) {
            Write-AegisBadge -Status 'ok' -Label 'NTP Sync' -Detail (Select-Text 'Синхронизация времени включена' 'Windows NTP synchronization enabled')
        }
    }

    $manifestFile = Complete-AegisBackupSession -Session $session

    Write-AegisSection (Select-Text 'Готово' 'Protection Applied')
    Write-AegisBadge -Status 'ok' -Label 'Backup ID' -Detail $session.Id
    Write-AegisBadge -Status 'ok' -Label 'Runtime Profile' -Detail "$($rtResult.ProfilePath) (TZ=$($rtResult.Timezone), $($rtResult.NetworkPolicy))"
    if ($rtResult.PathUpdated) {
        Write-AegisBadge -Status 'ok' -Label 'User PATH' -Detail (Select-Text 'Обновлён в HKCU\Environment (перезапустите старые терминалы)' 'Updated in HKCU\Environment (reopen existing terminals)')
    }
    if (-not [string]::IsNullOrWhiteSpace($rtResult.DesktopShortcut)) {
        Write-AegisBadge -Status 'ok' -Label 'Desktop Shortcut' -Detail $rtResult.DesktopShortcut
    }
    if (-not [string]::IsNullOrWhiteSpace($rtResult.BrowserShortcut)) {
        Write-AegisBadge -Status 'ok' -Label 'Browser Shortcut' -Detail $rtResult.BrowserShortcut
    }
    if ($repairedConfigs.Count -gt 0) {
        Write-AegisBadge -Status 'ok' -Label 'Configs Healed' -Detail ($repairedConfigs -join ', ')
    }
    return 0
}

function Invoke-ActionRestore {
    param(
        [string]$TargetId = 'latest',
        [bool]$InteractiveMode = $false
    )
    Write-AegisHeader -Subtitle (Select-Text 'Откат изменений из транзакционного бэкапа' 'Restore from Transactional Backup')
    Write-Host ''

    $backups = @(Get-AegisBackups)
    if ($backups.Count -eq 0) {
        Write-AegisBadge -Status 'info' -Label 'Backups' -Detail (Select-Text 'Сохранённых точек отката пока нет' 'No backups found yet')
        return 0
    }

    $chosenId = $TargetId
    if ($InteractiveMode -and ($TargetId -eq 'latest' -or [string]::IsNullOrWhiteSpace($TargetId))) {
        Write-AegisSection (Select-Text 'Доступные точки отката' 'Available Backups')
        $maxShow = [Math]::Min(5, $backups.Count)
        for ($i = 0; $i -lt $maxShow; $i++) {
            $b = $backups[$i]
            Write-AegisLine ("  [$($i + 1)] $($b.Id)  ($($b.CreatedAt) · $($b.Reason))") $(if ($i -eq 0) { 'accentB' } else { 'default' })
        }
        $chosenId = $backups[0].Id
    }

    $preview = Restore-AegisBackup -BackupId $chosenId -Force:$Force
    if (-not $preview.Ok) {
        Write-AegisBadge -Status 'err' -Label 'Restore Check' -Detail $preview.Error
        return 2
    }

    Write-AegisBadge -Status 'info' -Label (Select-Text 'Выбран бэкап' 'Selected Backup') -Detail "$($preview.Target.Id) ($($preview.Target.CreatedAt))"
    foreach ($f in $preview.RestoredFiles) {
        Write-AegisLine "      · File: $f" 'muted'
    }
    foreach ($s in $preview.RestoredStates) {
        Write-AegisLine "      · State: $s" 'muted'
    }

    $doApply = [bool]$Apply
    if ($InteractiveMode -and -not $Apply) {
        $doApply = Read-AegisConfirm `
            -PromptRu 'Восстановить эти файлы и системный PATH из выбранного бэкапа?' `
            -PromptEn 'Restore these files and user PATH from the selected backup?' `
            -DefaultYes $false
    }

    if (-not $doApply) {
        Write-AegisLine (Select-Text '  Откат не применён (режим просмотра).' '  Restore not applied (preview mode).') 'muted'
        return 0
    }

    $res = Restore-AegisBackup -BackupId $chosenId -Apply -Force:$Force
    if ($res.Ok) {
        Write-AegisBadge -Status 'ok' -Label 'Restore' -Detail (Select-Text 'Исходное состояние успешно восстановлено!' 'Original state successfully restored!')
        return 0
    }
    Write-AegisBadge -Status 'err' -Label 'Restore' -Detail $res.Error
    return 2
}

function Invoke-ActionResetIdentity {
    $resetScript = Join-Path $PSScriptRoot 'Reset-ClaudeIdentity.ps1'
    if (-not (Test-Path -LiteralPath $resetScript -PathType Leaf)) {
        Write-AegisBadge -Status 'err' -Label 'Reset Identity' -Detail "Missing $resetScript"
        return 1
    }
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $childArgs = New-Object System.Collections.Generic.List[string]
    [void]$childArgs.Add('-NoProfile')
    [void]$childArgs.Add('-ExecutionPolicy')
    [void]$childArgs.Add('Bypass')
    [void]$childArgs.Add('-File')
    [void]$childArgs.Add($resetScript)
    if ($Apply) { [void]$childArgs.Add('-Apply') }
    if ($Force) { [void]$childArgs.Add('-Force') }

    & $psExe @childArgs
    return $LASTEXITCODE
}

function Invoke-ActionLaunchDesktop {
    Write-AegisHeader -Subtitle (Select-Text 'Защищённый запуск Claude Desktop' 'Protected Claude Desktop Launch')
    Write-Host ''
    $res = Start-AegisProtectedDesktop
    if ($res.Ok) {
        Write-AegisBadge -Status 'ok' -Label 'Claude Desktop' -Detail (
            Select-Text `
                "Запущен с изоляцией TZ/Locale и защитой WebRTC UDP ($($res.Path))" `
                "Launched with TZ/Locale isolation & WebRTC UDP leak protection ($($res.Path))"
        )
        return 0
    }
    Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail (
        Select-Text 'Claude Desktop не найден на этом компьютере.' 'Claude Desktop is not installed on this PC.'
    )
    return 1
}

function Invoke-ActionLaunchBrowser {
    Write-AegisHeader -Subtitle (Select-Text 'Чистый изолированный браузер для Claude' 'Clean Isolated Browser for Claude')
    Write-Host ''
    $res = Start-AegisProtectedBrowser -Url $BrowserUrl
    if ($res.Ok) {
        Write-AegisBadge -Status 'ok' -Label "Aegis Browser ($($res.Browser))" -Detail (
            Select-Text `
                "Открыт с изолированными cookies/LocalStorage, TZ и защитой WebRTC UDP ($($res.Path))" `
                "Launched with isolated cookies/LocalStorage, TZ & WebRTC UDP guard ($($res.Path))"
        )
        Write-AegisLine (
            Select-Text `
                '  ℹ Авторизуйтесь на claude.ai или откройте здесь ссылку OAuth из приложения Claude. При сбросе идентификаторов [5] этот профиль очищается автоматически, не затрагивая ваш основной браузер.' `
                '  ℹ Sign in to claude.ai or paste OAuth links here. Running ID Reset [5] wipes this profile automatically without touching your personal browser.'
        ) 'muted'
        return 0
    }
    Write-AegisBadge -Status 'err' -Label 'Aegis Browser' -Detail (
        Select-Text 'На компьютере не найден Chrome, Edge, Brave, Vivaldi или Яндекс.Браузер.' 'No Chromium-based browser (Chrome, Edge, Brave, Vivaldi) found.'
    )
    return 1
}

# ---- Non-interactive CLI dispatch -------------------------------------------

if ($Check) {
    $ec = [int](Invoke-ActionCheck -WithNetwork ([bool]$Network) -AsJson ([bool]$Json) | Select-Object -Last 1)
    exit $ec
}
if ($Repair) {
    $ec = [int](Invoke-ActionRepair -InteractiveMode $false | Select-Object -Last 1)
    exit $ec
}
if (-not [string]::IsNullOrWhiteSpace($Restore)) {
    $ec = [int](Invoke-ActionRestore -TargetId $Restore -InteractiveMode $false | Select-Object -Last 1)
    exit $ec
}
if ($ResetIdentity) {
    $ec = [int](Invoke-ActionResetIdentity | Select-Object -Last 1)
    exit $ec
}
if ($LaunchDesktop) {
    $ec = [int](Invoke-ActionLaunchDesktop | Select-Object -Last 1)
    exit $ec
}
if ($LaunchBrowser) {
    $ec = [int](Invoke-ActionLaunchBrowser | Select-Object -Last 1)
    exit $ec
}

# ---- Interactive TUI Loop ---------------------------------------------------

$currentIndex = 0
while ($true) {
    $menuItems = @(
        [PSCustomObject]@{
            Id    = 'check'
            Key   = '1'
            Label = (Select-Text 'Полная диагностика сети, утечек и среды' 'Full Network, Leak & Environment Diagnostic')
            Hint  = (Select-Text 'Проверяет api.anthropic.com, IPv6, UDP STUN, DNS, ASN и конфиги без изменений на диске' 'Read-only check of Anthropic route, IPv6, UDP STUN, DNS, ASN reputation & configs')
        },
        [PSCustomObject]@{
            Id    = 'repair'
            Key   = '2'
            Label = (Select-Text 'Включить защиту среды и создать ярлыки (Runtime Guard)' 'Enable Runtime Guard & Create Shortcuts')
            Hint  = (Select-Text 'Изолирует TZ/прокси для CLI, создаёт защищённые ярлыки Claude Desktop и чистого браузера' 'Isolates TZ/proxy for CLI and creates protected shortcuts for Claude Desktop & Web Browser')
        },
        [PSCustomObject]@{
            Id    = 'desktop'
            Key   = '3'
            Label = (Select-Text 'Запустить Claude Desktop в защищённом режиме' 'Launch Claude Desktop (Protected Mode)')
            Hint  = (Select-Text 'Открывает приложение с подменой часового пояса и блокировкой утечки WebRTC UDP' 'Starts Claude Desktop with masked timezone and WebRTC non-proxied UDP disabled')
        },
        [PSCustomObject]@{
            Id    = 'browser'
            Key   = '4'
            Label = (Select-Text 'Открыть чистый изолированный браузер для Claude (claude.ai)' 'Open Clean Isolated Browser for Claude (claude.ai)')
            Hint  = (Select-Text 'Отдельный профиль без куки и ajs_anonymous_id вашего личного браузера (очищается при сбросе ID)' 'Isolated profile free of personal browser cookies/ajs_anonymous_id (wiped on ID reset)')
        },
        [PSCustomObject]@{
            Id    = 'reset'
            Key   = '5'
            Label = (Select-Text 'Сбросить локальные идентификаторы Claude (+ профиль Aegis-браузера)' 'Reset Local Claude Identifiers (+ Aegis Browser Profile)')
            Hint  = (Select-Text 'Удаляет machineID, ant-did, соли и куки Aegis-браузера. Диалоги и MEMORY.md остаются!' 'Clears machineID, ant-did, salts & Aegis browser cookies. Local chats & MEMORY.md stay!')
        },
        [PSCustomObject]@{
            Id    = 'restore'
            Key   = '6'
            Label = (Select-Text 'Откатить изменения из бэкапа (Restore)' 'Restore from Transactional Backup')
            Hint  = (Select-Text 'Возвращает исходный PATH, settings.json и удаляет обёртки по SHA-256 манифесту' 'Restores user PATH and config files verified by SHA-256 backup manifest')
        },
        [PSCustomObject]@{
            Id    = 'quit'
            Key   = '7'
            Label = (Select-Text 'Выход' 'Exit')
            Hint  = ''
        }
    )

    $choice = Read-AegisMenuChoice -Items $menuItems -DefaultIndex $currentIndex -RenderDashboard ${function:Render-AegisDashboard}
    switch ($choice) {
        'lang' {
            Switch-AegisLanguage
        }
        'check' {
            $currentIndex = 0
            try { Clear-Host } catch {}
            [void](Invoke-ActionCheck -WithNetwork $true -AsJson $false)
            Wait-AegisKey
        }
        'repair' {
            $currentIndex = 1
            try { Clear-Host } catch {}
            [void](Invoke-ActionRepair -InteractiveMode $true)
            Wait-AegisKey
        }
        'desktop' {
            $currentIndex = 2
            try { Clear-Host } catch {}
            [void](Invoke-ActionLaunchDesktop)
            Wait-AegisKey
        }
        'browser' {
            $currentIndex = 3
            try { Clear-Host } catch {}
            [void](Invoke-ActionLaunchBrowser)
            Wait-AegisKey
        }
        'reset' {
            $currentIndex = 4
            try { Clear-Host } catch {}
            [void](Invoke-ActionResetIdentity)
        }
        'restore' {
            $currentIndex = 5
            try { Clear-Host } catch {}
            [void](Invoke-ActionRestore -TargetId 'latest' -InteractiveMode $true)
            Wait-AegisKey
        }
        'quit' {
            Write-Host ''
            exit 0
        }
    }
}
