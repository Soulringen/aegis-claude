#Requires -Version 5.1
Set-StrictMode -Version 2.0

function Test-AegisReparsePoint {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return $false }
    return [bool]($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)
}

function Test-AegisSafeRegularFile {
    param(
        [string]$Path,
        [int64]$MaxBytes = 4194304
    )
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return [PSCustomObject]@{ Ok = $false; Reason = 'empty_path'; Exists = $false }
    }
    if (-not (Test-Path -LiteralPath $Path)) {
        return [PSCustomObject]@{ Ok = $true; Reason = 'absent'; Exists = $false }
    }
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (-not $item) {
        return [PSCustomObject]@{ Ok = $false; Reason = 'unreadable'; Exists = $true }
    }
    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
        return [PSCustomObject]@{ Ok = $false; Reason = 'config.symlink'; Exists = $true }
    }
    if ($item.PSIsContainer) {
        return [PSCustomObject]@{ Ok = $false; Reason = 'config.non_regular'; Exists = $true }
    }
    if ($MaxBytes -gt 0 -and [int64]$item.Length -gt $MaxBytes) {
        return [PSCustomObject]@{ Ok = $false; Reason = 'config.too_large'; Exists = $true }
    }
    return [PSCustomObject]@{ Ok = $true; Reason = 'ok'; Exists = $true }
}

function Test-AegisJsonDepth {
    param(
        [string]$JsonText,
        [int]$MaxDepth = 64
    )
    $depth = 0
    $inString = $false
    $escaped = $false
    for ($i = 0; $i -lt $JsonText.Length; $i++) {
        $ch = $JsonText[$i]
        if ($inString) {
            if ($escaped) {
                $escaped = $false
            } elseif ($ch -eq '\') {
                $escaped = $true
            } elseif ($ch -eq '"') {
                $inString = $false
            }
            continue
        }
        if ($ch -eq '"') {
            $inString = $true
        } elseif ($ch -eq '{' -or $ch -eq '[') {
            $depth++
            if ($depth -gt $MaxDepth) { return $false }
        } elseif ($ch -eq '}' -or $ch -eq ']') {
            if ($depth -gt 0) { $depth-- }
        }
    }
    return $true
}

function Read-AegisSafeJson {
    param(
        [string]$Path,
        [int64]$MaxBytes = 4194304,
        [int]$MaxDepth = 64
    )
    $check = Test-AegisSafeRegularFile -Path $Path -MaxBytes $MaxBytes
    if (-not $check.Ok) {
        return [PSCustomObject]@{ Ok = $false; Exists = $check.Exists; Error = $check.Reason; Data = $null; Sha256 = $null }
    }
    if (-not $check.Exists) {
        return [PSCustomObject]@{ Ok = $true; Exists = $false; Error = $null; Data = $null; Sha256 = $null }
    }
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        $sha = Get-AegisBytesSha256 -Bytes $bytes
        $text = [System.Text.Encoding]::UTF8.GetString($bytes)
        if ($text.Length -gt 0 -and [int][char]$text[0] -eq 0xFEFF) {
            $text = $text.Substring(1)
        }
        if (-not (Test-AegisJsonDepth -JsonText $text -MaxDepth $MaxDepth)) {
            return [PSCustomObject]@{ Ok = $false; Exists = $true; Error = 'config.too_complex'; Data = $null; Sha256 = $sha }
        }
        try {
            $parsed = $text | ConvertFrom-Json
            return [PSCustomObject]@{ Ok = $true; Exists = $true; Error = $null; Data = $parsed; Sha256 = $sha }
        } catch {
            # Fallback for valid JSON with case-variant keys (e.g. HTTP_PROXY and http_proxy in settings.json)
            Add-Type -AssemblyName System.Web.Extensions -ErrorAction Stop
            $js = New-Object System.Web.Script.Serialization.JavaScriptSerializer
            $js.MaxJsonLength = [int][Math]::Max(4194304, $MaxBytes)
            $js.RecursionLimit = $MaxDepth
            $dict = $js.DeserializeObject($text)
            return [PSCustomObject]@{ Ok = $true; Exists = $true; Error = $null; Data = $dict; Sha256 = $sha }
        }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Exists = $true; Error = 'config.invalid_json'; Data = $null; Sha256 = $null }
    }
}

function Get-AegisBytesSha256 {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $hash = $sha.ComputeHash($Bytes)
        return ([System.BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-AegisFileSha256 {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    if (Test-AegisReparsePoint -Path $Path) { throw "Refusing to hash reparse point: $Path" }
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    return Get-AegisBytesSha256 -Bytes $bytes
}

function Ensure-AegisAtomicNative {
    if (-not ('AegisFsNative.Win32' -as [type])) {
        Add-Type -Namespace AegisFsNative -Name Win32 -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern bool MoveFileExW(string lpExistingFileName, string lpNewFileName, uint dwFlags);
'@ -ErrorAction Stop
    }
}

function Write-AegisFileAtomic {
    param(
        [string]$Path,
        [byte[]]$Bytes,
        [string]$ExpectedBeforeSha256 = ''
    )
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $parentDir = Split-Path -Parent $fullPath
    if (-not (Test-Path -LiteralPath $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    if (Test-AegisReparsePoint -Path $parentDir) {
        throw "Refusing to write inside reparse point directory: $parentDir"
    }

    if (Test-Path -LiteralPath $fullPath) {
        $item = Get-Item -LiteralPath $fullPath -Force
        if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
            throw "Refusing to overwrite reparse point: $fullPath"
        }
        if ($item.PSIsContainer) {
            throw "Refusing to overwrite directory with file: $fullPath"
        }
        if (-not [string]::IsNullOrEmpty($ExpectedBeforeSha256)) {
            $currentSha = Get-AegisFileSha256 -Path $fullPath
            if ($currentSha -ne $ExpectedBeforeSha256) {
                throw "$fullPath changed after inspection (TOCTOU mismatch)"
            }
        }
    }

    $rnd = [guid]::NewGuid().ToString('N').Substring(0, 12)
    $tmpPath = Join-Path $parentDir (".aegis-tmp-$rnd")
    try {
        $fs = New-Object System.IO.FileStream($tmpPath, [System.IO.FileMode]::CreateNew, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        try {
            $fs.Write($Bytes, 0, $Bytes.Length)
            $fs.Flush($true)
        } finally {
            $fs.Dispose()
        }

        Ensure-AegisAtomicNative
        # MOVEFILE_REPLACE_EXISTING (0x1) | MOVEFILE_WRITE_THROUGH (0x8)
        $moved = [AegisFsNative.Win32]::MoveFileExW($tmpPath, $fullPath, 0x00000009)
        if (-not $moved) {
            $errCode = [System.Runtime.InteropServices.Marshal]::GetLastWin32Error()
            throw "MoveFileExW failed for $fullPath (Win32 error $errCode)"
        }
    } finally {
        if (Test-Path -LiteralPath $tmpPath) {
            Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        }
    }
}

function Write-AegisTextAtomic {
    param(
        [string]$Path,
        [string]$Content,
        [string]$ExpectedBeforeSha256 = ''
    )
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $bytes = $utf8NoBom.GetBytes($Content)
    Write-AegisFileAtomic -Path $Path -Bytes $bytes -ExpectedBeforeSha256 $ExpectedBeforeSha256
}

function New-AegisBackupSession {
    param([string]$Reason = 'repair')
    $homeDir = Get-AegisHome
    $backupsRoot = Join-Path $homeDir 'backups'
    if (-not (Test-Path -LiteralPath $backupsRoot)) {
        New-Item -ItemType Directory -Path $backupsRoot -Force | Out-Null
    }
    $rngBytes = New-Object byte[] 4
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($rngBytes) } finally { $rng.Dispose() }
    $hex = ([System.BitConverter]::ToString($rngBytes)).Replace('-', '').ToLowerInvariant()
    $utcNow = [DateTime]::UtcNow
    $id = ('{0}-{1}' -f $utcNow.ToString('yyyyMMddTHHmmss.fffffffZ'), $hex)
    $dir = Join-Path $backupsRoot $id
    New-Item -ItemType Directory -Path $dir -Force | Out-Null

    return [PSCustomObject]@{
        Id        = $id
        Reason    = $Reason
        CreatedAt = $utcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        Directory = $dir
        Entries   = (New-Object System.Collections.Generic.List[object])
        States    = (New-Object System.Collections.Generic.List[object])
        Sealed    = $false
    }
}

function Backup-AegisFile {
    param(
        $Session,
        [string]$Path
    )
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    foreach ($existing in $Session.Entries) {
        if ($existing.path.Equals($fullPath, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $existing
        }
    }

    $idx = $Session.Entries.Count
    $existed = Test-Path -LiteralPath $fullPath -PathType Leaf
    $beforeSha = $null
    if ($existed) {
        if (Test-AegisReparsePoint -Path $fullPath) {
            throw "Refusing to back up reparse point: $fullPath"
        }
        $bytes = [System.IO.File]::ReadAllBytes($fullPath)
        $beforeSha = Get-AegisBytesSha256 -Bytes $bytes
        $dataFile = Join-Path $Session.Directory ('{0:D3}.data' -f $idx)
        Write-AegisFileAtomic -Path $dataFile -Bytes $bytes
    }

    $entry = [PSCustomObject]@{
        index         = $idx
        path          = $fullPath
        existed       = [bool]$existed
        before_sha256 = $beforeSha
        after_exists  = $false
        after_sha256  = $null
    }
    [void]$Session.Entries.Add($entry)
    return $entry
}

function Save-AegisStateSnapshot {
    param(
        $Session,
        [string]$Name,
        [hashtable]$Payload
    )
    $idx = $Session.States.Count
    $json = $Payload | ConvertTo-Json -Depth 16
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $bytes = $utf8NoBom.GetBytes($json)
    $sha = Get-AegisBytesSha256 -Bytes $bytes
    $statePath = Join-Path $Session.Directory ('state-{0:D3}.data' -f $idx)
    Write-AegisFileAtomic -Path $statePath -Bytes $bytes

    $stateObj = [PSCustomObject]@{
        index  = $idx
        name   = $Name
        sha256 = $sha
    }
    [void]$Session.States.Add($stateObj)
    return $stateObj
}

function Complete-AegisBackupSession {
    param($Session)
    foreach ($entry in $Session.Entries) {
        $p = $entry.path
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            $bytes = [System.IO.File]::ReadAllBytes($p)
            $entry.after_exists = $true
            $entry.after_sha256 = Get-AegisBytesSha256 -Bytes $bytes
            $afterFile = Join-Path $Session.Directory ('{0:D3}.after.data' -f $entry.index)
            Write-AegisFileAtomic -Path $afterFile -Bytes $bytes
        } else {
            $entry.after_exists = $false
            $entry.after_sha256 = $null
        }
    }

    $Session.Sealed = $true
    $manifest = [ordered]@{
        id         = $Session.Id
        reason     = $Session.Reason
        created_at = $Session.CreatedAt
        sealed     = $true
        entries    = @($Session.Entries.ToArray())
        states     = @($Session.States.ToArray())
    }
    $manifestJson = $manifest | ConvertTo-Json -Depth 20
    $manifestPath = Join-Path $Session.Directory 'manifest.json'
    Write-AegisTextAtomic -Path $manifestPath -Content $manifestJson
    return $manifestPath
}

function Get-AegisBackups {
    $backupsRoot = Join-Path (Get-AegisHome) 'backups'
    $list = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $backupsRoot)) { return @() }

    $dirs = @(Get-ChildItem -LiteralPath $backupsRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    foreach ($d in $dirs) {
        $mPath = Join-Path $d.FullName 'manifest.json'
        $parsed = Read-AegisSafeJson -Path $mPath
        if ($parsed.Ok -and $parsed.Exists -and $null -ne $parsed.Data) {
            $sealed = [bool](Get-AegisProp $parsed.Data 'sealed' $false)
            if ($sealed) {
                [void]$list.Add([PSCustomObject]@{
                    Id        = [string](Get-AegisProp $parsed.Data 'id' $d.Name)
                    CreatedAt = [string](Get-AegisProp $parsed.Data 'created_at' '')
                    Reason    = [string](Get-AegisProp $parsed.Data 'reason' 'repair')
                    Directory = $d.FullName
                    Manifest  = $parsed.Data
                })
            }
        }
    }
    return @($list.ToArray())
}

function Restore-AegisBackup {
    param(
        [string]$BackupId = 'latest',
        [switch]$Apply,
        [switch]$Force
    )
    $all = @(Get-AegisBackups)
    if ($all.Count -eq 0) {
        return [PSCustomObject]@{ Ok = $false; Error = 'no_backups_found'; Target = $null; RestoredFiles = @(); RestoredStates = @() }
    }

    $chosen = $null
    if ([string]::IsNullOrWhiteSpace($BackupId) -or $BackupId -eq 'latest') {
        $chosen = $all[0]
    } else {
        foreach ($b in $all) {
            if ($b.Id.Equals($BackupId, [System.StringComparison]::OrdinalIgnoreCase) -or $b.Id.StartsWith($BackupId, [System.StringComparison]::OrdinalIgnoreCase)) {
                $chosen = $b
                break
            }
        }
    }
    if ($null -eq $chosen) {
        return [PSCustomObject]@{ Ok = $false; Error = "backup_not_found:$BackupId"; Target = $null; RestoredFiles = @(); RestoredStates = @() }
    }

    $manifest = $chosen.Manifest
    $entries = @(Get-AegisProp $manifest 'entries' @())
    $states  = @(Get-AegisProp $manifest 'states' @())

    # Pre-flight verification of backup integrity and user modifications
    foreach ($e in $entries) {
        $idx = [int](Get-AegisProp $e 'index' 0)
        $path = [string](Get-AegisProp $e 'path' '')
        $existed = [bool](Get-AegisProp $e 'existed' $false)
        $beforeSha = [string](Get-AegisProp $e 'before_sha256' '')
        $afterExists = [bool](Get-AegisProp $e 'after_exists' $false)
        $afterSha = [string](Get-AegisProp $e 'after_sha256' '')

        if ($existed) {
            $dataFile = Join-Path $chosen.Directory ('{0:D3}.data' -f $idx)
            if (-not (Test-Path -LiteralPath $dataFile -PathType Leaf)) {
                return [PSCustomObject]@{ Ok = $false; Error = "corrupt_backup_missing_data:$idx"; Target = $chosen; RestoredFiles = @(); RestoredStates = @() }
            }
            $actualDataSha = Get-AegisFileSha256 -Path $dataFile
            if ($actualDataSha -ne $beforeSha) {
                return [PSCustomObject]@{ Ok = $false; Error = "corrupt_backup_sha_mismatch:$idx"; Target = $chosen; RestoredFiles = @(); RestoredStates = @() }
            }
        }

        if (-not $Force) {
            $currentlyExists = Test-Path -LiteralPath $path -PathType Leaf
            if ($afterExists -ne $currentlyExists) {
                return [PSCustomObject]@{ Ok = $false; Error = "$path changed after repair; use -Force to overwrite it"; Target = $chosen; RestoredFiles = @(); RestoredStates = @() }
            }
            if ($currentlyExists) {
                $currSha = Get-AegisFileSha256 -Path $path
                if ($currSha -ne $afterSha) {
                    return [PSCustomObject]@{ Ok = $false; Error = "$path changed after repair; use -Force to overwrite it"; Target = $chosen; RestoredFiles = @(); RestoredStates = @() }
                }
            }
        }
    }

    if (-not $Apply) {
        return [PSCustomObject]@{
            Ok             = $true
            Preview        = $true
            Target         = $chosen
            RestoredFiles  = @($entries | ForEach-Object { $_.path })
            RestoredStates = @($states | ForEach-Object { $_.name })
        }
    }

    $restoredFiles = New-Object System.Collections.Generic.List[string]
    foreach ($e in $entries) {
        $idx = [int](Get-AegisProp $e 'index' 0)
        $path = [string](Get-AegisProp $e 'path' '')
        $existed = [bool](Get-AegisProp $e 'existed' $false)
        if ($existed) {
            $dataFile = Join-Path $chosen.Directory ('{0:D3}.data' -f $idx)
            $bytes = [System.IO.File]::ReadAllBytes($dataFile)
            Write-AegisFileAtomic -Path $path -Bytes $bytes
        } else {
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                if (-not (Test-AegisReparsePoint -Path $path)) {
                    Remove-Item -LiteralPath $path -Force -ErrorAction Stop
                }
            }
        }
        [void]$restoredFiles.Add($path)
    }

    $restoredStates = New-Object System.Collections.Generic.List[string]
    foreach ($st in $states) {
        $idx = [int](Get-AegisProp $st 'index' 0)
        $stName = [string](Get-AegisProp $st 'name' '')
        $expectedSha = [string](Get-AegisProp $st 'sha256' '')
        $stFile = Join-Path $chosen.Directory ('state-{0:D3}.data' -f $idx)
        if (-not (Test-Path -LiteralPath $stFile -PathType Leaf)) { continue }
        $actualSha = Get-AegisFileSha256 -Path $stFile
        if ($actualSha -ne $expectedSha) { continue }
        $stParsed = Read-AegisSafeJson -Path $stFile
        if (-not $stParsed.Ok -or $null -eq $stParsed.Data) { continue }

        if ($stName -eq 'windows-user-path-v1') {
            Restore-AegisUserPathState -StateData $stParsed.Data
            [void]$restoredStates.Add($stName)
        } elseif ($stName -eq 'network-time-transition-v1') {
            Restore-AegisNetworkTimeState -StateData $stParsed.Data
            [void]$restoredStates.Add($stName)
        } elseif ($stName -eq 'windows-claude-autostart-v1') {
            Restore-AegisClaudeAutostartState -StateData $stParsed.Data
            [void]$restoredStates.Add($stName)
        } elseif ($stName -eq 'windows-claude-update-shield-v1') {
            Restore-AegisDesktopMsixShieldState -StateData $stParsed.Data
            [void]$restoredStates.Add($stName)
        }
    }

    return [PSCustomObject]@{
        Ok             = $true
        Preview        = $false
        Target         = $chosen
        RestoredFiles  = @($restoredFiles.ToArray())
        RestoredStates = @($restoredStates.ToArray())
    }
}

function Get-AegisIPStability {
    param(
        [string]$RawIP,
        [string]$CountryCode,
        [bool]$PersistObservation = $false
    )
    if ([string]::IsNullOrWhiteSpace($RawIP)) {
        return [PSCustomObject]@{ Status = 'unavailable'; PreviousCountry = ''; ChangedCountry = $false }
    }

    $stateDir = Join-Path (Get-AegisHome) 'state'
    $keyPath = Join-Path $stateDir 'network-fingerprint.key'
    $obsPath = Join-Path $stateDir 'network-observation.json'

    $keyBytes = $null
    if (Test-Path -LiteralPath $keyPath -PathType Leaf) {
        if (-not (Test-AegisReparsePoint -Path $keyPath)) {
            $candidate = [System.IO.File]::ReadAllBytes($keyPath)
            if ($candidate.Length -ge 32) { $keyBytes = $candidate }
        }
    }

    if ($null -eq $keyBytes) {
        if (-not $PersistObservation) {
            return [PSCustomObject]@{ Status = 'first_observation'; PreviousCountry = ''; ChangedCountry = $false }
        }
        if (-not (Test-Path -LiteralPath $stateDir)) {
            New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
        }
        $keyBytes = New-Object byte[] 32
        $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
        try { $rng.GetBytes($keyBytes) } finally { $rng.Dispose() }
        Write-AegisFileAtomic -Path $keyPath -Bytes $keyBytes
    }

    $normIp = $RawIP.Trim().ToLowerInvariant()
    $hmac = New-Object System.Security.Cryptography.HMACSHA256 -ArgumentList @(,$keyBytes)
    $fp = ''
    try {
        $hash = $hmac.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($normIp))
        $fp = ([System.BitConverter]::ToString($hash)).Replace('-', '').ToLowerInvariant()
    } finally {
        $hmac.Dispose()
    }

    $status = 'first_observation'
    $prevCountry = ''
    $changedCountry = $false

    $prev = Read-AegisSafeJson -Path $obsPath
    if ($prev.Ok -and $prev.Exists -and $null -ne $prev.Data) {
        $prevFp = [string](Get-AegisProp $prev.Data 'fingerprint' '')
        $prevCountry = [string](Get-AegisProp $prev.Data 'country_code' '')
        if (-not [string]::IsNullOrWhiteSpace($prevFp)) {
            if ($prevFp -eq $fp) {
                $status = 'same_egress_as_previous_observation'
            } else {
                $status = 'egress_changed_since_previous_observation'
                if (-not [string]::IsNullOrWhiteSpace($prevCountry) -and -not [string]::IsNullOrWhiteSpace($CountryCode) -and $prevCountry -ne $CountryCode) {
                    $changedCountry = $true
                }
            }
        }
    }

    if ($PersistObservation) {
        if (-not (Test-Path -LiteralPath $stateDir)) {
            New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
        }
        $obsObj = [ordered]@{
            fingerprint  = $fp
            country_code = $CountryCode
            observed_at  = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        }
        Write-AegisTextAtomic -Path $obsPath -Content ($obsObj | ConvertTo-Json)
    }

    return [PSCustomObject]@{
        Status          = $status
        PreviousCountry = $prevCountry
        ChangedCountry  = $changedCountry
    }
}
