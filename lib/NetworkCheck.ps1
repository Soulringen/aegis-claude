#Requires -Version 5.1
Set-StrictMode -Version 2.0

function New-AegisCurlStartInfo {
    # Shared curl.exe ProcessStartInfo with the route-specific proxy environment.
    param(
        [string[]]$Arguments,
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'system',
        $SysProxy = $null
    )
    $curlExe = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path -LiteralPath $curlExe -PathType Leaf)) { return $null }

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $curlExe
    $quotedArgs = @($Arguments | ForEach-Object {
        if ($_ -match '[\s"]') {
            '"' + ($_.Replace('"', '\"')) + '"'
        } else {
            $_
        }
    })
    $psi.Arguments = ($quotedArgs -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $psi.CreateNoWindow = $true

    if ($RouteMode -eq 'direct') {
        foreach ($k in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy')) {
            if ($psi.EnvironmentVariables.ContainsKey($k)) {
                $psi.EnvironmentVariables.Remove($k)
            }
        }
        $psi.EnvironmentVariables['NO_PROXY'] = '*'
        $psi.EnvironmentVariables['no_proxy'] = '*'
    } else {
        if ($null -ne $SysProxy -and $SysProxy.Configured) {
            if (-not [string]::IsNullOrWhiteSpace($SysProxy.Http)) {
                $psi.EnvironmentVariables['HTTP_PROXY'] = $SysProxy.Http
            }
            if (-not [string]::IsNullOrWhiteSpace($SysProxy.Https)) {
                $psi.EnvironmentVariables['HTTPS_PROXY'] = $SysProxy.Https
            }
            $psi.EnvironmentVariables['NO_PROXY'] = '127.0.0.1,localhost,::1'
        }
    }
    return $psi
}

function Invoke-AegisCurl {
    param(
        [string[]]$Arguments,
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'system',
        $SysProxy = $null,
        [int]$TimeoutMs = 13000
    )
    $psi = New-AegisCurlStartInfo -Arguments $Arguments -RouteMode $RouteMode -SysProxy $SysProxy
    if ($null -eq $psi) {
        return [PSCustomObject]@{ Ok = $false; ExitCode = -1; Output = ''; Error = 'curl_missing' }
    }

    try {
        $proc = [System.Diagnostics.Process]::Start($psi)
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit($TimeoutMs)) {
            try { $proc.Kill() } catch {}
            return [PSCustomObject]@{ Ok = $false; ExitCode = 124; Output = ''; Error = 'timeout' }
        }
        $proc.WaitForExit()
        $stdout = [string]$outTask.GetAwaiter().GetResult()
        $stderr = [string]$errTask.GetAwaiter().GetResult()
        if ($stdout.Length -gt 262144) { $stdout = $stdout.Substring(0, 262144) }
        return [PSCustomObject]@{
            Ok       = ($proc.ExitCode -eq 0)
            ExitCode = $proc.ExitCode
            Output   = $stdout
            Error    = $stderr.Trim()
        }
    } catch {
        return [PSCustomObject]@{ Ok = $false; ExitCode = -2; Output = ''; Error = $_.Exception.Message }
    }
}

function Invoke-AegisCloudflareTrace {
    param(
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'system',
        $SysProxy = $null,
        [switch]$IPv6
    )
    $argsList = New-Object System.Collections.Generic.List[string]
    foreach ($a in @('-q', '--silent', '--show-error', '--proto', '=https', '--tlsv1.2', '--ssl-revoke-best-effort', '--connect-timeout', '5', '--max-time', '10', '--user-agent', 'AegisClaude/2.0')) {
        [void]$argsList.Add($a)
    }
    if ($IPv6) { [void]$argsList.Add('--ipv6') }
    [void]$argsList.Add('--url')
    [void]$argsList.Add('https://cloudflare.com/cdn-cgi/trace')

    $res = Invoke-AegisCurl -Arguments @($argsList.ToArray()) -RouteMode $RouteMode -SysProxy $SysProxy -TimeoutMs 12000
    if (-not $res.Ok -or [string]::IsNullOrWhiteSpace($res.Output)) {
        return [PSCustomObject]@{
            Ok    = $false
            Error = $(if (-not [string]::IsNullOrWhiteSpace($res.Error)) { $res.Error } else { "exit_$($res.ExitCode)" })
            Ip    = ''
            Loc   = ''
            Colo  = ''
            Http  = ''
            Tls   = ''
        }
    }

    $map = @{}
    foreach ($line in @($res.Output -split "`r?`n")) {
        if ($line -match '^([a-zA-Z0-9_]+)=(.*)$') {
            $map[$Matches[1]] = $Matches[2].Trim()
        }
    }
    $ip = if ($map.ContainsKey('ip')) { $map['ip'] } else { '' }
    $loc = if ($map.ContainsKey('loc')) { $map['loc'].ToUpperInvariant() } else { '' }
    $colo = if ($map.ContainsKey('colo')) { $map['colo'].ToUpperInvariant() } else { '' }
    if ($loc -notmatch '^[A-Z]{2}$') { $loc = '' }
    if ($colo -notmatch '^[A-Z0-9-]{2,16}$') { $colo = '' }

    if ([string]::IsNullOrWhiteSpace($ip)) {
        return [PSCustomObject]@{ Ok = $false; Error = 'malformed_trace'; Ip = ''; Loc = ''; Colo = ''; Http = ''; Tls = '' }
    }

    return [PSCustomObject]@{
        Ok    = $true
        Error = ''
        Ip    = $ip
        Loc   = $loc
        Colo  = $colo
        Http  = $(if ($map.ContainsKey('http')) { $map['http'] } else { '' })
        Tls   = $(if ($map.ContainsKey('tls')) { $map['tls'] } else { '' })
    }
}

function Test-AegisAnthropicRoute {
    param(
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'system',
        $SysProxy = $null
    )
    $curlArgs = @(
        '-q', '--silent', '--show-error', '--proto', '=https', '--tlsv1.2', '--ssl-revoke-best-effort',
        '--connect-timeout', '6', '--max-time', '12',
        '--request', 'POST',
        '--header', 'content-type: application/json',
        '--header', 'anthropic-version: 2023-06-01',
        '--data', '{}',
        '--write-out', '\n__http_status__:%{http_code}',
        '--url', 'https://api.anthropic.com/v1/messages'
    )
    $res = Invoke-AegisCurl -Arguments $curlArgs -RouteMode $RouteMode -SysProxy $SysProxy -TimeoutMs 15000
    $httpCode = 0
    $body = $res.Output
    if ($res.Output -match '(?s)^(.*)\r?\n__http_status__:(\d{3})\s*$') {
        $body = $Matches[1]
        $httpCode = [int]$Matches[2]
    }

    if ($httpCode -in @(400, 401, 409, 422, 429) -or ($httpCode -ge 200 -and $httpCode -le 204)) {
        return [PSCustomObject]@{
            Allowed  = $true
            Status   = 'allowed'
            HttpCode = $httpCode
            Detail   = "HTTP $httpCode"
        }
    }
    if ($httpCode -eq 403) {
        $notAllowed = ($body -match 'Request not allowed' -or $body -match 'forbidden')
        return [PSCustomObject]@{
            Allowed  = $false
            Status   = 'blocked_by_anthropic'
            HttpCode = 403
            Detail   = $(if ($notAllowed) { 'HTTP 403: Request not allowed (region/IP blocked)' } else { 'HTTP 403 Forbidden' })
        }
    }
    return [PSCustomObject]@{
        Allowed  = $false
        Status   = 'unreachable'
        HttpCode = $httpCode
        Detail   = $(if ($httpCode -gt 0) { "HTTP $httpCode" } elseif (-not [string]::IsNullOrWhiteSpace($res.Error)) { $res.Error } else { 'connection_failed' })
    }
}

function Test-ValidIanaTimezone {
    param([string]$Tz)
    if ([string]::IsNullOrWhiteSpace($Tz)) { return $false }
    if ($Tz.Contains('..')) { return $false }
    return ($Tz -cmatch '^[A-Za-z0-9/_+-]{2,64}$')
}

function Convert-CountryToLocale {
    param([string]$CountryCode)
    switch ($CountryCode.ToUpperInvariant()) {
        'AU' { return 'en_AU.UTF-8' }
        'CA' { return 'en_CA.UTF-8' }
        'GB' { return 'en_GB.UTF-8' }
        'HK' { return 'en_HK.UTF-8' }
        'IE' { return 'en_IE.UTF-8' }
        'IN' { return 'en_IN.UTF-8' }
        'NZ' { return 'en_NZ.UTF-8' }
        'PH' { return 'en_PH.UTF-8' }
        'SG' { return 'en_SG.UTF-8' }
        'US' { return 'en_US.UTF-8' }
        'ZA' { return 'en_ZA.UTF-8' }
        default { return 'en_US.UTF-8' }
    }
}

function Get-CountryFallbackTimezone {
    param([string]$CountryCode)
    switch ($CountryCode.ToUpperInvariant()) {
        'NL' { return 'Europe/Amsterdam' }
        'DE' { return 'Europe/Berlin' }
        'FR' { return 'Europe/Paris' }
        'GB' { return 'Europe/London' }
        'IE' { return 'Europe/Dublin' }
        'PL' { return 'Europe/Warsaw' }
        'FI' { return 'Europe/Helsinki' }
        'SE' { return 'Europe/Stockholm' }
        'NO' { return 'Europe/Oslo' }
        'CH' { return 'Europe/Zurich' }
        'AT' { return 'Europe/Vienna' }
        'ES' { return 'Europe/Madrid' }
        'IT' { return 'Europe/Rome' }
        'CZ' { return 'Europe/Prague' }
        'RO' { return 'Europe/Bucharest' }
        'LT' { return 'Europe/Vilnius' }
        'LV' { return 'Europe/Riga' }
        'EE' { return 'Europe/Tallinn' }
        'TR' { return 'Europe/Istanbul' }
        'IL' { return 'Asia/Jerusalem' }
        'AE' { return 'Asia/Dubai' }
        'SG' { return 'Asia/Singapore' }
        'JP' { return 'Asia/Tokyo' }
        'KR' { return 'Asia/Seoul' }
        'HK' { return 'Asia/Hong_Kong' }
        'IN' { return 'Asia/Kolkata' }
        'KZ' { return 'Asia/Almaty' }
        'US' { return 'America/New_York' }
        'CA' { return 'America/Toronto' }
        'BR' { return 'America/Sao_Paulo' }
        'AU' { return 'Australia/Sydney' }
        'NZ' { return 'Pacific/Auckland' }
        default { return 'UTC' }
    }
}

function Get-AegisGeoRegion {
    param(
        [string]$CloudflareLoc,
        [ValidateSet('system', 'direct')]
        [string]$RouteMode,
        $SysProxy,
        [string]$IpApiTimezone = '',
        [string]$IpApiCountry = ''
    )
    $curlArgs = @('-q', '--silent', '--show-error', '--proto', '=https', '--tlsv1.2', '--ssl-revoke-best-effort', '--connect-timeout', '5', '--max-time', '8', '--url', 'https://reallyfreegeoip.org/json/')
    $res = Invoke-AegisCurl -Arguments $curlArgs -RouteMode $RouteMode -SysProxy $SysProxy -TimeoutMs 10000

    $geoCountry = ''
    $geoTz = ''
    if ($res.Ok -and -not [string]::IsNullOrWhiteSpace($res.Output)) {
        try {
            $j = $res.Output | ConvertFrom-Json
            $geoCountry = ([string](Get-AegisProp $j 'country_code' (Get-AegisProp $j 'countryCode' ''))).ToUpperInvariant()
            $geoTz = [string](Get-AegisProp $j 'time_zone' (Get-AegisProp $j 'timezone' ''))
        } catch {
        }
    }

    if ([string]::IsNullOrWhiteSpace($geoCountry) -and $IpApiCountry -match '^[A-Za-z]{2}$') {
        $geoCountry = $IpApiCountry.ToUpperInvariant()
        $geoTz = $IpApiTimezone
    }
    if ($geoCountry -notmatch '^[A-Z]{2}$') { $geoCountry = '' }

    if (-not [string]::IsNullOrWhiteSpace($CloudflareLoc) -and -not [string]::IsNullOrWhiteSpace($geoCountry) -and $CloudflareLoc -ne $geoCountry) {
        return [PSCustomObject]@{
            Disagreement   = $true
            CloudflareLoc  = $CloudflareLoc
            GeoCountry     = $geoCountry
            Timezone       = 'UTC'
            Locale         = 'en_US.UTF-8'
        }
    }

    $effectiveCountry = if (-not [string]::IsNullOrWhiteSpace($CloudflareLoc)) { $CloudflareLoc } else { $geoCountry }
    $tz = if (Test-ValidIanaTimezone -Tz $geoTz) { $geoTz } elseif (Test-ValidIanaTimezone -Tz $IpApiTimezone) { $IpApiTimezone } else { Get-CountryFallbackTimezone -CountryCode $effectiveCountry }
    $sensitiveIana = @(
        'Europe/Moscow', 'Europe/Minsk', 'Europe/Kaliningrad', 'Europe/Samara', 'Europe/Volgograd',
        'Asia/Yekaterinburg', 'Asia/Omsk', 'Asia/Novosibirsk', 'Asia/Krasnoyarsk', 'Asia/Irkutsk',
        'Asia/Yakutsk', 'Asia/Vladivostok', 'Asia/Shanghai', 'Asia/Urumqi', 'Asia/Tehran', 'Asia/Pyongyang'
    )
    if ($effectiveCountry -in @('RU', 'BY', 'CN', 'IR', 'KP', 'SY', 'CU') -or ($sensitiveIana -contains $tz)) {
        $tz = 'UTC'
    }
    $locale = if (-not [string]::IsNullOrWhiteSpace($effectiveCountry) -and $effectiveCountry -notin @('RU', 'BY', 'CN', 'IR', 'KP', 'SY', 'CU')) { Convert-CountryToLocale -CountryCode $effectiveCountry } else { 'en_US.UTF-8' }

    return [PSCustomObject]@{
        Disagreement   = $false
        CloudflareLoc  = $CloudflareLoc
        GeoCountry     = $geoCountry
        Timezone       = $tz
        Locale         = $locale
    }
}

function Test-AegisUdpStun {
    param([string]$ExpectedHttpsIp = '')
    $udp = $null
    try {
        $stunIp = $null
        try {
            $addrs = @([System.Net.Dns]::GetHostAddresses('stun.l.google.com') | Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork })
            if ($addrs.Count -gt 0) { $stunIp = $addrs[0] }
        } catch {
        }
        if ($null -eq $stunIp) {
            $stunIp = [System.Net.IPAddress]::Parse('74.125.250.129')
        }

        # 20-byte RFC 5389 STUN Binding Request
        $req = New-Object byte[] 20
        $req[0] = 0x00; $req[1] = 0x01 # Binding Request
        $req[2] = 0x00; $req[3] = 0x00 # Length 0
        $req[4] = 0x21; $req[5] = 0x12; $req[6] = 0xA4; $req[7] = 0x42 # Magic Cookie
        $txId = New-Object byte[] 12
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        try { $rng.GetBytes($txId) } finally { $rng.Dispose() }
        [Array]::Copy($txId, 0, $req, 8, 12)

        $udp = New-Object System.Net.Sockets.UdpClient([System.Net.Sockets.AddressFamily]::InterNetwork)
        $udp.Client.ReceiveTimeout = 3000
        $udp.Client.SendTimeout = 3000
        $endpoint = New-Object System.Net.IPEndPoint($stunIp, 19302)
        [void]$udp.Send($req, $req.Length, $endpoint)

        $remoteEp = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
        $resp = $udp.Receive([ref]$remoteEp)
        if ($null -eq $resp -or $resp.Length -lt 20) {
            return [PSCustomObject]@{ Status = 'not_available'; MaskedIp = '' }
        }
        # 0x0101 = Binding Success Response + magic cookie + transaction ID check
        if ($resp[0] -ne 0x01 -or $resp[1] -ne 0x01) {
            return [PSCustomObject]@{ Status = 'not_available'; MaskedIp = '' }
        }
        if ($resp[4] -ne 0x21 -or $resp[5] -ne 0x12 -or $resp[6] -ne 0xA4 -or $resp[7] -ne 0x42) {
            return [PSCustomObject]@{ Status = 'not_available'; MaskedIp = '' }
        }
        for ($t = 0; $t -lt 12; $t++) {
            if ($resp[8 + $t] -ne $txId[$t]) {
                return [PSCustomObject]@{ Status = 'not_available'; MaskedIp = '' }
            }
        }

        $mappedIp = ''
        $fallbackIp = ''
        $offset = 20
        while (($offset + 4) -le $resp.Length) {
            $attrType = ([int]$resp[$offset] -shl 8) -bor [int]$resp[$offset + 1]
            $attrLen  = ([int]$resp[$offset + 2] -shl 8) -bor [int]$resp[$offset + 3]
            $valStart = $offset + 4
            if (($valStart + $attrLen) -gt $resp.Length) { break }

            if ($attrType -eq 0x0020 -and $attrLen -ge 8 -and $resp[$valStart + 1] -eq 0x01) {
                $b0 = $resp[$valStart + 4] -bxor 0x21
                $b1 = $resp[$valStart + 5] -bxor 0x12
                $b2 = $resp[$valStart + 6] -bxor 0xA4
                $b3 = $resp[$valStart + 7] -bxor 0x42
                $mappedIp = "$b0.$b1.$b2.$b3"
                break
            } elseif ($attrType -eq 0x0001 -and $attrLen -ge 8 -and $resp[$valStart + 1] -eq 0x01) {
                $fallbackIp = "$($resp[$valStart + 4]).$($resp[$valStart + 5]).$($resp[$valStart + 6]).$($resp[$valStart + 7])"
            }

            $padded = ($attrLen + 3) -band (-bnot 3)
            $offset = $valStart + $padded
        }

        $foundIp = if (-not [string]::IsNullOrWhiteSpace($mappedIp)) { $mappedIp } else { $fallbackIp }
        if ([string]::IsNullOrWhiteSpace($foundIp)) {
            return [PSCustomObject]@{ Status = 'not_available'; MaskedIp = '' }
        }

        $masked = Format-MaskedIP -IP $foundIp
        if (-not [string]::IsNullOrWhiteSpace($ExpectedHttpsIp) -and $foundIp -eq $ExpectedHttpsIp.Trim()) {
            return [PSCustomObject]@{ Status = 'same_as_https'; MaskedIp = $masked }
        }
        return [PSCustomObject]@{ Status = 'different_from_https'; MaskedIp = $masked }
    } catch {
        return [PSCustomObject]@{ Status = 'not_available'; MaskedIp = '' }
    } finally {
        if ($null -ne $udp) {
            try { $udp.Close() } catch {}
        }
    }
}

function Get-AegisCymruAsn {
    param([string]$IPv4)
    if ($IPv4 -notmatch '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') {
        return $null
    }
    $rev = "$($Matches[4]).$($Matches[3]).$($Matches[2]).$($Matches[1]).origin.asn.cymru.com"
    try {
        $txt = @(Resolve-DnsName -Name $rev -Type TXT -ErrorAction Stop)
        foreach ($rec in $txt) {
            $s = [string](Get-AegisProp $rec 'Strings' '')
            if ($s -match '^\s*(\d+)\s*\|\s*[^|]+\|\s*([A-Z]{2})\s*\|') {
                $asnNum = $Matches[1]
                $cc = $Matches[2]
                $org = ''
                try {
                    $asRecs = @(Resolve-DnsName -Name "AS${asnNum}.asn.cymru.com" -Type TXT -ErrorAction Stop)
                    if ($asRecs.Count -gt 0) {
                        $asStr = [string](Get-AegisProp $asRecs[0] 'Strings' '')
                        $parts = @($asStr.Split('|'))
                        if ($parts.Count -ge 5) { $org = $parts[$parts.Count - 1].Trim() }
                    }
                } catch {
                }
                return [PSCustomObject]@{ Asn = "AS$asnNum"; Country = $cc; Org = $org }
            }
        }
    } catch {
    }
    return $null
}

function Get-AegisNetworkClassification {
    param(
        [string]$AsnType,
        [string]$CompanyType,
        [string]$OrgName,
        [bool]$FlagDatacenter
    )
    if ($FlagDatacenter -or $AsnType -eq 'hosting' -or $CompanyType -eq 'hosting') {
        return 'datacenter'
    }
    $lower = ([string]$OrgName).ToLowerInvariant()
    foreach ($kw in @('amazon', 'azure', 'cloud', 'digitalocean', 'linode', 'vultr', 'ovh', 'hetzner', 'host', 'datacenter', 'data center', 'colo', 'choopa', 'oracle', 'leaseweb', 'contabo', 'melbicom', 'aeza', 'selectel', 'vps', 'vds', 'server')) {
        if ($lower.Contains($kw)) { return 'datacenter' }
    }
    foreach ($mkw in @('mobile', 'wireless', 'cellular', 'telecom mobile')) {
        if ($lower.Contains($mkw)) { return 'mobile' }
    }
    return 'isp'
}

function Get-AegisIpReputation {
    param(
        [string]$EgressIp,
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'system',
        $SysProxy = $null
    )
    if ([string]::IsNullOrWhiteSpace($EgressIp)) {
        return [PSCustomObject]@{
            Available = $false; NetworkType = 'unknown'; Asn = ''; Org = ''; Country = ''; Timezone = ''
            IsVpn = $false; IsProxy = $false; IsTor = $false; IsDatacenter = $false; IsAbuser = $false
        }
    }

    $curlArgs = @(
        '-q', '--silent', '--show-error', '--proto', '=https', '--tlsv1.2', '--ssl-revoke-best-effort',
        '--connect-timeout', '5', '--max-time', '9',
        '--header', 'Accept: application/json',
        '--url', ("https://api.ipapi.is/?q=" + [Uri]::EscapeDataString($EgressIp))
    )
    $res = Invoke-AegisCurl -Arguments $curlArgs -RouteMode $RouteMode -SysProxy $SysProxy -TimeoutMs 11000
    if ($res.Ok -and -not [string]::IsNullOrWhiteSpace($res.Output)) {
        try {
            $j = $res.Output | ConvertFrom-Json
            $asnProp = Get-AegisProp $j 'asn' $null
            $compProp = Get-AegisProp $j 'company' $null
            $locObj = Get-AegisProp $j 'location' $null

            $asnStr = ''
            $asnOrg = ''
            $asnType = ''
            if ($asnProp -is [string]) {
                if ($asnProp -match '^(AS\d+)\s*(.*)$') {
                    $asnStr = $Matches[1]
                    $asnOrg = $Matches[2].Trim()
                } else {
                    $asnOrg = $asnProp.Trim()
                }
            } elseif ($null -ne $asnProp) {
                $asnNum = Get-AegisProp $asnProp 'asn' ''
                if (-not [string]::IsNullOrWhiteSpace([string]$asnNum)) { $asnStr = "AS$asnNum" }
                $asnOrg = [string](Get-AegisProp $asnProp 'org' '')
                $asnType = ([string](Get-AegisProp $asnProp 'type' '')).ToLowerInvariant()
            }

            $compName = ''
            $compType = ''
            if ($compProp -is [string]) {
                $compName = $compProp.Trim()
            } elseif ($null -ne $compProp) {
                $compName = [string](Get-AegisProp $compProp 'name' '')
                $compType = ([string](Get-AegisProp $compProp 'type' '')).ToLowerInvariant()
            }
            $orgLabel = if (-not [string]::IsNullOrWhiteSpace($asnOrg)) { $asnOrg } else { $compName }

            $isVpn = [bool](Get-AegisProp $j 'is_vpn' $false)
            $isProxy = [bool](Get-AegisProp $j 'is_proxy' $false)
            $isTor = [bool](Get-AegisProp $j 'is_tor' $false)
            $isDc = [bool](Get-AegisProp $j 'is_datacenter' $false)
            $isAbuser = [bool](Get-AegisProp $j 'is_abuser' $false)
            $cc = ([string](Get-AegisProp $locObj 'country_code' (Get-AegisProp $j 'country' ''))).ToUpperInvariant()
            $tz = [string](Get-AegisProp $locObj 'timezone' (Get-AegisProp $j 'timezone' ''))

            $netClass = Get-AegisNetworkClassification -AsnType $asnType -CompanyType $compType -OrgName $orgLabel -FlagDatacenter $isDc
            return [PSCustomObject]@{
                Available    = $true
                NetworkType  = $netClass
                Asn          = $asnStr
                Org          = $orgLabel
                Country      = $cc
                Timezone     = $tz
                IsVpn        = $isVpn
                IsProxy      = $isProxy
                IsTor        = $isTor
                IsDatacenter = ($netClass -eq 'datacenter')
                IsAbuser     = $isAbuser
            }
        } catch {
        }
    }

    # Fallback 1: whatismyip.ai
    $fbArgs = @('-q', '--silent', '--show-error', '--proto', '=https', '--tlsv1.2', '--ssl-revoke-best-effort', '--connect-timeout', '5', '--max-time', '8', '--url', 'https://whatismyip.ai/api/ip')
    $fb = Invoke-AegisCurl -Arguments $fbArgs -RouteMode $RouteMode -SysProxy $SysProxy -TimeoutMs 10000
    if ($fb.Ok -and -not [string]::IsNullOrWhiteSpace($fb.Output)) {
        try {
            $fj = $fb.Output | ConvertFrom-Json
            $org = [string](Get-AegisProp $fj 'org' (Get-AegisProp $fj 'isp' ''))
            $asn = [string](Get-AegisProp $fj 'asn' '')
            $isHosting = [bool](Get-AegisProp $fj 'isHosting' $false)
            $netClass = Get-AegisNetworkClassification -AsnType '' -CompanyType '' -OrgName $org -FlagDatacenter $isHosting
            return [PSCustomObject]@{
                Available    = $true
                NetworkType  = $netClass
                Asn          = $asn
                Org          = $org
                Country      = ''
                Timezone     = ''
                IsVpn        = [bool](Get-AegisProp $fj 'isVpn' $false)
                IsProxy      = [bool](Get-AegisProp $fj 'isProxy' $false)
                IsTor        = [bool](Get-AegisProp $fj 'isTor' $false)
                IsDatacenter = ($netClass -eq 'datacenter')
                IsAbuser     = [bool](Get-AegisProp $fj 'isBlacklisted' $false)
            }
        } catch {
        }
    }

    # Fallback 2: Team Cymru DNS
    $cymru = Get-AegisCymruAsn -IPv4 $EgressIp
    if ($null -ne $cymru) {
        $netClass = Get-AegisNetworkClassification -AsnType '' -CompanyType '' -OrgName $cymru.Org -FlagDatacenter $false
        return [PSCustomObject]@{
            Available    = $true
            NetworkType  = $netClass
            Asn          = $cymru.Asn
            Org          = $cymru.Org
            Country      = $cymru.Country
            Timezone     = ''
            IsVpn        = $false
            IsProxy      = $false
            IsTor        = $false
            IsDatacenter = ($netClass -eq 'datacenter')
            IsAbuser     = $false
        }
    }

    return [PSCustomObject]@{
        Available = $false; NetworkType = 'unknown'; Asn = ''; Org = ''; Country = ''; Timezone = ''
        IsVpn = $false; IsProxy = $false; IsTor = $false; IsDatacenter = $false; IsAbuser = $false
    }
}

function Test-AegisDnsLeak {
    param(
        [string]$EgressCountry,
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'system',
        $SysProxy = $null
    )
    $resolverIp = ''
    try {
        $recs = @(Resolve-DnsName -Name 'o-o.myaddr.l.google.com' -Type TXT -ErrorAction Stop)
        foreach ($r in $recs) {
            $strs = @(Get-AegisProp $r 'Strings' @())
            foreach ($s in $strs) {
                $cand = ([string]$s).Trim('"').Trim()
                $parsedIp = $null
                if ($cand -notmatch '^edns' -and [System.Net.IPAddress]::TryParse($cand, [ref]$parsedIp)) {
                    $resolverIp = $cand
                    break
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($resolverIp)) { break }
        }
    } catch {
    }

    if ([string]::IsNullOrWhiteSpace($resolverIp)) {
        try {
            $nsOut = & nslookup.exe -type=txt o-o.myaddr.l.google.com 2>$null
            foreach ($ln in @($nsOut)) {
                if ($ln -match '"([0-9a-fA-F:.]{3,45})"') {
                    $cand = $Matches[1]
                    $parsedIp = $null
                    if ([System.Net.IPAddress]::TryParse($cand, [ref]$parsedIp)) {
                        $resolverIp = $cand
                        break
                    }
                }
            }
        } catch {
        }
    }

    if ([string]::IsNullOrWhiteSpace($resolverIp)) {
        return [PSCustomObject]@{ Status = 'unavailable'; ResolverCountry = ''; MaskedResolver = '' }
    }

    $resolverCountry = ''
    $cymru = Get-AegisCymruAsn -IPv4 $resolverIp
    if ($null -ne $cymru -and -not [string]::IsNullOrWhiteSpace($cymru.Country)) {
        $resolverCountry = $cymru.Country
    } else {
        $rep = Get-AegisIpReputation -EgressIp $resolverIp -RouteMode $RouteMode -SysProxy $SysProxy
        $resolverCountry = $rep.Country
    }

    $masked = Format-MaskedIP -IP $resolverIp
    if ([string]::IsNullOrWhiteSpace($resolverCountry) -or [string]::IsNullOrWhiteSpace($EgressCountry)) {
        return [PSCustomObject]@{ Status = 'observed'; ResolverCountry = $resolverCountry; MaskedResolver = $masked }
    }
    if ($resolverCountry -eq $EgressCountry) {
        return [PSCustomObject]@{ Status = 'same_country'; ResolverCountry = $resolverCountry; MaskedResolver = $masked }
    }
    # Common global Anycast resolvers (Cloudflare/Google/Quad9) often register US/AU in Cymru even from EU POPs unless country is blocked
    if ($resolverCountry -in @('RU', 'BY', 'CN', 'IR') -and $EgressCountry -notin @('RU', 'BY', 'CN', 'IR')) {
        return [PSCustomObject]@{ Status = 'country_mismatch'; ResolverCountry = $resolverCountry; MaskedResolver = $masked }
    }
    return [PSCustomObject]@{ Status = 'different_country_non_blocked'; ResolverCountry = $resolverCountry; MaskedResolver = $masked }
}

function Invoke-AegisNetworkCheck {
    param(
        [ValidateSet('auto', 'system', 'direct')]
        [string]$PreferredRoute = 'auto',
        [bool]$PersistObservation = $false,
        [scriptblock]$OnStep = $null
    )
    $stepState = @{ N = 0; Total = 4 }
    $notify = {
        param([string]$Ru, [string]$En)
        $stepState.N = [int]$stepState.N + 1
        if ($null -ne $OnStep) {
            & $OnStep ('[{0}/{1}] {2}' -f $stepState.N, $stepState.Total, (Select-Text $Ru $En))
        }
    }

    & $notify 'Проверка системного прокси и выхода через Cloudflare…' 'Checking system proxy and Cloudflare egress…'
    $sysProxy = Get-AegisSystemProxy

    $sysTrace = $null
    if ($sysProxy.Configured) {
        $sysTrace = Invoke-AegisCloudflareTrace -RouteMode 'system' -SysProxy $sysProxy
    }
    $directTrace = Invoke-AegisCloudflareTrace -RouteMode 'direct' -SysProxy $null

    & $notify 'Проверка доступности api.anthropic.com без расхода токенов…' 'Probing api.anthropic.com without spending tokens…'
    $sysAnthropic = $null
    if ($sysProxy.Configured) {
        $sysAnthropic = Test-AegisAnthropicRoute -RouteMode 'system' -SysProxy $sysProxy
    }
    $directAnthropic = Test-AegisAnthropicRoute -RouteMode 'direct' -SysProxy $null

    $chosenRoute = 'direct'
    $chosenTrace = $directTrace
    $chosenAnthropic = $directAnthropic

    if ($PreferredRoute -eq 'system') {
        $chosenRoute = 'system'
        $chosenTrace = if ($null -ne $sysTrace) { $sysTrace } else { $directTrace }
        $chosenAnthropic = if ($null -ne $sysAnthropic) { $sysAnthropic } else { $directAnthropic }
    } elseif ($PreferredRoute -eq 'direct') {
        $chosenRoute = 'direct'
    } else {
        # auto selection
        if ($sysProxy.Configured -and $null -ne $sysAnthropic -and $sysAnthropic.Allowed) {
            $chosenRoute = 'system'
            $chosenTrace = $sysTrace
            $chosenAnthropic = $sysAnthropic
        } elseif ($directAnthropic.Allowed) {
            $chosenRoute = 'direct'
            $chosenTrace = $directTrace
            $chosenAnthropic = $directAnthropic
        } elseif ($sysProxy.Configured -and $null -ne $sysTrace -and $sysTrace.Ok) {
            $chosenRoute = 'system'
            $chosenTrace = $sysTrace
            $chosenAnthropic = $sysAnthropic
        }
    }

    $proxyOnlyTunnel = $false
    if ($sysProxy.Configured -and $null -ne $sysTrace -and $sysTrace.Ok -and $directTrace.Ok) {
        if ($sysTrace.Loc -ne $directTrace.Loc -or $sysTrace.Ip -ne $directTrace.Ip) {
            $proxyOnlyTunnel = $true
        }
    }

    $egressIp = if ($null -ne $chosenTrace -and $chosenTrace.Ok) { $chosenTrace.Ip } else { '' }
    $egressLoc = if ($null -ne $chosenTrace -and $chosenTrace.Ok) { $chosenTrace.Loc } else { '' }
    $egressColo = if ($null -ne $chosenTrace -and $chosenTrace.Ok) { $chosenTrace.Colo } else { '' }

    & $notify 'Анализ репутации IP-адреса, ASN и часового пояса…' 'Inspecting IP reputation, ASN and GeoIP timezone…'
    $reputation = Get-AegisIpReputation -EgressIp $egressIp -RouteMode $chosenRoute -SysProxy $sysProxy
    $region = Get-AegisGeoRegion -CloudflareLoc $egressLoc -RouteMode $chosenRoute -SysProxy $sysProxy -IpApiTimezone $reputation.Timezone -IpApiCountry $reputation.Country

    & $notify 'Проверка утечек IPv6, UDP/WebRTC (STUN) и DNS…' 'Testing IPv6, UDP/WebRTC (STUN) and DNS leaks…'
    $v6Trace = Invoke-AegisCloudflareTrace -RouteMode $chosenRoute -SysProxy $sysProxy -IPv6
    $ipv6Status = 'not_available'
    $ipv6Loc = ''
    if ($v6Trace.Ok) {
        $ipv6Loc = $v6Trace.Loc
        if ($v6Trace.Ip -eq $egressIp -and $v6Trace.Loc -eq $egressLoc) {
            $ipv6Status = 'same_as_https'
        } elseif ($v6Trace.Loc -eq $egressLoc) {
            $ipv6Status = 'same_country_dualstack'
        } else {
            $ipv6Status = 'different_from_https'
        }
    }

    $stun = Test-AegisUdpStun -ExpectedHttpsIp $egressIp
    $dnsLeak = Test-AegisDnsLeak -EgressCountry $egressLoc -RouteMode $chosenRoute -SysProxy $sysProxy
    $stability = Get-AegisIPStability -RawIP $egressIp -CountryCode $egressLoc -PersistObservation $PersistObservation

    return [PSCustomObject]@{
        Timestamp             = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        IpAddressSuppressed   = $true
        SelectedRoute         = $chosenRoute
        RouteVerified         = [bool]($null -ne $chosenAnthropic -and $chosenAnthropic.Allowed)
        MaskedEgressIp        = Format-MaskedIP -IP $egressIp
        CountryCode           = $egressLoc
        CloudflareColo        = $egressColo
        ProxyConfigured       = $sysProxy.Configured
        ProxyDisplay          = $sysProxy.Display
        ProxySource           = $sysProxy.Source
        ProxyOnlySplit        = $proxyOnlyTunnel
        DirectCountry         = $(if ($directTrace.Ok) { $directTrace.Loc } else { '' })
        SystemCountry         = $(if ($null -ne $sysTrace -and $sysTrace.Ok) { $sysTrace.Loc } else { '' })
        AnthropicStatus       = $(if ($null -ne $chosenAnthropic) { $chosenAnthropic.Status } else { 'unreachable' })
        AnthropicHttpCode     = $(if ($null -ne $chosenAnthropic) { $chosenAnthropic.HttpCode } else { 0 })
        AnthropicDetail       = $(if ($null -ne $chosenAnthropic) { $chosenAnthropic.Detail } else { 'unreachable' })
        DirectAnthropicDetail = $directAnthropic.Detail
        SystemAnthropicDetail = $(if ($null -ne $sysAnthropic) { $sysAnthropic.Detail } else { 'not_configured' })
        RecommendedTimezone   = $region.Timezone
        RecommendedLocale     = $region.Locale
        RegionDisagreement    = $region.Disagreement
        GeoCountry            = $region.GeoCountry
        IPv6Status            = $ipv6Status
        IPv6Country           = $ipv6Loc
        UdpStunStatus         = $stun.Status
        UdpStunMaskedIp       = $stun.MaskedIp
        DnsStatus             = $dnsLeak.Status
        DnsResolverCountry    = $dnsLeak.ResolverCountry
        DnsMaskedResolver     = $dnsLeak.MaskedResolver
        NetworkType           = $reputation.NetworkType
        Asn                   = $reputation.Asn
        Org                   = $reputation.Org
        IsDatacenter          = $reputation.IsDatacenter
        IsTor                 = $reputation.IsTor
        IsAbuser              = $reputation.IsAbuser
        StabilityStatus       = $stability.Status
        PreviousCountry       = $stability.PreviousCountry
        ChangedCountry        = $stability.ChangedCountry
    }
}
