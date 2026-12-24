#!/usr/bin/env python3
"""Deterministic CLI for taste-test artifact init, validation, coverage, rendering, diffing, and snapshots."""

import argparse
import datetime
import json
import os
import re
import shutil
import sys
from collections import Counter, defaultdict
from pathlib import Path
from urllib.parse import quote

REPORT_TEMPLATE = Path(__file__).resolve().parent.parent / "templates" / "report.html"

MODES = {"map", "audit", "deep", "ux", "regression", "full", "verify", "fix"}
NODE_KINDS = {
    "entry",
    "decision",
    "state",
    "loading",
    "empty",
    "error",
    "completion",
    "exit",
    "dead_end",
    "orphaned",
    "external",
}
CATEGORIES = {
    "primary_path",
    "navigation",
    "input_validation",
    "application_state",
    "failure_recovery",
    "completion_persistence",
    "cross_feature",
}
EXPECTATION_SOURCES = {"documented", "code-inferred", "observed", "ux-standard"}
FUNCTIONAL_STATUSES = {"pass", "broken", "dead_end", "blocked", "unverified", "regressed"}
FAILED_STATUSES = {"broken", "dead_end", "regressed"}
UX_STATUSES = {"clean", "friction", "not_evaluated"}
TRANSITION_VERIFY = {"runtime", "code", "runtime+code", "not_verified"}
RUNTIME_TYPES = {"browser", "cli", "api", "mobile", "desktop", "test-harness", "static-only"}
TRIGGER_TYPES = {"user_action", "system_event", "browser_navigation", "external_callback", "timeout"}
QUEUE_PRIORITIES = {"high", "medium", "low"}
QUEUE_STATUSES = {"pending", "explored", "deferred", "blocked"}
SEVERITIES = ("P0", "P1", "P2", "P3", "P4")
CONFIDENCES = {"high", "medium", "low"}
FINDING_VERIFY = {
    "runtime-confirmed",
    "code-confirmed",
    "runtime+code-confirmed",
    "suspected",
    "ux-recommendation",
}
FINDING_STATUSES = {
    "New",
    "Open",
    "Confirmed",
    "In progress",
    "Resolved",
    "Regressed",
    "Unable to verify",
    "Accepted",
}
CLOSED_STATUSES = {"Resolved", "Accepted"}
UNRECOVERABLE = {
    "dead_end",
    "infinite_loop",
    "lost_state",
    "persistence_failure",
    "false_success",
    "silent_failure",
}
IMAGE_SUFFIXES = {".png", ".jpg", ".jpeg", ".gif", ".webp"}
REPRO_FREQ = {"always", "intermittent", "conditional", "once", "static-only"}
CLASSIFICATIONS = {
    "broken_branch",
    "dead_end",
    "missing_branch",
    "orphaned_state",
    "infinite_loop",
    "lost_state",
    "false_success",
    "silent_failure",
    "incorrect_transition",
    "inconsistent_state",
    "duplicate_action",
    "broken_recovery",
    "persistence_failure",
    "unnecessary_friction",
    "confusing_navigation",
    "ambiguous_actions",
    "misleading_labels",
    "missing_feedback",
    "poor_error_messaging",
    "unclear_next_steps",
    "inconsistent_interaction_patterns",
    "excessive_cognitive_load",
    "unnecessary_repetition",
    "poor_discoverability",
    "accessibility_barriers",
    "missing_empty_loading_or_error_states",
    "poor_responsive_behavior",
    "lack_of_user_control",
    "preventable_user_mistakes",
}

RE_RUN_ID = re.compile(r"^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$")
RE_FEAT_ID = re.compile(r"^feat\.[a-z0-9][a-z0-9._-]*$")
RE_SLUG = re.compile(r"^[a-z0-9][a-z0-9-]*$")
RE_NODE_ID = re.compile(r"^st\.[a-z0-9][a-z0-9._-]*$")
RE_TR_ID = re.compile(r"^tr\.[a-z0-9][a-z0-9._-]*$")
RE_FINDING_ID = re.compile(r"^(BUG|UX)-[0-9]{3,}$")
RE_BRANCH_ID = re.compile(r"^(st|tr)\.[a-z0-9][a-z0-9._-]*$")

SECRET_PATTERNS = [
    ("private_key", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("aws_access_key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("github_token", re.compile(r"\b(?:ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{20,})\b")),
    ("stripe_live_key", re.compile(r"\bsk_live_[0-9a-zA-Z]{16,}\b")),
    ("bearer_jwt", re.compile(r"Bearer\s+eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}")),
]

REQUIRED_FINDING_KEYS = {
    "id",
    "title",
    "kind",
    "feature",
    "affected_branch_ids",
    "classifications",
    "severity",
    "confidence",
    "verification_method",
    "preconditions",
    "reproduction_steps",
    "expected_behavior",
    "expectation_basis",
    "actual_behavior",
    "user_impact",
    "reproduction_frequency",
    "evidence",
    "recommended_fix",
    "acceptance_criteria",
    "suggested_regression_test",
    "status",
}


def utc_now():
    return datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")


def read_json(path):
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def write_json(path, payload):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as handle:
        json.dump(payload, handle, indent=2)
        handle.write("\n")


def feature_dirs(audit_dir):
    features_root = audit_dir / "features"
    if not features_root.is_dir():
        return []
    return sorted(p for p in features_root.iterdir() if p.is_dir() and (p / "graph.json").is_file())


def load_findings(audit_dir):
    path = audit_dir / "findings.json"
    if not path.is_file():
        return []
    data = read_json(path)
    if isinstance(data, dict) and "findings" in data:
        return data["findings"]
    if isinstance(data, list):
        return data
    raise ValueError(f"{path}: expected JSON object with 'findings' array or top-level array")


def scan_secrets(audit_dir):
    errors = []
    text_suffixes = {".json", ".md", ".mmd", ".txt", ".log", ".yaml", ".yml", ".csv"}
    for path in sorted(audit_dir.rglob("*")):
        if not path.is_file() or path.suffix.lower() not in text_suffixes:
            continue
        content = path.read_text(encoding="utf-8", errors="replace")
        for label, pattern in SECRET_PATTERNS:
            if pattern.search(content):
                errors.append(f"{path.relative_to(audit_dir)}: potential secret detected ({label})")
    return errors


def validate_graph(graph, rel_path, known_findings):
    errors = []
    required_top = {
        "schema_version",
        "audit_run_id",
        "feature",
        "metadata",
        "nodes",
        "transitions",
        "exploration_queue",
    }
    missing = required_top - set(graph.keys())
    if missing:
        errors.append(f"{rel_path}: missing required keys {sorted(missing)}")
        return errors, set(), set()

    if graph["schema_version"] != "1.0.0":
        errors.append(f"{rel_path}: schema_version must be '1.0.0'")
    if not isinstance(graph["audit_run_id"], str) or not RE_RUN_ID.match(graph["audit_run_id"]):
        errors.append(f"{rel_path}: invalid audit_run_id '{graph['audit_run_id']}'")

    feature = graph["feature"]
    for key in ("id", "slug", "name", "user_goals", "entry_points"):
        if key not in feature:
            errors.append(f"{rel_path}: feature missing '{key}'")
    if "id" in feature and not RE_FEAT_ID.match(str(feature["id"])):
        errors.append(f"{rel_path}: invalid feature.id '{feature['id']}'")
    if "slug" in feature and not RE_SLUG.match(str(feature["slug"])):
        errors.append(f"{rel_path}: invalid feature.slug '{feature['slug']}'")

    meta = graph["metadata"]
    if meta.get("mode") not in MODES:
        errors.append(f"{rel_path}: invalid metadata.mode '{meta.get('mode')}'")
    env = meta.get("verification_environment", {})
    runtime_available = env.get("runtime_available")
    if not isinstance(runtime_available, bool):
        errors.append(f"{rel_path}: verification_environment.runtime_available must be boolean")
    if env.get("runtime_type") not in RUNTIME_TYPES:
        errors.append(f"{rel_path}: invalid verification_environment.runtime_type '{env.get('runtime_type')}'")
    if runtime_available is False and env.get("runtime_type") != "static-only":
        errors.append(f"{rel_path}: runtime_available=false requires runtime_type='static-only'")
    boundaries = meta.get("boundaries", {})
    for bkey in ("in_scope", "out_of_scope", "stopping_conditions", "assumptions"):
        if not isinstance(boundaries.get(bkey), list):
            errors.append(f"{rel_path}: metadata.boundaries.{bkey} must be a list")

    node_ids = set()
    if not isinstance(graph["nodes"], list) or not graph["nodes"]:
        errors.append(f"{rel_path}: nodes must be a non-empty list")
    for node in graph.get("nodes", []):
        nid = node.get("id", "")
        if not RE_NODE_ID.match(str(nid)):
            errors.append(f"{rel_path}: invalid node id '{nid}'")
        elif nid in node_ids:
            errors.append(f"{rel_path}: duplicate node id '{nid}'")
        node_ids.add(nid)
        for key in ("label", "kind", "screen", "state_summary"):
            if not node.get(key):
                errors.append(f"{rel_path}: node '{nid}' missing '{key}'")
        if node.get("kind") not in NODE_KINDS:
            errors.append(f"{rel_path}: node '{nid}' invalid kind '{node.get('kind')}'")
        if "expectation_source" in node and node["expectation_source"] not in EXPECTATION_SOURCES:
            errors.append(f"{rel_path}: node '{nid}' invalid expectation_source")
        for fid in node.get("finding_ids", []):
            if not RE_FINDING_ID.match(str(fid)):
                errors.append(f"{rel_path}: node '{nid}' invalid finding id '{fid}'")
            elif known_findings is not None and fid not in known_findings:
                errors.append(f"{rel_path}: node '{nid}' references unknown finding '{fid}'")

    tr_ids = set()
    for tr in graph.get("transitions", []):
        tid = tr.get("id", "")
        if not RE_TR_ID.match(str(tid)):
            errors.append(f"{rel_path}: invalid transition id '{tid}'")
        elif tid in tr_ids:
            errors.append(f"{rel_path}: duplicate transition id '{tid}'")
        tr_ids.add(tid)
        if tr.get("from") not in node_ids:
            errors.append(f"{rel_path}: transition '{tid}' unknown 'from' node '{tr.get('from')}'")
        if tr.get("to") not in node_ids:
            errors.append(f"{rel_path}: transition '{tid}' unknown 'to' node '{tr.get('to')}'")
        if tr.get("category") not in CATEGORIES:
            errors.append(f"{rel_path}: transition '{tid}' invalid category '{tr.get('category')}'")
        if tr.get("trigger_type", "user_action") not in TRIGGER_TYPES:
            errors.append(f"{rel_path}: transition '{tid}' invalid trigger_type '{tr.get('trigger_type')}'")
        if tr.get("expectation_source") not in EXPECTATION_SOURCES:
            errors.append(f"{rel_path}: transition '{tid}' invalid expectation_source '{tr.get('expectation_source')}'")
        fstatus = tr.get("functional_status")
        if fstatus not in FUNCTIONAL_STATUSES:
            errors.append(f"{rel_path}: transition '{tid}' invalid functional_status '{fstatus}'")
        ux_status = tr.get("ux_status", "not_evaluated")
        if ux_status not in UX_STATUSES:
            errors.append(f"{rel_path}: transition '{tid}' invalid ux_status '{ux_status}'")
        vmethod = tr.get("verification_method")
        if vmethod not in TRANSITION_VERIFY:
            errors.append(f"{rel_path}: transition '{tid}' invalid verification_method '{vmethod}'")
        if not isinstance(tr.get("in_scope"), bool):
            errors.append(f"{rel_path}: transition '{tid}' in_scope must be boolean")
        attempted = tr.get("attempted", False)
        verified = tr.get("verified", False)
        if verified and not attempted:
            errors.append(f"{rel_path}: transition '{tid}' cannot be verified without attempted=true")
        if verified and vmethod == "not_verified":
            errors.append(f"{rel_path}: transition '{tid}' verified=true contradicts verification_method='not_verified'")
        if fstatus == "unverified" and verified:
            errors.append(f"{rel_path}: transition '{tid}' functional_status='unverified' cannot have verified=true")
        if fstatus == "blocked" and not tr.get("blocker_reason"):
            errors.append(f"{rel_path}: transition '{tid}' functional_status='blocked' requires blocker_reason")
        if runtime_available is False and vmethod in {"runtime", "runtime+code"}:
            errors.append(f"{rel_path}: transition '{tid}' claims runtime verification while runtime_available=false")
        for fid in tr.get("finding_ids", []):
            if not RE_FINDING_ID.match(str(fid)):
                errors.append(f"{rel_path}: transition '{tid}' invalid finding id '{fid}'")
            elif known_findings is not None and fid not in known_findings:
                errors.append(f"{rel_path}: transition '{tid}' references unknown finding '{fid}'")

    q_ids = set()
    for item in graph.get("exploration_queue", []):
        qid = item.get("id", "")
        if not qid or qid in q_ids:
            errors.append(f"{rel_path}: missing or duplicate queue item id '{qid}'")
        q_ids.add(qid)
        if item.get("from_state") not in node_ids:
            errors.append(f"{rel_path}: queue '{qid}' unknown from_state '{item.get('from_state')}'")
        if item.get("category") not in CATEGORIES:
            errors.append(f"{rel_path}: queue '{qid}' invalid category '{item.get('category')}'")
        if item.get("priority") not in QUEUE_PRIORITIES:
            errors.append(f"{rel_path}: queue '{qid}' invalid priority '{item.get('priority')}'")
        if item.get("status") not in QUEUE_STATUSES:
            errors.append(f"{rel_path}: queue '{qid}' invalid status '{item.get('status')}'")

    return errors, node_ids, tr_ids


def validate_findings(findings, all_branch_ids, runtime_by_feature):
    errors = []
    seen = set()
    for finding in findings:
        fid = finding.get("id", "")
        if not RE_FINDING_ID.match(str(fid)):
            errors.append(f"findings.json: invalid finding id '{fid}'")
        elif fid in seen:
            errors.append(f"findings.json: duplicate finding id '{fid}'")
        seen.add(fid)

        missing = REQUIRED_FINDING_KEYS - set(finding.keys())
        if missing:
            errors.append(f"findings.json: {fid} missing required fields {sorted(missing)}")
            continue

        kind = finding["kind"]
        if kind not in {"functional", "ux"}:
            errors.append(f"findings.json: {fid} invalid kind '{kind}'")
        elif kind == "functional" and not fid.startswith("BUG-"):
            errors.append(f"findings.json: {fid} functional finding must use BUG- prefix")
        elif kind == "ux" and not fid.startswith("UX-"):
            errors.append(f"findings.json: {fid} ux finding must use UX- prefix")

        if finding["severity"] not in SEVERITIES:
            errors.append(f"findings.json: {fid} invalid severity '{finding['severity']}'")
        if finding["confidence"] not in CONFIDENCES:
            errors.append(f"findings.json: {fid} invalid confidence '{finding['confidence']}'")
        if finding["verification_method"] not in FINDING_VERIFY:
            errors.append(f"findings.json: {fid} invalid verification_method '{finding['verification_method']}'")
        if finding["status"] not in FINDING_STATUSES:
            errors.append(f"findings.json: {fid} invalid status '{finding['status']}'")
        if finding["reproduction_frequency"] not in REPRO_FREQ:
            errors.append(f"findings.json: {fid} invalid reproduction_frequency '{finding['reproduction_frequency']}'")

        if not finding["classifications"]:
            errors.append(f"findings.json: {fid} classifications must be non-empty")
        for cls in finding["classifications"]:
            if cls not in CLASSIFICATIONS:
                errors.append(f"findings.json: {fid} invalid classification '{cls}'")

        if not finding["affected_branch_ids"]:
            errors.append(f"findings.json: {fid} affected_branch_ids must be non-empty")
        for bid in finding["affected_branch_ids"]:
            if not RE_BRANCH_ID.match(str(bid)):
                errors.append(f"findings.json: {fid} invalid branch id '{bid}'")
            elif all_branch_ids and bid not in all_branch_ids:
                errors.append(f"findings.json: {fid} affected_branch_id '{bid}' not found in any feature graph")

        if not finding["reproduction_steps"]:
            errors.append(f"findings.json: {fid} reproduction_steps must be non-empty")
        if not finding["acceptance_criteria"]:
            errors.append(f"findings.json: {fid} acceptance_criteria must be non-empty")

        feat_slug = finding["feature"]
        if feat_slug in runtime_by_feature and runtime_by_feature[feat_slug] is False:
            if finding["verification_method"] in {"runtime-confirmed", "runtime+code-confirmed"}:
                errors.append(
                    f"findings.json: {fid} claims runtime confirmation for static-only feature '{feat_slug}'"
                )

    return errors


def compute_feature_coverage(graph, feature_findings):
    transitions = graph.get("transitions", [])
    in_scope = [t for t in transitions if t.get("in_scope", True)]
    out_of_scope = [t for t in transitions if not t.get("in_scope", True)]

    attempted = sum(1 for t in in_scope if t.get("attempted", False))
    verified = sum(1 for t in in_scope if t.get("verified", False))
    pct = round((verified / len(in_scope)) * 100.0, 1) if in_scope else 0.0

    healthy = sum(1 for t in in_scope if t.get("functional_status") == "pass")
    failed = sum(1 for t in in_scope if t.get("functional_status") in FAILED_STATUSES)
    blocked = sum(1 for t in in_scope if t.get("functional_status") == "blocked")
    unverified = sum(1 for t in in_scope if t.get("functional_status") == "unverified")

    ux_clean = sum(1 for t in in_scope if t.get("ux_status", "not_evaluated") == "clean")
    ux_friction = sum(1 for t in in_scope if t.get("ux_status", "not_evaluated") == "friction")
    ux_not_eval = sum(1 for t in in_scope if t.get("ux_status", "not_evaluated") == "not_evaluated")

    pending_queue = sum(1 for q in graph.get("exploration_queue", []) if q.get("status") == "pending")

    sev_functional = {s: 0 for s in SEVERITIES}
    sev_ux = {s: 0 for s in SEVERITIES}
    by_class = Counter()
    by_status = Counter()
    for f in feature_findings:
        sev = f.get("severity")
        if f.get("kind") == "functional" and sev in sev_functional:
            sev_functional[sev] += 1
        elif f.get("kind") == "ux" and sev in sev_ux:
            sev_ux[sev] += 1
        for cls in f.get("classifications", []):
            by_class[cls] += 1
        if f.get("status"):
            by_status[f["status"]] += 1

    return {
        "schema_version": "1.0.0",
        "audit_run_id": graph["audit_run_id"],
        "feature_id": graph["feature"]["id"],
        "feature_slug": graph["feature"]["slug"],
        "states_discovered": len(graph.get("nodes", [])),
        "transitions_discovered": len(transitions),
        "transitions_in_scope": len(in_scope),
        "transitions_out_of_scope": len(out_of_scope),
        "transitions_attempted": attempted,
        "transitions_verified": verified,
        "verification_coverage_pct": pct,
        "functional_outcomes": {
            "healthy_transitions": healthy,
            "failed_transitions": failed,
            "blocked_transitions": blocked,
            "unverified_transitions": unverified,
        },
        "ux_overlays": {
            "ux_clean_transitions": ux_clean,
            "ux_friction_transitions": ux_friction,
            "ux_not_evaluated_transitions": ux_not_eval,
        },
        "outstanding_exploration_candidates": pending_queue,
        "findings_by_severity": {
            "functional": sev_functional,
            "ux": sev_ux,
        },
        "findings_by_status": dict(sorted(by_status.items())),
        "findings_by_classification": dict(sorted(by_class.items())),
    }


def compute_rollup_coverage(audit_dir):
    findings = load_findings(audit_dir)
    by_feature = defaultdict(list)
    for f in findings:
        by_feature[f.get("feature", "")].append(f)

    per_feature = {}
    features_audited = 0
    totals = {
        "states_discovered": 0,
        "transitions_discovered": 0,
        "transitions_in_scope": 0,
        "transitions_out_of_scope": 0,
        "transitions_attempted": 0,
        "transitions_verified": 0,
        "healthy_transitions": 0,
        "failed_transitions": 0,
        "blocked_transitions": 0,
        "unverified_transitions": 0,
        "ux_clean_transitions": 0,
        "ux_friction_transitions": 0,
        "ux_not_evaluated_transitions": 0,
        "outstanding_exploration_candidates": 0,
    }
    sev_functional = {s: 0 for s in SEVERITIES}
    sev_ux = {s: 0 for s in SEVERITIES}
    by_class = Counter()

    fdirs = feature_dirs(audit_dir)
    for fdir in fdirs:
        graph = read_json(fdir / "graph.json")
        slug = graph["feature"]["slug"]
        cov = compute_feature_coverage(graph, by_feature[slug])
        per_feature[slug] = cov
        if cov["transitions_verified"] > 0 or cov["transitions_attempted"] > 0:
            features_audited += 1
        totals["states_discovered"] += cov["states_discovered"]
        totals["transitions_discovered"] += cov["transitions_discovered"]
        totals["transitions_in_scope"] += cov["transitions_in_scope"]
        totals["transitions_out_of_scope"] += cov["transitions_out_of_scope"]
        totals["transitions_attempted"] += cov["transitions_attempted"]
        totals["transitions_verified"] += cov["transitions_verified"]
        totals["healthy_transitions"] += cov["functional_outcomes"]["healthy_transitions"]
        totals["failed_transitions"] += cov["functional_outcomes"]["failed_transitions"]
        totals["blocked_transitions"] += cov["functional_outcomes"]["blocked_transitions"]
        totals["unverified_transitions"] += cov["functional_outcomes"]["unverified_transitions"]
        totals["ux_clean_transitions"] += cov["ux_overlays"]["ux_clean_transitions"]
        totals["ux_friction_transitions"] += cov["ux_overlays"]["ux_friction_transitions"]
        totals["ux_not_evaluated_transitions"] += cov["ux_overlays"]["ux_not_evaluated_transitions"]
        totals["outstanding_exploration_candidates"] += cov["outstanding_exploration_candidates"]

    for f in findings:
        sev = f.get("severity")
        if f.get("kind") == "functional" and sev in sev_functional:
            sev_functional[sev] += 1
        elif f.get("kind") == "ux" and sev in sev_ux:
            sev_ux[sev] += 1
        for cls in f.get("classifications", []):
            by_class[cls] += 1

    in_scope_total = totals["transitions_in_scope"]
    rollup_pct = round((totals["transitions_verified"] / in_scope_total) * 100.0, 1) if in_scope_total else 0.0

    return {
        "features_discovered": len(fdirs),
        "features_audited": features_audited,
        "verification_coverage_pct": rollup_pct,
        "totals": totals,
        "findings_by_severity": {
            "functional": sev_functional,
            "ux": sev_ux,
        },
        "findings_by_classification": dict(sorted(by_class.items())),
        "features": per_feature,
    }


def mmd_id(raw):
    return re.sub(r"[^a-zA-Z0-9_]", "_", raw)


def mmd_escape(text):
    return str(text).replace('"', "'").replace("\n", " ").strip()


def node_style_class(node, outgoing, incoming):
    if node.get("kind") == "dead_end":
        return "deadend"
    statuses = [t.get("functional_status") for t in incoming]
    if "dead_end" in statuses:
        return "deadend"
    if "regressed" in statuses:
        return "regressed"
    if "broken" in statuses:
        return "broken"
    if "blocked" in statuses and "pass" not in statuses:
        return "blocked"
    if any(t.get("ux_status") == "friction" for t in incoming):
        return "friction"
    if "pass" in statuses or node.get("kind") == "entry":
        if any(t.get("ux_status") == "friction" for t in outgoing) and not incoming:
            return "pass"
        return "pass"
    return "unverified"


def render_feature_mermaid(graph):
    lines = [
        "flowchart TD",
        "  classDef pass fill:#dcfce7,stroke:#15803d,color:#14532d",
        "  classDef broken fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d",
        "  classDef deadend fill:#7f1d1d,stroke:#450a0a,color:#ffffff",
        "  classDef friction fill:#fef3c7,stroke:#b45309,color:#78350f",
        "  classDef unverified fill:#e2e8f0,stroke:#475569,color:#1e293b",
        "  classDef blocked fill:#f3e8ff,stroke:#7e22ce,color:#581c87",
        "  classDef regressed fill:#ffedd5,stroke:#c2410c,color:#7c2d12",
        "",
        "  subgraph Legend",
        '    L_PASS["PASS"]:::pass',
        '    L_BROKEN["BROKEN"]:::broken',
        '    L_DEADEND["DEAD END"]:::deadend',
        '    L_FRICTION["UX FRICTION"]:::friction',
        '    L_UNVERIFIED["UNVERIFIED"]:::unverified',
        '    L_BLOCKED["BLOCKED"]:::blocked',
        '    L_REGRESSED["REGRESSED"]:::regressed',
        "  end",
        "",
    ]

    incoming = defaultdict(list)
    outgoing = defaultdict(list)
    for tr in graph.get("transitions", []):
        incoming[tr["to"]].append(tr)
        outgoing[tr["from"]].append(tr)

    feat_name = mmd_escape(graph["feature"]["name"])
    lines.append(f'  subgraph Feature["{feat_name} ({graph["feature"]["id"]})"]')
    for node in graph.get("nodes", []):
        mid = mmd_id(node["id"])
        label = mmd_escape(node["label"])
        fids = node.get("finding_ids", [])
        suffix = f" ({', '.join(fids)})" if fids else ""
        cls = node_style_class(node, outgoing[node["id"]], incoming[node["id"]])
        lines.append(f'    {mid}["{label}{suffix}"]:::{cls}')

    for tr in graph.get("transitions", []):
        src = mmd_id(tr["from"])
        dst = mmd_id(tr["to"])
        tag = tr["functional_status"].upper().replace("_", " ")
        ux = " + UX FRICTION" if tr.get("ux_status") == "friction" else ""
        fids = tr.get("finding_ids", [])
        fnote = f" — {', '.join(fids)}" if fids else ""
        action = mmd_escape(tr["action"])
        lines.append(f'    {src} -->|"{action} [{tag}{ux}{fnote}]"| {dst}')

    lines.append("  end")
    return "\n".join(lines) + "\n"


def render_decision_tree(graph):
    nodes = {n["id"]: n for n in graph.get("nodes", [])}
    outgoing = defaultdict(list)
    incoming_count = Counter()
    for tr in graph.get("transitions", []):
        outgoing[tr["from"]].append(tr)
        if tr["to"] != tr["from"]:
            incoming_count[tr["to"]] += 1

    entries = [
        n["id"]
        for n in graph.get("nodes", [])
        if n.get("kind") == "entry" or (incoming_count[n["id"]] == 0 and outgoing.get(n["id"]))
    ]
    if not entries and graph.get("nodes"):
        entries = [graph["nodes"][0]["id"]]

    lines = [graph["feature"]["name"]]
    expanded = set()

    def badge(tr):
        status = tr["functional_status"].upper().replace("_", " ")
        parts = [status]
        if tr.get("ux_status") == "friction":
            parts.append("FRICTION")
        fids = tr.get("finding_ids", [])
        if fids:
            return f"[{' / '.join(parts)} — {', '.join(fids)}]"
        return f"[{' / '.join(parts)}]"

    def walk(node_id, prefix, path_seen):
        expanded.add(node_id)
        edges = outgoing.get(node_id, [])
        for idx, tr in enumerate(edges):
            is_last = idx == len(edges) - 1
            connector = "└── " if is_last else "├── "
            next_prefix = prefix + ("    " if is_last else "│   ")
            target = nodes.get(tr["to"], {"label": tr["to"]})
            if tr["to"] in path_seen:
                lines.append(f"{prefix}{connector}{tr['action']} -> {target['label']} {badge(tr)} (loop)")
            elif tr["to"] in expanded and outgoing.get(tr["to"]):
                lines.append(
                    f"{prefix}{connector}{tr['action']} -> {target['label']} {badge(tr)} (shared destination)"
                )
            else:
                lines.append(f"{prefix}{connector}{tr['action']} -> {target['label']} {badge(tr)}")
                walk(tr["to"], next_prefix, path_seen | {tr["to"]})

    for idx, entry_id in enumerate(entries):
        is_last = idx == len(entries) - 1
        connector = "└── " if is_last else "├── "
        next_prefix = "    " if is_last else "│   "
        lines.append(f"{connector}{nodes[entry_id]['label']}")
        walk(entry_id, next_prefix, {entry_id})

    return "\n".join(lines) + "\n"


def render_application_map(audit_dir):
    rollup = compute_rollup_coverage(audit_dir)
    lines = [
        "flowchart LR",
        "  classDef pass fill:#dcfce7,stroke:#15803d,color:#14532d",
        "  classDef broken fill:#fee2e2,stroke:#b91c1c,color:#7f1d1d",
        "  classDef friction fill:#fef3c7,stroke:#b45309,color:#78350f",
        "  classDef unverified fill:#e2e8f0,stroke:#475569,color:#1e293b",
        "",
        "  subgraph Legend",
        '    L1["Healthy"]:::pass',
        '    L2["Has Functional Failures"]:::broken',
        '    L3["UX Friction Only"]:::friction',
        '    L4["Unverified"]:::unverified',
        "  end",
        "",
    ]

    graphs = {}
    for fdir in feature_dirs(audit_dir):
        graph = read_json(fdir / "graph.json")
        graphs[graph["feature"]["id"]] = graph

    for fid, graph in sorted(graphs.items()):
        slug = graph["feature"]["slug"]
        cov = rollup["features"][slug]
        failed = cov["functional_outcomes"]["failed_transitions"]
        ux_f = cov["ux_overlays"]["ux_friction_transitions"]
        pct = cov["verification_coverage_pct"]
        if failed > 0:
            cls = "broken"
        elif cov["transitions_verified"] == 0:
            cls = "unverified"
        elif ux_f > 0:
            cls = "friction"
        else:
            cls = "pass"
        mid = mmd_id(fid)
        label = mmd_escape(f"{graph['feature']['name']} ({pct}% verified, {failed} failed, {ux_f} UX)")
        lines.append(f'  {mid}["{label}"]:::{cls}')

    for fid, graph in sorted(graphs.items()):
        parent = graph["feature"].get("parent_feature_id")
        if parent and parent in graphs:
            lines.append(f"  {mmd_id(parent)} --> {mmd_id(fid)}")
        for dep in graph["feature"].get("dependencies", []):
            if dep in graphs:
                lines.append(f'  {mmd_id(fid)} -.->|"depends on"| {mmd_id(dep)}')

    return "\n".join(lines) + "\n"


def diff_runs(prev_dir, curr_dir):
    prev_graphs = {
        read_json(fdir / "graph.json")["feature"]["slug"]: read_json(fdir / "graph.json")
        for fdir in feature_dirs(prev_dir)
    }
    curr_graphs = {
        read_json(fdir / "graph.json")["feature"]["slug"]: read_json(fdir / "graph.json")
        for fdir in feature_dirs(curr_dir)
    }

    prev_findings = {f["id"]: f for f in load_findings(prev_dir)}
    curr_findings = {f["id"]: f for f in load_findings(curr_dir)}

    prev_cov = compute_rollup_coverage(prev_dir)
    curr_cov = compute_rollup_coverage(curr_dir)

    all_slugs = sorted(set(prev_graphs) | set(curr_graphs))
    feature_diffs = {}
    regressions = []
    fixed_transitions = []

    for slug in all_slugs:
        p_graph = prev_graphs.get(slug)
        c_graph = curr_graphs.get(slug)
        p_nodes = {n["id"]: n for n in p_graph.get("nodes", [])} if p_graph else {}
        c_nodes = {n["id"]: n for n in c_graph.get("nodes", [])} if c_graph else {}
        p_trs = {t["id"]: t for t in p_graph.get("transitions", [])} if p_graph else {}
        c_trs = {t["id"]: t for t in c_graph.get("transitions", [])} if c_graph else {}

        new_nodes = sorted(set(c_nodes) - set(p_nodes))
        removed_nodes = sorted(set(p_nodes) - set(c_nodes))
        new_trs = sorted(set(c_trs) - set(p_trs))
        removed_trs = sorted(set(p_trs) - set(c_trs))
        changed_trs = []

        for tid in sorted(set(p_trs) & set(c_trs)):
            pt, ct = p_trs[tid], c_trs[tid]
            changes = {}
            for field in ("action", "expected_outcome", "functional_status", "ux_status", "verified"):
                if pt.get(field) != ct.get(field):
                    changes[field] = {"previous": pt.get(field), "current": ct.get(field)}
            if changes:
                changed_trs.append({"id": tid, "changes": changes})
            p_stat, c_stat = pt.get("functional_status"), ct.get("functional_status")
            if p_stat == "pass" and c_stat in FAILED_STATUSES:
                regressions.append(
                    {
                        "feature": slug,
                        "transition_id": tid,
                        "action": ct.get("action"),
                        "previous_status": p_stat,
                        "current_status": c_stat,
                        "finding_ids": ct.get("finding_ids", []),
                    }
                )
            elif p_stat in FAILED_STATUSES and c_stat == "pass":
                fixed_transitions.append(
                    {
                        "feature": slug,
                        "transition_id": tid,
                        "action": ct.get("action"),
                        "previous_status": p_stat,
                        "current_status": c_stat,
                    }
                )

        feature_diffs[slug] = {
            "new_nodes": new_nodes,
            "removed_nodes": removed_nodes,
            "new_transitions": new_trs,
            "removed_transitions": removed_trs,
            "changed_transitions": changed_trs,
        }

    new_findings = sorted(set(curr_findings) - set(prev_findings))
    resolved_findings = []
    regressed_findings = []
    recurring_findings = []
    status_changes = []

    for fid in sorted(set(curr_findings)):
        cf = curr_findings[fid]
        pf = prev_findings.get(fid)
        if pf is None:
            if cf.get("status") == "Regressed":
                regressed_findings.append(fid)
            continue
        p_st, c_st = pf.get("status"), cf.get("status")
        if p_st != c_st:
            status_changes.append({"id": fid, "previous": p_st, "current": c_st})
        if c_st == "Resolved" and p_st != "Resolved":
            resolved_findings.append(fid)
        elif c_st == "Regressed" or (p_st == "Resolved" and c_st in {"Open", "Confirmed", "New", "Regressed"}):
            regressed_findings.append(fid)
        elif c_st in {"Open", "Confirmed", "In progress"}:
            recurring_findings.append(fid)

    return {
        "generated_at": utc_now(),
        "coverage_delta": {
            "previous_pct": prev_cov["verification_coverage_pct"],
            "current_pct": curr_cov["verification_coverage_pct"],
            "delta_pct": round(curr_cov["verification_coverage_pct"] - prev_cov["verification_coverage_pct"], 1),
            "previous_verified": prev_cov["totals"]["transitions_verified"],
            "current_verified": curr_cov["totals"]["transitions_verified"],
            "previous_in_scope": prev_cov["totals"]["transitions_in_scope"],
            "current_in_scope": curr_cov["totals"]["transitions_in_scope"],
            "previous_healthy": prev_cov["totals"]["healthy_transitions"],
            "current_healthy": curr_cov["totals"]["healthy_transitions"],
            "previous_failed": prev_cov["totals"]["failed_transitions"],
            "current_failed": curr_cov["totals"]["failed_transitions"],
        },
        "regressions": regressions,
        "fixed_transitions": fixed_transitions,
        "findings": {
            "new": new_findings,
            "resolved": sorted(set(resolved_findings)),
            "regressed": sorted(set(regressed_findings)),
            "recurring": sorted(set(recurring_findings)),
            "status_changes": status_changes,
        },
        "features": feature_diffs,
    }


def render_diff_markdown(diff_data):
    cd = diff_data["coverage_delta"]
    sign = "+" if cd["delta_pct"] >= 0 else ""
    lines = [
        "# Audit Comparison Summary",
        "",
        f"- **Generated (UTC)**: `{diff_data['generated_at']}`",
        f"- **Coverage**: `{cd['previous_pct']}%` → `{cd['current_pct']}%` ({sign}{cd['delta_pct']} pp)",
        f"- **Verified / In-Scope Transitions**: `{cd['previous_verified']}/{cd['previous_in_scope']}` → `{cd['current_verified']}/{cd['current_in_scope']}`",
        f"- **Healthy Transitions**: `{cd['previous_healthy']}` → `{cd['current_healthy']}`",
        f"- **Failed Transitions**: `{cd['previous_failed']}` → `{cd['current_failed']}`",
        "",
        "## Regressions",
    ]
    if diff_data["regressions"]:
        for reg in diff_data["regressions"]:
            fids = ", ".join(reg["finding_ids"]) if reg["finding_ids"] else "unlinked"
            lines.append(
                f"- `{reg['transition_id']}` ({reg['feature']}): `{reg['previous_status']}` → `{reg['current_status']}` — {reg['action']} ({fids})"
            )
    else:
        lines.append("- None detected.")

    lines.extend(["", "## Fixed Transitions"])
    if diff_data["fixed_transitions"]:
        for fx in diff_data["fixed_transitions"]:
            lines.append(
                f"- `{fx['transition_id']}` ({fx['feature']}): `{fx['previous_status']}` → `{fx['current_status']}` — {fx['action']}"
            )
    else:
        lines.append("- None.")

    finfo = diff_data["findings"]
    lines.extend(
        [
            "",
            "## Findings Delta",
            f"- **New**: {', '.join(finfo['new']) or 'None'}",
            f"- **Resolved**: {', '.join(finfo['resolved']) or 'None'}",
            f"- **Regressed**: {', '.join(finfo['regressed']) or 'None'}",
            f"- **Recurring**: {', '.join(finfo['recurring']) or 'None'}",
            "",
            "## Graph Changes by Feature",
        ]
    )
    for slug, fdiff in sorted(diff_data["features"].items()):
        lines.append(f"### `{slug}`")
        lines.append(f"- New states: {', '.join(fdiff['new_nodes']) or 'None'}")
        lines.append(f"- Removed states: {', '.join(fdiff['removed_nodes']) or 'None'}")
        lines.append(f"- New transitions: {', '.join(fdiff['new_transitions']) or 'None'}")
        lines.append(f"- Removed transitions: {', '.join(fdiff['removed_transitions']) or 'None'}")
        lines.append(f"- Changed transitions: {len(fdiff['changed_transitions'])}")
    return "\n".join(lines) + "\n"


def repair_rank(finding):
    return (
        SEVERITIES.index(finding["severity"]),
        not UNRECOVERABLE & set(finding["classifications"]),
        finding["status"] != "Regressed",
        finding["reproduction_frequency"] != "always",
        -len(finding["affected_branch_ids"]),
        ("high", "medium", "low").index(finding["confidence"]),
        finding["id"],
    )


def link_evidence(audit_dir, out_dir, text):
    for candidate in (text, text.split(" — ")[0].strip("` ")):
        try:
            target = (audit_dir / candidate).resolve()
            inside = target.is_file() and audit_dir in target.parents
        except (OSError, ValueError):
            continue
        if inside:
            href = quote(Path(os.path.relpath(target, out_dir)).as_posix())
            return {"text": text, "href": href, "image": target.suffix.lower() in IMAGE_SUFFIXES}
    return {"text": text, "href": None, "image": False}


def paths_to_check(graphs):
    items = []
    for graph in graphs:
        slug = graph["feature"]["slug"]
        pending = [q for q in graph["exploration_queue"] if q["status"] in {"pending", "blocked"}]
        queued = {q.get("resulting_transition_id"): q for q in pending}
        unchecked = [
            t for t in graph["transitions"] if t["in_scope"] and t["functional_status"] in {"unverified", "blocked"}
        ]
        unchecked_ids = {t["id"] for t in unchecked}
        for tr in unchecked:
            plan = queued.get(tr["id"], {})
            items.append(
                {
                    "id": tr["id"],
                    "feature": slug,
                    "transition_id": tr["id"],
                    "title": tr["action"],
                    "how": plan.get("proposed_action"),
                    "why": tr.get("blocker_reason") or plan.get("rationale"),
                    "expected": tr.get("expected_outcome"),
                }
            )
        for item in pending:
            if item.get("resulting_transition_id") not in unchecked_ids:
                items.append(
                    {
                        "id": item["id"],
                        "feature": slug,
                        "transition_id": None,
                        "title": item.get("proposed_action") or item["id"],
                        "how": None,
                        "why": item.get("rationale"),
                        "expected": None,
                    }
                )
    return items


def audited_at(graph):
    return str(graph["metadata"].get("audited_at") or "")


def changes_since_previous(audit_dir, graphs):
    compared = [g for g in graphs if RE_RUN_ID.match(str(g.get("previous_run_id") or ""))]
    if not compared:
        return None
    run_id = max(compared, key=audited_at)["previous_run_id"]
    prev_dir = audit_dir / "history" / run_id
    if not feature_dirs(prev_dir):
        return None
    diff = diff_runs(prev_dir, audit_dir)
    return {
        "previous_run_id": run_id,
        **{key: diff[key] for key in ("coverage_delta", "regressions", "fixed_transitions", "findings")},
    }


def build_report_data(audit_dir, out_dir):
    graphs = [read_json(fdir / "graph.json") for fdir in feature_dirs(audit_dir)]
    latest = max(graphs, key=audited_at)
    findings = sorted(load_findings(audit_dir), key=repair_rank)
    for finding in findings:
        finding["evidence"] = [link_evidence(audit_dir, out_dir, str(item)) for item in finding["evidence"]]
    rollup = compute_rollup_coverage(audit_dir)
    return {
        "run_id": latest["audit_run_id"],
        "coverage_pct": rollup["verification_coverage_pct"],
        "totals": rollup["totals"],
        "to_fix": [f for f in findings if f["status"] not in CLOSED_STATUSES],
        "to_check": paths_to_check(graphs),
        "closed": [f for f in findings if f["status"] in CLOSED_STATUSES],
        "changes": changes_since_previous(audit_dir, graphs),
        "latest": latest["metadata"],
        "features": graphs,
    }


def render_html_report(data):
    payload = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    for char in "<>&\u2028\u2029":
        payload = payload.replace(char, f"\\u{ord(char):04x}")
    return REPORT_TEMPLATE.read_text(encoding="utf-8").replace("__AUDIT_DATA__", payload, 1)


def cmd_html(args):
    if cmd_validate(args) != 0:
        print("error: report.html not written; fix the validation failures above first", file=sys.stderr)
        return 1
    audit_dir = Path(args.audit_dir).resolve()
    out = Path(args.out).resolve() if args.out else audit_dir / "report.html"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(render_html_report(build_report_data(audit_dir, out.parent)), encoding="utf-8")
    print(f"wrote {out}\nopen {out.as_uri()}")
    return 0


def cmd_init(args):
    root = Path(args.project_root).resolve()
    audit_dir = root / args.audit_dir
    (audit_dir / "features").mkdir(parents=True, exist_ok=True)
    (audit_dir / "history").mkdir(parents=True, exist_ok=True)

    run_id = args.run_id or f"run-{datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%d-%H%M%S')}"
    now = utc_now()

    readme = audit_dir / "README.md"
    if not readme.exists():
        readme.write_text(
            f"# Journey Audit Workspace\n\nInitialized `{run_id}` at `{now}`.\n",
            encoding="utf-8",
        )
    findex = audit_dir / "feature-index.md"
    if not findex.exists():
        findex.write_text("# Feature Inventory\n\n| Feature ID | Name | Status |\n|---|---|---|\n", encoding="utf-8")
    findings_path = audit_dir / "findings.json"
    if not findings_path.exists():
        write_json(findings_path, {"schema_version": "1.0.0", "audit_run_id": run_id, "findings": []})

    if args.feature:
        slug = args.feature
        if not RE_SLUG.match(slug):
            print(f"error: invalid feature slug '{slug}' (use lowercase a-z, 0-9, hyphens)", file=sys.stderr)
            return 1
        name = args.name or slug.replace("-", " ").title()
        fdir = audit_dir / "features" / slug
        (fdir / "evidence").mkdir(parents=True, exist_ok=True)
        graph_path = fdir / "graph.json"
        if not graph_path.exists():
            starter = {
                "schema_version": "1.0.0",
                "audit_run_id": run_id,
                "previous_run_id": None,
                "feature": {
                    "id": f"feat.{slug}",
                    "slug": slug,
                    "name": name,
                    "parent_feature_id": None,
                    "user_goals": [f"Complete {name} successfully"],
                    "entry_points": ["TBD"],
                    "prerequisites": [],
                    "dependencies": [],
                    "supported_roles": ["user"],
                    "in_scope": True,
                },
                "metadata": {
                    "mode": args.mode,
                    "audited_at": now,
                    "app_version": None,
                    "git_commit": None,
                    "git_branch": None,
                    "verification_environment": {
                        "runtime_available": False,
                        "runtime_type": "static-only",
                        "base_url": None,
                        "notes": "Update once runtime environment is verified.",
                    },
                    "boundaries": {
                        "in_scope": [name],
                        "out_of_scope": [],
                        "stopping_conditions": [],
                        "assumptions": [],
                        "remaining_unknowns": [],
                    },
                },
                "nodes": [
                    {
                        "id": f"st.{slug}.entry",
                        "label": f"{name} Entry",
                        "kind": "entry",
                        "screen": name,
                        "route_or_identifier": None,
                        "state_summary": f"Initial entry state for {name}.",
                        "context_dimensions": {},
                        "expectation_source": "code-inferred",
                        "finding_ids": [],
                        "evidence_refs": [],
                        "source_refs": [],
                    }
                ],
                "transitions": [],
                "exploration_queue": [],
            }
            write_json(graph_path, starter)
        findings_md = fdir / "findings.md"
        if not findings_md.exists():
            findings_md.write_text(f"# Findings: {name}\n\nNo findings recorded yet.\n", encoding="utf-8")

    print(f"initialized {audit_dir}")
    return 0


def cmd_validate(args):
    audit_dir = Path(args.audit_dir).resolve()
    if not audit_dir.is_dir():
        print(f"error: audit directory not found: {audit_dir}", file=sys.stderr)
        return 1

    errors = []
    findings = []
    findings_path = audit_dir / "findings.json"
    known_finding_ids = None
    if findings_path.is_file():
        try:
            findings = load_findings(audit_dir)
            known_finding_ids = {f.get("id") for f in findings if isinstance(f, dict) and f.get("id")}
        except (ValueError, json.JSONDecodeError) as exc:
            errors.append(f"findings.json: parse error ({exc})")

    fdirs = feature_dirs(audit_dir)
    if not fdirs:
        errors.append("no feature graph.json files found under features/*/")

    all_branch_ids = set()
    runtime_by_feature = {}
    graphs_by_slug = {}

    for fdir in fdirs:
        gpath = fdir / "graph.json"
        rel = str(gpath.relative_to(audit_dir))
        try:
            graph = read_json(gpath)
        except json.JSONDecodeError as exc:
            errors.append(f"{rel}: invalid JSON ({exc})")
            continue
        g_errors, nids, tids = validate_graph(graph, rel, known_finding_ids)
        errors.extend(g_errors)
        all_branch_ids.update(nids)
        all_branch_ids.update(tids)
        slug = graph.get("feature", {}).get("slug", fdir.name)
        runtime_by_feature[slug] = graph.get("metadata", {}).get("verification_environment", {}).get("runtime_available")
        graphs_by_slug[slug] = (fdir, graph)

    if findings_path.is_file() and known_finding_ids is not None:
        errors.extend(validate_findings(findings, all_branch_ids, runtime_by_feature))

    by_feature = defaultdict(list)
    for f in findings:
        by_feature[f.get("feature", "")].append(f)

    for slug, (fdir, graph) in graphs_by_slug.items():
        cov_path = fdir / "coverage.json"
        if cov_path.is_file() and not errors:
            try:
                existing_cov = read_json(cov_path)
                expected_cov = compute_feature_coverage(graph, by_feature[slug])
                for key in (
                    "states_discovered",
                    "transitions_discovered",
                    "transitions_in_scope",
                    "transitions_attempted",
                    "transitions_verified",
                    "verification_coverage_pct",
                    "functional_outcomes",
                    "ux_overlays",
                    "outstanding_exploration_candidates",
                ):
                    if existing_cov.get(key) != expected_cov.get(key):
                        errors.append(
                            f"{cov_path.relative_to(audit_dir)}: stale '{key}' (got {existing_cov.get(key)}, expected {expected_cov.get(key)})"
                        )
            except json.JSONDecodeError as exc:
                errors.append(f"{cov_path.relative_to(audit_dir)}: invalid JSON ({exc})")

    errors.extend(scan_secrets(audit_dir))

    if errors:
        for err in errors:
            print(f"FAIL: {err}", file=sys.stderr)
        return 1

    print(f"OK: validated {len(fdirs)} feature graph(s) and {len(findings)} finding(s) in {audit_dir}")
    return 0


def cmd_coverage(args):
    audit_dir = Path(args.audit_dir).resolve()
    rollup = compute_rollup_coverage(audit_dir)
    if args.write:
        for fdir in feature_dirs(audit_dir):
            graph = read_json(fdir / "graph.json")
            slug = graph["feature"]["slug"]
            write_json(fdir / "coverage.json", rollup["features"][slug])
    print(json.dumps(rollup, indent=2))
    return 0


def cmd_render(args):
    audit_dir = Path(args.audit_dir).resolve()
    fdirs = feature_dirs(audit_dir)
    if not fdirs:
        print("error: no feature graphs found", file=sys.stderr)
        return 1

    output_parts = []
    for fdir in fdirs:
        graph = read_json(fdir / "graph.json")
        mermaid_src = render_feature_mermaid(graph)
        tree_src = render_decision_tree(graph)
        if args.write:
            (fdir / "journey.mmd").write_text(mermaid_src, encoding="utf-8")
        if args.tree:
            output_parts.append(tree_src)
        else:
            output_parts.append(f"% feature: {graph['feature']['slug']}\n{mermaid_src}")

    app_map = render_application_map(audit_dir)
    if args.write:
        (audit_dir / "application-map.mmd").write_text(app_map, encoding="utf-8")
        print(f"rendered {len(fdirs)} feature map(s) and application-map.mmd in {audit_dir}")
    else:
        print("\n".join(output_parts))
    return 0


def cmd_diff(args):
    prev_dir = Path(args.prev_dir).resolve()
    curr_dir = Path(args.curr_dir).resolve()
    diff_data = diff_runs(prev_dir, curr_dir)
    md = render_diff_markdown(diff_data)

    if args.out_dir:
        out = Path(args.out_dir).resolve()
        out.mkdir(parents=True, exist_ok=True)
        write_json(out / "diff.json", diff_data)
        (out / "diff.md").write_text(md, encoding="utf-8")
        print(f"wrote diff.json and diff.md to {out}")
    elif args.json:
        print(json.dumps(diff_data, indent=2))
    else:
        print(md)
    return 0


def cmd_snapshot(args):
    audit_dir = Path(args.audit_dir).resolve()
    run_id = args.run_id
    if not RE_RUN_ID.match(run_id):
        print(f"error: invalid run-id '{run_id}'", file=sys.stderr)
        return 1
    dest = audit_dir / "history" / run_id
    if dest.exists():
        print(f"error: snapshot already exists (refusing to overwrite): {dest}", file=sys.stderr)
        return 1

    dest.mkdir(parents=True, exist_ok=False)
    for name in ("findings.json", "summary.md", "feature-index.md", "application-map.mmd"):
        src = audit_dir / name
        if src.is_file():
            shutil.copy2(src, dest / name)

    for fdir in feature_dirs(audit_dir):
        target_fdir = dest / "features" / fdir.name
        target_fdir.mkdir(parents=True, exist_ok=True)
        for name in ("graph.json", "coverage.json", "journey.mmd", "journey.md", "findings.md"):
            src = fdir / name
            if src.is_file():
                shutil.copy2(src, target_fdir / name)

    print(f"snapshot created at {dest}")
    return 0


def build_parser():
    parser = argparse.ArgumentParser(prog="audit_tool.py")
    sub = parser.add_subparsers(dest="command", required=True)

    p_init = sub.add_parser("init", help="Initialize .audits/ workspace and optional feature scaffold")
    p_init.add_argument("project_root")
    p_init.add_argument("--audit-dir", default=".audits")
    p_init.add_argument("--feature")
    p_init.add_argument("--name")
    p_init.add_argument("--run-id")
    p_init.add_argument("--mode", default="audit", choices=sorted(MODES))
    p_init.set_defaults(func=cmd_init)

    p_val = sub.add_parser("validate", help="Validate graphs, findings, coverage, integrity, and secrets")
    p_val.add_argument("audit_dir")
    p_val.set_defaults(func=cmd_validate)

    p_cov = sub.add_parser("coverage", help="Calculate per-feature and rollup coverage ledgers")
    p_cov.add_argument("audit_dir")
    p_cov.add_argument("--write", action="store_true")
    p_cov.set_defaults(func=cmd_coverage)

    p_ren = sub.add_parser("render", help="Render Mermaid diagrams and decision trees from graphs")
    p_ren.add_argument("audit_dir")
    p_ren.add_argument("--write", action="store_true")
    p_ren.add_argument("--tree", action="store_true")
    p_ren.set_defaults(func=cmd_render)

    p_html = sub.add_parser("html", help="Validate, then write the interactive single-file report.html")
    p_html.add_argument("audit_dir")
    p_html.add_argument("--out", help="output file (default: <audit_dir>/report.html)")
    p_html.set_defaults(func=cmd_html)

    p_diff = sub.add_parser("diff", help="Compare two audit runs and detect regressions")
    p_diff.add_argument("prev_dir")
    p_diff.add_argument("curr_dir")
    p_diff.add_argument("--out-dir")
    p_diff.add_argument("--json", action="store_true")
    p_diff.set_defaults(func=cmd_diff)

    p_snap = sub.add_parser("snapshot", help="Archive current audit state immutably into history/<run-id>")
    p_snap.add_argument("audit_dir")
    p_snap.add_argument("run_id")
    p_snap.set_defaults(func=cmd_snapshot)

    return parser


def main():
    parser = build_parser()
    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
