#!/bin/zsh
# ==============================================================================
# macharden - lib/catalog.sh
# Control catalog, single-control explanation and mSCP crosswalk views.
#
# The catalog is discovery output only: it reads the check registry, the
# compliance mappings and data/mscp_crosswalk.json. It never runs a detector.
# --explain is different: the CLI runs that one check first and the explanation
# then includes the evidence, result and remediation it recorded.
# ==============================================================================

# Print the catalog for the registered checks. Usage: catalog_list_checks [category]
catalog_list_checks() {
    local category="${1:-all}"
    category="${category:l}"

    require_python3 "--list-checks" || return 1

    local crosswalk_file="${BASE_DIR:-.}/data/mscp_crosswalk.json"
    if [[ ! -f "$crosswalk_file" ]]; then
        echo "Error: mSCP crosswalk data not found at $crosswalk_file" >&2
        return 1
    fi

    local rows=()
    local i
    for (( i = 1; i <= ${#REG_IDS[@]}; i++ )); do
        rows+=("${REG_IDS[i]}"$'\t'"${REG_CATEGORIES[i]}"$'\t'"${REG_TITLES[i]}"$'\t'"${REG_WEIGHTS[i]}")
    done

    python3 - "$BASE_DIR" "$category" "${rows[@]}" <<'PY'
import json
import sys

base, category = sys.argv[1], sys.argv[2].lower()
rows = [line.split("\t") for line in sys.argv[3:] if line]
with open(base + "/data/compliance_mappings.json", encoding="utf-8") as handle:
    mappings = json.load(handle)["mappings"]
with open(base + "/data/mscp_crosswalk.json", encoding="utf-8") as handle:
    crosswalk = json.load(handle)["mappings"]

labels = {
    "hardening": "SYSTEM HARDENING",
    "network": "NETWORK AND PERIMETER",
    "secrets": "SECRETS, KEYS AND CREDENTIALS",
    "persistence": "PERSISTENCE AND DAEMONS",
}


def severity(weight):
    try:
        number = int(float(weight))
    except ValueError:
        number = 5
    if number >= 9:
        return "CRITICAL"
    if number >= 7:
        return "HIGH"
    if number >= 5:
        return "MEDIUM"
    return "LOW"


visible = [row for row in rows if category == "all" or row[1].lower() == category]
if category != "all" and not visible:
    print("No checks in category '%s'. Categories: hardening, network, secrets, persistence, all" % category, file=sys.stderr)
    raise SystemExit(1)

print("macharden control catalog")
print("%d check(s)" % len(visible))
current = None
for check_id, cat, title, weight in visible:
    if cat != current:
        current = cat
        print()
        print("%s (%s)" % (labels.get(cat, cat.upper()), cat))
    m = mappings.get(check_id, {})
    cis = m.get("cis", {}).get("id", "?")
    nist = m.get("nist", {}).get("primary", "?")
    mitre = m.get("mitre", {}).get("primary_technique", "?")
    x = crosswalk.get(check_id, {})
    direct = x.get("direct", [])
    related = x.get("related", [])
    mscp = ", ".join(direct) if direct else "-"
    if related:
        mscp += " (related: " + ", ".join(related) + ")"
    print("  %-7s %-8s %2s  %s" % (check_id, severity(weight), weight, title))
    print("          CIS %s | NIST %s | MITRE %s | mSCP %s" % (cis, nist, mitre, mscp))

direct_checks = sum(1 for v in crosswalk.values() if v.get("direct"))
related_only = sum(1 for v in crosswalk.values() if not v.get("direct") and v.get("related"))
direct_rules = len({rule for v in crosswalk.values() for rule in v.get("direct", [])})
print()
print("mSCP crosswalk: %d checks map directly to %d mSCP rules; %d relate only; %d have no mSCP mapping."
      % (direct_checks, direct_rules, related_only, len(crosswalk) - direct_checks - related_only))
print("Run 'macharden --explain <ID>' for mappings, references and the live evidence for one check.")
PY
}

# Validate and resolve a check ID against the registry. Prints the canonical ID.
# Usage: catalog_resolve_id <id>  (returns 1 when the ID is not registered)
catalog_resolve_id() {
    local wanted="${1:u}"
    wanted="${wanted//‑/-}"
    wanted="${wanted// /}"
    local i
    for (( i = 1; i <= ${#REG_IDS[@]}; i++ )); do
        if [[ "${REG_IDS[i]}" == "$wanted" ]]; then
            print -r -- "${REG_IDS[i]}"
            return 0
        fi
    done
    return 1
}

# Print the explanation card for one recorded check result.
# Usage: catalog_explain_check <check_id>
catalog_explain_check() {
    local check_id="${1:-}"
    catalog_resolve_id "$check_id" >/dev/null || {
        echo "Error: unknown check ID '$check_id'. Run 'macharden --list-checks' to list valid IDs." >&2
        return 1
    }
    local id="${check_id:u}"
    local idx=0 i
    for (( i = 1; i <= ${#RES_IDS[@]}; i++ )); do
        if [[ "${RES_IDS[i]}" == "$id" ]]; then
            idx=$i
            break
        fi
    done
    if (( idx == 0 )); then
        echo "Error: no recorded result for $id; run the audit for this check first." >&2
        return 1
    fi

    require_python3 "--explain" || return 1

    python3 - "$BASE_DIR" "$id" "${RES_WEIGHTS[idx]}" "${RES_STATUSES[idx]}" \
        "${RES_DETAILS[idx]}" "${RES_REMEDIATIONS[idx]}" <<'PY'
import json
import sys

base, check_id, weight, status, details, remediation = sys.argv[1:7]
with open(base + "/data/compliance_mappings.json", encoding="utf-8") as handle:
    mappings = json.load(handle)["mappings"]
with open(base + "/data/mscp_crosswalk.json", encoding="utf-8") as handle:
    crosswalk_doc = json.load(handle)
crosswalk = crosswalk_doc["mappings"]
rule_index = crosswalk_doc["rule_index"]
source = crosswalk_doc["metadata"]["source"]
mapping = mappings.get(check_id, {})
x = crosswalk.get(check_id, {})

try:
    number = int(float(weight))
except ValueError:
    number = 5
severity = "CRITICAL" if number >= 9 else "HIGH" if number >= 7 else "MEDIUM" if number >= 5 else "LOW"

bar = "=" * 70
print(bar)
print(" %s / %s" % (check_id, mapping.get("title", check_id)))
print(bar)
print("  Category   : %s" % mapping.get("category", "?"))
print("  Severity   : %s (weight %s)" % (severity, weight))
cis = mapping.get("cis", {})
print("  CIS        : %s - %s (%s)" % (cis.get("id", "?"), cis.get("title", "n/a"), cis.get("profile", "n/a")))
nist = mapping.get("nist", {})
print("  NIST 800-53: %s (primary); %s" % (nist.get("primary", "?"), ", ".join(nist.get("controls", [])) or "-"))
mitre = mapping.get("mitre", {})
print("  MITRE      : %s; tactics: %s" % (mitre.get("primary_technique", "?"), ", ".join(mitre.get("tactics", [])) or "-"))

print()
print("  Result     : %s" % status)
print("  Evidence   : %s" % details.strip())
remediation = remediation.strip()
if remediation:
    print("  Remediation: %s" % remediation)
else:
    print("  Remediation: none reported by the detector")

print()
print("  mSCP crosswalk (pinned %s)" % source["revision"][:12])
for relation in ("direct", "related"):
    rules = x.get(relation, [])
    if not rules:
        continue
    print("    %s:" % relation)
    for rule in rules:
        entry = rule_index.get(rule, {})
        print("      %s - %s" % (rule, entry.get("title", "")))
        print("        %s" % source["url_template"].format(path=entry.get("path", "")))
if not x.get("direct") and not x.get("related"):
    print("    no mSCP rule maps to this check")

note = crosswalk_doc.get("notes", {}).get(check_id, "")
if note:
    print("    note: %s" % note)

print()
print("  References")
for ref in mapping.get("references", []):
    print("    - %s" % ref.get("name", "Reference"))
    print("      %s" % ref.get("url", ""))
PY
}
