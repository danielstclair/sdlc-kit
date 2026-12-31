#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034,SC2120,SC2329
set -uo pipefail

PLUGIN="$(cd "$(dirname "$0")/../.." && pwd)"
STAGE="$PLUGIN/skills/sdlc/stage.sh"
T="$(mktemp -d)"
export PLUGIN STAGE T
export SDLC_KIT_HOME="$T/kit" SDLC_FACTORY_HOME="$T/factory" SDLC_GUARD_DIR="$T/guard" SDLC_CONFIG_HOME="$T/userconfig"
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
check "a cook's done is still reporting until finish reads its report" 'bash $STAGE "done" WEB-15 && [ "$(cat $SDLC_FACTORY_HOME/stage/WEB-15)" = reporting ]'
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
check "the reviewed id is recorded apart from the verdict" 'bash $PID $P main record WEB-40 reviewed >/dev/null && [ "$(bash $PID $P main check WEB-40 reviewed)" = same ] && [ "$(bash $PID $P main check WEB-41 reviewed)" = none ]'
printf 'feature fixed again\n' > "$P/f.txt"; g commit -q -am fix2
id3=$(bash $PID $P main)
check "refresh re-records after a kit fix commit (no check in between)" '[ "$(bash $PID $P main refresh WEB-40)" = "$id3" ] && [ "$(bash $PID $P main check WEB-40)" = same ]'
check "refresh never moves the reviewed id, so a kit fix commit reads changed" '[ "$(bash $PID $P main check WEB-40 reviewed)" = changed ] && ! bash $PID $P main refresh WEB-40 reviewed 2>/dev/null && [ "$(bash $PID $P main check WEB-40 reviewed)" = changed ]'
printf '  feature fixed again\n' > "$P/f.txt"; g commit -q -am indent
check "a whitespace-only change is a new id" '[ "$(bash $PID $P main)" != "$id3" ]'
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
check "hook (agy): SessionStart injects systemMessage naming open asks" 'jq -cn --arg d "$T/repo" "{workspacePaths:[\$d]}" | bash $ASKS hook agy | jq -e ".injectSteps[0].systemMessage.systemMessage | contains(\"review fixed\")" >/dev/null'
check "hook: silent with nothing open" 'bash $ASKS satisfy A1 --evidence merged >/dev/null; [ -z "$(jq -cn --arg d "$T/repo" "{cwd:\$d}" | bash $ASKS hook)" ]'
check "hook (agy): empty JSON object with nothing open" '[ "$(jq -cn --arg d "$T/repo" "{cwd:\$d}" | bash $ASKS hook agy)" = "{}" ]'
check "SDLC_ASKS_LEDGER names the ledger" 'SDLC_ASKS_LEDGER=sdlc-WEB-1 add <<<"{\"words\":\"x\",\"kind\":\"goal\"}" >/dev/null && [ -f $SDLC_KIT_HOME/asks/sdlc-WEB-1.json ]'
check "an ask naming no action gates nothing" 'add <<<"{\"words\":\"do it all locally\",\"kind\":\"constraint\",\"targets\":[\"*\"],\"conditions\":[\"done locally\"]}" >/dev/null; [ "$(bash $ASKS check push example-org/demo-app@main)" = none ]'
check "* target gates only its own repo" 'add <<<"{\"words\":\"no pushes until proven\",\"kind\":\"constraint\",\"actions\":[\"push\"],\"targets\":[\"*\"],\"conditions\":[\"proven\"]}" >/dev/null; [ "$(bash $ASKS check push org/other@main)" = none ] && ! bash $ASKS check push example-org/demo-app@main >/dev/null'
check "no targets gates only its own repo" 'add --ledger sdlc-WEB-2 <<<"{\"words\":\"hold releases\",\"kind\":\"prohibition\",\"actions\":[\"release\"]}" >/dev/null; [ "$(bash $ASKS check release org/other#1)" = none ] && ! bash $ASKS check release example-org/demo-app#1 >/dev/null'
check "* from a repo-less ledger gates every repo" 'add --ledger loose --dir "$T" <<<"{\"words\":\"no publishing anywhere\",\"kind\":\"prohibition\",\"actions\":[\"publish\"],\"targets\":[\"*\"]}" >/dev/null; ! bash $ASKS check publish org/other >/dev/null'
check "no targets from a repo-less ledger gates nothing" 'add --ledger loose2 --dir "$T" <<<"{\"words\":\"hold merges\",\"kind\":\"prohibition\",\"actions\":[\"merge\"]}" >/dev/null; [ "$(bash $ASKS check merge org/other#2)" = none ]'
check "repo match ignores case" '! bash $ASKS check push Example-Org/Demo-App@main >/dev/null'
check "explicit target in another repo still gates there" 'add <<<"{\"words\":\"never push other main\",\"kind\":\"prohibition\",\"actions\":[\"push\"],\"targets\":[\"org/other@main\"]}" >/dev/null; ! bash $ASKS check push org/other@main >/dev/null'

echo "# asks.sh settle and the order of the list"
export main_kit="$SDLC_KIT_HOME" SDLC_KIT_HOME="$T/settlekit"
export LEDGER="$SDLC_KIT_HOME/asks/repo-example-org_demo-app.json" R1=example-org/demo-app
mkdir -p "$T/settle"
cat > "$T/settle/gh" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$T/settle/log"
[ -f "$T/settle/$3" ] && cat "$T/settle/$3"
EOF
chmod +x "$T/settle/gh"
ask_for() { jq -cn --arg k "$1" --argjson t "$2" --argjson c "${3:-[]}" '{words: "\($k) \($t)", kind: $k, actions: ["merge"], targets: $t, conditions: $c}' | bash "$ASKS" add >/dev/null; }
settle() { PATH="$T/settle:$PATH" bash "$ASKS" settle; }
st() { local id; for id in "$@"; do jq -r --arg id "$id" '.asks[] | select(.id == $id).status' "$LEDGER"; done | sort -u; }
ids() { grep -oE '^A[0-9]+' | tr '\n' ' '; }
ask_for approval "[\"$R1#1\",\"$R1#2\"]" '["reviewed"]'
ask_for approval "[\"$R1#1\",\"$R1#3\"]"
ask_for approval "[\"$R1#4\"]"
ask_for approval "[]"
ask_for approval "[\"$R1\"]"
ask_for approval "[\"$R1#1\",\"$R1@build\"]"
ask_for constraint "[\"$R1#1\"]"
ask_for prohibition "[\"$R1#1\"]"
ask_for goal "[\"$R1#1\"]"
order="A7 A8 A1 A2 A3 A4 A5 A6 A9 "
check "prohibitions and constraints are listed first, in text, JSON and open" '[ "$(bash $ASKS list | ids)" = "$order" ] && [ "$(bash $ASKS list --json | jq -r ".[].id" | ids)" = "$order" ] && [ "$(bash $ASKS open | ids)" = "$order" ]'
before=$(bash "$ASKS" check merge "$R1#2"); before_code=$?
limits=$(bash "$ASKS" limits "$R1")
check "when no PR can be read nothing is settled" '[ -z "$(settle)" ] && [ "$(st A1)" = open ] && [ -s $T/settle/log ]'
echo MERGED > "$T/settle/1"; echo CLOSED > "$T/settle/2"; echo OPEN > "$T/settle/3"
out=$(settle)
check "an approval whose PRs are all merged or closed is settled, and says so" '[ "$out" = "A1 settled [repo-example-org_demo-app]: $R1#1 merged, $R1#2 closed" ] && [ "$(st A1)" = settled ]'
check "an open PR, one that cannot be read, no target, a repo or a branch keep it open" '[ "$(st A2 A3 A4 A5 A6)" = open ]'
check "prohibitions, constraints and goals are never settled" '[ "$(st A7 A8 A9)" = open ]'
check "it leaves the lists" '! bash $ASKS open | grep -q "^A1 " && bash $ASKS list --all | grep -q "  settled: $R1#1 merged"'
: > "$T/settle/log"
after=$(PATH="$T/settle:$PATH" bash "$ASKS" check merge "$R1#2"); after_code=$?
check "settling turns no refusal into a pass" '[ $before_code = 1 ] && [ $after_code = 1 ] && grep -q "unmet: reviewed" <<<"$after" && [ "$(bash $ASKS limits $R1)" = "$limits" ]'
check "check asks nobody" '[ ! -s $T/settle/log ]'
cp "$LEDGER" "$T/same"
check "settling again changes nothing" '[ -z "$(settle)" ] && cmp -s $T/same $LEDGER'
check "a reopened PR takes evidence again, which opens the ask" 'bash $ASKS meet A1 1 $R1#2 --evidence reviewed >/dev/null && [ "$(st A1)" = open ] && bash $ASKS check merge $R1#2 >/dev/null'
settle >/dev/null
check "the user can still withdraw a settled one" '[ "$(st A1)" = settled ] && bash $ASKS withdraw A1 --evidence "drop it" >/dev/null && [ "$(st A1)" = withdrawn ]'
acting() { jq -cn --argjson a "$1" --arg t "$R1#1" '{words: "Merge #1 and then \($a)", kind: "approval", actions: $a, targets: [$t]}' | bash "$ASKS" add; }
more=$(acting '["merge","release"]') any=$(acting '["*"]') none=$(acting '[]') pushes=$(acting '["push","merge"]')
settle >/dev/null
check "an approval of anything beyond the merge or push outlives its PR" '[ "$(st $more $any $none)" = open ] && [ "$(st $pushes)" = settled ]'

echo "# asks.sh when two write at once"
mkdir -p "$T/racing"
cat > "$T/racing/jq" <<'EOF'
#!/usr/bin/env bash
PATH=${PATH#"$T/racing:"}
jq "$@"; code=$?
case "$*" in *"def over:"*) echo '{"words":"never lose this","kind":"prohibition"}' | bash "$ASKS" add >"$T/racing/id" ;; esac
exit $code
EOF
chmod +x "$T/racing/jq"
export ASKS
late=$(acting '["merge"]')
PATH="$T/racing:$T/settle:$PATH" bash "$ASKS" settle >/dev/null
check "an ask added while settle works is kept" '[ -s $T/racing/id ] && [ "$(st "$(cat $T/racing/id)")" = open ]'
check "and the next settle catches up" 'settle | grep -q "^$late settled"'
count=$(jq '.asks | length' "$LEDGER") writers=()
for n in 1 2 3 4 5 6 7 8; do ask_for goal "[\"$R1#$n\"]" & writers+=($!); done
wait "${writers[@]}"
check "asks added side by side are all kept" '[ "$(jq ".asks | length" $LEDGER)" = $((count + 8)) ]'
mkdir -p "$T/slow"
cat > "$T/slow/jq" <<'EOF'
#!/usr/bin/env bash
PATH=${PATH#"$T/slow:"}
case "$*" in *"asks +="*) touch "$T/slow/on"; sleep 2 ;; esac
exec jq "$@"
EOF
chmod +x "$T/slow/jq"
count=$(jq '.asks | length' "$LEDGER") writers=()
echo '{"words":"cut off","kind":"goal"}' > "$T/slow/ask"
(PATH="$T/slow:$PATH"; exec bash "$ASKS" add < "$T/slow/ask" >/dev/null 2>&1) & crashed=$!
until [ -e "$T/slow/on" ]; do sleep 0.1; done
disown "$crashed"; kill -9 "$crashed"
for n in $(seq 30); do ask_for prohibition "[\"$R1#$n\"]" & writers+=($!); done
wait "${writers[@]}"
check "thirty asks at once after a writer crashed are all kept" '[ "$(jq ".asks | length" $LEDGER)" = $((count + 30)) ] && [ "$(jq "[.asks[].id] | unique | length" $LEDGER)" = $((count + 30)) ]'
late=$(acting '["merge"]')
perl -MFcntl=:flock -e 'open(my $lock, ">>", shift); flock($lock, LOCK_EX); $| = 1; print "held\n"; sleep 120' "$LEDGER.lock" > "$T/holder" & holder=$!
until [ -s "$T/holder" ]; do sleep 0.1; done; SECONDS=0
check "settle leaves a ledger someone else is writing" '[ -z "$(settle)" ] && [ "$(st $late)" = open ]'
check "but a user's ask goes in all the same, and soon" 'held=$(acting "[\"merge\"]") && [ "$(st $held)" = open ] && [ $SECONDS -lt 20 ]'
disown "$holder"; kill -9 "$holder"
check "and the turn is free once its holder is killed" 'settle | grep -q "^$late settled"'
check "Claude Code settles in the background, beside the asks hook" 'jq -e ".hooks.SessionStart[0].hooks | any(.[]; .async == true and (.command | test(\"asks.sh.* settle\")))" $PLUGIN/hooks/hooks.json >/dev/null'
export SDLC_KIT_HOME="$main_kit"

echo "# merge-gate.sh"
GATE="$PLUGIN/skills/sdlc/merge-gate.sh" MARK="$PLUGIN/skills/review/reviewed.sh"
mkdir -p "$T/gatebin"
cat > "$T/gatebin/gh" <<'EOF'
#!/usr/bin/env bash
jqx=. prev=
for a in "$@"; do [ "$prev" = --jq ] && jqx=$a; prev=$a; done
case "$*" in
  "pr view"*) [ -n "${GATE_PR_FAIL:-}" ] || [ -n "${GATE_GRAPHQL_FAIL:-}" ] && exit 1
    echo "{\"number\":15,\"url\":\"https://github.com/example-org/demo-app/pull/15\",\"headRefOid\":\"${GATE_HEAD:-head1111}\",\"baseRefName\":\"${GATE_BASE:-build}\"}" | jq -r "$jqx" ;;
  *pulls/*) [ -n "${GATE_PR_FAIL:-}" ] && exit 1
    echo "{\"number\":15,\"html_url\":\"https://github.com/example-org/demo-app/pull/15\",\"head\":{\"sha\":\"${GATE_HEAD:-head1111}\"},\"base\":{\"ref\":\"${GATE_BASE:-build}\"}}" | jq -r "$jqx" ;;
  *compare/*) echo "{\"merge_base_commit\":{\"sha\":\"${GATE_MB:-mb000000}\"}}" | jq -r "$jqx" ;;
  "pr diff"*) printf 'diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@\n-old\n+%s\n' "${GATE_CHANGE:-new}" ;;
  *branches/*) echo "{\"protected\":${GATE_PROTECTED:-false}}" | jq -r "$jqx" ;;
  "api repos/"*) echo '{"default_branch":"build"}' | jq -r "$jqx" ;;
esac
EOF
chmod +x "$T/gatebin/gh"
export GATE MARK GP="$T/gatebin:$PATH"
gate() { jq -cn --arg c "$1" --arg d "$T/repo" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}' | PATH=$GP bash $GATE; }
rm -rf "$SDLC_KIT_HOME/asks"
bash "$PLUGIN/skills/guards/guards.sh" on asks review >/dev/null
check "silent for other commands" '[ -z "$(gate "gh pr view 15")" ] && [ -z "$(gate "git merge --no-edit origin/main")" ]'
check "merge into the default branch without a review → deny" 'gate "gh pr merge 15 --squash" | jq -e ".hookSpecificOutput.permissionDecision == \"deny\" and (.hookSpecificOutput.permissionDecisionReason | contains(\"no review\"))" >/dev/null'
PATH=$GP bash $MARK mark example-org/demo-app 15 deep head1111 mb000000 >/dev/null
check "review marker on the current head → allowed" '[ -z "$(gate "gh pr merge 15 --squash --repo example-org/demo-app")" ]'
check "head moved since the review with the same change → allowed" '[ -z "$(GATE_HEAD=head2222 GATE_MB=mb999999 gate "gh pr merge 15 --squash")" ]'
PATH=$GP bash $MARK mark example-org/demo-app 15 standard head1111 mb000000 1 >/dev/null
check "review with an open high finding → deny" 'gate "gh pr merge 15 --squash" | grep -q "high-severity finding"'
PATH=$GP bash $MARK mark example-org/demo-app 15 deep head1111 mb000000 >/dev/null

check "head moved since the review → deny" 'GATE_HEAD=head2222 GATE_CHANGE=other gate "gh pr merge 15 --squash" | grep -q "stale: reviewed head111"'
check "review over a different range → deny" 'GATE_MB=mb999999 GATE_CHANGE=other gate "gh pr merge 15" | grep -q "review the whole range"'
check "feature base, unprotected → no review needed" '[ -z "$(GATE_HEAD=head3333 GATE_BASE=feature gate "gh pr merge 15")" ]'
check "protected base needs a review" 'GATE_CHANGE=other GATE_HEAD=head3333 GATE_BASE=release GATE_PROTECTED=true gate "gh pr merge 15" | grep -q deny'
add <<<"$approval" >/dev/null
check "unmet ask condition → deny naming it" 'gate "gh pr merge 15 --squash" | jq -r .hookSpecificOutput.permissionDecisionReason | grep -q "unmet: review fixed"'
check "API merge is gated" 'gate "gh api -X PUT repos/example-org/demo-app/pulls/15/merge" | grep -q "unmet: CI green"'
check "release merge.sh --head is gated" 'gate "bash /p/skills/release/merge.sh example-org/demo-app 15 --head head1111" | grep -q deny'
check "merge.sh --dry-run is not a merge" '[ -z "$(gate "bash /p/skills/release/merge.sh example-org/demo-app 15 --dry-run")" ]'
check "quoted subject does not hide the PR" 'gate "gh pr merge --subject \"fix 15 things\" 15" | grep -q deny'
bash $ASKS meet A1 1 example-org/demo-app#15 --sha head1111 --evidence "deep review" >/dev/null
bash $ASKS meet A1 2 example-org/demo-app#15 --sha head1111 --evidence "ci pass" >/dev/null
check "conditions met and reviewed → allowed" '[ -z "$(gate "gh pr merge 15 --squash")" ]'
check "REST fallback resolves PR when GraphQL pr view fails" '[ -z "$(GATE_GRAPHQL_FAIL=1 gate "bash /p/skills/release/merge.sh example-org/demo-app 15 --head head1111")" ]'
check "unresolvable PR → deny (fails closed)" 'GATE_PR_FAIL=1 gate "gh pr merge 15" | grep -q "could not resolve"'
check "GraphQL merge mutation → deny" 'gate "gh api graphql -f query=\"mutation{mergePullRequest(input:{}){clientMutationId}}\"" | grep -q GraphQL'
check "SDLC_MERGE_GATE=off in the hook env → allowed" '[ -z "$(GATE_HEAD=head9999 SDLC_MERGE_GATE=off gate "gh pr merge 15")" ]'
check "SDLC_MERGE_GATE=off in the command does not count" 'GATE_HEAD=head9999 gate "SDLC_MERGE_GATE=off gh pr merge 15" | grep -q deny'
check "hooks.json wires the gate and the SessionStart asks hook" 'jq -e "[.hooks.PreToolUse[].hooks[].command] | any(test(\"merge-gate.sh\"))" $PLUGIN/hooks/hooks.json >/dev/null && jq -e ".hooks.SessionStart[0].matcher == \"resume|compact\"" $PLUGIN/hooks/hooks.json >/dev/null'
agy_gate() { jq -cn --arg c "$1" --arg d "$T/repo" --arg t "${2:-run_command}" '{toolCall:{name:$t,args:{CommandLine:$c}},cwd:$d}' | PATH=$GP bash $GATE agy; }
check "agy merge-gate: non-merge returns {}" '[ "$(agy_gate "gh pr view 15")" = "{}" ]'
check "agy merge-gate: non-run_command returns {}" '[ "$(agy_gate "gh pr merge 15" read_file)" = "{}" ]'
check "agy merge-gate: reviewed and met returns {}" '[ "$(agy_gate "gh pr merge 15 --squash")" = "{}" ]'
check "agy merge-gate: stale head denies with Antigravity protojson" 'GATE_HEAD=head2222 GATE_CHANGE=other agy_gate "gh pr merge 15 --squash" | jq -e ".decision == \"deny\" and (.reason | contains(\"Antigravity\")) and (has(\"hookSpecificOutput\") | not)" >/dev/null'
check "root hooks.json wires all four Antigravity hooks" 'jq -e "(.[\"sdlc-guard\"].PreToolUse[0].hooks[0].command | contains(\"guard.sh agy\")) and (.[\"sdlc-merge-gate\"].PreToolUse[0].hooks[0].command | contains(\"merge-gate.sh agy\")) and (.[\"sdlc-asks\"].SessionStart[0].command | contains(\"asks.sh hook agy\")) and (.[\"sdlc-on-pr-create\"].PostToolUse[0].hooks[0].command | contains(\"on-pr-create.sh agy\"))" $PLUGIN/hooks.json >/dev/null'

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
mkdir -p "$T/acliok" "$T/aclibad" "$T/minbin"
printf '#!/bin/sh\n[ "$*" = "jira auth status" ] && exit 0\nexit 1\n' > "$T/acliok/acli"
printf '#!/bin/sh\nexit 1\n' > "$T/aclibad/acli"
chmod +x "$T/acliok/acli" "$T/aclibad/acli"
for tool in bash jq git grep head tr ls dirname basename base64 cat sed awk mktemp date wc sort rm mkdir uname cp mv find; do
  ln -sf "$(command -v $tool)" "$T/minbin/$tool" 2>/dev/null
done
export AOK="$T/acliok:$SP" ABAD="$T/aclibad:$SP" NOACLI="$T/minbin"
check "no key skips Sous" '[ "$(PATH=$AOK SDLC_TRACKER= bash $TR "$T/repo")" = jira ]'
check "SDLC_TRACKER beats Sous" '[ "$(PATH=$SP SDLC_TRACKER=jira bash $TR "$T/repo" LOC-1)" = jira ]'
check "SDLC_TRACKER=sous" '[ "$(SDLC_TRACKER=sous bash $TR "$T/repo")" = sous ]'
check "Issue tracker: sous" 'echo "- **Issue tracker:** Sous" > $T/sousrepo/AGENTS.md; [ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/sousrepo")" = sous ]'
check "Jira-mirrored Sous task beats Issue tracker: sous" '[ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/sousrepo" DEMO-2)" = jira ]'

echo "# tracker.sh .claude/sdlc.json"
mkdir -p "$T/cfgrepo/.claude" && git -C "$T/cfgrepo" init -q
check "sdlc.json tracker beats Issue tracker line" 'echo "Issue tracker: jira" > $T/cfgrepo/AGENTS.md; echo "{\"tracker\":\"Linear\"}" > $T/cfgrepo/.claude/sdlc.json; [ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/cfgrepo")" = linear ]'
check "Sous task beats sdlc.json" '[ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/cfgrepo" LOC-1)" = sous ]'
check "sdlc.json without tracker → Issue tracker line" 'echo "{\"jira\":{\"project\":\"P\"}}" > $T/cfgrepo/.claude/sdlc.json; [ "$(PATH=$SP SDLC_TRACKER= bash $TR "$T/cfgrepo")" = jira ]'

echo "# config.sh"
CF="$PLUGIN/skills/sdlc/config.sh"
export CF
mkdir -p "$T/cfg2/.claude" "$T/cfg2/.sdlc" "$SDLC_CONFIG_HOME" && git -C "$T/cfg2" init -q
check "no files → {}" '[ "$(bash $CF "$T/cfg2")" = "{}" ] && [ -z "$(bash $CF files "$T/cfg2")" ]'
check "missing key prints nothing" '[ -z "$(bash $CF "$T/cfg2" .tracker)" ]'
echo '{"tracker":"jira","commands":{"test":"u-test","lint":"u-lint"}}' > "$SDLC_CONFIG_HOME/config.json"
echo '{"tracker":"linear","commands":{"test":"legacy-test"}}' > "$T/cfg2/.claude/sdlc.json"
echo '{"commands":{"test":"new-test"}}' > "$T/cfg2/.sdlc/config.json"
check "files lowest precedence first" '[ "$(bash $CF files "$T/cfg2" | sed -E "s#.*/(userconfig|cfg2)/#\1/#" | tr "\n" " ")" = "userconfig/config.json cfg2/.claude/sdlc.json cfg2/.sdlc/config.json " ]'
check ".sdlc/config.json beats .claude/sdlc.json" '[ "$(bash $CF "$T/cfg2" .commands.test)" = new-test ]'
check "objects merge deeply: user lint survives" '[ "$(bash $CF "$T/cfg2" .commands.lint)" = u-lint ]'
check "repo tracker beats user tracker" '[ "$(bash $CF "$T/cfg2" .tracker)" = linear ]'
check "--user reads only the user file" '[ "$(bash $CF "$T/cfg2" --user .commands.test)" = u-test ]'
check "--repo skips the user file" '[ -z "$(bash $CF "$T/cfg2" --repo .commands.lint)" ]'
check "objects print as compact JSON" '[ "$(bash $CF "$T/cfg2" --repo .commands)" = "{\"test\":\"new-test\"}" ]'
check "invalid file is skipped with a note" 'echo "not json" > $T/cfg2/.sdlc/config.json; out=$(bash $CF "$T/cfg2" .commands.test 2>$T/cf.err); [ "$out" = legacy-test ] && grep -q "skipping .*config.json" $T/cf.err'
git -C "$T/cfg2" commit -q --allow-empty -m init
git -C "$T/cfg2" worktree add -q "$T/cfg2-wt" -b wt
echo '{"commands":{"test":"main-test"}}' > "$T/cfg2/.sdlc/config.json"
check "worktree without .sdlc/config.json reads the main checkout's" '[ "$(bash $CF "$T/cfg2-wt" --repo .commands.test)" = main-test ]'
check "worktree without .claude/sdlc.json reads the main checkout's" '[ "$(bash $CF "$T/cfg2-wt" --repo .tracker)" = linear ]'
mkdir -p "$T/cfg2-wt/.sdlc" && echo '{"commands":{"test":"wt-test"}}' > "$T/cfg2-wt/.sdlc/config.json"
check "worktree .sdlc/config.json beats the main checkout's" '[ "$(bash $CF "$T/cfg2-wt" --repo .commands.test)" = wt-test ]'

echo "# tracker.sh config locations"
mkdir -p "$T/cfg3/.claude" "$T/cfg3/.sdlc" && git -C "$T/cfg3" init -q
check "user config tracker, nothing else → user-config" '[ "$(PATH=$NOACLI SDLC_TRACKER= bash $TR --source "$T/cfg3")" = "jira user-config" ]'
check "Issue tracker line beats user config" 'echo "Issue tracker: github" > $T/cfg3/AGENTS.md; [ "$(PATH=$NOACLI SDLC_TRACKER= bash $TR --source "$T/cfg3")" = "github AGENTS.md" ]'
check ".sdlc/config.json tracker beats the Issue tracker line" 'echo "{\"tracker\":\"Sous\"}" > $T/cfg3/.sdlc/config.json; [ "$(PATH=$NOACLI SDLC_TRACKER= bash $TR --source "$T/cfg3")" = "sous config.json" ]'
check ".sdlc/config.json tracker beats .claude/sdlc.json" 'echo "{\"tracker\":\"linear\"}" > $T/cfg3/.claude/sdlc.json; [ "$(PATH=$NOACLI SDLC_TRACKER= bash $TR --source "$T/cfg3")" = "sous config.json" ]'
rm -f "$SDLC_CONFIG_HOME/config.json"

echo "# tracker.sh file default"
mkdir -p "$T/bare" "$T/filecfg/.claude" && git -C "$T/bare" init -q && git -C "$T/filecfg" init -q
check "no config, acli missing → file" '[ "$(PATH=$NOACLI SDLC_TRACKER= bash $TR "$T/bare")" = file ]'
check "no config, acli not authed → file" '[ "$(PATH=$ABAD SDLC_TRACKER= bash $TR "$T/bare")" = file ]'
check "no config, acli authed → jira" '[ "$(PATH=$AOK SDLC_TRACKER= bash $TR "$T/bare")" = jira ]'
check "SDLC_TRACKER=file" '[ "$(PATH=$AOK SDLC_TRACKER=file bash $TR "$T/bare")" = file ]'
check "SDLC_TRACKER=file beats a Sous task" '[ "$(PATH=$AOK SDLC_TRACKER=file bash $TR "$T/bare" LOC-1)" = file ]'
check "Sous task beats the file default" '[ "$(PATH=$ABAD SDLC_TRACKER= bash $TR "$T/bare" LOC-1)" = sous ]'
check "sdlc.json tracker file beats authed acli" 'echo "{\"tracker\":\"file\"}" > $T/filecfg/.claude/sdlc.json; [ "$(PATH=$AOK SDLC_TRACKER= bash $TR "$T/filecfg")" = file ]'
check "sdlc.json tracker file is case-insensitive" 'echo "{\"tracker\":\"File\"}" > $T/filecfg/.claude/sdlc.json; [ "$(PATH=$AOK SDLC_TRACKER= bash $TR "$T/filecfg")" = file ]'
rm -f "$T/filecfg/.claude/sdlc.json"
check "Issue tracker: file in AGENTS.md" 'echo "Issue tracker: file" > $T/filecfg/AGENTS.md; [ "$(PATH=$AOK SDLC_TRACKER= bash $TR "$T/filecfg")" = file ]'
check "bold Issue tracker: File in CLAUDE.md" 'rm $T/filecfg/AGENTS.md; echo "- **Issue tracker:** File" > $T/filecfg/CLAUDE.md; [ "$(PATH=$AOK SDLC_TRACKER= bash $TR "$T/filecfg")" = file ]'
check "sdlc.json beats an Issue tracker line, which beats acli" 'echo "{\"tracker\":\"github\"}" > $T/filecfg/.claude/sdlc.json; [ "$(PATH=$AOK SDLC_TRACKER= bash $TR "$T/filecfg")" = github ]'
rm -f "$T/filecfg/.claude/sdlc.json" "$T/filecfg/CLAUDE.md"
check "explicit Issue tracker: jira needs no acli" 'echo "Issue tracker: jira" > $T/filecfg/AGENTS.md; [ "$(PATH=$NOACLI SDLC_TRACKER= bash $TR "$T/filecfg")" = jira ]'
rm -f "$T/filecfg/AGENTS.md"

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
cp "$T/ghbin/gh" "$T/minbin/gh"
echo '{"sdlc-kit":{"source":{"source":"github","repo":"o/sdlc-kit"}}}' > "$T/home/.claude/plugins/known_marketplaces.json"
running=$(jq -r .version "$PLUGIN/.claude-plugin/plugin.json")
export running GB="$T/ghbin:$PATH"
check "invalid sdlc.json → FAIL" 'echo "{\"tracker\":\"trello\"}" > $T/cfgrepo/.claude/sdlc.json; out=$(HOME=$T/home PATH=$GB SDLC_TRACKER=github GH_LATEST=$running bash $PF "$T/cfgrepo"); [ $? = 1 ] && grep -q "^FAIL  .*sdlc.json is invalid" <<<"$out"'
check "valid sdlc.json → OK" 'echo "{\"tracker\":\"github\"}" > $T/cfgrepo/.claude/sdlc.json; HOME=$T/home PATH=$GB SDLC_TRACKER=github GH_LATEST=$running bash $PF "$T/cfgrepo" > $T/pf.out; grep -q "^OK    config " $T/pf.out'
check "newer published version → WARN" 'HOME=$T/home PATH=$GB SDLC_TRACKER=github GH_LATEST=99.0.0 bash $PF "$T/cfgrepo" | grep -q "^WARN  sdlc-kit $running is running, 99.0.0 is published"'
check "same version → no WARN" '! HOME=$T/home PATH=$GB SDLC_TRACKER=github GH_LATEST=$running bash $PF "$T/cfgrepo" | grep -q "is published"'

echo "# preflight.sh tracker source"
pf() { HOME=$T/home PATH=$1 SDLC_TRACKER=${2-} GH_LATEST=$running bash $PF "${@:3}"; }
export -f pf
check "default source: file with no acli on PATH and no MCP" 'out=$(pf "$NOACLI" "" "$T/bare"); [ $? = 0 ] && grep -q "tracker: file (default)" <<<"$out" && ! grep -v "git repo" <<<"$out" | grep -qi "acli\|mcp" && ! grep -q "^FAIL" <<<"$out"'
check "default source: file with acli not authed" 'out=$(pf "$ABAD:$T/ghbin" "" "$T/bare"); [ $? = 0 ] && grep -q "tracker: file (default)" <<<"$out"'
check "acli source: authed acli → jira" 'out=$(pf "$AOK:$T/ghbin" "" "$T/bare"); [ $? = 0 ] && grep -q "tracker: jira (acli)" <<<"$out"'
check "default file tracker with a Jira key and acli not authed → FAIL naming the fix" 'out=$(pf "$ABAD:$T/ghbin" "" "$T/bare" PROJ-123); [ $? = 1 ] && grep -q "^FAIL  .*PROJ-123" <<<"$out" && grep -q "acli jira auth login" <<<"$out" && grep -q "SDLC_TRACKER" <<<"$out"'
check "default file tracker with a Jira key and no acli → FAIL" 'out=$(pf "$NOACLI" "" "$T/bare" PROJ-123); [ $? = 1 ] && grep -q "^FAIL  .*PROJ-123" <<<"$out"'
check "default file tracker with a LOCAL key → OK" 'mkdir -p $T/bare/.sdlc/tickets; touch $T/bare/.sdlc/tickets/LOCAL-1.md; out=$(pf "$NOACLI" "" "$T/bare" LOCAL-1); rc=$?; rm -r $T/bare/.sdlc; [ $rc = 0 ] && grep -q "tracker: file (ticket)" <<<"$out"'
check "explicit file tracker with a Jira key → OK" 'out=$(pf "$NOACLI" file "$T/bare" PROJ-123); [ $? = 0 ]'
check "env source" 'out=$(pf "$NOACLI" file "$T/bare"); grep -q "tracker: file (env)" <<<"$out"'
check "env source for github" 'out=$(pf "$GB" github "$T/bare"); grep -q "tracker: github (env)" <<<"$out"'
check "sous source" 'out=$(pf "$SP" "" "$T/bare" LOC-1); grep -q "tracker: sous (sous)" <<<"$out"'
check "sdlc.json source" 'echo "{\"tracker\":\"file\"}" > $T/filecfg/.claude/sdlc.json; out=$(pf "$NOACLI" "" "$T/filecfg"); rc=$?; rm $T/filecfg/.claude/sdlc.json; [ $rc = 0 ] && grep -q "tracker: file (sdlc.json)" <<<"$out"'
check "AGENTS.md source" 'echo "Issue tracker: file" > $T/filecfg/AGENTS.md; out=$(pf "$NOACLI" "" "$T/filecfg"); rc=$?; rm $T/filecfg/AGENTS.md; [ $rc = 0 ] && grep -q "tracker: file (AGENTS.md)" <<<"$out"'
check "CLAUDE.md source" 'echo "Issue tracker: github" > $T/filecfg/CLAUDE.md; out=$(pf "$GB" "" "$T/filecfg"); rc=$?; rm $T/filecfg/CLAUDE.md; [ $rc = 0 ] && grep -q "tracker: github (CLAUDE.md)" <<<"$out"'
check "sdlc.json tracker file is a valid enum value" 'echo "{\"tracker\":\"file\"}" > $T/filecfg/.claude/sdlc.json; out=$(pf "$NOACLI" "" "$T/filecfg"); rc=$?; rm $T/filecfg/.claude/sdlc.json; [ $rc = 0 ] && grep -q "^OK    config " <<<"$out"'

check "file tracker from env with a LOCAL key and no ticket file → FAIL naming the ticket" 'out=$(pf "$NOACLI" file "$T/bare" LOCAL-77); [ $? = 1 ] && grep -q "^FAIL  .*LOCAL-77" <<<"$out"'
check "default file tracker with a LOCAL key and no ticket file → FAIL naming the ticket" 'out=$(pf "$NOACLI" "" "$T/bare" LOCAL-77); [ $? = 1 ] && grep -q "^FAIL  .*LOCAL-77" <<<"$out"'
check "sdlc.json file tracker with a LOCAL key and no ticket file → FAIL naming the ticket" 'echo "{\"tracker\":\"file\"}" > $T/filecfg/.claude/sdlc.json; out=$(pf "$NOACLI" "" "$T/filecfg" LOCAL-77); rc=$?; rm $T/filecfg/.claude/sdlc.json; [ $rc = 1 ] && grep -q "^FAIL  .*LOCAL-77" <<<"$out"'
check "file tracker from env with a LOCAL key whose ticket file exists → OK" 'mkdir -p $T/bare/.sdlc/tickets; touch $T/bare/.sdlc/tickets/LOCAL-78.md; out=$(pf "$NOACLI" file "$T/bare" LOCAL-78); rc=$?; rm -r $T/bare/.sdlc; [ $rc = 0 ] && ! grep -q "^FAIL" <<<"$out"'

echo "# preflight.sh skills key"
skills_cfg() { echo "$1" > $T/filecfg/.claude/sdlc.json; pf "$GB" github "$T/filecfg"; }
export -f skills_cfg
check "valid skills object → OK" 'out=$(skills_cfg "{\"skills\":{\"plan\":\"superpowers:writing-plans\",\"tdd\":\"my-tdd\",\"pr\":\"p\",\"review\":\"r\"}}"); [ $? = 0 ] && grep -q "^OK    config " <<<"$out"'
check "empty skills object → OK" 'out=$(skills_cfg "{\"skills\":{}}"); grep -q "^OK    config " <<<"$out"'
check "absent skills key → OK" 'out=$(skills_cfg "{\"tracker\":\"github\"}"); grep -q "^OK    config " <<<"$out"'
check "unknown skills key → FAIL naming skills" 'out=$(skills_cfg "{\"skills\":{\"deploy\":\"x\"}}"); [ $? = 1 ] && grep -q "^FAIL  .*skills" <<<"$out"'
check "valid key alongside unknown key → FAIL" 'out=$(skills_cfg "{\"skills\":{\"plan\":\"x\",\"ship\":\"y\"}}"); [ $? = 1 ] && grep -q "^FAIL  .*skills" <<<"$out"'
check "empty-string value → FAIL naming skills" 'out=$(skills_cfg "{\"skills\":{\"plan\":\"\"}}"); [ $? = 1 ] && grep -q "^FAIL  .*skills" <<<"$out"'
check "non-string value → FAIL naming skills" 'out=$(skills_cfg "{\"skills\":{\"tdd\":5}}"); [ $? = 1 ] && grep -q "^FAIL  .*skills" <<<"$out"'
check "null value → FAIL naming skills" 'out=$(skills_cfg "{\"skills\":{\"pr\":null}}"); [ $? = 1 ] && grep -q "^FAIL  .*skills" <<<"$out"'
check "skills as a string → FAIL naming skills" 'out=$(skills_cfg "{\"skills\":\"plan\"}"); [ $? = 1 ] && grep -q "^FAIL  .*skills" <<<"$out"'
check "skills as an array → FAIL naming skills" 'out=$(skills_cfg "{\"skills\":[\"plan\"]}"); [ $? = 1 ] && grep -q "^FAIL  .*skills" <<<"$out"'
rm -f "$T/filecfg/.claude/sdlc.json"

echo "# preflight.sh commands key and config locations"
cmds_cfg() { mkdir -p $T/filecfg/.sdlc; echo "$1" > $T/filecfg/.sdlc/config.json; pf "$GB" github "$T/filecfg"; }
export -f cmds_cfg
check "valid commands → OK" 'out=$(cmds_cfg "{\"commands\":{\"test\":\"pnpm test\",\"lint\":\"pnpm lint\",\"typecheck\":\"tsc\",\"build\":\"pnpm build\",\"retest\":\"pnpm test\"}}"); [ $? = 0 ] && grep -q "^OK    config .*\.sdlc/config.json" <<<"$out"'
check "unknown commands key → FAIL naming commands" 'out=$(cmds_cfg "{\"commands\":{\"deploy\":\"x\"}}"); [ $? = 1 ] && grep -q "^FAIL  .*config.json is invalid.*commands" <<<"$out"'
check "empty command → FAIL" 'out=$(cmds_cfg "{\"commands\":{\"test\":\"\"}}"); [ $? = 1 ]'
check "commands as a string → FAIL" 'out=$(cmds_cfg "{\"commands\":\"pnpm test\"}"); [ $? = 1 ]'
check "worktree.env_files false → OK" 'out=$(cmds_cfg "{\"worktree\":{\"env_files\":false}}"); [ $? = 0 ]'
check "and prints false, which is what skips the search" '[ "$(bash $CF "$T/filecfg" --repo .worktree.env_files)" = false ] && grep -qF -- "--repo .worktree.env_files\` prints \`false\`" $PLUGIN/skills/implement/modes/worktree.md'
for bad in "{\"worktree\":false}" "{\"worktree\":{\"env_files\":\"no\"}}" "{\"worktree\":{\"envfiles\":false}}"; do
  check "$bad → FAIL naming worktree" 'out=$(cmds_cfg "$bad"); [ $? = 1 ] && grep -q "^FAIL  .*worktree only env_files" <<<"$out"'
done
check "null config → FAIL" 'out=$(cmds_cfg "null"); [ $? = 1 ] && grep -q "^FAIL  .*config.json is invalid" <<<"$out"'
check "tracker false → FAIL" 'out=$(cmds_cfg "{\"tracker\":false}"); [ $? = 1 ] && grep -q "^FAIL  .*config.json is invalid" <<<"$out"'
check "skills false → FAIL" 'out=$(cmds_cfg "{\"skills\":false}"); [ $? = 1 ] && grep -q "^FAIL  .*config.json is invalid" <<<"$out"'
check "commands false → FAIL" 'out=$(cmds_cfg "{\"commands\":false}"); [ $? = 1 ] && grep -q "^FAIL  .*config.json is invalid" <<<"$out"'
check "all three false → FAIL" 'out=$(cmds_cfg "{\"commands\":false,\"skills\":false,\"tracker\":false}"); [ $? = 1 ] && grep -q "^FAIL  .*config.json is invalid" <<<"$out"'
check "invalid user config → FAIL naming it" 'rm -f $T/filecfg/.sdlc/config.json; echo "{\"tracker\":\"trello\"}" > $SDLC_CONFIG_HOME/config.json; out=$(pf "$GB" github "$T/filecfg"); rc=$?; rm $SDLC_CONFIG_HOME/config.json; [ $rc = 1 ] && grep -q "^FAIL  .*userconfig/config.json is invalid" <<<"$out"'
rm -rf "$T/filecfg/.sdlc"

echo "# ticket-file.sh"
saved_kit=$SDLC_KIT_HOME
export SDLC_KIT_HOME="$T/tfkit"
TF="$PLUGIN/skills/sdlc/ticket-file.sh"
export TF
mkdir -p "$T/tfrepo" "$T/tfsrc"
git -C "$T/tfrepo" init -q
TD="$T/tfrepo/.sdlc/tickets"
export TD
printf '# Add login page\n\nUsers can sign in.\n' > "$T/tfsrc/a.md"
printf 'no heading here\n\nsecond line\n' > "$T/tfsrc/b.md"
printf '\n\n  \nfirst real line\nmore\n' > "$T/tfsrc/blank.md"
printf -- '---\ntitle: Custom title\nowner: dana\n---\n\n# Body heading\n' > "$T/tfsrc/fm.md"
printf -- '---\ntitle: Has status\nstatus: in-progress\n---\n\nbody\n' > "$T/tfsrc/fm-status.md"
check "new prints LOCAL-1 for the first ticket" '[ "$(bash $TF $T/tfrepo new $T/tfsrc/a.md)" = LOCAL-1 ]'
check "new writes .sdlc/tickets/LOCAL-1.md" '[ -f $TD/LOCAL-1.md ]'
check "frontmatter opens the file with title from the first # heading and status todo" '[ "$(head -1 $TD/LOCAL-1.md)" = --- ] && sed -n "2,3p" $TD/LOCAL-1.md | grep -qx "title: Add login page" && grep -qx "status: todo" $TD/LOCAL-1.md && [ "$(sed -n "1,/^---\$/p" $TD/LOCAL-1.md | wc -l | tr -d " ")" -ge 4 ]'
check "source text is kept after the frontmatter" 'grep -qx "# Add login page" $TD/LOCAL-1.md && grep -qx "Users can sign in." $TD/LOCAL-1.md'
check "second ticket is LOCAL-2" '[ "$(bash $TF $T/tfrepo new $T/tfsrc/b.md)" = LOCAL-2 ]'
check "no heading → title is the first non-empty line" 'grep -qx "title: no heading here" $TD/LOCAL-2.md && grep -qx "status: todo" $TD/LOCAL-2.md'
check "leading blank lines skipped for the title" 'bash $TF $T/tfrepo new $T/tfsrc/blank.md >/dev/null && grep -qx "title: first real line" $TD/LOCAL-3.md'
check "stdin with -" 'id=$(printf "# From stdin\nbody\n" | bash $TF $T/tfrepo new -); [ "$id" = LOCAL-4 ] && grep -qx "title: From stdin" $TD/LOCAL-4.md && grep -qx "status: todo" $TD/LOCAL-4.md && grep -qx body $TD/LOCAL-4.md'
check "existing frontmatter keys are kept and status todo added" 'id=$(bash $TF $T/tfrepo new $T/tfsrc/fm.md); [ "$id" = LOCAL-5 ] && grep -qx "title: Custom title" $TD/LOCAL-5.md && grep -qx "owner: dana" $TD/LOCAL-5.md && grep -qx "status: todo" $TD/LOCAL-5.md && [ "$(head -1 $TD/LOCAL-5.md)" = --- ] && [ "$(grep -c "^---$" $TD/LOCAL-5.md)" = 2 ] && grep -qx "# Body heading" $TD/LOCAL-5.md'
check "existing frontmatter status is not overwritten" 'bash $TF $T/tfrepo new $T/tfsrc/fm-status.md >/dev/null && grep -qx "status: in-progress" $TD/LOCAL-6.md && [ "$(grep -c "^status:" $TD/LOCAL-6.md)" = 1 ]'
check "number is highest existing + 1, not a count" 'rm $TD/LOCAL-2.md $TD/LOCAL-3.md; touch $TD/LOCAL-10.md; [ "$(bash $TF $T/tfrepo new $T/tfsrc/a.md)" = LOCAL-11 ]'
check "number compares numerically, not lexically" 'printf "# Nine\n" | bash $TF $T/tfrepo new - >/dev/null; [ -f $TD/LOCAL-12.md ] && [ ! -e $TD/LOCAL-2.md ]'
check "first ticket on a machine with no counter, in a repo with no .sdlc dir, is LOCAL-1" 'mkdir -p $T/tfempty && git -C $T/tfempty init -q; [ "$(SDLC_KIT_HOME=$T/tfkit-fresh bash $TF $T/tfempty new $T/tfsrc/a.md)" = LOCAL-1 ] && [ -f $T/tfempty/.sdlc/tickets/LOCAL-1.md ]'
check "show prints the file" 'bash $TF $T/tfrepo show LOCAL-1 | cmp -s - $TD/LOCAL-1.md'
check "show of a missing ticket → exit 1 with stderr" 'out=$(bash $TF $T/tfrepo show LOCAL-999 2>$T/tf.err); rc=$?; [ $rc = 1 ] && [ -z "$out" ] && [ -s $T/tf.err ]'
check "status rewrites the frontmatter and prints nothing" 'out=$(bash $TF $T/tfrepo status LOCAL-1 in-progress); [ $? = 0 ] && [ -z "$out" ] && grep -qx "status: in-progress" $TD/LOCAL-1.md && ! grep -qx "status: todo" $TD/LOCAL-1.md'
check "status keeps title and body" 'grep -qx "title: Add login page" $TD/LOCAL-1.md && grep -qx "Users can sign in." $TD/LOCAL-1.md && [ "$(grep -c "^status:" $TD/LOCAL-1.md)" = 1 ]'
check "status accepts in-review and done" 'bash $TF $T/tfrepo status LOCAL-1 in-review && grep -qx "status: in-review" $TD/LOCAL-1.md && bash $TF $T/tfrepo status LOCAL-1 done && grep -qx "status: done" $TD/LOCAL-1.md && bash $TF $T/tfrepo status LOCAL-1 todo && grep -qx "status: todo" $TD/LOCAL-1.md'
check "status leaves a status-looking body line alone" 'printf -- "---\ntitle: T\nstatus: todo\n---\n\nstatus: draft\n" > $TD/LOCAL-20.md; bash $TF $T/tfrepo status LOCAL-20 done && grep -qx "status: done" $TD/LOCAL-20.md && grep -qx "status: draft" $TD/LOCAL-20.md'
check "status rejects an unknown value → exit 2, file unchanged" 'bash $TF $T/tfrepo status LOCAL-1 blocked 2>/dev/null; rc=$?; [ $rc = 2 ] && grep -qx "status: todo" $TD/LOCAL-1.md'
check "status rejects an empty value → exit 2" 'bash $TF $T/tfrepo status LOCAL-1 "" 2>/dev/null; [ $? = 2 ]'
check "numbers are unique per machine: a second repo continues the counter" 'mkdir -p $T/tfother && git -C $T/tfother init -q; id=$(bash $TF $T/tfother new $T/tfsrc/a.md); [ "$id" = LOCAL-13 ] && [ -f $T/tfother/.sdlc/tickets/LOCAL-13.md ]'
check "the machine counter file holds the last number" '[ "$(cat $T/tfkit/local-seq)" = 13 ]'
check "a counter ahead of the repo's tickets wins" 'mkdir -p $T/tfkit-ahead && echo 50 > $T/tfkit-ahead/local-seq; [ "$(SDLC_KIT_HOME=$T/tfkit-ahead bash $TF $T/tfempty new $T/tfsrc/b.md)" = LOCAL-51 ]'
check "tickets ahead of the counter win and move it" 'mkdir -p $T/tfkit-behind && echo 2 > $T/tfkit-behind/local-seq; [ "$(SDLC_KIT_HOME=$T/tfkit-behind bash $TF $T/tfrepo new $T/tfsrc/b.md)" = LOCAL-21 ] && [ "$(cat $T/tfkit-behind/local-seq)" = 21 ]'
check "parallel new calls never share a number" 'mkdir -p $T/tfpar && git -C $T/tfpar init -q; for i in 1 2 3 4 5 6; do bash $TF $T/tfpar new $T/tfsrc/a.md > $T/par.$i & done; wait; [ "$(cat $T/par.? | sort -u | wc -l | tr -d " ")" = 6 ]'
printf -- '## Context\nWhy.\n\n## Goal\n\nUsers can sign in with a link.\n\n## Acceptance criteria\nAC1 — x\n' > "$T/tfsrc/tpl.md"
printf -- '## Context\nWhy.\n\n## Scope\n- In: x\n' > "$T/tfsrc/nogoal.md"
printf -- '## Goal\n## Scope\nbody\n' > "$T/tfsrc/emptygoal.md"
check "no # heading → the first line of the ## Goal section is the title" 'id=$(bash $TF $T/tfrepo new $T/tfsrc/tpl.md); grep -qx "title: Users can sign in with a link." $TD/$id.md'
check "a # heading beats the ## Goal line" 'id=$(printf "## Goal\nGoal line\n\n# Real title\n" | bash $TF $T/tfrepo new -); grep -qx "title: Real title" $TD/$id.md'
check "no heading and no Goal → the first non-empty line without its #s" 'id=$(bash $TF $T/tfrepo new $T/tfsrc/nogoal.md); grep -qx "title: Context" $TD/$id.md'
check "an empty Goal section falls back to the first non-empty line" 'id=$(bash $TF $T/tfrepo new $T/tfsrc/emptygoal.md); grep -qx "title: Goal" $TD/$id.md'
check "frontmatter without a title takes the Goal line from the body" 'id=$(printf -- "---\nowner: a\n---\n\n## Goal\nShip it.\n" | bash $TF $T/tfrepo new -); grep -qx "title: Ship it." $TD/$id.md'
mkdir -p "$T/subsrc" "$T/tfsuper"
git -C "$T/subsrc" init -q
git -C "$T/subsrc" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$T/tfsuper" init -q
git -C "$T/tfsuper" -c protocol.file.allow=always submodule add -q "$T/subsrc" sub 2>/dev/null
check "a submodule keeps its tickets in the submodule checkout" 'id=$(bash $TF $T/tfsuper/sub new $T/tfsrc/a.md); [ -f $T/tfsuper/sub/.sdlc/tickets/$id.md ] && [ ! -d $T/tfsuper/.sdlc ]'
check "a subdirectory of a repo resolves to the repo root" 'mkdir -p $T/tfrepo/deep/er; id=$(bash $TF $T/tfrepo/deep/er new $T/tfsrc/a.md); [ -f $TD/$id.md ] && [ ! -d $T/tfrepo/deep/er/.sdlc ]'
check "garbage counter and 20 parallel new calls → 20 distinct numbers" 'mkdir -p $T/tfpar2 $T/tfkit-garbage && git -C $T/tfpar2 init -q; echo "not a number" > $T/tfkit-garbage/local-seq; for i in $(seq 20); do SDLC_KIT_HOME=$T/tfkit-garbage bash $TF $T/tfpar2 new $T/tfsrc/a.md > $T/p2.$i & done; wait; [ "$(cat $T/p2.* | sort -u | wc -l | tr -d " ")" = 20 ] && [ "$(ls $T/tfpar2/.sdlc/tickets | wc -l | tr -d " ")" = 20 ]'
check "cross-repo parallel new calls → all distinct" 'for r in x y z; do mkdir -p $T/tfx$r && git -C $T/tfx$r init -q; done; for i in 1 2 3 4 5 6; do for r in x y z; do SDLC_KIT_HOME=$T/tfkit-multi bash $TF $T/tfx$r new $T/tfsrc/a.md > $T/mx.$r.$i & done; done; wait; [ "$(cat $T/mx.* | sort -u | wc -l | tr -d " ")" = 18 ]'
touch "$T/afile"
check "unwritable kit home → exit 1 quickly, no ticket" 'start=$SECONDS; SDLC_KIT_HOME=$T/afile/kit bash $TF $T/tfempty new $T/tfsrc/a.md 2>$T/uw.err; rc=$?; [ $rc = 1 ] && [ $((SECONDS - start)) -le 5 ] && [ -s $T/uw.err ]'
check "unwritable tickets dir → exit 1 quickly" 'mkdir -p $T/tfro/.sdlc && git -C $T/tfro init -q && touch $T/tfro/.sdlc/tickets; start=$SECONDS; bash $TF $T/tfro new $T/tfsrc/a.md 2>$T/uw2.err; rc=$?; [ $rc = 1 ] && [ $((SECONDS - start)) -le 5 ] && [ -s $T/uw2.err ]'
check "status on a file without frontmatter adds a block" 'printf "# Plain\nbody line\n" > $TD/LOCAL-30.md; bash $TF $T/tfrepo status LOCAL-30 in-progress && [ "$(head -1 $TD/LOCAL-30.md)" = --- ] && grep -qx "title: Plain" $TD/LOCAL-30.md && grep -qx "status: in-progress" $TD/LOCAL-30.md && grep -qx "body line" $TD/LOCAL-30.md && grep -qx "# Plain" $TD/LOCAL-30.md && [ "$(bash $TF $T/tfrepo show LOCAL-30 | grep -c "^status:")" = 1 ]'
check "status on a frontmatter-less file twice still has one status" 'bash $TF $T/tfrepo status LOCAL-30 done && [ "$(grep -c "^status:" $TD/LOCAL-30.md)" = 1 ] && grep -qx "status: done" $TD/LOCAL-30.md'
git -C "$T/tfsuper/sub" worktree add -q "$T/subwt" -b subwt-branch 2>/dev/null
check "a linked worktree of a submodule keeps tickets in the submodule checkout" 'id=$(bash $TF $T/subwt new $T/tfsrc/a.md); [ -f $T/tfsuper/sub/.sdlc/tickets/$id.md ] && [ ! -d $T/subwt/.sdlc ] && [ ! -d $T/tfsuper/.git/modules/sub/.sdlc ]'
for badkey in WEB-1 LOCAL-x LOCAL-1x LOCAL- local-1 "../LOCAL-1" "LOCAL-1/../LOCAL-2" ""; do
  check "show rejects key '$badkey' → exit 2" 'bash $TF $T/tfrepo show "'"$badkey"'" >/dev/null 2>&1; [ $? = 2 ]'
  check "status rejects key '$badkey' → exit 2" 'bash $TF $T/tfrepo status "'"$badkey"'" done >/dev/null 2>&1; [ $? = 2 ]'
done

echo "# ticket-file.sh numbering, atomic status, import edge cases"
fresh_repo() { rm -rf "${T:?}/$1" && mkdir -p "$T/$1" && git -C "$T/$1" init -q; }
export -f fresh_repo
fresh_repo tf9
mkdir -p "$T/tf9/.sdlc/tickets"
touch "$T/tf9/.sdlc/tickets/LOCAL-009.md"
check "a zero-padded LOCAL-009 file does not break numbering" 'id=$(SDLC_KIT_HOME=$T/tfkit-pad bash $TF $T/tf9 new $T/tfsrc/a.md 2>$T/pad.err); rc=$?; [ $rc = 0 ] && [[ $id =~ ^LOCAL-([0-9]+)$ ]] && [ $((10#${BASH_REMATCH[1]})) -ge 10 ] && ! grep -qi "too great" $T/pad.err'
check "the new ticket after LOCAL-009 exists and carries frontmatter" '[ -f $T/tf9/.sdlc/tickets/LOCAL-10.md ] && grep -qx "status: todo" $T/tf9/.sdlc/tickets/LOCAL-10.md'
fresh_repo tfc
mkdir -p "$T/tfkit-lead"
echo 08 > "$T/tfkit-lead/local-seq"
check "a counter file holding 08 works and the next number is LOCAL-9" 'id=$(SDLC_KIT_HOME=$T/tfkit-lead bash $TF $T/tfc new $T/tfsrc/a.md 2>$T/lead.err); [ "$id" = LOCAL-9 ] && ! grep -qi "too great" $T/lead.err'
check "the counter is rewritten as a plain number" '[ "$(cat $T/tfkit-lead/local-seq)" = 9 ]'

printf -- '---\ntitle: Atomic\nstatus: todo\n---\n\nbody\n' > "$TD/LOCAL-40.md"
check "status replaces the file atomically (new inode)" 'before=$(ls -i $TD/LOCAL-40.md | cut -d" " -f1); bash $TF $T/tfrepo status LOCAL-40 in-progress && after=$(ls -i $TD/LOCAL-40.md | cut -d" " -f1) && [ "$before" != "$after" ] && grep -qx "status: in-progress" $TD/LOCAL-40.md'
check "status leaves no temp files in the tickets dir" 'before=$(ls -A $TD | wc -l); bash $TF $T/tfrepo status LOCAL-40 done && [ "$(ls -A $TD | wc -l)" = "$before" ]'
check "status keeps the file's mode" 'chmod 640 $TD/LOCAL-40.md; bash $TF $T/tfrepo status LOCAL-40 todo && [ "$(ls -l $TD/LOCAL-40.md | cut -c1-10)" = "-rw-r-----" ]'

printf -- '---\ntitle: Block\nstatus: todo\nlabels:\n  - ops\n\n  # who runs it\n  - "ready-for-agent"\n# who asked\nowner: dana\n---\n\n- body item\n' > "$TD/LOCAL-41.md"
printf -- '---\ntitle: Bare\nstatus: todo\n---\n\n- body item\n' > "$TD/LOCAL-42.md"
check "labels written as a block list are read" '[ "$(bash $TF $T/tfrepo labelled ready-for-agent)" = LOCAL-41 ] && ! bash $TF $T/tfrepo unlabelled ops | grep -qx LOCAL-41 && bash $TF $T/tfrepo unlabelled ops | grep -qx LOCAL-42'
check "label folds a block list into one line and keeps the rest" 'bash $TF $T/tfrepo label LOCAL-41 factory-ready && [ "$(cat $TD/LOCAL-41.md)" = "$(printf -- "---\ntitle: Block\nstatus: todo\nlabels: ops, ready-for-agent, factory-ready\n# who asked\nowner: dana\n---\n\n- body item")" ]'
check "label adds the line to a ticket without labels" 'bash $TF $T/tfrepo label LOCAL-42 factory-ready && [ "$(cat $TD/LOCAL-42.md)" = "$(printf -- "---\ntitle: Bare\nstatus: todo\nlabels: factory-ready\n---\n\n- body item")" ]'

printf -- '---\n---\nbody\n' > "$T/tfsrc/empty-fm.md"
fresh_repo tfe
check "import of an empty frontmatter block yields one frontmatter block" 'id=$(SDLC_KIT_HOME=$T/tfkit-e bash $TF $T/tfe new $T/tfsrc/empty-fm.md); f=$T/tfe/.sdlc/tickets/$id.md; [ "$(head -1 $f)" = --- ] && [ "$(grep -c "^---$" $f)" = 2 ] && [ "$(grep -c "^title:" $f)" = 1 ] && [ "$(grep -c "^status: todo$" $f)" = 1 ]'
check "import of an empty frontmatter block keeps the body once" 'f=$(ls $T/tfe/.sdlc/tickets/*.md | head -1); [ "$(grep -c "^body$" $f)" = 1 ]'
check "empty-frontmatter import gets its title from the body" 'f=$(ls $T/tfe/.sdlc/tickets/*.md | head -1); grep -qx "title: body" $f'

printf '# Windows title\r\n\r\nBody line\r\n' > "$T/tfsrc/crlf.md"
printf -- '---\r\ntitle: Dos title\r\nowner: dana\r\n---\r\n\r\nBody line\r\n' > "$T/tfsrc/crlf-fm.md"
fresh_repo tfw
check "CRLF import has no carriage return in the title" 'id=$(SDLC_KIT_HOME=$T/tfkit-w bash $TF $T/tfw new $T/tfsrc/crlf.md); f=$T/tfw/.sdlc/tickets/$id.md; grep -qx "title: Windows title" $f && ! grep "^title:" $f | grep -q $'"'"'\r'"'"''
check "CRLF import has a single frontmatter block" 'f=$(ls $T/tfw/.sdlc/tickets/*.md | head -1); [ "$(head -1 $f)" = --- ] && [ "$(grep -cE $'"'"'^---\r?$'"'"' $f)" = 2 ] && [ "$(grep -c "^status:" $f)" = 1 ]'
check "CRLF import with frontmatter keeps one block and a clean title" 'id=$(SDLC_KIT_HOME=$T/tfkit-w bash $TF $T/tfw new $T/tfsrc/crlf-fm.md); f=$T/tfw/.sdlc/tickets/$id.md; [ "$(grep -cE $'"'"'^---\r?$'"'"' $f)" = 2 ] && [ "$(grep -c "^title:" $f)" = 1 ] && ! grep "^title:" $f | grep -q $'"'"'\r'"'"' && grep -q "^title: Dos title" $f && [ "$(grep -c "^status:" $f)" = 1 ]'
check "status on a CRLF ticket leaves one status line and no carriage return in it" 'f=$(ls $T/tfw/.sdlc/tickets/*.md | tail -1); k=$(basename $f .md); bash $TF $T/tfw status $k in-review && [ "$(grep -c "^status:" $f)" = 1 ] && grep -qx "status: in-review" $f'

echo "# ticket-file.sh worktrees and tracker.sh LOCAL keys"
git -C "$T/tfrepo" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
git -C "$T/tfrepo" worktree add -q "$T/tfwt" -b LOCAL-1
check "show from a worktree reads the main checkout's ticket" 'bash $TF $T/tfwt show LOCAL-1 | cmp -s - $TD/LOCAL-1.md'
check "status from a worktree edits the main checkout's ticket" 'bash $TF $T/tfwt status LOCAL-1 in-review && grep -qx "status: in-review" $TD/LOCAL-1.md && [ ! -d $T/tfwt/.sdlc ]'
check "new from a worktree numbers in the main checkout" 'id=$(printf "# From wt\n" | bash $TF $T/tfwt new -); [ -f $TD/$id.md ] && [ ! -d $T/tfwt/.sdlc ]'
check "tracker.sh: LOCAL key with a ticket file → file even when acli is authed" 'bash $TF $T/tfrepo status LOCAL-1 todo; [ "$(PATH=$AOK SDLC_TRACKER= bash $TR $T/tfrepo LOCAL-1)" = file ]'
check "tracker.sh: LOCAL key from a worktree → file" '[ "$(PATH=$AOK SDLC_TRACKER= bash $TR $T/tfwt LOCAL-1)" = file ]'
check "tracker.sh: an existing LOCAL ticket beats SDLC_TRACKER" '[ "$(PATH=$AOK SDLC_TRACKER=jira bash $TR --source $T/tfrepo LOCAL-1)" = "file ticket" ]'
check "tracker.sh: SDLC_TRACKER still wins for a LOCAL key with no ticket file" '[ "$(PATH=$AOK SDLC_TRACKER=github bash $TR $T/tfrepo LOCAL-999)" = github ]'
check "tracker.sh: LOCAL key without a ticket file falls through" '[ "$(PATH=$AOK SDLC_TRACKER= bash $TR $T/tfrepo LOCAL-999)" = jira ]'
check "tracker.sh --source prints the source" '[ "$(PATH=$AOK SDLC_TRACKER= bash $TR --source $T/tfrepo LOCAL-1)" = "file ticket" ]'

export SDLC_KIT_HOME=$saved_kit

echo "# docs"
check "plugin manifests share one version" '[ "$(jq -r .version $PLUGIN/.claude-plugin/plugin.json)" = "$(jq -r .version $PLUGIN/.codex-plugin/plugin.json)" ] && [ "$(jq -r .version $PLUGIN/.claude-plugin/plugin.json)" = "$(jq -r .version $PLUGIN/.antigravity-plugin/plugin.json)" ]'
CA=$PLUGIN/.claude-plugin/agents
OA=$PLUGIN/agents
fm() { awk '/^---$/ { n++; next } n == 1' "$1"; }
body() { awk 'n >= 2; /^---$/ { n++ }' "$1"; }
agent_drift=""
for f in "$CA"/*.md; do
  a=$(basename "$f")
  [ -f "$OA/$a" ] || continue
  [ "$(body "$f")" = "$(body "$OA/$a")" ] || agent_drift="$agent_drift $a:body"
  [ "$(fm "$f" | grep -E "^(name|description):")" = "$(fm "$OA/$a" | grep -E "^(name|description):")" ] || agent_drift="$agent_drift $a:name-or-description"
  case "$(fm "$f" | sed -n "s/^model: //p") $(fm "$OA/$a" | sed -n "s/^model: //p")" in
    "haiku flash" | "sonnet inherit" | "opus pro" | "opus inherit") ;;
    *) agent_drift="$agent_drift $a:model" ;;
  esac
done
check "both agent directories hold the same files" '[ "$(ls $CA)" = "$(ls $OA)" ]'
check "the Claude manifest lists every agent file" '[ "$(jq -r ".agents[]" $PLUGIN/.claude-plugin/plugin.json | sort)" = "$(cd $PLUGIN && ls .claude-plugin/agents/*.md | sed "s|^|./|" | sort)" ]'
check "agent copies share name, description and body, and models map haiku→flash, sonnet→inherit, opus→pro or inherit:$agent_drift" '[ -z "$agent_drift" ]'
unlisted=""
for m in claude codex antigravity; do
  d=$(jq -r .description "$PLUGIN/.$m-plugin/plugin.json")
  for sk in "$PLUGIN"/skills/*/SKILL.md; do
    grep -q "^description: \"Deprecated" "$sk" && continue
    s=$(basename "$(dirname "$sk")")
    grep -qE "(^|[ (,])$s([ ,).:]|\$)" <<<"$d" || unlisted="$unlisted $m:$s"
  done
done
check "every manifest description names every skill that is not deprecated:$unlisted" '[ -z "$unlisted" ]'
tagged=$(for sk in "$PLUGIN"/skills/*/SKILL.md; do fm "$sk" | grep -qE "^description:.*<[^>]+>" && basename "$(dirname "$sk")"; done | tr "\n" " ")
check "no skill description has an XML-like tag, which the claude.ai plugin upload rejects: $tagged" '[ -z "$tagged" ]'
check "agent-team SKILL.md calls stage.sh --recipe agent-team" 'grep -q "stage.sh" $PLUGIN/skills/agent-team/SKILL.md && grep -qF -- "--recipe agent-team" $PLUGIN/skills/agent-team/SKILL.md'

echo "# s-tier layout: sdlc-factory removed"
check "skills/sdlc-factory is gone" '[ ! -e $PLUGIN/skills/sdlc-factory ]'
check "evals not-sdlc-factory grader is gone" '[ ! -e $PLUGIN/evals/factory-never-auto/graders/not-sdlc-factory.md ]'
invoke_pat='(^|[[:space:]`"(])/sdlc-factory([^[:alnum:]_-]|$)|sdlc-kit:sdlc-factory|skills/sdlc-factory'
check "no tracked file invokes the sdlc-factory skill" '! git -C $PLUGIN grep -nIE "$invoke_pat" -- . ":(exclude)CHANGELOG*" ":(exclude)skills/sdlc/test.sh" ":(exclude)skills/sdlc/chain/test.sh" ":(exclude)skills/stc-mode/test.sh" | grep .'
check "no routing row names sdlc-factory" '! grep -rqE "^\| sdlc-factory \|" $PLUGIN/skills'
check "state paths and dashboard names may still say sdlc-factory" 'grep -q "sdlc-factory" $PLUGIN/skills/sdlc/stage.sh && grep -q "sdlc-factory" $PLUGIN/skills/sdlc/factory/dashboard.html'

echo "# s-tier layout: sdlc dispatch, chain, autonomous, pass"
SK="$PLUGIN/skills/sdlc/SKILL.md"
dispatch() { sed -n "/^## Dispatch/,/^## Single-ticket run/p" "$SK"; }
check "dispatch has a row sending ticketless or exploratory tasks to agent-team" 'dispatch | grep -E "^\|" | grep -i "ticketless\|exploratory" | grep -q "agent-team"'
check "dispatch has a typed-only chain row reading chain.md" 'dispatch | grep -E "^\|" | grep -F "/sdlc chain" | grep -q "chain\.md"'
check "dispatch chain row links chain.md" 'dispatch | grep -E "^\|" | grep -F "/sdlc chain" | grep -qF "(chain.md)"'
check "dispatch no longer routes on /sdlc-factory" '! dispatch | grep -qF "/sdlc-factory"'
check "chain.md exists" '[ -f $PLUGIN/skills/sdlc/chain.md ]'
CH="$PLUGIN/skills/sdlc/chain.md"
check "chain.md has the Route, Gate, Arm and Finish steps" 'grep -qE "^## .*Route" $CH && grep -qE "^## .*Gate" $CH && grep -qE "^## .*Arm" $CH && grep -qE "^## .*Finish" $CH'
check "chain.md names the handoff targets" 'grep -qi "handoff" $CH && grep -q "agent-team" $CH && grep -q "create-ticket" $CH'
check "chain.md calls the moved run.sh and arms the guard" 'grep -qF "skills/sdlc/chain/run.sh" $CH && grep -qi "guard" $CH && grep -qF "log <slug>" $CH && grep -q "routing.md" $CH'
for f in run.sh routing.md test.sh; do
  check "skills/sdlc/chain/$f exists" '[ -f $PLUGIN/skills/sdlc/chain/'"$f"' ]'
done
check "chain run.sh keeps its subcommands" '[ "$(grep -cE "^  (on|off|dir|log|usage|report)\)" $PLUGIN/skills/sdlc/chain/run.sh)" = 6 ]'
check "chain run.sh keeps the jsonl path" 'grep -qF "stc-mode-runs.jsonl" $PLUGIN/skills/sdlc/chain/run.sh'
check "chain routing.md has no row for the removed stc-mode alias" '! grep -qE "^\| stc-mode \|" $PLUGIN/skills/sdlc/chain/routing.md'
check "chain routing.md has no row for sdlc-factory" '! grep -qE "^\| sdlc-factory \|" $PLUGIN/skills/sdlc/chain/routing.md'
check "nothing else references the old stc-mode scripts" '! git -C $PLUGIN grep -nIE "skills/stc-mode/(run\.sh|routing\.md|test\.sh)" -- . ":(exclude)CHANGELOG*" ":(exclude)skills/sdlc/test.sh" ":(exclude)skills/sdlc/chain/test.sh" ":(exclude)skills/stc-mode/test.sh" | grep .'

check "the stc-mode alias skill is gone" '[ ! -e $PLUGIN/skills/stc-mode ]'

missing_phrases() { while IFS= read -r p; do grep -qF -- "$p" "$1" 2>/dev/null || echo "$p"; done < "$2"; }
phrases_in() { missing=$(missing_phrases "$1" "$2"); [ -z "$missing" ] || { sed "s/^/  missing: /" <<<"$missing"; return 1; }; }
SZ=$(wc -l < "$SK" | tr -d " ")
check "sdlc/SKILL.md is at most 170 lines" '[ "$SZ" -le 170 ]'
check "sdlc/SKILL.md links autonomous.md and pass.md" 'grep -qF "(autonomous.md" $SK && grep -qF "(pass.md" $SK'
check "sdlc/autonomous.md exists" '[ -f $PLUGIN/skills/sdlc/autonomous.md ]'
check "sdlc/pass.md exists" '[ -f $PLUGIN/skills/sdlc/pass.md ]'
cat > "$T/fx.autonomous" <<'EOF'
## Autonomous mode
applies the answers under its `## Unattended` heading instead of asking
No AskUserQuestion, no ExitPlanMode
Permission prompts are not gates
`MAX_FIX_ATTEMPTS`
`MAX_REVIEW_ROUNDS`
three-tier ladder
Unattended runs
A run is unattended once it is past its gate
/tmp/sdlc-guard/<KEY>.unattended
skip a sibling's `stage.sh <stage> <KEY>` calls
| `at-the-pass` | factory run, phase 3.5 |
| `pr-open` | right after `gh pr create`
EOF
check "autonomous.md keeps the Autonomous mode and Unattended runs text" 'phrases_in $PLUGIN/skills/sdlc/autonomous.md $T/fx.autonomous'
cat > "$T/fx.pass" <<'EOF'
Plain `/sdlc` skips this
stage.sh at-the-pass <KEY>
AT-THE-PASS: {"key":"<KEY>","pr":"<url>","wt":"<WT>","base":"<base>"}
expediter
`pr-feedback <url>` once
`expo` block
EOF
check "pass.md keeps the phase 3.5 text" 'phrases_in $PLUGIN/skills/sdlc/pass.md $T/fx.pass'
check "sdlc/SKILL.md no longer carries the autonomous or pass bodies" '! grep -qF "Permission prompts are not gates" $SK && ! grep -qF "AT-THE-PASS: {" $SK && ! grep -qF "three-tier ladder" $SK'
check "sdlc/SKILL.md keeps the hard stops and phases" 'grep -qx "## Hard stops" $SK && grep -qx "## Phases" $SK && grep -q "^### 4. Review loop" $SK'

echo "# s-tier layout: implement modes"
IM="$PLUGIN/skills/implement/SKILL.md"
IZ=$(wc -l < "$IM" | tr -d " ")
for m in fix review worktree unattended; do
  check "implement/modes/$m.md exists" '[ -f $PLUGIN/skills/implement/modes/'"$m"'.md ]'
  check "implement/SKILL.md links modes/$m.md" 'grep -qF "modes/'"$m"'.md" $IM'
done
check "implement/SKILL.md is at most 130 lines" '[ "$IZ" -le 130 ]'
check "implement/SKILL.md no longer holds the mode section bodies" '! grep -qxE "## (Fix mode|Review mode|Worktree mode|Unattended)" $IM && ! grep -qF "a short fix plan covering each diagnosed failure" $IM && ! grep -qF "No plan gate" $IM && ! grep -qF "inside a subagent it refuses" $IM && ! grep -qF "Step 8.3: a test that contradicts its AC" $IM && ! grep -q "^### W[123]\." $IM'
check "implement/SKILL.md keeps the ticket-mode steps and hard gates" 'grep -qx "## Steps" $IM && grep -q "^### 5. Plan" $IM && grep -q "^### 10. Commit" $IM && grep -q "plan approval" $IM'
cat > "$T/fx.fix" <<'EOF'
Entered when `deliver` hands over a diagnosis of red local checks
Skip steps 1.3 (clean tree), 2–4 (ticket, status, branch)
a short fix plan covering each diagnosed failure
Skip step 10: return to `/deliver` once the suite is green
EOF
cat > "$T/fx.review" <<'EOF'
Entered when a caller hands over review items that passed its gate
must equal its `headRefName`
merge-base --is-ancestor <headRefOid> HEAD
without `origin/`
No plan gate
Step 8, all items as one [batch]
`deliver` step 3's local checks (test + lint + typecheck)
add to this branch's own fragment and never edit the changelog itself
`[KEY] address PR review feedback`
patch-id.sh <DIR> <base> refresh <KEY>
Skip the `/deliver` offer; return to the caller
EOF
cat > "$T/fx.release" <<'EOF'
whose request named these PRs and asked for the merge
is left out with the reason, and so is every PR stacked on it
start step 4's watch right after its merge or enqueue
never rebase or force-push: still `CONFLICTING` → leave it out
its watch ended without a merge
go on with CI only
skip steps 5 and 6 with a note
leave the ticket where it is and name it
Never merge a PR into the branch of another PR of the request
only on the user's own words in that request
report it, no re-enqueue
no investigation, no Slack draft
EOF
sed -n '/^## Unattended/,$p' "$PLUGIN/skills/release/SKILL.md" > "$T/release.unattended"
check "release has a fixed answer for every question when unattended" 'phrases_in $T/release.unattended $T/fx.release'
check "review hands over the reviewed branch's checkout" 'grep -qF "the checkout of the reviewed branch as \`DIR\`" $PLUGIN/skills/review/SKILL.md && grep -qF "fails the first check of [review mode]" $PLUGIN/skills/review/SKILL.md'
check "implement enters review mode for both callers" '[ "$(grep -c "pr-feedback. or .review --fix. hands over\|handed over by .pr-feedback. or .review --fix." $PLUGIN/skills/implement/SKILL.md)" = 2 ]'
cat > "$T/fx.worktree" <<'EOF'
`--worktree` runs ticket mode in an isolated worktree at `<MAIN>/.claude/worktrees/<KEY>`
Never use `EnterWorktree`
W1. Preflight
Prune finished worktrees
W2. Create the worktree
`git -C <MAIN> worktree add --no-track -b <KEY> <WT> origin/<base>`
W3. App setup
skills/implement/setup-deps.sh
`.worktreeinclude`
A refused search or copy is a hard stop, never tried another way
**Sample files**
docker-compose services: leave them
Done when every step exits 0.
EOF
cat > "$T/fx.unattended" <<'EOF'
Unattended = inside an
Step 4.2 and W1.2: base branch = `origin/HEAD`
W3: run the setup list as built
Step 5: plan from the scoper's brief when the run has one, else from the ticket's ACs, `T#`s and `## Interface`; derive `Seams:` from the same `## Interface`; no ExitPlanMode, no clarifying questions
Steps 5 and 8: resolve the skill for the step per
a named skill missing from the session falls back to the builtin
Step 6: use the resolved test command
Step 8.3: a test that contradicts its AC → hard stop (ticket ambiguous)
Step 8 testless: manual-only ACs go under Manual checks
Any other AC with no possible automated test → hard stop
Step 8.5: a configured `skills.review` skill asks nothing and returns its findings as `file:line — problem — fix — evidence`
no configured skill → the three reviewers
Step 9.6: prove-it runs under its own `## Unattended` section; a second `pass: false` → hard stop with the findings and evidence dir
Step 10: commit, then return to the calling run
without offering `/deliver`
EOF
for m in fix review worktree unattended; do
  check "modes/$m.md keeps the $m section text" 'phrases_in $PLUGIN/skills/implement/modes/'"$m"'.md $T/fx.'"$m"
done
check "modes/unattended.md links the shared unattended-run definition" 'grep -qE "sdlc/(SKILL|autonomous)\.md#unattended-runs" $PLUGIN/skills/implement/modes/unattended.md'

echo "# two passes"
PA="$PLUGIN/skills/implement/passes.md"
heading_line() { grep -nF "### $1. " "$IM" | head -1 | cut -d: -f1; }
check "implement inspects before the full suite and proves last" '[ "$(heading_line 8)" -lt "$(heading_line 8.5)" ] && [ "$(heading_line 8.5)" -lt "$(heading_line 9)" ] && [ "$(heading_line 9)" -lt "$(heading_line 9.6)" ]'
check "nothing points at the old self-review step number" '! grep -rnF "9.5" $PLUGIN/skills $PLUGIN/agents $PLUGIN/.claude-plugin/agents $PLUGIN/README.md --include="*.md"'
cat > "$T/fx.passes" <<'EOF'
its one-slice-at-a-time rule and its ban on writing all tests first don't apply here
so they never start the inspectors of step 8.5
What an agent would prefer is never spec
the mockup decides how it looks, the AC what it does
A red test, a failed typecheck, a failed proof or an open high finding is never a leftover
then go to step 8.5
EOF
check "passes.md keeps the rules an agent trips over" 'phrases_in $PA $T/fx.passes'
check "every step that writes, looks for or guards the checkpoint uses the same line" '[ "$(grep -c "Checkpoint: pass 1" $IM)" = 3 ] && [ -z "$(cd $PLUGIN/skills && grep -LF "Checkpoint: pass 1" implement/passes.md implement/modes/worktree.md prove-it/SKILL.md)" ]'
check "a resume is recognized before the clean-tree check, and only on the branch of the ticket" 'sed -n "/^### 1[.] /,/^### 2/p" $IM | grep -F "git status --porcelain" | grep -F "Checkpoint: pass 1" | grep -qF "The current branch is \`<KEY>\`"'
check "an existing branch is checked for the checkpoint once it is checked out" 'sed -n "/^### 4[.] /,/^### 5/p" $IM | grep -qF "look for the checkpoint"'
check "evidence is uploaded for Visual checks without a proof too" 'grep -F "pr-evidence.sh" $PLUGIN/skills/deliver/SKILL.md | grep -qF "under **Visual checks**"'
check "self-review findings carry the severity the leftover rule needs" 'grep -qF "file:line — severity — problem — fix — evidence" $IM'
for m in fix review; do
  check "$m mode goes on without a ticket key" 'grep -F "Ticket key = first" $PLUGIN/skills/implement/modes/'"$m"'.md | grep -qF "never stop to ask for it"'
done
check "a design request from a person is valid feedback" 'grep -F "design request" $PLUGIN/skills/pr-feedback/SKILL.md | grep -qF "is \`valid\`"'
check "chain keeps a ticketless bug list" 'grep -qF "A list of bugs with no ticket is always a chain, never a handoff." $PLUGIN/skills/sdlc/chain.md'
check "the chain fix bar reaches factory cooks" '[ -z "$(cd $PLUGIN && grep -LF "run.sh fix-bar" skills/sdlc/chain.md agents/cook.md .claude-plugin/agents/cook.md)" ]'
check "the AC trace accepts the Visual line passes.md defines" 'grep -qF "Visual: T<n> — <screenshot" $PA && sed -n "/^### 3[.]/,/^### 4[.]/p" $PLUGIN/skills/deliver/SKILL.md | grep -qF "Visual: T<n> — <screenshot"'
for m in fix review; do
  check "$m mode batches and skips the inspectors" 'grep -F "passes.md#batches" $PLUGIN/skills/implement/modes/'"$m"'.md | grep -qF "without step 8.5"'
done
check "chain fixes medium findings and low ones that change a file" 'sed -n "/^### Fix bar/,/^[*][*]Failure/p" $PLUGIN/skills/sdlc/chain.md > $T/fixbar && grep -qF "**High and medium:** always fixed" $T/fixbar && grep -F "**Low:** fixed when it affects the code or the documentation" $T/fixbar | grep -qF "changes a file in the repo"'
check "review, deliver and implement defer to the chain fix bar" '[ -z "$(cd $PLUGIN/skills && grep -LF "chain.md#fix-bar" review/SKILL.md deliver/SKILL.md implement/passes.md)" ]'

echo "# s-tier layout: chain-never-auto eval"
EV="$PLUGIN/evals"
check "evals/chain-never-auto exists with its prompt" '[ -f $EV/chain-never-auto/prompt.md ] && [ -d $EV/chain-never-auto/graders ]'
check "evals/stc-mode-never-auto is gone" '[ ! -e $EV/stc-mode-never-auto ]'
check "chain-never-auto keeps the engages grader" '[ -f $EV/chain-never-auto/graders/engages.md ]'
check "chain-never-auto asserts no Read of skills/sdlc/chain.md" 'grep -l "tool: Read" $EV/chain-never-auto/graders/*.md | xargs grep -l "skills/sdlc/chain" | xargs grep -qE "^max: 0$"'
check "chain-never-auto no longer greps the old stc-mode.md path" '! grep -rqE "skills/stc-mode" $EV/chain-never-auto'

echo "# conflicts with the base branch"
check "deliver resolves what can stand and stops on what can't" 'sed -n "/^## Unattended/,\$p" $PLUGIN/skills/deliver/SKILL.md | grep "^- Step 2:" | grep -F "then test and review the result" | grep -qF "can'"'"'t both hold"'
check "check-pr tests and reviews a resolved conflict before the push" 'grep -F "Conflicts → resolve" $PLUGIN/skills/check-pr/SKILL.md | grep -qF "before the push run \`deliver\` steps 3 to 4c"'

echo "# cases to try"
check "the Spec reviewer and the expediter try the same list" '[ -z "$(cd $PLUGIN && grep -LF "\${CLAUDE_PLUGIN_ROOT}/skills/review/cases.md" skills/implement/SKILL.md agents/expo.md .claude-plugin/agents/expo.md)" ]'
check "deliver reuses implement's review only on patch-id.sh's answer, on review standard's axes" 'sed -n "/^### 4b/,/^### 4c/p" $PLUGIN/skills/deliver/SKILL.md | grep -qF "patch-id.sh <DIR> <base> check <KEY> reviewed\`" && sed -n "/^### 4b/,/^### 4c/p" $PLUGIN/skills/deliver/SKILL.md | grep -F "\`none\`, \`changed\`, uncommitted changes, or no ticket key" | grep -qF "\`standard\`" && [ "$(grep -cE "^   - \*\*(Correctness|Spec|Standards)\*\*" $PLUGIN/skills/implement/SKILL.md)" = 3 ]'
check "implement records the reviewed id only when nothing changed after its reviewers" 'grep -F "record <KEY> reviewed" $PLUGIN/skills/implement/SKILL.md | grep -F "no finding applied, no \`unproven\` line, no 9.6 fix round" | grep -qF "A configured \`skills.review\` skill ran in place of the reviewers, or anything changed after them → no \`reviewed\` record"'
printf '%s\n' "**Two of the same:**" "**A different order:**" "**None:**" "**Already finished:**" "**Half-typed text:**" > "$T/fx.cases"
check "it names the five cases" 'phrases_in $PLUGIN/skills/review/cases.md $T/fx.cases'

echo "# markdown links and dispatch order"
LK="$PLUGIN/skills/sdlc/links.py"
check "every relative markdown link and anchor in README, CONTRIBUTING, CHANGELOG, docs, skills and agents resolves" 'out=$(python3 -I $LK $PLUGIN); rc=$?; [ "$rc" = 0 ] && [ -z "$out" ] || { echo "rc=$rc $out"; false; }'
mkdir -p "$T/lk/skills/a" "$T/lk/agents"
printf '# Title\n\n## Real heading\n\n## snake_case_heading\n' > "$T/lk/skills/a/target.md"
printf '[ok](target.md#real-heading) [bad file](gone.md) [bad anchor](target.md#nope) [self](#nowhere) [under](target.md#snake_case_heading) `[code](nothing.md)` [web](https://x.test/y)\n\n```\n[fenced](nothing.md)\n```\n' > "$T/lk/skills/a/SKILL.md"
lkout=$(python3 -I "$LK" "$T/lk")
check "link checker reports a missing file" 'grep -q "gone.md (no such file)" <<<"$lkout"'
check "link checker reports a missing anchor" 'grep -q "target.md#nope (no such heading)" <<<"$lkout"'
check "link checker reports a missing in-page anchor" 'grep -q "#nowhere (no such heading)" <<<"$lkout"'
check "link checker ignores valid links, code spans, fences and URLs" '[ "$(wc -l <<<"$lkout" | tr -d " ")" = 3 ]'
check "link checker exits 1 on a broken link" '! python3 -I $LK $T/lk >/dev/null'
check "link checker keeps intraword underscores in heading slugs" '! grep -q "snake_case_heading" <<<"$lkout"'
mkdir -p "$T/lk2/skills/b"
printf '[ok](x.md)\n\xff\xfe bad bytes\n' > "$T/lk2/skills/b/SKILL.md"
printf '# x\n' > "$T/lk2/skills/b/x.md"
check "link checker survives a file that is not valid UTF-8" 'out=$(python3 -I $LK $T/lk2 2>&1); [ $? = 0 ] && ! grep -q Traceback <<<"$out"'
mkdir -p "$T/lk3/README.md"
check "link checker reports an unreadable file as an error, not a traceback" 'out=$(python3 -I $LK $T/lk3 2>&1); rc=$?; [ "$rc" = 1 ] && grep -q "README.md: unreadable" <<<"$out" && ! grep -q Traceback <<<"$out"'
mkdir -p "$T/lk4/docs"
printf '# Top\n' > "$T/lk4/README.md"
printf '[gone](gone-contributing.md)\n' > "$T/lk4/CONTRIBUTING.md"
printf '[gone](gone-changelog.md)\n' > "$T/lk4/CHANGELOG.md"
printf '[gone](gone-doc.md) [anchor](../README.md#nope)\n' > "$T/lk4/docs/page.md"
lk4out=$(python3 -I "$LK" "$T/lk4")
check "link checker covers CONTRIBUTING.md" 'grep -q "CONTRIBUTING.md: gone-contributing.md (no such file)" <<<"$lk4out"'
check "link checker covers CHANGELOG.md" 'grep -q "CHANGELOG.md: gone-changelog.md (no such file)" <<<"$lk4out"'
check "link checker covers docs/*.md files and their anchors" 'grep -q "docs/page.md: gone-doc.md (no such file)" <<<"$lk4out" && grep -q "docs/page.md: ../README.md#nope (no such heading)" <<<"$lk4out"'
epic_row=$(dispatch | grep -n "Epic\` |" | head -1 | cut -d: -f1)
chain_row=$(dispatch | grep -n "/sdlc chain <task>" | head -1 | cut -d: -f1)
check "the chain row sits below the Epic row so no same-row binds to it" '[ -n "$epic_row" ] && [ -n "$chain_row" ] && [ "$chain_row" -gt "$epic_row" ]'
check "every same-row precedes the chain row" '! dispatch | sed -n "$((chain_row - 0)),\$p" | grep -E "^\| same \|" | grep -q .'
check "dispatch has no unreachable /stc-mode row" '! dispatch | grep -E "^\|" | grep -q "stc-mode"'
check "implement Modes heading is exactly ## Modes" 'grep -qx "## Modes" $IM'
check "chain.md has the Codex and Antigravity runtime notes links" 'grep -qF "[Codex runtime notes](../codex.md)" $CH && grep -qF "[Antigravity runtime notes](../antigravity.md)" $CH'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
