#!/usr/bin/env bash
# Finishes the `ai` distrobox after `distrobox assemble create`:
#   - wrappers for the image's llama-* tools in /usr/local/bin,
#   - the same tools exported to the host's ~/.local/bin,
#   - a Python venv in ~/.venvs/ai with huggingface-hub and gguf.
#
# Run from the host; safe to re-run (needed again after --replace):
#   /etc/nixos/ai-dev/setup.sh
set -euo pipefail

box="${AI_BOX:-ai}"

# On the host: re-run inside the container. The container has its own /etc,
# so /etc/nixos is not there; the host filesystem is mounted at /run/host.
if [ -z "${CONTAINER_ID:-}" ]; then
  exec distrobox enter "$box" -- bash "/run/host$(realpath "$0")"
fi

app=/app
if ! ls "$app"/llama-* >/dev/null 2>&1; then
  echo "No llama-* tools in $app: is this the llama.cpp image?" >&2
  exit 1
fi

# The image finds its shared libraries through ENV LD_LIBRARY_PATH, but
# `distrobox enter` replaces that with the host's value (a /nix/store path on
# NixOS), so each tool gets a wrapper that sets it explicitly. The NVIDIA
# driver libraries injected by CDI are found through the ld.so cache.
libs="$app:/usr/local/cuda/lib64"
for bin in "$app"/llama-*; do
  [ -f "$bin" ] && [ -x "$bin" ] || continue
  name="$(basename "$bin")"
  sudo tee "/usr/local/bin/$name" >/dev/null <<EOF
#!/bin/sh
export LD_LIBRARY_PATH="$libs"
exec "$bin" "\$@"
EOF
  sudo chmod 755 "/usr/local/bin/$name"
  distrobox-export --bin "/usr/local/bin/$name" --export-path "$HOME/.local/bin" >/dev/null
done
echo "Exported to ~/.local/bin: $(cd "$app" && ls llama-* | tr '\n' ' ')"

venv="$HOME/.venvs/ai"
if [ ! -x "$venv/bin/python" ]; then
  python3 -m venv "$venv"
fi
"$venv/bin/pip" install --quiet --upgrade pip huggingface-hub gguf
# The venv's interpreter is the container's /usr/bin/python3, so its scripts
# only run inside the box; export the useful ones to the host as well.
for name in hf gguf-dump gguf-set-metadata gguf-convert-endian gguf-new-metadata; do
  [ -x "$venv/bin/$name" ] || continue
  distrobox-export --bin "$venv/bin/$name" --export-path "$HOME/.local/bin" >/dev/null
done
echo "Python venv: $venv (hf, gguf-dump, ... exported to ~/.local/bin)"

if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi --query-gpu=name,memory.total --format=csv,noheader
else
  echo "nvidia-smi not found in the container: llama.cpp will run on the CPU."
fi
