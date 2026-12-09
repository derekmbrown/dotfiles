#!/usr/bin/env bash
# Watches a project's .pi/outbox folder.
#
# When you put a ticket (a .md file) in the outbox:
#   1. The ticket is moved to .pi/working/
#   2. A dispatcher reads it and picks a workflow ("review" or "generic")
#   3. The workflow runs in a new tmux window
#   4. When it finishes, the result goes to .pi/inbox/ and the ticket
#      is moved to .pi/archive/
#
# Usage:
#   watch.sh [project_dir]
#   (project_dir defaults to the folder you are in)

# ---------------------------------------------------------------
# Settings
# ---------------------------------------------------------------

# Where this script lives (so we can find worker.sh and dispatch.md)
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# The project we are watching
PROJECT="$(cd "${1:-$PWD}" && pwd)"
PI_DIR="$PROJECT/.pi"

# The cheap model for routing. Leave empty to use pi's default model.
# You can override it with: PI_DISPATCH_MODEL=some-model watch.sh
DISPATCH_MODEL="${PI_DISPATCH_MODEL:-}"

# ---------------------------------------------------------------
# Make sure we are inside tmux
# ---------------------------------------------------------------

# Worker windows are created with tmux, so the watcher has to run inside a
# tmux session. If we are not in one, start (or join) a session named after
# the project, for example "pi-myproject", and run this script there instead.
if [ -z "${TMUX:-}" ]; then
  # Session names can't contain "." or ":", so replace them with "_".
  PROJECT_NAME="$(printf '%s' "$(basename "$PROJECT")" | tr -c 'A-Za-z0-9_-' '_')"
  exec tmux new-session -A -s "pi-$PROJECT_NAME" "bash '$SCRIPT_DIR/watch.sh' '$PROJECT'"
fi

# ---------------------------------------------------------------
# Setup
# ---------------------------------------------------------------

# The name of the tmux session this watcher is running in.
# Worker windows are added to this session.
TMUX_SESSION="$(tmux display-message -p '#S')"

mkdir -p "$PI_DIR/inbox" "$PI_DIR/outbox" "$PI_DIR/working" "$PI_DIR/archive"
echo "Watching $PI_DIR/outbox (Ctrl-C to stop)"

# ---------------------------------------------------------------
# Step 2: ask the dispatcher which workflow to use
# ---------------------------------------------------------------

# Prints the workflow name (for example "review"), or nothing if
# the dispatcher's answer was not understood.
ask_dispatcher() {
  local ticket_path="$1"
  local reply_path="${ticket_path%.md}.dispatch.txt"

  # Run pi and save everything it says to a file, so we can look at it later.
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

  # Find the line that starts with "WORKFLOW: " and keep only the name.
  grep '^WORKFLOW: ' "$reply_path" | head -1 | sed 's/^WORKFLOW: //; s/ *$//'
}

# ---------------------------------------------------------------
# Steps 1-4: handle one ticket
# ---------------------------------------------------------------

handle_ticket() {
  local file_name="$1"                       # for example "t1.md"
  local stem="${file_name%.md}"              # for example "t1"
  local ticket_path="$PI_DIR/working/$file_name"
  local log_path="$PI_DIR/working/$stem.log"
  local workflow instruction finish_steps

  # Step 1: move the ticket out of the outbox, so it is only handled once.
  # If the move fails, someone else already took it. Stop here.
  mv "$PI_DIR/outbox/$file_name" "$ticket_path" || return
  echo "Got ticket: $file_name. Asking dispatcher..."

  # Step 2: ask the dispatcher
  workflow="$(ask_dispatcher "$ticket_path")"
  echo "Dispatcher picked: '$workflow'"

  # Choose the instruction for the workflow
  if [ "$workflow" = "review" ]; then
    instruction="Review this ticket:"
  elif [ "$workflow" = "generic" ]; then
    instruction="Do this ticket:"
  else
    # Nothing matched. Send the ticket to the inbox so a human can look at it.
    mv "$ticket_path" "$PI_DIR/inbox/$file_name"
    echo "Could not route this ticket. Dispatcher said: '$workflow'" > "$PI_DIR/inbox/$stem.note.md"
    return
  fi

  # Step 3 and 4: run the worker in a new tmux window.
  # When the worker finishes, copy its log to the inbox and archive the ticket.
  finish_steps="cp '$log_path' '$PI_DIR/inbox/$stem.result.md'; mv '$ticket_path' '$PI_DIR/archive/$file_name'; mv '$log_path' '$PI_DIR/archive/$stem.log'; mv '$PI_DIR/working/$stem.events.jsonl' '$PI_DIR/archive/'; echo; echo 'Done. Press Enter to close this window.'; read -r _"

  # New window in the watcher's session, named after the workflow, ticket, and time.
  # -d keeps your view on the current window instead of switching to the new one.
  local window_name="$workflow-$stem-$(date +%H%M%S)"
  tmux new-window -d -t "$TMUX_SESSION" -n "$window_name" \
    "bash '$SCRIPT_DIR/worker.sh' '$workflow' '$ticket_path' '$log_path' '$instruction' '$PROJECT'; $finish_steps"
  echo "Started tmux window: $window_name"
}

# ---------------------------------------------------------------
# Main loop: wait for new files in the outbox
# ---------------------------------------------------------------

# fswatch prints the path of each changed file, ending each path with a
# special "null" character (-0), so file names with spaces still work.
fswatch -0 "$PI_DIR/outbox" | while IFS= read -r -d '' changed_path; do
  # Only handle .md files
  case "$changed_path" in
    *.md)
      # Skip events for files that were already moved out of the outbox
      if [ -f "$changed_path" ]; then
        handle_ticket "$(basename "$changed_path")"
      fi
      ;;
  esac
done
