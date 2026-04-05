#!/bin/bash
# ==========================================================================
# MARLIN V2 — Post-Model-Run Review & Diff Extraction (WSL)
# ==========================================================================
# Non-interactive. Detects HFI completion, extracts A/B diffs, writes files.
#
# Required env vars:
#   REPO_DIR    — path to the git repo where HFI ran
#   OUTPUT_DIR  — path to task folder (diffs written here)
#   TURN_NUM    — current turn number (1, 2, 3)
#
# Optional:
#   POLL_TIMEOUT    — seconds to wait for completion (default: 1800 = 30 min)
#   POLL_INTERVAL   — seconds between polls (default: 5)
#   NO_POLL         — set "true" to skip polling and extract immediately
#
# Output: JSON status on last line of stdout
# ==========================================================================
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

for var in REPO_DIR OUTPUT_DIR TURN_NUM; do
    if [[ -z "${!var:-}" ]]; then
        fail "Required env var $var is not set."
        echo '{"status":"error","message":"Missing required env var: '"$var"'"}'
        exit 1
    fi
done

POLL_TIMEOUT="${POLL_TIMEOUT:-1800}"
POLL_INTERVAL="${POLL_INTERVAL:-5}"
REPO_BASENAME="$(basename "$REPO_DIR")"

echo ""
echo -e "${BOLD}${CYAN}"
echo "  ┌─────────────────────────────────────────────┐"
echo "  │   MARLIN V2 — POST-RUN REVIEW (WSL)         │"
echo "  └─────────────────────────────────────────────┘"
echo -e "${NC}"
echo -e "  ${DIM}Repo: $REPO_DIR${NC}"
echo -e "  ${DIM}Turn: $TURN_NUM${NC}"
echo ""

# ==========================================================================
# Detect Model Completion
# ==========================================================================
echo -e "${BOLD}${CYAN}  ── Detecting Model Completion ──${NC}"
echo ""

find_hfi_session_dir() {
    for tmp_base in /tmp/claude-hfi; do
        if [[ -d "$tmp_base" ]]; then
            for session_dir in "$tmp_base"/*/; do
                if [[ -f "${session_dir}result-0-A.json" || -f "${session_dir}result-0-B.json" ]]; then
                    echo "${session_dir%/}"; return 0
                fi
            done
            for session_dir in "$tmp_base"/*/; do
                [[ -d "$session_dir" ]] && { echo "${session_dir%/}"; return 0; }
            done
        fi
    done
    return 1
}

HFI_SESSION_DIR=""
POLL_COUNT=0

if [[ "${NO_POLL:-false}" != "true" ]]; then
    while true; do
        HFI_SESSION_DIR=$(find_hfi_session_dir 2>/dev/null || true)
        RESULT_A=false; RESULT_B=false
        if [[ -n "$HFI_SESSION_DIR" ]]; then
            [[ -f "$HFI_SESSION_DIR/result-0-A.json" ]] && RESULT_A=true
            [[ -f "$HFI_SESSION_DIR/result-0-B.json" ]] && RESULT_B=true
        fi

        [[ "$RESULT_A" == true && "$RESULT_B" == true ]] && { ok "Both trajectories completed!"; break; }

        local_elapsed=$((POLL_COUNT * POLL_INTERVAL))
        [[ $local_elapsed -ge $POLL_TIMEOUT ]] && { warn "Timeout after ${POLL_TIMEOUT}s. Proceeding with available data."; break; }

        printf "\r  ${DIM}[%03d] Waiting... (A:%s B:%s)${NC}  " "$POLL_COUNT" \
            "$([[ $RESULT_A == true ]] && echo done || echo running)" \
            "$([[ $RESULT_B == true ]] && echo done || echo running)"
        POLL_COUNT=$((POLL_COUNT + 1))
        sleep "$POLL_INTERVAL"
    done
    echo ""
else
    HFI_SESSION_DIR=$(find_hfi_session_dir 2>/dev/null || true)
    info "Polling skipped (NO_POLL=true). Session: ${HFI_SESSION_DIR:-not found}"
fi

# ==========================================================================
# Extract Diffs
# ==========================================================================
echo -e "${BOLD}${CYAN}  ── Extracting Diffs ──${NC}"
echo ""

cd "$REPO_DIR"
WORKTREE_A=""; WORKTREE_B=""

# Method 1: git worktree list
while IFS= read -r wt_line; do
    wt_path=$(echo "$wt_line" | awk '{print $1}')
    [[ "$wt_path" == *"/A" ]] && WORKTREE_A="$wt_path"
    [[ "$wt_path" == *"/B" ]] && WORKTREE_B="$wt_path"
done < <(git worktree list 2>/dev/null)

# Method 2: fallback to cache dirs
[[ -z "$WORKTREE_A" ]] && for c in "$HOME/.cache/claude-hfi/$REPO_BASENAME/A" "$HOME/.cache/claude-hfi/"*"$REPO_BASENAME"*/A; do
    [[ -d "$c" ]] && { WORKTREE_A="$c"; break; }
done
[[ -z "$WORKTREE_B" ]] && for c in "$HOME/.cache/claude-hfi/$REPO_BASENAME/B" "$HOME/.cache/claude-hfi/"*"$REPO_BASENAME"*/B; do
    [[ -d "$c" ]] && { WORKTREE_B="$c"; break; }
done

# Method 3: search /tmp/claude-hfi session for worktrees
if [[ -z "$WORKTREE_A" && -n "$HFI_SESSION_DIR" ]]; then
    for d in "$HFI_SESSION_DIR"/*/A "$HFI_SESSION_DIR"/A; do
        [[ -d "$d/.git" || -f "$d/.git" ]] && { WORKTREE_A="$d"; break; }
    done
fi
if [[ -z "$WORKTREE_B" && -n "$HFI_SESSION_DIR" ]]; then
    for d in "$HFI_SESSION_DIR"/*/B "$HFI_SESSION_DIR"/B; do
        [[ -d "$d/.git" || -f "$d/.git" ]] && { WORKTREE_B="$d"; break; }
    done
fi

DIFF_A=""; DIFF_B=""
STAT_A=""; STAT_B=""
DIFF_A_LINES=0; DIFF_B_LINES=0

[[ -n "$WORKTREE_A" && -d "$WORKTREE_A" ]] && {
    STAT_A=$(cd "$WORKTREE_A" && git diff --stat HEAD~1..HEAD 2>/dev/null || git diff --stat 2>/dev/null || echo "(no stat)")
    DIFF_A=$(cd "$WORKTREE_A" && git diff HEAD~1..HEAD 2>/dev/null || git diff 2>/dev/null || echo "(no diff)")
    DIFF_A_LINES=$(echo "$DIFF_A" | wc -l | tr -d ' ')
    ok "Trajectory A diff: $DIFF_A_LINES lines (worktree: $WORKTREE_A)"
} || warn "Trajectory A worktree not found."

[[ -n "$WORKTREE_B" && -d "$WORKTREE_B" ]] && {
    STAT_B=$(cd "$WORKTREE_B" && git diff --stat HEAD~1..HEAD 2>/dev/null || git diff --stat 2>/dev/null || echo "(no stat)")
    DIFF_B=$(cd "$WORKTREE_B" && git diff HEAD~1..HEAD 2>/dev/null || git diff 2>/dev/null || echo "(no diff)")
    DIFF_B_LINES=$(echo "$DIFF_B" | wc -l | tr -d ' ')
    ok "Trajectory B diff: $DIFF_B_LINES lines (worktree: $WORKTREE_B)"
} || warn "Trajectory B worktree not found."

echo ""

# ==========================================================================
# Write Diffs to File
# ==========================================================================
DIFF_FILE="$OUTPUT_DIR/turn${TURN_NUM}_diffs.txt"
{
    echo "========== TRAJECTORY A: diff stat =========="
    echo "$STAT_A"
    echo ""
    echo "========== TRAJECTORY A: full diff =========="
    echo "$DIFF_A"
    echo ""
    echo "=========================================="
    echo ""
    echo "========== TRAJECTORY B: diff stat =========="
    echo "$STAT_B"
    echo ""
    echo "========== TRAJECTORY B: full diff =========="
    echo "$DIFF_B"
} > "$DIFF_FILE"
ok "Diffs written to: $DIFF_FILE"

# ==========================================================================
# Write Review Data JSON (for bridge/evaluation)
# ==========================================================================
REVIEW_DATA_FILE="$OUTPUT_DIR/review_data_turn${TURN_NUM}.json"
python3 - "$DIFF_FILE" "$REVIEW_DATA_FILE" "$REPO_DIR" "$REPO_BASENAME" "$TURN_NUM" \
    "${WORKTREE_A:-}" "${WORKTREE_B:-}" "${HFI_SESSION_DIR:-}" << 'PYEOF'
import json, sys, os
from datetime import datetime, timezone

diff_file = sys.argv[1]
out_file = sys.argv[2]
repo_dir = sys.argv[3]
repo_name = sys.argv[4]
turn_num = sys.argv[5]
wt_a = sys.argv[6]
wt_b = sys.argv[7]
session_dir = sys.argv[8]

def read_file(path):
    try:
        with open(path) as f: return f.read()
    except: return ""

review_data = {
    "timestamp": datetime.now(timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ'),
    "repo_dir": repo_dir,
    "repo_name": repo_name,
    "platform": "wsl",
    "turn": int(turn_num),
    "worktree_a": wt_a,
    "worktree_b": wt_b,
    "session_dir": session_dir,
    "diff_file": diff_file,
    "feedback_fields": [
        "expected_model_response",
        "model_a_strengths", "model_a_weaknesses",
        "model_b_strengths", "model_b_weaknesses",
        "correctness", "mergeability", "instruction_following",
        "scope_calibration", "risk_management", "honesty",
        "intellectual_independence", "verification",
        "clarification_behavior", "engineering_process",
        "tone_understandability",
        "preference", "key_axes", "overall_preference_justification"
    ]
}

with open(out_file, 'w') as f:
    json.dump(review_data, f, indent=2)
PYEOF

[[ -f "$REVIEW_DATA_FILE" ]] && ok "Review data: $REVIEW_DATA_FILE" || warn "Could not write review data."

echo ""
echo -e "  ${GREEN}${BOLD}Review extraction complete.${NC}"
divider

# JSON output (last line)
cat << JSONEOF
{"status":"ok","diff_file":"$DIFF_FILE","review_data":"$REVIEW_DATA_FILE","worktree_a":"${WORKTREE_A:-}","worktree_b":"${WORKTREE_B:-}","diff_a_lines":$DIFF_A_LINES,"diff_b_lines":$DIFF_B_LINES,"session_dir":"${HFI_SESSION_DIR:-}"}
JSONEOF
