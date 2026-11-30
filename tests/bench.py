#!/usr/bin/env python3
"""Sandboxed performance benchmark for install-claude-code.sh.

Each run starts the installer inside a bubblewrap sandbox:

  - no network (all namespaces unshared), read-only /usr, private /tmp
  - a throwaway HOME, seeded with an existing settings.json and an isled stub
  - PATH limited to stub commands plus a fixed set of real core tools, so
    the result does not depend on what is installed on the host

The stubs stand in for everything that would touch the network or the
system: claude, npx, git, curl, sudo and the package managers. They log
every call and can sleep to simulate slow commands (--delay).

Scenarios (pick with --scenario, default all):

  help          --help                   startup floor
  dry-plain     --all --dry-run, piped   plan and settings diff only
  install-plain --all, piped             full install, no animation
  rerun-plain   --all, piped, 2nd run    idempotent re-run (settings untouched)
  install-tty   --all in a terminal      full install with animations
  noanim-tty    --all --no-anim in a pty full install, terminal, no animation

Every run is checked (exit code, output, files written) before it counts.

Usage:
  python3 tests/bench.py                  # 5 runs of every scenario
  python3 tests/bench.py -n 10 --scenario install-plain install-tty
  python3 tests/bench.py --delay 50       # each stub call takes 50 ms
  python3 tests/bench.py --json out.json  # also write raw timings
  python3 tests/bench.py --keep           # keep sandbox dirs for inspection

Needs: Linux, bubblewrap (`bwrap`), python3.
"""

import argparse
import hashlib
import json
import os
import pty
import shutil
import statistics
import struct
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

try:
    import fcntl
    import termios
except ImportError:  # pragma: no cover - Linux only
    fcntl = termios = None

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "install-claude-code.sh"
SANDBOX_HOME = "/home/sandbox"

# Real tools visible inside the sandbox (everything else comes from stubs)
CORE_TOOLS = [
    "bash", "sh", "python3", "cat", "cp", "date", "dirname", "basename", "env",
    "grep", "head", "id", "mkdir", "mktemp", "rm", "sed", "sleep", "tail", "tput",
    "tr", "wc", "touch", "chmod", "ls", "readlink", "uname",
]

PLUGINS = [
    "caveman@caveman", "claude-hud@claude-hud", "filetree@claude-code-filetree",
    "savvy-progress@claude-kit", "graphify@dead-claude-skills",
    "reflexion@context-engineering-kit", "humanizer@humanizer", "rust-anything@rust-anything",
]

STUB_PRELUDE = r"""#!/bin/sh
printf '%s\n' "$(basename "$0") $*" >> "$STUB_LOG"
[ "${STUB_DELAY:-0}" = 0 ] || sleep "$STUB_DELAY"
"""

STUBS = {
    "claude": r"""
case "$*" in
    --version)                  echo "9.9.9 (Claude Code)" ;;
    "plugin marketplace list")  echo "Configured marketplaces:" ;;
    "plugin list")              echo "Installed plugins:" ;;
    *)                          echo "ok: $*" ;;
esac
""",
    "npx": r"""
mkdir -p "$HOME/.claude/skills/find-skills"
echo "added find-skills"
""",
    "git": r"""
# git clone <url> <dir>
[ "$1" = clone ] || exit 0
mkdir -p "$3/tools"
echo "print('portal CLIs installed')" > "$3/tools/install_portal_clis.py"
""",
    "curl": r"""
# curl ... -o <file> writes a stub file; otherwise print a no-op installer script
out=''
prev=''
for a in "$@"; do
    [ "$prev" = -o ] && out=$a
    prev=$a
done
if [ -n "$out" ]; then
    mkdir -p "$(dirname "$out")"
    echo "stub download" > "$out"
else
    echo 'mkdir -p "$HOME/.bun/bin"; echo bun installed'
fi
""",
    "sudo": r"""
[ "$1" = -v ] && exit 0
exec "$@"
""",
    "apt-get": "echo \"apt-get $*\"\n",
}


# ---------------------------------------------------------------- sandbox

def check_bwrap():
    if not shutil.which("bwrap"):
        sys.exit("bwrap not found. Install bubblewrap (e.g. sudo apt-get install bubblewrap).")
    probe = subprocess.run(
        ["bwrap", "--ro-bind", "/usr", "/usr", "--symlink", "usr/bin", "/bin",
         "--symlink", "usr/lib", "/lib", "--symlink", "usr/lib64", "/lib64",
         "--proc", "/proc", "--dev", "/dev", "--unshare-all", "--uid", "0", "--gid", "0",
         "/usr/bin/true"],
        capture_output=True, text=True)
    if probe.returncode != 0:
        sys.exit("bwrap cannot create a sandbox here (user namespaces disabled?):\n" + probe.stderr)


class Sandbox:
    """A throwaway sandbox root: stub bin dir, core tools dir and a seeded HOME."""

    def __init__(self, delay_ms):
        self.dir = Path(tempfile.mkdtemp(prefix="claude-setup-bench-"))
        self.delay = f"{delay_ms / 1000:.3f}" if delay_ms else "0"
        self.stub = self.dir / "stub"
        self.tools = self.dir / "tools"
        self.home = self.dir / "home"
        self.stub.mkdir()
        self.tools.mkdir()
        for name, body in STUBS.items():
            p = self.stub / name
            p.write_text(STUB_PRELUDE + body)
            p.chmod(0o755)
        for tool in CORE_TOOLS:
            real = shutil.which(tool, path="/usr/bin:/bin")
            if real:
                (self.tools / tool).symlink_to(os.path.realpath(real))
        self.reset_home()

    def reset_home(self):
        if self.home.exists():
            shutil.rmtree(self.home)
        (self.home / ".claude").mkdir(parents=True)
        (self.home / ".local/bin").mkdir(parents=True)
        (self.home / ".tmp").mkdir()
        (self.home / ".claude/settings.json").write_text(
            json.dumps({"model": "opus", "enabledPlugins": {"other@market": True}}, indent=2) + "\n")
        isled = self.home / ".local/bin/isled"
        isled.write_text("#!/bin/sh\nexit 0\n")
        isled.chmod(0o755)
        self.stub_log.write_text("")

    @property
    def stub_log(self):
        return self.home / ".tmp/stub-calls.log"

    def command(self, args, tty):
        env = {
            "HOME": SANDBOX_HOME,
            "PATH": "/stub:/tools",
            "TMPDIR": f"{SANDBOX_HOME}/.tmp",
            "LANG": "C.UTF-8",
            "TERM": "xterm-256color" if tty else "dumb",
            "STUB_LOG": f"{SANDBOX_HOME}/.tmp/stub-calls.log",
            "STUB_DELAY": self.delay,
        }
        cmd = [
            "bwrap",
            "--ro-bind", "/usr", "/usr",
            "--symlink", "usr/bin", "/bin",
            "--symlink", "usr/lib", "/lib",
            "--symlink", "usr/lib64", "/lib64",
            "--proc", "/proc",
            "--dev", "/dev",
            "--tmpfs", "/tmp",
            "--ro-bind", str(self.stub), "/stub",
            "--ro-bind", str(self.tools), "/tools",
            "--ro-bind", str(SCRIPT), "/work/install-claude-code.sh",
            "--bind", str(self.home), SANDBOX_HOME,
            "--chdir", SANDBOX_HOME,
            "--unshare-all",
            "--uid", "0", "--gid", "0",
            "--die-with-parent",
            "--clearenv",
        ]
        for k, v in env.items():
            cmd += ["--setenv", k, v]
        # Run under a wrapper shell whose `times` builtin reports the CPU used by the
        # whole installer process tree (getrusage outside cannot see past bwrap's PID namespace).
        wrapper = ('/tools/bash /work/install-claude-code.sh "$@"; rc=$?; '
                   'times > "$HOME/.tmp/times"; exit $rc')
        return cmd + ["/tools/bash", "-c", wrapper, "bench"] + list(args)

    def snapshot(self):
        """Hash of every file under HOME except the scratch dir."""
        h = hashlib.sha256()
        for p in sorted(self.home.rglob("*")):
            rel = p.relative_to(self.home)
            if rel.parts[0] == ".tmp" or not p.is_file():
                continue
            h.update(str(rel).encode() + b"\0" + p.read_bytes())
        return h.hexdigest()

    def cleanup(self):
        shutil.rmtree(self.dir, ignore_errors=True)


# ---------------------------------------------------------------- running

def run_plain(cmd):
    p = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout + p.stderr


def run_tty(cmd, cols=120, rows=50):
    master, slave = pty.openpty()
    if fcntl and termios:
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
    p = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave, start_new_session=True)
    os.close(slave)
    chunks = []

    def reader():
        while True:
            try:
                data = os.read(master, 65536)
            except OSError:
                break
            if not data:
                break
            chunks.append(data)

    t = threading.Thread(target=reader, daemon=True)
    t.start()
    rc = p.wait(timeout=600)
    t.join(timeout=5)
    os.close(master)
    return rc, b"".join(chunks).decode("utf-8", "replace")


def parse_times(path):
    """CPU seconds (user + system) of the installer's children, from bash `times` output."""
    def secs(tok):  # e.g. 0m1.234s
        m, s = tok.rstrip("s").split("m")
        return int(m) * 60 + float(s)
    try:
        lines = path.read_text().split("\n")
        user, system = lines[1].split()
        return secs(user) + secs(system)
    except (OSError, IndexError, ValueError):
        return float("nan")


def measure(sb, fn, *a):
    times = sb.home / ".tmp/times"
    times.unlink(missing_ok=True)
    t0 = time.perf_counter()
    rc, out = fn(*a)
    wall = time.perf_counter() - t0
    return rc, out, wall, parse_times(times)


# ---------------------------------------------------------------- checks

class CheckFailed(Exception):
    pass


def expect(cond, msg):
    if not cond:
        raise CheckFailed(msg)


def check_installed(sb, out):
    expect("0 failed" in out, "summary does not report 0 failed")
    s = json.loads((sb.home / ".claude/settings.json").read_text())
    expect(s.get("theme") == "dark", "theme not set")
    expect(s.get("model") == "opus", "existing key 'model' was lost")
    expect(s["enabledPlugins"].get("other@market") is True, "existing plugin entry was lost")
    missing = [p for p in PLUGINS if p not in s["enabledPlugins"]]
    expect(not missing, f"plugins not enabled: {missing}")
    expect(set(s.get("hooks", {})) == {"PermissionRequest", "Notification", "Stop"}, "hooks missing")
    local = json.loads((sb.home / ".claude/settings.local.json").read_text())
    expect("WebFetch(domain:raw.githubusercontent.com)" in local["permissions"]["allow"], "WebFetch rule missing")
    lock = json.loads((sb.home / ".agents/.skill-lock.json").read_text())
    expect(lock["dismissed"]["findSkillsPrompt"] is True, "skill-lock not written")
    expect((sb.home / ".claude/skills/bibtex-tool/SKILL.md").is_file(), "bibtex-tool not downloaded")
    expect((sb.home / "ai-job-search/tools").is_dir(), "ai-job-search not cloned")


def stub_calls(sb):
    return len([l for l in sb.stub_log.read_text().splitlines() if l.strip()])


# ---------------------------------------------------------------- scenarios

def scenario_help(sb):
    sb.reset_home()
    rc, out, wall, cpu = measure(sb, run_plain, sb.command(["--help"], tty=False))
    expect(rc == 0, f"exit {rc}")
    expect("Usage" in out or "Options:" in out, "help text missing")
    return wall, cpu, stub_calls(sb)


def scenario_dry_plain(sb):
    sb.reset_home()
    before = sb.snapshot()
    rc, out, wall, cpu = measure(sb, run_plain, sb.command(["--all", "--dry-run"], tty=False))
    expect(rc == 0, f"exit {rc}\n{out[-600:]}")
    expect("would run. Nothing was changed." in out, "dry-run summary missing")
    expect(sb.snapshot() == before, "dry run changed files in HOME")
    return wall, cpu, stub_calls(sb)


def scenario_install_plain(sb):
    sb.reset_home()
    rc, out, wall, cpu = measure(sb, run_plain, sb.command(["--all"], tty=False))
    expect(rc == 0, f"exit {rc}\n{out[-600:]}")
    check_installed(sb, out)
    return wall, cpu, stub_calls(sb)


def scenario_rerun_plain(sb):
    sb.reset_home()
    rc, out = run_plain(sb.command(["--all"], tty=False))
    expect(rc == 0, f"first run exit {rc}\n{out[-600:]}")
    before = sb.snapshot()
    sb.stub_log.write_text("")
    rc, out, wall, cpu = measure(sb, run_plain, sb.command(["--all"], tty=False))
    expect(rc == 0, f"exit {rc}\n{out[-600:]}")
    expect(out.count("already up to date") == 3, "settings files were not reported up to date")
    # the re-run may re-download bibtex-tool (same content); settings must be byte-identical
    after = sb.snapshot()
    expect(after == before, "re-run changed files in HOME")
    return wall, cpu, stub_calls(sb)


def scenario_install_tty(sb, extra=()):
    sb.reset_home()
    rc, out, wall, cpu = measure(sb, run_tty, sb.command(["--all", *extra], tty=True))
    expect(rc == 0, f"exit {rc}")
    clean = out.replace("\x1b[K", "")
    check_installed(sb, clean)
    return wall, cpu, stub_calls(sb)


def scenario_noanim_tty(sb):
    return scenario_install_tty(sb, extra=("--no-anim",))


SCENARIOS = {
    "help": scenario_help,
    "dry-plain": scenario_dry_plain,
    "install-plain": scenario_install_plain,
    "rerun-plain": scenario_rerun_plain,
    "install-tty": scenario_install_tty,
    "noanim-tty": scenario_noanim_tty,
}


# ---------------------------------------------------------------- report

def fmt(sec):
    return f"{sec * 1000:8.0f}"


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("-n", "--runs", type=int, default=5, help="timed runs per scenario (default 5)")
    ap.add_argument("--warmup", type=int, default=1, help="untimed runs per scenario first (default 1)")
    ap.add_argument("--delay", type=int, default=0, help="milliseconds each stub call sleeps (default 0)")
    ap.add_argument("--scenario", nargs="+", choices=list(SCENARIOS), help="scenarios to run (default all)")
    ap.add_argument("--json", metavar="FILE", help="write raw timings as JSON")
    ap.add_argument("--keep", action="store_true", help="keep the sandbox directory")
    args = ap.parse_args()

    if not SCRIPT.is_file():
        sys.exit(f"{SCRIPT} not found")
    check_bwrap()
    names = args.scenario or list(SCENARIOS)
    sb = Sandbox(args.delay)
    results = {}
    failed = False

    print(f"install-claude-code.sh benchmark  runs={args.runs}  warmup={args.warmup}  stub delay={args.delay} ms")
    print(f"sandbox: {sb.dir}\n")
    print(f"{'scenario':<15}{'min ms':>9}{'median':>9}{'mean':>9}{'max':>9}{'stdev':>9}{'cpu ms':>9}{'calls':>7}")
    print("-" * 76)
    try:
        for name in names:
            fn = SCENARIOS[name]
            walls, cpus, calls = [], [], 0
            try:
                for _ in range(args.warmup):
                    fn(sb)
                for _ in range(args.runs):
                    wall, cpu, calls = fn(sb)
                    walls.append(wall)
                    cpus.append(cpu)
            except CheckFailed as e:
                failed = True
                print(f"{name:<15}FAILED: {e}")
                continue
            except subprocess.TimeoutExpired:
                failed = True
                print(f"{name:<15}FAILED: timed out")
                continue
            sd = statistics.stdev(walls) if len(walls) > 1 else 0.0
            print(f"{name:<15}{fmt(min(walls))} {fmt(statistics.median(walls))} {fmt(statistics.mean(walls))}"
                  f" {fmt(max(walls))} {fmt(sd)} {fmt(statistics.mean(cpus))}{calls:>7}")
            results[name] = {"wall_s": walls, "cpu_s": cpus, "stub_calls": calls}
    finally:
        if args.keep:
            print(f"\nkept sandbox: {sb.dir}")
        else:
            sb.cleanup()

    print("\ncpu ms = user + system time of the installer and everything it ran (mean); calls = stub invocations per run")
    if args.json:
        Path(args.json).write_text(json.dumps({
            "runs": args.runs, "warmup": args.warmup, "stub_delay_ms": args.delay, "results": results,
        }, indent=2) + "\n")
        print(f"wrote {args.json}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
