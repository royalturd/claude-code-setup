# Installs Claude Code on Windows and restores the plugins/skills from the Linux setup:
#   - Plugin:  caveman@caveman   (marketplace: JuliusBrussee/caveman)
#   - Marketplace: claude-plugins-official (anthropics/claude-plugins-official)
#   - Skill:   find-skills       (vercel-labs/skills, via `npx skills`)
#
# Run:
#   Invoke-WebRequest -UseBasicParsing -Uri https://raw.githubusercontent.com/royalturd/claude-code-setup/main/install-claude-code.ps1 -OutFile install-claude-code.ps1
#   powershell -ExecutionPolicy Bypass -File .\install-claude-code.ps1

$ErrorActionPreference = 'Stop'

function Test-Cmd($name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }

# 1. Install Claude Code (native installer)
if (-not (Test-Cmd 'claude')) {
    Write-Host '==> Installing Claude Code...' -ForegroundColor Cyan
    Invoke-RestMethod https://claude.ai/install.ps1 | Invoke-Expression

    # Make claude available in this session
    $localBin = Join-Path $env:USERPROFILE '.local\bin'
    if ((Test-Path $localBin) -and ($env:Path -notlike "*$localBin*")) {
        $env:Path = "$localBin;$env:Path"
    }
} else {
    Write-Host '==> Claude Code already installed.' -ForegroundColor Green
}

if (-not (Test-Cmd 'claude')) {
    throw 'claude not found on PATH after install. Open a new terminal and re-run.'
}
claude --version

# 2. Marketplaces
Write-Host '==> Adding plugin marketplaces...' -ForegroundColor Cyan
$marketplaces = @(
    'anthropics/claude-plugins-official',
    'JuliusBrussee/caveman'
)
foreach ($m in $marketplaces) {
    claude plugin marketplace add $m
    if ($LASTEXITCODE -ne 0) { Write-Warning "Marketplace $m failed (may already exist)." }
}

# 3. Plugins
Write-Host '==> Installing plugins...' -ForegroundColor Cyan
$plugins = @(
    'caveman@caveman'
)
foreach ($p in $plugins) {
    claude plugin install $p --scope user
    if ($LASTEXITCODE -ne 0) { Write-Warning "Plugin $p failed (may already be installed)." }
}

# 4. Skills (find-skills from vercel-labs/skills; needs Node.js)
if (Test-Cmd 'npx') {
    Write-Host '==> Installing find-skills skill...' -ForegroundColor Cyan
    npx -y skills add vercel-labs/skills --skill find-skills -g -a claude-code -y
    if ($LASTEXITCODE -ne 0) { Write-Warning 'find-skills install failed.' }
} else {
    Write-Warning 'Node.js/npx not found - skipping find-skills. Install Node, then run:'
    Write-Host '  npx skills add vercel-labs/skills --skill find-skills -g -a claude-code'
}

# 5. Settings (merged into existing files; existing keys are overwritten, others kept)
Write-Host '==> Applying settings...' -ForegroundColor Cyan
$claudeDir = Join-Path $env:USERPROFILE '.claude'
New-Item -ItemType Directory -Force -Path $claudeDir | Out-Null

function Merge-JsonFile($path, [hashtable]$values) {
    $obj = [ordered]@{}
    if (Test-Path $path) {
        Copy-Item $path "$path.bak" -Force
        $existing = Get-Content $path -Raw | ConvertFrom-Json
        foreach ($prop in $existing.PSObject.Properties) { $obj[$prop.Name] = $prop.Value }
    }
    foreach ($k in $values.Keys) { $obj[$k] = $values[$k] }
    $obj | ConvertTo-Json -Depth 20 | Set-Content -Path $path -Encoding utf8
}

# isled hooks. Path guessed from the Linux setup (~/.local/bin/isled); change if it lives elsewhere.
$isled = Join-Path $env:USERPROFILE '.local\bin\isled.exe'
if (-not (Test-Path $isled)) {
    Write-Warning "isled not found at $isled. Hooks are still written but will fail until it is installed there (or edit `$isled in this script)."
}
$hookCmd = "`"$isled`" --agent-hook claude"

Merge-JsonFile (Join-Path $claudeDir 'settings.json') @{
    hooks = @{
        PermissionRequest = @(@{ hooks = @(@{ type = 'command'; command = $hookCmd; timeout = 600 }) })
        Notification      = @(@{ hooks = @(@{ type = 'command'; command = $hookCmd }) })
        Stop              = @(@{ hooks = @(@{ type = 'command'; command = $hookCmd }) })
    }
    theme                    = 'dark'
    inputNeededNotifEnabled  = $true
    agentPushNotifEnabled    = $true
    enabledPlugins           = @{ 'caveman@caveman' = $true }
    extraKnownMarketplaces   = @{
        caveman = @{ source = @{ source = 'github'; repo = 'JuliusBrussee/caveman' } }
    }
}

Merge-JsonFile (Join-Path $claudeDir 'settings.local.json') @{
    permissions = @{ allow = @('WebFetch(domain:raw.githubusercontent.com)') }
}

# find-skills / skills CLI settings (~/.agents/.skill-lock.json): prompt dismissal + agent selection
$agentsDir = Join-Path $env:USERPROFILE '.agents'
New-Item -ItemType Directory -Force -Path $agentsDir | Out-Null
$lockPath = Join-Path $agentsDir '.skill-lock.json'
$lockValues = @{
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
Merge-JsonFile $lockPath $lockValues

Write-Host "`n==> Done. Run 'claude' and log in." -ForegroundColor Green
