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
    [string]$BrowserUrl = 'https://check.aigis.help/',
    [switch]$Network,
    [ValidateSet('auto', 'system', 'direct')]
    [string]$Route = 'auto',
    [string]$Project = '',
    [switch]$DesktopShortcut,
    [switch]$BrowserShortcut,
    [switch]$ReplaceStoreDesktop,
    [switch]$InstallDesktop,
    [switch]$UpdateDesktop,
    [switch]$RepairTime,
    [switch]$Apply,
    [switch]$Force,
    [switch]$Json,
    [ValidateSet('', 'ru', 'en')]
    [string]$Lang = ''
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$libRoot = Join-Path $PSScriptRoot 'lib'
. (Join-Path $libRoot 'ConsoleUI.ps1')
. (Join-Path $libRoot 'SafeFsBackup.ps1')
. (Join-Path $libRoot 'SystemProxy.ps1')
. (Join-Path $libRoot 'NetworkTime.ps1')
. (Join-Path $libRoot 'ConfigAudit.ps1')
. (Join-Path $libRoot 'NetworkCheck.ps1')
. (Join-Path $libRoot 'PreflightGuard.ps1')
. (Join-Path $libRoot 'BrowserGuard.ps1')
. (Join-Path $libRoot 'RuntimeProfile.ps1')

Initialize-AegisConsole
Initialize-AegisLanguage -RequestedLang $Lang

$script:LastNetworkReport = $null

function Format-AegisRouteName {
    param([string]$Route)
    if ([string]::IsNullOrWhiteSpace($Route)) { return '—' }
    return $Route.ToUpperInvariant()
}

function Format-AegisRestoreError {
    param([string]$Code)
    if ([string]::IsNullOrWhiteSpace($Code)) { return (Select-Text 'Неизвестная ошибка' 'Unknown error') }
    if ($Code -eq 'no_backups_found') { return (Select-Text 'Резервные копии не найдены' 'No backups found') }
    if ($Code -like 'backup_not_found:*') { return (Select-Text "Резервная копия не найдена: $($Code.Substring(17))" "Backup not found: $($Code.Substring(17))") }
    if ($Code -like 'corrupt_backup_*') { return (Select-Text "Резервная копия повреждена ($Code) — восстановление остановлено" "Backup is corrupted ($Code) — restore stopped") }
    if ($Code -like '* changed after repair; use -Force to overwrite it') {
        $path = $Code.Substring(0, $Code.Length - ' changed after repair; use -Force to overwrite it'.Length)
        return (Select-Text "Файл изменён после настройки: $path. Чтобы перезаписать его, запустите восстановление с -Force" "File changed after setup: $path. Re-run restore with -Force to overwrite it")
    }
    return $Code
}

function Show-AegisNetworkReport {
    param($Net)
    Write-AegisSection (Select-Text 'Сетевой выход и доступность Anthropic' 'Network egress & Anthropic route')

    $routeLabel = Select-Text 'Маршрут к Anthropic' 'Anthropic route'
    $routeName = Format-AegisRouteName $Net.SelectedRoute
    if ($Net.RouteVerified) {
        Write-AegisBadge -Status 'ok' -Label $routeLabel -Detail (
            Select-Text `
                "Доступен ($($Net.AnthropicDetail)) · маршрут: $routeName · выход: $($Net.CountryCode) ($($Net.CloudflareColo)) · IP: $($Net.MaskedEgressIp)" `
                "Allowed ($($Net.AnthropicDetail)) · route: $routeName · egress: $($Net.CountryCode) ($($Net.CloudflareColo)) · IP: $($Net.MaskedEgressIp)"
        )
    } elseif ($Net.AnthropicStatus -eq 'blocked_by_anthropic') {
        Write-AegisBadge -Status 'err' -Label $routeLabel -Detail (
            Select-Text `
                "Заблокирован ($($Net.AnthropicDetail)) · регион выхода: $($Net.CountryCode)" `
                "Blocked ($($Net.AnthropicDetail)) · egress country: $($Net.CountryCode)"
        )
        Add-AegisAdvice -Severity 'err' `
            -ProblemRu 'Маршрут к Anthropic заблокирован' -ProblemEn 'The Anthropic route is blocked' `
            -ActionRu 'Смените сервер VPN и повторите проверку [1]' -ActionEn 'Switch VPN server and re-run check [1]'
    } else {
        Write-AegisBadge -Status 'err' -Label $routeLabel -Detail (
            Select-Text `
                "Недоступен ($($Net.AnthropicDetail)) · напрямую: $($Net.DirectAnthropicDetail) · через прокси: $($Net.SystemAnthropicDetail)" `
                "Unreachable ($($Net.AnthropicDetail)) · direct: $($Net.DirectAnthropicDetail) · via proxy: $($Net.SystemAnthropicDetail)"
        )
        Add-AegisAdvice -Severity 'err' `
            -ProblemRu 'Маршрут к Anthropic недоступен' -ProblemEn 'The Anthropic route is unreachable' `
            -ActionRu 'Проверьте подключение VPN, смените сервер и повторите проверку [1]' -ActionEn 'Check the VPN connection, switch server and re-run check [1]'
    }

    if ($Net.ProxyOnlySplit) {
        Write-AegisBadge -Status 'warn' -Label (Select-Text 'Режим VPN' 'VPN mode') -Detail (
            Select-Text `
                "Только системный прокси, без TUN (через прокси: $($Net.SystemCountry), напрямую: $($Net.DirectCountry))" `
                "System proxy only, no TUN (via proxy: $($Net.SystemCountry), direct: $($Net.DirectCountry))"
        )
        Add-AegisAdvice `
            -ProblemRu 'VPN работает только как системный прокси' -ProblemEn 'The VPN works only as a system proxy' `
            -ActionRu 'Включите защиту среды [2] — она направит Claude через системный прокси' -ActionEn 'Enable Runtime Guard [2] to route Claude via the system proxy'
    } elseif ($Net.ProxyConfigured) {
        Write-AegisBadge -Status 'info' -Label (Select-Text 'Системный прокси' 'System proxy') -Detail "$($Net.ProxyDisplay) ($($Net.ProxySource))"
    }

    if ($Net.RegionDisagreement) {
        Write-AegisBadge -Status 'warn' -Label (Select-Text 'Сверка региона' 'Region check') -Detail (
            Select-Text `
                "Регион не совпадает: Cloudflare=$($Net.CountryCode), GeoIP=$($Net.GeoCountry) (возможна ошибка раздельной маршрутизации)" `
                "Region mismatch: Cloudflare=$($Net.CountryCode), GeoIP=$($Net.GeoCountry) (possible split-routing issue)"
        )
        Add-AegisAdvice `
            -ProblemRu 'Регион Cloudflare и GeoIP не совпадают' -ProblemEn 'Cloudflare and GeoIP regions differ' `
            -ActionRu 'Проверьте правила раздельной маршрутизации в клиенте VPN' -ActionEn 'Check split-routing rules in your VPN client'
    } else {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Профиль региона' 'Regional profile') -Detail (
            Select-Text "TZ=$($Net.RecommendedTimezone) · локаль $($Net.RecommendedLocale)" "TZ=$($Net.RecommendedTimezone) · locale $($Net.RecommendedLocale)"
        )
    }

    $repLabel = Select-Text 'Репутация IP / ASN' 'IP / ASN reputation'
    $asnInfo = ("$($Net.Asn) $($Net.Org)").Trim()
    $asnSuffix = if (-not [string]::IsNullOrWhiteSpace($asnInfo)) { " · $asnInfo" } else { '' }
    if ($Net.IsTor -or $Net.IsAbuser) {
        Write-AegisBadge -Status 'err' -Label $repLabel -Detail ((Select-Text 'Высокий риск блокировки (Tor / abuse)' 'High block risk (Tor / abuse)') + $asnSuffix)
        Add-AegisAdvice -Severity 'err' `
            -ProblemRu 'IP-адрес отмечен как Tor / abuse' -ProblemEn 'The IP address is flagged as Tor / abuse' `
            -ActionRu 'Смените сервер VPN' -ActionEn 'Switch VPN server'
    } elseif ($Net.IsDatacenter) {
        Write-AegisBadge -Status 'warn' -Label $repLabel -Detail ((Select-Text 'Хостинг / дата-центр — резидентный IP надёжнее' 'Hosting / datacenter — a residential IP is more reliable') + $asnSuffix)
        Add-AegisAdvice `
            -ProblemRu 'IP-адрес принадлежит дата-центру' -ProblemEn 'The IP address belongs to a datacenter' `
            -ActionRu 'По возможности используйте резидентный IP-адрес' -ActionEn 'Prefer a residential IP address if possible'
    } elseif ($Net.NetworkType -in @('isp', 'mobile')) {
        Write-AegisBadge -Status 'ok' -Label $repLabel -Detail ((Select-Text "Тип сети: $($Net.NetworkType.ToUpperInvariant())" "Network type: $($Net.NetworkType.ToUpperInvariant())") + $asnSuffix)
    } else {
        Write-AegisBadge -Status 'muted' -Label $repLabel -Detail (Select-Text 'Не удалось определить ASN' 'ASN lookup unavailable')
    }

    $stabLabel = Select-Text 'Стабильность IP' 'Egress stability'
    switch ($Net.StabilityStatus) {
        'same_egress_as_previous_observation' {
            Write-AegisBadge -Status 'ok' -Label $stabLabel -Detail (Select-Text 'IP-адрес не менялся с прошлой проверки' 'Same egress IP as the previous check')
        }
        'egress_changed_since_previous_observation' {
            $countryWarn = if ($Net.ChangedCountry) {
                Select-Text " (сменилась страна: $($Net.PreviousCountry) → $($Net.CountryCode))" " (country changed: $($Net.PreviousCountry) → $($Net.CountryCode))"
            } else { '' }
            Write-AegisBadge -Status 'warn' -Label $stabLabel -Detail ((Select-Text 'Выходной IP-адрес изменился с прошлой проверки' 'Egress IP changed since the previous check') + $countryWarn)
            Add-AegisAdvice `
                -ProblemRu 'Выходной IP-адрес сменился с прошлой проверки' -ProblemEn 'The egress IP changed since the previous check' `
                -ActionRu 'Убедитесь, что VPN не переключает серверы автоматически' -ActionEn 'Make sure the VPN does not switch servers automatically'
        }
        default {
            Write-AegisBadge -Status 'info' -Label $stabLabel -Detail (Select-Text 'Первая проверка (реальный IP-адрес не сохраняется на диск)' 'First check (the real IP is never stored on disk)')
        }
    }

    Write-AegisSection (Select-Text 'Проверка утечек (IPv6 · UDP WebRTC · DNS)' 'Leak checks (IPv6 · UDP WebRTC · DNS)')

    switch ($Net.IPv6Status) {
        'not_available' {
            Write-AegisBadge -Status 'ok' -Label 'IPv6' -Detail (Select-Text 'Отключён / не маршрутизируется (утечки нет)' 'Off / not routed (no leak)')
        }
        'same_as_https' {
            Write-AegisBadge -Status 'ok' -Label 'IPv6' -Detail (Select-Text "Совпадает с основным маршрутом ($($Net.IPv6Country))" "Matches the main route ($($Net.IPv6Country))")
        }
        'same_country_dualstack' {
            Write-AegisBadge -Status 'ok' -Label 'IPv6' -Detail (Select-Text "Тот же регион ($($Net.IPv6Country)), двойной стек" "Same region ($($Net.IPv6Country)), dual stack")
        }
        default {
            Write-AegisBadge -Status 'err' -Label 'IPv6' -Detail (
                Select-Text "Утечка: трафик IPv6 выходит через $($Net.IPv6Country) (основной маршрут: $($Net.CountryCode))" "Leak: IPv6 exits via $($Net.IPv6Country) (main route: $($Net.CountryCode))"
            )
            Add-AegisAdvice -Severity 'err' `
                -ProblemRu 'Утечка IPv6' -ProblemEn 'IPv6 leak' `
                -ActionRu 'Отключите IPv6 в системе или включите режим TUN в VPN' -ActionEn 'Disable IPv6 or enable TUN mode in your VPN'
        }
    }

    switch ($Net.UdpStunStatus) {
        'not_available' {
            Write-AegisBadge -Status 'ok' -Label 'UDP / WebRTC (STUN)' -Detail (Select-Text 'Прямой UDP закрыт (утечки нет)' 'Direct UDP blocked (no leak)')
        }
        'same_as_https' {
            Write-AegisBadge -Status 'ok' -Label 'UDP / WebRTC (STUN)' -Detail (Select-Text "Проходит через VPN ($($Net.UdpStunMaskedIp))" "Routed through the VPN ($($Net.UdpStunMaskedIp))")
        }
        default {
            Write-AegisBadge -Status 'warn' -Label 'UDP / WebRTC (STUN)' -Detail (
                Select-Text "Прямой UDP проходит в обход прокси ($($Net.UdpStunMaskedIp))" "Direct UDP bypasses the proxy ($($Net.UdpStunMaskedIp))"
            )
            Add-AegisAdvice `
                -ProblemRu 'Трафик UDP проходит в обход прокси' -ProblemEn 'UDP traffic bypasses the proxy' `
                -ActionRu 'Запускайте Claude Desktop через пункт [3]' -ActionEn 'Launch Claude Desktop via option [3]'
        }
    }

    switch ($Net.DnsStatus) {
        'same_country' {
            Write-AegisBadge -Status 'ok' -Label 'DNS' -Detail (Select-Text "Резолвер в стране выхода ($($Net.DnsResolverCountry) · $($Net.DnsMaskedResolver))" "Resolver in the egress country ($($Net.DnsResolverCountry) · $($Net.DnsMaskedResolver))")
        }
        'country_mismatch' {
            Write-AegisBadge -Status 'err' -Label 'DNS' -Detail (
                Select-Text "Утечка: резолвер в $($Net.DnsResolverCountry) ($($Net.DnsMaskedResolver))" "Leak: resolver in $($Net.DnsResolverCountry) ($($Net.DnsMaskedResolver))"
            )
            Add-AegisAdvice -Severity 'err' `
                -ProblemRu 'Утечка DNS' -ProblemEn 'DNS leak' `
                -ActionRu 'Включите TUN / Fake-IP или DNS-over-HTTPS в VPN' -ActionEn 'Enable TUN / Fake-IP or DNS-over-HTTPS in your VPN'
        }
        'different_country_non_blocked' {
            Write-AegisBadge -Status 'info' -Label 'DNS' -Detail (Select-Text "Глобальный резолвер ($($Net.DnsResolverCountry) · $($Net.DnsMaskedResolver))" "Global anycast resolver ($($Net.DnsResolverCountry) · $($Net.DnsMaskedResolver))")
        }
        'observed' {
            Write-AegisBadge -Status 'ok' -Label 'DNS' -Detail (Select-Text "Резолвер проверен ($($Net.DnsMaskedResolver))" "Resolver verified ($($Net.DnsMaskedResolver))")
        }
        default {
            Write-AegisBadge -Status 'muted' -Label 'DNS' -Detail (Select-Text 'Проверка резолвера недоступна' 'Resolver check unavailable')
        }
    }
}

function Show-AegisLocalAudit {
    param(
        [string]$ProjectDir = '',
        [string]$ObservedCountry = ''
    )
    Write-AegisSection (Select-Text 'Локальная среда, прокси и настройки Claude' 'Local environment, proxy & Claude settings')

    $rt = Get-AegisRuntimeProfileStatus
    $cliNow = @(Find-AegisCliTargets -Names @('claude'))
    $hasCli = ($cliNow.Count -gt 0 -or $rt.Targets.Count -gt 0)
    $rtAuditLabel = if ($hasCli) { 'Runtime Profile (CLI)' } else { 'Runtime Profile' }
    $countryInfo = if (-not [string]::IsNullOrWhiteSpace($rt.ObservedCountry)) { " · $($rt.ObservedCountry)" } else { '' }

    if (-not $rt.Active) {
        Write-AegisBadge -Status 'muted' -Label $rtAuditLabel -Detail (Select-Text 'Не включён — выберите пункт [2]' 'Off — choose option [2]')
    } elseif ($cliNow.Count -gt 0 -and $rt.Targets.Count -eq 0) {
        Write-AegisBadge -Status 'warn' -Label 'Runtime Profile (CLI)' -Detail (
            Select-Text 'Обнаружен Claude Code CLI без обёртки — повторите пункт [2]' 'Claude Code CLI found without wrapper — re-run option [2]'
        )
        Add-AegisAdvice `
            -ProblemRu 'Консольный Claude Code был установлен после включения защиты' -ProblemEn 'Claude Code CLI was installed after Runtime Guard was enabled' `
            -ActionRu 'Повторите пункт [2], чтобы добавить обёртку claude в PATH' -ActionEn 'Re-run option [2] to wrap claude in your user PATH'
    } elseif ($hasCli -and -not $rt.PathIntegrated) {
        Write-AegisBadge -Status 'warn' -Label 'Runtime Profile (CLI)' -Detail (Select-Text 'Создан, но не активен в PATH пользователя' 'Created, but not active in the user PATH')
        Add-AegisAdvice `
            -ProblemRu 'Runtime Profile создан, но не активен в PATH' -ProblemEn 'Runtime Profile exists but is not active in PATH' `
            -ActionRu 'Перезапустите терминал; если не помогло — повторите пункт [2]' -ActionEn 'Restart the terminal; if it persists, re-run option [2]'
    } elseif (-not $rt.PreflightGuard) {
        Write-AegisBadge -Status 'warn' -Label $rtAuditLabel -Detail (
            Select-Text 'Включён без Kill-Switch — повторите пункт [2], чтобы блокировать запуск без VPN' 'Active without Kill-Switch — re-run option [2] to block launches when VPN is off'
        )
        Add-AegisAdvice `
            -ProblemRu 'Профиль защиты создан в старой версии без Kill-Switch' -ProblemEn 'Runtime Profile was created without the pre-flight Kill-Switch' `
            -ActionRu 'Повторите пункт [2], чтобы добавить проверку прокси перед запуском Claude' -ActionEn 'Re-run option [2] to enable pre-launch proxy verification'
    } elseif ($hasCli) {
        Write-AegisBadge -Status 'ok' -Label 'Runtime Profile (CLI)' -Detail (
            Select-Text "Включён · Kill-Switch$countryInfo · TZ=$($rt.Timezone) · $($rt.Locale) · маршрут $(Format-AegisRouteName $rt.NetworkPolicy)" "On · Kill-Switch$countryInfo · TZ=$($rt.Timezone) · $($rt.Locale) · route $(Format-AegisRouteName $rt.NetworkPolicy)"
        )
    } else {
        Write-AegisBadge -Status 'ok' -Label 'Runtime Profile' -Detail (
            Select-Text "Включён для Desktop и браузера · Kill-Switch$countryInfo · TZ=$($rt.Timezone) · маршрут $(Format-AegisRouteName $rt.NetworkPolicy) (CLI не установлен)" "On for Desktop & browser · Kill-Switch$countryInfo · TZ=$($rt.Timezone) · route $(Format-AegisRouteName $rt.NetworkPolicy) (CLI not installed)"
        )
    }

    $desk = Find-AegisClaudeDesktop
    if ($desk.BlockedStore) {
        Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail (
            Select-Text `
                'Опасная версия из Microsoft Store (раскрывает часовой пояс Windows)' `
                'Unsafe Microsoft Store version (exposes your Windows OS timezone)'
        )
        Add-AegisAdvice -Severity 'err' `
            -ProblemRu 'Установлена опасная версия Claude Desktop из Microsoft Store (MSIX) — она раскрывает системный часовой пояс Windows' `
            -ProblemEn 'The unsafe Microsoft Store (MSIX) version of Claude Desktop is installed — it exposes your Windows timezone' `
            -ActionRu 'Выберите пункт [2] — скрипт удалит версию Store, скачает классическую версию Anthropic и установит её с защитой Aegis' `
            -ActionEn 'Choose option [2] — the script will remove the Store package, download the standard version, and protect it'
    } elseif ($desk.Installed) {
        $launcherReady = (-not [string]::IsNullOrWhiteSpace($rt.DesktopLauncher))
        $kindText = Get-AegisInstallKindText $desk.Kind
        $verText = if (-not [string]::IsNullOrWhiteSpace($desk.Version)) { " v$($desk.Version)" } else { '' }
        Write-AegisBadge -Status $(if ($launcherReady) { 'ok' } else { 'info' }) -Label 'Claude Desktop' -Detail (
            Select-Text `
                "Установлен ($kindText$verText) · защищённый запуск: $(if ($launcherReady) { 'готов' } else { 'будет создан в [2]' })" `
                "Installed ($kindText$verText) · protected launch: $(if ($launcherReady) { 'ready' } else { 'created via [2]' })"
        )
        $msixShield = Get-AegisDesktopMsixShieldStatus
        $shieldLabel = Select-Text 'Защита от Store (MSIX)' 'MSIX Store block'
        if ($msixShield.StagedMsixPresent) {
            Write-AegisBadge -Status 'warn' -Label $shieldLabel -Detail (
                Select-Text 'В %TEMP%\ClaudeModernInstaller скачан Claude.msix (риск авто-перехода в Store) — заблокируйте в [2]' 'Staged Claude.msix found in %TEMP%\ClaudeModernInstaller — block auto-Store migration via [2]'
            )
            Add-AegisAdvice `
                -ProblemRu 'Claude Desktop скачал в фоне пакет Claude.msix и готовит переход на версию Microsoft Store' `
                -ProblemEn 'Claude Desktop downloaded a staged Claude.msix package and prepared an automatic Microsoft Store migration' `
                -ActionRu 'Выполните пункт [2] — Aegis удалит Claude.msix и отключит авто-переход в Store' `
                -ActionEn 'Run option [2] — Aegis will delete Claude.msix and disable automatic Store migration'
        } elseif (-not $msixShield.Active) {
            Write-AegisBadge -Status 'warn' -Label $shieldLabel -Detail (
                Select-Text 'Автообновление в Store не заблокировано — включите защиту в [2]' 'Auto-migration to Microsoft Store is not blocked yet — enable via [2]'
            )
            Add-AegisAdvice `
                -ProblemRu 'Фоновый переход Claude Desktop на версию Microsoft Store ещё не заблокирован' `
                -ProblemEn 'Background Claude Desktop migration to Microsoft Store is not blocked yet' `
                -ActionRu 'Выполните пункт [2], чтобы закрепить классическую .exe-версию и обновлять её безопасно через Aegis' `
                -ActionEn 'Run option [2] to lock the classic .exe channel and update safely via Aegis'
        } else {
            Write-AegisBadge -Status 'ok' -Label $shieldLabel -Detail (
                Select-Text 'Активна (фоновая подмена на Microsoft Store отключена, обновления через [2])' 'Active (silent Microsoft Store replacement disabled, safe updates via [2])'
            )
        }

        if (-not [string]::IsNullOrWhiteSpace($ObservedCountry) -and $null -ne $script:LastNetworkReport -and $script:LastNetworkReport.RouteVerified) {
            $sysPxAudit = Get-AegisSystemProxy
            $relAudit = Get-AegisClassicDesktopReleaseInfo -RouteMode $script:LastNetworkReport.SelectedRoute -SysProxy $sysPxAudit -InstalledVersion $desk.Version
            if ($relAudit.Ok -and $relAudit.UpdateAvailable) {
                Write-AegisBadge -Status 'info' -Label (Select-Text 'Обновление Desktop' 'Desktop update') -Detail (
                    Select-Text "Доступна классическая сборка v$($desk.Version) → v$($relAudit.LatestVersion) (обновите безопасно в [2] без Store)" "New classic build v$($desk.Version) → v$($relAudit.LatestVersion) available (update safely via [2] without Store)"
                )
            }
        }

        $autoStart = Get-AegisClaudeAutostartStatus
        if ($autoStart.Enabled) {
            Write-AegisBadge -Status 'warn' -Label (Select-Text 'Автозагрузка Claude' 'Claude auto-start') -Detail (
                Select-Text 'Включён автозапуск с Windows (риск старта раньше VPN) — отключится в [2]' 'Enabled at Windows sign-in (risk of launching before VPN) — disabled via [2]'
            )
            Add-AegisAdvice `
                -ProblemRu 'Claude Desktop прописан в автозагрузку Windows и может запуститься раньше FlClash' `
                -ProblemEn 'Claude Desktop is set to launch at Windows startup before your VPN is active' `
                -ActionRu 'Выполните пункт [2] — утилита отключит незащищённый автозапуск с Windows' `
                -ActionEn 'Run option [2] to disable unprotected Windows startup launch'
        }
    } else {
        Write-AegisBadge -Status 'muted' -Label 'Claude Desktop' -Detail (Select-Text 'Не установлен — установите через пункт [2] (классическая версия Anthropic; новый установщик с claude.ai/download ставит версию Microsoft Store)' 'Not installed — install via option [2] (classic Anthropic build; the new claude.ai/download installer puts the Microsoft Store version)')
    }

    $nt = Get-AegisNetworkTimeStatus -ObservedCountry $ObservedCountry
    $ntpLabel = Select-Text 'Синхронизация времени' 'Time sync'
    if ($nt.NtpHealthy) {
        Write-AegisBadge -Status 'ok' -Label $ntpLabel -Detail "W32Time ($($nt.SyncType))"
    } else {
        Write-AegisBadge -Status 'warn' -Label $ntpLabel -Detail (
            Select-Text "Выключена ($($nt.SyncType)) — может нарушать работу TLS и входа" "Off ($($nt.SyncType)) — may break TLS and sign-in"
        )
        Add-AegisAdvice `
            -ProblemRu 'Синхронизация времени выключена' -ProblemEn 'Time synchronization is off' `
            -ActionRu 'Включите синхронизацию времени в настройках Windows или через пункт [2]' -ActionEn 'Enable time sync in Windows settings or via option [2]'
    }

    $tzLabel = Select-Text 'Часовой пояс ОС' 'OS timezone'
    if ($nt.SensitiveTimeZone) {
        if ($rt.Active) {
            Write-AegisBadge -Status 'info' -Label $tzLabel -Detail (
                Select-Text "$($nt.SystemTimeZone) (изолирован Runtime Profile → $($rt.Timezone))" "$($nt.SystemTimeZone) (isolated by Runtime Profile → $($rt.Timezone))"
            )
        } else {
            Write-AegisBadge -Status 'warn' -Label $tzLabel -Detail (
                Select-Text "$($nt.SystemTimeZone) — виден Node.js/Electron без Runtime Profile" "$($nt.SystemTimeZone) — visible to Node.js/Electron without Runtime Profile"
            )
            Add-AegisAdvice `
                -ProblemRu 'Часовой пояс ОС виден приложению' -ProblemEn 'The OS timezone is visible to the app' `
                -ActionRu 'Включите защиту среды [2]' -ActionEn 'Enable Runtime Guard [2]'
        }
    } else {
        Write-AegisBadge -Status 'ok' -Label $tzLabel -Detail $nt.SystemTimeZone
    }

    $hiddenProxies = @(Get-AegisHiddenProxyAudit)
    $hpLabel = Select-Text 'Скрытые прокси' 'Hidden proxies'
    if ($hiddenProxies.Count -eq 0) {
        Write-AegisBadge -Status 'ok' -Label $hpLabel -Detail (Select-Text 'Не найдены в .gitconfig, .npmrc и профилях оболочки' 'None in .gitconfig, .npmrc or shell profiles')
    } else {
        Write-AegisBadge -Status 'warn' -Label $hpLabel -Detail (
            Select-Text "Найдено записей: $($hiddenProxies.Count) (изолируются Runtime Profile)" "Found $($hiddenProxies.Count) declaration(s) (isolated by Runtime Profile)"
        )
        foreach ($hp in @($hiddenProxies | Select-Object -First 5)) {
            $locStr = if ($hp.Line -gt 0) { "$($hp.Location):$($hp.Line)" } else { $hp.Location }
            Write-AegisDetailLine "$locStr $(Get-AegisGlyph 'arrow') $($hp.Summary)"
        }
        Add-AegisAdvice `
            -ProblemRu 'Найдены прокси в .gitconfig / .npmrc' -ProblemEn 'Proxies found in .gitconfig / .npmrc' `
            -ActionRu 'Включите защиту среды [2] — она изолирует их для Claude' -ActionEn 'Enable Runtime Guard [2] to isolate them for Claude'
    }

    $portAudit = Get-AegisLocalProxyPortAudit
    $portLabel = Select-Text 'Порты прокси (TCP)' 'Local proxy ports'
    if (-not $portAudit.Exposed) {
        Write-AegisBadge -Status 'ok' -Label $portLabel -Detail (
            Select-Text 'Стандартные порты (7890, 10808, 2080) не открыты' 'Default proxy ports (7890, 10808, 2080) not listening'
        )
    } else {
        Write-AegisBadge -Status 'warn' -Label $portLabel -Detail (
            Select-Text "Открыт стандартный порт: $($portAudit.Summary) — виден при проверке TCP-портов ОС" "Default port listening: $($portAudit.Summary) — visible to OS TCP port scans"
        )
        $portProblemRu = if ($portAudit.ClashPort7890) {
            "Открыт стандартный локальный порт $($portAudit.Summary) — порт 7890 помечается проверками как маркер Clash"
        } else {
            "Открыт стандартный локальный порт прокси: $($portAudit.Summary)"
        }
        $portProblemEn = if ($portAudit.ClashPort7890) {
            "Default local port $($portAudit.Summary) is listening — port 7890 is fingerprinted as Clash"
        } else {
            "Default local proxy port is listening: $($portAudit.Summary)"
        }
        Add-AegisAdvice `
            -ProblemRu $portProblemRu -ProblemEn $portProblemEn `
            -ActionRu 'Смените порт в клиенте прокси (во FlClash: Настройки → Сеть → Порт / Mixed Port, например на 27894) и при необходимости повторите [2]' `
            -ActionEn 'Change the local port in your proxy client (in FlClash: Settings → Network → Mixed Port, e.g. to 27894) and re-run [2] if needed'
    }

    $cfgAudit = Test-AegisClaudeConfigs -ProjectDir $ProjectDir
    if ($cfgAudit.Healthy) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Настройки Claude и MCP' 'Claude & MCP settings') -Detail (
            Select-Text "Проверено файлов: $($cfgAudit.ScannedFiles.Count) · замечаний нет" "Checked $($cfgAudit.ScannedFiles.Count) file(s) · no issues"
        )
    } else {
        foreach ($iss in $cfgAudit.Issues) {
            $msgRu = [string]$iss.MessageRu
            $msgEn = [string]$iss.MessageEn
            $st = if ($iss.Severity -in @('err', 'warn', 'info')) { $iss.Severity } else { 'warn' }
            Write-AegisBadge -Status $st -Label (Select-Text 'Аудит настроек' 'Settings audit') -Detail (Select-Text $msgRu $msgEn)
            if ($st -in @('err', 'warn')) {
                Add-AegisAdvice -Severity $st -ProblemRu $msgRu -ProblemEn $msgEn `
                    -ActionRu 'Включите защиту среды [2] — она исправит настройки' -ActionEn 'Enable Runtime Guard [2] to fix the settings'
            }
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
    $netLabel = Select-Text 'Сеть Anthropic' 'Anthropic route'
    $leakLabel = Select-Text 'Утечки трафика' 'Traffic leaks'
    if ($null -ne $script:LastNetworkReport) {
        $n = $script:LastNetworkReport
        $netType = if ([string]::IsNullOrWhiteSpace($n.NetworkType)) { '' } else { ' · ' + $n.NetworkType.ToUpperInvariant() }
        $where = "$($n.CountryCode) · $(Format-AegisRouteName $n.SelectedRoute)$netType"
        if ($n.RouteVerified) {
            Write-AegisBadge -Status 'ok' -Label $netLabel -Detail (Select-Text "Доступен ($where)" "Allowed ($where)")
        } else {
            Write-AegisBadge -Status 'err' -Label $netLabel -Detail (Select-Text "Заблокирован или недоступен ($where)" "Blocked or unreachable ($where)")
        }
        $leak = ($n.IPv6Status -eq 'different_from_https' -or $n.DnsStatus -eq 'country_mismatch' -or $n.UdpStunStatus -notin @('not_available', 'same_as_https'))
        $leakText = 'IPv6: {0} · UDP: {1} · DNS: {2}' -f (Get-AegisLeakText 'ipv6' $n.IPv6Status), (Get-AegisLeakText 'udp' $n.UdpStunStatus), (Get-AegisLeakText 'dns' $n.DnsStatus)
        Write-AegisBadge -Status $(if ($leak) { 'warn' } else { 'ok' }) -Label $leakLabel -Detail $leakText
    } else {
        $pxText = if ($sysProxy.Configured) {
            Select-Text "Не проверено — выберите [1] · прокси $($sysProxy.Display)" "Not checked — choose [1] · proxy $($sysProxy.Display)"
        } else {
            Select-Text 'Не проверено — выберите [1]' 'Not checked — choose [1]'
        }
        Write-AegisBadge -Status 'info' -Label $netLabel -Detail $pxText
        Write-AegisBadge -Status 'muted' -Label $leakLabel -Detail (Select-Text 'Не проверено' 'Not checked')
    }

    $rtLabel = Select-Text 'Защита Runtime' 'Runtime Guard'
    $cliDash = @(Find-AegisCliTargets -Names @('claude'))
    $hasCliDash = ($cliDash.Count -gt 0 -or $rt.Targets.Count -gt 0)
    $lockSuffix = if (-not [string]::IsNullOrWhiteSpace($rt.ObservedCountry)) { " · $($rt.ObservedCountry)" } else { '' }
    if (-not $rt.Active) {
        Write-AegisBadge -Status 'muted' -Label $rtLabel -Detail (Select-Text 'Выключена — выберите [2]' 'Off — choose [2]')
    } elseif ($cliDash.Count -gt 0 -and $rt.Targets.Count -eq 0) {
        Write-AegisBadge -Status 'warn' -Label $rtLabel -Detail (
            Select-Text 'Найден Claude Code CLI — повторите [2] для защиты терминала' 'Claude Code CLI detected — re-run [2] to protect the terminal'
        )
    } elseif ($hasCliDash -and -not $rt.PathIntegrated) {
        Write-AegisBadge -Status 'warn' -Label $rtLabel -Detail (
            Select-Text 'Не активна в PATH — перезапустите терминал или повторите [2]' 'Not active in PATH — restart the terminal or re-run [2]'
        )
    } elseif (-not $rt.PreflightGuard) {
        Write-AegisBadge -Status 'warn' -Label $rtLabel -Detail (
            Select-Text 'Нужно обновление [2] для включения Kill-Switch' 'Re-run [2] to enable Kill-Switch'
        )
    } elseif ($hasCliDash) {
        Write-AegisBadge -Status 'ok' -Label $rtLabel -Detail (
            Select-Text "Включена (Kill-Switch$lockSuffix · TZ=$($rt.Timezone) · $(Format-AegisRouteName $rt.NetworkPolicy))" "On (Kill-Switch$lockSuffix · TZ=$($rt.Timezone) · $(Format-AegisRouteName $rt.NetworkPolicy))"
        )
    } else {
        Write-AegisBadge -Status 'ok' -Label $rtLabel -Detail (
            Select-Text "Включена · Desktop / браузер (Kill-Switch$lockSuffix · TZ=$($rt.Timezone) · $(Format-AegisRouteName $rt.NetworkPolicy))" "On · Desktop / browser (Kill-Switch$lockSuffix · TZ=$($rt.Timezone) · $(Format-AegisRouteName $rt.NetworkPolicy))"
        )
    }

    $deskDash = Find-AegisClaudeDesktop
    $msixDash = Get-AegisDesktopMsixShieldStatus
    $msixUnshielded = ($deskDash.Installed -and -not $msixDash.Active)
    $portDash = Get-AegisLocalProxyPortAudit
    $tzExposed = ($nt.SensitiveTimeZone -and -not $rt.Active)
    $envOk = ($nt.NtpHealthy -and $cfg.Healthy -and -not $tzExposed -and -not $deskDash.BlockedStore -and -not $portDash.Exposed -and -not $msixUnshielded)
    $envLabel = Select-Text 'Параметры среды' 'Environment'
    if ($envOk) {
        $tzPart = if ($nt.SensitiveTimeZone) { Select-Text 'пояс ОС изолирован' 'OS timezone isolated' } else { Select-Text "пояс ОС: $($nt.SystemTimeZone)" "OS timezone: $($nt.SystemTimeZone)" }
        Write-AegisBadge -Status 'ok' -Label $envLabel -Detail ((Select-Text 'NTP в норме · конфигурация проверена · ' 'NTP OK · configuration verified · ') + $tzPart)
    } else {
        $parts = New-Object System.Collections.Generic.List[string]
        if ($deskDash.BlockedStore) { [void]$parts.Add((Select-Text 'удалите Claude из Microsoft Store' 'uninstall Microsoft Store Claude')) }
        if ($msixDash.StagedMsixPresent) {
            [void]$parts.Add((Select-Text 'скачан Claude.msix (заблокируйте в [2])' 'staged Claude.msix (block in [2])'))
        } elseif ($msixUnshielded) {
            [void]$parts.Add((Select-Text 'авто-MSIX не заблокирован ([2])' 'auto-MSIX not blocked ([2])'))
        }
        if ($portDash.Exposed) {
            $portNums = ($portDash.PortNumbers -join ', ')
            [void]$parts.Add((Select-Text "порт прокси $portNums" "proxy port $portNums"))
        }
        if (-not $nt.NtpHealthy) { [void]$parts.Add((Select-Text 'NTP выключен' 'NTP off')) }
        if ($tzExposed) { [void]$parts.Add((Select-Text 'пояс ОС виден приложению' 'OS timezone visible to the app')) }
        if (-not $cfg.Healthy) { [void]$parts.Add((Select-Text 'есть замечания к настройкам' 'settings need attention')) }
        $envSev = if ($deskDash.BlockedStore) { 'err' } else { 'warn' }
        Write-AegisBadge -Status $envSev -Label $envLabel -Detail ($parts -join ' · ')
    }
}

function Invoke-ActionCheck {
    param([bool]$WithNetwork = $true, [bool]$AsJson = $false)
    if (-not $AsJson) {
        Write-AegisHeader -Subtitle (Select-Text 'Диагностика сети и среды' 'Network & Environment Check')
        Write-Host ''
        Reset-AegisVerdict
    }

    $netRep = $null
    if ($WithNetwork) {
        $stepCb = if ($AsJson) { $null } else { { param([string]$msg) Write-AegisStep $msg } }
        $timer = [System.Diagnostics.Stopwatch]::StartNew()
        $netRep = Invoke-AegisNetworkCheck -PreferredRoute $Route -PersistObservation $false -OnStep $stepCb
        $timer.Stop()
        $script:LastNetworkReport = $netRep
        if (-not $AsJson) {
            $secs = [Math]::Max(1, [int][Math]::Round($timer.Elapsed.TotalSeconds))
            Write-AegisNote (Select-Text "Сетевая проверка завершена за $secs с" "Network check finished in $secs s") 'ok' 'muted'
        }
    }

    if ($AsJson) {
        $obsCountry = if ($null -ne $netRep) { $netRep.CountryCode } else { '' }
        $deskJson = Find-AegisClaudeDesktop
        $payload = [ordered]@{
            version         = '2.0.0'
            runtime         = Get-AegisRuntimeProfileStatus
            desktop_version = $deskJson.Version
            msix_shield     = Get-AegisDesktopMsixShieldStatus
            system_proxy    = Get-AegisSystemProxy
            proxy_ports    = Get-AegisLocalProxyPortAudit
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
        Write-Host ''
        Write-AegisNote (Select-Text 'Сетевые проверки пропущены (добавьте -Network для проверки маршрута и утечек).' 'Network probes skipped (add -Network to check the route and leaks).')
    }

    $obsC = if ($null -ne $netRep) { $netRep.CountryCode } else { '' }
    Show-AegisLocalAudit -ProjectDir $Project -ObservedCountry $obsC
    Write-AegisVerdict
    return 0
}

function Invoke-ActionRepair {
    param(
        [bool]$InteractiveMode = $false
    )
    Write-AegisHeader -Subtitle (Select-Text 'Включение защиты среды' 'Enable Runtime Guard')
    Write-Host ''

    $stepCb = { param([string]$msg) Write-AegisStep $msg }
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
    $routeName  = Format-AegisRouteName $netRep.SelectedRoute
    $sysPxPlan  = Get-AegisSystemProxy
    $relPlan    = $null
    if ($deskInfo.Installed -and $netRep.RouteVerified) {
        $relPlan = Get-AegisClassicDesktopReleaseInfo -RouteMode $netRep.SelectedRoute -SysProxy $sysPxPlan -InstalledVersion $deskInfo.Version
    }

    Write-AegisSection (Select-Text 'План изменений' 'Planned changes')
    if ($cliTargets.Count -gt 0) {
        foreach ($t in $cliTargets) {
            Write-AegisBadge -Status 'active' -Label (Select-Text "Обёртка CLI ($($t.Name))" "CLI wrapper ($($t.Name))") -Detail "Kill-Switch · TZ=$($netRep.RecommendedTimezone) · $($netRep.RecommendedLocale) · $routeName $(Get-AegisGlyph 'arrow') $($t.Executable)"
        }
    } else {
        Write-AegisBadge -Status 'info' -Label (Select-Text 'Обёртка CLI (claude)' 'CLI wrapper (claude)') -Detail (Select-Text 'Claude Code CLI не найден в PATH — профиль и защита Desktop будут сохранены' 'Claude Code CLI not found in PATH — the profile and Desktop guard will still be saved')
    }

    if ($deskInfo.BlockedStore) {
        Write-AegisBadge -Status 'err' -Label (Select-Text 'Защита Desktop' 'Desktop guard') -Detail (
            Select-Text `
                'Обнаружена опасная версия из Microsoft Store — будет предложена замена на классическую версию Anthropic с защитой' `
                'Unsafe Microsoft Store version detected — automatic replacement with the protected classic Anthropic build is available'
        )
    } elseif ($deskInfo.Installed) {
        $verNote = if (-not [string]::IsNullOrWhiteSpace($deskInfo.Version)) { " v$($deskInfo.Version)" } else { '' }
        Write-AegisBadge -Status 'active' -Label (Select-Text 'Защита Desktop' 'Desktop guard') -Detail (
            Select-Text `
                "Защищённый запуск Claude Desktop$verNote (Kill-Switch + TZ=$($netRep.RecommendedTimezone) + блок авто-перехода в Store)" `
                "Protected Claude Desktop$verNote launch (Kill-Switch + TZ=$($netRep.RecommendedTimezone) + Microsoft Store auto-migration block)"
        )
        if ($null -ne $relPlan -and $relPlan.Ok) {
            if ($relPlan.UpdateAvailable) {
                Write-AegisBadge -Status 'warn' -Label (Select-Text 'Обновление Desktop' 'Desktop update') -Detail (
                    Select-Text "Доступна новая классическая версия v$($relPlan.InstalledVersion) → v$($relPlan.LatestVersion) (без Microsoft Store, вход сохранится)" "New classic version v$($relPlan.InstalledVersion) → v$($relPlan.LatestVersion) available (non-Store, keeps sign-in)"
                )
            } else {
                Write-AegisBadge -Status 'ok' -Label (Select-Text 'Версия Desktop' 'Desktop version') -Detail (
                    Select-Text "Установлена актуальная классическая сборка (v$($relPlan.InstalledVersion))" "Latest classic build is already installed (v$($relPlan.InstalledVersion))"
                )
            }
        }
    } else {
        Write-AegisBadge -Status 'info' -Label (Select-Text 'Защита Desktop' 'Desktop guard') -Detail (
            Select-Text `
                'Claude Desktop не установлен — можно сразу поставить классическую версию Anthropic с защитой Aegis' `
                'Claude Desktop is not installed — the classic Anthropic build can be installed with Aegis protection'
        )
    }
    if ($brInfo.Found) {
        Write-AegisBadge -Status 'active' -Label (Select-Text "Изолированный браузер ($($brInfo.Name))" "Isolated browser ($($brInfo.Name))") -Detail (
            Select-Text `
                "Отдельный профиль для claude.ai (свои cookies + TZ=$($netRep.RecommendedTimezone) + блокировка WebRTC UDP)" `
                "Separate profile for claude.ai (own cookies + TZ=$($netRep.RecommendedTimezone) + WebRTC UDP block)"
        )
    }
    if (-not $cfgAudit.Healthy) {
        $nonTelIssues = @($cfgAudit.Issues | Where-Object { $_.Code -ne 'settings.cli_telemetry_enabled' -and $_.Repairable })
        $cfgPlanDetail = if ($nonTelIssues.Count -eq 0) {
            Select-Text 'Отключить фоновую телеметрию Claude Code в ~/.claude/settings.json' 'Disable Claude Code background telemetry in ~/.claude/settings.json'
        } else {
            Select-Text 'Отключить телеметрию Claude Code, восстановить TLS и HTTPS MCP в settings.json' 'Disable Claude Code telemetry, restore TLS verification & HTTPS MCP URLs in settings.json'
        }
        Write-AegisBadge -Status 'active' -Label (Select-Text 'Исправление настроек' 'Settings repair') -Detail $cfgPlanDetail
    }

    if (-not $netRep.RouteVerified) {
        Write-Host ''
        Write-AegisNote (Select-Text 'Маршрут к api.anthropic.com сейчас заблокирован или недоступен. Проверьте VPN перед входом в аккаунт.' 'The route to api.anthropic.com is currently blocked or unreachable. Check your VPN before signing in.') 'warn' 'warn'
    }

    $makeShortcut = [bool]$DesktopShortcut
    $makeBrowserShortcut = [bool]$BrowserShortcut
    $doReplaceStore = [bool]$ReplaceStoreDesktop
    $doInstallDesktop = [bool]$InstallDesktop
    $doUpdateDesktop = [bool]$UpdateDesktop
    $fixNtp = [bool]$RepairTime

    if ($InteractiveMode -and -not $Apply) {
        $confirmed = Read-AegisConfirm `
            -PromptRu $(if ($netRep.RouteVerified) { 'Применить защиту и Kill-Switch (будет создана резервная копия)?' } else { 'Маршрут к Anthropic сейчас НЕ работает. Всё равно сохранить черновой профиль защиты?' }) `
            -PromptEn $(if ($netRep.RouteVerified) { 'Apply protection & Kill-Switch now (a backup will be created)?' } else { 'The Anthropic route is NOT working right now. Save a draft protection profile anyway?' }) `
            -DefaultYes ([bool]$netRep.RouteVerified)
        if (-not $confirmed) {
            Write-AegisLine (Select-Text '  Отменено, изменения не внесены.' '  Canceled, nothing was changed.') 'muted'
            return 0
        }
        if ($deskInfo.BlockedStore) {
            Write-Host ''
            Write-AegisNote (
                Select-Text `
                    'У вас установлена опасная версия Claude Desktop из Microsoft Store: она игнорирует подмену часового пояса и раскрывает системный пояс Windows.' `
                    'You have the unsafe Microsoft Store version of Claude Desktop installed: it bypasses timezone isolation and exposes your Windows timezone.'
            ) 'warn' 'warn'
            if ($netRep.RouteVerified) {
                $doReplaceStore = Read-AegisConfirm `
                    -PromptRu 'Удалить версию Microsoft Store, автоматически скачать официальную классическую версию Anthropic (~300 МБ) и установить сразу с защитой Aegis (настройки MCP и чаты сохранятся)?' `
                    -PromptEn 'Remove the Microsoft Store version, download the official classic Anthropic build (~300 MB), and install it with Aegis protection (MCP settings & chats kept)?' `
                    -DefaultYes $true
                if ($doReplaceStore) { $makeShortcut = $true }
            } else {
                $rmOnly = Read-AegisConfirm `
                    -PromptRu 'Прокси сейчас недоступен для скачивания установщика. Удалить опасный пакет Microsoft Store сейчас (затем включите FlClash и повторите [2])?' `
                    -PromptEn 'Proxy is currently unreachable for downloading. Remove the unsafe Microsoft Store package now (then enable FlClash and re-run [2])?' `
                    -DefaultYes $true
                if ($rmOnly) {
                    [void](Export-AegisMsixSafeData)
                    $rmRes = Remove-AegisMsixClaudePackages
                    if ($rmRes.Ok) {
                        Write-AegisBadge -Status 'ok' -Label 'Microsoft Store' -Detail (Select-Text 'Опасный пакет удалён' 'Unsafe Store package removed')
                        $deskInfo = Find-AegisClaudeDesktop
                    }
                }
            }
        }
        if (-not $doReplaceStore -and -not $deskInfo.Installed -and -not $deskInfo.BlockedStore -and $netRep.RouteVerified -and -not $doInstallDesktop) {
            $doInstallDesktop = Read-AegisConfirm `
                -PromptRu 'Установить Claude Desktop? Будет скачана официальная классическая версия Anthropic (~300 МБ) и установлена сразу с защитой Aegis' `
                -PromptEn 'Install Claude Desktop? The official classic Anthropic build (~300 MB) will be downloaded and installed with Aegis protection' `
                -DefaultYes $false
        }
        if ($doInstallDesktop) { $makeShortcut = $true }
        if (-not $doReplaceStore -and $deskInfo.Installed -and $null -ne $relPlan -and $relPlan.Ok -and $relPlan.UpdateAvailable -and -not $doUpdateDesktop) {
            $doUpdateDesktop = Read-AegisConfirm `
                -PromptRu "Обновить классический Claude Desktop (v$($relPlan.InstalledVersion) → v$($relPlan.LatestVersion)) через прокси без Microsoft Store (вход и чаты сохранятся)?" `
                -PromptEn "Update classic Claude Desktop (v$($relPlan.InstalledVersion) → v$($relPlan.LatestVersion)) via proxy without Microsoft Store (sign-in & chats kept)?" `
                -DefaultYes $true
        }
        if (-not $doReplaceStore -and $deskInfo.Installed -and -not $makeShortcut) {
            $makeShortcut = Read-AegisConfirm `
                -PromptRu 'Создать защищённый ярлык «Claude (Aegis Protected)» на Рабочем столе (обычный незащищённый ярлык будет убран)?' `
                -PromptEn 'Create the protected "Claude (Aegis Protected)" shortcut on the Desktop (replaces the plain shortcut)?' `
                -DefaultYes $true
        }
        if ($brInfo.Found -and -not $makeBrowserShortcut) {
            $makeBrowserShortcut = Read-AegisConfirm `
                -PromptRu "Создать ярлык «Claude Web (Aegis Browser)» ($($brInfo.Name)) для входа в claude.ai?" `
                -PromptEn "Create a ""Claude Web (Aegis Browser)"" ($($brInfo.Name)) shortcut for claude.ai?" `
                -DefaultYes $true
        }
        if (-not $ntStatus.NtpHealthy -and -not $ntStatus.PolicyBlocked) {
            $fixNtp = Read-AegisConfirm `
                -PromptRu 'Включить синхронизацию времени Windows (потребуется подтверждение администратора)?' `
                -PromptEn 'Enable Windows time sync (requires an Administrator prompt)?' `
                -DefaultYes $false
        }
    } elseif (-not $Apply) {
        Write-Host ''
        Write-AegisNote (Select-Text 'Режим просмотра: ничего не изменено. Добавьте -Apply, чтобы применить.' 'Preview mode: nothing changed. Add -Apply to commit the changes.') 'info' 'info'
        return 0
    }

    # Transactional execution
    $sysPxNow = Get-AegisSystemProxy
    if ($doReplaceStore -and $deskInfo.BlockedStore -and $netRep.RouteVerified) {
        Write-AegisSection (Select-Text 'Замена версии Microsoft Store на классическую версию Anthropic' 'Replacing the Microsoft Store version with the classic Anthropic build')
        $migRes = Invoke-AegisStoreToWebMigration -RouteMode $netRep.SelectedRoute -SysProxy $sysPxNow -OnStep $stepCb
        if ($migRes.Ok) {
            Write-AegisBadge -Status 'ok' -Label 'Claude Desktop' -Detail (
                Select-Text "Классическая версия установлена и очищена от незащищённого автостарта ($($migRes.ExePath))" "Classic build installed & hardened ($($migRes.ExePath))"
            )
            $makeShortcut = $true
        } else {
            Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail $migRes.Error
        }
    }

    if ($doInstallDesktop -and -not $deskInfo.Installed -and -not $deskInfo.BlockedStore -and $netRep.RouteVerified) {
        Write-AegisSection (Select-Text 'Установка Claude Desktop с защитой Aegis' 'Installing Claude Desktop with Aegis protection')
        $instRes = Install-AegisStandardClaudeDesktop -RouteMode $netRep.SelectedRoute -SysProxy $sysPxNow -OnStep $stepCb
        if ($instRes.Ok) {
            Write-AegisBadge -Status 'ok' -Label 'Claude Desktop' -Detail (
                Select-Text "Классическая версия установлена без незащищённого первого запуска ($($instRes.ExePath))" "Classic build installed without an unprotected first run ($($instRes.ExePath))"
            )
            $makeShortcut = $true
        } else {
            Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail $instRes.Error
        }
    }

    if ($doUpdateDesktop -and $deskInfo.Installed -and $netRep.RouteVerified -and $null -ne $relPlan -and $relPlan.Ok -and $relPlan.UpdateAvailable) {
        Write-AegisSection (Select-Text 'Безопасное обновление классического Claude Desktop (без Microsoft Store)' 'Updating classic Claude Desktop safely (non-Store)')
        $updRes = Update-AegisClassicClaudeDesktop -RouteMode $netRep.SelectedRoute -SysProxy $sysPxNow -ReleaseInfo $relPlan -OnStep $stepCb
        if ($updRes.Ok) {
            Write-AegisBadge -Status 'ok' -Label 'Claude Desktop' -Detail (
                Select-Text "Обновлён до классической версии v$($updRes.Version) с сохранением входа ($($updRes.ExePath))" "Updated to classic v$($updRes.Version) with sign-in preserved ($($updRes.ExePath))"
            )
        } else {
            Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail $updRes.Error
        }
    }

    $session = New-AegisBackupSession -Reason 'runtime-guard'
    $quickTrace = Invoke-AegisCloudflareTrace -RouteMode $netRep.SelectedRoute -SysProxy $sysPxNow
    if ($quickTrace.Ok) {
        [void](Get-AegisIPStability -RawIP $quickTrace.Ip -CountryCode $quickTrace.Loc -PersistObservation $true)
    }

    $rtResult = Install-AegisRuntimeProfile -NetworkReport $netRep -BackupSession $session -CreateDesktopShortcut $makeShortcut -CreateBrowserShortcut $makeBrowserShortcut
    $repairedConfigs = @(Repair-AegisClaudeConfigs -BackupSession $session -ProjectDir $Project)

    if ($fixNtp) {
        $ntpRes = Repair-AegisNetworkTime -BackupSession $session -NoElevationPrompt:($Apply -and $Force)
        if ($ntpRes.Ok) {
            Write-AegisBadge -Status 'ok' -Label (Select-Text 'Синхронизация времени' 'Time sync') -Detail (Select-Text 'Включена' 'Enabled')
        }
    }

    $manifestFile = Complete-AegisBackupSession -Session $session

    Write-AegisSection (Select-Text 'Готово' 'Done')
    Write-AegisBadge -Status 'ok' -Label (Select-Text 'Резервная копия' 'Backup') -Detail $session.Id
    Write-AegisBadge -Status 'ok' -Label 'Runtime Profile' -Detail "$($rtResult.ProfilePath) (TZ=$($rtResult.Timezone), $(Format-AegisRouteName $rtResult.NetworkPolicy))"
    if ($rtResult.PathUpdated) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'PATH пользователя' 'User PATH') -Detail (Select-Text 'Обновлён (перезапустите открытые терминалы)' 'Updated (reopen existing terminals)')
    }
    if (-not [string]::IsNullOrWhiteSpace($rtResult.DesktopShortcut)) {
        $replacedNote = if ($rtResult.PlainShortcutRemoved) { Select-Text ' (незащищённый ярлык Claude убран)' ' (unprotected Claude shortcut removed)' } else { '' }
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Ярлык Desktop' 'Desktop shortcut') -Detail ($rtResult.DesktopShortcut + $replacedNote)
    }
    if ($rtResult.AutostartDisabled) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Автозапуск с ОС' 'OS auto-start') -Detail (Select-Text 'Отключён для Claude Desktop (защита от старта раньше VPN)' 'Disabled for Claude Desktop (prevents launching before VPN)')
    }
    if ($rtResult.DesktopInstalled) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Защита от Store (MSIX)' 'MSIX Store block') -Detail (Select-Text 'Фоновый переход на Microsoft Store заблокирован · обновление классического .exe доступно через [2]' 'Silent Microsoft Store migration blocked · safe classic .exe updates available via [2]')
    }
    if (-not [string]::IsNullOrWhiteSpace($rtResult.BrowserShortcut)) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Ярлык браузера' 'Browser shortcut') -Detail ("$($rtResult.BrowserShortcut) (TZ=$($rtResult.Timezone), $($rtResult.BrowserLang))")
    }
    if ($repairedConfigs.Count -gt 0) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Исправлены настройки' 'Settings repaired') -Detail ($repairedConfigs -join ', ')
    }
    return 0
}

function Invoke-ActionRestore {
    param(
        [string]$TargetId = 'latest',
        [bool]$InteractiveMode = $false
    )
    Write-AegisHeader -Subtitle (Select-Text 'Восстановление из резервной копии' 'Restore from Backup')
    Write-Host ''

    $backups = @(Get-AegisBackups)
    if ($backups.Count -eq 0) {
        Write-AegisBadge -Status 'info' -Label (Select-Text 'Резервные копии' 'Backups') -Detail (Select-Text 'Резервных копий пока нет — они создаются при включении защиты [2]' 'No backups yet — they are created when you enable protection [2]')
        return 0
    }

    $chosenId = $TargetId
    if ($InteractiveMode -and ($TargetId -eq 'latest' -or [string]::IsNullOrWhiteSpace($TargetId))) {
        Write-AegisSection (Select-Text 'Доступные резервные копии' 'Available backups')
        $maxShow = [Math]::Min(9, $backups.Count)
        for ($i = 0; $i -lt $maxShow; $i++) {
            $b = $backups[$i]
            $entries = @(Get-AegisProp $b.Manifest 'entries' @())
            $files = Format-AegisCount $entries.Count 'файл' 'файла' 'файлов' 'file' 'files'
            $latest = if ($i -eq 0) { Select-Text ' · последняя' ' · latest' } else { '' }
            $line = "  [$($i + 1)] $(Format-AegisLocalTime $b.CreatedAt) · $(Get-AegisBackupReasonText $b.Reason) · $files$latest"
            Write-AegisLine $line $(if ($i -eq 0) { 'accentB' } else { 'default' })
        }
        if ($backups.Count -gt $maxShow) {
            Write-AegisLine (Select-Text "      … и ещё $($backups.Count - $maxShow) (используйте -Restore <ID>)" "      … and $($backups.Count - $maxShow) more (use -Restore <ID>)") 'muted'
        }
        $idx = Read-AegisIndex -Count $backups.Count -Default 0
        if ($idx -lt 0) {
            Write-AegisLine (Select-Text '  Отменено, изменения не внесены.' '  Canceled, nothing was changed.') 'muted'
            return 0
        }
        $chosenId = $backups[$idx].Id
    }

    $preview = Restore-AegisBackup -BackupId $chosenId -Force:$Force
    if (-not $preview.Ok) {
        Write-AegisBadge -Status 'err' -Label (Select-Text 'Проверка копии' 'Backup check') -Detail (Format-AegisRestoreError $preview.Error)
        return 2
    }

    Write-Host ''
    Write-AegisBadge -Status 'info' -Label (Select-Text 'Резервная копия' 'Backup') -Detail "$(Format-AegisLocalTime $preview.Target.CreatedAt) · $(Get-AegisBackupReasonText $preview.Target.Reason) · $($preview.Target.Id)"
    foreach ($f in $preview.RestoredFiles) {
        Write-AegisDetailLine ((Select-Text 'Файл: ' 'File: ') + $f)
    }
    foreach ($s in $preview.RestoredStates) {
        Write-AegisDetailLine ((Select-Text 'Состояние: ' 'State: ') + $s)
    }

    $doApply = [bool]$Apply
    if ($InteractiveMode -and -not $Apply) {
        $doApply = Read-AegisConfirm `
            -PromptRu 'Восстановить эти файлы и PATH пользователя из выбранной копии?' `
            -PromptEn 'Restore these files and the user PATH from this backup?' `
            -DefaultYes $false
    }

    if (-not $doApply) {
        Write-AegisLine (Select-Text '  Восстановление не выполнено (режим просмотра).' '  Restore not applied (preview mode).') 'muted'
        return 0
    }

    $res = Restore-AegisBackup -BackupId $chosenId -Apply -Force:$Force
    if ($res.Ok) {
        Write-AegisBadge -Status 'ok' -Label (Select-Text 'Восстановление' 'Restore') -Detail (Select-Text 'Исходное состояние успешно восстановлено.' 'The original state was restored successfully.')
        return 0
    }
    Write-AegisBadge -Status 'err' -Label (Select-Text 'Восстановление' 'Restore') -Detail (Format-AegisRestoreError $res.Error)
    return 2
}

function Invoke-ActionResetIdentity {
    param([bool]$FromMenu = $false)
    $resetScript = Join-Path $PSScriptRoot 'Reset-ClaudeIdentity.ps1'
    if (-not (Test-Path -LiteralPath $resetScript -PathType Leaf)) {
        Write-AegisBadge -Status 'err' -Label (Select-Text 'Сброс идентификаторов' 'Identifier reset') -Detail ((Select-Text 'Не найден файл ' 'Missing file ') + $resetScript)
        $global:LASTEXITCODE = 1
        return
    }
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $childArgs = New-Object System.Collections.Generic.List[string]
    [void]$childArgs.Add('-NoProfile')
    [void]$childArgs.Add('-ExecutionPolicy')
    [void]$childArgs.Add('Bypass')
    [void]$childArgs.Add('-File')
    [void]$childArgs.Add($resetScript)
    [void]$childArgs.Add('-Lang')
    [void]$childArgs.Add((Get-AegisLang))
    if ($Apply) { [void]$childArgs.Add('-Apply') }
    if ($Force) { [void]$childArgs.Add('-Force') }

    $prevFlag = $env:AEGIS_FROM_MENU
    if ($FromMenu) { $env:AEGIS_FROM_MENU = '1' }
    try {
        # Call directly without wrapping in [void](...) or pipeline assignment so PowerShell
        # never redirects/swallows the child process's console output or disables its colors.
        & $psExe @childArgs
    } finally {
        $env:AEGIS_FROM_MENU = $prevFlag
    }
}

function Invoke-ActionLaunchDesktop {
    Write-AegisHeader -Subtitle (Select-Text 'Защищённый запуск Claude Desktop' 'Protected Claude Desktop Launch')
    Write-Host ''
    $deskCheck = Find-AegisClaudeDesktop
    if ($deskCheck.BlockedStore) {
        Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail (
            Select-Text `
                'Обнаружена опасная версия из Microsoft Store (она не изолирует часовой пояс Windows)' `
                'Unsafe Microsoft Store version detected (it cannot isolate your Windows timezone)'
        )
        Write-Host ''
        Write-AegisNote (
            Select-Text `
                'В Windows приложения из Microsoft Store (MSIX) запускаются через системный активатор и всегда раскрывают реальный часовой пояс ОС.' `
                'On Windows, Microsoft Store (MSIX) apps activate via the OS broker and always expose the real system timezone.'
        ) 'warn' 'warn'
        if ((Test-InteractiveConsole) -and -not $LaunchDesktop) {
            $replaceNow = Read-AegisConfirm `
                -PromptRu 'Удалить версию Microsoft Store, автоматически скачать официальную классическую версию Anthropic (~300 МБ) и установить сразу с защитой Aegis (настройки MCP и чаты сохранятся)?' `
                -PromptEn 'Remove the Microsoft Store version, automatically download the official classic Anthropic build (~300 MB), and install it with Aegis protection (MCP settings & chats kept)?' `
                -DefaultYes $true
            if ($replaceNow) {
                Write-Host ''
                $stepCb = { param([string]$msg) Write-AegisStep $msg }
                & $stepCb (Select-Text 'Проверка безопасности прокси и региона перед скачиванием…' 'Verifying proxy and region safety before download…')
                # Check proxy via neutral Claude Web app name so MSIX check doesn't short-circuit preflight before removal
                $pfBefore = Invoke-AegisLaunchPreflight -Mode 'cli' -App 'Claude Web'
                if (-not $pfBefore.Allowed) {
                    Write-AegisBadge -Status 'err' -Label 'Kill-Switch' -Detail (
                        Select-Text 'Невозможно безопасно скачать установщик: прокси выключен или маршрут небезопасен' 'Cannot download installer safely: proxy is off or route is unsafe'
                    )
                    if (-not [string]::IsNullOrWhiteSpace($pfBefore.Message)) {
                        foreach ($ln in ($pfBefore.Message -split "`r?`n")) {
                            if (-not [string]::IsNullOrWhiteSpace($ln)) { Write-AegisLine ('  ' + $ln.Trim()) 'warn' }
                        }
                    }
                    return 78
                }

                $rtStat = Get-AegisRuntimeProfileStatus
                $sysPx = Get-AegisSystemProxy
                $routePol = if ($rtStat.NetworkPolicy -in @('system', 'direct')) { $rtStat.NetworkPolicy } elseif ($sysPx.Configured) { 'system' } else { 'direct' }
                $migOut = Invoke-AegisStoreToWebMigration -RouteMode $routePol -SysProxy $sysPx -OnStep $stepCb
                if (-not $migOut.Ok) {
                    Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail $migOut.Error
                    return 78
                }
                Write-AegisBadge -Status 'ok' -Label 'Claude Desktop' -Detail (
                    Select-Text "Классическая версия установлена и защищена ($($migOut.ExePath))" "Classic build installed & protected ($($migOut.ExePath))"
                )

                # Ensure protected Desktop shortcut is created and plain shortcut removed
                $netNow = Invoke-AegisNetworkCheck -PreferredRoute $Route -PersistObservation $true -OnStep $null
                $sess = New-AegisBackupSession -Reason 'runtime-guard'
                [void](Install-AegisRuntimeProfile -NetworkReport $netNow -BackupSession $sess -CreateDesktopShortcut $true -CreateBrowserShortcut $false)
                [void](Complete-AegisBackupSession -Session $sess)
            } else {
                return 78
            }
        } else {
            Write-AegisNote (
                Select-Text 'Запустите Aegis-Claude.bat → пункт [2], чтобы автоматически заменить версию Microsoft Store на классическую версию Anthropic с защитой.' 'Run Aegis-Claude.bat → option [2] to automatically replace the Microsoft Store version with the protected classic Anthropic build.'
            ) 'info' 'info'
            return 78
        }
    }

    Write-AegisStep (Select-Text 'Проверка прокси, региона выхода и отсутствия утечек IPv6…' 'Checking proxy, exit country, and IPv6 leak safety…')
    $deskNow = Find-AegisClaudeDesktop
    if (-not $deskNow.Installed -and -not $deskNow.BlockedStore -and (Test-InteractiveConsole) -and -not $LaunchDesktop) {
        Write-AegisNote (
            Select-Text `
                'Claude Desktop не установлен. Не скачивайте его с claude.ai/download: новый установщик ставит версию Microsoft Store, которая не изолирует часовой пояс.' `
                'Claude Desktop is not installed. Do not download it from claude.ai/download: the new installer puts the Microsoft Store version, which cannot isolate the timezone.'
        ) 'info' 'info'
        $installNow = Read-AegisConfirm `
            -PromptRu 'Скачать официальную классическую версию Anthropic (~300 МБ) и установить сразу с защитой Aegis?' `
            -PromptEn 'Download the official classic Anthropic build (~300 MB) and install it with Aegis protection?' `
            -DefaultYes $true
        if (-not $installNow) { return 1 }
        $pfInst = Invoke-AegisLaunchPreflight -Mode 'cli' -App 'Claude Web'
        if (-not $pfInst.Allowed) {
            Write-AegisBadge -Status 'err' -Label 'Kill-Switch' -Detail (
                Select-Text 'Невозможно безопасно скачать установщик: прокси выключен или маршрут небезопасен' 'Cannot download installer safely: proxy is off or route is unsafe'
            )
            if (-not [string]::IsNullOrWhiteSpace($pfInst.Message)) {
                foreach ($ln in ($pfInst.Message -split "`r?`n")) {
                    if (-not [string]::IsNullOrWhiteSpace($ln)) { Write-AegisLine ('  ' + $ln.Trim()) 'warn' }
                }
            }
            return 78
        }
        $rtNow = Get-AegisRuntimeProfileStatus
        $pxNow = Get-AegisSystemProxy
        $polInst = if ($rtNow.NetworkPolicy -in @('system', 'direct')) { $rtNow.NetworkPolicy } elseif ($pxNow.Configured) { 'system' } else { 'direct' }
        $instOut = Install-AegisStandardClaudeDesktop -RouteMode $polInst -SysProxy $pxNow -OnStep { param([string]$msg) Write-AegisStep $msg }
        if (-not $instOut.Ok) {
            Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail $instOut.Error
            return 1
        }
        Write-AegisBadge -Status 'ok' -Label 'Claude Desktop' -Detail (
            Select-Text "Классическая версия установлена ($($instOut.ExePath))" "Classic build installed ($($instOut.ExePath))"
        )
        $netInst = Invoke-AegisNetworkCheck -PreferredRoute $Route -PersistObservation $true -OnStep $null
        $sessInst = New-AegisBackupSession -Reason 'runtime-guard'
        [void](Install-AegisRuntimeProfile -NetworkReport $netInst -BackupSession $sessInst -CreateDesktopShortcut $true -CreateBrowserShortcut $false)
        [void](Complete-AegisBackupSession -Session $sessInst)
    }
    $res = Start-AegisProtectedDesktop
    if ($res.Ok) {
        Write-AegisBadge -Status 'ok' -Label 'Claude Desktop' -Detail (
            Select-Text `
                "Маршрут проверен · запущен с изоляцией часового пояса и защитой WebRTC UDP ($($res.Path))" `
                "Route verified · launched with timezone isolation and WebRTC UDP guard ($($res.Path))"
        )
        return 0
    }
    if ($res.Blocked) {
        Write-AegisBadge -Status 'err' -Label 'Kill-Switch' -Detail (
            Select-Text 'Запуск Claude Desktop остановлен для защиты от утечки IP' 'Claude Desktop launch stopped to prevent an IP leak'
        )
        if (-not [string]::IsNullOrWhiteSpace($res.Message)) {
            foreach ($ln in ($res.Message -split "`r?`n")) {
                if (-not [string]::IsNullOrWhiteSpace($ln)) {
                    Write-AegisLine ('  ' + $ln.Trim()) 'warn'
                }
            }
        }
        return 78
    }
    Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail (
        Select-Text 'Claude Desktop не найден на этом компьютере — установите его через пункт [2] или [3].' 'Claude Desktop is not installed on this PC — install it via option [2] or [3].'
    )
    return 1
}

function Invoke-ActionLaunchBrowser {
    Write-AegisHeader -Subtitle (Select-Text 'Изолированный браузер для Claude' 'Isolated Browser for Claude')
    Write-Host ''
    Write-AegisStep (Select-Text 'Проверка прокси, региона выхода и отсутствия утечек IPv6…' 'Checking proxy, exit country, and IPv6 leak safety…')
    $res = Start-AegisProtectedBrowser -Url $BrowserUrl
    if ($res.Ok) {
        Write-AegisBadge -Status 'ok' -Label "Aegis Browser ($($res.Browser))" -Detail (
            Select-Text `
                "Маршрут проверен · отдельные cookies · TZ=$($res.Timezone) · язык $($res.BrowserLang) · защита WebRTC UDP" `
                "Route verified · separate cookies · TZ=$($res.Timezone) · lang $($res.BrowserLang) · WebRTC UDP guard"
        )
        if ($res.PSObject.Properties['NeedsRestartForWebRtc'] -and $res.NeedsRestartForWebRtc) {
            Write-Host ''
            Write-AegisNote (
                Select-Text `
                    'Внимание: окно Aegis Browser уже было открыто до обновления политики WebRTC. Полностью закройте это окно браузера и откройте [4] ещё раз, чтобы включилась защита WebRTC в Preferences.' `
                    'Note: an Aegis Browser window from before the WebRTC policy update was already open. Close all tabs of that Aegis Browser window and run [4] once more so the updated WebRTC Preferences policy takes effect.'
            ) 'warn' 'warn'
        }
        Write-Host ''
        Write-AegisNote (
            Select-Text `
                'Сначала откроется проверка https://check.aigis.help/ — убедитесь, что замечаний нет, затем перейдите на claude.ai в этом же окне. Сюда же вставляйте ссылки OAuth из приложения Claude. Cookies этого окна сохраняются между запусками и обновлениями Aegis; очищаются только при сбросе идентификаторов [5].' `
                'The https://check.aigis.help/ checker opens first: make sure it shows no issues, then go to claude.ai in the same window. Paste OAuth links from the Claude app here as well. Cookies in this window persist across launches and Aegis updates; only Reset [5] wipes them.'
        )
        return 0
    }
    if ($res.Blocked) {
        Write-AegisBadge -Status 'err' -Label 'Kill-Switch' -Detail (
            Select-Text 'Запуск браузера остановлен для защиты от утечки IP' 'Browser launch stopped to prevent an IP leak'
        )
        if (-not [string]::IsNullOrWhiteSpace($res.Message)) {
            foreach ($ln in ($res.Message -split "`r?`n")) {
                if (-not [string]::IsNullOrWhiteSpace($ln)) {
                    Write-AegisLine ('  ' + $ln.Trim()) 'warn'
                }
            }
        }
        return 78
    }
    Write-AegisBadge -Status 'err' -Label 'Aegis Browser' -Detail (
        Select-Text 'Не найден Chrome, Edge, Brave, Vivaldi или Яндекс.Браузер.' 'No Chromium-based browser found (Chrome, Edge, Brave, Vivaldi, Yandex).'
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
    Invoke-ActionResetIdentity
    exit $(if ($null -ne $LASTEXITCODE) { [int]$LASTEXITCODE } else { 0 })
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

function Get-AegisMenuItems {
    return @(
        [PSCustomObject]@{
            Id    = 'check'
            Key   = '1'
            Label = (Select-Text 'Полная диагностика сети, утечек и среды' 'Full network, leak & environment check')
            Hint  = (Select-Text 'Проверяет маршрут к Anthropic, IPv6, UDP STUN, DNS, ASN и конфигурацию без изменений в системе' 'Checks the Anthropic route, IPv6, UDP STUN, DNS, ASN and configs without changing anything')
        },
        [PSCustomObject]@{
            Id    = 'repair'
            Key   = '2'
            Label = (Select-Text 'Включить защиту среды и создать ярлыки (Runtime Guard)' 'Enable Runtime Guard & create shortcuts')
            Hint  = (Select-Text 'Включает Kill-Switch против запуска без VPN, изолирует TZ/прокси и создаёт ярлыки Desktop и браузера' 'Enables Kill-Switch against unproxied launches, isolates TZ/proxy, and creates Desktop & browser shortcuts')
        },
        [PSCustomObject]@{
            Id    = 'desktop'
            Key   = '3'
            Label = (Select-Text 'Запустить Claude Desktop в защищённом режиме' 'Launch Claude Desktop in protected mode')
            Hint  = (Select-Text 'Проверяет прокси перед стартом + часовой пояс региона VPN и блокировка утечки WebRTC UDP' 'Verifies proxy before launch + VPN-matched timezone and WebRTC UDP leak block')
        },
        [PSCustomObject]@{
            Id    = 'browser'
            Key   = '4'
            Label = (Select-Text 'Открыть изолированный браузер для claude.ai' 'Open isolated browser for claude.ai')
            Hint  = (Select-Text 'Проверяет прокси перед стартом + отдельный профиль без cookies личного браузера (очищается в [5])' 'Verifies proxy before launch + separate profile without personal browser cookies (wiped in [5])')
        },
        [PSCustomObject]@{
            Id    = 'reset'
            Key   = '5'
            Label = (Select-Text 'Сбросить локальные идентификаторы Claude' 'Reset local Claude identifiers')
            Hint  = (Select-Text 'Удаляет machineID, ant-did, соли, профиль браузера Aegis и изолирует прошлые сессии проектов в архив (MEMORY.md сохраняется)' 'Removes machineID, ant-did, salts & Aegis browser profile, and archives old project sessions (MEMORY.md stays)')
        },
        [PSCustomObject]@{
            Id    = 'restore'
            Key   = '6'
            Label = (Select-Text 'Восстановить из резервной копии (Restore)' 'Restore from backup')
            Hint  = (Select-Text 'Возвращает исходный PATH и файлы настроек с проверкой SHA-256' 'Restores the original PATH and config files (SHA-256 verified)')
        },
        [PSCustomObject]@{
            Id    = 'quit'
            Key   = '7'
            Label = (Select-Text 'Выход' 'Exit')
            Hint  = ''
        }
    )
}

$currentIndex = 0
while ($true) {
    $menuItems = Get-AegisMenuItems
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
            Invoke-ActionResetIdentity -FromMenu $true
            Wait-AegisKey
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
