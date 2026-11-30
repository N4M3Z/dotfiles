#!/bin/bash
# Every harness must run gh as the GitHub machine account. GH_CONFIG_DIR names
# ~/.config/agent-gh for the commands a harness runs, the harness sandbox can
# read that folder and reach github.com, and the owner's own login
# (~/.config/gh and the keychain) stays closed where it was closed.
#
# The owner's gh token is in the login keychain, and every harness sandbox
# denies the keychain, so a sandboxed gh got HTTP 401. `gh auth login
# --insecure-storage` writes the machine account's token to
# ~/.config/agent-gh/hosts.yml. This repository only creates the folder
# (README, "GitHub account for agents").
#
# Muse Code has no setting for a command's environment (probed on 1.4.25), so
# only its sandbox is checked. Antigravity and Cursor have none either, and
# get the variable from their rune launch profiles. OpenCode gets it from a
# plugin, through the shell.env hook (seen in OpenCode 1.18.29).
#
# A sandboxed command can read the token file in every harness, by design: a
# sandboxed gh must read it. Claude Code's Read tool cannot.
# Source: https://github.com/N4M3Z/dotfiles

# The jq filters hold jq variables such as $agent, so they stay in single quotes.
# shellcheck disable=SC2016
set -o pipefail

SOURCE_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/agent-gh.XXXXXX") || exit 1
trap 'command rm -rf "$WORKDIR"' EXIT

AGENT="${HOME}/.config/agent-gh"

render() {
    chezmoi execute-template --source "${SOURCE_DIR}" < "${SOURCE_DIR}/$1"
}

# A modify_ script prints the whole target file. Empty stdin is the state
# chezmoi produces for a target that does not exist yet.
run_modify() {
    render "$1" > "${WORKDIR}/modify.sh" || return 1
    printf '' | bash "${WORKDIR}/modify.sh"
}

run_modify dot_claude/modify_private_settings.json.tmpl > "${WORKDIR}/claude.json" || exit 1
run_modify dot_codex/modify_private_config.toml.tmpl \
    | yq -p=toml -o=json '.' - > "${WORKDIR}/codex.json" || exit 1
render dot_cursor/sandbox.json.tmpl > "${WORKDIR}/cursor-sandbox.json" || exit 1
run_modify dot_cursor/modify_cli-config.json.tmpl > "${WORKDIR}/cursor-cli.json" || exit 1
run_modify dot_grok/modify_private_config.toml.tmpl \
    | yq -p=toml -o=json '.' - > "${WORKDIR}/grok.json" || exit 1
render dot_grok/private_sandbox.toml.tmpl \
    | yq -p=toml -o=json '.' - > "${WORKDIR}/grok-sandbox.json" || exit 1
run_modify dot_config/muse/modify_settings.json.tmpl > "${WORKDIR}/muse.json" || exit 1
run_modify dot_gemini/antigravity-cli/modify_private_settings.json.tmpl > "${WORKDIR}/antigravity.json" || exit 1
run_modify dot_config/opencode/modify_private_opencode.json.tmpl > "${WORKDIR}/opencode.json" || exit 1
run_modify dot_config/rune/modify_config.yaml.tmpl \
    | yq -p=yaml -o=json '.' - > "${WORKDIR}/rune.json" || exit 1

failures=0
fail() {
    echo "FAIL $1"
    failures=$((failures + 1))
}

# covers: this deny path is the agent folder or a folder above it. ~/ is the
# home, and a trailing /** on a path means the path itself.
COVERS='def covers: (if startswith("~/") then $home + .[1:] else . end)
    | sub("/\\*\\*$"; "") | . as $path
    | ($agent == $path or ($agent | startswith($path + "/")));'

# check <message> <rendered file> <jq filter that must be true>
check() {
    if jq -e --arg agent "${AGENT}" --arg home "${HOME}" "${COVERS} $3" "${WORKDIR}/$2" > /dev/null; then
        echo "ok $1"
    else
        fail "$1"
    fi
}

: > "${WORKDIR}/empty.toml"
folder="${SOURCE_DIR}/dot_config/private_agent-gh"
if chezmoi --config "${WORKDIR}/empty.toml" --source "${SOURCE_DIR}" \
        managed --include dirs --path-style relative | grep -qx '.config/agent-gh' \
    && [[ "$(find "${folder}" -type f)" == "${folder}/.keep" && ! -s "${folder}/.keep" ]]; then
    echo "ok chezmoi creates ~/.config/agent-gh as a private folder and puts no file in it"
else
    fail "chezmoi does not manage ~/.config/agent-gh as a private folder, or the source holds a file for it"
fi

shell_files=$(grep -rl 'GH_CONFIG_DIR' "${SOURCE_DIR}/dot_zshrc" "${SOURCE_DIR}/dot_zshenv" \
    "${SOURCE_DIR}/dot_zprofile" "${SOURCE_DIR}/dot_zpreztorc" "${SOURCE_DIR}/dot_config/zsh")
if [[ -n "${shell_files}" ]]; then
    fail "a shell file sets GH_CONFIG_DIR, so the owner's terminal would use the machine account: ${shell_files}"
else
    echo "ok no shell file sets GH_CONFIG_DIR, so the owner's terminal keeps the owner's login"
fi

check "claude sets GH_CONFIG_DIR to the agent folder" claude.json \
    '.env.GH_CONFIG_DIR == $agent'
check "claude keeps ~/.config/gh and the keychain denied, and no denyRead entry covers the agent folder" claude.json \
    '((["~/.config/gh", "~/Library/Keychains"] - .sandbox.filesystem.denyRead) == [])
     and (.sandbox.filesystem.denyRead | any(covers) | not)'
# Claude Code adds a Read deny rule to the sandbox's read-deny list, and
# allowRead opens the folder again for sandboxed commands only (probed on
# 2.1.332). So the Read tool is closed and a sandboxed gh still reads the token.
check "claude denies its Read tool the agent folder, and allowRead opens it for sandboxed commands" claude.json \
    '(.permissions.deny | any(. == "Read(~/.config/agent-gh/**)"))
     and (.sandbox.filesystem.allowRead | any(. == "~/.config/agent-gh"))'
check "claude runs gh, rtk gh and rtk proxy gh outside the sandbox, and the sandbox reaches github.com" claude.json \
    '((["gh *", "rtk gh *", "rtk proxy gh *"] - .sandbox.excludedCommands) == [])
     and ((["github.com", "*.github.com"] - .sandbox.network.allowedDomains) == [])'

check "claude runs gh api reads without a prompt, asks for its write forms, and gives rtk proxy gh every rtk gh rule" claude.json \
    '.permissions as $p
     | ((["Bash(gh api *)", "Bash(rtk gh api *)", "Bash(rtk proxy gh api *)"] - $p.allow) == [])
     and ((["Bash(gh api -f*)", "Bash(gh api * -f*)", "Bash(gh api --method*)", "Bash(gh api * -X*)",
            "Bash(rtk proxy gh api --input*)", "Bash(rtk proxy gh api * --input*)"] - $p.ask) == [])
     and ((["Bash(gh api *-XDELETE*)", "Bash(gh api *--method=DELETE*)", "Bash(rtk proxy gh api *-XDELETE*)"] - $p.deny) == [])
     and ($p.ask | index("Bash(gh api *)") | not)
     and ([$p.deny[], $p.ask[] | select(startswith("Bash(rtk gh "))] | length)
         == ([$p.deny[], $p.ask[] | select(startswith("Bash(rtk proxy gh "))] | length)'

check "cursor gets no blanket gh api allow rule, because it has no ask list for the write forms" cursor-cli.json \
    '(.permissions.allow | type == "array")
     and ([.permissions.allow[] | select(test("gh api \\*\\)$"))] == [])'

check "codex sets GH_CONFIG_DIR to the agent folder" codex.json \
    '.shell_environment_policy.set.GH_CONFIG_DIR == $agent'
check "codex grants read on the agent folder and keeps ~/.config/gh and the keychain denied" codex.json \
    '.permissions.Nexus.filesystem as $fs
     | $fs["~/.config/agent-gh"] == "read" and $fs["~/Library/Keychains"] == "deny"
       and $fs["~/.config/gh"] == "deny"
       and ([$fs | to_entries[] | select(.value == "deny") | .key] | any(covers) | not)'
check "codex reaches github.com" codex.json \
    '.permissions.Nexus.network.domains | .["github.com"] == "allow" and .["*.github.com"] == "allow"'

check "cursor lists the agent folder as read-only and readable under the workspace boundary" cursor-sandbox.json \
    '(.additionalReadonlyPaths | any(. == $agent)) and (.additionalReadPaths | any(. == $agent))
     and (.additionalReadwritePaths | any(. == $agent) | not)'
check "cursor reaches github.com" cursor-sandbox.json \
    '(["github.com", "*.github.com"] - .networkPolicy.allow) == []'
check "cursor keeps ~/.config/gh denied and has no deny rule for the agent folder" cursor-cli.json \
    '(.permissions.deny | any(. == "Read(" + $home + "/.config/gh/**)"))
     and (.permissions.deny | any(contains("agent-gh")) | not)'

check "grok sets GH_CONFIG_DIR to the agent folder" grok.json \
    '.shell_environment_policy.set.GH_CONFIG_DIR == $agent'
check "grok profiles keep ~/.config/gh and the keychain denied, and the agent folder readable" grok-sandbox.json \
    '.profiles | length > 0 and all(.[]; (.deny // []) as $deny
        | (([$home + "/.config/gh", $home + "/Library/Keychains"] - $deny) == [])
          and ($deny | any(covers) | not))'

check "the muse profile keeps ~/.config/gh and the keychain denied, and the agent folder readable" muse.json \
    '.permissions.profiles[.permissions.default_profile].filesystem as $fs
     | $fs[$home + "/.config/gh"] == "deny" and $fs[$home + "/Library/Keychains"] == "deny"
       and ([$fs | to_entries[] | select(.value == "deny") | .key] | any(covers) | not)'
check "the muse profile reaches github.com" muse.json \
    '.permissions.profiles[.permissions.default_profile].network.targets
     | .["github.com"] == "allow" and .["*.github.com"] == "allow"'

check "antigravity mounts the agent folder read-only and reaches github.com and api.github.com" antigravity.json \
    '(.permissions.allow | any(. == "read_file(" + $agent + "/)")
        and any(. == "read_url(github.com)") and any(. == "read_url(api.github.com)"))
     and (.permissions.deny | any(contains("agent-gh")) | not)'

check "opencode keeps ~/.config/gh and the keychain denied, and the agent folder readable" opencode.json \
    '.permission.read as $read
     | $read["~/.config/gh/**"] == "deny" and $read["~/Library/Keychains/**"] == "deny"
       and ([$read | to_entries[] | select(.value == "deny") | .key] | any(covers) | not)'

# OpenCode calls every export of a plugin file as a plugin, then calls the
# shell.env hook with an output object and adds output.env to the command's
# environment. Node does the same here. The copy is named .mjs so that Node
# reads it as a module.
plugin=.config/opencode/plugins/agent-gh.js
cp "${SOURCE_DIR}/dot_config/opencode/plugins/agent-gh.js" "${WORKDIR}/agent-gh.mjs"
node --input-type=module -e '
    import { pathToFileURL } from "node:url";
    const plugins = Object.values(await import(pathToFileURL(process.argv[1]).href));
    const output = { env: {} };
    for (const plugin of plugins) {
        const hooks = await plugin({});
        await hooks["shell.env"]?.({ cwd: process.cwd() }, output);
    }
    console.log(JSON.stringify({ plugins: plugins.length, env: output.env }));
' "${WORKDIR}/agent-gh.mjs" > "${WORKDIR}/opencode-plugin.json" \
    || echo '{}' > "${WORKDIR}/opencode-plugin.json"
if chezmoi --config "${WORKDIR}/empty.toml" --source "${SOURCE_DIR}" \
        managed --include files --path-style relative | grep -qx "${plugin}"; then
    echo "ok chezmoi deploys the opencode plugin to ~/${plugin}"
else
    fail "chezmoi does not deploy the opencode plugin to ~/${plugin}"
fi
check "the opencode plugin's shell.env hook sets GH_CONFIG_DIR to the agent folder" opencode-plugin.json \
    '.plugins == 1 and .env == {GH_CONFIG_DIR: $agent}'

check "the rune profiles of agy and cursor set GH_CONFIG_DIR to the agent folder" rune.json \
    '.launch.profiles as $profiles
     | [$profiles.agy[], $profiles.cursor[]]
     | length > 0 and all(.env.GH_CONFIG_DIR == $agent)'

if [[ ${failures} -gt 0 ]]; then
    echo "test-agent-gh: ${failures} failure(s)"
    exit 1
fi
echo "test-agent-gh: every harness runs gh as the machine account"
