# dotfiles

macOS dotfiles for one user, one machine (Apple Silicon, with a planned second). [chezmoi][CM] manages them with its native source-state convention.

## Layout

Each source path encodes its target via chezmoi prefixes. `dot_` becomes a leading dot. `private_` sets mode 600 on files and 700 on directories. The directory shape mirrors `$HOME`.

```text
dotfiles/
├── .chezmoi.toml.tmpl            → ~/.config/chezmoi/chezmoi.toml (private values, via chezmoi init)
├── .chezmoidata/private.yaml     public placeholders for the private values
├── .chezmoidata/ssh.yaml         public keys for ~/.ssh/authorized_keys
├── .chezmoiexternal.toml         clones github.com/N4M3Z/dotzsh into ~/.zsh
├── .chezmoiignore                ignores README.md and docs/
├── dot_zshrc                     → ~/.zshrc
├── dot_zshenv                    → ~/.zshenv
├── dot_zprofile                  → ~/.zprofile
├── dot_zpreztorc                 → ~/.zpreztorc
├── create_dot_p10k.zsh           → ~/.p10k.zsh (seed only; never overwritten)
├── dot_config/
│   ├── atuin/config.toml         → ~/.config/atuin/config.toml
│   ├── ghostty/config            → ~/.config/ghostty/config
│   ├── starship.toml             → ~/.config/starship.toml
│   └── tmux/tmux.conf            → ~/.config/tmux/tmux.conf
├── dot_claude/
│   ├── private_settings.json     → ~/.claude/settings.json (mode 600)
│   └── ccline/
│       ├── config.toml           → ~/.claude/ccline/config.toml
│       ├── models.toml           → ~/.claude/ccline/models.toml
│       └── themes/powerline-tokyo-night.toml
├── dot_cursor/
│   ├── sandbox.json.tmpl         → ~/.cursor/sandbox.json (agent sandbox paths and domains)
│   ├── modify_cli-config.json.tmpl → ~/.cursor/cli-config.json (approval, sandbox, Shell allowlist)
│   ├── permissions.json.tmpl     → ~/.cursor/permissions.json (Auto-review steering from harness/automode.json)
│   ├── modify_hooks.json.tmpl    → ~/.cursor/hooks.json (dcg first in beforeShellExecution)
│   └── hooks/executable_dcg-pre-shell.sh → ~/.cursor/hooks/dcg-pre-shell.sh
├── private_dot_ssh/              → ~/.ssh/ (mode 700)
│   ├── private_config            → ~/.ssh/config (mode 600)
│   ├── private_proxmox-fido.conf → ~/.ssh/proxmox-fido.conf (opt-in SSH settings)
│   ├── modify_private_authorized_keys → ~/.ssh/authorized_keys (mode 600, keys added, none removed)
│   ├── symlink_hosts.tmpl        → ~/.ssh/hosts symlink to dotfiles-private
│   └── symlink_vendor.tmpl       → ~/.ssh/vendor symlink to dotfiles-private
└── docs/                         not deployed
    ├── HANDOFF.md                session-handoff stub
    ├── decisions/                ADRs (placement)
    └── legacy/                   archived artifacts (Terminal.app profile)
```

## Deploy

```sh
chezmoi apply
```

`~/.local/share/chezmoi` is a symlink to this repo, so chezmoi reads its default source location and finds the dotfiles here. No `--source` flag. Works from any directory. The only config file is the one `chezmoi init` renders from `.chezmoi.toml.tmpl`.

## Obsidian and OpenLogi

Chezmoi manages the Atlas Excalidraw setup and selected OpenLogi preferences.
The source includes custom scripts, pinned upstream scripts, CSS, and the empty dark drawing template.
Native modify templates preserve unrelated JSON and TOML settings.

- [Excalidraw controls, deployment, and provenance](docs/excalidraw/README.md)
- [OpenLogi preferences and GUI change reconciliation](docs/openlogi.md)

Run the configuration checks before deployment:

```sh
python3 tests/test-obsidian-config.py
python3 tests/test-openlogi-config.py
node --test tests/excalidraw-*.test.cjs
```

## Bootstrap on a fresh Mac

```sh
brew install chezmoi
gh repo clone N4M3Z/dotfiles ~/Developer/N4M3Z/dotfiles

# One-time: point chezmoi's default source dir at this repo via symlink.
mkdir -p ~/.local/share
ln -s ~/Developer/N4M3Z/dotfiles ~/.local/share/chezmoi

chezmoi apply
```

The first `chezmoi apply` will clone the dotzsh Prezto fork into `~/.zsh/` via `.chezmoiexternal.toml`. The private values stay placeholders such as `@GITLAB_HOST@` until a store is back. Restore pass (the YubiKey's GPG key and `~/.password-store`) or run `pass-cli login`, then run `chezmoi init` and `chezmoi apply`.

## Bootstrap on Windows

The Windows machines (Apex) get chezmoi, Git for Windows and secretspec from [runedeck/provision][PROVISION]. The work tree there is `C:\Developer`, outside the home folder.

```powershell
gh repo clone N4M3Z/dotfiles C:\Developer\N4M3Z\dotfiles

# One-time: the same link as on a Mac (Developer Mode allows it without admin).
New-Item -ItemType SymbolicLink -Path $HOME\.local\share\chezmoi -Target C:\Developer\N4M3Z\dotfiles

chezmoi init    # choose secretspec; it reads GITLAB_HOST, PROXY_HOST and TAILNET_HOST from Credential Manager
chezmoi diff
chezmoi apply
```

On Windows the harness templates merge through chezmoi templates instead of jq ([DOT-0009](docs/decisions/DOT-0009%20Windows%20Home%20Through%20Second-Stage%20Modify%20Templates.md)), and `.chezmoiignore` skips the macOS-only parts. The repositories' folder is devRoot (`.chezmoitemplates/dev-root`): `~/Developer` on a Mac, `C:/Developer` on Windows, or a `devRoot` key under `[data]` in the chezmoi config. `~/.gitconfig` includes `~/.config/git/provision.gitconfig` last and jj reads `~/.jjconfig.toml` before `%APPDATA%\jj\config.toml`, so the machine's own signing settings win there. `run_after_verify_harness_config.ps1` loads each harness's config after the apply, and `tests/test-windows-home.ps1` applies the source into a scratch home.

## Private host blocks

Sensitive SSH host configuration lives in a separate `dotfiles-private` repo at `~/Developer/N4M3Z/dotfiles-private/ssh/{hosts,vendor}`. The two `symlink_*.tmpl` files under `private_dot_ssh/` create `~/.ssh/hosts` and `~/.ssh/vendor` symlinks pointing into that repo. OpenSSH's `Include` directive silently skips broken symlinks, so a Mac without `dotfiles-private` cloned loses only the private hosts. Everything else still works.

For [Proxmox access with two YubiKeys](docs/proxmox-access.md), include `proxmox-fido.conf` inside the private `Match` block.
Each new connection requires a hardware key. The server enforces the touch.
The [guide](docs/proxmox-access.md) also covers the Debian administrator, sudo, WebAuthn and recovery.
Only the SSH client file goes into the home folder.

## Authorized keys

`.chezmoidata/ssh.yaml` lists the public keys that may log in to each account these dotfiles deploy to. `private_dot_ssh/modify_private_authorized_keys` adds each key to `~/.ssh/authorized_keys` when no active line holds it, and keeps every other line as it is. A `cert-authority` line and a line with a forced `command=` do not hold the key, because neither gives a plain login. When `authorized_keys` is a symbolic link, chezmoi puts a regular file with the same lines in its place and leaves the link's target as it is. chezmoi never removes a key: to take one away, delete it from the data file and from each machine's file. A public key is no secret, so the list is public data and not a private value. Each comment names the key's role, such as `owner-yubikey`, and never a person or an address.

On Windows the same template writes the user's own `~/.ssh/authorized_keys`. sshd there reads `C:\ProgramData\ssh\administrators_authorized_keys` for an account in the Administrators group. That file needs an administrator, so it belongs to [runedeck/provision][PROVISION]. `tests/test-authorized-keys.sh` applies the template into scratch homes.

## SSH prompt context

When ssh asks for the YubiKey PIN or a touch, one line says where the connection goes and which program asked:

```text
ssh to git@github.com for: git push origin (jj git push < jj push)
```

`~/.local/bin/ssh` makes the line and then becomes the real ssh. `~/.local/bin` leads `PATH`, and git and jj start `ssh` from `PATH`, so they use it too. The line goes to the terminal when stderr is one, which is where ssh writes its touch request, unless ssh runs with `-q`. `SSH_ASKPASS_REQUIRE=force` (`dot_zshenv`) sends every PIN and passphrase prompt to `~/.local/bin/ssh-askpass`, which shows the line above the prompt in a dialog. It asks on the terminal in a remote session, and when the dialog fails or gets no answer in two minutes.

The wrapper reads the destination from `ssh -G`, which reads the configuration as ssh does. Each `Match exec` command and each DNS lookup of `CanonicalizeHostname` then runs two times for one connection.

The line is a hint and not proof. A program that starts ssh by its full path gets a prompt with no line, and so do `ssh-add`, `ssh-keygen`, and the inner ssh of `ProxyJump`. A program can also name itself as it likes. A command sandbox that hides other processes or the dialog commands from AppleScript leaves the programs out, or stops the dialog. `tests/test-ssh-context.sh` runs both files against stub programs.

## Private values

Values that must not be public, such as the work GitLab host, the local AI proxy host, and the tailnet name, live in [pass][PASS] (encrypted to the GPG key on the YubiKey) or in [Proton Pass][PPCLI]. The first `chezmoi init` asks which store the machine uses and keeps the answer. It renders `.chezmoi.toml.tmpl`, which reads each value with chezmoi's [`pass`][CZPASS] or [`protonPass`][CZPP] function into the `[data.private]` section of `~/.config/chezmoi/chezmoi.toml`. That config holds the values in plain text, as the deployed files do. `chezmoi apply` never reads a store, so it needs no YubiKey touch or Proton Pass session, and agent sandboxes, which deny `~/.password-store`, still render the real values.

Templates read a value as data, for example `{{ .private.gitlab_host }}`. `.chezmoidata/private.yaml` holds a public placeholder for each value, such as `@GITLAB_HOST@`, so CI and a machine without the config render the placeholders. Data in `.chezmoidata` cannot be a template, so a data file uses the placeholder, and the template that renders the data replaces it with the value.

The pass entry `dotfiles/proton`, or the note of the item `proton` in the Proton Pass vault `dotfiles`, holds one `NAME=value` line for each value, such as `GITLAB_HOST=gitlab.example.com`. `NAME` is the key in upper case. To add a value, add its line to the entry, give it a placeholder in `.chezmoidata/private.yaml`, and add the key to the list in `.chezmoi.toml.tmpl`. Then render the config again:

```sh
pass edit dotfiles/proton   # with Proton Pass, edit the note instead
chezmoi init
```

When a value is new and the config is from an earlier `chezmoi init`, `chezmoi apply` stops before it writes a file and names the missing value (`run_before_check_private_values.sh.tmpl`).

To change the store, run `chezmoi init --prompt`. `tests/test-private-data.sh` renders `.chezmoi.toml.tmpl` against stub `pass`, `pass-cli`, and `secretspec` commands, then every template with and without the result. It fails on a missing key, a wrong entry name, or a leftover placeholder.

### SecretSpec

`secretspec.toml` names each private value and key that this setup expects. It holds no value. [SecretSpec][SSPEC] reads a name from the provider you configure, such as the system keychain, pass, or Proton Pass.

```sh
secretspec config global init   # choose your default provider, one time
secretspec check                # report what this machine has and what it lacks
secretspec set PROXY_HOST       # store one value
```

With the store choice `secretspec`, `chezmoi init` reads each private value with `secretspec get`. The keys of the local AI proxy and of Browserbase are not in this manifest. [runedeck/provision][PROVISION] declares them with the other machine secrets and publishes its manifest at `~/.config/provision/secretspec.toml`. The shell reads them from there at startup.

## GitHub account for agents

The AI coding harnesses use GitHub as a machine account. `gh` reads that account's token from `~/.config/agent-gh/hosts.yml`, outside the keychain, because every harness sandbox denies the keychain and `~/.config/gh`. Each harness config sets `GH_CONFIG_DIR` to that folder for the commands it runs, and its sandbox may read the folder. The owner's terminal has no `GH_CONFIG_DIR` and keeps the owner's login.

chezmoi creates the folder with mode 700 and never writes a token. Log in one time on each machine, as the machine account:

```sh
GH_CONFIG_DIR="$HOME/.config/agent-gh" gh auth login --hostname github.com --git-protocol https --insecure-storage
```

On Windows, in PowerShell:

```powershell
$env:GH_CONFIG_DIR = "$HOME\.config\agent-gh"
gh auth login --hostname github.com --git-protocol https --insecure-storage
Remove-Item Env:GH_CONFIG_DIR
```

Claude Code, Codex and Grok set the variable in their own config. OpenCode sets it with a plugin, `~/.config/opencode/plugins/agent-gh.js`, whose `shell.env` hook adds the variable to each command's environment. Antigravity and Cursor have no setting for a command's environment, so they get it from their launch profiles in `~/.config/rune/config.yaml`, and only when rune starts them with a profile. Muse Code has no such setting and no rune profile. `tests/test-agent-gh.sh` checks each rendered config.

A sandboxed command can read the token file in every harness, by design: a sandboxed `gh` must read it. Claude Code's Read tool cannot open the folder.

## Verification

| Command | Purpose |
| ------- | ------- |
| `chezmoi managed` | List managed target paths. The list must match the layout above. |
| `chezmoi diff` | Preview pending changes as a unified diff. |
| `chezmoi target-path <source>` | Debug source-to-target mapping for one file. |
| `ghostty +validate-config` | Lint the Ghostty config. |
| `starship explain` | Confirm palette colours in the active prompt. |
| `atuin doctor` | Confirm SQLite path and indexer health. |

## Cautions

- **`dotfiles-private/`** holds sensitive host blocks. Never `cat` those files into chat or pastebins.
- **`p10k.zsh` is seeded only on first apply** (via the `create_` prefix). After initial deploy, `p10k configure` is allowed to rewrite the deployed copy, and chezmoi never overwrites it. The source-of-truth for fresh Macs is the version committed here.
- **Do not switch fonts without coordinating the Ghostty config.** `font-meslo-lg-nerd-font` is the canonical Nerd Font (matches p10k's wizard output). Ghostty's `font-family = MesloLGS Nerd Font Mono` must agree.
- **`zoxide` is wired via the Prezto module path** (`'zoxide'` in `zpreztorc`). Do not add a direct `eval "$(zoxide init ...)"` to `zshrc`, because the `--cmd cd` flavor caused subtle Claude Code Bash issues. `z <query>` is the jump command, and `cd` is the unmodified zsh builtin.

## Workflow: Claude Code + tmux + agent teams

The `dot_zshrc` file wraps the `claude` command in a tmux session so Claude Code's experimental agent-teams feature can split panes via real tmux on demand:

```zsh
claude() {
    if [[ -z "$TMUX" ]] && command -v tmux >/dev/null 2>&1; then
        tmux new-session -A -s claude "command claude $*"
    else
        command claude "$@"
    fi
}
```

Typing `claude` from a plain shell auto-enters a tmux session named `claude`. From inside Claude, asking it to start an agent team triggers `TeamCreate` + `Agent(team_name=...)`, which uses `tmux split-window` to create one pane per teammate. Detach with `prefix d`, reattach with `tmux attach -t claude` to survive Ghostty restarts.

Required settings (already in `dot_claude/private_settings.json`):

- Top-level `"teammateMode": "tmux"`
- `env.CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS = "1"`

Non-prefix `M-h/j/k/l` (alt+hjkl) is bound in `dot_config/tmux/tmux.conf` for one-keystroke pane navigation inside agent-team sessions. The default `prefix h/j/k/l` still works for muscle memory.

## Architecture decisions

The choice of chezmoi as the dotfiles engine is captured in [`forge-provision/docs/decisions/ARCH-0005 Dotfiles engine chezmoi.md`][ADR]. The migration from a hand-rolled install script to native `dot_*` conventions happened in this session and is not yet a separate ADR.

[CM]: https://www.chezmoi.io
[PASS]: https://www.passwordstore.org
[CZPASS]: https://www.chezmoi.io/user-guide/password-managers/pass/
[CZPP]: https://www.chezmoi.io/user-guide/password-managers/proton-pass/
[PPCLI]: https://protonpass.github.io/pass-cli/
[SSPEC]: https://secretspec.dev
[PROVISION]: https://github.com/runedeck/provision
[ADR]: ../forge-provision/docs/decisions/ARCH-0005%20Dotfiles%20engine%20chezmoi.md
