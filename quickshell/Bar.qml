import QtQuick
import Quickshell
import Quickshell.Wayland
import "components"

// Панель Quickshell. «Плавающая» (отступ barMargin от краёв экрана, скруглена со всех сторон, альфа Config.barAlpha) — ближе
// к Caelestia, чем плоская полоса. Стоит у любой стороны экрана (Config.barPosition: top | bottom | left | right —
// настройка bar.position), состав и порядок элементов в трёх зонах берутся из настроек (bar.left / bar.center / bar.right,
// редактор — центр настроек → Внешний вид → Панель). Горизонтальная панель: слева — воркспейсы/заголовок, по центру —
// медиа, справа — лимиты/мониторинг/трей/статусы/часы/питание. Вертикальная: те же зоны сверху вниз; элементы без
// компактного вида (заголовок окна, медиа, лимиты ИИ, диски) на ней не показываются.
// Содержимое панели (фон, зоны, реестр элементов) — BarContent.qml; здесь окно layer-shell и hover-карточка.
PanelWindow {
    id: win

    readonly property string pos: Config.barPosition
    readonly property bool vertical: Config.barVertical

    anchors {
        top: pos === "top" || vertical
        bottom: pos === "bottom" || vertical
        left: pos === "left" || !vertical
        right: pos === "right" || !vertical
    }
    color: "transparent"
    WlrLayershell.namespace: "zephyrine"
    WlrLayershell.layer: WlrLayer.Top

    // Размер поперёк экрана = бар + отступ от края; столько же резервируем у окон.
    implicitHeight: vertical ? 0 : Config.barExtent
    implicitWidth: vertical ? Config.barExtent : 0
    exclusiveZone: Config.barExtent

    // Единая hover-карточка рядом с баром (содержимое — popouts/*, состояние — PopoutState).
    Popout {
        bar: win
    }

    BarContent {
        anchors.fill: parent
        pos: win.pos
        vertical: win.vertical
        screen: win.screen
    }
}
