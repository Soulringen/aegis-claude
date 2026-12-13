#Requires -Version 5.1
Set-StrictMode -Version 2.0

$script:AegisBlockedCountries = @('RU', 'BY', 'CN', 'IR', 'KP', 'SY', 'CU')

function Test-AegisBlockedCountry {
    param([string]$CountryCode)
    if ([string]::IsNullOrWhiteSpace($CountryCode)) { return $false }
    return ($script:AegisBlockedCountries -contains $CountryCode.Trim().ToUpperInvariant())
}

function Get-AegisStandalonePreflightScript {
    # Self-contained, fast-loading PowerShell 5.1 pre-flight guard saved to ~/.aegis-claude/runtime/Preflight.ps1.
    # Runs BEFORE claude CLI, Claude Desktop, or Aegis Browser starts so no OAuth token or cookie ever leaves
    # over a home IP, wrong VPN country, IPv6 leak, dead proxy, or HTTP 403-blocked subnet.
    return @'
#Requires -Version 5.1
# aegis-preflight-guard-v1
param(
    [ValidateSet('cli', 'gui')]
    [string]$Mode = 'cli',
    [string]$App = 'Claude',
    [string]$MockTraceV4 = '',
    [string]$MockTraceV6 = '',
    [int]$MockAnthropicCode = -1,
    [switch]$MockMsixInstalled
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$BlockedCountries = @('RU', 'BY', 'CN', 'IR', 'KP', 'SY', 'CU')

function Get-JsonProp {
    param($Obj, [string]$Name, $Default = $null)
    if ($null -eq $Obj) { return $Default }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name) -and $null -ne $Obj[$Name]) { return $Obj[$Name] }
        return $Default
    }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -ne $p -and $null -ne $p.Value) { return $p.Value }
    return $Default
}

function Read-SmallJson {
    param([string]$Path)
    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
        $fi = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $null }
        if ($fi.Length -le 0 -or $fi.Length -gt 262144) { return $null }
        $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
        return ($raw | ConvertFrom-Json -ErrorAction Stop)
    } catch {
        return $null
    }
}

$aegisHome = if (-not [string]::IsNullOrWhiteSpace($env:AEGIS_CLAUDE_HOME)) {
    [System.IO.Path]::GetFullPath($env:AEGIS_CLAUDE_HOME).TrimEnd('\')
} else {
    Join-Path $env:LOCALAPPDATA 'AegisClaude'
}

$uiLang = 'en'
try {
    $uiData = Read-SmallJson -Path (Join-Path $aegisHome 'state\ui.json')
    $savedLang = ([string](Get-JsonProp $uiData 'lang' '')).ToLowerInvariant()
    if ($savedLang -in @('ru', 'en')) {
        $uiLang = $savedLang
    } elseif ([System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -in @('ru', 'uk', 'be', 'kk')) {
        $uiLang = 'ru'
    }
} catch {}

function Tr {
    param([string]$Ru, [string]$En)
    if ($uiLang -eq 'ru') { return $Ru }
    return $En
}

function Test-ClaudeDesktopRunning {
    try {
        $procs = @(Get-Process -Name 'claude' -ErrorAction SilentlyContinue)
        foreach ($pr in $procs) {
            try {
                $mp = [string]$pr.MainModule.FileName
                if ($mp -like '*AnthropicClaude*' -or $mp -like '*WindowsApps\*Claude*') { return $true }
            } catch {
                return $true
            }
        }
    } catch {}
    return $false
}

function Show-BlockAndExit {
    param(
        [string]$ReasonRu,
        [string]$ReasonEn,
        [string]$ActionRu,
        [string]$ActionEn
    )
    $reason = Tr $ReasonRu $ReasonEn
    $action = Tr $ActionRu $ActionEn
    $trayWarn = ''
    if (Test-ClaudeDesktopRunning) {
        $trayWarn = Tr `
            'Внимание: процесс Claude Desktop сейчас запущен в фоне — сразу закройте его в системном трее!' `
            'Warning: Claude Desktop is currently running in the background — quit it from the system tray immediately!'
    }

    if ($Mode -eq 'gui') {
        try {
            if (-not ('AegisPreflightWin32.MsgBox' -as [type])) {
                $sig = "[DllImport(""user32.dll"", CharSet = CharSet.Unicode, SetLastError = true)] public static extern int MessageBoxW(IntPtr hWnd, string text, string caption, uint type);"
                Add-Type -Namespace AegisPreflightWin32 -Name MsgBox -MemberDefinition $sig -ErrorAction Stop
            }
            $title = Tr "Aegis Claude — Запуск $App заблокирован" "Aegis Claude — $App Launch Blocked"
            $body = $reason + "`r`n`r`n" + (Tr 'Что сделать: ' 'Action: ') + $action
            if (-not [string]::IsNullOrWhiteSpace($trayWarn)) {
                $body += "`r`n`r`n" + $trayWarn
            }
            # 0x00000010 (MB_ICONERROR) | 0x00010000 (MB_SETFOREGROUND) | 0x00040000 (MB_TOPMOST)
            [void][AegisPreflightWin32.MsgBox]::MessageBoxW([IntPtr]::Zero, $body, $title, 0x00050010)
        } catch {
            try {
                Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
                [void][System.Windows.Forms.MessageBox]::Show($reason + "`r`n`r`n" + $action, "Aegis Claude", 'OK', 'Error')
            } catch {}
        }
    } else {
        try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
        $hdr = Tr "[ОШИБКА] Запуск $App остановлен защитой Aegis (Kill-Switch)" "[ERROR] $App launch blocked by Aegis Kill-Switch"
        $lblWhy = Tr '         Причина:     ' '        Reason:      '
        $lblFix = Tr '         Что сделать: ' '        How to fix:  '
        [Console]::Error.WriteLine('')
        [Console]::Error.WriteLine($hdr)
        [Console]::Error.WriteLine($lblWhy + $reason)
        [Console]::Error.WriteLine($lblFix + $action)
        if (-not [string]::IsNullOrWhiteSpace($trayWarn)) {
            [Console]::Error.WriteLine('         ' + $trayWarn)
        }
        [Console]::Error.WriteLine('')
    }
    exit 78
}

function Get-LiveSystemProxy {
    $http = ''
    $https = ''
    $configured = $false
    try {
        $rk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Software\Microsoft\Windows\CurrentVersion\Internet Settings', $false)
        if ($null -ne $rk) {
            try {
                $en = [int]($rk.GetValue('ProxyEnable', 0))
                $srv = ([string]($rk.GetValue('ProxyServer', ''))).Trim()
                if ($en -eq 1 -and -not [string]::IsNullOrWhiteSpace($srv)) {
                    if ($srv.Contains('=')) {
                        foreach ($seg in ($srv -split ';')) {
                            if ($seg -match '^(?i)https=(.+)$') { $https = $Matches[1].Trim() }
                            elseif ($seg -match '^(?i)http=(.+)$') { $http = $Matches[1].Trim() }
                            elseif ($seg -match '^(?i)socks=(.+)$' -and [string]::IsNullOrWhiteSpace($https)) {
                                $s = $Matches[1].Trim()
                                if ($s -notmatch '://') { $s = "socks5://$s" }
                                $http = $s; $https = $s
                            }
                        }
                    } else {
                        $u = if ($srv -match '://') { $srv } else { "http://$srv" }
                        $http = $u; $https = $u
                    }
                    if ($http -and $http -notmatch '://') { $http = "http://$http" }
                    if ($https -and $https -notmatch '://') { $https = "http://$https" }
                    if (-not $https -and $http) { $https = $http }
                    if (-not $http -and $https) { $http = $https }
                }
            } finally {
                $rk.Dispose()
            }
        }
    } catch {}

    if ([string]::IsNullOrWhiteSpace($https)) {
        foreach ($ev in @('HTTPS_PROXY', 'https_proxy', 'HTTP_PROXY', 'http_proxy', 'ALL_PROXY', 'all_proxy')) {
            $val = [string][Environment]::GetEnvironmentVariable($ev)
            if (-not [string]::IsNullOrWhiteSpace($val)) {
                $http = $val.Trim(); $https = $val.Trim()
                break
            }
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($https)) { $configured = $true }
    return [PSCustomObject]@{ Configured = $configured; Http = $http; Https = $https }
}

function Start-CurlJob {
    param(
        [string[]]$CurlArgs,
        [string]$RouteMode,
        $SysProxy
    )
    $curlExe = Join-Path $env:SystemRoot 'System32\curl.exe'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $curlExe
    $quoted = @($CurlArgs | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_.Replace('"', '\"')) + '"' } else { $_ }
    })
    $psi.Arguments = ($quoted -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $psi.CreateNoWindow = $true

    if ($RouteMode -eq 'direct') {
        foreach ($k in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy')) {
            if ($psi.EnvironmentVariables.ContainsKey($k)) { $psi.EnvironmentVariables.Remove($k) }
        }
        $psi.EnvironmentVariables['NO_PROXY'] = '*'
        $psi.EnvironmentVariables['no_proxy'] = '*'
    } elseif ($null -ne $SysProxy -and $SysProxy.Configured) {
        if ($SysProxy.Http) { $psi.EnvironmentVariables['HTTP_PROXY'] = $SysProxy.Http }
        if ($SysProxy.Https) { $psi.EnvironmentVariables['HTTPS_PROXY'] = $SysProxy.Https }
        $psi.EnvironmentVariables['NO_PROXY'] = '127.0.0.1,localhost,::1'
        $psi.EnvironmentVariables['no_proxy'] = '127.0.0.1,localhost,::1'
    }

    $proc = [System.Diagnostics.Process]::Start($psi)
    return [PSCustomObject]@{
        Process = $proc
        OutTask = $proc.StandardOutput.ReadToEndAsync()
        ErrTask = $proc.StandardError.ReadToEndAsync()
    }
}

function Complete-CurlJob {
    param($Job, [int]$TimeoutMs = 8000)
    try {
        if (-not $Job.Process.WaitForExit($TimeoutMs)) {
            try { $Job.Process.Kill() } catch {}
            return [PSCustomObject]@{ Ok = $false; Output = ''; Error = 'timeout' }
        }
        $Job.Process.WaitForExit()
        $out = [string]$Job.OutTask.GetAwaiter().GetResult()
        $err = [string]$Job.ErrTask.GetAwaiter().GetResult()
        return [PSCustomObject]@{ Ok = ($Job.Process.ExitCode -eq 0); Output = $out; Error = $err.Trim() }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Output = ''; Error = $_.Exception.Message }
    } finally {
        try { $Job.Process.Dispose() } catch {}
    }
}

function Parse-CfTrace {
    param([string]$Raw)
    if ([string]::IsNullOrWhiteSpace($Raw)) { return [PSCustomObject]@{ Ok = $false; Ip = ''; Loc = '' } }
    $ip = ''
    $loc = ''
    foreach ($ln in ($Raw -split "`r?`n")) {
        if ($ln -match '^ip=(.+)$') { $ip = $Matches[1].Trim() }
        elseif ($ln -match '^loc=([A-Za-z]{2})\s*$') { $loc = $Matches[1].ToUpperInvariant() }
    }
    if ([string]::IsNullOrWhiteSpace($ip)) { return [PSCustomObject]@{ Ok = $false; Ip = ''; Loc = '' } }
    return [PSCustomObject]@{ Ok = $true; Ip = $ip; Loc = $loc }
}

$prof = Read-SmallJson -Path (Join-Path $aegisHome 'runtime\profile.json')

# Block Microsoft Store (MSIX) Claude Desktop unconditionally: AppX activation bypasses process TZ isolation
if ($App -eq 'Claude Desktop') {
    $msixFound = [bool]$MockMsixInstalled
    if (-not $msixFound) {
        try {
            $msixPkgs = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*Claude*' -or $_.Publisher -like '*Anthropic*' })
            if ($msixPkgs.Count -gt 0) { $msixFound = $true }
        } catch {}
    }
    if ($msixFound) {
        Show-BlockAndExit `
            -ReasonRu 'Установлена версия Claude Desktop из Microsoft Store (MSIX) — в Windows она обходит изоляцию часового пояса и раскрывает системный пояс ОС.' `
            -ReasonEn 'The Microsoft Store (MSIX) version of Claude Desktop is installed — on Windows it bypasses timezone isolation and exposes your OS timezone.' `
            -ActionRu 'Удалите Claude из Microsoft Store (или через пункт [2] в Aegis Claude) и установите классическую версию Anthropic через пункт [2] или [3] в Aegis Claude (новый установщик с claude.ai/download снова ставит версию Microsoft Store), либо работайте через ярлык Claude Web.' `
            -ActionEn 'Uninstall Claude from Microsoft Store (or via option [2] in Aegis Claude) and install the classic Anthropic build via option [2] or [3] in Aegis Claude (the new claude.ai/download installer puts the Store version again), or use Claude Web.'
    }
}

$sysPx = Get-LiveSystemProxy

$routeMode = ([string](Get-JsonProp $prof 'network_policy' '')).ToLowerInvariant()
if ($routeMode -notin @('direct', 'system')) {
    $routeMode = if ($sysPx.Configured) { 'system' } else { 'direct' }
}

$expectedCountry = ([string](Get-JsonProp $prof 'observed_country' '')).ToUpperInvariant()
$netVerified = [bool](Get-JsonProp $prof 'network_verified' $false)
$expectedTz = [string](Get-JsonProp $prof 'timezone' 'UTC')
if (-not $netVerified -or $expectedCountry -notmatch '^[A-Z]{2}$' -or ($BlockedCountries -contains $expectedCountry)) {
    $expectedCountry = ''
}

$profSysPx = Get-JsonProp $prof 'system_proxy' $null
$requireSysProxy = ($routeMode -eq 'system' -and [bool](Get-JsonProp $profSysPx 'configured' $false))
if ($requireSysProxy -and -not $sysPx.Configured -and [string]::IsNullOrWhiteSpace($MockTraceV4)) {
    Show-BlockAndExit `
        -ReasonRu 'Системный прокси выключен — клиент VPN не активен.' `
        -ReasonEn 'The system proxy is off — your VPN client is not active.' `
        -ActionRu 'Включите свой VPN / FlClash перед запуском Claude.' `
        -ActionEn 'Turn on your VPN / FlClash before launching Claude.'
}

$curlExePath = Join-Path $env:SystemRoot 'System32\curl.exe'
if (-not (Test-Path -LiteralPath $curlExePath -PathType Leaf) -and [string]::IsNullOrWhiteSpace($MockTraceV4)) {
    Show-BlockAndExit `
        -ReasonRu 'Не найден системный curl.exe — невозможно проверить безопасность маршрута.' `
        -ReasonEn 'System curl.exe is missing — cannot verify route safety.' `
        -ActionRu 'Проверьте целостность системных компонентов Windows.' `
        -ActionEn 'Verify Windows system files integrity.'
}

# Phase 1: Neutral Cloudflare Trace (IPv4 + IPv6 leak check in parallel) — zero contact with Anthropic!
$t4 = $null
$t6 = $null
if (-not [string]::IsNullOrWhiteSpace($MockTraceV4) -or -not [string]::IsNullOrWhiteSpace($MockTraceV6)) {
    $t4 = Parse-CfTrace -Raw $(if ($MockTraceV4 -eq '__FAIL__') { '' } else { $MockTraceV4 })
    $t6 = Parse-CfTrace -Raw $(if ($MockTraceV6 -eq '__FAIL__') { '' } else { $MockTraceV6 })
} else {
    $baseFlags = @('-q', '--silent', '--show-error', '--fail', '--proto', '=https', '--tlsv1.2', '--ssl-revoke-best-effort', '--user-agent', 'AegisClaude/2.0')
    $j4 = Start-CurlJob -CurlArgs ($baseFlags + @('--connect-timeout', '4', '--max-time', '6', '--url', 'https://cloudflare.com/cdn-cgi/trace')) -RouteMode $routeMode -SysProxy $sysPx
    $j6 = Start-CurlJob -CurlArgs ($baseFlags + @('--ipv6', '--connect-timeout', '2', '--max-time', '3', '--url', 'https://cloudflare.com/cdn-cgi/trace')) -RouteMode $routeMode -SysProxy $sysPx
    $r4 = Complete-CurlJob -Job $j4 -TimeoutMs 7500
    $r6 = Complete-CurlJob -Job $j6 -TimeoutMs 4000
    $t4 = Parse-CfTrace -Raw $r4.Output
    if (-not $t4.Ok) {
        $j4Fallback = Start-CurlJob -CurlArgs ($baseFlags + @('--connect-timeout', '3', '--max-time', '5', '--url', 'https://1.1.1.1/cdn-cgi/trace')) -RouteMode $routeMode -SysProxy $sysPx
        $r4Fallback = Complete-CurlJob -Job $j4Fallback -TimeoutMs 6500
        $t4 = Parse-CfTrace -Raw $r4Fallback.Output
    }
    $t6 = Parse-CfTrace -Raw $r6.Output
}

if (-not $t4.Ok) {
    Show-BlockAndExit `
        -ReasonRu 'Нет связи через прокси / сеть недоступна (прокси не отвечает).' `
        -ReasonEn 'Proxy or network is unreachable (the proxy did not respond).' `
        -ActionRu 'Проверьте, что FlClash запущен, прокси активен и есть доступ в интернет.' `
        -ActionEn 'Make sure FlClash is running, your proxy is active, and the internet is reachable.'
}

if ([string]::IsNullOrWhiteSpace($t4.Loc) -or ($BlockedCountries -contains $t4.Loc)) {
    $badLoc = if ($t4.Loc) { $t4.Loc } else { 'UNKNOWN' }
    $expNoteRu = if ($expectedCountry) { " (ожидалась страна: $expectedCountry)" } else { '' }
    $expNoteEn = if ($expectedCountry) { " (expected: $expectedCountry)" } else { '' }
    Show-BlockAndExit `
        -ReasonRu "VPN / FlClash выключен или пропускает трафик напрямую — текущий выход: $badLoc$expNoteRu." `
        -ReasonEn "VPN / FlClash is off or leaking direct traffic — current exit country: $badLoc$expNoteEn." `
        -ActionRu 'Включите FlClash (режим Правила + TUN) и повторите запуск.' `
        -ActionEn 'Turn on FlClash (Rule + TUN mode) and try again.'
}

if (-not [string]::IsNullOrWhiteSpace($expectedCountry) -and $t4.Loc -ne $expectedCountry) {
    Show-BlockAndExit `
        -ReasonRu "Страна выхода изменилась: сейчас $($t4.Loc), а профиль защиты настроен под $expectedCountry (TZ=$expectedTz)." `
        -ReasonEn "Exit country changed: currently $($t4.Loc), while Runtime Guard is configured for $expectedCountry (TZ=$expectedTz)." `
        -ActionRu "Включите свой основной прокси ($expectedCountry) во FlClash. Если вы сменили прокси постоянно — обновите профиль в Aegis Claude → пункт [2]." `
        -ActionEn "Switch back to your primary proxy ($expectedCountry) in FlClash, or update Runtime Guard via option [2] in Aegis Claude."
}

if ($t6.Ok) {
    if ([string]::IsNullOrWhiteSpace($t6.Loc) -or ($BlockedCountries -contains $t6.Loc) -or ($t6.Loc -ne $t4.Loc)) {
        $v6Loc = if ($t6.Loc) { $t6.Loc } else { 'UNKNOWN' }
        Show-BlockAndExit `
            -ReasonRu "Обнаружена утечка IPv6: трафик IPv6 выходит через $v6Loc (основной IPv4: $($t4.Loc))." `
            -ReasonEn "IPv6 leak detected: IPv6 traffic exits via $v6Loc (main IPv4: $($t4.Loc))." `
            -ActionRu 'Включите режим TUN / VPN во FlClash или отключите IPv6 на сетевом адаптере.' `
            -ActionEn 'Enable TUN / VPN mode in FlClash or disable IPv6 on your network adapter.'
    }
}

# Phase 2: Keyless Anthropic gate probe (0 tokens, no credentials sent)
$httpCode = 0
if ($MockAnthropicCode -ge 0) {
    $httpCode = $MockAnthropicCode
} else {
    $ja = Start-CurlJob -CurlArgs @(
        '-q', '--silent', '--show-error', '--proto', '=https', '--tlsv1.2', '--ssl-revoke-best-effort',
        '--connect-timeout', '5', '--max-time', '8',
        '--request', 'POST',
        '--header', 'content-type: application/json',
        '--header', 'anthropic-version: 2023-06-01',
        '--data', '{}',
        '--write-out', "`n__http_status__:%{http_code}",
        '--url', 'https://api.anthropic.com/v1/messages'
    ) -RouteMode $routeMode -SysProxy $sysPx
    $ra = Complete-CurlJob -Job $ja -TimeoutMs 9500
    if ($ra.Output -match '(?s)__http_status__:(\d{3})\s*$') {
        $httpCode = [int]$Matches[1]
    }
}

if ($httpCode -eq 403) {
    Show-BlockAndExit `
        -ReasonRu "Выходной IP ($($t4.Loc)) заблокирован шлюзом Anthropic (HTTP 403 Request not allowed)." `
        -ReasonEn "Current exit IP ($($t4.Loc)) is blocked by the Anthropic gateway (HTTP 403 Request not allowed)." `
        -ActionRu 'Не входите с этого IP — замените прокси и проверьте маршрут через пункт [1] в Aegis Claude.' `
        -ActionEn 'Do not sign in from this IP — switch to a clean proxy and verify via option [1] in Aegis Claude.'
}

$allowedCodes = @(200, 201, 202, 204, 400, 401, 409, 422, 429)
if ($allowedCodes -notcontains $httpCode) {
    $codeNote = if ($httpCode -gt 0) { "HTTP $httpCode" } else { Tr 'таймаут соединения' 'connection timeout' }
    Show-BlockAndExit `
        -ReasonRu "Нет стабильного доступа к api.anthropic.com через прокси ($codeNote)." `
        -ReasonEn "Cannot reach api.anthropic.com reliably through the proxy ($codeNote)." `
        -ActionRu 'Проверьте работу прокси во FlClash и повторите запуск.' `
        -ActionEn 'Check your proxy status in FlClash and try again.'
}

exit 0
'@
}

function Write-AegisPreflightAtomic {
    param([string]$Path)
    $text = (Get-AegisStandalonePreflightScript) -replace "`r?`n", "`r`n"
    if (-not $text.EndsWith("`r`n")) { $text += "`r`n" }
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $preamble = $utf8Bom.GetPreamble()
    $body = $utf8Bom.GetBytes($text)
    $all = New-Object byte[] ($preamble.Length + $body.Length)
    [Array]::Copy($preamble, 0, $all, 0, $preamble.Length)
    [Array]::Copy($body, 0, $all, $preamble.Length, $body.Length)
    Write-AegisFileAtomic -Path $Path -Bytes $all
}

function Invoke-AegisLaunchPreflight {
    param(
        [ValidateSet('cli', 'gui')]
        [string]$Mode = 'cli',
        [string]$App = 'Claude'
    )
    $runtimeDir = Join-Path (Get-AegisHome) 'runtime'
    if (-not (Test-Path -LiteralPath $runtimeDir -PathType Container)) {
        New-Item -ItemType Directory -Path $runtimeDir -Force | Out-Null
    }
    $preflightPath = Join-Path $runtimeDir 'Preflight.ps1'
    Write-AegisPreflightAtomic -Path $preflightPath

    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $psExe
    $psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$preflightPath`" -Mode $Mode -App `"$App`""
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $psi.CreateNoWindow = $true

    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(22000)) {
            try { $proc.Kill() } catch {}
            return [PSCustomObject]@{
                Allowed = $false
                ExitCode = 124
                Message = (Select-Text 'Превышено время проверки прокси — запуск отменён.' 'Proxy pre-flight check timed out — launch canceled.')
            }
        }
        $proc.WaitForExit()
        $stderr = ([string]$errTask.GetAwaiter().GetResult()).Trim()
        return [PSCustomObject]@{
            Allowed  = ($proc.ExitCode -eq 0)
            ExitCode = $proc.ExitCode
            Message  = $stderr
        }
    } catch {
        return [PSCustomObject]@{
            Allowed  = $false
            ExitCode = 78
            Message  = $_.Exception.Message
        }
    }
}
