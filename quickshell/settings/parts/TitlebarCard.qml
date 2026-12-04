import QtQuick
import "../../"
import "../../components"

// Карточка «Заголовок окон» (hyprbars): цвета (из темы / свои), размер и сторона кнопок, значок при наведении.
// Ничего не пишет сама: значения отправляет страница (page.send / page.sliderCommit → SettingsCli.set), а цель hypr
// применяется так же, как для режима окон (settings.lua + `hyprctl reload config-only`). Текущие значения читает
// как страница: оптимистичный слой local → Prefs → дефолт (дефолты дублируют schema.json — править в обоих местах).
SetCard {
    id: root

    property var page: null          // AppearancePage: eff(), errors, send(), sliderCommit(), parseRgba(), rgba(), qtColor()

    readonly property string kColors: "hypr.titlebar.colors"
    readonly property string kCustom: "hypr.titlebar.custom"
    readonly property string kSize: "hypr.titlebar.buttonSize"
    readonly property string kAlign: "hypr.titlebar.buttonsAlign"
    readonly property string kHover: "hypr.titlebar.iconOnHover"

    readonly property bool isCustom: page.eff(kColors) === "custom"
    readonly property var cu: page.eff(kCustom)
    readonly property int btnSize: Number(page.eff(kSize))
    readonly property bool alignLeft: page.eff(kAlign) === "left"
    readonly property bool iconHover: page.eff(kHover) === true

    // Цвета превью: из палитры шелла (как генерирует hypr.py) или из своих значений.
    readonly property color cClose: isCustom ? page.qtColor(cu.close) : Colors.error
    readonly property color cFloat: isCustom ? page.qtColor(cu.float) : Colors.primary
    readonly property color cInactive: isCustom ? page.qtColor(cu.inactive) : Colors.outline
    readonly property color cBar: isCustom ? page.qtColor(cu.background) : Qt.alpha(Colors.surfaceContainer, 0.93)

    title: "Заголовок окон"
    icon: Config.icons.monitor

    function withColor(name, hex) {
        const c = { close: cu.close, float: cu.float, inactive: cu.inactive, background: cu.background };
        c[name] = page.rgba(hex, page.parseRgba(cu[name]).a);
        return c;
    }

    // Превью: слева активное окно, справа неактивное (кнопки приглушены).
    Item {
        width: parent.width
        height: 64

        Rectangle {
            anchors.fill: parent
            radius: 12
            color: Qt.alpha(Colors.background, 0.6)
            border.width: 1
            border.color: Qt.alpha(Colors.outline, 0.25)
        }
        Row {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 16

            Repeater {
                model: [true, false]
                delegate: Rectangle {
                    id: bar
                    required property bool modelData
                    width: (parent.width - 16) / 2
                    height: 28
                    anchors.verticalCenter: parent.verticalCenter
                    radius: 6
                    color: root.cBar

                    Txt {
                        anchors.verticalCenter: parent.verticalCenter
                        x: root.alignLeft ? parent.width - width - 10 : 10
                        text: bar.modelData ? "Окно" : "Неактивное"
                        color: Colors.fg
                        font.pixelSize: Config.fontSize - 2
                    }
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        x: root.alignLeft ? 10 : parent.width - width - 10
                        spacing: 8
                        layoutDirection: root.alignLeft ? Qt.LeftToRight : Qt.RightToLeft
                        Repeater {
                            model: bar.modelData ? [root.cFloat, root.cClose] : [root.cInactive, root.cInactive]
                            delegate: Rectangle {
                                required property color modelData
                                width: root.btnSize
                                height: root.btnSize
                                radius: width / 2
                                color: modelData
                            }
                        }
                    }
                }
            }
        }
    }

    SetRow {
        width: parent.width
        label: "Цвета"
        hint: "Из темы — кнопки и фон заголовка следуют за темой и акцентом: закрыть — цвет ошибки, плавающий режим — акцент."
        error: root.page.errors[root.kColors] ?? ""
        SetSegmented {
            options: [
                { value: "theme", label: "Из темы" },
                { value: "custom", label: "Свои" }
            ]
            current: root.page.eff(root.kColors)
            onSelected: v => root.page.send({ "hypr.titlebar.colors": v })
        }
    }

    Column {
        width: parent.width
        visible: root.isCustom
        spacing: 4

        Txt {
            visible: (root.page.errors[root.kCustom] ?? "").length > 0
            text: root.page.errors[root.kCustom] ?? ""
            color: Colors.error
            font.pixelSize: Config.fontSize - 1
            wrapMode: Text.WordWrap
            width: parent.width
        }
        Repeater {
            model: [
                { key: "close", label: "Кнопка «закрыть»" },
                { key: "float", label: "Кнопка «плавающий»" },
                { key: "inactive", label: "Кнопки неактивного окна" },
                { key: "background", label: "Фон заголовка" }
            ]
            delegate: SetRow {
                id: colorRow
                required property var modelData
                width: parent.width
                label: modelData.label
                HexField {
                    width: 190
                    showContrast: false
                    value: root.page.parseRgba(root.cu[colorRow.modelData.key]).hex
                    onApplied: h => root.page.send({ "hypr.titlebar.custom": root.withColor(colorRow.modelData.key, h) })
                }
            }
        }
    }

    PrefSliderRow {
        width: parent.width
        prefKey: root.kSize
        label: "Размер кнопок"
        hint: "Диаметр круглых кнопок заголовка"
        error: root.page.errors[prefKey] ?? ""
        from: 10
        to: 20
        step: 1
        decimals: 0
        suffix: " px"
        defaultValue: 13
        value: root.btnSize
        onCommitted: (k, v) => root.page.sliderCommit(k, v, 0)
    }
    SetRow {
        width: parent.width
        label: "Расположение кнопок"
        error: root.page.errors[root.kAlign] ?? ""
        SetSegmented {
            options: [
                { value: "right", label: "Справа" },
                { value: "left", label: "Слева" }
            ]
            current: root.page.eff(root.kAlign)
            onSelected: v => root.page.send({ "hypr.titlebar.buttonsAlign": v })
        }
    }
    ToggleRow {
        width: parent.width
        label: "Значок только при наведении"
        hint: "Крестик и значок режима видны, когда курсор над кнопкой"
        checked: root.iconHover
        onToggled: v => root.page.send({ "hypr.titlebar.iconOnHover": v })
    }
}
