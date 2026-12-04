pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import "../"
import "../services"
import "../components"
import "overview-layout.js" as Layout

// Обзор окон и рабочих столов (IPC windowNav toggleAppOverview/toggleWorkspaceOverview, Super+W / Super+Tab, жесты тачпада).
// Три стадии (WindowNav.overviewStage): 0 — «реальная» (плитки лежат на местах окон, фон прозрачен), 1 — Exposé (сетка плиток,
// затемнённый фон, поиск), 2 — обзор столов (плитки окон текущего стола внутри центральной карточки, соседние столы по бокам).
// Окна: по умолчанию текущего стола, при Config.overviewWindows === "all" — всех обычных столов монитора (окна чужих столов на
// стадии 0 не видны, при 0→1 проявляются из центра своей ячейки, при 1→2 уезжают в карточку своего стола или гаснут; на плитке —
// номер стола). Плитки окон одни и те же на всех стадиях; положение плитки — интерполяция между прямоугольниками соседних стадий
// по одному вещественному progress (0..2), который плавно едет к целевой стадии (Layout.stageRect).
// Стадия 1: поиск по заголовку/классу (печать сразу фильтрует), стрелки + Enter, клик по плитке — фокус окна, ✕ — закрыть окно.
// Обзор следует за активным столом монитора (WindowNav.activeWorkspaceId: его меняет и встроенный горизонтальный свайп Hyprland):
// карусель плавно едет к нему (при горизонтальном свайпе — сразу за пальцами, WindowNav.gestureCarousel), плитки стадии 0 — реальные места окон именно этого стола.
// Стадия 2: колесо и ←/→ переключают реальный стол на один (карусель едет следом); клик по боковому столу — переключиться и
// закрыть; Enter — закрыть на текущем; перетаскивание окна центрального стола на боковой переносит окно (обзор остаётся открытым).
// Живой свайп тремя пальцами (WindowNav.gestureActive): progress берётся из WindowNav.gestureProgress без анимации, на отпускании
// доезжает до целевой стадии обычной анимацией.
// Esc / клик по пустому — закрыть. Окно создаётся через LazyLoader (shell.qml) только на время обзора и анимации закрытия:
// превью не захватывают окна, пока обзор закрыт.
PanelWindow {
    id: win

    readonly property int target: WindowNav.overviewStage
    readonly property int activeWs: WindowNav.activeWorkspaceId
    readonly property int count: Config.workspaceCount
    readonly property int gap: 24
    readonly property int labelH: 30
    readonly property int cardGap: 28
    readonly property real sideScale: 0.85

    // Прогресс перехода 0..2 и производные: затемнение фона, «сеточность» (1 только на стадии 1), доля стадии 2.
    property real progress: 0
    readonly property real dim: Math.min(1, win.progress * 1.5)
    readonly property real gridAmt: Math.max(0, 1 - Math.abs(win.progress - 1))
    readonly property real s2: Math.max(0, Math.min(1, win.progress - 1))
    // Быстрое затухание (клик по другому столу): плитки не возвращаются на места окон, их там уже нет.
    property bool fading: false
    // Раскладка плиток при первой загрузке не анимируется (размеры окна приходят от композитора позже).
    property bool ready: false

    property string query: ""
    property int current: 0
    property string pickedAddr: ""

    // Центр карусели — активный стол монитора (реальный): целевой стол и плавное (вещественное) положение.
    // wantWs — стол, на который уже отправлено переключение (стрелки/колесо), пока Hyprland не подтвердил событием.
    readonly property int centerId: Math.max(1, Math.min(count, WindowNav.activeWorkspaceId))
    property int wantWs: win.centerId
    // Пока идёт горизонтальный свайп (и доезжает его хвост), позиция = центр + смещение от пальцев, без анимации.
    property real cpos: WindowNav.gestureCarousel ? win.centerId + WindowNav.gestureCarouselOffset : win.wantWs
    property double lastShift: 0
    onCenterIdChanged: win.wantWs = win.centerId
    Behavior on cpos {
        enabled: !WindowNav.gestureCarousel
        NumberAnimation { duration: Config.animMs + 60; easing.type: Config.animEasing }
    }

    // Перетаскиваемое окно: { address, workspaceId, toplevel, icon, w, h } или null; позиция призрака — в координатах stage.
    property var dragWin: null
    property real dragX: 0
    property real dragY: 0

    // Геометрия монитора (логические пиксели, как at/size у Hyprland) и размер центральной карточки.
    readonly property real monX: screen?.x ?? 0
    readonly property real monY: screen?.y ?? 0
    readonly property real monW: screen?.width ?? 1920
    readonly property real monH: screen?.height ?? 1080
    readonly property real cardW: Math.min(width * 0.75, (height * 0.74) * monW / monH)
    readonly property real cardH: cardW * monH / monW

    // Область сетки Exposé.
    readonly property real areaX: 64
    readonly property real areaY: search.y + search.height + 28
    readonly property real areaW: width - 128
    readonly property real areaH: height - areaY - 48

    // Окна обзора (текущий стол или все столы монитора) + фильтр поиска. Плитка в сетке не крупнее tileFrac области:
    // одно развёрнутое окно — заметная миниатюра по центру, а не копия настоящего окна.
    readonly property bool allMode: Config.overviewWindows === "all"
    readonly property real tileFrac: 0.65
    readonly property var stageWindows: allMode
        ? Layout.sortByWorkspace(WindowNav.allWindows.filter(w => !win.screen || w.monitor === win.screen.name))
        : WindowNav.allWindows.filter(w => w.workspaceId === win.activeWs)
    readonly property var shown: Layout.filterWindows(stageWindows, query)
    readonly property var result: Layout.layoutWindows(
        shown.map(w => ({ w: w.size ? w.size[0] : 0, h: w.size ? w.size[1] : 0 })),
        areaW, areaH, gap, 1, labelH, tileFrac)

    screen: WindowNav.screen
    color: "transparent"
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "zephyrine-overview"
    WlrLayershell.layer: WlrLayer.Overlay
    // Клавиатура нужна только в открытом обзоре; в анимации закрытия отдаём сразу, как и клики.
    WlrLayershell.keyboardFocus: win.target > 0 ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: win.target > 0 ? null : noInput

    Region { id: noInput }

    // --- Анимация ---
    // Длительность перехода пропорциональна оставшемуся пути (после свайпа плитки доезжают без скачка).
    property real animDur: Config.animMs * 1.5
    Behavior on progress {
        enabled: !win.fading && !WindowNav.gestureActive
        NumberAnimation {
            id: progAnim
            duration: win.animDur
            easing.type: Config.animEasing
            onRunningChanged: win.settle()
        }
    }

    // Сообщает WindowNav об идущей анимации (защита жестов) и о завершении закрытия (выгрузка окна).
    function settle() {
        const anim = progAnim.running || fadeAnim.running;
        if (WindowNav.overviewAnimating !== anim)
            WindowNav.overviewAnimating = anim;
        if (!anim && win.target === 0 && win.progress < 0.0001 && !WindowNav.gestureActive)
            WindowNav.overviewTransitionDone();
    }

    function follow() {
        // Идёт живой свайп: прогресс задают пальцы.
        if (WindowNav.gestureActive) {
            win.progress = WindowNav.gestureProgress;
            return;
        }
        if (win.target > 0 && win.fading)
            win.fading = false;
        if (!win.fading) {
            win.animDur = Config.animMs * 1.5 * Math.max(0.3, Math.min(1, Math.abs(win.target - win.progress)));
            win.progress = win.target;
        }
        win.settle();
    }

    onTargetChanged: win.follow()
    onProgressChanged: WindowNav.overviewProgress = win.progress

    Connections {
        target: WindowNav

        function onGestureActiveChanged() {
            if (!WindowNav.gestureActive)
                return;
            // Свайп начался: идущая анимация не должна бороться с пальцами.
            progAnim.stop();
            win.fading = false;
            win.progress = WindowNav.gestureProgress;
        }

        function onGestureProgressChanged() {
            if (WindowNav.gestureActive)
                win.progress = WindowNav.gestureProgress;
        }

        // Пальцы отпущены, стадия выставлена: доезжаем до неё анимацией.
        function onGestureDone() {
            win.follow();
        }
    }

    Component.onCompleted: {
        input.forceActiveFocus();
        win.current = win.homeIndex();
        // Старт анимации после создания окна, иначе Behavior не сработает на первое значение.
        Qt.callLater(win.follow);
    }

    Timer {
        interval: 150
        running: true
        onTriggered: win.ready = true
    }

    onShownChanged: current = Math.max(0, Math.min(current, shown.length - 1))

    // --- Действия ---
    function close() {
        WindowNav.closeOverview();
    }

    // Закрытие быстрым затуханием (окна другого стола не возвращаются на экран).
    function fadeClose() {
        progAnim.stop();
        win.fading = true;
        WindowNav.closeOverview();
    }

    function pick(w) {
        WindowNav.focusWindow(w.address);
        win.pickedAddr = w.address;
        // Окно другого стола: фокус переключит стол, плитки на экран не вернутся — закрываем затуханием.
        if (w.workspaceId !== win.activeWs)
            win.fadeClose();
        else
            win.close();
    }

    // Первое окно текущего стола в списке (в режиме «все столы» выбор по умолчанию — окно этого стола).
    function homeIndex() {
        const i = win.shown.findIndex(w => w.workspaceId === win.activeWs);
        return i >= 0 ? i : 0;
    }

    // Клик по окну стадии 1 или по окну центральной карточки стадии 2 (окно текущего стола).
    function pickCurrent(w) {
        if (win.target === 2 && Math.abs(w.workspaceId - win.cpos) > 0.5) {
            win.close();
            return;
        }
        win.pick(w);
    }

    function switchTo(id) {
        if (id === win.activeWs) {
            win.close();
            return;
        }
        WindowNav.switchWorkspace(id);
        win.fadeClose();
    }

    // ←/→ и колесо в обзоре столов: реальное переключение на соседний стол; карусель едет следом (cpos привязан к wantWs).
    // Серия событий колеса не должна пролистывать десяток столов за раз.
    function shift(delta) {
        if (win.target !== 2)
            return;
        const now = Date.now();
        if (now - win.lastShift < 120)
            return;
        const id = Math.max(1, Math.min(win.count, win.wantWs + delta));
        if (id === win.wantWs)
            return;
        win.lastShift = now;
        win.wantWs = id;
        WindowNav.switchWorkspace(id);
    }

    // Сдвиг выделения по сетке: dx — по колонкам, dy — по рядам.
    function move(dx, dy) {
        const n = shown.length;
        if (n === 0)
            return;
        const cols = Math.max(1, result.cols);
        let i = current + dx + dy * cols;
        if (dy !== 0 && (i < 0 || i >= n))
            i = current;
        current = (i + n) % n;
    }

    // --- Геометрия стадий ---
    // Реальное место окна на мониторе.
    function realRect(w) {
        return { x: w.at[0] - win.monX, y: w.at[1] - win.monY, w: w.size[0], h: w.size[1] };
    }

    // Прямоугольник окна в сетке Exposé (индекс среди отфильтрованных).
    function gridRect(i) {
        const r = win.result.rects[i];
        return r ? { x: win.areaX + r.x, y: win.areaY + r.y, w: r.w, h: r.h } : { x: win.areaX, y: win.areaY, w: 0, h: 0 };
    }

    // Центр и масштаб карточки с учётом выезда соседей на стадии 2.
    function cardCx(d) {
        return width / 2 + Layout.cardOffset(d, cardW, sideScale, cardGap) * win.s2;
    }

    // Прямоугольник окна текущего стола внутри его карточки (карточка стола окна — по положению карусели).
    function cardRect(w) {
        const d = w.workspaceId - win.cpos;
        const sc = Layout.cardScale(d, sideScale) * cardW / monW;
        return {
            x: cardCx(d) + ((w.at[0] - monX) - monW / 2) * sc,
            y: height / 2 + ((w.at[1] - monY) - monH / 2) * sc,
            w: w.size[0] * sc,
            h: w.size[1] * sc
        };
    }

    // Стол под точкой (в координатах stage) среди карточек, кроме own; 0 — нет.
    function cardAt(px, py, own) {
        for (let id = 1; id <= count; id++) {
            if (id === own)
                continue;
            const d = id - cpos;
            const sc = Layout.cardScale(d, sideScale);
            if (Math.abs(px - cardCx(d)) <= cardW * sc / 2 && Math.abs(py - height / 2) <= cardH * sc / 2)
                return id;
        }
        return 0;
    }

    function startDrag(info, w, h) {
        dragWin = { address: info.address, workspaceId: info.workspaceId, toplevel: info.toplevel, icon: info.icon, w: w, h: h };
    }

    function endDrag() {
        const target = win.dragWin ? cardAt(dragX, dragY, win.dragWin.workspaceId) : 0;
        if (target > 0)
            WindowNav.moveWindowToWorkspace(win.dragWin.address, target);
        win.dragWin = null;
    }

    readonly property alias stageItem: stage

    // Область перетаскивания/клика по плитке окна (общая для плиток текущего стола и окон соседних карточек).
    component ThumbArea: MouseArea {
        id: ta

        required property var ov
        required property var info
        property bool canDrag: false
        property real px: 0
        property real py: 0
        property bool moved: false
        signal activated()
        signal hoverMoved()

        hoverEnabled: true
        cursorShape: moved ? Qt.ClosedHandCursor : Qt.PointingHandCursor
        onPressed: mouse => {
            px = mouse.x;
            py = mouse.y;
            moved = false;
        }
        onPositionChanged: mouse => {
            hoverMoved();
            if (!pressed)
                return;
            if (canDrag && !moved && Math.hypot(mouse.x - px, mouse.y - py) > 10) {
                moved = true;
                ov.startDrag(info, width, height);
            }
            if (moved) {
                const p = mapToItem(ov.stageItem, mouse.x, mouse.y);
                ov.dragX = p.x;
                ov.dragY = p.y;
            }
        }
        onReleased: {
            if (moved) {
                ov.endDrag();
                moved = false;
            } else if (containsMouse) {
                activated();
            }
        }
        onCanceled: {
            ov.dragWin = null;
            moved = false;
        }
    }

    Item {
        id: stage
        anchors.fill: parent
        opacity: win.fading ? 0 : 1
        Behavior on opacity {
            NumberAnimation {
                id: fadeAnim
                duration: Config.animMs
                easing.type: Config.animEasing
                onRunningChanged: {
                    if (!running && win.fading)
                        win.progress = 0;
                    win.settle();
                }
            }
        }

        // Затемнение фона; клик по пустому — закрыть, колесо на стадии 2 — прокрутка карусели.
        Rectangle {
            anchors.fill: parent
            color: Qt.alpha(Colors.background, 0.75)
            opacity: win.dim
        }

        MouseArea {
            anchors.fill: parent
            enabled: win.target > 0
            onClicked: win.close()
            onWheel: wheel => {
                if (win.target === 2 && (wheel.angleDelta.y !== 0 || wheel.angleDelta.x !== 0))
                    win.shift((wheel.angleDelta.y + wheel.angleDelta.x) > 0 ? -1 : 1);
            }
        }

        // Поле поиска (стадия 1).
        Rectangle {
            id: search
            anchors.horizontalCenter: parent.horizontalCenter
            y: Config.barExtent + 24
            width: 420
            height: 44
            radius: height / 2
            color: Qt.alpha(Colors.surfaceContainerHigh, 0.92)
            border.width: 1
            border.color: input.activeFocus ? Colors.primary : Qt.alpha(Colors.outline, 0.28)
            // Сфокусирован всегда (клавиши), но виден только на стадии 1.
            opacity: Math.max(0, win.gridAmt * 2 - 1)

            Txt {
                id: glass
                anchors.left: parent.left
                anchors.leftMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                text: Config.icons.search ?? "󰍉"
                color: Colors.fgVariant
            }

            TextInput {
                id: input
                anchors.left: glass.right
                anchors.leftMargin: 10
                anchors.right: parent.right
                anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                focus: true
                clip: true
                color: Colors.fg
                selectionColor: Colors.primary
                selectedTextColor: Colors.primaryText
                font.family: Config.fontFamily
                font.pixelSize: Config.fontSize + 2
                text: win.query
                onTextChanged: {
                    win.query = text;
                    win.current = win.homeIndex();
                }

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Escape) {
                        win.close();
                    } else if (win.target === 2) {
                        if (event.key === Qt.Key_Left)
                            win.shift(-1);
                        else if (event.key === Qt.Key_Right)
                            win.shift(1);
                        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                            win.switchTo(win.centerId);
                        // Остальные клавиши на стадии 2 не печатаются в скрытое поле поиска.
                    } else if (event.key === Qt.Key_Left) {
                        win.move(-1, 0);
                    } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Tab) {
                        win.move(1, 0);
                    } else if (event.key === Qt.Key_Up) {
                        win.move(0, -1);
                    } else if (event.key === Qt.Key_Down) {
                        win.move(0, 1);
                    } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        const w = win.shown[win.current] ?? win.shown[0];
                        if (w)
                            win.pick(w);
                    } else {
                        return;
                    }
                    event.accepted = true;
                }

                Txt {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: input.text === ""
                    text: "Поиск окон…"
                    color: Colors.fgVariant
                    opacity: 0.7
                    font.pixelSize: Config.fontSize + 2
                }
            }
        }

        // Вне стадии 1 поле поиска не перехватывает клики: они закрывают обзор.
        MouseArea {
            x: search.x
            y: search.y
            width: search.width
            height: search.height
            enabled: win.target !== 1
            onClicked: win.close()
        }

        Txt {
            x: (parent.width - width) / 2
            y: win.areaY + win.areaH / 2
            visible: win.shown.length === 0 && win.gridAmt > 0.01
            opacity: win.gridAmt
            text: win.stageWindows.length === 0 ? "На этом рабочем столе нет окон" : "Ничего не найдено"
            color: Colors.fgVariant
            font.pixelSize: Config.fontSize + 4
        }

        // Карточки столов (стадия 2); окна текущего стола рисуют общие плитки ниже.
        Repeater {
            model: win.count

            delegate: Item {
                id: card
                required property int index
                readonly property int wsId: card.index + 1
                readonly property real d: card.wsId - win.cpos
                readonly property bool isActive: card.wsId === win.activeWs
                readonly property var wins: WindowNav.allWindows.filter(w => w.workspaceId === card.wsId)
                readonly property real k: card.width / win.monW

                width: win.cardW
                height: win.cardH
                x: win.cardCx(card.d) - card.width / 2
                y: (stage.height - card.height) / 2
                z: 5 - Math.min(4, Math.abs(card.d))
                scale: Layout.cardScale(card.d, win.sideScale)
                opacity: win.s2 * Layout.cardOpacity(card.d)
                visible: card.opacity > 0.01

                Rectangle {
                    anchors.fill: parent
                    radius: Config.popoutRadius
                    color: Qt.alpha(Colors.surfaceContainer, 0.92)
                    border.width: Math.abs(card.d) < 0.5 ? 2 : 1
                    border.color: Math.abs(card.d) < 0.5 ? Colors.primary : Qt.alpha(Colors.outline, 0.3)
                }

                // Фон карточки: клик — переключиться на этот стол.
                MouseArea {
                    anchors.fill: parent
                    enabled: win.target === 2 && Math.abs(card.d) <= 1.2
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.switchTo(card.wsId)
                }

                Txt {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.margins: 14
                    z: 5
                    text: card.wsId
                    font.pixelSize: 44
                    font.bold: true
                    color: Qt.alpha(Colors.fg, 0.55)
                }

                Txt {
                    anchors.centerIn: parent
                    visible: card.wins.length === 0
                    text: "Пусто"
                    color: Colors.fgVariant
                    font.pixelSize: Config.fontSize + 6
                }

                // Окна чужих столов по их положению на мониторе.
                Repeater {
                    // В режиме «все столы» окна чужих столов рисуют общие плитки ниже.
                    model: (card.visible && !card.isActive && !win.allMode) ? card.wins : []

                    delegate: Item {
                        id: thumb
                        required property var modelData
                        readonly property bool dragged: win.dragWin !== null && win.dragWin.address === thumb.modelData.address

                        x: (thumb.modelData.at[0] - win.monX) * card.k
                        y: (thumb.modelData.at[1] - win.monY) * card.k
                        width: thumb.modelData.size[0] * card.k
                        height: thumb.modelData.size[1] * card.k
                        opacity: thumb.dragged ? 0.3 : 1

                        WindowPreview {
                            anchors.fill: parent
                            radius: 6
                            toplevel: thumb.modelData.toplevel
                            icon: thumb.modelData.icon
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: 6
                            color: "transparent"
                            border.width: thumbArea.containsMouse && thumbArea.enabled ? 2 : 1
                            border.color: thumbArea.containsMouse && thumbArea.enabled ? Colors.primary : Qt.alpha(Colors.outline, 0.4)
                        }

                        ThumbArea {
                            id: thumbArea
                            anchors.fill: parent
                            ov: win
                            info: thumb.modelData
                            enabled: win.target === 2 && Math.abs(card.d) < 0.5
                            canDrag: true
                            // Другой стол: фокус переключит стол, плитки на экран не вернутся — закрываем затуханием.
                            onActivated: {
                                WindowNav.focusWindow(thumb.modelData.address);
                                win.fadeClose();
                            }
                        }
                    }
                }
            }
        }

        // Плитки окон: одни и те же на всех стадиях.
        Repeater {
            model: win.stageWindows

            delegate: Item {
                id: tile
                required property var modelData
                // Сравнение по адресу: modelData у делегата — копия объекта из массива, идентичность не сохраняется.
                readonly property int sIdx: win.shown.findIndex(w => w.address === tile.modelData.address)
                readonly property bool inGrid: tile.sIdx >= 0
                readonly property var realR: win.realRect(tile.modelData)
                // Окно другого стола (режим «все столы»): на стадии 0 его нет — ячейка сетки служит и «реальным» местом,
                // плитка проявляется (прозрачность + масштаб из центра ячейки).
                readonly property bool foreign: win.allMode && tile.modelData.workspaceId !== win.activeWs
                readonly property real appear: tile.foreign ? Math.min(1, win.progress) : 1
                // Целевой прямоугольник сетки; окно, отфильтрованное поиском, остаётся на месте и гаснет.
                readonly property var gridT: tile.inGrid ? win.gridRect(tile.sIdx) : tile.realR
                property real gx: tile.gridT.x
                property real gy: tile.gridT.y
                property real gw: tile.gridT.w
                property real gh: tile.gridT.h
                property real f: tile.inGrid ? 1 : 0
                Behavior on gx { enabled: win.ready; NumberAnimation { duration: Config.animMs; easing.type: Config.animEasing } }
                Behavior on gy { enabled: win.ready; NumberAnimation { duration: Config.animMs; easing.type: Config.animEasing } }
                Behavior on gw { enabled: win.ready; NumberAnimation { duration: Config.animMs; easing.type: Config.animEasing } }
                Behavior on gh { enabled: win.ready; NumberAnimation { duration: Config.animMs; easing.type: Config.animEasing } }
                Behavior on f { enabled: win.ready; NumberAnimation { duration: Config.animMs; easing.type: Config.animEasing } }

                readonly property var gridCur: ({ x: tile.gx, y: tile.gy, w: tile.gw, h: tile.gh })
                readonly property var cur: Layout.stageRect(tile.foreign ? tile.gridCur : tile.realR, tile.gridCur,
                                                            win.cardRect(tile.modelData), win.progress)
                // Видимость: фильтр действует только в сетке; на стадии 2 плитка уезжает вместе с карточкой стола.
                readonly property real fEff: 1 - (1 - tile.f) * win.gridAmt
                readonly property real cardFade: (1 - win.s2) + win.s2 * Layout.cardOpacity(tile.modelData.workspaceId - win.cpos)
                readonly property bool selected: win.target === 1 && win.current === tile.sIdx
                readonly property bool hovered: hover.containsMouse || closeArea.containsMouse
                readonly property real labelOp: Math.max(0, win.gridAmt * 2 - 1) * tile.fEff

                x: tile.cur.x
                y: tile.cur.y
                width: Math.max(0, tile.cur.w)
                height: Math.max(0, tile.cur.h)
                z: tile.modelData.address === win.pickedAddr ? 50 : 10
                scale: Layout.lerp(0.7, 1, tile.appear)
                // Пока нет кадра окна, плитка проявляется вместе с переходом (на месте окна под ней и так то же самое).
                opacity: (preview.ready ? 1 : Math.min(1, win.progress * 2)) * tile.fEff * tile.cardFade * tile.appear

                // Тень под плиткой в сетке: миниатюра отделяется от затемнённого фона.
                Rectangle {
                    x: -4
                    y: 3
                    width: parent.width + 8
                    height: parent.height + 10
                    radius: preview.radius + 4
                    color: "black"
                    opacity: 0.22 * win.gridAmt
                }
                Rectangle {
                    x: -10
                    y: 6
                    width: parent.width + 20
                    height: parent.height + 22
                    radius: preview.radius + 10
                    color: "black"
                    opacity: 0.1 * win.gridAmt
                }

                WindowPreview {
                    id: preview
                    anchors.fill: parent
                    radius: Layout.lerp(10, 6, win.s2)
                    toplevel: tile.modelData.toplevel
                    icon: tile.modelData.icon
                }

                // Рамка плитки (в сетке и на карточке; на стадии 0 её нет — окно выглядит как на столе).
                Rectangle {
                    anchors.fill: parent
                    radius: preview.radius
                    color: "transparent"
                    opacity: Math.max(win.gridAmt, win.s2)
                    border.width: tile.selected ? 3 : ((hover.containsMouse && win.target === 2) ? 2 : (win.gridAmt > 0.5 ? 2 : 1))
                    border.color: (tile.selected || (hover.containsMouse && win.target === 2)) ? Colors.primary
                        : Qt.alpha(Colors.outline, tile.hovered ? 0.7 : 0.35)
                }

                // Номер стола окна (режим «все столы», стадия 1).
                Rectangle {
                    visible: win.allMode && tile.labelOp > 0.01
                    opacity: tile.labelOp
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.margins: 8
                    width: Math.max(28, badgeText.implicitWidth + 14)
                    height: 28
                    radius: 14
                    color: tile.foreign ? Qt.alpha(Colors.background, 0.85) : Colors.primary

                    Txt {
                        id: badgeText
                        anchors.centerIn: parent
                        text: tile.modelData.workspaceId
                        font.bold: true
                        color: tile.foreign ? Colors.fg : Colors.primaryText
                        font.pixelSize: Config.fontSize
                    }
                }

                // Иконка и заголовок под плиткой (стадия 1).
                Row {
                    visible: tile.labelOp > 0.01
                    opacity: tile.labelOp
                    anchors.top: parent.bottom
                    anchors.topMargin: 6
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 6
                    width: Math.min(implicitWidth, tile.width)

                    Image {
                        width: 20
                        height: 20
                        sourceSize: Qt.size(40, 40)
                        source: tile.modelData.icon
                        asynchronous: true
                        fillMode: Image.PreserveAspectFit
                    }
                    Txt {
                        width: Math.min(implicitWidth, tile.width - 26)
                        text: tile.modelData.title
                        elide: Text.ElideRight
                        font.pixelSize: Config.fontSize - 1
                    }
                }

                ThumbArea {
                    id: hover
                    anchors.fill: parent
                    ov: win
                    info: tile.modelData
                    // На стадии 2 интерактивны только окна центрального стола; остальные пропускают клик к карточке своего стола.
                    enabled: win.target > 0 && tile.fEff > 0.5 && win.progress > 0.5
                        && (win.target !== 2 || Math.abs(tile.modelData.workspaceId - win.cpos) < 0.5)
                    canDrag: win.target === 2 && Math.abs(tile.modelData.workspaceId - win.cpos) < 0.5
                    onHoverMoved: if (win.target === 1 && tile.sIdx >= 0) win.current = tile.sIdx
                    onActivated: win.pickCurrent(tile.modelData)
                }

                // Кнопка закрытия окна (стадия 1).
                Rectangle {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: 8
                    width: 28
                    height: 28
                    radius: 14
                    visible: (tile.hovered || tile.selected) && win.target === 1 && win.gridAmt > 0.95
                    color: closeArea.containsMouse ? Colors.error : Qt.alpha(Colors.background, 0.8)

                    Txt {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeArea.containsMouse ? Colors.primaryText : Colors.fg
                        font.pixelSize: Config.fontSize
                    }

                    MouseArea {
                        id: closeArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: WindowNav.closeWindow(tile.modelData.address)
                    }
                }
            }
        }

        // Призрак перетаскиваемого окна поверх всего.
        Item {
            visible: win.dragWin !== null
            width: win.dragWin?.w ?? 0
            height: win.dragWin?.h ?? 0
            x: win.dragX - width / 2
            y: win.dragY - height / 2
            opacity: 0.85
            z: 100

            WindowPreview {
                anchors.fill: parent
                radius: 6
                toplevel: win.dragWin?.toplevel ?? null
                icon: win.dragWin?.icon ?? ""
            }
            Rectangle {
                anchors.fill: parent
                radius: 6
                color: "transparent"
                border.width: 2
                border.color: Colors.primary
            }
        }
    }
}
