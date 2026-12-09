#!/usr/bin/env bash
# worker.sh: runs one ticket in an interactive pi session and records the run.
#
# You don't need to run this yourself. watch.sh runs it in a Herdr tab.
#
# WHAT IT DOES
#   1. Writes a header to the log (workflow, ticket, start time).
#   2. Opens pi in this tab with the ticket as the first message.
#      You can talk to pi here. Exit pi (type /quit or press Ctrl-D) to finish.
#   3. Writes a footer to the log (finish time, duration, exit code).
#   4. Adds one line to .pi/archive/runs.csv.
#
# Usage: worker.sh <workflow> <ticket_path> <log_path> <instruction> <project_dir>

# ---------------------------------------------------------------
# The five values watch.sh passes in
# ---------------------------------------------------------------

WORKFLOW_NAME="$1"      # for example "generic"
TICKET_PATH="$2"        # the ticket file, for example .pi/working/t1.md
LOG_PATH="$3"           # where the log is saved, for example .pi/working/t1.log
INSTRUCTION="$4"        # the instruction that goes to pi before the ticket
PROJECT_DIR="$5"        # the project folder

RUNS_CSV="$PROJECT_DIR/.pi/archive/runs.csv"

# ---------------------------------------------------------------
# Step 1: write the log header
# ---------------------------------------------------------------

START_TIME=$(date +%s)

{
  echo "workflow:     $WORKFLOW_NAME"
  echo "ticket:       $(basename "$TICKET_PATH")"
  echo "ticket words: $(wc -w < "$TICKET_PATH" | tr -d ' ')"
  echo "started:      $(date '+%Y-%m-%d %H:%M:%S')"
  echo "---"
} > "$LOG_PATH"

# ---------------------------------------------------------------
# Step 2: open pi with the ticket, in this tab
# ---------------------------------------------------------------

# Work inside the project so pi sees its files.
cd "$PROJECT_DIR" || { echo "Error: cannot open project folder: $PROJECT_DIR" >&2; exit 1; }

echo "============================================================"
echo " Workflow: $WORKFLOW_NAME"
echo " Ticket:   $(basename "$TICKET_PATH")"
echo " pi is starting with the ticket. Talk to it here."
echo " When you are finished, exit pi (type /quit or press Ctrl-D)."
echo "============================================================"
echo

pi "$INSTRUCTION $(cat "$TICKET_PATH")"
EXIT_CODE=$?

# ---------------------------------------------------------------
# Step 3: write the log footer
# ---------------------------------------------------------------

END_TIME=$(date +%s)
DURATION=$((END_TIME - START_TIME))

{
  echo "---"
  echo "finished:     $(date '+%Y-%m-%d %H:%M:%S')"
  echo "duration:     ${DURATION}s"
  echo "exit code:    $EXIT_CODE"
  echo "log words:    $(wc -w < "$LOG_PATH" | tr -d ' ')"
} >> "$LOG_PATH"

# ---------------------------------------------------------------
# Step 4: add a line to runs.csv
# ---------------------------------------------------------------

# Create the file with a header row the first time.
if [ ! -f "$RUNS_CSV" ]; then
  echo "finished,ticket,workflow,duration_s,exit_code" > "$RUNS_CSV"
fi

echo "$(date '+%Y-%m-%d %H:%M:%S'),$(basename "$TICKET_PATH"),$WORKFLOW_NAME,$DURATION,$EXIT_CODE" >> "$RUNS_CSV"
