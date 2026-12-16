#!/usr/bin/env bash
#   resume.sh <KEY> <REPO>
#   Prints KEY's latest sdlc run state (from stage.sh) and whether its worktree, branch and open PR still exist.
#   Exit 1 when no run state exists for KEY.
python3 -I - "$@" <<'PY'
import glob, json, os, re, subprocess, sys

key, repo = sys.argv[1:3]
home = os.environ.get("SDLC_KIT_HOME") or os.path.expanduser("~/.claude/sdlc-kit")
states = []
for path in glob.glob(os.path.join(home, "runs", "*.json")):
    try:
        d = json.load(open(path))
    except Exception:
        continue
    if d.get("recipe") == "sdlc" and d.get("item") == key:
        states.append(d)
if not states:
    print("none")
    sys.exit(1)
d = max(states, key=lambda s: s.get("updated_at") or 0)

def out(*cmd):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
    except Exception:
        return ""
    return r.stdout.strip() if r.returncode == 0 else ""

wt = os.path.join(repo, ".claude", "worktrees", key)
on_branch = out("git", "-C", wt, "rev-parse", "--abbrev-ref", "HEAD") == key if os.path.isdir(wt) else False
branch = out("git", "-C", repo, "rev-parse", "--verify", "--quiet", f"refs/heads/{key}")
if not d.get("repo"):
    m = re.search(r"github\.com[:/]+([^/]+/[^/]+?)(?:\.git)?/?$", out("git", "-C", repo, "remote", "get-url", "origin"))
    d["repo"] = m.group(1) if m else None
pr = "unknown (no GitHub origin in REPO)"
if d.get("repo"):
    try:
        r = subprocess.run(["gh", "pr", "list", "--repo", d["repo"], "--head", key, "--state", "open", "--json", "url", "--jq", ".[0].url"], capture_output=True, text=True, timeout=30)
        pr = (r.stdout.strip() or "none") if r.returncode == 0 else "unknown (gh unavailable)"
    except Exception:
        pr = "unknown (gh unavailable)"

print(f"stage: {d.get('stage')}")
print(f"result: {d.get('result') or '-'}")
print(f"worktree: {wt if on_branch else 'missing'}")
print(f"branch: {key if branch else 'missing'}")
print(f"pr: {pr}")
print(f"note: {d.get('note') or '-'}")
PY
