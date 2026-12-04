# Zephyrine Shell

> **Zephyrine Shell** — современная, элегантная графическая оболочка рабочего стола для Linux (Wayland), построенная на связке **Hyprland** и **Quickshell**.

Оболочка ориентирована на визуальную согласованность, плавные анимации, эффекты стекла и удобство повседневной работы.

---

## Особенности

- 🪟 **Hyprland + Quickshell**: Легковесная, отзывчивая Wayland-среда с аппаратным ускорением и эффектами Liquid Glass / Blur.
- 🎨 **Единая палитра и темы**: Встроенный генератор тем на лету применяет выбранные цвета акцента и палитру ко всем используемым приложениям:
  - **GTK 3 / GTK 4** (Adwaita / CSS оверлеи)
  - **Qt 6** (qt6ct + Fusion)
  - **Kitty** (терминал со стеклянной подложкой)
  - **Zed Editor**
  - **Zathura** (документы и PDF)
  - **Obsidian** (заметки)
  - **Thunderbird** (почтовый клиент)
  - **Zen Browser**, **Firefox**, **Google Chrome**
  - **KWrite / Kate**
- ⚙️ **Центр управления (Zephyrine Settings)**:
  - Удобный графический интерфейс (`SUPER+I`) и мощный CLI `zephyrine-settings`.
  - Управление обоями (видео и статика через mpvpaper).
  - Настройка звука, профилей питания, мониторов и рабочих столов.
  - Управление Wi-Fi и Bluetooth с автоматическим агентом сопряжения.
  - Настройка сочетаний клавиш и управляемый автозапуск приложений.
- 🔔 **Встроенный сервер уведомлений и лаунчер**:
  - Тосты уведомлений, история уведомлений, режим «Не беспокоить» (DND).
  - Быстрый поиск и лаунчер приложений с поддержкой истории и локализованных имен.
  - Полнофункциональное меню питания и OSD громкости / яркости.
- 🔒 **Экран входа и блокировки**:
  - Тема SDDM в едином стиле Zephyrine с видеофоном и часами.
  - Экран блокировки Hyprlock с бесшовным видеофоном на слое overlay.

---

## Быстрый старт и установка

### Системные требования
- **ОС**: Arch Linux (и производные: EndeavourOS, Manjaro) или Fedora (в т.ч. Fedora Asahi Remix на Apple Silicon).
- **Wayland композитор**: Hyprland (версия 0.55+ с поддержкой Lua).
- **Интерфейс**: Quickshell.
- **Зависимости**: `mpvpaper`, `hyprlock`, `hypridle`, `socat`, `jq`, `python`, `lua`, `qt6ct`, `papirus-icon-theme`, шрифт JetBrainsMono Nerd Font. Инсталлятор проверяет их сам и с `--install-deps` ставит недостающие.

Сначала скачайте репозиторий (одинаково для всех систем):

```bash
git clone https://github.com/spinnetx/zephyrine-shell.git
cd zephyrine-shell
```

Дистрибутив инсталлятору задаётся параметром `--os arch` или `--os fedora`. Без него он определяется автоматически по `/etc/os-release`.

---

### Arch Linux / EndeavourOS / Manjaro

**Способ 1 — пакетом (рекомендуется):**

```bash
makepkg -si
```

**Способ 2 — инсталлятором:**

```bash
./install.sh --os arch --install-deps --sddm
```

Зависимости ставятся через `yay` или `paru` (`mpvpaper` и часть пакетов есть только в AUR); если их нет — через `pacman`.

---

### Fedora

```bash
./install.sh --os fedora --install-deps --sddm
```

Что делает `--install-deps` на Fedora:
- подключает репозитории COPR `pm4rcin/Hyprland` (Hyprland, Quickshell, hyprlock, mpvpaper) и `hermitfeather/hyprland-dev` (hypridle) — в официальных репозиториях Fedora этих пакетов нет или они устарели;
- ставит недостающие пакеты через `dnf`.

Особенности Fedora:
- **Профили питания** — через `tuned-ppd` (стоит в Fedora по умолчанию). Команды `powerprofilesctl` там нет, оболочка использует собственную совместимую обёртку.
- **Скриншоты** редактируются в `swappy` (в Arch — `satty`): `sudo dnf install grim slurp swappy`.
- **Шрифт JetBrainsMono Nerd Font** в репозиториях Fedora отсутствует. Скачайте `JetBrainsMono.zip` со страницы [nerd-fonts releases](https://github.com/ryanoasis/nerd-fonts/releases/latest), распакуйте в `~/.local/share/fonts/JetBrainsMonoNerd` и выполните `fc-cache -f`.

---

### Параметры инсталлятора

| Параметр | Что делает |
|---|---|
| `--os arch` \| `--os fedora` | Дистрибутив: имена пакетов и пакетный менеджер (по умолчанию — автоопределение) |
| `--system` | Установка в `/usr` (по умолчанию, нужен `sudo`) |
| `--user` | Установка в `~/.local` без `sudo` |
| `--install-deps` | Поставить недостающие обязательные зависимости без вопроса |
| `--sddm` | Установить и включить тему экрана входа SDDM |

Без `--install-deps` инсталлятор покажет список недостающих пакетов и спросит, ставить ли их. Рекомендуемые пакеты (Wi-Fi, Bluetooth, скриншоты, ffmpeg и др.) только перечисляются — с готовой командой для их установки. Строку заголовка плавающих окон рисует плагин Hyprland **hyprbars**: на Fedora — пакет `hyprland-plugin-hyprbars` из COPR `pm4rcin/Hyprland`, на Arch — `hyprpm add https://github.com/hyprwm/hyprland-plugins && hyprpm enable hyprbars` или сборка в `~/.local/share/hyprland/plugins/`; оболочка загружает его при входе сама.

---

### Ручная установка через Makefile (любой дистрибутив)

Если зависимости уже стоят:

```bash
# Системная установка (в /usr):
sudo make install

# Или пользовательская установка (в ~/.local):
make user-install
```

---

## Запуск сессии

1. **Через дисплейный менеджер (SDDM / GDM)**:  
   При входе в систему выберите сессию **Zephyrine**.
2. **Вручную из TTY**:  
   ```bash
   zephyrine-session
   ```

---

## Основные горячие клавиши

| Сочетание клавиш | Действие |
|---|---|
| `SUPER` или `SUPER + Space` | Лаунчер приложений |
| `SUPER + I` | Центр управления Zephyrine |
| `SUPER + N` | Центр уведомлений и календарь |
| `SUPER + L` | Блокировка экрана (Hyprlock с видео) |
| `SUPER + Escape` | Меню питания (выключение, перезагрузка, сон) |
| `SUPER + Q` | Терминал Kitty |
| `SUPER + E` | Файловый менеджер Thunar |
| `SUPER + C` | Закрыть активное окно |
| `SUPER + V` | Переключить режим плавающего окна |
| `SUPER + 1..9` | Переключение рабочих столов |
| `SUPER + SHIFT + 1..9` | Перемещение окна на рабочий стол |

### Жесты тачпада

| Жест | Действие |
|---|---|
| 3 пальца вверх | Обзор окон (Exposé), ещё раз — обзор рабочих столов; анимация идёт вслед за пальцами |
| 3 пальца вниз | Шаг назад (обзор столов → обзор окон → закрыть) |
| 3 пальца влево/вправо | Переключение рабочего стола (встроенный жест Hyprland) |

Чтобы анимация шла за пальцами с самого начала свайпа, оболочка сама читает жесты тачпада через `libinput debug-events`
(`quickshell/scripts/touchpad-gestures.sh`). Для этого пользователю сессии нужен доступ к тачпаду: его даёт правило udev
`70-zephyrine-touchpad.rules` (`TAG+="uaccess"`, только для тачпада; клавиатуры не затрагиваются). `make install` (от root) ставит
правило в `$(PREFIX)/lib/udev/rules.d` и применяет его сразу; при установке пакетом или через `make user-install` оно заработает
после перезагрузки либо после `sudo udevadm control --reload && sudo udevadm trigger --subsystem-match=input --action=change`.
Без правила (или без libinput) жесты всё равно работают, но обзор переключается на целый шаг в конце свайпа.
Какие окна показывает обзор окон (текущего стола или всех) — Центр управления → Система → Тачпад.

---

## Структура проекта

```
zephyrine-shell/
├── bin/                 # Бинарники сессии и обертки CLI (zephyrine-session, zephyrine-settings)
├── desktop/             # Файлы сессии Wayland и десктоп-записи
├── quickshell/          # Исходный код интерфейса (бар, попапы, лаунчер, центр настроек)
├── settings/            # Модули бекенда настроек zsettings, шаблоны тем, targets.json
├── hypr/                # Конфигурация Hyprland, hypridle, hyprlock
├── themes/              # Темы приложений (GTK, Qt6, Kitty, Zed, Zathura, Obsidian, Zen)
├── sddm/                # Тема экрана входа SDDM
├── scripts/             # Внутренние скрипты (видеообои, блокировка, виджеты)
├── udev/                # Правило udev: доступ к тачпаду для жестов
├── assets/              # Медиа-ресурсы и дефолтные обои
├── Makefile             # Системная сборка и установка
├── install.sh           # Интерактивный установщик (--os arch|fedora)
└── PKGBUILD             # Пакет для Arch Linux / AUR
```

---

## Удаление

### Через install.sh:

```bash
# Стандартное удаление:
./install.sh --uninstall

# Полное удаление с очисткой настроек (~/.config/zephyrine) и кэша:
./install.sh --uninstall --purge

# Если была установлена тема SDDM — откат темы:
./install.sh --uninstall --sddm
```

### Через Makefile:

```bash
# Удаление системной установки:
sudo make uninstall

# Удаление пользовательской установки:
make user-uninstall
```

---

## Обои по умолчанию

`assets/wallpapers/zephyrine-default.mp4` — собственный зацикленный градиент проекта, распространяется под лицензией MIT вместе с проектом. Его можно пересобрать:

```bash
sh tools/gen-wallpaper.sh assets/wallpapers/zephyrine-default.mp4
```

Своё видео или картинку можно выбрать в центре настроек. Прежний фон, [Japanese Night Village](https://motionbgs.com/japanese-night-village), в репозиторий не входит.

---

## Лицензия

Проект распространяется под лицензией [MIT](LICENSE).
