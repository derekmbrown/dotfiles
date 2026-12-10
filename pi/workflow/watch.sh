#!/usr/bin/env bash
# watch.sh: waits for tickets. Each ticket opens a tab in a Rex session
# with a pi session that works on it. Agents that pi spawns open as more
# panes in Rex tabs (via the subagent tool).
#
# HOW TO USE IT
#   1. Make sure the Rex server is running (check with: rex whoami).
#   2. In any terminal, run:
#        pi/workflow/watch.sh /path/to/your/project
#      Leave this terminal open. Press Ctrl-C to stop watching.
#   3. Put a ticket (a .md file) into <project>/.pi/outbox/.
#
# WHAT HAPPENS TO A TICKET
#   1. The ticket moves from .pi/outbox/ to .pi/working/.
#   2. The workflow is chosen:
#        - from a "workflow: generic" line in the ticket's
#          frontmatter, if there is one, or
#        - otherwise by asking pi (the "dispatcher").
#   3. A new tab opens in the Rex session "watch-<project folder>" with pi
#      working on the ticket, using the generic workflow instruction. Agents are started with the
#      subagent tool (pi-rex-adapter), each in its own pane in a Rex tab.
#      You can use any of these panes.
#   4. When you exit the main pi session, the log is copied to .pi/inbox/, the
#      ticket goes to .pi/archive/, and you get a macOS notification. The
#      terminal stays open until you close it.
#
# OPTIONS
#   -h, --help   Show this help and exit.
#
# ENVIRONMENT
#   PI_DISPATCH_MODEL   Model for the dispatcher (optional). Leave unset to use
#                       pi's default model.

set -u

# ---------------------------------------------------------------
# Help
# ---------------------------------------------------------------

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
  exit 0
fi

# ---------------------------------------------------------------
# Settings
# ---------------------------------------------------------------

# The folder this script lives in. worker.sh and dispatch.md are found here.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# The project to watch. Uses the folder you run from if you don't give one.
if [ ! -d "${1:-$PWD}" ]; then
  echo "Error: project folder not found: ${1:-$PWD}" >&2
  echo "Run with --help to see how to use this script." >&2
  exit 1
fi
PROJECT="$(cd "${1:-$PWD}" && pwd)"
PI_DIR="$PROJECT/.pi"

# The model used to pick a workflow when a ticket has no frontmatter.
DISPATCH_MODEL="${PI_DISPATCH_MODEL:-}"

# ---------------------------------------------------------------
# Check that everything needed is installed and running
# ---------------------------------------------------------------

check_tool() {
  local tool="$1" hint="$2"
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Error: '$tool' is not installed or not on your PATH." >&2
    echo "       $hint" >&2
    exit 1
  fi
}

check_tool rex     "Install the Rex CLI, then try again."
check_tool pi      "Install pi (the coding agent), then try again."
check_tool fswatch "Install it with: brew install fswatch"
check_tool jq      "Install it with: brew install jq"

if ! rex whoami >/dev/null 2>&1; then
  echo "Error: the Rex server is not running or cannot be reached." >&2
  echo "       Start Rex, then try again. Check with: rex whoami" >&2
  exit 1
fi

# Prints a message with the current time, for example "[2026-12-09 14:05:09] Got ticket."
log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

# ---------------------------------------------------------------
# Create the folders the watcher uses
# ---------------------------------------------------------------

mkdir -p "$PI_DIR/inbox" "$PI_DIR/outbox" "$PI_DIR/working" "$PI_DIR/archive"

# Every ticket gets a tab in one Rex session for this project, named
# "watch-<folder>". Rex makes a new session with one window and one terminal,
# so the first ticket creates the session with its own tab as that window.
# That way no empty shell is left behind. Later tickets add tabs to it.
WATCH_SESSION_LABEL="watch-$(basename "$PROJECT")"

# Opens a tab for one ticket in the watch session. The session is looked up
# on every ticket, because the user may have closed it in the Rex app.
open_ticket_tab() {
  local tab_name="$1" run_path="$2" id
  id="$(rex ls --json | jq -r --arg l "$WATCH_SESSION_LABEL" '[.sessions[] | select(.label == $l)][0].session_id // empty')" || return 1
  if [ -n "$id" ]; then
    rex window new -s "$id" "$tab_name" -c "$PROJECT" --focus=false -- bash "$run_path" >/dev/null
  else
    rex new "$WATCH_SESSION_LABEL" -c "$PROJECT" --window "$tab_name" -- bash "$run_path" >/dev/null
  fi
}

log "Ready. Tickets open as tabs in Rex session '$WATCH_SESSION_LABEL'. The session is created when the first ticket arrives. Open it in the Rex app to see them."
log "Drop a .md ticket into that folder. Press Ctrl-C to stop."
echo

# ---------------------------------------------------------------
# Picking a workflow
# ---------------------------------------------------------------

# Asks pi which workflow fits the ticket. Prints "generic",
# or nothing if pi's answer was not understood.
ask_dispatcher() {
  local ticket_path="$1"
  local reply_path="${ticket_path%.md}.dispatch.txt"

  # Save everything pi says to a file so you can read it later.
  # "< /dev/null" stops pi from waiting for keyboard input.
  if [ -n "$DISPATCH_MODEL" ]; then
    pi --print --model "$DISPATCH_MODEL" \
      --append-system-prompt "$SCRIPT_DIR/dispatch.md" \
      "Ticket: $(cat "$ticket_path")" < /dev/null > "$reply_path" 2>&1
  else
    pi --print \
      --append-system-prompt "$SCRIPT_DIR/dispatch.md" \
      "Ticket: $(cat "$ticket_path")" < /dev/null > "$reply_path" 2>&1
  fi

  # Pick out the line that starts with "WORKFLOW: " and keep just the name.
  grep '^WORKFLOW: ' "$reply_path" | head -1 | sed 's/^WORKFLOW: //; s/ *$//'
}

# Reads "workflow: <name>" from the ticket's frontmatter. Frontmatter is the
# block between the first two "---" lines at the top of the file.
# Prints the name, or nothing if the line is missing or the name is unknown.
frontmatter_workflow() {
  local ticket_path="$1" value
  value="$(awk '
    NR == 1 && $0 != "---" { exit }
    NR > 1 && $0 == "---" { exit }
    NR > 1 && /^workflow:[ \t]*/ { sub(/^workflow:[ \t]*/, ""); sub(/[ \t]+$/, ""); print; exit }
  ' "$ticket_path")"
  case "$value" in
    generic) printf '%s\n' "$value" ;;
    *) ;;
  esac
}

# ---------------------------------------------------------------
# Handling one ticket
# ---------------------------------------------------------------

handle_ticket() {
  local file_name="$1"                       # for example "t1.md"
  local stem="${file_name%.md}"              # for example "t1"
  local ticket_path="$PI_DIR/working/$file_name"
  local log_path="$PI_DIR/working/$stem.log"
  local workflow instruction

  # Step 1: move the ticket out of the outbox so it is only handled once.
  # If the move fails, another copy already took it, so stop here.
  mv "$PI_DIR/outbox/$file_name" "$ticket_path" || return
  log "[$file_name] Got ticket."

  # Step 2: choose the workflow.
  workflow="$(frontmatter_workflow "$ticket_path")"
  if [ -n "$workflow" ]; then
    log "[$file_name] Workflow from frontmatter: $workflow"
  else
    log "[$file_name] No workflow in frontmatter. Asking pi to pick one..."
    workflow="$(ask_dispatcher "$ticket_path")"
    if [ -n "$workflow" ]; then
      log "[$file_name] Workflow picked by pi: $workflow"
    fi
  fi

  # Pick the instruction that goes to pi with the ticket.
  if [ "$workflow" = "generic" ]; then
    instruction="Start each agent with the subagent tool. Do not close any agent, and leave every agent open so the user can view it. Report the result. Ticket:"
  else
    # No workflow could be chosen. Send the ticket to the inbox for a person.
    mv "$ticket_path" "$PI_DIR/inbox/$file_name"
    echo "Could not pick a workflow. pi said: '$workflow'" > "$PI_DIR/inbox/$stem.note.md"
    log "[$file_name] Could not pick a workflow. Moved to inbox/ for a person to check."
    return
  fi

  # Step 3: open a tab in the Rex session for this ticket. The name is
  # lowercase letters, digits, "-" and "_".
  local term_name
  term_name="$(printf '%s-%s-%s' "$workflow" "$stem" "$(date +%H%M%S)" \
    | tr 'A-Z' 'a-z' | tr -c 'a-z0-9_-' '-' | cut -c1-32)"

  # The command is written to a script file, so the terminal starts with a
  # short command line and the full instruction stays in the file.
  local run_path="$PI_DIR/working/$stem.run.sh"
  local finish_steps="cp '$log_path' '$PI_DIR/inbox/$stem.result.md'; mv '$ticket_path' '$PI_DIR/archive/$file_name'; mv '$log_path' '$PI_DIR/archive/$stem.log'; mv '$run_path' '$PI_DIR/archive/'; osascript -e 'display notification \"Results are in .pi/inbox/\" with title \"Ticket done: $file_name\"' >/dev/null 2>&1; echo; echo 'Run finished. Results are in .pi/inbox/. This tab stays open; close it when you are done.'; exec \"\$SHELL\""
  printf '%s\n' "bash '$SCRIPT_DIR/worker.sh' '$workflow' '$ticket_path' '$log_path' '$instruction' '$PROJECT'; $finish_steps" > "$run_path"

  # The tab starts in the project folder and keeps focus where it is. After the
  # run, the tab keeps a shell, so you can read the output and close it yourself.
  open_ticket_tab "$term_name" "$run_path" || {
    log "[$file_name] Error: could not open a tab in Rex session '$WATCH_SESSION_LABEL'."
    return
  }
  log "[$file_name] Opened tab '$term_name' in Rex session '$WATCH_SESSION_LABEL'."
}

# ---------------------------------------------------------------
# Main loop: wait for new tickets in the outbox
# ---------------------------------------------------------------

# fswatch reports each changed file. Paths end with a "null" character (-0),
# so file names with spaces still work.
fswatch -0 "$PI_DIR/outbox" | while IFS= read -r -d '' changed_path; do
  case "$changed_path" in
    *.md)
      # Skip events for files that were already moved out of the outbox.
      if [ -f "$changed_path" ]; then
        handle_ticket "$(basename "$changed_path")"
      fi
      ;;
  esac
done
