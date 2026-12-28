#Requires -Version 5.1
Set-StrictMode -Version 2.0

function Format-NormalizedProxyUrl {
    param(
        [string]$Raw,
        [string]$DefaultScheme = 'http'
    )
    if ([string]::IsNullOrWhiteSpace($Raw)) { return '' }
    $v = $Raw.Trim()
    if ($v -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
        $v = "${DefaultScheme}://$v"
    }
    return $v
}

function Format-RedactedProxyDisplay {
    param([string]$ProxyUrl)
    if ([string]::IsNullOrWhiteSpace($ProxyUrl)) { return '' }
    try {
        $u = [System.Uri]$ProxyUrl
        if (-not [string]::IsNullOrWhiteSpace($u.UserInfo)) {
            return ('{0}://***@{1}:{2}' -f $u.Scheme, $u.Host, $u.Port)
        }
        return ('{0}://{1}:{2}' -f $u.Scheme, $u.Host, $u.Port)
    } catch {
        return '(configured)'
    }
}

function Get-AegisSystemProxy {
    $httpProxy = ''
    $httpsProxy = ''
    $socksProxy = ''
    $pacUrl = ''
    $source = 'none'

    $regPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    try {
        if (Test-Path -LiteralPath $regPath) {
            $props = Get-ItemProperty -LiteralPath $regPath -ErrorAction SilentlyContinue
            if ($null -ne $props) {
                $autoCfg = [string](Get-AegisProp $props 'AutoConfigURL' '')
                if (-not [string]::IsNullOrWhiteSpace($autoCfg)) {
                    $pacUrl = $autoCfg.Trim()
                }
                $enabled = [int](Get-AegisProp $props 'ProxyEnable' 0)
                $server = [string](Get-AegisProp $props 'ProxyServer' '')
                if ($enabled -eq 1 -and -not [string]::IsNullOrWhiteSpace($server)) {
                    $source = 'wininet_registry'
                    if ($server -notmatch '=') {
                        $norm = Format-NormalizedProxyUrl -Raw $server -DefaultScheme 'http'
                        $httpProxy = $norm
                        $httpsProxy = $norm
                    } else {
                        $parts = @($server.Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                        foreach ($part in $parts) {
                            $kv = $part.Split('=', 2)
                            if ($kv.Count -ne 2) { continue }
                            $schemeKey = $kv[0].Trim().ToLowerInvariant()
                            $val = $kv[1].Trim()
                            if ([string]::IsNullOrWhiteSpace($val)) { continue }
                            switch ($schemeKey) {
                                'http'  { $httpProxy = Format-NormalizedProxyUrl -Raw $val -DefaultScheme 'http' }
                                'https' { $httpsProxy = Format-NormalizedProxyUrl -Raw $val -DefaultScheme 'http' }
                                'socks' { $socksProxy = Format-NormalizedProxyUrl -Raw $val -DefaultScheme 'socks5' }
                            }
                        }
                        if ([string]::IsNullOrWhiteSpace($httpsProxy) -and -not [string]::IsNullOrWhiteSpace($httpProxy)) {
                            $httpsProxy = $httpProxy
                        }
                        if ([string]::IsNullOrWhiteSpace($httpProxy) -and -not [string]::IsNullOrWhiteSpace($socksProxy)) {
                            $httpProxy = $socksProxy
                            $httpsProxy = $socksProxy
                        }
                    }
                }
            }
        }
    } catch {
    }

    if ([string]::IsNullOrWhiteSpace($httpsProxy)) {
        try {
            $sysWebProxy = [System.Net.WebRequest]::GetSystemWebProxy()
            if ($null -ne $sysWebProxy) {
                $targetUri = [System.Uri]'https://api.anthropic.com/'
                if (-not $sysWebProxy.IsBypassed($targetUri)) {
                    $proxyUri = $sysWebProxy.GetProxy($targetUri)
                    if ($null -ne $proxyUri -and $proxyUri.Host -ne $targetUri.Host) {
                        $resolved = $proxyUri.AbsoluteUri.TrimEnd('/')
                        $httpProxy = $resolved
                        $httpsProxy = $resolved
                        $source = if (-not [string]::IsNullOrWhiteSpace($pacUrl)) { 'pac_autoconfig' } else { 'system_webproxy' }
                    }
                }
            }
        } catch {
        }
    }

    $envHttp = ''
    foreach ($varName in @('HTTPS_PROXY', 'https_proxy', 'HTTP_PROXY', 'http_proxy', 'ALL_PROXY', 'all_proxy')) {
        $val = [Environment]::GetEnvironmentVariable($varName, 'Process')
        if (-not [string]::IsNullOrWhiteSpace($val)) {
            $envHttp = Format-NormalizedProxyUrl -Raw $val -DefaultScheme 'http'
            break
        }
    }

    if ([string]::IsNullOrWhiteSpace($httpsProxy) -and -not [string]::IsNullOrWhiteSpace($envHttp)) {
        $httpProxy = $envHttp
        $httpsProxy = $envHttp
        $source = 'process_env'
    }

    $configured = (-not [string]::IsNullOrWhiteSpace($httpProxy) -or -not [string]::IsNullOrWhiteSpace($httpsProxy))
    return [PSCustomObject]@{
        Configured  = $configured
        Source      = $source
        Http        = $httpProxy
        Https       = $(if (-not [string]::IsNullOrWhiteSpace($httpsProxy)) { $httpsProxy } else { $httpProxy })
        Socks       = $socksProxy
        PacUrl      = $pacUrl
        Display     = Format-RedactedProxyDisplay -ProxyUrl $(if (-not [string]::IsNullOrWhiteSpace($httpsProxy)) { $httpsProxy } else { $httpProxy })
    }
}

function Get-AegisHiddenProxyAudit {
    $findings = New-Object System.Collections.Generic.List[object]

    # 1. Current process environment variables
    foreach ($varName in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy', 'NPM_CONFIG_PROXY', 'NPM_CONFIG_HTTPS_PROXY')) {
        $v = [Environment]::GetEnvironmentVariable($varName, 'Process')
        if (-not [string]::IsNullOrWhiteSpace($v)) {
            [void]$findings.Add([PSCustomObject]@{
                Kind     = 'env'
                Location = "env:$varName"
                Line     = 0
                Summary  = Format-RedactedProxyDisplay -ProxyUrl $v
            })
        }
    }

    # 2. User-level persistent Windows Environment variables
    foreach ($varName in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'NPM_CONFIG_PROXY', 'NPM_CONFIG_HTTPS_PROXY')) {
        $uv = [Environment]::GetEnvironmentVariable($varName, 'User')
        if (-not [string]::IsNullOrWhiteSpace($uv)) {
            [void]$findings.Add([PSCustomObject]@{
                Kind     = 'user_env'
                Location = "HKCU\Environment:$varName"
                Line     = 0
                Summary  = Format-RedactedProxyDisplay -ProxyUrl $uv
            })
        }
    }

    $userHome = $env:USERPROFILE

    # 3. Git config files
    foreach ($gitCfg in @(
        (Join-Path $userHome '.gitconfig'),
        (Join-Path $userHome '.config\git\config')
    )) {
        $safe = Test-AegisSafeRegularFile -Path $gitCfg -MaxBytes 1048576
        if (-not $safe.Ok -or -not $safe.Exists) { continue }
        $lines = @([System.IO.File]::ReadAllLines($gitCfg, [System.Text.Encoding]::UTF8))
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $ln = $lines[$i].Trim()
            if ($ln.StartsWith('#') -or $ln.StartsWith(';')) { continue }
            if ($ln -match '(?i)^\s*proxy\s*=\s*(.+)$') {
                [void]$findings.Add([PSCustomObject]@{
                    Kind     = 'gitconfig'
                    Location = $gitCfg
                    Line     = ($i + 1)
                    Summary  = Format-RedactedProxyDisplay -ProxyUrl $Matches[1].Trim()
                })
            }
        }
    }

    # 4. npmrc
    $npmrc = Join-Path $userHome '.npmrc'
    $safeNpm = Test-AegisSafeRegularFile -Path $npmrc -MaxBytes 1048576
    if ($safeNpm.Ok -and $safeNpm.Exists) {
        $lines = @([System.IO.File]::ReadAllLines($npmrc, [System.Text.Encoding]::UTF8))
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $ln = $lines[$i].Trim()
            if ($ln.StartsWith('#') -or $ln.StartsWith(';')) { continue }
            if ($ln -match '(?i)^\s*(https?-proxy|proxy)\s*=\s*(.+)$') {
                [void]$findings.Add([PSCustomObject]@{
                    Kind     = 'npmrc'
                    Location = $npmrc
                    Line     = ($i + 1)
                    Summary  = Format-RedactedProxyDisplay -ProxyUrl $Matches[2].Trim()
                })
            }
        }
    }

    # 5. Shell & PowerShell profiles
    $shellFiles = New-Object System.Collections.Generic.List[string]
    foreach ($rel in @('.bashrc', '.bash_profile', '.profile', '.zshrc', '.zprofile', '.zshenv', '.config\fish\config.fish')) {
        [void]$shellFiles.Add((Join-Path $userHome $rel))
    }
    try {
        if (-not [string]::IsNullOrWhiteSpace($PROFILE)) {
            [void]$shellFiles.Add([string]$PROFILE)
        }
    } catch {
    }

    foreach ($sf in $shellFiles) {
        $safeSf = Test-AegisSafeRegularFile -Path $sf -MaxBytes 1048576
        if (-not $safeSf.Ok -or -not $safeSf.Exists) { continue }
        $lines = @([System.IO.File]::ReadAllLines($sf, [System.Text.Encoding]::UTF8))
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $ln = $lines[$i].Trim()
            if ($ln.StartsWith('#') -or [string]::IsNullOrWhiteSpace($ln)) { continue }
            if ($ln -match '(?i)(http_proxy|https_proxy|all_proxy)\s*=|(\$env:(http_proxy|https_proxy|all_proxy))\s*=|set\s+-x\s+(http_proxy|https_proxy|all_proxy)\s+') {
                [void]$findings.Add([PSCustomObject]@{
                    Kind     = 'shell_profile'
                    Location = $sf
                    Line     = ($i + 1)
                    Summary  = 'proxy assignment'
                })
            }
        }
    }

    return @($findings.ToArray())
}

function Get-AegisLocalProxyPortAudit {
    param(
        [int[]]$ListeningPorts = $null
    )
    $catalog = @(
        [PSCustomObject]@{ Port = 7890;  Client = 'Clash / FlClash' },
        [PSCustomObject]@{ Port = 7891;  Client = 'Clash SOCKS' },
        [PSCustomObject]@{ Port = 7897;  Client = 'Clash Verge' },
        [PSCustomObject]@{ Port = 10808; Client = 'v2rayN / Xray' },
        [PSCustomObject]@{ Port = 10809; Client = 'v2rayN HTTP' },
        [PSCustomObject]@{ Port = 2080;  Client = 'NekoBox / Sing-box' },
        [PSCustomObject]@{ Port = 2081;  Client = 'NekoBox HTTP' }
    )

    $epMap = @{}
    if ($null -ne $ListeningPorts) {
        foreach ($lp in $ListeningPorts) {
            if ($lp -gt 0 -and $lp -le 65535) {
                if (-not $epMap.ContainsKey($lp)) {
                    $epMap[$lp] = New-Object System.Collections.Generic.List[string]
                }
                [void]$epMap[$lp].Add("127.0.0.1:$lp")
            }
        }
    } else {
        try {
            $ipProps = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties()
            if ($null -ne $ipProps) {
                foreach ($ep in @($ipProps.GetActiveTcpListeners())) {
                    if ($null -eq $ep) { continue }
                    $p = [int]$ep.Port
                    if (-not $epMap.ContainsKey($p)) {
                        $epMap[$p] = New-Object System.Collections.Generic.List[string]
                    }
                    $epStr = $ep.ToString()
                    if (-not $epMap[$p].Contains($epStr)) {
                        [void]$epMap[$p].Add($epStr)
                    }
                }
            }
        } catch {
        }
    }

    $hits = New-Object System.Collections.Generic.List[object]
    $summaryParts = New-Object System.Collections.Generic.List[string]
    foreach ($entry in $catalog) {
        $portNum = [int]$entry.Port
        if ($epMap.ContainsKey($portNum)) {
            [void]$hits.Add([PSCustomObject]@{
                Port      = $portNum
                Client    = [string]$entry.Client
                Endpoints = @($epMap[$portNum].ToArray())
            })
            [void]$summaryParts.Add("$portNum ($($entry.Client))")
        }
    }

    return [PSCustomObject]@{
        Exposed       = ($hits.Count -gt 0)
        ClashPort7890 = $epMap.ContainsKey(7890)
        Ports         = @($hits.ToArray())
        PortNumbers   = @($hits | ForEach-Object { [int]$_.Port })
        Summary       = ($summaryParts -join ', ')
    }
}
