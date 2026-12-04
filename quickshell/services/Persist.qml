pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Мелкое постоянное состояние шелла в ~/.local/state/zephyrine/state.json (сейчас: флаг DND, id процесса,
// для которого уже показан стартовый тост, и размер окна центра управления). Каталог создаётся при старте;
// пока файл не прочитан (ready=false), изменения не записываются — иначе затрём сохранённое.
Singleton {
    id: root

    readonly property string dir: Quickshell.env("HOME") + "/.local/state/zephyrine"

    property bool ready: false
    // true — шелл запущен «по-настоящему» (новый процесс), false — live-reload того же процесса.
    property bool freshStart: false
    property bool dnd: false
    // Размер окна центра управления (0 — не запоминался); восстанавливается в SettingsWindow.qml.
    property int settingsWidth: 0
    property int settingsHeight: 0

    // Записать текущее значение в файл (вызывают владельцы полей).
    function save() {
        if (!ready)
            return;
        adapter.dnd = root.dnd;
        view.writeAdapter();
    }

    // Сохранить размер окна центра управления (вызывает SettingsWindow.qml с дебаунсом).
    function saveSettingsSize(w, h) {
        if (!ready)
            return;
        root.settingsWidth = w;
        root.settingsHeight = h;
        adapter.settingsWidth = w;
        adapter.settingsHeight = h;
        view.writeAdapter();
    }

    Process {
        running: true
        command: ["mkdir", "-p", root.dir]
        onExited: view.path = root.dir + "/state.json"
    }

    FileView {
        id: view
        printErrors: false
        atomicWrites: true

        adapter: JsonAdapter {
            id: adapter
            property bool dnd: false
            property string instance: ""
            property int settingsWidth: 0
            property int settingsHeight: 0
        }

        function finish() {
            root.dnd = adapter.dnd;
            root.settingsWidth = adapter.settingsWidth;
            root.settingsHeight = adapter.settingsHeight;
            root.freshStart = adapter.instance !== Quickshell.instanceId;
            adapter.instance = Quickshell.instanceId;
            root.ready = true;
            if (root.freshStart)
                view.writeAdapter();
        }
        onLoaded: finish()
        // Файла ещё нет — первый запуск: пишем дефолты при первом изменении.
        onLoadFailed: finish()
    }
}
