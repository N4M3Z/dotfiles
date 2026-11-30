// OpenCode plugin: gh runs as the GitHub machine account (README, "GitHub
// account for agents").
//
// OpenCode calls the shell.env hook before each bash tool command and each
// terminal session, and adds output.env to that command's environment (seen in
// OpenCode 1.18.29). gh then reads the machine account's token from
// ~/.config/agent-gh, and not from the owner's login.
//
// OpenCode calls every export of a plugin file as a plugin, so this file has
// one export.
// Source: https://github.com/N4M3Z/dotfiles
import { homedir } from "node:os";
import { join } from "node:path";

export const AgentGh = async () => ({
  "shell.env": async (_input, output) => {
    output.env.GH_CONFIG_DIR = join(homedir(), ".config", "agent-gh");
  },
});
