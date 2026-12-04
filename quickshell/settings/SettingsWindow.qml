import QtQuick
import Quickshell
import "../"
import "../services"
import "../components"

// Окно центра настроек (DESIGN §2.7, §2.8, §6.1): обычное плавающее окно, не слой.
// Создаётся LazyLoader'ом в shell.qml по Overlays.settingsOpen: пока флаг false, окна нет вовсе;
// закрытие компоситором (SUPER+C, ✕ и т.п.) приходит сигналом closed и сбрасывает флаг.
// Заголовок «Zephyrine · Центр управления» — на него рассчитано правило окна в hyprland.lua
// (settings/patches/hyprland-settings.patch).
// Клавиатура: Ctrl+1…4 — раздел, Ctrl+Tab / Ctrl+Shift+Tab — следующий/предыдущий, Esc — закрыть
// (открытый выпадающий список сам перехватывает Esc раньше окна).
// Размер запоминается в Persist (state.json): восстанавливается при создании (до показа), при изменении
// сохраняется с дебаунсом 500 мс, а при уничтожении окна (LazyLoader) — сразу.
FloatingWindow {
    id: win

    readonly property var sections: [
        { id: "appearance", label: "Внешний вид", icon: Config.icons.palette },
        { id: "network", label: "Сеть и Bluetooth", icon: Config.icons.wifi3 },
        { id: "devices", label: "Звук, экран, питание", icon: Config.icons.monitor },
        { id: "system", label: "Система и приложения", icon: Config.icons.keyboard }
    ]
    readonly property int currentIndex: {
        for (let i = 0; i < sections.length; i++)
            if (sections[i].id === Overlays.settingsSection)
                return i;
        return 0;
    }

    readonly property int defaultWidth: 1040
    readonly property int defaultHeight: 700
    readonly property size minSize: Qt.size(860, 560)

    // Наибольший экран (логические px): восстановленный размер не должен выходить за него.
    function screenMax(prop) {
        const vals = Quickshell.screens.map(s => s[prop]);
        return Math.max(0, ...vals) || 4096;
    }
    // Сохранённое значение (0 — не запоминалось) или дефолт, в пределах [min, экран].
    function restoredSize(saved, def, min, max) {
        return Math.max(min, Math.min(saved > 0 ? saved : def, max));
    }

    title: "Zephyrine · Центр управления"
    // Показываем только когда прочитан state.json (Persist — ленивый синглтон): иначе окно мелькнёт
    // с дефолтным размером и «прыгнет» к сохранённому.
    visible: Persist.ready
    implicitWidth: restoredSize(Persist.settingsWidth, defaultWidth, minSize.width, screenMax("width"))
    implicitHeight: restoredSize(Persist.settingsHeight, defaultHeight, minSize.height, screenMax("height"))
    minimumSize: minSize
    color: Qt.alpha(Colors.background, Config.barAlpha)

    // --- Запоминание размера ---
    // Последние значения, которые ещё не записаны в Persist (нужны и при уничтожении окна).
    property int pendingWidth: 0
    property int pendingHeight: 0

    function rememberSize() {
        pendingWidth = Math.round(win.width);
        pendingHeight = Math.round(win.height);
        sizeSaveTimer.restart();
    }

    function flushSize() {
        sizeSaveTimer.stop();
        if (pendingWidth <= 0 || pendingHeight <= 0)
            return;
        if (pendingWidth !== Persist.settingsWidth || pendingHeight !== Persist.settingsHeight)
            Persist.saveSettingsSize(pendingWidth, pendingHeight);
    }

    onWidthChanged: rememberSize()
    onHeightChanged: rememberSize()

    Timer {
        id: sizeSaveTimer
        interval: 500
        onTriggered: win.flushSize()
    }

    // Окно уничтожается LazyLoader'ом при закрытии: дописываем несохранённый размер.
    Component.onDestruction: flushSize()

    onClosed: Overlays.closeSettings()

    function go(i) {
        const n = sections.length;
        Overlays.setSettingsSection(sections[((i % n) + n) % n].id);
    }

    Item {
        id: keys
        anchors.fill: parent
        focus: true

        Keys.onPressed: event => {
            const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
            if (event.key === Qt.Key_Escape) {
                Overlays.closeSettings();
            } else if (ctrl && event.key >= Qt.Key_1 && event.key <= Qt.Key_4) {
                win.go(event.key - Qt.Key_1);
            } else if (ctrl && event.key === Qt.Key_Tab) {
                win.go(win.currentIndex + ((event.modifiers & Qt.ShiftModifier) ? -1 : 1));
            } else if (ctrl && event.key === Qt.Key_Backtab) {
                win.go(win.currentIndex - 1);
            } else {
                return;
            }
            event.accepted = true;
        }

        Sidebar {
            id: sidebar
            anchors {
                left: parent.left
                top: parent.top
                bottom: parent.bottom
                margins: 12
            }
            sections: win.sections
            current: Overlays.settingsSection
            onSelected: id => Overlays.setSettingsSection(id)
        }

        // Шапка страницы: заголовок раздела и кнопка закрытия.
        Item {
            id: header
            anchors {
                left: sidebar.right
                leftMargin: 20
                right: parent.right
                rightMargin: 12
                top: parent.top
                topMargin: 12
            }
            height: 40

            Txt {
                anchors.verticalCenter: parent.verticalCenter
                text: win.sections[win.currentIndex].label
                font.bold: true
                font.pixelSize: Config.fontSize + 7
            }

            Rectangle {
                id: closeBtn
                anchors {
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                }
                width: 32
                height: 32
                radius: Config.pillRadius
                color: closeHover.hovered ? Colors.surfaceContainerHighest : "transparent"
                Behavior on color {
                    ColorAnimation { duration: 120; easing.type: Config.animEasing }
                }
                Txt {
                    anchors.centerIn: parent
                    text: Config.icons.close
                    color: closeHover.hovered ? Colors.error : Colors.fgVariant
                    font.pixelSize: Config.iconSize + 2
                }
                HoverHandler {
                    id: closeHover
                    cursorShape: Qt.PointingHandCursor
                }
                TapHandler {
                    onTapped: Overlays.closeSettings()
                }
            }
        }

        PageHost {
            anchors {
                left: header.left
                right: header.right
                top: header.bottom
                topMargin: 8
                bottom: parent.bottom
                bottomMargin: 12
            }
            section: Overlays.settingsSection
            sub: Overlays.settingsSub
        }
    }
}
