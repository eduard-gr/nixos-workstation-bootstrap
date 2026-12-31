#!/usr/bin/env bash
# Installs (or updates) Claude Desktop inside the `claude-desktop` distrobox and
# exports it to the host's application menu.
#
# Run from the host; safe to re-run (it is also how the app is updated, and
# it is needed again after `distrobox assemble create --replace`):
#   /etc/nixos/claude-desktop/install-claude-desktop.sh
#
# Cowork runs its tasks in a QEMU/KVM virtual machine, whose packages
# (qemu-system-x86, ovmf, virtiofsd) the .deb only recommends. They are
# skipped by default; to get them:
#   CLAUDE_DESKTOP_COWORK=1 /etc/nixos/claude-desktop/install-claude-desktop.sh
set -euo pipefail

box="${CLAUDE_DESKTOP_BOX:-claude-desktop}"

# On the host: re-run inside the container. The container has its own /etc,
# so /etc/nixos is not there; the host filesystem is mounted at /run/host.
if [ -z "${CONTAINER_ID:-}" ]; then
  exec distrobox enter "$box" -- \
    env CLAUDE_DESKTOP_COWORK="${CLAUDE_DESKTOP_COWORK:-}" \
    bash "/run/host$(realpath "$0")"
fi

# https://code.claude.com/docs/en/desktop-linux
key_url="https://downloads.claude.ai/claude-desktop/key.asc"
key_fpr="31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE"
keyring="/usr/share/keyrings/claude-desktop-archive-keyring.asc"
repo="deb [arch=amd64,arm64 signed-by=$keyring] https://downloads.claude.ai/claude-desktop/apt/stable stable main"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Refuse a key other than the one Anthropic documents: everything apt
# installs from this repository runs with the user's $HOME.
curl -fsSLo "$tmp/key.asc" "$key_url"
found="$(gpg --show-keys --with-colons "$tmp/key.asc" | awk -F: '$1 == "fpr" { print $10; exit }')"
if [ "$found" != "$key_fpr" ]; then
  echo "Signing key fingerprint mismatch: got '$found', expected '$key_fpr'." >&2
  exit 1
fi
sudo install -m 644 "$tmp/key.asc" "$keyring"
echo "$repo" | sudo tee /etc/apt/sources.list.d/claude-desktop.list >/dev/null

# Recommends stay off: they would bring gnome-keyring into the box. The ones
# worth having are listed in distrobox.ini, the Cowork ones here.
packages=(claude-desktop)
if [ -n "${CLAUDE_DESKTOP_COWORK:-}" ]; then
  packages+=(qemu-system-x86 ovmf virtiofsd)
fi

sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"

# `distrobox enter` passes the host session's environment into the box. On
# NixOS that includes LD_LIBRARY_PATH and GTK/GIO module paths pointing into
# /nix/store (which is mounted here); those libraries are built against a
# newer glibc than Ubuntu's and the app dies at startup with
# "version `GLIBC_2.43' not found". The menu entry runs `claude-desktop`
# through PATH, where /usr/local/bin precedes /usr/bin, so it gets this.
sudo tee /usr/local/bin/claude-desktop >/dev/null <<'WRAPPER'
#!/bin/sh
unset LD_LIBRARY_PATH GTK_PATH GIO_EXTRA_MODULES GDK_PIXBUF_MODULE_FILE
exec /usr/bin/claude-desktop "$@"
WRAPPER
sudo chmod 755 /usr/local/bin/claude-desktop

# Links (sign-in, "open in browser") go to the host's browser: the box has
# none. Electron calls xdg-open, which on KDE wants kde-open from the host's
# Plasma; this shim asks the desktop portal instead, over the session bus
# distrobox shares with the host. /usr/local/bin precedes /usr/bin in PATH.
sudo tee /usr/local/bin/xdg-open >/dev/null <<'SHIM'
#!/bin/sh
case "$1" in
  http://* | https://* | mailto:*)
    exec gdbus call --session \
      --dest org.freedesktop.portal.Desktop \
      --object-path /org/freedesktop/portal/desktop \
      --method org.freedesktop.portal.OpenURI.OpenURI "" "$1" "{}" >/dev/null
    ;;
esac
exec /usr/bin/xdg-open "$@"
SHIM
sudo chmod 755 /usr/local/bin/xdg-open

# The menu entry on the host (`distrobox enter claude-desktop -- claude-desktop`).
# It keeps the MimeType line, so the host also routes claude:// links (the
# browser's sign-in callback) into the box. By path, not by name: given a
# name, distrobox-export first tries it as a file relative to the current
# directory, and this repository has a claude-desktop/ directory.
distrobox-export --app /usr/share/applications/com.anthropic.Claude.desktop

echo "Claude Desktop $(dpkg-query -W -f='${Version}' claude-desktop) installed in the '$box' box."
echo "Start it from the KDE menu or: distrobox enter $box -- claude-desktop"
