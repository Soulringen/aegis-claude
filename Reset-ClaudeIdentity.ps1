#Requires -Version 5.1
<#
.SYNOPSIS
  Removes local Claude Desktop and Claude Code identity stores.

.DESCRIPTION
  Prints the plan and deletes nothing unless you choose 1 (or pass -Apply).
  The next launch recreates machineID, userID, ant-did, the device registry,
  telemetry salts, and Chromium storage.
  Previous-account session transcripts (.jsonl / claude-code-sessions /
  local-agent-mode-sessions) are moved to an archive outside Claude so opening
  the same project folder on a new account never leaks old OrgUUID / sessionId,
  while project memory (MEMORY.md, sanitized of originSessionId) is kept in place.

  The Squirrel install under %LOCALAPPDATA%\AnthropicClaude is kept
  (claude.exe stays). Windows locale, timezone, public IP, and Chrome/Edge
  cookies are outside this script.

.PARAMETER Apply
  Stop Claude processes and delete the stores without prompting 1/2 or pausing on exit.

.PARAMETER Force
  Run completely unattended with -Apply (skips any UAC elevation prompt if a service needs Administrator rights). Ignored without -Apply.

.PARAMETER Lang
  Interface language: ru or en. Defaults to the language saved by Aegis-Claude (ru if none).

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\Reset-ClaudeIdentity.ps1

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File .\Reset-ClaudeIdentity.ps1 -Apply
#>
[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$Force,
    [ValidateSet('', 'ru', 'en')]
    [string]$Lang = ''
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

# Shared console UI (colors, glyphs, language). A minimal fallback keeps this script
# usable on its own if the lib folder is missing.
$consoleUi = Join-Path (Join-Path $PSScriptRoot 'lib') 'ConsoleUI.ps1'
if (Test-Path -LiteralPath $consoleUi -PathType Leaf) {
    . $consoleUi
    Initialize-AegisConsole
    Initialize-AegisLanguage -RequestedLang $Lang
} else {
    $script:FallbackLang = if ($Lang -eq 'en') { 'en' } else { 'ru' }
    function Select-Text { param([string]$Ru, [string]$En) if ($script:FallbackLang -eq 'en') { return $En } return $Ru }
    function Get-AegisGlyph { param([string]$Role) switch ($Role) { 'ok' { 'OK' } 'warn' { '!' } 'err' { 'x' } 'step' { '-' } default { '*' } } }
    function Write-AegisLine { param([string]$Text = '', [string]$Style = 'default') Write-Host $Text }
    function Write-AegisSegments { param([object[]]$Segments) $s = ''; for ($i = 0; $i -lt $Segments.Count; $i += 2) { $s += [string]$Segments[$i] }; Write-Host $s }
    function Write-AegisHeader { param([string]$Subtitle = '') Write-Host ''; Write-Host "  AEGIS CLAUDE v2.0  -  $Subtitle"; Write-Host ('  ' + ('-' * 68)) }
    function Write-AegisSection { param([string]$Title) Write-Host ''; Write-Host "  $Title" }
    function Write-AegisBadge { param([string]$Status, [string]$Label, [string]$Detail = '') Write-Host ('  {0} {1} {2}' -f (Get-AegisGlyph $Status), $(if ($Label.Length -lt 24) { $Label.PadRight(24) } else { $Label + ' ' }), $Detail) }
    function Write-AegisStep { param([string]$Text) Write-Host "  - $Text" }
    function Write-AegisDetailLine { param([string]$Text) Write-Host "      $Text" }
    function Write-AegisNote { param([string]$Text, [string]$Role = 'info', [string]$Style = 'muted') Write-Host "  $Text" }
    function Format-AegisCount { param([int]$N, [string]$One, [string]$Few, [string]$Many, [string]$EnOne, [string]$EnMany) if ($script:FallbackLang -eq 'en') { return "$N $EnMany" } return "$N $Many" }
}

$FromMenu = ($env:AEGIS_FROM_MENU -eq '1')

# Desktop data roots (real %APPDATA%\Claude and any Microsoft Store package).
# Filled in while building the target list, used by the markers display.
$DesktopRoots = @()

function Wait-Exit {
    param(
        [int]$Code,
        [string]$Message,
        [string]$Status = 'info'
    )
    Write-Host ''
    if (-not [string]::IsNullOrWhiteSpace($Message)) {
        Write-AegisSegments @(("  " + (Get-AegisGlyph $Status) + ' '), $Status, $Message, $(if ($Status -in @('ok', 'err', 'warn')) { $Status } else { 'default' }))
    }
    if (-not $Apply -and -not $FromMenu) {
        Write-Host ''
        try {
            Read-Host (Select-Text '  Нажмите Enter, чтобы закрыть окно' '  Press Enter to close the window') | Out-Null
        } catch {
        }
    }
    exit $Code
}

function Get-FullPath {
    param([string]$Path)
    try {
        return [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
    } catch {
        return $null
    }
}

function Add-UniquePath {
    param(
        [System.Collections.Generic.List[string]]$List,
        [string]$Path
    )
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $full = Get-FullPath $Path
    if (-not $full) { return }
    foreach ($existing in $List) {
        if ($existing.Equals($full, [System.StringComparison]::OrdinalIgnoreCase)) { return }
    }
    [void]$List.Add($full)
}

function Test-ChildPath {
    param([string]$Child, [string]$Parent)
    $c = $Child.TrimEnd('\') + '\'
    $p = $Parent.TrimEnd('\') + '\'
    return $c.StartsWith($p, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-ByteLength {
    param([string]$Path)
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return [int64]0 }
    if (-not $item.PSIsContainer) { return [int64]$item.Length }
    $sum = [int64]0
    Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object {
        $sum += [int64]$_.Length
    }
    return $sum
}

function Format-Bytes {
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N1} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N1} KB' -f ($Bytes / 1KB)) }
    return ('{0} B' -f $Bytes)
}

function Get-Prefix {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return '(empty)' }
    $v = $Value.Trim()
    if ($v.Length -le 12) { return $v }
    return ($v.Substring(0, 8) + '...' + $v.Substring($v.Length - 4))
}

function Read-Utf8Json {
    param([string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    if ($text.Length -gt 0 -and [int][char]$text[0] -eq 0xFEFF) {
        $text = $text.Substring(1)
    }
    return $text | ConvertFrom-Json
}

function Get-JsonProp {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    return $prop.Value
}

function Get-FirstExisting {
    param([string[]]$Roots, [string]$Leaf)
    foreach ($r in $Roots) {
        if ([string]::IsNullOrWhiteSpace($r)) { continue }
        $p = Join-Path $r $Leaf
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

function Write-Marker {
    param([string]$Label, [string]$Value)
    $v = switch ($Value) {
        '__absent'     { Select-Text 'нет' 'absent' }
        '__unreadable' { Select-Text 'есть, не читается' 'present, unreadable' }
        '__present'    { Select-Text 'есть' 'present' }
        default        { $Value }
    }
    $style = if ($Value -eq '__absent') { 'muted' } else { 'default' }
    Write-AegisSegments @('    ', 'default', $Label.PadRight(24), 'bold', $v, $style)
}

function Show-IdentityMarkers {
    $roots = @($DesktopRoots)
    if ($roots.Count -eq 0) { $roots = @((Join-Path $env:APPDATA 'Claude')) }

    $cli = Join-Path $env:USERPROFILE '.claude.json'
    if (Test-Path -LiteralPath $cli) {
        try {
            $j = Read-Utf8Json $cli
            Write-Marker 'CLI machineID' (Get-Prefix ([string](Get-JsonProp $j 'machineID')))
            Write-Marker 'CLI userID' (Get-Prefix ([string](Get-JsonProp $j 'userID')))
            $acct = Get-JsonProp $j 'oauthAccount'
            $uuid = Get-JsonProp $acct 'accountUuid'
            if ($uuid) {
                Write-Marker (Select-Text 'CLI аккаунт' 'CLI account') (Get-Prefix ([string]$uuid))
            } else {
                Write-Marker (Select-Text 'CLI аккаунт' 'CLI account') '__absent'
            }
        } catch {
            Write-Marker '.claude.json' '__unreadable'
        }
    } else {
        Write-Marker '.claude.json' '__absent'
    }

    $innerCli = Join-Path (Join-Path $env:USERPROFILE '.claude') '.claude.json'
    if (Test-Path -LiteralPath $innerCli) {
        try {
            $ij = Read-Utf8Json $innerCli
            Write-Marker '.claude/.claude.json' (Get-Prefix ([string](Get-JsonProp $ij 'machineID')))
        } catch {
            Write-Marker '.claude/.claude.json' '__unreadable'
        }
    }

    $stampPath = Join-Path (Join-Path $env:USERPROFILE '.claude') 'policy-limits.json.stamp.json'
    if (Test-Path -LiteralPath $stampPath) {
        try {
            $st = Read-Utf8Json $stampPath
            Write-Marker 'policy stamp' (Get-Prefix ([string](Get-JsonProp $st 'identity')))
        } catch {
            Write-Marker 'policy stamp' '__present'
        }
    }

    $didPath = Get-FirstExisting $roots 'ant-did'
    if ($didPath) {
        $raw = [System.IO.File]::ReadAllText($didPath)
        Write-Marker 'ant-did' (Get-Prefix $raw)
    } else {
        Write-Marker 'ant-did' '__absent'
    }

    $regPath = Get-FirstExisting $roots 'ant-device-registry.json'
    if ($regPath) {
        try {
            $reg = Read-Utf8Json $regPath
            $count = @($reg.PSObject.Properties).Count
            Write-Marker 'device registry' (Select-Text "записей: $count" "$count entries")
        } catch {
            Write-Marker 'device registry' '__unreadable'
        }
    }

    $rcPath = Get-FirstExisting $roots 'remote-control-state.json'
    if ($rcPath) {
        try {
            $rc = Read-Utf8Json $rcPath
            Write-Marker 'telemetrySalt' (Get-Prefix ([string](Get-JsonProp $rc 'telemetrySalt')))
        } catch {
            Write-Marker 'telemetrySalt' '__unreadable'
        }
    }

    $ccdPath = Get-FirstExisting $roots 'ccd-ids.json'
    if ($ccdPath) {
        try {
            $ccd = Read-Utf8Json $ccdPath
            Write-Marker 'ccd salt' (Get-Prefix ([string](Get-JsonProp $ccd 'salt')))
        } catch {
            Write-Marker 'ccd salt' '__unreadable'
        }
    }
}

function Get-ClaudeProcesses {
    $hits = New-Object System.Collections.Generic.List[object]
    $cim = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue)
    foreach ($proc in $cim) {
        if ($proc.ProcessId -eq $PID) { continue }
        $name = [string]$proc.Name
        $exe = [string]$proc.ExecutablePath
        $cmd = [string]$proc.CommandLine
        $match = $false
        if ($name -match '^(Claude|claude)\.exe$') { $match = $true }
        elseif ($name -match '^cowork') { $match = $true }
        elseif ($exe -like '*\AnthropicClaude\*') { $match = $true }
        elseif ($exe -like '*\WindowsApps\Claude*') { $match = $true }
        elseif ($cmd -match 'claude-code|@anthropic-ai\\claude' -and $exe -notlike '*\Cursor\*' -and $cmd -notlike '*\Cursor\*') {
            $match = $true
        }
        elseif ($cmd -like '*\AegisClaude\browser-profile*' -or (-not [string]::IsNullOrWhiteSpace($env:AEGIS_CLAUDE_HOME) -and $cmd -like "*$($env:AEGIS_CLAUDE_HOME)\browser-profile*")) {
            # Close only the isolated Aegis Claude browser instance, never personal Chrome/Edge windows
            $match = $true
        }
        if ($match) { [void]$hits.Add($proc) }
    }
    return @($hits.ToArray())
}

function Test-IsAdmin {
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch {
        return $false
    }
}

function Get-ClaudeServices {
    return @(
        Get-Service -ErrorAction SilentlyContinue |
            Where-Object {
                ($_.Name -like '*cowork*' -or $_.DisplayName -like '*Cowork*' -or $_.DisplayName -like '*Claude*') -and
                $_.Status -ne 'Stopped'
            }
    )
}

function Stop-ClaudeServicesAndProcesses {
    param([switch]$NoElevationPrompt)

    $runningSvcs = @(Get-ClaudeServices)
    foreach ($svc in $runningSvcs) {
        Write-AegisStep ((Select-Text 'Остановка службы ' 'Stopping service ') + $svc.Name)
        Stop-Service -Name $svc.Name -Force -ErrorAction SilentlyContinue
    }

    $runningProcs = @(Get-ClaudeProcesses)
    foreach ($proc in $runningProcs) {
        Write-AegisStep ((Select-Text 'Остановка процесса ' 'Stopping process ') + ('{0} · PID {1}' -f $proc.Name, $proc.ProcessId))
        Stop-Process -Id $proc.ProcessId -Force -ErrorAction SilentlyContinue
    }
    if ($runningProcs.Count -gt 0) {
        Start-Sleep -Milliseconds 1200
    }

    $stillSvcs = @(Get-ClaudeServices)
    $stillProcs = @(Get-ClaudeProcesses)
    if ($stillSvcs.Count -eq 0 -and $stillProcs.Count -eq 0) { return }

    if (-not (Test-IsAdmin) -and -not $NoElevationPrompt) {
        $reasons = New-Object System.Collections.Generic.List[string]
        foreach ($s in $stillSvcs) { [void]$reasons.Add($s.Name) }
        foreach ($p in $stillProcs) { [void]$reasons.Add(('{0} (PID {1})' -f $p.Name, $p.ProcessId)) }
        Write-AegisNote ((Select-Text 'Запрос прав администратора для остановки защищённых процессов/служб: ' 'Requesting Administrator rights to stop elevated processes/services: ') + ($reasons -join ', ')) 'warn' 'warn'

        $cmdParts = New-Object System.Collections.Generic.List[string]
        if ($stillSvcs.Count -gt 0) {
            $escapedNames = @($stillSvcs | ForEach-Object { "'" + ($_.Name.Replace("'", "''")) + "'" }) -join ', '
            [void]$cmdParts.Add("Stop-Service -Name @($escapedNames) -Force -ErrorAction SilentlyContinue")
        }
        if ($stillProcs.Count -gt 0) {
            $pidsText = @($stillProcs | ForEach-Object { [int]$_.ProcessId }) -join ', '
            [void]$cmdParts.Add("Stop-Process -Id @($pidsText) -Force -ErrorAction SilentlyContinue")
        }
        $cmd = $cmdParts -join '; '
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
        $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        try {
            Start-Process -FilePath $psExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded) -Verb RunAs -WindowStyle Hidden -Wait -ErrorAction Stop | Out-Null
        } catch {
            Write-AegisNote (Select-Text 'Права администратора не предоставлены.' 'Administrator rights were not granted.') 'warn' 'warn'
        }
    }

    for ($i = 0; $i -lt 10; $i++) {
        $stillSvcs = @(Get-ClaudeServices)
        $stillProcs = @(Get-ClaudeProcesses)
        if ($stillSvcs.Count -eq 0 -and $stillProcs.Count -eq 0) { return }
        Start-Sleep -Milliseconds 500
    }

    foreach ($svc in $stillSvcs) {
        Write-AegisNote ((Select-Text 'Не удалось остановить службу {0} ({1}) — нужны права администратора.' 'Could not stop service {0} ({1}) — Administrator rights are required.') -f $svc.Name, $svc.Status) 'warn' 'warn'
    }
    foreach ($proc in $stillProcs) {
        Write-AegisNote ((Select-Text 'Не удалось завершить процесс {0} (PID {1}) — закройте Claude в трее и повторите.' 'Could not stop process {0} (PID {1}) — quit Claude from the system tray and retry.') -f $proc.Name, $proc.ProcessId) 'warn' 'warn'
    }
}

function Test-TreeHasReparsePoint {
    param([string]$Path)
    $queue = New-Object System.Collections.Generic.Queue[string]
    $queue.Enqueue($Path)
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        $children = @(Get-ChildItem -LiteralPath $current -Force -ErrorAction SilentlyContinue)
        foreach ($child in $children) {
            if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $true }
            if ($child.PSIsContainer) { $queue.Enqueue($child.FullName) }
        }
    }
    return $false
}

function Remove-Target {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $true }

    $item = Get-Item -LiteralPath $Path -Force
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        Write-AegisNote ((Select-Text 'Пропущена символическая ссылка: ' 'Skipped reparse point: ') + $Path) 'warn' 'warn'
        return $false
    }

    if (-not $item.PSIsContainer) {
        $item.Attributes = [IO.FileAttributes]::Normal
        Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        return -not (Test-Path -LiteralPath $Path)
    }

    if (Test-TreeHasReparsePoint $Path) {
        Write-AegisNote ((Select-Text 'Пропущен каталог со ссылками внутри: ' 'Skipped folder containing links: ') + $Path) 'warn' 'warn'
        return $false
    }

    $quoted = '"' + $Path + '"'
    & cmd.exe /c "attrib -R $quoted\* /S /D >nul 2>&1 & rmdir /s /q $quoted"
    return -not (Test-Path -LiteralPath $Path)
}

function Remove-JsonUuidNodesRecursive {
    param(
        $Node,
        [regex]$UuidRegex
    )
    if ($null -eq $Node -or $Node -is [string] -or $Node -is [ValueType]) { return }
    if ($Node -is [System.Collections.IEnumerable] -and -not ($Node -is [PSCustomObject])) {
        foreach ($item in $Node) {
            Remove-JsonUuidNodesRecursive -Node $item -UuidRegex $UuidRegex
        }
        return
    }
    $props = @($Node.PSObject.Properties)
    foreach ($prop in $props) {
        if ($UuidRegex.IsMatch($prop.Name)) {
            $Node.PSObject.Properties.Remove($prop.Name)
        } elseif ($prop.Value -is [string] -and $UuidRegex.IsMatch($prop.Value)) {
            $Node.PSObject.Properties.Remove($prop.Name)
        } else {
            Remove-JsonUuidNodesRecursive -Node $prop.Value -UuidRegex $UuidRegex
        }
    }
}

function Clear-DesktopIdentityFields {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $true }
    if (-not (Test-Path -LiteralPath $Path)) { return $true }
    $uuidRegex = [regex]'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
    try {
        $config = Read-Utf8Json $Path
        $prefs = Get-JsonProp $config 'preferences'
        if ($null -ne $prefs) {
            $names = @($prefs.PSObject.Properties.Name)
            foreach ($name in $names) {
                if (
                    $name -eq 'remoteToolsDeviceName' -or
                    $name -eq 'epitaxyPrefs' -or
                    $name -like 'keptLaunch*' -or
                    $name -like '*ByAccount' -or
                    $name -in @('launchPreviewSessionScopedSessions', 'launchPreviewJarsToDelete') -or
                    $uuidRegex.IsMatch($name)
                ) {
                    $prefs.PSObject.Properties.Remove($name)
                }
            }
            Remove-JsonUuidNodesRecursive -Node $prefs -UuidRegex $uuidRegex
        }
        $json = $config | ConvertTo-Json -Depth 30
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($Path, $json, $utf8NoBom)
        return $true
    } catch {
        Write-AegisNote ((Select-Text 'Не удалось изменить ' 'Could not edit ') + $Path) 'warn' 'warn'
        return $false
    }
}

function Initialize-CleanWebRtcPreferences {
    param([string]$DesktopRoot)
    if ([string]::IsNullOrWhiteSpace($DesktopRoot)) { return }
    if (-not (Test-Path -LiteralPath $DesktopRoot -PathType Container)) { return }
    $prefPath = Join-Path $DesktopRoot 'Preferences'
    try {
        $seedJson = '{"webrtc":{"ip_handling_policy":"disable_non_proxied_udp","multiple_routes_enabled":false,"nonproxied_udp_enabled":false}}'
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($prefPath, $seedJson, $utf8NoBom)
    } catch {}
}

function Clear-ProjectMemorySessionIds {
    param([string]$ProjectsRoot)
    if ([string]::IsNullOrWhiteSpace($ProjectsRoot)) { return 0 }
    if (-not (Test-Path -LiteralPath $ProjectsRoot -PathType Container)) { return 0 }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $scrubbed = 0
    $mdFiles = @(Get-ChildItem -LiteralPath $ProjectsRoot -Recurse -Filter '*.md' -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '\\memory\\' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
    foreach ($mf in $mdFiles) {
        try {
            $raw = [System.IO.File]::ReadAllText($mf.FullName, [System.Text.Encoding]::UTF8)
            $cleaned = [regex]::Replace($raw, '(?m)^[ \t]*(originSessionId|accountUuid|organizationUuid)[ \t]*:[^\r\n]*\r?\n', '')
            if ($cleaned -ne $raw) {
                [System.IO.File]::WriteAllText($mf.FullName, $cleaned, $utf8NoBom)
                $scrubbed++
            }
        } catch {}
    }
    return $scrubbed
}

function Get-SessionArchivePlan {
    param(
        [string]$ClaudeHomeDir,
        [string[]]$DesktopRootDirs
    )
    $plan = New-Object System.Collections.Generic.List[object]

    $rootIdx = 0
    foreach ($dRoot in $DesktopRootDirs) {
        $rootIdx++
        if ([string]::IsNullOrWhiteSpace($dRoot) -or -not (Test-Path -LiteralPath $dRoot -PathType Container)) { continue }
        $prefix = if ($rootIdx -eq 1) { 'desktop' } else { "msix-$rootIdx" }
        foreach ($sDir in @('claude-code-sessions', 'local-agent-mode-sessions')) {
            $src = Join-Path $dRoot $sDir
            if (-not (Test-Path -LiteralPath $src)) { continue }
            $item = Get-Item -LiteralPath $src -Force -ErrorAction SilentlyContinue
            if (-not $item -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            $hasChildren = @(Get-ChildItem -LiteralPath $src -Force -ErrorAction SilentlyContinue).Count -gt 0
            if ($hasChildren) {
                [void]$plan.Add([PSCustomObject]@{
                    Source  = $src
                    RelDest = "$prefix-$sDir"
                    Size    = (Get-ByteLength $src)
                    Label   = $src
                })
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($ClaudeHomeDir) -and (Test-Path -LiteralPath $ClaudeHomeDir -PathType Container)) {
        foreach ($cSub in @('sessions', 'file-history')) {
            $src = Join-Path $ClaudeHomeDir $cSub
            if (-not (Test-Path -LiteralPath $src)) { continue }
            $item = Get-Item -LiteralPath $src -Force -ErrorAction SilentlyContinue
            if (-not $item -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
            $hasChildren = @(Get-ChildItem -LiteralPath $src -Force -ErrorAction SilentlyContinue).Count -gt 0
            if ($hasChildren) {
                [void]$plan.Add([PSCustomObject]@{
                    Source  = $src
                    RelDest = "cli-$cSub"
                    Size    = (Get-ByteLength $src)
                    Label   = $src
                })
            }
        }

        $projRoot = Join-Path $ClaudeHomeDir 'projects'
        if (Test-Path -LiteralPath $projRoot -PathType Container) {
            foreach ($pdir in @(Get-ChildItem -LiteralPath $projRoot -Directory -Force -ErrorAction SilentlyContinue)) {
                if ($pdir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                if ($pdir.Name -like '*scratch-workspaces*') {
                    [void]$plan.Add([PSCustomObject]@{
                        Source  = $pdir.FullName
                        RelDest = (Join-Path 'cli-projects' $pdir.Name)
                        Size    = (Get-ByteLength $pdir.FullName)
                        Label   = $pdir.FullName
                    })
                    continue
                }
                $memDir = Join-Path $pdir.FullName 'memory'
                $hasMemoryFiles = (Test-Path -LiteralPath $memDir -PathType Container) -and (
                    @(Get-ChildItem -LiteralPath $memDir -Recurse -File -Force -ErrorAction SilentlyContinue).Count -gt 0
                )
                if (-not $hasMemoryFiles) {
                    $childrenCount = @(Get-ChildItem -LiteralPath $pdir.FullName -Force -ErrorAction SilentlyContinue).Count
                    if ($childrenCount -gt 0) {
                        [void]$plan.Add([PSCustomObject]@{
                            Source  = $pdir.FullName
                            RelDest = (Join-Path 'cli-projects' $pdir.Name)
                            Size    = (Get-ByteLength $pdir.FullName)
                            Label   = $pdir.FullName
                        })
                    }
                } else {
                    foreach ($child in @(Get-ChildItem -LiteralPath $pdir.FullName -Force -ErrorAction SilentlyContinue)) {
                        if ($child.Name -ieq 'memory') { continue }
                        if ($child.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                        [void]$plan.Add([PSCustomObject]@{
                            Source  = $child.FullName
                            RelDest = (Join-Path (Join-Path 'cli-projects' $pdir.Name) $child.Name)
                            Size    = (Get-ByteLength $child.FullName)
                            Label   = $child.FullName
                        })
                    }
                }
            }
        }
    }

    return @($plan.ToArray())
}

function Move-ArchivePlanItem {
    param(
        [string]$Source,
        [string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Source)) { return $true }
    $item = Get-Item -LiteralPath $Source -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $true }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        Write-AegisNote ((Select-Text 'Пропущена символическая ссылка: ' 'Skipped reparse point: ') + $Source) 'warn' 'warn'
        return $false
    }
    try {
        $parent = Split-Path -Parent $Destination
        if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -LiteralPath $parent)) {
            New-Item -ItemType Directory -Path $parent -Force -ErrorAction Stop | Out-Null
        }
        Move-Item -LiteralPath $Source -Destination $Destination -Force -ErrorAction Stop
        return (-not (Test-Path -LiteralPath $Source))
    } catch {
        return $false
    }
}

$DesktopIdentityNames = @(
    'ant-did', 'ant-device-registry.json', 'ant-device-key-generation.json',
    'remote-control-state.json', 'ccd-ids.json', 'ccd-session-presets.json', 'ccd-session-secrets',
    'ccd-limit-auto-resume.json', 'clear-organizations.json', 'cli-session-handles.key',
    'previous-profile-additions.json', 'remote-file-download-parts.json', 'slate-mooring.json',
    'last-good-load.json', 'artifact-apps-installed-win32.json',
    'config.json', 'config.json.journal', 'plan-usage-history.json',
    'buddy-tokens.json', 'ssh-remote-server-state.json',
    'cowork-enabled-cli-ops.json', 'cowork-memory-resets.json', 'cowork-clientdata-cache.json',
    'cowork-deletion-outbox.json', 'cowork-gb-cache.json', 'cowork-plugin-mcp-shadow.json',
    'cowork-policy-limits-cache.json', 'cowork-wipe-record.json', 'cowork_account_settings.json', 'cowork_settings.json',
    'extensions-blocklist.json', 'mcp-user-tool-toggles.json', 'git-worktrees.json',
    'memory-migration-state.json', 'remote-session-spaces.json', 'restored-ids.json',
    'local-session-state.json', 'local-sessions.json', 'states-10m.json', 'stats-cache.json',
    'projects-sent-to-a-session-host.json', 'msal-cache.json', 'msal_token_cache.json', 'tokens.json',
    'window-state.json', 'design',
    'spaces-present', 'rpm', 'plugin-list', 'git-shadow', 'pending-uploads', 'preview-last-frames', 'side-session-notes',
    'scratch-workspaces', 'scheduled-task-grants', 'downloads-under-way',
    'Preferences', 'Local State', 'DIPS', 'DIPS-wal', 'SharedStorage', 'SharedStorage-wal',
    'InterestGroups', 'InterestGroups-wal', 'declarative_performance_observer.db',
    'declarative_performance_observer.db-journal', 'fcache'
)
$DesktopChromiumNames = @(
    'Network', 'Local Storage', 'Session Storage', 'IndexedDB', 'WebStorage', 'shared_proto_db',
    'Extension State',
    'sentry', 'logs', 'Cache', 'Code Cache', 'GPUCache', 'GPUPersistentCache', 'GrShaderCache', 'ShaderCache',
    'DawnGraphiteCache', 'DawnWebGPUCache',
    'blob_storage', 'Crashpad', 'Partitions', 'File System', 'VideoDecodeStats', 'Shared Dictionary',
    'Service Worker', 'Storage'
)

function Add-DesktopDataTargets {
    param([System.Collections.Generic.List[string]]$List, [string]$Root)
    foreach ($name in $DesktopIdentityNames) { Add-UniquePath -List $List -Path (Join-Path $Root $name) }
    foreach ($name in $DesktopChromiumNames) { Add-UniquePath -List $List -Path (Join-Path $Root $name) }
    if (Test-Path -LiteralPath $Root) {
        Get-ChildItem -LiteralPath $Root -Force -File -ErrorAction SilentlyContinue |
            Where-Object {
                $_.Name -ne 'claude_desktop_config.json' -and (
                    $_.Name -like '*.json' -or
                    $_.Name -like '*.key' -or
                    $_.Name -like '*.corrupt-*'
                )
            } |
            ForEach-Object { Add-UniquePath -List $List -Path $_.FullName }
    }
}

function Add-CacheBreakTargets {
    param([System.Collections.Generic.List[string]]$List, [string]$Dir)
    if (Test-Path -LiteralPath $Dir) {
        Add-UniquePath -List $List -Path $Dir
    }
}

$raw = New-Object System.Collections.Generic.List[string]
$claudeHome = Join-Path $env:USERPROFILE '.claude'
$desktop = Join-Path $env:APPDATA 'Claude'

# claude_desktop_config.json files are edited (device & account fields stripped), not deleted
$configEdits = New-Object System.Collections.Generic.List[string]
[void]$configEdits.Add((Join-Path $desktop 'claude_desktop_config.json'))

# settings.json (anti-telemetry flags) is kept in place; project MEMORY.md stays in ~/.claude/projects/*/memory/
$keptPaths = New-Object System.Collections.Generic.List[string]
[void]$keptPaths.Add((Join-Path $claudeHome 'settings.json'))

# desktop data roots for the markers display and cross-account session archiving
$DesktopRoots = @($desktop)

# CLI (~/.claude): identity, telemetry, policy stamps and caches (project MEMORY.md is preserved)
foreach ($name in @(
    '.claude.json', '.credentials.json', '.last-cleanup', 'history.jsonl',
    'backups', 'cache', 'ide', 'session-env', 'telemetry', 'shell-snapshots', 'statsig', 'debug',
    'paste-cache', 'todos', 'plans', 'tasks',
    'policy-limits.json', 'policy-limits.json.stamp.json', 'remote-settings.json'
)) {
    Add-UniquePath -List $raw -Path (Join-Path $claudeHome $name)
}
if (Test-Path -LiteralPath $claudeHome) {
    Get-ChildItem -LiteralPath $claudeHome -Force -File -Filter '.claude.json.*' -ErrorAction SilentlyContinue |
        ForEach-Object { Add-UniquePath -List $raw -Path $_.FullName }
}

# Squirrel / normal install desktop data
Add-DesktopDataTargets -List $raw -Root $desktop

foreach ($root in @(
    (Join-Path $env:LOCALAPPDATA 'Claude\logs'),
    (Join-Path $env:LOCALAPPDATA 'Claude-3p'),
    (Join-Path $env:LOCALAPPDATA 'claude-cli-nodejs'),
    (Join-Path $env:LOCALAPPDATA 'ClaudeDesktopRollbackBackups')
)) {
    Add-UniquePath -List $raw -Path $root
}

Add-CacheBreakTargets -List $raw -Dir (Join-Path $env:TEMP 'claude')
Add-CacheBreakTargets -List $raw -Dir (Join-Path $env:TEMP 'ClaudeModernInstaller')

# Isolated Aegis browser profile (cookies & localStorage ajs_anonymous_id for claude.ai)
$aegisHomeDir = if (-not [string]::IsNullOrWhiteSpace($env:AEGIS_CLAUDE_HOME)) {
    [System.IO.Path]::GetFullPath($env:AEGIS_CLAUDE_HOME)
} else {
    Join-Path $env:LOCALAPPDATA 'AegisClaude'
}
Add-UniquePath -List $raw -Path (Join-Path $aegisHomeDir 'browser-profile')

Get-ChildItem -LiteralPath $env:USERPROFILE -Force -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -eq '.claude.json' -or $_.Name -like '.claude.json.*' } |
    ForEach-Object { Add-UniquePath -List $raw -Path $_.FullName }

# Microsoft Store (MSIX) install: the package data is virtualized under
# ...\Packages\Claude_*\LocalCache\. The package root has protected ACLs and
# cannot be deleted, so we only touch the identity data inside it.
$packageRoot = Join-Path $env:LOCALAPPDATA 'Packages'
if (Test-Path -LiteralPath $packageRoot) {
    Get-ChildItem -LiteralPath $packageRoot -Force -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like 'Claude*' -or $_.Name -like 'Anthropic*' } |
        ForEach-Object {
            $lc = Join-Path $_.FullName 'LocalCache'
            $roaming = Join-Path $lc 'Roaming\Claude'
            if (Test-Path -LiteralPath $roaming) { $DesktopRoots += $roaming }
            Add-DesktopDataTargets -List $raw -Root $roaming
            [void]$configEdits.Add((Join-Path $roaming 'claude_desktop_config.json'))
            Add-UniquePath -List $raw -Path (Join-Path $lc 'Local\Claude\logs')
            Add-UniquePath -List $raw -Path (Join-Path $lc 'Local\Claude-3p')
            Add-UniquePath -List $raw -Path (Join-Path $lc 'Local\claude-cli-nodejs')
            Add-CacheBreakTargets -List $raw -Dir (Join-Path $lc 'Local\Temp\claude')
            Add-CacheBreakTargets -List $raw -Dir (Join-Path $_.FullName 'TempState\claude')
        }
}

$install = Join-Path $env:LOCALAPPDATA 'AnthropicClaude'
if (Test-Path -LiteralPath $install) {
    Get-ChildItem -LiteralPath $install -Force -File -Filter 'Squirrel-*.log' -ErrorAction SilentlyContinue |
        ForEach-Object { Add-UniquePath -List $raw -Path $_.FullName }
    Add-UniquePath -List $raw -Path (Join-Path $install 'packages\.betaId')
}

$targets = New-Object System.Collections.Generic.List[string]
foreach ($candidate in @($raw | Sort-Object { $_.Length })) {
    $covered = $false
    foreach ($kept in $targets) {
        $keptIsDir = Test-Path -LiteralPath $kept -PathType Container
        if ($keptIsDir -and (Test-ChildPath -Child $candidate -Parent $kept)) {
            $covered = $true
            break
        }
    }
    if (-not $covered) { [void]$targets.Add($candidate) }
}

function Get-TargetCategory {
    param([string]$Path)
    $browserDir = Join-Path $aegisHomeDir 'browser-profile'
    if ((Test-ChildPath -Child $Path -Parent $browserDir) -or $Path.Equals($browserDir, [System.StringComparison]::OrdinalIgnoreCase)) { return 'browser' }
    if ($Path.StartsWith((Join-Path $env:LOCALAPPDATA 'Packages'), [System.StringComparison]::OrdinalIgnoreCase)) { return 'msix' }
    if ($Path.Equals($claudeHome, [System.StringComparison]::OrdinalIgnoreCase) -or (Test-ChildPath -Child $Path -Parent $claudeHome)) { return 'cli' }
    if ((Split-Path -Leaf $Path) -like '.claude.json*') { return 'cli' }
    if (Test-ChildPath -Child $Path -Parent $desktop) { return 'desktop' }
    return 'cache'
}

function Get-CategoryTitle {
    param([string]$Key)
    switch ($Key) {
        'cli'     { return 'Claude Code (CLI)' }
        'desktop' { return 'Claude Desktop' }
        'msix'    { return 'Claude Desktop (Microsoft Store)' }
        'browser' { return (Select-Text 'Браузер Aegis' 'Aegis browser') }
        default   { return (Select-Text 'Кэш и журналы' 'Caches & logs') }
    }
}

Write-AegisHeader -Subtitle (Select-Text 'Сброс локальных идентификаторов' 'Local Identifier Reset')
Write-Host ''
if ($Apply) {
    Write-AegisNote (Select-Text 'Режим удаления: файлы будут удалены без дополнительного подтверждения.' 'Delete mode: files will be removed without a further prompt.') 'warn' 'warn'
} else {
    Write-AegisNote (Select-Text 'Режим просмотра: ничего не удаляется до вашего подтверждения.' 'Preview mode: nothing is deleted until you confirm.')
}
if ($Force -and -not $Apply) {
    Write-AegisNote (Select-Text 'Параметр -Force без -Apply игнорируется.' '-Force is ignored without -Apply.')
}
try {
    $msixPreview = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*Claude*' -or $_.Publisher -like '*Anthropic*' })
    if ($msixPreview.Count -gt 0) {
        Write-Host ''
        Write-AegisBadge -Status 'err' -Label 'Claude Desktop' -Detail (
            Select-Text 'Обнаружена запрещённая версия из Microsoft Store — замените её через пункт [2] в меню Aegis' 'Blocked Microsoft Store version detected — replace it via option [2] in the Aegis menu'
        )
    }
} catch {}

Write-AegisSection (Select-Text 'Текущие идентификаторы' 'Current identifiers')
Show-IdentityMarkers

$archivePlan = @(Get-SessionArchivePlan -ClaudeHomeDir $claudeHome -DesktopRootDirs $DesktopRoots)
$archiveBaseRoot = Join-Path $aegisHomeDir 'archived-sessions'

Write-AegisSection (Select-Text 'Будет удалено' 'Will be removed')
if ($targets.Count -eq 0) {
    Write-AegisNote (Select-Text 'Ничего не найдено — локальные идентификаторы уже отсутствуют.' 'Nothing found — local identifiers are already absent.') 'ok' 'muted'
} else {
    $groups = [ordered]@{ cli = @(); desktop = @(); msix = @(); browser = @(); cache = @() }
    $grandTotal = [int64]0
    foreach ($target in $targets) {
        $size = Get-ByteLength $target
        $grandTotal += $size
        $cat = Get-TargetCategory $target
        $groups[$cat] = @($groups[$cat]) + @([PSCustomObject]@{ Path = $target; Size = $size })
    }
    foreach ($key in @($groups.Keys)) {
        $items = @($groups[$key])
        if ($items.Count -eq 0) { continue }
        $sum = [int64]0
        foreach ($it in $items) { $sum += $it.Size }
        $countText = Format-AegisCount $items.Count 'объект' 'объекта' 'объектов' 'item' 'items'
        Write-AegisBadge -Status 'err' -Label (Get-CategoryTitle $key) -Detail "$countText · $(Format-Bytes $sum)"
        foreach ($it in @($items | Sort-Object Path)) {
            Write-AegisDetailLine ('{0,10}  {1}' -f (Format-Bytes $it.Size), $it.Path)
        }
    }
    Write-Host ''
    $totalText = Format-AegisCount $targets.Count 'объект' 'объекта' 'объектов' 'item' 'items'
    Write-AegisLine ((Select-Text '  Всего: ' '  Total: ') + "$totalText · $(Format-Bytes $grandTotal)") 'bold'
}

Write-AegisSection (Select-Text 'Изоляция проектов и прошлых сессий (в архив вне Claude)' 'Project & session isolation (archived outside Claude)')
if ($archivePlan.Count -eq 0) {
    Write-AegisNote (Select-Text 'Старых сессий с привязкой к прошлым аккаунтам не найдено.' 'No previous-account session transcripts found.') 'ok' 'muted'
} else {
    $archBytes = [int64]0
    foreach ($ap in $archivePlan) { $archBytes += [int64]$ap.Size }
    $archCountText = Format-AegisCount $archivePlan.Count 'объект' 'объекта' 'объектов' 'item' 'items'
    Write-AegisBadge -Status 'warn' -Label (Select-Text 'Сессии прошлых аккаунтов' 'Old account sessions') -Detail "$archCountText · $(Format-Bytes $archBytes)"
    Write-AegisNote (
        Select-Text `
            "Переносятся в $archiveBaseRoot\<дата>: транскрипты диалогов не теряются, но новый аккаунт не увидит старые OrgUUID / sessionId при открытии тех же проектов." `
            "Moved to $archiveBaseRoot\<timestamp>: chat transcripts are preserved on disk, while the new account cannot see old OrgUUID / sessionId when opening the same project folders."
    ) 'info' 'muted'
}

$svcs = @(Get-ClaudeServices)
$procs = @(Get-ClaudeProcesses)
if ($svcs.Count -gt 0 -or $procs.Count -gt 0) {
    Write-AegisSection (Select-Text 'Будут остановлены' 'Will be stopped')
    foreach ($svc in $svcs) {
        Write-AegisBadge -Status 'active' -Label (Select-Text 'Служба' 'Service') -Detail ('{0} ({1})' -f $svc.Name, $svc.Status)
    }
    foreach ($proc in $procs) {
        Write-AegisBadge -Status 'active' -Label (Select-Text 'Процесс' 'Process') -Detail ('{0} · PID {1}' -f $proc.Name, $proc.ProcessId)
    }
}

Write-AegisSection (Select-Text 'Сохраняется' 'Kept')
foreach ($path in $keptPaths) {
    if (-not (Test-Path -LiteralPath $path)) { continue }
    $size = Format-Bytes (Get-ByteLength $path)
    Write-AegisBadge -Status 'ok' -Label (Split-Path -Leaf $path) -Detail ('{0} · {1}' -f $size, $path)
}
Write-AegisBadge -Status 'ok' -Label 'MEMORY.md' -Detail (Select-Text 'Память всех проектов сохраняется на месте (метка originSessionId старого аккаунта очищается)' 'Memory files in all projects stay in place (old-account originSessionId metadata is stripped)')
Write-AegisBadge -Status 'ok' -Label (Select-Text 'Приложение Claude' 'Claude app') -Detail '%LOCALAPPDATA%\AnthropicClaude'
Write-AegisBadge -Status 'ok' -Label (Select-Text 'Система' 'System') -Detail (Select-Text 'Язык, часовой пояс и IP-адрес Windows' 'Windows language, timezone and IP address')
Write-AegisBadge -Status 'ok' -Label (Select-Text 'Основной браузер' 'Main browser') -Detail (Select-Text 'Cookies Chrome и Edge для claude.ai не затрагиваются' 'Chrome and Edge cookies for claude.ai are not touched')
Write-AegisBadge -Status 'info' -Label 'claude_desktop_config' -Detail (Select-Text 'Изменяется, а не удаляется: удаляются только идентификаторы учётных записей, MCP-серверы сохраняются' 'Edited, not deleted: only account identifiers are removed, MCP servers are kept')

if (-not $Apply) {
    Write-Host ''
    while ($true) {
        try {
            $answer = Read-Host (Select-Text '  Введите 1, чтобы удалить идентификаторы, или 2, чтобы выйти' '  Type 1 to delete identifiers or 2 to exit')
        } catch {
            Wait-Exit 0 (Select-Text 'Сброс отменён, изменения не внесены.' 'Reset canceled, nothing was changed.') 'info'
        }
        if ($answer -eq '1') { break }
        if ($answer -eq '2' -or [string]::IsNullOrWhiteSpace($answer)) { Wait-Exit 0 (Select-Text 'Сброс отменён, изменения не внесены.' 'Reset canceled, nothing was changed.') 'info' }
        Write-AegisLine (Select-Text '  Введите 1 или 2.' '  Type 1 or 2.') 'warn'
    }
}

Write-AegisSection (Select-Text 'Выполнение' 'Running')
Stop-ClaudeServicesAndProcesses -NoElevationPrompt:($Apply -and $Force)

$failed = New-Object System.Collections.Generic.List[string]
foreach ($target in $targets) {
    Write-AegisStep ((Select-Text 'Удаление ' 'Removing ') + $target)
    if (-not (Remove-Target $target)) {
        [void]$failed.Add($target)
    }
}

if ($failed.Count -gt 0) {
    Start-Sleep -Seconds 1
    $retry = @($failed.ToArray())
    $failed = New-Object System.Collections.Generic.List[string]
    foreach ($target in $retry) {
        if (-not (Remove-Target $target)) {
            [void]$failed.Add($target)
        }
    }
}

if ($archivePlan.Count -gt 0) {
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $archiveSessionDir = Join-Path $archiveBaseRoot $stamp
    Write-AegisStep ((Select-Text 'Изоляция сессий прошлых аккаунтов в архив ' 'Archiving previous-account sessions to ') + $archiveSessionDir)
    foreach ($ap in $archivePlan) {
        $destPath = Join-Path $archiveSessionDir $ap.RelDest
        if (-not (Move-ArchivePlanItem -Source $ap.Source -Destination $destPath)) {
            [void]$failed.Add($ap.Source)
        }
    }
}

$projectsDir = Join-Path $claudeHome 'projects'
if (Test-Path -LiteralPath $projectsDir -PathType Container) {
    $scrubbedCount = Clear-ProjectMemorySessionIds -ProjectsRoot $projectsDir
    if ($scrubbedCount -gt 0) {
        Write-AegisStep ((Select-Text 'Очищены метки старых сессий (originSessionId) в файлах MEMORY: ' 'Stripped old originSessionId metadata in MEMORY files: ') + $scrubbedCount)
    }
}

Write-AegisStep (Select-Text 'Обновление claude_desktop_config.json (MCP-серверы сохраняются)' 'Updating claude_desktop_config.json (MCP servers are kept)')
foreach ($cfg in $configEdits) {
    if (Test-Path -LiteralPath $cfg) {
        if (-not (Clear-DesktopIdentityFields -Path $cfg)) {
            [void]$failed.Add($cfg)
        }
    }
}

foreach ($dRoot in $DesktopRoots) {
    Initialize-CleanWebRtcPreferences -DesktopRoot $dRoot
}

Write-AegisSection (Select-Text 'Идентификаторы после сброса' 'Identifiers after reset')
Show-IdentityMarkers

$msixStillInstalled = $false
try {
    $msixCheck = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*Claude*' -or $_.Publisher -like '*Anthropic*' })
    if ($msixCheck.Count -gt 0) { $msixStillInstalled = $true }
} catch {}
if ($msixStillInstalled) {
    Write-Host ''
    Write-AegisNote (
        Select-Text `
            'Внимание: на ПК установлена версия Claude Desktop из Microsoft Store — она не изолирует часовой пояс Windows и заблокирована в Aegis. Запустите пункт [2] в меню Aegis: он удалит её и сразу поставит классическую версию Anthropic. Не скачивайте Claude с claude.ai/download — новый установщик снова ставит версию Store.' `
            'Warning: the Microsoft Store version of Claude Desktop is installed — it cannot isolate your Windows timezone and is blocked by Aegis. Run option [2] in the Aegis menu: it removes it and installs the classic Anthropic build. Do not download Claude from claude.ai/download — the new installer puts the Store version again.'
    ) 'warn' 'warn'
}

if ($failed.Count -eq 0) {
    Wait-Exit 0 (Select-Text 'Готово. Локальные идентификаторы удалены.' 'Done. Local identifiers removed.') 'ok'
}

Write-AegisSection (Select-Text 'Не удалось удалить' 'Could not remove')
foreach ($target in $failed) { Write-AegisDetailLine $target }
Wait-Exit 2 (Select-Text 'Не все файлы удалены. Полностью закройте Claude и повторите сброс.' 'Not all files were removed. Close Claude completely and run the reset again.') 'err'
