import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { readdir, readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { basename, join } from "node:path";

// Why this exists: pi-rex-adapter always splits a pane 50/50. With three agent
// panes, the newest gets half the width and the other two get a quarter each.
// After a subagent starts, this sets every pane in the agent tab to equal width.

type Layout = {
  block_id?: string;
  split?: { direction: "horizontal" | "vertical"; before: Layout; after: Layout };
};

type Border = { before: string; after: string; ratio: number };

// How many columns a layout takes up.
// Side-by-side parts add up. Stacked parts share columns, so the wider one counts.
function width(node: Layout): number {
  if (node.block_id) return 1;
  const { direction, before, after } = node.split!;
  return direction === "horizontal" ? width(before) + width(after) : Math.max(width(before), width(after));
}

// The pane on the left or right edge of a layout.
function edge(node: Layout, side: "left" | "right"): string | undefined {
  if (node.block_id) return node.block_id;
  const { direction, before, after } = node.split!;
  if (direction === "horizontal") return edge(side === "left" ? before : after, side);
  return edge(before, side) ?? edge(after, side);
}

// Every side-by-side border, with the ratio that gives both sides equal width.
function borders(node: Layout, out: Border[] = []): Border[] {
  if (!node.split) return out;
  const { direction, before, after } = node.split;
  if (direction === "horizontal") {
    const left = edge(before, "right");
    const right = edge(after, "left");
    const total = width(before) + width(after);
    if (left && right) out.push({ before: left, after: right, ratio: width(before) / total });
  }
  borders(before, out);
  borders(after, out);
  return out;
}

async function rex(pi: ExtensionAPI, args: string[]): Promise<string | undefined> {
  const result = await pi.exec("rex", args, { timeout: 15_000 });
  return result.code === 0 ? result.stdout : undefined;
}

// Agent windows in this Rex session, found from pi-rex-adapter's run records.
async function agentWindows(session: string): Promise<Set<string>> {
  const agentDir = process.env.PI_CODING_AGENT_DIR?.replace(/^~(?=$|\/)/, homedir()) ?? join(homedir(), ".pi", "agent");
  const files = await readdir(join(agentDir, "sessions"), { recursive: true }).catch(() => [] as string[]);
  const windows = new Set<string>();
  for (const file of files) {
    if (!file.includes("rex-adapter") || basename(file) !== "run.json") continue;
    try {
      const rec = JSON.parse(await readFile(join(agentDir, "sessions", file), "utf8"));
      if (rec.rexSession === session && !rec.closed && rec.layout?.role === "agents" && rec.layout.window) {
        windows.add(rec.layout.window);
      }
    } catch {
      // Not a readable run record. Skip it.
    }
  }
  return windows;
}

let running = false;

async function balance(pi: ExtensionAPI): Promise<void> {
  const myPane = process.env.REX_BLOCK;
  if (running || !myPane) return;
  running = true;
  try {
    const block = await rex(pi, ["block", "inspect", myPane, "--json"]);
    const session = block && JSON.parse(block).session_id;
    if (!session) return;

    const windows = await agentWindows(session);
    if (windows.size === 0) return;

    const view = await rex(pi, ["api", "call", "session.view", "-s", session]);
    if (!view) return;
    for (const win of JSON.parse(view).windows ?? []) {
      if (!windows.has(win.window_id)) continue;
      for (const layer of win.layers ?? []) {
        if (layer.kind !== "tiled" || !layer.layout) continue;
        for (const border of borders(layer.layout)) {
          await rex(pi, ["api", "call", "session.resize_pane", JSON.stringify({
            session_id: session, direction: "horizontal",
            before_block_id: border.before, after_block_id: border.after, ratio: border.ratio,
          })]);
        }
      }
    }
  } catch {
    // Best effort. A failure here must not disturb the agent.
  } finally {
    running = false;
  }
}

export default function (pi: ExtensionAPI) {
  pi.on("tool_result", (event) => {
    if (event.toolName !== "subagent") return;
    // The new pane can appear a moment after the tool returns, so check a few times.
    for (const delay of [0, 1500, 5000]) setTimeout(() => void balance(pi), delay);
  });
}
