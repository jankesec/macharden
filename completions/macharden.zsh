#compdef macharden

# ==============================================================================
# macharden - Zsh Completion Script
# Native completion definition for macOS Security Hardening & Audit Scanner
# ==============================================================================

_macharden() {
    local context state state_descr line
    typeset -A opt_args

    local -a categories
    categories=(
        'hardening:Audit system settings, Gatekeeper, SIP, FileVault, and auto updates'
        'network:Audit application firewall, stealth mode, open ports, and sharing'
        'secrets:Audit unencrypted private keys, cloud tokens, history, and dotfiles'
        'persistence:Audit LaunchDaemons, LaunchAgents, cron jobs, and login items'
        'all:Execute all security audit checks across every domain'
    )

    local -a formats
    formats=(
        'term:Colorized human-readable terminal output'
        'json:Machine-readable structured JSON format'
        'markdown:GitHub-flavored Markdown report'
        'html:Interactive responsive HTML report with score dashboard'
        'sarif:OASIS SARIF v2.1.0 JSON format for CI/CD and security scanners'
    )

    local -a compliance_frameworks
    compliance_frameworks=(
        'cis:Center for Internet Security Apple macOS Benchmark'
        'nist:NIST SP 800-53 / NIST Cybersecurity Framework (CSF)'
        'mitre:MITRE ATT&CK Enterprise Matrix for macOS'
        'all:Combined CIS, NIST, and MITRE compliance overview'
    )

    local -a check_ids
    check_ids=(HARD-01 HARD-02 HARD-03 HARD-04 HARD-05 HARD-06 HARD-07 HARD-08 HARD-09 HARD-10 HARD-11
        HARD-12 HARD-13 HARD-14 HARD-15 HARD-16 HARD-17 HARD-18 HARD-19 HARD-20 HARD-21
        NET-01 NET-02 NET-03 NET-04 NET-05 NET-06 NET-07 NET-08 NET-09 NET-10 NET-11 NET-12
        SEC-01 SEC-02 SEC-03 SEC-04 SEC-05 SEC-06 SEC-07 SEC-08 SEC-09 SEC-10 SEC-11
        PERS-01 PERS-02 PERS-03 PERS-04 PERS-05 PERS-06 PERS-07 PERS-08 PERS-09 PERS-10)

    local -a daemon_schedules
    daemon_schedules=(
        'daily:Run background scan every 24 hours (86,400s)'
        'weekly:Run background scan every 7 days (default)'
        'monthly:Run background scan every 30 days'
        'hourly:Run background scan every hour (3,600s)'
        'on-login:Run background scan when user logs in (RunAtLoad)'
    )

    _arguments -s -S \
        '(-h --help)'{-h,--help}'[Display help message and exit]' \
        '(-v --version)'{-v,--version}'[Print version information and exit]' \
        '(-c --category)'{-c,--category}'[Run specific category of audit checks]:category:->categories' \
        '(-t --check)'{-t,--check}'[Target specific check IDs only (comma-separated, e.g. HARD-18,HARD-20)]:check id:->checkids' \
        '(-f --format)'{-f,--format}'[Output report format]:format:->formats' \
        '(-l --lang)'{-l,--lang}'[Report and CLI interface language (en, tr)]:language:(en tr)' \
        '(-o --output)'{-o,--output}'[Save audit report to specified file path]:output file:_files' \
        '(-q --quiet)'{-q,--quiet}'[Minimal output, print only final executive summary]' \
        '--diff[Compare current audit against baseline JSON report]:baseline report:_files -g "*.json"' \
        '--fail-on-regression[Exit with code 2 if any security regressions are detected relative to baseline]' \
        '--fail-on-warn[Exit with code 1 if any warnings are detected]' \
        '--min-score[Exit with code 1 if Hardening Index is below threshold]:score threshold:' \
        '--fix[Interactively prompt and apply remediation fixes for failed checks]' \
        '--dry-run[Preview remediation actions without applying changes]' \
        '--undo[Undo the most recent remediation session from backup]' \
        '--generate-fix[Generate automated remediation shell script without applying]::remediation script output:_files -g "*.sh"' \
        '--no-color[Disable ANSI terminal color output]' \
        '--compliance[Filter or map audit checks against security compliance frameworks]:compliance framework:->compliance' \
        '--list-checks[List the check catalog with CIS, NIST, MITRE and mSCP mappings]' \
        '--explain[Audit one check and print its mappings, evidence and references]:check id:->checkids' \
        '--mscp-baseline[Scope the audit to an NIST mSCP baseline YAML]:baseline file:_files -g "*.yaml"' \
        '--daemon-install[Install and schedule background scan LaunchAgent]::schedule:->schedules' \
        '--daemon-uninstall[Unload and remove background scan LaunchAgent]' \
        '--daemon-status[Display background scan agent status and execution history]' \
        '--alert[Trigger native macOS notification if critical vulnerabilities or leaks found]' \
        '*--skip-test[Skip one or more check IDs]:check id:' \
        '--profile[Load skip-test lines from a profile file]:profile file:_files' \
        '--no-profile[Do not auto-load ~/.macharden/profile or macharden.prf]' \
        && return 0

    case $state in
        categories)
            _describe -t categories 'audit category' categories
            ;;
        formats)
            _describe -t formats 'report format' formats
            ;;
        compliance)
            _describe -t compliance 'compliance framework' compliance_frameworks
            ;;
        checkids)
            _describe -t checks 'check id' check_ids
            ;;
        schedules)
            _describe -t schedules 'daemon schedule' daemon_schedules
            ;;
    esac
}

# Support autoloading via compinit as well as direct sourcing
if [[ -o kshautoload ]]; then
    _macharden "$@"
elif [[ "$funcstack[1]" = "_macharden" ]] || [[ "$0" = "_macharden" ]]; then
    _macharden "$@"
else
    compdef _macharden macharden 2>/dev/null || true
fi
