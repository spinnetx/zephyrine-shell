pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import "../"
import "gesture-parse.js" as GP

// Навигация по окнам: Alt+Tab (MRU), обзор окон стола (Exposé) и обзор рабочих столов.
// Окна: windows/AltTabWindow.qml и windows/Overview.qml читают состояние отсюда.
// Клавиши Alt+Tab приходят из submap `zp_alttab` (hyprland.lua) через IPC `windowNav`:
// Tab/Shift+Tab -> nextWindow/prevWindow, отпускание Alt -> commitAltTab, Esc -> cancelAltTab.
// Обзор один (windows/Overview.qml) и имеет три стадии: 0 — закрыт, 1 — Exposé, 2 — обзор столов; переходы между ними плавные.
// Жесты тачпада: пока TouchpadGestures.live (libinput отдаёт события с начала свайпа тремя пальцами), прогресс обзора идёт за
// пальцами (gestureActive/gestureProgress), а IPC gestureUp/gestureDown от Hyprland (приходят в конце свайпа) игнорируются;
// иначе работает старый путь — один шаг по IPC. Горизонтальный свайп переключает стол сам Hyprland, обзор следует за активным столом;
// на стадии 2 карусель ещё и визуально едет за пальцами (gestureCarousel/gestureCarouselOffset), не переключая стол сама.
// Столы в карусели — только занятые и один пустой (как у Hyprland: пустые столы он удаляет, свайп вправо создаёт новый).
// Открыт максимум один из трёх режимов; открытие любого закрывает лаунчер, меню питания и попап.
Singleton {
    id: root

    property bool altTabActive: false
    property int selectedIndex: 0
    // Окна для Alt+Tab (по MRU: активное окно первым). Элемент — ToplevelInfo:
    // { address ("0x..."), title, class, initialClass, workspaceId, monitor (имя), floating, fullscreen, pid, icon, at, size,
    //   toplevel (HyprlandToplevel или null) }.
    property var mruWindows: []
    // Все окна обычных столов (для обзоров), тоже по MRU.
    property var allWindows: []
    onActiveWorkspaceIdChanged: refreshList()
    onScreenChanged: refreshList()
    // Целевая стадия обзора (0 — закрыт, 1 — обзор окон, 2 — обзор столов) и существование окна обзора
    // (оно живёт и пока идёт анимация закрытия); overviewAnimating выставляет само окно обзора.
    property int overviewStage: 0
    property bool overviewShown: false
    property bool overviewAnimating: false
    readonly property bool appOverviewActive: overviewStage === 1
    readonly property bool workspaceOverviewActive: overviewStage === 2
    // Живой свайп: идёт ли он (прогресс обзора берётся из gestureProgress без анимации), прогресс 0..2 и прогресс самого окна
    // обзора (он сам его сообщает; нужен, чтобы свайп во время анимации стартовал с того места, где плитки сейчас).
    property bool gestureActive: false
    property real gestureProgress: 0
    property real overviewProgress: 0
    // Свайп закончился (стадия уже выставлена): окно обзора доезжает до неё обычной анимацией.
    signal gestureDone()
    property var _sw: null
    // Карусель столов за горизонтальным свайпом (стадия 2): смещение в позициях списка столов относительно активного стола, пока
    // оно не доехало до 0. Реальное переключение делает Hyprland (событие workspacev2 -> followWorkspace вычитает смену стола из смещения).
    property bool gestureCarousel: false
    property real gestureCarouselOffset: 0
    // Пальцы отпущены (смещение держится до решения Hyprland или возвращается к 0).
    property bool _carouselHeld: false
    property real _carouselBase: 0
    // Куда едет карусель после отпускания пальцев (предсказанное решение Hyprland, в позициях списка от активного).
    property real _carouselTarget: 0
    // Сколько ждать смены стола после отпускания, прежде чем считать свайп отменённым Hyprland (мс).
    readonly property int carouselWaitMs: 350
    // Жесты без живого трекинга: один свайп — не больше одного шага; после принятого жеста остальные игнорируются это время (мс).
    readonly property int gestureCooldownMs: 350
    property double _gestureAt: 0
    property int _pendingStage: 1
    // Монитор с фокусом на момент открытия и его активный стол.
    property var screen: Quickshell.screens[0]
    property int activeWorkspaceId: 1
    // Столы карусели обзора (на стадии 2): занятые столы монитора + текущий + один пустой следующий (GP.wsList), по возрастанию;
    // activeIdx — позиция активного стола в этом списке. Карусель и смещение свайпа считаются по индексу в списке, не по номеру стола.
    property var wsList: [1]
    property real activeIdx: 0
    property int _listActive: 1
    // false — Alt+Tab показывает окна только текущего монитора, true — всех мониторов.
    property bool altTabAllMonitors: false

    readonly property bool anyActive: altTabActive || overviewStage > 0

    // Alt+Tab запрошен, но список окон ещё не пришёл: накопленные шаги и отложенное завершение.
    property string _sig: ""
    property bool _pending: false
    property int _pendingSteps: 0
    property int _pendingCommit: 0   // 0 — нет, 1 — подтвердить после загрузки
    property string _pendingMode: ""   // altTab | overview

    function focusScreen() {
        const name = Hyprland.focusedMonitor?.name;
        root.screen = Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0];
        root.activeWorkspaceId = Hyprland.focusedMonitor?.activeWorkspace?.id ?? 1;
    }

    // --- Действия Hyprland (строгий Lua-синтаксис диспетчеров) ---
    function dispatch(lua) {
        Quickshell.execDetached(["hyprctl", "dispatch", lua]);
    }

    function focusWindow(address) {
        dispatch('hl.dsp.focus({ window = "address:' + address + '" })');
    }

    function closeWindow(address) {
        dispatch('hl.dsp.window.close({ window = "address:' + address + '" })');
    }

    function moveWindowToWorkspace(address, wsId) {
        dispatch('hl.dsp.window.move({ workspace = ' + Math.floor(wsId) + ', window = "address:' + address + '" })');
    }

    function switchWorkspace(id) {
        dispatch("hl.dsp.focus({ workspace = " + Math.floor(id) + " })");
    }

    function resetSubmap() {
        dispatch('hl.dsp.submap("reset")');
    }

    // --- Список окон ---
    function iconFor(cls) {
        const c = String(cls ?? "");
        if (c !== "") {
            const e = DesktopEntries.heuristicLookup(c) ?? DesktopEntries.heuristicLookup(c.toLowerCase());
            const name = e?.icon ?? "";
            if (name !== "") {
                if (name.startsWith("/"))
                    return name;
                const p = Quickshell.iconPath(name, true);
                if (p !== "")
                    return p;
            }
            const p2 = Quickshell.iconPath(c, true) || Quickshell.iconPath(c.toLowerCase(), true);
            if (p2 !== "")
                return p2;
        }
        return Quickshell.iconPath("application-x-executable", true);
    }

    function parseClients(text) {
        let arr = [];
        try {
            arr = JSON.parse(text);
        } catch (e) {
            return [];
        }
        const tls = Hyprland.toplevels.values;
        const mons = Hyprland.monitors.values;
        return arr.filter(c => c.mapped && !c.hidden && c.workspace && c.workspace.id > 0)
            .sort((a, b) => a.focusHistoryID - b.focusHistoryID)
            .map(c => {
                const cls = c.class || c.initialClass || "";
                return {
                    address: c.address,
                    title: c.title || cls,
                    "class": cls,
                    initialClass: c.initialClass || cls,
                    workspaceId: c.workspace.id,
                    monitor: mons.find(m => m.id === c.monitor)?.name ?? "",
                    floating: !!c.floating,
                    fullscreen: !!c.fullscreen,
                    pid: c.pid,
                    icon: root.iconFor(cls),
                    at: c.at,
                    size: c.size,
                    toplevel: tls.find(t => "0x" + t.address === c.address) ?? null
                };
            });
    }

    function refresh() {
        if (!clientsProc.running)
            clientsProc.running = true;
        else
            clientsProc.again = true;
    }

    function applyList(list) {
        // Без изменений окон ничего не пересоздаём (иначе мигают превью обзоров).
        const sig = list.map(w => [w.address, w.title, w.workspaceId, w.monitor, w.at, w.size, w.floating, w.fullscreen, !!w.toplevel].join("|")).join("\n");
        if (sig === _sig && !_pending && !altTabActive)
            return;
        _sig = sig;
        const prevAddr = mruWindows[selectedIndex]?.address;
        allWindows = list;
        refreshList();
        const mon = screen?.name;
        mruWindows = (altTabAllMonitors || !mon) ? list : list.filter(w => w.monitor === mon);
        if (altTabActive) {
            if (mruWindows.length === 0) {
                closeAltTab();
                return;
            }
            const i = mruWindows.findIndex(w => w.address === prevAddr);
            selectedIndex = i >= 0 ? i : Math.min(selectedIndex, mruWindows.length - 1);
        }
    }

    function finishLoad() {
        if (!_pending)
            return;
        _pending = false;
        const mode = _pendingMode;
        if (mode === "altTab") {
            const n = mruWindows.length;
            if (n === 0) {
                resetSubmap();
                return;
            }
            let idx = n === 1 ? 0 : (_pendingSteps > 0 ? 1 : n - 1);
            const extra = Math.abs(_pendingSteps) - 1;
            for (let k = 0; k < extra && n > 1; k++)
                idx = (idx + (_pendingSteps > 0 ? 1 : -1) + n) % n;
            selectedIndex = idx;
            altTabActive = true;
            watchdog.restart();
            if (_pendingCommit === 1) {
                _pendingCommit = 0;
                commitAltTab();
            }
        } else if (mode === "overview") {
            closeGuard.stop();
            overviewShown = true;
            // При живом свайпе из стадии 0 стадия остаётся 0, пока пальцы не отпущены (swipeEnd выставит итог в _pendingStage).
            overviewStage = _pendingStage;
        }
    }

    Process {
        id: clientsProc
        property bool again: false
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.applyList(root.parseClients(text));
                root.finishLoad();
            }
        }
        onRunningChanged: {
            if (!running && again) {
                again = false;
                running = true;
            }
        }
    }

    // Закрывает остальное (лаунчер, питание, попап) и обзоры; Alt+Tab — по флагу.
    function closeOthers(except) {
        Overlays.closeLauncher();
        Overlays.closePower();
        PopoutState.close();
        if (except !== "overview")
            closeOverview();
        if (except !== "altTab")
            closeAltTab(true);
    }

    function begin(mode) {
        closeOthers(mode);
        focusScreen();
        _pending = true;
        _pendingMode = mode;
        refresh();
    }

    // Пересчёт списка столов карусели (окна, монитор или активный стол изменились). Идёт свайп — смещение и цель доезда пересчитываются
    // так, чтобы карусель не прыгнула (GP.carouselRebase): сдвинувшиеся карточки доезжают сами (Overview), цель остаётся тем же столом.
    function refreshList() {
        const mon = screen?.name;
        const occ = allWindows.filter(w => !mon || w.monitor === mon).map(w => w.workspaceId);
        const nl = GP.wsList(occ, activeWorkspaceId);
        const oldL = wsList;
        const oldA = _listActive;
        const newA = activeWorkspaceId;
        if (oldA === newA && GP.listEqual(nl, oldL))
            return;
        if (gestureCarousel) {
            const running = carouselAnim.running;
            carouselAnim.stop();
            const r = GP.carouselRebase(oldL, oldA, nl, newA, gestureCarouselOffset, _carouselTarget);
            gestureCarouselOffset = r.offset;
            _carouselBase = GP.carouselRebase(oldL, oldA, nl, newA, _carouselBase, 0).offset;
            _carouselTarget = r.target;
            _listActive = newA;
            wsList = nl;
            activeIdx = GP.wsPos(nl, newA);
            // Пальцы отпущены: доезжаем к той же цели в новом отсчёте (обычно 0); пальцы на тачпаде — карусель и дальше за ними.
            if (_carouselHeld || running)
                carouselGo(_carouselHeld ? _carouselTarget : 0);
            return;
        }
        _listActive = newA;
        wsList = nl;
        activeIdx = GP.wsPos(nl, newA);
    }

    // --- Alt+Tab ---
    function step(dir) {
        if (altTabActive) {
            const n = mruWindows.length;
            if (n > 0)
                selectedIndex = (selectedIndex + dir + n) % n;
            watchdog.restart();
            return;
        }
        if (_pending && _pendingMode === "altTab") {
            _pendingSteps += dir > 0 ? 1 : -1;
            return;
        }
        _pendingSteps = dir > 0 ? 1 : -1;
        _pendingCommit = 0;
        begin("altTab");
    }

    function nextWindow() { step(1); }
    function prevWindow() { step(-1); }

    // Закрытие без сброса submap наружу решает флаг quiet (при смене режима submap сбрасывает сам Alt+Tab).
    function closeAltTab(quiet) {
        const was = altTabActive || (_pending && _pendingMode === "altTab");
        altTabActive = false;
        watchdog.stop();
        if (_pending && _pendingMode === "altTab")
            _pending = false;
        _pendingCommit = 0;
        if (was)
            resetSubmap();
    }

    function commitAltTab() {
        if (!altTabActive) {
            if (_pending && _pendingMode === "altTab")
                _pendingCommit = 1;
            return;
        }
        const w = mruWindows[selectedIndex];
        closeAltTab();
        if (w)
            focusWindow(w.address);
    }

    function cancelAltTab() {
        closeAltTab();
    }

    // --- Обзор (стадии 0/1/2) ---
    // Целевая стадия с учётом ещё не загруженного списка окон.
    function targetStage() {
        return (_pending && _pendingMode === "overview") ? _pendingStage : overviewStage;
    }

    function setOverviewStage(n) {
        dropSwipe();
        if (n <= 0) {
            closeOverview();
            return;
        }
        if (_pending && _pendingMode === "overview") {
            _pendingStage = n;
            return;
        }
        if (overviewShown) {
            // Окно уже есть (идёт показ или анимация закрытия): просто меняем цель, анимация продолжается плавно.
            closeOthers("overview");
            closeGuard.stop();
            overviewStage = n;
            return;
        }
        _pendingStage = n;
        begin("overview");
    }

    // Закрыть обзор: стадия 0, окно выгрузится после анимации (overviewTransitionDone).
    function closeOverview() {
        dropSwipe();
        if (_pending && _pendingMode === "overview")
            _pending = false;
        if (overviewStage === 0)
            return;
        overviewStage = 0;
        closeGuard.restart();
    }

    // Окно обзора сообщает, что анимация закончилась в стадии 0: можно выгружать окно.
    function overviewTransitionDone() {
        if (overviewStage !== 0)
            return;
        closeGuard.stop();
        overviewShown = false;
        overviewAnimating = false;
        overviewProgress = 0;
        carouselReset();
    }

    // Страховка: если окно обзора не сообщило о конце анимации закрытия, выгружаем его сами.
    Timer {
        id: closeGuard
        interval: 3000
        onTriggered: root.overviewTransitionDone()
    }

    // Super+W: 0 -> 1, 1 -> 0, 2 -> 1.
    function toggleAppOverview() {
        setOverviewStage(targetStage() === 1 ? 0 : 1);
    }

    // Super+Tab: 0 -> 2, 2 -> 0, 1 -> 2.
    function toggleWorkspaceOverview() {
        setOverviewStage(targetStage() === 2 ? 0 : 2);
    }

    // Жесты тачпада (hyprland.lua, три пальца): вверх — на стадию глубже (0 -> обзор окон -> обзор столов), вниз — шаг назад.
    // Игнорируются, пока идёт анимация перехода и в течение gestureCooldownMs после последнего принятого жеста.
    function gestureReady() {
        return !(overviewAnimating || _pending) && Date.now() - _gestureAt >= gestureCooldownMs;
    }

    function gestureUp() {
        const t = targetStage();
        if (TouchpadGestures.live || t >= 2 || !gestureReady())
            return;
        _gestureAt = Date.now();
        setOverviewStage(t + 1);
    }

    function gestureDown() {
        const t = targetStage();
        if (TouchpadGestures.live || t <= 0 || !gestureReady())
            return;
        _gestureAt = Date.now();
        setOverviewStage(t - 1);
    }

    // --- Живой свайп тремя пальцами (события libinput через TouchpadGestures) ---
    // Состояние и математика — gesture-parse.js. Из стадии 0 обзор загружается и показывается сразу, как только свайп признан
    // вертикальным; на отпускании цель — s0 ± 1 (не дальше) или возврат к s0 (отмена, малый и медленный сдвиг).
    function swipeEvent(ev) {
        if (ev.kind === "begin")
            swipeBegin();
        else if (ev.kind === "update")
            swipeUpdate(ev);
        else if (ev.kind === "end")
            swipeEnd(ev.cancelled);
    }

    function swipeBegin() {
        _sw = null;
        if (altTabActive)
            return;
        const s0 = targetStage();
        _sw = GP.swipeStart(s0, overviewShown ? overviewProgress : s0);
    }

    function swipeUpdate(ev) {
        if (!_sw)
            return;
        GP.swipeFeed(_sw, ev.dx, ev.dy, ev.t);
        // Горизонтальный свайп: стол переключает сам Hyprland, на стадии 2 карусель только едет за пальцами.
        if (_sw.dir === -1) {
            carouselUpdate();
            return;
        }
        // Ещё не определённый свайп обзор не трогает.
        if (_sw.dir !== 1)
            return;
        gestureProgress = GP.swipeProgress(_sw);
        if (gestureActive)
            return;
        closeGuard.stop();
        gestureActive = true;
        if (!overviewShown && !(_pending && _pendingMode === "overview")) {
            _pendingStage = 0;
            begin("overview");
        } else {
            closeOthers("overview");
        }
    }

    function carouselUpdate() {
        if (!gestureCarousel) {
            if (targetStage() !== 2 || !overviewShown || _pending)
                return;
            carouselAnim.stop();
            carouselWait.stop();
            _carouselHeld = false;
            _carouselBase = gestureCarouselOffset;
            gestureCarousel = true;
        }
        gestureCarouselOffset = GP.carouselOffset(_sw.dx, _carouselBase, activeIdx + 1, wsList.length);
    }

    // Пальцы отпущены: карусель сразу едет к столу, который выберет Hyprland (GP.carouselPredict — его правила), не дожидаясь
    // workspacev2. Событие потом лишь сдвигает отсчёт (followWorkspace); не пришло за carouselWaitMs после доезда — возврат к 0.
    function carouselEnd(sw, cancelled) {
        _carouselHeld = true;
        const step = cancelled ? 0 : GP.carouselPredict(sw);
        carouselGo(step === 0 ? 0 : GP.carouselOffset(-step * GP.WS_DISTANCE, _carouselBase, activeIdx + 1, wsList.length));
    }

    function carouselGo(target) {
        _carouselTarget = target;
        carouselWait.stop();
        carouselAnim.stop();
        if (Math.abs(gestureCarouselOffset - target) < 0.001) {
            carouselArrived();
            return;
        }
        carouselAnim.to = target;
        carouselAnim.start();
    }

    function carouselArrived() {
        if (Math.abs(_carouselTarget) < 0.001)
            carouselReset();
        else
            carouselWait.restart();
    }

    function carouselRelease() {
        carouselGo(0);
    }

    // Мгновенный сброс (обзор закрыт, свайп прерван, анимация возврата закончилась).
    function carouselReset() {
        carouselWait.stop();
        carouselAnim.stop();
        _carouselHeld = false;
        gestureCarouselOffset = 0;
        gestureCarousel = false;
    }

    Timer {
        id: carouselWait
        interval: root.carouselWaitMs
        onTriggered: root.carouselGo(0)
    }

    NumberAnimation {
        id: carouselAnim
        target: root
        property: "gestureCarouselOffset"
        duration: Config.animMs
        easing.type: Config.animEasing
        onFinished: root.carouselArrived()
    }

    function swipeEnd(cancelled) {
        const sw = _sw;
        _sw = null;
        if (sw && sw.dir === -1 && gestureCarousel) {
            carouselEnd(sw, cancelled);
            return;
        }
        if (!sw || !gestureActive)
            return;
        const tgt = GP.swipeTarget(sw, cancelled);
        // Стадию выставляем, пока gestureActive ещё true: окно обзора не прыгает, а доезжает из текущего прогресса.
        if (_pending && _pendingMode === "overview") {
            _pendingStage = tgt;
            if (tgt === 0)
                _pending = false;
        } else {
            overviewStage = tgt;
        }
        if (tgt === 0)
            closeGuard.restart();
        gestureActive = false;
        gestureDone();
    }

    // Прервать живой свайп (клавиатурный переключатель, закрытие): окно обзора идёт к своей стадии обычной анимацией.
    function dropSwipe() {
        _sw = null;
        carouselReset();
        if (!gestureActive)
            return;
        gestureActive = false;
        gestureDone();
    }

    Connections {
        target: TouchpadGestures
        function onSwipe(ev) {
            root.swipeEvent(ev);
        }
    }

    function closeAll() {
        closeOverview();
        closeAltTab();
    }

    // Защита от пропущенного отпускания Alt: 10 с без Tab — отмена.
    Timer {
        id: watchdog
        interval: 10000
        onTriggered: root.cancelAltTab()
    }

    // Реактивность: пока открыт любой режим, список обновляется по событиям окон.
    Timer {
        id: debounce
        interval: 50
        onTriggered: root.refresh()
    }

    // Событие workspacev2 («id,имя»): активный стол монитора обзора. Особые столы (id < 0) и чужие мониторы пропускаем.
    function followWorkspace(data) {
        const id = parseInt(String(data).split(",")[0]);
        if (!(id > 0) || !overviewShown)
            return;
        const fm = Hyprland.focusedMonitor?.name;
        if (Hyprland.monitors.values.length > 1 && fm && fm !== screen?.name)
            return;
        // Смена стола во время свайпа: смещение карусели пересчитывает refreshList (по onActiveWorkspaceIdChanged).
        activeWorkspaceId = id;
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (!root.anyActive && !root.overviewShown)
                return;
            switch (event.name) {
            case "workspacev2":
                // Стол монитора обзора сменился (жест Hyprland, клавиши, наш switchWorkspace): обзор следует за ним.
                root.followWorkspace(event.data);
                debounce.restart();
                break;
            case "openwindow":
            case "closewindow":
            case "movewindow":
            case "movewindowv2":
            case "windowtitle":
            case "windowtitlev2":
                debounce.restart();
            }
        }
    }

    IpcHandler {
        target: "windowNav"

        function nextWindow(): void { root.nextWindow(); }
        function prevWindow(): void { root.prevWindow(); }
        function commitAltTab(): void { root.commitAltTab(); }
        function cancelAltTab(): void { root.cancelAltTab(); }
        function toggleAppOverview(): void { root.toggleAppOverview(); }
        function toggleWorkspaceOverview(): void { root.toggleWorkspaceOverview(); }
        function closeAll(): void { root.closeAll(); }
        function gestureUp(): void { root.gestureUp(); }
        function gestureDown(): void { root.gestureDown(); }
        // Отладка: строка вывода libinput debug-events (как её отдаёт scripts/touchpad-gestures.sh) вместо настоящего тачпада.
        function feedGesture(line: string): void { TouchpadGestures.feed(line); }
    }
}
