#Requires -Version 5.1
Set-StrictMode -Version 2.0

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

function Find-AegisClaudeDesktop {
    # 1. Standard Squirrel install (%LOCALAPPDATA%\AnthropicClaude)
    $squirrelRoot = Join-Path $env:LOCALAPPDATA 'AnthropicClaude'
    $squirrelStub = Join-Path $squirrelRoot 'claude.exe'
    if ((Test-Path -LiteralPath $squirrelStub -PathType Leaf) -and -not (Test-AegisReparsePoint -Path $squirrelStub)) {
        return [PSCustomObject]@{
            Installed = $true
            Kind      = 'squirrel'
            ExePath   = $squirrelStub
            AppUserId = ''
        }
    }
    if (Test-Path -LiteralPath $squirrelRoot -PathType Container) {
        $appDirs = @(Get-ChildItem -LiteralPath $squirrelRoot -Directory -Filter 'app-*' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
        foreach ($d in $appDirs) {
            $cand = Join-Path $d.FullName 'claude.exe'
            if ((Test-Path -LiteralPath $cand -PathType Leaf) -and -not (Test-AegisReparsePoint -Path $cand)) {
                return [PSCustomObject]@{
                    Installed = $true
                    Kind      = 'squirrel_app'
                    ExePath   = $cand
                    AppUserId = ''
                }
            }
        }
    }

    # 2. Microsoft Store (MSIX) install
    try {
        $pkg = @(Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*Claude*' -or $_.Publisher -like '*Anthropic*' } | Select-Object -First 1)
        if ($pkg.Count -gt 0) {
            $pfn = [string]$pkg[0].PackageFamilyName
            $installLoc = [string]$pkg[0].InstallLocation
            $msixExe = if (-not [string]::IsNullOrWhiteSpace($installLoc)) { Join-Path $installLoc 'app\Claude.exe' } else { '' }
            if (-not [string]::IsNullOrWhiteSpace($msixExe) -and (Test-Path -LiteralPath $msixExe -PathType Leaf)) {
                return [PSCustomObject]@{
                    Installed = $true
                    Kind      = 'msix_exe'
                    ExePath   = $msixExe
                    AppUserId = "${pfn}!App"
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($pfn)) {
                return [PSCustomObject]@{
                    Installed = $true
                    Kind      = 'msix_shell'
                    ExePath   = ''
                    AppUserId = "${pfn}!App"
                }
            }
        }
    } catch {
    }

    return [PSCustomObject]@{
        Installed = $false
        Kind      = 'none'
        ExePath   = ''
        AppUserId = ''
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
    $langFlag = if ($Locale -like 'en_GB*') { 'en-GB' } else { 'en-US' }
    $lines = New-Object System.Collections.Generic.List[string]
    [void]$lines.Add('@rem aegis-browser-launcher-v1')
    [void]$lines.Add('@echo off')
    [void]$lines.Add('setlocal')
    [void]$lines.Add(('set "TZ={0}"' -f $Timezone))
    [void]$lines.Add(('set "LANG={0}"' -f $Locale))
    [void]$lines.Add(('set "LC_ALL={0}"' -f $Locale))
    [void]$lines.Add(('set "LC_MESSAGES={0}"' -f $Locale))
    [void]$lines.Add('set "AEGIS_RUNTIME_PROFILE=1"')
    [void]$lines.Add(('set "PROFILE_DIR={0}"' -f $ProfileDir))
    [void]$lines.Add('if not exist "%PROFILE_DIR%" mkdir "%PROFILE_DIR%" >nul 2>&1')
    [void]$lines.Add('set "TARGET_URL=https://claude.ai"')
    [void]$lines.Add('if not "%~1"=="" set "TARGET_URL=%~1"')

    $flags = '--user-data-dir="%PROFILE_DIR%" --no-first-run --no-default-browser-check --lang=' + $langFlag + ' --force-webrtc-ip-handling-policy=disable_non_proxied_udp --enforce-webrtc-ip-permission-check'
    if ($NetworkPolicy -eq 'direct') {
        [void]$lines.Add('set HTTP_PROXY=')
        [void]$lines.Add('set HTTPS_PROXY=')
        [void]$lines.Add('set ALL_PROXY=')
    } else {
        if ($null -ne $SysProxy -and $SysProxy.Configured -and -not [string]::IsNullOrWhiteSpace($SysProxy.Https)) {
            [void]$lines.Add(('set "HTTP_PROXY={0}"' -f $SysProxy.Http))
            [void]$lines.Add(('set "HTTPS_PROXY={0}"' -f $SysProxy.Https))
            $flags = "$flags --proxy-server=`"$($SysProxy.Https)`" --proxy-bypass-list=`"127.0.0.1;localhost;::1`""
        }
    }

    [void]$lines.Add(('start "" "{0}" {1} "%TARGET_URL%"' -f $BrowserInfo.ExePath, $flags))
    [void]$lines.Add('endlocal')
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
    [void]$lines.Add('@setlocal')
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
        [void]$lines.Add('@set "DISABLE_ERROR_REPORTING=1"')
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

function New-AegisDesktopLauncherContent {
    param(
        $DesktopInfo,
        [string]$Timezone,
        [string]$Locale,
        [ValidateSet('system', 'direct')]
        [string]$NetworkPolicy,
        $SysProxy
    )
    $lines = New-Object System.Collections.Generic.List[string]
    [void]$lines.Add('@rem aegis-desktop-launcher-v1')
    [void]$lines.Add('@echo off')
    [void]$lines.Add('setlocal')
    [void]$lines.Add(('set "TZ={0}"' -f $Timezone))
    [void]$lines.Add(('set "LANG={0}"' -f $Locale))
    [void]$lines.Add(('set "LC_ALL={0}"' -f $Locale))
    [void]$lines.Add(('set "LC_MESSAGES={0}"' -f $Locale))
    [void]$lines.Add('set "NODE_TLS_REJECT_UNAUTHORIZED=1"')
    [void]$lines.Add('set "AEGIS_RUNTIME_PROFILE=1"')

    $chromiumFlags = '--force-webrtc-ip-handling-policy=disable_non_proxied_udp --enforce-webrtc-ip-permission-check'
    if ($NetworkPolicy -eq 'direct') {
        [void]$lines.Add('set HTTP_PROXY=')
        [void]$lines.Add('set HTTPS_PROXY=')
        [void]$lines.Add('set ALL_PROXY=')
        [void]$lines.Add('set "NO_PROXY=*"')
    } else {
        if ($null -ne $SysProxy -and $SysProxy.Configured -and -not [string]::IsNullOrWhiteSpace($SysProxy.Https)) {
            [void]$lines.Add(('set "HTTP_PROXY={0}"' -f $SysProxy.Http))
            [void]$lines.Add(('set "HTTPS_PROXY={0}"' -f $SysProxy.Https))
            $chromiumFlags = "$chromiumFlags --proxy-server=`"$($SysProxy.Https)`" --proxy-bypass-list=`"127.0.0.1;localhost;::1`""
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($DesktopInfo.ExePath)) {
        [void]$lines.Add(('start "" "{0}" {1}' -f $DesktopInfo.ExePath, $chromiumFlags))
    } elseif (-not [string]::IsNullOrWhiteSpace($DesktopInfo.AppUserId)) {
        [void]$lines.Add(('explorer.exe "shell:AppsFolder\{0}"' -f $DesktopInfo.AppUserId))
    }

    [void]$lines.Add('endlocal')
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
    $desktopLauncher = Join-Path $runtimeDir 'Launch-ClaudeDesktop.cmd'
    $browserLauncher = Join-Path $runtimeDir 'Launch-ClaudeBrowser.cmd'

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
        DesktopLauncher   = $(if (Test-Path -LiteralPath $desktopLauncher -PathType Leaf) { $desktopLauncher } else { '' })
        BrowserLauncher   = $(if (Test-Path -LiteralPath $browserLauncher -PathType Leaf) { $browserLauncher } else { '' })
        Targets           = $targets
    }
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

    $desktopInfo = Find-AegisClaudeDesktop
    $desktopLauncherPath = ''
    $shortcutCreated = ''
    if ($desktopInfo.Installed) {
        $desktopLauncherPath = Join-Path $runtimeDir 'Launch-ClaudeDesktop.cmd'
        if ($null -ne $BackupSession) {
            [void](Backup-AegisFile -Session $BackupSession -Path $desktopLauncherPath)
        }
        $deskContent = New-AegisDesktopLauncherContent -DesktopInfo $desktopInfo -Timezone $tz -Locale $locale -NetworkPolicy $policy -SysProxy $sysProxy
        Write-AegisTextAtomic -Path $desktopLauncherPath -Content $deskContent

        if ($CreateDesktopShortcut) {
            try {
                $desktopFolder = [Environment]::GetFolderPath('Desktop')
                if (-not [string]::IsNullOrWhiteSpace($desktopFolder) -and (Test-Path -LiteralPath $desktopFolder)) {
                    $lnkPath = Join-Path $desktopFolder 'Claude (Aegis Protected).lnk'
                    $wsh = New-Object -ComObject WScript.Shell
                    $sc = $wsh.CreateShortcut($lnkPath)
                    $sc.TargetPath = "$env:SystemRoot\System32\cmd.exe"
                    $sc.Arguments = "/c `"$desktopLauncherPath`""
                    $sc.WindowStyle = 7 # Minimized console flash
                    if (-not [string]::IsNullOrWhiteSpace($desktopInfo.ExePath) -and (Test-Path -LiteralPath $desktopInfo.ExePath)) {
                        $sc.IconLocation = "$($desktopInfo.ExePath),0"
                    }
                    $sc.Description = 'Launch Claude Desktop with Aegis timezone, locale, and WebRTC UDP leak protection'
                    $sc.Save()
                    $shortcutCreated = $lnkPath
                }
            } catch {
            }
        }
    }

    $browserInfo = Find-AegisChromiumBrowser
    $browserLauncherPath = ''
    $browserShortcutCreated = ''
    if ($browserInfo.Found) {
        $browserLauncherPath = Join-Path $runtimeDir 'Launch-ClaudeBrowser.cmd'
        $browserProfileDir = Join-Path (Get-AegisHome) 'browser-profile'
        if ($null -ne $BackupSession) {
            [void](Backup-AegisFile -Session $BackupSession -Path $browserLauncherPath)
        }
        $brContent = New-AegisBrowserLauncherContent -BrowserInfo $browserInfo -ProfileDir $browserProfileDir -Timezone $tz -Locale $locale -NetworkPolicy $policy -SysProxy $sysProxy
        Write-AegisTextAtomic -Path $browserLauncherPath -Content $brContent

        if ($CreateBrowserShortcut) {
            try {
                $desktopFolder = [Environment]::GetFolderPath('Desktop')
                if (-not [string]::IsNullOrWhiteSpace($desktopFolder) -and (Test-Path -LiteralPath $desktopFolder)) {
                    $brLnkPath = Join-Path $desktopFolder 'Claude Web (Aegis Browser).lnk'
                    $wsh = New-Object -ComObject WScript.Shell
                    $sc = $wsh.CreateShortcut($brLnkPath)
                    $sc.TargetPath = "$env:SystemRoot\System32\cmd.exe"
                    $sc.Arguments = "/c `"$browserLauncherPath`""
                    $sc.WindowStyle = 7
                    $sc.IconLocation = "$($browserInfo.ExePath),0"
                    $sc.Description = 'Clean isolated browser for claude.ai with Aegis timezone & WebRTC UDP guard'
                    $sc.Save()
                    $browserShortcutCreated = $brLnkPath
                }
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
        version          = 1
        updated_at       = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        timezone         = $tz
        locale           = $locale
        observed_country = $NetworkReport.CountryCode
        network_policy   = $policy
        network_verified = [bool]$NetworkReport.RouteVerified
        claude_dns       = 'system'
        system_proxy     = [ordered]@{
            configured = [bool]$sysProxy.Configured
            display    = $sysProxy.Display
        }
        desktop_launcher = $desktopLauncherPath
        browser_launcher = $browserLauncherPath
        targets          = @($writtenTargets.ToArray())
    }
    Write-AegisTextAtomic -Path $profilePath -Content (($profileObj | ConvertTo-Json -Depth 12) + "`r`n")

    return [PSCustomObject]@{
        ProfilePath      = $profilePath
        Timezone         = $tz
        Locale           = $locale
        NetworkPolicy    = $policy
        TargetsWritten   = @($writtenTargets.ToArray())
        PathUpdated      = $pathChanged
        DesktopInstalled = $desktopInfo.Installed
        DesktopLauncher  = $desktopLauncherPath
        DesktopShortcut  = $shortcutCreated
        BrowserFound     = $browserInfo.Found
        BrowserName      = $browserInfo.Name
        BrowserLauncher  = $browserLauncherPath
        BrowserShortcut  = $browserShortcutCreated
    }
}

function Start-AegisProtectedDesktop {
    $status = Get-AegisRuntimeProfileStatus
    if (-not [string]::IsNullOrWhiteSpace($status.DesktopLauncher) -and (Test-Path -LiteralPath $status.DesktopLauncher -PathType Leaf)) {
        Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -ArgumentList @('/c', "`"$($status.DesktopLauncher)`"") -WindowStyle Hidden
        return [PSCustomObject]@{ Ok = $true; Mode = 'profile_launcher'; Path = $status.DesktopLauncher }
    }

    $desktopInfo = Find-AegisClaudeDesktop
    if (-not $desktopInfo.Installed) {
        return [PSCustomObject]@{ Ok = $false; Mode = 'not_installed'; Path = '' }
    }

    $sysProxy = Get-AegisSystemProxy
    $tempLauncher = Join-Path (Get-AegisHome) 'runtime\Launch-ClaudeDesktop.cmd'
    $content = New-AegisDesktopLauncherContent -DesktopInfo $desktopInfo -Timezone 'UTC' -Locale 'en_US.UTF-8' -NetworkPolicy $(if ($sysProxy.Configured) { 'system' } else { 'direct' }) -SysProxy $sysProxy
    Write-AegisTextAtomic -Path $tempLauncher -Content $content
    Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -ArgumentList @('/c', "`"$tempLauncher`"") -WindowStyle Hidden
    return [PSCustomObject]@{ Ok = $true; Mode = 'adhoc_launcher'; Path = $tempLauncher }
}

function Start-AegisProtectedBrowser {
    param([string]$Url = 'https://claude.ai')
    $browserInfo = Find-AegisChromiumBrowser
    if (-not $browserInfo.Found) {
        return [PSCustomObject]@{ Ok = $false; Browser = ''; Path = '' }
    }

    $status = Get-AegisRuntimeProfileStatus
    $launcherPath = $status.BrowserLauncher
    if ([string]::IsNullOrWhiteSpace($launcherPath) -or -not (Test-Path -LiteralPath $launcherPath -PathType Leaf)) {
        $sysProxy = Get-AegisSystemProxy
        $tz = if (-not [string]::IsNullOrWhiteSpace($status.Timezone)) { $status.Timezone } else { 'UTC' }
        $loc = if (-not [string]::IsNullOrWhiteSpace($status.Locale)) { $status.Locale } else { 'en_US.UTF-8' }
        $pol = if ($status.NetworkPolicy -in @('system', 'direct')) { $status.NetworkPolicy } elseif ($sysProxy.Configured) { 'system' } else { 'direct' }
        $launcherPath = Join-Path (Get-AegisHome) 'runtime\Launch-ClaudeBrowser.cmd'
        $profDir = Join-Path (Get-AegisHome) 'browser-profile'
        $content = New-AegisBrowserLauncherContent -BrowserInfo $browserInfo -ProfileDir $profDir -Timezone $tz -Locale $loc -NetworkPolicy $pol -SysProxy $sysProxy
        Write-AegisTextAtomic -Path $launcherPath -Content $content
    }

    Start-Process -FilePath "$env:SystemRoot\System32\cmd.exe" -ArgumentList @('/c', "`"$launcherPath`" `"$Url`"") -WindowStyle Hidden
    return [PSCustomObject]@{ Ok = $true; Browser = $browserInfo.Name; Path = $launcherPath }
}
