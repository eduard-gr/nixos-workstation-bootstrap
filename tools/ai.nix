# Local LLM toolbox. The GPU-heavy parts run in containers from upstream
# images, so nothing CUDA-related is compiled locally (ollama-cuda and
# llama-cpp with cudaSupport are not on cache.nixos.org and took hours):
#
#   ollama      rootful podman container run by systemd (podman-ollama.service)
#   llama.cpp,  the `ai` distrobox, built on the llama.cpp CUDA image; see
#   Python      ai-dev/README.md. Its llama-* tools are exported to the host.
#   GUIs and    still Nix packages: AppImages with their own runtimes and thin
#   clients     HTTP clients gain nothing from a container.
#
# Enable per host by importing it from hosts/<name>/configuration.nix.
#
# The NVIDIA GPU reaches containers through CDI: nvidia-container-toolkit
# generates a spec from the running driver and podman injects the device nodes
# and driver libraries for `--device nvidia.com/gpu=all`. Distrobox's own
# nvidia=true looks for the driver in FHS paths and does not work on NixOS.
# On a host without NVIDIA (l14) the same containers run on the CPU; use the
# non-CUDA image tags noted in ai-dev/distrobox.ini.
#
# Sizing on p15v (RTX A2000 Laptop, 4 GB VRAM, 30 GB RAM): a 3-4B model at
# Q4 fits entirely in VRAM; 7-8B runs with partial offload (ollama splits
# automatically, `ollama ps` shows the CPU/GPU ratio; llama.cpp via -ngl N);
# anything bigger runs from RAM on the CPU. Watch it with nvtop / gpustat
# (tools/gpu-monitor.nix).
#
# Images are pinned by tag and are NOT covered by flake.lock: bump the tags
# here and in ai-dev/distrobox.ini by hand.
#
# Not enabled here on purpose:
#   open-webui  browser chat UI over ollama; add it as another entry under
#               virtualisation.oci-containers (ghcr.io/open-webui/open-webui).
#               Jan/LM Studio cover the GUI need.
#   torch, vllm `pip install` inside the ai box when needed (the wheels bundle
#               their own CUDA); vllm wants far more than 4 GB VRAM.
{ config, lib, pkgs, ... }:

let
  hasNvidia = builtins.elem "nvidia" config.services.xserver.videoDrivers;
in
{
  imports = [ ./distrobox.nix ];

  # Writes the CDI spec to /run/cdi at boot; read by rootful podman (ollama
  # below) and rootless podman (the ai distrobox) alike.
  hardware.nvidia-container-toolkit.enable = hasNvidia;

  # ollama on 127.0.0.1:11434, the OpenAI-compatible backend for oterm, aichat
  # and Jan below. Logs: `journalctl -u podman-ollama`.
  # State (models, keys) lives in /var/lib/ai/ollama, not in the DynamicUser
  # directory /var/lib/private/ollama of the former services.ollama; see
  # ai-dev/README.md for moving the models over.
  virtualisation.oci-containers = {
    backend = "podman";
    containers.ollama = {
      image = "docker.io/ollama/ollama:0.40.15";
      ports = [ "127.0.0.1:11434:11434" ];
      volumes = [ "/var/lib/ai/ollama:/root/.ollama" ];
      devices = lib.optionals hasNvidia [ "nvidia.com/gpu=all" ];
    };
  };

  # The CDI spec must exist before podman resolves nvidia.com/gpu=all.
  systemd.services.podman-ollama = lib.mkIf hasNvidia {
    after = [ "nvidia-container-toolkit-cdi-generator.service" ];
    wants = [ "nvidia-container-toolkit-cdi-generator.service" ];
  };

  # podman does not create a missing bind-mount source.
  systemd.tmpfiles.rules = [ "d /var/lib/ai/ollama 0755 root root -" ];

  environment.systemPackages = with pkgs; [
    # CPU build from the binary cache, used only as the client for the
    # container (`ollama run qwen2.5:3b`, `ollama ps`, `ollama pull`).
    ollama

    # GUIs (AppImage packages, each keeps its own model directory)
    lmstudio    # unfree; ~/.lmstudio, model browser + local OpenAI server
    jan         # open source; bundled llama.cpp, can also point at ollama

    # Terminal clients
    # TUI chat over ollama. nixpkgs generates the three shell completions in
    # parallel process substitutions; each run creates $HOME/.../config.json
    # and another may read it while still empty (JSONDecodeError, build
    # fails). Generate them one at a time. Drop the override once nixpkgs
    # does the same.
    (oterm.overrideAttrs (old: {
      postInstall = lib.optionalString (old ? postInstall) ''
        for sh in bash fish zsh; do
          _OTERM_COMPLETE=source_$sh $out/bin/oterm > oterm.$sh
        done
        installShellCompletion --cmd oterm oterm.{bash,fish,zsh}
      '';
    }))
    aichat      # CLI/REPL for ollama, llama-server and any OpenAI-style API
  ];
}
