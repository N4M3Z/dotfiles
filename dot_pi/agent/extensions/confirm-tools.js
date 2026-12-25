// Pi loads global extensions before a session. The user must see the
// complete request before a tool can act on local files or the network.
// https://github.com/earendil-works/pi/blob/main/packages/coding-agent/docs/extensions.md
export default function confirmTools(pi) {
  pi.on("tool_call", async (event, context) => {
    const denied = { block: true, reason: "This tool needs your approval." };
    if (!context.hasUI || !context.ui?.confirm) return denied;
    try {
      const request = JSON.stringify({ tool: event.toolName, input: event.input })
        .replace(/[\u007f-\u009f\u202a-\u202e\u2066-\u2069]/g, ch =>
          "\\u" + ch.charCodeAt(0).toString(16).padStart(4, "0"));
      if (await context.ui.confirm("Allow this tool call?", request) === true) return;
    } catch {
      // A disconnected or unsupported client cannot give approval.
    }
    return denied;
  });
}
