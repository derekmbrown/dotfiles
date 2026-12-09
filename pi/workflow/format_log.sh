#!/usr/bin/env bash
# Reads pi's JSON event stream from stdin and prints a readable log.
#
# Each line of input is one event from "pi --mode json".
# This prints one readable line for each:
#   [tool]      a command or file action the agent started
#   [result]    what that action returned
#   [prompt]    the prompt the agent was given
#   [assistant] text the agent wrote
#
# Needs jq (brew install jq). Lines that are not JSON are skipped.

jq -R -r --unbuffered '
  fromjson? // empty
  | if .type == "tool_execution_start" then
      "[tool] \(.toolName): \(.args | tojson | .[0:200])"
    elif .type == "tool_execution_end" then
      "[result] \(if .isError then "error" else "ok" end): \((.result.content[0].text // "") | if test("[^[:space:]]") then (split("\n")[0] | .[0:200]) else "(no output)" end)"
    elif .type == "message_end" and .message.role == "user" then
      .message.content[]? | select(.type == "text") | "[prompt] \(.text)"
    elif .type == "message_end" and .message.role == "assistant" then
      .message.content[]? | select(.type == "text" and (.text | test("[^[:space:]]"))) | "[assistant] \(.text)"
    else
      empty
    end
'
