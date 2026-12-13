---
title: Proxmox SSH Access
description: Keep the reusable FIDO client policy separate from private host details and server administration.
type: adr
category: security
tags: [ssh, fido, proxmox]
status: proposed
created: 2026-12-13
updated: 2026-12-13
author: '@N4M3Z'
project: dotfiles
responsible: ['@N4M3Z']
accountable: ['@N4M3Z']
consulted: []
informed: []
upstream:
    - https://man.openbsd.org/ssh_config
    - https://man.openbsd.org/sshd_config
    - https://pve.proxmox.com/pve-docs/chapter-pveum.html
change: proxmox-fido-access
---

# Proxmox SSH Access

## Context and Problem Statement

A shared SSH connection can reuse an earlier authentication. An administrator needs a new key touch for each Proxmox connection and a spare key for recovery.
The public repository must keep destinations and account details private.

## Considered Options

1. Set a global SSH policy for every host.
2. Install a client profile that private host blocks can include.

## Decision Outcome

Prefer the second option. The private file selects the destination, user and one key for each connection.
The client profile excludes shared sockets and agent identities. The server requires a physical touch.
The [owner guide](../proxmox-access.md) keeps host administration and WebAuthn enrollment outside chezmoi.

### Consequences

- Existing hosts keep their settings unless a private block includes the profile.
- The owner must install the profile before referencing it. OpenSSH tolerates missing includes.
- A client policy cannot enforce the server rules. Verify each login separately.
