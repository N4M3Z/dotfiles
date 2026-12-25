#!/bin/bash
# Render both merges against a stale profile without loading a real home.
set -euo pipefail

source_dir=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'command rm -rf "$scratch"' EXIT
export HOME="$scratch"
export PATH="$scratch:$PATH"

cat > "$scratch/fixture.toml" <<'CONFIG'
[data.private]
gitlab_host = "git.example.test"
proxy_host = "proxy.example.test"
tailnet_host = "mesh.example.test"
CONFIG

cat > "$scratch/codex" <<'MOCK'
#!/bin/sh
[ "$*" = "features list" ] || exit 1
[ -n "$CODEX_HOME" ] && [ "$CODEX_HOME" != "$HOME/.codex" ] || exit 1
printf 'network_proxy   %s   false\n' "$PROXY_STAGE"
if [ "$PROXY_STAGE" = failed ]; then exit 1; fi
MOCK
chmod +x "$scratch/codex"

cat > "$scratch/stale.toml" <<'CONFIG'
model = "preserved"
[features]
other_feature = true
[features.network_proxy]
enabled = true
dangerously_allow_non_loopback_proxy = true
[features.network_proxy.domains]
"retired.example.test" = "allow"
[permissions.workspace-local.network.domains]
"retired.example.test" = "allow"
[permissions.Nexus.network]
dangerously_allow_all_unix_sockets = true
CONFIG

chezmoi_bin=$(command -v chezmoi)
render() {
    "$chezmoi_bin" --config "$scratch/fixture.toml" --source "$source_dir" execute-template "$@"
}

merge_policy() {
    case "$1" in
        unix)
            render < "$source_dir/dot_codex/modify_private_config.toml.tmpl" > "$scratch/merge.sh"
            bash "$scratch/merge.sh" < "$2"
            ;;
        windows)
            PATH="$scratch" render --with-stdin \
                '{{ $_ := set .chezmoi "os" "windows" -}}
                 {{ includeTemplate "harness/windows/codex-config" . }}' < "$2"
            ;;
    esac
}

# Codex is installed, but PowerShell 7 is absent. Remove stale proxy grants.
merge_policy windows "$scratch/stale.toml" |
    yq -p=toml -o=json '.' |
    jq -e '(.features | has("network_proxy") | not)
        and (.permissions[.default_permissions].network |
            .enabled == false and .allow_local_binding == false)' > /dev/null

# Exercise the Windows probe with a substitute for PowerShell.
cat > "$scratch/pwsh" <<'MOCK'
#!/bin/sh
[ "$1 $2 $3" = "-NoProfile -NonInteractive -Command" ] || exit 1
result=$(CODEX_HOME="$HOME/probe" codex features list) || exit 0
printf '%s\n' "$result"
MOCK
chmod +x "$scratch/pwsh"

for platform in unix windows; do
    for stage in experimental stable removed failed; do
        export PROXY_STAGE="$stage"
        merge_policy "$platform" "$scratch/stale.toml" > "$scratch/first.toml"
        merge_policy "$platform" "$scratch/first.toml" > "$scratch/again.toml"
        cmp "$scratch/first.toml" "$scratch/again.toml"
        yq -p=toml -o=json '.' "$scratch/again.toml" |
            jq -e --arg stage "$stage" '
              .permissions[.default_permissions].network as $net
              | .model == "preserved" and .features.other_feature
                and (.permissions | has("workspace-local") | not)
                and ($net | has("dangerously_allow_all_unix_sockets") | not)
                and ($net.domains | has("retired.example.test") | not)
                and $net.domains["git.example.test"] == "allow"
                and $net.domains["github.com"] == "allow"
                and (if ($stage == "removed" or $stage == "failed") then
                       (.features | has("network_proxy") | not)
                       and $net.enabled == false and $net.allow_local_binding == false
                     else
                       .features.network_proxy == $net and $net.enabled
                       and $net.allow_local_binding and $net.mode == "limited"
                     end)
            ' > /dev/null
    done
done

windows_config() {
    render --with-stdin "{{ includeTemplate \"harness/windows/$1\" . }}" < /dev/null
}

windows_config claude-settings | jq -e '
    .permissions.defaultMode == "default"
    and (["Bash","PowerShell"] - .permissions.ask == [])
    and .sandbox.enabled == false' > /dev/null
windows_config cursor-cli-config | jq -e '
    .permissions.allow == [] and (.permissions.deny | length > 0)' > /dev/null
windows_config gemini-settings | jq -e '
    .security.disableYoloMode and .general.defaultApprovalMode == "default"
    and .tools.allowed == []' > /dev/null
windows_config antigravity-settings | jq -e '
    .enableTerminalSandbox and .toolPermission == "request-review"
    and (.permissions.allow | all(startswith("command(") | not))
    and (.permissions.ask | index("command(*)") != null)' > /dev/null
windows_config opencode-config | jq -e '
    .permission.bash["*"] == "ask" and .permission.webfetch == "ask"
    and (.permission.bash | all(. != "allow"))' > /dev/null
