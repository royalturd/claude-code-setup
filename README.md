# install-claude-code.ps1

PowerShell script that sets up Claude Code on Windows with the same plugins, skills and settings as my Linux machine.

## Usage

Download with curl and run (PowerShell or cmd):

```powershell
curl.exe -fsSL -o install-claude-code.ps1 https://raw.githubusercontent.com/royalturd/claude-code-setup/main/install-claude-code.ps1
powershell -ExecutionPolicy Bypass -File .\install-claude-code.ps1
```

Use `curl.exe`, not `curl`: in Windows PowerShell 5.1, `curl` is an alias for `Invoke-WebRequest` and does not accept these flags.

One-liner alternative in PowerShell:

```powershell
irm https://raw.githubusercontent.com/royalturd/claude-code-setup/main/install-claude-code.ps1 | iex
```

From a clone of this repo:

```powershell
powershell -ExecutionPolicy Bypass -File .\install-claude-code.ps1
```

Then run `claude` and log in. The script is safe to re-run: steps that are already done print a warning and continue.

## Requirements

- Windows with PowerShell 5.1+ or PowerShell 7
- Internet access
- Node.js (`npx`) for the `find-skills` skill. Without it that step is skipped and the manual command is printed.

## What it does

1. **Installs Claude Code** with the official installer (`https://claude.ai/install.ps1`), unless `claude` is already on PATH.
2. **Adds plugin marketplaces**
   - `anthropics/claude-plugins-official`
   - `JuliusBrussee/caveman`
3. **Installs plugins** (user scope)
   - `caveman@caveman`
4. **Installs skills**
   - `find-skills` from `vercel-labs/skills`, via `npx skills add ... -g -a claude-code`
5. **Applies settings** to `%USERPROFILE%\.claude\settings.json`
   - `theme: dark`
   - `inputNeededNotifEnabled`, `agentPushNotifEnabled`: on
   - `enabledPlugins`: `caveman@caveman`
   - `extraKnownMarketplaces`: caveman
   - `hooks`: `PermissionRequest` (600s timeout), `Notification` and `Stop`, all running `isled --agent-hook claude`
6. **Applies local settings** to `%USERPROFILE%\.claude\settings.local.json`
   - allows `WebFetch(domain:raw.githubusercontent.com)`
7. **Applies skills CLI settings** to `%USERPROFILE%\.agents\.skill-lock.json`
   - `dismissed.findSkillsPrompt: true`
   - `lastSelectedAgents`: amp, antigravity, cline, codex, cursor, deepagents, firebender, gemini-cli, github-copilot, kimi-cli, opencode, warp, claude-code

## Notes

- **Existing settings files are backed up** to `<file>.bak` before changes. Only the keys listed above are overwritten (top-level, so an existing `hooks` or `permissions` block is replaced as a whole); everything else is kept.
- **isled path**: the hooks expect `isled` at `%USERPROFILE%\.local\bin\isled.exe`. If it lives elsewhere, edit the `$isled` variable in the script. If the file is missing, the script warns but still writes the hooks, and they will fail when triggered until `isled` is installed there.
- **easel** tools come from the claude.ai account, not a local plugin, so they appear after logging in.
