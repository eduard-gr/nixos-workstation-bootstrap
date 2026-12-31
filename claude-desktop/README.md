# Claude Desktop (Distrobox)

Anthropic выпускает Claude Desktop для Linux (бета) только как `.deb` из
собственного apt-репозитория для Ubuntu 22.04+/Debian 12+. Поэтому приложение
работает в Distrobox-контейнере `claude-desktop` на базе Ubuntu 24.04, а не
переупаковывается под Nix.

`$HOME` у контейнера общий с хостом: настройки и состояние приложения
(`~/.config/Claude`) переживают пересоздание контейнера. Токен входа хранится
в KDE Wallet хоста — контейнер ходит к нему по общей сессионной шине D-Bus.

## Установка

Все команды выполняются на хосте.

### Шаг 0. Системная часть (NixOS)

Модуль `tools/claude-desktop.nix` должен быть в `imports` хоста (в `l14` и
`p15v` он подключён). Он лишь подтягивает `tools/distrobox.nix` (distrobox +
rootless podman).

```bash
sudo nixos-rebuild switch --flake /etc/nixos#p15v    # или #l14
```

`/etc/nixos` — отдельный клон репозитория: после правок в рабочей копии
сделайте push и `sudo git pull` в `/etc/nixos`.

### Шаг 1. Создать контейнер

```bash
distrobox assemble create --file /etc/nixos/claude-desktop/distrobox.ini
```

### Шаг 2. Поставить Claude Desktop

Запускать **с хоста** — скрипт сам перезапустится внутри контейнера:

```bash
/etc/nixos/claude-desktop/install-claude-desktop.sh
```

Скрипт:

- скачивает ключ подписи Anthropic, сверяет отпечаток
  (`31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE`) и подключает репозиторий
  `downloads.claude.ai/claude-desktop/apt/stable`;
- ставит пакет `claude-desktop`;
- создаёт обёртку `/usr/local/bin/claude-desktop`, которая сбрасывает
  протёкшие с хоста `LD_LIBRARY_PATH`, `GTK_PATH`, `GIO_EXTRA_MODULES`,
  `GDK_PIXBUF_MODULE_FILE` (см. [диагностику](#диагностика));
- создаёт `/usr/local/bin/xdg-open`, который открывает ссылки в браузере
  хоста через desktop-портал (в контейнере браузера нет);
- экспортирует ярлык **Claude (on claude-desktop)** в меню KDE. Вместе с ним
  на хосте регистрируется обработчик ссылок `claude://` — через него браузер
  возвращает результат входа в приложение.

Ярлык появляется после перелогина или `kbuildsycoca6`.

### Шаг 3. Вход

Запустите **Claude (on claude-desktop)** из меню или:

```bash
distrobox enter claude-desktop -- claude-desktop
```

Нажмите «Sign in» — страница входа откроется в браузере хоста, после
подтверждения браузер предложит открыть ссылку `claude://` в приложении.

## Cowork

Cowork выполняет задачи в виртуальной машине QEMU/KVM. Её пакеты
(`qemu-system-x86`, `ovmf`, `virtiofsd`) по умолчанию не ставятся. Чтобы
включить:

```bash
CLAUDE_DESKTOP_COWORK=1 /etc/nixos/claude-desktop/install-claude-desktop.sh
```

Нужны `/dev/kvm` и `/dev/vhost-vsock` — на хосте их даёт `tools/kvm.nix`,
контейнер видит хостовый `/dev`. Приложение проверяет требования один раз при
старте, поэтому после установки пакетов его нужно перезапустить. В контейнере
Cowork не проверялся.

## Особенности работы в контейнере

- **Вкладка Code** запускает сессии Claude Code внутри контейнера: файлы
  проектов те же (`$HOME` общий), но инструменты — из Ubuntu, а не из Nix
  (нет `nix`, `php`, `nixos-rebuild` и т. д.). Для работы с системными
  инструментами хоста остаётся `claude` в терминале (`tools/agentic.nix`).
  Разовая установка пакета: `distrobox enter claude-desktop -- sudo apt install <pkg>`;
  для постоянного добавьте его в `distrobox.ini`.
- **Computer Use** в Linux-версии отсутствует.
- **Quick Entry** (глобальная горячая клавиша) на Wayland требует портала
  GlobalShortcuts.
- Рендеринг идёт через Mesa контейнера на AMD iGPU; строки
  `pci id for fd N: 10de:..., driver (null)` в выводе на `p15v` безвредны —
  Mesa видит NVIDIA, для которой в контейнере нет драйвера.

## Обновление

Приложение само не обновляется. Повторите шаг 2 — скрипт выполнит
`apt-get update` и поставит свежую версию:

```bash
/etc/nixos/claude-desktop/install-claude-desktop.sh
```

**Контейнер** (после правки `distrobox.ini` или если в нём что-то сломалось);
настройки и вход сохраняются:

```bash
distrobox assemble create --replace --file /etc/nixos/claude-desktop/distrobox.ini
/etc/nixos/claude-desktop/install-claude-desktop.sh
```

## Файлы

| Файл | Назначение |
|---|---|
| `distrobox.ini` | Описание контейнера для `distrobox assemble` (образ + apt-пакеты) |
| `install-claude-desktop.sh` | Подключает apt-репозиторий Anthropic, ставит/обновляет `claude-desktop`, создаёт обёртки, экспортирует ярлык |
| `../tools/claude-desktop.nix` | Системная часть: импорт `tools/distrobox.nix` |

| Путь | Содержимое |
|---|---|
| `~/.config/Claude` | настройки, кэш, логи (`logs/main.log`) |
| `~/.local/share/applications/claude-desktop-com.anthropic.Claude.desktop` | ярлык и обработчик `claude://` на хосте |

## Удаление

```bash
distrobox enter claude-desktop -- distrobox-export --app /usr/share/applications/com.anthropic.Claude.desktop --delete
distrobox rm claude-desktop
# настройки и состояние: ~/.config/Claude
```

## Диагностика

**`version 'GLIBC_2.43' not found (required by /nix/store/...)`** — приложение
запущено мимо обёртки (`/usr/bin/claude-desktop` напрямую) и подхватило
библиотеки Nix из хостового `LD_LIBRARY_PATH`. Запускайте `claude-desktop` без
пути; если обёртки нет (контейнер пересоздан) — повторите шаг 2.

**Ссылка входа не открывается в браузере** — проверьте портал из контейнера:
`distrobox enter claude-desktop -- xdg-open https://claude.ai`.

**После входа в браузере приложение не реагирует** — на хосте не
зарегистрирован обработчик `claude://`. Проверка:
`xdg-mime query default x-scheme-handler/claude` должен вернуть
`claude-desktop-com.anthropic.Claude.desktop`; иначе выполните `kbuildsycoca6`
или повторите шаг 2.

**Вход не сохраняется между запусками** — KDE Wallet выключен или заблокирован.

**`Signing key fingerprint mismatch`** — ключ на `downloads.claude.ai` не
совпал с задокументированным. Сверьте отпечаток с
<https://code.claude.com/docs/en/desktop-linux> и только потом правьте
`key_fpr` в скрипте.

**`grep: claude-desktop: Is a directory` при экспорте** — `distrobox-export
--app claude-desktop` запущен из каталога, где есть `claude-desktop/`.
Экспортируйте по полному пути к `.desktop`-файлу, как делает скрипт.
