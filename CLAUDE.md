# Home-manager repo

This config is applied by `hms` (`modules/hms.nix`), a wrapper around `home-manager switch` that builds from the local checkout, auto-commits, and tags generations. Read `modules/hms.nix`, `modules/hm-auto-commit.nix` and `NORTH_STAR.md` before assuming how changes get applied.

`/etc/nixos` also composes this repo as a pinned flake input, so what is live can come from either `hms` or the NixOS side. Check which before concluding anything about the live system.
