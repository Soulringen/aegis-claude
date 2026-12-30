#Requires -Version 5.1
Set-StrictMode -Version 2.0

if (-not (Get-Command -Name 'Resolve-AegisBrowserLanguageProfile' -ErrorAction SilentlyContinue)) {
    $bgLib = Join-Path $PSScriptRoot 'BrowserGuard.ps1'
    if (Test-Path -LiteralPath $bgLib -PathType Leaf) {
        . $bgLib
    }
}

function Test-IsAegisWrapperFile {
    param([string]$FilePath)
    $safe = Test-AegisSafeRegularFile -Path $FilePath -MaxBytes 65536
    if (-not $safe.Ok -or -not $safe.Exists) { return $false }
    $ext = [System.IO.Path]::GetExtension($FilePath).ToLowerInvariant()
    if ($ext -notin @('.cmd', '.bat', '.ps1', '')) { return $false }
    try {
        $head = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8)
        if ($head -match 'aegis-runtime-profile-v1|agenthaven-runtime-profile-v1') {
            return $true
        }
    } catch {
    }
    return $false
}

function Find-AegisCliTargets {
    param([string[]]$Names = @('claude'))
    $runtimeBin = Join-Path (Join-Path (Get-AegisHome) 'runtime') 'bin'
    $runtimeBinNorm = [System.IO.Path]::GetFullPath($runtimeBin).TrimEnd('\')

    $pathDirs = New-Object System.Collections.Generic.List[string]
    $rawPath = [string]$env:PATH
    foreach ($entry in @($rawPath.Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
        try {
            $clean = [System.IO.Path]::GetFullPath($entry.Trim().Trim('"')).TrimEnd('\')
            if (-not $clean.Equals($runtimeBinNorm, [System.StringComparison]::OrdinalIgnoreCase)) {
                [void]$pathDirs.Add($clean)
            }
        } catch {
        }
    }

    $found = New-Object System.Collections.Generic.List[object]
    foreach ($name in $Names) {
        $resolvedExe = ''
        # 1. Search current PATH excluding Aegis runtime\bin
        foreach ($dir in $pathDirs) {
            foreach ($ext in @('.exe', '.cmd', '.bat')) {
                $cand = Join-Path $dir "$name$ext"
                if (-not (Test-Path -LiteralPath $cand -PathType Leaf)) { continue }
                if (Test-AegisReparsePoint -Path $cand) { continue }
                if (Test-IsAegisWrapperFile -FilePath $cand) { continue }
                $resolvedExe = $cand
                break
            }
            if (-not [string]::IsNullOrWhiteSpace($resolvedExe)) { break }
        }

        # 2. Standard fallback paths
        if ([string]::IsNullOrWhiteSpace($resolvedExe)) {
            $fallbacks = @(
                (Join-Path $env:USERPROFILE ".local\bin\$name.exe"),
                (Join-Path $env:USERPROFILE ".local\bin\$name.cmd"),
                (Join-Path $env:APPDATA "npm\$name.cmd"),
                (Join-Path $env:LOCALAPPDATA "Programs\claude-code\$name.exe")
            )
            foreach ($cand in $fallbacks) {
                if (-not (Test-Path -LiteralPath $cand -PathType Leaf)) { continue }
                if (Test-AegisReparsePoint -Path $cand) { continue }
                if (Test-IsAegisWrapperFile -FilePath $cand) { continue }
                $resolvedExe = $cand
                break
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($resolvedExe)) {
            [void]$found.Add([PSCustomObject]@{
                Name       = $name
                Executable = $resolvedExe
                Wrapper    = (Join-Path $runtimeBin "$name.cmd")
            })
        }
    }
    return @($found.ToArray())
}

function Get-AegisMsixClaudePackages {
    $prevProg = $global:ProgressPreference
    $global:ProgressPreference = 'SilentlyContinue'
    try {
        return @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*Claude*' -or $_.Publisher -like '*Anthropic*' })
    } catch {
        return @()
    } finally {
        $global:ProgressPreference = $prevProg
        if (Get-Command Clear-AegisHostProgress -ErrorAction SilentlyContinue) { Clear-AegisHostProgress }
    }
}

function Stop-AegisClaudeDesktopProcesses {
    try {
        $cim = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue)
        foreach ($pr in $cim) {
            if ($pr.ProcessId -eq $PID) { continue }
            $nm = [string]$pr.Name
            $ex = [string]$pr.ExecutablePath
            if ($nm -match '^cowork' -or $ex -like '*\AnthropicClaude\*' -or $ex -like '*\WindowsApps\Claude*' -or ($nm -match '^Claude\.exe$')) {
                Stop-Process -Id $pr.ProcessId -Force -ErrorAction SilentlyContinue
            }
        }
    } catch {
        Get-Process -Name 'Claude', 'claude' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 600
}

function Export-AegisMsixSafeData {
    param(
        [string]$PackagesRoot = '',
        [string]$RoamingClaudeDir = ''
    )
    if ([string]::IsNullOrWhiteSpace($PackagesRoot)) { $PackagesRoot = Join-Path $env:LOCALAPPDATA 'Packages' }
    if ([string]::IsNullOrWhiteSpace($RoamingClaudeDir)) { $RoamingClaudeDir = Join-Path $env:APPDATA 'Claude' }

    $migratedConfig = $false
    $migratedSessions = 0
    if (-not (Test-Path -LiteralPath $PackagesRoot -PathType Container)) {
        return [PSCustomObject]@{ MigratedConfig = $false; MigratedSessions = 0 }
    }

    $uuidRe = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
    $pkgDirs = @(Get-ChildItem -LiteralPath $PackagesRoot -Force -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'Claude*' -or $_.Name -like 'Anthropic*' })
    foreach ($pd in $pkgDirs) {
        if (Test-AegisReparsePoint -Path $pd.FullName) { continue }
        $srcRoaming = Join-Path $pd.FullName 'LocalCache\Roaming\Claude'
        if (-not (Test-Path -LiteralPath $srcRoaming -PathType Container) -or (Test-AegisReparsePoint -Path $srcRoaming)) { continue }

        # 1. Migrate sanitized claude_desktop_config.json (preserving mcpServers, stripping old account/device UUIDs)
        $srcCfgPath = Join-Path $srcRoaming 'claude_desktop_config.json'
        $parsedSrc = Read-AegisSafeJson -Path $srcCfgPath
        if ($parsedSrc.Ok -and $parsedSrc.Exists -and $null -ne $parsedSrc.Data -and -not ($parsedSrc.Data -is [System.Collections.IDictionary])) {
            try {
                $cfgObj = $parsedSrc.Data
                $prefs = Get-AegisProp $cfgObj 'preferences' $null
                if ($null -ne $prefs -and $null -ne $prefs.PSObject) {
                    foreach ($pn in @($prefs.PSObject.Properties.Name)) {
                        if ($pn -eq 'remoteToolsDeviceName' -or $pn -like '*ByAccount' -or $pn -match $uuidRe) {
                            $prefs.PSObject.Properties.Remove($pn)
                        }
                    }
                    $ep = Get-AegisProp $prefs 'epitaxyPrefs' $null
                    if ($null -ne $ep -and $null -ne $ep.PSObject) {
                        foreach ($en in @($ep.PSObject.Properties.Name)) {
                            if ($en -match $uuidRe -or $en -in @('dframe-code-sections', 'epitaxy-serene-whistle-decided', 'epitaxy-split-suggestion')) {
                                $ep.PSObject.Properties.Remove($en)
                            }
                        }
                    }
                }

                if (-not (Test-Path -LiteralPath $RoamingClaudeDir -PathType Container)) {
                    New-Item -ItemType Directory -Path $RoamingClaudeDir -Force | Out-Null
                }
                $dstCfgPath = Join-Path $RoamingClaudeDir 'claude_desktop_config.json'
                if (-not (Test-Path -LiteralPath $dstCfgPath -PathType Leaf)) {
                    Write-AegisTextAtomic -Path $dstCfgPath -Content (($cfgObj | ConvertTo-Json -Depth 30) + "`r`n")
                    $migratedConfig = $true
                } else {
                    $srcMcp = Get-AegisProp $cfgObj 'mcpServers' $null
                    $parsedDst = Read-AegisSafeJson -Path $dstCfgPath
                    if ($null -ne $srcMcp -and $null -ne $srcMcp.PSObject -and $parsedDst.Ok -and $null -ne $parsedDst.Data -and -not ($parsedDst.Data -is [System.Collections.IDictionary])) {
                        $dstObj = $parsedDst.Data
                        $dstMcp = Get-AegisProp $dstObj 'mcpServers' $null
                        if ($null -eq $dstMcp) {
                            $dstObj | Add-Member -NotePropertyName 'mcpServers' -NotePropertyValue $srcMcp -Force
                            Write-AegisTextAtomic -Path $dstCfgPath -Content (($dstObj | ConvertTo-Json -Depth 30) + "`r`n")
                            $migratedConfig = $true
                        } else {
                            $addedAny = $false
                            foreach ($mcpProp in @($srcMcp.PSObject.Properties)) {
                                if ($null -eq $dstMcp.PSObject.Properties[$mcpProp.Name]) {
                                    $dstMcp | Add-Member -NotePropertyName $mcpProp.Name -NotePropertyValue $mcpProp.Value -Force
                                    $addedAny = $true
                                }
                            }
                            if ($addedAny) {
                                Write-AegisTextAtomic -Path $dstCfgPath -Content (($dstObj | ConvertTo-Json -Depth 30) + "`r`n")
                                $migratedConfig = $true
                            }
                        }
                    }
                }
            } catch {}
        }

        # 2. Migrate local session folders (never copy ant-did, Cookies, Local Storage, or config.json)
        foreach ($sessName in @('claude-code-sessions', 'local-agent-mode-sessions')) {
            $srcSess = Join-Path $srcRoaming $sessName
            if (-not (Test-Path -LiteralPath $srcSess -PathType Container) -or (Test-AegisReparsePoint -Path $srcSess)) { continue }
            $dstSess = Join-Path $RoamingClaudeDir $sessName
            if (-not (Test-Path -LiteralPath $dstSess -PathType Container)) {
                New-Item -ItemType Directory -Path $dstSess -Force | Out-Null
            }
            try {
                foreach ($child in @(Get-ChildItem -LiteralPath $srcSess -Force -ErrorAction SilentlyContinue)) {
                    if ($child.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                    $destTarget = Join-Path $dstSess $child.Name
                    if (-not (Test-Path -LiteralPath $destTarget)) {
                        Copy-Item -LiteralPath $child.FullName -Destination $destTarget -Recurse -Force -ErrorAction SilentlyContinue
                        $migratedSessions++
                    }
                }
            } catch {}
        }
    }

    return [PSCustomObject]@{
        MigratedConfig   = $migratedConfig
        MigratedSessions = $migratedSessions
    }
}

function Get-AegisClaudeAutostartStatus {
    param(
        [string]$RegistrySubKey = 'Software\Microsoft\Windows\CurrentVersion\Run',
        [string]$StartupFolder = ''
    )
    if ([string]::IsNullOrWhiteSpace($StartupFolder)) {
        try { $StartupFolder = [Environment]::GetFolderPath('Startup') } catch { $StartupFolder = '' }
    }
    $regEntries = New-Object System.Collections.Generic.List[object]
    try {
        $rk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($RegistrySubKey, $false)
        if ($null -ne $rk) {
            try {
                foreach ($vn in @($rk.GetValueNames())) {
                    $val = [string]$rk.GetValue($vn, '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                    if ($vn -match '^(?i)(Claude|AnthropicClaude|electron\.app\.Claude)$' -or $val -match '(?i)\\AnthropicClaude\\.*(claude|Update)\.exe') {
                        $vk = 'String'
                        try { $vk = $rk.GetValueKind($vn).ToString() } catch {}
                        [void]$regEntries.Add([ordered]@{ name = $vn; value = $val; kind = $vk })
                    }
                }
            } finally {
                $rk.Dispose()
            }
        }
    } catch {}

    $startupShortcut = ''
    if (-not [string]::IsNullOrWhiteSpace($StartupFolder) -and (Test-Path -LiteralPath $StartupFolder -PathType Container)) {
        $candLnk = Join-Path $StartupFolder 'Claude.lnk'
        if (Test-Path -LiteralPath $candLnk -PathType Leaf) {
            try {
                $wsh = New-Object -ComObject WScript.Shell
                $sc = $wsh.CreateShortcut($candLnk)
                if ([string]$sc.TargetPath -match '(?i)\\AnthropicClaude\\') {
                    $startupShortcut = $candLnk
                }
            } catch {}
        }
    }

    return [PSCustomObject]@{
        Enabled         = ($regEntries.Count -gt 0 -or -not [string]::IsNullOrWhiteSpace($startupShortcut))
        RegistryEntries = @($regEntries.ToArray())
        StartupShortcut = $startupShortcut
    }
}

function Disable-AegisClaudeWindowsAutostart {
    param(
        $BackupSession = $null,
        [string]$RegistrySubKey = 'Software\Microsoft\Windows\CurrentVersion\Run',
        [string]$StartupFolder = ''
    )
    $st = Get-AegisClaudeAutostartStatus -RegistrySubKey $RegistrySubKey -StartupFolder $StartupFolder
    if (-not $st.Enabled) { return $false }

    if ($null -ne $BackupSession -and $st.RegistryEntries.Count -gt 0) {
        [void](Save-AegisStateSnapshot -Session $BackupSession -Name 'windows-claude-autostart-v1' -Payload @{
            subkey  = $RegistrySubKey
            entries = @($st.RegistryEntries)
        })
    }

    if ($st.RegistryEntries.Count -gt 0) {
        try {
            $rk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($RegistrySubKey, $true)
            if ($null -ne $rk) {
                try {
                    foreach ($e in $st.RegistryEntries) {
                        $rk.DeleteValue([string]$e['name'], $false)
                    }
                } finally {
                    $rk.Dispose()
                }
            }
        } catch {}
    }

    if (-not [string]::IsNullOrWhiteSpace($st.StartupShortcut) -and (Test-Path -LiteralPath $st.StartupShortcut -PathType Leaf)) {
        Remove-Item -LiteralPath $st.StartupShortcut -Force -ErrorAction SilentlyContinue
    }
    return $true
}

function Restore-AegisClaudeAutostartState {
    param($StateData)
    $subKey = [string](Get-AegisProp $StateData 'subkey' 'Software\Microsoft\Windows\CurrentVersion\Run')
    $entries = @(Get-AegisProp $StateData 'entries' @())
    if ($entries.Count -eq 0) { return }
    try {
        $rk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($subKey, $true)
        if ($null -eq $rk) {
            $rk = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($subKey)
        }
        try {
            foreach ($e in $entries) {
                $nm = [string](Get-AegisProp $e 'name' '')
                $vl = [string](Get-AegisProp $e 'value' '')
                $kd = [string](Get-AegisProp $e 'kind' 'String')
                if ([string]::IsNullOrWhiteSpace($nm)) { continue }
                $vk = if ($kd -eq 'ExpandString') { [Microsoft.Win32.RegistryValueKind]::ExpandString } else { [Microsoft.Win32.RegistryValueKind]::String }
                $rk.SetValue($nm, $vl, $vk)
            }
        } finally {
            $rk.Dispose()
        }
    } catch {}
}

function Remove-AegisUnprotectedDesktopShortcuts {
    param([string]$DesktopFolder = '')
    if ([string]::IsNullOrWhiteSpace($DesktopFolder)) {
        try { $DesktopFolder = [Environment]::GetFolderPath('Desktop') } catch { $DesktopFolder = '' }
    }
    if ([string]::IsNullOrWhiteSpace($DesktopFolder) -or -not (Test-Path -LiteralPath $DesktopFolder -PathType Container)) {
        return $false
    }
    $removed = $false
    foreach ($lnkName in @('Claude.lnk', 'Anthropic Claude.lnk')) {
        $cand = Join-Path $DesktopFolder $lnkName
        if (-not (Test-Path -LiteralPath $cand -PathType Leaf) -or (Test-AegisReparsePoint -Path $cand)) { continue }
        try {
            $wsh = New-Object -ComObject WScript.Shell
            $sc = $wsh.CreateShortcut($cand)
            $tp = [string]$sc.TargetPath
            if ($tp -match '(?i)\\AnthropicClaude\\.*(claude|Update)\.exe') {
                Remove-Item -LiteralPath $cand -Force -ErrorAction SilentlyContinue
                if (-not (Test-Path -LiteralPath $cand)) { $removed = $true }
            }
        } catch {}
    }
    return $removed
}

function Protect-AegisStartMenuShortcuts {
    param(
        [string]$LauncherPath,
        [string]$IconExePath = '',
        [string]$ProgramsFolder = ''
    )
    if ([string]::IsNullOrWhiteSpace($LauncherPath) -or -not (Test-Path -LiteralPath $LauncherPath -PathType Leaf)) {
        return $false
    }
    if ([string]::IsNullOrWhiteSpace($ProgramsFolder)) {
        $ProgramsFolder = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
    }
    if (-not (Test-Path -LiteralPath $ProgramsFolder -PathType Container)) {
        return $false
    }
    $wscriptExe = Join-Path $env:SystemRoot 'System32\wscript.exe'
    $updated = $false
    $candidates = @(
        (Join-Path $ProgramsFolder 'Anthropic\Claude.lnk'),
        (Join-Path $ProgramsFolder 'Claude.lnk'),
        (Join-Path $ProgramsFolder 'Anthropic Claude.lnk')
    )
    foreach ($cand in $candidates) {
        if (-not (Test-Path -LiteralPath $cand -PathType Leaf) -or (Test-AegisReparsePoint -Path $cand)) { continue }
        try {
            $wsh = New-Object -ComObject WScript.Shell
            $sc = $wsh.CreateShortcut($cand)
            $tp = [string]$sc.TargetPath
            if ($tp -match '(?i)\\AnthropicClaude\\.*(claude|Update)\.exe') {
                $sc.TargetPath = $wscriptExe
                $sc.Arguments = "//NoLogo `"$LauncherPath`""
                $sc.WindowStyle = 1
                if (-not [string]::IsNullOrWhiteSpace($IconExePath) -and (Test-Path -LiteralPath $IconExePath -PathType Leaf)) {
                    $sc.IconLocation = "$IconExePath,0"
                }
                $sc.Description = 'Launch Claude Desktop with Aegis Kill-Switch, timezone/locale isolation, and WebRTC UDP guard'
                $sc.Save()
                $updated = $true
            }
        } catch {}
    }
    return $updated
}

function Compare-AegisVersionString {
    param(
        [string]$Left,
        [string]$Right
    )
    $cleanL = ([string]$Left).Trim() -replace '^v', '' -replace '[-+].*$', ''
    $cleanR = ([string]$Right).Trim() -replace '^v', '' -replace '[-+].*$', ''
    $vl = $null
    $vr = $null
    if ([Version]::TryParse($cleanL, [ref]$vl) -and [Version]::TryParse($cleanR, [ref]$vr)) {
        return $vl.CompareTo($vr)
    }
    return [string]::Compare($cleanL, $cleanR, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-AegisDesktopMsixShieldStatus {
    param(
        [string]$PolicySubKey = 'SOFTWARE\Policies\Claude',
        [string]$LocalAppDataDir = '',
        [string]$TempDir = ''
    )
    if ([string]::IsNullOrWhiteSpace($LocalAppDataDir)) { $LocalAppDataDir = $env:LOCALAPPDATA }
    if ([string]::IsNullOrWhiteSpace($TempDir)) { $TempDir = $env:TEMP }

    $policyActive = $false
    try {
        $rk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($PolicySubKey, $false)
        if ($null -ne $rk) {
            try {
                $val = $rk.GetValue('disableAutoUpdates', $null)
                if ($null -ne $val -and ([string]$val -eq '1' -or $val -eq $true)) {
                    $policyActive = $true
                }
            } finally {
                $rk.Dispose()
            }
        }
    } catch {}

    # Non-admin local configLibrary tier (%LOCALAPPDATA%\Claude-3p\configLibrary)
    $localConfigActive = $false
    $cfgLibDir = if (-not [string]::IsNullOrWhiteSpace($LocalAppDataDir)) {
        Join-Path (Join-Path $LocalAppDataDir 'Claude-3p') 'configLibrary'
    } else { '' }
    if (-not [string]::IsNullOrWhiteSpace($cfgLibDir) -and (Test-Path -LiteralPath (Join-Path $cfgLibDir '_meta.json') -PathType Leaf)) {
        $metaParsed = Read-AegisSafeJson -Path (Join-Path $cfgLibDir '_meta.json')
        if ($metaParsed.Ok -and $null -ne $metaParsed.Data) {
            $appId = [string](Get-AegisProp $metaParsed.Data 'appliedId' '')
            if ($appId -match '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') {
                $cfgFile = Join-Path $cfgLibDir "$appId.json"
                $cfgParsed = Read-AegisSafeJson -Path $cfgFile
                if ($cfgParsed.Ok -and $null -ne $cfgParsed.Data -and [bool](Get-AegisProp $cfgParsed.Data 'disableAutoUpdates' $false)) {
                    $localConfigActive = $true
                }
            }
        }
    }

    $sentinelPath = if (-not [string]::IsNullOrWhiteSpace($LocalAppDataDir)) {
        Join-Path (Join-Path $LocalAppDataDir 'Claude-Data') 'claude_pzs8sxrjxfjjc'
    } else { '' }
    $sentinelActive = (-not [string]::IsNullOrWhiteSpace($sentinelPath)) -and (Test-Path -LiteralPath $sentinelPath -PathType Leaf)

    $stagedDir = if (-not [string]::IsNullOrWhiteSpace($TempDir)) { Join-Path $TempDir 'ClaudeModernInstaller' } else { '' }
    $stagedMsixPresent = $false
    if (-not [string]::IsNullOrWhiteSpace($stagedDir) -and (Test-Path -LiteralPath $stagedDir -PathType Container)) {
        $stagedFiles = @(Get-ChildItem -LiteralPath $stagedDir -Force -ErrorAction SilentlyContinue)
        if ($stagedFiles.Count -gt 0) { $stagedMsixPresent = $true }
    }

    return [PSCustomObject]@{
        Active            = ($sentinelActive -and ($localConfigActive -or $policyActive) -and -not $stagedMsixPresent)
        PolicyActive      = $policyActive
        LocalConfigActive = $localConfigActive
        SentinelActive    = $sentinelActive
        StagedMsixPresent = $stagedMsixPresent
        SentinelPath      = $sentinelPath
        StagedDir         = $stagedDir
    }
}

function Enable-AegisDesktopMsixShield {
    param(
        $BackupSession = $null,
        [string]$PolicySubKey = 'SOFTWARE\Policies\Claude',
        [string]$LocalAppDataDir = '',
        [string]$TempDir = ''
    )
    if ([string]::IsNullOrWhiteSpace($LocalAppDataDir)) { $LocalAppDataDir = $env:LOCALAPPDATA }
    if ([string]::IsNullOrWhiteSpace($TempDir)) { $TempDir = $env:TEMP }

    $sentinelDir = Join-Path $LocalAppDataDir 'Claude-Data'
    $sentinelPath = Join-Path $sentinelDir 'claude_pzs8sxrjxfjjc'
    $cfgLibDir = Join-Path (Join-Path $LocalAppDataDir 'Claude-3p') 'configLibrary'
    $aegisCfgId = '00000000-ae61-4c1a-8000-000000000001'
    $metaPath = Join-Path $cfgLibDir '_meta.json'
    $cfgJsonPath = Join-Path $cfgLibDir "$aegisCfgId.json"
    $stagedDir = Join-Path $TempDir 'ClaudeModernInstaller'

    if ($null -ne $BackupSession) {
        $keyExisted = $false
        $valExisted = $false
        $prevVal = $null
        $prevKind = 'DWord'
        try {
            $rkRead = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($PolicySubKey, $false)
            if ($null -ne $rkRead) {
                $keyExisted = $true
                try {
                    $vNames = @($rkRead.GetValueNames())
                    if ($vNames -contains 'disableAutoUpdates') {
                        $valExisted = $true
                        $prevVal = $rkRead.GetValue('disableAutoUpdates', $null)
                        $prevKind = $rkRead.GetValueKind('disableAutoUpdates').ToString()
                    }
                } finally {
                    $rkRead.Dispose()
                }
            }
        } catch {}

        $sentinelExisted = Test-Path -LiteralPath $sentinelPath
        $metaExisted = Test-Path -LiteralPath $metaPath -PathType Leaf
        $prevMetaRaw = if ($metaExisted) { [System.IO.File]::ReadAllText($metaPath, [System.Text.Encoding]::UTF8) } else { '' }
        [void](Save-AegisStateSnapshot -Session $BackupSession -Name 'windows-claude-update-shield-v1' -Payload @{
            subkey            = $PolicySubKey
            key_existed       = $keyExisted
            value_existed     = $valExisted
            previous_value    = $prevVal
            previous_kind     = $prevKind
            sentinel_path     = $sentinelPath
            sentinel_existed  = $sentinelExisted
            meta_path         = $metaPath
            meta_existed      = $metaExisted
            previous_meta_raw = $prevMetaRaw
            aegis_cfg_path    = $cfgJsonPath
        })
    }

    # Best-effort HKCU\SOFTWARE\Policies\Claude (succeeds when elevated; standard users rely on configLibrary + sentinel below)
    $policySet = $false
    try {
        $rkWrite = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($PolicySubKey)
        if ($null -ne $rkWrite) {
            try {
                $rkWrite.SetValue('disableAutoUpdates', 1, [Microsoft.Win32.RegistryValueKind]::DWord)
                $policySet = $true
            } finally {
                $rkWrite.Dispose()
            }
        }
    } catch {}

    # Non-admin local configLibrary tier: sets disableAutoUpdates=true without Administrator rights
    $localConfigSet = $false
    try {
        if (-not (Test-Path -LiteralPath $cfgLibDir -PathType Container)) {
            New-Item -ItemType Directory -Path $cfgLibDir -Force | Out-Null
        }
        $mergedObj = [ordered]@{ disableAutoUpdates = $true }
        if (Test-Path -LiteralPath $metaPath -PathType Leaf) {
            $existingMeta = Read-AegisSafeJson -Path $metaPath
            if ($existingMeta.Ok -and $null -ne $existingMeta.Data) {
                $oldId = [string](Get-AegisProp $existingMeta.Data 'appliedId' '')
                if ($oldId -match '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') {
                    $oldCfgPath = Join-Path $cfgLibDir "$oldId.json"
                    $oldCfg = Read-AegisSafeJson -Path $oldCfgPath
                    if ($oldCfg.Ok -and $null -ne $oldCfg.Data -and $null -ne $oldCfg.Data.PSObject) {
                        foreach ($p in @($oldCfg.Data.PSObject.Properties)) {
                            if ($p.Name -ne 'disableAutoUpdates') {
                                $mergedObj[$p.Name] = $p.Value
                            }
                        }
                    }
                }
            }
        }
        Write-AegisTextAtomic -Path $cfgJsonPath -Content (($mergedObj | ConvertTo-Json -Depth 10) + "`r`n")
        Write-AegisTextAtomic -Path $metaPath -Content ('{"appliedId":"' + $aegisCfgId + '"}' + "`r`n")
        $localConfigSet = $true
    } catch {}

    # 0-byte file sentinel in %LOCALAPPDATA%\Claude-Data\claude_pzs8sxrjxfjjc:
    # Blocks [modern-installer] eligibility (`I(LOCALAPPDATA) !== null` -> "leftover_profile")
    # while keeping `userData` in %APPDATA%\Claude (`isDirectory() === false` -> "occupied", not "moved").
    $sentinelSet = $false
    try {
        if (-not (Test-Path -LiteralPath $sentinelDir -PathType Container)) {
            New-Item -ItemType Directory -Path $sentinelDir -Force | Out-Null
        }
        if (-not (Test-Path -LiteralPath $sentinelPath -PathType Container)) {
            if (-not (Test-Path -LiteralPath $sentinelPath -PathType Leaf)) {
                [System.IO.File]::WriteAllBytes($sentinelPath, [byte[]]@())
            }
            $sentinelSet = (Test-Path -LiteralPath $sentinelPath -PathType Leaf)
        }
    } catch {}

    $stagedRemoved = $false
    if (Test-Path -LiteralPath $stagedDir) {
        if (-not (Test-AegisReparsePoint -Path $stagedDir)) {
            Remove-Item -LiteralPath $stagedDir -Recurse -Force -ErrorAction SilentlyContinue
            $stagedRemoved = (-not (Test-Path -LiteralPath $stagedDir))
        }
    }

    return [PSCustomObject]@{
        Ok                = ($sentinelSet -and ($localConfigSet -or $policySet))
        PolicySet         = $policySet
        LocalConfigSet    = $localConfigSet
        SentinelSet       = $sentinelSet
        StagedMsixRemoved = $stagedRemoved
    }
}

function Restore-AegisDesktopMsixShieldState {
    param($StateData)
    $subKey = [string](Get-AegisProp $StateData 'subkey' 'SOFTWARE\Policies\Claude')
    $keyExisted = [bool](Get-AegisProp $StateData 'key_existed' $false)
    $valExisted = [bool](Get-AegisProp $StateData 'value_existed' $false)
    $prevVal = Get-AegisProp $StateData 'previous_value' $null
    $prevKind = [string](Get-AegisProp $StateData 'previous_kind' 'DWord')
    $sentinelPath = [string](Get-AegisProp $StateData 'sentinel_path' '')
    $sentinelExisted = [bool](Get-AegisProp $StateData 'sentinel_existed' $false)
    $metaPath = [string](Get-AegisProp $StateData 'meta_path' '')
    $metaExisted = [bool](Get-AegisProp $StateData 'meta_existed' $false)
    $prevMetaRaw = [string](Get-AegisProp $StateData 'previous_meta_raw' '')
    $aegisCfgPath = [string](Get-AegisProp $StateData 'aegis_cfg_path' '')

    try {
        $rk = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($subKey, $true)
        if ($null -ne $rk) {
            $remainingCount = 0
            try {
                if ($valExisted -and $null -ne $prevVal) {
                    $vk = if ($prevKind -eq 'String') { [Microsoft.Win32.RegistryValueKind]::String } else { [Microsoft.Win32.RegistryValueKind]::DWord }
                    $rk.SetValue('disableAutoUpdates', $prevVal, $vk)
                } else {
                    $rk.DeleteValue('disableAutoUpdates', $false)
                }
                $remainingCount = @($rk.GetValueNames()).Count + @($rk.GetSubKeyNames()).Count
            } finally {
                $rk.Dispose()
            }
            if (-not $keyExisted -and $remainingCount -eq 0) {
                [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKey($subKey, $false)
            }
        }
    } catch {}

    if (-not [string]::IsNullOrWhiteSpace($aegisCfgPath) -and (Test-Path -LiteralPath $aegisCfgPath -PathType Leaf)) {
        Remove-Item -LiteralPath $aegisCfgPath -Force -ErrorAction SilentlyContinue
    }
    if (-not [string]::IsNullOrWhiteSpace($metaPath)) {
        if ($metaExisted -and -not [string]::IsNullOrWhiteSpace($prevMetaRaw)) {
            try { Write-AegisTextAtomic -Path $metaPath -Content $prevMetaRaw } catch {}
        } elseif (Test-Path -LiteralPath $metaPath -PathType Leaf) {
            Remove-Item -LiteralPath $metaPath -Force -ErrorAction SilentlyContinue
        }
    }

    if (-not $sentinelExisted -and -not [string]::IsNullOrWhiteSpace($sentinelPath)) {
        try {
            if ((Test-Path -LiteralPath $sentinelPath -PathType Leaf) -and (Get-Item -LiteralPath $sentinelPath -Force).Length -eq 0) {
                Remove-Item -LiteralPath $sentinelPath -Force -ErrorAction SilentlyContinue
            }
        } catch {}
    }
}

function Remove-AegisMsixClaudePackages {
    $pkgs = @(Get-AegisMsixClaudePackages)
    if ($pkgs.Count -eq 0) {
        return [PSCustomObject]@{ Ok = $true; Removed = 0; Error = '' }
    }
    $removed = 0
    $prevProg = $global:ProgressPreference
    $global:ProgressPreference = 'SilentlyContinue'
    try {
        Stop-AegisClaudeDesktopProcesses
        foreach ($pk in $pkgs) {
            Remove-AppxPackage -Package $pk.PackageFullName -ErrorAction Stop
            $removed++
        }
        $left = @(Get-AegisMsixClaudePackages)
        return [PSCustomObject]@{ Ok = ($left.Count -eq 0); Removed = $removed; Error = '' }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Removed = $removed; Error = $_.Exception.Message }
    } finally {
        $global:ProgressPreference = $prevProg
        if (Get-Command Clear-AegisHostProgress -ErrorAction SilentlyContinue) { Clear-AegisHostProgress }
    }
}

function Format-AegisMegabytes {
    param([double]$Bytes)
    return ('{0:N0}' -f ($Bytes / 1MB)).Replace([char]0x00A0, ' ')
}

function Invoke-AegisFileDownload {
    # Resumable large-file download through the verified route with a live progress line.
    # curl aborts a stalled transfer (<1 KB/s for 90 s) and the next attempt resumes with --continue-at.
    param(
        [string]$Url,
        [string]$OutFile,
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'direct',
        $SysProxy = $null,
        [int]$MaxAttempts = 3,
        [int]$AttemptSeconds = 1800
    )
    $common = @('-q', '--silent', '--show-error', '--fail', '--location', '--max-redirs', '5',
        '--proto', '=https', '--tlsv1.2', '--ssl-revoke-best-effort', '--user-agent', 'AegisClaude/2.0')

    # Expected size from the final redirect target (best effort)
    $total = [long]0
    $head = Invoke-AegisCurl -Arguments ($common + @('--head', '--connect-timeout', '15', '--max-time', '40', '--url', $Url)) -RouteMode $RouteMode -SysProxy $SysProxy -TimeoutMs 45000
    if ($head.Ok) {
        $lens = [regex]::Matches([string]$head.Output, '(?im)^content-length:\s*(\d+)')
        if ($lens.Count -gt 0) { [void][long]::TryParse($lens[$lens.Count - 1].Groups[1].Value, [ref]$total) }
    }

    $interactive = Test-InteractiveConsole
    $lastErr = ''
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        $resume = (Test-Path -LiteralPath $OutFile -PathType Leaf) -and ((Get-Item -LiteralPath $OutFile -Force).Length -gt 0)
        $dlArgs = $common + @('--connect-timeout', '20', '--max-time', [string]$AttemptSeconds,
            '--speed-limit', '1024', '--speed-time', '90', '--output', $OutFile)
        if ($resume) { $dlArgs += @('--continue-at', '-') }
        $dlArgs += @('--url', $Url)

        $psi = New-AegisCurlStartInfo -Arguments $dlArgs -RouteMode $RouteMode -SysProxy $SysProxy
        if ($null -eq $psi) { return [PSCustomObject]@{ Ok = $false; Error = 'curl_missing'; Bytes = 0; Total = $total } }
        $proc = [System.Diagnostics.Process]::Start($psi)
        $errTask = $proc.StandardError.ReadToEndAsync()
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $samples = New-Object System.Collections.Generic.Queue[object]
        $hardDeadline = [DateTime]::UtcNow.AddSeconds($AttemptSeconds + 30)
        while (-not $proc.WaitForExit(500)) {
            if ([DateTime]::UtcNow -gt $hardDeadline) { try { $proc.Kill() } catch {}; break }
            if (-not $interactive) { continue }
            $cur = [long]0
            try { if (Test-Path -LiteralPath $OutFile) { $cur = (Get-Item -LiteralPath $OutFile -Force).Length } } catch {}
            $now = [DateTime]::UtcNow
            $samples.Enqueue(@($now, $cur))
            while ($samples.Count -gt 12) { [void]$samples.Dequeue() }
            $first = $samples.Peek()
            $dt = ($now - [DateTime]$first[0]).TotalSeconds
            $speed = if ($dt -gt 0.5) { [double]($cur - [long]$first[1]) / $dt } else { 0 }
            $line = '    ' + (Format-AegisMegabytes $cur)
            if ($total -gt 0) {
                $pct = [Math]::Min(100, [Math]::Floor(100.0 * $cur / $total))
                $line += " / $(Format-AegisMegabytes $total) $(Select-Text 'МБ' 'MB') ($pct%)"
            } else {
                $line += ' ' + (Select-Text 'МБ' 'MB')
            }
            if ($speed -gt 0) {
                $line += ('  ·  {0:N1} {1}' -f ($speed / 1MB), (Select-Text 'МБ/с' 'MB/s'))
                if ($total -gt $cur) {
                    $eta = [Math]::Ceiling(($total - $cur) / $speed / 60)
                    $line += '  ·  ' + (Select-Text "осталось ~$eta мин" "~$eta min left")
                }
            }
            try { Write-Host ("`r" + $line.PadRight(78)) -NoNewline -ForegroundColor DarkGray } catch {}
        }
        $proc.WaitForExit()
        if ($interactive) { try { Write-Host '' } catch {} }
        $stderr = ''
        try { $stderr = ([string]$errTask.GetAwaiter().GetResult()).Trim() } catch {}
        try { [void]$outTask.GetAwaiter().GetResult() } catch {}

        $size = [long]0
        if (Test-Path -LiteralPath $OutFile -PathType Leaf) { $size = (Get-Item -LiteralPath $OutFile -Force).Length }
        if ($proc.ExitCode -eq 0 -and $size -gt 0 -and ($total -le 0 -or $size -eq $total)) {
            return [PSCustomObject]@{ Ok = $true; Error = ''; Bytes = $size; Total = $total }
        }
        # HTTP 416 on resume means the file is already complete
        if ($total -gt 0 -and $size -eq $total) {
            return [PSCustomObject]@{ Ok = $true; Error = ''; Bytes = $size; Total = $total }
        }
        if ($total -gt 0 -and $size -gt $total) {
            Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        }
        # Exit 33: the server refused the byte range, so the next attempt restarts from zero
        if ($proc.ExitCode -eq 33) {
            Remove-Item -LiteralPath $OutFile -Force -ErrorAction SilentlyContinue
        }
        $lastErr = if (-not [string]::IsNullOrWhiteSpace($stderr)) { $stderr } else { "curl_exit_$($proc.ExitCode)" }
        if ($attempt -lt $MaxAttempts -and $interactive) {
            Write-AegisStep (Select-Text "Соединение прервалось ($lastErr) — продолжаю загрузку с места остановки ($($attempt + 1)/$MaxAttempts)…" "Connection dropped ($lastErr) — resuming download ($($attempt + 1)/$MaxAttempts)…")
        }
    }
    return [PSCustomObject]@{ Ok = $false; Error = $lastErr; Bytes = 0; Total = $total }
}

function Test-AegisSquirrelInstaller {
    # The classic Claude Desktop installer is a Squirrel Setup.exe; the 8 MB claude.ai/download
    # bootstrapper installs the MSIX package instead and must never be executed by Aegis.
    param([string]$Path)
    try {
        $fs = [System.IO.File]::OpenRead($Path)
        try {
            $len = [int][Math]::Min($fs.Length, 1048576)
            $buf = New-Object byte[] $len
            [void]$fs.Read($buf, 0, $len)
        } finally {
            $fs.Dispose()
        }
        $u16 = [System.Text.Encoding]::Unicode.GetString($buf)
        return ($u16.Contains('SquirrelSetup.log') -and $u16.Contains('Update.exe'))
    } catch {
        return $false
    }
}

function Install-AegisStandardClaudeDesktop {
    param(
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'direct',
        $SysProxy = $null,
        [scriptblock]$OnStep = $null,
        [string]$MockInstallerPath = ''
    )
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'x64' }
    $downloadUrl = "https://api.anthropic.com/api/desktop/win32/$arch/exe/latest/redirect"
    $tmpDir = Join-Path $env:TEMP ("aegis-claude-installer-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    try {
        $setupExe = if (-not [string]::IsNullOrWhiteSpace($MockInstallerPath)) {
            $MockInstallerPath
        } else {
            Join-Path $tmpDir "Claude-Setup-$arch.exe"
        }

        if ([string]::IsNullOrWhiteSpace($MockInstallerPath)) {
            if ($null -ne $OnStep) {
                & $OnStep (Select-Text 'Скачивание официального классического установщика Claude Desktop через прокси (~300 МБ, на медленном прокси до 10–15 минут)…' 'Downloading the official classic Claude Desktop installer via proxy (~300 MB, up to 10–15 minutes on a slow proxy)…')
            }
            $dl = Invoke-AegisFileDownload -Url $downloadUrl -OutFile $setupExe -RouteMode $RouteMode -SysProxy $SysProxy
            if (-not $dl.Ok -or -not (Test-Path -LiteralPath $setupExe -PathType Leaf)) {
                return [PSCustomObject]@{ Ok = $false; Error = (Select-Text "Не удалось скачать установщик ($($dl.Error))" "Download failed ($($dl.Error))"); ExePath = '' }
            }
            $fi = Get-Item -LiteralPath $setupExe -Force
            if ($fi.Length -lt 62914560 -or $fi.Length -gt 1073741824) {
                return [PSCustomObject]@{ Ok = $false; Error = (Select-Text "Некорректный размер скачанного файла ($($fi.Length) байт)" "Unexpected installer file size ($($fi.Length) bytes)"); ExePath = '' }
            }
            if (-not (Test-AegisSquirrelInstaller -Path $setupExe)) {
                return [PSCustomObject]@{
                    Ok      = $false
                    Error   = (Select-Text 'Anthropic отдал установщик нового формата (Microsoft Store / MSIX) вместо классического — установка остановлена, чтобы не поставить незащищённую версию' 'Anthropic served a new-format (MSIX) installer instead of the classic one — installation stopped to avoid an unprotected version')
                    ExePath = ''
                }
            }
        }

        if ($null -ne $OnStep) {
            & $OnStep (Select-Text 'Проверка цифровой подписи Anthropic, PBC…' 'Verifying Anthropic, PBC digital signature…')
        }
        $sig = Get-AuthenticodeSignature -LiteralPath $setupExe -ErrorAction Stop
        $subj = if ($null -ne $sig.SignerCertificate) { [string]$sig.SignerCertificate.Subject } else { '' }
        if ($sig.Status -ne 'Valid' -or $subj -notmatch '(?i)Anthropic') {
            $sigWhy = if ($sig.Status -ne 'Valid') { [string]$sig.Status } else { Select-Text 'подписан не Anthropic' 'not signed by Anthropic' }
            return [PSCustomObject]@{
                Ok      = $false
                Error   = (Select-Text "Цифровая подпись установщика не прошла проверку ($sigWhy)" "Installer digital signature check failed ($sigWhy)")
                ExePath = ''
            }
        }

        if ($null -ne $OnStep) {
            & $OnStep (Select-Text 'Тихая установка Claude Desktop без незащищённого первого запуска…' 'Installing Claude Desktop silently without an unprotected first-run launch…')
        }
        $instProc = Start-Process -FilePath $setupExe -ArgumentList @('-s') -WindowStyle Hidden -PassThru -ErrorAction Stop
        if (-not $instProc.WaitForExit(300000)) {
            try { $instProc.Kill() } catch {}
            return [PSCustomObject]@{ Ok = $false; Error = (Select-Text 'Превышено время ожидания установщика (5 мин)' 'Installer timed out (5 min)'); ExePath = '' }
        }
        if ($instProc.ExitCode -ne 0) {
            return [PSCustomObject]@{ Ok = $false; Error = (Select-Text "Установщик завершился с кодом $($instProc.ExitCode)" "Installer exited with code $($instProc.ExitCode)"); ExePath = '' }
        }

        # From an elevated console Squirrel Setup.exe re-launches itself non-elevated via Explorer and exits
        # at once, so wait for the real install (Update.exe) to finish instead of trusting the first exit.
        $installDeadline = [DateTime]::UtcNow.AddSeconds(300)
        $installedDesk = Find-AegisClaudeDesktop
        while ([DateTime]::UtcNow -lt $installDeadline) {
            $busy = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                ([string]$_.ExecutablePath -like "$tmpDir\*") -or ([string]$_.ExecutablePath -like '*\AnthropicClaude\Update.exe') -or ([string]$_.ExecutablePath -like '*\SquirrelTemp\*')
            })
            $installedDesk = Find-AegisClaudeDesktop
            if ($installedDesk.Installed -and $busy.Count -eq 0) { break }
            Start-Sleep -Milliseconds 1000
        }
        Start-Sleep -Milliseconds 1500

        # Guarantee zero unprotected post-install window, strip fresh first-run IDs, disable Windows Run autostart & plain shortcut
        Stop-AegisClaudeDesktopProcesses
        $roamingClaude = Join-Path $env:APPDATA 'Claude'
        foreach ($freshId in @('ant-did', 'ant-device-registry.json', 'config.json', 'config.json.journal', 'Network')) {
            $fp = Join-Path $roamingClaude $freshId
            if (Test-Path -LiteralPath $fp) {
                Remove-Item -LiteralPath $fp -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        [void](Disable-AegisClaudeWindowsAutostart)
        [void](Remove-AegisUnprotectedDesktopShortcuts)
        [void](Enable-AegisDesktopMsixShield)

        $installedDesk = Find-AegisClaudeDesktop
        if ($installedDesk.BlockedStore) {
            return [PSCustomObject]@{ Ok = $false; Error = (Select-Text 'После установки обнаружен пакет Microsoft Store (MSIX) — удалите его через пункт [2]' 'A Microsoft Store (MSIX) package appeared after install — remove it via option [2]'); ExePath = '' }
        }
        if (-not $installedDesk.Installed) {
            return [PSCustomObject]@{ Ok = $false; Error = (Select-Text 'Установка завершилась, но исполняемый файл в %LOCALAPPDATA%\AnthropicClaude не найден' 'Installation finished, but %LOCALAPPDATA%\AnthropicClaude\claude.exe was not found'); ExePath = '' }
        }
        return [PSCustomObject]@{ Ok = $true; Error = ''; ExePath = $installedDesk.ExePath }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Error = $_.Exception.Message; ExePath = '' }
    } finally {
        Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-AegisStoreToWebMigration {
    param(
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'direct',
        $SysProxy = $null,
        [scriptblock]$OnStep = $null
    )
    if ($null -ne $OnStep) {
        & $OnStep (Select-Text 'Перенос настроек MCP и локальных сессий из контейнера Microsoft Store…' 'Migrating MCP settings and local sessions from the Microsoft Store container…')
    }
    $mig = Export-AegisMsixSafeData

    if ($null -ne $OnStep) {
        & $OnStep (Select-Text 'Остановка фоновых процессов и удаление пакета Microsoft Store…' 'Stopping background processes and removing the Microsoft Store package…')
    }
    $rm = Remove-AegisMsixClaudePackages
    if (-not $rm.Ok) {
        return [PSCustomObject]@{
            Ok               = $false
            Stage            = 'uninstall_msix'
            Error            = $rm.Error
            MigratedConfig   = $mig.MigratedConfig
            MigratedSessions = $mig.MigratedSessions
            ExePath          = ''
        }
    }

    # If the standard Squirrel version was already present alongside the Store package, just harden it!
    $existingSquirrel = Find-AegisClaudeDesktop
    if ($existingSquirrel.Installed) {
        Stop-AegisClaudeDesktopProcesses
        [void](Disable-AegisClaudeWindowsAutostart)
        [void](Remove-AegisUnprotectedDesktopShortcuts)
        [void](Enable-AegisDesktopMsixShield)
        return [PSCustomObject]@{
            Ok               = $true
            Stage            = 'reused_squirrel'
            Error            = ''
            MigratedConfig   = $mig.MigratedConfig
            MigratedSessions = $mig.MigratedSessions
            ExePath          = $existingSquirrel.ExePath
        }
    }

    $inst = Install-AegisStandardClaudeDesktop -RouteMode $RouteMode -SysProxy $SysProxy -OnStep $OnStep
    return [PSCustomObject]@{
        Ok               = $inst.Ok
        Stage            = 'installed_web'
        Error            = $inst.Error
        MigratedConfig   = $mig.MigratedConfig
        MigratedSessions = $mig.MigratedSessions
        ExePath          = $inst.ExePath
    }
}

function Find-AegisClaudeDesktop {
    # 1. Check standard Squirrel install (%LOCALAPPDATA%\AnthropicClaude)
    $squirrelKind = 'none'
    $squirrelExe = ''
    $squirrelVer = ''
    $squirrelRoot = Join-Path $env:LOCALAPPDATA 'AnthropicClaude'
    $squirrelStub = Join-Path $squirrelRoot 'claude.exe'
    $bestVerObj = $null
    $bestAppExe = ''
    if (Test-Path -LiteralPath $squirrelRoot -PathType Container) {
        $appDirs = @(Get-ChildItem -LiteralPath $squirrelRoot -Directory -Filter 'app-*' -ErrorAction SilentlyContinue)
        foreach ($d in $appDirs) {
            $cand = Join-Path $d.FullName 'claude.exe'
            if ((Test-Path -LiteralPath $cand -PathType Leaf) -and -not (Test-AegisReparsePoint -Path $cand)) {
                $verPart = $d.Name.Substring(4)
                $parsedVer = $null
                if ([Version]::TryParse(($verPart -replace '[-+].*$', ''), [ref]$parsedVer)) {
                    if ($null -eq $bestVerObj -or $parsedVer.CompareTo($bestVerObj) -gt 0) {
                        $bestVerObj = $parsedVer
                        $squirrelVer = $verPart
                        $bestAppExe = $cand
                    }
                } elseif ([string]::IsNullOrWhiteSpace($bestAppExe)) {
                    $squirrelVer = $verPart
                    $bestAppExe = $cand
                }
            }
        }
    }
    if ((Test-Path -LiteralPath $squirrelStub -PathType Leaf) -and -not (Test-AegisReparsePoint -Path $squirrelStub)) {
        $squirrelKind = 'squirrel'
        $squirrelExe = $squirrelStub
    } elseif (-not [string]::IsNullOrWhiteSpace($bestAppExe)) {
        $squirrelKind = 'squirrel_app'
        $squirrelExe = $bestAppExe
    }
    if ([string]::IsNullOrWhiteSpace($squirrelVer) -and -not [string]::IsNullOrWhiteSpace($squirrelExe)) {
        try {
            $fvi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($squirrelExe)
            if (-not [string]::IsNullOrWhiteSpace($fvi.ProductVersion)) {
                $squirrelVer = ($fvi.ProductVersion.Trim() -replace '\+.*$', '')
            }
        } catch {}
    }

    # 2. Detect forbidden Microsoft Store (MSIX) install — AppX activation bypasses TZ/WebRTC flags and hijacks claude:// OAuth
    $msixPkgs = @(Get-AegisMsixClaudePackages)
    if ($msixPkgs.Count -gt 0) {
        return [PSCustomObject]@{
            Installed       = $false
            BlockedStore    = $true
            SquirrelPresent = (-not [string]::IsNullOrWhiteSpace($squirrelExe))
            Kind            = 'msix_blocked'
            ExePath         = ''
            Version         = [string]$msixPkgs[0].Version
            AppUserId       = ''
            MsixPackageName = [string]$msixPkgs[0].PackageFullName
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($squirrelExe)) {
        return [PSCustomObject]@{
            Installed       = $true
            BlockedStore    = $false
            SquirrelPresent = $true
            Kind            = $squirrelKind
            ExePath         = $squirrelExe
            Version         = $squirrelVer
            AppUserId       = ''
            MsixPackageName = ''
        }
    }

    return [PSCustomObject]@{
        Installed       = $false
        BlockedStore    = $false
        SquirrelPresent = $false
        Kind            = 'none'
        ExePath         = ''
        Version         = ''
        AppUserId       = ''
        MsixPackageName = ''
    }
}

function Get-AegisClassicDesktopReleaseInfo {
    param(
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'direct',
        $SysProxy = $null,
        [string]$InstalledVersion = '',
        [string]$MockReleasesContent = ''
    )
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { 'arm64' } else { 'x64' }
    $baseUrl = "https://downloads.claude.ai/releases/win32/$arch"
    $releasesUrl = "$baseUrl/RELEASES"

    if ([string]::IsNullOrWhiteSpace($InstalledVersion)) {
        $desk = Find-AegisClaudeDesktop
        if ($desk.Installed) { $InstalledVersion = [string]$desk.Version }
    }

    $rawText = $MockReleasesContent
    if ([string]::IsNullOrWhiteSpace($rawText)) {
        $args = @(
            '-q', '--silent', '--show-error', '--fail', '--location', '--max-redirs', '3',
            '--proto', '=https', '--tlsv1.2', '--ssl-revoke-best-effort', '--user-agent', 'AegisClaude/2.0',
            '--connect-timeout', '4', '--max-time', '7', '--url', $releasesUrl
        )
        $res = Invoke-AegisCurl -Arguments $args -RouteMode $RouteMode -SysProxy $SysProxy -TimeoutMs 8500
        if (-not $res.Ok -or [string]::IsNullOrWhiteSpace($res.Output)) {
            return [PSCustomObject]@{
                Ok               = $false
                Error            = $(if (-not [string]::IsNullOrWhiteSpace($res.Error)) { $res.Error } else { 'releases_unreachable' })
                InstalledVersion = $InstalledVersion
                LatestVersion    = ''
                UpdateAvailable  = $false
                Sha1             = ''
                FileName         = ''
                SizeBytes        = [long]0
                NupkgUrl         = ''
                RawReleasesLine  = ''
            }
        }
        $rawText = [string]$res.Output
    }

    if ($rawText.Length -gt 0 -and [int][char]$rawText[0] -eq 0xFEFF) {
        $rawText = $rawText.Substring(1)
    }

    $bestVer = ''
    $bestSha1 = ''
    $bestFile = ''
    $bestSize = [long]0
    $bestLine = ''
    foreach ($ln in ($rawText -split "`r?`n")) {
        $trimmed = $ln.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
        if ($trimmed.Length -gt 0 -and [int][char]$trimmed[0] -eq 0xFEFF) {
            $trimmed = $trimmed.Substring(1).Trim()
        }
        if ($trimmed -match '^(?i)([0-9a-f]{40})\s+(AnthropicClaude-([0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?)-full\.nupkg)\s+(\d+)$') {
            $candSha1 = $Matches[1].ToUpperInvariant()
            $candFile = $Matches[2]
            $candVer  = $Matches[3]
            $candSize = [long]$Matches[4]
            if ([string]::IsNullOrWhiteSpace($bestVer) -or (Compare-AegisVersionString -Left $candVer -Right $bestVer) -gt 0) {
                $bestVer  = $candVer
                $bestSha1 = $candSha1
                $bestFile = $candFile
                $bestSize = $candSize
                $bestLine = "$candSha1 $candFile $candSize"
            }
        }
    }

    if ([string]::IsNullOrWhiteSpace($bestVer)) {
        return [PSCustomObject]@{
            Ok               = $false
            Error            = 'no_full_nupkg_in_releases'
            InstalledVersion = $InstalledVersion
            LatestVersion    = ''
            UpdateAvailable  = $false
            Sha1             = ''
            FileName         = ''
            SizeBytes        = [long]0
            NupkgUrl         = ''
            RawReleasesLine  = ''
        }
    }

    $hasUpdate = (-not [string]::IsNullOrWhiteSpace($InstalledVersion)) -and ((Compare-AegisVersionString -Left $bestVer -Right $InstalledVersion) -gt 0)
    return [PSCustomObject]@{
        Ok               = $true
        Error            = ''
        InstalledVersion = $InstalledVersion
        LatestVersion    = $bestVer
        UpdateAvailable  = $hasUpdate
        Sha1             = $bestSha1
        FileName         = $bestFile
        SizeBytes        = $bestSize
        NupkgUrl         = "$baseUrl/$bestFile"
        RawReleasesLine  = $bestLine
    }
}

function Test-AegisClassicSquirrelNupkg {
    param([string]$Path)
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
        try {
            $hasClaudeExe = $false
            $hasAppxManifest = $false
            foreach ($entry in $zip.Entries) {
                $fn = $entry.FullName.Replace('\', '/')
                if ($fn -ieq 'lib/net45/claude.exe') { $hasClaudeExe = $true }
                if ($fn -ieq 'AppxManifest.xml') { $hasAppxManifest = $true }
            }
            return ($hasClaudeExe -and -not $hasAppxManifest)
        } finally {
            $zip.Dispose()
        }
    } catch {
        return $false
    }
}

function Update-AegisClassicClaudeDesktop {
    param(
        [ValidateSet('system', 'direct')]
        [string]$RouteMode = 'direct',
        $SysProxy = $null,
        $ReleaseInfo = $null,
        [scriptblock]$OnStep = $null,
        [string]$ProtectedLauncherPath = ''
    )
    $squirrelRoot = Join-Path $env:LOCALAPPDATA 'AnthropicClaude'
    $updateExe = Join-Path $squirrelRoot 'Update.exe'
    if (-not (Test-Path -LiteralPath $updateExe -PathType Leaf) -or (Test-AegisReparsePoint -Path $updateExe)) {
        return [PSCustomObject]@{
            Ok      = $false
            Error   = (Select-Text 'Не найден классический %LOCALAPPDATA%\AnthropicClaude\Update.exe' 'Classic %LOCALAPPDATA%\AnthropicClaude\Update.exe was not found')
            Version = ''
            ExePath = ''
        }
    }

    if ($null -eq $ReleaseInfo -or -not $ReleaseInfo.Ok) {
        if ($null -ne $OnStep) {
            & $OnStep (Select-Text 'Проверка последней классической сборки Claude Desktop (.nupkg)…' 'Checking latest classic Claude Desktop release (.nupkg)…')
        }
        $ReleaseInfo = Get-AegisClassicDesktopReleaseInfo -RouteMode $RouteMode -SysProxy $SysProxy
        if (-not $ReleaseInfo.Ok) {
            return [PSCustomObject]@{
                Ok      = $false
                Error   = (Select-Text "Не удалось получить список релизов ($($ReleaseInfo.Error))" "Could not fetch RELEASES ($($ReleaseInfo.Error))")
                Version = ''
                ExePath = ''
            }
        }
    }

    $tmpFeedDir = Join-Path $env:TEMP ("aegis-squirrel-feed-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmpFeedDir -Force | Out-Null
    try {
        $nupkgPath = Join-Path $tmpFeedDir $ReleaseInfo.FileName
        if ($null -ne $OnStep) {
            & $OnStep (Select-Text "Скачивание классического пакета $($ReleaseInfo.FileName) через прокси (~$(Format-AegisMegabytes $ReleaseInfo.SizeBytes) МБ, без Microsoft Store)…" "Downloading classic package $($ReleaseInfo.FileName) via proxy (~$(Format-AegisMegabytes $ReleaseInfo.SizeBytes) MB, non-Store)…")
        }
        $dl = Invoke-AegisFileDownload -Url $ReleaseInfo.NupkgUrl -OutFile $nupkgPath -RouteMode $RouteMode -SysProxy $SysProxy
        if (-not $dl.Ok -or -not (Test-Path -LiteralPath $nupkgPath -PathType Leaf)) {
            return [PSCustomObject]@{
                Ok      = $false
                Error   = (Select-Text "Не удалось скачать пакет обновления ($($dl.Error))" "Package download failed ($($dl.Error))")
                Version = ''
                ExePath = ''
            }
        }

        $fi = Get-Item -LiteralPath $nupkgPath -Force
        if (($ReleaseInfo.SizeBytes -gt 0 -and $fi.Length -ne $ReleaseInfo.SizeBytes) -or $fi.Length -lt 62914560) {
            return [PSCustomObject]@{
                Ok      = $false
                Error   = (Select-Text "Размер скачанного файла ($($fi.Length)) не совпадает с RELEASES ($($ReleaseInfo.SizeBytes))" "Downloaded file size ($($fi.Length)) does not match RELEASES ($($ReleaseInfo.SizeBytes))")
                Version = ''
                ExePath = ''
            }
        }

        if ($null -ne $OnStep) {
            & $OnStep (Select-Text 'Проверка контрольной суммы SHA-1 и структуры классического пакета (исключение MSIX)…' 'Verifying SHA-1 checksum and classic Squirrel package layout (rejecting MSIX)…')
        }
        $sha1Alg = [System.Security.Cryptography.SHA1]::Create()
        $actualSha1 = ''
        $fs = [System.IO.File]::OpenRead($nupkgPath)
        try {
            $hashBytes = $sha1Alg.ComputeHash($fs)
            $actualSha1 = ([System.BitConverter]::ToString($hashBytes)).Replace('-', '').ToUpperInvariant()
        } finally {
            $fs.Dispose()
            $sha1Alg.Dispose()
        }
        if ($actualSha1 -ne $ReleaseInfo.Sha1.ToUpperInvariant()) {
            return [PSCustomObject]@{
                Ok      = $false
                Error   = (Select-Text 'Контрольная сумма SHA-1 пакета не совпала — обновление остановлено' 'Package SHA-1 checksum mismatch — update aborted')
                Version = ''
                ExePath = ''
            }
        }
        if (-not (Test-AegisClassicSquirrelNupkg -Path $nupkgPath)) {
            return [PSCustomObject]@{
                Ok      = $false
                Error   = (Select-Text 'Пакет не является классической сборкой Squirrel (отсутствует lib/net45/claude.exe или найден MSIX) — обновление остановлено' 'Package is not a classic Squirrel archive (missing lib/net45/claude.exe or MSIX detected) — update aborted')
                Version = ''
                ExePath = ''
            }
        }

        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText((Join-Path $tmpFeedDir 'RELEASES'), ($ReleaseInfo.RawReleasesLine + "`n"), $utf8NoBom)

        if ($null -ne $OnStep) {
            & $OnStep (Select-Text "Закрытие Claude Desktop и локальное обновление до v$($ReleaseInfo.LatestVersion) (вход в аккаунт и настройки сохраняются)…" "Closing Claude Desktop and applying local update to v$($ReleaseInfo.LatestVersion) (sign-in & settings preserved)…")
        }
        Stop-AegisClaudeDesktopProcesses

        $updProc = Start-Process -FilePath $updateExe -ArgumentList @('--update', $tmpFeedDir) -WindowStyle Hidden -PassThru -ErrorAction Stop
        if (-not $updProc.WaitForExit(300000)) {
            try { $updProc.Kill() } catch {}
            return [PSCustomObject]@{
                Ok      = $false
                Error   = (Select-Text 'Превышено время ожидания Update.exe (5 мин)' 'Update.exe timed out (5 min)')
                Version = ''
                ExePath = ''
            }
        }
        if ($updProc.ExitCode -ne 0) {
            return [PSCustomObject]@{
                Ok      = $false
                Error   = (Select-Text "Update.exe завершился с кодом $($updProc.ExitCode)" "Update.exe exited with code $($updProc.ExitCode)")
                Version = ''
                ExePath = ''
            }
        }

        $newExe = Join-Path (Join-Path $squirrelRoot "app-$($ReleaseInfo.LatestVersion)") 'claude.exe'
        if (Test-Path -LiteralPath $newExe -PathType Leaf) {
            $sig = Get-AuthenticodeSignature -LiteralPath $newExe -ErrorAction SilentlyContinue
            $subj = if ($null -ne $sig -and $null -ne $sig.SignerCertificate) { [string]$sig.SignerCertificate.Subject } else { '' }
            if ($null -eq $sig -or $sig.Status -ne 'Valid' -or $subj -notmatch '(?i)Anthropic') {
                return [PSCustomObject]@{
                    Ok      = $false
                    Error   = (Select-Text 'Цифровая подпись обновлённого claude.exe не прошла проверку' 'Updated claude.exe failed digital signature verification')
                    Version = ''
                    ExePath = ''
                }
            }
        }

        # Re-harden immediately without touching %APPDATA%\Claude\Network\Cookies so login persists!
        Stop-AegisClaudeDesktopProcesses
        [void](Disable-AegisClaudeWindowsAutostart)
        [void](Remove-AegisUnprotectedDesktopShortcuts)
        [void](Enable-AegisDesktopMsixShield)
        Set-AegisClaudeDesktopWebRtcPreferences

        $afterDesk = Find-AegisClaudeDesktop
        if (-not [string]::IsNullOrWhiteSpace($ProtectedLauncherPath) -and $afterDesk.Installed) {
            [void](Protect-AegisStartMenuShortcuts -LauncherPath $ProtectedLauncherPath -IconExePath $afterDesk.ExePath)
        }

        return [PSCustomObject]@{
            Ok      = $afterDesk.Installed
            Error   = $(if ($afterDesk.Installed) { '' } else { Select-Text 'После обновления классический claude.exe не обнаружен' 'Classic claude.exe was not found after update' })
            Version = $afterDesk.Version
            ExePath = $afterDesk.ExePath
        }
    } catch {
        return [PSCustomObject]@{
            Ok      = $false
            Error   = $_.Exception.Message
            Version = ''
            ExePath = ''
        }
    } finally {
        Remove-Item -LiteralPath $tmpFeedDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Find-AegisChromiumBrowser {
    $pf86 = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    $candidates = @(
        @{ Name = 'Chrome';  Path = (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe') },
        @{ Name = 'Chrome';  Path = $(if ($pf86) { Join-Path $pf86 'Google\Chrome\Application\chrome.exe' } else { '' }) },
        @{ Name = 'Chrome';  Path = (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe') },
        @{ Name = 'Brave';   Path = (Join-Path $env:ProgramFiles 'BraveSoftware\Brave-Browser\Application\brave.exe') },
        @{ Name = 'Brave';   Path = $(if ($pf86) { Join-Path $pf86 'BraveSoftware\Brave-Browser\Application\brave.exe' } else { '' }) },
        @{ Name = 'Brave';   Path = (Join-Path $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\Application\brave.exe') },
        @{ Name = 'Edge';    Path = $(if ($pf86) { Join-Path $pf86 'Microsoft\Edge\Application\msedge.exe' } else { '' }) },
        @{ Name = 'Edge';    Path = (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe') },
        @{ Name = 'Vivaldi'; Path = (Join-Path $env:LOCALAPPDATA 'Vivaldi\Application\vivaldi.exe') },
        @{ Name = 'Vivaldi'; Path = (Join-Path $env:ProgramFiles 'Vivaldi\Application\vivaldi.exe') },
        @{ Name = 'Yandex';  Path = (Join-Path $env:LOCALAPPDATA 'Yandex\YandexBrowser\Application\browser.exe') },
        @{ Name = 'Yandex';  Path = $(if ($pf86) { Join-Path $pf86 'Yandex\YandexBrowser\Application\browser.exe' } else { '' }) }
    )
    foreach ($c in $candidates) {
        $p = [string]$c.Path
        if ([string]::IsNullOrWhiteSpace($p)) { continue }
        if ((Test-Path -LiteralPath $p -PathType Leaf) -and -not (Test-AegisReparsePoint -Path $p)) {
            return [PSCustomObject]@{
                Found   = $true
                Name    = [string]$c.Name
                ExePath = $p
            }
        }
    }
    return [PSCustomObject]@{ Found = $false; Name = ''; ExePath = '' }
}

function New-AegisBrowserLauncherContent {
    param(
        $BrowserInfo,
        [string]$ProfileDir,
        [string]$Timezone,
        [string]$Locale,
        [ValidateSet('system', 'direct')]
        [string]$NetworkPolicy,
        $SysProxy
    )
    $runtimeDir = Join-Path (Get-AegisHome) 'runtime'
    $preflightPath = Join-Path $runtimeDir 'Preflight.ps1'
    $browserGuardPath = Join-Path $runtimeDir 'BrowserGuard.ps1'
    $lines = New-Object System.Collections.Generic.List[string]
    [void]$lines.Add("' aegis-browser-launcher-v4")
    [void]$lines.Add("' aegis-preflight-guard-v1")
    [void]$lines.Add('Option Explicit')
    [void]$lines.Add('Dim sh, fso, profDir, url, psExe, pfScript, bgScript, pfCmd, bgCmd, rc')
    [void]$lines.Add('Set sh = CreateObject("WScript.Shell")')
    [void]$lines.Add('Set fso = CreateObject("Scripting.FileSystemObject")')
    [void]$lines.Add('psExe = sh.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")')
    [void]$lines.Add(('pfScript = "{0}"' -f (Escape-VbsString $preflightPath)))
    [void]$lines.Add(('bgScript = "{0}"' -f (Escape-VbsString $browserGuardPath)))
    [void]$lines.Add('If Not fso.FileExists(pfScript) Or Not fso.FileExists(bgScript) Then')
    [void]$lines.Add('  MsgBox "Aegis runtime guard files missing. Run Aegis Claude -> [2] Runtime Guard.", 16, "Aegis Claude"')
    [void]$lines.Add('  WScript.Quit 78')
    [void]$lines.Add('End If')
    [void]$lines.Add('pfCmd = """" & psExe & """ -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & pfScript & """ -Mode gui -App ""Claude Web"""')
    [void]$lines.Add('rc = sh.Run(pfCmd, 0, True)')
    [void]$lines.Add('If rc <> 0 Then WScript.Quit rc')
    [void]$lines.Add(('profDir = "{0}"' -f (Escape-VbsString $ProfileDir)))
    [void]$lines.Add('If Not fso.FolderExists(profDir) Then fso.CreateFolder(profDir)')
    [void]$lines.Add('url = "https://check.aigis.help/"')
    [void]$lines.Add('If WScript.Arguments.Count > 0 Then url = WScript.Arguments(0)')
    [void]$lines.Add(('bgCmd = """" & psExe & """ -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & bgScript & """ -BrowserExe ""{0}"" -ProfileDir """ & profDir & """ -Url """ & Replace(url, """", "") & """"' -f (Escape-VbsString $BrowserInfo.ExePath)))
    # WindowStyle 0 hides only the background CDP BrowserGuard PowerShell helper; BrowserGuard launches the browser window visibly in foreground
    [void]$lines.Add('sh.Run bgCmd, 0, False')
    return (($lines -join "`r`n") + "`r`n")
}

function New-AegisCliWrapperContent {
    param(
        [string]$TargetName,
        [string]$TargetExecutable,
        [string]$Timezone,
        [string]$Locale,
        [ValidateSet('system', 'direct')]
        [string]$NetworkPolicy,
        $SysProxy
    )
    $lines = New-Object System.Collections.Generic.List[string]
    [void]$lines.Add('@rem aegis-runtime-profile-v1')
    [void]$lines.Add('@rem aegis-preflight-guard-v1')
    [void]$lines.Add('@setlocal')
    [void]$lines.Add('@if not exist "%~dp0..\Preflight.ps1" (')
    [void]$lines.Add('  @echo [ERROR] Aegis Preflight.ps1 is missing. Run Aegis Claude and apply option [2]. 1>&2')
    [void]$lines.Add('  @exit /b 78')
    [void]$lines.Add(')')
    [void]$lines.Add('@call "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "%~dp0..\Preflight.ps1" -Mode cli -App "Claude Code"')
    [void]$lines.Add('@if errorlevel 1 exit /b %ERRORLEVEL%')
    [void]$lines.Add(('@set "TZ={0}"' -f $Timezone))
    [void]$lines.Add(('@set "LANG={0}"' -f $Locale))
    [void]$lines.Add(('@set "LC_ALL={0}"' -f $Locale))
    [void]$lines.Add(('@set "LC_MESSAGES={0}"' -f $Locale))
    [void]$lines.Add('@set "NODE_TLS_REJECT_UNAUTHORIZED=1"')
    [void]$lines.Add('@set "GIT_SSL_NO_VERIFY=false"')
    [void]$lines.Add('@set "NPM_CONFIG_STRICT_SSL=true"')
    if ($TargetName.ToLowerInvariant() -eq 'claude') {
        [void]$lines.Add('@set "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1"')
        [void]$lines.Add('@set "DISABLE_TELEMETRY=1"')
        [void]$lines.Add('@set "DO_NOT_TRACK=1"')
        [void]$lines.Add('@set "DISABLE_ERROR_REPORTING=1"')
        [void]$lines.Add('@set "CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY=1"')
        [void]$lines.Add('@set "DISABLE_FEEDBACK_COMMAND=1"')
        [void]$lines.Add('@set "DISABLE_BUG_COMMAND=1"')
    }
    [void]$lines.Add('@set "AEGIS_RUNTIME_PROFILE=1"')

    if ($NetworkPolicy -eq 'direct') {
        [void]$lines.Add('@set HTTP_PROXY=')
        [void]$lines.Add('@set HTTPS_PROXY=')
        [void]$lines.Add('@set ALL_PROXY=')
        [void]$lines.Add('@set http_proxy=')
        [void]$lines.Add('@set https_proxy=')
        [void]$lines.Add('@set all_proxy=')
        [void]$lines.Add('@set "NO_PROXY=*"')
        [void]$lines.Add('@set "no_proxy=*"')
        [void]$lines.Add('@set NPM_CONFIG_PROXY=')
        [void]$lines.Add('@set NPM_CONFIG_HTTPS_PROXY=')
        [void]$lines.Add('@set "GIT_CONFIG_COUNT=2"')
        [void]$lines.Add('@set "GIT_CONFIG_KEY_0=http.proxy"')
        [void]$lines.Add('@set GIT_CONFIG_VALUE_0=')
        [void]$lines.Add('@set "GIT_CONFIG_KEY_1=https.proxy"')
        [void]$lines.Add('@set GIT_CONFIG_VALUE_1=')
    } else {
        if ($null -ne $SysProxy -and $SysProxy.Configured) {
            if (-not [string]::IsNullOrWhiteSpace($SysProxy.Http)) {
                [void]$lines.Add(('@if not defined HTTP_PROXY if not defined http_proxy set "HTTP_PROXY={0}"' -f $SysProxy.Http))
            }
            if (-not [string]::IsNullOrWhiteSpace($SysProxy.Https)) {
                [void]$lines.Add(('@if not defined HTTPS_PROXY if not defined https_proxy set "HTTPS_PROXY={0}"' -f $SysProxy.Https))
            }
        }
        [void]$lines.Add('@set "NO_PROXY=127.0.0.1,localhost,::1"')
        [void]$lines.Add('@set "no_proxy=127.0.0.1,localhost,::1"')
    }

    $ext = [System.IO.Path]::GetExtension($TargetExecutable).ToLowerInvariant()
    if ($ext -in @('.cmd', '.bat')) {
        [void]$lines.Add(('@call "{0}" %*' -f $TargetExecutable))
    } else {
        [void]$lines.Add(('"{0}" %*' -f $TargetExecutable))
        $lines[$lines.Count - 1] = '@' + $lines[$lines.Count - 1]
    }
    [void]$lines.Add('@exit /b %ERRORLEVEL%')

    return (($lines -join "`r`n") + "`r`n")
}

function Escape-VbsString {
    param([string]$Value)
    if ($null -eq $Value) { return '' }
    return $Value.Replace('"', '""')
}

function Write-AegisVbsAtomic {
    param([string]$Path, [string]$Content)
    # wscript.exe natively parses UTF-16LE with explicit 0xFF 0xFE BOM
    $u16 = New-Object System.Text.UnicodeEncoding($false, $true)
    $preamble = $u16.GetPreamble()
    $body = $u16.GetBytes($Content)
    $all = New-Object byte[] ($preamble.Length + $body.Length)
    [Array]::Copy($preamble, 0, $all, 0, $preamble.Length)
    [Array]::Copy($body, 0, $all, $preamble.Length, $body.Length)
    Write-AegisFileAtomic -Path $Path -Bytes $all
}

function New-AegisDesktopLauncherContent {
    param(
        $DesktopInfo,
        [string]$Timezone,
        [string]$Locale,
        [ValidateSet('system', 'direct')]
        [string]$NetworkPolicy,
        $SysProxy
    )
    $preflightPath = Join-Path (Join-Path (Get-AegisHome) 'runtime') 'Preflight.ps1'
    $lines = New-Object System.Collections.Generic.List[string]
    [void]$lines.Add("' aegis-desktop-launcher-v3")
    [void]$lines.Add("' aegis-preflight-guard-v1")
    [void]$lines.Add('Option Explicit')
    [void]$lines.Add('Dim sh, fso, env, cmd, psExe, pfScript, pfCmd, rc, msixTmp')
    [void]$lines.Add('Set sh = CreateObject("WScript.Shell")')
    [void]$lines.Add('Set fso = CreateObject("Scripting.FileSystemObject")')
    [void]$lines.Add('psExe = sh.ExpandEnvironmentStrings("%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe")')
    [void]$lines.Add(('pfScript = "{0}"' -f (Escape-VbsString $preflightPath)))
    [void]$lines.Add('If Not fso.FileExists(pfScript) Then')
    [void]$lines.Add('  MsgBox "Aegis Preflight.ps1 missing. Run Aegis Claude -> [2] Runtime Guard.", 16, "Aegis Claude"')
    [void]$lines.Add('  WScript.Quit 78')
    [void]$lines.Add('End If')
    [void]$lines.Add('pfCmd = """" & psExe & """ -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File """ & pfScript & """ -Mode gui -App ""Claude Desktop"""')
    [void]$lines.Add('rc = sh.Run(pfCmd, 0, True)')
    [void]$lines.Add('If rc <> 0 Then WScript.Quit rc')
    [void]$lines.Add('msixTmp = sh.ExpandEnvironmentStrings("%TEMP%\ClaudeModernInstaller")')
    [void]$lines.Add('On Error Resume Next')
    [void]$lines.Add('If fso.FolderExists(msixTmp) Then fso.DeleteFolder msixTmp, True')
    [void]$lines.Add('On Error GoTo 0')
    [void]$lines.Add('Set env = sh.Environment("PROCESS")')
    [void]$lines.Add(('env("TZ") = "{0}"' -f (Escape-VbsString $Timezone)))
    [void]$lines.Add(('env("LANG") = "{0}"' -f (Escape-VbsString $Locale)))
    [void]$lines.Add(('env("LC_ALL") = "{0}"' -f (Escape-VbsString $Locale)))
    [void]$lines.Add(('env("LC_MESSAGES") = "{0}"' -f (Escape-VbsString $Locale)))
    [void]$lines.Add('env("NODE_TLS_REJECT_UNAUTHORIZED") = "1"')
    [void]$lines.Add('env("AEGIS_RUNTIME_PROFILE") = "1"')

    $chromiumFlags = '--force-webrtc-ip-handling-policy=disable_non_proxied_udp --enforce-webrtc-ip-permission-check'
    if ($NetworkPolicy -eq 'direct') {
        [void]$lines.Add('env("HTTP_PROXY") = ""')
        [void]$lines.Add('env("HTTPS_PROXY") = ""')
        [void]$lines.Add('env("ALL_PROXY") = ""')
        [void]$lines.Add('env("NO_PROXY") = "*"')
    } else {
        if ($null -ne $SysProxy -and $SysProxy.Configured -and -not [string]::IsNullOrWhiteSpace($SysProxy.Https)) {
            [void]$lines.Add(('env("HTTP_PROXY") = "{0}"' -f (Escape-VbsString $SysProxy.Http)))
            [void]$lines.Add(('env("HTTPS_PROXY") = "{0}"' -f (Escape-VbsString $SysProxy.Https)))
            $chromiumFlags = "$chromiumFlags --proxy-server=""$($SysProxy.Https)"" --proxy-bypass-list=""127.0.0.1;localhost;::1"""
        }
    }

    $rawCmd = '"{0}" {1}' -f $DesktopInfo.ExePath, $chromiumFlags
    [void]$lines.Add(('cmd = "{0}"' -f (Escape-VbsString $rawCmd)))
    # WindowStyle 1 = SW_SHOWNORMAL (activates visible window in foreground, zero console flash)
    [void]$lines.Add('sh.Run cmd, 1, False')
    return (($lines -join "`r`n") + "`r`n")
}

function Broadcast-AegisEnvironmentChange {
    try {
        if (-not ('AegisEnvBroadcast.NativeMethods' -as [type])) {
            Add-Type -Namespace AegisEnvBroadcast -Name NativeMethods -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern IntPtr SendMessageTimeoutW(
    IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam,
    uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);
'@ -ErrorAction Stop
        }
        $result = [UIntPtr]::Zero
        [void][AegisEnvBroadcast.NativeMethods]::SendMessageTimeoutW([IntPtr]0xffff, 0x001A, [UIntPtr]::Zero, 'Environment', 0x0002, 4000, [ref]$result)
    } catch {
    }
}

function Test-AegisPathStartsWith {
    param([string]$UserPath, [string]$BinDir)
    if ([string]::IsNullOrWhiteSpace($UserPath)) { return $false }
    $parts = @($UserPath.Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($parts.Count -eq 0) { return $false }
    $first = [Environment]::ExpandEnvironmentVariables($parts[0].Trim().Trim('"')).TrimEnd('\')
    $target = [Environment]::ExpandEnvironmentVariables($BinDir.Trim().Trim('"')).TrimEnd('\')
    return $first.Equals($target, [System.StringComparison]::OrdinalIgnoreCase)
}

function Install-AegisUserPath {
    param(
        [string]$BinDir,
        $BackupSession = $null
    )
    $regKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    if ($null -eq $regKey) {
        $regKey = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey('Environment')
    }
    try {
        $rawVal = $regKey.GetValue('Path', $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $existed = ($null -ne $rawVal)
        $kindStr = 'ExpandString'
        if ($existed) {
            try {
                $kindStr = $regKey.GetValueKind('Path').ToString()
            } catch {
                $kindStr = 'ExpandString'
            }
        }
        $rawStr = if ($existed) { [string]$rawVal } else { '' }

        if (Test-AegisPathStartsWith -UserPath $rawStr -BinDir $BinDir) {
            return $false
        }

        if ($null -ne $BackupSession) {
            [void](Save-AegisStateSnapshot -Session $BackupSession -Name 'windows-user-path-v1' -Payload @{
                existed    = [bool]$existed
                raw_value  = $rawStr
                value_kind = $kindStr
            })
        }

        $targetNorm = [Environment]::ExpandEnvironmentVariables($BinDir).TrimEnd('\')
        $kept = New-Object System.Collections.Generic.List[string]
        [void]$kept.Add($BinDir)
        foreach ($seg in @($rawStr.Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })) {
            $expanded = [Environment]::ExpandEnvironmentVariables($seg.Trim().Trim('"')).TrimEnd('\')
            if (-not $expanded.Equals($targetNorm, [System.StringComparison]::OrdinalIgnoreCase)) {
                [void]$kept.Add($seg)
            }
        }
        $newPath = ($kept -join ';')
        $writeKind = if ($kindStr -eq 'String' -and -not $newPath.Contains('%')) {
            [Microsoft.Win32.RegistryValueKind]::String
        } else {
            [Microsoft.Win32.RegistryValueKind]::ExpandString
        }
        $regKey.SetValue('Path', $newPath, $writeKind)
    } finally {
        $regKey.Dispose()
    }

    # Update current session PATH immediately as well
    if (-not (Test-AegisPathStartsWith -UserPath ([string]$env:PATH) -BinDir $BinDir)) {
        $env:PATH = "$BinDir;$env:PATH"
    }
    Broadcast-AegisEnvironmentChange
    return $true
}

function Restore-AegisUserPathState {
    param($StateData)
    $existed = [bool](Get-AegisProp $StateData 'existed' $true)
    $rawVal  = [string](Get-AegisProp $StateData 'raw_value' '')
    $kindStr = [string](Get-AegisProp $StateData 'value_kind' 'ExpandString')

    $regKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $true)
    if ($null -eq $regKey) { return }
    try {
        if (-not $existed) {
            $regKey.DeleteValue('Path', $false)
        } else {
            $vk = if ($kindStr -eq 'String') {
                [Microsoft.Win32.RegistryValueKind]::String
            } else {
                [Microsoft.Win32.RegistryValueKind]::ExpandString
            }
            $regKey.SetValue('Path', $rawVal, $vk)
        }
    } finally {
        $regKey.Dispose()
    }
    Broadcast-AegisEnvironmentChange
}

function Get-AegisRuntimeProfileStatus {
    $runtimeDir = Join-Path (Get-AegisHome) 'runtime'
    $binDir = Join-Path $runtimeDir 'bin'
    $profilePath = Join-Path $runtimeDir 'profile.json'
    $preflightPath = Join-Path $runtimeDir 'Preflight.ps1'
    $desktopLauncher = Join-Path $runtimeDir 'Launch-ClaudeDesktop.vbs'
    $browserLauncher = Join-Path $runtimeDir 'Launch-ClaudeBrowser.vbs'

    $parsed = Read-AegisSafeJson -Path $profilePath
    $regKey = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey('Environment', $false)
    $userPath = ''
    if ($null -ne $regKey) {
        try {
            $userPath = [string]$regKey.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        } finally {
            $regKey.Dispose()
        }
    }
    $pathIntegrated = Test-AegisPathStartsWith -UserPath $userPath -BinDir $binDir

    if (-not $parsed.Ok -or -not $parsed.Exists -or $null -eq $parsed.Data) {
        return [PSCustomObject]@{
            Active            = $false
            PathIntegrated    = $pathIntegrated
            Timezone          = ''
            Locale            = ''
            ObservedCountry   = ''
            NetworkPolicy     = ''
            NetworkVerified   = $false
            PreflightGuard    = $false
            DesktopLauncher   = $(if (Test-Path -LiteralPath $desktopLauncher -PathType Leaf) { $desktopLauncher } else { '' })
            BrowserLauncher   = $(if (Test-Path -LiteralPath $browserLauncher -PathType Leaf) { $browserLauncher } else { '' })
            Targets           = @()
        }
    }

    $d = $parsed.Data
    $targets = @(Get-AegisProp $d 'targets' @())
    return [PSCustomObject]@{
        Active            = $true
        PathIntegrated    = $pathIntegrated
        Timezone          = [string](Get-AegisProp $d 'timezone' 'UTC')
        Locale            = [string](Get-AegisProp $d 'locale' 'en_US.UTF-8')
        ObservedCountry   = [string](Get-AegisProp $d 'observed_country' '')
        NetworkPolicy     = [string](Get-AegisProp $d 'network_policy' 'direct')
        NetworkVerified   = [bool](Get-AegisProp $d 'network_verified' $false)
        PreflightGuard    = ([bool](Get-AegisProp $d 'preflight_guard' $false) -and (Test-Path -LiteralPath $preflightPath -PathType Leaf))
        DesktopLauncher   = $(if (Test-Path -LiteralPath $desktopLauncher -PathType Leaf) { $desktopLauncher } else { '' })
        BrowserLauncher   = $(if (Test-Path -LiteralPath $browserLauncher -PathType Leaf) { $browserLauncher } else { '' })
        Targets           = $targets
    }
}

function Set-AegisClaudeDesktopWebRtcPreferences {
    # Ensures Electron/Chromium Preferences in %APPDATA%\Claude\Preferences enforces disable_non_proxied_udp
    # (modern Chromium ignores --force-webrtc-ip-handling-policy on the command line and reads Preferences instead).
    $claudeAppData = Join-Path $env:APPDATA 'Claude'
    if (-not (Test-Path -LiteralPath $claudeAppData -PathType Container) -or (Test-AegisReparsePoint -Path $claudeAppData)) {
        return
    }
    $running = @(Get-Process -Name 'claude' -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and $_.Path -like '*AnthropicClaude*' } catch { $false }
    })
    if ($running.Count -gt 0) { return }

    $prefPath = Join-Path $claudeAppData 'Preferences'
    if ((Test-Path -LiteralPath $prefPath) -and (Test-AegisReparsePoint -Path $prefPath)) { return }
    try {
        $raw = if (Test-Path -LiteralPath $prefPath -PathType Leaf) {
            [System.IO.File]::ReadAllText($prefPath, [System.Text.Encoding]::UTF8)
        } else {
            ''
        }
        $updated = Update-AegisChromiumJsonWebRtcAndIntl -RawJson $raw -SafeLangs ''
        if ($updated -ne $raw) {
            Write-AegisTextAtomic -Path $prefPath -Content $updated
        }
    } catch {}
}

function Install-AegisRuntimeProfile {
    param(
        $NetworkReport,
        $BackupSession,
        [bool]$CreateDesktopShortcut = $false,
        [bool]$CreateBrowserShortcut = $false
    )
    $sysProxy = Get-AegisSystemProxy
    $tz = if (Test-ValidIanaTimezone -Tz $NetworkReport.RecommendedTimezone) { $NetworkReport.RecommendedTimezone } else { 'UTC' }
    $locale = if (-not [string]::IsNullOrWhiteSpace($NetworkReport.RecommendedLocale)) { $NetworkReport.RecommendedLocale } else { 'en_US.UTF-8' }
    $policy = if ($NetworkReport.SelectedRoute -in @('system', 'direct')) { $NetworkReport.SelectedRoute } else { 'direct' }

    $runtimeDir = Join-Path (Get-AegisHome) 'runtime'
    $binDir = Join-Path $runtimeDir 'bin'
    if (-not (Test-Path -LiteralPath $binDir)) {
        New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    }

    $preflightPath = Join-Path $runtimeDir 'Preflight.ps1'
    if ($null -ne $BackupSession) {
        [void](Backup-AegisFile -Session $BackupSession -Path $preflightPath)
    }
    Write-AegisPreflightAtomic -Path $preflightPath

    $browserGuardPath = Join-Path $runtimeDir 'BrowserGuard.ps1'
    if ($null -ne $BackupSession) {
        [void](Backup-AegisFile -Session $BackupSession -Path $browserGuardPath)
    }
    Write-AegisBrowserGuardAtomic -Path $browserGuardPath

    $cliTargets = @(Find-AegisCliTargets -Names @('claude'))
    $writtenTargets = New-Object System.Collections.Generic.List[object]

    foreach ($t in $cliTargets) {
        if ($null -ne $BackupSession) {
            [void](Backup-AegisFile -Session $BackupSession -Path $t.Wrapper)
        }
        $content = New-AegisCliWrapperContent -TargetName $t.Name -TargetExecutable $t.Executable -Timezone $tz -Locale $locale -NetworkPolicy $policy -SysProxy $sysProxy
        Write-AegisTextAtomic -Path $t.Wrapper -Content $content
        [void]$writtenTargets.Add([ordered]@{
            name       = $t.Name
            executable = $t.Executable
            wrapper    = $t.Wrapper
        })
    }

    $wscriptExe = Join-Path $env:SystemRoot 'System32\wscript.exe'

    $desktopInfo = Find-AegisClaudeDesktop
    $desktopLauncherPath = ''
    $shortcutCreated = ''
    $autostartDisabled = $false
    $plainShortcutRemoved = $false
    if ($desktopInfo.BlockedStore) {
        $staleVbs = Join-Path $runtimeDir 'Launch-ClaudeDesktop.vbs'
        if (Test-Path -LiteralPath $staleVbs -PathType Leaf) {
            if ($null -ne $BackupSession) { [void](Backup-AegisFile -Session $BackupSession -Path $staleVbs) }
            Remove-Item -LiteralPath $staleVbs -Force -ErrorAction SilentlyContinue
        }
        $desktopFolder = [Environment]::GetFolderPath('Desktop')
        $staleLnk = if (-not [string]::IsNullOrWhiteSpace($desktopFolder)) { Join-Path $desktopFolder 'Claude (Aegis Protected).lnk' } else { '' }
        if (-not [string]::IsNullOrWhiteSpace($staleLnk) -and (Test-Path -LiteralPath $staleLnk -PathType Leaf)) {
            Remove-Item -LiteralPath $staleLnk -Force -ErrorAction SilentlyContinue
        }
    } elseif ($desktopInfo.Installed) {
        # Always disable unprotected Windows boot auto-start & block [modern-installer] MSIX auto-migration!
        $autostartDisabled = Disable-AegisClaudeWindowsAutostart -BackupSession $BackupSession
        $msixShieldRes = Enable-AegisDesktopMsixShield -BackupSession $BackupSession
        Set-AegisClaudeDesktopWebRtcPreferences

        $desktopLauncherPath = Join-Path $runtimeDir 'Launch-ClaudeDesktop.vbs'
        if ($null -ne $BackupSession) {
            [void](Backup-AegisFile -Session $BackupSession -Path $desktopLauncherPath)
        }
        $deskContent = New-AegisDesktopLauncherContent -DesktopInfo $desktopInfo -Timezone $tz -Locale $locale -NetworkPolicy $policy -SysProxy $sysProxy
        Write-AegisVbsAtomic -Path $desktopLauncherPath -Content $deskContent
        [void](Protect-AegisStartMenuShortcuts -LauncherPath $desktopLauncherPath -IconExePath $desktopInfo.ExePath)

        $desktopFolder = [Environment]::GetFolderPath('Desktop')
        $lnkPath = if (-not [string]::IsNullOrWhiteSpace($desktopFolder)) { Join-Path $desktopFolder 'Claude (Aegis Protected).lnk' } else { '' }
        if (($CreateDesktopShortcut -or (-not [string]::IsNullOrWhiteSpace($lnkPath) -and (Test-Path -LiteralPath $lnkPath))) -and -not [string]::IsNullOrWhiteSpace($lnkPath)) {
            try {
                $wsh = New-Object -ComObject WScript.Shell
                $sc = $wsh.CreateShortcut($lnkPath)
                $sc.TargetPath = $wscriptExe
                $sc.Arguments = "//NoLogo `"$desktopLauncherPath`""
                $sc.WindowStyle = 1
                if (-not [string]::IsNullOrWhiteSpace($desktopInfo.ExePath) -and (Test-Path -LiteralPath $desktopInfo.ExePath)) {
                    $sc.IconLocation = "$($desktopInfo.ExePath),0"
                }
                $sc.Description = 'Launch Claude Desktop with Aegis Kill-Switch, timezone/locale isolation, and WebRTC UDP guard'
                $sc.Save()
                $shortcutCreated = $lnkPath
                $plainShortcutRemoved = Remove-AegisUnprotectedDesktopShortcuts -DesktopFolder $desktopFolder
            } catch {
            }
        }
    }

    $safeCountry = if ($NetworkReport.RouteVerified -and -not (Test-AegisBlockedCountry $NetworkReport.CountryCode)) {
        [string]$NetworkReport.CountryCode
    } else {
        ''
    }
    $browserLangProfile = Resolve-AegisBrowserLanguageProfile -CountryCode $safeCountry -Timezone $tz

    $browserInfo = Find-AegisChromiumBrowser
    $browserLauncherPath = ''
    $browserShortcutCreated = ''
    if ($browserInfo.Found) {
        $browserLauncherPath = Join-Path $runtimeDir 'Launch-ClaudeBrowser.vbs'
        $browserProfileDir = Join-Path (Get-AegisHome) 'browser-profile'
        Set-AegisBrowserPreferencesAcceptLang -ProfileDir $browserProfileDir -AcceptLanguages $browserLangProfile.AcceptLanguages
        if ($null -ne $BackupSession) {
            [void](Backup-AegisFile -Session $BackupSession -Path $browserLauncherPath)
        }
        $brContent = New-AegisBrowserLauncherContent -BrowserInfo $browserInfo -ProfileDir $browserProfileDir -Timezone $tz -Locale $locale -NetworkPolicy $policy -SysProxy $sysProxy
        Write-AegisVbsAtomic -Path $browserLauncherPath -Content $brContent
        # Badged browser icon (taskbar + shortcut) is written even when no Desktop shortcut is requested
        [void](Write-AegisBrowserBadgeIcon -BrowserExe $browserInfo.ExePath -Path (Join-Path $runtimeDir 'aegis-browser.ico'))

        $desktopFolder = [Environment]::GetFolderPath('Desktop')
        $brLnkPath = if (-not [string]::IsNullOrWhiteSpace($desktopFolder)) { Join-Path $desktopFolder 'Claude Web (Aegis Browser).lnk' } else { '' }
        if (($CreateBrowserShortcut -or (-not [string]::IsNullOrWhiteSpace($brLnkPath) -and (Test-Path -LiteralPath $brLnkPath))) -and -not [string]::IsNullOrWhiteSpace($brLnkPath)) {
            try {
                $wsh = New-Object -ComObject WScript.Shell
                $sc = $wsh.CreateShortcut($brLnkPath)
                $sc.TargetPath = $wscriptExe
                $sc.Arguments = "//NoLogo `"$browserLauncherPath`""
                $sc.WindowStyle = 1
                $sc.IconLocation = (Get-AegisBrowserShortcutIconLocation -BrowserInfo $browserInfo -RuntimeDir $runtimeDir)
                $sc.Description = 'Clean isolated browser for claude.ai with Aegis timezone, language & WebRTC UDP guard'
                $sc.Save()
                $browserShortcutCreated = $brLnkPath
            } catch {
            }
        }
    }

    $pathChanged = $false
    if ($writtenTargets.Count -gt 0) {
        $pathChanged = Install-AegisUserPath -BinDir $binDir -BackupSession $BackupSession
    }

    $profilePath = Join-Path $runtimeDir 'profile.json'
    if ($null -ne $BackupSession) {
        [void](Backup-AegisFile -Session $BackupSession -Path $profilePath)
    }

    $profileObj = [ordered]@{
        version             = 1
        updated_at          = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        timezone            = $tz
        locale              = $locale
        observed_country    = $safeCountry
        browser_lang        = $browserLangProfile.PrimaryLang
        browser_accept_lang = $browserLangProfile.AcceptLanguages
        network_policy      = $policy
        network_verified    = ([bool]$NetworkReport.RouteVerified -and -not [string]::IsNullOrWhiteSpace($safeCountry))
        preflight_guard     = $true
        browser_guard       = $true
        claude_dns          = 'system'
        system_proxy        = [ordered]@{
            configured = [bool]$sysProxy.Configured
            display    = $sysProxy.Display
        }
        desktop_launcher    = $desktopLauncherPath
        browser_launcher    = $browserLauncherPath
        targets             = @($writtenTargets.ToArray())
    }
    Write-AegisTextAtomic -Path $profilePath -Content (($profileObj | ConvertTo-Json -Depth 12) + "`r`n")

    return [PSCustomObject]@{
        ProfilePath      = $profilePath
        Timezone         = $tz
        Locale           = $locale
        NetworkPolicy    = $policy
        TargetsWritten   = @($writtenTargets.ToArray())
        PathUpdated      = $pathChanged
        DesktopInstalled     = $desktopInfo.Installed
        DesktopLauncher      = $desktopLauncherPath
        DesktopShortcut      = $shortcutCreated
        AutostartDisabled    = $autostartDisabled
        PlainShortcutRemoved = $plainShortcutRemoved
        BrowserFound         = $browserInfo.Found
        BrowserName          = $browserInfo.Name
        BrowserLang          = $browserLangProfile.PrimaryLang
        BrowserLauncher      = $browserLauncherPath
        BrowserShortcut      = $browserShortcutCreated
    }
}

function Start-AegisProtectedDesktop {
    $desktopInfo = Find-AegisClaudeDesktop
    if ($desktopInfo.BlockedStore) {
        $msg = Select-Text `
            'Версия Claude Desktop из Microsoft Store заблокирована защитой Aegis: в Windows она не изолирует системный часовой пояс. Запустите пункт [2] в Aegis Claude: он удалит пакет Microsoft Store и поставит классическую версию Anthropic (новый установщик с claude.ai/download снова ставит версию Store)' `
            'The Microsoft Store version of Claude Desktop is blocked by Aegis: on Windows it cannot isolate your OS timezone. Run option [2] in Aegis Claude: it removes the Store package and installs the classic Anthropic build (the new claude.ai/download installer puts the Store version again)'
        return [PSCustomObject]@{ Ok = $false; Mode = 'msix_blocked'; Blocked = $true; MsixBlocked = $true; Message = $msg; Path = '' }
    }
    if (-not $desktopInfo.Installed) {
        return [PSCustomObject]@{ Ok = $false; Mode = 'not_installed'; Blocked = $false; MsixBlocked = $false; Message = ''; Path = '' }
    }

    $pf = Invoke-AegisLaunchPreflight -Mode 'cli' -App 'Claude Desktop'
    if (-not $pf.Allowed) {
        return [PSCustomObject]@{ Ok = $false; Mode = 'blocked'; Blocked = $true; MsixBlocked = $false; Message = $pf.Message; Path = '' }
    }

    $wscriptExe = Join-Path $env:SystemRoot 'System32\wscript.exe'
    $status = Get-AegisRuntimeProfileStatus
    $launcherPath = $status.DesktopLauncher
    $needsWrite = ([string]::IsNullOrWhiteSpace($launcherPath) -or -not (Test-Path -LiteralPath $launcherPath -PathType Leaf))
    if (-not $needsWrite) {
        try {
            $existingVbs = [System.IO.File]::ReadAllText($launcherPath, [System.Text.Encoding]::Unicode)
            if ($existingVbs -notmatch 'aegis-preflight-guard-v1' -or $existingVbs -notmatch 'aegis-desktop-launcher-v3') { $needsWrite = $true }
        } catch { $needsWrite = $true }
    }

    if ($needsWrite) {
        $sysProxy = Get-AegisSystemProxy
        $tz = if (-not [string]::IsNullOrWhiteSpace($status.Timezone)) { $status.Timezone } else { 'UTC' }
        $loc = if (-not [string]::IsNullOrWhiteSpace($status.Locale)) { $status.Locale } else { 'en_US.UTF-8' }
        $pol = if ($status.NetworkPolicy -in @('system', 'direct')) { $status.NetworkPolicy } elseif ($sysProxy.Configured) { 'system' } else { 'direct' }
        $launcherPath = Join-Path (Get-AegisHome) 'runtime\Launch-ClaudeDesktop.vbs'
        $content = New-AegisDesktopLauncherContent -DesktopInfo $desktopInfo -Timezone $tz -Locale $loc -NetworkPolicy $pol -SysProxy $sysProxy
        Write-AegisVbsAtomic -Path $launcherPath -Content $content
    }

    # Update existing Desktop .lnk if user already created one earlier
    try {
        $desktopFolder = [Environment]::GetFolderPath('Desktop')
        $lnkPath = if (-not [string]::IsNullOrWhiteSpace($desktopFolder)) { Join-Path $desktopFolder 'Claude (Aegis Protected).lnk' } else { '' }
        if (-not [string]::IsNullOrWhiteSpace($lnkPath) -and (Test-Path -LiteralPath $lnkPath)) {
            $wsh = New-Object -ComObject WScript.Shell
            $sc = $wsh.CreateShortcut($lnkPath)
            $sc.TargetPath = $wscriptExe
            $sc.Arguments = "//NoLogo `"$launcherPath`""
            $sc.WindowStyle = 1
            $sc.Save()
        }
    } catch {
    }

    # Launch Claude Desktop directly since in-process preflight already verified the route
    [void](Enable-AegisDesktopMsixShield)
    [void](Protect-AegisStartMenuShortcuts -LauncherPath $launcherPath -IconExePath $desktopInfo.ExePath)
    Set-AegisClaudeDesktopWebRtcPreferences
    $sysProxyNow = Get-AegisSystemProxy
    $tzNow = if (-not [string]::IsNullOrWhiteSpace($status.Timezone)) { $status.Timezone } else { 'UTC' }
    $locNow = if (-not [string]::IsNullOrWhiteSpace($status.Locale)) { $status.Locale } else { 'en_US.UTF-8' }
    $polNow = if ($status.NetworkPolicy -in @('system', 'direct')) { $status.NetworkPolicy } elseif ($sysProxyNow.Configured) { 'system' } else { 'direct' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $flags = '--force-webrtc-ip-handling-policy=disable_non_proxied_udp --enforce-webrtc-ip-permission-check'
    if ($polNow -eq 'system' -and $sysProxyNow.Configured -and -not [string]::IsNullOrWhiteSpace($sysProxyNow.Https)) {
        $flags = "$flags --proxy-server=`"$($sysProxyNow.Https)`" --proxy-bypass-list=`"127.0.0.1;localhost;::1`""
    }
    $psi.FileName = $desktopInfo.ExePath
    $psi.Arguments = $flags
    $psi.UseShellExecute = $false
    $psi.EnvironmentVariables['TZ'] = $tzNow
    $psi.EnvironmentVariables['LANG'] = $locNow
    $psi.EnvironmentVariables['LC_ALL'] = $locNow
    $psi.EnvironmentVariables['LC_MESSAGES'] = $locNow
    $psi.EnvironmentVariables['NODE_TLS_REJECT_UNAUTHORIZED'] = '1'
    $psi.EnvironmentVariables['AEGIS_RUNTIME_PROFILE'] = '1'
    if ($polNow -eq 'direct') {
        foreach ($k in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy', 'all_proxy')) {
            if ($psi.EnvironmentVariables.ContainsKey($k)) { $psi.EnvironmentVariables.Remove($k) }
        }
        $psi.EnvironmentVariables['NO_PROXY'] = '*'
    } elseif ($sysProxyNow.Configured) {
        if ($sysProxyNow.Http) { $psi.EnvironmentVariables['HTTP_PROXY'] = $sysProxyNow.Http }
        if ($sysProxyNow.Https) { $psi.EnvironmentVariables['HTTPS_PROXY'] = $sysProxyNow.Https }
    }
    [void][System.Diagnostics.Process]::Start($psi)
    return [PSCustomObject]@{ Ok = $true; Mode = 'direct_verified'; Blocked = $false; Message = ''; Path = $launcherPath }
}

function Start-AegisProtectedBrowser {
    param([string]$Url = 'https://check.aigis.help/')
    $browserInfo = Find-AegisChromiumBrowser
    if (-not $browserInfo.Found) {
        return [PSCustomObject]@{ Ok = $false; Blocked = $false; Message = ''; Browser = ''; Timezone = ''; BrowserLang = ''; Path = '' }
    }

    $pf = Invoke-AegisLaunchPreflight -Mode 'cli' -App 'Claude Web'
    if (-not $pf.Allowed) {
        return [PSCustomObject]@{ Ok = $false; Blocked = $true; Message = $pf.Message; Browser = $browserInfo.Name; Timezone = ''; BrowserLang = ''; Path = '' }
    }

    $runtimeDir = Join-Path (Get-AegisHome) 'runtime'
    if (-not (Test-Path -LiteralPath $runtimeDir -PathType Container)) {
        New-Item -ItemType Directory -Path $runtimeDir -Force | Out-Null
    }
    $browserGuardPath = Join-Path $runtimeDir 'BrowserGuard.ps1'
    Write-AegisBrowserGuardAtomic -Path $browserGuardPath
    $brIconLocation = Get-AegisBrowserShortcutIconLocation -BrowserInfo $browserInfo -RuntimeDir $runtimeDir

    $wscriptExe = Join-Path $env:SystemRoot 'System32\wscript.exe'
    $status = Get-AegisRuntimeProfileStatus
    $launcherPath = $status.BrowserLauncher
    $profDir = Join-Path (Get-AegisHome) 'browser-profile'
    if (-not (Test-Path -LiteralPath $profDir -PathType Container)) {
        New-Item -ItemType Directory -Path $profDir -Force | Out-Null
    }
    $needsWrite = ([string]::IsNullOrWhiteSpace($launcherPath) -or -not (Test-Path -LiteralPath $launcherPath -PathType Leaf))
    if (-not $needsWrite) {
        try {
            $existingVbs = [System.IO.File]::ReadAllText($launcherPath, [System.Text.Encoding]::Unicode)
            if ($existingVbs -notmatch 'aegis-browser-launcher-v4') { $needsWrite = $true }
        } catch { $needsWrite = $true }
    }
    if ($needsWrite) {
        $sysProxy = Get-AegisSystemProxy
        $tz = if (-not [string]::IsNullOrWhiteSpace($status.Timezone)) { $status.Timezone } else { 'UTC' }
        $loc = if (-not [string]::IsNullOrWhiteSpace($status.Locale)) { $status.Locale } else { 'en_US.UTF-8' }
        $pol = if ($status.NetworkPolicy -in @('system', 'direct')) { $status.NetworkPolicy } elseif ($sysProxy.Configured) { 'system' } else { 'direct' }
        $launcherPath = Join-Path $runtimeDir 'Launch-ClaudeBrowser.vbs'
        $content = New-AegisBrowserLauncherContent -BrowserInfo $browserInfo -ProfileDir $profDir -Timezone $tz -Locale $loc -NetworkPolicy $pol -SysProxy $sysProxy
        Write-AegisVbsAtomic -Path $launcherPath -Content $content
    }

    # Auto-upgrade Desktop shortcut if user already created one earlier
    try {
        $desktopFolder = [Environment]::GetFolderPath('Desktop')
        $brLnkPath = if (-not [string]::IsNullOrWhiteSpace($desktopFolder)) { Join-Path $desktopFolder 'Claude Web (Aegis Browser).lnk' } else { '' }
        if (-not [string]::IsNullOrWhiteSpace($brLnkPath) -and (Test-Path -LiteralPath $brLnkPath)) {
            $wsh = New-Object -ComObject WScript.Shell
            $sc = $wsh.CreateShortcut($brLnkPath)
            $sc.TargetPath = $wscriptExe
            $sc.Arguments = "//NoLogo `"$launcherPath`""
            $sc.WindowStyle = 1
            $sc.IconLocation = $brIconLocation
            $sc.Description = 'Clean isolated browser for claude.ai with Aegis timezone, language & WebRTC UDP guard'
            $sc.Save()
        }
    } catch {
    }

    $langInfo = Resolve-AegisBrowserLanguageProfile -CountryCode $status.ObservedCountry -Timezone $status.Timezone
    $tzLabel = if ($status.Active -and -not [string]::IsNullOrWhiteSpace($status.Timezone)) { $status.Timezone } else { 'auto (GeoIP)' }
    $langLabel = if ($status.Active -and (-not [string]::IsNullOrWhiteSpace($status.ObservedCountry) -or $status.Timezone -ne 'UTC')) { $langInfo.PrimaryLang } else { 'auto (GeoIP)' }

    $safeUrl = ($Url -replace '"', '')
    if ([string]::IsNullOrWhiteSpace($safeUrl)) { $safeUrl = 'https://check.aigis.help/' }

    $needsRestartForWebRtc = $false
    $brPrefFile = Join-Path (Join-Path $profDir 'Default') 'Preferences'
    if (Test-AegisBrowserDevToolsAlive -ProfileDir $profDir) {
        try {
            if (Test-Path -LiteralPath $brPrefFile -PathType Leaf) {
                $curPrefRaw = [System.IO.File]::ReadAllText($brPrefFile, [System.Text.Encoding]::UTF8)
                if ($curPrefRaw -notmatch '"ip_handling_policy"\s*:\s*"disable_non_proxied_udp"') {
                    $needsRestartForWebRtc = $true
                }
            } else {
                $needsRestartForWebRtc = $true
            }
        } catch {}
    }

    # Launch BrowserGuard.ps1 directly in background (avoids running preflight twice and applies CDP timezone + locale override)
    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $psExe
    $psi.Arguments = "-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$browserGuardPath`" -BrowserExe `"$($browserInfo.ExePath)`" -ProfileDir `"$profDir`" -Url `"$safeUrl`""
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    [void][System.Diagnostics.Process]::Start($psi)
    return [PSCustomObject]@{
        Ok                    = $true
        Blocked               = $false
        Message               = ''
        Browser               = $browserInfo.Name
        Timezone              = $tzLabel
        BrowserLang           = $langLabel
        Path                  = $launcherPath
        NeedsRestartForWebRtc = $needsRestartForWebRtc
    }
}
