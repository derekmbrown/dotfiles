# Pi Ticket Workflow: Watcher and Dispatcher (v1)

Status: approved (2026-12-08)

## Intent

Let the human drop ticket files into a per-project outbox and have Pi route each ticket to the right workflow with no manual launching. The human reviews results in `inbox/`.

## Goals

- Tickets placed in `.pi/outbox/` are picked up automatically.
- A cheap-model dispatcher decides which workflow a ticket needs.
- The matching worker runs in its own tmux window.
- Results land in `.pi/inbox/` for the human, or `.pi/outbox/` for another agent.

## Non-goals (v1)

- Parallel fan-out to several workers.
- Agent-to-agent chaining.
- Automatic retries.

## Anti-goals

- Running any workflow the dispatcher names that isn't on the known list.
- Silent failures. Every ticket leaves a log and a visible result.

## Constraints

- macOS, zsh, tmux, Neovim, podman in use. No Pi packages for orchestration.
- `fswatch` for file events. `pi --print --prompt-template` for dispatch.
- No fabric. `.pi/fabric/` is untracked and out of scope.

## Approach (chosen)

Option 1: watcher + dispatcher only. `fswatch` triggers a cheap-model `pi --print` run that prints one routing line, `WORKFLOW: <name>`. `watch.sh` maps that name to a worker command and opens it in a tmux window. Rejected: dispatcher-writes-plan (manual step remains); full pipeline now (too much to debug before the basic loop works).

## Design

**Layout (dotfiles):**
- `pi/workflow/watch.sh`: fswatch loop, dispatch, tmux launch.
- `pi/workflow/dispatch.md`: prompt template for the dispatcher.
- `pi/workflow/workflows.conf`: map of workflow name to worker command.

**Layout (per project):** `.pi/inbox/`, `.pi/outbox/`, `.pi/working/`.

**Flow:**
1. Human moves `ticket.md` into `.pi/outbox/`.
2. `watch.sh` sees the file and moves it to `.pi/working/`.
3. Dispatcher runs and prints `WORKFLOW: <name>`.
4. `watch.sh` looks up `<name>` in `workflows.conf` and opens a tmux window running the worker with the ticket.
5. Worker writes its result to `.pi/inbox/` (for the human) or `.pi/outbox/` (for another agent).

**Guardrails:**
- Unknown or missing `WORKFLOW:` line: move the ticket to `.pi/inbox/` with a note. Run nothing.
- Each run logs to `.pi/working/<ticket>.log`.

## Calls made without asking (my defaults)

- Scripts live in dotfiles, runtime dirs live in each project.
- Tickets are plain markdown files.
- Dispatcher model is set in `dispatch.md` or the script, not hardcoded in multiple places.

## Left to the builder

- Exact fswatch flags and debounce.
- tmux window naming.
- Dispatcher prompt wording.
