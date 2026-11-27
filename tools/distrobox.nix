{ pkgs, ... }:

# Distrobox on rootless podman: the shared base for the container-based
# toolboxes (tools/android.nix, tools/ai.nix). Each box is described by a
# distrobox.ini in its own directory (android-dev/, ai-dev/).
{
  environment.systemPackages = with pkgs; [
    distrobox
  ];

  # Rootless podman is distrobox's preferred backend. It coexists with the
  # docker daemon from tools/docker.nix as long as dockerCompat stays off
  # (dockerCompat would install a `docker` shim that collides with it).
  virtualisation.podman = {
    enable = true;
    dockerCompat = false;
    defaultNetwork.settings.dns_enabled = true;
  };

  # Both docker and podman are installed; pin distrobox to podman so it never
  # picks the rootful docker daemon (which would need sudo for every command).
  environment.etc."distrobox/distrobox.conf".text = ''
    container_manager="podman"
  '';

  # Boxes export their commands (adb/fastboot, llama-*) as wrappers into
  # ~/.local/bin; put that on PATH for host shells.
  environment.localBinInPath = true;
}
