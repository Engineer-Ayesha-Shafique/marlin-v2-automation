#!/usr/bin/env bash
# ==========================================================================
# MARLIN V2 — Phase 3 Setup (WSL, Non-Interactive)
# ==========================================================================
# Designed for Cursor-driven execution. All inputs via env vars:
#
#   Required:
#     TASK_NAME        — e.g. huggingface_transformers_34601
#     TASK_DIR         — e.g. /home/.../marlin-v2/tasks/huggingface_transformers_34601
#     BASE_COMMIT      — pre-PR commit hash
#     OWNER            — GitHub org/user
#     REPO             — GitHub repo name
#
#   Optional:
#     TARBALL_URL      — explicit tarball URL (otherwise constructed from OWNER/REPO/BASE_COMMIT)
#     MARLIN_TOOLS_DIR — binary cache dir (default: ~/marlin-tools)
#     MARLIN_BRIDGE_DIR— bridge dir for self-healing (default: TASK_DIR/.marlin-bridge)
#     SUBPKG_PATH      — sub-package path for monorepos (e.g. libs/core)
#     SKIP_DEPS        — set to "true" to skip dependency installation
#     SKIP_TESTS       — set to "true" to skip baseline tests
#     SKIP_CLONE       — set to "true" if repo already cloned
#
# Usage:
#   TASK_NAME=... TASK_DIR=... BASE_COMMIT=... OWNER=... REPO=... bash marlin_setup.sh
#
# Output: JSON status on last line of stdout for Cursor to parse
# ==========================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/helpers.sh"

# --------------------------------------------------------------------------
# Validate required env vars
# --------------------------------------------------------------------------
for var in TASK_NAME TASK_DIR BASE_COMMIT OWNER REPO; do
    if [[ -z "${!var:-}" ]]; then
        fail "Required env var $var is not set."
        echo '{"status":"error","message":"Missing required env var: '"$var"'"}'
        exit 1
    fi
done

MARLIN_TOOLS_DIR="${MARLIN_TOOLS_DIR:-$HOME/marlin-tools}"
MARLIN_BRIDGE_DIR="${MARLIN_BRIDGE_DIR:-$TASK_DIR/.marlin-bridge}"
MARLIN_LIVE_JSON="$MARLIN_BRIDGE_DIR/live_bridge.json"
MARLIN_SCRIPTS_DIR="$SCRIPT_DIR"
export MARLIN_BRIDGE_DIR MARLIN_LIVE_JSON MARLIN_SCRIPTS_DIR

# ==========================================================================
# STEP 3.0 — Clear HFI cache (prevents stale worktrees from prior tasks)
# ==========================================================================
step "3.0 — Clear HFI Cache"

HFI_CACHE_DIR="$HOME/.cache/claude-hfi"
if [[ -d "$HFI_CACHE_DIR" ]]; then
    info "Removing stale HFI cache at $HFI_CACHE_DIR"
    rm -rf "$HFI_CACHE_DIR"
    ok "HFI cache cleared - clean A/B worktrees guaranteed"
else
    ok "HFI cache already clean (no $HFI_CACHE_DIR found)"
fi

REPO_DIR=""
LANG_DETECTED="unknown"
TEST_CMD=""
HEAD_COMMIT=""
INSTALL_OK=false

echo -e "${BOLD}${CYAN}"
echo "  ┌─────────────────────────────────────────────┐"
echo "  │   MARLIN V2 — PHASE 3 SETUP (WSL)           │"
echo "  │   Non-Interactive / Cursor-Driven            │"
echo "  └─────────────────────────────────────────────┘"
echo -e "${NC}"
echo "  Task:       $TASK_NAME"
echo "  Owner/Repo: $OWNER/$REPO"
echo "  Base:       $BASE_COMMIT"
echo ""

mkdir -p "$TASK_DIR"
TASK_BRIDGE_DIR="$TASK_DIR/.task-bridge"
mkdir -p "$TASK_BRIDGE_DIR"

bridge_init
python3 "$SCRIPT_DIR/marlin_bridge.py" init-session --task "$TASK_NAME" 2>/dev/null || true
ok "Session initialized"
divider

# ==========================================================================
# STEP 3.1 — System Prerequisites
# ==========================================================================
step "3.1 — System Prerequisites"

PREREQ_OK=true
command -v git &>/dev/null && ok "Git: $(git --version 2>&1)" || { fail "Git: NOT INSTALLED"; PREREQ_OK=false; }

if command -v python3 &>/dev/null; then
    ok "Python: $(python3 --version 2>&1)"
else
    fail "Python3: NOT INSTALLED"
    PREREQ_OK=false
fi

command -v code &>/dev/null && ok "VS Code CLI: $(code --version 2>&1 | head -1)" || warn "VS Code CLI: not in PATH"
command -v tmux &>/dev/null && ok "tmux: $(tmux -V 2>&1)" || { fail "tmux: NOT INSTALLED"; PREREQ_OK=false; }

if curl -s --max-time 5 https://github.com > /dev/null 2>&1; then
    ok "Internet: Connected"
else
    warn "Internet: Cannot reach github.com"
fi

[[ "$PREREQ_OK" == false ]] && {
    fail "Install missing prerequisites: sudo apt install git python3 python3-venv tmux curl"
    echo '{"status":"error","message":"Missing system prerequisites"}'
    exit 1
}

# Git identity
git config --global user.name &>/dev/null || git config --global user.name "Marlin User"
git config --global user.email &>/dev/null || git config --global user.email "marlin@snorkel-ai.com"
ok "Git identity configured"

# ==========================================================================
# STEP 3.2 — VS Code CLI
# ==========================================================================
step "3.2 — VS Code to PATH"
if command -v code &>/dev/null; then
    ok "VS Code CLI in PATH."
else
    warn "VS Code CLI not found. Install WSL extension in VS Code."
fi

# ==========================================================================
# STEP 3.3 — tmux
# ==========================================================================
step "3.3 — Install tmux"
if command -v tmux &>/dev/null; then
    ok "tmux already installed ($(tmux -V 2>&1))."
else
    info "Installing tmux..."
    sudo apt-get install -y -qq tmux 2>&1 | tail -3
    command -v tmux &>/dev/null && ok "tmux installed: $(tmux -V)" || fail "tmux installation failed"
fi

# ==========================================================================
# STEP 3.4 — Clone & Initialize Git
# ==========================================================================
step "3.4 — Download Repository & Initialize Git"

EXISTING_REPO=$(find "$TASK_DIR" -mindepth 1 -maxdepth 1 -type d -not -name '.git' -not -name '.venv' -not -name '.task-bridge' -not -name '.marlin-bridge' 2>/dev/null | head -1)

if [[ "${SKIP_CLONE:-false}" == "true" && -n "$EXISTING_REPO" && -d "$EXISTING_REPO/.git" ]]; then
    ok "Repo already exists (skip_clone=true)."
    REPO_DIR="$EXISTING_REPO"
    cd "$REPO_DIR"
    HEAD_COMMIT=$(git rev-parse HEAD 2>/dev/null || echo "N/A")
elif [[ -n "$EXISTING_REPO" && -d "$EXISTING_REPO/.git" ]]; then
    ok "Repo already unpacked (resuming)."
    REPO_DIR="$EXISTING_REPO"
    cd "$REPO_DIR"
    HEAD_COMMIT=$(git rev-parse HEAD 2>/dev/null || echo "N/A")
else
    TARBALL_URL="${TARBALL_URL:-https://github.com/$OWNER/$REPO/archive/$BASE_COMMIT.tar.gz}"
    TARBALL_FILE="$TASK_DIR/repo.tar.gz"

    info "Downloading tarball..."
    curl -L --progress-bar -o "$TARBALL_FILE" "$TARBALL_URL"
    ok "Downloaded: $(du -h "$TARBALL_FILE" | cut -f1)"

    info "Unpacking..."
    tar -xzf "$TARBALL_FILE" -C "$TASK_DIR" 2>/dev/null || tar -xf "$TARBALL_FILE" -C "$TASK_DIR"
    REPO_DIR=$(find "$TASK_DIR" -mindepth 1 -maxdepth 1 -type d -not -name '.task-bridge' -not -name '.marlin-bridge' 2>/dev/null | head -1)
    ok "Unpacked to: $REPO_DIR"
    rm -f "$TARBALL_FILE" 2>/dev/null || true

    cd "$REPO_DIR"
    if [[ -d ".git" ]]; then
        warn "Git already initialized."
        HEAD_COMMIT=$(git rev-parse HEAD 2>/dev/null || echo "N/A")
    else
        info "Initializing git..."
        git init -q && git add . && git commit -q -m "Initial commit"
        HEAD_COMMIT=$(git rev-parse HEAD)
        ok "Git initialized with initial commit"
    fi
fi

echo -e "  HEAD commit: ${CYAN}$HEAD_COMMIT${NC}"
echo -e "  ${RED}${BOLD}WARNING: Do NOT run 'git commit' after this.${NC}"

# ==========================================================================
# STEP 3.5 — Dev Environment (17 languages, monorepo-aware)
# ==========================================================================
step "3.5 — Set Up Dev Environment"

if [[ "${SKIP_DEPS:-false}" == "true" ]]; then
    warn "Skipping dependency install (SKIP_DEPS=true)"
    LANG_DETECTED=$(detect_language)
    ok "Detected language: $LANG_DETECTED"
else
    PYTHON_CMD="python3"
    LANG_DETECTED=$(detect_language)
    ok "Detected language: $LANG_DETECTED"

    KNOWN_REPO=$(detect_known_repo)
    [[ -n "$KNOWN_REPO" ]] && ok "Recognized repo: ${BOLD}$KNOWN_REPO${NC}"

    case "$KNOWN_REPO" in
        dagster)
            pick_python
            ensure_venv
            self_heal "Install dagster core" \
                "pip install -e \"python_modules/dagster[test]\"" \
                "dagster monorepo, Python=$($PYTHON_CMD --version 2>&1)"
            TEST_CMD="pytest"
            INSTALL_OK=true
            ;;
        vscode)
            PKG_MGR=$(detect_pkg_manager)
            ensure_pkg_manager "$PKG_MGR" || true
            run_install "$PKG_MGR" "$(pwd)" && INSTALL_OK=true
            TEST_CMD="yarn test"
            ;;
        react|node-monorepo)
            PKG_MGR=$(detect_pkg_manager)
            ensure_pkg_manager "$PKG_MGR" || true
            run_install "$PKG_MGR" "$(pwd)" && INSTALL_OK=true
            TEST_CMD="${PKG_MGR} test"
            ;;
        transformers|diffusers|prefect)
            pick_python
            ensure_venv
            if pip install -e ".[dev]" 2>&1 | tail -10; then
                INSTALL_OK=true
            elif pip install -e ".[testing]" 2>&1 | tail -10; then
                INSTALL_OK=true
            elif pip install -e ".[test]" 2>&1 | tail -10; then
                INSTALL_OK=true
            else
                pip install -e "." 2>&1 | tail -5 && INSTALL_OK=true
            fi
            .venv/bin/pip install pytest pytest-xdist 2>&1 | tail -3 || true
            TEST_CMD=".venv/bin/pytest tests/"
            ;;
        langchain)
            pick_python
            ensure_venv
            SUBPKG_PATH="${SUBPKG_PATH:-libs/core}"
            [[ -d "libs/core" && "$SUBPKG_PATH" != "libs/core" ]] && pip install -e "libs/core[test]" 2>&1 | tail -3
            [[ -n "$SUBPKG_PATH" && -d "$SUBPKG_PATH" ]] && pip install -e "$SUBPKG_PATH[test]" 2>/dev/null || true
            TEST_CMD="pytest ${SUBPKG_PATH}/tests"
            INSTALL_OK=true
            ;;
        rust-lang)
            info "Rust compiler repo. Uses x.py build system."
            python3 x.py check 2>&1 | tail -10 && INSTALL_OK=true
            TEST_CMD="python3 x.py test"
            ;;
        *)
            case $LANG_DETECTED in
                python)
                    pick_python
                    PKG_MGR=$(detect_pkg_manager)
                    case "$PKG_MGR" in
                        poetry)  ensure_pkg_manager "poetry" && poetry install 2>&1 | tail -10 && INSTALL_OK=true ;;
                        pipenv)  ensure_pkg_manager "pipenv" && pipenv install --dev 2>&1 | tail -10 && INSTALL_OK=true ;;
                        *)
                            ensure_venv
                            run_install "$PKG_MGR" "$(pwd)" && INSTALL_OK=true
                            ;;
                    esac
                    command -v pytest &>/dev/null && TEST_CMD="pytest" || [[ -f "tox.ini" ]] && TEST_CMD="tox"
                    ;;
                node)
                    PKG_MGR=$(detect_pkg_manager)
                    ensure_pkg_manager "$PKG_MGR" && run_install "$PKG_MGR" "$(pwd)" && INSTALL_OK=true
                    [[ -f "package.json" ]] && grep -q '"test"' package.json 2>/dev/null && TEST_CMD="${PKG_MGR} test"
                    ;;
                go)     ensure_pkg_manager "go" && go mod download 2>/dev/null && INSTALL_OK=true; TEST_CMD="go test ./..." ;;
                rust)   ensure_pkg_manager "cargo" && cargo build 2>/dev/null && INSTALL_OK=true; TEST_CMD="cargo test" ;;
                ruby)   ensure_pkg_manager "bundler" && bundle install 2>&1 | tail -5 && INSTALL_OK=true; TEST_CMD="bundle exec rspec" ;;
                php)    ensure_pkg_manager "composer" && composer install 2>&1 | tail -5 && INSTALL_OK=true; TEST_CMD="vendor/bin/phpunit" ;;
                java)
                    if [[ -f "pom.xml" ]]; then
                        ensure_pkg_manager "mvn" && mvn compile -q 2>/dev/null && INSTALL_OK=true; TEST_CMD="mvn test"
                    elif [[ -f "build.gradle" || -f "build.gradle.kts" ]]; then
                        ensure_pkg_manager "gradle" && gradle build -q 2>/dev/null && INSTALL_OK=true; TEST_CMD="gradle test"
                    fi
                    ;;
                scala)  ensure_pkg_manager "sbt" && sbt compile 2>&1 | tail -10 && INSTALL_OK=true; TEST_CMD="sbt test" ;;
                swift)  swift build 2>&1 | tail -5 && INSTALL_OK=true; TEST_CMD="swift test" ;;
                dart)   command -v dart &>/dev/null && dart pub get 2>&1 | tail -5 && INSTALL_OK=true; TEST_CMD="dart test" ;;
                elixir) command -v mix &>/dev/null && mix deps.get 2>&1 | tail -5 && INSTALL_OK=true; TEST_CMD="mix test" ;;
                dotnet) command -v dotnet &>/dev/null && dotnet restore 2>&1 | tail -5 && INSTALL_OK=true; TEST_CMD="dotnet test" ;;
                cpp)
                    if [[ -f "CMakeLists.txt" ]]; then
                        cmake -B build 2>&1 | tail -5 && cmake --build build 2>&1 | tail -5 && INSTALL_OK=true
                        TEST_CMD="cd build && ctest"
                    elif [[ -f "Makefile" ]]; then
                        make 2>&1 | tail -5 && INSTALL_OK=true
                        TEST_CMD="make test"
                    fi
                    ;;
                zig)    command -v zig &>/dev/null && zig build 2>&1 | tail -5 && INSTALL_OK=true; TEST_CMD="zig build test" ;;
                *)      warn "Could not auto-detect language." ;;
            esac
            ;;
    esac

    if [[ "$INSTALL_OK" != true ]]; then
        warn "Dependency install failed or incomplete."
    fi
fi

# Baseline tests
if [[ -n "$TEST_CMD" && "${SKIP_TESTS:-false}" != "true" ]]; then
    [[ -f ".venv/bin/activate" ]] && source .venv/bin/activate 2>/dev/null || true
    info "Running baseline tests: $TEST_CMD"
    divider
    TEST_OUTPUT=$(eval "$TEST_CMD" 2>&1 || true)
    echo "$TEST_OUTPUT" | tail -30
    TESTS_PASSED=false
    echo "$TEST_OUTPUT" | tail -5 | grep -qiE "passed|ok|success|skipped" && TESTS_PASSED=true
    [[ "$TESTS_PASSED" == true ]] && ok "Baseline tests passed." || warn "Some tests may have failed."
    divider
fi

# ==========================================================================
# STEP 3.6 — CLAUDE.md
# ==========================================================================
step "3.6 — CLAUDE.md (V3 Requirement)"

CLAUDE_TARGET="$REPO_DIR/CLAUDE.md"

if [[ -f "$CLAUDE_TARGET" ]]; then
    ok "CLAUDE.md already exists."
    MISSING_SECTIONS=()
    grep -qi "repository overview\|## overview" "$CLAUDE_TARGET" 2>/dev/null || MISSING_SECTIONS+=("Repository Overview")
    grep -qi "dev setup\|## setup\|## install" "$CLAUDE_TARGET" 2>/dev/null || MISSING_SECTIONS+=("Dev Setup")
    grep -qi "testing\|## test" "$CLAUDE_TARGET" 2>/dev/null || MISSING_SECTIONS+=("Testing")
    grep -qi "conventions\|## code style" "$CLAUDE_TARGET" 2>/dev/null || MISSING_SECTIONS+=("Code Conventions")
    grep -qi "architecture\|## structure" "$CLAUDE_TARGET" 2>/dev/null || MISSING_SECTIONS+=("Architecture")

    if [[ ${#MISSING_SECTIONS[@]} -eq 0 ]]; then
        ok "All sections present."
    else
        warn "Missing sections: ${MISSING_SECTIONS[*]}"
        info "Regenerating CLAUDE.md..."
    fi
fi

if [[ ! -f "$CLAUDE_TARGET" || ${#MISSING_SECTIONS[@]:-0} -gt 0 ]]; then
    # Try bridge-based generation
    python3 "$SCRIPT_DIR/marlin_bridge.py" repo-context --path "$(pwd)" > "$TASK_BRIDGE_DIR/repo_context.json" 2>/dev/null || true

    if [[ -f "$MARLIN_LIVE_JSON" ]]; then
        python3 -c "
import json
try:
    with open('$MARLIN_LIVE_JSON', 'r') as f:
        data = json.load(f)
except: data = {}
data['action'] = 'generate_claude_md'
data['action_request'] = {
    'repo_context_path': '$TASK_BRIDGE_DIR/repo_context.json',
    'output_path': '$(pwd)/CLAUDE.md',
    'draft_path': '$TASK_BRIDGE_DIR/CLAUDE_md_content.txt',
    'repo_path': '$(pwd)',
    'status': 'pending'
}
data['status'] = 'waiting_for_cursor'
with open('$MARLIN_LIVE_JSON', 'w') as f:
    json.dump(data, f, indent=2)
" 2>/dev/null || true
        info "Bridge updated — Cursor can generate CLAUDE.md from repo_context.json"
    fi

    # Quick-scan fallback (always generate so setup is not blocked)
    if [[ ! -f "$CLAUDE_TARGET" || $(wc -c < "$CLAUDE_TARGET" 2>/dev/null || echo 0) -lt 50 ]]; then
        QS_NAME=$(basename "$(pwd)")
        QS_INSTALL="[Fill in install command]"
        case ${LANG_DETECTED:-unknown} in
            python) QS_INSTALL="python -m venv .venv && source .venv/bin/activate && pip install -e '.[dev]'" ;;
            node)   QS_INSTALL="npm install" ;;
            go)     QS_INSTALL="go mod download" ;;
            rust)   QS_INSTALL="cargo build" ;;
            ruby)   QS_INSTALL="bundle install" ;;
            php)    QS_INSTALL="composer install" ;;
        esac
        {
            echo "# CLAUDE.md"
            echo ""
            echo "## Repository Overview"
            echo "$QS_NAME — ${LANG_DETECTED:-unknown} project"
            echo ""
            echo "## Dev Setup"
            echo '```bash'
            echo "$QS_INSTALL"
            echo '```'
            echo ""
            echo "## Testing"
            echo '```bash'
            echo "${TEST_CMD:-[Fill in test command]}"
            echo '```'
            echo ""
            echo "## Code Conventions"
            echo "[Describe naming, style, error handling patterns]"
            echo ""
            echo "## Architecture"
            echo "[Describe key modules and how they interact]"
        } > "$CLAUDE_TARGET"
        ok "Generated quick-scan CLAUDE.md (Cursor can enhance it)"
    fi
fi

# Copy CLAUDE.md to worktrees if they exist
if [[ -f "$CLAUDE_TARGET" ]]; then
    while IFS= read -r wt_line; do
        wt_path=$(echo "$wt_line" | awk '{print $1}')
        [[ -n "$wt_path" && "$wt_path" != "$(pwd)" && -d "$wt_path" ]] && \
            cp "$CLAUDE_TARGET" "$wt_path/CLAUDE.md" 2>/dev/null && ok "Copied CLAUDE.md to worktree: $(basename "$wt_path")"
    done < <(git worktree list 2>/dev/null)
fi

# ==========================================================================
# STEP 3.7 — Anthropic Auth
# ==========================================================================
step "3.7 — Authenticate with Anthropic"

AUTH_DETECTED=false
[[ -n "${ANTHROPIC_AUTH_TOKEN:-}" ]] && AUTH_DETECTED=true
[[ -d "/tmp/claude-hfi" ]] && AUTH_DETECTED=true
[[ -d "$HOME/.claude" ]] && AUTH_DETECTED=true
[[ -d "$HOME/.config/claude-hfi" ]] && AUTH_DETECTED=true

if [[ "$AUTH_DETECTED" == true ]]; then
    ok "Already authenticated."
else
    warn "Not authenticated. Open: https://feedback.anthropic.com/claude_code?email_login=true"
    warn "Login with your Alias email (NOT Google sign-in)."
fi

# ==========================================================================
# STEP 3.8 — CLI Binary
# ==========================================================================
step "3.8 — Install CLI Binary (claude-hfi)"

HFI_BINARY=""

if [[ -f "$REPO_DIR/claude-hfi" && -x "$REPO_DIR/claude-hfi" ]]; then
    ok "CLI binary already in repo dir."
    HFI_BINARY="$REPO_DIR/claude-hfi"
elif [[ -f "$MARLIN_TOOLS_DIR/claude-hfi" && -x "$MARLIN_TOOLS_DIR/claude-hfi" ]]; then
    cp "$MARLIN_TOOLS_DIR/claude-hfi" "$REPO_DIR/claude-hfi"
    chmod +x "$REPO_DIR/claude-hfi"
    ok "Copied from cache: ~/marlin-tools/claude-hfi"
    HFI_BINARY="$REPO_DIR/claude-hfi"
else
    FOUND=""
    for f in ~/Downloads/claude-hfi /mnt/c/Users/*/Downloads/claude-hfi \
             ~/Downloads/linux-amd64 ~/Downloads/linux-arm64 \
             /mnt/c/Users/*/Downloads/linux-amd64 /mnt/c/Users/*/Downloads/linux-arm64; do
        if [[ -f "$f" ]]; then FOUND="$f"; break; fi
    done

    if [[ -n "$FOUND" ]]; then
        cp "$FOUND" "$REPO_DIR/claude-hfi"
        chmod +x "$REPO_DIR/claude-hfi"
        ok "Found and installed: claude-hfi (from $FOUND)"
        mkdir -p "$MARLIN_TOOLS_DIR"
        cp "$REPO_DIR/claude-hfi" "$MARLIN_TOOLS_DIR/claude-hfi"
        chmod +x "$MARLIN_TOOLS_DIR/claude-hfi"
        ok "Cached at ~/marlin-tools/"
        HFI_BINARY="$REPO_DIR/claude-hfi"
    else
        warn "claude-hfi binary not found. Download from https://feedback.anthropic.com/claude_code"
        warn "Save to ~/Downloads/claude-hfi then re-run."
    fi
fi

# ==========================================================================
# STEP 3.9 — Prepare launch command (user runs manually)
# ==========================================================================
step "3.9 — HFI Launch Preparation"

INTERFACE_CODE="cc_agentic_coding_next"

if [[ -n "$HFI_BINARY" ]]; then
    # Create CLAUDE_ENV_FILE
    ENV_FILE="$REPO_DIR/.marlin-env.sh"
    cat > "$ENV_FILE" << ENVEOF
#!/bin/bash
[[ -f "$REPO_DIR/.venv/bin/activate" ]] && source "$REPO_DIR/.venv/bin/activate"
ENVEOF
    chmod +x "$ENV_FILE"
    ok "CLAUDE_ENV_FILE created: $ENV_FILE"

    # Create launch script
    HFI_LAUNCH_SCRIPT="/tmp/marlin_hfi_launch_$$.sh"
    cat > "$HFI_LAUNCH_SCRIPT" << LAUNCH_EOF
#!/bin/bash
# Verify HFI cache is clean before launching (stale worktrees break new tasks)
if [[ -d "\$HOME/.cache/claude-hfi" ]]; then
    echo ''
    echo '  ⚠  WARNING: ~/.cache/claude-hfi/ still exists!'
    echo '     Clearing it now to prevent stale worktree issues...'
    rm -rf "\$HOME/.cache/claude-hfi"
    echo '  ✓  Cache cleared.'
fi

cd '$REPO_DIR'
[[ -f ".venv/bin/activate" ]] && source .venv/bin/activate 2>/dev/null
export CLAUDE_ENV_FILE='$ENV_FILE'
unset ANTHROPIC_API_KEY 2>/dev/null
echo ''
echo '============================================='
echo '  Interface code: $INTERFACE_CODE'
echo '  Paste it when prompted (Ctrl+V)'
echo '  ✓  HFI cache is clean — fresh worktrees'
echo '============================================='
echo ''
./claude-hfi --vscode
LAUNCH_EOF
    chmod +x "$HFI_LAUNCH_SCRIPT"
    ok "Launch script: $HFI_LAUNCH_SCRIPT"

    wsl_copy "$INTERFACE_CODE" && ok "Interface code copied to clipboard: $INTERFACE_CODE" || true
fi

# ==========================================================================
# Pre-Thread Survey
# ==========================================================================
SURVEY_OS="WSL ($(uname -s) $(uname -m))"
SURVEY_PY=$(python3 --version 2>&1 || echo "N/A")

{
    echo "PRE-THREAD SURVEY ANSWERS"
    echo "========================"
    echo "Initial commit hash:  ${HEAD_COMMIT:-N/A}"
    echo "Workspace path:       $(pwd)"
    echo "Operating system:     $SURVEY_OS"
    echo "Python version:       $SURVEY_PY"
    echo "Task type:            agentic_coding"
    echo "Interface code:       $INTERFACE_CODE"
    echo "Language:             ${LANG_DETECTED:-unknown}"
    echo "Test command:         ${TEST_CMD:-N/A}"
} > "$TASK_DIR/survey_answers.txt" 2>/dev/null || true

# ==========================================================================
# Summary — JSON output for Cursor
# ==========================================================================
echo ""
echo -e "${BOLD}${CYAN}"
echo "  ┌─────────────────────────────────────────────┐"
echo "  │   SETUP COMPLETE — SUMMARY                  │"
echo "  └─────────────────────────────────────────────┘"
echo -e "${NC}"

echo "    ✓ System prerequisites checked"
echo "    ✓ Repository downloaded and unpacked"
echo "    ✓ Git initialized (initial commit only)"
[[ "$INSTALL_OK" == true ]] && echo -e "    ${GREEN}✓${NC} Dependencies installed ($LANG_DETECTED)" || echo -e "    ${RED}✗ Dependencies NOT fully installed${NC}"
[[ -f "$CLAUDE_TARGET" ]] && echo "    ✓ CLAUDE.md in place"
[[ -n "$HFI_BINARY" ]] && echo "    ✓ CLI binary installed"
echo "    ✓ Pre-thread survey prepared"
echo ""
echo -e "  ${RED}${BOLD}REMINDER: Never run 'git commit' after this point.${NC}"
divider

# JSON output (last line) — Cursor parses this
cat << JSONEOF
{"status":"ok","repo_dir":"$REPO_DIR","head_commit":"$HEAD_COMMIT","language":"$LANG_DETECTED","test_cmd":"${TEST_CMD:-}","install_ok":$([[ "$INSTALL_OK" == true ]] && echo true || echo false),"hfi_binary":"${HFI_BINARY:-}","claude_md":$([[ -f "$CLAUDE_TARGET" ]] && echo true || echo false),"launch_script":"${HFI_LAUNCH_SCRIPT:-}","interface_code":"$INTERFACE_CODE","auth_detected":$([[ "$AUTH_DETECTED" == true ]] && echo true || echo false)}
JSONEOF
