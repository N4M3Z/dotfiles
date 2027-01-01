#!/bin/bash
set -euo pipefail

src=$(cd "$(dirname "$0")/.." && pwd -P)
tmp=$(mktemp -d)
trap 'command rm -rf "$tmp"' EXIT
cd -P "$tmp"
export HOME="$PWD/home"
export XDG_CONFIG_HOME="$HOME/.config"
export PATH="$HOME/.local/bin:$PATH"
mkdir -p "$XDG_CONFIG_HOME/zed" "$HOME/.local/bin" work
touch chezmoi.toml
chezmoi --config "$PWD/chezmoi.toml" --persistent-state "$PWD/state.boltdb" \
    --source "$src" --destination "$HOME" apply --force --exclude scripts,externals \
    "$HOME/.config/just" "$HOME/.local/bin/zed-run" "$HOME/.config/zed/tasks.json" "$HOME/.config/zed/keymap.json"

cat > "$HOME/.local/bin/rune" <<'SH'
#!/bin/sh
printf '%s\0' "$@" > "$HOME/received"
exit "$RESULT"
SH
cat > "$HOME/.local/bin/uname" <<'SH'
#!/bin/sh
echo "$SYSTEM"
SH
chmod +x "$HOME/.local/bin/rune" "$HOME/.local/bin/uname"
export RESULT=0 SYSTEM=Linux
received() {
    printf '%s\0' "$@" | cmp - "$HOME/received"
}
jsonc() {
    jq -Rs 'gsub("(?m)^[ \\t]*//[^\\n]*"; "") | fromjson' "$1"
}
tasks=$(jsonc "$HOME/.config/zed/tasks.json")
keymap=$(jsonc "$HOME/.config/zed/keymap.json")
binding() {
    local task
    task=$(jq -er --arg key "$1" '[.[].bindings[$key] | select(.[0]=="task::Spawn") | .[1].task_name] | if length == 1 then .[0] else error("binding") end' <<< "$keymap")
    jq -e --arg label "$task" --arg action "$2" \
        '[.[] | select(.label==$label and .command=="zed-run" and .args==[$action])] | length==1' <<< "$tasks" >/dev/null
}
binding "space m s" prose-open
binding "space m v" prose-vale
binding "space m a" prose-ai-tells
cd work
name="draft \$(touch injected) with space.md"
printf '# A draft\n' > "$name"
export ZED_FILE="$PWD/$name"
just -g prose open "$name"
received studio open "$ZED_FILE"
just -g prose check "$name"
received studio check "$ZED_FILE" --vale
just -g prose doctor
received studio doctor
just -g prose setup "$PWD/Studio package"
received install --studio-only --dry-run --studio-source "$PWD/Studio package"
just -g prose setup
received install --studio-only --dry-run
zed-run prose-open
received studio open "$ZED_FILE"
app="$HOME/Applications/Markdown Studio.app/Contents/MacOS/MarkdownStudio"
mkdir -p "$(dirname "$app")"
touch "$app"
chmod +x "$app"
SYSTEM=Darwin zed-run prose-open
received studio desktop "$ZED_FILE"
zed-run prose-ai-tells
received studio vale "$ZED_FILE" --ai-tells
just -g prose ai-tells "$name"
received studio vale "$ZED_FILE" --ai-tells
zed-run prose-vale
received studio vale "$ZED_FILE"
RESULT=1 zed-run prose-vale && exit 1
touch file.txt
ln -s "$name" link.md
for file in file.txt link.md missing.md ""; do
    if ZED_FILE="$PWD/$file" zed-run prose-vale 2>/dev/null; then exit 1; fi
done
if just -g prose setup --now force 2>/dev/null; then exit 1; fi
received studio vale "$ZED_FILE"
test ! -e injected
printf '# A draft\n' | cmp - "$ZED_FILE"
echo "Studio commands preserve paths, preview setup and return Vale failures."
