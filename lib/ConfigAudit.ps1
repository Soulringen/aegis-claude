#Requires -Version 5.1
Set-StrictMode -Version 2.0

function Get-AegisClaudeGlobalSettingsPath {
    $claudeDir = if (-not [string]::IsNullOrWhiteSpace($env:CLAUDE_CONFIG_DIR)) {
        [System.IO.Path]::GetFullPath($env:CLAUDE_CONFIG_DIR)
    } else {
        Join-Path $env:USERPROFILE '.claude'
    }
    return (Join-Path $claudeDir 'settings.json')
}

function Get-AegisClaudePrivacyEnvDefaults {
    return @(
        'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC',
        'DISABLE_TELEMETRY',
        'DO_NOT_TRACK',
        'DISABLE_ERROR_REPORTING',
        'CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY',
        'DISABLE_FEEDBACK_COMMAND',
        'DISABLE_BUG_COMMAND'
    )
}

function Test-AegisClaudeTelemetryHardened {
    param($EnvNode)
    if ($null -eq $EnvNode) { return $false }
    foreach ($k in @(Get-AegisClaudePrivacyEnvDefaults)) {
        $val = ([string](Get-AegisProp $EnvNode $k '')).Trim().ToLowerInvariant()
        if ($val -notin @('1', 'true')) {
            return $false
        }
    }
    return $true
}

function Get-AegisClaudeConfigPaths {
    param([string]$ProjectDir = '')
    $globalSettings = Get-AegisClaudeGlobalSettingsPath
    $claudeDir = Split-Path -Parent $globalSettings

    $paths = New-Object System.Collections.Generic.List[string]
    [void]$paths.Add($globalSettings)
    [void]$paths.Add((Join-Path $claudeDir 'settings.local.json'))

    if (-not [string]::IsNullOrWhiteSpace($ProjectDir) -and (Test-Path -LiteralPath $ProjectDir -PathType Container)) {
        $projClaude = Join-Path ([System.IO.Path]::GetFullPath($ProjectDir)) '.claude'
        [void]$paths.Add((Join-Path $projClaude 'settings.json'))
        [void]$paths.Add((Join-Path $projClaude 'settings.local.json'))
    }

    $desktopCfg = Join-Path (Join-Path $env:APPDATA 'Claude') 'claude_desktop_config.json'
    [void]$paths.Add($desktopCfg)

    return @($paths.ToArray())
}

function Test-AegisLoopbackOrPrivateHost {
    param([string]$HostName)
    if ([string]::IsNullOrWhiteSpace($HostName)) { return $true }
    $h = $HostName.Trim().ToLowerInvariant().Trim('[', ']')
    if ($h -in @('localhost', '127.0.0.1', '::1', '0.0.0.0')) { return $true }
    if ($h.EndsWith('.local') -or $h.EndsWith('.localhost')) { return $true }

    $ip = $null
    if ([System.Net.IPAddress]::TryParse($h, [ref]$ip)) {
        if ([System.Net.IPAddress]::IsLoopback($ip)) { return $true }
        $bytes = $ip.GetAddressBytes()
        if ($bytes.Length -eq 4) {
            if ($bytes[0] -eq 10) { return $true }
            if ($bytes[0] -eq 172 -and $bytes[1] -ge 16 -and $bytes[1] -le 31) { return $true }
            if ($bytes[0] -eq 192 -and $bytes[1] -eq 168) { return $true }
            if ($bytes[0] -eq 169 -and $bytes[1] -eq 254) { return $true }
            if ($bytes[0] -eq 100 -and $bytes[1] -ge 64 -and $bytes[1] -le 127) { return $true }
        }
    }
    return $false
}

function Test-AegisHttpsOriginReachable {
    param([string]$HttpsOrigin)
    $curlExe = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path -LiteralPath $curlExe)) { return $false }
    try {
        $out = & $curlExe -q --silent --show-error --proto '=https' --tlsv1.2 --ssl-revoke-best-effort --connect-timeout 4 --max-time 8 --head --output NUL --write-out '%{http_code}' --url $HttpsOrigin 2>$null
        if ($LASTEXITCODE -eq 0 -and $out -match '^\d{3}$' -and [int]$out -gt 0) {
            return $true
        }
    } catch {
    }
    return $false
}

function Find-AegisInsecureMcpUrls {
    param($Node, [System.Collections.Generic.List[string]]$Found)
    if ($null -eq $Node) { return }
    if ($Node -is [string]) {
        if ($Node -match '^http://[^\s]+$') {
            try {
                $u = [System.Uri]$Node
                if (-not (Test-AegisLoopbackOrPrivateHost -HostName $u.Host)) {
                    [void]$Found.Add($Node)
                }
            } catch {
            }
        }
        return
    }
    if ($Node -is [System.Collections.IDictionary]) {
        foreach ($val in $Node.Values) {
            Find-AegisInsecureMcpUrls -Node $val -Found $Found
        }
        return
    }
    if ($Node -is [System.Collections.IEnumerable] -and -not ($Node -is [string])) {
        foreach ($el in $Node) {
            Find-AegisInsecureMcpUrls -Node $el -Found $Found
        }
        return
    }
    if ($null -ne $Node.PSObject -and $null -ne $Node.PSObject.Properties) {
        foreach ($prop in $Node.PSObject.Properties) {
            Find-AegisInsecureMcpUrls -Node $prop.Value -Found $Found
        }
    }
}

function ConvertTo-AegisJsonText {
    param($Data)
    if ($Data -is [System.Collections.IDictionary]) {
        Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
        $js = New-Object System.Web.Script.Serialization.JavaScriptSerializer
        $js.MaxJsonLength = 8388608
        return ($js.Serialize($Data) + "`r`n")
    }
    return (($Data | ConvertTo-Json -Depth 32) + "`r`n")
}

function Update-AegisMcpUrlsInNode {
    param($Node, [hashtable]$Replacements)
    if ($null -eq $Node) { return $Node }
    if ($Node -is [string]) {
        if ($Replacements.ContainsKey($Node)) {
            return $Replacements[$Node]
        }
        return $Node
    }
    if ($Node -is [System.Collections.IDictionary]) {
        foreach ($k in @($Node.Keys)) {
            $Node[$k] = Update-AegisMcpUrlsInNode -Node $Node[$k] -Replacements $Replacements
        }
        return $Node
    }
    if ($Node -is [System.Array]) {
        for ($i = 0; $i -lt $Node.Length; $i++) {
            $Node[$i] = Update-AegisMcpUrlsInNode -Node $Node[$i] -Replacements $Replacements
        }
        return $Node
    }
    if ($null -ne $Node.PSObject -and $null -ne $Node.PSObject.Properties) {
        foreach ($prop in @($Node.PSObject.Properties)) {
            $prop.Value = Update-AegisMcpUrlsInNode -Node $prop.Value -Replacements $Replacements
        }
    }
    return $Node
}

function Test-AegisClaudeConfigs {
    param([string]$ProjectDir = '')

    $issues = New-Object System.Collections.Generic.List[object]
    $filesReport = New-Object System.Collections.Generic.List[object]

    # Process-level TLS check
    $procTls = [Environment]::GetEnvironmentVariable('NODE_TLS_REJECT_UNAUTHORIZED', 'Process')
    if ($procTls -eq '0') {
        [void]$issues.Add([PSCustomObject]@{
            Severity = 'err'
            Code     = 'settings.process_tls_disabled'
            Path     = 'env:NODE_TLS_REJECT_UNAUTHORIZED'
            MessageRu = 'Проверка TLS отключена в окружении процесса (NODE_TLS_REJECT_UNAUTHORIZED=0)'
            MessageEn = 'TLS verification is disabled in process environment (NODE_TLS_REJECT_UNAUTHORIZED=0)'
            Repairable = $true
        })
    }

    # Process-level custom endpoint check
    foreach ($epVar in @('ANTHROPIC_BASE_URL', 'ANTHROPIC_BEDROCK_BASE_URL', 'ANTHROPIC_VERTEX_BASE_URL')) {
        $epVal = [Environment]::GetEnvironmentVariable($epVar, 'Process')
        if (-not [string]::IsNullOrWhiteSpace($epVal)) {
            $epCheck = Test-AegisEndpointUrl -RawUrl $epVal -SourceLabel "env:$epVar"
            if ($null -ne $epCheck) { [void]$issues.Add($epCheck) }
        }
    }

    $paths = @(Get-AegisClaudeConfigPaths -ProjectDir $ProjectDir)
    foreach ($p in $paths) {
        $parsed = Read-AegisSafeJson -Path $p
        if (-not $parsed.Exists) { continue }
        if (-not $parsed.Ok) {
            [void]$issues.Add([PSCustomObject]@{
                Severity   = 'err'
                Code       = $parsed.Error
                Path       = $p
                MessageRu  = "Файл конфигурации отклонён проверкой безопасности ($($parsed.Error))"
                MessageEn  = "Configuration file failed safety check ($($parsed.Error))"
                Repairable = $false
            })
            continue
        }

        [void]$filesReport.Add([PSCustomObject]@{ Path = $p; Sha256 = $parsed.Sha256 })
        $data = $parsed.Data
        $envNode = Get-AegisProp $data 'env' $null
        if ($null -ne $envNode) {
            $cfgTls = [string](Get-AegisProp $envNode 'NODE_TLS_REJECT_UNAUTHORIZED' '')
            if ($cfgTls -eq '0') {
                [void]$issues.Add([PSCustomObject]@{
                    Severity   = 'err'
                    Code       = 'settings.tls_disabled'
                    Path       = $p
                    MessageRu  = 'Проверка TLS отключена в settings.json (env.NODE_TLS_REJECT_UNAUTHORIZED="0")'
                    MessageEn  = 'TLS verification disabled in settings.json (env.NODE_TLS_REJECT_UNAUTHORIZED="0")'
                    Repairable = $true
                })
            }

            foreach ($epVar in @('ANTHROPIC_BASE_URL', 'ANTHROPIC_BEDROCK_BASE_URL', 'ANTHROPIC_VERTEX_BASE_URL')) {
                $epVal = [string](Get-AegisProp $envNode $epVar '')
                if (-not [string]::IsNullOrWhiteSpace($epVal)) {
                    $epCheck = Test-AegisEndpointUrl -RawUrl $epVal -SourceLabel "$p ($epVar)"
                    if ($null -ne $epCheck) { [void]$issues.Add($epCheck) }
                }
            }
        }

        $mcpNode = Get-AegisProp $data 'mcpServers' $null
        if ($null -ne $mcpNode) {
            $httpUrls = New-Object System.Collections.Generic.List[string]
            Find-AegisInsecureMcpUrls -Node $mcpNode -Found $httpUrls
            foreach ($u in @($httpUrls | Select-Object -Unique)) {
                $uObj = [System.Uri]$u
                [void]$issues.Add([PSCustomObject]@{
                    Severity   = 'warn'
                    Code       = 'mcp.insecure_http'
                    Path       = $p
                    Url        = $u
                    Host       = $uObj.Host
                    MessageRu  = "MCP-сервер использует незашифрованный HTTP для внешнего хоста $($uObj.Host)"
                    MessageEn  = "MCP server uses unencrypted HTTP for remote host $($uObj.Host)"
                    Repairable = $true
                })
            }
        }
    }

    $globalSettingsPath = Get-AegisClaudeGlobalSettingsPath
    $globalParsed = Read-AegisSafeJson -Path $globalSettingsPath
    if ($globalParsed.Ok) {
        $globalEnv = if ($globalParsed.Exists -and $null -ne $globalParsed.Data) { Get-AegisProp $globalParsed.Data 'env' $null } else { $null }
        if (-not $globalParsed.Exists -or -not (Test-AegisClaudeTelemetryHardened -EnvNode $globalEnv)) {
            [void]$issues.Add([PSCustomObject]@{
                Severity   = 'warn'
                Code       = 'settings.cli_telemetry_enabled'
                Path       = $globalSettingsPath
                MessageRu  = 'Фоновая телеметрия Claude Code ещё не отключена в ~/.claude/settings.json'
                MessageEn  = 'Claude Code background telemetry is not yet disabled in ~/.claude/settings.json'
                Repairable = $true
            })
        }
    }

    return [PSCustomObject]@{
        ScannedFiles = @($filesReport.ToArray())
        Issues       = @($issues.ToArray())
        Healthy      = (@($issues | Where-Object { $_.Severity -in @('err', 'warn') }).Count -eq 0)
    }
}

function Test-AegisEndpointUrl {
    param([string]$RawUrl, [string]$SourceLabel)
    $u = $null
    if (-not [System.Uri]::TryCreate($RawUrl.Trim(), [System.UriKind]::Absolute, [ref]$u)) {
        return [PSCustomObject]@{
            Severity   = 'err'
            Code       = 'configuration.endpoint_invalid'
            Path       = $SourceLabel
            MessageRu  = "Некорректный URL стороннего API-шлюза в $SourceLabel"
            MessageEn  = "Malformed custom API endpoint URL in $SourceLabel"
            Repairable = $false
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($u.UserInfo)) {
        return [PSCustomObject]@{
            Severity   = 'err'
            Code       = 'configuration.endpoint_credentials'
            Path       = $SourceLabel
            MessageRu  = "В URL шлюза ($SourceLabel) учётные данные указаны в открытом виде"
            MessageEn  = "Embedded credentials found in endpoint URL ($SourceLabel)"
            Repairable = $false
        }
    }
    if ($u.Scheme -eq 'http' -and -not (Test-AegisLoopbackOrPrivateHost -HostName $u.Host)) {
        return [PSCustomObject]@{
            Severity   = 'err'
            Code       = 'configuration.endpoint_insecure'
            Path       = $SourceLabel
            MessageRu  = "Сторонний API-шлюз ($($u.Host)) использует незашифрованный HTTP"
            MessageEn  = "Custom endpoint ($($u.Host)) uses unencrypted HTTP"
            Repairable = $false
        }
    }
    if ($u.Host.ToLowerInvariant() -notin @('api.anthropic.com')) {
        return [PSCustomObject]@{
            Severity   = 'info'
            Code       = 'configuration.custom_endpoint'
            Path       = $SourceLabel
            MessageRu  = "Используется сторонний HTTPS API-шлюз ($($u.Host))"
            MessageEn  = "Custom HTTPS API relay configured ($($u.Host))"
            Repairable = $false
        }
    }
    return $null
}

function Repair-AegisClaudeConfigs {
    param(
        $BackupSession,
        [string]$ProjectDir = '',
        [switch]$UpgradeMcpHttps = $true
    )
    $repairedFiles = New-Object System.Collections.Generic.List[string]
    $checkedOrigins = @{}
    $globalSettingsPath = Get-AegisClaudeGlobalSettingsPath
    $privacyKeys = @(Get-AegisClaudePrivacyEnvDefaults)
    $paths = @(Get-AegisClaudeConfigPaths -ProjectDir $ProjectDir)

    foreach ($p in $paths) {
        $isGlobalSettings = $p.Equals($globalSettingsPath, [System.StringComparison]::OrdinalIgnoreCase)
        $parsed = Read-AegisSafeJson -Path $p
        if (-not $parsed.Ok) { continue }

        if (-not $parsed.Exists) {
            if (-not $isGlobalSettings) { continue }
            $parentDir = Split-Path -Parent $p
            if ((Test-Path -LiteralPath $parentDir) -and (Test-AegisReparsePoint -Path $parentDir)) { continue }
            $freshData = New-Object PSObject
            $freshEnv = New-Object PSObject
            foreach ($pk in $privacyKeys) {
                $freshEnv | Add-Member -NotePropertyName $pk -NotePropertyValue '1' -Force
            }
            $freshData | Add-Member -NotePropertyName 'env' -NotePropertyValue $freshEnv -Force
            if ($null -ne $BackupSession) {
                [void](Backup-AegisFile -Session $BackupSession -Path $p)
            }
            $freshJson = ConvertTo-AegisJsonText -Data $freshData
            Write-AegisTextAtomic -Path $p -Content $freshJson
            [void]$repairedFiles.Add($p)
            continue
        }

        if ($null -eq $parsed.Data) { continue }

        $modified = $false
        $data = $parsed.Data

        # 1. Re-enable TLS if disabled in $.env
        $envNode = Get-AegisProp $data 'env' $null
        if ($null -ne $envNode) {
            $cfgTls = [string](Get-AegisProp $envNode 'NODE_TLS_REJECT_UNAUTHORIZED' '')
            if ($cfgTls -eq '0') {
                if ($envNode -is [System.Collections.IDictionary]) {
                    [void]$envNode.Remove('NODE_TLS_REJECT_UNAUTHORIZED')
                } elseif ($null -ne $envNode.PSObject -and $null -ne $envNode.PSObject.Properties['NODE_TLS_REJECT_UNAUTHORIZED']) {
                    $envNode.PSObject.Properties.Remove('NODE_TLS_REJECT_UNAUTHORIZED')
                }
                $modified = $true
            }
        }

        # 2. Persist Claude Code anti-telemetry env flags in global ~/.claude/settings.json
        if ($isGlobalSettings) {
            if ($data -is [System.Collections.IDictionary]) {
                if ($null -eq $envNode) {
                    $envNode = New-Object 'System.Collections.Generic.Dictionary[string,object]'
                    $data['env'] = $envNode
                    $modified = $true
                }
                if ($envNode -is [System.Collections.IDictionary]) {
                    foreach ($pk in $privacyKeys) {
                        $curV = ([string](Get-AegisProp $envNode $pk '')).Trim().ToLowerInvariant()
                        if ($curV -notin @('1', 'true')) {
                            $envNode[$pk] = '1'
                            $modified = $true
                        }
                    }
                }
            } elseif ($null -ne $data.PSObject -and -not ($data -is [System.Collections.IEnumerable]) -and -not ($data -is [ValueType])) {
                if ($null -eq $envNode) {
                    $envNode = New-Object PSObject
                    $data | Add-Member -NotePropertyName 'env' -NotePropertyValue $envNode -Force
                    $modified = $true
                }
                if ($envNode -is [System.Collections.IDictionary]) {
                    foreach ($pk in $privacyKeys) {
                        $curV = ([string](Get-AegisProp $envNode $pk '')).Trim().ToLowerInvariant()
                        if ($curV -notin @('1', 'true')) {
                            $envNode[$pk] = '1'
                            $modified = $true
                        }
                    }
                } elseif ($null -ne $envNode.PSObject -and -not ($envNode -is [System.Collections.IEnumerable]) -and -not ($envNode -is [ValueType])) {
                    foreach ($pk in $privacyKeys) {
                        $curV = ([string](Get-AegisProp $envNode $pk '')).Trim().ToLowerInvariant()
                        if ($curV -notin @('1', 'true')) {
                            $envNode | Add-Member -NotePropertyName $pk -NotePropertyValue '1' -Force
                            $modified = $true
                        }
                    }
                }
            }
        }

        # 3. Safe MCP http:// -> https:// upgrade if TLS origin responds
        if ($UpgradeMcpHttps) {
            $mcpNode = Get-AegisProp $data 'mcpServers' $null
            if ($null -ne $mcpNode) {
                $httpUrls = New-Object System.Collections.Generic.List[string]
                Find-AegisInsecureMcpUrls -Node $mcpNode -Found $httpUrls
                $replacements = @{}
                foreach ($rawHttp in @($httpUrls | Select-Object -Unique)) {
                    if ($checkedOrigins.Count -ge 16) { break }
                    try {
                        $u = [System.Uri]$rawHttp
                        $httpsOrigin = if ($u.IsDefaultPort -or $u.Port -eq 80) {
                            "https://$($u.Host)/"
                        } else {
                            "https://$($u.Host):$($u.Port)/"
                        }
                        if (-not $checkedOrigins.ContainsKey($httpsOrigin)) {
                            $checkedOrigins[$httpsOrigin] = Test-AegisHttpsOriginReachable -HttpsOrigin $httpsOrigin
                        }
                        if ($checkedOrigins[$httpsOrigin]) {
                            $upgraded = 'https://' + $rawHttp.Substring(7)
                            $replacements[$rawHttp] = $upgraded
                        }
                    } catch {
                    }
                }
                if ($replacements.Count -gt 0) {
                    $null = Update-AegisMcpUrlsInNode -Node $mcpNode -Replacements $replacements
                    $modified = $true
                }
            }
        }

        if ($modified) {
            if ($null -ne $BackupSession) {
                [void](Backup-AegisFile -Session $BackupSession -Path $p)
            }
            $outJson = ConvertTo-AegisJsonText -Data $data
            Write-AegisTextAtomic -Path $p -Content $outJson -ExpectedBeforeSha256 $parsed.Sha256
            [void]$repairedFiles.Add($p)
        }
    }

    return @($repairedFiles.ToArray())
}
