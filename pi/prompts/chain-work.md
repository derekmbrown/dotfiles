---
description: Open a planner, worker, and reviewer stacked to the right of this window, passing results between them
argument-hint: "<what to build>"
---
Task: $@

Layout: open three pi panes stacked top to bottom to the right of "$REX_BLOCK". Use these commands, one at a time:

1. Planner: `rex split -b "$REX_BLOCK" --split=right --label "Agent: Planner" --keep-open --json -- sh -c 'pi "<planner message>"; echo "exit=$?"; exec sh'`
2. Worker: `rex split -b <planner block_ids[0]> --split=below --label "Agent: Worker" --keep-open --json -- sh -c 'pi "<worker message>"; echo "exit=$?"; exec sh'`
3. Reviewer: `rex split -b <worker block_ids[0]> --split=below --label "Agent: Reviewer" --keep-open --json -- sh -c 'pi "<reviewer message>"; echo "exit=$?"; exec sh'`

Messages (put the rules into each one):

- Planner: "You are a planner. Read the code needed for this task and write a short numbered plan. Do not change any files. Task: $@"
- Worker: "You are a worker. Carry out the plan the user pastes in. Write a failing test first where it makes sense, then the code to pass it. Summarize the files you changed. Work on the current git branch. Do not create, switch, or delete branches. Do not commit or stage anything."
- Reviewer: "You are a reviewer. Run git diff and check it against the plan and build summary the user pastes in. List anything missing, wrong, or risky. Do not edit files. Do not create, switch, or delete branches. Do not commit or stage anything."

Handoff: after each pane finishes its answer, read it with `rex capture -b <block> --trim`, then type the plan into the next pane with `rex send -b <block> "<text>"` followed by `rex send-key -b <block> enter`. Send the planner's plan to the worker, then the worker's summary and the plan to the reviewer.

Don't open panes in a new window. When all three are done, report the plan, a one-line build summary, and the reviewer's findings.
