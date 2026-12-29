#Requires -Version 5.1
Set-StrictMode -Version 2.0

$script:AegisVTEnabled = $false
$script:AegisLang = 'ru'
$script:AegisUnicode = $true
$script:AegisGlyphs = @{}
$script:AegisLabelWidth = 24
$script:AegisBoxWidth = 68
$script:AegisTallyOn = $false
$script:AegisTally = @{ ok = 0; warn = 0; err = 0 }
$script:AegisAdvice = New-Object System.Collections.Generic.List[object]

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

# ---- Glyphs -----------------------------------------------------------------
# Classic conhost uses Consolas, which has no ✓ ✗ ⚠ ℹ ❯ glyphs. Windows Terminal and
# VS Code fall back to other fonts, so the full Unicode set is used only there.

function Set-AegisGlyphSet {
    param([bool]$Unicode)
    $script:AegisUnicode = $Unicode
    if ($Unicode) {
        $script:AegisGlyphs = @{
            ok = [string][char]0x2713; warn = [string][char]0x26A0; err = [string][char]0x2717
            info = [string][char]0x2139; active = [string][char]0x25CF; muted = [string][char]0x25CB
            pointer = [string][char]0x276F; step = [string][char]0x25CC; arrow = [string][char]0x2192
        }
    } else {
        $script:AegisGlyphs = @{
            ok = [string][char]0x221A; warn = '!'; err = [string][char]0x00D7
            info = 'i'; active = [string][char]0x2022; muted = [string][char]0x25CB
            pointer = [string][char]0x25BA; step = [string][char]0x2219; arrow = [string][char]0x2192
        }
    }
}

function Get-AegisGlyph {
    param([string]$Role)
    if ($script:AegisGlyphs.ContainsKey($Role)) { return $script:AegisGlyphs[$Role] }
    return ' '
}

function Clear-AegisHostProgress {
    # Clears any stuck PowerShell 5.1 ConsoleHost ProgressPane banner (e.g. from Appx cmdlets like
    # Remove-AppxPackage that fail to emit ProgressRecordType::Completed).
    try {
        $ui = $Host.UI
        if ($null -ne $ui) {
            $extField = $ui.GetType().GetField('externalUI', [System.Reflection.BindingFlags]'NonPublic,Instance')
            if ($null -ne $extField) {
                $ext = $extField.GetValue($ui)
                if ($null -ne $ext) {
                    $rm = $ext.GetType().GetMethod('ResetProgress', [System.Reflection.BindingFlags]'NonPublic,Public,Instance')
                    if ($null -ne $rm) { [void]$rm.Invoke($ext, $null) }
                }
            }
        }
    } catch {
    }
}

function Initialize-AegisConsole {
    $global:ProgressPreference = 'SilentlyContinue'
    Clear-AegisHostProgress
    try {
        [Console]::InputEncoding = [System.Text.Encoding]::UTF8
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    } catch {
    }
    $OutputEncoding = [System.Text.Encoding]::UTF8

    $redirected = $false
    try { $redirected = [Console]::IsOutputRedirected } catch {}

    $glyphMode = [string]$env:AEGIS_GLYPHS
    if ($glyphMode -eq 'unicode') {
        Set-AegisGlyphSet $true
    } elseif ($glyphMode -eq 'safe') {
        Set-AegisGlyphSet $false
    } else {
        $modernTerminal = (-not [string]::IsNullOrWhiteSpace($env:WT_SESSION)) -or (-not [string]::IsNullOrWhiteSpace($env:TERM_PROGRAM))
        Set-AegisGlyphSet ($modernTerminal -or $redirected)
    }

    if (-not ('AegisConsoleNative.Win32' -as [type])) {
        try {
            Add-Type -Namespace AegisConsoleNative -Name Win32 -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public struct CONSOLE_FONT_INFOEX {
    public uint cbSize;
    public uint nFont;
    public short FontSizeX;
    public short FontSizeY;
    public uint FontFamily;
    public uint FontWeight;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
    public string FaceName;
}

[DllImport("kernel32.dll", SetLastError = true)]
public static extern IntPtr GetStdHandle(int nStdHandle);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
[DllImport("kernel32.dll", SetLastError = true)]
public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern bool GetCurrentConsoleFontEx(IntPtr hConsoleOutput, bool bMaximumWindow, ref CONSOLE_FONT_INFOEX lpConsoleCurrentFontEx);
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
public static extern bool SetCurrentConsoleFontEx(IntPtr hConsoleOutput, bool bMaximumWindow, ref CONSOLE_FONT_INFOEX lpConsoleCurrentFontEx);
'@ -ErrorAction Stop
        } catch {
        }
    }

    if (-not $redirected) {
        try { $Host.UI.RawUI.WindowTitle = 'Aegis Claude v2.0' } catch {}
        # Classic cmd.exe/conhost starts with an unscaled 16px default font that looks tiny on modern 1080p/2K/4K HiDPI displays.
        # Switch this console session to crisp TrueType Consolas (20pt-logical, auto-stepping to 17 on 768p laptops) + comfortable window size.
        if ([string]::IsNullOrWhiteSpace($env:WT_SESSION) -and [string]::IsNullOrWhiteSpace($env:TERM_PROGRAM)) {
            try {
                if ('AegisConsoleNative.Win32' -as [type]) {
                    $hOut = [AegisConsoleNative.Win32]::GetStdHandle(-11)
                    $curFont = New-Object AegisConsoleNative.Win32+CONSOLE_FONT_INFOEX
                    $curFont.cbSize = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf($curFont)
                    if ([AegisConsoleNative.Win32]::GetCurrentConsoleFontEx($hOut, $false, [ref]$curFont)) {
                        if ($curFont.FontSizeY -lt 20 -or ($curFont.FontFamily -band 4) -eq 0) {
                            $newFont = New-Object AegisConsoleNative.Win32+CONSOLE_FONT_INFOEX
                            $newFont.cbSize = $curFont.cbSize
                            $newFont.nFont = 0
                            $newFont.FontSizeX = 0
                            $newFont.FontSizeY = 20
                            $newFont.FontFamily = 54
                            $newFont.FontWeight = 400
                            $newFont.FaceName = 'Consolas'
                            [void][AegisConsoleNative.Win32]::SetCurrentConsoleFontEx($hOut, $false, [ref]$newFont)
                            if ([Console]::LargestWindowHeight -lt 33 -or [Console]::LargestWindowWidth -lt 110) {
                                $newFont.FontSizeY = 17
                                [void][AegisConsoleNative.Win32]::SetCurrentConsoleFontEx($hOut, $false, [ref]$newFont)
                            }
                        }
                    }
                }

                $rawUi = $Host.UI.RawUI
                $curWin = $rawUi.WindowSize
                $curBuf = $rawUi.BufferSize
                $maxW = [Console]::LargestWindowWidth
                $maxH = [Console]::LargestWindowHeight
                if ($maxW -ge 80 -and $maxH -ge 25) {
                    $safeMaxW = [Math]::Max(80, $maxW - 6)
                    $safeMaxH = [Math]::Max(24, $maxH - 5)
                    $targetW = [Math]::Min($safeMaxW, [Math]::Max($curWin.Width, 118))
                    $targetH = [Math]::Min($safeMaxH, [Math]::Max($curWin.Height, 36))
                    if ($targetW -ne $curWin.Width -or $targetH -ne $curWin.Height) {
                        if ($targetW -lt $curWin.Width -or $targetH -lt $curWin.Height) {
                            $shrinkW = [Math]::Min($curWin.Width, $targetW)
                            $shrinkH = [Math]::Min($curWin.Height, $targetH)
                            $rawUi.WindowSize = New-Object System.Management.Automation.Host.Size($shrinkW, $shrinkH)
                        }
                        $newBufW = [Math]::Max($curBuf.Width, $targetW)
                        $newBufH = [Math]::Max($curBuf.Height, [Math]::Max(3000, $targetH))
                        $rawUi.BufferSize = New-Object System.Management.Automation.Host.Size($newBufW, $newBufH)
                        $rawUi.WindowSize = New-Object System.Management.Automation.Host.Size($targetW, $targetH)
                    }
                }
            } catch {
            }
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($env:NO_COLOR) -or $redirected) {
        $script:AegisVTEnabled = $false
        return
    }

    try {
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

# ---- Language ---------------------------------------------------------------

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
    $script:AegisLang = 'ru'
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

# ---- Low-level output -------------------------------------------------------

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

function Get-AegisConsoleColor {
    param([string]$Style)
    switch ($Style) {
        'accent'  { return 'DarkYellow' }
        'accentB' { return 'Yellow' }
        'ok'      { return 'Green' }
        'warn'    { return 'Yellow' }
        'err'     { return 'Red' }
        'info'    { return 'Cyan' }
        'muted'   { return 'DarkGray' }
        'border'  { return 'DarkGray' }
        'bold'    { return 'White' }
        'select'  { return 'Yellow' }
        'active'  { return 'DarkYellow' }
        default   { return $null }
    }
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
    $fg = Get-AegisConsoleColor $Style
    if ($fg) {
        Write-Host $Text -ForegroundColor $fg
    } else {
        Write-Host $Text
    }
}

function Write-AegisSegments {
    # Writes one line made of (text, style) pairs.
    param([object[]]$Segments)
    if ($script:AegisVTEnabled) {
        $sb = New-Object System.Text.StringBuilder
        for ($i = 0; $i -lt $Segments.Count; $i += 2) {
            [void]$sb.Append((Format-Ansi -Text ([string]$Segments[$i]) -Style ([string]$Segments[$i + 1])))
        }
        Write-Host $sb.ToString()
        return
    }
    for ($i = 0; $i -lt $Segments.Count; $i += 2) {
        $txt = [string]$Segments[$i]
        $fg = Get-AegisConsoleColor ([string]$Segments[$i + 1])
        $last = ($i + 2 -ge $Segments.Count)
        if ($fg) {
            Write-Host $txt -ForegroundColor $fg -NoNewline:(-not $last)
        } else {
            Write-Host $txt -NoNewline:(-not $last)
        }
    }
}

function Get-AegisConsoleWidth {
    try {
        if ([Console]::IsOutputRedirected) { return 240 }
        $w = [Console]::WindowWidth
        if ($w -ge 40) { return $w }
    } catch {
    }
    return 120
}

function Split-AegisText {
    # Word-wraps text to the given width (hard-splits words longer than the width).
    param([string]$Text, [int]$Width)
    if ($Width -lt 10) { $Width = 10 }
    $lines = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrEmpty($Text)) { [void]$lines.Add(''); return @($lines.ToArray()) }
    $current = ''
    foreach ($word in ($Text -split ' ')) {
        $w = $word
        while ($w.Length -gt $Width) {
            if ($current.Length -gt 0) { [void]$lines.Add($current); $current = '' }
            [void]$lines.Add($w.Substring(0, $Width))
            $w = $w.Substring($Width)
        }
        if ($current.Length -eq 0) {
            $current = $w
        } elseif (($current.Length + 1 + $w.Length) -le $Width) {
            $current = "$current $w"
        } else {
            [void]$lines.Add($current)
            $current = $w
        }
    }
    if ($current.Length -gt 0 -or $lines.Count -eq 0) { [void]$lines.Add($current) }
    return @($lines.ToArray())
}

function Limit-AegisText {
    param([string]$Text, [int]$Max)
    if ($Max -lt 2 -or $Text.Length -le $Max) { return $Text }
    return $Text.Substring(0, $Max - 1).TrimEnd() + [char]0x2026
}

# ---- Verdict (summary after diagnostics) ------------------------------------

function Reset-AegisVerdict {
    $script:AegisTally = @{ ok = 0; warn = 0; err = 0 }
    $script:AegisAdvice.Clear()
    $script:AegisTallyOn = $true
}

function Add-AegisAdvice {
    param(
        [string]$ProblemRu, [string]$ProblemEn,
        [string]$ActionRu, [string]$ActionEn,
        [ValidateSet('warn', 'err')][string]$Severity = 'warn'
    )
    if (-not $script:AegisTallyOn) { return }
    $problem = Select-Text $ProblemRu $ProblemEn
    foreach ($a in $script:AegisAdvice) {
        if ($a.Problem -eq $problem) { return }
    }
    [void]$script:AegisAdvice.Add([PSCustomObject]@{
        Problem  = $problem
        Action   = (Select-Text $ActionRu $ActionEn)
        Severity = $Severity
    })
}

function Write-AegisVerdict {
    $t = $script:AegisTally
    $script:AegisTallyOn = $false
    Write-AegisSection (Select-Text 'Итог' 'Summary')
    if ($t.err -eq 0 -and $t.warn -eq 0) {
        Write-AegisSegments @(("  " + (Get-AegisGlyph 'ok') + ' '), 'ok', (Select-Text "Все проверки пройдены ($($t.ok))" "All checks passed ($($t.ok))"), 'bold')
        return
    }
    if ($t.err -eq 0) {
        $head = Select-Text "Замечаний: $($t.warn) · пройдено: $($t.ok)" "Warnings: $($t.warn) · passed: $($t.ok)"
        Write-AegisSegments @(("  " + (Get-AegisGlyph 'warn') + ' '), 'warn', $head, 'bold')
    } else {
        $head = Select-Text "Проблем: $($t.err) · замечаний: $($t.warn) · пройдено: $($t.ok)" "Problems: $($t.err) · warnings: $($t.warn) · passed: $($t.ok)"
        Write-AegisSegments @(("  " + (Get-AegisGlyph 'err') + ' '), 'err', $head, 'bold')
    }
    $width = (Get-AegisConsoleWidth) - 10
    $n = 0
    foreach ($a in ($script:AegisAdvice | Sort-Object @{ Expression = { if ($_.Severity -eq 'err') { 0 } else { 1 } } })) {
        $n++
        Write-Host ''
        $num = ('    {0}. ' -f $n)
        $pLines = @(Split-AegisText $a.Problem $width)
        Write-AegisSegments @($num, 'muted', $pLines[0], $a.Severity)
        for ($i = 1; $i -lt $pLines.Count; $i++) { Write-AegisLine ((' ' * $num.Length) + $pLines[$i]) $a.Severity }
        $aLines = @(Split-AegisText $a.Action ($width - 2))
        Write-AegisSegments @(((' ' * $num.Length) + (Get-AegisGlyph 'arrow') + ' '), 'accent', $aLines[0], 'default')
        for ($i = 1; $i -lt $aLines.Count; $i++) { Write-AegisLine ((' ' * ($num.Length + 2)) + $aLines[$i]) }
    }
}

# ---- Building blocks --------------------------------------------------------

function Write-AegisBadge {
    param(
        [ValidateSet('ok', 'warn', 'err', 'info', 'muted', 'active')]
        [string]$Status,
        [string]$Label,
        [string]$Detail = ''
    )
    if ($script:AegisTallyOn -and $Status -in @('ok', 'warn', 'err')) {
        $script:AegisTally[$Status] = [int]$script:AegisTally[$Status] + 1
    }
    $icon = Get-AegisGlyph $Status
    $iconStyle = if ($Status -eq 'active') { 'accent' } else { $Status }
    $detailStyle = switch ($Status) { 'warn' { 'warn' } 'err' { 'err' } 'muted' { 'muted' } default { 'default' } }

    # Always keep at least two spaces between the label and the detail text, even for long labels
    $paddedLabel = if ($Label.Length -lt $script:AegisLabelWidth) { $Label.PadRight($script:AegisLabelWidth) } else { $Label + ' ' }
    $indent = 4 + $paddedLabel.Length + 1
    $avail = [Math]::Max(24, (Get-AegisConsoleWidth) - $indent - 1)
    $lines = @(Split-AegisText $Detail $avail)

    Write-AegisSegments @("  $icon ", $iconStyle, "$paddedLabel ", 'bold', $lines[0], $detailStyle)
    for ($i = 1; $i -lt $lines.Count; $i++) {
        Write-AegisSegments @((' ' * $indent), 'default', $lines[$i], $detailStyle)
    }
}

function Write-AegisNote {
    # Muted informational line with a glyph, e.g. "  ℹ text" (wrapped with indent).
    param([string]$Text, [string]$Role = 'info', [string]$Style = 'muted')
    $avail = [Math]::Max(24, (Get-AegisConsoleWidth) - 6)
    $lines = @(Split-AegisText $Text $avail)
    $roleStyle = if ($Role -eq 'warn') { 'warn' } elseif ($Role -eq 'ok') { 'ok' } elseif ($Role -eq 'err') { 'err' } else { $Style }
    Write-AegisSegments @(("  " + (Get-AegisGlyph $Role) + ' '), $roleStyle, $lines[0], $Style)
    for ($i = 1; $i -lt $lines.Count; $i++) { Write-AegisLine ('    ' + $lines[$i]) $Style }
}

function Write-AegisDetailLine {
    # Indented muted sub-line under a badge: "      · text"
    param([string]$Text)
    Write-AegisLine ('      ' + [char]0x00B7 + ' ' + $Text) 'muted'
}

function Write-AegisStep {
    param([string]$Text)
    Write-AegisLine ('  ' + (Get-AegisGlyph 'step') + ' ' + $Text) 'muted'
}

function Write-AegisHeader {
    param([string]$Subtitle = '')
    $inner = $script:AegisBoxWidth
    $langBadge = '[' + $script:AegisLang.ToUpperInvariant() + ']'
    $titleText = 'AEGIS CLAUDE v2.0'
    $tagText = if ([string]::IsNullOrWhiteSpace($Subtitle)) {
        Select-Text 'Защита среды, сети и ID Claude' 'Runtime, Network & Identity Guard'
    } else {
        $Subtitle
    }

    $prefix = "  $titleText  " + [char]0x00B7 + '  '
    $maxTag = $inner - $prefix.Length - $langBadge.Length - 2 - 1
    $tagText = Limit-AegisText $tagText $maxTag
    $padCount = [Math]::Max(1, $inner - $prefix.Length - $tagText.Length - $langBadge.Length - 2)
    $spaces = ' ' * $padCount

    $h = [string][char]0x2500
    # Rounded corners (U+256D..U+2570) are missing from Consolas / Lucida Console in classic conhost
    # and render as '?'; square corners (U+250C/2510/2514/2518) exist in every console font.
    if ($script:AegisUnicode) {
        $cTL = [char]0x256D; $cTR = [char]0x256E; $cBL = [char]0x2570; $cBR = [char]0x256F
    } else {
        $cTL = [char]0x250C; $cTR = [char]0x2510; $cBL = [char]0x2514; $cBR = [char]0x2518
    }
    Write-Host ''
    Write-AegisLine ('  ' + $cTL + ($h * $inner) + $cTR) 'border'
    Write-AegisSegments @(
        ('  ' + [char]0x2502), 'border',
        "  $titleText", 'accentB',
        ('  ' + [char]0x00B7 + '  '), 'muted',
        $tagText, 'bold',
        $spaces, 'default',
        "$langBadge  ", 'muted',
        ([string][char]0x2502), 'border'
    )
    Write-AegisLine ('  ' + $cBL + ($h * $inner) + $cBR) 'border'
}

function Write-AegisSection {
    param([string]$Title)
    Write-Host ''
    $bar = ([string][char]0x2500) * [Math]::Max(4, $script:AegisBoxWidth - 2 - $Title.Length)
    Write-AegisSegments @('  ', 'default', $Title, 'accentB', ' ', 'default', $bar, 'border')
}

function Write-AegisRule {
    Write-AegisLine ('  ' + (([string][char]0x2500) * $script:AegisBoxWidth)) 'border'
}

# ---- Human-readable statuses ------------------------------------------------

function Get-AegisLeakText {
    param([ValidateSet('ipv6', 'udp', 'dns')][string]$Kind, [string]$Status)
    switch ($Kind) {
        'ipv6' {
            switch ($Status) {
                'not_available'          { return (Select-Text 'отключён' 'off') }
                'same_as_https'          { return (Select-Text 'через VPN' 'via VPN') }
                'same_country_dualstack' { return (Select-Text 'тот же регион' 'same region') }
                default                  { return (Select-Text 'УТЕЧКА' 'LEAK') }
            }
        }
        'udp' {
            switch ($Status) {
                'not_available' { return (Select-Text 'закрыт' 'blocked') }
                'same_as_https' { return (Select-Text 'через VPN' 'via VPN') }
                default         { return (Select-Text 'в обход прокси' 'bypasses proxy') }
            }
        }
        'dns' {
            switch ($Status) {
                'same_country'                  { return (Select-Text 'совпадает' 'matches') }
                'country_mismatch'              { return (Select-Text 'УТЕЧКА' 'LEAK') }
                'different_country_non_blocked' { return (Select-Text 'глобальный' 'global') }
                'observed'                      { return (Select-Text 'проверен' 'verified') }
                default                         { return (Select-Text 'н/д' 'n/a') }
            }
        }
    }
    return $Status
}

function Get-AegisInstallKindText {
    param([string]$Kind)
    switch ($Kind) {
        'squirrel'     { return (Select-Text 'классическая версия Anthropic' 'classic Anthropic build') }
        'squirrel_app' { return (Select-Text 'классическая версия Anthropic' 'classic Anthropic build') }
        'msix_blocked' { return 'Microsoft Store' }
        'msix_exe'     { return 'Microsoft Store' }
        'msix_shell'   { return 'Microsoft Store' }
        default        { return $Kind }
    }
}

function Get-AegisBackupReasonText {
    param([string]$Reason)
    switch ($Reason) {
        'runtime-guard' { return (Select-Text 'Защита среды' 'Runtime Guard') }
        'repair'        { return (Select-Text 'Исправление настроек' 'Config repair') }
        default         { return $Reason }
    }
}

function Format-AegisLocalTime {
    param([string]$IsoUtc)
    if ([string]::IsNullOrWhiteSpace($IsoUtc)) { return '—' }
    try {
        $dt = [DateTime]::Parse($IsoUtc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal -bor [Globalization.DateTimeStyles]::AssumeUniversal)
        $local = $dt.ToLocalTime()
        if ($script:AegisLang -eq 'en') { return $local.ToString('yyyy-MM-dd HH:mm', [Globalization.CultureInfo]::InvariantCulture) }
        return $local.ToString('dd.MM.yyyy HH:mm', [Globalization.CultureInfo]::InvariantCulture)
    } catch {
        return $IsoUtc
    }
}

function Format-AegisCount {
    # Russian plural forms: 1 файл, 2 файла, 5 файлов
    param([int]$N, [string]$One, [string]$Few, [string]$Many, [string]$EnOne, [string]$EnMany)
    if ($script:AegisLang -eq 'en') {
        if ($N -eq 1) { return "$N $EnOne" }
        return "$N $EnMany"
    }
    $m10 = $N % 10; $m100 = $N % 100
    if ($m10 -eq 1 -and $m100 -ne 11) { return "$N $One" }
    if ($m10 -ge 2 -and $m10 -le 4 -and ($m100 -lt 12 -or $m100 -gt 14)) { return "$N $Few" }
    return "$N $Many"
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

# ---- Input ------------------------------------------------------------------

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

function Write-AegisMenuBlock {
    param([array]$Items, [int]$Selected)
    $width = Get-AegisConsoleWidth
    $clearTo = [Math]::Max(1, $width - 1)
    $esc = [char]27

    $emit = {
        param([object[]]$Segs, [int]$VisibleLen)
        if ($script:AegisVTEnabled) {
            $sb = New-Object System.Text.StringBuilder
            for ($k = 0; $k -lt $Segs.Count; $k += 2) {
                [void]$sb.Append((Format-Ansi -Text ([string]$Segs[$k]) -Style ([string]$Segs[$k + 1])))
            }
            [void]$sb.Append("$esc[K")
            Write-Host $sb.ToString()
        } else {
            $padding = ' ' * [Math]::Max(0, $clearTo - $VisibleLen)
            $all = New-Object System.Collections.Generic.List[object]
            foreach ($s in $Segs) { [void]$all.Add($s) }
            [void]$all.Add($padding); [void]$all.Add('default')
            Write-AegisSegments $all.ToArray()
        }
    }

    $rule = '  ' + (([string][char]0x2500) * $script:AegisBoxWidth)
    & $emit @($rule, 'border') $rule.Length

    $rowWidth = $script:AegisBoxWidth
    for ($i = 0; $i -lt $Items.Count; $i++) {
        $item = $Items[$i]
        $isSel = ($i -eq $Selected)
        if ($isSel) {
            $text = Limit-AegisText (' ' + (Get-AegisGlyph 'pointer') + " [$($item.Key)] $($item.Label)") ([Math]::Max(20, $width - 4))
            $row = $text.PadRight([Math]::Min($rowWidth, [Math]::Max($text.Length, $width - 4)))
            if ($script:AegisVTEnabled) {
                & $emit @(' ', 'default', $row, 'select') ($row.Length + 1)
            } else {
                $padding = ' ' * [Math]::Max(0, $clearTo - $row.Length - 1)
                Write-Host ' ' -NoNewline
                Write-Host $row -NoNewline -ForegroundColor Black -BackgroundColor DarkYellow
                Write-Host $padding
            }
            $hint = if ([string]::IsNullOrWhiteSpace($item.Hint)) { '' } else { Limit-AegisText ([string]$item.Hint) ([Math]::Max(20, $width - 9)) }
            & $emit @(('      ' + $hint), 'muted') (6 + $hint.Length)
        } else {
            $text = Limit-AegisText ("    [$($item.Key)] $($item.Label)") ([Math]::Max(20, $width - 2))
            & $emit @($text, 'default') $text.Length
        }
    }

    & $emit @($rule, 'border') $rule.Length
    $footer = Select-Text `
        '  [↑/↓] Навигация  ·  [Enter] Выбрать  ·  [1–7] Быстрый выбор  ·  [L] Рус/Eng  ·  [Esc] Выход' `
        '  [↑/↓] Navigate  ·  [Enter] Select  ·  [1–7] Quick select  ·  [L] Eng/Рус  ·  [Esc] Quit'
    $footer = Limit-AegisText $footer ([Math]::Max(20, $width - 2))
    & $emit @($footer, 'muted') $footer.Length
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
        if ($ansTrim -in @('l', 'д')) { return 'lang' }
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

    $needFull = $true
    $menuTop = 0
    $lastWidth = 0
    try {
        while ($true) {
            $width = Get-AegisConsoleWidth
            if ($needFull -or $width -ne $lastWidth) {
                Clear-AegisHostProgress
                try { Clear-Host } catch { Write-Host "`n`n" }
                if ($null -ne $RenderDashboard) { & $RenderDashboard }
                Write-Host ''
                try { $menuTop = [Console]::CursorTop } catch { $menuTop = -1 }
                $lastWidth = $width
                $needFull = $false
            } elseif ($menuTop -ge 0) {
                try {
                    [Console]::SetCursorPosition(0, $menuTop)
                } catch {
                    $needFull = $true
                    continue
                }
            } else {
                $needFull = $true
                continue
            }

            Write-AegisMenuBlock -Items $Items -Selected $selected

            $keyInfo = [Console]::ReadKey($true)
            switch ($keyInfo.Key) {
                'UpArrow'   { $selected = ($selected - 1 + $Items.Count) % $Items.Count; continue }
                'DownArrow' { $selected = ($selected + 1) % $Items.Count; continue }
                'Home'      { $selected = 0; continue }
                'End'       { $selected = $Items.Count - 1; continue }
                'Enter'     { return $Items[$selected].Id }
                'Escape'    { return 'quit' }
            }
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
        while ($true) {
            $k = [Console]::ReadKey($true)
            $result = $null
            if ($k.Key -eq 'Enter') { $result = $DefaultYes }
            elseif ($k.Key -eq 'Escape') { $result = $false }
            else {
                $c = ([string]$k.KeyChar).ToLowerInvariant()
                if ($c -in @('y', '1', 'д', 'н')) { $result = $true }
                elseif ($c -in @('n', '2', 'q', 'т', 'й')) { $result = $false }
            }
            if ($null -ne $result) {
                $answer = if ($result) { Select-Text 'да' 'yes' } else { Select-Text 'нет' 'no' }
                Write-AegisLine $answer 'bold'
                return $result
            }
        }
    }
    try {
        $ans = Read-Host "  $msg $suffix"
        if ([string]::IsNullOrWhiteSpace($ans)) { return $DefaultYes }
        return ($ans.Trim().ToLowerInvariant() -in @('y', 'yes', '1', 'д', 'да'))
    } catch {
        return $false
    }
}

function Read-AegisIndex {
    # Returns a 0-based index, or -1 when canceled. Enter selects $Default.
    param([int]$Count, [int]$Default = 0)
    $max = [Math]::Min(9, $Count)
    $msg = Select-Text "Выберите копию [1–$max], Enter — последняя, Esc — отмена:" "Choose a backup [1–$max], Enter = latest, Esc = cancel:"
    if (Test-InteractiveConsole) {
        Write-Host ''
        if ($script:AegisVTEnabled) {
            Write-Host -NoNewline ('  ' + (Format-Ansi '?' 'accentB') + " $msg ")
        } else {
            Write-Host -NoNewline "  ? $msg " -ForegroundColor Yellow
        }
        while ($true) {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'Enter') { Write-AegisLine ([string]($Default + 1)) 'bold'; return $Default }
            if ($k.Key -eq 'Escape') { Write-AegisLine (Select-Text 'отмена' 'cancel') 'muted'; return -1 }
            $c = ([string]$k.KeyChar).ToLowerInvariant()
            if ($c -in @('q', 'й')) { Write-AegisLine (Select-Text 'отмена' 'cancel') 'muted'; return -1 }
            $n = 0
            if ([int]::TryParse($c, [ref]$n) -and $n -ge 1 -and $n -le $max) {
                Write-AegisLine $c 'bold'
                return ($n - 1)
            }
        }
    }
    try {
        $ans = Read-Host "  $msg"
        if ([string]::IsNullOrWhiteSpace($ans)) { return $Default }
        $n = 0
        if ([int]::TryParse($ans.Trim(), [ref]$n) -and $n -ge 1 -and $n -le $max) { return ($n - 1) }
        return -1
    } catch {
        return -1
    }
}

function Wait-AegisKey {
    param([bool]$Skip = $false)
    if ($Skip) { return }
    $msg = Select-Text '  Нажмите любую клавишу, чтобы вернуться в меню…' '  Press any key to return to the menu…'
    Write-Host ''
    if (Test-InteractiveConsole) {
        Write-AegisLine $msg 'muted'
        [void][Console]::ReadKey($true)
    } else {
        try { Read-Host $msg | Out-Null } catch {}
    }
}
