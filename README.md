# claude-code-setup

by [royalturd](https://github.com/royalturd)

Interactive installers that set up Claude Code with the same plugins, skills, projects and settings on any machine:

- `install-claude-code.ps1` for Windows (PowerShell)
- `install-claude-code.sh` for Linux (bash)

Both show the same checklist TUI, install the same items and apply the same settings.

![Checklist TUI of install-claude-code.ps1](assets/tui.png)

## Linux

```bash
curl -fsSL https://raw.githubusercontent.com/royalturd/claude-code-setup/main/install-claude-code.sh -o install-claude-code.sh
bash install-claude-code.sh
```

Piping straight into bash also works, and the TUI still reads keys from the terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/royalturd/claude-code-setup/main/install-claude-code.sh | bash
```

Flags (with a piped run, pass them as `| bash -s -- --dry-run`):

```bash
bash install-claude-code.sh --dry-run        # TUI, then print every command and file write; change nothing
bash install-claude-code.sh --all            # skip the TUI, install the default selection
bash install-claude-code.sh --all --dry-run  # preview the default selection without the TUI
bash install-claude-code.sh --no-anim        # no animations
```

The keys, logo, spinners, progress bar and summary box are the same as on Windows. Unicode glyphs are used in UTF-8 terminals, ASCII elsewhere. When output is not a terminal (CI, piping to a file), or `NO_COLOR` or `CI` is set, animations are off and the script prints plain lines. Command output is logged to `/tmp/claude-code-setup.log` (`$TMPDIR` if set); in a dry run the settings diffs go there.

Requirements: `bash`, `curl` and a package manager (`apt-get`, `dnf`, `yum`, `pacman`, `zypper`, `apk` or `brew`). Package installs use `sudo`, and the password is asked once before the install starts. Differences from Windows:

- **Tools**: Git, Node.js + npm and Python 3 come from the system package manager instead of winget. Python 3 is listed under Tools because the settings merge uses it. There is no Windows Terminal item.
- **TeX Live** replaces MiKTeX: `lualatex`, `xelatex` and the CV packages come from the distro's TeX Live packages (`texlive-luatex`, `texlive-xetex`, `texlive-latex-extra`, `texlive-fonts-extra` on Debian/Ubuntu; matching collections on Fedora and Arch). On other systems install TeX Live yourself.
- **pypdf + openpyxl** are installed as distro packages (`python3-pypdf`, `python3-openpyxl`) where available, because Debian, Ubuntu and Fedora block `pip install --user`. Elsewhere the script uses `pip install --user`.
- **Bun** uses the official installer from bun.sh (`unzip` is installed first if missing).
- Paths: `%USERPROFILE%` below is `~`, the Claude Code installer is `https://claude.ai/install.sh`, and `isled` is expected at `~/.local/bin/isled`.

## Windows usage

Download with the built-in `Invoke-WebRequest` and run (PowerShell):

```powershell
Invoke-WebRequest -UseBasicParsing -Uri https://raw.githubusercontent.com/royalturd/claude-code-setup/main/install-claude-code.ps1 -OutFile install-claude-code.ps1
powershell -ExecutionPolicy Bypass -File .\install-claude-code.ps1
```

One-liner alternative (`irm` is short for the built-in `Invoke-RestMethod`):

```powershell
irm https://raw.githubusercontent.com/royalturd/claude-code-setup/main/install-claude-code.ps1 | iex
```

From a clone of this repo:

```powershell
powershell -ExecutionPolicy Bypass -File .\install-claude-code.ps1
```

The script first checks whether Claude Code is installed and installs it if not. It then opens a checklist TUI:

| Key | Action |
| --- | --- |
| Up / Down (or K / J) | Move |
| Space | Toggle item |
| A / N | Select all / none |
| Enter | Install selection |
| Q / Esc | Quit without changes |

The logo animates in, each install step shows a live spinner, and an overall progress bar tracks steps and elapsed time. A summary box closes the run. Windows Terminal and VS Code get Unicode glyphs; other consoles get ASCII. When output is redirected (CI, piping to a file), animations are off and the script prints plain lines.

Already-installed plugins are marked `(installed)`. `isled hooks` is preselected only when `isled.exe` is found.

Flags:

```powershell
.\install-claude-code.ps1 -DryRun        # TUI, then print every command and file write; change nothing
.\install-claude-code.ps1 -All           # skip the TUI, install the default selection
.\install-claude-code.ps1 -All -DryRun   # preview the default selection without the TUI
```

Piped runs (`irm ... | iex`) cannot take flags. Use `& ([scriptblock]::Create((irm <url>))) -DryRun` instead.

Then run `claude` and log in. The script is safe to re-run. A failure in one step does not stop the others, and failures are logged to `%TEMP%\claude-code-setup.log`.

## Windows requirements

- Windows with PowerShell 5.1+ or PowerShell 7
- Internet access
- `winget` (App Installer, built into Windows 11) to install missing tools

Everything else is installed by the script: missing tools are pre-ticked in the TUI and run first, then PATH is reloaded so later steps find them. Some installers (Git, Windows Terminal, MiKTeX) may show a UAC prompt.

## What it does

1. **Installs Claude Code** with the official installer (`https://claude.ai/install.ps1`), unless `claude` is already on PATH.
   - **Tools** (winget, ticked when missing): Git, Node.js LTS, Windows Terminal
   - **Job-search tools** for ai-job-search: Python 3.12, Bun, MiKTeX (winget); MiKTeX auto-install plus 15 LaTeX packages (`moderncv`, `fontawesome5`, ...); `pypdf` and `openpyxl` (pip); portal CLIs (`tools\install_portal_clis.py`)
2. **Adds plugin marketplaces**
   - `anthropics/claude-plugins-official`
   - `JuliusBrussee/caveman`
   - `jarrodwatts/claude-hud`
   - `data-goblin/claude-code-filetree`
   - `JohnnyVizz/claude-kit`
   - `deadmade/dead-claude-skills`
   - `NeoLabHQ/context-engineering-kit`
   - `blader/humanizer`
   - `erkamyaman/rust-anything`
3. **Installs plugins** (user scope)
   - `caveman@caveman`
   - `claude-hud@claude-hud` (run `/claude-hud:setup` afterwards for the status line)
   - `filetree@claude-code-filetree`
   - `savvy-progress@claude-kit`
   - `graphify@dead-claude-skills`
   - `reflexion@context-engineering-kit`
   - `humanizer@humanizer`
   - `rust-anything@rust-anything`
4. **Installs skills**
   - `find-skills` from `vercel-labs/skills`, via `npx skills add ... -g -a claude-code`
   - `bibtex-tool` from `dnvriend/bibtex-tool`, copied to `%USERPROFILE%\.claude\skills\bibtex-tool`
   - Skills tied to the claude.ai account (pdf, docx, xlsx, pptx, skill-creator, ...) sync automatically after login
5. **Clones projects**
   - [`ai-job-search`](https://github.com/ai-job-search-dev/ai-job-search) to `%USERPROFILE%\ai-job-search` (needs `git`). It is a project template, not a plugin: `cd` into it, run `claude`, then `/setup`. It also needs Python 3.10+, Bun and LaTeX; the script reports which are missing. `/setup` writes personal data into tracked files, so keep any remote private.
6. **Applies settings** to `%USERPROFILE%\.claude\settings.json`
   - `theme: dark`
   - `inputNeededNotifEnabled`, `agentPushNotifEnabled`: on
   - `enabledPlugins`: all plugins above
   - `extraKnownMarketplaces`: all third-party marketplaces above
   - `hooks`: `PermissionRequest` (600s timeout), `Notification` and `Stop`, all running `isled --agent-hook claude`
6. **Applies local settings** to `%USERPROFILE%\.claude\settings.local.json`
   - allows `WebFetch(domain:raw.githubusercontent.com)`
7. **Applies skills CLI settings** to `%USERPROFILE%\.agents\.skill-lock.json`
   - `dismissed.findSkillsPrompt: true`
   - `lastSelectedAgents`: amp, antigravity, cline, codex, cursor, deepagents, firebender, gemini-cli, github-copilot, kimi-cli, opencode, warp, claude-code

## Notes

- **Existing settings files are backed up** to `<file>.bak` before changes. Object keys (`enabledPlugins`, `extraKnownMarketplaces`, `hooks`) are merged one level deep, so existing entries stay. The `WebFetch` rule is added to `permissions.allow` without removing existing rules. Files are written as UTF-8 without a BOM. The Linux script leaves a file alone, with no backup, when nothing in it would change.
- **isled path**: the hooks expect `isled` at `%USERPROFILE%\.local\bin\isled.exe` (Linux: `~/.local/bin/isled`). If it lives elsewhere, edit the `$isled` variable in the script (`ISLED` in the Linux script). If the file is missing, the script warns but still writes the hooks, and they will fail when triggered until `isled` is installed there.
- **easel** tools come from the claude.ai account, not a local plugin, so they appear after logging in.
