{ pkgs, lib, ... }:

# Target hardware:
#   Manufactory: Lenovo ThinkPad p15v Gen 3
#   Bios version: N3KET43W (1.21)
#   Cpu type: AMD Ryzen 7 PRO 6850H with Radeon 680M iGPU
#   Gpu type: AMD Radeon 680M iGPU
#   Nvidia gpu type: NVIDIA RTX A2000 Laptop GPU

let
  # Generated on the target laptop by detect-gpu-bus-ids.sh.
  # PRIME cannot be configured safely without the real PCI addresses.
  gpuBusIds = import ./gpu-bus-ids.nix;

  # Freeze #10 (2026-10-09 10:49) hung on an s2idle cycle with the SP5100 TCO
  # watchdog planned at 30 s. It is NOT verified that the TCO stops counting
  # while the SoC sits in S0ix — if it keeps running, every sleep longer than
  # 30 s ends in a watchdog reset that looks exactly like a freeze (new boot,
  # journal ending at "PM: suspend entry", pstore empty).
  # TEST (once, after switching to a generation with the watchdog live):
  #   systemctl show -p RuntimeWatchdogUSec        -> 30s
  #   cat /sys/class/watchdog/watchdog0/state      -> active
  #   systemctl suspend ; wait >= 2 min ; wake up
  #   journalctl -b | grep 'PM: suspend exit'      -> present = TCO is safe
  # If instead the laptop rebooted during that sleep, set this to true: the
  # watchdog is then disarmed in pre-sleep and re-armed right after resume
  # (hangs inside the s2idle entry/exit path are left to pm_trace below).
  pauseWatchdogDuringSleep = false;

  # EXPERIMENT started 2026-10-12 (see FREEZE-PLAN.md next to this file).
  # Across the 20 retained boots every one of the 8 freezes happened 13 min to
  # 2 h 12 min AFTER a resume from s2idle, and none in the 9.6 h of uptime that
  # preceded the first sleep of a boot. The hang is below the kernel (pstore
  # empty, NMI detector silent, TCO counts but its reset never acts), so the
  # cheapest test is to stop suspending altogether: AllowSuspend=no makes
  # logind answer CanSuspend "no" (PowerDevil then hides/skips sleep), the
  # suspend targets are masked as a second barrier, and the lid locks the
  # screen instead. home/p15v-power.nix sets the matching PowerDevil policy.
  # Set back to false after the trial; until then the machine must never
  # reach "PM: suspend entry" in the journal.
  suspendDisabled = true;

  # EXPERIMENT started 2026-11-30 (FREEZE-PLAN.md item 6). Freezes #13-#16 all
  # happened with zero suspend cycles on NVIDIA 615.78.08 (kernels 7.2.10,
  # 7.3.4, 7.3.5; about 208 h, 4 freezes), while 615.71.09 ran 171 h clean.
  # While true the NVIDIA driver is not installed at all and nouveau is
  # blacklisted, so no kernel driver ever touches the RTX A2000: the desktop
  # runs on the Radeon 680M alone. Lost meanwhile: nvidia-offload, nvidia-smi,
  # CUDA in the ollama container and the `ai` distrobox (tools/ai.nix follows
  # services.xserver.videoDrivers and falls back to the CPU), Dynamic Boost.
  # Verify after the switch + reboot:
  #   lsmod | grep -iE 'nvidia|nouveau'            -> empty
  #   lspci -k -s 01:00.0                          -> no "Kernel driver in use"
  # Success criterion: 2 weeks / >= 200 h of uptime without an unclean boot.
  # Set back to false to restore the PRIME offload setup unchanged.
  # RESULT 2026-12-20: freeze #17 came after 313 clean hours WITHOUT the
  # driver (331 h, 1 freeze, against 4 freezes in about 208 h with it), so the
  # driver aggravates the fault but is not its root. Driver back on 2026-12-21
  # (FREEZE-PLAN.md item 7): with it the freezes come about every 52 h, which
  # makes a 200 h trial of the next lever conclusive.
  nvidiaDisabled = false;

  # EXPERIMENT started 2026-12-21 (FREEZE-PLAN.md item 7), together with BIOS
  # 1.32 / EC 1.18 and the NVIDIA driver back in. processor.max_cstate=1 keeps
  # every core out of ACPI C2/C3 (cpuidle driver here is acpi_idle), the usual
  # cure for AMD platforms that hang in deep idle; most of the 17 freezes hit
  # an idle, locked machine. Costs some idle power and heat.
  # Verify after the reboot:
  #   grep -o 'processor.max_cstate=1' /proc/cmdline
  #   cat /sys/devices/system/cpu/cpu0/cpuidle/state*/name   -> POLL, C1 only
  # Success criterion: >= 200 h of uptime without an unclean boot.
  cstateLimited = true;
in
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
    ../../tools/gpu-monitor.nix
    ../../tools/gpu-stress.nix
    ../../tools/ai.nix
    ../../tools/agentic.nix
    ../../tools/remote-debug.nix
  ];

  assertions = [
    {
      assertion =
        gpuBusIds.amdgpuBusId != ""
        && gpuBusIds.nvidiaBusId != ""
        # Equal IDs mean detection picked the same card twice (an old
        # detect-gpu-bus-ids.sh bug did exactly that), never a valid PRIME pair.
        && gpuBusIds.amdgpuBusId != gpuBusIds.nvidiaBusId;
      message = ''
        Fill hosts/p15v/gpu-bus-ids.nix with the real AMD and NVIDIA PCI Bus IDs
        (they must be non-empty and different). Run on the ThinkPad P15v:
          nix shell nixpkgs#pciutils -c bash ./detect-gpu-bus-ids.sh
      '';
    }
  ];

  # Recent kernel for the Ryzen 7 PRO 6850H / Radeon 680M platform.
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # Freeze debugging (FREEZE-PLAN.md item 4): adds a "Memtest86+" entry to the
  # systemd-boot menu. Boot it once without touching the default entry:
  #   sudo bootctl set-oneshot memtest86.conf && sudo systemctl reboot
  # It runs until Esc; results exist only on screen (Pass / Errors counters).
  boot.loader.systemd-boot.memtest86.enable = true;

  # Store NVIDIA video-memory snapshots outside a potentially RAM-backed /tmp.
  # amd_pstate=active gives the kernel full EPP-based control of the Zen3+
  # (Rembrandt) CPU's frequency scaling, instead of falling back to the
  # older acpi-cpufreq / "guided" behaviour.
  boot.kernelParams = lib.optionals (!nvidiaDisabled) [
    # Receives the VRAM snapshot on suspend — see checklist item 5.
    # NVreg_UseKernelSuspendNotifiers and NVreg_PreserveVideoMemoryAllocations
    # are deliberately NOT repeated here: the NixOS NVIDIA module already sets
    # both via hardware.nvidia.moduleParams (from powerManagement.enable and
    # .kernelSuspendNotifier below) and writes them to modprobe.d.
    "nvidia.NVreg_TemporaryFilePath=/var/tmp"

    # Correct for this machine: /sys/power/mem_sleep offers only "[s2idle]"
    # (verified on the P15v, 2026-10-05) — the platform has no S3/"deep" at
    # all, so S0ix power management matches reality. The module does not set
    # this one itself.
    "nvidia.NVreg_EnableS0ixPowerManagement=1"
  ]
  ++ lib.optional cstateLimited "processor.max_cstate=1"
  ++ [
    "amd_pstate=active"

    # The three below are workarounds, and each one costs sleep quality. When
    # bisecting a suspend/resume problem, remove them ONE AT A TIME and re-test;
    # dropping all three at once tells you nothing.
    #   nvme_core...=0 disables NVMe APST outright, so the SSD never enters a
    #                  low-power state during s2idle.
    #   pcie_aspm=off  keeps PCIe links out of low-power states, which works
    #                  against both S0ix residency and the RTD3 runtime
    #                  power-down enabled by nvidia.powerManagement.finegrained
    #                  just below — this file asks for both at once.
    #   iommu=soft     forces SWIOTLB instead of the hardware IOMMU; unusual on
    #                  AMD and at odds with the PCI passthrough that
    #                  tools/kvm.nix implies.
    "nvme_core.default_ps_max_latency_us=0"
    "pcie_aspm=off"
    "iommu=soft"

    # Freeze debugging (added 2026-10-06 after a series of hard hangs that left
    # nothing in the journal — six unclean shutdowns since 2026-07-20). Enables
    # the perf-based hard-lockup detector. Costs one hw-PMU counter.
    # NOTE 1: this parameter alone is NOT enough — TLP's default NMI_WATCHDOG=0
    # switches the detector back off at boot (found 2026-10-07: sysctl
    # kernel.nmi_watchdog read 0 despite this flag, so the 17:35 freeze left
    # pstore empty). services.tlp.settings.NMI_WATCHDOG below keeps it on.
    # NOTE 2: the detector by itself only *prints* a warning to dmesg, which
    # never reaches disk when the whole machine is dead (2026-10-08 20:33 freeze
    # with this flag live: pstore still empty). It panics — and thereby dumps
    # dmesg into EFI pstore — only with kernel.hardlockup_panic=1, set in
    # boot.kernel.sysctl below (CONFIG_BOOTPARAM_HARDLOCKUP_PANIC is unset in
    # the nixpkgs kernel).
    "nmi_watchdog=1"
  ];

  # Load amdgpu in the initrd so the iGPU (the boot/display GPU in this PRIME
  # offload setup) gets KMS as early as possible, avoiding a mode switch/flicker
  # right before the display manager starts.
  boot.initrd.kernelModules = [ "amdgpu" ];

  # nvidiaDisabled: without the proprietary module the in-tree nouveau would
  # bind the A2000 instead, which would only swap one driver for another.
  boot.blacklistedKernelModules = lib.optionals nvidiaDisabled [
    "nouveau"
    "nvidiafb"
    "nvidia"
    "nvidia_drm"
    "nvidia_modeset"
    "nvidia_uvm"
  ];

  networking.hostName = "p15v";

  # Firmware / microcode
  hardware.enableRedistributableFirmware = true;
  hardware.enableAllFirmware = true;
  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;

  # Wayland + SDDM. Xorg itself is not used as the desktop session, but the
  # videoDrivers option is also consumed by the NixOS NVIDIA module.
  services.xserver.enable = false;
  services.xserver.videoDrivers = [ "amdgpu" ] ++ lib.optional (!nvidiaDisabled) "nvidia";

  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
  };

  # AMD Radeon 680M + NVIDIA RTX A2000 hybrid graphics.
  # The desktop runs on the Radeon 680M; demanding applications can be started
  # with: nvidia-offload <program>
  hardware.nvidia = lib.mkIf (!nvidiaDisabled) {
    # Newest production/new-feature branch packaged for the selected kernel
    # (flake.nix currently tracks nixos-unstable). To include beta drivers in
    # future, use "bleeding_edge".
    branch = "latest";

    # RTX A2000 is Ampere, so use NVIDIA's open kernel modules.
    open = true;
    modesetting.enable = true;
    nvidiaSettings = true;
    videoAcceleration = true;

    # Better suspend/hibernate handling and runtime power-off in PRIME offload.
    powerManagement = {
      enable = true;
      # TEMPORARILY disabled 2026-10-06: suspect for the recurring hard hangs
      # (several happened while idle or entering s2idle, i.e. with the dGPU in
      # RTD3 D3cold). Re-enable after a week or two without freezes to confirm
      # or clear it.
      # On its own this does NOT keep the card powered: it merely drops the
      # explicit NVreg_DynamicPowerManagement=0x02, and the driver default (3 =
      # "auto") still enables fine-grained RTD3 on Ampere laptops. Verified
      # 2026-10-07: /proc/driver/nvidia/gpus/*/power reported "Runtime D3
      # status: Enabled (fine-grained)" and the A2000 sat in D3cold while the
      # freeze happened. Hence the explicit 0x00 in moduleParams below.
      finegrained = false;
      kernelSuspendNotifier = true;
    };

    # Pin RTD3 off explicitly (see powerManagement.finegrained above). Flip to
    # "0x02" (or finegrained = true) to re-enable runtime power-off. Check with:
    #   cat /sys/bus/pci/devices/0000:01:00.0/power/runtime_status  -> active
    moduleParams.nvidia.NVreg_DynamicPowerManagement = "0x00";

    # The P15v Gen 3 AMD advertises NVIDIA Dynamic Boost 2.0 support.
    dynamicBoost.enable = true;

    prime = {
      amdgpuBusId = gpuBusIds.amdgpuBusId;
      nvidiaBusId = gpuBusIds.nvidiaBusId;

      offload = {
        enable = true;
        enableOffloadCmd = true;
      };
    };
  };

  # OpenGL / Vulkan / VA-API. The NixOS NVIDIA module adds the matching NVIDIA
  # userspace libraries and nvidia-vaapi-driver automatically; the Mesa drivers
  # for the iGPU come with hardware.graphics.enable itself. extraPackages is
  # only for extra driver backends.
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    extraPackages = with pkgs; [
      libva-vdpau-driver
    ];
  };

  environment.systemPackages = with pkgs; [
    mesa-demos
    vulkan-tools
    libva-utils
    wayland-utils
    pciutils
  ];

  environment.sessionVariables = {
    NIXOS_OZONE_WL = "1";
    QT_QPA_PLATFORM = "wayland";
    SDL_VIDEODRIVER = "wayland";
    MOZ_ENABLE_WAYLAND = "1";
  };

  # Bluetooth
  hardware.bluetooth.enable = true;
  services.blueman.enable = true;

  # ThinkPad firmware and ACPI support
  services.fwupd.enable = true;
  services.acpid.enable = true;

  # Power management
  services.tlp = {
    enable = true;
    settings = {
      # TLP defaults to NMI_WATCHDOG=0 and would silently undo the
      # nmi_watchdog=1 kernel parameter above (freeze debugging).
      NMI_WATCHDOG = 1;

      # TLP's default on AC is "performance", where the EC holds the fan at
      # about 3500 rpm even with the CPU idle at 44 C (measured 2026-11-30).
      # Battery keeps TLP's default (low-power).
      PLATFORM_PROFILE_ON_AC = "balanced";
    };
  };
  services.power-profiles-daemon.enable = lib.mkForce false;

  # Fingerprint reader
  services.fprintd.enable = true;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  nixpkgs.config.allowUnfree = true;
  environment.variables.NIXPKGS_ALLOW_UNFREE = "1";

  # Keep only a limited number of old generations.
  boot.loader.systemd-boot.configurationLimit = 10;

  boot.kernel.sysctl = {
    "user.max_user_namespaces" = 28633;

    # Freeze debugging, pairs with nmi_watchdog=1 in kernelParams: panic (and
    # thereby record to pstore) when a task sits in D state for longer than
    # hung_task_timeout_secs (default 120s) instead of silently hanging.
    "kernel.hung_task_panic" = 1;

    # 2026-10-09: the 9th freeze (2026-10-08 20:33, generation 12, RTD3 off,
    # nmi_watchdog on, machine actively in use) left pstore empty because the
    # lockup detectors only warn by default. Make a detected hard or soft lockup
    # panic, so the dump lands in /sys/fs/pstore, and auto-reboot 30 s after any
    # panic instead of sitting on a frozen desktop forever (kernel.panic=0).
    "kernel.hardlockup_panic" = 1;
    "kernel.softlockup_panic" = 1;
    "kernel.panic" = 30;
  };

  # Hardware watchdog (SP5100 TCO, /dev/watchdog0, module sp5100_tco is already
  # loaded but idle). systemd pets it every runtimeTime/2; if the kernel stops
  # scheduling entirely — a platform/firmware hang the NMI watchdog cannot see —
  # the TCO resets the machine. Diagnostic value: a TCO reboot with an EMPTY
  # pstore afterwards means the hang is below the kernel (SMI/firmware/PCIe),
  # a non-empty pstore means a kernel-level lockup with a backtrace to read.
  systemd.settings.Manager.RuntimeWatchdogSec = "30s";

  # ---------------------------------------------------------------------------
  # s2idle hang capture (2026-10-09, after freeze #10 which hung either while
  # entering s2idle or on the following wake — journald is frozen before the
  # device suspend phase, so the journal cannot tell the two apart).
  #
  # /sys/power/pm_trace (CONFIG_PM_TRACE_RTC, present on this kernel): while
  # set, the kernel stores a hash of the device currently being suspended or
  # resumed in the RTC CMOS at every step. After a hang + power cycle the
  # NEXT boot prints which device it was:
  #   journalctl -b -k | grep -iE 'Magic number|hash matches'
  # Side effect: the RTC holds garbage after every cycle. The running clock is
  # unaffected (TSC is a nonstop clocksource and the kernel refuses to read an
  # "abused" RTC), and systemd-timesyncd rewrites the RTC on its next NTP
  # sync — the resume hook forces that sync immediately. After a crash reboot
  # the clock may be a few minutes stale until NTP answers.
  #
  # powerDownCommands run in sleep-actions.service before sleep.target;
  # resumeCommands run when that unit is stopped, i.e. right after resume.
  # ---------------------------------------------------------------------------
  powerManagement.powerDownCommands = ''
    if [ -w /sys/power/pm_trace ]; then
      echo 1 > /sys/power/pm_trace
    fi
  ''
  + lib.optionalString pauseWatchdogDuringSleep ''
    busctl set-property org.freedesktop.systemd1 /org/freedesktop/systemd1 \
      org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t 0 || true
  '';

  powerManagement.resumeCommands = ''
    systemctl restart systemd-timesyncd.service || true
  ''
  + lib.optionalString pauseWatchdogDuringSleep ''
    busctl set-property org.freedesktop.systemd1 /org/freedesktop/systemd1 \
      org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t 30000000 || true
  '';

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };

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

  # ---------------------------------------------------------------------------
  # SUSPEND / HIBERNATE — audit checklist, re-verified on the P15V 2026-10-05
  #
  # 1. RESOLVED. The logind keys below used to be spelled LidSwitch/PowerKey/
  #    PowerKeyLongPress; logind.conf(5) wants Handle* names, and systemd
  #    logged "Unknown key 'LidSwitch' in section [Login], ignoring" for all
  #    three. They are renamed now. (services.logind.settings.Login is a
  #    freeform attrset — NixOS writes through whatever it is given without
  #    validating, so typos here are silent.)
  #
  # 2. STILL OPEN. Renaming them changes little under KDE: PowerDevil takes
  #    the lid and the power key away from logind with an inhibitor in
  #    "block" mode (verified: systemd-inhibit --list shows PowerDevil with
  #    handle-power-key:handle-suspend-key:handle-hibernate-key:
  #    handle-lid-switch, mode block), so Plasma's own power settings decide.
  #    logind only governs the no-session case (SDDM greeter, TTY). The real
  #    policy belongs in Plasma, which can be declared via plasma-manager in
  #    home/eg.nix — that file currently sets nothing power-related.
  #
  # 3. VERIFIED, with one caveat. Swap exists and is large enough: a 59.6 GiB
  #    partition vs 30 GiB RAM, declared in hardware-configuration.nix as
  #    /dev/disk/by-uuid/... — the /dev/ prefix means stage-1 derives the
  #    resume device from it automatically. CAVEAT: the root filesystem is on
  #    LUKS (cryptroot) but the swap partition is NOT encrypted, so
  #    hibernation writes the full RAM image to disk in plaintext. To close
  #    that hole, move swap inside LUKS (or a second LUKS volume) — resume
  #    then needs the initrd to unlock it.
  #
  # 4. VERIFIED. /sys/power/mem_sleep is "[s2idle]" — s2idle is the ONLY mode
  #    this platform offers, there is no S3/"deep". SuspendState=mem below
  #    therefore always resolves to s2idle, and NVreg_EnableS0ixPowerManagement
  #    (kernelParams above) agrees with reality. Nothing to pin: with a single
  #    available mode, mem_sleep_default= would be a no-op.
  #
  # 5. VERIFIED. /var/tmp (receives the VRAM snapshot via
  #    NVreg_TemporaryFilePath) is a btrfs subvolume on cryptroot, not tmpfs,
  #    so the 4-8 GB A2000 snapshot does not land back in RAM.
  #
  # 6. If resume breaks on the GPU specifically: kernelSuspendNotifier = true
  #    means nixpkgs deliberately does NOT create the nvidia-suspend,
  #    nvidia-hibernate and nvidia-resume services (confirmed: no such units
  #    exist on the running system). Flipping it to false brings the classic
  #    scripts back and is a useful bisect lever.
  #
  # 7. Dynamic Boost is real on this machine: nvidia-powerd is active
  #    (running). After a failed wake-up, these show where it fell over:
  #      journalctl -b -1 -p err --no-pager | tail -40
  #      journalctl -b | grep -iE "PM: |suspend|resume|hibernat" | tail -40
  # ---------------------------------------------------------------------------

  # Suspend first, then hibernate after the configured delay. These only apply
  # outside a Plasma session — see checklist item 2. While suspendDisabled is
  # set the lid only locks the screen (logind side; PowerDevil is configured
  # the same way in home/p15v-power.nix).
  services.logind.settings.Login.HandleLidSwitch =
    if suspendDisabled then "lock" else "suspend-then-hibernate";
  services.logind.settings.Login.HandleLidSwitchExternalPower =
    lib.mkIf suspendDisabled "lock";
  services.logind.settings.Login.HandlePowerKey = "hibernate";
  services.logind.settings.Login.HandlePowerKeyLongPress = "poweroff";

  systemd.sleep.settings.Sleep = {
    HibernateDelaySec = "30m";
    SuspendState = "mem";
    # logind reads this: CanSuspend -> "no", every Suspend() request is
    # refused (also implies AllowSuspendThenHibernate=no, AllowHybridSleep=no).
    AllowSuspend = lib.mkIf suspendDisabled "no";
  };

  # Second barrier: even `systemctl suspend` as root fails on a masked target.
  # hibernate.target and sleep.target stay untouched.
  systemd.targets = lib.mkIf suspendDisabled {
    suspend.enable = false;
    hybrid-sleep.enable = false;
    suspend-then-hibernate.enable = false;
  };

  # Keep the value from the installed system. Do not change it merely because
  # the NixOS channel was upgraded.
  system.stateVersion = "26.05";
}
