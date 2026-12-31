{ ... }:

# Claude Desktop runs inside a Distrobox container (Ubuntu), not in Nix:
# Anthropic publishes the Linux build only as a .deb in its own apt
# repository. The container is described in claude-desktop/distrobox.ini and
# the app is installed and exported to the KDE menu by
# claude-desktop/install-claude-desktop.sh — see claude-desktop/README.md.
#
# $HOME is shared with the host, so settings and the sign-in survive a
# container rebuild; the sign-in token itself is kept in KDE Wallet, reached
# over the session bus that distrobox shares with the host.
#
# Everything this needs from the system (distrobox, rootless podman) is in
# tools/distrobox.nix. Cowork additionally uses /dev/kvm and /dev/vhost-vsock
# (tools/kvm.nix plus the "kvm" group on the user).
{
  imports = [ ./distrobox.nix ];
}
