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

    $freshJson = '{"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '"}}'
    if (-not (Test-Path -LiteralPath $prefPath -PathType Leaf)) {
        Write-AegisTextAtomic -Path $prefPath -Content $freshJson
        return
    }

    try {
        $fi = Get-Item -LiteralPath $prefPath -Force -ErrorAction Stop
        if ($fi.Length -le 0 -or $fi.Length -gt 16777216) {
            if ($fi.Length -le 0) { Write-AegisTextAtomic -Path $prefPath -Content $freshJson }
            return
        }
        $raw = [System.IO.File]::ReadAllText($prefPath, [System.Text.Encoding]::UTF8)
        $trimmed = $raw.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed) -or -not $trimmed.StartsWith('{')) {
            Write-AegisTextAtomic -Path $prefPath -Content $freshJson
            return
        }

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
                $updated = [regex]::Replace($updated, '"intl"\s*:\s*\{\s*\}', ('"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '"}'), 1)
            } elseif ($updated -match '"intl"\s*:\s*\{') {
                $updated = [regex]::Replace($updated, '"intl"\s*:\s*\{', ('"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '",'), 1)
            } elseif ($trimmed -eq '{}') {
                $updated = $freshJson
            } else {
                $idx = $updated.IndexOf('{')
                $updated = $updated.Substring(0, $idx + 1) + '"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '"},' + $updated.Substring($idx + 1)
            }
        }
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
    $freshJson = '{"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '"}}'

    $toWrite = $null
    if (-not (Test-Path -LiteralPath $prefPath -PathType Leaf)) {
        $toWrite = $freshJson
    } else {
        try {
            $raw = [System.IO.File]::ReadAllText($prefPath, [System.Text.Encoding]::UTF8)
            $trimmed = $raw.Trim()
            if ([string]::IsNullOrWhiteSpace($trimmed) -or -not $trimmed.StartsWith('{')) {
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
                        $updated = [regex]::Replace($updated, '"intl"\s*:\s*\{\s*\}', ('"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '"}'), 1)
                    } elseif ($updated -match '"intl"\s*:\s*\{') {
                        $updated = [regex]::Replace($updated, '"intl"\s*:\s*\{', ('"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '",'), 1)
                    } elseif ($trimmed -eq '{}') {
                        $updated = $freshJson
                    } else {
                        $idx = $updated.IndexOf('{')
                        $updated = $updated.Substring(0, $idx + 1) + '"intl":{"accept_languages":"' + $safeLangs + '","selected_languages":"' + $safeLangs + '"},' + $updated.Substring($idx + 1)
                    }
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
    $recvBuf = New-Object byte[] 65536
    $recvSeg = New-Object System.ArraySegment[byte] -ArgumentList @(,$recvBuf)

    while ($ws.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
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
    $raw = Get-AegisStandaloneBrowserGuardScript
    $text = ($raw -replace "`r?`n", "`r`n").TrimEnd() + "`r`n"
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $preamble = $utf8Bom.GetPreamble()
    $body = $utf8Bom.GetBytes($text)
    $all = New-Object byte[] ($preamble.Length + $body.Length)
    [Array]::Copy($preamble, 0, $all, 0, $preamble.Length)
    [Array]::Copy($body, 0, $all, $preamble.Length, $body.Length)
    Write-AegisFileAtomic -Path $Path -Bytes $all
}
