#!/usr/bin/env bash
# worker.sh: runs one ticket in pi, in a Rex tab. watch.sh starts it.
# Exit pi (/quit or Ctrl-D) when done. Then it saves the log to inbox/,
# moves the ticket to archive/, and keeps the tab open.
#
# Usage: worker.sh <ticket_path> <project_dir>

set -u

TICKET_PATH="${1:?usage: worker.sh <ticket_path> <project_dir>}"
PROJECT_DIR="${2:?usage: worker.sh <ticket_path> <project_dir>}"

TICKET="$(basename "$TICKET_PATH")"
STEM="${TICKET%.md}"
PI_DIR="$PROJECT_DIR/.pi"
LOG_PATH="$PI_DIR/working/$STEM.log"
RUNS_CSV="$PI_DIR/archive/runs.csv"

INSTRUCTION="Use the subagent tool for each agent. Leave all agents open. Ticket:"

# ---------------------------------------------------------------
# 1. Log header
# ---------------------------------------------------------------

START_TIME=$(date +%s)
PROMPT="$INSTRUCTION $(cat "$TICKET_PATH")"

# %q writes the exact command in a form you can copy and run again.
{
  echo "ticket:   $TICKET"
  echo "started:  $(date '+%Y-%m-%d %H:%M:%S')"
  printf 'command:  pi %q\n' "$PROMPT"
  echo "---"
} > "$LOG_PATH"

# ---------------------------------------------------------------
# 2. Run pi
# ---------------------------------------------------------------

cd "$PROJECT_DIR" || { echo "Error: cannot open $PROJECT_DIR" >&2; exit 1; }

echo "Ticket: $TICKET"
echo "pi is starting with the ticket. Talk to it here."
echo "When you are finished, exit pi (type /quit or press Ctrl-D)."
echo

pi "$PROMPT"
EXIT_CODE=$?

# ---------------------------------------------------------------
# 3. Log footer and runs.csv
# ---------------------------------------------------------------

DURATION=$(( $(date +%s) - START_TIME ))

{
  echo "---"
  echo "finished: $(date '+%Y-%m-%d %H:%M:%S')"
  echo "duration: ${DURATION}s"
  echo "exit code: $EXIT_CODE"
} >> "$LOG_PATH"

# Create the file with a header row the first time.
if [ ! -f "$RUNS_CSV" ]; then
  echo "finished,ticket,duration_s,exit_code" > "$RUNS_CSV"
fi
echo "$(date '+%Y-%m-%d %H:%M:%S'),$TICKET,$DURATION,$EXIT_CODE" >> "$RUNS_CSV"

# ---------------------------------------------------------------
# 4. Save the result and clean up
# ---------------------------------------------------------------

cp "$LOG_PATH" "$PI_DIR/inbox/$STEM.result.md" || echo "Error: could not save the result to inbox/." >&2
mv "$TICKET_PATH" "$PI_DIR/archive/$TICKET" || echo "Error: could not move the ticket to archive/." >&2
mv "$LOG_PATH" "$PI_DIR/archive/$STEM.log" || echo "Error: could not move the log to archive/." >&2

osascript -e 'display notification "Results are in .pi/inbox/" with title "Ticket done"' >/dev/null 2>&1

# ---------------------------------------------------------------
# 5. Keep the tab open
# ---------------------------------------------------------------

echo
echo "Done. Results are in .pi/inbox/. This tab stays open; close it when you are finished."
exec "$SHELL"
