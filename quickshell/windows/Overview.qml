pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import "../"
import "../services"
import "../components"
import "overview-layout.js" as Layout
import "../services/gesture-parse.js" as GP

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
// Стадия 2: в карусели и в полосе миниатюр сверху — только занятые столы монитора, текущий и один пустой следующий
// (WindowNav.wsList, как у Hyprland: пустые столы он удаляет, свайп за последний создаёт новый); положение карусели — вещественный
// индекс в этом списке (cpos), карточки столов доезжают на новые индексы анимацией (slot), плитки окон от списка не зависят.
// Колесо и ←/→ переключают реальный стол на соседний в списке (карусель едет следом); клик по боковому столу или по миниатюре —
// переключиться (по боковому ещё и закрыть); Enter — закрыть на текущем; перетаскивание окна центрального стола на боковой
// переносит окно (обзор остаётся открытым). Карточка стола — обои + неинтерактивная копия панели (один экземпляр BarContent
// на все карточки, ShaderEffectSource) + окна; номера столов — только в полосе миниатюр.
// Живой свайп тремя пальцами (WindowNav.gestureActive): progress берётся из WindowNav.gestureProgress без анимации, на отпускании
// доезжает до целевой стадии обычной анимацией.
// Esc / клик по пустому — закрыть. Окно создаётся через LazyLoader (shell.qml) только на время обзора и анимации закрытия:
// превью не захватывают окна, пока обзор закрыт.
PanelWindow {
    id: win

    readonly property int target: WindowNav.overviewStage
    readonly property int activeWs: WindowNav.activeWorkspaceId
    readonly property var wsList: WindowNav.wsList
    // Сколько карточек создано (номера 1..cardCount): только растёт, чтобы исчезнувший из списка стол успел погаснуть.
    property int cardCount: 1
    readonly property int slotMs: Config.animMs + 60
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
    // Позиция карусели cpos — вещественный индекс в списке столов (WindowNav.wsList), не номер стола.
    readonly property int centerId: WindowNav.activeWorkspaceId
    property int wantWs: win.centerId
    // Пока идёт горизонтальный свайп (и доезжает его хвост), позиция = индекс активного стола + смещение от пальцев, без анимации.
    property real cpos: WindowNav.gestureCarousel ? WindowNav.activeIdx + WindowNav.gestureCarouselOffset : GP.wsPos(win.wsList, win.wantWs)
    property double lastShift: 0
    onCenterIdChanged: win.wantWs = win.centerId
    Behavior on cpos {
        enabled: !WindowNav.gestureCarousel
        NumberAnimation { duration: win.slotMs; easing.type: Config.animEasing }
    }
    onWsListChanged: win.growCards()

    function growCards() {
        const m = win.wsList.length > 0 ? win.wsList[win.wsList.length - 1] : 1;
        if (m > win.cardCount)
            win.cardCount = m;
    }

    // Карточка стола по номеру (Repeater cardRep) и её анимированная позиция в списке; для ещё не созданной — позиция в списке.
    function cardOf(id) {
        void cardRep.count;
        return cardRep.itemAt(id - 1);
    }

    function slotOf(id) {
        const c = win.cardOf(id);
        return c ? c.slot : GP.wsPos(win.wsList, id);
    }

    // Смещение карточки стола от центра карусели (в позициях; 0 — центральная).
    function dOf(id) {
        return win.slotOf(id) - win.cpos;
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
    readonly property real cardW: Math.min(width * 0.75, (height * 0.68) * monW / monH)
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
    // Плитки окон: стабильная модель Repeater-а — отсортированные адреса окон обычных столов монитора. Не зависит от активного стола
    // и порядка MRU, пересобирается только когда окна появляются/исчезают (иначе пересоздаются все ScreencopyView и превью мигают).
    property var tileAddrs: []
    property var winByAddr: ({})
    readonly property var tileInfos: WindowNav.allWindows.filter(w => !win.screen || w.monitor === win.screen.name)

    function syncTiles() {
        const m = Object.assign({}, win.winByAddr);
        for (const w of win.tileInfos)
            m[w.address] = w;
        win.winByAddr = m;
        const addrs = win.tileInfos.map(w => w.address).sort();
        if (addrs.join("|") !== win.tileAddrs.join("|"))
            win.tileAddrs = addrs;
    }
    onTileInfosChanged: win.syncTiles()

    readonly property var stageWindows: allMode
        ? Layout.sortByWorkspace(win.tileInfos)
        : win.tileInfos.filter(w => w.workspaceId === win.activeWs)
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
        win.growCards();
        win.syncTiles();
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
        if (win.target === 2 && Math.abs(win.dOf(w.workspaceId)) > 0.5) {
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

    // ←/→ и колесо в обзоре столов: реальное переключение на соседний стол списка; карусель едет следом (cpos привязан к wantWs).
    // Серия событий колеса не должна пролистывать десяток столов за раз.
    function shift(delta) {
        if (win.target !== 2)
            return;
        const now = Date.now();
        if (now - win.lastShift < 120)
            return;
        const id = GP.wsStep(win.wsList, win.wantWs, delta);
        if (id === win.wantWs)
            return;
        win.lastShift = now;
        win.wantWs = id;
        WindowNav.switchWorkspace(id);
    }

    // Клик по миниатюре в полосе: реальное переключение на стол, карусель едет следом.
    function goTo(id) {
        if (win.target !== 2 || id === win.wantWs)
            return;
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
        const d = win.dOf(w.workspaceId);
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
        for (const id of win.wsList) {
            if (id === own)
                continue;
            const d = win.dOf(id);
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

        // Полоса миниатюр столов сверху (стадия 2): по одной миниатюре занятого стола, текущего и одного пустого следующего.
        // Миниатюры — схематичные (прямоугольники окон по at/size, без захвата экрана), номер под миниатюрой; рамка текущего стола
        // едет за вещественной позицией карусели cpos; клик — переключиться на стол.
        Item {
            id: strip
            readonly property real thumbH: 60
            readonly property real thumbW: strip.thumbH * win.monW / win.monH
            readonly property real pitch: strip.thumbW + 16
            readonly property real totalW: Math.max(0, win.wsList.length - 1) * strip.pitch + strip.thumbW
            readonly property bool overflow: strip.totalW > win.width - 96
            // Вся полоса по центру; если столов слишком много — полоса едет так, чтобы текущая миниатюра была в центре.
            readonly property real x0Want: strip.overflow ? win.width / 2 - strip.thumbW / 2 - win.cpos * strip.pitch : (win.width - strip.totalW) / 2
            property real x0: strip.x0Want
            Behavior on x0 {
                enabled: win.ready && !strip.overflow
                NumberAnimation { duration: win.slotMs; easing.type: Config.animEasing }
            }
            y: (Config.barPosition === "top" ? Config.barExtent : 0) + 16
            width: win.width
            height: strip.thumbH + 34
            z: 20
            opacity: win.s2
            visible: strip.opacity > 0.01

            Repeater {
                model: win.cardCount

                delegate: Item {
                    id: th
                    required property int index
                    readonly property int wsId: th.index + 1
                    readonly property var card: win.cardOf(th.wsId)
                    readonly property real slot: th.card ? th.card.slot : 0
                    readonly property real pres: th.card ? th.card.presence : 0
                    readonly property real near: Math.max(0, 1 - Math.abs(th.slot - win.cpos))
                    readonly property var wins: win.tileInfos.filter(w => w.workspaceId === th.wsId)
                    readonly property real sc: strip.thumbW / win.monW

                    x: strip.x0 + th.slot * strip.pitch
                    width: strip.thumbW
                    height: strip.height
                    opacity: th.pres
                    visible: th.pres > 0.01

                    Rectangle {
                        width: strip.thumbW
                        height: strip.thumbH
                        radius: 7
                        color: Qt.alpha(Colors.surfaceContainer, 0.92)
                        border.width: 1
                        border.color: Qt.alpha(Colors.outline, 0.3)

                        Repeater {
                            model: th.wins

                            delegate: Rectangle {
                                id: mini
                                required property var modelData
                                x: (mini.modelData.at[0] - win.monX) * th.sc
                                y: (mini.modelData.at[1] - win.monY) * th.sc
                                width: Math.max(2, mini.modelData.size[0] * th.sc)
                                height: Math.max(2, mini.modelData.size[1] * th.sc)
                                radius: 2
                                color: Qt.alpha(Colors.fg, 0.14)
                                border.width: 1
                                border.color: Qt.alpha(Colors.fg, 0.4)

                                Image {
                                    anchors.centerIn: parent
                                    visible: Math.min(mini.width, mini.height) >= 14
                                    width: Math.min(18, mini.width - 4, mini.height - 4)
                                    height: width
                                    sourceSize: Qt.size(36, 36)
                                    source: mini.modelData.icon
                                    asynchronous: true
                                    fillMode: Image.PreserveAspectFit
                                }
                            }
                        }
                    }

                    Txt {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: strip.thumbH + 8
                        text: th.wsId
                        font.bold: th.near > 0.5
                        color: Qt.tint(Colors.fgVariant, Qt.alpha(Colors.primary, th.near))
                    }

                    // Пустой стол: плюс вместо схемы окон.
                    Txt {
                        x: (strip.thumbW - width) / 2
                        y: (strip.thumbH - height) / 2
                        visible: th.wins.length === 0
                        text: "+"
                        color: Colors.fgVariant
                        opacity: 0.6
                        font.pixelSize: Config.fontSize + 6
                    }

                    MouseArea {
                        width: strip.thumbW
                        height: strip.height
                        enabled: win.target === 2 && th.pres > 0.5
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.goTo(th.wsId)
                    }
                }
            }

            // Рамка текущего стола: следует за cpos (вещественно), поэтому плавно едет вместе с каруселью и за пальцами.
            Rectangle {
                x: strip.x0 + win.cpos * strip.pitch - 3
                y: -3
                width: strip.thumbW + 6
                height: strip.thumbH + 6
                radius: 10
                color: "transparent"
                border.width: 2
                border.color: Colors.primary
            }
        }

        // Панель для карточек: один экземпляр элементов (в натуральном размере экрана), на карточках — его уменьшенные копии.
        // Сам скрыт (hideSource), неинтерактивен; существует только пока открыт обзор (окно обзора живёт через LazyLoader).
        BarContent {
            id: barSrc
            readonly property bool vert: Config.barVertical
            width: barSrc.vert ? Config.barExtent : win.monW
            height: barSrc.vert ? win.monH : Config.barExtent
            pos: Config.barPosition
            vertical: Config.barVertical
            screen: win.screen
            enabled: false
        }

        // Карточки столов (стадия 2): обои, копия панели и «Пусто»; окна всех столов рисуют общие плитки ниже.
        // Карточка создаётся на каждый номер 1..cardCount, но показана, только пока стол есть в списке (idx >= 0).
        Repeater {
            id: cardRep
            model: win.cardCount

            delegate: Item {
                id: card
                required property int index
                readonly property int wsId: card.index + 1
                // Позиция стола в списке (-1 — стола в карусели нет) и её анимированное значение slot: при изменении списка
                // карточки плавно доезжают на новые места, одновременно с cpos, поэтому центральная не дёргается.
                readonly property int idx: win.wsList.indexOf(card.wsId)
                property real slot: 0
                property bool known: false
                property bool snap: true
                property real presence: card.idx >= 0 ? 1 : 0
                readonly property real d: card.slot - win.cpos
                readonly property bool empty: !win.tileInfos.some(w => w.workspaceId === card.wsId)
                readonly property real k: win.cardW / win.monW

                Behavior on slot {
                    enabled: win.ready && !card.snap
                    NumberAnimation { duration: win.slotMs; easing.type: Config.animEasing }
                }
                Behavior on presence {
                    enabled: win.ready
                    NumberAnimation { duration: Config.animMs; easing.type: Config.animEasing }
                }

                function snapTo(v) {
                    card.snap = true;
                    card.slot = v;
                    card.snap = false;
                }

                onIdxChanged: {
                    if (card.idx < 0) {
                        card.known = false;
                        return;
                    }
                    // Новый в списке стол появляется сразу на своём месте (проявляется прозрачностью), а не едет с края.
                    if (!card.known) {
                        card.known = true;
                        card.snapTo(card.idx);
                    } else {
                        card.slot = card.idx;
                    }
                }

                Component.onCompleted: {
                    card.known = card.idx >= 0;
                    card.snapTo(Math.max(0, card.idx));
                }

                width: win.cardW
                height: win.cardH
                x: win.cardCx(card.d) - card.width / 2
                y: (stage.height - card.height) / 2
                z: 5 - Math.min(4, Math.abs(card.d))
                scale: Layout.cardScale(card.d, win.sideScale)
                opacity: win.s2 * Layout.cardOpacity(card.d) * card.presence
                visible: card.opacity > 0.01

                // Содержимое со скруглением по маске: подложка, обои, копия панели.
                Item {
                    id: scene
                    anchors.fill: parent
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        maskEnabled: true
                        maskSource: cardMask
                    }

                    Rectangle {
                        anchors.fill: parent
                        color: Qt.alpha(Colors.surfaceContainer, 0.96)
                    }

                    // Обои рабочего стола (симлинк центра настроек); видео-обои картинкой не читаются — остаётся подложка.
                    Image {
                        anchors.fill: parent
                        source: "file://" + Quickshell.env("HOME") + "/.local/state/zephyrine/wallpaper-desktop"
                        sourceSize: Qt.size(Math.ceil(win.cardW * (win.screen?.devicePixelRatio ?? 1)), Math.ceil(win.cardH * (win.screen?.devicePixelRatio ?? 1)))
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        smooth: true
                    }

                    // Уменьшенная копия панели на своём краю экрана.
                    ShaderEffectSource {
                        width: barSrc.width * card.k
                        height: barSrc.height * card.k
                        x: Config.barPosition === "right" ? card.width - width : 0
                        y: Config.barPosition === "bottom" ? card.height - height : 0
                        sourceItem: barSrc
                        hideSource: true
                        live: true
                        smooth: true
                        mipmap: true
                        textureSize: Qt.size(Math.ceil(width * (win.screen?.devicePixelRatio ?? 1)), Math.ceil(height * (win.screen?.devicePixelRatio ?? 1)))
                    }
                }

                Rectangle {
                    id: cardMask
                    anchors.fill: parent
                    radius: Config.popoutRadius
                    visible: false
                    layer.enabled: true
                }

                Rectangle {
                    anchors.fill: parent
                    radius: Config.popoutRadius
                    color: "transparent"
                    border.width: Math.abs(card.d) < 0.5 ? 2 : 1
                    border.color: Math.abs(card.d) < 0.5 ? Colors.primary : Qt.alpha(Colors.outline, 0.3)
                }

                // Фон карточки: клик — переключиться на этот стол.
                MouseArea {
                    anchors.fill: parent
                    enabled: win.target === 2 && Math.abs(card.d) <= 1.2 && card.presence > 0.5
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.switchTo(card.wsId)
                }

                Rectangle {
                    anchors.centerIn: parent
                    visible: card.empty
                    width: emptyText.implicitWidth + 28
                    height: emptyText.implicitHeight + 14
                    radius: height / 2
                    color: Qt.alpha(Colors.background, 0.65)

                    Txt {
                        id: emptyText
                        anchors.centerIn: parent
                        text: "Пусто"
                        color: Colors.fgVariant
                        font.pixelSize: Config.fontSize + 6
                    }
                }
            }
        }

        // Плитки окон: одни и те же на всех стадиях.
        Repeater {
            model: win.tileAddrs

            delegate: Item {
                id: tile
                required property string modelData
                readonly property string addr: tile.modelData
                // Актуальные данные окна: делегат живёт, пока окно существует, а его стол/положение/порядок меняются на лету.
                readonly property var info: win.winByAddr[tile.addr]
                // Сравнение по адресу: modelData у делегата — копия объекта из массива, идентичность не сохраняется.
                readonly property int sIdx: win.shown.findIndex(w => w.address === tile.addr)
                readonly property bool inGrid: tile.sIdx >= 0
                readonly property var realR: win.realRect(tile.info)
                // Окно другого стола (режим «все столы»): на стадии 0 его нет — ячейка сетки служит и «реальным» местом,
                // плитка проявляется (прозрачность + масштаб из центра ячейки).
                readonly property bool foreign: win.allMode && tile.info.workspaceId !== win.activeWs
                // Режим «текущий стол»: окна других столов до стадии 2 невидимы, на 1→2 проявляются сразу в своих карточках.
                readonly property bool other: !win.allMode && tile.info.workspaceId !== win.activeWs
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
                readonly property var cur: tile.other ? win.cardRect(tile.info)
                    : Layout.stageRect(tile.foreign ? tile.gridCur : tile.realR, tile.gridCur, win.cardRect(tile.info), win.progress)
                // Видимость: фильтр действует только в сетке; на стадии 2 плитка уезжает вместе с карточкой стола.
                readonly property real fEff: tile.other ? win.s2 : 1 - (1 - tile.f) * win.gridAmt
                readonly property real cardFade: (1 - win.s2) + win.s2 * Layout.cardOpacity(win.dOf(tile.info.workspaceId))
                readonly property bool selected: win.target === 1 && win.current === tile.sIdx
                readonly property bool hovered: hover.containsMouse || closeArea.containsMouse
                readonly property real labelOp: Math.max(0, win.gridAmt * 2 - 1) * tile.fEff

                x: tile.cur.x
                y: tile.cur.y
                width: Math.max(0, tile.cur.w)
                height: Math.max(0, tile.cur.h)
                // На стадии 2 плитка лежит над карточкой своего стола (z карточки 1..5), на стадиях 0..1 — над всем.
                z: tile.addr === win.pickedAddr ? 50 : (win.progress > 1 ? 5.5 - Math.min(4, Math.abs(win.dOf(tile.info.workspaceId))) : 10)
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
                    toplevel: tile.info.toplevel
                    icon: tile.info.icon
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
                        text: tile.info.workspaceId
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
                        source: tile.info.icon
                        asynchronous: true
                        fillMode: Image.PreserveAspectFit
                    }
                    Txt {
                        width: Math.min(implicitWidth, tile.width - 26)
                        text: tile.info.title
                        elide: Text.ElideRight
                        font.pixelSize: Config.fontSize - 1
                    }
                }

                ThumbArea {
                    id: hover
                    anchors.fill: parent
                    ov: win
                    info: tile.info
                    // На стадии 2 интерактивны только окна центрального стола; остальные пропускают клик к карточке своего стола.
                    enabled: win.target > 0 && tile.fEff > 0.5 && win.progress > 0.5
                        && (win.target !== 2 || Math.abs(win.dOf(tile.info.workspaceId)) < 0.5)
                    canDrag: win.target === 2 && Math.abs(win.dOf(tile.info.workspaceId)) < 0.5
                    onHoverMoved: if (win.target === 1 && tile.sIdx >= 0) win.current = tile.sIdx
                    onActivated: win.pickCurrent(tile.info)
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
                        onClicked: WindowNav.closeWindow(tile.addr)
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
