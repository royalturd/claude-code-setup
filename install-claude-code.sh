#!/usr/bin/env bash
# Interactive installer for Claude Code on Linux.
# by royalturd - https://github.com/royalturd/claude-code-setup
#
#   1. Checks whether Claude Code is installed. If not, installs it first.
#   2. Opens a checklist TUI to pick tools, plugins, skills, projects and settings.
#   3. Installs the selected items with live spinners and a progress bar.
#
# Tools:    Git, Node.js + npm, Python 3 (system package manager; ticked when missing)
# Job-search tools: Bun (bun.sh), TeX Live with lualatex, xelatex and the CV
#           packages, pypdf + openpyxl, ai-job-search portal CLIs
#
# Plugins:  caveman, claude-hud, filetree, savvy-progress, graphify, reflexion,
#           humanizer, rust-anything (each from its own marketplace)
# Skills:   find-skills (vercel-labs/skills, via `npx skills`)
#           bibtex-tool (dnvriend/bibtex-tool, copied into ~/.claude/skills)
# Projects: ai-job-search (cloned to ~/ai-job-search)
# Skills from the claude.ai account (pdf, docx, xlsx, ...) sync after login.
#
# Run:
#   bash install-claude-code.sh              # checklist TUI
#   bash install-claude-code.sh --all        # no TUI, install defaults
#   bash install-claude-code.sh --dry-run    # show what would happen, change nothing
#
# Options:
#   -a, --all       Skip the TUI and install the default selection.
#   -n, --dry-run   Show every command and file write instead of doing it
#                   (settings diffs go to the log). Combine with --all to skip the TUI.
#   --no-anim       No animations (also off when output is not a terminal,
#                   or when NO_COLOR or CI is set).
#   -h, --help      Show this help.
#
# TUI keys: Up/Down (or K/J) move, Space toggle, A select all, N select none,
#           Enter install, Q/Esc quit.

set -uo pipefail

ALL=0
DRY=0
NOANIM=0
for arg in "$@"; do
    case "$arg" in
        -a|--all)     ALL=1 ;;
        -n|--dry-run) DRY=1 ;;
        --no-anim)    NOANIM=1 ;;
        -h|--help)    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *)            echo "Unknown option: $arg (see --help)" >&2; exit 2 ;;
    esac
done

LOG="${TMPDIR:-/tmp}/claude-code-setup.log"
CLAUDE_DIR="$HOME/.claude"
ISLED="$HOME/.local/bin/isled"   # change if isled lives elsewhere
JOB_DIR="$HOME/ai-job-search"
printf 'claude-code-setup %s\n' "$(date -Iseconds)" >"$LOG"

has()   { command -v "$1" >/dev/null 2>&1; }
tilde() { local p=$1; [ "${p#"$HOME"}" != "$p" ] && p="~${p#"$HOME"}"; printf '%s' "$p"; }

# ================================================================ display mode

COLOR=0
ANIM=0
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != dumb ]; then COLOR=1; fi
if [ "$COLOR" -eq 1 ] && [ -z "${CI:-}" ] && [ "$NOANIM" -eq 0 ]; then ANIM=1; fi

UNI=0
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *UTF-8*|*utf-8*|*UTF8*|*utf8*) UNI=1 ;; esac

if [ "$COLOR" -eq 1 ]; then
    R=$'\e[0m' B=$'\e[1m'
    GRAY=$'\e[37m' DGRAY=$'\e[90m' WHITE=$'\e[97m' CYAN=$'\e[36m' GREEN=$'\e[32m' RED=$'\e[31m'
    YELLOW=$'\e[93m' DYELLOW=$'\e[33m' MAG=$'\e[95m' DMAG=$'\e[35m' BGSEL=$'\e[44m'
else
    R='' B='' GRAY='' DGRAY='' WHITE='' CYAN='' GREEN='' RED='' YELLOW='' DYELLOW='' MAG='' DMAG='' BGSEL=''
fi
EL=''
if [ "$ANIM" -eq 1 ]; then EL=$'\e[K'; fi

if [ "$UNI" -eq 1 ]; then
    SPIN=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    G_FULL='█' G_EMPTY='░' G_PART=('' '▏' '▎' '▍' '▌' '▋' '▊' '▉')
    G_OK='✔' G_FAIL='✘' G_SKIP='→' G_DRY='○' G_PTR='❯' G_ON='◉' G_OFF='○'
    G_LINE='─' G_DOT='·' G_TL='╭' G_TR='╮' G_BL='╰' G_BR='╯' G_V='│'
else
    SPIN=('|' '/' '-' '\')
    G_FULL='#' G_EMPTY='.' G_PART=('')
    G_OK='+' G_FAIL='x' G_SKIP='-' G_DRY='o' G_PTR='>' G_ON='[x]' G_OFF='[ ]'
    G_LINE='-' G_DOT='|' G_TL='+' G_TR='+' G_BL='+' G_BR='+' G_V='|'
fi

rep()       { local s; printf -v s '%*s' "$2" ''; printf '%s' "${s// /$1}"; }
cursor()    { if [ "$ANIM" -eq 1 ]; then if [ "$1" = on ]; then printf '\e[?25h'; else printf '\e[?25l'; fi; fi; }
pause()     { sleep "$1" 2>/dev/null || true; }
term_cols() { local c; c=$(tput cols 2>/dev/null) || c=80; printf '%s' "${c:-80}"; }

BG_PID=''
on_exit() { cursor on; }
on_int() {
    [ -n "$BG_PID" ] && kill "$BG_PID" 2>/dev/null
    cursor on
    printf '\n%s  Interrupted.%s\n' "$YELLOW" "$R"
    exit 130
}
trap on_exit EXIT
trap on_int INT TERM

# ================================================================ logo

glyph() {   # glyph <char> <row>
    local -a g
    case "$1" in
        C) g=(' ###' '#   ' '#   ' '#   ' ' ###') ;;
        L) g=('#   ' '#   ' '#   ' '#   ' '####') ;;
        A) g=(' ## ' '#  #' '####' '#  #' '#  #') ;;
        U) g=('#  #' '#  #' '#  #' '#  #' ' ## ') ;;
        D) g=('### ' '#  #' '#  #' '#  #' '### ') ;;
        E) g=('####' '#   ' '### ' '#   ' '####') ;;
        O) g=(' ## ' '#  #' '#  #' '#  #' ' ## ') ;;
        S) g=(' ###' '#   ' ' ## ' '   #' '### ') ;;
        T) g=('####' ' ## ' ' ## ' ' ## ' ' ## ') ;;
        P) g=('### ' '#  #' '### ' '#   ' '#   ') ;;
        *) g=('  ' '  ' '  ' '  ' '  ') ;;
    esac
    printf '%s' "${g[$2]}"
}

LOGO=()
LOGO_COLORS=("$MAG" "$MAG" "$RED" "$DYELLOW" "$DYELLOW")
build_logo() {   # build_logo <text>
    local text=$1 r i row
    for r in 0 1 2 3 4; do
        row=''
        for ((i = 0; i < ${#text}; i++)); do row+="$(glyph "${text:i:1}" "$r") "; done
        [ "$UNI" -eq 1 ] && row=${row//#/$G_FULL}
        LOGO[r]=$row
    done
}

show_logo() {   # show_logo [anim]
    local sub="setup for Linux  $G_DOT  plugins  $G_DOT  skills  $G_DOT  projects  $G_DOT  settings"
    local by='by royalturd' len r f cut x a b i cols
    cols=$(term_cols)
    # Full "CLAUDE CODE SETUP" needs ~85 columns; fall back to "CLAUDE CODE", then to one line
    build_logo 'CLAUDE CODE SETUP'
    if [ "$cols" -lt $((${#LOGO[0]} + 4)) ]; then
        build_logo 'CLAUDE CODE'
    else
        sub=${sub#setup }
    fi
    len=${#LOGO[0]}
    echo
    if [ "$cols" -lt $((len + 4)) ]; then
        printf '  %s%sCLAUDE CODE SETUP%s %sfor Linux%s\n  %s%s%s\n\n' "$B" "$MAG" "$R" "$DGRAY" "$R" "$MAG" "$by" "$R"
        return
    fi
    if [ "${1:-}" != anim ] || [ "$ANIM" -eq 0 ]; then
        for r in 0 1 2 3 4; do printf '  %s%s%s%s\n' "${LOGO_COLORS[r]}" "${LOGO[r]}" "$R" "$EL"; done
        printf '  %s%s%s\n  %s%s%s\n\n' "$DGRAY" "$sub" "$R" "$MAG" "$by" "$R"
        return
    fi

    printf '\n\n\n\n\n'
    # wipe in, left to right
    for ((f = 1; f <= 16; f++)); do
        cut=$(((len * f + 15) / 16))
        printf '\e[5A'
        for r in 0 1 2 3 4; do printf '\r  %s%s%s%s\n' "${LOGO_COLORS[r]}" "${LOGO[r]:0:cut}" "$R" "$EL"; done
        pause 0.015
    done
    # white shimmer sweeping across
    for ((x = -4; x <= len; x += 3)); do
        a=$((x < 0 ? 0 : (x > len ? len : x)))
        b=$((x + 4 > len ? len : x + 4)); [ "$b" -lt "$a" ] && b=$a
        printf '\e[5A'
        for r in 0 1 2 3 4; do
            printf '\r  %s%s%s%s%s%s%s%s%s\n' "${LOGO_COLORS[r]}" "${LOGO[r]:0:a}" "$R" \
                "$B$WHITE" "${LOGO[r]:a:b-a}" "$R" "${LOGO_COLORS[r]}" "${LOGO[r]:b}" "$R$EL"
        done
        pause 0.01
    done
    printf '\e[5A'
    for r in 0 1 2 3 4; do printf '\r  %s%s%s%s\n' "${LOGO_COLORS[r]}" "${LOGO[r]}" "$R" "$EL"; done
    # typewriter subtitle
    printf '  %s' "$DGRAY"
    for ((i = 0; i < ${#sub}; i += 3)); do printf '%s' "${sub:i:3}"; pause 0.008; done
    printf '%s\n  %s' "$R" "$MAG"
    for ((i = 0; i < ${#by}; i++)); do printf '%s' "${by:i:1}"; pause 0.012; done
    printf '%s\n\n' "$R"
}

# ================================================================ helpers

# Package manager and the packages each tool needs on it
PM=''
for c in apt-get dnf yum pacman zypper apk brew; do
    if has "$c"; then PM=$c; break; fi
done
SUDO=''
if [ "$(id -u)" -ne 0 ] && [ "$PM" != brew ] && has sudo; then SUDO='sudo '; fi

pkgs_for() {
    case "$1:$PM" in
        git:*)                       echo 'git' ;;
        node:brew)                   echo 'node' ;;
        node:*)                      echo 'nodejs npm' ;;
        python:pacman)               echo 'python python-pip' ;;
        python:apk)                  echo 'python3 py3-pip' ;;
        python:brew)                 echo 'python' ;;
        python:*)                    echo 'python3 python3-pip' ;;
        tex:apt-get)                 echo 'texlive-luatex texlive-xetex texlive-latex-extra texlive-fonts-extra' ;;
        tex:dnf|tex:yum)             echo 'texlive-collection-luatex texlive-collection-xetex texlive-collection-latexextra texlive-collection-fontsextra' ;;
        tex:pacman)                  echo 'texlive-luatex texlive-xetex texlive-latexextra texlive-fontsextra' ;;
        pip:apt-get|pip:dnf|pip:yum) echo 'python3-pypdf python3-openpyxl' ;;
        pip:pacman)                  echo 'python-pypdf python-openpyxl' ;;
        unzip:*)                     echo 'unzip' ;;
        *)                           echo '' ;;
    esac
}

pkg_cmd() {   # pkg_cmd <packages...>: install command line for this package manager
    case "$PM" in
        apt-get) echo "${SUDO}env DEBIAN_FRONTEND=noninteractive apt-get install -y $*" ;;
        dnf|yum) echo "${SUDO}$PM install -y $*" ;;
        pacman)  echo "${SUDO}pacman -S --noconfirm --needed $*" ;;
        zypper)  echo "${SUDO}zypper --non-interactive install $*" ;;
        apk)     echo "${SUDO}apk add $*" ;;
        brew)    echo "brew install $*" ;;
    esac
}

python_ok() { has python3 && python3 -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2>/dev/null; }
tex_ok()    { has lualatex && has xelatex && has kpsewhich && [ -n "$(kpsewhich moderncv.cls 2>/dev/null)" ]; }
pip_ok()    { has python3 && python3 -c 'import pypdf, openpyxl' 2>/dev/null; }
bun_ok()    { has bun || [ -x "$HOME/.bun/bin/bun" ]; }
plugin_installed() { grep -qF "\"$1\"" "$CLAUDE_DIR/plugins/installed_plugins.json" 2>/dev/null; }

# Spinner on the current line while a background job runs (used before the TUI)
wait_inline() {   # wait_inline <pid> <label>
    local f=0
    if [ "$ANIM" -eq 1 ]; then
        while kill -0 "$1" 2>/dev/null; do
            printf '\r  %s%s%s %s%s%s%s' "$CYAN" "${SPIN[f % ${#SPIN[@]}]}" "$R" "$GRAY" "$2" "$R" "$EL"
            f=$((f + 1))
            pause 0.07
        done
        printf '\r%s' "$EL"
    fi
    wait "$1"
}

# ================================================================ settings merge

# merge_json <path> <json>: merges <json> into the file at <path>.
# Object values (enabledPlugins, hooks, ...) are merged one level deep, so existing
# entries are kept; permissions.allow is extended, not replaced. The file is backed
# up to <path>.bak before it changes and left alone when nothing would change.
# Sets RES_STATUS / RES_DETAIL. In a dry run the diff goes to the log.
merge_json() {
    local path=$1 values=$2 rc=0 out keys
    if ! has python3; then RES_STATUS=FAIL RES_DETAIL='python3 not found (tick Python 3 under Tools)'; return; fi
    keys=$(python3 -c 'import json, sys; print(", ".join(json.loads(sys.argv[1])))' "$values")
    out=$(python3 - "$path" "$values" "$DRY" <<'PY'
import difflib, json, os, shutil, sys
path, values, dry = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3] == "1"
old = ""
if os.path.exists(path):
    with open(path, encoding="utf-8") as f:
        old = f.read()
obj = json.loads(old) if old.strip() else {}
before = json.loads(old) if old.strip() else None
for k, v in values.items():
    o = obj.get(k)
    if isinstance(v, dict) and isinstance(o, dict):
        m = dict(o)
        for nk, nv in v.items():
            if k == "permissions" and nk == "allow" and isinstance(m.get(nk), list):
                m[nk] = m[nk] + [x for x in nv if x not in m[nk]]
            else:
                m[nk] = nv
        obj[k] = m
    else:
        obj[k] = v
if before == obj:
    sys.exit(3)
new = json.dumps(obj, indent=2) + "\n"
if dry:
    sys.stdout.write("".join(difflib.unified_diff(old.splitlines(True), new.splitlines(True), path, path + " (new)")))
    sys.exit(0)
os.makedirs(os.path.dirname(path), exist_ok=True)
if os.path.exists(path):
    shutil.copyfile(path, path + ".bak")
with open(path, "w", encoding="utf-8") as f:
    f.write(new)
PY
) || rc=$?
    case "$rc" in
        3) RES_STATUS=OK RES_DETAIL='already up to date' ;;
        0) if [ "$DRY" -eq 1 ]; then
               printf -- '--- would merge into %s\n%s\n' "$path" "$out" >>"$LOG"
               RES_STATUS=DRY RES_DETAIL="would set $keys"
           else
               RES_STATUS=OK RES_DETAIL=''
           fi ;;
        *) RES_STATUS=FAIL RES_DETAIL="could not merge (exit $rc)" ;;
    esac
}

# ================================================================ menu

I_HDR=() I_SEC=() I_KIND=() I_ID=() I_LABEL=() I_NOTE=() I_SEL=() I_X=()
CUR_SECTION=''
add_header() {
    CUR_SECTION=$1
    I_HDR+=(1); I_SEC+=("$1"); I_KIND+=(''); I_ID+=(''); I_LABEL+=("$1"); I_NOTE+=(''); I_SEL+=(0); I_X+=('')
}
add_item() {   # add_item <kind> <id> <label> <note> <selected 0|1> [extra]
    I_HDR+=(0); I_SEC+=("$CUR_SECTION"); I_KIND+=("$1"); I_ID+=("$2"); I_LABEL+=("$3")
    I_NOTE+=("$4"); I_SEL+=("$5"); I_X+=("${6:-}")
}

move_cursor() {   # move_cursor <idx> <dir>
    local n=${#I_HDR[@]} i=$1
    while :; do
        i=$(((i + $2 + n) % n))
        [ "${I_HDR[i]}" -eq 0 ] && break
    done
    echo "$i"
}

draw_menu() {   # draw_menu <idx>
    local idx=$1 i j on total title count fill ptr box bg boxc labc notec sel=0 ver='' dry=''
    [ -n "$CLAUDE_VERSION" ] && ver="  $G_DOT  Claude Code $CLAUDE_VERSION"
    [ "$DRY" -eq 1 ] && dry="  $G_DOT  DRY RUN"
    printf '\e[H%s\n  %sCLAUDE CODE SETUP%s %sby royalturd%s%s%s%s%s%s%s\n' \
        "$EL" "$MAG" "$R" "$DMAG" "$R" "$DGRAY" "$ver" "$R" "$YELLOW" "$dry" "$R$EL"
    printf '  %sSpace toggle  %s  A all  %s  N none  %s  Enter install  %s  Q quit%s%s\n' \
        "$DGRAY" "$G_DOT" "$G_DOT" "$G_DOT" "$G_DOT" "$R" "$EL"
    for ((i = 0; i < ${#I_HDR[@]}; i++)); do
        if [ "${I_HDR[i]}" -eq 1 ]; then
            on=0 total=0
            for ((j = 0; j < ${#I_HDR[@]}; j++)); do
                if [ "${I_HDR[j]}" -eq 0 ] && [ "${I_SEC[j]}" = "${I_LABEL[i]}" ]; then
                    total=$((total + 1))
                    [ "${I_SEL[j]}" -eq 1 ] && on=$((on + 1))
                fi
            done
            title=" ${I_LABEL[i]} " count=" $on/$total "
            fill=$((44 - ${#title} - ${#count})); [ "$fill" -lt 2 ] && fill=2
            printf '%s\n  %s%s%s%s%s%s%s%s%s%s\n' "$EL" "$DGRAY" "$(rep "$G_LINE" 2)" "$R" "$YELLOW" "$title" "$R" \
                "$DGRAY" "$(rep "$G_LINE" "$fill")" "$count" "$R$EL"
            continue
        fi
        ptr=' ' bg='' boxc=$DGRAY labc=$DGRAY notec=$DGRAY box=$G_OFF
        if [ "${I_SEL[i]}" -eq 1 ]; then box=$G_ON boxc=$GREEN labc=$GRAY; sel=$((sel + 1)); fi
        if [ "$i" -eq "$idx" ]; then ptr=$G_PTR bg=$BGSEL labc=$WHITE notec=$GRAY; fi
        printf '%s  %s%s %s%s%s %s%-30s%s%s%s%s\n' "$bg" "$CYAN" "$ptr" "$boxc" "$box" "$R$bg" \
            "$labc" "${I_LABEL[i]}" "$R$bg" "$notec" "${I_NOTE[i]}" "$EL$R"
    done
    printf '%s\n  %s%d selected%s%s\n\e[J' "$EL" "$DGRAY" "$sel" "$R" "$EL"
}

show_menu() {   # returns 0 on Enter, 1 on quit
    local idx key rest i
    idx=$(move_cursor -1 1)
    printf '\e[2J'
    while :; do
        draw_menu "$idx"
        IFS= read -rsn1 key </dev/tty || return 1
        if [ "$key" = $'\e' ]; then
            rest=''
            IFS= read -rsn2 -t 0.05 rest </dev/tty || true
            case "$rest" in
                '[A'|'OA') idx=$(move_cursor "$idx" -1) ;;
                '[B'|'OB') idx=$(move_cursor "$idx" 1) ;;
                '')        return 1 ;;
            esac
            continue
        fi
        case "$key" in
            k|K) idx=$(move_cursor "$idx" -1) ;;
            j|J) idx=$(move_cursor "$idx" 1) ;;
            ' ') I_SEL[idx]=$((1 - I_SEL[idx])) ;;
            a|A) for ((i = 0; i < ${#I_HDR[@]}; i++)); do [ "${I_HDR[i]}" -eq 0 ] && I_SEL[i]=1; done ;;
            n|N) for ((i = 0; i < ${#I_HDR[@]}; i++)); do [ "${I_HDR[i]}" -eq 0 ] && I_SEL[i]=0; done ;;
            '')  return 0 ;;
            q|Q) return 1 ;;
        esac
    done
}

# ================================================================ task runner

T_SEC=() T_LABEL=() T_TYPE=() T_CMD=() T_DRY=() T_OK=()
R_STATUS=()
CUR=0 TOTAL=0 SHOWN=0 RUN_START=$SECONDS

add_task() {   # add_task <section> <label> <proc|fn> <command or function> [dry text] [ok pattern]
    T_SEC+=("$1"); T_LABEL+=("$2"); T_TYPE+=("$3"); T_CMD+=("$4"); T_DRY+=("${5:-$4}"); T_OK+=("${6:-}")
}

elapsed() { local s=$((SECONDS - RUN_START)); printf '%d:%02d' $((s / 60)) $((s % 60)); }

bar() {   # bar <permille> [color]
    local pm=$1 color=${2:-$GREEN} cells full part ptxt='' empty
    [ "$pm" -lt 0 ] && pm=0
    [ "$pm" -gt 1000 ] && pm=1000
    cells=$((pm * 30 * 8 / 1000)) full=$((cells / 8)) part=$((cells % 8))
    if [ ${#G_PART[@]} -gt 1 ] && [ "$full" -lt 30 ] && [ "$part" -gt 0 ]; then ptxt=${G_PART[part]}; fi
    empty=$((30 - full - ${#ptxt}))
    printf '  %s%s%s%s%s%s%s%s  %3d%%%s%s   %d/%d   %s%s%s\n' "$color" "$(rep "$G_FULL" "$full")" "$ptxt" "$R" \
        "$DGRAY" "$(rep "$G_EMPTY" "$empty")" "$R" "$WHITE" $((pm / 10)) "$R" "$DGRAY" "$CUR" "$TOTAL" "$(elapsed)" "$R" "$EL"
}

# Live area: spinner line + progress bar, kept under the log. The cursor always
# sits just below it, so it is redrawn by moving up two lines.
draw_live() {   # draw_live <label> <frame>
    [ "$ANIM" -eq 1 ] || return 0
    local t10=$(($2 * 8 / 10)) sub target
    sub=$((900 * t10 / (t10 + 40)))   # creep inside the current task's slice so the bar never looks stuck
    target=$(((CUR * 1000 + sub) / (TOTAL > 0 ? TOTAL : 1)))
    SHOWN=$((SHOWN + (target - SHOWN) * 3 / 10))
    printf '\e[2A\r  %s%s%s %s%s%s%s\n' "$CYAN" "${SPIN[$2 % ${#SPIN[@]}]}" "$R" "$WHITE" "$1" "$R" "$EL"
    bar "$SHOWN"
}

emit() {   # emit <text>: permanent line above the live area
    if [ "$ANIM" -eq 1 ]; then
        printf '\e[2A\r%s%s\n%s\n%s\n' "$1" "$EL" "$EL" "$EL"
    else
        printf '%s\n' "$1"
    fi
}

run_task() {   # run_task <i>: sets RES_STATUS / RES_DETAIL
    local i=$1 out pid rc=0 f=0 last
    RES_STATUS=OK RES_DETAIL=''
    if [ "${T_TYPE[i]}" = fn ]; then
        if [ "$ANIM" -eq 1 ]; then for f in 0 1 2; do draw_live "${T_LABEL[i]}" "$f"; pause 0.07; done; fi
        "${T_CMD[i]}"
        return
    fi
    if [ "$DRY" -eq 1 ]; then
        if [ "$ANIM" -eq 1 ]; then for f in 0 1; do draw_live "${T_LABEL[i]}" "$f"; pause 0.08; done; fi
        RES_STATUS=DRY RES_DETAIL=${T_DRY[i]}
        return
    fi
    out=$(mktemp "${TMPDIR:-/tmp}/claude-code-setup.XXXXXX")
    ( eval "${T_CMD[i]}" ) </dev/null >"$out" 2>&1 &
    pid=$! BG_PID=$!
    while kill -0 "$pid" 2>/dev/null; do
        draw_live "${T_LABEL[i]}" "$f"
        f=$((f + 1))
        pause 0.08
        if [ "$f" -ge 22500 ]; then kill "$pid" 2>/dev/null; break; fi   # 30 minute limit
    done
    wait "$pid" || rc=$?
    BG_PID=''
    { printf -- '--- %s (exit %d)\n' "${T_DRY[i]}" "$rc"; cat "$out"; } >>"$LOG"
    if [ "$rc" -ne 0 ]; then
        if [ -n "${T_OK[i]}" ] && grep -qiE "${T_OK[i]}" "$out"; then
            RES_DETAIL='already done'
        else
            last=$(grep -v '^[[:space:]]*$' "$out" | tail -n 1)
            RES_STATUS=FAIL RES_DETAIL="exit $rc: ${last:0:100}"
        fi
    fi
    rm -f "$out"
}

run_tasks() {
    local i section='' icon color detail k failed=0 max cols
    cols=$(term_cols)
    TOTAL=${#T_LABEL[@]} CUR=0 SHOWN=0 RUN_START=$SECONDS
    [ "$ANIM" -eq 1 ] && printf '\n\n'
    for ((i = 0; i < TOTAL; i++)); do
        if [ "${T_SEC[i]}" != "$section" ]; then
            section=${T_SEC[i]}
            emit "  $DGRAY$(rep "$G_LINE" 2)$R $YELLOW$section$R"
        fi
        run_task "$i"
        R_STATUS+=("$RES_STATUS")
        CUR=$((CUR + 1))
        case "$RES_STATUS" in
            FAIL) icon=$G_FAIL color=$RED; failed=1 ;;
            SKIP) icon=$G_SKIP color=$DGRAY ;;
            DRY)  icon=$G_DRY  color=$YELLOW ;;
            *)    icon=$G_OK   color=$GREEN ;;
        esac
        detail=''
        if [ -n "$RES_DETAIL" ]; then
            # Keep each line on one row: a wrapped line would break the live area redraw
            max=$((cols - ${#T_LABEL[i]} - 9))
            if [ "$ANIM" -eq 1 ] && [ "${#RES_DETAIL}" -gt "$max" ] && [ "$max" -gt 3 ]; then
                RES_DETAIL="${RES_DETAIL:0:max-3}..."
            fi
            detail="  $DGRAY$RES_DETAIL$R"
        fi
        emit "    $color$icon$R $GRAY${T_LABEL[i]}$R$detail"
    done
    if [ "$ANIM" -eq 1 ]; then
        color=$GREEN; [ "$failed" -eq 1 ] && color=$YELLOW
        for ((k = 0; k < 14; k++)); do
            SHOWN=$((SHOWN + (1000 - SHOWN) * 35 / 100))
            printf '\e[2A\r  %s%s%s %sFinishing...%s%s\n' "$CYAN" "${SPIN[k % ${#SPIN[@]}]}" "$R" "$WHITE" "$R" "$EL"
            bar "$SHOWN" "$color"
            pause 0.025
        done
        printf '\e[2A\r%s\n' "$EL"
        bar 1000 "$color"
    fi
}

show_summary() {
    local ok=0 fail=0 skip=0 dry=0 s rows=() colors=() inner=46 i txt
    for s in ${R_STATUS[@]+"${R_STATUS[@]}"}; do
        case "$s" in OK) ok=$((ok + 1)) ;; FAIL) fail=$((fail + 1)) ;; SKIP) skip=$((skip + 1)) ;; DRY) dry=$((dry + 1)) ;; esac
    done
    if [ "$DRY" -eq 1 ]; then
        rows+=(" $G_DRY $dry actions would run. Nothing was changed.") colors+=("$YELLOW")
        rows+=(' Run again without --dry-run to install.') colors+=("$GRAY")
        rows+=(" Settings diffs: $LOG") colors+=("$DGRAY")
    else
        rows+=(" $G_OK $ok done    $G_FAIL $fail failed    $G_SKIP $skip skipped")
        if [ "$fail" -gt 0 ]; then colors+=("$YELLOW"); rows+=(" Log: $LOG"); colors+=("$YELLOW"); else colors+=("$GREEN"); fi
    fi
    rows+=(" Time: $(elapsed)") colors+=("$DGRAY")
    for txt in "${rows[@]}"; do [ $((${#txt} + 2)) -gt "$inner" ] && inner=$((${#txt} + 2)); done
    printf '\n  %s%s%s%s%s\n' "$MAG" "$G_TL" "$(rep "$G_LINE" "$inner")" "$G_TR" "$R"
    for ((i = 0; i < ${#rows[@]}; i++)); do
        printf '  %s%s%s%s%s%s%s%s%s%s\n' "$MAG" "$G_V" "$R" "${colors[i]}" "${rows[i]}" \
            "$(rep ' ' $((inner - ${#rows[i]})))" "$R" "$MAG" "$G_V" "$R"
    done
    printf '  %s%s%s%s%s\n' "$MAG" "$G_BL" "$(rep "$G_LINE" "$inner")" "$G_BR" "$R"
}

# ================================================================ main

CLAUDE_VERSION=''
[ "$ANIM" -eq 1 ] && printf '\e[2J\e[H'
cursor off
show_logo anim

# ------------------------------------------------ 1. Claude Code
claude_version() { claude --version 2>/dev/null | head -n 1 | sed 's/ (Claude Code)//'; }
if has claude; then
    vfile=$(mktemp "${TMPDIR:-/tmp}/claude-code-setup.XXXXXX")
    claude --version >"$vfile" 2>&1 &
    wait_inline $! 'Checking for Claude Code...'
    CLAUDE_VERSION=$(head -n 1 "$vfile" | sed 's/ (Claude Code)//')
    rm -f "$vfile"
    printf '  %s%s%s %sClaude Code is installed%s  %s%s%s\n' "$GREEN" "$G_OK" "$R" "$GRAY" "$R" "$DGRAY" "$CLAUDE_VERSION" "$R"
elif [ "$DRY" -eq 1 ]; then
    printf '  %s%s%s %sClaude Code not found%s\n' "$RED" "$G_FAIL" "$R" "$GRAY" "$R"
    printf '  %s%s%s %swould run: curl -fsSL https://claude.ai/install.sh | bash%s\n' "$YELLOW" "$G_DRY" "$R" "$GRAY" "$R"
else
    printf '  %s! Claude Code not found. Installing it first...%s\n' "$YELLOW" "$R"
    cursor on
    if ! has curl; then
        [ -n "$PM" ] || { printf '  %s%s curl is needed and no package manager was found.%s\n' "$RED" "$G_FAIL" "$R"; exit 1; }
        eval "$(pkg_cmd curl)" || { printf '  %s%s could not install curl.%s\n' "$RED" "$G_FAIL" "$R"; exit 1; }
    fi
    curl -fsSL https://claude.ai/install.sh | bash
    cursor off
    # Make claude available in this session
    case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac
    if ! has claude; then
        printf '  %s%s claude not found on PATH after install. Open a new terminal and re-run this script.%s\n' "$RED" "$G_FAIL" "$R"
        exit 1
    fi
    CLAUDE_VERSION=$(claude_version)
    printf '  %s%s%s %sClaude Code installed%s  %s%s%s\n' "$GREEN" "$G_OK" "$R" "$GRAY" "$R" "$DGRAY" "$CLAUDE_VERSION" "$R"
fi
[ "$ANIM" -eq 1 ] && pause 0.4

# ------------------------------------------------ 2. Choose items
HAS_NPX=0;   has npx && HAS_NPX=1
HAS_GIT=0;   has git && HAS_GIT=1
HAS_PY=0;    python_ok && HAS_PY=1
HAS_BUN=0;   bun_ok && HAS_BUN=1
HAS_TEX=0;   tex_ok && HAS_TEX=1
HAS_PIP=0;   pip_ok && HAS_PIP=1
HAS_ISLED=0; [ -x "$ISLED" ] && HAS_ISLED=1
HAS_JOB=0;   [ -d "$JOB_DIR" ] && HAS_JOB=1

add_pkg_tool() {   # add_pkg_tool <id> <label> <installed 0|1> <note>
    local note=$4 sel=0
    if [ "$3" -eq 1 ]; then note+=' (installed)'
    elif [ -z "$PM" ]; then note+=' - no package manager found'
    elif [ -z "$(pkgs_for "$1")" ]; then note+=" - not packaged for $PM"
    else sel=1
    fi
    add_item tool-pkg "$1" "$2" "$note" "$sel"
}

PLUGIN_DEFS=(
    'caveman@caveman|caveman|JuliusBrussee/caveman|terse replies'
    'claude-hud@claude-hud|claude-hud|jarrodwatts/claude-hud|status line HUD'
    'filetree@claude-code-filetree|claude-code-filetree|data-goblin/claude-code-filetree|file tree'
    'savvy-progress@claude-kit|claude-kit|JohnnyVizz/claude-kit|progress tools'
    'graphify@dead-claude-skills|dead-claude-skills|deadmade/dead-claude-skills|knowledge graph'
    'reflexion@context-engineering-kit|context-engineering-kit|NeoLabHQ/context-engineering-kit|reflect / critique'
    'humanizer@humanizer|humanizer|blader/humanizer|de-AI prose'
    'rust-anything@rust-anything|rust-anything|erkamyaman/rust-anything|port code to Rust'
)

add_header 'Tools'
add_pkg_tool git    'Git'           "$HAS_GIT" 'clones ai-job-search'
add_pkg_tool node   'Node.js + npm' "$HAS_NPX" 'npx, for find-skills'
add_pkg_tool python 'Python 3'      "$HAS_PY"  'settings merge, ai-job-search tools/'

add_header 'Plugins'
for d in "${PLUGIN_DEFS[@]}"; do
    IFS='|' read -r pid market repo note <<<"$d"
    plugin_installed "$pid" && note+=' (installed)'
    add_item plugin "$pid" "${pid%@*}" "$note" 1 "$market|$repo"
done

add_header 'Skills'
if [ "$HAS_NPX" -eq 1 ]; then note='via npx' sel=1
else note='needs Node.js (tick it under Tools)' sel=0; [ -n "$PM" ] && sel=1
fi
[ -d "$CLAUDE_DIR/skills/find-skills" ] && note+=' (installed)'
add_item skill-npx find-skills find-skills "$note" "$sel"
note='dnvriend/bibtex-tool'
[ -f "$CLAUDE_DIR/skills/bibtex-tool/SKILL.md" ] && note+=' (installed)'
add_item skill-raw bibtex-tool bibtex-tool "$note" 1 \
    'https://raw.githubusercontent.com/dnvriend/bibtex-tool/main/plugins/bibtex-tool/skills/bibtex-tool/SKILL.md'

add_header 'Projects'
note="clone to $(tilde "$JOB_DIR")"; [ "$HAS_JOB" -eq 1 ] && note="already at $(tilde "$JOB_DIR")"
add_item project ai-job-search ai-job-search "$note" $((1 - HAS_JOB)) 'https://github.com/ai-job-search-dev/ai-job-search.git'

add_header 'Job-search tools'
note='job portal CLIs (bun.sh)' sel=1
if [ "$HAS_BUN" -eq 1 ]; then note+=' (installed)' sel=0; fi
add_item tool-bun bun 'Bun' "$note" "$sel"
add_pkg_tool tex 'TeX Live' "$HAS_TEX" 'lualatex + xelatex, moderncv, fontawesome5, ...'
note='pdf ATS check, salary import' sel=1
if [ "$HAS_PIP" -eq 1 ]; then note+=' (installed)' sel=0; fi
add_item tool-pip pip 'pypdf + openpyxl' "$note" "$sel"
add_item tool-portals portals 'Portal CLIs' 'ai-job-search tools/install_portal_clis.py' $((1 - HAS_JOB))

add_header 'Settings'
note='isled found'; [ "$HAS_ISLED" -eq 0 ] && note="isled NOT found at $(tilde "$ISLED")"
add_item settings-base  base  'Theme + notifications'      'dark theme, input/agent notifications' 1
add_item settings-hooks hooks 'isled hooks'                "$note" "$HAS_ISLED"
add_item settings-local local 'Allow WebFetch from GitHub' 'raw.githubusercontent.com' 1
add_item settings-lock  lock  'skills CLI defaults'        '~/.agents/.skill-lock.json' 1

INTERACTIVE=0
if [ "$ALL" -eq 0 ] && [ "$ANIM" -eq 1 ] && { : </dev/tty; } 2>/dev/null; then INTERACTIVE=1; fi
if [ "$INTERACTIVE" -eq 1 ]; then
    if ! show_menu; then
        printf '\e[2J\e[H\n  %sCancelled. Nothing was installed.%s\n\n' "$YELLOW" "$R"
        exit 0
    fi
    printf '\e[2J\e[H'
    show_logo
else
    printf '  %s%s%s %sNon-interactive run: installing the default selection%s\n\n' "$CYAN" "$G_SKIP" "$R" "$GRAY" "$R"
fi

chosen() {   # chosen <kind> [id]: true when an item of that kind (and id) is selected
    local i
    for ((i = 0; i < ${#I_HDR[@]}; i++)); do
        if [ "${I_HDR[i]}" -eq 0 ] && [ "${I_SEL[i]}" -eq 1 ] && [ "${I_KIND[i]}" = "$1" ] \
            && { [ -z "${2:-}" ] || [ "${I_ID[i]}" = "$2" ]; }; then
            return 0
        fi
    done
    return 1
}

n_chosen=0
for s in "${I_SEL[@]}"; do n_chosen=$((n_chosen + s)); done
if [ "$n_chosen" -eq 0 ]; then printf '  %sNothing selected.%s\n\n' "$YELLOW" "$R"; exit 0; fi

# ------------------------------------------------ 3. Build the task list

# Tools first: later steps need git, npx, python, bun and LaTeX.
pkg_tasks=0
if [ "$PM" = apt-get ] && { chosen tool-pkg || chosen tool-pip || { chosen tool-bun && ! has unzip; }; }; then
    add_task 'Tools' 'Package lists' proc "${SUDO}apt-get update -y"
fi
for sec in 'Tools' 'Job-search tools'; do
    for ((i = 0; i < ${#I_HDR[@]}; i++)); do
        [ "${I_HDR[i]}" -eq 0 ] && [ "${I_SEL[i]}" -eq 1 ] && [ "${I_SEC[i]}" = "$sec" ] || continue
        case "${I_KIND[i]}" in
            tool-pkg)
                pk=$(pkgs_for "${I_ID[i]}")
                if [ -z "$PM" ] || [ -z "$pk" ]; then
                    add_task "$sec" "${I_LABEL[i]}" proc 'false' "install ${I_LABEL[i]} (not packaged for ${PM:-this system})"
                    continue
                fi
                pkg_tasks=$((pkg_tasks + 1))
                add_task "$sec" "${I_LABEL[i]}" proc "$(pkg_cmd "$pk")" '' 'already installed|is already the newest|nothing to do'
                ;;
            tool-bun)
                cmd='curl -fsSL https://bun.sh/install | bash'
                if ! has unzip && [ -n "$PM" ]; then cmd="$(pkg_cmd unzip) && $cmd"; pkg_tasks=$((pkg_tasks + 1)); fi
                add_task "$sec" 'Bun' proc "$cmd"
                ;;
        esac
    done
done

reload_path() {
    if [ "$DRY" -eq 1 ]; then RES_STATUS=DRY RES_DETAIL='would add ~/.local/bin and ~/.bun/bin to PATH'; return; fi
    local d
    for d in "$HOME/.local/bin" "$HOME/.bun/bin"; do
        case ":$PATH:" in *":$d:"*) ;; *) [ -d "$d" ] && PATH="$d:$PATH" ;; esac
    done
    export PATH
    hash -r
}
if [ "${#T_LABEL[@]}" -gt 0 ]; then add_task "${T_SEC[${#T_SEC[@]} - 1]}" 'Reload PATH' fn reload_path; fi

# Marketplaces and plugins
markets=('anthropics/claude-plugins-official')
plugins=()
for ((i = 0; i < ${#I_HDR[@]}; i++)); do
    [ "${I_HDR[i]}" -eq 0 ] && [ "${I_SEL[i]}" -eq 1 ] && [ "${I_KIND[i]}" = plugin ] || continue
    plugins+=("$i")
    repo=${I_X[i]#*|}
    case " ${markets[*]} " in *" $repo "*) ;; *) markets+=("$repo") ;; esac
done
if [ "${#plugins[@]}" -gt 0 ]; then
    for m in "${markets[@]}"; do
        add_task 'Marketplaces' "$m" proc "claude plugin marketplace add $m" '' 'already'
    done
    for i in "${plugins[@]}"; do
        add_task 'Plugins' "${I_ID[i]}" proc "claude plugin install ${I_ID[i]} --scope user" '' 'already'
    done
fi

# Skills
fail_npx() { RES_STATUS=FAIL RES_DETAIL='npx not found; install Node.js, then: npx skills add vercel-labs/skills --skill find-skills -g -a claude-code'; }
if chosen skill-npx; then
    if [ "$HAS_NPX" -eq 1 ] || chosen tool-pkg node; then
        add_task 'Skills' 'find-skills' proc 'npx -y skills add vercel-labs/skills --skill find-skills -g -a claude-code -y'
    else
        add_task 'Skills' 'find-skills' fn fail_npx
    fi
fi
for ((i = 0; i < ${#I_HDR[@]}; i++)); do
    [ "${I_HDR[i]}" -eq 0 ] && [ "${I_SEL[i]}" -eq 1 ] && [ "${I_KIND[i]}" = skill-raw ] || continue
    dest="$CLAUDE_DIR/skills/${I_ID[i]}/SKILL.md"
    add_task 'Skills' "${I_ID[i]}" proc "mkdir -p '${dest%/*}' && curl -fsSL '${I_X[i]}' -o '$dest'" "download -> $(tilde "$dest")"
done

# Projects
skip_job() { RES_STATUS=SKIP RES_DETAIL="already at $(tilde "$JOB_DIR")"; }
fail_git() { RES_STATUS=FAIL RES_DETAIL='git not found; tick Git under Tools and re-run'; }
if chosen project ai-job-search; then
    if [ "$HAS_JOB" -eq 1 ]; then
        add_task 'Projects' 'ai-job-search' fn skip_job
    elif [ "$HAS_GIT" -eq 0 ] && ! chosen tool-pkg git; then
        add_task 'Projects' 'ai-job-search' fn fail_git
    else
        add_task 'Projects' 'ai-job-search' proc "git clone https://github.com/ai-job-search-dev/ai-job-search.git '$JOB_DIR'"
    fi
fi

# Job-search tools that depend on the installs and the clone above
if chosen tool-pip; then
    pk=$(pkgs_for pip)
    if [ -n "$pk" ]; then
        # Distro packages: Debian/Ubuntu and Fedora block `pip install --user` (PEP 668)
        pkg_tasks=$((pkg_tasks + 1))
        add_task 'Job-search tools' 'pypdf + openpyxl' proc "$(pkg_cmd "$pk")" '' 'already installed|nothing to do'
    else
        add_task 'Job-search tools' 'pypdf + openpyxl' proc 'python3 -m pip install --user pypdf openpyxl'
    fi
fi
fail_portals() { RES_STATUS=FAIL RES_DETAIL='ai-job-search is not cloned; tick it under Projects'; }
if chosen tool-portals; then
    if [ "$HAS_JOB" -eq 1 ] || chosen project ai-job-search; then
        add_task 'Job-search tools' 'Portal CLIs' proc "cd '$JOB_DIR' && python3 tools/install_portal_clis.py"
    else
        add_task 'Job-search tools' 'Portal CLIs' fn fail_portals
    fi
fi

# Settings
settings_json() {
    local parts=() i en='' km='' sep='' hc="$ISLED --agent-hook claude"
    if chosen settings-base; then
        parts+=('"theme": "dark", "inputNeededNotifEnabled": true, "agentPushNotifEnabled": true')
    fi
    if chosen settings-hooks; then
        parts+=("\"hooks\": {
            \"PermissionRequest\": [{ \"hooks\": [{ \"type\": \"command\", \"command\": \"$hc\", \"timeout\": 600 }] }],
            \"Notification\": [{ \"hooks\": [{ \"type\": \"command\", \"command\": \"$hc\" }] }],
            \"Stop\": [{ \"hooks\": [{ \"type\": \"command\", \"command\": \"$hc\" }] }] }")
    fi
    if [ "${#plugins[@]}" -gt 0 ]; then
        for i in "${plugins[@]}"; do
            en+="$sep\"${I_ID[i]}\": true"
            km+="$sep\"${I_X[i]%%|*}\": { \"source\": { \"source\": \"github\", \"repo\": \"${I_X[i]#*|}\" } }"
            sep=', '
        done
        parts+=("\"enabledPlugins\": { $en }" "\"extraKnownMarketplaces\": { $km }")
    fi
    local IFS=','
    printf '{ %s }' "${parts[*]}"
}
apply_settings() {
    merge_json "$CLAUDE_DIR/settings.json" "$(settings_json)"
    if [ "$RES_STATUS" = OK ] && chosen settings-hooks && [ "$HAS_ISLED" -eq 0 ]; then
        RES_DETAIL='isled missing: hooks will fail until it is installed'
    fi
}
apply_local() { merge_json "$CLAUDE_DIR/settings.local.json" '{ "permissions": { "allow": ["WebFetch(domain:raw.githubusercontent.com)"] } }'; }
apply_lock() {
    local p="$HOME/.agents/.skill-lock.json" extra=''
    [ -f "$p" ] || extra='"version": 3, "skills": {},'
    merge_json "$p" "{ $extra \"dismissed\": { \"findSkillsPrompt\": true }, \"lastSelectedAgents\": [
        \"amp\", \"antigravity\", \"cline\", \"codex\", \"cursor\", \"deepagents\", \"firebender\",
        \"gemini-cli\", \"github-copilot\", \"kimi-cli\", \"opencode\", \"warp\", \"claude-code\" ] }"
}
if chosen settings-base || chosen settings-hooks || [ "${#plugins[@]}" -gt 0 ]; then
    add_task 'Settings' 'settings.json' fn apply_settings
fi
chosen settings-local && add_task 'Settings' 'settings.local.json' fn apply_local
chosen settings-lock  && add_task 'Settings' '.skill-lock.json' fn apply_lock

# ------------------------------------------------ 4. Run
# Ask for the sudo password up front: tasks run with output captured and no terminal.
if [ -n "$SUDO" ] && [ "$pkg_tasks" -gt 0 ] && [ "$DRY" -eq 0 ]; then
    printf '  %s!%s %ssudo is needed for package installs.%s\n' "$YELLOW" "$R" "$GRAY" "$R"
    cursor on
    sudo -v </dev/tty || printf '  %s%s sudo failed; package installs will fail.%s\n' "$RED" "$G_FAIL" "$R"
    cursor off
fi
verb='Installing'; [ "$DRY" -eq 1 ] && verb='Dry run:'
printf '  %s%s%s %s%d steps%s\n' "$WHITE" "$verb" "$R" "$CYAN" "${#T_LABEL[@]}" "$R"
run_tasks
show_summary

# ------------------------------------------------ 5. Next steps
if [ "$DRY" -eq 0 ]; then
    printf "\n  %sNext: run 'claude' and log in.%s\n" "$GREEN" "$R"
    if chosen plugin claude-hud@claude-hud; then
        printf '        %sThen run /claude-hud:setup inside Claude Code to enable the HUD status line.%s\n' "$GREEN" "$R"
    fi
    if chosen project ai-job-search; then
        printf '\n  %sai-job-search: cd %s; claude, then run /setup%s\n' "$GREEN" "$(tilde "$JOB_DIR")" "$R"
        missing=()
        python_ok || missing+=('Python 3.10+')
        bun_ok || missing+=('Bun (https://bun.sh)')
        has lualatex || missing+=('LaTeX: lualatex/xelatex (TeX Live)')
        if [ "${#missing[@]}" -gt 0 ]; then
            printf '    %sMissing prerequisites: %s%s\n' "$YELLOW" "$(printf '%s, ' "${missing[@]}" | sed 's/, $//')" "$R"
        fi
        printf '    %s/setup writes personal data (CV, salary) into tracked files.%s\n' "$YELLOW" "$R"
        printf '    %sNever push this clone to a public repo. Use a private repo if you push it anywhere.%s\n' "$YELLOW" "$R"
    fi
fi
echo
