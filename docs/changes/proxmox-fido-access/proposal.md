## Why

A Proxmox administrator needs a fresh hardware key touch on every SSH connection.
The client must work with a spare key without publishing the destination or a login name.

## What Changes

- Install an optional SSH include through chezmoi. Keep host selection in the private repository.
- Document the server rule, local administrator, web login and recovery procedure.
- Check the documented aliases and direct destinations with OpenSSH in a temporary home.

## Capabilities

### New Capabilities

- `proxmox-fido-access` selects one hardware key for a private Proxmox destination.

## Impact

[DOT-0010](../../decisions/DOT-0010%20Proxmox%20SSH%20Access.md) leaves host changes and hardware enrollment with the owner.
No existing host selects the new include by default.
