#!/bin/bash
# Wrapper for prompt_validator.py that writes output to a file
# so Cursor can read it (WSL stdout capture doesn't work reliably).
#
# Usage: MARLIN_V2=/path/to/marlin-v2 PROMPT_FILE=/tmp/prompt.txt bash scripts/run_validator.sh
# Output: writes to $MARLIN_V2/tasks/.last_validator_output.txt

set -e

SCRIPTS_DIR="${MARLIN_V2}/scripts"
OUTPUT_FILE="${MARLIN_V2}/tasks/.last_validator_output.txt"

if [ -z "$MARLIN_V2" ]; then
    echo "ERROR: MARLIN_V2 not set" > "${OUTPUT_FILE:-/tmp/validator_output.txt}"
    exit 1
fi

if [ -n "$PROMPT_FILE" ]; then
    python3 "$SCRIPTS_DIR/prompt_validator.py" --file "$PROMPT_FILE" > "$OUTPUT_FILE" 2>&1
elif [ -n "$PROMPT_TEXT" ]; then
    python3 "$SCRIPTS_DIR/prompt_validator.py" "$PROMPT_TEXT" > "$OUTPUT_FILE" 2>&1
else
    echo "ERROR: Set PROMPT_FILE or PROMPT_TEXT" > "$OUTPUT_FILE"
    exit 1
fi

echo "EXIT_CODE=$?" >> "$OUTPUT_FILE"
