# Marlin V3 Automation -- Cursor Rules Edition (V2)

Self-contained, WSL-only automation package for Marlin V3 tasks. Cursor Rules drive the workflow, backed by ready-to-run bash/Python scripts that handle all the heavy lifting.

## Quick Start

1. Copy `marlin-v2/` to your WSL home directory
2. Edit `.cursor/rules/marlin-master.mdc` -- update the **Team Member Config** block with your paths
3. Open the `marlin-v2/` folder in Cursor (WSL mode)
4. Paste a GitHub PR URL into the chat -- Phase 2 runs automatically
5. Say "start phase 3" when ready for environment setup

## Folder Structure

```
marlin-v2/
├── .cursor/rules/          # 7 Cursor Rules that orchestrate the workflow
│   ├── marlin-master.mdc   # Always-on: config, paths, command reference, self-healing protocol
│   ├── marlin-phase2.mdc   # Phase 2: prompt preparation (auto-triggered on PR URL)
│   ├── marlin-setup.mdc    # Phase 3: environment setup (user-triggered)
│   ├── marlin-execute.mdc  # Phase 4: multi-turn execution, diff capture
│   ├── marlin-evaluate.mdc # Phase 5: 17-question feedback generation
│   ├── marlin-prompt.mdc   # Follow-up prompt generation
│   └── marlin-submit.mdc   # Pre-submission validation
├── scripts/                # Ready-to-run bash + Python automation
│   ├── helpers.sh          # Shared library: colors, WSL helpers, 17-lang pkg detection,
│   │                       #   self-healing, error trap, venv management (541 lines)
│   ├── marlin_setup.sh     # Non-interactive Phase 3: clone, deps, CLAUDE.md, binary (552 lines)
│   ├── marlin_review.sh    # Post-run: HFI completion polling, worktree detection, diff extraction (233 lines)
│   ├── marlin_bridge.py    # Bridge CLI: repo-context scanning, session init, heal protocol (326 lines)
│   ├── marlin_check.py     # Pre-submission checker: prompt quality, rating consistency (405 lines)
│   ├── prompt_validator.py # AI-detection-hardened validator + auto-humanizer (1338 lines)
│   ├── humanize_check.sh   # Per-field humanization validator for feedback + reflection text
│   └── run_validator.sh    # Wrapper for prompt_validator with file output (WSL stdout workaround)
├── docs/                   # Reference documentation
│   ├── cursor_instructions.md
│   ├── instructions.md
│   ├── Marlin_V3_Master_Guide.md
│   └── guides/             # 7 topic-specific guides
├── templates/              # Reusable templates
│   ├── feedback_template.md
│   └── task_state.env
└── tasks/                  # Per-task runtime data (auto-created)
    └── <owner>_<repo>_<number>/
        ├── task_state.env
        ├── phase2.md
        ├── turn1_diffs.txt
        ├── FEEDBACK_ANSWERS_TURN1.md
        ├── turn2_prompt.txt
        └── ...
```

## Scripts Reference

### marlin_setup.sh -- Phase 3 Environment Setup

Non-interactive. All inputs via env vars:

```bash
TASK_NAME=huggingface_transformers_34601 \
TASK_DIR=/home/.../tasks/huggingface_transformers_34601 \
BASE_COMMIT=abc123 \
OWNER=huggingface REPO=transformers \
bash scripts/marlin_setup.sh
```

Handles: system prereqs, tarball download, git init, 17-language detection, monorepo-aware dependency install (transformers, dagster, langchain, vscode, react, prefect, rust-lang), CLAUDE.md generation, Anthropic auth detection, binary caching. Outputs JSON on last line.

### marlin_review.sh -- Post-Run Review

```bash
REPO_DIR=/path/to/repo OUTPUT_DIR=/path/to/task TURN_NUM=1 bash scripts/marlin_review.sh
```

Handles: HFI completion polling (scans for result-0-A/B.json), 3-method worktree detection cascade, diff extraction, review_data.json generation. Outputs JSON on last line.

### marlin_bridge.py -- Bridge CLI

```bash
python3 scripts/marlin_bridge.py repo-context --path /path/to/repo    # Scan repo structure
python3 scripts/marlin_bridge.py init-session --task "my-task"         # Initialize session
python3 scripts/marlin_bridge.py write-heal --desc "..." --cmd "..."   # Self-healing request
python3 scripts/marlin_bridge.py read-response                         # Read Cursor's fix
python3 scripts/marlin_bridge.py clear-heal                            # Clear heal cycle
```

### prompt_validator.py -- AI Detection Validator

```bash
python3 scripts/prompt_validator.py "Your prompt text"          # Validate
python3 scripts/prompt_validator.py --file path/to/prompt.txt   # Validate from file
python3 scripts/prompt_validator.py --humanize "Your text"      # Auto-humanize + validate
```

Checks 15+ dimensions: em-dashes, PR references, role prompting, over-prescriptive patterns, 60+ LLM signature words, AI transitions, contraction absence, sentence structure, burstiness, formality uniformity.

### humanize_check.sh -- Content Humanization Validator

```bash
bash scripts/humanize_check.sh --file path/to/reflection.txt            # Validate a plain text file
bash scripts/humanize_check.sh --feedback path/to/FEEDBACK_ANSWERS.md   # Validate each field individually
bash scripts/humanize_check.sh --text "your text here"                  # Validate inline text
```

Runs prompt_validator.py per-field on feedback forms, reporting AI score and warnings for each Q answer. Useful for catching AI-sounding patterns in reflection text before submission.

### marlin_check.py -- Pre-Submission Checker

```bash
python3 scripts/marlin_check.py                            # Interactive (all turns)
python3 scripts/marlin_check.py --prompt "prompt text"     # Quick check one prompt
python3 scripts/marlin_check.py --file path/to/file        # Check from file
```

## Requirements

- **Windows** with WSL2 (Ubuntu 24.04)
- **Cursor IDE** with WSL mode
- **Python 3.10+** in WSL
- **git**, **tmux**, **curl** in WSL
- **claude-hfi** binary (downloaded from Anthropic feedback portal)

## Natural-Language Triggers

| Say this in Cursor chat | What happens |
|------------------------|-------------|
| `https://github.com/org/repo/pull/123` | Auto-runs Phase 2 prompt preparation |
| "start phase 3" | Runs environment setup via marlin_setup.sh |
| "turn 1 done" | Extracts diffs via marlin_review.sh + generates feedback |
| "evaluate turn 2" | Generates 17-question feedback form |
| "generate turn 3 prompt" | Creates follow-up prompt + validates |
| "pre-submit check" | Runs full validation suite |
| "status" | Reports current task state |
| "list tasks" | Shows all task workspaces |
