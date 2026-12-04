import QtQuick
import QtQuick.Effects
import Quickshell.Wayland
import "../"
import "../components"

// Скруглённое живое превью окна (ScreencopyView). Без toplevel (окно ещё не появилось в Hyprland-модели)
// или пока нет кадра — заглушка с иконкой приложения.
Item {
    id: root

    property var toplevel: null
    property string icon: ""
    property real radius: 10
    // Есть ли уже кадр окна (пока нет — рисуется заглушка).
    readonly property bool ready: shot.hasContent

    Rectangle {
        anchors.fill: parent
        radius: root.radius
        color: Qt.alpha(Colors.surfaceContainerHigh, 0.9)
        visible: !shot.hasContent

        Image {
            anchors.centerIn: parent
            width: Math.min(64, parent.width * 0.5, parent.height * 0.5)
            height: width
            sourceSize: Qt.size(128, 128)
            source: root.icon
            asynchronous: true
            fillMode: Image.PreserveAspectFit
        }
    }

    ScreencopyView {
        id: shot
        anchors.fill: parent
        captureSource: root.toplevel ? root.toplevel.wayland : null
        live: true
        visible: false
    }

    Rectangle {
        id: mask
        anchors.fill: parent
        radius: root.radius
        visible: false
        layer.enabled: true
    }

    MultiEffect {
        anchors.fill: parent
        source: shot
        visible: shot.hasContent
        maskEnabled: true
        maskSource: mask
    }
}
