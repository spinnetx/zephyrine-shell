#!/usr/bin/env bash
#
# install.sh — Инсталлятор оболочки Zephyrine Shell

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

ACTION="install"
MODE=""
INSTALL_SDDM=0
INSTALL_DEPS=0
PURGE=0
OS=""

usage() {
    cat <<EOF
Использование: $0 [ПАРАМЕТРЫ]

Параметры установки:
  --system       Установка в систему (/usr) — требует sudo (по умолчанию)
  --user         Установка в домашний каталог (~/.local) без sudo
  --sddm         Установить и активировать тему SDDM Zephyrine (требует sudo)
  --os <ОС>      Дистрибутив: arch (Arch Linux, EndeavourOS, Manjaro) или fedora.
                 Задаёт имена пакетов и пакетный менеджер. По умолчанию определяется
                 по /etc/os-release
  --install-deps Автоматически установить недостающие зависимости
                 (arch: yay/paru/pacman; fedora: dnf + COPR для Hyprland и Quickshell)

Параметры удаления:
  --uninstall    Удалить Zephyrine Shell (из системы или ~/.local)
  --purge        Вместе с --uninstall удалить пользовательские настройки (~/.config/zephyrine) и кэш
  --sddm         Вместе с --uninstall откатить тему SDDM (требует sudo)

Общие параметры:
  -h, --help     Показать эту справку
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --uninstall)    ACTION="uninstall"; shift ;;
        --purge)        PURGE=1; shift ;;
        --system)       MODE="system"; shift ;;
        --user)         MODE="user"; shift ;;
        --sddm)         INSTALL_SDDM=1; shift ;;
        --install-deps) INSTALL_DEPS=1; shift ;;
        --os)
            [ $# -ge 2 ] || { echo "Параметр --os требует значение: arch или fedora" >&2; exit 1; }
            OS="$2"; shift 2 ;;
        --os=*)         OS="${1#--os=}"; shift ;;
        -h|--help)      usage; exit 0 ;;
        *) echo "Неизвестный параметр: $1" >&2; usage >&2; exit 1 ;;
    esac
done


# 1. Режим деинсталляции
if [ "$ACTION" = "uninstall" ]; then
    echo "=========================================="
    echo "    Удаление Zephyrine Shell"
    echo "=========================================="
    
    if [ -z "$MODE" ]; then
        if [ -f "/usr/bin/zephyrine-session" ]; then
            MODE="system"
        elif [ -f "$HOME/.local/bin/zephyrine-session" ]; then
            MODE="user"
        else
            MODE="system"
        fi
    fi
    echo "Режим удаления: $MODE"

    if [ "$MODE" = "system" ]; then
        echo "==> Удаление из /usr (требуются права администратора)..."
        sudo make uninstall PREFIX=/usr
    else
        echo "==> Удаление из $HOME/.local..."
        make user-uninstall
    fi

    if [ "$INSTALL_SDDM" -eq 1 ] || [ -d "/usr/share/sddm/themes/zephyrine" ]; then
        if [ -f "sddm/install-theme.sh" ]; then
            echo "==> Откат темы экрана входа SDDM..."
            sudo ./sddm/install-theme.sh --revert || true
        fi
    fi

    if [ "$PURGE" -eq 1 ]; then
        echo "==> Очистка пользовательских настроек и кэша (--purge)..."
        rm -rf "$HOME/.config/zephyrine"
        rm -rf "$HOME/.local/state/zephyrine"
        rm -rf "$HOME/.cache/zephyrine"
        if [ -L "$HOME/.config/quickshell/zephyrine" ]; then
            rm -f "$HOME/.config/quickshell/zephyrine"
        fi
        echo "  Удалены конфигурационные файлы: ~/.config/zephyrine, ~/.local/state/zephyrine"
    else
        echo
        echo "Примечание: Пользовательские настройки сохранены в ~/.config/zephyrine."
        echo "Для полной очистки запустите: $0 --uninstall --purge"
    fi

    echo
    echo "=========================================="
    echo "  Zephyrine Shell успешно удалён!"
    echo "=========================================="
    exit 0
fi

# 2. Режим установки
if [ -z "$MODE" ]; then
    MODE="system"
fi

echo "=========================================="
echo "    Установка Zephyrine Shell"
echo "=========================================="
echo "Режим: $MODE"

# Дистрибутив: из --os или из /etc/os-release
detect_os() {
    local id="" like=""
    if [ -r /etc/os-release ]; then
        id="$(. /etc/os-release && echo "${ID:-}")"
        like="$(. /etc/os-release && echo "${ID_LIKE:-}")"
    fi
    case " $id $like " in
        *" arch "*) echo "arch" ;;
        *" fedora "*) echo "fedora" ;;
        *) echo "" ;;
    esac
}

if [ -z "$OS" ]; then
    OS="$(detect_os)"
    if [ -z "$OS" ]; then
        echo "  [ОШИБКА] Не удалось определить дистрибутив. Укажите его явно: $0 --os arch|fedora" >&2
        exit 1
    fi
    echo "Дистрибутив: $OS (определён автоматически; можно задать --os)"
else
    case "$OS" in
        arch|fedora) echo "Дистрибутив: $OS" ;;
        *) echo "  [ОШИБКА] Неизвестная ОС: $OS (поддерживаются: arch, fedora)" >&2; exit 1 ;;
    esac
fi

# Зависимости: "команда:пакет" (команда "-" — проверка только по установленному пакету)
if [ "$OS" = "arch" ]; then
    CORE_DEPS=(
        "Hyprland:hyprland"
        "qs:quickshell"
        "mpvpaper:mpvpaper"
        "hyprlock:hyprlock"
        "hypridle:hypridle"
        "wpctl:wireplumber"
        "brightnessctl:brightnessctl"
        "playerctl:playerctl"
        "socat:socat"
        "jq:jq"
        "python3:python"
        "luac:lua"
        "libinput:libinput"
        "stdbuf:coreutils"
        "-:qt6ct"
        "-:papirus-icon-theme"
        "-:adw-gtk-theme"
        "-:hyprpolkitagent"
        "-:xdg-desktop-portal-hyprland"
        "-:gnome-keyring"
        "-:ttf-jetbrains-mono-nerd"
        "-:inter-font"
    )
    OPT_DEPS=(
        "nmcli:networkmanager"
        "bluetoothctl:bluez-utils"
        "powerprofilesctl:power-profiles-daemon"
        "grim:grim"
        "slurp:slurp"
        "satty:satty"
        "ffmpeg:ffmpeg"
        "wl-copy:wl-clipboard"
        "zenity:zenity"
    )
    MAKE_HINT="sudo pacman -S --needed base-devel"
else
    CORE_DEPS=(
        "Hyprland:hyprland"
        "qs:quickshell"
        "mpvpaper:mpvpaper"
        "hyprlock:hyprlock"
        "hypridle:hypridle"
        "wpctl:wireplumber"
        "brightnessctl:brightnessctl"
        "playerctl:playerctl"
        "socat:socat"
        "jq:jq"
        "python3:python3"
        "luac:lua"
        "libinput:libinput"
        "stdbuf:coreutils"
        "-:qt6ct"
        "-:papirus-icon-theme"
        "-:adw-gtk3-theme"
        "-:hyprpolkitagent"
        "-:xdg-desktop-portal-hyprland"
        "-:gnome-keyring"
        "-:rsms-inter-fonts"
    )
    # Профили питания: на Fedora это tuned-ppd (тот же D-Bus API, что у power-profiles-daemon);
    # команду powerprofilesctl оболочка подменяет своей обёрткой из scripts/powerprofilesctl.
    OPT_DEPS=(
        "nmcli:NetworkManager"
        "bluetoothctl:bluez"
        "-:tuned-ppd"
        "grim:grim"
        "slurp:slurp"
        "swappy:swappy"
        "ffmpeg:ffmpeg-free"
        "wl-copy:wl-clipboard"
        "zenity:zenity"
        "-:hyprland-plugin-hyprbars"
    )
    # Пакеты, которых нет в репозиториях Fedora, берутся из COPR (hyprbars — строка заголовка плавающих окон)
    FEDORA_COPRS=("pm4rcin/Hyprland" "hermitfeather/hyprland-dev")
    MAKE_HINT="sudo dnf install make"
fi

pkg_installed() {
    if [ "$OS" = "arch" ]; then
        pacman -Q "$1" >/dev/null 2>&1
    else
        rpm -q "$1" >/dev/null 2>&1
    fi
}

dep_present() {  # dep_present <команда|-> <пакет>
    if [ "$1" = "-" ]; then
        pkg_installed "$2"
    else
        command -v "$1" >/dev/null 2>&1 || pkg_installed "$2"
    fi
}

install_pkgs() {
    if [ "$OS" = "arch" ]; then
        if command -v yay >/dev/null 2>&1; then
            yay -S --needed "$@"
        elif command -v paru >/dev/null 2>&1; then
            paru -S --needed "$@"
        elif command -v pacman >/dev/null 2>&1; then
            # mpvpaper и часть пакетов есть только в AUR: без yay/paru pacman их не найдёт
            sudo pacman -S --needed "$@"
        else
            echo "  [ОШИБКА] Пакетный менеджер yay/paru/pacman не найден. Установите зависимости вручную." >&2
            return 1
        fi
    else
        if ! command -v dnf >/dev/null 2>&1; then
            echo "  [ОШИБКА] dnf не найден. Установите зависимости вручную." >&2
            return 1
        fi
        echo "==> Подключение репозиториев COPR: ${FEDORA_COPRS[*]}"
        sudo dnf install -y 'dnf-command(copr)'
        local c
        for c in "${FEDORA_COPRS[@]}"; do
            sudo dnf copr enable -y "$c"
        done
        sudo dnf install -y "$@"
    fi
}

# Проверка утилиты сборки make
if ! command -v make >/dev/null 2>&1; then
    echo "  [ОШИБКА] Утилита make не найдена. Установите её: $MAKE_HINT" >&2
    exit 1
fi

# Проверка ключевых и рекомендуемых зависимостей
echo "==> Проверка зависимостей..."
MISSING_CORE=()
MISSING_PKGS=()
for item in "${CORE_DEPS[@]}"; do
    cmd="${item%%:*}"
    pkg="${item##*:}"
    if ! dep_present "$cmd" "$pkg"; then
        if [ "$cmd" = "-" ]; then MISSING_CORE+=("$pkg"); else MISSING_CORE+=("$cmd ($pkg)"); fi
        MISSING_PKGS+=("$pkg")
    fi
done

if [ ${#MISSING_CORE[@]} -gt 0 ]; then
    echo "  [ВНИМАНИЕ] Не найдены следующие обязательные компоненты:" >&2
    for dep in "${MISSING_CORE[@]}"; do
        echo "    - $dep" >&2
    done
    echo

    DO_INSTALL=0
    if [ "$INSTALL_DEPS" -eq 1 ]; then
        DO_INSTALL=1
    elif [ -t 0 ]; then
        read -r -p "Установить недостающие зависимости сейчас? [Y/n] " answer || true
        case "$answer" in
            [yY][eE][sS]|[yY]|"") DO_INSTALL=1 ;;
            *) DO_INSTALL=0 ;;
        esac
    fi

    if [ "$DO_INSTALL" -eq 1 ]; then
        echo "==> Установка зависимостей: ${MISSING_PKGS[*]}"
        install_pkgs "${MISSING_PKGS[@]}" || true
        echo
    else
        echo "  Установите их для корректной работы оболочки (или запустите с --install-deps)." >&2
        echo
    fi
fi

MISSING_OPT=()
MISSING_OPT_PKGS=()
for item in "${OPT_DEPS[@]}"; do
    cmd="${item%%:*}"
    pkg="${item##*:}"
    if ! dep_present "$cmd" "$pkg"; then
        if [ "$cmd" = "-" ]; then MISSING_OPT+=("$pkg"); else MISSING_OPT+=("$cmd ($pkg)"); fi
        MISSING_OPT_PKGS+=("$pkg")
    fi
done

if [ ${#MISSING_OPT[@]} -gt 0 ]; then
    echo "  [ИНФОРМАЦИЯ] Рекомендуемые пакеты (опционально):"
    for dep in "${MISSING_OPT[@]}"; do
        echo "    - $dep"
    done
    if [ "$OS" = "arch" ]; then
        echo "  Установить: yay -S --needed ${MISSING_OPT_PKGS[*]}"
    else
        echo "  Установить: sudo dnf install ${MISSING_OPT_PKGS[*]}"
    fi
    echo
fi

# Шрифт JetBrainsMono Nerd Font: на Fedora его нет в репозиториях
# (grep без -q: с pipefail ранний выход grep обрывает fc-list по SIGPIPE и проверка ложно проваливается)
if command -v fc-list >/dev/null 2>&1 && ! fc-list : family 2>/dev/null | grep -i 'JetBrainsMono Nerd' >/dev/null; then
    echo "  [ИНФОРМАЦИЯ] Не найден шрифт JetBrainsMono Nerd Font (иконки панели и экрана блокировки)."
    if [ "$OS" = "arch" ]; then
        echo "  Установить: sudo pacman -S ttf-jetbrains-mono-nerd"
    else
        echo "  Скачайте JetBrainsMono.zip со страницы https://github.com/ryanoasis/nerd-fonts/releases/latest,"
        echo "  распакуйте в ~/.local/share/fonts/JetBrainsMonoNerd и выполните: fc-cache -f"
    fi
    echo
fi

# 3. Выполнение установки
if [ "$MODE" = "system" ]; then
    echo "==> Установка в /usr (требуются права администратора)..."
    sudo make install PREFIX=/usr
else
    echo "==> Установка в $HOME/.local..."
    make user-install
    echo
    echo "ВНИМАНИЕ: Для запуска сессии убедитесь, что $HOME/.local/bin добавлен в ваш PATH,"
    echo "а также скопируйте сессионный файл в /usr/share/wayland-sessions:"
    echo "  sudo cp desktop/zephyrine.desktop /usr/share/wayland-sessions/"
fi

# 4. Установка темы SDDM
if [ "$INSTALL_SDDM" -eq 1 ]; then
    if [ -f "sddm/install-theme.sh" ]; then
        echo "==> Установка темы экрана входа SDDM..."
        sudo ./sddm/install-theme.sh
    fi
fi

echo
echo "=========================================="
echo "  Zephyrine Shell успешно установлен!"
echo "=========================================="
echo "Как запустить:"
echo "  1. Выберите сессию 'Zephyrine' на экране входа (SDDM/GDM)."
echo "  2. Или запустите вручную из tty: zephyrine-session"
echo
echo "Управление оболочкой:"
echo "  - Центр управления: zephyrine-settings (или SUPER+I)"
echo "  - Лаунчер: SUPER (одиночный) или SUPER+Space"
echo "  - Уведомления: SUPER+N"
echo "  - Меню питания: SUPER+Escape"
echo "  - Экран блокировки: SUPER+L"
echo
