#!/usr/bin/env bash
# watch.sh: watches a project's .pi/outbox/ folder. For each new ticket
# (a .md file), it opens a tab in Rex where pi works on the ticket.
#
# HOW TO USE IT
#   1. Make sure Rex is running (check with: rex whoami).
#   2. Run this, and leave the terminal open:
#        pi/workflow/watch.sh /path/to/your/project
#      (If you leave out the path, the current folder is used.)
#      Press Ctrl-C to stop.
#   3. Put a .md ticket into <project>/.pi/outbox/.
#
# WHAT HAPPENS
#   1. The ticket moves from outbox/ to working/.
#   2. A tab opens in the Rex session "watch-<project folder>" and runs worker.sh.
#   3. pi works on the ticket in that tab. When you exit pi, worker.sh saves
#      the log to inbox/, moves the ticket to archive/, and shows a notification.
#
# OPTIONS
#   -h, --help   Show this help and exit.

set -u

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
  exit 0
fi

# ---------------------------------------------------------------
# Settings
# ---------------------------------------------------------------

PROJECT="${1:-$PWD}"
if [ ! -d "$PROJECT" ]; then
  echo "Error: project folder not found: $PROJECT" >&2
  exit 1
fi
PROJECT="$(cd "$PROJECT" && pwd)"
PI_DIR="$PROJECT/.pi"
WORKER="$(cd "$(dirname "$0")" && pwd)/worker.sh"

# All tickets for this project share one Rex session.
SESSION="watch-$(basename "$PROJECT")"

# ---------------------------------------------------------------
# Check that everything is installed and running
# ---------------------------------------------------------------

for tool in rex pi fswatch jq; do
  command -v "$tool" >/dev/null || { echo "Error: '$tool' is not installed." >&2; exit 1; }
done
rex whoami >/dev/null 2>&1 || { echo "Error: Rex is not running. Start it, then try again." >&2; exit 1; }

mkdir -p "$PI_DIR/outbox" "$PI_DIR/working" "$PI_DIR/inbox" "$PI_DIR/archive"

echo "Watching $PI_DIR/outbox/ for tickets."
echo "Each ticket opens a tab in Rex session '$SESSION'. Press Ctrl-C to stop."
echo

# ---------------------------------------------------------------
# Functions
# ---------------------------------------------------------------

# Opens a tab in the project's Rex session. The session is created the
# first time. The session is looked up each time, in case it was closed.
open_tab() {
  local name="$1"
  shift
  local id
  id="$(rex ls --json < /dev/null | jq -r --arg l "$SESSION" \
    '[.sessions[] | select(.label == $l)][0].session_id // empty')" || return 1

  if [ -n "$id" ]; then
    rex window new -s "$id" "$name" -c "$PROJECT" --focus=false -- "$@" < /dev/null >/dev/null
  else
    rex new "$SESSION" -c "$PROJECT" --window "$name" -- "$@" < /dev/null >/dev/null
  fi
}

# Handles one ticket file, for example "t1.md".
handle_ticket() {
  local file="$1"
  local stem="${file%.md}"
  local tab_name

  # Move the ticket out of outbox/ so it is only handled once.
  if ! mv "$PI_DIR/outbox/$file" "$PI_DIR/working/$file"; then
    echo "Error: could not move $file out of outbox/." >&2
    return
  fi
  echo "[$(date '+%H:%M:%S')] Got ticket: $file"

  # Tab names can only use letters, numbers, "-" and "_".
  tab_name="$(printf '%s' "$stem" | tr -c 'A-Za-z0-9_-' '-')"

  if open_tab "$tab_name" bash "$WORKER" "$PI_DIR/working/$file" "$PROJECT"; then
    echo "  Opened tab '$tab_name'."
  else
    echo "  Error: could not open a tab. The ticket is still in working/." >&2
  fi
}

# ---------------------------------------------------------------
# Main loop: wait for new tickets
# ---------------------------------------------------------------

# fswatch prints each changed path, ending with a null character (-0),
# so file names with spaces still work.
fswatch -0 "$PI_DIR/outbox" | while IFS= read -r -d '' path; do
  case "$path" in
    *.md)
      # Skip events for files that were already moved out of outbox/.
      if [ -f "$path" ]; then
        handle_ticket "$(basename "$path")"
      fi
      ;;
  esac
done
