#!/usr/bin/env bash
# ==========================================================================
# MARLIN V2 — Humanize & Validate Free-Text Fields
# ==========================================================================
# Validates reflection text, feedback answers, or any free-form content
# through the prompt_validator to catch AI-sounding patterns.
#
# Usage:
#   bash scripts/humanize_check.sh --file path/to/file.txt
#   bash scripts/humanize_check.sh --text "your reflection text here"
#   bash scripts/humanize_check.sh --feedback path/to/FEEDBACK_ANSWERS.md
#
# The --feedback mode extracts each Q answer and validates individually,
# reporting which fields trigger AI-detection warnings.
# ==========================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

VALIDATOR="$SCRIPT_DIR/prompt_validator.py"

if [[ ! -f "$VALIDATOR" ]]; then
    fail "prompt_validator.py not found at $VALIDATOR"
    exit 1
fi

usage() {
    echo "Usage:"
    echo "  $(basename "$0") --file <path>       Validate a plain text file"
    echo "  $(basename "$0") --text <string>      Validate inline text"
    echo "  $(basename "$0") --feedback <path>    Validate each field in a FEEDBACK_ANSWERS md"
    exit 1
}

validate_text() {
    local label="$1"
    local text="$2"
    local tmpfile
    tmpfile=$(mktemp /tmp/humanize_XXXXXX.txt)
    echo "$text" > "$tmpfile"

    local output
    output=$(python3 "$VALIDATOR" --file "$tmpfile" 2>&1)
    local rc=$?
    rm -f "$tmpfile"

    local score
    score=$(echo "$output" | grep -oP 'AI Score\s*:\s*\K\d+' || echo "0")
    local status
    status=$(echo "$output" | grep -oP 'Status\s*:\s*\K\w+' || echo "UNKNOWN")
    local word_count
    word_count=$(echo "$text" | wc -w | tr -d ' ')

    if [[ "$status" == "PASS" ]]; then
        ok "$label (${word_count}w, AI=${score}/100): PASS"
    else
        warn "$label (${word_count}w, AI=${score}/100): $status"
        echo "$output" | grep -E '\[WARNING\]|\[FAIL\]' | while read -r line; do
            echo "      $line"
        done
    fi
    return $rc
}

validate_file() {
    local filepath="$1"
    if [[ ! -f "$filepath" ]]; then
        fail "File not found: $filepath"
        exit 1
    fi
    echo ""
    echo -e "${BOLD}${CYAN}  Validating: $(basename "$filepath")${NC}"
    divider
    local text
    text=$(cat "$filepath")
    validate_text "$(basename "$filepath")" "$text"
}

validate_feedback() {
    local filepath="$1"
    if [[ ! -f "$filepath" ]]; then
        fail "File not found: $filepath"
        exit 1
    fi

    echo ""
    echo -e "${BOLD}${CYAN}  Validating feedback fields: $(basename "$filepath")${NC}"
    divider

    local current_label=""
    local current_text=""
    local pass_count=0
    local warn_count=0
    local total=0

    while IFS= read -r line; do
        if [[ "$line" =~ ^##\ Q[0-9]+: ]]; then
            if [[ -n "$current_label" && -n "$current_text" ]]; then
                total=$((total + 1))
                if validate_text "$current_label" "$current_text"; then
                    pass_count=$((pass_count + 1))
                else
                    warn_count=$((warn_count + 1))
                fi
            fi
            current_label=$(echo "$line" | sed 's/^## //')
            current_text=""
        elif [[ "$line" =~ ^## ]]; then
            continue
        elif [[ "$line" == "---" ]]; then
            continue
        elif [[ "$line" =~ ^# ]]; then
            continue
        else
            current_text+="$line "
        fi
    done < "$filepath"

    if [[ -n "$current_label" && -n "$current_text" ]]; then
        total=$((total + 1))
        if validate_text "$current_label" "$current_text"; then
            pass_count=$((pass_count + 1))
        else
            warn_count=$((warn_count + 1))
        fi
    fi

    echo ""
    divider
    if [[ $warn_count -eq 0 ]]; then
        ok "All $total fields pass humanization check"
    else
        warn "$warn_count/$total fields have warnings"
    fi
}

case "${1:-}" in
    --file)
        [[ -z "${2:-}" ]] && usage
        validate_file "$2"
        ;;
    --text)
        [[ -z "${2:-}" ]] && usage
        echo ""
        echo -e "${BOLD}${CYAN}  Validating inline text${NC}"
        divider
        validate_text "inline" "$2"
        ;;
    --feedback)
        [[ -z "${2:-}" ]] && usage
        validate_feedback "$2"
        ;;
    *)
        usage
        ;;
esac
