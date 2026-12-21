{ pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    claude-code
    antigravity-cli # successor of gemini-cli, which nixpkgs is removing
  ];
}
