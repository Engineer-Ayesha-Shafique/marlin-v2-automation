# Marlin V2 User Guide

Step-by-step walkthrough for completing a Marlin V3 task using the automation package. Assumes WSL2 + Cursor IDE already installed.

---

## Prerequisites

Before your first task, verify these are available in WSL:

```bash
python3 --version   # 3.10+
git --version
tmux -V
curl --version
```

Download `claude-hfi` from the Anthropic feedback portal and place it somewhere in your WSL home (the setup script caches it automatically).

---

## Phase 1: Initial Setup (one-time)

1. Copy `marlin-v2/` into your WSL workspace
2. Open it in Cursor with WSL mode enabled
3. Edit `.cursor/rules/marlin-master.mdc` -- fill in the **Team Member Config** block:
   - `MARLIN_ROOT` -- absolute path to marlin-v2/
   - `HFI_BINARY` -- path to your claude-hfi binary
   - Your Anthropic auth token path (if saved)

---

## Phase 2: Prompt Preparation

1. Open the Marlin task portal and pick a PR
2. Paste the PR URL into Cursor chat:
   ```
   https://github.com/facebook/react/pull/34499
   ```
3. The automation reads the PR diff, generates `phase2.md` with:
   - Repo definition
   - PR definition
   - Edge cases
   - Acceptance criteria
   - Initial prompt (Turn 1)
4. Review `phase2.md` and edit if needed

**Validation:**
```bash
python3 scripts/prompt_validator.py --file tasks/<task>/phase2.md
```

---

## Phase 3: Environment Setup

Say **"start phase 3"** in Cursor chat, or run manually:

```bash
TASK_NAME=facebook_react_34499 \
TASK_DIR=$PWD/tasks/facebook_react_34499 \
BASE_COMMIT=84af9085c \
OWNER=facebook REPO=react \
bash scripts/marlin_setup.sh
```

This clones the repo at the base commit, installs dependencies, generates CLAUDE.md, and configures the HFI binary. Takes 2-15 minutes depending on repo size.

---

## Phase 4: Running Turns

### Start HFI

The setup script generates a launch command. Run it in a tmux session:

```bash
tmux new-session -s marlin-hfi
# paste the launch command from setup output
```

HFI opens a browser for Auth0 login. Complete it, paste the code back into the terminal. HFI then shows the feedback interface.

### Turn 1

1. Copy the initial prompt from `phase2.md` into HFI
2. Click "Run" -- both trajectories (A and B) execute
3. Wait for both to complete (typically 10-25 minutes)
4. Tell Cursor: **"turn 1 done"**

### Collect Diffs

The automation runs `marlin_review.sh` which:
- Detects HFI completion (polls for result JSON files)
- Finds worktrees A and B
- Extracts `git diff` from each
- Writes `turn1_diffs.txt`

### Generate Feedback

The automation reads both diffs, compares them against the prompt, and generates `FEEDBACK_ANSWERS_TURN1.md` with all 17 questions filled in.

**Validation:**
```bash
python3 scripts/marlin_check.py    # interactive, checks all turns
bash scripts/humanize_check.sh --feedback tasks/<task>/FEEDBACK_ANSWERS_TURN1.md
```

### Submit Feedback in HFI

Copy each answer from the feedback file into the HFI form. Select "Continue conversation" after submitting.

### Turn 2 and 3

1. Say **"generate turn 2 prompt"** -- automation creates the follow-up prompt
2. Validate: `python3 scripts/prompt_validator.py --file tasks/<task>/turn2_prompt.txt`
3. Paste into HFI, run, wait
4. Say **"turn 2 done"** -- diffs + feedback generated
5. Submit, select "Continue conversation"
6. Repeat for Turn 3
7. On Turn 3 feedback, select **"Finish conversation"** instead

---

## Phase 5: Final Submission

After Turn 3, the task portal shows a submission form. Fill in:

| Field | Where to find it |
|-------|-----------------|
| PR URL | `task_state.env` -- `PR_URL` |
| Claude.md source | Check if CLAUDE.md existed in base repo or was added in Turn 1 diffs |
| Prompt types | Match against your 3 prompts (Refactor, Bug fix, Testing, etc.) |
| Final turn updates | "No updates required" if the winning trajectory's code is clean |
| Time to complete | Total wall-clock minutes across all phases |
| Model response time | Average minutes per trajectory run |
| Task reflection | Write 100-200 words about challenges, patterns, observations |

**Validate reflection text:**
```bash
bash scripts/humanize_check.sh --text "your reflection text"
```

---

## Script Quick Reference

| Script | Purpose | Key env vars |
|--------|---------|-------------|
| `marlin_setup.sh` | Clone repo, install deps, configure HFI | `TASK_NAME`, `TASK_DIR`, `BASE_COMMIT`, `OWNER`, `REPO` |
| `marlin_review.sh` | Extract A/B diffs after HFI run | `REPO_DIR`, `OUTPUT_DIR`, `TURN_NUM` |
| `marlin_check.py` | Pre-submission consistency check | Interactive or `--prompt`/`--file` |
| `prompt_validator.py` | AI-detection + humanization | `--file` or `--humanize` |
| `humanize_check.sh` | Per-field feedback validation | `--feedback`, `--file`, or `--text` |
| `marlin_bridge.py` | Repo scanning, session management | Subcommands: `repo-context`, `init-session`, etc. |

---

## Cursor Chat Commands

These natural-language triggers work when the Cursor Rules are loaded:

| Say this | What happens |
|----------|-------------|
| Paste a PR URL | Runs Phase 2 prompt preparation |
| "start phase 3" | Runs environment setup |
| "turn N done" | Extracts diffs + generates feedback |
| "generate turn N prompt" | Creates follow-up prompt |
| "pre-submit check" | Runs full validation |
| "status" | Shows current task state |

---

## Common Issues

**WSL stdout capture fails in Cursor Shell tool:**
The Shell tool sometimes returns empty output for `wsl` commands. Workaround: set `working_directory` to a Windows path (e.g. `C:\Users\YOU`) and redirect output to a file, then read it back.

**Auth0 login is interactive:**
HFI requires a browser-based login that can't be automated. Open the URL manually, sign in, copy the code back.

**Internet disconnect during HFI:**
HFI has built-in retry (10 attempts). If connection restores within the retry window, no data is lost.

**Pre-existing lint/tsc errors:**
Some repos have toolchain issues unrelated to your changes. Both trajectories should identify these as pre-existing. Note them in the feedback.

**tmux sessions persist across window closes:**
If you accidentally close a terminal, reattach with `tmux attach -t marlin-hfi`.

---

## Task File Layout

After completing a 3-turn task, your task directory looks like:

```
tasks/facebook_react_34499/
├── task_state.env              # Task metadata, current phase
├── phase2.md                   # PR analysis + initial prompt
├── survey_answers.txt          # Pre-thread survey data
├── turn1_diffs.txt             # A/B diffs for Turn 1
├── turn2_diffs.txt             # A/B diffs for Turn 2
├── turn3_diffs.txt             # A/B diffs for Turn 3
├── turn2_prompt.txt            # Follow-up prompt for Turn 2
├── turn3_prompt.txt            # Follow-up prompt for Turn 3
├── FEEDBACK_ANSWERS_TURN1.md   # 17-question feedback for Turn 1
├── FEEDBACK_ANSWERS_TURN2.md   # 17-question feedback for Turn 2
├── FEEDBACK_ANSWERS_TURN3.md   # 17-question feedback for Turn 3
├── review_data_turn1.json      # Machine-readable review metadata
├── review_data_turn2.json
└── review_data_turn3.json
```
