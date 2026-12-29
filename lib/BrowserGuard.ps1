#Requires -Version 5.1
Set-StrictMode -Version 2.0

function Resolve-AegisBrowserLanguageProfile {
    param(
        [string]$CountryCode = '',
        [string]$Timezone = ''
    )
    $cc = if ($null -ne $CountryCode) { $CountryCode.Trim().ToUpperInvariant() } else { '' }
    $tz = if ($null -ne $Timezone) { $Timezone.Trim() } else { '' }

    if ($cc -notmatch '^[A-Z]{2}$' -or $cc -in @('RU', 'BY', 'CN', 'IR', 'KP', 'SY', 'CU')) {
        $cc = ''
    }

    if ([string]::IsNullOrWhiteSpace($cc) -and -not [string]::IsNullOrWhiteSpace($tz)) {
        switch -Wildcard ($tz) {
            'Europe/Berlin'        { $cc = 'DE'; break }
            'Europe/Busingen'      { $cc = 'DE'; break }
            'Europe/Amsterdam'     { $cc = 'NL'; break }
            'Europe/Warsaw'        { $cc = 'PL'; break }
            'Europe/Paris'         { $cc = 'FR'; break }
            'Europe/London'        { $cc = 'GB'; break }
            'Europe/Dublin'        { $cc = 'IE'; break }
            'Europe/Madrid'        { $cc = 'ES'; break }
            'Atlantic/Canary'      { $cc = 'ES'; break }
            'Europe/Rome'          { $cc = 'IT'; break }
            'Europe/Helsinki'      { $cc = 'FI'; break }
            'Europe/Stockholm'     { $cc = 'SE'; break }
            'Europe/Oslo'          { $cc = 'NO'; break }
            'Europe/Copenhagen'    { $cc = 'DK'; break }
            'Europe/Zurich'        { $cc = 'CH'; break }
            'Europe/Vienna'        { $cc = 'AT'; break }
            'Europe/Brussels'      { $cc = 'BE'; break }
            'Europe/Luxembourg'    { $cc = 'LU'; break }
            'Europe/Prague'        { $cc = 'CZ'; break }
            'Europe/Bratislava'    { $cc = 'SK'; break }
            'Europe/Budapest'      { $cc = 'HU'; break }
            'Europe/Bucharest'     { $cc = 'RO'; break }
            'Europe/Sofia'         { $cc = 'BG'; break }
            'Europe/Athens'        { $cc = 'GR'; break }
            'Asia/Nicosia'         { $cc = 'CY'; break }
            'Europe/Lisbon'        { $cc = 'PT'; break }
            'Europe/Tallinn'       { $cc = 'EE'; break }
            'Europe/Riga'          { $cc = 'LV'; break }
            'Europe/Vilnius'       { $cc = 'LT'; break }
            'Europe/Zagreb'        { $cc = 'HR'; break }
            'Europe/Ljubljana'     { $cc = 'SI'; break }
            'Europe/Belgrade'      { $cc = 'RS'; break }
            'Europe/Istanbul'      { $cc = 'TR'; break }
            'Europe/Kyiv'          { $cc = 'UA'; break }
            'Europe/Kiev'          { $cc = 'UA'; break }
            'Asia/Almaty'          { $cc = 'KZ'; break }
            'Asia/Qyzylorda'       { $cc = 'KZ'; break }
            'Asia/Aqtobe'          { $cc = 'KZ'; break }
            'Asia/Aqtau'           { $cc = 'KZ'; break }
            'Asia/Tbilisi'         { $cc = 'GE'; break }
            'Asia/Yerevan'         { $cc = 'AM'; break }
            'Asia/Baku'            { $cc = 'AZ'; break }
            'Asia/Jerusalem'       { $cc = 'IL'; break }
            'Asia/Tel_Aviv'        { $cc = 'IL'; break }
            'Asia/Dubai'           { $cc = 'AE'; break }
            'Asia/Riyadh'          { $cc = 'SA'; break }
            'Asia/Tokyo'           { $cc = 'JP'; break }
            'Asia/Seoul'           { $cc = 'KR'; break }
            'Asia/Taipei'          { $cc = 'TW'; break }
            'Asia/Singapore'       { $cc = 'SG'; break }
            'Asia/Hong_Kong'       { $cc = 'HK'; break }
            'Asia/Kolkata'         { $cc = 'IN'; break }
            'Asia/Calcutta'        { $cc = 'IN'; break }
            'Asia/Bangkok'         { $cc = 'TH'; break }
            'Asia/Ho_Chi_Minh'     { $cc = 'VN'; break }
            'Asia/Saigon'          { $cc = 'VN'; break }
            'Asia/Jakarta'         { $cc = 'ID'; break }
            'Asia/Kuala_Lumpur'    { $cc = 'MY'; break }
            'Asia/Manila'          { $cc = 'PH'; break }
            'Australia/*'          { $cc = 'AU'; break }
            'Pacific/Auckland'     { $cc = 'NZ'; break }
            'America/Toronto'      { $cc = 'CA'; break }
            'America/Vancouver'    { $cc = 'CA'; break }
            'America/Montreal'     { $cc = 'CA'; break }
            'America/Edmonton'     { $cc = 'CA'; break }
            'America/Winnipeg'     { $cc = 'CA'; break }
            'America/Halifax'      { $cc = 'CA'; break }
            'America/Sao_Paulo'    { $cc = 'BR'; break }
            'America/Mexico_City'  { $cc = 'MX'; break }
            'America/Argentina/*'  { $cc = 'AR'; break }
            'America/Buenos_Aires' { $cc = 'AR'; break }
            'America/Santiago'     { $cc = 'CL'; break }
            'America/Bogota'       { $cc = 'CO'; break }
            'America/Lima'         { $cc = 'PE'; break }
            'Africa/Johannesburg'  { $cc = 'ZA'; break }
            'America/*'            { $cc = 'US'; break }
        }
    }

    $primary = 'en-US'
    $accept  = 'en-US,en'

    switch ($cc) {
        'US' { $primary = 'en-US'; $accept = 'en-US,en' }
        'GB' { $primary = 'en-GB'; $accept = 'en-GB,en-US,en' }
        'CA' { $primary = 'en-CA'; $accept = 'en-CA,en-US,en' }
        'AU' { $primary = 'en-AU'; $accept = 'en-AU,en-US,en' }
        'NZ' { $primary = 'en-NZ'; $accept = 'en-NZ,en-US,en' }
        'IE' { $primary = 'en-IE'; $accept = 'en-IE,en-GB,en-US,en' }
        'SG' { $primary = 'en-SG'; $accept = 'en-SG,en-US,en' }
        'HK' { $primary = 'en-HK'; $accept = 'en-HK,en-GB,en-US,en,zh-HK' }
        'IN' { $primary = 'en-IN'; $accept = 'en-IN,en-US,en' }
        'PH' { $primary = 'en-PH'; $accept = 'en-PH,en-US,en' }
        'ZA' { $primary = 'en-ZA'; $accept = 'en-ZA,en-US,en' }
        'DE' { $primary = 'de-DE'; $accept = 'de-DE,de,en-US,en' }
        'AT' { $primary = 'de-AT'; $accept = 'de-AT,de,en-US,en' }
        'CH' { $primary = 'de-CH'; $accept = 'de-CH,de,fr-CH,en-US,en' }
        'NL' { $primary = 'nl-NL'; $accept = 'nl-NL,nl,en-US,en' }
        'BE' { $primary = 'nl-BE'; $accept = 'nl-BE,fr-BE,nl,fr,en-US,en' }
        'FR' { $primary = 'fr-FR'; $accept = 'fr-FR,fr,en-US,en' }
        'LU' { $primary = 'fr-LU'; $accept = 'fr-LU,de-LU,fr,de,en-US,en' }
        'ES' { $primary = 'es-ES'; $accept = 'es-ES,es,en-US,en' }
        'MX' { $primary = 'es-MX'; $accept = 'es-MX,es,en-US,en' }
        'AR' { $primary = 'es-AR'; $accept = 'es-AR,es,en-US,en' }
        'CL' { $primary = 'es-CL'; $accept = 'es-CL,es,en-US,en' }
        'CO' { $primary = 'es-CO'; $accept = 'es-CO,es,en-US,en' }
        'PE' { $primary = 'es-PE'; $accept = 'es-PE,es,en-US,en' }
        'PT' { $primary = 'pt-PT'; $accept = 'pt-PT,pt,en-US,en' }
        'BR' { $primary = 'pt-BR'; $accept = 'pt-BR,pt,en-US,en' }
        'IT' { $primary = 'it-IT'; $accept = 'it-IT,it,en-US,en' }
        'PL' { $primary = 'pl-PL'; $accept = 'pl-PL,pl,en-US,en' }
        'CZ' { $primary = 'cs-CZ'; $accept = 'cs-CZ,cs,en-US,en' }
        'SK' { $primary = 'sk-SK'; $accept = 'sk-SK,sk,en-US,en' }
        'HU' { $primary = 'hu-HU'; $accept = 'hu-HU,hu,en-US,en' }
        'RO' { $primary = 'ro-RO'; $accept = 'ro-RO,ro,en-US,en' }
        'BG' { $primary = 'bg-BG'; $accept = 'bg-BG,bg,en-US,en' }
        'GR' { $primary = 'el-GR'; $accept = 'el-GR,el,en-US,en' }
        'CY' { $primary = 'el-CY'; $accept = 'el-CY,el,en-GB,en' }
        'FI' { $primary = 'fi-FI'; $accept = 'fi-FI,fi,sv-FI,en-US,en' }
        'SE' { $primary = 'sv-SE'; $accept = 'sv-SE,sv,en-US,en' }
        'NO' { $primary = 'nb-NO'; $accept = 'nb-NO,nb,no,en-US,en' }
        'DK' { $primary = 'da-DK'; $accept = 'da-DK,da,en-US,en' }
        'IS' { $primary = 'is-IS'; $accept = 'is-IS,is,en-US,en' }
        'EE' { $primary = 'et-EE'; $accept = 'et-EE,et,en-US,en' }
        'LV' { $primary = 'lv-LV'; $accept = 'lv-LV,lv,en-US,en' }
        'LT' { $primary = 'lt-LT'; $accept = 'lt-LT,lt,en-US,en' }
        'HR' { $primary = 'hr-HR'; $accept = 'hr-HR,hr,en-US,en' }
        'SI' { $primary = 'sl-SI'; $accept = 'sl-SI,sl,en-US,en' }
        'RS' { $primary = 'sr-RS'; $accept = 'sr-RS,sr,en-US,en' }
        'UA' { $primary = 'uk-UA'; $accept = 'uk-UA,uk,en-US,en' }
        'KZ' { $primary = 'kk-KZ'; $accept = 'kk-KZ,kk,en-US,en' }
        'GE' { $primary = 'ka-GE'; $accept = 'ka-GE,ka,en-US,en' }
        'AM' { $primary = 'hy-AM'; $accept = 'hy-AM,hy,en-US,en' }
        'AZ' { $primary = 'az-AZ'; $accept = 'az-AZ,az,en-US,en' }
        'TR' { $primary = 'tr-TR'; $accept = 'tr-TR,tr,en-US,en' }
        'IL' { $primary = 'he-IL'; $accept = 'he-IL,he,en-US,en' }
        'AE' { $primary = 'ar-AE'; $accept = 'ar-AE,ar,en-US,en' }
        'SA' { $primary = 'ar-SA'; $accept = 'ar-SA,ar,en-US,en' }
        'JP' { $primary = 'ja-JP'; $accept = 'ja-JP,ja,en-US,en' }
        'KR' { $primary = 'ko-KR'; $accept = 'ko-KR,ko,en-US,en' }
        'TW' { $primary = 'zh-TW'; $accept = 'zh-TW,zh,en-US,en' }
        'TH' { $primary = 'th-TH'; $accept = 'th-TH,th,en-US,en' }
        'VN' { $primary = 'vi-VN'; $accept = 'vi-VN,vi,en-US,en' }
        'ID' { $primary = 'id-ID'; $accept = 'id-ID,id,en-US,en' }
        'MY' { $primary = 'ms-MY'; $accept = 'ms-MY,ms,en-US,en' }
    }

    return [PSCustomObject]@{
        CountryCode     = $cc
        PrimaryLang     = $primary
        IcuLocale       = ($primary -replace '-', '_')
        AcceptLanguages = $accept
    }
}

function Test-AegisBrowserDevToolsAlive {
    param([string]$ProfileDir)
    $portFile = Join-Path $ProfileDir 'DevToolsActivePort'
    if (-not (Test-Path -LiteralPath $portFile -PathType Leaf)) { return $false }
    try {
        if (Test-AegisReparsePoint -Path $portFile) { return $false }
        $lines = @(Get-Content -LiteralPath $portFile -ErrorAction Stop)
        if ($lines.Count -lt 2) { return $false }
        $portStr = ([string]$lines[0]).Trim()
        $wsPath  = ([string]$lines[1]).Trim()
        $port = 0
        if (-not [int]::TryParse($portStr, [ref]$port) -or $port -lt 1 -or $port -gt 65535) { return $false }
        if (-not $wsPath.StartsWith('/devtools/')) { return $false }

        $tcp = New-Object System.Net.Sockets.TcpClient
        try {
            $ar = $tcp.BeginConnect('127.0.0.1', $port, $null, $null)
            if (-not $ar.AsyncWaitHandle.WaitOne(250)) { return $false }
            $tcp.EndConnect($ar)
            $stream = $tcp.GetStream()
            $stream.ReadTimeout = 300
            $stream.WriteTimeout = 300
            $reqBytes = [System.Text.Encoding]::ASCII.GetBytes("GET /json/version HTTP/1.1`r`nHost: 127.0.0.1:$port`r`nConnection: close`r`n`r`n")
            $stream.Write($reqBytes, 0, $reqBytes.Length)
            $buf = New-Object byte[] 2048
            $n = $stream.Read($buf, 0, $buf.Length)
            if ($n -le 0) { return $false }
            $resp = [System.Text.Encoding]::UTF8.GetString($buf, 0, $n)
            return ($resp -match 'HTTP/1\.1\s+200' -and $resp -match 'webSocketDebuggerUrl')
        } finally {
            $tcp.Close()
        }
    } catch {
        return $false
    }
}

function Update-AegisChromiumJsonWebRtcAndIntl {
    param(
        [string]$RawJson,
        [string]$SafeLangs = ''
    )
    $webrtcFragment = '"webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false}'
    $intlFragment = if (-not [string]::IsNullOrWhiteSpace($SafeLangs)) {
        '"intl":{"accept_languages":"' + $SafeLangs + '","selected_languages":"' + $SafeLangs + '"}'
    } else {
        ''
    }
    $freshJson = if ($intlFragment) { '{' + $intlFragment + ',' + $webrtcFragment + '}' } else { '{' + $webrtcFragment + '}' }

    if ([string]::IsNullOrWhiteSpace($RawJson)) { return $freshJson }
    $trimmed = $RawJson.Trim()
    if ([string]::IsNullOrWhiteSpace($trimmed) -or -not $trimmed.StartsWith('{')) { return $freshJson }
    if ($trimmed -eq '{}') { return $freshJson }

    $updated = $RawJson

    if ($intlFragment) {
        $hadAccept = $false
        if ($updated -match '"accept_languages"\s*:\s*"[^"]*"') {
            $updated = [regex]::Replace($updated, '"accept_languages"\s*:\s*"[^"]*"', ('"accept_languages":"' + $SafeLangs + '"'))
            $hadAccept = $true
        }
        if ($updated -match '"selected_languages"\s*:\s*"[^"]*"') {
            $updated = [regex]::Replace($updated, '"selected_languages"\s*:\s*"[^"]*"', ('"selected_languages":"' + $SafeLangs + '"'))
        }
        if (-not $hadAccept) {
            if ($updated -match '"intl"\s*:\s*\{\s*\}') {
                $updated = [regex]::Replace($updated, '"intl"\s*:\s*\{\s*\}', $intlFragment, 1)
            } elseif ($updated -match '"intl"\s*:\s*\{') {
                $updated = [regex]::Replace($updated, '"intl"\s*:\s*\{', ('"intl":{"accept_languages":"' + $SafeLangs + '","selected_languages":"' + $SafeLangs + '",'), 1)
            } else {
                $idx = $updated.IndexOf('{')
                $updated = $updated.Substring(0, $idx + 1) + $intlFragment + ',' + $updated.Substring($idx + 1)
            }
        }
    }

    if ($updated -match '"webrtc"\s*:\s*\{[^{}]*\}') {
        $updated = [regex]::Replace($updated, '"webrtc"\s*:\s*\{[^{}]*\}', $webrtcFragment, 1)
    } elseif ($updated -match '"webrtc"\s*:\s*\{') {
        if ($updated -match '"ip_handling_policy"\s*:\s*"[^"]*"') {
            $updated = [regex]::Replace($updated, '"ip_handling_policy"\s*:\s*"[^"]*"', '"ip_handling_policy":"disable_non_proxied_udp"')
        } else {
            $updated = [regex]::Replace($updated, '"webrtc"\s*:\s*\{', '"webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false,', 1)
        }
    } else {
        $idxW = $updated.IndexOf('{')
        $updated = $updated.Substring(0, $idxW + 1) + $webrtcFragment + ',' + $updated.Substring($idxW + 1)
    }

    return $updated
}

function Set-AegisBrowserPreferencesAcceptLang {
    param(
        [string]$ProfileDir,
        [string]$AcceptLanguages
    )
    if ([string]::IsNullOrWhiteSpace($ProfileDir)) { return }
    if (Test-AegisBrowserDevToolsAlive -ProfileDir $ProfileDir) {
        # Browser is currently open on this profile; do not write Preferences underneath a live Chromium process.
        return
    }
    $defDir = Join-Path $ProfileDir 'Default'
    if (-not (Test-Path -LiteralPath $defDir -PathType Container)) {
        New-Item -ItemType Directory -Path $defDir -Force | Out-Null
    }
    $prefPath = Join-Path $defDir 'Preferences'
    if ((Test-Path -LiteralPath $prefPath) -and (Test-AegisReparsePoint -Path $prefPath)) { return }

    $safeLangs = ($AcceptLanguages -replace '[^A-Za-z0-9,_-]', '')
    if ([string]::IsNullOrWhiteSpace($safeLangs)) { $safeLangs = 'en-US,en' }

    if (-not (Test-Path -LiteralPath $prefPath -PathType Leaf)) {
        Write-AegisTextAtomic -Path $prefPath -Content (Update-AegisChromiumJsonWebRtcAndIntl -RawJson '' -SafeLangs $safeLangs)
        return
    }

    try {
        $fi = Get-Item -LiteralPath $prefPath -Force -ErrorAction Stop
        if ($fi.Length -le 0 -or $fi.Length -gt 16777216) {
            if ($fi.Length -le 0) { Write-AegisTextAtomic -Path $prefPath -Content (Update-AegisChromiumJsonWebRtcAndIntl -RawJson '' -SafeLangs $safeLangs) }
            return
        }
        $raw = [System.IO.File]::ReadAllText($prefPath, [System.Text.Encoding]::UTF8)
        $updated = Update-AegisChromiumJsonWebRtcAndIntl -RawJson $raw -SafeLangs $safeLangs
        if ($updated -ne $raw) {
            Write-AegisTextAtomic -Path $prefPath -Content $updated
        }
    } catch {
    }
}

function Get-AegisStandaloneBrowserGuardScript {
    # Self-contained PowerShell 5.1 launcher & CDP Blink/ICU Timezone + Locale sidecar saved to
    # %LOCALAPPDATA%\AegisClaude\runtime\BrowserGuard.ps1.
    # Applies native C++ Blink Emulation.setTimezoneOverride + Emulation.setLocaleOverride across
    # pages, OOPIF iframes, and Web Workers before scripts execute, keeps navigator.webdriver=false,
    # seeds Default\Preferences intl.accept_languages, and exits automatically when the browser closes.
    return @'
#Requires -Version 5.1
# aegis-browser-guard-v2
param(
    [Parameter(Mandatory = $true)]
    [string]$BrowserExe,
    [Parameter(Mandatory = $true)]
    [string]$ProfileDir,
    [string]$Url = 'https://check.aigis.help/',
    [string]$Timezone = '',
    [string]$CountryCode = '',
    [string]$ExtraFlags = '',
    [switch]$IgnoreSavedProfile,
    [switch]$AttachOnly
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$BlockedCountries = @('RU', 'BY', 'CN', 'IR', 'KP', 'SY', 'CU')
# Precompiled taskbar-identity helper written next to this script by Aegis Claude (empty when unavailable)
$WinNativeDllName = '__AEGIS_WINNATIVE_DLL__'
$SensitiveIana = @(
    'Europe/Moscow', 'Europe/Minsk', 'Europe/Kaliningrad', 'Europe/Samara', 'Europe/Volgograd',
    'Asia/Yekaterinburg', 'Asia/Omsk', 'Asia/Novosibirsk', 'Asia/Krasnoyarsk', 'Asia/Irkutsk',
    'Asia/Yakutsk', 'Asia/Vladivostok', 'Asia/Shanghai', 'Asia/Urumqi', 'Asia/Tehran', 'Asia/Pyongyang'
)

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

function Test-ValidTz {
    param([string]$Tz)
    if ([string]::IsNullOrWhiteSpace($Tz)) { return $false }
    if ($Tz.Contains('..')) { return $false }
    if ($SensitiveIana -contains $Tz) { return $false }
    return ($Tz -cmatch '^[A-Za-z0-9/_+-]{2,64}$')
}

function Get-FallbackTzByCountry {
    param([string]$Cc)
    switch ($Cc.ToUpperInvariant()) {
        'NL' { return 'Europe/Amsterdam' }
        'DE' { return 'Europe/Berlin' }
        'FR' { return 'Europe/Paris' }
        'GB' { return 'Europe/London' }
        'IE' { return 'Europe/Dublin' }
        'PL' { return 'Europe/Warsaw' }
        'FI' { return 'Europe/Helsinki' }
        'SE' { return 'Europe/Stockholm' }
        'NO' { return 'Europe/Oslo' }
        'DK' { return 'Europe/Copenhagen' }
        'CH' { return 'Europe/Zurich' }
        'AT' { return 'Europe/Vienna' }
        'BE' { return 'Europe/Brussels' }
        'ES' { return 'Europe/Madrid' }
        'IT' { return 'Europe/Rome' }
        'PT' { return 'Europe/Lisbon' }
        'CZ' { return 'Europe/Prague' }
        'SK' { return 'Europe/Bratislava' }
        'HU' { return 'Europe/Budapest' }
        'RO' { return 'Europe/Bucharest' }
        'BG' { return 'Europe/Sofia' }
        'GR' { return 'Europe/Athens' }
        'LT' { return 'Europe/Vilnius' }
        'LV' { return 'Europe/Riga' }
        'EE' { return 'Europe/Tallinn' }
        'UA' { return 'Europe/Kyiv' }
        'TR' { return 'Europe/Istanbul' }
        'IL' { return 'Asia/Jerusalem' }
        'AE' { return 'Asia/Dubai' }
        'SA' { return 'Asia/Riyadh' }
        'SG' { return 'Asia/Singapore' }
        'JP' { return 'Asia/Tokyo' }
        'KR' { return 'Asia/Seoul' }
        'TW' { return 'Asia/Taipei' }
        'HK' { return 'Asia/Hong_Kong' }
        'IN' { return 'Asia/Kolkata' }
        'KZ' { return 'Asia/Almaty' }
        'US' { return 'America/New_York' }
        'CA' { return 'America/Toronto' }
        'BR' { return 'America/Sao_Paulo' }
        'MX' { return 'America/Mexico_City' }
        'AR' { return 'America/Argentina/Buenos_Aires' }
        'AU' { return 'Australia/Sydney' }
        'NZ' { return 'Pacific/Auckland' }
        default { return 'UTC' }
    }
}

function Resolve-LangProfile {
    param([string]$Cc, [string]$Tz)
    $c = if ($null -ne $Cc) { $Cc.Trim().ToUpperInvariant() } else { '' }
    if ($c -notmatch '^[A-Z]{2}$' -or ($BlockedCountries -contains $c)) { $c = '' }
    if ([string]::IsNullOrWhiteSpace($c) -and -not [string]::IsNullOrWhiteSpace($Tz)) {
        switch -Wildcard ($Tz) {
            'Europe/Berlin'        { $c = 'DE'; break }
            'Europe/Amsterdam'     { $c = 'NL'; break }
            'Europe/Warsaw'        { $c = 'PL'; break }
            'Europe/Paris'         { $c = 'FR'; break }
            'Europe/London'        { $c = 'GB'; break }
            'Europe/Dublin'        { $c = 'IE'; break }
            'Europe/Madrid'        { $c = 'ES'; break }
            'Europe/Rome'          { $c = 'IT'; break }
            'Europe/Helsinki'      { $c = 'FI'; break }
            'Europe/Stockholm'     { $c = 'SE'; break }
            'Europe/Oslo'          { $c = 'NO'; break }
            'Europe/Copenhagen'    { $c = 'DK'; break }
            'Europe/Zurich'        { $c = 'CH'; break }
            'Europe/Vienna'        { $c = 'AT'; break }
            'Europe/Brussels'      { $c = 'BE'; break }
            'Europe/Luxembourg'    { $c = 'LU'; break }
            'Europe/Prague'        { $c = 'CZ'; break }
            'Europe/Bratislava'    { $c = 'SK'; break }
            'Europe/Budapest'      { $c = 'HU'; break }
            'Europe/Bucharest'     { $c = 'RO'; break }
            'Europe/Sofia'         { $c = 'BG'; break }
            'Europe/Athens'        { $c = 'GR'; break }
            'Asia/Nicosia'         { $c = 'CY'; break }
            'Europe/Lisbon'        { $c = 'PT'; break }
            'Europe/Tallinn'       { $c = 'EE'; break }
            'Europe/Riga'          { $c = 'LV'; break }
            'Europe/Vilnius'       { $c = 'LT'; break }
            'Europe/Zagreb'        { $c = 'HR'; break }
            'Europe/Ljubljana'     { $c = 'SI'; break }
            'Europe/Belgrade'      { $c = 'RS'; break }
            'Europe/Istanbul'      { $c = 'TR'; break }
            'Europe/Kyiv'          { $c = 'UA'; break }
            'Europe/Kiev'          { $c = 'UA'; break }
            'Asia/Almaty'          { $c = 'KZ'; break }
            'Asia/Qyzylorda'       { $c = 'KZ'; break }
            'Asia/Aqtobe'          { $c = 'KZ'; break }
            'Asia/Tbilisi'         { $c = 'GE'; break }
            'Asia/Yerevan'         { $c = 'AM'; break }
            'Asia/Baku'            { $c = 'AZ'; break }
            'Asia/Jerusalem'       { $c = 'IL'; break }
            'Asia/Dubai'           { $c = 'AE'; break }
            'Asia/Riyadh'          { $c = 'SA'; break }
            'Asia/Tokyo'           { $c = 'JP'; break }
            'Asia/Seoul'           { $c = 'KR'; break }
            'Asia/Taipei'          { $c = 'TW'; break }
            'Asia/Singapore'       { $c = 'SG'; break }
            'Asia/Hong_Kong'       { $c = 'HK'; break }
            'Asia/Kolkata'         { $c = 'IN'; break }
            'Asia/Bangkok'         { $c = 'TH'; break }
            'Asia/Ho_Chi_Minh'     { $c = 'VN'; break }
            'Asia/Jakarta'         { $c = 'ID'; break }
            'Asia/Kuala_Lumpur'    { $c = 'MY'; break }
            'Asia/Manila'          { $c = 'PH'; break }
            'Australia/*'          { $c = 'AU'; break }
            'Pacific/Auckland'     { $c = 'NZ'; break }
            'America/Toronto'      { $c = 'CA'; break }
            'America/Vancouver'    { $c = 'CA'; break }
            'America/Montreal'     { $c = 'CA'; break }
            'America/Edmonton'     { $c = 'CA'; break }
            'America/Winnipeg'     { $c = 'CA'; break }
            'America/Halifax'      { $c = 'CA'; break }
            'America/Sao_Paulo'    { $c = 'BR'; break }
            'America/Mexico_City'  { $c = 'MX'; break }
            'America/Argentina/*'  { $c = 'AR'; break }
            'America/*'            { $c = 'US'; break }
        }
    }

    $primary = 'en-US'
    $accept  = 'en-US,en'
    switch ($c) {
        'US' { $primary = 'en-US'; $accept = 'en-US,en' }
        'GB' { $primary = 'en-GB'; $accept = 'en-GB,en-US,en' }
        'CA' { $primary = 'en-CA'; $accept = 'en-CA,en-US,en' }
        'AU' { $primary = 'en-AU'; $accept = 'en-AU,en-US,en' }
        'NZ' { $primary = 'en-NZ'; $accept = 'en-NZ,en-US,en' }
        'IE' { $primary = 'en-IE'; $accept = 'en-IE,en-GB,en-US,en' }
        'SG' { $primary = 'en-SG'; $accept = 'en-SG,en-US,en' }
        'HK' { $primary = 'en-HK'; $accept = 'en-HK,en-GB,en-US,en,zh-HK' }
        'IN' { $primary = 'en-IN'; $accept = 'en-IN,en-US,en' }
        'PH' { $primary = 'en-PH'; $accept = 'en-PH,en-US,en' }
        'ZA' { $primary = 'en-ZA'; $accept = 'en-ZA,en-US,en' }
        'DE' { $primary = 'de-DE'; $accept = 'de-DE,de,en-US,en' }
        'AT' { $primary = 'de-AT'; $accept = 'de-AT,de,en-US,en' }
        'CH' { $primary = 'de-CH'; $accept = 'de-CH,de,fr-CH,en-US,en' }
        'NL' { $primary = 'nl-NL'; $accept = 'nl-NL,nl,en-US,en' }
        'BE' { $primary = 'nl-BE'; $accept = 'nl-BE,fr-BE,nl,fr,en-US,en' }
        'FR' { $primary = 'fr-FR'; $accept = 'fr-FR,fr,en-US,en' }
        'LU' { $primary = 'fr-LU'; $accept = 'fr-LU,de-LU,fr,de,en-US,en' }
        'ES' { $primary = 'es-ES'; $accept = 'es-ES,es,en-US,en' }
        'MX' { $primary = 'es-MX'; $accept = 'es-MX,es,en-US,en' }
        'AR' { $primary = 'es-AR'; $accept = 'es-AR,es,en-US,en' }
        'CL' { $primary = 'es-CL'; $accept = 'es-CL,es,en-US,en' }
        'CO' { $primary = 'es-CO'; $accept = 'es-CO,es,en-US,en' }
        'PE' { $primary = 'es-PE'; $accept = 'es-PE,es,en-US,en' }
        'PT' { $primary = 'pt-PT'; $accept = 'pt-PT,pt,en-US,en' }
        'BR' { $primary = 'pt-BR'; $accept = 'pt-BR,pt,en-US,en' }
        'IT' { $primary = 'it-IT'; $accept = 'it-IT,it,en-US,en' }
        'PL' { $primary = 'pl-PL'; $accept = 'pl-PL,pl,en-US,en' }
        'CZ' { $primary = 'cs-CZ'; $accept = 'cs-CZ,cs,en-US,en' }
        'SK' { $primary = 'sk-SK'; $accept = 'sk-SK,sk,en-US,en' }
        'HU' { $primary = 'hu-HU'; $accept = 'hu-HU,hu,en-US,en' }
        'RO' { $primary = 'ro-RO'; $accept = 'ro-RO,ro,en-US,en' }
        'BG' { $primary = 'bg-BG'; $accept = 'bg-BG,bg,en-US,en' }
        'GR' { $primary = 'el-GR'; $accept = 'el-GR,el,en-US,en' }
        'CY' { $primary = 'el-CY'; $accept = 'el-CY,el,en-GB,en' }
        'FI' { $primary = 'fi-FI'; $accept = 'fi-FI,fi,sv-FI,en-US,en' }
        'SE' { $primary = 'sv-SE'; $accept = 'sv-SE,sv,en-US,en' }
        'NO' { $primary = 'nb-NO'; $accept = 'nb-NO,nb,no,en-US,en' }
        'DK' { $primary = 'da-DK'; $accept = 'da-DK,da,en-US,en' }
        'IS' { $primary = 'is-IS'; $accept = 'is-IS,is,en-US,en' }
        'EE' { $primary = 'et-EE'; $accept = 'et-EE,et,en-US,en' }
        'LV' { $primary = 'lv-LV'; $accept = 'lv-LV,lv,en-US,en' }
        'LT' { $primary = 'lt-LT'; $accept = 'lt-LT,lt,en-US,en' }
        'HR' { $primary = 'hr-HR'; $accept = 'hr-HR,hr,en-US,en' }
        'SI' { $primary = 'sl-SI'; $accept = 'sl-SI,sl,en-US,en' }
        'RS' { $primary = 'sr-RS'; $accept = 'sr-RS,sr,en-US,en' }
        'UA' { $primary = 'uk-UA'; $accept = 'uk-UA,uk,en-US,en' }
        'KZ' { $primary = 'kk-KZ'; $accept = 'kk-KZ,kk,en-US,en' }
        'GE' { $primary = 'ka-GE'; $accept = 'ka-GE,ka,en-US,en' }
        'AM' { $primary = 'hy-AM'; $accept = 'hy-AM,hy,en-US,en' }
        'AZ' { $primary = 'az-AZ'; $accept = 'az-AZ,az,en-US,en' }
        'TR' { $primary = 'tr-TR'; $accept = 'tr-TR,tr,en-US,en' }
        'IL' { $primary = 'he-IL'; $accept = 'he-IL,he,en-US,en' }
        'AE' { $primary = 'ar-AE'; $accept = 'ar-AE,ar,en-US,en' }
        'SA' { $primary = 'ar-SA'; $accept = 'ar-SA,ar,en-US,en' }
        'JP' { $primary = 'ja-JP'; $accept = 'ja-JP,ja,en-US,en' }
        'KR' { $primary = 'ko-KR'; $accept = 'ko-KR,ko,en-US,en' }
        'TW' { $primary = 'zh-TW'; $accept = 'zh-TW,zh,en-US,en' }
        'TH' { $primary = 'th-TH'; $accept = 'th-TH,th,en-US,en' }
        'VN' { $primary = 'vi-VN'; $accept = 'vi-VN,vi,en-US,en' }
        'ID' { $primary = 'id-ID'; $accept = 'id-ID,id,en-US,en' }
        'MY' { $primary = 'ms-MY'; $accept = 'ms-MY,ms,en-US,en' }
    }
    return [PSCustomObject]@{
        PrimaryLang     = $primary
        IcuLocale       = ($primary -replace '-', '_')
        AcceptLanguages = $accept
    }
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
                        foreach ($part in ($srv -split ';')) {
                            $kv = $part.Split('=', 2)
                            if ($kv.Count -eq 2) {
                                $k = $kv[0].Trim().ToLowerInvariant()
                                $v = $kv[1].Trim()
                                if ($v -and $v -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
                                    $scheme = if ($k -eq 'socks' -or $k -eq 'socks5') { 'socks5://' } else { 'http://' }
                                    $v = $scheme + $v
                                }
                                if ($k -eq 'http') { $http = $v }
                                elseif ($k -eq 'https') { $https = $v }
                                elseif (($k -eq 'socks' -or $k -eq 'socks5') -and -not $https) { $https = $v; if (-not $http) { $http = $v } }
                            }
                        }
                    } else {
                        $v = if ($srv -match '^[a-zA-Z][a-zA-Z0-9+.-]*://') { $srv } else { 'http://' + $srv }
                        $http = $v
                        $https = $v
                    }
                    if (-not $https -and $http) { $https = $http }
                    if (-not $http -and $https) { $http = $https }
                    if ($http -or $https) { $configured = $true }
                }
            } finally {
                $rk.Dispose()
            }
        }
    } catch {}
    return [PSCustomObject]@{ Configured = $configured; Http = $http; Https = $https }
}

function Invoke-QuickCurl {
    param([string]$TargetUrl, [string]$RouteMode, $LivePx)
    $curlExe = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path -LiteralPath $curlExe -PathType Leaf)) { return '' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $curlExe
    $psi.Arguments = "-q --silent --fail --proto =https --tlsv1.2 --ssl-revoke-best-effort --connect-timeout 3 --max-time 5 --user-agent AegisClaude/2.0 `"$TargetUrl`""
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.CreateNoWindow = $true
    if ($RouteMode -eq 'direct') {
        foreach ($k in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy')) {
            if ($psi.EnvironmentVariables.ContainsKey($k)) { $psi.EnvironmentVariables.Remove($k) }
        }
        $psi.EnvironmentVariables['NO_PROXY'] = '*'
    } elseif ($null -ne $LivePx -and $LivePx.Configured) {
        if ($LivePx.Http) { $psi.EnvironmentVariables['HTTP_PROXY'] = $LivePx.Http }
        if ($LivePx.Https) { $psi.EnvironmentVariables['HTTPS_PROXY'] = $LivePx.Https }
        $psi.EnvironmentVariables['NO_PROXY'] = '127.0.0.1,localhost,::1'
    }
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
        $tOut = $p.StandardOutput.ReadToEndAsync()
        if (-not $p.WaitForExit(6000)) {
            try { $p.Kill() } catch {}
            return ''
        }
        $p.WaitForExit()
        if ($p.ExitCode -ne 0) { return '' }
        return ([string]$tOut.GetAwaiter().GetResult())
    } catch {
        return ''
    }
}

function Update-PreferencesAcceptLang {
    param([string]$ProfDir, [string]$AcceptLangs)
    $defDir = Join-Path $ProfDir 'Default'
    if (-not (Test-Path -LiteralPath $defDir -PathType Container)) {
        New-Item -ItemType Directory -Path $defDir -Force | Out-Null
    }
    $prefPath = Join-Path $defDir 'Preferences'
    if (Test-Path -LiteralPath $prefPath) {
        $fi = Get-Item -LiteralPath $prefPath -Force -ErrorAction SilentlyContinue
        if ($null -ne $fi -and (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) { return }
    }
    $safeLangs = ($AcceptLangs -replace '[^A-Za-z0-9,_-]', '')
    if ([string]::IsNullOrWhiteSpace($safeLangs)) { $safeLangs = 'en-US,en' }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $webrtcFrag = '"webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false}'
    $intlFrag = '"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '"}'
    $freshJson = '{' + $intlFrag + ',' + $webrtcFrag + '}'

    $toWrite = $null
    if (-not (Test-Path -LiteralPath $prefPath -PathType Leaf)) {
        $toWrite = $freshJson
    } else {
        try {
            $raw = [System.IO.File]::ReadAllText($prefPath, [System.Text.Encoding]::UTF8)
            $trimmed = $raw.Trim()
            if ([string]::IsNullOrWhiteSpace($trimmed) -or -not $trimmed.StartsWith('{') -or $trimmed -eq '{}') {
                $toWrite = $freshJson
            } else {
                $updated = $raw
                $hadAccept = $false
                if ($updated -match '"accept_languages"\s*:\s*"[^"]*"') {
                    $updated = [regex]::Replace($updated, '"accept_languages"\s*:\s*"[^"]*"', ('"accept_languages":"' + $safeLangs + '"'))
                    $hadAccept = $true
                }
                if ($updated -match '"selected_languages"\s*:\s*"[^"]*"') {
                    $updated = [regex]::Replace($updated, '"selected_languages"\s*:\s*"[^"]*"', ('"selected_languages":"' + $safeLangs + '"'))
                }
                if (-not $hadAccept) {
                    if ($updated -match '"intl"\s*:\s*\{\s*\}') {
                        $updated = [regex]::Replace($updated, '"intl"\s*:\s*\{\s*\}', $intlFrag, 1)
                    } elseif ($updated -match '"intl"\s*:\s*\{') {
                        $updated = [regex]::Replace($updated, '"intl"\s*:\s*\{', ('"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '",'), 1)
                    } else {
                        $idx = $updated.IndexOf('{')
                        $updated = $updated.Substring(0, $idx + 1) + $intlFrag + ',' + $updated.Substring($idx + 1)
                    }
                }
                if ($updated -match '"webrtc"\s*:\s*\{[^{}]*\}') {
                    $updated = [regex]::Replace($updated, '"webrtc"\s*:\s*\{[^{}]*\}', $webrtcFrag, 1)
                } elseif ($updated -match '"webrtc"\s*:\s*\{') {
                    if ($updated -match '"ip_handling_policy"\s*:\s*"[^"]*"') {
                        $updated = [regex]::Replace($updated, '"ip_handling_policy"\s*:\s*"[^"]*"', '"ip_handling_policy":"disable_non_proxied_udp"')
                    } else {
                        $updated = [regex]::Replace($updated, '"webrtc"\s*:\s*\{', '"webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false,', 1)
                    }
                } else {
                    $idxW = $updated.IndexOf('{')
                    $updated = $updated.Substring(0, $idxW + 1) + $webrtcFrag + ',' + $updated.Substring($idxW + 1)
                }
                if ($updated -ne $raw) { $toWrite = $updated }
            }
        } catch {}
    }

    if ($null -ne $toWrite) {
        $tmpP = "$prefPath.aegis-$PID"
        try {
            [System.IO.File]::WriteAllText($tmpP, $toWrite, $utf8NoBom)
            if (Test-Path -LiteralPath $prefPath) {
                Remove-Item -LiteralPath $prefPath -Force -ErrorAction SilentlyContinue
            }
            Move-Item -LiteralPath $tmpP -Destination $prefPath -Force
        } catch {
            if (Test-Path -LiteralPath $tmpP) { Remove-Item -LiteralPath $tmpP -Force -ErrorAction SilentlyContinue }
        }
    }
}

function Test-ProfileLockHeld {
    param([string]$ProfDir)
    $lockPath = Join-Path $ProfDir 'lockfile'
    if (-not (Test-Path -LiteralPath $lockPath -PathType Leaf)) { return $false }
    try {
        $fi = Get-Item -LiteralPath $lockPath -Force -ErrorAction Stop
        if (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $false }
    } catch {
        return $false
    }
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        return $false
    } catch [System.IO.IOException] {
        return $true
    } catch {
        return $false
    } finally {
        if ($null -ne $fs) { $fs.Dispose() }
    }
}

function Get-ActiveDevToolsEndpoint {
    param([string]$ProfDir)
    $portFile = Join-Path $ProfDir 'DevToolsActivePort'
    if (-not (Test-Path -LiteralPath $portFile -PathType Leaf)) { return $null }
    try {
        $fi = Get-Item -LiteralPath $portFile -Force -ErrorAction Stop
        if (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return $null }
        $lines = @(Get-Content -LiteralPath $portFile -ErrorAction Stop)
        if ($lines.Count -lt 2) { return $null }
        $port = 0
        if (-not [int]::TryParse(([string]$lines[0]).Trim(), [ref]$port) -or $port -lt 1 -or $port -gt 65535) { return $null }
        $wsPath = ([string]$lines[1]).Trim()
        if (-not $wsPath.StartsWith('/devtools/')) { return $null }

        $tcp = New-Object System.Net.Sockets.TcpClient
        try {
            $ar = $tcp.BeginConnect('127.0.0.1', $port, $null, $null)
            if (-not $ar.AsyncWaitHandle.WaitOne(250)) { return $null }
            $tcp.EndConnect($ar)
            $stream = $tcp.GetStream()
            $stream.ReadTimeout = 300
            $stream.WriteTimeout = 300
            $reqBytes = [System.Text.Encoding]::ASCII.GetBytes("GET /json/version HTTP/1.1`r`nHost: 127.0.0.1:$port`r`nConnection: close`r`n`r`n")
            $stream.Write($reqBytes, 0, $reqBytes.Length)
            $buf = New-Object byte[] 2048
            $n = $stream.Read($buf, 0, $buf.Length)
            if ($n -le 0) { return $null }
            $resp = [System.Text.Encoding]::UTF8.GetString($buf, 0, $n)
            if ($resp -match 'HTTP/1\.1\s+200' -and $resp -match 'webSocketDebuggerUrl') {
                return [PSCustomObject]@{ Port = $port; WsPath = $wsPath; Uri = [Uri]("ws://127.0.0.1:$port$wsPath") }
            }
        } finally {
            $tcp.Close()
        }
    } catch {}
    return $null
}

function Get-BrowserMainPid {
    param([string]$Exe, [string]$ProfDir)
    try {
        $leaf = [System.IO.Path]::GetFileName($Exe)
        $needle = [System.IO.Path]::GetFullPath($ProfDir).TrimEnd('\').ToLowerInvariant()
        $procs = @(Get-CimInstance Win32_Process -Filter ("Name = '" + $leaf.Replace("'", "''") + "'") -ErrorAction Stop)
        $best = $null
        foreach ($p in $procs) {
            $cl = [string]$p.CommandLine
            if ([string]::IsNullOrWhiteSpace($cl)) { continue }
            $lc = $cl.ToLowerInvariant()
            if ($lc.Contains('--type=')) { continue }
            if (-not $lc.Contains($needle)) { continue }
            if ($null -eq $best -or $p.CreationDate -lt $best.CreationDate) { $best = $p }
        }
        if ($null -ne $best) { return [int]$best.ProcessId }
    } catch {}
    return 0
}

function Start-WindowIdentity {
    # Separate taskbar group + browser icon with the Aegis shield badge, so this window never looks like the personal browser
    try {
        if ([string]::IsNullOrWhiteSpace($WinNativeDllName) -or $WinNativeDllName.StartsWith('__')) { return }
        $dllPath = Join-Path $PSScriptRoot $WinNativeDllName
        $icoPath = Join-Path $PSScriptRoot 'aegis-browser.ico'
        if (-not (Test-Path -LiteralPath $dllPath -PathType Leaf) -or -not (Test-Path -LiteralPath $icoPath -PathType Leaf)) { return }
        if (-not ('AegisWinNative.WindowIdentity' -as [type])) { [void][System.Reflection.Assembly]::LoadFile($dllPath) }
        $mainPid = Get-BrowserMainPid -Exe $BrowserExe -ProfDir $ProfileDir
        if ($mainPid -le 0) { return }
        $wscriptExe = Join-Path $env:SystemRoot 'System32\wscript.exe'
        $launcherVbs = Join-Path $PSScriptRoot 'Launch-ClaudeBrowser.vbs'
        $relaunch = '"' + $wscriptExe + '" //NoLogo "' + $launcherVbs + '"'
        [AegisWinNative.WindowIdentity]::Start($mainPid, $icoPath, 'AegisClaude.Browser', $relaunch, 'Claude Web (Aegis Browser)')
    } catch {}
}

if (-not (Test-Path -LiteralPath $BrowserExe -PathType Leaf)) { exit 1 }
if (-not (Test-Path -LiteralPath $ProfileDir -PathType Container)) {
    New-Item -ItemType Directory -Path $ProfileDir -Force | Out-Null
}

$aegisHome = if (-not [string]::IsNullOrWhiteSpace($env:AEGIS_CLAUDE_HOME)) {
    [System.IO.Path]::GetFullPath($env:AEGIS_CLAUDE_HOME).TrimEnd('\')
} else {
    Join-Path $env:LOCALAPPDATA 'AegisClaude'
}
try { Set-Location -LiteralPath $env:SystemRoot } catch {}

$livePx = Get-LiveSystemProxy
$routeMode = if ($livePx.Configured) { 'system' } else { 'direct' }
$effTz = $Timezone
$effCc = $CountryCode
$effLocaleEnv = 'en_US.UTF-8'

if (-not $IgnoreSavedProfile) {
    $prof = Read-SmallJson -Path (Join-Path $aegisHome 'runtime\profile.json')
    if ($null -ne $prof) {
        $savedPol = ([string](Get-JsonProp $prof 'network_policy' '')).ToLowerInvariant()
        if ($savedPol -in @('system', 'direct')) { $routeMode = $savedPol }
        $savedTz = [string](Get-JsonProp $prof 'timezone' '')
        $savedCc = ([string](Get-JsonProp $prof 'observed_country' '')).ToUpperInvariant()
        $savedLoc = [string](Get-JsonProp $prof 'locale' '')
        if (-not [string]::IsNullOrWhiteSpace($savedLoc)) { $effLocaleEnv = $savedLoc }
        if ([string]::IsNullOrWhiteSpace($effTz) -and (Test-ValidTz $savedTz)) { $effTz = $savedTz }
        if ([string]::IsNullOrWhiteSpace($effCc) -and $savedCc -match '^[A-Z]{2}$') { $effCc = $savedCc }
    }
}

# If user launched [4] before ever running [2], auto-detect live proxy timezone & country
if (-not (Test-ValidTz $effTz) -or ($effTz -eq 'UTC' -and [string]::IsNullOrWhiteSpace($effCc))) {
    $geoRaw = Invoke-QuickCurl -TargetUrl 'https://reallyfreegeoip.org/json/' -RouteMode $routeMode -LivePx $livePx
    if (-not [string]::IsNullOrWhiteSpace($geoRaw)) {
        try {
            $gj = $geoRaw | ConvertFrom-Json -ErrorAction Stop
            $gCc = ([string](Get-JsonProp $gj 'country_code' '')).ToUpperInvariant()
            $gTz = [string](Get-JsonProp $gj 'time_zone' '')
            if ($gCc -match '^[A-Z]{2}$' -and ($BlockedCountries -notcontains $gCc)) {
                if ([string]::IsNullOrWhiteSpace($effCc)) { $effCc = $gCc }
                if (Test-ValidTz $gTz) { $effTz = $gTz }
            }
        } catch {}
    }
    if (-not (Test-ValidTz $effTz) -or [string]::IsNullOrWhiteSpace($effCc)) {
        $cfRaw = Invoke-QuickCurl -TargetUrl 'https://cloudflare.com/cdn-cgi/trace' -RouteMode $routeMode -LivePx $livePx
        foreach ($ln in @($cfRaw -split "`r?`n")) {
            if ($ln -match '^loc=([A-Za-z]{2})\s*$') {
                $cLoc = $Matches[1].ToUpperInvariant()
                if ($BlockedCountries -notcontains $cLoc) {
                    if ([string]::IsNullOrWhiteSpace($effCc)) { $effCc = $cLoc }
                    if (-not (Test-ValidTz $effTz) -or $effTz -eq 'UTC') {
                        $effTz = Get-FallbackTzByCountry -Cc $cLoc
                    }
                }
            }
        }
    }
}

if (-not (Test-ValidTz $effTz)) {
    $effTz = if (-not [string]::IsNullOrWhiteSpace($effCc)) { Get-FallbackTzByCountry -Cc $effCc } else { 'UTC' }
}
$langInfo = Resolve-LangProfile -Cc $effCc -Tz $effTz
if ([string]::IsNullOrWhiteSpace($Url)) { $Url = 'https://check.aigis.help/' }

# Apply process environment before spawning browser
$env:TZ = $effTz
$env:LANG = $effLocaleEnv
$env:LC_ALL = $effLocaleEnv
$env:LC_MESSAGES = $effLocaleEnv
$env:AEGIS_RUNTIME_PROFILE = '1'

$proxyFlags = ''
if ($routeMode -eq 'direct') {
    foreach ($k in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy')) {
        Set-Item -Path ("Env:\" + $k) -Value $null -ErrorAction SilentlyContinue
    }
} elseif ($livePx.Configured -and -not [string]::IsNullOrWhiteSpace($livePx.Https)) {
    $env:HTTP_PROXY = $livePx.Http
    $env:HTTPS_PROXY = $livePx.Https
    $proxyFlags = " --proxy-server=`"$($livePx.Https)`" --proxy-bypass-list=`"127.0.0.1;localhost;::1`""
}

$extraPart = if (-not [string]::IsNullOrWhiteSpace($ExtraFlags)) { ' ' + $ExtraFlags.Trim() } else { '' }
$commonFlags = "--new-window --user-data-dir=`"$ProfileDir`" --remote-debugging-port=0 --disable-blink-features=AutomationControlled --no-first-run --no-default-browser-check --lang=en-US --accept-lang=$($langInfo.AcceptLanguages) --force-webrtc-ip-handling-policy=disable_non_proxied_udp --enforce-webrtc-ip-permission-check$proxyFlags$extraPart"

# Named mutex keyed by canonical ProfileDir so only one BrowserGuard sidecar attaches per profile
$normProf = [System.IO.Path]::GetFullPath($ProfileDir).TrimEnd('\').ToLowerInvariant()
$sha = [System.Security.Cryptography.SHA256]::Create()
$hashHex = try {
    ([System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($normProf)))).Replace('-', '').Substring(0, 16).ToLowerInvariant()
} finally {
    $sha.Dispose()
}
$mutex = $null
$ownsMutex = $false

try {
    try {
        $mSec = New-Object System.Security.AccessControl.MutexSecurity
        $cuSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
        if ($null -ne $cuSid) {
            $mSec.AddAccessRule((New-Object System.Security.AccessControl.MutexAccessRule($cuSid, [System.Security.AccessControl.MutexRights]::FullControl, [System.Security.AccessControl.AccessControlType]::Allow)))
        }
        $auSid = New-Object System.Security.Principal.SecurityIdentifier([System.Security.Principal.WellKnownSidType]::AuthenticatedUserSid, $null)
        $mSec.AddAccessRule((New-Object System.Security.AccessControl.MutexAccessRule($auSid, [System.Security.AccessControl.MutexRights]::FullControl, [System.Security.AccessControl.AccessControlType]::Allow)))
        $createdNew = $false
        $mutex = New-Object System.Threading.Mutex($false, "Local\AegisClaudeBrowserGuard_$hashHex", [ref]$createdNew, $mSec)
        try {
            $ownsMutex = $mutex.WaitOne(0)
        } catch [System.Threading.AbandonedMutexException] {
            $ownsMutex = $true
        }
    } catch [System.UnauthorizedAccessException] {
        $ownsMutex = $false
    } catch {
        $ownsMutex = $true
    }

    if (-not $ownsMutex) {
        # Active BrowserGuard sidecar already owns this profile (either attached or finishing cold start)
        if (-not $AttachOnly) {
            [void](Start-Process -FilePath $BrowserExe -ArgumentList "$commonFlags `"$Url`"" -WindowStyle Normal)
        }
        exit 0
    }

    $existingEp = Get-ActiveDevToolsEndpoint -ProfDir $ProfileDir
    $wsEndpoint = $existingEp
    $initialNavNeeded = $false

    if ($null -eq $wsEndpoint) {
        if ($AttachOnly) { exit 0 }

        # If lockfile is already exclusively held without DevToolsActivePort, an older non-CDP browser instance owns the profile
        if (Test-ProfileLockHeld -ProfDir $ProfileDir) {
            [void](Start-Process -FilePath $BrowserExe -ArgumentList "--user-data-dir=`"$ProfileDir`" `"$Url`"" -WindowStyle Normal)
            exit 0
        }

        # Cold start: clean stale DevToolsActivePort, seed Preferences accept_languages, open about:blank first
        $stalePortFile = Join-Path $ProfileDir 'DevToolsActivePort'
        if (Test-Path -LiteralPath $stalePortFile) {
            Remove-Item -LiteralPath $stalePortFile -Force -ErrorAction SilentlyContinue
        }
        Update-PreferencesAcceptLang -ProfDir $ProfileDir -AcceptLangs $langInfo.AcceptLanguages

        [void](Start-Process -FilePath $BrowserExe -ArgumentList "$commonFlags `"about:blank`"" -WindowStyle Normal)
        $initialNavNeeded = ($Url -ne 'about:blank')

        # Do NOT break when the initial launcher PID exits: elevated Chrome on Windows de-elevates via
        # Explorer (spawning child chrome.exe --do-not-de-elevate) and exits its launcher stub in ~50ms
        # before the de-elevated browser process writes DevToolsActivePort (~300-800ms).
        $deadline = [DateTime]::UtcNow.AddMilliseconds(8000)
        while ([DateTime]::UtcNow -lt $deadline) {
            $wsEndpoint = Get-ActiveDevToolsEndpoint -ProfDir $ProfileDir
            if ($null -ne $wsEndpoint) { break }
            Start-Sleep -Milliseconds 30
        }

        if ($null -eq $wsEndpoint) {
            # Fallback if remote debugging is policy-disabled
            if ($initialNavNeeded) {
                [void](Start-Process -FilePath $BrowserExe -ArgumentList "--user-data-dir=`"$ProfileDir`" `"$Url`"" -WindowStyle Normal)
            }
            exit 0
        }
    }

    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    $ct = [System.Threading.CancellationToken]::None
    try {
        $ctsConn = New-Object System.Threading.CancellationTokenSource(3000)
        try {
            [void]$ws.ConnectAsync($wsEndpoint.Uri, $ctsConn.Token).GetAwaiter().GetResult()
        } finally {
            $ctsConn.Dispose()
        }
    } catch {
        if ($initialNavNeeded) {
            [void](Start-Process -FilePath $BrowserExe -ArgumentList "--user-data-dir=`"$ProfileDir`" `"$Url`"" -WindowStyle Normal)
        }
        $ws.Dispose()
        exit 0
    }

    function Send-CdpMsg {
        param([int]$Id, [string]$Method, [hashtable]$Params, [string]$SessionId = '')
        try {
            if ($ws.State -ne [System.Net.WebSockets.WebSocketState]::Open) { return }
            $payload = [ordered]@{ id = $Id; method = $Method; params = $Params }
            if (-not [string]::IsNullOrWhiteSpace($SessionId)) { $payload['sessionId'] = $SessionId }
            $json = $payload | ConvertTo-Json -Compress -Depth 6
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
            $seg = New-Object System.ArraySegment[byte] -ArgumentList @(,$bytes)
            [void]$ws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $ct).GetAwaiter().GetResult()
        } catch {}
    }

    $msgId = 1
    $autoAttachId = $msgId++
    Send-CdpMsg -Id $autoAttachId -Method 'Target.setAutoAttach' -Params @{
        autoAttach             = $true
        waitForDebuggerOnStart = $true
        flatten                = $true
    }

    if ($null -ne $existingEp -and -not $AttachOnly) {
        # Browser was already open without a guard sidecar: now that auto-attach is active, open the requested window
        [void](Start-Process -FilePath $BrowserExe -ArgumentList "$commonFlags `"$Url`"" -WindowStyle Normal)
    }

    $navigated = (-not $initialNavNeeded)
    $identityStarted = $false
    $recvBuf = New-Object byte[] 65536
    $recvSeg = New-Object System.ArraySegment[byte] -ArgumentList @(,$recvBuf)

    while ($ws.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
        if (-not $identityStarted -and $navigated) {
            # Started only after the first page has been released, so it never delays page load
            $identityStarted = $true
            Start-WindowIdentity
        }
        $ms = New-Object System.IO.MemoryStream
        $closed = $false
        try {
            do {
                $res = $ws.ReceiveAsync($recvSeg, $ct).GetAwaiter().GetResult()
                if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) {
                    $closed = $true
                    break
                }
                if ($res.Count -gt 0) {
                    $ms.Write($recvBuf, 0, $res.Count)
                }
            } while (-not $res.EndOfMessage)
        } catch {
            break
        }
        if ($closed) { break }

        $rawTxt = [System.Text.Encoding]::UTF8.GetString($ms.ToArray())
        $ms.Dispose()
        if ([string]::IsNullOrWhiteSpace($rawTxt)) { continue }

        $msg = $null
        try { $msg = $rawTxt | ConvertFrom-Json -ErrorAction Stop } catch { continue }
        if ($null -eq $msg) { continue }

        $method = [string](Get-JsonProp $msg 'method' '')
        if ($method -eq 'Target.attachedToTarget') {
            $params = Get-JsonProp $msg 'params' $null
            $sid = [string](Get-JsonProp $params 'sessionId' '')
            $ti  = Get-JsonProp $params 'targetInfo' $null
            $tType = [string](Get-JsonProp $ti 'type' '')
            $tUrl  = [string](Get-JsonProp $ti 'url' '')
            if ([string]::IsNullOrWhiteSpace($sid)) { continue }

            if ($tType -in @('page', 'iframe')) {
                Send-CdpMsg -Id ($msgId++) -Method 'Target.setAutoAttach' -Params @{
                    autoAttach             = $true
                    waitForDebuggerOnStart = $true
                    flatten                = $true
                } -SessionId $sid
                Send-CdpMsg -Id ($msgId++) -Method 'Emulation.setTimezoneOverride' -Params @{ timezoneId = $effTz } -SessionId $sid
                Send-CdpMsg -Id ($msgId++) -Method 'Emulation.setLocaleOverride' -Params @{ locale = $langInfo.IcuLocale } -SessionId $sid
            } elseif ($tType -in @('worker', 'shared_worker', 'service_worker')) {
                Send-CdpMsg -Id ($msgId++) -Method 'Emulation.setTimezoneOverride' -Params @{ timezoneId = $effTz } -SessionId $sid
                Send-CdpMsg -Id ($msgId++) -Method 'Emulation.setLocaleOverride' -Params @{ locale = $langInfo.IcuLocale } -SessionId $sid
            }

            Send-CdpMsg -Id ($msgId++) -Method 'Runtime.runIfWaitingForDebugger' -Params @{} -SessionId $sid

            if (-not $navigated -and $tType -eq 'page' -and ($tUrl -eq 'about:blank' -or $tUrl -eq '' -or $tUrl -like 'chrome://newtab*' -or $tUrl -like 'edge://newtab*')) {
                $navigated = $true
                Send-CdpMsg -Id ($msgId++) -Method 'Page.navigate' -Params @{ url = $Url } -SessionId $sid
            }
        } else {
            $respId = Get-JsonProp $msg 'id' -1
            if ($respId -eq $autoAttachId -and -not $navigated) {
                $navigated = $true
                Send-CdpMsg -Id ($msgId++) -Method 'Target.createTarget' -Params @{ url = $Url }
            }
        }
    }

    try { $ws.Dispose() } catch {}
} finally {
    if ($ownsMutex -and $null -ne $mutex) {
        try { $mutex.ReleaseMutex() } catch {}
    }
    if ($null -ne $mutex) {
        try { $mutex.Dispose() } catch {}
    }
}
'@
}

function Write-AegisBrowserGuardAtomic {
    param([string]$Path)
    $dllName = ''
    try {
        $dllName = [System.IO.Path]::GetFileName((Install-AegisWinNativeDll -Dir (Split-Path -Parent $Path)))
    } catch {
        $dllName = ''
    }
    $raw = (Get-AegisStandaloneBrowserGuardScript).Replace('__AEGIS_WINNATIVE_DLL__', $dllName)
    $text = ($raw -replace "`r?`n", "`r`n").TrimEnd() + "`r`n"
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $preamble = $utf8Bom.GetPreamble()
    $body = $utf8Bom.GetBytes($text)
    $all = New-Object byte[] ($preamble.Length + $body.Length)
    [Array]::Copy($preamble, 0, $all, 0, $preamble.Length)
    [Array]::Copy($body, 0, $all, $preamble.Length, $body.Length)
    Write-AegisFileAtomic -Path $Path -Bytes $all
}

# ---- Aegis Browser taskbar identity (badged browser icon + separate taskbar group) ----

function Get-AegisWinNativeSource {
    # C# helpers compiled once into runtime\AegisWinNative-<hash>.dll:
    #  - BadgeIcon.Write: extracts the installed browser icon (16..256 px, alpha) and overlays the Aegis shield badge.
    #  - WindowIdentity.Start: background thread that gives Aegis Browser windows their own taskbar group
    #    (AppUserModelID + relaunch command/icon) and the badged window icon, re-applying it to new windows.
    return @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace AegisWinNative
{
    public static class BadgeIcon
    {
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        static extern uint PrivateExtractIconsW(string file, int index, int cx, int cy, IntPtr[] icons, uint[] ids, uint count, uint flags);
        [DllImport("user32.dll")]
        static extern bool DestroyIcon(IntPtr h);

        static readonly int[] Sizes = new int[] { 16, 20, 24, 32, 40, 48, 64, 96, 128, 256 };

        static Bitmap ExtractBrowser(string exe, int size)
        {
            IntPtr[] h = new IntPtr[1];
            uint[] ids = new uint[1];
            uint n = PrivateExtractIconsW(exe, 0, size, size, h, ids, 1, 0);
            if (n == 0 || n == 0xFFFFFFFF || h[0] == IntPtr.Zero) return null;
            try
            {
                using (Icon ic = Icon.FromHandle(h[0]))
                {
                    Bitmap src = ic.ToBitmap();
                    if (src.Width == size && src.Height == size) return src;
                    Bitmap scaled = new Bitmap(size, size, PixelFormat.Format32bppArgb);
                    using (Graphics g = Graphics.FromImage(scaled))
                    {
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.DrawImage(src, 0, 0, size, size);
                    }
                    src.Dispose();
                    return scaled;
                }
            }
            finally
            {
                DestroyIcon(h[0]);
            }
        }

        static GraphicsPath RoundRect(RectangleF r, float rad)
        {
            GraphicsPath p = new GraphicsPath();
            float d = rad * 2f;
            p.AddArc(r.X, r.Y, d, d, 180, 90);
            p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            p.CloseFigure();
            return p;
        }

        static void DrawBadge(Graphics g, int size)
        {
            float b = (float)Math.Round(size * (size <= 24 ? 0.66 : 0.58));
            float x = size - b;
            float y = size - b;
            float ring = Math.Max(1f, (float)Math.Round(b * 0.09));
            RectangleF outer = new RectangleF(x, y, b, b);
            RectangleF inner = new RectangleF(x + ring, y + ring, b - 2f * ring, b - 2f * ring);
            using (GraphicsPath po = RoundRect(outer, b * 0.27f))
            using (SolidBrush white = new SolidBrush(Color.White))
            {
                g.FillPath(white, po);
            }
            using (GraphicsPath pi = RoundRect(inner, inner.Width * 0.25f))
            using (SolidBrush terra = new SolidBrush(Color.FromArgb(255, 217, 119, 87)))
            {
                g.FillPath(terra, pi);
            }
            float k = inner.Width / 32f;
            float ox = inner.X;
            float oy = inner.Y;
            Func<float, float, PointF> P = (px, py) => new PointF(ox + px * k, oy + py * k);
            using (GraphicsPath sh = new GraphicsPath())
            {
                sh.AddBezier(P(16f, 26f), P(16f, 26f), P(23f, 22.5f), P(23f, 17.25f));
                sh.AddLine(P(23f, 17.25f), P(23f, 10.5f));
                sh.AddLine(P(23f, 10.5f), P(16f, 8f));
                sh.AddLine(P(16f, 8f), P(9f, 10.5f));
                sh.AddLine(P(9f, 10.5f), P(9f, 17.25f));
                sh.AddBezier(P(9f, 17.25f), P(9f, 22.5f), P(16f, 26f), P(16f, 26f));
                sh.CloseFigure();
                if (inner.Width < 20f)
                {
                    // Small sizes: solid white shield (with a terracotta check when there is room) stays legible
                    using (SolidBrush white2 = new SolidBrush(Color.White)) { g.FillPath(white2, sh); }
                    if (inner.Width >= 13f)
                    {
                        using (Pen chk = new Pen(Color.FromArgb(255, 217, 119, 87), Math.Max(1f, 2.4f * k)))
                        {
                            chk.LineJoin = LineJoin.Round;
                            chk.StartCap = LineCap.Round;
                            chk.EndCap = LineCap.Round;
                            g.DrawLines(chk, new PointF[] { P(12.6f, 16.6f), P(15f, 19f), P(19.4f, 14.6f) });
                        }
                    }
                }
                else
                {
                    using (Pen pen = new Pen(Color.White, Math.Max(1f, 2.2f * k)))
                    {
                        pen.LineJoin = LineJoin.Round;
                        pen.StartCap = LineCap.Round;
                        pen.EndCap = LineCap.Round;
                        g.DrawPath(pen, sh);
                        g.DrawLines(pen, new PointF[] { P(12.6f, 16.6f), P(15f, 19f), P(19.4f, 14.6f) });
                    }
                }
            }
        }

        public static bool Write(string exe, string outPath)
        {
            List<byte[]> pngs = new List<byte[]>();
            List<int> sizes = new List<int>();
            foreach (int s in Sizes)
            {
                Bitmap src = ExtractBrowser(exe, s);
                if (src == null) continue;
                using (src)
                using (Bitmap bmp = new Bitmap(s, s, PixelFormat.Format32bppArgb))
                {
                    using (Graphics g = Graphics.FromImage(bmp))
                    {
                        g.SmoothingMode = SmoothingMode.AntiAlias;
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                        g.CompositingQuality = CompositingQuality.HighQuality;
                        g.Clear(Color.Transparent);
                        g.DrawImage(src, new Rectangle(0, 0, s, s));
                        DrawBadge(g, s);
                    }
                    using (MemoryStream ms = new MemoryStream())
                    {
                        bmp.Save(ms, ImageFormat.Png);
                        pngs.Add(ms.ToArray());
                        sizes.Add(s);
                    }
                }
            }
            if (pngs.Count == 0) return false;

            string tmp = outPath + ".tmp-" + System.Diagnostics.Process.GetCurrentProcess().Id.ToString();
            try
            {
                using (FileStream fs = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None))
                using (BinaryWriter w = new BinaryWriter(fs))
                {
                    w.Write((ushort)0);
                    w.Write((ushort)1);
                    w.Write((ushort)pngs.Count);
                    int offset = 6 + 16 * pngs.Count;
                    for (int i = 0; i < pngs.Count; i++)
                    {
                        int s = sizes[i];
                        w.Write((byte)(s >= 256 ? 0 : s));
                        w.Write((byte)(s >= 256 ? 0 : s));
                        w.Write((byte)0);
                        w.Write((byte)0);
                        w.Write((ushort)1);
                        w.Write((ushort)32);
                        w.Write((uint)pngs[i].Length);
                        w.Write((uint)offset);
                        offset += pngs[i].Length;
                    }
                    foreach (byte[] p in pngs) w.Write(p);
                }
                if (File.Exists(outPath)) File.Delete(outPath);
                File.Move(tmp, outPath);
                return true;
            }
            finally
            {
                try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
            }
        }
    }

    public static class WindowIdentity
    {
        [StructLayout(LayoutKind.Sequential, Pack = 4)]
        struct PROPERTYKEY { public Guid fmtid; public uint pid; }

        [StructLayout(LayoutKind.Explicit, Size = 24)]
        struct PROPVARIANT { [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; }

        [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IPropertyStore
        {
            [PreserveSig] int GetCount(out uint c);
            [PreserveSig] int GetAt(uint i, out PROPERTYKEY k);
            [PreserveSig] int GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
            [PreserveSig] int SetValue(ref PROPERTYKEY k, ref PROPVARIANT v);
            [PreserveSig] int Commit();
        }

        delegate bool EnumProc(IntPtr h, IntPtr l);

        [DllImport("shell32.dll")] static extern int SHGetPropertyStoreForWindow(IntPtr h, ref Guid riid, out IPropertyStore ps);
        [DllImport("ole32.dll")] static extern int PropVariantClear(ref PROPVARIANT v);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] static extern int GetWindowLong(IntPtr h, int idx);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder sb, int n);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadImageW(IntPtr inst, string name, uint type, int cx, int cy, uint flags);
        [DllImport("user32.dll")] static extern IntPtr SendMessageW(IntPtr h, uint msg, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern int GetSystemMetrics(int idx);
        [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr h);
        [DllImport("user32.dll")] static extern int GetSystemMetricsForDpi(int idx, uint dpi);

        static readonly Guid AppModel = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");
        static readonly object Lk = new object();
        static readonly Dictionary<uint, IntPtr[]> Icons = new Dictionary<uint, IntPtr[]>();
        static string _icon, _aumid, _cmd, _name;
        static int _pid;
        static Thread _thr;
        static volatile bool _stop;

        public static void Start(int pid, string iconPath, string aumid, string relaunchCommand, string displayName)
        {
            lock (Lk)
            {
                _pid = pid; _icon = iconPath; _aumid = aumid; _cmd = relaunchCommand; _name = displayName;
                if (_thr != null) return;
                _thr = new Thread(Loop);
                _thr.IsBackground = true;
                _thr.SetApartmentState(ApartmentState.STA);
                _thr.Start();
            }
        }

        public static void Stop() { _stop = true; }

        public static int ApplyNow() { lock (Lk) { return Scan(); } }

        static void Loop()
        {
            int i = 0;
            while (!_stop)
            {
                try { lock (Lk) { Scan(); } } catch { }
                Thread.Sleep(i < 40 ? 250 : 1000);
                i++;
            }
        }

        static int Scan()
        {
            List<IntPtr> list = new List<IntPtr>();
            EnumWindows(delegate (IntPtr h, IntPtr l)
            {
                uint wp;
                GetWindowThreadProcessId(h, out wp);
                if (wp == (uint)_pid && IsWindowVisible(h) && GetWindow(h, 4) == IntPtr.Zero)
                {
                    int ex = GetWindowLong(h, -20);
                    if ((ex & 0x80) == 0)
                    {
                        StringBuilder sb = new StringBuilder(64);
                        GetClassNameW(h, sb, 64);
                        if (sb.ToString() == "Chrome_WidgetWin_1") list.Add(h);
                    }
                }
                return true;
            }, IntPtr.Zero);
            foreach (IntPtr h in list) { try { ApplyTo(h); } catch { } }
            return list.Count;
        }

        static void ApplyTo(IntPtr h)
        {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            IPropertyStore ps;
            if (SHGetPropertyStoreForWindow(h, ref iid, out ps) == 0 && ps != null)
            {
                try
                {
                    if (GetStr(ps, 5) != _aumid)
                    {
                        SetStr(ps, 2, _cmd);
                        SetStr(ps, 4, _name);
                        SetStr(ps, 3, _icon + ",0");
                        SetStr(ps, 5, _aumid);
                        ps.Commit();
                    }
                }
                finally
                {
                    Marshal.ReleaseComObject(ps);
                }
            }

            uint dpi = 96;
            try { dpi = GetDpiForWindow(h); } catch { }
            if (dpi == 0) dpi = 96;
            IntPtr[] ic = GetIcons(dpi);
            if (ic[0] != IntPtr.Zero && SendMessageW(h, 0x7F, (IntPtr)1, IntPtr.Zero) != ic[0]) SendMessageW(h, 0x80, (IntPtr)1, ic[0]);
            if (ic[1] != IntPtr.Zero && SendMessageW(h, 0x7F, IntPtr.Zero, IntPtr.Zero) != ic[1]) SendMessageW(h, 0x80, IntPtr.Zero, ic[1]);
        }

        static IntPtr[] GetIcons(uint dpi)
        {
            IntPtr[] r;
            if (Icons.TryGetValue(dpi, out r)) return r;
            int big, small;
            try { big = GetSystemMetricsForDpi(11, dpi); small = GetSystemMetricsForDpi(49, dpi); }
            catch { big = GetSystemMetrics(11); small = GetSystemMetrics(49); }
            if (big <= 0) big = 32;
            if (small <= 0) small = 16;
            r = new IntPtr[2];
            r[0] = LoadImageW(IntPtr.Zero, _icon, 1, big, big, 0x10);
            r[1] = LoadImageW(IntPtr.Zero, _icon, 1, small, small, 0x10);
            Icons[dpi] = r;
            return r;
        }

        static string GetStr(IPropertyStore ps, uint id)
        {
            PROPERTYKEY k; k.fmtid = AppModel; k.pid = id;
            PROPVARIANT v;
            if (ps.GetValue(ref k, out v) != 0) return null;
            string s = null;
            if (v.vt == 31 && v.p != IntPtr.Zero) s = Marshal.PtrToStringUni(v.p);
            PropVariantClear(ref v);
            return s;
        }

        static void SetStr(IPropertyStore ps, uint id, string val)
        {
            PROPERTYKEY k; k.fmtid = AppModel; k.pid = id;
            PROPVARIANT v = new PROPVARIANT();
            v.vt = 31;
            v.p = Marshal.StringToCoTaskMemUni(val ?? string.Empty);
            try { ps.SetValue(ref k, ref v); }
            finally { PropVariantClear(ref v); }
        }

        public static string ReadAppId(IntPtr h)
        {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            IPropertyStore ps;
            if (SHGetPropertyStoreForWindow(h, ref iid, out ps) != 0 || ps == null) return null;
            try { return GetStr(ps, 5) + " | " + GetStr(ps, 3) + " | " + GetStr(ps, 4); }
            finally { Marshal.ReleaseComObject(ps); }
        }

        public static IntPtr[] FindWindows(int pid)
        {
            lock (Lk)
            {
                int old = _pid;
                _pid = pid;
                List<IntPtr> list = new List<IntPtr>();
                EnumWindows(delegate (IntPtr h, IntPtr l)
                {
                    uint wp;
                    GetWindowThreadProcessId(h, out wp);
                    if (wp == (uint)pid && IsWindowVisible(h) && GetWindow(h, 4) == IntPtr.Zero)
                    {
                        StringBuilder sb = new StringBuilder(64);
                        GetClassNameW(h, sb, 64);
                        if (sb.ToString() == "Chrome_WidgetWin_1" && (GetWindowLong(h, -20) & 0x80) == 0) list.Add(h);
                    }
                    return true;
                }, IntPtr.Zero);
                _pid = old;
                return list.ToArray();
            }
        }
    }
}
'@
}

function Install-AegisWinNativeDll {
    param([string]$Dir)
    $src = Get-AegisWinNativeSource
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = ([System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($src)))).Replace('-', '').Substring(0, 12).ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
    $name = "AegisWinNative-$hash.dll"
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) {
        New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    }
    $dllPath = Join-Path $Dir $name
    if ((Test-Path -LiteralPath $dllPath -PathType Leaf) -and -not (Test-AegisReparsePoint -Path $dllPath)) {
        return $dllPath
    }

    $tmp = Join-Path $Dir ("AegisWinNative-$hash.tmp-$PID.dll")
    $provider = New-Object Microsoft.CSharp.CSharpCodeProvider
    try {
        $cp = New-Object System.CodeDom.Compiler.CompilerParameters
        [void]$cp.ReferencedAssemblies.Add('System.dll')
        [void]$cp.ReferencedAssemblies.Add('System.Drawing.dll')
        $cp.GenerateInMemory = $false
        $cp.GenerateExecutable = $false
        $cp.IncludeDebugInformation = $false
        $cp.CompilerOptions = '/optimize+'
        $cp.OutputAssembly = $tmp
        $res = $provider.CompileAssemblyFromSource($cp, $src)
        if ($res.Errors.HasErrors) {
            $msg = (@($res.Errors | Where-Object { -not $_.IsWarning } | ForEach-Object { $_.ToString() }) -join '; ')
            throw "AegisWinNative compile failed: $msg"
        }
    } finally {
        $provider.Dispose()
    }

    try {
        if (Test-Path -LiteralPath $dllPath) {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        } else {
            Move-Item -LiteralPath $tmp -Destination $dllPath -Force
        }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
    }

    # Clean older versions (files still loaded by a running BrowserGuard stay until next run)
    Get-ChildItem -LiteralPath $Dir -Filter 'AegisWinNative-*' -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne $name } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue }
    return $dllPath
}

function Import-AegisWinNative {
    param([string]$Dir)
    $dll = Install-AegisWinNativeDll -Dir $Dir
    if (-not ('AegisWinNative.BadgeIcon' -as [type])) {
        [void][System.Reflection.Assembly]::LoadFile($dll)
    }
    return $dll
}

function Write-AegisBrowserBadgeIcon {
    # Writes runtime\aegis-browser.ico: the installed browser icon with the Aegis shield badge (bottom-right).
    param([string]$BrowserExe, [string]$Path)
    try {
        if ([string]::IsNullOrWhiteSpace($BrowserExe) -or -not (Test-Path -LiteralPath $BrowserExe -PathType Leaf)) { return $false }
        if ((Test-Path -LiteralPath $Path) -and (Test-AegisReparsePoint -Path $Path)) { return $false }
        [void](Import-AegisWinNative -Dir (Split-Path -Parent $Path))
        return [bool][AegisWinNative.BadgeIcon]::Write($BrowserExe, $Path)
    } catch {
        return $false
    }
}

function Get-AegisBrowserShortcutIconLocation {
    # Returns "<runtime>\aegis-browser.ico,0" when the badged icon could be written, otherwise the browser exe icon.
    param($BrowserInfo, [string]$RuntimeDir)
    $icoPath = Join-Path $RuntimeDir 'aegis-browser.ico'
    if (Write-AegisBrowserBadgeIcon -BrowserExe $BrowserInfo.ExePath -Path $icoPath) {
        return "$icoPath,0"
    }
    return "$($BrowserInfo.ExePath),0"
}
