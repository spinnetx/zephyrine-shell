pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import "../"
import "../services"
import "../components"

// Оверлей Alt+Tab: карточка по центру монитора с горизонтальным списком окон (MRU), выбранное — в рамке акцента.
// Tab/Shift+Tab/Esc приходят из submap zp_alttab (hyprland.lua) через IPC `windowNav`. Отпускание Alt ловит сам оверлей:
// release-бинд в submap не срабатывает (Alt нажат ещё до входа в submap, Hyprland не видел его нажатия), поэтому на время
// Alt+Tab оверлей берёт клавиатуру (Exclusive) и подтверждает выбор по отпусканию Alt.
// Состояние — services/WindowNav.qml. Клики мимо карточки проходят к окнам под оверлеем (mask).
PanelWindow {
    id: win

    readonly property bool open: WindowNav.altTabActive
    readonly property int tileW: 150
    readonly property int tileH: 118
    readonly property int gap: 8

    screen: WindowNav.screen
    visible: open || t > 0.001
    color: "transparent"
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    mask: Region { item: card }
    WlrLayershell.namespace: "zephyrine-alttab"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    // Прогресс появления 0..1: короткая анимация, без задержек.
    property real t: open ? 1 : 0
    Behavior on t {
        NumberAnimation { duration: Math.min(Config.animMs, 120); easing.type: Config.animEasing }
    }

    // Момент открытия: оверлей может появиться под неподвижным курсором, и синтетическое движение мыши
    // не должно перебивать начальный выбор — hover учитывается только после короткой паузы.
    property double openedAt: 0
    onOpenChanged: {
        if (open) {
            openedAt = Date.now();
            keys.forceActiveFocus();
        }
    }

    // Клавиатура оверлея. Tab и Esc обычно съедают бинды submap, здесь они — запасной путь.
    // Подтверждение: отпускание Alt или любое событие клавиши уже без зажатого Alt (если отпускание Alt потерялось).
    Item {
        id: keys
        focus: true

        function altGone(e) {
            return e.key === Qt.Key_Alt || e.key === Qt.Key_AltGr || !(e.modifiers & Qt.AltModifier);
        }

        Keys.onPressed: e => {
            switch (e.key) {
            case Qt.Key_Tab:
            case Qt.Key_Right:
                WindowNav.nextWindow();
                break;
            case Qt.Key_Backtab:
            case Qt.Key_Left:
                WindowNav.prevWindow();
                break;
            case Qt.Key_Escape:
                WindowNav.cancelAltTab();
                break;
            case Qt.Key_Return:
            case Qt.Key_Enter:
                WindowNav.commitAltTab();
                break;
            default:
                if (e.key !== Qt.Key_Alt && e.key !== Qt.Key_Shift && !(e.modifiers & Qt.AltModifier))
                    WindowNav.commitAltTab();
            }
            e.accepted = true;
        }
        Keys.onReleased: e => {
            if (!e.isAutoRepeat && keys.altGone(e))
                WindowNav.commitAltTab();
            e.accepted = true;
        }
    }

    Connections {
        target: WindowNav
        function onSelectedIndexChanged() {
            list.positionViewAtIndex(WindowNav.selectedIndex, ListView.Contain);
        }
        function onAltTabActiveChanged() {
            if (WindowNav.altTabActive)
                list.positionViewAtIndex(WindowNav.selectedIndex, ListView.Contain);
        }
    }

    Rectangle {
        id: card
        readonly property int pad: Config.popoutPadding * 1.5
        readonly property int contentW: Math.max(win.tileW, list.count * (win.tileW + win.gap) - win.gap)

        width: Math.min(contentW, win.width * 0.8 - pad * 2) + pad * 2
        height: win.tileH + pad * 2
        anchors.centerIn: parent
        radius: Config.popoutRadius
        color: Qt.alpha(Colors.surfaceContainer, 0.94)
        border.width: 1
        border.color: Qt.alpha(Colors.outline, 0.28)
        opacity: win.t
        scale: 0.96 + 0.04 * win.t

        ListView {
            id: list
            anchors.fill: parent
            anchors.margins: card.pad
            orientation: ListView.Horizontal
            spacing: win.gap
            clip: true
            interactive: false
            model: WindowNav.mruWindows
            currentIndex: WindowNav.selectedIndex

            delegate: Rectangle {
                id: tile
                required property var modelData
                required property int index
                readonly property bool selected: WindowNav.selectedIndex === tile.index

                width: win.tileW
                height: win.tileH
                radius: Config.pillRadius
                color: selected ? Colors.primaryContainer : Qt.alpha(Colors.surfaceContainerHigh, Config.pillAlpha)
                border.width: selected ? 2 : 1
                border.color: selected ? Colors.primary : Qt.alpha(Colors.outline, 0.2)

                Image {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 12
                    width: 48
                    height: 48
                    sourceSize: Qt.size(96, 96)
                    source: tile.modelData.icon
                    asynchronous: true
                    fillMode: Image.PreserveAspectFit
                }

                Txt {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: 72
                    width: parent.width - 16
                    text: tile.modelData.title
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignHCenter
                    font.pixelSize: Config.fontSize - 1
                    color: tile.selected ? Colors.fg : Colors.fgVariant
                }

                // Номер стола окна.
                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.margins: 6
                    width: 20
                    height: 20
                    radius: 6
                    color: Qt.alpha(Colors.background, 0.5)

                    Txt {
                        anchors.centerIn: parent
                        text: tile.modelData.workspaceId
                        font.pixelSize: Config.fontSize - 3
                        color: Colors.fgVariant
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onPositionChanged: {
                        if (Date.now() - win.openedAt > 350)
                            WindowNav.selectedIndex = tile.index;
                    }
                    onClicked: {
                        WindowNav.selectedIndex = tile.index;
                        WindowNav.commitAltTab();
                    }
                }
            }
        }
    }
}
