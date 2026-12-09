#!/usr/bin/env bash
# watch.sh: waits for tickets. Each ticket opens a Herdr tab with a pi session
# that works on it. Agents that pi spawns open as more tabs in the same workspace.
#
# HOW TO USE IT
#   1. Start Herdr (run `herdr` in a terminal) so the Herdr server is running.
#   2. In a regular terminal, run:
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
#   3. A new Herdr tab opens with pi working on the ticket, using the
#      instruction "Ask the herd to do this ticket". The Shepherd extension
#      spawns the agents, and each one opens as its own tab in the same
#      workspace. You can use any of these tabs.
#   4. When you exit the main pi session, the log is copied to .pi/inbox/, the
#      ticket goes to .pi/archive/, the tab is renamed "done-<ticket>", and you
#      get a Herdr notification. The tab stays open until you close it.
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

check_tool herdr "Install Herdr from https://herdr.dev, then open it once."

check_tool pi    "Install pi (the coding agent), then try again."
check_tool fswatch "Install it with: brew install fswatch"
check_tool jq    "Install it with: brew install jq"

if ! herdr status server >/dev/null 2>&1; then
  echo "Error: the Herdr server is not running." >&2
  echo "       Start Herdr by running 'herdr' in a terminal, then try again." >&2
  exit 1
fi

# Prints a message with the current time, for example "[14:05:09] Got ticket."
log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

# ---------------------------------------------------------------
# Create the folders the watcher uses
# ---------------------------------------------------------------

mkdir -p "$PI_DIR/inbox" "$PI_DIR/outbox" "$PI_DIR/working" "$PI_DIR/archive"

log "Ready. Watching: $PI_DIR/outbox"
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
  local workflow instruction finish_steps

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
    instruction="Ask the herd to do this ticket. Spawn every agent in a new Herdr tab (placement \"tab\"). Do not call shepherd_close on any agent, and leave every agent open so the user can view it. Report the result. Ticket:"
  else
    # No workflow could be chosen. Send the ticket to the inbox for a person.
    mv "$ticket_path" "$PI_DIR/inbox/$file_name"
    echo "Could not pick a workflow. pi said: '$workflow'" > "$PI_DIR/inbox/$stem.note.md"
    log "[$file_name] Could not pick a workflow. Moved to inbox/ for a person to check."
    return
  fi

  # Step 3: open a new Herdr tab for this ticket. The tab is named after the
  # workflow, ticket, and time. It is created in the background (no focus).
  local tab_name="$workflow-$stem-$(date +%H%M%S)"
  local tab_json tab_id pane_id
  tab_json="$(herdr tab create --cwd "$PROJECT" --label "$tab_name" --no-focus)" || return
  tab_id="$(printf '%s' "$tab_json" | jq -r '.result.tab.tab_id')"
  pane_id="$(printf '%s' "$tab_json" | jq -r '.result.root_pane.pane_id')"
  if [ -z "$pane_id" ] || [ "$pane_id" = "null" ]; then
    log "[$file_name] Error: could not create a Herdr tab. Is the Herdr server running?"
    return
  fi

  # Step 4: when the main pi session exits, copy the log to the inbox, archive
  # the ticket, relabel the tab as done, and send a notification. The tab stays
  # open so you can still read it.
  local run_path="$PI_DIR/working/$stem.run.sh"
  local finish_steps="cp '$log_path' '$PI_DIR/inbox/$stem.result.md'; mv '$ticket_path' '$PI_DIR/archive/$file_name'; mv '$log_path' '$PI_DIR/archive/$stem.log'; mv '$run_path' '$PI_DIR/archive/'; herdr tab rename '$tab_id' 'done-$stem' >/dev/null; herdr notification show 'Ticket done: $file_name' --body 'Results are in .pi/inbox/' --position top-right --sound done >/dev/null; echo; echo 'Run finished. Results are in .pi/inbox/. This tab stays open; close it when you are done.'"

  # The full command is long. Terminals reject long typed lines (about 1,024
  # bytes), so write it to a script file and type only a short command that
  # runs that file.
  local worker_cmd="bash '$SCRIPT_DIR/worker.sh' '$workflow' '$ticket_path' '$log_path' '$instruction' '$PROJECT'; $finish_steps"
  printf '%s\n' "$worker_cmd" > "$run_path"
  herdr pane run "$pane_id" "bash '$run_path'" >/dev/null
  log "[$file_name] Opened Herdr tab '$tab_name' for the main prompt. Shepherd agents open as tabs beside it."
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
