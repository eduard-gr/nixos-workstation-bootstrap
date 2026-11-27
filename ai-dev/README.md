# Локальные LLM (Podman + Distrobox)

GPU-зависимая часть набора работает в контейнерах из готовых образов, поэтому
CUDA-варианты `ollama` и `llama.cpp` больше не собираются локально.

| Что | Где | Как запускается |
|---|---|---|
| `ollama` (сервер) | rootful podman, образ `docker.io/ollama/ollama` | systemd: `podman-ollama.service`, порт `127.0.0.1:11434` |
| `llama.cpp` (`llama-server`, `llama-cli`, `llama-bench`, `llama-quantize`, …) | distrobox `ai`, образ `ghcr.io/ggml-org/llama.cpp:full-cuda-*` | с хоста, обёртки в `~/.local/bin` |
| `hf`, `gguf-dump`, `gguf-set-metadata` | venv `~/.venvs/ai` внутри `ai` | с хоста, обёртки в `~/.local/bin` |
| `ollama` (клиент), `oterm`, `aichat`, LM Studio, Jan | Nix (`tools/ai.nix`) | как обычно |

NVIDIA попадает в контейнеры через CDI: `hardware.nvidia-container-toolkit`
генерирует спецификацию в `/run/cdi`, podman по флагу
`--device nvidia.com/gpu=all` подключает устройства и библиотеки драйвера.

## Первый запуск

### Шаг 0. Системная часть

`tools/ai.nix` должен быть в `imports` хоста.

```bash
sudo nixos-rebuild switch --flake /etc/nixos#p15v
ls /run/cdi                                   # спецификация CDI на месте
systemctl status podman-ollama                # первый старт скачивает образ (~3.4 ГБ)
```

### Шаг 1. Перенести модели ollama (один раз)

Прежний `services.ollama` хранил состояние в `/var/lib/private/ollama`
(DynamicUser), контейнер — в `/var/lib/ai/ollama`:

```bash
sudo systemctl stop podman-ollama
sudo mv /var/lib/private/ollama/models /var/lib/ai/ollama/models
sudo chown -R root:root /var/lib/ai/ollama
sudo systemctl start podman-ollama
ollama list                                   # модели на месте
sudo rm -rf /var/lib/private/ollama /var/lib/ollama   # остатки старого сервиса
```

Проверка GPU:

```bash
ollama run qwen2.5:3b "hi"
ollama ps                                     # колонка PROCESSOR: 100% GPU
```

### Шаг 2. Контейнер `ai`

```bash
distrobox assemble create --file /etc/nixos/ai-dev/distrobox.ini
/etc/nixos/ai-dev/setup.sh
```

Образ весит ~3.7 ГБ (8.8 ГБ на диске). `setup.sh` запускается с хоста и сам
перезапускается внутри контейнера: создаёт обёртки для `llama-*`, экспортирует
их и `hf`/`gguf-*` в `~/.local/bin`, создаёт venv `~/.venvs/ai` и в конце
печатает вывод `nvidia-smi`. Если вместо него строка `nvidia-smi not found` —
GPU в контейнер не попал, см. [диагностику](#диагностика).

## Повседневная работа

```bash
hf download bartowski/Qwen2.5-3B-Instruct-GGUF Qwen2.5-3B-Instruct-Q4_K_M.gguf --local-dir ~/models
llama-server -m ~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf -ngl 99 --port 8080
llama-bench  -m ~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf -ngl 99
gguf-dump --no-tensors ~/models/Qwen2.5-3B-Instruct-Q4_K_M.gguf
```

`$HOME` у контейнера общий с хостом, сеть тоже: `llama-server` слушает на
`localhost` хоста. Пути вне `$HOME` внутри контейнера другие.

Скрипты конвертации (`convert_hf_to_gguf.py` и др.) лежат в `/app` и
запускаются системным Python образа:

```bash
distrobox enter ai -- python3 /app/convert_hf_to_gguf.py ~/models/<каталог модели>
```

Дополнительные Python-пакеты ставятся в venv внутри контейнера:

```bash
distrobox enter ai
source ~/.venvs/ai/bin/activate
pip install torch            # колёса несут свою CUDA
pip install llama-cpp-python # сборка из исходников, CPU
```

Логи ollama: `journalctl -u podman-ollama -f`.

## Обновление

Версии образов закреплены тегами и **не** попадают в `flake.lock`.

- **ollama** — тег в `tools/ai.nix`, затем `nixos-rebuild switch`.
- **llama.cpp** — тег в `distrobox.ini` (список: `podman search --list-tags
  ghcr.io/ggml-org/llama.cpp`), затем:

  ```bash
  distrobox assemble create --replace --file /etc/nixos/ai-dev/distrobox.ini
  /etc/nixos/ai-dev/setup.sh
  ```

  Модели и venv лежат в `$HOME` и пересоздание переживают. Старый образ
  удаляется вручную: `podman image prune -a`.

## Хост без NVIDIA (l14)

`tools/ai.nix` сам не включает CDI и не передаёт GPU контейнеру ollama. В
`distrobox.ini` нужно заменить образ на `full-b…` (CPU) или `full-vulkan-b…`
и убрать строку `additional_flags`.

## Удаление

```bash
grep -l '^# name: ai$' ~/.local/bin/* | xargs rm    # экспортированные обёртки
distrobox rm ai
rm -rf ~/.venvs/ai
```

## Диагностика

**`Error: setting up CDI devices: unresolvable CDI devices nvidia.com/gpu=all`**
— нет спецификации в `/run/cdi`: не сделан `nixos-rebuild switch` или упал
`nvidia-container-toolkit-cdi-generator.service` (`systemctl status`).

**`nvidia-smi not found` после `setup.sh`** — контейнер создан без
`additional_flags` либо до появления CDI; пересоздайте его с `--replace`.
Проверка CDI без distrobox:

```bash
podman run --rm --device nvidia.com/gpu=all docker.io/library/ubuntu:24.04 nvidia-smi
```

**`llama-*: error while loading shared libraries`** — команда запущена мимо
обёртки (`/app/llama-…` напрямую): `distrobox enter` подменяет
`LD_LIBRARY_PATH` образа хостовым. Используйте имя без пути.

**`ollama ps` показывает `100% CPU`** — смотрите `journalctl -u podman-ollama`
на строки об обнаружении GPU; после обновления драйвера NVIDIA нужен
перезапуск сервиса, чтобы контейнер получил новые библиотеки.

**`ollama: could not connect`** — `podman-ollama` ещё скачивает образ или не
стартовал: `systemctl status podman-ollama`.
