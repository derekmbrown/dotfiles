# Pi Ticket Workflow Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Tickets dropped in a project's `.pi/outbox/` are claimed, routed by a cheap-model dispatcher to a named workflow, and run in a tmux window with output logged.

**Architecture:** Bash scripts in `pi/workflow/`. `watch.sh` runs an fswatch loop over the outbox, claims each ticket into `working/`, calls `pi --print` for a `WORKFLOW: <name>` line, validates the name against `workflows.conf`, and opens a tmux window. Pure functions live in `lib.sh` so they can be tested without fswatch, pi, or tmux.

**Tech Stack:** bash (macOS bash 3.2 compatible: no associative arrays, no `mapfile`), fswatch, tmux, pi CLI.

**Spec:** `docs/superpowers/specs/2026-12-08-pi-ticket-workflow-design.md`

## Global Constraints

- Scripts must run under macOS `/bin/bash` 3.2. No `declare -A`, no `mapfile`, no `${var,,}`.
- Tickets are plain markdown files ending in `.md`.
- Unknown or missing `WORKFLOW:` line never runs anything; the ticket goes to `.pi/inbox/` with a note.
- Dispatcher model comes from the `PI_DISPATCH_MODEL` variable, defaulting to `DISPATCH_MODEL_DEFAULT` set in `watch.sh`. Set it in one place only.

## Review Focus

1. Ticket filename contains spaces: claim, dispatch, and log paths must be quoted.
2. Dispatcher prints extra prose before or after the `WORKFLOW:` line: parser takes the first match only.
3. Dispatcher names a workflow with trailing whitespace or different case: parser trims whitespace, match is exact otherwise.
4. Same ticket dropped twice quickly: claim is a `mv`, so the second event finds no file and exits quietly.
5. Dispatcher fails (non-zero exit or empty output): ticket goes to inbox with the captured output in the note, nothing launched.

---

### Task 1: Parsing and lookup helpers (`lib.sh`)

**Files:**
- Create: `pi/workflow/lib.sh`
- Create: `pi/workflow/workflows.conf`
- Test: `pi/workflow/tests/test_lib.sh`

**Interfaces:**
- Produces: `parse_workflow_line <file>` prints the trimmed name from the first line matching `^WORKFLOW: ` and returns 1 if none. `lookup_workflow <name> <conf>` prints the command for `<name>` and returns 1 if absent. `workflows.conf` format: `name|command template`, `#` comments and blank lines ignored, the command template uses `{ticket}` as the placeholder for the ticket path.

- [ ] **Step 1: Write the failing test**

```bash
#!/usr/bin/env bash
# pi/workflow/tests/test_lib.sh
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
. "$here/lib.sh"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAIL: $1 (got '$2', want '$3')"; fail=1; fi; }

tmp="$(mktemp -d)"
printf 'Reasoning...\nWORKFLOW:   implement  \nWORKFLOW: review\n' > "$tmp/out"
check "first WORKFLOW line wins, trimmed" "$(parse_workflow_line "$tmp/out")" "implement"

printf 'no routing here\n' > "$tmp/none"
parse_workflow_line "$tmp/none" >/dev/null; check "missing line returns 1" "$?" "1"

printf '# comment\n\nimplement|pi --print "do {ticket}"\n' > "$tmp/conf"
check "lookup returns template" "$(lookup_workflow implement "$tmp/conf")" 'pi --print "do {ticket}"'
lookup_workflow nope "$tmp/conf" >/dev/null; check "unknown name returns 1" "$?" "1"

exit $fail
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash pi/workflow/tests/test_lib.sh`
Expected: error sourcing `lib.sh` (file not found).

- [ ] **Step 3: Implement `lib.sh` and `workflows.conf`**

`lib.sh` defines `parse_workflow_line` and `lookup_workflow` using `grep -m1` / `sed` for the trim and `while IFS='|' read` for the conf lookup. `workflows.conf` ships with one example entry, `review|pi --print "Review the ticket at {ticket}"`, so the file is not empty. The `implement` workflow is added later, when a worker is chosen.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash pi/workflow/tests/test_lib.sh`
Expected: all lines `ok:`, exit 0.

- [ ] **Step 5: Commit**

```bash
git add pi/workflow/lib.sh pi/workflow/workflows.conf pi/workflow/tests/test_lib.sh
git commit -m "feat(pi-workflow): parse and lookup helpers"
```

---

### Task 2: Dispatcher prompt template and CLI check

**Files:**
- Create: `pi/workflow/dispatch.md`

**Interfaces:**
- Consumes: the workflow names in `workflows.conf` (listed inside the template at write time, so the dispatcher knows the choices).
- Produces: a template whose required final output is exactly one line `WORKFLOW: <name>`, or `WORKFLOW: none` when nothing fits.

- [ ] **Step 1: Confirm the pi flags exist**

Run: `pi --help 2>&1 | grep -E -- '--print|--prompt-template|--model'`
Expected: all three flags listed. If `--prompt-template` is missing, stop and report; the design depends on it.

- [ ] **Step 2: Write `dispatch.md`**

Template contents: the role (route one ticket), the allowed names (`review`, and any others present in `workflows.conf`), the rule to print exactly one `WORKFLOW: <name>` line as the last line, and `WORKFLOW: none` when no name fits. No other output format is allowed.

- [ ] **Step 3: Manual check with the cheap model**

Run: `echo "Review the README in this repo" > /tmp/t.md && pi --print --model "$PI_DISPATCH_MODEL" --prompt-template pi/workflow/dispatch.md "Ticket: $(cat /tmp/t.md)" | tail -1`
Expected: last line `WORKFLOW: review`. Replace `$PI_DISPATCH_MODEL` with the cheap model id you use if the variable is unset.

- [ ] **Step 4: Commit**

```bash
git add pi/workflow/dispatch.md
git commit -m "feat(pi-workflow): dispatcher prompt template"
```

---

### Task 3: Claim, dispatch, and route one ticket (`watch.sh`, function layer)

**Files:**
- Create: `pi/workflow/watch.sh`
- Test: `pi/workflow/tests/test_route.sh`

**Interfaces:**
- Consumes: `parse_workflow_line`, `lookup_workflow` from Task 1; `dispatch.md` from Task 2.
- Produces: `route_ticket <project_dir> <ticket_filename>` runs the full single-ticket path: claim `outbox/<f>` to `working/<f>`, run dispatcher with `PI_BIN` (default `pi`), resolve the command, open `tmux new-window -n "wf-<name>"` with the command and `tee` to `working/<stem>.log`. On unknown or failed dispatch: move the ticket to `inbox/<f>` and write `inbox/<stem>.note.md` with the reason and captured dispatcher output. `DISPATCH_MODEL_DEFAULT` is defined at the top of `watch.sh`.

- [ ] **Step 1: Write the failing test with stubs**

Test puts stub `pi` and `tmux` executables first on `PATH`. The stub `pi` prints `WORKFLOW: review`; the stub `tmux` appends its arguments to `$tmp/tmux.log`. Assertions: ticket moved to `working/`, `tmux.log` contains `wf-review`, outbox empty.

Case 2 (unknown name): stub `pi` prints `WORKFLOW: bogus`; assert ticket in `inbox/`, `inbox/<stem>.note.md` exists, `tmux.log` absent or empty.

Case 3 (dispatcher failure): stub `pi` prints `partial output` and exits 1; assert ticket in `inbox/`, the note contains `partial output`, and `tmux.log` absent or empty.

- [ ] **Step 2: Run test to verify it fails**

Run: `bash pi/workflow/tests/test_route.sh`
Expected: FAIL, `watch.sh` / `route_ticket` not defined.

- [ ] **Step 3: Implement `route_ticket` in `watch.sh`**

Use `mv -n` for the claim and exit 0 if the source is already gone. Quote every path. Source `lib.sh` relative to the script's own directory. Guard `main` with `if [ "${BASH_SOURCE[0]}" = "$0" ]; then ... fi` so the test can source the file.

- [ ] **Step 4: Run test to verify it passes**

Run: `bash pi/workflow/tests/test_route.sh`
Expected: all `ok:` lines, exit 0.

- [ ] **Step 5: Commit**

```bash
git add pi/workflow/watch.sh pi/workflow/tests/test_route.sh
git commit -m "feat(pi-workflow): claim, dispatch, and route one ticket"
```

---

### Task 4: fswatch loop and end-to-end check

**Files:**
- Modify: `pi/workflow/watch.sh` (add the `main` loop)
- Create: `pi/workflow/README.md`

**Interfaces:**
- Consumes: `route_ticket` from Task 3.
- Produces: `watch.sh [project_dir]` (default `$PWD`). Creates `inbox/`, `outbox/`, `working/` if missing, then runs `fswatch -0 --event Created --event MovedTo --event Updated "$project/.pi/outbox"` and calls `route_ticket` for each `*.md` path it reports.

- [ ] **Step 1: Add the loop**

`main` creates the three dirs, then pipes fswatch output through `while IFS= read -r -d '' path`, skips non-`.md` paths and paths outside `outbox/`, and calls `route_ticket "$project" "$(basename "$path")"`.

- [ ] **Step 2: Real end-to-end check**

In a scratch project: `mkdir -p /tmp/wf-e2e/.pi && cd /tmp/wf-e2e`, start `bash ~/repos/dotfiles/pi/workflow/watch.sh /tmp/wf-e2e` in one terminal, then in another run `echo "Review this repo" > /tmp/wf-e2e/t1.tmp && mv /tmp/wf-e2e/t1.tmp /tmp/wf-e2e/.pi/outbox/t1.md`. Expected: a `wf-review` tmux window appears, `working/t1.log` fills, and the worker's output lands in `inbox/` or `outbox/`.

Note: writing the file directly into the outbox can fire an event before the content is complete. Writing to a temp name outside the outbox and then `mv`-ing it in avoids that. Record the behavior in the README.

- [ ] **Step 3: Write `pi/workflow/README.md`**

Cover: how to start `watch.sh` per project, the folder roles (inbox, outbox, working), how to add a workflow to `workflows.conf`, and where logs go.

- [ ] **Step 4: Commit**

```bash
git add pi/workflow/watch.sh pi/workflow/README.md
git commit -m "feat(pi-workflow): fswatch loop, usage docs"
```

---

## Self-Review

- Spec coverage: layout (Tasks 1, 2, 4), flow steps 1–5 (Tasks 3, 4), guardrails for unknown workflow (Task 3) and logging (Task 3, route), non-goals excluded. Covered.
- Type consistency: `route_ticket <project_dir> <ticket_filename>`, `parse_workflow_line <file>`, `lookup_workflow <name> <conf>` used the same in every task.
- Review Focus items each map to a test or a step: 1 (Task 3 quoting), 2 and 3 (Task 1 test), 4 (Task 3 `mv -n`), 5 (Task 3 failed-dispatch path, needs a test case: add a stub `pi` that exits 1 in `test_route.sh`).
