#!/usr/bin/env bash
#   stage.sh <stage> <ITEM> [--recipe sdlc|agent-team|stc-mode] [--round N] [--note TEXT]
#   Writes run state to $SDLC_KIT_HOME/runs/<run_id>.json; in a factory run also records the stage for sdlc-factory. Never fails.
[ -n "${2:-}" ] || exit 0
G="${SDLC_GUARD_DIR:-/tmp/sdlc-guard}"
if [ -f "$G/$2.unattended" ]; then
  H="${SDLC_FACTORY_HOME:-$HOME/.claude/sdlc-factory}"
  mkdir -p "$H/stage" && echo "$1" > "$H/stage/$2"
fi
python3 -I - "$@" <<'PY' 2>/dev/null
import json, os, re, subprocess, sys, time

stage, item, *rest = sys.argv[1:]
recipe, round_, note = "sdlc", None, None
while rest:
    flag, *rest = rest
    if flag == "--recipe" and rest:
        recipe, *rest = rest
    elif flag == "--round" and rest:
        round_, *rest = rest
    elif flag == "--note" and rest:
        note, *rest = rest

guard = os.environ.get("SDLC_GUARD_DIR", "/tmp/sdlc-guard")
home = os.environ.get("SDLC_KIT_HOME") or os.path.expanduser("~/.claude/sdlc-kit")
runs = os.path.join(home, "runs")
run_id = re.sub(r"[^A-Za-z0-9._-]+", "-", os.environ.get("SOUS_RUN_ID") or f"{recipe}-{item}").strip("-.")
path = os.path.join(runs, run_id + ".json")

try:
    url = subprocess.run(["git", "remote", "get-url", "origin"], capture_output=True, text=True, timeout=5).stdout.strip()
except Exception:
    url = ""
m = re.search(r"github\.com[:/]+([^/]+/[^/]+?)(?:\.git)?/?$", url)

try:
    previous = json.load(open(path))
except Exception:
    previous = {}
if round_ is not None:
    round_ = int(round_)
else:
    round_ = previous.get("round")

marker = {"agent-team": f"team-{item}.away", "stc-mode": f"stc-mode-{item}.run"}.get(recipe, f"{item}.unattended")
state = {
    "run_id": run_id,
    "recipe": recipe,
    "session_id": os.environ.get("CLAUDE_SESSION_ID") or None,
    "item": item,
    "repo": m.group(1) if m else None,
    "stage": stage,
    "round": round_,
    "away": os.path.exists(os.path.join(guard, marker)),
    "updated_at": int(time.time() * 1000),
    "result": stage if stage in ("done", "failed", "parked", "stopped") else None,
    "note": note,
}
os.makedirs(runs, exist_ok=True)
tmp = path + ".tmp"
json.dump(state, open(tmp, "w"))
os.replace(tmp, path)
PY
exit 0
