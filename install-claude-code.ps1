# Interactive installer for Claude Code on Windows.
# by royalturd - https://github.com/royalturd/claude-code-setup
#
#   1. Checks whether Claude Code is installed. If not, installs it first.
#   2. Opens a checklist TUI to pick tools, plugins, skills, projects and settings.
#   3. Installs the selected items with live spinners and a progress bar.
#
# Tools:    Git, Node.js LTS, Windows Terminal (winget; ticked when missing)
# Job-search tools: Python 3.12, Bun, MiKTeX (winget), 15 LaTeX packages,
#           pypdf + openpyxl (pip), ai-job-search portal CLIs (bun install)
#
# Plugins:  caveman, claude-hud, filetree, savvy-progress, graphify, reflexion,
#           humanizer, rust-anything (each from its own marketplace)
# Skills:   find-skills (vercel-labs/skills, via `npx skills`)
#           bibtex-tool (dnvriend/bibtex-tool, copied into ~/.claude/skills)
# Projects: ai-job-search (cloned to ~/ai-job-search)
# Skills from the claude.ai account (pdf, docx, xlsx, ...) sync after login.
#
# Run:
#   powershell -ExecutionPolicy Bypass -File .\install-claude-code.ps1
#   powershell -ExecutionPolicy Bypass -File .\install-claude-code.ps1 -All      # no TUI, install defaults
#   powershell -ExecutionPolicy Bypass -File .\install-claude-code.ps1 -DryRun   # show what would happen, change nothing
#
# -DryRun runs the TUI and shows every command and file write instead of doing it
# (JSON previews go to the log). Combine with -All to skip the TUI.
#
# TUI keys: Up/Down (or K/J) move, Space toggle, A select all, N select none,
#           Enter install, Q/Esc quit.
#
# Display: animations need a real console. Unicode glyphs are used in Windows
# Terminal and VS Code, ASCII elsewhere. Redirected output gets plain lines.

param([switch]$All, [switch]$DryRun)

$ErrorActionPreference = 'Stop'
$LogFile   = Join-Path $env:TEMP 'claude-code-setup.log'
$ClaudeDir = Join-Path $env:USERPROFILE '.claude'
$Isled     = Join-Path $env:USERPROFILE '.local\bin\isled.exe'   # change if isled lives elsewhere

try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}
[IO.File]::WriteAllText($LogFile, "claude-code-setup $(Get-Date -Format s)`r`n")

# ================================================================ display mode

$Animate = $false
try { $Animate = (-not [Console]::IsOutputRedirected) -and ([Console]::WindowWidth -gt 0) } catch {}
$Unicode = $Animate -and [bool]($env:WT_SESSION -or $env:TERM_PROGRAM)

function C([int]$code) { [string][char]$code }

if ($Unicode) {
    $G = @{
        Spin  = @(0x280B, 0x2819, 0x2839, 0x2838, 0x283C, 0x2834, 0x2826, 0x2827, 0x2807, 0x280F) | ForEach-Object { C $_ }
        Full  = C 0x2588
        Empty = C 0x2591
        Part  = @('', (C 0x258F), (C 0x258E), (C 0x258D), (C 0x258C), (C 0x258B), (C 0x258A), (C 0x2589))
        Ok    = C 0x2714
        Fail  = C 0x2718
        Skip  = C 0x2192
        Dry   = C 0x25CB
        Ptr   = C 0x276F
        On    = C 0x25C9
        Off   = C 0x25CB
        Line  = C 0x2500
        Dot   = C 0x00B7
        TL    = C 0x256D
        TR    = C 0x256E
        BL    = C 0x2570
        BR    = C 0x256F
        V     = C 0x2502
    }
} else {
    $G = @{
        Spin = @('|', '/', '-', '\'); Full = '#'; Empty = '.'; Part = @('')
        Ok = '+'; Fail = 'x'; Skip = '-'; Dry = 'o'; Ptr = '>'; On = 'x'; Off = ' '
        Line = '-'; Dot = '|'; TL = '+'; TR = '+'; BL = '+'; BR = '+'; V = '|'
    }
}

function Get-Box([bool]$on) {
    if ($Unicode) { if ($on) { $G.On } else { $G.Off } }
    else { if ($on) { '[x]' } else { '[ ]' } }
}

function Get-Width { try { [Math]::Max(40, [Console]::WindowWidth - 1) } catch { 79 } }

function Set-CursorShown([bool]$shown) { if ($Animate) { try { [Console]::CursorVisible = $shown } catch {} } }

# Writes one line built from (text, color) pairs. In animated mode the line is
# padded to the window width so it overwrites whatever was drawn there before.
function Write-Line {
    param([object[]]$Seg = @(), [string]$Bg)
    $w = Get-Width
    $used = 0
    for ($i = 0; $i -lt $Seg.Count; $i += 2) {
        $t = [string]$Seg[$i]
        if (-not $t) { continue }
        if ($Animate -and ($used + $t.Length -gt $w)) { $t = $t.Substring(0, [Math]::Max(0, $w - $used)) }
        if (-not $t) { continue }
        $p = @{ Object = $t; ForegroundColor = $Seg[$i + 1]; NoNewline = $true }
        if ($Bg) { $p.BackgroundColor = $Bg }
        Write-Host @p
        $used += $t.Length
    }
    if ($Animate -and $used -lt $w) {
        $p = @{ Object = (' ' * ($w - $used)); NoNewline = $true }
        if ($Bg) { $p.BackgroundColor = $Bg }
        Write-Host @p
    }
    Write-Host ''
}

# ================================================================ logo

$Font = @{
    'C' = @(' ###', '#   ', '#   ', '#   ', ' ###')
    'L' = @('#   ', '#   ', '#   ', '#   ', '####')
    'A' = @(' ## ', '#  #', '####', '#  #', '#  #')
    'U' = @('#  #', '#  #', '#  #', '#  #', ' ## ')
    'D' = @('### ', '#  #', '#  #', '#  #', '### ')
    'E' = @('####', '#   ', '### ', '#   ', '####')
    'O' = @(' ## ', '#  #', '#  #', '#  #', ' ## ')
    ' ' = @('  ', '  ', '  ', '  ', '  ')
}
$LogoColors = @('Magenta', 'Magenta', 'Red', 'DarkYellow', 'DarkYellow')

function Get-Logo([string]$text) {
    $rows = @('', '', '', '', '')
    foreach ($ch in $text.ToCharArray()) {
        $glyph = $Font[[string]$ch]
        for ($r = 0; $r -lt 5; $r++) { $rows[$r] += $glyph[$r] + ' ' }
    }
    $rows | ForEach-Object { $_.Replace('#', $G.Full) }
}

function Show-Logo([switch]$Anim) {
    $rows = @(Get-Logo 'CLAUDE CODE')
    $sub  = "setup for Windows  $($G.Dot)  plugins  $($G.Dot)  skills  $($G.Dot)  projects  $($G.Dot)  settings"
    $by   = 'by royalturd'
    Write-Host ''
    if (-not ($Anim -and $Animate)) {
        for ($r = 0; $r -lt 5; $r++) { Write-Line -Seg @(('  ' + $rows[$r]), $LogoColors[$r]) }
        Write-Line -Seg @(('  ' + $sub), 'DarkGray')
        Write-Line -Seg @(('  ' + $by), 'Magenta')
        Write-Host ''
        return
    }

    1..5 | ForEach-Object { Write-Host '' }
    $top = [Console]::CursorTop - 5
    $len = $rows[0].Length

    # wipe in, left to right
    $frames = 16
    for ($f = 1; $f -le $frames; $f++) {
        $cut = [int][Math]::Ceiling($len * $f / $frames)
        [Console]::SetCursorPosition(0, $top)
        for ($r = 0; $r -lt 5; $r++) { Write-Line -Seg @(('  ' + $rows[$r].Substring(0, $cut)), $LogoColors[$r]) }
        Start-Sleep -Milliseconds 15
    }

    # white shimmer sweeping across
    for ($x = -4; $x -le $len; $x += 3) {
        $a = [Math]::Max(0, [Math]::Min($len, $x))
        $b = [Math]::Max($a, [Math]::Min($len, $x + 4))
        [Console]::SetCursorPosition(0, $top)
        for ($r = 0; $r -lt 5; $r++) {
            $row = $rows[$r]
            Write-Line -Seg @(('  ' + $row.Substring(0, $a)), $LogoColors[$r], $row.Substring($a, $b - $a), 'White', $row.Substring($b), $LogoColors[$r])
        }
        Start-Sleep -Milliseconds 10
    }
    [Console]::SetCursorPosition(0, $top)
    for ($r = 0; $r -lt 5; $r++) { Write-Line -Seg @(('  ' + $rows[$r]), $LogoColors[$r]) }

    # typewriter subtitle
    Write-Host '  ' -NoNewline
    for ($i = 0; $i -lt $sub.Length; $i += 3) {
        Write-Host $sub.Substring($i, [Math]::Min(3, $sub.Length - $i)) -NoNewline -ForegroundColor DarkGray
        Start-Sleep -Milliseconds 8
    }
    Write-Host ''
    Write-Host '  ' -NoNewline
    foreach ($ch in $by.ToCharArray()) {
        Write-Host $ch -NoNewline -ForegroundColor Magenta
        Start-Sleep -Milliseconds 12
    }
    Write-Host ''
    Write-Host ''
}

# ================================================================ helpers

function Test-Cmd($name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }

function New-Result([string]$status, [string]$detail) { [pscustomobject]@{ Status = $status; Detail = $detail } }

# Starts a native command without blocking, with output captured for the log.
function Start-Proc([string]$exe, [string[]]$ArgList, [string]$WorkDir) {
    $file = (Get-Command $exe -ErrorAction Stop | Select-Object -First 1).Source
    $list = @($ArgList)
    if ($file -like '*.ps1') {
        $cmdShim = [IO.Path]::ChangeExtension($file, '.cmd')
        if (Test-Path $cmdShim) { $file = $cmdShim }
        else {
            $list = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $file) + $list
            $file = (Get-Command powershell.exe).Source
        }
    }
    $quoted = foreach ($a in $list) {
        if ($a -eq '' -or $a -match '[\s"]') { '"' + ($a -replace '"', '\"') + '"' } else { $a }
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName               = $file
    $psi.Arguments              = ($quoted -join ' ')
    $psi.UseShellExecute        = $false
    $psi.CreateNoWindow         = $true
    $psi.RedirectStandardInput  = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding  = [Text.Encoding]::UTF8
    if ($WorkDir) { $psi.WorkingDirectory = $WorkDir }
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    [pscustomobject]@{ Kind = 'proc'; P = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
}

function Complete-Proc($j, [string]$label) {
    $j.P.WaitForExit()
    $out  = $j.Out.Result + $j.Err.Result
    $code = $j.P.ExitCode
    Add-Content -Path $LogFile -Value "--- $label (exit $code)`r`n$out"
    [pscustomobject]@{ Code = $code; Output = $out }
}

function New-Delay([int]$ms) { [pscustomobject]@{ Kind = 'delay'; Until = (Get-Date).AddMilliseconds($ms) } }

function Test-WorkDone($j) {
    switch ($j.Kind) {
        'proc'  { $j.P.HasExited }
        'web'   { $j.T.IsCompleted }
        'delay' { (Get-Date) -ge $j.Until }
    }
}

# Spinner on the current line until the work finishes (used before the TUI).
function Wait-Inline($j, [string]$label) {
    if (-not $Animate) {
        while (-not (Test-WorkDone $j)) { Start-Sleep -Milliseconds 50 }
        return
    }
    Write-Host ''
    $top = [Console]::CursorTop - 1
    $f = 0
    while (-not (Test-WorkDone $j)) {
        [Console]::SetCursorPosition(0, $top)
        Write-Line -Seg @("  $($G.Spin[$f % $G.Spin.Count]) ", 'Cyan', $label, 'Gray')
        $f++
        Start-Sleep -Milliseconds 70
    }
    [Console]::SetCursorPosition(0, $top)
}

# Writes JSON as UTF-8 without BOM (Node's JSON.parse rejects a BOM).
function Write-JsonFile($path, $obj) {
    $json = $obj | ConvertTo-Json -Depth 20
    [IO.File]::WriteAllText($path, $json, (New-Object Text.UTF8Encoding $false))
}

# Merges $values into a JSON file. Backs up the file to <file>.bak first.
# Object values (enabledPlugins, hooks, ...) are merged one level deep, so
# existing entries are kept and only the given keys are overwritten.
function Merge-JsonFile($path, $values) {
    $obj = [ordered]@{}
    if (Test-Path $path) {
        Copy-Item $path "$path.bak" -Force
        $raw = Get-Content $path -Raw
        if ($raw -and $raw.Trim()) {
            $existing = $raw | ConvertFrom-Json
            foreach ($p in $existing.PSObject.Properties) { $obj[$p.Name] = $p.Value }
        }
    }
    foreach ($k in $values.Keys) {
        $new = $values[$k]
        $old = $obj[$k]
        if ($new -is [System.Collections.IDictionary] -and $old -is [System.Management.Automation.PSCustomObject]) {
            $merged = [ordered]@{}
            foreach ($p in $old.PSObject.Properties) { $merged[$p.Name] = $p.Value }
            foreach ($nk in $new.Keys) { $merged[$nk] = $new[$nk] }
            $obj[$k] = $merged
        } else {
            $obj[$k] = $new
        }
    }
    Write-JsonFile $path $obj
}

# Settings task body: merge (or, in a dry run, log the preview).
function Apply-Json($path, $values, [string]$note) {
    $keys = @($values.Keys) -join ', '
    if ($DryRun) {
        Add-Content -Path $LogFile -Value ("--- would merge into $path`r`n" + ($values | ConvertTo-Json -Depth 20))
        return New-Result 'DRY' "would set $keys"
    }
    New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
    Merge-JsonFile $path $values
    New-Result 'OK' $note
}

# Reloads PATH from the registry so tools installed by winget are found in this session.
function Update-SessionPath {
    $m = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $u = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($env:Path -split ';') + @($m -split ';') + @($u -split ';') | Where-Object { $_ } | Select-Object -Unique
    $env:Path = $parts -join ';'
}

# True when the command exists and is not a Microsoft Store stub (python.exe in WindowsApps).
function Test-RealCmd($name) {
    $c = Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1
    [bool]($c -and $c.Source -notlike '*\WindowsApps\*')
}

function Get-InstalledPlugins {
    $f = Join-Path $ClaudeDir 'plugins\installed_plugins.json'
    if (-not (Test-Path $f)) { return @() }
    try { @((Get-Content $f -Raw | ConvertFrom-Json).plugins.PSObject.Properties.Name) } catch { @() }
}

# ================================================================ menu

function Move-Cursor($items, [int]$idx, [int]$dir) {
    $n = $items.Count
    do { $idx = ($idx + $dir + $n) % $n } while ($items[$idx].Header)
    $idx
}

function Draw-Menu($items, [int]$idx) {
    $ver = ''
    if ($script:ClaudeVersion) { $ver = "  $($G.Dot)  Claude Code $($script:ClaudeVersion)" }
    $dry = ''
    if ($DryRun) { $dry = "  $($G.Dot)  DRY RUN" }
    Write-Host ''
    Write-Line -Seg @('  ', 'Gray', 'CLAUDE CODE SETUP', 'Magenta', ' by royalturd', 'DarkMagenta', $ver, 'DarkGray', $dry, 'Yellow')
    $d = $G.Dot
    Write-Line -Seg @("  Space toggle  $d  A all  $d  N none  $d  Enter install  $d  Q quit", 'DarkGray')

    for ($i = 0; $i -lt $items.Count; $i++) {
        $it = $items[$i]
        if ($it.Header) {
            $members = @($items | Where-Object { -not $_.Header -and $_.Section -eq $it.Label })
            $on      = @($members | Where-Object { $_.Selected }).Count
            $title   = " $($it.Label) "
            $count   = " $on/$($members.Count) "
            $fill    = [Math]::Max(2, 44 - $title.Length - $count.Length)
            Write-Line
            Write-Line -Seg @("  $($G.Line)$($G.Line)", 'DarkGray', $title, 'Yellow', ($G.Line * $fill), 'DarkGray', $count, 'DarkGray')
            continue
        }
        $isCur = ($i -eq $idx)
        $ptr   = ' '
        if ($isCur) { $ptr = $G.Ptr }
        $bg = $null
        if ($isCur) { $bg = 'DarkBlue' }
        $boxColor = 'DarkGray'
        if ($it.Selected) { $boxColor = 'Green' }
        $labelColor = 'DarkGray'
        if ($it.Selected) { $labelColor = 'Gray' }
        if ($isCur) { $labelColor = 'White' }
        $noteColor = 'DarkGray'
        if ($isCur) { $noteColor = 'Gray' }
        Write-Line -Bg $bg -Seg @(
            "  $ptr ", 'Cyan',
            (Get-Box $it.Selected), $boxColor,
            (' {0,-30}' -f $it.Label), $labelColor,
            $it.Note, $noteColor
        )
    }
    $sel = @($items | Where-Object { $_.Selected }).Count
    Write-Line
    Write-Line -Seg @("  $sel selected", 'DarkGray')
}

function Show-Menu($items) {
    $idx = Move-Cursor $items -1 1
    $inPlace = [Console]::WindowHeight -gt ($items.Count + 12)
    Clear-Host
    while ($true) {
        if ($inPlace) { [Console]::SetCursorPosition(0, 0) } else { Clear-Host }
        Draw-Menu $items $idx
        $key = [Console]::ReadKey($true)
        switch ($key.Key) {
            'UpArrow'   { $idx = Move-Cursor $items $idx -1 }
            'DownArrow' { $idx = Move-Cursor $items $idx 1 }
            'K'         { $idx = Move-Cursor $items $idx -1 }
            'J'         { $idx = Move-Cursor $items $idx 1 }
            'Spacebar'  { $items[$idx].Selected = -not $items[$idx].Selected }
            'A'         { $items | Where-Object { -not $_.Header } | ForEach-Object { $_.Selected = $true } }
            'N'         { $items | Where-Object { -not $_.Header } | ForEach-Object { $_.Selected = $false } }
            'Enter'     { return $true }
            'Q'         { return $false }
            'Escape'    { return $false }
        }
    }
}

# ================================================================ task runner

$script:Tasks    = New-Object System.Collections.Generic.List[object]
$script:Results  = New-Object System.Collections.Generic.List[object]
$script:LiveTop  = 0
$script:ShownPct = 0.0
$script:Cur      = 0
$script:Total    = 0
$script:RunStart = Get-Date

function Add-Task([string]$section, [string]$label, [string]$type, [hashtable]$data) {
    $o = [ordered]@{ Section = $section; Label = $label; Type = $type; DryText = ''; ArgList = @(); OkPattern = $null; WorkDir = '' }
    foreach ($k in $data.Keys) { $o[$k] = $data[$k] }
    $script:Tasks.Add([pscustomobject]$o)
}

# Keeps 3 blank lines under the log for the spinner + progress bar.
function Reserve-Live {
    $blank = ' ' * (Get-Width)
    Write-Host $blank; Write-Host $blank; Write-Host $blank
    $script:LiveTop = [Console]::CursorTop - 3
}

# Prints a permanent line above the live area.
function Emit {
    param([object[]]$Seg)
    if ($Animate) { [Console]::SetCursorPosition(0, $script:LiveTop) }
    Write-Line -Seg $Seg
    if ($Animate) { Reserve-Live }
}

function Write-Bar([double]$pct, [string]$color = 'Green') {
    $pct   = [Math]::Max(0.0, [Math]::Min(1.0, $pct))
    $w     = 30
    $cells = $pct * $w
    $full  = [int][Math]::Floor($cells)
    $part  = ''
    if ($G.Part.Count -gt 1 -and $full -lt $w) { $part = $G.Part[[int][Math]::Floor(($cells - $full) * 8)] }
    $empty = $G.Empty * ($w - $full - $part.Length)
    $el    = (Get-Date) - $script:RunStart
    Write-Line -Seg @(
        '  ', 'Gray',
        (($G.Full * $full) + $part), $color,
        $empty, 'DarkGray',
        ('  {0,3:0}%' -f ($pct * 100)), 'White',
        ('   {0}/{1}   {2:m\:ss}' -f $script:Cur, $script:Total, $el), 'DarkGray'
    )
}

function Draw-Live([string]$label, [int]$frame, [double]$elapsed) {
    if (-not $Animate) { return }
    # creep inside the current task's slice so the bar never looks stuck
    $sub    = 0.9 * (1 - [Math]::Exp(-$elapsed / 4.0))
    $target = ($script:Cur + $sub) / [Math]::Max(1, $script:Total)
    $script:ShownPct += ($target - $script:ShownPct) * 0.3
    [Console]::SetCursorPosition(0, $script:LiveTop)
    Write-Line -Seg @("  $($G.Spin[$frame % $G.Spin.Count]) ", 'Cyan', $label, 'White')
    Write-Bar $script:ShownPct
}

function Wait-Work($j, [string]$label) {
    $f  = 0
    $t0 = Get-Date
    while (-not (Test-WorkDone $j)) {
        $el = ((Get-Date) - $t0).TotalSeconds
        Draw-Live $label $f $el
        $f++
        Start-Sleep -Milliseconds 60
        if ($j.Kind -eq 'proc' -and $el -ge 600) { try { $j.P.Kill() } catch {}; break }
    }
}

function Invoke-Task($t) {
    if ($DryRun -and $t.Type -ne 'script') {
        if ($Animate) { Wait-Work (New-Delay 160) $t.Label }
        return New-Result 'DRY' $t.DryText
    }
    switch ($t.Type) {
        'proc' {
            try { $j = Start-Proc $t.Exe $t.ArgList $t.WorkDir } catch { return New-Result 'FAIL' "$($t.Exe) not found" }
            Wait-Work $j $t.Label
            $r = Complete-Proc $j $t.DryText
            if ($r.Code -eq 0) { return New-Result 'OK' '' }
            if ($t.OkPattern -and $r.Output -match $t.OkPattern) { return New-Result 'OK' 'already done' }
            $last = @($r.Output -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -Last 1
            return New-Result 'FAIL' "exit $($r.Code): $last"
        }
        'web' {
            try {
                New-Item -ItemType Directory -Force -Path (Split-Path $t.Out) | Out-Null
                $wc = New-Object System.Net.WebClient
                $j  = [pscustomobject]@{ Kind = 'web'; T = $wc.DownloadFileTaskAsync($t.Url, $t.Out) }
            } catch { return New-Result 'FAIL' "$_" }
            Wait-Work $j $t.Label
            if ($j.T.IsFaulted) {
                $msg = $j.T.Exception.InnerException.Message
                Add-Content -Path $LogFile -Value "--- download $($t.Url)`r`n$msg"
                return New-Result 'FAIL' $msg
            }
            return New-Result 'OK' ''
        }
        'script' {
            if ($Animate) { Wait-Work (New-Delay 200) $t.Label }
            try { return (& $t.Block) } catch { return New-Result 'FAIL' "$_" }
        }
    }
}

function Invoke-Tasks {
    $script:Total    = $script:Tasks.Count
    $script:Cur      = 0
    $script:ShownPct = 0.0
    $script:RunStart = Get-Date
    if ($Animate) { Reserve-Live }

    $section = $null
    foreach ($t in $script:Tasks) {
        if ($t.Section -ne $section) {
            $section = $t.Section
            Emit -Seg @("  $($G.Line)$($G.Line) ", 'DarkGray', $section, 'Yellow')
        }
        $r = Invoke-Task $t
        $script:Results.Add([pscustomobject]@{ Label = $t.Label; Status = $r.Status; Detail = $r.Detail })
        $script:Cur++

        $icon = $G.Ok; $color = 'Green'
        switch ($r.Status) {
            'FAIL' { $icon = $G.Fail; $color = 'Red' }
            'SKIP' { $icon = $G.Skip; $color = 'DarkGray' }
            'DRY'  { $icon = $G.Dry;  $color = 'Yellow' }
        }
        $detail = ''
        if ($r.Detail) { $detail = "  $($r.Detail)" }
        Emit -Seg @("    $icon ", $color, $t.Label, 'Gray', $detail, 'DarkGray')
    }

    if ($Animate) {
        $failed   = @($script:Results | Where-Object { $_.Status -eq 'FAIL' }).Count
        $barColor = 'Green'
        if ($failed) { $barColor = 'Yellow' }
        for ($k = 0; $k -lt 14; $k++) {
            $script:ShownPct += (1.0 - $script:ShownPct) * 0.35
            [Console]::SetCursorPosition(0, $script:LiveTop)
            Write-Line -Seg @("  $($G.Spin[$k % $G.Spin.Count]) ", 'Cyan', 'Finishing...', 'White')
            Write-Bar $script:ShownPct $barColor
            Start-Sleep -Milliseconds 25
        }
        [Console]::SetCursorPosition(0, $script:LiveTop)
        Write-Line
        Write-Bar 1.0 $barColor
    }
}

function Show-Summary {
    $ok   = @($script:Results | Where-Object { $_.Status -eq 'OK' }).Count
    $fail = @($script:Results | Where-Object { $_.Status -eq 'FAIL' }).Count
    $skip = @($script:Results | Where-Object { $_.Status -eq 'SKIP' }).Count
    $dry  = @($script:Results | Where-Object { $_.Status -eq 'DRY' }).Count
    $el   = (Get-Date) - $script:RunStart

    $rows = New-Object System.Collections.Generic.List[object]
    if ($DryRun) {
        $rows.Add(@(" $($G.Dry) $dry actions would run. Nothing was changed.", 'Yellow'))
        $rows.Add(@(' Run again without -DryRun to install.', 'Gray'))
        $rows.Add(@(" JSON previews: $LogFile", 'DarkGray'))
    } else {
        $color = 'Green'
        if ($fail) { $color = 'Yellow' }
        $rows.Add(@((" {0} {1} done    {2} {3} failed    {4} {5} skipped" -f $G.Ok, $ok, $G.Fail, $fail, $G.Skip, $skip), $color))
        if ($fail) { $rows.Add(@(" Log: $LogFile", 'Yellow')) }
    }
    $rows.Add(@((' Time: {0:m\:ss}' -f $el), 'DarkGray'))

    $inner = 46
    foreach ($r in $rows) { $inner = [Math]::Max($inner, $r[0].Length + 2) }
    Write-Host ''
    Write-Host ("  $($G.TL)" + ($G.Line * $inner) + $G.TR) -ForegroundColor Magenta
    foreach ($r in $rows) {
        Write-Host "  $($G.V)" -NoNewline -ForegroundColor Magenta
        Write-Host $r[0].PadRight($inner) -NoNewline -ForegroundColor $r[1]
        Write-Host $G.V -ForegroundColor Magenta
    }
    Write-Host ("  $($G.BL)" + ($G.Line * $inner) + $G.BR) -ForegroundColor Magenta
}

# ================================================================ main

try {
    if ($Animate) { Clear-Host }
    Set-CursorShown $false
    Show-Logo -Anim

    # ------------------------------------------------ 1. Claude Code
    if (Test-Cmd 'claude') {
        $j = Start-Proc 'claude' @('--version')
        Wait-Inline $j 'Checking for Claude Code...'
        $r = Complete-Proc $j 'claude --version'
        $script:ClaudeVersion = @($r.Output -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -First 1
        if ($script:ClaudeVersion) { $script:ClaudeVersion = $script:ClaudeVersion.Trim() }
        Write-Line -Seg @("  $($G.Ok) ", 'Green', 'Claude Code is installed', 'Gray', "  $($script:ClaudeVersion)", 'DarkGray')
    } elseif ($DryRun) {
        Write-Line -Seg @("  $($G.Fail) ", 'Red', 'Claude Code not found', 'Gray')
        Write-Line -Seg @("  $($G.Dry) ", 'Yellow', 'would run: irm https://claude.ai/install.ps1 | iex', 'Gray')
    } else {
        Write-Line -Seg @('  ! ', 'Yellow', 'Claude Code not found. Installing it first...', 'Yellow')
        Set-CursorShown $true
        Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression
        Set-CursorShown $false

        # Make claude available in this session
        $localBin = Join-Path $env:USERPROFILE '.local\bin'
        if ((Test-Path $localBin) -and ($env:Path -notlike "*$localBin*")) {
            $env:Path = "$localBin;$env:Path"
        }
        if (-not (Test-Cmd 'claude')) {
            throw 'claude not found on PATH after install. Open a new terminal and re-run this script.'
        }
        $r = Complete-Proc (Start-Proc 'claude' @('--version')) 'claude --version'
        $script:ClaudeVersion = @($r.Output -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -First 1
        Write-Line -Seg @("  $($G.Ok) ", 'Green', 'Claude Code installed', 'Gray', "  $($script:ClaudeVersion)", 'DarkGray')
    }
    if ($Animate) { Start-Sleep -Milliseconds 400 }

    # ------------------------------------------------ 2. Choose items
    $installed = Get-InstalledPlugins
    $hasNpx    = Test-Cmd 'npx'
    $hasIsled  = Test-Path $Isled
    $jobDir    = Join-Path $env:USERPROFILE 'ai-job-search'
    $hasWinget = Test-Cmd 'winget'
    $hasGit    = Test-Cmd 'git'
    $hasPython = (Test-RealCmd 'python') -or (Test-RealCmd 'py')
    $hasBun    = Test-Cmd 'bun'
    $hasTex    = (Test-Cmd 'lualatex') -and (Test-Cmd 'xelatex')
    $pipOk     = $false
    if ($hasPython) {
        $pyExe = 'py'
        if (Test-RealCmd 'python') { $pyExe = 'python' }   # same interpreter ai-job-search calls
        $pipOk = (Complete-Proc (Start-Proc $pyExe @('-c', 'import pypdf, openpyxl')) 'check pypdf/openpyxl').Code -eq 0
    }

    $items = New-Object System.Collections.Generic.List[object]
    $script:CurSection = ''
    function Add-Header($label) {
        $script:CurSection = $label
        $items.Add([pscustomobject]@{ Header = $true; Label = $label; Selected = $false; Section = $label })
    }
    function Add-Item($kind, $id, $label, $note, [bool]$selected, $extra) {
        $o = [ordered]@{ Header = $false; Section = $script:CurSection; Kind = $kind; Id = $id; Label = $label; Note = $note; Selected = $selected }
        if ($extra) { foreach ($k in $extra.Keys) { $o[$k] = $extra[$k] } }
        $items.Add([pscustomobject]$o)
    }

    $pluginDefs = @(
        @('caveman@caveman',                   'caveman',                 'JuliusBrussee/caveman',            'terse replies'),
        @('claude-hud@claude-hud',             'claude-hud',              'jarrodwatts/claude-hud',           'status line HUD'),
        @('filetree@claude-code-filetree',     'claude-code-filetree',    'data-goblin/claude-code-filetree', 'file tree'),
        @('savvy-progress@claude-kit',         'claude-kit',              'JohnnyVizz/claude-kit',            'progress tools'),
        @('graphify@dead-claude-skills',       'dead-claude-skills',      'deadmade/dead-claude-skills',      'knowledge graph'),
        @('reflexion@context-engineering-kit', 'context-engineering-kit', 'NeoLabHQ/context-engineering-kit', 'reflect / critique'),
        @('humanizer@humanizer',               'humanizer',               'blader/humanizer',                 'de-AI prose'),
        @('rust-anything@rust-anything',       'rust-anything',           'erkamyaman/rust-anything',         'port code to Rust')
    )

    function Add-Winget($id, $label, $wingetId, [bool]$has, $note) {
        if ($has) { $note += ' (installed)' }
        elseif (-not $hasWinget) { $note += ' - winget not found' }
        Add-Item 'tool-winget' $id $label $note (-not $has) @{ Winget = $wingetId }
    }

    Add-Header 'Tools'
    Add-Winget 'git'  'Git'              'Git.Git'                   $hasGit           'clones ai-job-search'
    Add-Winget 'node' 'Node.js LTS'      'OpenJS.NodeJS.LTS'         $hasNpx           'npx, for find-skills'
    Add-Winget 'wt'   'Windows Terminal' 'Microsoft.WindowsTerminal' (Test-Cmd 'wt')   'Unicode glyphs in this TUI'

    Add-Header 'Plugins'
    foreach ($d in $pluginDefs) {
        $note = $d[3]
        if ($installed -contains $d[0]) { $note += ' (installed)' }
        Add-Item 'plugin' $d[0] ($d[0] -split '@')[0] $note $true @{ Marketplace = $d[1]; Repo = $d[2] }
    }

    Add-Header 'Skills'
    $npxNote = 'via npx'
    if (-not $hasNpx) { $npxNote = 'needs Node.js (tick it under Tools)' }
    Add-Item 'skill-npx' 'find-skills' 'find-skills' $npxNote ($hasNpx -or $hasWinget) $null
    Add-Item 'skill-raw' 'bibtex-tool' 'bibtex-tool' 'dnvriend/bibtex-tool' $true `
        @{ Url = 'https://raw.githubusercontent.com/dnvriend/bibtex-tool/main/plugins/bibtex-tool/skills/bibtex-tool/SKILL.md' }

    Add-Header 'Projects'
    $jobNote = "clone to $jobDir"
    if (Test-Path $jobDir) { $jobNote = "already at $jobDir" }
    Add-Item 'project' 'ai-job-search' 'ai-job-search' $jobNote (-not (Test-Path $jobDir)) `
        @{ Url = 'https://github.com/ai-job-search-dev/ai-job-search.git'; Dir = $jobDir }

    Add-Header 'Job-search tools'
    Add-Winget 'python' 'Python 3.12' 'Python.Python.3.12' $hasPython 'ai-job-search tools/'
    Add-Winget 'bun'    'Bun'         'Oven-sh.Bun'        $hasBun    'job portal CLIs'
    Add-Winget 'miktex' 'MiKTeX'      'MiKTeX.MiKTeX'      $hasTex    'lualatex + xelatex for CVs'
    Add-Item 'tool-latex'   'latex'   'LaTeX packages'   'moderncv, fontawesome5, ... (15) + auto-install' (-not $hasTex) $null
    $pipNote = 'pdf ATS check, salary import'
    if ($pipOk) { $pipNote += ' (installed)' }
    Add-Item 'tool-pip'     'pip'     'pypdf + openpyxl' $pipNote (-not $pipOk) $null
    Add-Item 'tool-portals' 'portals' 'Portal CLIs'      'bun install in ai-job-search' (-not (Test-Path $jobDir)) $null

    Add-Header 'Settings'
    $isledNote = 'isled found'
    if (-not $hasIsled) { $isledNote = "isled NOT found at $Isled" }
    Add-Item 'settings-base'  'base'  'Theme + notifications'      'dark theme, input/agent notifications' $true $null
    Add-Item 'settings-hooks' 'hooks' 'isled hooks'                $isledNote $hasIsled $null
    Add-Item 'settings-local' 'local' 'Allow WebFetch from GitHub' 'raw.githubusercontent.com' $true $null
    Add-Item 'settings-lock'  'lock'  'skills CLI defaults'        '~/.agents/.skill-lock.json' $true $null
    $items = $items.ToArray()

    $interactive = (-not $All) -and $Animate -and (-not [Console]::IsInputRedirected)
    if ($interactive) {
        if (-not (Show-Menu $items)) {
            Clear-Host
            Write-Host ''
            Write-Line -Seg @('  Cancelled. Nothing was installed.', 'Yellow')
            Write-Host ''
            return
        }
        Clear-Host
        Show-Logo
    } else {
        Write-Line -Seg @("  $($G.Skip) ", 'Cyan', 'Non-interactive run: installing the default selection', 'Gray')
        Write-Host ''
    }

    $chosen = @($items | Where-Object { -not $_.Header -and $_.Selected })
    if ($chosen.Count -eq 0) {
        Write-Line -Seg @('  Nothing selected.', 'Yellow')
        return
    }
    $plugins  = @($chosen | Where-Object { $_.Kind -eq 'plugin' })
    $projects = @($chosen | Where-Object { $_.Kind -eq 'project' })
    function Test-Chosen($kind) { [bool]($chosen | Where-Object { $_.Kind -eq $kind }) }
    function Test-ChosenId($id) { [bool]($chosen | Where-Object { $_.Id -eq $id }) }

    # ------------------------------------------------ 3. Build the task list

    # Tools first: later steps need git, npx, python, bun and LaTeX.
    $wingetItems = @($chosen | Where-Object { $_.Kind -eq 'tool-winget' })
    foreach ($w in $wingetItems) {
        $wArgs = @('install', '--id', $w.Winget, '-e', '--silent', '--accept-source-agreements', '--accept-package-agreements')
        $section = 'Tools'
        if ($w.Section -eq 'Job-search tools') { $section = 'Job-search tools' }
        Add-Task $section $w.Label 'proc' @{
            Exe = 'winget'; ArgList = $wArgs; OkPattern = 'already installed|No available upgrade|No newer package'
            DryText = ('winget ' + ($wArgs -join ' '))
        }
    }
    if ($wingetItems.Count -gt 0) {
        Add-Task 'Tools' 'Reload PATH' 'script' @{
            Block = {
                if ($DryRun) { return New-Result 'DRY' 'would reload PATH from the registry' }
                Update-SessionPath
                New-Result 'OK' ''
            }
        }
    }
    # Prefer `python` on PATH (what ai-job-search calls); fall back to the py launcher,
    # which a fresh winget Python install provides even when it is not on PATH.
    $pyCmd = 'py'
    if (Test-RealCmd 'python') { $pyCmd = 'python' }

    if ($plugins.Count -gt 0) {
        $repos = @('anthropics/claude-plugins-official') + @($plugins | ForEach-Object { $_.Repo }) | Select-Object -Unique
        foreach ($r in $repos) {
            Add-Task 'Marketplaces' $r 'proc' @{
                Exe = 'claude'; ArgList = @('plugin', 'marketplace', 'add', $r); OkPattern = 'already'
                DryText = "claude plugin marketplace add $r"
            }
        }
        foreach ($p in $plugins) {
            Add-Task 'Plugins' $p.Id 'proc' @{
                Exe = 'claude'; ArgList = @('plugin', 'install', $p.Id, '--scope', 'user'); OkPattern = 'already'
                DryText = "claude plugin install $($p.Id) --scope user"
            }
        }
    }

    if (Test-Chosen 'skill-npx') {
        if ($hasNpx -or (Test-ChosenId 'node')) {
            $npxArgs = @('-y', 'skills', 'add', 'vercel-labs/skills', '--skill', 'find-skills', '-g', '-a', 'claude-code', '-y')
            Add-Task 'Skills' 'find-skills' 'proc' @{ Exe = 'npx'; ArgList = $npxArgs; DryText = ('npx ' + ($npxArgs -join ' ')) }
        } else {
            Add-Task 'Skills' 'find-skills' 'script' @{
                Block = { New-Result 'FAIL' 'npx not found; install Node.js, then: npx skills add vercel-labs/skills --skill find-skills -g -a claude-code' }
            }
        }
    }
    foreach ($s in @($chosen | Where-Object { $_.Kind -eq 'skill-raw' })) {
        $out = Join-Path $ClaudeDir "skills\$($s.Id)\SKILL.md"
        Add-Task 'Skills' $s.Id 'web' @{ Url = $s.Url; Out = $out; DryText = "download -> $out" }
    }

    foreach ($pr in $projects) {
        if (Test-Path $pr.Dir) {
            Add-Task 'Projects' $pr.Id 'script' @{ Block = [scriptblock]::Create("New-Result 'SKIP' 'already at $($pr.Dir)'") }
        } elseif (-not $hasGit -and -not (Test-ChosenId 'git')) {
            Add-Task 'Projects' $pr.Id 'script' @{ Block = { New-Result 'FAIL' 'git not found; install Git for Windows and re-run' } }
        } else {
            Add-Task 'Projects' $pr.Id 'proc' @{
                Exe = 'git'; ArgList = @('clone', $pr.Url, $pr.Dir)
                DryText = "git clone $($pr.Url) $($pr.Dir)"
            }
        }
    }

    # Job-search tools that depend on the winget installs and the clone above
    if (Test-Chosen 'tool-latex') {
        Add-Task 'Job-search tools' 'MiKTeX auto-install' 'proc' @{
            Exe = 'initexmf'; ArgList = @('--set-config-value=[MPM]AutoInstall=1')
            DryText = 'initexmf --set-config-value=[MPM]AutoInstall=1'
        }
        $texPkgs = 'moderncv', 'fontawesome5', 'fontawesome6', 'academicons', 'import', 'luatexbase', 'pgf',
                   'titlesec', 'textpos', 'xltxtra', 'xunicode', 'cite', 'realscripts', 'needspace', 'setspace'
        foreach ($pkg in $texPkgs) {
            Add-Task 'Job-search tools' "LaTeX $pkg" 'proc' @{
                Exe = 'miktex'; ArgList = @('packages', 'install', $pkg); OkPattern = 'already installed'
                DryText = "miktex packages install $pkg"
            }
        }
    }
    if (Test-Chosen 'tool-pip') {
        $pipArgs = @('-m', 'pip', 'install', '--user', 'pypdf', 'openpyxl')
        if ($pyCmd -eq 'py') { $pipArgs = @('-3') + $pipArgs }
        Add-Task 'Job-search tools' 'pypdf + openpyxl' 'proc' @{
            Exe = $pyCmd; ArgList = $pipArgs; DryText = ("$pyCmd " + ($pipArgs -join ' '))
        }
    }
    if (Test-Chosen 'tool-portals') {
        if ((Test-Path $jobDir) -or (Test-ChosenId 'ai-job-search')) {
            $portalArgs = @('tools\install_portal_clis.py')
            if ($pyCmd -eq 'py') { $portalArgs = @('-3') + $portalArgs }
            Add-Task 'Job-search tools' 'Portal CLIs' 'proc' @{
                Exe = $pyCmd; ArgList = $portalArgs; WorkDir = $jobDir
                DryText = "cd $jobDir; $pyCmd $($portalArgs -join ' ')"
            }
        } else {
            Add-Task 'Job-search tools' 'Portal CLIs' 'script' @{ Block = { New-Result 'FAIL' 'ai-job-search is not cloned; tick it under Projects' } }
        }
    }

    $settings = [ordered]@{}
    if (Test-Chosen 'settings-base') {
        $settings['theme']                   = 'dark'
        $settings['inputNeededNotifEnabled'] = $true
        $settings['agentPushNotifEnabled']   = $true
    }
    if (Test-Chosen 'settings-hooks') {
        $hookCmd = "`"$Isled`" --agent-hook claude"
        $settings['hooks'] = [ordered]@{
            PermissionRequest = @(@{ hooks = @(@{ type = 'command'; command = $hookCmd; timeout = 600 }) })
            Notification      = @(@{ hooks = @(@{ type = 'command'; command = $hookCmd }) })
            Stop              = @(@{ hooks = @(@{ type = 'command'; command = $hookCmd }) })
        }
    }
    if ($plugins.Count -gt 0) {
        $enabled = [ordered]@{}
        $known   = [ordered]@{}
        foreach ($p in $plugins) {
            $enabled[$p.Id] = $true
            $known[$p.Marketplace] = @{ source = @{ source = 'github'; repo = $p.Repo } }
        }
        $settings['enabledPlugins']         = $enabled
        $settings['extraKnownMarketplaces'] = $known
    }

    if ($settings.Count -gt 0) {
        $hooksNote = ''
        if ((Test-Chosen 'settings-hooks') -and -not $hasIsled) { $hooksNote = 'isled missing: hooks will fail until it is installed' }
        $script:HooksNote = $hooksNote
        Add-Task 'Settings' 'settings.json' 'script' @{
            Block = { Apply-Json (Join-Path $ClaudeDir 'settings.json') $settings $script:HooksNote }
        }
    }

    if (Test-Chosen 'settings-local') {
        Add-Task 'Settings' 'settings.local.json' 'script' @{
            Block = {
                $localPath = Join-Path $ClaudeDir 'settings.local.json'
                $rule  = 'WebFetch(domain:raw.githubusercontent.com)'
                $allow = @()
                $perms = [ordered]@{}
                if (Test-Path $localPath) {
                    $cur = Get-Content $localPath -Raw | ConvertFrom-Json
                    if ($cur.permissions) {
                        foreach ($p in $cur.permissions.PSObject.Properties) { $perms[$p.Name] = $p.Value }
                        if ($cur.permissions.allow) { $allow = @($cur.permissions.allow) }
                    }
                }
                if ($allow -notcontains $rule) { $allow += $rule }
                $perms['allow'] = $allow
                Apply-Json $localPath @{ permissions = $perms } ''
            }
        }
    }

    if (Test-Chosen 'settings-lock') {
        Add-Task 'Settings' '.skill-lock.json' 'script' @{
            Block = {
                $lockPath   = Join-Path $env:USERPROFILE '.agents\.skill-lock.json'
                $lockValues = [ordered]@{
                    dismissed          = @{ findSkillsPrompt = $true }
                    lastSelectedAgents = @(
                        'amp', 'antigravity', 'cline', 'codex', 'cursor', 'deepagents', 'firebender',
                        'gemini-cli', 'github-copilot', 'kimi-cli', 'opencode', 'warp', 'claude-code'
                    )
                }
                if (-not (Test-Path $lockPath)) {
                    $lockValues['version'] = 3
                    $lockValues['skills']  = @{}
                }
                Apply-Json $lockPath $lockValues ''
            }
        }
    }

    # ------------------------------------------------ 4. Run
    $verb = 'Installing'
    if ($DryRun) { $verb = 'Dry run:' }
    Write-Line -Seg @("  $verb ", 'White', "$($script:Tasks.Count) steps", 'Cyan')
    Invoke-Tasks
    Show-Summary

    # ------------------------------------------------ 5. Next steps
    if (-not $DryRun) {
        Write-Host ''
        Write-Line -Seg @("  Next: run 'claude' and log in.", 'Green')
        if ($plugins | Where-Object { $_.Id -eq 'claude-hud@claude-hud' }) {
            Write-Line -Seg @('        Then run /claude-hud:setup inside Claude Code to enable the HUD status line.', 'Green')
        }
        if ($projects | Where-Object { $_.Id -eq 'ai-job-search' }) {
            Write-Host ''
            Write-Line -Seg @("  ai-job-search: cd $jobDir; claude, then run /setup", 'Green')
            $missing = @()
            if (-not ((Test-Cmd 'python') -or (Test-Cmd 'python3'))) { $missing += 'Python 3.10+' }
            if (-not (Test-Cmd 'bun'))      { $missing += 'Bun (https://bun.sh)' }
            if (-not (Test-Cmd 'lualatex')) { $missing += 'LaTeX: lualatex/xelatex (Basic MiKTeX)' }
            if ($missing.Count) { Write-Line -Seg @("    Missing prerequisites: $($missing -join ', ')", 'Yellow') }
            Write-Line -Seg @('    /setup writes personal data (CV, salary) into tracked files.', 'Yellow')
            Write-Line -Seg @('    Never push this clone to a public repo. Use a private repo if you push it anywhere.', 'Yellow')
        }
    }
    Write-Host ''
}
finally {
    Set-CursorShown $true
}
