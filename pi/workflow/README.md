# Pi ticket workflow

Drop a ticket into a project's `.pi/outbox/` folder. The watcher picks a
workflow for it and opens a tab in a Rex session for that workflow. Agents it spawns open as more panes in Rex tabs, via the subagent tool.

## Folders

Each project gets these folders:

- `.pi/outbox/`: put new tickets (`.md` files) here.
- `.pi/working/`: tickets being worked on, plus logs. Anything left here for a long time is stuck.
- `.pi/inbox/`: results for you (`<ticket>.result.md`). Tickets that couldn't be routed also land here, with a `.note.md` explaining why.
- `.pi/archive/`: finished tickets, their logs, and `runs.csv` (one line per run).

## Run stats

Each log in `.pi/working/` (and later `archive/`) has a header and footer with the workflow, ticket size, start and finish times, duration, exit code, and log size.

`archive/runs.csv` gets one line per run, for comparing runs:

    finished,ticket,workflow,duration_s,exit_code

## Start the watcher

    pi/workflow/watch.sh /path/to/project

You need `fswatch`, `jq`, `rex` (with the Rex server running), and `pi` installed. Each project gets one Rex session named `watch-<folder>`; open it in the Rex app to see the tabs.

To use a cheaper model for routing, set `PI_DISPATCH_MODEL` first:

    PI_DISPATCH_MODEL=some-cheap-model pi/workflow/watch.sh /path/to/project

## Add a workflow

1. In `watch.sh`, add a branch to the first `case` that sets the instruction for the worker, for example `summarize) instruction="Summarize this ticket:" ;;`.
2. In `dispatch.md`, add a line describing it, so the dispatcher can pick it.

Only one workflow exists right now: `generic` (does whatever the ticket asks). It is also the fallback when the dispatcher runs.

## Picking a workflow with frontmatter

Add a `workflow:` line to the ticket's frontmatter to skip the dispatcher model call:

```
---
workflow: generic
---
Please review ticket TCSS-18445 in Jira.
```

Use `generic`. If the line is missing or the name is unknown, the dispatcher decides as before.
