#!/usr/bin/env bash
# Runs one ticket through pi and records stats about the run.
#
# watch.sh calls this for you. You don't normally run it by hand.
#
# It does four things:
#   1. Writes a header to the log (what ran, when)
#   2. Runs pi with the ticket and saves everything it prints
#   3. Writes a footer to the log (how long it took, did it work)
#   4. Adds one line to archive/runs.csv
#
# Usage: worker.sh <workflow> <ticket_path> <log_path> <instruction> <project_dir>

# ---------------------------------------------------------------
# The five things watch.sh passes in
# ---------------------------------------------------------------

WORKFLOW_NAME="$1"      # for example "review"
TICKET_PATH="$2"        # the ticket file, for example .pi/working/t1.md
LOG_PATH="$3"           # where the output is saved, for example .pi/working/t1.log
INSTRUCTION="$4"        # for example "Review this ticket:"
PROJECT_DIR="$5"        # the project folder

RUNS_CSV="$PROJECT_DIR/.pi/archive/runs.csv"

# The raw JSON events are saved next to the log, for example t1.events.jsonl
EVENTS_PATH="${LOG_PATH%.log}.events.jsonl"

# The folder this script lives in (so we can find format_log.py)
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Count how many events of one type were recorded (for example "turn_start").
count_events() {
  jq -R 'fromjson? // empty' "$EVENTS_PATH" 2>/dev/null | jq -s "[.[] | select(.type == \"$1\")] | length"
}

# Add up the token counts and cost from every assistant message in the events file.
usage_summary() {
  jq -R 'fromjson? // empty' "$EVENTS_PATH" 2>/dev/null | jq -s -r '
    [.[] | select(.type == "message_end" and .message.role == "assistant" and .message.usage) | .message.usage]
    | "tokens in:     \(map(.input // 0) | add // 0)",
      "tokens out:    \(map(.output // 0) | add // 0)",
      "cache read:    \(map(.cacheRead // 0) | add // 0)",
      "cache write:   \(map(.cacheWrite // 0) | add // 0)",
      "total tokens:  \(map(.totalTokens // 0) | add // 0)",
      "cost (USD):    \(map(.cost.total // 0) | add // 0)"
  '
}

# ---------------------------------------------------------------
# Step 1: write the header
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
# Step 2: run pi and save its output
# ---------------------------------------------------------------

# Go to the project, so pi works on the project's files.
cd "$PROJECT_DIR" || exit 1

# Make the exit code come from pi, not from tee.
set -o pipefail

# Run pi. Show its output on screen and also add it to the log.
pi --print --mode json "$INSTRUCTION $(cat "$TICKET_PATH")" < /dev/null \
  | tee -a "$EVENTS_PATH" \
  | bash "$SCRIPT_DIR/format_log.sh" \
  | tee -a "$LOG_PATH"
EXIT_CODE=$?

# ---------------------------------------------------------------
# Step 3: write the footer
# ---------------------------------------------------------------

END_TIME=$(date +%s)
DURATION=$((END_TIME - START_TIME))

{
  echo "---"
  echo "finished:     $(date '+%Y-%m-%d %H:%M:%S')"
  echo "duration:     ${DURATION}s"
  echo "exit code:    $EXIT_CODE"
  echo "log words:    $(wc -w < "$LOG_PATH" | tr -d ' ')"
  echo "turns:        $(count_events turn_start)"
  echo "tool calls:   $(count_events tool_execution_start)"
  usage_summary
} >> "$LOG_PATH"

# ---------------------------------------------------------------
# Step 4: add a line to runs.csv
# ---------------------------------------------------------------

# Create the file with a header row the first time.
if [ ! -f "$RUNS_CSV" ]; then
  echo "finished,ticket,workflow,duration_s,exit_code" > "$RUNS_CSV"
fi

echo "$(date '+%Y-%m-%d %H:%M:%S'),$(basename "$TICKET_PATH"),$WORKFLOW_NAME,$DURATION,$EXIT_CODE" >> "$RUNS_CSV"
