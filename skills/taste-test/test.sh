#!/usr/bin/env bash
# shellcheck disable=SC2016,SC2034
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "$0")" && pwd)"
CLI="$SKILL_DIR/scripts/taste-test.sh"
SAMPLE="$SKILL_DIR/examples/sample-audit"
BASELINE="$SAMPLE/history/run-20260401-baseline"
T="$(mktemp -d)"
fails=0

check() {
  if eval "$2"; then
    echo "ok    $1"
  else
    echo "FAIL  $1"
    fails=$((fails + 1))
  fi
}
trap 'rm -rf "$T"' EXIT

j() {
  python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));sys.exit(0 if eval(sys.argv[2]) else 1)' "$1" "$2"
}

echo "# skill structure"
check "SKILL.md exists with matching name" 'grep -qx "name: taste-test" "$SKILL_DIR/SKILL.md"'
check "SKILL.md stays concise (<= 130 lines)" '[ "$(wc -l < "$SKILL_DIR/SKILL.md" | tr -d " ")" -le 130 ]'
check "SKILL.md has Unattended section" 'grep -qx "## Unattended" "$SKILL_DIR/SKILL.md"'
check "Codex agents/openai.yaml exists" '[ -f "$SKILL_DIR/agents/openai.yaml" ]'
check "JSON schema parses cleanly" 'python3 -c "import json,sys;json.load(open(sys.argv[1]))" "$SKILL_DIR/schemas/journey-graph.schema.json"'
for ref in methodology audit-modes branch-checklist taxonomy ux-heuristics persistence-and-regression; do
  check "reference $ref.md exists" '[ -f "$SKILL_DIR/references/'"$ref"'.md" ]'
done
for tpl in audit-readme feature-index journey finding report; do
  check "template $tpl.md exists" '[ -f "$SKILL_DIR/templates/'"$tpl"'.md" ]'
done

echo "# example audit validation and coverage"
check "sample audit passes validate" 'bash "$CLI" validate "$SAMPLE" >/dev/null'
check "baseline history snapshot passes validate" 'bash "$CLI" validate "$BASELINE" >/dev/null'
check "sample coverage math (17/18 = 94.4%)" 'j "$SAMPLE/features/checkout/coverage.json" "d[\"transitions_verified\"]==17 and d[\"transitions_in_scope\"]==18 and d[\"verification_coverage_pct\"]==94.4"'
check "functional outcomes separated from UX overlays" 'j "$SAMPLE/features/checkout/coverage.json" "d[\"functional_outcomes\"][\"healthy_transitions\"]==13 and d[\"functional_outcomes\"][\"failed_transitions\"]==4 and d[\"functional_outcomes\"][\"unverified_transitions\"]==1 and d[\"ux_overlays\"][\"ux_friction_transitions\"]==5"'

echo "# rendering and diff"
tree_out="$(bash "$CLI" render "$SAMPLE" --tree)"
check "decision tree includes PASS, BROKEN, DEAD END, FRICTION, UNVERIFIED, REGRESSED" 'grep -q "\[PASS\]" <<<"$tree_out" && grep -q "BROKEN" <<<"$tree_out" && grep -q "DEAD END" <<<"$tree_out" && grep -q "FRICTION" <<<"$tree_out" && grep -q "UNVERIFIED" <<<"$tree_out" && grep -q "REGRESSED" <<<"$tree_out"'
check "decision tree detects loops and shared destinations" 'grep -q "(loop)" <<<"$tree_out" && grep -q "(shared destination)" <<<"$tree_out"'
check "Mermaid journey map contains legend and status classes" 'grep -q "subgraph Legend" "$SAMPLE/features/checkout/journey.mmd" && grep -q "classDef deadend" "$SAMPLE/features/checkout/journey.mmd"'
check "application map generated" 'grep -q "feat_checkout" "$SAMPLE/application-map.mmd"'

diff_out="$T/diff"
check "diff generates diff.json and diff.md" 'bash "$CLI" diff "$BASELINE" "$SAMPLE" --out-dir "$diff_out" >/dev/null && [ -f "$diff_out/diff.json" ] && [ -f "$diff_out/diff.md" ]'
check "diff leaks no local paths" '! grep -qF -e "$SKILL_DIR" -e "$T" "$diff_out/diff.json" "$diff_out/diff.md" && ! grep -rqE "/(Users|home)/" "$SAMPLE"'
check "diff detects promo regression (BUG-004)" 'j "$diff_out/diff.json" "len(d[\"regressions\"])==1 and d[\"regressions\"][0][\"transition_id\"]==\"tr.checkout.cart_populated__apply_promo__cart_populated\" and \"BUG-004\" in d[\"findings\"][\"regressed\"]"'
check "diff detects resolved BUG-005 and fixed transition" 'j "$diff_out/diff.json" "\"BUG-005\" in d[\"findings\"][\"resolved\"] and len(d[\"fixed_transitions\"])==1"'
check "diff detects newly added state-preservation transition" 'j "$diff_out/diff.json" "\"tr.checkout.auth_new_address__refresh_draft__auth_new_address\" in d[\"features\"][\"checkout\"][\"new_transitions\"]"'
check "diff calculates coverage delta (94.1 -> 94.4)" 'j "$diff_out/diff.json" "d[\"coverage_delta\"][\"previous_pct\"]==94.1 and d[\"coverage_delta\"][\"current_pct\"]==94.4 and d[\"coverage_delta\"][\"delta_pct\"]==0.3"'

echo "# html report"
html_audit="$T/html_audit"
cp -R "$SAMPLE" "$html_audit"
html_data() {
  python3 -I -c '
import json, re, sys
page = open(sys.argv[1], encoding="utf-8").read()
d = json.loads(re.search(r"<script type=\"application/json\" id=\"audit-data\">(.*?)</script>", page, re.S).group(1))
sys.exit(0 if eval(sys.argv[2]) else 1)' "$1" "$2"
}
check "html writes report.html into the audit dir" 'bash "$CLI" html "$html_audit" >/dev/null && [ -f "$html_audit/report.html" ]'
check "html loads nothing from the network" '! grep -Eqi "(src|href)=.?https?:|@import|url\(|fetch\(|XMLHttpRequest" "$html_audit/report.html"'
check "html orders open findings by repair order" 'html_data "$html_audit/report.html" "[f[\"id\"] for f in d[\"to_fix\"]]==[\"BUG-004\",\"BUG-003\",\"BUG-001\",\"BUG-002\",\"UX-001\"]"'
check "html keeps resolved findings out of the action plan" 'html_data "$html_audit/report.html" "[f[\"id\"] for f in d[\"closed\"]]==[\"BUG-005\"]"'
check "html lists each unverified path once, with how to check it" 'html_data "$html_audit/report.html" "len(d[\"to_check\"])==1 and \"mock proxy\" in d[\"to_check\"][0][\"how\"]"'
check "html compares with the previous run" 'html_data "$html_audit/report.html" "d[\"changes\"][\"findings\"][\"resolved\"]==[\"BUG-005\"]"'
check "html leaks no local paths" '! grep -qF "$html_audit" "$html_audit/report.html"'
check "html --out writes elsewhere and still links evidence" 'bash "$CLI" html "$html_audit" --out "$T/elsewhere/r.html" >/dev/null && html_data "$T/elsewhere/r.html" "d[\"to_fix\"][0][\"evidence\"][0][\"href\"]==\"../html_audit/features/checkout/evidence/README.md\""'

newer="$T/newer"
cp -R "$SAMPLE" "$newer"
python3 -c '
import json, pathlib, sys
root = pathlib.Path(sys.argv[1]) / "features"
d = json.loads((root / "checkout/graph.json").read_text())
d["feature"].update(id="feat.new", slug="new", name="New")
d["previous_run_id"] = None
d["metadata"]["audited_at"] = "2027-01-01T00:00:00Z"
(root / "new").mkdir()
(root / "new/graph.json").write_text(json.dumps(d))
' "$newer"
check "html still compares runs when the newest feature has no previous run" 'bash "$CLI" html "$newer" >/dev/null && html_data "$newer/report.html" "d[\"changes\"][\"previous_run_id\"]==\"run-20260401-baseline\""'

hostile="$T/hostile"
cp -R "$SAMPLE" "$hostile"
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1]) / "findings.json"
d = json.loads(p.read_text())
d["findings"][0]["title"] = "</script><script>alert(1)</script>"
d["findings"][0]["evidence"] = ["javascript:alert(1)", "../../../../etc/hosts", "console: TypeError"]
p.write_text(json.dumps(d))
' "$hostile"
check "html escapes audit text and links only files inside the audit" 'bash "$CLI" html "$hostile" >/dev/null && ! grep -q "<script>alert" "$hostile/report.html" && html_data "$hostile/report.html" "all(e[\"href\"] is None for f in d[\"to_fix\"] if f[\"id\"]==\"BUG-001\" for e in f[\"evidence\"])"'

echo "# init and snapshot immutability"
proj="$T/proj"
mkdir -p "$proj"
check "init creates valid workspace and feature scaffold" 'bash "$CLI" init "$proj" --feature onboarding --name Onboarding --run-id run-init-1 >/dev/null && bash "$CLI" validate "$proj/.audits" >/dev/null'
check "zero-transition coverage avoids division by zero" 'bash "$CLI" coverage "$proj/.audits" --write >/dev/null && j "$proj/.audits/features/onboarding/coverage.json" "d[\"verification_coverage_pct\"]==0.0"'
check "html handles an audit with no findings or paths" 'bash "$CLI" html "$proj/.audits" >/dev/null && html_data "$proj/.audits/report.html" "d[\"to_fix\"]==[] and d[\"changes\"] is None"'
check "snapshot archives run cleanly" 'bash "$CLI" snapshot "$proj/.audits" run-init-1 >/dev/null && [ -f "$proj/.audits/history/run-init-1/features/onboarding/graph.json" ]'
check "snapshot refuses to overwrite existing run-id" '! bash "$CLI" snapshot "$proj/.audits" run-init-1 >/dev/null 2>&1'

echo "# validation guards"
bad_ref="$T/bad_ref"
cp -R "$SAMPLE" "$bad_ref"
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1]) / "features/checkout/graph.json"
d = json.loads(p.read_text())
d["transitions"][0]["to"] = "st.checkout.does_not_exist"
p.write_text(json.dumps(d))
' "$bad_ref"
check "rejects dangling transition target node" '! bash "$CLI" validate "$bad_ref" >/dev/null 2>&1'

bad_honesty="$T/bad_honesty"
cp -R "$SAMPLE" "$bad_honesty"
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1]) / "features/checkout/graph.json"
d = json.loads(p.read_text())
d["metadata"]["verification_environment"]["runtime_available"] = False
d["metadata"]["verification_environment"]["runtime_type"] = "static-only"
p.write_text(json.dumps(d))
' "$bad_honesty"
check "rejects runtime verification claim when runtime_available=false" '! bash "$CLI" validate "$bad_honesty" >/dev/null 2>&1'

bad_blocked="$T/bad_blocked"
cp -R "$SAMPLE" "$bad_blocked"
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1]) / "features/checkout/graph.json"
d = json.loads(p.read_text())
d["transitions"][0]["functional_status"] = "blocked"
d["transitions"][0]["blocker_reason"] = None
p.write_text(json.dumps(d))
' "$bad_blocked"
check "rejects blocked transition without blocker_reason" '! bash "$CLI" validate "$bad_blocked" >/dev/null 2>&1'

bad_secret="$T/bad_secret"
cp -R "$SAMPLE" "$bad_secret"
printf 'leaked=AKIA1234567890ABCDEF\n' >> "$bad_secret/README.md"
check "rejects secret leak in audit artifacts" '! bash "$CLI" validate "$bad_secret" >/dev/null 2>&1'
check "html refuses to publish an audit that fails validation" '! bash "$CLI" html "$bad_secret" >/dev/null 2>&1 && [ ! -f "$bad_secret/report.html" ]'

bad_stale="$T/bad_stale"
cp -R "$SAMPLE" "$bad_stale"
python3 -c '
import json, pathlib, sys
p = pathlib.Path(sys.argv[1]) / "features/checkout/coverage.json"
d = json.loads(p.read_text())
d["verification_coverage_pct"] = 100.0
p.write_text(json.dumps(d))
' "$bad_stale"
check "rejects stale coverage.json out of sync with graph.json" '! bash "$CLI" validate "$bad_stale" >/dev/null 2>&1'

echo
[ "$fails" -eq 0 ] && echo "all passed" || echo "$fails failed"
exit "$fails"
