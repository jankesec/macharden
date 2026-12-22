#!/bin/zsh
# ==============================================================================
# macharden - tests/test_checks.sh
# Unit tests for scoring formula, check registration, JSON/Markdown reporting,
# and remediation generator.
# ==============================================================================

set -u

# Resolve script directory and project root
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Disable color in automated tests unless explicitly enabled
export MACHAR_NO_COLOR=1
export NO_COLOR=1
export MACHAR_QUIET=1
export MACHAR_ALLOW_NON_DARWIN="${MACHAR_ALLOW_NON_DARWIN:-1}"

# Source core libraries
source "${PROJECT_ROOT}/lib/ui.sh"
source "${PROJECT_ROOT}/lib/engine.sh"
source "${PROJECT_ROOT}/lib/report.sh"
source "${PROJECT_ROOT}/lib/report_html.sh"
source "${PROJECT_ROOT}/lib/remediate.sh"
source "${PROJECT_ROOT}/lib/compliance.sh"
source "${PROJECT_ROOT}/lib/diff.sh"
source "${PROJECT_ROOT}/lib/report_sarif.sh"
source "${PROJECT_ROOT}/lib/catalog.sh"

# Test state
TOTAL_TESTS=0
PASSED_TESTS=0
FAILED_TESTS=0

# Temporary workspace for test outputs
TEST_TMP_DIR=$(mktemp -d -t macharden_test.XXXXXX)
trap 'rm -rf "${TEST_TMP_DIR}"' EXIT INT TERM

# Assertion helpers
log_test() {
    local test_status="$1"
    local name="$2"
    local details="${3:-}"
    if [[ "$test_status" == "PASS" ]]; then
        printf "  \033[92m✔ PASS\033[0m: %s\n" "$name"
        (( ++PASSED_TESTS ))
    else
        printf "  \033[91m✖ FAIL\033[0m: %s\n" "$name"
        [[ -n "$details" ]] && printf "         \033[90m%s\033[0m\n" "$details"
        (( ++FAILED_TESTS ))
    fi
    (( ++TOTAL_TESTS ))
}

assert_eq() {
    local expected="$1"
    local actual="$2"
    local desc="$3"
    if [[ "$expected" == "$actual" ]]; then
        log_test "PASS" "$desc"
    else
        log_test "FAIL" "$desc" "Expected: '$expected', Got: '$actual'"
    fi
}

assert_match() {
    local pattern="$1"
    local string="$2"
    local desc="$3"
    # print -r, not echo: echo rewrites backslash escapes in the data under test.
    if print -r -- "$string" | grep -Eq -e "$pattern"; then
        log_test "PASS" "$desc"
    else
        log_test "FAIL" "$desc" "String did not match pattern '$pattern'"
    fi
}

assert_not_match() {
    local pattern="$1"
    local string="$2"
    local desc="$3"
    if print -r -- "$string" | grep -Eq -e "$pattern"; then
        log_test "FAIL" "$desc" "String unexpectedly matched pattern '$pattern'"
    else
        log_test "PASS" "$desc"
    fi
}

assert_file_exists() {
    local filepath="$1"
    local desc="$2"
    if [[ -f "$filepath" ]]; then
        log_test "PASS" "$desc"
    else
        log_test "FAIL" "$desc" "File not found: $filepath"
    fi
}

assert_dir_exists() {
    local dirpath="$1"
    local desc="$2"
    if [[ -d "$dirpath" ]]; then
        log_test "PASS" "$desc"
    else
        log_test "FAIL" "$desc" "Directory not found: $dirpath"
    fi
}

# Print UI_STRINGS[<lang>][<key>] from a generated dashboard. The dictionary is embedded as
# JSON, so non-ASCII text appears there as \uXXXX escapes, never literally.
# Usage: html_ui_string <html-file> <lang> <key>
html_ui_string() {
    python3 - "$1" "$2" "$3" <<'PY'
import json, re, sys
sys.stdout.reconfigure(encoding="utf-8")
path, lang, key = sys.argv[1:4]
with open(path, encoding="utf-8") as handle:
    page = handle.read()
match = re.search(r"const UI_STRINGS = (\{.*\});", page)
print(json.loads(match.group(1))[lang][key])
PY
}

# Reset engine state between test suites
reset_engine() {
    REG_IDS=()
    REG_CATEGORIES=()
    REG_TITLES=()
    REG_WEIGHTS=()
    REG_FUNCS=()

    RES_IDS=()
    RES_CATEGORIES=()
    RES_TITLES=()
    RES_STATUSES=()
    RES_WEIGHTS=()
    RES_DETAILS=()
    RES_REMEDIATIONS=()
    RES_DURATIONS=()

    HARDENING_INDEX=0.0
    TOTAL_POSSIBLE_POINTS=0.0
    EARNED_POINTS=0.0
    COUNT_PASS=0
    COUNT_WARN=0
    COUNT_FAIL=0
    COUNT_INFO=0
    COUNT_SUGG=0
    COUNT_TOTAL=0
    MACHAR_SKIP_IDS=()
    MACHAR_PROFILE_NAME=""
    MACHAR_MACHINE_ROLE=""
    MACHAR_KEYCHAIN_TIMEOUT_SECONDS=""
    MACHAR_KEYCHAIN_LOCK_ON_SLEEP=""
}

echo ""
echo "\033[1m======================================================================\033[0m"
echo "\033[1m                RUNNING MACHARDEEN TEST SUITE                         \033[0m"
echo "\033[1m======================================================================\033[0m"

# ==============================================================================
# Suite 1: Scoring Formula & Normalization
# ==============================================================================
echo "\n\033[1m[Suite 1] Hardening Index Scoring Formula\033[0m"

# Test 1.1: 100% PASS
reset_engine
record_result "T-01" "hardening" "Check 1" "PASS" 10 "OK" ""
record_result "T-02" "hardening" "Check 2" "PASS" 10 "OK" ""
calculate_hardening_index
assert_eq "100.0" "$HARDENING_INDEX" "All PASS results in score 100.0%"
assert_eq "20.0" "$TOTAL_POSSIBLE_POINTS" "Total possible points sum correctly"
assert_eq "20.0" "$EARNED_POINTS" "Earned points equal total possible points on PASS"

# Test 1.2: 100% FAIL
reset_engine
record_result "T-01" "hardening" "Check 1" "FAIL" 10 "Failed" "fix1"
record_result "T-02" "hardening" "Check 2" "FAIL" 10 "Failed" "fix2"
calculate_hardening_index
assert_eq "0.0" "$HARDENING_INDEX" "All FAIL results in score 0.0%"
assert_eq "0.0" "$EARNED_POINTS" "Earned points equal 0.0 on 100% FAIL"

# Test 1.3: 100% WARN (50% weight earned)
reset_engine
record_result "T-01" "hardening" "Check 1" "WARN" 10 "Warning" "fix1"
record_result "T-02" "hardening" "Check 2" "WARN" 10 "Warning" "fix2"
calculate_hardening_index
assert_eq "50.0" "$HARDENING_INDEX" "All WARN results in score 50.0%"
assert_eq "10.0" "$EARNED_POINTS" "Earned points equal 50% of total points on WARN"

# Test 1.4: Mixed statuses with varying weights
# PASS wt 10 -> 10 pts
# WARN wt 10 -> 5 pts
# FAIL wt 10 -> 0 pts
# Total possible = 30, earned = 15 -> (15/30)*100 = 50.0%
reset_engine
record_result "T-01" "hardening" "PASS Check" "PASS" 10 "OK" ""
record_result "T-02" "hardening" "WARN Check" "WARN" 10 "WARN" "fix"
record_result "T-03" "hardening" "FAIL Check" "FAIL" 10 "FAIL" "fix"
calculate_hardening_index
assert_eq "50.0" "$HARDENING_INDEX" "Mixed PASS/WARN/FAIL yields normalized 50.0%"
assert_eq "30.0" "$TOTAL_POSSIBLE_POINTS" "Mixed total possible points = 30.0"
assert_eq "15.0" "$EARNED_POINTS" "Mixed earned points = 15.0"

# Test 1.5: INFO and SUGG are neutral (do not penalize score)
reset_engine
record_result "T-01" "hardening" "PASS Check" "PASS" 10 "OK" ""
record_result "T-02" "hardening" "INFO Check" "INFO" 10 "Informational" ""
record_result "T-03" "hardening" "SUGG Check" "SUGG" 10 "Suggestion" ""
calculate_hardening_index
assert_eq "100.0" "$HARDENING_INDEX" "INFO and SUGG do not penalize Hardening Index"
assert_eq "10.0" "$TOTAL_POSSIBLE_POINTS" "INFO/SUGG excluded from total possible points"

# Test 1.6: Empty check suite defaults to 100.0%
reset_engine
calculate_hardening_index
assert_eq "100.0" "$HARDENING_INDEX" "Empty check suite defaults to 100.0%"

# ==============================================================================
# Suite 2: Check Registration & Result Recording
# ==============================================================================
echo "\n\033[1m[Suite 2] Check Registration and Aliases\033[0m"

reset_engine
register_check "MOCK-01" "hardening" "Mock Check 1" 8 "mock_test_fn"
assert_eq "1" "${#REG_IDS[@]}" "register_check registers ID in array"
assert_eq "hardening" "${REG_CATEGORIES[1]}" "register_check registers category"
assert_eq "Mock Check 1" "${REG_TITLES[1]}" "register_check registers title"
assert_eq "8" "${REG_WEIGHTS[1]}" "register_check registers weight"
assert_eq "mock_test_fn" "${REG_FUNCS[1]}" "register_check registers function"

# Test status aliases normalization
record_result "MOCK-01" "hardening" "T1" "OK" 5 "ok" ""
record_result "MOCK-02" "hardening" "T2" "WARNING" 5 "warn" "fix"
record_result "MOCK-03" "hardening" "T3" "ERROR" 5 "err" "fix"
record_result "MOCK-04" "hardening" "T4" "RECOMMENDATION" 5 "sugg" ""
record_result "MOCK-05" "hardening" "T5" "INFORMATIONAL" 5 "info" ""

assert_eq "PASS" "${RES_STATUSES[1]}" "Alias 'OK' normalizes to 'PASS'"
assert_eq "WARN" "${RES_STATUSES[2]}" "Alias 'WARNING' normalizes to 'WARN'"
assert_eq "FAIL" "${RES_STATUSES[3]}" "Alias 'ERROR' normalizes to 'FAIL'"
assert_eq "SUGG" "${RES_STATUSES[4]}" "Alias 'RECOMMENDATION' normalizes to 'SUGG'"
assert_eq "INFO" "${RES_STATUSES[5]}" "Alias 'INFORMATIONAL' normalizes to 'INFO'"

assert_eq "1" "$COUNT_PASS" "COUNT_PASS increments properly"
assert_eq "1" "$COUNT_WARN" "COUNT_WARN increments properly"
assert_eq "1" "$COUNT_FAIL" "COUNT_FAIL increments properly"
assert_eq "1" "$COUNT_SUGG" "COUNT_SUGG increments properly"
assert_eq "1" "$COUNT_INFO" "COUNT_INFO increments properly"
assert_eq "5" "$COUNT_TOTAL" "COUNT_TOTAL equals 5"

# Test execution via run_audit with category filter
reset_engine
mock_audit_hard() {
    record_result "$1" "$2" "$3" "PASS" "$4" "Passed mock hardening" ""
}
mock_audit_net() {
    record_result "$1" "$2" "$3" "WARN" "$4" "Mock network warning" "fix_net"
}
register_check "H-01" "hardening" "Hardening check" 10 "mock_audit_hard"
register_check "N-01" "network" "Network check" 10 "mock_audit_net"

# Run category filter "hardening"
run_audit "hardening"
assert_eq "1" "$COUNT_TOTAL" "Category filtering runs only targeted checks"
assert_eq "H-01" "${RES_IDS[1]}" "Targeted check ID recorded"

# Run all
run_audit "all"
assert_eq "2" "$COUNT_TOTAL" "run_audit 'all' executes all registered checks"

# ==============================================================================
# Suite 3: Remediation Script Generator
# ==============================================================================
echo "\n\033[1m[Suite 3] Remediation Script Generation\033[0m"

reset_engine
record_result "FIX-01" "hardening" "FileVault Disabled" "FAIL" 10 "FileVault is off" "[EXEC] echo 'enabling filevault'"
record_result "FIX-02" "network" "Stealth Mode Off" "WARN" 5 "Stealth mode disabled" "[EXEC] echo 'enabling stealth mode'"
record_result "FIX-03" "hardening" "SIP Active" "PASS" 10 "SIP is enabled" ""

FIX_SCRIPT="${TEST_TMP_DIR}/fix_hardening.sh"
generate_fix_script "$FIX_SCRIPT"

assert_file_exists "$FIX_SCRIPT" "Fix script file was generated"

# Verify executable bit
if [[ -x "$FIX_SCRIPT" ]]; then
    log_test "PASS" "Fix script has executable permission (chmod +x)"
else
    log_test "FAIL" "Fix script does NOT have executable permission"
fi

# Verify script syntax with bash -n and zsh -n
if bash -n "$FIX_SCRIPT" 2>/dev/null; then
    log_test "PASS" "Generated fix script passes 'bash -n' syntax check"
else
    log_test "FAIL" "Generated fix script failed 'bash -n' syntax check"
fi

if zsh -n "$FIX_SCRIPT" 2>/dev/null; then
    log_test "PASS" "Generated fix script passes 'zsh -n' syntax check"
else
    log_test "FAIL" "Generated fix script failed 'zsh -n' syntax check"
fi

# Verify script content contains commands
FIX_CONTENT=$(cat "$FIX_SCRIPT")
assert_match "enabling filevault" "$FIX_CONTENT" "Fix script contains FAIL check remediation command"
assert_match "enabling stealth mode" "$FIX_CONTENT" "Fix script contains WARN check remediation command"

# Verify that PASS check is NOT in the fix commands
if print -r -- "$FIX_CONTENT" | grep -q "FIX-03"; then
    log_test "FAIL" "PASS check should not be included in fix script"
else
    log_test "PASS" "PASS check is excluded from fix script"
fi

# ==============================================================================
# Suite 4: JSON Report Generation and Schema Validity
# ==============================================================================
echo "\n\033[1m[Suite 4] JSON Report Generation & Schema Validation\033[0m"

JSON_FILE="${TEST_TMP_DIR}/report.json"
calculate_hardening_index
report_json "$JSON_FILE"

assert_file_exists "$JSON_FILE" "JSON report was generated"

# Validate valid JSON using python3 -m json.tool
if python3 -m json.tool "$JSON_FILE" >/dev/null 2>&1; then
    log_test "PASS" "JSON report is 100% valid according to 'python3 -m json.tool'"
else
    log_test "FAIL" "JSON report failed syntax validation with python3 -m json.tool"
fi

# Validate JSON content schema via python3
VALIDATION_SCRIPT="
import json, sys
data = json.load(open(sys.argv[1]))
assert 'scanner' in data, 'Missing scanner object'
assert data['scanner']['name'] == 'macharden', 'Scanner name mismatch'
assert 'system' in data, 'Missing system object'
assert 'summary' in data, 'Missing summary object'
assert 'checks' in data, 'Missing checks array'
assert isinstance(data['checks'], list), 'checks must be a list'
assert len(data['checks']) == 3, f'Expected 3 checks, got {len(data[\"checks\"])}'
assert 'hardening_index' in data['summary'], 'Missing hardening_index'
print('OK')
"
JSON_VALID_OUT=$(python3 -c "$VALIDATION_SCRIPT" "$JSON_FILE" 2>&1 || echo "ERROR")
assert_eq "OK" "$JSON_VALID_OUT" "JSON report adheres to full schema structure"

# ==============================================================================
# Suite 5: Markdown Report Generation
# ==============================================================================
echo "\n\033[1m[Suite 5] Markdown Report Formatting\033[0m"

MD_FILE="${TEST_TMP_DIR}/report.md"
report_markdown "$MD_FILE"

assert_file_exists "$MD_FILE" "Markdown report file was generated"

MD_CONTENT=$(cat "$MD_FILE")
assert_match "# macOS Security Hardening Audit Report" "$MD_CONTENT" "Markdown report contains title"
assert_match "## 2. Executive Summary" "$MD_CONTENT" "Markdown report contains Executive Summary"
assert_match "## 3. Comprehensive Audit Results" "$MD_CONTENT" "Markdown report contains Audit Results table"
assert_match "## 4. Remediation Playbook" "$MD_CONTENT" "Markdown report contains Remediation Playbook"
assert_match "enabling filevault" "$MD_CONTENT" "Markdown report contains remediation code block"
assert_match "Category Posture Breakdown" "$MD_CONTENT" "Markdown report contains Category Posture Breakdown table"
assert_match "Risk & Severity Distribution" "$MD_CONTENT" "Markdown report contains Risk & Severity Distribution table"
assert_match "Regulatory Framework Coverage" "$MD_CONTENT" "Markdown report contains Regulatory Framework Coverage summary"
assert_match "CIS Apple macOS Benchmark" "$MD_CONTENT" "Markdown report includes CIS framework coverage"
assert_match "NIST SP 800-53" "$MD_CONTENT" "Markdown report includes NIST framework coverage"
assert_match "MITRE ATT&CK" "$MD_CONTENT" "Markdown report includes MITRE framework coverage"

# Test Terminal UI functions & executive reporting
ROW_OUT=$(ui_category_score_row "Hardening" 85.0 12 1 1 2>&1)
assert_match "Hardening" "$ROW_OUT" "ui_category_score_row outputs category name"
assert_match "85.0%" "$ROW_OUT" "ui_category_score_row outputs score percentage"
assert_match "12 PASS" "$ROW_OUT" "ui_category_score_row outputs passed count"
assert_match "1 WARN" "$ROW_OUT" "ui_category_score_row outputs warn count"
assert_match "1 FAIL" "$ROW_OUT" "ui_category_score_row outputs fail count"

NA_ROW_OUT=$(MACHAR_TERM_WIDTH=60 MACHAR_ASCII=1 ui_category_score_row "Secrets" "N/A" 0 0 0 0 1 2>&1)
assert_match "N/A" "$NA_ROW_OUT" "neutral-only category score is displayed as N/A"
assert_match "1 SUGG" "$NA_ROW_OUT" "neutral-only category displays advisory count"

NARROW_UI_OUT=$(MACHAR_TERM_WIDTH=60 MACHAR_ASCII=1 ui_result "FAIL" "TEST-01" \
    "A deliberately long terminal title that must wrap cleanly" \
    "A deliberately long finding description that must stay inside a narrow terminal viewport without clipping." \
    "9" "[GUIDE] Open System Settings and review the organization-defined policy before making this user-impacting change." 2>&1)
NARROW_MAX_WIDTH=$(print -r -- "$NARROW_UI_OUT" | awk '{ if (length > max) max=length } END { print max+0 }')
if (( NARROW_MAX_WIDTH <= 60 )); then
    log_test "PASS" "ui_result stays within a 60-column ASCII viewport"
else
    log_test "FAIL" "ui_result stays within a 60-column ASCII viewport" "Longest line: ${NARROW_MAX_WIDTH}"
fi
assert_match "GUIDE" "$NARROW_UI_OUT" "ui_result distinguishes manual guidance from executable actions"

BOX_OUT=$(ui_grade_box 80.0 "B+" "GOOD / ACCEPTABLE" 2>&1)
assert_match "GRADE: B\\+ \\(80.0%\\)" "$BOX_OUT" "ui_grade_box outputs letter grade and percentage"
assert_match "GOOD / ACCEPTABLE" "$BOX_OUT" "ui_grade_box outputs rating text"
assert_match "┌" "$BOX_OUT" "ui_grade_box renders top border"
assert_match "└" "$BOX_OUT" "ui_grade_box renders bottom border"

TERM_OUT=$(report_terminal 2>&1)
assert_match "Category Posture Breakdown:" "$TERM_OUT" "report_terminal contains Category Posture Breakdown"
assert_match "GRADE:" "$TERM_OUT" "report_terminal prominently displays grade box"
assert_match "Severity:" "$TERM_OUT" "report_terminal displays severity tags in remediation actions"


# ==============================================================================
# Suite 6: Shell Completions & Documentation Validation
# ==============================================================================
echo "\n\033[1m[Suite 6] Shell Completions & Documentation Validation\033[0m"

ZSH_COMP="${PROJECT_ROOT}/completions/macharden.zsh"
BASH_COMP="${PROJECT_ROOT}/completions/macharden.bash"
MAN_DOC="${PROJECT_ROOT}/docs/macharden.1"
MAKEFILE="${PROJECT_ROOT}/Makefile"

assert_file_exists "$ZSH_COMP" "Zsh completion script exists"
if zsh -n "$ZSH_COMP" 2>/dev/null; then
    log_test "PASS" "Zsh completion script passes 'zsh -n' syntax check"
else
    log_test "FAIL" "Zsh completion script failed 'zsh -n' syntax check"
fi

ZSH_COMP_CONTENT=$(cat "$ZSH_COMP")
assert_match "^#compdef macharden" "$ZSH_COMP_CONTENT" "Zsh completion script contains #compdef macharden tag"
assert_match "_arguments" "$ZSH_COMP_CONTENT" "Zsh completion uses _arguments mechanism"
assert_match "compliance" "$ZSH_COMP_CONTENT" "Zsh completion supports --compliance flag"

assert_file_exists "$BASH_COMP" "Bash completion script exists"
if bash -n "$BASH_COMP" 2>/dev/null; then
    log_test "PASS" "Bash completion script passes 'bash -n' syntax check"
else
    log_test "FAIL" "Bash completion script failed 'bash -n' syntax check"
fi

BASH_COMP_CONTENT=$(cat "$BASH_COMP")
assert_match "complete -F _macharden_completions macharden" "$BASH_COMP_CONTENT" "Bash completion registers complete -F _macharden_completions macharden"

# Test Bash completion functions directly
BASH_TEST_RES=$(bash -c "source '$BASH_COMP'; COMP_WORDS=(macharden -c ''); COMP_CWORD=2; _macharden_completions; echo \"\${COMPREPLY[*]}\"")
assert_match "hardening" "$BASH_TEST_RES" "Bash completion completes -c categories"
assert_match "persistence" "$BASH_TEST_RES" "Bash completion includes persistence category"

BASH_FORMAT_RES=$(bash -c "source '$BASH_COMP'; COMP_WORDS=(macharden -f ''); COMP_CWORD=2; _macharden_completions; echo \"\${COMPREPLY[*]}\"")
assert_match "json" "$BASH_FORMAT_RES" "Bash completion completes -f formats (json)"
assert_match "html" "$BASH_FORMAT_RES" "Bash completion completes -f formats (html)"

assert_file_exists "$MAN_DOC" "UNIX manual page (docs/macharden.1) exists"
MAN_CONTENT=$(cat "$MAN_DOC")
assert_match "^\.TH MACHARDEN 1" "$MAN_CONTENT" "Manual page contains valid .TH header macro"
assert_match "\.SH SYNOPSIS" "$MAN_CONTENT" "Manual page contains .SH SYNOPSIS section"
assert_match "\.SH OPTIONS" "$MAN_CONTENT" "Manual page contains .SH OPTIONS section"
assert_match "\.SH AUDIT CATEGORIES" "$MAN_CONTENT" "Manual page contains .SH AUDIT CATEGORIES section"
assert_match "\.SH SCORING ALGORITHM" "$MAN_CONTENT" "Manual page contains .SH SCORING ALGORITHM section"
assert_match "\.SH EXIT CODES" "$MAN_CONTENT" "Manual page contains .SH EXIT CODES section"

if command -v mandoc >/dev/null 2>&1; then
    MANDOC_ERR=$(mandoc -Tlint "$MAN_DOC" 2>&1)
    if [[ -z "$MANDOC_ERR" ]]; then
        log_test "PASS" "Manual page passes 'mandoc -Tlint' with zero warnings"
    else
        log_test "FAIL" "Manual page has mandoc lint warnings: $MANDOC_ERR"
    fi
fi

assert_file_exists "$MAKEFILE" "Makefile exists"
MAKE_CONTENT=$(cat "$MAKEFILE")
assert_match "install-completions:" "$MAKE_CONTENT" "Makefile defines install-completions target"
assert_match "install-man:" "$MAKE_CONTENT" "Makefile defines install-man target"

# ==============================================================================
# Suite 7: HTML Dashboard Report Generation & Zero-Dependency Validation
# ==============================================================================
echo "\n\033[1m[Suite 7] HTML Dashboard Report Generation & Interactive Feature Validation\033[0m"

reset_engine
record_result "HTML-01" "hardening" "Test Hardening Check" "PASS" 10 "All good" ""
record_result "HTML-02" "network" "Test Network Check" "WARN" 8 "Warning details" "[EXEC] sudo network_fix"
record_result "HTML-03" "secrets" "Test Secrets Check" "FAIL" 9 "Found secrets" "[GUIDE] Review the secret manually"
calculate_hardening_index

HTML_REPORT="${TEST_TMP_DIR}/test_report.html"
report_html "$HTML_REPORT"

assert_file_exists "$HTML_REPORT" "HTML report file was generated"

HTML_CONTENT=$(cat "$HTML_REPORT")
assert_match "<!DOCTYPE html>" "$HTML_CONTENT" "HTML contains <!DOCTYPE html> declaration"
assert_match "<html[^>]*lang=\"en\"" "$HTML_CONTENT" "HTML contains <html lang=\"en\"> tag"
assert_match "Hardening Score" "$HTML_CONTENT" "HTML contains Hardening Score section"
assert_match "gaugeRing" "$HTML_CONTENT" "HTML contains gaugeRing SVG element"
assert_match "System Metadata" "$HTML_CONTENT" "HTML contains System Metadata section"
assert_match "Target Hostname" "$HTML_CONTENT" "HTML contains Target Hostname field"
assert_match "Total Controls" "$HTML_CONTENT" "HTML contains Total Controls KPI counter"
assert_match "Passed" "$HTML_CONTENT" "HTML contains Passed checks counter"
assert_match "Warnings" "$HTML_CONTENT" "HTML contains Warnings checks counter"
assert_match "Failed" "$HTML_CONTENT" "HTML contains Failed checks counter"
assert_match "data-category=\"hardening\"" "$HTML_CONTENT" "HTML contains Hardening category tab"
assert_match "data-category=\"network\"" "$HTML_CONTENT" "HTML contains Network category tab"
assert_match "data-category=\"secrets\"" "$HTML_CONTENT" "HTML contains Secrets category tab"
assert_match "data-category=\"persistence\"" "$HTML_CONTENT" "HTML contains Persistence category tab"
assert_match "data-status=\"all\"" "$HTML_CONTENT" "HTML contains All status filter"
assert_match "data-status=\"FAIL\"" "$HTML_CONTENT" "HTML contains Fail status filter"
assert_match "data-status=\"WARN\"" "$HTML_CONTENT" "HTML contains Warn status filter"
assert_match "data-status=\"PASS\"" "$HTML_CONTENT" "HTML contains Pass status filter"
assert_match "id=\"searchInput\"" "$HTML_CONTENT" "HTML contains search input element"
assert_match "Copy Fix Command" "$HTML_CONTENT" "HTML contains Copy Fix Command button"
assert_match "@media print" "$HTML_CONTENT" "HTML contains @media print styling"
assert_match "sudo network_fix" "$HTML_CONTENT" "HTML executable playbook includes typed [EXEC] action"
if print -r -- "$HTML_CONTENT" | grep -q 'lines.push(c.remediation);'; then
    log_test "FAIL" "HTML export does not copy untyped remediation text into executable blocks"
else
    log_test "PASS" "HTML export does not copy untyped remediation text into executable blocks"
fi

# Validate zero external links/scripts/stylesheets
EXTERNAL_LINKS=$(python3 -c "
import re
content = open('$HTML_REPORT').read()
links = re.findall(r'<(?:link|script|img)[^>]+(?:href|src)=[\"\x27](https?://[^\">>]+)[\"\x27]', content, re.I)
print(len(links))
")
assert_eq "0" "$EXTERNAL_LINKS" "HTML report has zero external CDN links or scripts"

# Verify CLI integration with -f html
CLI_HTML_REPORT="${TEST_TMP_DIR}/cli_format.html"
"${PROJECT_ROOT}/bin/macharden" -f html -o "$CLI_HTML_REPORT" >/dev/null 2>&1
assert_file_exists "$CLI_HTML_REPORT" "macharden -f html -o file generates HTML report"
CLI_HTML_CONTENT=$(cat "$CLI_HTML_REPORT")
assert_match "<!DOCTYPE html>" "$CLI_HTML_CONTENT" "CLI -f html output is valid HTML"

# Verify CLI auto-detection with -o *.html
CLI_AUTO_REPORT="${TEST_TMP_DIR}/cli_auto.html"
"${PROJECT_ROOT}/bin/macharden" -o "$CLI_AUTO_REPORT" >/dev/null 2>&1
assert_file_exists "$CLI_AUTO_REPORT" "macharden -o *.html auto-detects HTML and generates report"
CLI_AUTO_CONTENT=$(cat "$CLI_AUTO_REPORT")
assert_match "<!DOCTYPE html>" "$CLI_AUTO_CONTENT" "CLI auto-detected .html output is valid HTML"

# Compliance chips must resolve mappings (not fake 85% / empty CIS tags)
reset_engine
record_result "HARD-01" "hardening" "System Integrity Protection (SIP)" "PASS" 10 "SIP enabled" ""
calculate_hardening_index
CHIP_HTML="${TEST_TMP_DIR}/chip_report.html"
report_html "$CHIP_HTML"
CHIP_CONTENT=$(cat "$CHIP_HTML")
assert_match "CIS 5.1.2" "$CHIP_CONTENT" "HTML renders CIS chip from compliance mappings"
assert_match "SI-7" "$CHIP_CONTENT" "HTML renders NIST chip from compliance mappings"
assert_match "T1562.001" "$CHIP_CONTENT" "HTML renders MITRE chip from compliance mappings"
assert_match "v1.5.0" "$CHIP_CONTENT" "HTML navbar shows scanner version 1.5.0"
assert_match 'id="langToggleBtn"' "$CHIP_CONTENT" "HTML contains language toggle button"
assert_match 'id="langLabel"' "$CHIP_CONTENT" "HTML contains language label badge"
assert_match 'toggleLanguage' "$CHIP_CONTENT" "HTML contains toggleLanguage function"

# Turkish HTML report generation & validation
TR_REPORT="${TEST_TMP_DIR}/test_report_tr.html"
report_html "$TR_REPORT" "tr"
assert_file_exists "$TR_REPORT" "Turkish HTML report file was generated"
TR_CONTENT=$(cat "$TR_REPORT")
assert_match '<html[^>]*lang="tr"' "$TR_CONTENT" "Turkish HTML contains lang='tr' attribute"
assert_match 'data-lang="tr"' "$TR_CONTENT" "Turkish HTML contains data-lang='tr' attribute"
assert_match "Sıkılaştırma Skoru" "$TR_CONTENT" "Turkish HTML contains translated Hardening Score"
assert_match "Hedef Sistem Adı" "$TR_CONTENT" "Turkish HTML contains translated Target Hostname"
assert_match "Sistem Bilgileri" "$TR_CONTENT" "Turkish HTML contains translated System Metadata"
assert_match "Toplam Kontroller" "$TR_CONTENT" "Turkish HTML contains translated Total Controls counter"
assert_match "Zafiyet İyileştirme Reçetesi" "$TR_CONTENT" "Turkish HTML contains translated Remediation Playbook"
assert_eq "Düzeltme Komutunu Kopyala" "$(html_ui_string "$TR_REPORT" tr btn_copy_fix)" "Turkish HTML dictionary translates the Copy Fix Command button"
assert_match "Sistem Bütünlüğü Koruması" "$TR_CONTENT" "Turkish HTML contains translated check title for HARD-01"

# Validate zero external links in Turkish HTML report
TR_EXTERNAL_LINKS=$(python3 -c "
import re
content = open('$TR_REPORT').read()
links = re.findall(r'<(?:link|script|img)[^>]+(?:href|src)=[\"\x27](https?://[^\">>]+)[\"\x27]', content, re.I)
print(len(links))
")
assert_eq "0" "$TR_EXTERNAL_LINKS" "Turkish HTML report has zero external CDN links or scripts"

# CLI integration with --lang tr
CLI_TR_REPORT="${TEST_TMP_DIR}/cli_tr.html"
"${PROJECT_ROOT}/bin/macharden" -f html --lang tr -o "$CLI_TR_REPORT" >/dev/null 2>&1
assert_file_exists "$CLI_TR_REPORT" "macharden -f html --lang tr generates Turkish report"
CLI_TR_CONTENT=$(cat "$CLI_TR_REPORT")
assert_match '<html[^>]*lang="tr"' "$CLI_TR_CONTENT" "CLI --lang tr output has lang='tr'"
assert_match "Sıkılaştırma Skoru" "$CLI_TR_CONTENT" "CLI --lang tr output has Turkish UI strings"

# Interactive filters and JS syntax validation
assert_match 'filterCategory' "$HTML_CONTENT" "HTML contains filterCategory function"
assert_match 'filterStatus' "$HTML_CONTENT" "HTML contains filterStatus function"
assert_match 'filterFramework' "$HTML_CONTENT" "HTML contains filterFramework function"
assert_match 'filterSeverity' "$HTML_CONTENT" "HTML contains filterSeverity function"
assert_match 'resetAllFilters' "$HTML_CONTENT" "HTML contains resetAllFilters function"
assert_match 'filteredCountBadge' "$HTML_CONTENT" "HTML contains filtered count badge"
assert_match 'noResultsBox' "$HTML_CONTENT" "HTML contains empty state box"

if command -v node >/dev/null 2>&1; then
    NODE_ERR=$(python3 -c "
import re, subprocess, sys
content = open('$HTML_REPORT').read()
scripts = re.findall(r'<script>(.*?)</script>', content, re.DOTALL)
for i, s in enumerate(scripts):
    res = subprocess.run(['node', '-c'], input=s, text=True, capture_output=True)
    if res.returncode != 0:
        print(f'Script {i} syntax error: {res.stderr.strip()}')
        sys.exit(1)
print('OK')
" 2>&1)
    assert_eq "OK" "$NODE_ERR" "HTML embedded JavaScript passes node -c syntax check without errors"
fi

# ==============================================================================
# Suite 8: Continuous Background Monitoring & Daemon Management
# ==============================================================================
echo "\n\033[1m[Suite 8] Continuous Monitoring & Daemon Management\033[0m"

DAEMON_PLIST_TEMPLATE="${PROJECT_ROOT}/launchd/com.macharden.daemon.plist"
MONITOR_LIB="${PROJECT_ROOT}/lib/monitor.sh"

assert_file_exists "$DAEMON_PLIST_TEMPLATE" "LaunchAgent plist template exists"
if command -v plutil >/dev/null 2>&1; then
    if plutil -lint "$DAEMON_PLIST_TEMPLATE" >/dev/null 2>&1; then
        log_test "PASS" "LaunchAgent plist template passes 'plutil -lint' check"
    else
        log_test "FAIL" "LaunchAgent plist template failed 'plutil -lint'"
    fi
fi

assert_file_exists "$MONITOR_LIB" "Monitoring library lib/monitor.sh exists"
if zsh -n "$MONITOR_LIB" 2>/dev/null; then
    log_test "PASS" "Monitoring library passes 'zsh -n' syntax check"
else
    log_test "FAIL" "Monitoring library failed 'zsh -n' syntax check"
fi

# Source monitor library
source "$MONITOR_LIB"

if typeset -f daemon_install >/dev/null 2>&1; then
    log_test "PASS" "daemon_install function is defined"
else
    log_test "FAIL" "daemon_install function is missing"
fi

if typeset -f daemon_uninstall >/dev/null 2>&1; then
    log_test "PASS" "daemon_uninstall function is defined"
else
    log_test "FAIL" "daemon_uninstall function is missing"
fi

if typeset -f daemon_status >/dev/null 2>&1; then
    log_test "PASS" "daemon_status function is defined"
else
    log_test "FAIL" "daemon_status function is missing"
fi

if typeset -f send_alert >/dev/null 2>&1; then
    log_test "PASS" "send_alert function is defined"
else
    log_test "FAIL" "send_alert function is missing"
fi

# Isolated sandbox for testing daemon install / uninstall
SANDBOX_AGENTS="${TEST_TMP_DIR}/SandboxLaunchAgents"
SANDBOX_LOGS="${TEST_TMP_DIR}/SandboxLogs"
export MACHAR_LAUNCHAGENTS_DIR="$SANDBOX_AGENTS"
export MACHAR_LOG_DIR="$SANDBOX_LOGS"

# Test weekly install (default)
daemon_install "weekly" >/dev/null 2>&1
INSTALLED_PLIST="$SANDBOX_AGENTS/com.macharden.daemon.plist"
assert_file_exists "$INSTALLED_PLIST" "daemon_install creates LaunchAgent plist file"

PLIST_CONTENT=$(cat "$INSTALLED_PLIST" 2>/dev/null || echo "")
assert_match "com.macharden.daemon" "$PLIST_CONTENT" "Installed plist contains service label"
assert_match "604800" "$PLIST_CONTENT" "Weekly schedule configures StartInterval 604800"
assert_match "$SANDBOX_LOGS" "$PLIST_CONTENT" "Installed plist points to correct logs directory"

if command -v plutil >/dev/null 2>&1; then
    if plutil -lint "$INSTALLED_PLIST" >/dev/null 2>&1; then
        log_test "PASS" "Installed plist is 100% valid XML according to plutil"
    else
        log_test "FAIL" "Installed plist failed plutil validation"
    fi
fi

# Test daily install
daemon_install "daily" >/dev/null 2>&1
PLIST_CONTENT=$(cat "$INSTALLED_PLIST" 2>/dev/null || echo "")
assert_match "86400" "$PLIST_CONTENT" "Daily schedule configures StartInterval 86400"

# Test login schedule
daemon_install "login" >/dev/null 2>&1
PLIST_CONTENT=$(cat "$INSTALLED_PLIST" 2>/dev/null || echo "")
assert_match "<key>RunAtLoad</key>" "$PLIST_CONTENT" "Login schedule configures RunAtLoad"

# Test daemon_status in sandbox
STATUS_OUT=$(daemon_status 2>&1 || true)
assert_match "Installed" "$STATUS_OUT" "daemon_status detects installed plist in sandbox"
assert_match "com.macharden.daemon" "$STATUS_OUT" "daemon_status outputs service identifier"

# Test daemon_uninstall
daemon_uninstall >/dev/null 2>&1
if [[ ! -f "$INSTALLED_PLIST" ]]; then
    log_test "PASS" "daemon_uninstall removes LaunchAgent plist file"
else
    log_test "FAIL" "daemon_uninstall failed to remove LaunchAgent plist file"
fi

# Test invalid schedule error handling
if daemon_install "invalid_sched" >/dev/null 2>&1; then
    log_test "FAIL" "daemon_install should reject invalid schedule"
else
    log_test "PASS" "daemon_install rejects invalid schedule"
fi

# Test send_alert behavior
ALERT_CLEAN_OUT=$(send_alert 100.0 0 2>&1)
assert_match "suppressed" "$ALERT_CLEAN_OUT" "send_alert suppresses notification when audit is 100% clean"

ALERT_FAIL_OUT=$(send_alert 60.0 3 2>&1)
assert_match "(alert|ALERT|Alert)" "$ALERT_FAIL_OUT" "send_alert triggers notification when failures > 0"

ALERT_LOW_OUT=$(send_alert 65.0 0 2>&1)
assert_match "threshold" "$ALERT_LOW_OUT" "send_alert notifies when score is below 70 with zero failures"

# Test CLI integration with --daemon-status
CLI_STATUS_OUT=$("${PROJECT_ROOT}/bin/macharden" --daemon-status 2>&1 || true)
assert_match "macharden Background Daemon Status" "$CLI_STATUS_OUT" "CLI --daemon-status executes daemon_status"

# Test CLI integration with --daemon-install in sandbox
"${PROJECT_ROOT}/bin/macharden" --daemon-install daily >/dev/null 2>&1
assert_file_exists "$INSTALLED_PLIST" "CLI --daemon-install daily installs LaunchAgent"
"${PROJECT_ROOT}/bin/macharden" --daemon-uninstall >/dev/null 2>&1

unset MACHAR_LAUNCHAGENTS_DIR
unset MACHAR_LOG_DIR

# ==============================================================================
# Suite 9: Compliance & Security Framework Mapper (CIS, NIST, MITRE)
# ==============================================================================
echo "\n\033[1m[Suite 9] Compliance & Security Framework Mapper\033[0m"

COMPLIANCE_FILE="${PROJECT_ROOT}/data/compliance_mappings.json"
assert_file_exists "$COMPLIANCE_FILE" "Compliance mapping data/compliance_mappings.json exists"

if python3 -m json.tool "$COMPLIANCE_FILE" >/dev/null 2>&1; then
    log_test "PASS" "compliance_mappings.json is 100% valid JSON"
else
    log_test "FAIL" "compliance_mappings.json failed JSON syntax validation"
fi

# Verify mappings schema and coverage for core checks
SCHEMA_CHECK_SCRIPT="import json, sys
data = json.load(open(sys.argv[1]))
assert 'mappings' in data, 'Missing mappings object'
mappings = data['mappings']
required_checks = [\"HARD-01\", \"HARD-02\", \"HARD-08\", \"HARD-12\", \"HARD-14\", \"NET-01\", \"NET-10\", \"SEC-01\", \"SEC-08\", \"SEC-09\", \"PERS-01\", \"PERS-08\"]
for cid in required_checks:
    assert cid in mappings, f'Missing check {cid}'
    entry = mappings[cid]
    assert 'cis' in entry and 'id' in entry['cis'], f'Missing CIS in {cid}'
    assert 'nist' in entry and 'controls' in entry['nist'], f'Missing NIST in {cid}'
    assert 'mitre' in entry and ('primary_technique' in entry['mitre'] or 'techniques' in entry['mitre']), f'Missing MITRE in {cid}'
sys.exit(0)
"
if python3 -c "$SCHEMA_CHECK_SCRIPT" "$COMPLIANCE_FILE" >/dev/null 2>&1; then
    log_test "PASS" "compliance_mappings.json contains all required frameworks and controls"
else
    log_test "FAIL" "compliance_mappings.json schema validation failed"
fi

# Function existence checks
if typeset -f get_compliance_tags >/dev/null 2>&1; then
    log_test "PASS" "get_compliance_tags function is defined"
else
    log_test "FAIL" "get_compliance_tags function is missing"
fi

if typeset -f calculate_compliance_metrics >/dev/null 2>&1; then
    log_test "PASS" "calculate_compliance_metrics function is defined"
else
    log_test "FAIL" "calculate_compliance_metrics function is missing"
fi

if typeset -f report_compliance_summary >/dev/null 2>&1; then
    log_test "PASS" "report_compliance_summary function is defined"
else
    log_test "FAIL" "report_compliance_summary function is missing"
fi

if typeset -f report_compliance_cis >/dev/null 2>&1; then
    log_test "PASS" "report_compliance_cis function is defined"
else
    log_test "FAIL" "report_compliance_cis function is missing"
fi

if typeset -f report_compliance_nist >/dev/null 2>&1; then
    log_test "PASS" "report_compliance_nist function is defined"
else
    log_test "FAIL" "report_compliance_nist function is missing"
fi

if typeset -f report_compliance_mitre >/dev/null 2>&1; then
    log_test "PASS" "report_compliance_mitre function is defined"
else
    log_test "FAIL" "report_compliance_mitre function is missing"
fi

if typeset -f report_compliance_framework >/dev/null 2>&1; then
    log_test "PASS" "report_compliance_framework function is defined"
else
    log_test "FAIL" "report_compliance_framework function is missing"
fi

# Tag retrieval tests
TAGS_ALL=$(get_compliance_tags "HARD-01" 2>&1 || true)
assert_match "CIS: 5.1.2" "$TAGS_ALL" "get_compliance_tags 'all' includes CIS tag"
assert_match "NIST:" "$TAGS_ALL" "get_compliance_tags 'all' includes NIST tag"
assert_match "MITRE:" "$TAGS_ALL" "get_compliance_tags 'all' includes MITRE tag"

TAGS_CIS=$(get_compliance_tags "HARD-01" "cis" 2>&1 || true)
assert_match "5.1.2" "$TAGS_CIS" "get_compliance_tags 'cis' returns CIS identifier"

TAGS_NIST=$(get_compliance_tags "HARD-01" "nist" 2>&1 || true)
assert_match "SI-7" "$TAGS_NIST" "get_compliance_tags 'nist' returns NIST controls"

TAGS_MITRE=$(get_compliance_tags "HARD-01" "mitre" 2>&1 || true)
assert_match "T1562.001" "$TAGS_MITRE" "get_compliance_tags 'mitre' returns MITRE technique"

TAGS_JSON=$(get_compliance_tags "HARD-01" "json" 2>&1 || true)
if print -r -- "$TAGS_JSON" | python3 -m json.tool >/dev/null 2>&1; then
    log_test "PASS" "get_compliance_tags 'json' returns valid JSON"
else
    log_test "FAIL" "get_compliance_tags 'json' returned invalid JSON"
fi

TAGS_UNKNOWN=$(get_compliance_tags "UNKNOWN-999" 2>&1 || true)
assert_match "N/A" "$TAGS_UNKNOWN" "get_compliance_tags handles unknown check ID gracefully"

# Framework metrics and scoring calculation tests
reset_engine
record_result "HARD-01" "hardening" "SIP Status" "PASS" 10 "SIP is enabled" ""
record_result "HARD-02" "hardening" "FileVault Encryption" "FAIL" 10 "FileVault disabled" "fdesetup enable"
record_result "NET-04" "network" "Remote Login (SSH)" "WARN" 5 "SSH is enabled" "systemsetup -setremotelogin off"
record_result "PERS-06" "persistence" "Login Items Count" "INFO" 2 "Found 3 login items" ""

calculate_compliance_metrics
assert_eq "50.0" "$CIS_COMPLIANCE_PCT" "calculate_compliance_metrics calculates weighted CIS percentage"
assert_eq "50.0" "$NIST_COMPLIANCE_PCT" "calculate_compliance_metrics calculates weighted NIST percentage"
assert_eq "3" "$CIS_TOTAL_COUNT" "calculate_compliance_metrics excludes neutral INFO from CIS count"
assert_eq "1" "$CIS_PASS_COUNT" "CIS_PASS_COUNT matches expected value"
assert_eq "1" "$CIS_WARN_COUNT" "CIS_WARN_COUNT matches expected value"
assert_eq "1" "$CIS_FAIL_COUNT" "CIS_FAIL_COUNT matches expected value"

# Terminal Summary Report
COMP_TERM_OUT=$(report_compliance_summary "term" 2>&1 || true)
assert_match "ENTERPRISE COMPLIANCE POSTURE SUMMARY" "$COMP_TERM_OUT" "report_compliance_summary terminal output contains header"
assert_match "CIS Apple macOS Benchmark" "$COMP_TERM_OUT" "report_compliance_summary terminal output includes CIS"
assert_match "NIST SP 800-53" "$COMP_TERM_OUT" "report_compliance_summary terminal output includes NIST"
assert_match "MITRE ATT&CK Defense Coverage" "$COMP_TERM_OUT" "report_compliance_summary terminal output includes MITRE"

# Markdown Summary Report
COMP_MD_FILE="${TEST_TMP_DIR}/compliance_summary.md"
report_compliance_summary "markdown" "$COMP_MD_FILE" >/dev/null 2>&1
assert_file_exists "$COMP_MD_FILE" "report_compliance_summary markdown file was created"
COMP_MD_CONTENT=$(cat "$COMP_MD_FILE" 2>/dev/null || echo "")
assert_match "Compliance Score" "$COMP_MD_CONTENT" "Compliance markdown report contains Compliance Score header"
assert_match "CIS Apple macOS Benchmark" "$COMP_MD_CONTENT" "Compliance markdown report contains CIS entry"

# JSON Summary Report
COMP_JSON_FILE="${TEST_TMP_DIR}/compliance_summary.json"
report_compliance_summary "json" "$COMP_JSON_FILE" >/dev/null 2>&1
assert_file_exists "$COMP_JSON_FILE" "report_compliance_summary JSON file was created"
if python3 -m json.tool "$COMP_JSON_FILE" >/dev/null 2>&1; then
    log_test "PASS" "report_compliance_summary JSON file is valid JSON"
else
    log_test "FAIL" "report_compliance_summary JSON file failed JSON validation"
fi

# Framework specific reports
CIS_TERM_OUT=$(report_compliance_cis "term" 2>&1 || true)
assert_match "CIS APPLE macOS BENCHMARK" "$CIS_TERM_OUT" "report_compliance_cis terminal report outputs header"

NIST_TERM_OUT=$(report_compliance_nist "term" 2>&1 || true)
assert_match "NIST SP 800-53" "$NIST_TERM_OUT" "report_compliance_nist terminal report outputs header"

MITRE_TERM_OUT=$(report_compliance_mitre "term" 2>&1 || true)
assert_match "MITRE ATT&CK MATRIX FOR macOS" "$MITRE_TERM_OUT" "report_compliance_mitre terminal report outputs header"

# Test CLI --compliance integration
CLI_CIS_OUT=$("${PROJECT_ROOT}/bin/macharden" -c hardening -q --compliance cis 2>&1 || true)
assert_match "CIS APPLE macOS BENCHMARK" "$CLI_CIS_OUT" "CLI --compliance cis outputs CIS benchmark posture"

CLI_NIST_OUT=$("${PROJECT_ROOT}/bin/macharden" -c hardening -q --compliance nist 2>&1 || true)
assert_match "NIST SP 800-53" "$CLI_NIST_OUT" "CLI --compliance nist outputs NIST 800-53 posture"

CLI_MITRE_OUT=$("${PROJECT_ROOT}/bin/macharden" -c hardening -q --compliance mitre 2>&1 || true)
assert_match "MITRE ATT&CK MATRIX FOR macOS" "$CLI_MITRE_OUT" "CLI --compliance mitre outputs MITRE ATT&CK posture"

CLI_ALL_OUT=$("${PROJECT_ROOT}/bin/macharden" -c hardening -q --compliance all 2>&1 || true)
assert_match "ENTERPRISE COMPLIANCE POSTURE SUMMARY" "$CLI_ALL_OUT" "CLI --compliance all outputs regulatory overview"

CLI_JSON_OUT="${TEST_TMP_DIR}/cli_compliance_out.json"
"${PROJECT_ROOT}/bin/macharden" -c hardening -q -f json --compliance all -o "$CLI_JSON_OUT" >/dev/null 2>&1
assert_file_exists "$CLI_JSON_OUT" "CLI --compliance all -f json generates output file"
if python3 -m json.tool "$CLI_JSON_OUT" >/dev/null 2>&1; then
    log_test "PASS" "CLI --compliance all -f json produces valid JSON"
else
    log_test "FAIL" "CLI --compliance all -f json produced invalid JSON"
fi


# ==============================================================================
# Suite 10: v1.1 Check Registry, CLI Validation, and Version
# ==============================================================================
echo "\n\033[1m[Suite 10] Check Registry, CLI Validation, and Version\033[0m"

reset_engine
source "${PROJECT_ROOT}/lib/audit_hardening.sh"
source "${PROJECT_ROOT}/lib/audit_network.sh"
source "${PROJECT_ROOT}/lib/audit_secrets.sh"
source "${PROJECT_ROOT}/lib/audit_persistence.sh"

assert_eq "54" "${#REG_IDS[@]}" "v1.3 registers 54 audit checks"

for expected_id in HARD-08 HARD-09 HARD-10 HARD-11 HARD-12 HARD-13 HARD-14 HARD-15 HARD-16 HARD-17 HARD-18 HARD-19 HARD-20 HARD-21 NET-07 NET-08 NET-09 NET-10 NET-11 NET-12 SEC-06 SEC-07 SEC-08 SEC-09 SEC-10 SEC-11 PERS-07 PERS-08 PERS-09 PERS-10; do
    found_id=0
    for (( i = 1; i <= ${#REG_IDS[@]}; i++ )); do
        if [[ "${REG_IDS[i]}" == "$expected_id" ]]; then
            found_id=1
            break
        fi
    done
    if (( found_id )); then
        log_test "PASS" "Registry includes ${expected_id}"
    else
        log_test "FAIL" "Registry includes ${expected_id}" "ID not found in REG_IDS"
    fi
done

if typeset -f audit_firmware_password >/dev/null 2>&1 \
    && typeset -f audit_secure_boot >/dev/null 2>&1 \
    && typeset -f audit_autologin >/dev/null 2>&1 \
    && typeset -f audit_bluetooth_sharing >/dev/null 2>&1 \
    && typeset -f audit_airdrop >/dev/null 2>&1 \
    && typeset -f audit_internet_sharing >/dev/null 2>&1 \
    && typeset -f audit_firewall_logging >/dev/null 2>&1 \
    && typeset -f audit_unencrypted_ssh_keys >/dev/null 2>&1 \
    && typeset -f audit_shell_history_secrets >/dev/null 2>&1 \
    && typeset -f audit_privileged_helpers >/dev/null 2>&1 \
    && typeset -f audit_home_permissions >/dev/null 2>&1 \
    && typeset -f audit_network_time >/dev/null 2>&1 \
    && typeset -f audit_malware_protection >/dev/null 2>&1 \
    && typeset -f audit_ip_forwarding >/dev/null 2>&1 \
    && typeset -f audit_promiscuous_interfaces >/dev/null 2>&1 \
    && typeset -f audit_sshd_hardening >/dev/null 2>&1 \
    && typeset -f audit_suspicious_history_files >/dev/null 2>&1 \
    && typeset -f audit_printer_sharing >/dev/null 2>&1 \
    && typeset -f audit_usb_restricted_mode >/dev/null 2>&1 \
    && typeset -f audit_sudo_timestamp >/dev/null 2>&1 \
    && typeset -f audit_insecure_path_dirs >/dev/null 2>&1 \
    && typeset -f audit_cloud_credentials >/dev/null 2>&1 \
    && typeset -f audit_diagnostic_telemetry >/dev/null 2>&1 \
    && typeset -f audit_airdrop_exposure >/dev/null 2>&1 \
    && typeset -f audit_wifi_autojoin_open >/dev/null 2>&1 \
    && typeset -f audit_periodic_scripts >/dev/null 2>&1 \
    && typeset -f audit_auditd_daemon >/dev/null 2>&1 \
    && typeset -f audit_control_perms >/dev/null 2>&1 \
    && typeset -f audit_audit_acls >/dev/null 2>&1 \
    && typeset -f audit_policy_flags >/dev/null 2>&1; then
    log_test "PASS" "All v1.3 audit functions are defined"
else
    log_test "FAIL" "All v1.3 audit functions are defined"
fi

VERSION_OUT=$("${PROJECT_ROOT}/bin/macharden" --version 2>&1)
assert_match "1.5.0" "$VERSION_OUT" "macharden --version reports 1.5.0"

INVALID_CAT_OUT=$("${PROJECT_ROOT}/bin/macharden" -c bogus 2>&1) || true
INVALID_CAT_EC=0
"${PROJECT_ROOT}/bin/macharden" -c bogus >/dev/null 2>&1 || INVALID_CAT_EC=$?
assert_eq "1" "$INVALID_CAT_EC" "Invalid -c category exits 1"
assert_match "Invalid category" "$INVALID_CAT_OUT" "Invalid -c category prints error"

HELP_OUT=$("${PROJECT_ROOT}/bin/macharden" --help 2>&1)
assert_match "html" "$HELP_OUT" "Help lists html report format"
assert_match "daemon-install" "$HELP_OUT" "Help lists --daemon-install"
assert_match "compliance" "$HELP_OUT" "Help lists --compliance"
assert_match "skip-test" "$HELP_OUT" "Help lists --skip-test"
assert_match "profile" "$HELP_OUT" "Help lists --profile"
assert_match "lang" "$HELP_OUT" "Help lists --lang"
INVALID_LANG_OUT=$("${PROJECT_ROOT}/bin/macharden" --lang de 2>&1 || true)
assert_match "Invalid language" "$INVALID_LANG_OUT" "Invalid --lang prints error"

# Skip-test engine + profile file
reset_engine
mock_keep() { record_result "$1" "$2" "$3" "PASS" "$4" "would pass" ""; }
mock_skip() { record_result "$1" "$2" "$3" "FAIL" "$4" "should not run" "echo y"; }
register_check "KEEP-01" "hardening" "Keep me" 10 "mock_keep"
register_check "SKIP-01" "hardening" "Skip me" 10 "mock_skip"
add_skip_test "SKIP-01"
run_audit "all"
assert_eq "2" "$COUNT_TOTAL" "skip-test still records a result for skipped IDs"
assert_eq "INFO" "${RES_STATUSES[2]}" "Skipped check records INFO (neutral)"
assert_eq "PASS" "${RES_STATUSES[1]}" "Non-skipped check still executes"
assert_eq "100.0" "$HARDENING_INDEX" "Skipped check does not penalize Hardening Index"
assert_eq "10.0" "$TOTAL_POSSIBLE_POINTS" "Skipped check is excluded from the Hardening Index denominator"

SKIP_PRF="${TEST_TMP_DIR}/macharden.prf"
printf '# comment\nskip-test=HARD-99\nskip-test=NET-01,SEC-02\n' > "$SKIP_PRF"
reset_engine
MACHAR_SKIP_IDS=()
load_skip_profile "$SKIP_PRF"
if is_skipped "HARD-99" && is_skipped "NET-01" && is_skipped "SEC-02"; then
    log_test "PASS" "load_skip_profile parses skip-test lines and comma lists"
else
    log_test "FAIL" "load_skip_profile parses skip-test lines and comma lists"
fi

ODV_PRF="${TEST_TMP_DIR}/odv.prf"
printf 'profile-name=Developer Workstation\nmachine-role=workstation\nkeychain-timeout=1800\nkeychain-lock-on-sleep=yes\n' > "$ODV_PRF"
MACHAR_PROFILE_NAME=""
MACHAR_MACHINE_ROLE=""
MACHAR_KEYCHAIN_TIMEOUT_SECONDS=""
MACHAR_KEYCHAIN_LOCK_ON_SLEEP=""
if load_skip_profile "$ODV_PRF" && \
   [[ "$MACHAR_PROFILE_NAME" == "Developer Workstation" ]] && \
   [[ "$MACHAR_MACHINE_ROLE" == "workstation" ]] && \
   [[ "$MACHAR_KEYCHAIN_TIMEOUT_SECONDS" == "1800" ]] && \
   [[ "$MACHAR_KEYCHAIN_LOCK_ON_SLEEP" == "yes" ]]; then
    log_test "PASS" "profile loads mSCP-style organization-defined values"
else
    log_test "FAIL" "profile loads mSCP-style organization-defined values"
fi

INVALID_ODV_PRF="${TEST_TMP_DIR}/invalid-odv.prf"
printf 'keychain-timeout=10\n' > "$INVALID_ODV_PRF"
if load_skip_profile "$INVALID_ODV_PRF"; then
    log_test "FAIL" "profile rejects unsafe or invalid keychain timeout values"
else
    log_test "PASS" "profile rejects unsafe or invalid keychain timeout values"
fi

TYPO_PRF="${TEST_TMP_DIR}/typo.prf"
printf 'keychan-timeout=900\n' > "$TYPO_PRF"
if load_skip_profile "$TYPO_PRF"; then
    log_test "FAIL" "profile rejects unknown keys instead of silently ignoring typos"
else
    log_test "PASS" "profile rejects unknown keys instead of silently ignoring typos"
fi

CLI_SKIP_OUT=$("${PROJECT_ROOT}/bin/macharden" --skip-test HARD-08 -c hardening -q -f json -o "${TEST_TMP_DIR}/skip.json" 2>&1) || true
if python3 - "$TEST_TMP_DIR/skip.json" << 'PY'
import json, sys
data=json.load(open(sys.argv[1]))
hits=[c for c in data.get("checks", []) if c.get("id")=="HARD-08"]
assert hits, "HARD-08 missing"
assert hits[0]["status"]=="INFO"
assert "Skipped" in hits[0].get("details","")
PY
then
    log_test "PASS" "CLI --skip-test HARD-08 records INFO skipped in JSON"
else
    log_test "FAIL" "CLI --skip-test HARD-08 records INFO skipped in JSON"
fi

# Targeted single/multi-check filtering (-t, --check) and non-breaking hyphen test
reset_engine
MACHAR_FILTER_CHECK_IDS=()
add_filter_check "HARD-20,NET-01"
if is_check_filtered "HARD-20" && is_check_filtered "NET-01" && ! is_check_filtered "SEC-01"; then
    log_test "PASS" "add_filter_check parses comma-separated check IDs correctly"
else
    log_test "FAIL" "add_filter_check parses comma-separated check IDs correctly"
fi

# Test non-breaking hyphen normalization in filter
if is_check_filtered "HARD‑20"; then
    log_test "PASS" "is_check_filtered normalizes Unicode non-breaking hyphens"
else
    log_test "FAIL" "is_check_filtered normalizes Unicode non-breaking hyphens"
fi

CLI_CHECK_OUT=$("${PROJECT_ROOT}/bin/macharden" --check HARD-20 -q -f json -o "${TEST_TMP_DIR}/check_test.json" 2>&1) || true
if python3 - "$TEST_TMP_DIR/check_test.json" << 'PY'
import json, sys
data=json.load(open(sys.argv[1]))
checks = data.get("checks", [])
assert len(checks) == 1, f"Expected 1 check, got {len(checks)}"
assert checks[0]["id"] == "HARD-20", f"Expected HARD-20, got {checks[0]['id']}"
PY
then
    log_test "PASS" "CLI --check HARD-20 executes exclusively targeted check"
else
    log_test "FAIL" "CLI --check HARD-20 executes exclusively targeted check"
fi
# ==============================================================================
# Suite 11: Baseline Drift & Security Diff Engine (lib/diff.sh)
# ==============================================================================
echo "\n\033[1m[Suite 11] Baseline Drift & Security Diff Engine\033[0m"

# Test helper functions existence
if typeset -f diff_load_baseline >/dev/null 2>&1 \
    && typeset -f diff_calculate >/dev/null 2>&1 \
    && typeset -f diff_report_terminal >/dev/null 2>&1 \
    && typeset -f diff_has_regressions >/dev/null 2>&1 \
    && typeset -f diff_get_json >/dev/null 2>&1; then
    log_test "PASS" "All diff engine functions are defined"
else
    log_test "FAIL" "All diff engine functions are defined"
fi

# Create a mock baseline JSON file
MOCK_BASELINE="${TEST_TMP_DIR}/mock_baseline.json"
cat << 'EOF' > "$MOCK_BASELINE"
{
  "scanner": { "name": "macharden", "version": "1.3.0", "timestamp": "2026-09-01T12:00:00Z" },
  "system": { "hostname": "audit-host-1", "user": "admin", "os_product": "macOS", "os_version": "15.0", "arch": "arm64" },
  "summary": { "hardening_index": 100.0, "rating": "EXCELLENT / HARDENED", "total_checks": 3, "passed": 3, "warnings": 0, "failed": 0, "info": 0, "suggestions": 0, "earned_points": 29.0, "total_possible_points": 29.0 },
  "checks": [
    { "id": "HARD-01", "category": "hardening", "title": "System Integrity Protection (SIP)", "status": "PASS", "weight": 10, "details": "SIP is enabled", "remediation": "" },
    { "id": "HARD-02", "category": "hardening", "title": "FileVault Full Disk Encryption", "status": "PASS", "weight": 10, "details": "FileVault is On", "remediation": "" },
    { "id": "SEC-01", "category": "secrets", "title": "Plaintext API Keys in Shell Profiles", "status": "PASS", "weight": 9, "details": "No secrets", "remediation": "" }
  ]
}
EOF

# Test loading baseline
diff_reset
if diff_load_baseline "$MOCK_BASELINE"; then
    log_test "PASS" "diff_load_baseline loads valid JSON"
else
    log_test "FAIL" "diff_load_baseline loads valid JSON"
fi
assert_eq "audit-host-1" "$BASELINE_HOSTNAME" "Baseline hostname parsed correctly"
assert_eq "100.0" "$BASELINE_SCORE" "Baseline score parsed correctly"
assert_eq "PASS" "${BASELINE_STATUS[HARD-01]}" "Baseline check status parsed correctly"

# Setup current scan state with a regression: HARD-02 changed from PASS to FAIL
reset_engine
record_result "HARD-01" "hardening" "System Integrity Protection (SIP)" "PASS" 10 "SIP is enabled" ""
record_result "HARD-02" "hardening" "FileVault Full Disk Encryption" "FAIL" 10 "FileVault is Off" "fdesetup enable"
calculate_hardening_index

# Calculate diff
diff_calculate
assert_eq "1" "$DIFF_COUNT_REGRESSIONS" "diff_calculate detects 1 regression"
assert_match "HARD-02" "${DIFF_REGRESSIONS_IDS[1]}" "Regression correctly identifies HARD-02"
if diff_has_regressions; then
    log_test "PASS" "diff_has_regressions returns 0 (true) when regressions present"
else
    log_test "FAIL" "diff_has_regressions returns 0 (true) when regressions present"
fi

# Terminal diff report formatting
DIFF_TERM_OUT=$(diff_report_terminal)
assert_match "BASELINE DRIFT" "$DIFF_TERM_OUT" "diff_report_terminal outputs header"
assert_match "Regressions" "$DIFF_TERM_OUT" "diff_report_terminal outputs regressions"

# JSON diff serialization
DIFF_JSON_OUT=$(diff_get_json)
if print -r -- "$DIFF_JSON_OUT" | python3 -c "import json, sys; d = json.load(sys.stdin); assert d['delta']['has_regressions'] == True; assert d['delta']['regressions_count'] == 1" 2>/dev/null; then
    log_test "PASS" "diff_get_json outputs valid JSON with drift metadata"
else
    log_test "FAIL" "diff_get_json outputs valid JSON with drift metadata"
fi

# Test CLI integration: --diff and --fail-on-regression
CLI_DIFF_OUT=$("${PROJECT_ROOT}/bin/macharden" --diff "$MOCK_BASELINE" -c hardening -q 2>&1) || true
assert_match "BASELINE DRIFT" "$CLI_DIFF_OUT" "CLI --diff generates drift summary"

CLI_REG_EC=0
"${PROJECT_ROOT}/bin/macharden" --diff "$MOCK_BASELINE" -c secrets -q --fail-on-regression >/dev/null 2>&1 || CLI_REG_EC=$?
assert_eq "2" "$CLI_REG_EC" "CLI --fail-on-regression exits 2 when regression detected"


# ==============================================================================
# Suite 12: OASIS SARIF v2.1.0 Report Generator (lib/report_sarif.sh)
# ==============================================================================
echo "\n\033[1m[Suite 12] OASIS SARIF v2.1.0 Report Generator\033[0m"

if typeset -f report_sarif >/dev/null 2>&1; then
    log_test "PASS" "report_sarif function is defined"
else
    log_test "FAIL" "report_sarif function is defined"
fi

SARIF_OUT="${TEST_TMP_DIR}/test_report.sarif"
reset_engine
record_result "HARD-01" "hardening" "System Integrity Protection (SIP)" "PASS" 10 "SIP is enabled" ""
record_result "SEC-01" "secrets" "Plaintext Secrets" "FAIL" 9 "Found secrets in .zshrc" "chmod 600 ~/.zshrc"
record_result "NET-03" "network" "Firewall Permissive" "WARN" 8 "Permissive app" "blockapp"
report_sarif "$SARIF_OUT"

assert_file_exists "$SARIF_OUT" "report_sarif generates output file"

if python3 -c "
import json
with open('$SARIF_OUT') as f:
    sarif = json.load(f)
assert sarif['version'] == '2.1.0'
assert 'runs' in sarif and len(sarif['runs']) > 0
run = sarif['runs'][0]
assert run['tool']['driver']['name'] == 'macharden'
assert run['tool']['driver']['version'] == '1.5.0'
assert len(run['tool']['driver']['rules']) > 0
assert len(run['results']) == 2
rule_ids = [r['ruleId'] for r in run['results']]
assert 'SEC-01' in rule_ids
assert 'NET-03' in rule_ids
" 2>/dev/null; then
    log_test "PASS" "Generated SARIF document is valid SARIF v2.1.0 with scanner version 1.5.0"
else
    log_test "FAIL" "Generated SARIF document is valid SARIF v2.1.0 with scanner version 1.5.0"
fi

CLI_SARIF_OUT="${TEST_TMP_DIR}/cli_test.sarif"
"${PROJECT_ROOT}/bin/macharden" -c hardening -f sarif -o "$CLI_SARIF_OUT" >/dev/null 2>&1 || true
assert_file_exists "$CLI_SARIF_OUT" "CLI -f sarif generates output file"
if python3 -m json.tool "$CLI_SARIF_OUT" >/dev/null 2>&1; then
    log_test "PASS" "CLI -f sarif output is valid JSON"
else
    log_test "FAIL" "CLI -f sarif output is valid JSON"
fi


# ==============================================================================
# Suite 13: Expanded 54 Audit Rules Verification
# ==============================================================================
echo "\n\033[1m[Suite 13] Expanded 54 Audit Rules Verification\033[0m"

# Verify all new check functions exist
if typeset -f audit_insecure_path_dirs >/dev/null 2>&1 \
    && typeset -f audit_cloud_credentials >/dev/null 2>&1 \
    && typeset -f audit_diagnostic_telemetry >/dev/null 2>&1 \
    && typeset -f audit_airdrop_exposure >/dev/null 2>&1 \
    && typeset -f audit_wifi_autojoin_open >/dev/null 2>&1 \
    && typeset -f audit_periodic_scripts >/dev/null 2>&1 \
    && typeset -f audit_auditd_daemon >/dev/null 2>&1 \
    && typeset -f audit_control_perms >/dev/null 2>&1 \
    && typeset -f audit_audit_acls >/dev/null 2>&1 \
    && typeset -f audit_policy_flags >/dev/null 2>&1; then
    log_test "PASS" "All 10 new audit check functions are defined"
else
    log_test "FAIL" "All 10 new audit check functions are defined"
fi

# Verify compliance mappings for all 54 checks
if python3 -c "
import json
with open('${PROJECT_ROOT}/data/compliance_mappings.json') as f:
    d = json.load(f)
mappings = d.get('mappings', {})
assert len(mappings) == 54, f'Expected 54 mappings, got {len(mappings)}'
for cid in ['SEC-10', 'SEC-11', 'HARD-16', 'HARD-17', 'HARD-18', 'HARD-19', 'HARD-20', 'HARD-21', 'NET-12', 'PERS-10']:
    assert cid in mappings, f'{cid} missing from mappings'
    assert 'references' in mappings[cid], f'references missing in {cid}'
" 2>/dev/null; then
    log_test "PASS" "All 54 checks have compliance mappings and authoritative references"
else
    log_test "FAIL" "All 54 checks have compliance mappings and authoritative references"
fi

# Verify Turkish translations for all 54 checks
if python3 -c "
import json
with open('${PROJECT_ROOT}/data/locales/tr.json') as f:
    d = json.load(f)
checks = d.get('checks', {})
assert len(checks) == 54, f'Expected 54 translated checks, got {len(checks)}'
for cid in ['SEC-10', 'SEC-11', 'HARD-16', 'HARD-17', 'HARD-18', 'HARD-19', 'HARD-20', 'HARD-21', 'NET-12', 'PERS-10']:
    assert cid in checks, f'{cid} missing from tr.json'
    assert 'title' in checks[cid], f'title missing in tr.json for {cid}'
" 2>/dev/null; then
    log_test "PASS" "All 54 checks have complete Turkish localization"
else
    log_test "FAIL" "All 54 checks have complete Turkish localization"
fi

# ==============================================================================
# Suite 14: Remediation Safety & Advanced Features ([GUIDE], Dry-Run, Rollback)
# ==============================================================================
echo "\n\033[1m[Suite 14] Remediation Safety & Advanced Features\033[0m"

# 1. Test [GUIDE] vs [EXEC] in generate_fix_script
reset_engine
record_result "REM-01" "hardening" "Guide Only Item" "FAIL" 10 "Advisory details" "[GUIDE] Reboot into Recovery and run csrutil enable"
record_result "REM-02" "network" "Exec Item" "WARN" 5 "Firewall off" "[EXEC] sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate on"
GEN_TEST_SCRIPT="${TEST_TMP_DIR}/test_remed_gen.sh"
generate_fix_script "$GEN_TEST_SCRIPT"
assert_file_exists "$GEN_TEST_SCRIPT" "Fix script generated for safety test"
GEN_TEST_CONTENT=$(cat "$GEN_TEST_SCRIPT")
assert_match "MANUAL ACTION REQUIRED" "$GEN_TEST_CONTENT" "[GUIDE] item rendered as manual action in fix script"
assert_match "Reboot into Recovery" "$GEN_TEST_CONTENT" "Guide text present in comments"
assert_match "socketfilterfw" "$GEN_TEST_CONTENT" "[EXEC] command present in fix script"

reset_engine
record_result "REM-03" "hardening" "Untagged Item" "FAIL" 10 "Unsafe legacy action" "echo must-not-run"
UNTAGGED_SCRIPT="${TEST_TMP_DIR}/untagged-remediation.sh"
generate_fix_script "$UNTAGGED_SCRIPT"
UNTAGGED_CONTENT=$(cat "$UNTAGGED_SCRIPT")
if print -r -- "$UNTAGGED_CONTENT" | grep -q "must-not-run"; then
    log_test "FAIL" "untagged remediation is excluded from executable fix scripts"
else
    log_test "PASS" "untagged remediation is excluded from executable fix scripts"
fi

# 2. Test Dry-Run interactive flow
reset_engine
record_result "REM-02" "network" "Exec Item" "WARN" 5 "Firewall off" "[EXEC] sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate on"
MACHAR_DRY_RUN=1
DRY_RUN_OUT=$(apply_remediations 2>&1)
assert_match "DRY RUN MODE" "$DRY_RUN_OUT" "apply_remediations honors dry-run mode"
assert_match "Would execute" "$DRY_RUN_OUT" "Dry-run indicates command preview without execution"
MACHAR_DRY_RUN=0

# 3. Test backup and undo functionality
if typeset -f undo_last_remediation >/dev/null 2>&1 && typeset -f _create_backup_dir >/dev/null 2>&1; then
    log_test "PASS" "Remediation backup and undo functions are defined"
else
    log_test "FAIL" "Remediation backup and undo functions are defined"
fi

TEST_BKP_DIR=$(_create_backup_dir)
assert_dir_exists "$TEST_BKP_DIR" "Backup directory created"
_save_backup_entry "$TEST_BKP_DIR" "TEST-BKP" "defaults write com.apple.screensaver askForPassword -int 1"
assert_file_exists "${TEST_BKP_DIR}/undo.sh" "Undo script created in backup directory"
rm -rf "$TEST_BKP_DIR"

# ==============================================================================
# Suite 15: CLI v1.3.0 Feature Tests (--flag=value, --fail-on-warn, --min-score)
# ==============================================================================
echo "\n\033[1m[Suite 15] CLI v1.3.0 Features & Enhancements\033[0m"

# 1. GNU --flag=value syntax
CLI_GNU_OUT=$("${PROJECT_ROOT}/bin/macharden" --category=hardening -q 2>&1) || true
assert_match "Hardening" "$CLI_GNU_OUT" "CLI supports --category=hardening GNU syntax"

# 2./3. --fail-on-warn and --min-score must be accepted. They used to be rejected as unknown
# options, which also exits 1 and made the old assertions pass by accident.
CLI_FOW_OUT=$("${PROJECT_ROOT}/bin/macharden" -c network --fail-on-warn -q 2>&1) || true
assert_not_match "Unknown option" "$CLI_FOW_OUT" "CLI accepts --fail-on-warn"
assert_match "EXECUTIVE AUDIT SUMMARY" "$CLI_FOW_OUT" "CLI --fail-on-warn still runs the audit"

CLI_MIN_OUT=$("${PROJECT_ROOT}/bin/macharden" -c hardening --min-score 99.9 -q 2>&1) || true
assert_not_match "Unknown option" "$CLI_MIN_OUT" "CLI accepts --min-score"
assert_match "EXECUTIVE AUDIT SUMMARY" "$CLI_MIN_OUT" "CLI --min-score still runs the audit"

CLI_MIN_EQ_OUT=$("${PROJECT_ROOT}/bin/macharden" -c hardening --min-score=99.9 -q 2>&1) || true
assert_not_match "Unknown option" "$CLI_MIN_EQ_OUT" "CLI accepts --min-score=VALUE"

for BAD_MIN in abc -5 101 ""; do
    BAD_MIN_EC=0
    BAD_MIN_OUT=$("${PROJECT_ROOT}/bin/macharden" --min-score "$BAD_MIN" -q 2>&1) || BAD_MIN_EC=$?
    assert_eq "1" "$BAD_MIN_EC" "--min-score '${BAD_MIN}' is rejected with exit 1"
    assert_match "between 0 and 100" "$BAD_MIN_OUT" "--min-score '${BAD_MIN}' explains the valid range"
done

# The exit-status decision is a pure function: <fail> <warn> <index> <fail-on-warn> <min-score>
exit_status_for() {
    ( COUNT_FAIL=$1; COUNT_WARN=$2; HARDENING_INDEX=$3; MACHAR_FAIL_ON_WARN=$4; MACHAR_MIN_SCORE=$5
      resolve_exit_status; print -r -- $? )
}
assert_eq "0" "$(exit_status_for 0 0 100.0 0 '')"   "exit status 0 for a clean run"
assert_eq "1" "$(exit_status_for 1 0 90.0 0 '')"    "exit status 1 when a check fails"
assert_eq "0" "$(exit_status_for 0 3 90.0 0 '')"    "warnings alone do not fail the run"
assert_eq "1" "$(exit_status_for 0 3 90.0 1 '')"    "--fail-on-warn fails on warnings"
assert_eq "0" "$(exit_status_for 0 0 90.0 1 '')"    "--fail-on-warn passes without warnings"
assert_eq "1" "$(exit_status_for 0 0 84.9 0 85)"    "--min-score fails below the threshold"
assert_eq "0" "$(exit_status_for 0 0 85.0 0 85)"    "--min-score passes at the threshold"
assert_eq "0" "$(exit_status_for 0 0 90.0 0 85.5)"  "--min-score passes above a fractional threshold"

# 4. Format auto-detection for .json and .md
AUTO_JSON="${TEST_TMP_DIR}/auto.json"
"${PROJECT_ROOT}/bin/macharden" -c hardening -o "$AUTO_JSON" -q >/dev/null 2>&1 || true
assert_file_exists "$AUTO_JSON" "Format auto-detected .json output file created"
if python3 -m json.tool "$AUTO_JSON" >/dev/null 2>&1; then
    log_test "PASS" "Auto-detected .json output is valid JSON"
else
    log_test "FAIL" "Auto-detected .json output is valid JSON"
fi

# 5. Timing and execution duration tracking
if [[ -n "${RES_DURATIONS+x}" ]]; then
    log_test "PASS" "Engine RES_DURATIONS timing array is active"
else
    log_test "FAIL" "Engine RES_DURATIONS timing array is active"
fi

# ==============================================================================
# Suite 16: Weight Consistency & Integrity Verification
# ==============================================================================
echo "\n\033[1m[Suite 16] Weight Consistency & Risk Integrity\033[0m"

reset_engine
register_hardening_checks
register_network_checks
register_secrets_checks
register_persistence_checks

check_weight() {
    local target_id="$1"
    local expected_w="$2"
    local i found=0
    for (( i = 1; i <= ${#REG_IDS[@]}; i++ )); do
        if [[ "${REG_IDS[i]}" == "$target_id" ]]; then
            found=1
            local act_w="${REG_WEIGHTS[i]}"
            assert_eq "$expected_w" "$act_w" "Weight for $target_id matches expected $expected_w"
            return 0
        fi
    done
    log_test "FAIL" "Check $target_id found in registry"
}

check_weight "HARD-03" "10"
check_weight "HARD-04" "7"
check_weight "HARD-05" "6"
check_weight "NET-01"  "8"
check_weight "NET-05"  "9"
check_weight "SEC-04"  "5"
check_weight "PERS-03" "6"
check_weight "PERS-04" "5"
check_weight "PERS-05" "7"
check_weight "HARD-18" "8"
check_weight "HARD-19" "7"
check_weight "HARD-20" "9"
check_weight "HARD-21" "6"

# ==============================================================================
# Suite 17: Test-suite hygiene (locale independence)
# ==============================================================================
echo "\n\033[1m[Suite 17] Test-suite hygiene\033[0m"

# zsh's builtin echo rewrites backslash escapes (\uXXXX, \n, ...) in the data under test
# and, without a UTF-8 locale, aborts with "character not in range". Data goes through
# print -r -- instead.
ECHO_PIPES=$(grep -nE 'echo "\$[A-Za-z_{}]+" *\| *(grep|python3)' "${SCRIPT_DIR}/test_checks.sh" "${SCRIPT_DIR}/test_mocks.sh" 2>/dev/null || true)
assert_eq "" "$ECHO_PIPES" "tests never pipe data through zsh echo (use print -r --)"

# ==============================================================================
# Suite 18: UTF-8 locale normalization (launchd and cron start without LANG)
# ==============================================================================
echo "\n\033[1m[Suite 18] UTF-8 locale normalization\033[0m"

LOCALE_PROBE='cd "$1" && source lib/ui.sh && ui_ensure_utf8_locale && print -r -- "ctype=${LC_CTYPE:-} all=${LC_ALL:-} lang=${LANG:-}"'
if [[ "$(uname -s)" == "Darwin" ]]; then
    LOC_NONE=$(env -u LANG -u LC_ALL -u LC_CTYPE zsh -c "$LOCALE_PROBE" _ "$PROJECT_ROOT" 2>&1)
    assert_match "ctype=en_US.UTF-8 all= lang=$" "$LOC_NONE" "no locale: LC_CTYPE becomes en_US.UTF-8, LC_ALL and LANG stay unset"
    LOC_C=$(env -u LANG -u LC_CTYPE LC_ALL=C zsh -c "$LOCALE_PROBE" _ "$PROJECT_ROOT" 2>&1)
    assert_match "all=en_US.UTF-8" "$LOC_C" "LC_ALL=C is replaced by en_US.UTF-8"
    LOC_UTF=$(env -u LC_ALL -u LC_CTYPE LANG=tr_TR.UTF-8 zsh -c "$LOCALE_PROBE" _ "$PROJECT_ROOT" 2>&1)
    assert_match "ctype= all= lang=tr_TR.UTF-8" "$LOC_UTF" "an existing UTF-8 locale is left untouched"

    BANNER_ENV=(NO_COLOR=1 MACHAR_TERM_WIDTH=92 MACHAR_HOSTNAME=demo MACHAR_USER=demo MACHAR_OS_PRODUCT=macOS
                MACHAR_OS_VERSION=26.0 MACHAR_OS_BUILD=25A354 MACHAR_ARCH=arm64 "MACHAR_AUDIT_TIME=2026-09-01 10:00:00 UTC")
    BANNER_PY='import sys; print(sorted({len(l) for l in sys.stdin.buffer.read().decode("utf-8").splitlines() if l}))'
    BANNER_WIDTHS=$(env -u LANG -u LC_ALL -u LC_CTYPE "${BANNER_ENV[@]}" \
        zsh -c 'cd "$1" && source lib/ui.sh && ui_ensure_utf8_locale && ui_init_colors && ui_banner' _ "$PROJECT_ROOT" 2>&1 \
        | python3 -c "$BANNER_PY")
    assert_eq "[92]" "$BANNER_WIDTHS" "banner rows share one width when the caller has no locale"

    CLI_BANNER_WIDTHS=$(env -u LANG -u LC_ALL -u LC_CTYPE "${BANNER_ENV[@]}" \
        "${PROJECT_ROOT}/bin/macharden" -c hardening -t HARD-01 --no-profile 2>&1 | head -6 | python3 -c "$BANNER_PY")
    assert_eq "[92]" "$CLI_BANNER_WIDTHS" "bin/macharden prints an aligned banner without a locale"
else
    LOC_OTHER=$(env -u LANG -u LC_ALL -u LC_CTYPE zsh -c "$LOCALE_PROBE" _ "$PROJECT_ROOT" 2>&1)
    assert_match "ctype= all= lang=$" "$LOC_OTHER" "outside Darwin the locale is left untouched"
fi

# ==============================================================================
# Suite 19: Startup (symlinked installs, piped execution, missing support files)
# ==============================================================================
echo "\n\033[1m[Suite 19] Startup\033[0m"

# make install links bin/macharden into a PATH directory
LINK_DIR="${TEST_TMP_DIR}/linked/bin"
mkdir -p "$LINK_DIR"
ln -s "${PROJECT_ROOT}/bin/macharden" "${LINK_DIR}/macharden"
LINK_OUT=$("${LINK_DIR}/macharden" -c hardening -t HARD-01 -q --no-profile 2>&1) || true
assert_match "EXECUTIVE AUDIT SUMMARY" "$LINK_OUT" "bin/macharden finds lib/ when started through a symlink (make install)"

# A lone copy of the script has no lib/ next to it
LONE_DIR="${TEST_TMP_DIR}/lone/bin"
mkdir -p "$LONE_DIR"
cp "${PROJECT_ROOT}/bin/macharden" "${LONE_DIR}/macharden"
LONE_EC=0
LONE_OUT=$("${LONE_DIR}/macharden" -q 2>&1) || LONE_EC=$?
assert_eq "1" "$LONE_EC" "a lone copy of bin/macharden exits 1"
assert_match "required module 'i18n.sh' not found" "$LONE_OUT" "a lone copy names the missing module"
assert_match "brew install jankesec/tap/macharden" "$LONE_OUT" "a lone copy explains how to install macharden"

# Piped into a shell there is no file to locate lib/ from. A decoy lib/ in the parent of the
# working directory must never be loaded.
DECOY_ROOT="${TEST_TMP_DIR}/decoy"
mkdir -p "${DECOY_ROOT}/lib" "${DECOY_ROOT}/work"
print -r -- 'touch "$MACHAR_DECOY_MARKER"' > "${DECOY_ROOT}/lib/i18n.sh"
PIPE_EC=0
PIPE_OUT=$(cd "${DECOY_ROOT}/work" && MACHAR_DECOY_MARKER="${DECOY_ROOT}/marker" zsh < "${PROJECT_ROOT}/bin/macharden" 2>&1) || PIPE_EC=$?
assert_eq "1" "$PIPE_EC" "bin/macharden piped into a shell exits 1"
assert_match "cannot run from standard input" "$PIPE_OUT" "piped execution explains why it stops"
assert_match "brew install jankesec/tap/macharden" "$PIPE_OUT" "piped execution lists the supported install methods"
if [[ -e "${DECOY_ROOT}/marker" ]]; then
    log_test "FAIL" "piped execution must not load code from the working directory's parent"
else
    log_test "PASS" "piped execution does not load code from the working directory's parent"
fi

# ==============================================================================
# Suite 20: python3 handling (MACHAR_NO_PYTHON=1 pretends python3 is not installed)
# ==============================================================================
echo "\n\033[1m[Suite 20] python3 handling\033[0m"

for NOPY_CASE in "html|-f html" "sarif|-f sarif" "diff|--diff ${TEST_TMP_DIR}/baseline-does-not-exist.json" "html-by-extension|-o ${TEST_TMP_DIR}/nopy.html"; do
    NOPY_NAME="${NOPY_CASE%%|*}"
    NOPY_ARGS="${NOPY_CASE#*|}"
    NOPY_EC=0
    NOPY_OUT=$(MACHAR_NO_PYTHON=1 "${PROJECT_ROOT}/bin/macharden" -c hardening -t HARD-01 --no-profile ${=NOPY_ARGS} 2>&1) || NOPY_EC=$?
    assert_eq "1" "$NOPY_EC" "without python3, ${NOPY_NAME} output exits 1"
    assert_match "python3 is required" "$NOPY_OUT" "without python3, ${NOPY_NAME} output explains what is missing"
done

NOPY_TERM_OUT=$(MACHAR_NO_PYTHON=1 "${PROJECT_ROOT}/bin/macharden" -c hardening -t HARD-01 --no-profile -q 2>&1) || true
assert_match "EXECUTIVE AUDIT SUMMARY" "$NOPY_TERM_OUT" "the terminal audit does not require python3"
assert_not_match "python3 is required" "$NOPY_TERM_OUT" "the terminal audit does not mention python3"

( MACHAR_NO_PYTHON=1; _have_python3 ); assert_eq "1" "$?" "_have_python3 honors MACHAR_NO_PYTHON=1"
( unset MACHAR_NO_PYTHON; _have_python3 ); assert_eq "0" "$?" "_have_python3 finds the python3 that runs this suite"

# The pure-zsh JSON fallback must produce valid JSON that round-trips awkward text
reset_engine
# (the text after "with literal" is backslash, u, 0, 0, a, 7: split in the source so that no editor
#  or tool mistakes it for a unicode escape)
NASTY_DETAILS=$'tab\there\nnew line and ESC\e[31m'' with literal \u00'a7
record_result "JSON-01" "hardening" 'Title with "quotes" and \backslash' "WARN" 5 "$NASTY_DETAILS" '[GUIDE] run: printf "a\tb"'
calculate_hardening_index
NASTY_JSON="${TEST_TMP_DIR}/nasty.json"
MACHAR_NO_PYTHON=1 report_json "$NASTY_JSON" >/dev/null 2>&1
python3 - "$NASTY_JSON" <<'PY'
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
check = doc["checks"][0]
assert check["id"] == "JSON-01", check["id"]
assert check["title"] == 'Title with "quotes" and \\backslash', check["title"]
assert check["details"] == "tab\there\nnew line and ESC\x1b[31m with literal \\u00a7", check["details"]
assert check["remediation"] == '[GUIDE] run: printf "a\\tb"', check["remediation"]
assert doc["summary"]["total_checks"] == 1, doc["summary"]
PY
assert_eq "0" "$?" "report_json without python3 writes valid JSON that round-trips awkward text"

CLI_NOPY_JSON="${TEST_TMP_DIR}/cli-nopy.json"
MACHAR_NO_PYTHON=1 "${PROJECT_ROOT}/bin/macharden" -c hardening -t HARD-01 --no-profile -f json -o "$CLI_NOPY_JSON" -q >/dev/null 2>&1 || true
python3 -m json.tool "$CLI_NOPY_JSON" >/dev/null 2>&1
assert_eq "0" "$?" "macharden -f json without python3 writes valid JSON"
reset_engine

# ==============================================================================
# Suite 21: Demo fixture (scripts/demo_fixture.sh) stays truthful and consistent
# ==============================================================================
echo "\n\033[1m[Suite 21] Demo fixture\033[0m"

FIXTURE="${PROJECT_ROOT}/scripts/demo_fixture.sh"

# Regression: a path that contains "report.html" used to be mistaken for a CLI flag, so the
# dashboard was never written and scripts/generate_demo_gif.py failed.
FX_HTML="${TEST_TMP_DIR}/demo_report.html"
"$FIXTURE" html "$FX_HTML" >/dev/null 2>&1 || true
assert_file_exists "$FX_HTML" "fixture writes the dashboard to a path that contains 'report.html'"

FX_CLI_DIR="${TEST_TMP_DIR}/fixture_cli"
mkdir -p "$FX_CLI_DIR"
FX_CLI_OUT=$(cd "$FX_CLI_DIR" && "$FIXTURE" -f html -o report.html 2>&1)
assert_file_exists "${FX_CLI_DIR}/report.html" "fixture -f html -o report.html writes the dashboard"
assert_match "Modern HTML report generated: report.html" "$FX_CLI_OUT" "fixture prints the message of the real HTML renderer"

FX_TERM=$("$FIXTURE" 2>&1)
assert_match "54 total" "$FX_TERM" "the terminal demo covers all 54 registered checks"
FX_ID_CHECK=$(print -r -- "$FX_TERM" | grep -oE '(HARD|NET|SEC|PERS)-[0-9]{2}' | sort -u | python3 -c '
import json, sys
ids = {line.strip() for line in sys.stdin if line.strip()}
mapped = set(json.load(open(sys.argv[1], encoding="utf-8"))["mappings"])
print("ok" if ids == mapped else "mismatch: %s" % sorted(ids ^ mapped))
' "${PROJECT_ROOT}/data/compliance_mappings.json")
assert_eq "ok" "$FX_ID_CHECK" "the terminal demo shows exactly the registered check IDs"
FX_SCORE=$(print -r -- "$FX_TERM" | sed -nE 's/.*Hardening Index: \[[^]]*\] +([0-9]+\.[0-9])%.*/\1/p' | head -1)
FX_HTML_SCORE=$(grep -oE '"hardening_index": [0-9.]+' "$FX_HTML" | head -1 | sed -E 's/.*: //')
assert_eq "$FX_SCORE" "$FX_HTML_SCORE" "terminal and dashboard show the same Hardening Index"
assert_eq "54" "$(grep -oE '"total_checks": [0-9]+' "$FX_HTML" | head -1 | sed -E 's/.*: //')" "the dashboard covers 54 checks"

FX_DIFF=$("$FIXTURE" --diff 2>&1)
assert_match "Current Scan:[[:space:]]+2026-09-15 14:00:00 UTC \(Host: demo-mac\)" "$FX_DIFF" "the drift demo uses the fixture's clock and host name"
assert_match "New Regressions : 4" "$FX_DIFF" "the drift demo reports four regressions"

# ==============================================================================
# Suite 22: Dashboard light theme and category cards stay readable
# ==============================================================================
echo "\n\033[1m[Suite 22] Dashboard theme and layout\033[0m"

reset_engine
record_result "LT-01" "hardening" "Light theme probe A" "PASS" 10 "ok" ""
record_result "LT-02" "hardening" "Light theme probe B" "WARN" 10 "needs review" ""
calculate_hardening_index
LT_HTML="${TEST_TMP_DIR}/light_theme.html"
report_html "$LT_HTML" >/dev/null 2>&1
LT_CONTENT=$(cat "$LT_HTML")
assert_match ':root\[data-theme="light"\] \.stat-box\.active' "$LT_CONTENT" "light theme restyles the active stat box"
assert_match ':root\[data-theme="light"\] \.cat-card-bar-track' "$LT_CONTENT" "light theme restyles the category bar track"
assert_match 'class="cat-card-score" style="color: var\(--text-title\)"' "$LT_CONTENT" "mid-range category scores follow the theme's title color"
assert_not_match 'class="cat-card-score" style="color: #e4e4e7' "$LT_CONTENT" "category scores never use a fixed light gray"
# Regression: the Turkish count badges (for example "0 başarısız") were wider than a quarter of a
# 1200 px window, so the fourth category card stuck out of the page. The badge row now wraps.
LT_COUNTS_RULE=$(print -r -- "$LT_CONTENT" | python3 -c 'import re, sys; m = re.search(r"\.cat-card-counts \{([^}]*)\}", sys.stdin.read()); print(m.group(1) if m else "")')
assert_match 'flex-wrap: wrap;' "$LT_COUNTS_RULE" "category count badges wrap instead of widening the grid"
# Regression: "Sistem Sıkılaştırma" and its score touched each other in the Turkish dashboard.
LT_TOP_RULE=$(print -r -- "$LT_CONTENT" | python3 -c 'import re, sys; m = re.search(r"\.cat-card-top \{([^}]*)\}", sys.stdin.read()); print(m.group(1) if m else "")')
assert_match 'gap: [0-9]+px;' "$LT_TOP_RULE" "a long category name keeps a gap to the category score"
reset_engine

# ==============================================================================
# Suite 23: docs/CHECKS.md is generated from the registry and the mapping data
# ==============================================================================
echo "\n\033[1m[Suite 23] Security checks reference\033[0m"

CHECKS_GEN="${PROJECT_ROOT}/scripts/generate_checks_doc.py"
assert_eq "54 21 12 11 10" "$(python3 "$CHECKS_GEN" --summary 2>&1)" "check counts: 54 in total (21 hardening, 12 network, 11 secrets, 10 persistence)"
CHECKS_EC=0
python3 "$CHECKS_GEN" --check >/dev/null 2>&1 || CHECKS_EC=$?
assert_eq "0" "$CHECKS_EC" "docs/CHECKS.md is up to date (run 'make docs' to refresh it)"
assert_eq "54" "$(grep -c '^| <code>' "${PROJECT_ROOT}/docs/CHECKS.md" 2>/dev/null)" "docs/CHECKS.md lists 54 checks"

# ==============================================================================
# Suite 24: Evidence contract in the engine
# ==============================================================================
echo "\n\033[1m[Suite 24] Evidence contract (engine)\033[0m"

assert_eq "/etc/ssh/sshd_config" "$(unset MACHAR_FS_ROOT; machar_path /etc/ssh/sshd_config)" "machar_path leaves a path alone in production"
assert_eq "/tmp/root/etc/ssh/sshd_config" "$(MACHAR_FS_ROOT=/tmp/root machar_path /etc/ssh/sshd_config)" "machar_path prefixes the test root"

# A check that records nothing has observed nothing; the engine must not turn that into a pass.
reset_engine
MACHAR_FILTER_CHECK_IDS=()   # reset_engine keeps the --check filter that earlier suites set
audit_zz_silent() { return 0; }
register_check "ZZ-90" "hardening" "Silent check" 5 audit_zz_silent
MACHAR_FORMAT=json MACHAR_QUIET=1 run_audit all >/dev/null 2>&1
assert_eq "WARN" "${RES_STATUSES[1]:-}" "a check that reports no result is WARN, never PASS"
assert_match "did not report a result" "${RES_DETAILS[1]:-}" "the engine explains that the check reported nothing"
unset -f audit_zz_silent
reset_engine


# ==============================================================================
# Suite 25: Control catalog, --explain and the NIST mSCP crosswalk
# ==============================================================================
echo "\n\033[1m[Suite 25] Control catalog, --explain and the mSCP crosswalk\033[0m"

CROSSWALK_FILE="${PROJECT_ROOT}/data/mscp_crosswalk.json"
assert_file_exists "$CROSSWALK_FILE" "data/mscp_crosswalk.json exists"

if python3 - "${PROJECT_ROOT}/data/compliance_mappings.json" "$CROSSWALK_FILE" <<'PY' 2>/dev/null
import json, sys
mapping = json.load(open(sys.argv[1], encoding="utf-8"))["mappings"]
doc = json.load(open(sys.argv[2], encoding="utf-8"))
xw = doc["mappings"]
assert set(xw) == set(mapping), "crosswalk and compliance mappings must list the same checks"
assert len(xw) == 54
index = doc["rule_index"]
assert index and all(v.get("title") and v.get("path") for v in index.values())
assert all(v["path"].startswith("rules/") and v["path"].endswith(".yaml") for v in index.values())
seen = set()
for cid, entry in xw.items():
    assert isinstance(entry.get("direct"), list) and isinstance(entry.get("related"), list), cid
    assert not (set(entry["direct"]) & set(entry["related"])), cid
    for rule in entry["direct"] + entry["related"]:
        assert rule in index, (cid, rule)
    seen.update(entry["direct"] + entry["related"])
assert seen == set(index), "every indexed rule is used by a check"
src = doc["metadata"]["source"]
assert len(src["revision"]) == 40 and src["repository"].endswith("macos_security")
assert src["url_template"].startswith(src["repository"] + "/blob/" + src["revision"])
direct_checks = sum(1 for v in xw.values() if v["direct"])
assert direct_checks == 26, direct_checks
# The mapping references bundled in the compliance data point at the same pinned rules.
for cid, entry in xw.items():
    refs = [r for r in mapping[cid]["references"] if r.get("type") == "mscp"]
    direct_urls = set()
    for r in refs:
        assert src["revision"] in r["url"], (cid, r["url"])
        direct_urls.add(r["url"])
    for rule in entry["direct"] + entry["related"]:
        url = src["url_template"].format(path=index[rule]["path"])
        assert url in direct_urls, (cid, rule)
PY
then
    log_test "PASS" "mSCP crosswalk is complete, pinned and consistent with the compliance references"
else
    log_test "FAIL" "mSCP crosswalk is complete, pinned and consistent with the compliance references"
fi

CATALOG_OUT=$("${PROJECT_ROOT}/bin/macharden" --no-profile --list-checks 2>&1)
assert_match "macharden control catalog" "$CATALOG_OUT" "--list-checks prints the control catalog"
assert_match "HARD-01" "$CATALOG_OUT" "catalog lists the hardening checks"
assert_match "os_sip_enable" "$CATALOG_OUT" "catalog shows the direct mSCP rule"
assert_match "54 check" "$CATALOG_OUT" "catalog reports the registry size"
CATALOG_IDS=$(print -r -- "$CATALOG_OUT" | grep -oE '(HARD|NET|SEC|PERS)-[0-9]{2}' | sort -u | wc -l | tr -d ' ')
assert_eq "54" "$CATALOG_IDS" "catalog lists all 54 check IDs exactly once"

CATALOG_NET=$("${PROJECT_ROOT}/bin/macharden" --no-profile --list-checks -c network 2>&1)
assert_match "NET-01" "$CATALOG_NET" "catalog honors the category filter"
assert_not_match "HARD-01" "$CATALOG_NET" "category-filtered catalog leaves other domains out"

CATALOG_CWD_OUT=$(cd "$TEST_TMP_DIR" && "${PROJECT_ROOT}/bin/macharden" --no-profile --list-checks 2>&1)
assert_match "macharden control catalog" "$CATALOG_CWD_OUT" "catalog works from a directory outside the checkout"

EXPLAIN_OUT=$("${PROJECT_ROOT}/bin/macharden" --no-profile --explain HARD-02 2>&1) || true
assert_match "HARD-02 / " "$EXPLAIN_OUT" "--explain prints the check heading"
assert_match "Severity" "$EXPLAIN_OUT" "--explain shows severity and weight"
assert_match "mSCP crosswalk" "$EXPLAIN_OUT" "--explain shows the mSCP crosswalk section"
assert_match "system_settings_filevault_enforce" "$EXPLAIN_OUT" "--explain names the direct mSCP rule"
assert_match "Result[[:space:]]*:" "$EXPLAIN_OUT" "--explain includes the recorded result"
assert_match "Evidence[[:space:]]*:" "$EXPLAIN_OUT" "--explain includes the detector evidence"
assert_match "usnistgov/macos_security/blob/" "$EXPLAIN_OUT" "--explain links the pinned mSCP rule"
assert_eq "1" "$(print -r -- "$EXPLAIN_OUT" | grep -c '^  Result')" "--explain audits only the requested check"

EXPLAIN_LOWER=$("${PROJECT_ROOT}/bin/macharden" --no-profile --explain hard-02 2>&1) || true
assert_match "HARD-02 / " "$EXPLAIN_LOWER" "--explain accepts a lower-case check ID"

EXPLAIN_BAD_EC=0
EXPLAIN_BAD=$("${PROJECT_ROOT}/bin/macharden" --no-profile --explain NOPE 2>&1) || EXPLAIN_BAD_EC=$?
assert_eq "1" "$EXPLAIN_BAD_EC" "--explain rejects an unknown check ID"
assert_match "unknown check ID 'NOPE'" "$EXPLAIN_BAD" "--explain names the unknown check ID"

EXPLAIN_CONFLICT_EC=0
EXPLAIN_CONFLICT=$("${PROJECT_ROOT}/bin/macharden" --no-profile --explain HARD-02 -f json 2>&1) || EXPLAIN_CONFLICT_EC=$?
assert_eq "1" "$EXPLAIN_CONFLICT_EC" "--explain rejects a conflicting report format"
assert_match "do not combine" "$EXPLAIN_CONFLICT" "--explain explains the conflicting option"

# JSON reports now carry severity and the mSCP crosswalk, also when run outside the checkout.
reset_engine
record_result "HARD-01" "hardening" "System Integrity Protection (SIP)" "PASS" 10 "SIP enabled" ""
record_result "HARD-16" "hardening" "Diagnostic & Telemetry Reporting" "FAIL" 4 "telemetry on" ""
record_result "ZZ-01" "hardening" "Synthetic check" "WARN" 7 "not mapped" ""
calculate_hardening_index
SEV_JSON="${TEST_TMP_DIR}/severity.json"
report_json "$SEV_JSON" >/dev/null 2>&1
if python3 - "$SEV_JSON" <<'PY' 2>/dev/null
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
by_id = {c["id"]: c for c in doc["checks"]}
assert by_id["HARD-01"]["severity"] == "CRITICAL"
assert by_id["HARD-16"]["severity"] == "LOW"
assert by_id["ZZ-01"]["severity"] == "HIGH"
assert "os_sip_enable" in by_id["HARD-01"]["mscp"]["direct"]
assert by_id["ZZ-01"]["mscp"] == {"direct": [], "related": []}
assert any(r.get("type") == "mscp" for r in by_id["HARD-01"]["references"])
PY
then
    log_test "PASS" "JSON report carries severity and per-check mSCP rules"
else
    log_test "FAIL" "JSON report carries severity and per-check mSCP rules"
fi

SEV_FALLBACK="${TEST_TMP_DIR}/severity-fallback.json"
MACHAR_NO_PYTHON=1 report_json "$SEV_FALLBACK" >/dev/null 2>&1
if python3 - "$SEV_FALLBACK" <<'PY' 2>/dev/null
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
by_id = {c["id"]: c for c in doc["checks"]}
assert by_id["HARD-01"]["severity"] == "CRITICAL", by_id["HARD-01"]
assert by_id["ZZ-01"]["severity"] == "HIGH"
PY
then
    log_test "PASS" "the no-python JSON fallback also writes severity"
else
    log_test "FAIL" "the no-python JSON fallback also writes severity"
fi

CWD_JSON="${TEST_TMP_DIR}/cwd.json"
( cd "$TEST_TMP_DIR" && MACHAR_NO_COLOR=1 "${PROJECT_ROOT}/bin/macharden" --no-profile -c network -t NET-01 -f json -q -o "$CWD_JSON" ) >/dev/null 2>&1 || true
if python3 - "$CWD_JSON" <<'PY' 2>/dev/null
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
check = doc["checks"][0]
assert check["id"] == "NET-01"
assert check["references"], "references were lost outside the checkout working directory"
assert any(r.get("type") == "mscp" for r in check["references"]), "mSCP reference missing"
assert check["mscp"]["direct"] == ["system_settings_firewall_enable"], check["mscp"]
PY
then
    log_test "PASS" "JSON mappings resolve when macharden runs outside the checkout directory"
else
    log_test "FAIL" "JSON mappings resolve when macharden runs outside the checkout directory"
fi
reset_engine


# ==============================================================================
# Suite 26: mSCP baseline scoping
# ==============================================================================
echo "\n\033[1m[Suite 26] mSCP baseline scoping\033[0m"

MSCP_BASELINE_FIXTURE="${TEST_TMP_DIR}/mscp-baseline.yaml"
cat > "$MSCP_BASELINE_FIXTURE" <<'YAML'
---
title: 'Unit test baseline'
platform:
  os: macOS
  version: 27.0
profile:
  - section: Auditing
    rules:
      - os_sip_enable
      - audit_auditd_enabled
      - system_settings_firewall_enable
      - os_anti_virus_installed
      - os_airdrop_disable
  - section: Operating System
    rules:
      - os_gatekeeper_enable
      - os_network_known_only
YAML

MSCP_JSON="${TEST_TMP_DIR}/mscp-baseline.json"
MSCP_ERR="${TEST_TMP_DIR}/mscp-baseline.err"
MSCP_EC=0
"${PROJECT_ROOT}/bin/macharden" --no-profile --mscp-baseline "$MSCP_BASELINE_FIXTURE" \
    -f json -q --no-color -o "$MSCP_JSON" >/dev/null 2>"$MSCP_ERR" || MSCP_EC=$?
# Findings (exit 1) are normal on a Linux runner running mocked macOS checks;
# the scan itself must complete and must not return an unrelated status.
if (( MSCP_EC == 0 || MSCP_EC == 1 )); then
    log_test "PASS" "mSCP baseline scan completes with exit status 0 or 1"
else
    log_test "FAIL" "mSCP baseline scan completes with exit status 0 or 1" "unexpected exit code: $MSCP_EC"
fi

if python3 - "$MSCP_JSON" <<'PY' 2>/dev/null
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
ids = sorted(c["id"] for c in doc["checks"])
assert ids == ["HARD-01", "HARD-03", "HARD-17", "HARD-18", "NET-01", "NET-07", "NET-12"], ids
assert doc["summary"]["total_checks"] == 7, doc["summary"]
b = doc["mscp_baseline"]
assert b["title"] == "Unit test baseline", b
assert b["rules_total"] == 7 and b["rules_direct"] == 5, b
assert b["rules_related_only"] == 1 and b["rules_uncovered"] == 1, b
assert sorted(b["selected_check_ids"]) == ids, b
PY
then
    log_test "PASS" "mSCP baseline scopes checks and records coverage in the JSON report"
else
    log_test "FAIL" "mSCP baseline scopes checks and records coverage in the JSON report"
fi

MSCP_ERR_TEXT=$(cat "$MSCP_ERR")
assert_match "mSCP baseline : Unit test baseline" "$MSCP_ERR_TEXT" "baseline title is reported on stderr"
assert_match "7 total \\| 5 direct coverage \\| 1 related only \\| 1 uncovered" "$MSCP_ERR_TEXT" "baseline coverage counts are reported"
assert_match "advisory crosswalk, not an mSCP compliance assessment" "$MSCP_ERR_TEXT" "baseline coverage states its limits"

MSCP_BAD_EC=0
MSCP_BAD_OUT=$("${PROJECT_ROOT}/bin/macharden" --no-profile --mscp-baseline "${TEST_TMP_DIR}/does-not-exist.yaml" -q 2>&1) || MSCP_BAD_EC=$?
assert_eq "1" "$MSCP_BAD_EC" "an unreadable mSCP baseline fails with exit 1"
assert_match "not readable" "$MSCP_BAD_OUT" "an unreadable mSCP baseline explains the failure"

MSCP_EMPTY="${TEST_TMP_DIR}/mscp-empty.yaml"
printf 'title: Empty\nprofile:\n  - section: X\n    rules: []\n' > "$MSCP_EMPTY"
MSCP_EMPTY_EC=0
MSCP_EMPTY_OUT=$("${PROJECT_ROOT}/bin/macharden" --no-profile --mscp-baseline "$MSCP_EMPTY" -q 2>&1) || MSCP_EMPTY_EC=$?
assert_eq "1" "$MSCP_EMPTY_EC" "an mSCP baseline without rule IDs fails with exit 1"
assert_match "no mSCP rule IDs found" "$MSCP_EMPTY_OUT" "an empty mSCP baseline is diagnosed"

MSCP_NOMATCH="${TEST_TMP_DIR}/mscp-nomatch.yaml"
printf 'title: No match\nprofile:\n  - section: X\n    rules:\n      - os_anti_virus_installed\n' > "$MSCP_NOMATCH"
MSCP_NOMATCH_EC=0
MSCP_NOMATCH_OUT=$("${PROJECT_ROOT}/bin/macharden" --no-profile --mscp-baseline "$MSCP_NOMATCH" -q 2>&1) || MSCP_NOMATCH_EC=$?
assert_eq "1" "$MSCP_NOMATCH_EC" "a baseline with no mapped check fails with exit 1"
assert_match "none of the 1 mSCP rules" "$MSCP_NOMATCH_OUT" "an unmatched baseline is diagnosed"

MSCP_SCOPE_JSON="${TEST_TMP_DIR}/mscp-scope.json"
MSCP_SCOPE_ERR="${TEST_TMP_DIR}/mscp-scope.err"
MSCP_SCOPE_EC=0
"${PROJECT_ROOT}/bin/macharden" --no-profile --mscp-baseline "$MSCP_BASELINE_FIXTURE" -c network \
    -f json -q > /dev/null 2>"$MSCP_SCOPE_ERR" -o "$MSCP_SCOPE_JSON" || MSCP_SCOPE_EC=$?
assert_match "Scope         : 7 macharden check" "$(cat "$MSCP_SCOPE_ERR")" "baseline coverage is independent of the category filter"
if python3 - "$MSCP_SCOPE_JSON" <<'PY' 2>/dev/null
import json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
ids = sorted(c["id"] for c in doc["checks"])
assert ids == ["NET-01", "NET-07", "NET-12"], ids
assert doc["summary"]["total_checks"] == 3, doc["summary"]
PY
then
    log_test "PASS" "category and mSCP baseline filters combine"
else
    log_test "FAIL" "category and mSCP baseline filters combine"
fi

# The plain list command still lists every check, not only a baseline scope.
assert_match "54 check" "$("${PROJECT_ROOT}/bin/macharden" --no-profile --list-checks 2>&1)" "baseline scoping does not change the catalog"
reset_engine

# ==============================================================================
# Final Test Summary
# ==============================================================================
echo ""
echo "\033[1m======================================================================\033[0m"
printf "\033[1mTest Results:\033[0m Total: %d | \033[92mPassed: %d\033[0m | \033[91mFailed: %d\033[0m\n" \
    "$TOTAL_TESTS" "$PASSED_TESTS" "$FAILED_TESTS"
echo "\033[1m======================================================================\033[0m"

if (( FAILED_TESTS > 0 )); then
    echo "\033[91m✖ Some unit tests failed!\033[0m"
    exit 1
else
    echo "\033[92m✔ All unit tests passed successfully!\033[0m"
    exit 0
fi
