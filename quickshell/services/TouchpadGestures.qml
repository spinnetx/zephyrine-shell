pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "gesture-parse.js" as GP

// Жесты тачпада напрямую из libinput: события свайпа приходят С НАЧАЛА движения пальцев (Hyprland в Lua-API сообщает о жесте
// только в конце), поэтому обзор окон (services/WindowNav.qml) может идти за пальцами.
// Скрипт scripts/touchpad-gestures.sh запускает `libinput debug-events` на тачпадах; доступ даёт udev-правило
// udev/70-zephyrine-touchpad.rules. Нет доступа — скрипт печатает ZP_NO_ACCESS и завершается: не перезапускаем,
// live остаётся false, и WindowNav работает по старому пути (IPC gestureUp/gestureDown от Hyprland).
// Падение процесса — перезапуск с нарастающей паузой.
Singleton {
    id: root

    // Есть доступ и libinput открыл устройство: события идут (тогда IPC-жесты Hyprland игнорируются).
    readonly property bool live: proc.running && ready && !noAccess
    property bool ready: false
    property bool noAccess: false
    property int failures: 0
    readonly property string script: Qt.resolvedUrl("../scripts/touchpad-gestures.sh").toString().replace(/^file:\/\//, "")

    // Разобранное событие: { kind: "begin"|"update"|"end", fingers, dx, dy, t, cancelled } (см. gesture-parse.js).
    signal swipe(var ev)

    // Одна строка вывода скрипта/libinput (она же — вход для отладки через IPC windowNav feedGesture).
    function feed(line) {
        const ev = GP.parseLine(line);
        if (!ev)
            return;
        if (ev.kind === "noaccess") {
            root.noAccess = true;
        } else if (ev.kind === "added") {
            root.ready = true;
            root.failures = 0;
        } else if (ev.fingers === 3) {
            root.swipe(ev);
        }
    }

    Component.onCompleted: proc.running = true

    Process {
        id: proc
        command: ["bash", root.script]
        stdout: SplitParser {
            onRead: data => root.feed(data)
        }
        onExited: {
            root.ready = false;
            if (!root.noAccess) {
                root.failures++;
                retry.interval = Math.min(30000, 1000 * Math.pow(2, Math.min(root.failures, 5)));
                retry.restart();
            }
        }
    }

    Timer {
        id: retry
        onTriggered: if (!root.noAccess) proc.running = true
    }
}
