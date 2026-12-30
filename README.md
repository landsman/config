# Config

Dotfiles and machine setup for macOS, Kubuntu, Arch and Windows, plus the rules
and skills my coding agents load.

- [Install](docs/install.md) — the `make` targets, their order, and adopting a machine's existing dotfiles
- [How stow picks the packages](docs/packages.md) — the device and OS split, what is not stowed, adding a machine
- [How the dotfiles are linked](docs/dotfiles.md) — `--no-folding`, why `.gitconfig` and `.bashrc` are not stowed, commit signing
- [macOS settings](docs/macos.md) — System Settings as `defaults`, shortcuts, file associations, Touch ID for `sudo`
- [The scanner mirrors](docs/scanner-mirrors.md) — semgrep and trivy from my GHCR, pinned by digest
- [Vulnerable dependencies](docs/vulnerable-dependencies.md) — the lockfile scan and Dependabot's security settings, and the daily alert about what this Mac has installed
- [Development tools](docs/dev-tools.md) — JetBrains, Zed, Ghostty, tmux, television, mise: where each config lives and why
- [Call recording and transcripts](bin/calls/README.md) — `make record`, its Calendar event, a transcript made on the Mac with the voices told apart, filed in the brain
- [Auto-pull](bin/git/auto-pull.sh): `make git-auto-pull` turns on (or off) fast-forwarding this checkout to `main` every 5 minutes; a local change in the way is saved under `refs/auto-pull` first
- [Coding agents](.docs-llm/README.md) — what of the agent config is tracked, MCP servers, how the rules reach each harness

Machines and platforms:

- [ThinkPad T480](devices/t480/README.md) · [its root-owned files](devices/t480/system/README.md)
- [MacBook Pro 16" M5 Pro](devices/macbook-pro-m5-16/README.md)
- [HP ProDesk 600 G3](devices/hp-prodesk-600-g3/README.md) — provisioned from [landsman/homelab](https://github.com/landsman/homelab/tree/main/pollos)
- [Omarchy/Arch](os/arch/README.md) · [Kubuntu](os/ubuntu/README.md) · [Windows 11](os/windows/README.md)
