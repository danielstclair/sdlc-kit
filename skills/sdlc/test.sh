#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2120,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
STAGE="$PLUGIN/skills/sdlc/stage.sh"
T="$(mktemp -d)"
export PLUGIN STAGE T
export SDLC_KIT_HOME="$T/kit" SDLC_FACTORY_HOME="$T/factory" SDLC_GUARD_DIR="$T/guard"
unset SOUS_RUN_ID CLAUDE_SESSION_ID
R="$SDLC_KIT_HOME/runs"
fails=0
check() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
trap 'rm -rf "$T"' EXIT

mkdir -p "$SDLC_GUARD_DIR" "$T/repo"
git -C "$T/repo" init -q -b main
git -C "$T/repo" remote add origin git@github.com:example-org/demo-app.git
cd "$T/repo" || exit 1

# j FILE EXPR: evaluate a python expression over the parsed JSON object d
j() { python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));sys.exit(0 if eval(sys.argv[2]) else 1)' "$1" "$2"; }

echo "# stage.sh run state"
check "exits 0" 'bash $STAGE preflight WEB-12'
F="$R/sdlc-WEB-12.json"
check "writes runs/<recipe>-<ITEM>.json" '[ -f $F ]'
check "valid JSON" 'python3 -c "import json,sys;json.load(open(sys.argv[1]))" $F'
check "exact keys" 'j $F "sorted(d)==sorted(\"run_id recipe session_id item repo stage round away updated_at result note\".split())"'
check "defaults" 'j $F "d[\"run_id\"]==\"sdlc-WEB-12\" and d[\"recipe\"]==\"sdlc\" and d[\"item\"]==\"WEB-12\" and d[\"stage\"]==\"preflight\" and d[\"session_id\"] is None and d[\"round\"] is None and d[\"away\"] is False and d[\"result\"] is None and d[\"note\"] is None"'
check "repo parsed from ssh url" 'j $F "d[\"repo\"]==\"example-org/demo-app\""'
check "updated_at epoch ms int" 'j $F "type(d[\"updated_at\"]) is int and abs(d[\"updated_at\"]-$(date +%s)*1000)<120000"'
check "no factory stage file without unattended" '[ ! -e $SDLC_FACTORY_HOME/stage/WEB-12 ]'

echo "# repo url forms"
git remote set-url origin https://github.com/example-org/other-app.git
bash $STAGE ci WEB-12
check "https url, .git stripped" 'j $F "d[\"repo\"]==\"example-org/other-app\""'
check "repeat overwrites same file" '[ "$(ls $R | wc -l | tr -d " ")" = 1 ] && j $F "d[\"stage\"]==\"ci\""'
git remote remove origin
bash $STAGE ci WEB-12
check "no origin -> repo null" 'j $F "d[\"repo\"] is None"'
O="$(mktemp -d)"; git -C "$O" init -q; git -C "$O" remote add origin git@github.com:org/elsewhere.git
bash $STAGE ci WEB-12 --dir "$O"
check "--dir names the repo, not the cwd" 'j $F "d[\"repo\"]==\"org/elsewhere\""'
mkdir -p "$SDLC_FACTORY_HOME"; printf "WEB-12\t%s\tb\n" "$O" > "$SDLC_FACTORY_HOME/queue"
bash $STAGE ci WEB-12
check "factory queue dir names the repo" 'j $F "d[\"repo\"]==\"org/elsewhere\""'
rm -rf "$O" "$SDLC_FACTORY_HOME/queue"
git remote add origin git@github.com:example-org/demo-app.git

echo "# recipe, round, run id"
bash $STAGE cook WEB-13 --recipe agent-team --round 2
F2="$R/agent-team-WEB-13.json"
check "recipe flag names the file" 'j $F2 "d[\"recipe\"]==\"agent-team\" and d[\"run_id\"]==\"agent-team-WEB-13\" and d[\"round\"]==2 and type(d[\"round\"]) is int"'
bash $STAGE pass WEB-13 --recipe agent-team
check "round carried from previous file" 'j $F2 "d[\"round\"]==2 and d[\"stage\"]==\"pass\""'
bash $STAGE pass WEB-13 --recipe agent-team --round 3
check "round overwritten" 'j $F2 "d[\"round\"]==3"'
bash $STAGE cook "feat/x y" --recipe agent-team
check "ITEM sanitized in run_id, kept in item" 'j "$R/agent-team-feat-x-y.json" "d[\"item\"]==\"feat/x y\" and d[\"run_id\"]==\"agent-team-feat-x-y\""'
SOUS_RUN_ID=run-abc123 CLAUDE_SESSION_ID=sess-0001 bash $STAGE implementing WEB-14
check "SOUS_RUN_ID and CLAUDE_SESSION_ID" 'j $R/run-abc123.json "d[\"run_id\"]==\"run-abc123\" and d[\"session_id\"]==\"sess-0001\" and d[\"item\"]==\"WEB-14\""'

SOUS_RUN_ID="../x" bash $STAGE ci WEB-19
check "SOUS_RUN_ID sanitized, stays in runs/" '[ -f $R/x.json ] && [ ! -e $T/kit/x.json ]'

echo "# away and result"
touch "$SDLC_GUARD_DIR/WEB-15.unattended"
bash $STAGE implementing WEB-15
check "unattended -> away true" 'j $R/sdlc-WEB-15.json "d[\"away\"] is True"'
check "factory stage file still written" '[ "$(cat $SDLC_FACTORY_HOME/stage/WEB-15)" = implementing ]'
touch "$SDLC_GUARD_DIR/team-WEB-16.away"
bash $STAGE cook WEB-16 --recipe agent-team
check "team away marker -> away true for agent-team" 'j $R/agent-team-WEB-16.json "d[\"away\"] is True"'
bash $STAGE cook WEB-16
check "team away marker ignored for sdlc" 'j $R/sdlc-WEB-16.json "d[\"away\"] is False"'
for s in "done" failed parked stopped; do
  bash $STAGE $s WEB-17
  check "result=$s" 'j $R/sdlc-WEB-17.json "d[\"result\"]==\"'$s'\" and d[\"stage\"]==\"'$s'\""'
done
bash $STAGE ci WEB-17
check "non-terminal stage -> result null" 'j $R/sdlc-WEB-17.json "d[\"result\"] is None"'

echo "# robustness"
bash $STAGE 'we"ird\stage' 'A"B\C'
check "quotes and backslashes stay valid JSON" 'j "$R/sdlc-A-B-C.json" "d[\"item\"]==\"A\\\"B\\\\C\" and d[\"stage\"]==\"we\\\"ird\\\\stage\""'
check "no temp files left behind" '[ -z "$(ls -A $R | grep -v "\.json$")" ]'
echo x > "$T/afile"
check "never fails: runs dir uncreatable" 'SDLC_KIT_HOME=$T/afile bash $STAGE ci WEB-18'

echo "# pause note"
bash $STAGE ci WEB-20 --note "done: PR; next: review loop"
check "--note stored" 'j $R/sdlc-WEB-20.json "d[\"note\"]==\"done: PR; next: review loop\" and d[\"stage\"]==\"ci\""'
bash $STAGE fixing-review WEB-20
check "next stage clears note" 'j $R/sdlc-WEB-20.json "d[\"note\"] is None"'

echo "# resume.sh"
RESUME="$PLUGIN/skills/sdlc/resume.sh"
mkdir -p "$T/bin"
printf '#!/bin/sh\necho https://github.com/example-org/demo-app/pull/7\n' > "$T/bin/gh"
chmod +x "$T/bin/gh"
export RESUME
check "no state -> exit 1" '! bash $RESUME WEB-30 $T/repo >/dev/null'
git commit -q --allow-empty -m init
bash $STAGE implementing WEB-30 --note "next: tests"
out=$(PATH="$T/bin:$PATH" bash $RESUME WEB-30 $T/repo)
check "prints stage and note" 'grep -qx "stage: implementing" <<<"$out" && grep -qx "note: next: tests" <<<"$out"'
check "missing worktree and branch" 'grep -qx "worktree: missing" <<<"$out" && grep -qx "branch: missing" <<<"$out"'
check "open PR from gh" 'grep -qx "pr: https://github.com/example-org/demo-app/pull/7" <<<"$out"'
git worktree add -q -b WEB-30 "$T/repo/.claude/worktrees/WEB-30"
SOUS_RUN_ID=run-later bash $STAGE ci WEB-30
out=$(PATH="$T/bin:$PATH" bash $RESUME WEB-30 $T/repo)
check "newest state wins across run ids" 'grep -qx "stage: ci" <<<"$out" && grep -qx "note: -" <<<"$out"'
check "worktree and branch found" 'grep -qx "worktree: $T/repo/.claude/worktrees/WEB-30" <<<"$out" && grep -qx "branch: WEB-30" <<<"$out"'
mkdir -p "$T/nogh"
printf '#!/bin/sh\nexit 1\n' > "$T/nogh/gh"
chmod +x "$T/nogh/gh"
out=$(PATH="$T/nogh:$PATH" bash $RESUME WEB-30 $T/repo)
check "gh failure -> pr unknown, never none" 'grep -qx "pr: unknown (gh unavailable)" <<<"$out"'
printf '#!/bin/sh\nexit 0\n' > "$T/bin/gh"
out=$(PATH="$T/bin:$PATH" bash $RESUME WEB-30 $T/repo)
check "gh ok with no PR -> pr none" 'grep -qx "pr: none" <<<"$out"'
jq '.repo = null' "$SDLC_KIT_HOME/runs/run-later.json" > "$T/r.json" && mv "$T/r.json" "$SDLC_KIT_HOME/runs/run-later.json"
out=$(PATH="$T/bin:$PATH" bash $RESUME WEB-30 $T/repo)
check "no recorded repo -> taken from REPO's origin" 'grep -qx "pr: none" <<<"$out"'
bash $STAGE ci WEB-31 --recipe agent-team
check "agent-team state ignored" '! bash $RESUME WEB-31 $T/repo >/dev/null'

echo "# patch-id.sh"
PID="$PLUGIN/skills/sdlc/patch-id.sh" P="$T/pid"
export PID P
g() { git -C "$P" -c user.name=t -c user.email=t@t "$@"; }
git init -q -b main "$P"
printf 'x\n' > "$P/c.txt"; g add c.txt; g commit -q -m init
g checkout -q -b WEB-40
printf 'feature\n' > "$P/f.txt"; printf 'feat\n' > "$P/c.txt"; g commit -q -am f; g add f.txt; g commit -q -m f2
g update-ref refs/remotes/origin/main main
id1=$(bash $PID $P main)
check "prints a patch-id" '[ ${#id1} = 40 ]'
check "record stores it, check says same" '[ "$(bash $PID $P main record WEB-40)" = "$id1" ] && [ "$(bash $PID $P main check WEB-40)" = same ]'
check "no recorded verdict → none" '[ "$(bash $PID $P main check WEB-41)" = none ]'
check "usage on a missing KEY" '! bash $PID $P main check 2>/dev/null'
check "no change against base → exit 1, nothing recorded" 'g update-ref refs/remotes/origin/WEB-40 WEB-40 && ! bash $PID $P WEB-40 record WEB-42 2>/dev/null && [ ! -e $SDLC_KIT_HOME/patch-id/WEB-42 ]'
g checkout -q main; printf 'other\n' > "$P/o.txt"; g add o.txt; g commit -q -m other; g update-ref refs/remotes/origin/main main
g checkout -q WEB-40; g merge -q --no-edit origin/main
check "same id after merging an unrelated base commit" '[ "$(bash $PID $P main)" = "$id1" ] && [ "$(bash $PID $P main check WEB-40)" = same ]'
printf 'feature fixed\n' > "$P/f.txt"; g commit -q -am fix
id2=$(bash $PID $P main)
check "new id after a fix commit" '[ "$id2" != "$id1" ] && [ "$(bash $PID $P main check WEB-40)" = changed ]'
check "changed leaves a stale marker" '[ -f $SDLC_KIT_HOME/patch-id/WEB-40.stale ]'
check "refresh refuses while stale" 'bash $PID $P main refresh WEB-40 >/dev/null 2>&1; [ $? = 3 ] && [ "$(bash $PID $P main check WEB-40)" = changed ]'
check "record clears the stale marker" '[ "$(bash $PID $P main record WEB-40)" = "$id2" ] && [ ! -e $SDLC_KIT_HOME/patch-id/WEB-40.stale ] && [ "$(bash $PID $P main check WEB-40)" = same ]'
printf 'feature fixed again\n' > "$P/f.txt"; g commit -q -am fix2
id3=$(bash $PID $P main)
check "refresh re-records after a kit fix commit (no check in between)" '[ "$(bash $PID $P main refresh WEB-40)" = "$id3" ] && [ "$(bash $PID $P main check WEB-40)" = same ]'
check "refresh records nothing without a verdict" 'bash $PID $P main refresh WEB-42 >/dev/null; [ "$(bash $PID $P main check WEB-42)" = none ]'
check "proof verdict is kept apart from self-review" 'bash $PID $P main record WEB-40 proof >/dev/null && [ "$(bash $PID $P main check WEB-40 proof)" = same ] && [ "$(bash $PID $P main check WEB-43)" = none ]'
check "a 5th arg other than proof is usage" '! bash $PID $P main check WEB-40 nope 2>/dev/null'
check "clear forgets the verdict" 'bash $PID clear WEB-40 && [ "$(bash $PID $P main check WEB-40)" = none ]'
check "clear forgets the proof verdict too" '[ "$(bash $PID $P main check WEB-40 proof)" = none ]'
check "proof changed is stale apart from self-review" 'bash $PID $P main record WEB-40 proof >/dev/null; bash $PID $P main record WEB-40 >/dev/null; printf "p\\n" > $P/p.txt; g add p.txt; g commit -q -m p; [ "$(bash $PID $P main check WEB-40 proof)" = changed ] && ! bash $PID $P main refresh WEB-40 proof 2>/dev/null && bash $PID $P main refresh WEB-40 >/dev/null'
check "clear removes stale markers" 'bash $PID clear WEB-40 && [ -z "$(ls $SDLC_KIT_HOME/patch-id | grep WEB-40)" ]'
g checkout -q main; printf 'main\n' > "$P/c.txt"; g commit -q -am clash; g update-ref refs/remotes/origin/main main
g checkout -q WEB-40; g merge -q --no-edit origin/main >/dev/null 2>&1
printf 'feat+main\n' > "$P/c.txt"; g commit -q -am resolve
check "new id after a conflict resolution" '[ "$(bash $PID $P main)" != "$id3" ]'

echo "# asks.sh"
ASKS="$PLUGIN/skills/sdlc/asks.sh"
export ASKS
add() { bash $ASKS add "$@"; }
approval='{"words":"Merge each one myself once its review is fixed and CI is green","kind":"approval","actions":["merge"],"targets":["example-org/demo-app"],"conditions":["review fixed","CI green"],"source":"How should the PRs merge?"}'
check "add prints the first id" '[ "$(add <<<"$approval")" = A1 ]'
check "ledger keyed by the repo, words verbatim" 'jq -e ".ledger == \"repo-example-org_demo-app\" and .asks[0].words == \"Merge each one myself once its review is fixed and CI is green\" and .asks[0].status == \"open\" and .asks[0].repo == \"example-org/demo-app\"" $SDLC_KIT_HOME/asks/repo-example-org_demo-app.json >/dev/null'
check "add refuses an unknown kind" '! add <<<"{\"words\":\"x\",\"kind\":\"wish\"}" 2>/dev/null'
check "add refuses empty words" '! add <<<"{\"words\":\"\",\"kind\":\"goal\"}" 2>/dev/null'
check "unmet conditions → exit 1, each named" 'out=$(bash $ASKS check merge example-org/demo-app#15); [ $? = 1 ] && grep -q "unmet: review fixed" <<<"$out" && grep -q "unmet: CI green" <<<"$out"'
check "other repo → none, exit 0" '[ "$(bash $ASKS check merge org/other#15)" = none ]'
check "other action → none" '[ "$(bash $ASKS check push example-org/demo-app@main)" = none ]'
check "meet by index and by text" 'bash $ASKS meet A1 2 example-org/demo-app#15 --sha aaaaaaaa1 --evidence "ci.sh wait pass" >/dev/null && bash $ASKS meet A1 "review fixed" example-org/demo-app#15 --sha aaaaaaaa1 --evidence "deep review, fixes pushed" >/dev/null'
check "all met at that head → exit 0" 'out=$(bash $ASKS check merge example-org/demo-app#15 --sha aaaaaaaa1); [ $? = 0 ] && grep -q "met:   CI green — ci.sh wait pass" <<<"$out"'
check "met at an older head → unmet" 'out=$(bash $ASKS check merge example-org/demo-app#15 --sha bbbbbbbb2); [ $? = 1 ] && grep -q "met at aaaaaaa, head is now bbbbbbb" <<<"$out"'
check "conditions are met per target" '! bash $ASKS check merge example-org/demo-app#16 >/dev/null'
check "meet needs evidence" '! bash $ASKS meet A1 1 example-org/demo-app#16 2>/dev/null'
check "meet on a missing condition fails" '! bash $ASKS meet A1 9 example-org/demo-app#16 --evidence x 2>/dev/null'
check "prohibition blocks its action" 'add <<<"{\"words\":\"never push to build\",\"kind\":\"prohibition\",\"actions\":[\"push\"],\"targets\":[\"example-org/demo-app@build\"]}" >/dev/null; out=$(bash $ASKS check push example-org/demo-app@build); [ $? = 1 ] && grep -q prohibited <<<"$out"'
check "pattern with * matches" 'add --ledger other <<<"{\"words\":\"no releases this week\",\"kind\":\"prohibition\",\"actions\":[\"release\"],\"targets\":[\"example-org/*\"]}" >/dev/null; ! bash $ASKS check release example-org/demo-app#3 >/dev/null'
check "check reads every ledger" 'out=$(bash $ASKS check release example-org/demo-app#3); grep -q "\[other\]" <<<"$out"'
check "withdraw closes it" 'bash $ASKS withdraw A1 --ledger other --evidence "user: releases are fine again" >/dev/null && [ "$(bash $ASKS check release example-org/demo-app#3)" = none ]'
check "satisfy needs an open ask" 'bash $ASKS satisfy A2 --evidence done >/dev/null && ! bash $ASKS satisfy A2 --evidence again 2>/dev/null'
check "list shows open asks only; --all shows closed" '[ "$(bash $ASKS list --json | jq length)" = 1 ] && [ "$(bash $ASKS list --all --json | jq length)" = 2 ]'
check "open lists every ledger for this repo" 'bash $ASKS open | grep -q "^A1 approval \[repo-example-org_demo-app\]"'
check "hook: SessionStart context names the open asks" 'jq -cn --arg d "$T/repo" "{cwd:\$d}" | bash $ASKS hook | jq -e ".hookSpecificOutput.hookEventName == \"SessionStart\" and (.hookSpecificOutput.additionalContext | contains(\"review fixed\"))" >/dev/null'
check "hook: silent with nothing open" 'bash $ASKS satisfy A1 --evidence merged >/dev/null; [ -z "$(jq -cn --arg d "$T/repo" "{cwd:\$d}" | bash $ASKS hook)" ]'
check "SDLC_ASKS_LEDGER names the ledger" 'SDLC_ASKS_LEDGER=sdlc-WEB-1 add <<<"{\"words\":\"x\",\"kind\":\"goal\"}" >/dev/null && [ -f $SDLC_KIT_HOME/asks/sdlc-WEB-1.json ]'

echo "# merge-gate.sh"
GATE="$PLUGIN/skills/sdlc/merge-gate.sh" MARK="$PLUGIN/skills/review/reviewed.sh"
mkdir -p "$T/gatebin"
cat > "$T/gatebin/gh" <<'EOF'
#!/usr/bin/env bash
jqx=. prev=
for a in "$@"; do [ "$prev" = --jq ] && jqx=$a; prev=$a; done
case "$*" in
  "pr view"*) [ -n "${GATE_PR_FAIL:-}" ] && exit 1
    echo "{\"number\":15,\"url\":\"https://github.com/example-org/demo-app/pull/15\",\"headRefOid\":\"${GATE_HEAD:-head1111}\",\"baseRefName\":\"${GATE_BASE:-build}\"}" | jq -r "$jqx" ;;
  *compare/*) echo "{\"merge_base_commit\":{\"sha\":\"${GATE_MB:-mb000000}\"}}" | jq -r "$jqx" ;;
  *branches/*) echo "{\"protected\":${GATE_PROTECTED:-false}}" | jq -r "$jqx" ;;
  "api repos/"*) echo '{"default_branch":"build"}' | jq -r "$jqx" ;;
esac
EOF
chmod +x "$T/gatebin/gh"
export GATE MARK GP="$T/gatebin:$PATH"
gate() { jq -cn --arg c "$1" --arg d "$T/repo" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}' | PATH=$GP bash $GATE; }
rm -rf "$SDLC_KIT_HOME/asks"
check "silent for other commands" '[ -z "$(gate "gh pr view 15")" ] && [ -z "$(gate "git merge --no-edit origin/main")" ]'
check "merge into the default branch without a review → deny" 'gate "gh pr merge 15 --squash" | jq -e ".hookSpecificOutput.permissionDecision == \"deny\" and (.hookSpecificOutput.permissionDecisionReason | contains(\"no review\"))" >/dev/null'
bash $MARK mark example-org/demo-app 15 deep head1111 mb000000 >/dev/null
check "review marker on the current head → allowed" '[ -z "$(gate "gh pr merge 15 --squash --repo example-org/demo-app")" ]'
check "head moved since the review → deny" 'GATE_HEAD=head2222 gate "gh pr merge 15 --squash" | grep -q "stale: reviewed head111"'
check "review over a different range → deny" 'GATE_MB=mb999999 gate "gh pr merge 15" | grep -q "review the whole range"'
check "feature base, unprotected → no review needed" '[ -z "$(GATE_HEAD=head3333 GATE_BASE=feature gate "gh pr merge 15")" ]'
check "protected base needs a review" 'GATE_HEAD=head3333 GATE_BASE=release GATE_PROTECTED=true gate "gh pr merge 15" | grep -q deny'
add <<<"$approval" >/dev/null
check "unmet ask condition → deny naming it" 'gate "gh pr merge 15 --squash" | jq -r .hookSpecificOutput.permissionDecisionReason | grep -q "unmet: review fixed"'
check "API merge is gated" 'gate "gh api -X PUT repos/example-org/demo-app/pulls/15/merge" | grep -q "unmet: CI green"'
check "release merge.sh --head is gated" 'gate "bash /p/skills/release/merge.sh example-org/demo-app 15 --head head1111" | grep -q deny'
check "merge.sh --dry-run is not a merge" '[ -z "$(gate "bash /p/skills/release/merge.sh example-org/demo-app 15 --dry-run")" ]'
check "quoted subject does not hide the PR" 'gate "gh pr merge --subject \"fix 15 things\" 15" | grep -q deny'
bash $ASKS meet A1 1 example-org/demo-app#15 --sha head1111 --evidence "deep review" >/dev/null
bash $ASKS meet A1 2 example-org/demo-app#15 --sha head1111 --evidence "ci pass" >/dev/null
check "conditions met and reviewed → allowed" '[ -z "$(gate "gh pr merge 15 --squash")" ]'
check "unresolvable PR → deny (fails closed)" 'GATE_PR_FAIL=1 gate "gh pr merge 15" | grep -q "could not resolve"'
check "GraphQL merge mutation → deny" 'gate "gh api graphql -f query=\"mutation{mergePullRequest(input:{}){clientMutationId}}\"" | grep -q GraphQL'
check "SDLC_MERGE_GATE=off in the hook env → allowed" '[ -z "$(GATE_HEAD=head9999 SDLC_MERGE_GATE=off gate "gh pr merge 15")" ]'
check "SDLC_MERGE_GATE=off in the command does not count" 'GATE_HEAD=head9999 gate "SDLC_MERGE_GATE=off gh pr merge 15" | grep -q deny'
check "hooks.json wires the gate and the SessionStart asks hook" 'jq -e "[.hooks.PreToolUse[].hooks[].command] | any(test(\"merge-gate.sh\"))" $PLUGIN/hooks/hooks.json >/dev/null && jq -e ".hooks.SessionStart[0].matcher == \"resume|compact\"" $PLUGIN/hooks/hooks.json >/dev/null'

echo "# stations"
SJ="$PLUGIN/skills/sdlc/stations.json" AJ="$PLUGIN/skills/agent-team/stations.json"
export SJ AJ
shape='
import json,sys
d=json.load(open(sys.argv[1]))
assert d["version"]==1
ids=[s["id"] for s in d["stations"]]
assert len(ids)==len(set(ids))
for s in d["stations"]:
    assert all(k in s for k in ("id","label","sub","gate")) and isinstance(s["gate"],bool)
assert d["start"] in ids and d["end"] in ids
for l in d["legs"]:
    assert l["from"] in ids and l["to"] in ids and l["kind"] in ("main","loop","shortcut")
need=sys.argv[2].split(",")
assert all(n in ids for n in need)
kinds={l["kind"] for l in d["legs"]}
if len(sys.argv)>3: assert {"loop","shortcut"}<=kinds
'
check "sdlc stations valid" 'python3 -c "$shape" $SJ preflight,implementing,at-the-pass,pr-open,ci,fixing-review,done'
check "agent-team stations valid with loop and shortcut" 'python3 -c "$shape" $AJ read-order,explore,plan,cook,pass,prove,done x'
check "agent-team has prove->cook loop and pass->done shortcut" 'python3 -c "import json,sys;L={(l[\"from\"],l[\"to\"],l[\"kind\"]) for l in json.load(open(sys.argv[1]))[\"legs\"]};sys.exit(0 if {(\"pass\",\"prove\",\"main\"),(\"prove\",\"cook\",\"loop\"),(\"prove\",\"done\",\"main\"),(\"pass\",\"done\",\"shortcut\")}<=L else 1)" $AJ'
check "agent-team has pass->cook loop" 'python3 -c "import json,sys;d=json.load(open(sys.argv[1]));sys.exit(0 if any(l[\"from\"]==\"pass\" and l[\"to\"]==\"cook\" and l[\"kind\"]==\"loop\" for l in d[\"legs\"]) else 1)" $AJ'
check "agent-team has read-order->cook shortcut" 'python3 -c "import json,sys;d=json.load(open(sys.argv[1]));sys.exit(0 if any(l[\"from\"]==\"read-order\" and l[\"to\"]==\"cook\" and l[\"kind\"]==\"shortcut\" for l in d[\"legs\"]) else 1)" $AJ'

echo "# tracker.sh sous detection"
TR="$PLUGIN/skills/sdlc/tracker.sh"
mkdir -p "$T/bin" "$T/sousrepo"
cat > "$T/bin/sous" <<'EOF'
#!/usr/bin/env bash
[ "$1" = projects ] && { echo '[]'; exit 0; }
case "$2" in
  LOC-1) echo '{"id":"LOC-1","project":"LOC"}' ;;
  DEMO-2) echo '{"id":"DEMO-2","project":"DEMO","jira_key":"DEMO-2"}' ;;
  *) echo "sous: No project" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/bin/sous"
export TR SP="$T/bin:$PATH"
check "local Sous task → sous" '[ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/repo" LOC-1)" = sous ]'
check "local Sous task beats Issue tracker: jira" 'echo "Issue tracker: jira" > $T/sousrepo/AGENTS.md; [ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/sousrepo" LOC-1)" = sous ]'
check "Jira-mirrored Sous task → jira" '[ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/repo" DEMO-2)" = jira ]'
check "unknown to Sous → repo setting" 'echo "Issue tracker: linear" > $T/sousrepo/AGENTS.md; [ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/sousrepo" ENG-3)" = linear ]'
check "no key skips Sous" '[ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/repo")" = jira ]'
check "SDLC_TRACKER beats Sous" '[ "$(PATH=$SP SDLC_TRACKER=jira bash $TR "$T/repo" LOC-1)" = jira ]'
check "SDLC_TRACKER=sous" '[ "$(SDLC_TRACKER=sous bash $TR "$T/repo")" = sous ]'
check "Issue tracker: sous" 'echo "- **Issue tracker:** Sous" > $T/sousrepo/AGENTS.md; [ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/sousrepo")" = sous ]'
check "Jira-mirrored Sous task beats Issue tracker: sous" '[ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/sousrepo" DEMO-2)" = jira ]'

echo "# tracker.sh .claude/sdlc.json"
mkdir -p "$T/cfgrepo/.claude" && git -C "$T/cfgrepo" init -q
check "sdlc.json tracker beats Issue tracker line" 'echo "Issue tracker: jira" > $T/cfgrepo/AGENTS.md; echo "{\"tracker\":\"Linear\"}" > $T/cfgrepo/.claude/sdlc.json; [ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/cfgrepo")" = linear ]'
check "Sous task beats sdlc.json" '[ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/cfgrepo" LOC-1)" = sous ]'
check "sdlc.json without tracker → Issue tracker line" 'echo "{\"jira\":{\"project\":\"P\"}}" > $T/cfgrepo/.claude/sdlc.json; [ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/cfgrepo")" = jira ]'

echo "# preflight.sh sous"
PF="$PLUGIN/skills/sdlc/preflight.sh"
mkdir -p "$T/badbin"
printf '#!/bin/sh\nexit 1\n' > "$T/badbin/sous"
chmod +x "$T/badbin/sous"
export PF
check "sous CLI works → OK" 'PATH=$SP SDLC_TRACKER=sous bash $PF "$T/repo" | grep -q "^OK    tracker: sous"'
check "sous CLI failing → FAIL" 'out=$(PATH=$T/badbin:$PATH SDLC_TRACKER=sous bash $PF "$T/repo"); [ $? = 1 ] && grep -q "^FAIL  sous CLI missing or failing" <<<"$out"'

echo "# preflight.sh config and version"
mkdir -p "$T/ghbin" "$T/home/.claude/plugins"
cat > "$T/ghbin/gh" <<'STUB'
#!/usr/bin/env bash
[ "$1" = auth ] && exit 0
[ "$1" = api ] && { printf '{"version":"%s"}' "$GH_LATEST" | base64; exit 0; }
exit 1
STUB
chmod +x "$T/ghbin/gh"
echo '{"sdlc-kit":{"source":{"source":"github","repo":"o/sdlc-kit"}}}' > "$T/home/.claude/plugins/known_marketplaces.json"
running=$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json")
export running GB="$T/ghbin:$PATH"
check "invalid sdlc.json → FAIL" 'echo "{\"tracker\":\"trello\"}" > $T/cfgrepo/.claude/sdlc.json; out=$(HOME=$T/home PATH=$GB SDLC_TRACKER=github GH_LATEST=$running bash $PF "$T/cfgrepo"); [ $? = 1 ] && grep -q "^FAIL  .*sdlc.json is invalid" <<<"$out"'
check "valid sdlc.json → OK" 'echo "{\"tracker\":\"github\"}" > $T/cfgrepo/.claude/sdlc.json; HOME=$T/home PATH=$GB SDLC_TRACKER=github GH_LATEST=$running bash $PF "$T/cfgrepo" > $T/pf.out; grep -q "^OK    config " $T/pf.out'
check "newer published version → WARN" 'HOME=$T/home PATH=$GB SDLC_TRACKER=github GH_LATEST=99.0.0 bash $PF "$T/cfgrepo" | grep -q "^WARN  sdlc-kit $running is running, 99.0.0 is published"'
check "same version → no WARN" '! HOME=$T/home PATH=$GB SDLC_TRACKER=github GH_LATEST=$running bash $PF "$T/cfgrepo" | grep -q "is published"'

echo "# docs"
check "plugin manifests share one version" '[ "$(jq -r .version $PLUGIN/.claude-plugin/plugin.json)" = "$(jq -r .version $PLUGIN/.codex-plugin/plugin.json)" ]'
check "agent-team SKILL.md calls stage.sh --recipe agent-team" 'grep -q "stage.sh" $PLUGIN/skills/agent-team/SKILL.md && grep -qF -- "--recipe agent-team" $PLUGIN/skills/agent-team/SKILL.md'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
