#!/bin/zsh
# ==============================================================================
# macharden - lib/mscp.sh
# Scope an audit with an NIST macOS Security Compliance Project (mSCP) baseline.
#
# The baseline is a YAML file from mSCP's baselines/macos directory (for example
# cis_lvl1_macos_27.0.yaml). Only its profile rule list is read. macharden then
# runs the checks whose mSCP crosswalk intersects that list and reports how many
# baseline rules have no local detector. This is a scoping aid, not an mSCP
# compliance assessment: macharden does not generate or enforce mSCP baselines.
# ==============================================================================

typeset -ga MSCP_BASELINE_RULES=()
typeset -g MSCP_BASELINE_TITLE=""
typeset -g MSCP_BASELINE_FILE=""
typeset -gi MSCP_BASELINE_TOTAL_RULES=0
typeset -gi MSCP_BASELINE_COVERED_RULES=0
typeset -gi MSCP_BASELINE_RELATED_RULES=0

# Parse the YAML baseline into MSCP_BASELINE_RULES. Returns 1 with a message when
# the file is unreadable or contains no rule IDs.
# Usage: mscp_baseline_load <file.yaml>
mscp_baseline_load() {
    local file="${1:-}"
    if [[ -z "$file" || ! -f "$file" || ! -r "$file" ]]; then
        echo "Error: mSCP baseline file is not readable: ${file:-<empty>}" >&2
        return 1
    fi

    MSCP_BASELINE_FILE="$file"
    MSCP_BASELINE_RULES=()
    MSCP_BASELINE_TITLE=""
    local line title="" rule

    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ -z "$title" && "$line" == title:* ]]; then
            title="${line#title:}"
            title="${title#"${title%%[![:space:]]*}"}"
            title="${title%"${title##*[![:space:]]}"}"
            title="${title//\'/}"
            title="${title//\"/}"
            MSCP_BASELINE_TITLE="$title"
            continue
        fi
        # Rule IDs are plain lower-case YAML list items. "- section: X" and the
        # authors/description blocks do not match this shape and are ignored.
        if [[ "$line" =~ ^[[:space:]]+-[[:space:]]+([a-z][a-z0-9_]*)[[:space:]]*$ ]]; then
            rule="${match[1]}"
            if (( ${MSCP_BASELINE_RULES[(Ie)$rule]} == 0 )); then
                MSCP_BASELINE_RULES+=("$rule")
            fi
        fi
    done < "$file"

    MSCP_BASELINE_TOTAL_RULES=${#MSCP_BASELINE_RULES[@]}
    if (( MSCP_BASELINE_TOTAL_RULES == 0 )); then
        echo "Error: no mSCP rule IDs found in '$file'. Pass a baseline YAML from the mSCP baselines/macos directory." >&2
        return 1
    fi
    return 0
}

# Resolve the loaded baseline to registered checks and print a coverage summary.
# Fills MSCP_BASELINE_CHECK_IDS, which is_check_filtered() applies.
# Usage: mscp_baseline_apply
mscp_baseline_apply() {
    require_python3 "--mscp-baseline" || return 1
    local crosswalk_file="${BASE_DIR:-.}/data/mscp_crosswalk.json"
    if [[ ! -f "$crosswalk_file" ]]; then
        echo "Error: mSCP crosswalk data not found at $crosswalk_file" >&2
        return 1
    fi

    local out line stat
    out=$(python3 - "$BASE_DIR" "${MSCP_BASELINE_RULES[@]}" <<'PY'
import json
import sys

base, rules = sys.argv[1], set(sys.argv[2:])
with open(base + "/data/mscp_crosswalk.json", encoding="utf-8") as handle:
    mappings = json.load(handle)["mappings"]

direct = set()
related = set()
selected = []
for check_id, entry in mappings.items():
    d = set(entry.get("direct", []))
    r = set(entry.get("related", []))
    direct |= d
    related |= r
    if (d | r) & rules:
        selected.append(check_id)
covered = len(rules & direct)
related_only = len((rules & related) - direct)
print("COVERED=%d RELATED=%d SELECTED=%d TOTAL=%d" % (covered, related_only, len(selected), len(rules)))
for check_id in selected:
    print(check_id)
PY
    ) || return 1

    MSCP_BASELINE_CHECK_IDS=()
    MSCP_BASELINE_COVERED_RULES=0
    MSCP_BASELINE_RELATED_RULES=0
    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        if [[ "$line" == COVERED=* ]]; then
            for stat in ${=line}; do
                case "$stat" in
                    COVERED=*) MSCP_BASELINE_COVERED_RULES="${stat#COVERED=}" ;;
                    RELATED=*) MSCP_BASELINE_RELATED_RULES="${stat#RELATED=}" ;;
                esac
            done
        else
            MSCP_BASELINE_CHECK_IDS+=("$line")
        fi
    done <<< "$out"

    if (( ${#MSCP_BASELINE_CHECK_IDS[@]} == 0 )); then
        echo "Error: none of the ${MSCP_BASELINE_TOTAL_RULES} mSCP rules in this baseline map to a macharden check." >&2
        echo "       The baseline may use controls this closed set of detectors does not cover. See docs/CHECKS.md for the crosswalk." >&2
        return 1
    fi

    local uncovered=$(( MSCP_BASELINE_TOTAL_RULES - MSCP_BASELINE_COVERED_RULES - MSCP_BASELINE_RELATED_RULES ))
    print -u2 ""
    print -u2 "mSCP baseline : ${MSCP_BASELINE_TITLE:-$MSCP_BASELINE_FILE}"
    print -u2 "Baseline rules: ${MSCP_BASELINE_TOTAL_RULES} total | ${MSCP_BASELINE_COVERED_RULES} direct coverage | ${MSCP_BASELINE_RELATED_RULES} related only | ${uncovered} uncovered"
    print -u2 "Scope         : ${#MSCP_BASELINE_CHECK_IDS[@]} macharden check(s) selected"
    print -u2 "Note          : advisory crosswalk, not an mSCP compliance assessment; uncovered rules have no local detector."
    print -u2 ""
    return 0
}
