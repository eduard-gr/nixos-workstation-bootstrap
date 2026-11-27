{ ... }:

# Android development runs inside a Distrobox container (Ubuntu), not in Nix.
# Android Studio, the SDK, NDK, emulator and Gradle all expect a regular FHS
# Linux; inside the container they get one, while $HOME is shared with the
# host so ~/Android/Sdk, ~/.android, ~/.gradle and the projects themselves
# stay where they are. The container is described declaratively in
# android-dev/distrobox.ini — see android-dev/README.md.
#
# /dev/kvm (emulator) comes from tools/kvm.nix plus the "kvm" group on the
# user; distrobox keeps the host groups inside the container. USB phones need
# nothing extra: systemd >= 258 grants uaccess to Android devices on its own.
#
# Everything this needs from the system (distrobox, rootless podman,
# ~/.local/bin on PATH for the exported adb/fastboot) is in tools/distrobox.nix.
{
  imports = [ ./distrobox.nix ];
}
