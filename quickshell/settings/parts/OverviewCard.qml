import QtQuick
import "../../"
import "../../services"
import "../../components"

// Карточка «Обзор окон» (вкладка «Тачпад»): какие окна показывает Exposé (Super+W, жест тремя пальцами вверх).
// Читает Prefs.overviewWindows (settings.json), пишет только через SettingsCli.set (ключ overview.windows) — шелл применяет вживую.
SetCard {
    id: root

    title: "Обзор окон"
    icon: Config.icons.apps

    property string error: ""
    property bool sent: false

    Connections {
        target: SettingsCli
        function onFinished(res, code) {
            if (!root.sent)
                return;
            root.sent = false;
            root.error = code === 0 ? "" : SettingsCli.errorText(res, code);
        }
    }

    SetRow {
        width: parent.width
        label: "Окна в обзоре"
        hint: "Что показывает обзор окон: окна текущего рабочего стола или всех столов монитора (с номером стола на плитке)"
        SetSegmented {
            options: [
                { value: "workspace", label: "Текущий стол" },
                { value: "all", label: "Все столы" }
            ]
            current: Prefs.overviewWindows
            onSelected: v => {
                root.error = "";
                root.sent = true;
                SettingsCli.set({ "overview.windows": v });
            }
        }
    }
    Txt {
        visible: root.error.length > 0
        width: parent.width
        text: root.error
        color: Colors.error
        wrapMode: Text.WordWrap
    }
}
