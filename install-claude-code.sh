#!/usr/bin/env bash
# Installs Claude Code on Linux and restores the plugins/skills/settings:
#   - Plugin:  caveman@caveman   (marketplace: JuliusBrussee/caveman)
#   - Marketplace: claude-plugins-official (anthropics/claude-plugins-official)
#   - Skill:   find-skills       (vercel-labs/skills, via `npx skills`)
#
# Run:
#   curl -fsSL https://raw.githubusercontent.com/royalturd/claude-code-setup/main/install-claude-code.sh -o install-claude-code.sh
#   bash install-claude-code.sh

set -euo pipefail

cyan()  { printf '\033[36m%s\033[0m\n' "$*"; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
warn()  { printf '\033[33mWARNING: %s\033[0m\n' "$*" >&2; }
has()   { command -v "$1" >/dev/null 2>&1; }

# 0. Prerequisites: curl (installer), python3 (settings merge), npx (find-skills).
#    Missing ones are installed with the system package manager.
sudo_cmd=''
if [ "$(id -u)" -ne 0 ]; then
    if has sudo; then sudo_cmd='sudo'; else warn 'sudo not found; package installs may fail.'; fi
fi

pm=''
for c in apt-get dnf yum pacman zypper apk brew; do
    if has "$c"; then pm=$c; break; fi
done

apt_updated=''
pkg_install() {
    case "$pm" in
        apt-get)
            if [ -z "$apt_updated" ]; then $sudo_cmd apt-get update -y; apt_updated=1; fi
            $sudo_cmd env DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" ;;
        dnf|yum) $sudo_cmd "$pm" install -y "$@" ;;
        pacman)  $sudo_cmd pacman -Sy --noconfirm --needed "$@" ;;
        zypper)  $sudo_cmd zypper --non-interactive install "$@" ;;
        apk)     $sudo_cmd apk add "$@" ;;
        brew)    brew install "$@" ;;
        *)       return 1 ;;
    esac
}

# ensure <command> <package...>: install packages if command is missing
ensure() {
    local cmd=$1; shift
    if has "$cmd"; then green "==> $cmd found."; return 0; fi
    cyan "==> $cmd not found, installing ($*)..."
    pkg_install "$@" && has "$cmd"
}

ensure curl curl || { echo 'curl is required and could not be installed.' >&2; exit 1; }
ensure python3 python3 || { echo 'python3 is required and could not be installed.' >&2; exit 1; }
node_pkgs='nodejs npm'
[ "$pm" = brew ] && node_pkgs='node'
# shellcheck disable=SC2086
ensure npx $node_pkgs || warn 'npx could not be installed; find-skills step will be skipped.'

# 1. Install Claude Code (native installer)
if ! has claude; then
    cyan '==> Installing Claude Code...'
    curl -fsSL https://claude.ai/install.sh | bash
    # Make claude available in this session
    case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac
else
    green '==> Claude Code already installed.'
fi

has claude || { echo 'claude not found on PATH after install. Open a new terminal and re-run.' >&2; exit 1; }
claude --version

# 2. Marketplaces
cyan '==> Adding plugin marketplaces...'
for m in anthropics/claude-plugins-official JuliusBrussee/caveman; do
    claude plugin marketplace add "$m" || warn "Marketplace $m failed (may already exist)."
done

# 3. Plugins
cyan '==> Installing plugins...'
for p in caveman@caveman; do
    claude plugin install "$p" --scope user || warn "Plugin $p failed (may already be installed)."
done

# 4. Skills (find-skills from vercel-labs/skills; needs Node.js)
if has npx; then
    cyan '==> Installing find-skills skill...'
    npx -y skills add vercel-labs/skills --skill find-skills -g -a claude-code -y || warn 'find-skills install failed.'
else
    warn 'Node.js/npx not found - skipping find-skills. Install Node, then run:'
    echo '  npx skills add vercel-labs/skills --skill find-skills -g -a claude-code'
fi

# 5. Settings (merged into existing files; listed top-level keys are overwritten, others kept)
cyan '==> Applying settings...'
claude_dir="$HOME/.claude"
mkdir -p "$claude_dir"

# merge_json <path> <json>: back up <path> to <path>.bak, then set each top-level key from <json>.
merge_json() {
    local path=$1 values=$2
    [ -f "$path" ] && cp -f "$path" "$path.bak"
    python3 - "$path" "$values" <<'PY'
import json, os, sys
path, values = sys.argv[1], json.loads(sys.argv[2])
obj = {}
if os.path.exists(path):
    with open(path, encoding="utf-8") as f:
        text = f.read().strip()
        if text:
            obj = json.loads(text)
obj.update(values)
with open(path, "w", encoding="utf-8") as f:
    json.dump(obj, f, indent=2)
    f.write("\n")
PY
}

# isled hooks. Change the path if isled lives elsewhere.
isled="$HOME/.local/bin/isled"
[ -x "$isled" ] || warn "isled not found at $isled. Hooks are still written but will fail until it is installed there (or edit \$isled in this script)."
hook_cmd="$isled --agent-hook claude"

merge_json "$claude_dir/settings.json" "$(cat <<JSON
{
  "hooks": {
    "PermissionRequest": [{ "hooks": [{ "type": "command", "command": "$hook_cmd", "timeout": 600 }] }],
    "Notification":      [{ "hooks": [{ "type": "command", "command": "$hook_cmd" }] }],
    "Stop":              [{ "hooks": [{ "type": "command", "command": "$hook_cmd" }] }]
  },
  "theme": "dark",
  "inputNeededNotifEnabled": true,
  "agentPushNotifEnabled": true,
  "enabledPlugins": { "caveman@caveman": true },
  "extraKnownMarketplaces": {
    "caveman": { "source": { "source": "github", "repo": "JuliusBrussee/caveman" } }
  }
}
JSON
)"

merge_json "$claude_dir/settings.local.json" '{
  "permissions": { "allow": ["WebFetch(domain:raw.githubusercontent.com)"] }
}'

# find-skills / skills CLI settings (~/.agents/.skill-lock.json): prompt dismissal + agent selection
agents_dir="$HOME/.agents"
mkdir -p "$agents_dir"
lock_path="$agents_dir/.skill-lock.json"
lock_extra=''
[ -f "$lock_path" ] || lock_extra='"version": 3, "skills": {},'
merge_json "$lock_path" "{
  $lock_extra
  \"dismissed\": { \"findSkillsPrompt\": true },
  \"lastSelectedAgents\": [
    \"amp\", \"antigravity\", \"cline\", \"codex\", \"cursor\", \"deepagents\", \"firebender\",
    \"gemini-cli\", \"github-copilot\", \"kimi-cli\", \"opencode\", \"warp\", \"claude-code\"
  ]
}"

echo
green "==> Done. Run 'claude' and log in."
