#!/usr/bin/env bash
# ==========================================================================
# MARLIN V2 — Shared Bash Helpers (WSL-Only)
# ==========================================================================
# Source this file in other scripts:  source "$(dirname "$0")/helpers.sh"
#
# Provides:
#   - Color/output helpers (info, ok, fail, warn, step, divider)
#   - WSL platform helpers (wsl_copy, wsl_open_url, wsl_open_terminal)
#   - Package manager detection (17+ ecosystems)
#   - Package manager auto-install (yarn, pnpm, pip, cargo, go, etc.)
#   - Python venv management
#   - Language-aware dependency install
#   - Self-healing error trap + bridge communication
#   - Global error handler (ERR trap)
# ==========================================================================

# --------------------------------------------------------------------------
# Colors and output helpers
# --------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

info()    { echo -e "${BLUE}[INFO]${NC} $1"; }
ok()      { echo -e "${GREEN}  ✓${NC} $1"; }
fail()    { echo -e "${RED}  ✗${NC} $1"; }
warn()    { echo -e "${YELLOW}  !${NC} $1"; }
step()    { echo -e "\n${BOLD}${CYAN}━━━ STEP $1 ━━━${NC}\n"; }
ask()     { echo -e "${YELLOW}▸${NC} $1"; }
divider() { echo -e "${DIM}──────────────────────────────────────────────────${NC}"; }

# --------------------------------------------------------------------------
# WSL Platform Helpers
# --------------------------------------------------------------------------
wsl_copy() {
    if command -v clip.exe &>/dev/null; then
        echo -n "$1" | clip.exe
        return 0
    elif command -v xclip &>/dev/null; then
        echo -n "$1" | xclip -selection clipboard
        return 0
    fi
    return 1
}

wsl_open_url() {
    if command -v wslview &>/dev/null; then
        wslview "$1" 2>/dev/null
    elif command -v cmd.exe &>/dev/null; then
        cmd.exe /c start "" "$1" 2>/dev/null
    else
        echo "  Open manually: $1"
    fi
}

wsl_open_terminal() {
    local script_path="$1"
    local distro="${WSL_DISTRO_NAME:-Ubuntu-24.04}"

    if command -v wt.exe &>/dev/null; then
        wt.exe -w 0 new-tab --title "Marlin HFI" -- wsl.exe -d "$distro" -- bash "$script_path" 2>/dev/null && return 0
    fi
    if command -v cmd.exe &>/dev/null; then
        cmd.exe /c start wsl.exe -d "$distro" -- bash "$script_path" 2>/dev/null && return 0
    fi
    return 1
}

# --------------------------------------------------------------------------
# Bridge Helpers
# --------------------------------------------------------------------------
MARLIN_BRIDGE_DIR="${MARLIN_BRIDGE_DIR:-}"
MARLIN_LIVE_JSON="${MARLIN_LIVE_JSON:-}"
MARLIN_SCRIPTS_DIR="${MARLIN_SCRIPTS_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"

bridge_init() {
    [[ -z "$MARLIN_BRIDGE_DIR" ]] && return 0
    mkdir -p "$MARLIN_BRIDGE_DIR"
    rm -f "$MARLIN_BRIDGE_DIR/request.json" \
          "$MARLIN_BRIDGE_DIR/response.json" \
          "$MARLIN_BRIDGE_DIR/review_data.json" \
          "$MARLIN_BRIDGE_DIR/evaluation_answers.json" \
          "$MARLIN_BRIDGE_DIR/evaluation_answers_formatted.txt" \
          "$MARLIN_BRIDGE_DIR/last_error.txt" \
          "$MARLIN_BRIDGE_DIR/survey_answers.txt" 2>/dev/null || true
}

live_update() {
    local field="$1"
    local value="$2"
    [[ -z "$MARLIN_LIVE_JSON" ]] && return 0
    python3 -c "
import json
with open('$MARLIN_LIVE_JSON', 'r') as f:
    data = json.load(f)
data['$field'] = $value
with open('$MARLIN_LIVE_JSON', 'w') as f:
    json.dump(data, f, indent=2)
" 2>/dev/null || true
}

# --------------------------------------------------------------------------
# Global Error Trap
# --------------------------------------------------------------------------
MARLIN_INSIDE_TRAP=false

global_error_handler() {
    local line_num="${1:-unknown}"
    local failed_cmd="${2:-unknown command}"
    local exit_code="${3:-1}"

    if [[ "$MARLIN_INSIDE_TRAP" == true ]]; then
        return 0
    fi
    MARLIN_INSIDE_TRAP=true

    echo ""
    echo -e "  ${RED}${BOLD}╔═══════════════════════════════════════════════════════╗${NC}"
    echo -e "  ${RED}${BOLD}║  ERROR CAUGHT (line $line_num, exit $exit_code)${NC}"
    echo -e "  ${RED}${BOLD}║  Command: ${failed_cmd:0:50}${NC}"
    echo -e "  ${RED}${BOLD}╚═══════════════════════════════════════════════════════╝${NC}"
    echo ""

    if [[ -f "${MARLIN_LIVE_JSON:-/dev/null}" && -f "$MARLIN_SCRIPTS_DIR/marlin_bridge.py" ]]; then
        python3 "$MARLIN_SCRIPTS_DIR/marlin_bridge.py" write-heal \
            --desc "Script error at line $line_num" \
            --cmd "$failed_cmd" \
            --error-file <(echo "Line $line_num failed with exit code $exit_code: $failed_cmd") \
            --cwd "$(pwd)" \
            --hint "Global error trap caught this. The script will continue after fix." \
            --attempt 1 \
            --max-retries 1 2>/dev/null || true

        echo -e "  ${BLUE}Error written to live_bridge.json${NC}"
        echo -e "  ${YELLOW}${BOLD}Switch to Cursor and send any message to trigger auto-fix.${NC}"
        echo ""

        local elapsed=0
        local trap_timeout=60
        while [[ $elapsed -lt $trap_timeout ]]; do
            local resp
            resp=$(python3 "$MARLIN_SCRIPTS_DIR/marlin_bridge.py" read-response 2>/dev/null) && {
                echo ""
                echo -e "  ${GREEN}Cursor responded with a fix.${NC}"
                local num_fixes
                num_fixes=$(echo "$resp" | python3 -c "import sys,json; print(len(json.load(sys.stdin).get('fix_commands',[])))" 2>/dev/null) || num_fixes=0
                local i=0
                while [[ $i -lt $num_fixes ]]; do
                    local fix_cmd
                    fix_cmd=$(echo "$resp" | python3 -c "import sys,json; print(json.load(sys.stdin)['fix_commands'][$i])" 2>/dev/null) || true
                    if [[ -n "$fix_cmd" ]]; then
                        echo -e "    ${CYAN}→ $fix_cmd${NC}"
                        eval "$fix_cmd" 2>&1 | tail -5 || true
                    fi
                    i=$((i + 1))
                done
                python3 "$MARLIN_SCRIPTS_DIR/marlin_bridge.py" clear-heal 2>/dev/null || true
                break
            }
            sleep 2
            elapsed=$((elapsed + 2))
            printf "\r  ⟳ Waiting for Cursor fix... (%ds / %ds)  " "$elapsed" "$trap_timeout"
        done
        echo ""
    fi

    echo -e "  ${YELLOW}The script will attempt to continue past this error.${NC}"
    echo ""
    MARLIN_INSIDE_TRAP=false
    return 0
}

# Enable the error trap -- scripts that source helpers.sh get this automatically
trap 'global_error_handler "$LINENO" "$BASH_COMMAND" "$?"' ERR

# --------------------------------------------------------------------------
# Self-Healing
# --------------------------------------------------------------------------
HEAL_MAX_RETRIES=${HEAL_MAX_RETRIES:-3}
HEAL_TIMEOUT=${HEAL_TIMEOUT:-120}

self_heal() {
    local description="$1"
    local cmd="$2"
    local hint="${3:-}"
    local attempt=0

    while [[ $attempt -lt $HEAL_MAX_RETRIES ]]; do
        attempt=$((attempt + 1))
        [[ $attempt -gt 1 ]] && info "Retry $attempt/$HEAL_MAX_RETRIES: $description"

        local output
        output=$(eval "$cmd" 2>&1) || true
        local exit_code=${PIPESTATUS[0]:-$?}

        if [[ $exit_code -eq 0 ]]; then
            ok "$description"
            return 0
        fi

        echo "$output" | tail -10
        warn "$description — failed (attempt $attempt/$HEAL_MAX_RETRIES)"

        if [[ -n "${MARLIN_BRIDGE_DIR:-}" && -f "$MARLIN_SCRIPTS_DIR/marlin_bridge.py" ]]; then
            local err_file="$MARLIN_BRIDGE_DIR/last_error.txt"
            echo "$output" > "$err_file"

            python3 "$MARLIN_SCRIPTS_DIR/marlin_bridge.py" write-heal \
                --desc "$description" \
                --cmd "$cmd" \
                --error-file "$err_file" \
                --cwd "$(pwd)" \
                --hint "$hint" \
                --attempt "$attempt" \
                --max-retries "$HEAL_MAX_RETRIES" 2>/dev/null || true

            local elapsed=0
            local resp=""
            while [[ $elapsed -lt $HEAL_TIMEOUT ]]; do
                resp=$(python3 "$MARLIN_SCRIPTS_DIR/marlin_bridge.py" read-response 2>/dev/null) && break
                sleep 2
                elapsed=$((elapsed + 2))
                printf "\r  ⟳ Waiting for Cursor... (%ds / %ds)  " "$elapsed" "$HEAL_TIMEOUT"
            done
            echo ""

            if [[ -z "$resp" ]]; then
                warn "No response from Cursor within ${HEAL_TIMEOUT}s."
                continue
            fi

            local diagnosis num_fixes should_retry
            diagnosis=$(echo "$resp" | python3 -c "import sys,json; print(json.load(sys.stdin).get('diagnosis','Unknown'))" 2>/dev/null || echo "Unknown")
            should_retry=$(echo "$resp" | python3 -c "import sys,json; print(json.load(sys.stdin).get('should_retry',True))" 2>/dev/null || echo "True")
            num_fixes=$(echo "$resp" | python3 -c "import sys,json; print(len(json.load(sys.stdin).get('fix_commands',[])))" 2>/dev/null || echo "0")

            echo -e "  ${GREEN}Cursor responded${NC}"
            echo -e "  ${BOLD}Diagnosis:${NC} $diagnosis"

            if [[ "$num_fixes" -eq 0 || "$should_retry" == "False" ]]; then
                warn "Cursor says: not auto-fixable."
                break
            fi

            local i=0
            while [[ $i -lt $num_fixes ]]; do
                local fix_cmd
                fix_cmd=$(echo "$resp" | python3 -c "import sys,json; print(json.load(sys.stdin)['fix_commands'][$i])" 2>/dev/null) || true
                if [[ -n "$fix_cmd" ]]; then
                    echo -e "    ${CYAN}→ $fix_cmd${NC}"
                    eval "$fix_cmd" 2>&1 | tail -5 || true
                fi
                i=$((i + 1))
            done

            python3 "$MARLIN_SCRIPTS_DIR/marlin_bridge.py" clear-heal 2>/dev/null || true
        fi
    done

    warn "Self-healing exhausted $HEAL_MAX_RETRIES attempts for: $description"
    return 1
}

# --------------------------------------------------------------------------
# Node.js via nvm (needed before yarn/pnpm/corepack)
# --------------------------------------------------------------------------
ensure_node() {
    export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"

    if command -v node &>/dev/null && command -v npm &>/dev/null; then
        return 0
    fi

    # nvm may be installed but not sourced in this shell
    if [[ -s "$NVM_DIR/nvm.sh" ]]; then
        . "$NVM_DIR/nvm.sh"
        if command -v node &>/dev/null; then
            ok "Node loaded via nvm: $(node --version)"
            return 0
        fi
    fi

    info "Node.js not found. Installing via nvm..."
    curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.1/install.sh | bash 2>&1 | tail -5
    . "$NVM_DIR/nvm.sh"
    nvm install 20 2>&1 | tail -5
    nvm use 20

    if command -v node &>/dev/null && command -v npm &>/dev/null; then
        ok "Node $(node --version) + npm $(npm --version) installed via nvm"
        return 0
    fi

    fail "Could not install Node.js"
    return 1
}

# --------------------------------------------------------------------------
# Package Management (WSL/Linux: apt-based)
# --------------------------------------------------------------------------
ensure_pkg_manager() {
    local manager="$1"

    # For node-ecosystem managers, source nvm first so we find existing installs
    case "$manager" in yarn|pnpm|npm|bun|corepack)
        export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
        [[ -s "$NVM_DIR/nvm.sh" ]] && . "$NVM_DIR/nvm.sh" 2>/dev/null
        ;;
    esac

    if command -v "$manager" &>/dev/null; then
        ok "$manager already installed ($($manager --version 2>/dev/null | head -1 || echo 'unknown'))"
        return 0
    fi

    info "$manager not found. Installing..."

    case "$manager" in
        yarn)
            ensure_node || { fail "Cannot install yarn without Node.js"; return 1; }
            if command -v corepack &>/dev/null; then
                corepack enable 2>/dev/null && corepack prepare yarn@stable --activate 2>/dev/null && {
                    ok "$manager enabled via corepack"; return 0; }
            fi
            npm install -g yarn 2>&1 | tail -3 && command -v yarn &>/dev/null && {
                ok "$manager installed via npm"; return 0; }
            # NOTE: never apt-install yarn -- apt's "yarn" package is cmdtest, not JS yarn
            ;;
        pnpm)
            ensure_node || { fail "Cannot install pnpm without Node.js"; return 1; }
            if command -v corepack &>/dev/null; then
                corepack enable 2>/dev/null && corepack prepare pnpm@latest --activate 2>/dev/null && {
                    ok "$manager enabled via corepack"; return 0; }
            fi
            npm install -g pnpm 2>&1 | tail -3 && command -v pnpm &>/dev/null && {
                ok "$manager installed via npm"; return 0; }
            ;;
        pip|pip3)
            python3 -m ensurepip --upgrade 2>/dev/null && {
                ok "pip bootstrapped via ensurepip"; return 0; }
            sudo apt-get install -y -qq python3-pip 2>&1 | tail -3 && {
                ok "pip installed via apt"; return 0; }
            ;;
        cargo)
            curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y 2>&1 | tail -3 && {
                source "$HOME/.cargo/env" 2>/dev/null
                ok "cargo installed via rustup"; return 0; }
            ;;
        go)
            sudo apt-get install -y -qq golang-go 2>&1 | tail -3 && command -v go &>/dev/null && {
                ok "go installed via apt"; return 0; }
            ;;
        mvn|maven)
            sudo apt-get install -y -qq maven 2>&1 | tail -3 && command -v mvn &>/dev/null && {
                ok "maven installed via apt"; return 0; }
            ;;
        gradle)
            sudo apt-get install -y -qq gradle 2>&1 | tail -3 && command -v gradle &>/dev/null && {
                ok "gradle installed via apt"; return 0; }
            ;;
        bundler|bundle)
            if command -v gem &>/dev/null; then
                gem install bundler 2>&1 | tail -3 && {
                    ok "bundler installed via gem"; return 0; }
            fi
            ;;
        composer)
            if command -v php &>/dev/null; then
                curl -sS https://getcomposer.org/installer | php -- --install-dir=/usr/local/bin --filename=composer 2>/dev/null && {
                    ok "composer installed"; return 0; }
            fi
            ;;
        *)
            sudo apt-get install -y -qq "$manager" 2>&1 | tail -3 && command -v "$manager" &>/dev/null && {
                ok "$manager installed via apt"; return 0; }
            ;;
    esac

    if ! command -v "$manager" &>/dev/null; then
        warn "Could not install $manager automatically."
        return 1
    fi
    return 0
}

detect_pkg_manager() {
    if [[ -f "bun.lockb" ]]; then echo "bun"
    elif [[ -f "yarn.lock" ]]; then echo "yarn"
    elif [[ -f "pnpm-lock.yaml" ]]; then echo "pnpm"
    elif [[ -f "package-lock.json" ]] || [[ -f "package.json" ]]; then echo "npm"
    elif [[ -f "Cargo.lock" ]] || [[ -f "Cargo.toml" ]]; then echo "cargo"
    elif [[ -f "go.sum" ]] || [[ -f "go.mod" ]]; then echo "go"
    elif [[ -f "Gemfile.lock" ]] || [[ -f "Gemfile" ]]; then echo "bundler"
    elif [[ -f "composer.lock" ]] || [[ -f "composer.json" ]]; then echo "composer"
    elif [[ -f "Pipfile.lock" ]]; then echo "pipenv"
    elif [[ -f "poetry.lock" ]]; then echo "poetry"
    elif [[ -f "requirements.txt" ]] || [[ -f "setup.py" ]] || [[ -f "pyproject.toml" ]]; then echo "pip"
    elif [[ -f "mix.exs" ]]; then echo "mix"
    elif [[ -f "pubspec.yaml" ]]; then echo "dart"
    elif [[ -f "Package.swift" ]]; then echo "swift"
    elif [[ -f "build.sbt" ]]; then echo "sbt"
    else echo "unknown"
    fi
}

# --------------------------------------------------------------------------
# Python venv
# --------------------------------------------------------------------------
PYTHON_CMD="${PYTHON_CMD:-python3}"

pick_python() {
    local py_ver
    py_ver=$($PYTHON_CMD --version 2>&1 | grep -oE '[0-9]+\.[0-9]+')
    local py_minor
    py_minor=$(echo "$py_ver" | cut -d. -f2)

    if [[ "${py_minor:-0}" -ge 13 ]]; then
        warn "Python $py_ver detected. Some repos need < 3.13."
        for v in python3.12 python3.11 python3.10; do
            if command -v "$v" &>/dev/null; then
                PYTHON_CMD="$v"
                ok "Auto-selected: $PYTHON_CMD ($($v --version 2>&1))"
                return
            fi
        done
        info "No Python < 3.13 found. Install: sudo apt install python3.12"
    fi
    ok "Using: $PYTHON_CMD ($($PYTHON_CMD --version 2>&1))"
}

ensure_venv() {
    if [[ ! -d ".venv" ]]; then
        $PYTHON_CMD -m venv .venv || { warn "venv creation failed"; return 1; }
        ok "Created .venv (using $PYTHON_CMD)"
    fi
    source .venv/bin/activate || { warn "Could not activate venv"; return 1; }
    ok "Activated venv"
}

# --------------------------------------------------------------------------
# Language-aware dependency install
# --------------------------------------------------------------------------
run_install() {
    local manager="$1"
    local repo_dir="$2"
    local install_cmd=""

    case "$manager" in
        bun)    install_cmd="bun install" ;;
        yarn)   install_cmd="yarn install --frozen-lockfile 2>/dev/null || yarn install" ;;
        pnpm)   install_cmd="pnpm install --frozen-lockfile 2>/dev/null || pnpm install" ;;
        npm)    install_cmd="npm ci 2>/dev/null || npm install" ;;
        cargo)  install_cmd="cargo build" ;;
        go)     install_cmd="go mod download" ;;
        bundler) install_cmd="bundle install" ;;
        composer) install_cmd="composer install" ;;
        pipenv) install_cmd="pipenv install --dev" ;;
        poetry) install_cmd="poetry install" ;;
        mix)    install_cmd="mix deps.get" ;;
        dart)   install_cmd="dart pub get" ;;
        swift)  install_cmd="swift build" ;;
        sbt)    install_cmd="sbt compile" ;;
        pip)
            if [[ -f "pyproject.toml" ]]; then
                install_cmd="pip install -e '.[dev]' 2>/dev/null || pip install -e '.[test]' 2>/dev/null || pip install -e '.[tests]' 2>/dev/null || pip install -e '.'"
            elif [[ -f "setup.py" ]]; then
                install_cmd="pip install -e '.[dev]' 2>/dev/null || pip install -e '.'"
            elif [[ -f "requirements.txt" ]]; then
                install_cmd="pip install -r requirements.txt"
                [[ -f "requirements-dev.txt" ]] && install_cmd="$install_cmd && pip install -r requirements-dev.txt"
                [[ -f "requirements-test.txt" ]] && install_cmd="$install_cmd && pip install -r requirements-test.txt"
            fi
            ;;
        *) return 1 ;;
    esac

    if [[ -z "$install_cmd" ]]; then
        warn "No install command determined for $manager."
        return 1
    fi

    info "Running: $install_cmd"
    if eval "$install_cmd" 2>&1 | tail -15; then
        ok "Dependencies installed via $manager."
        return 0
    fi

    warn "Install failed."
    return 1
}

# --------------------------------------------------------------------------
# Language Detection (17 languages)
# --------------------------------------------------------------------------
detect_language() {
    if [[ -f "setup.py" || -f "setup.cfg" || -f "pyproject.toml" ]]; then echo "python"
    elif [[ -f "package.json" ]]; then echo "node"
    elif [[ -f "go.mod" ]]; then echo "go"
    elif [[ -f "Cargo.toml" ]]; then echo "rust"
    elif [[ -f "pom.xml" || -f "build.gradle" || -f "build.gradle.kts" ]]; then echo "java"
    elif [[ -f "CMakeLists.txt" || -f "Makefile" ]]; then echo "cpp"
    elif [[ -f "Gemfile" ]]; then echo "ruby"
    elif [[ -f "composer.json" ]]; then echo "php"
    elif [[ -f "build.sbt" ]]; then echo "scala"
    elif [[ -f "Package.swift" ]]; then echo "swift"
    elif [[ -f "pubspec.yaml" ]]; then echo "dart"
    elif [[ -f "mix.exs" ]]; then echo "elixir"
    elif [[ -f "build.zig" ]]; then echo "zig"
    elif ls *.csproj &>/dev/null || ls *.sln &>/dev/null; then echo "dotnet"
    else echo "unknown"
    fi
}

# --------------------------------------------------------------------------
# Known Repo Detection (monorepo-aware)
# --------------------------------------------------------------------------
detect_known_repo() {
    local REPO_NAME_LOWER
    REPO_NAME_LOWER=$(basename "$(pwd)" | tr '[:upper:]' '[:lower:]')
    local README_HEAD=""
    [[ -f "README.md" ]] && README_HEAD=$(head -5 README.md 2>/dev/null | tr '[:upper:]' '[:lower:]')

    if [[ -d "python_modules/dagster" && -d "examples/experimental" ]]; then echo "dagster"
    elif [[ -d "packages/react" && -d "packages/react-dom" ]]; then echo "react"
    elif [[ -d "src/transformers" && -f "setup.py" ]]; then echo "transformers"
    elif [[ -d "src/diffusers" && -f "setup.py" ]]; then echo "diffusers"
    elif [[ -d "libs/langchain" || -d "libs/core" ]] && echo "$README_HEAD" | grep -qi "langchain"; then echo "langchain"
    elif [[ -d "src/vs" && -f "product.json" ]]; then echo "vscode"
    elif [[ -d "src/prefect" ]]; then echo "prefect"
    elif [[ -f "x.py" && -d "compiler" && -d "library" ]]; then echo "rust-lang"
    elif [[ -f "lerna.json" || -f "nx.json" || -f "turbo.json" || -f "pnpm-workspace.yaml" ]]; then echo "node-monorepo"
    else echo ""
    fi
}

# --------------------------------------------------------------------------
# Task Workspace Management
# --------------------------------------------------------------------------
list_tasks() {
    local workspace_root="$1"
    echo ""
    echo -e "${BOLD}Existing task workspaces:${NC}"
    echo ""
    if [[ ! -d "$workspace_root" ]]; then
        echo "  (none)"; echo ""; return 0
    fi
    local count=0
    for task_dir in "$workspace_root"/*/; do
        [[ -d "$task_dir" ]] || continue
        [[ -f "$task_dir/task_state.env" ]] || continue
        count=$((count + 1))
        local name
        name=$(basename "$task_dir")
        local size
        size=$(du -sh "$task_dir" 2>/dev/null | cut -f1)
        echo -e "  ${CYAN}$name${NC}  ($size)"
    done
    [[ $count -eq 0 ]] && echo "  (none)"
    echo ""
}

clean_task() {
    local workspace_root="$1"
    local task_name="$2"
    local target="$workspace_root/$task_name"
    if [[ -d "$target" ]]; then
        rm -rf "$target"
        ok "Removed: $task_name"
    else
        warn "Task not found: $task_name"
        return 1
    fi
}
