{ pkgs, lib, ... }:

# Target hardware:
#   Processor MD Ryzen 5 4500U
#   Graphics Integrated AMD Radeon
#   Memory 64GB SO-DIMM DDR4-3200
#   Chipset AMD SoC Platform
#   Storage 512GB SSD M.2 2280 PCIe® 3.0x4 NVMe® Opal 2.0

{
  imports = [
    ./hardware-configuration.nix

    ../../general/i18n.nix
    ../../general/pipewire.nix
    ../../general/network.nix

    ../../workspace/kde.nix

    ../../tools/common.nix
    ../../tools/dropbox.nix
    ../../tools/docker.nix
    ../../tools/www.nix
    ../../tools/development.nix
    ../../tools/php85.nix
    ../../tools/libreoffice.nix
    ../../tools/multimedia.nix
    ../../tools/3d.nix
    ../../tools/kvm.nix
    ../../tools/android.nix
    ../../tools/claude-desktop.nix
    ../../tools/python.nix
    ../../tools/frontend.nix
    ../../tools/agentic.nix

    ../../tools/printing.nix
  ];

  # Use latest kernel.
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  networking.hostName = "l14";

  # Firmware / microcode
  hardware.enableRedistributableFirmware = true;
  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;

  swapDevices = [ {
     device = "/dev/nvme0n1p2";
     randomEncryption.enable = false;
   } ];

  services.xserver.enable = false;
  #services.xserver.videoDrivers = [ "amdgpu" ];

  #enable wayland + sddm for correct fas user switch
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };


  # (OpenGL/Vulkan/VA-API)
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    extraPackages = with pkgs; [
      mesa
      libva
      libva-utils
      libva-vdpau-driver
      libvdpau-va-gl
      vulkan-loader
      vulkan-validation-layers
    ];
  };

  environment.systemPackages = with pkgs; [
    mesa
    mesa-demos
    vulkan-tools
    wayland
    wayland-utils
  ];

  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";  # for Electron/Chromium
    # LIBVA_DRIVER_NAME = "radeonsi";
    QT_QPA_PLATFORM = "wayland";
    SDL_VIDEODRIVER = "wayland";
    MOZ_ENABLE_WAYLAND = "1";
  };

  # Bluetooth
  hardware.bluetooth.enable = true;
  services.blueman.enable = true;

  # ThinkPad: firmware update
  services.fwupd.enable = true;
  services.acpid.enable = true;

  # ThinkPad + Linux: tlp power control
  services.tlp.enable = true;
  services.power-profiles-daemon.enable = lib.mkForce false;

  #  fingerprint readers handling.
  services.fprintd.enable = true;

  # Enable experimental features
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # Allow unfree packages
  nixpkgs.config = {
    allowUnfree = true;
  };

  hardware.enableAllFirmware = true;
  environment.variables = {
    NIXPKGS_ALLOW_UNFREE = "1";
  };

  # Cap old NixOS generations
  # https://hugosum.com/blog/how-to-avoid-too-many-old-nixos-generations
  boot.loader.systemd-boot.configurationLimit = 10; # only 10 generations are kept
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users.eg = {
    isNormalUser = true;
    initialPassword = "";
    description = "eg";
    extraGroups = [
      "networkmanager"
      "wheel"
      "docker"
      "libvirtd"
      "kvm"
    ];
  };

  security.sudo.wheelNeedsPassword = true;

  # Suspend first then hibernate when closing the lid; hibernate on power
  # button, poweroff on long press. logind.conf(5) wants the Handle* names —
  # the earlier LidSwitch/PowerKey spellings were silently ignored by systemd
  # ("Unknown key ... in section [Login]"). Note that inside a Plasma session
  # PowerDevil overrides these with a block-mode inhibitor; logind only
  # governs the no-session case (SDDM greeter, TTY).
  services.logind.settings.Login.HandleLidSwitch = "suspend-then-hibernate";
  services.logind.settings.Login.HandlePowerKey = "hibernate";
  services.logind.settings.Login.HandlePowerKeyLongPress = "poweroff";

  # Suspend first
  boot.kernelParams = ["mem_sleep_default=deep"];

  # Define time delay for hibernation
  # systemd.sleep.extraConfig = ''
  #   HibernateDelaySec=30m
  #   SuspendState=mem
  # '';
  systemd.sleep.settings = {
    Sleep = {
      HibernateDelaySec = "30m";
      SuspendState = "mem";
    };
  };


  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?
}
