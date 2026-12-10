import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

// Block the agent from closing Rex subagent panes. Subagents stay open and idle
// until the user closes them. The tool is blocked, not executed, so the model
// gets the reason back as an error.
const BLOCKED_TOOLS = new Set(["rex_finish"]);

export default function (pi: ExtensionAPI) {
  pi.on("tool_call", (event) => {
    if (!BLOCKED_TOOLS.has(event.toolName)) return;
    return {
      block: true,
      reason: "Rex subagents are kept open on purpose. Do not call rex_finish; leave the pane open.",
    };
  });
}
