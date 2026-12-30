{ pkgs, ... }:

{
  # Bare interpreter for ad-hoc scripts. Libraries (pandas, scipy, ...) live in
  # the per-project dev shell: `nix flake init -t /etc/nixos#python`.
  environment.systemPackages = with pkgs; [
    python314
  ];
}
