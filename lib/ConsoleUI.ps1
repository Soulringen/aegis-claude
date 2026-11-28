#Requires -Version 5.1
Set-StrictMode -Version 2.0

$script:AegisVTEnabled = $false
$script:AegisLang = 'ru'

function Get-AegisHome {
    if (-not [string]::IsNullOrWhiteSpace($env:AEGIS_CLAUDE_HOME)) {
        return [System.IO.Path]::GetFullPath($env:AEGIS_CLAUDE_HOME).TrimEnd('\')
    }
    return (Join-Path $env:LOCALAPPDATA 'AegisClaude')
}

function Get-AegisProp {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object -is [System.Collections.IDictionary]) {
        if ($null -ne $Object.PSObject.Methods['ContainsKey']) {
            if ($Object.ContainsKey($Name)) { return $Object[$Name] }
            return $Default
        }
        if ($Object.Contains($Name)) { return $Object[$Name] }
        return $Default
    }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop -or $null -eq $prop.Value) { return $Default }
    return $prop.Value
}

function Initialize-AegisConsole {
    try {
        [Console]::InputEncoding = [System.Text.Encoding]::UTF8
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    } catch {
    }
    $OutputEncoding = [System.Text.Encoding]::UTF8

    if (-not [string]::IsNullOrWhiteSpace($env:NO_COLOR)) {
        $script:AegisVTEnabled = $false
        return
    }

    try {
        if ([Console]::IsOutputRedirected) {
            $script:AegisVTEnabled = $false
            return
        }
    } catch {
    }

    try {
        if (-not ('AegisConsoleNative.Win32' -as [type])) {
            Add-Type -Namespace AegisConsoleNative -Name Win32 -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true)]
public static extern IntPtr GetStdHandle(int nStdHandle);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
'@ -ErrorAction Stop
        }
        $handle = [AegisConsoleNative.Win32]::GetStdHandle(-11) # STD_OUTPUT_HANDLE
        $mode = [uint32]0
        if ([AegisConsoleNative.Win32]::GetConsoleMode($handle, [ref]$mode)) {
            # ENABLE_PROCESSED_OUTPUT (0x1) | ENABLE_VIRTUAL_TERMINAL_PROCESSING (0x4)
            $newMode = $mode -bor 0x0005
            if ([AegisConsoleNative.Win32]::SetConsoleMode($handle, $newMode)) {
                $script:AegisVTEnabled = $true
            }
        }
    } catch {
        if (-not [string]::IsNullOrWhiteSpace($env:WT_SESSION) -or -not [string]::IsNullOrWhiteSpace($env:TERM_PROGRAM)) {
            $script:AegisVTEnabled = $true
        }
    }
}

function Initialize-AegisLanguage {
    param([string]$RequestedLang = '')
    if ($RequestedLang -in @('ru', 'en')) {
        $script:AegisLang = $RequestedLang
        return
    }
    $prefsFile = Join-Path (Join-Path (Get-AegisHome) 'state') 'ui-prefs.json'
    if (Test-Path -LiteralPath $prefsFile -PathType Leaf) {
        try {
            $raw = [System.IO.File]::ReadAllText($prefsFile, [System.Text.Encoding]::UTF8)
            $obj = $raw | ConvertFrom-Json
            $saved = [string](Get-AegisProp $obj 'lang' '')
            if ($saved -in @('ru', 'en')) {
                $script:AegisLang = $saved
                return
            }
        } catch {
        }
    }
    try {
        $uiName = [System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName.ToLowerInvariant()
        if ($uiName -in @('ru', 'uk', 'be', 'kk')) {
            $script:AegisLang = 'ru'
        } else {
            $script:AegisLang = 'en'
        }
    } catch {
        $script:AegisLang = 'ru'
    }
}

function Save-AegisLanguage {
    param([string]$Lang)
    $script:AegisLang = $Lang
    try {
        $stateDir = Join-Path (Get-AegisHome) 'state'
        if (-not (Test-Path -LiteralPath $stateDir)) {
            New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
        }
        $prefsFile = Join-Path $stateDir 'ui-prefs.json'
        $json = (@{ lang = $Lang } | ConvertTo-Json -Compress)
        [System.IO.File]::WriteAllText($prefsFile, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch {
    }
}

function Switch-AegisLanguage {
    if ($script:AegisLang -eq 'ru') {
        Save-AegisLanguage 'en'
    } else {
        Save-AegisLanguage 'ru'
    }
}

function Get-AegisLang {
    return $script:AegisLang
}

function Select-Text {
    param([string]$Ru, [string]$En)
    if ($script:AegisLang -eq 'en') { return $En }
    return $Ru
}

function Format-Ansi {
    param(
        [string]$Text,
        [string]$Style = 'default'
    )
    if (-not $script:AegisVTEnabled) { return $Text }
    $esc = [char]27
    $code = switch ($Style) {
        'accent'  { "$esc[38;2;217;119;87m" }   # Claude terracotta #D97757
        'accentB' { "$esc[1;38;2;228;138;107m" }
        'ok'      { "$esc[38;2;63;185;80m" }    # Emerald #3FB950
        'warn'    { "$esc[38;2;210;153;34m" }   # Amber #D29922
        'err'     { "$esc[38;2;248;81;73m" }    # Crimson #F85149
        'info'    { "$esc[38;2;88;166;255m" }   # Sky #58A6FF
        'muted'   { "$esc[38;2;139;148;158m" }  # Slate #8B949E
        'border'  { "$esc[38;2;92;99;112m" }    # Dim border
        'bold'    { "$esc[1;38;2;230;237;243m" }
        'select'  { "$esc[1;38;2;255;255;255;48;2;68;46;39m" }
        default   { '' }
    }
    if ([string]::IsNullOrEmpty($code)) { return $Text }
    return "$code$Text$esc[0m"
}

function Write-AegisLine {
    param(
        [string]$Text = '',
        [string]$Style = 'default'
    )
    if ($script:AegisVTEnabled) {
        Write-Host (Format-Ansi -Text $Text -Style $Style)
        return
    }
    $fg = switch ($Style) {
        'accent'  { 'DarkYellow' }
        'accentB' { 'Yellow' }
        'ok'      { 'Green' }
        'warn'    { 'Yellow' }
        'err'     { 'Red' }
        'info'    { 'Cyan' }
        'muted'   { 'DarkGray' }
        'border'  { 'DarkGray' }
        'bold'    { 'White' }
        'select'  { 'Yellow' }
        default   { $null }
    }
    if ($fg) {
        Write-Host $Text -ForegroundColor $fg
    } else {
        Write-Host $Text
    }
}

function Write-AegisBadge {
    param(
        [ValidateSet('ok', 'warn', 'err', 'info', 'muted', 'active')]
        [string]$Status,
        [string]$Label,
        [string]$Detail = ''
    )
    $icon = switch ($Status) {
        'ok'     { [char]0x2713 } # ✓
        'warn'   { [char]0x26A0 } # ⚠
        'err'    { [char]0x2717 } # ✗
        'info'   { [char]0x2139 } # ℹ
        'active' { [char]0x25CF } # ●
        default  { [char]0x25CB } # ○
    }
    $style = if ($Status -eq 'active') { 'accent' } else { $Status }
    $paddedLabel = $Label.PadRight(22)
    if ($script:AegisVTEnabled) {
        $iconStr = Format-Ansi -Text "  $icon " -Style $style
        $lblStr  = Format-Ansi -Text $paddedLabel -Style 'bold'
        $detStr  = if ([string]::IsNullOrWhiteSpace($Detail)) { '' } else { Format-Ansi -Text $Detail -Style $(if ($Status -in @('warn', 'err')) { $style } else { 'default' }) }
        Write-Host ("$iconStr$lblStr $detStr")
    } else {
        $fg = switch ($Status) {
            'ok'     { 'Green' }
            'warn'   { 'Yellow' }
            'err'    { 'Red' }
            'active' { 'Yellow' }
            'info'   { 'Cyan' }
            default  { 'Gray' }
        }
        Write-Host -NoNewline "  $icon " -ForegroundColor $fg
        Write-Host -NoNewline "$paddedLabel " -ForegroundColor White
        if ($Status -in @('warn', 'err')) {
            Write-Host $Detail -ForegroundColor $fg
        } else {
            Write-Host $Detail
        }
    }
}

function Write-AegisHeader {
    param([string]$Subtitle = '')
    $langBadge = '[' + $script:AegisLang.ToUpperInvariant() + ']'
    $titleText = 'AEGIS CLAUDE v2.0'
    $tagText = if ([string]::IsNullOrWhiteSpace($Subtitle)) {
        Select-Text 'Защита среды, сети и идентификаторов Claude' 'Identity, Network & Runtime Guard for Claude'
    } else {
        $Subtitle
    }

    $innerWidth = 68
    $topLine    = '  ' + [char]0x256D + ([string]::new([char]0x2500, $innerWidth)) + [char]0x256E
    $bottomLine = '  ' + [char]0x2570 + ([string]::new([char]0x2500, $innerWidth)) + [char]0x256F

    $plainLeft = "  $titleText  " + [char]0x00B7 + "  $tagText"
    if ($plainLeft.Length -gt ($innerWidth - 7)) {
        $plainLeft = $plainLeft.Substring(0, $innerWidth - 7)
    }
    $padCount = [Math]::Max(1, $innerWidth - $plainLeft.Length - $langBadge.Length - 2)
    $spaces = [string]::new(' ', $padCount)

    Write-Host ''
    Write-AegisLine $topLine 'border'
    if ($script:AegisVTEnabled) {
        $bL = Format-Ansi ('  ' + [char]0x2502) 'border'
        $bR = Format-Ansi ([string][char]0x2502) 'border'
        $t1 = Format-Ansi "  $titleText" 'accentB'
        $dot = Format-Ansi ('  ' + [char]0x00B7 + '  ') 'muted'
        $t2 = Format-Ansi $tagText 'bold'
        $lb = Format-Ansi "$langBadge  " 'muted'
        Write-Host "$bL$t1$dot$t2$spaces$lb$bR"
    } else {
        Write-Host ('  ' + [char]0x2502 + $plainLeft + $spaces + $langBadge + '  ' + [char]0x2502) -ForegroundColor Yellow
    }
    Write-AegisLine $bottomLine 'border'
}

function Write-AegisSection {
    param([string]$Title)
    Write-Host ''
    $bar = [string]::new([char]0x2500, [Math]::Max(4, 66 - $Title.Length))
    if ($script:AegisVTEnabled) {
        Write-Host ('  ' + (Format-Ansi $Title 'accentB') + ' ' + (Format-Ansi $bar 'border'))
    } else {
        Write-Host "  $Title $bar" -ForegroundColor DarkYellow
    }
}

function Format-MaskedIP {
    param([string]$IP)
    if ([string]::IsNullOrWhiteSpace($IP)) { return '(none)' }
    $trimmed = $IP.Trim()
    if ($trimmed -match '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$') {
        return ('{0}.xx.xx.{1}' -f $Matches[1], $Matches[4])
    }
    if ($trimmed.Contains(':')) {
        $parts = @($trimmed.Split(':') | Where-Object { $_ -ne '' })
        if ($parts.Count -ge 2) {
            return ('{0}:xxxx:...:{1}' -f $parts[0], $parts[$parts.Count - 1])
        }
        return 'ipv6:masked'
    }
    return 'masked'
}

function Test-InteractiveConsole {
    try {
        if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) {
            return $false
        }
        $null = [Console]::KeyAvailable
        return $true
    } catch {
        return $false
    }
}

function Read-AegisMenuChoice {
    param(
        [array]$Items,
        [int]$DefaultIndex = 0,
        [scriptblock]$RenderDashboard = $null
    )
    if (-not (Test-InteractiveConsole)) {
        if ($null -ne $RenderDashboard) { & $RenderDashboard }
        Write-Host ''
        for ($i = 0; $i -lt $Items.Count; $i++) {
            $item = $Items[$i]
            Write-Host ("  [{0}] {1}" -f $item.Key, $item.Label)
        }
        $prompt = Select-Text 'Выберите пункт' 'Select an option'
        try {
            $ans = Read-Host $prompt
        } catch {
            return 'quit'
        }
        if ([string]::IsNullOrWhiteSpace($ans)) { return 'quit' }
        $ansTrim = $ans.Trim().ToLowerInvariant()
        if ($ansTrim -eq 'l') { return 'lang' }
        foreach ($item in $Items) {
            if ($item.Key.ToLowerInvariant() -eq $ansTrim) { return $item.Id }
        }
        return $Items[$DefaultIndex].Id
    }

    $selected = [Math]::Max(0, [Math]::Min($DefaultIndex, $Items.Count - 1))
    $cursorSaved = $false
    try {
        [Console]::CursorVisible = $false
        $cursorSaved = $true
    } catch {
    }

    try {
        while ($true) {
            try { Clear-Host } catch { Write-Host "`n`n" }
            if ($null -ne $RenderDashboard) {
                & $RenderDashboard
            }
            Write-Host ''
            Write-AegisLine ('  ' + [string]::new([char]0x2500, 68)) 'border'

            for ($i = 0; $i -lt $Items.Count; $i++) {
                $item = $Items[$i]
                $isSel = ($i -eq $selected)
                $pointer = if ($isSel) { [string][char]0x276F } else { ' ' }
                $line = ('  {0} [{1}] {2}' -f $pointer, $item.Key, $item.Label)
                if ($isSel) {
                    if ($script:AegisVTEnabled) {
                        Write-Host ('  ' + (Format-Ansi "$pointer [$($item.Key)] $($item.Label)" 'accentB'))
                        if (-not [string]::IsNullOrWhiteSpace($item.Hint)) {
                            Write-Host ('        ' + (Format-Ansi $item.Hint 'muted'))
                        }
                    } else {
                        Write-Host $line -ForegroundColor Yellow
                        if (-not [string]::IsNullOrWhiteSpace($item.Hint)) {
                            Write-Host ('        ' + $item.Hint) -ForegroundColor DarkGray
                        }
                    }
                } else {
                    Write-AegisLine $line 'default'
                }
            }

            Write-AegisLine ('  ' + [string]::new([char]0x2500, 68)) 'border'
            $footer = Select-Text `
                '  [↑/↓] Навигация  ·  [Enter] Выбрать  ·  [1..6] Быстрый выбор  ·  [L] Рус/Eng  ·  [Q] Выход' `
                '  [↑/↓] Navigate   ·  [Enter] Select   ·  [1..6] Quick key      ·  [L] Eng/Рус  ·  [Q] Quit'
            Write-AegisLine $footer 'muted'

            $keyInfo = [Console]::ReadKey($true)
            switch ($keyInfo.Key) {
                'UpArrow' {
                    $selected = ($selected - 1 + $Items.Count) % $Items.Count
                }
                'DownArrow' {
                    $selected = ($selected + 1) % $Items.Count
                }
                'Enter' {
                    return $Items[$selected].Id
                }
                'Escape' {
                    return 'quit'
                }
                default {
                    $ch = [string]$keyInfo.KeyChar
                    if (-not [string]::IsNullOrEmpty($ch)) {
                        $lower = $ch.ToLowerInvariant()
                        if ($lower -eq 'l' -or $lower -eq 'д') { return 'lang' }
                        if ($lower -eq 'q' -or $lower -eq 'й') { return 'quit' }
                        for ($j = 0; $j -lt $Items.Count; $j++) {
                            if ($Items[$j].Key.ToLowerInvariant() -eq $lower) {
                                return $Items[$j].Id
                            }
                        }
                    }
                }
            }
        }
    } finally {
        if ($cursorSaved) {
            try { [Console]::CursorVisible = $true } catch {}
        }
    }
}

function Read-AegisConfirm {
    param(
        [string]$PromptRu,
        [string]$PromptEn,
        [bool]$DefaultYes = $true
    )
    $msg = Select-Text $PromptRu $PromptEn
    $suffix = if ($DefaultYes) { '[Y/n]' } else { '[y/N]' }
    if (Test-InteractiveConsole) {
        Write-Host ''
        if ($script:AegisVTEnabled) {
            Write-Host -NoNewline ('  ' + (Format-Ansi '?' 'accentB') + " $msg " + (Format-Ansi $suffix 'muted') + ' ')
        } else {
            Write-Host -NoNewline "  ? $msg $suffix " -ForegroundColor Yellow
        }
        $k = [Console]::ReadKey($false)
        Write-Host ''
        if ($k.Key -eq 'Enter') { return $DefaultYes }
        if ($k.Key -eq 'Escape') { return $false }
        $c = ([string]$k.KeyChar).ToLowerInvariant()
        if ($c -in @('y', '1', 'д', 'н')) { return $true }
        if ($c -in @('n', '2', 'q', 'т')) { return $false }
        return $DefaultYes
    }
    try {
        $ans = Read-Host "  $msg $suffix"
        if ([string]::IsNullOrWhiteSpace($ans)) { return $DefaultYes }
        return ($ans.Trim().ToLowerInvariant() -in @('y', 'yes', '1', 'д', 'да'))
    } catch {
        return $false
    }
}

function Wait-AegisKey {
    param([bool]$Skip = $false)
    if ($Skip) { return }
    $msg = Select-Text '  Нажмите любую клавишу, чтобы вернуться в меню...' '  Press any key to return to the menu...'
    Write-Host ''
    if (Test-InteractiveConsole) {
        Write-AegisLine $msg 'muted'
        [void][Console]::ReadKey($true)
    } else {
        try { Read-Host $msg | Out-Null } catch {}
    }
}
