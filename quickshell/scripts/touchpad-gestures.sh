#!/usr/bin/env bash
#
# touchpad-gestures.sh — построчный поток событий жестов тачпада для оболочки (services/TouchpadGestures.qml).
# Находит тачпады (udev ID_INPUT_TOUCHPAD=1) и запускает `libinput debug-events` на них; формат строк разбирает
# services/gesture-parse.js. Доступ к тачпаду пользователю активной сессии даёт udev-правило
# udev/70-zephyrine-touchpad.rules (TAG+="uaccess"). Если тачпада нет, нет прав на чтение или нет утилиты libinput —
# печатает одну строку ZP_NO_ACCESS и завершается (код 0): оболочка тогда не перезапускает скрипт и жесты идут
# старым путём (Hyprland, IPC windowNav gestureUp/gestureDown в конце свайпа).
#
# Для проверки без железа: ZP_TOUCHPADS="/dev/input/eventX ..." вместо поиска по udev.

set -u

no_access() {
    echo "touchpad-gestures: $1" >&2
    echo "ZP_NO_ACCESS"
    exit 0
}

# Команда libinput: подкоманда `libinput debug-events` (пакет libinput / libinput-utils) или сам исполняемый файл.
if command -v libinput >/dev/null 2>&1; then
    cmd=(libinput debug-events)
else
    cmd=()
    for p in /usr/libexec/libinput/libinput-debug-events /usr/lib/libinput/libinput-debug-events; do
        if [ -x "$p" ]; then
            cmd=("$p")
            break
        fi
    done
    [ "${#cmd[@]}" -gt 0 ] || no_access "libinput debug-events не найден"
fi

# Тачпады: все event-устройства с ID_INPUT_TOUCHPAD=1.
candidates=()
if [ -n "${ZP_TOUCHPADS+x}" ]; then
    read -r -a candidates <<< "$ZP_TOUCHPADS"
else
    for ev in /dev/input/event*; do
        [ -e "$ev" ] || continue
        if udevadm info -q property "$ev" 2>/dev/null | grep -qx 'ID_INPUT_TOUCHPAD=1'; then
            candidates+=("$ev")
        fi
    done
fi
[ "${#candidates[@]}" -gt 0 ] || no_access "тачпад не найден"

# Из них — доступные на чтение.
args=()
for ev in "${candidates[@]}"; do
    if [ -r "$ev" ]; then
        args+=(--device "$ev")
    fi
done
[ "${#args[@]}" -gt 0 ] || no_access "нет доступа к ${candidates[*]} (нужно udev-правило 70-zephyrine-touchpad.rules)"

# stdout должен быть построчным, иначе события придут пачками уже после конца свайпа.
if command -v stdbuf >/dev/null 2>&1; then
    exec stdbuf -oL "${cmd[@]}" "${args[@]}"
fi
exec "${cmd[@]}" "${args[@]}"
