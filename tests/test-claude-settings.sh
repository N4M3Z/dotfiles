#!/bin/bash
# The rendered Claude Code settings keep the claude.ai plugin sync off and the
# subprocess scrub off.
#
# Claude Code loads the plugins enabled on the claude.ai account in every
# session, and their MCP servers ask for a sign-in at every start. With the
# subprocess scrub on, Claude Code forces the default permission mode, so
# auto mode and full access cannot run. The modify script rebuilds
# settings.json from the template at each apply, so the template must hold
# both values, even when the live file says otherwise.
# Source: https://github.com/N4M3Z/dotfiles

set -o pipefail

SOURCE_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )/.." && pwd )"
WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/claude-settings.XXXXXX") || exit 1
trap 'command rm -rf "$WORKDIR"' EXIT

chezmoi execute-template --source "${SOURCE_DIR}" \
    < "${SOURCE_DIR}/dot_claude/modify_private_settings.json.tmpl" \
    > "${WORKDIR}/modify.sh" || exit 1

failures=0

# Empty stdin is a machine without settings.json. The second live file is one
# where the sync was turned back on by hand.
for live in '' '{"syncClaudeAiPlugins": true}'; do
    if printf '%s' "${live}" | bash "${WORKDIR}/modify.sh" \
        | jq -e '.syncClaudeAiPlugins == false' >/dev/null; then
        echo "PASS: the settings turn the claude.ai plugin sync off (live: ${live:-none})"
    else
        echo "FAIL: the settings leave the claude.ai plugin sync on (live: ${live:-none})"
        failures=$((failures + 1))
    fi
done

# The second live file is one where the scrub was turned on by hand.
for live in '' '{"env": {"CLAUDE_CODE_SUBPROCESS_ENV_SCRUB": "1"}}'; do
    if printf '%s' "${live}" | bash "${WORKDIR}/modify.sh" \
        | jq -e '.env.CLAUDE_CODE_SUBPROCESS_ENV_SCRUB == "0"' >/dev/null; then
        echo "PASS: the settings keep the subprocess scrub off (live: ${live:-none})"
    else
        echo "FAIL: the settings turn the subprocess scrub on, which forces the default permission mode (live: ${live:-none})"
        failures=$((failures + 1))
    fi
done

printf '' | bash "${WORKDIR}/modify.sh" > "${WORKDIR}/settings.json" || exit 1

matches() {
    jq -r "$1" "${WORKDIR}/settings.json" | while IFS= read -r pattern; do
        regex=$(printf '%s' "${pattern}" | sed -e 's/[][\.^$+?(){}|]/\\&/g' -e 's/\*/.*/g')
        if grep -Eqx -- "${regex}" <<< "$2"; then
            echo yes
            break
        fi
    done
}
ASKS='.permissions.ask[] | select(startswith("Bash(")) | .[5:-1]'
EXCLUSIONS='.sandbox.excludedCommands[]'

while IFS='|' read -r want command_text; do
    asks=$(matches "${ASKS}" "${command_text}")
    excluded=$(matches "${EXCLUSIONS}" "${command_text}")
    if [[ "${asks:-no} ${excluded:-no}" == "${want} ${want}" ]]; then
        echo "PASS: asks and leaves the sandbox: ${want}: ${command_text}"
    else
        echo "FAIL: asks: ${asks:-no}, leaves the sandbox: ${excluded:-no}, want ${want}: ${command_text}"
        failures=$((failures + 1))
    fi
done <<CASES
yes|rune install
yes|rtk rune install
yes|rune install --target .
yes|rune install --source ~/Developer/deck --target=. --force
yes|rune install --target \$HOME/
yes|rune install --target "\$HOME/" --force
yes|rune install --target \${HOME}
yes|rune install --target "\${HOME}"
yes|rune install --target ${HOME}/
yes|rune install --target="${HOME}"
no|rune install --target /tmp/claude/x --source .
no|rune install --target ./out
no|rune install --target "\${HOME}/Developer/project"
no|rune install --source ~/Developer/deck --target /tmp/claude/x
no|rune install --target /tmp/claude/x --source ~/Developer/deck
no|rtk rune install --target ~/Developer/project --provider claude
no|rune install --target \$HOME/Developer/project
no|rune install --target "\$HOME/Developer/project"
no|rune install --target ${HOME}/Developer/project
yes|rune install --target ~
yes|rune install --source runes/core --target ~/ --force
yes|rune install --target=~ --dry-run
yes|rtk rune install --target \$HOME
yes|rune install --target "\$HOME" --provider codex
yes|rune install --source runes/core --target ${HOME}
yes|rune deploy --target /tmp/claude/x
CASES

exit $(( failures > 0 ))
