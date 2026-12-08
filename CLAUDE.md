# Home-manager repo

This repo is applied by two paths, and the live system can be running either:

1. **`hms`** (`modules/hms.nix`): `home-manager switch` from the local checkout.
2. **NixOS**: `/etc/nixos/flake.nix` takes this repo from GitHub as the input `home-manager-config`, pinned in `/etc/nixos/flake.lock`. It re-applies on every boot and every `nixos-rebuild`, overwriting what `hms` last applied.

So a feature that is committed here but missing from the live system usually means the pin in `/etc/nixos/flake.lock` is stale. Push to `origin/main`, then bump it (user runs, needs sudo):

```
sudo nix flake update home-manager-config --flake /etc/nixos
sudo nixos-rebuild switch --flake /etc/nixos#nixos
```

Gotchas when reading the live config:
- `kb_options` swaps Alt and Super, so Hyprland sees the physical Right Alt as `Super_R` and the Copilot key as `ALT_SHIFT+F23`.
- `~/.config/hypr/hyprland.conf` is a store symlink; `grep -r` on the directory finds nothing.
