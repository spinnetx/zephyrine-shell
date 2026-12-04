.pragma library

// Жесты тачпада из `libinput debug-events` (его запускает scripts/touchpad-gestures.sh): разбор строк и математика свайпа тремя
// пальцами для обзора окон (services/WindowNav.qml). Чистые функции без QML — проверяются в gesture-parse-test.js.
//
// Примеры строк libinput 1.32 (между полями пробелы и табы, число пальцев после времени):
//   " event0   GESTURE_SWIPE_BEGIN     +1.234s\t3"
//   " event0   GESTURE_SWIPE_UPDATE    +1.240s\t3  0.52/-4.10 ( 0.40/-3.20 unaccelerated)"
//   " event0   GESTURE_SWIPE_END       +1.500s\t3"        (при отмене жеста в конце ещё « cancelled»)
//   "-event0   DEVICE_ADDED            Apple MTP trackpad   seat0 default group1  cap:pg  size 139x106mm tap ..."

// Единиц libinput (≈ пикселей при обычной скорости) на одну стадию обзора: чем больше, тем длиннее надо вести пальцами.
var STAGE_DISTANCE = 300;
// Сдвиг (в стадиях), с которого свайп засчитывается без рывка.
var COMMIT_SHIFT = 0.25;
// Порог выбора направления (единиц) и перевес одной оси над другой.
var DIR_THRESHOLD = 15;
var DIR_RATIO = 1.2;
// Рывок: окно времени (мс) и скорость (стадий в секунду), с которой свайп засчитывается независимо от сдвига.
var FLICK_WINDOW_MS = 100;
var FLICK_SPEED = 1.2;

var NUM = "([-+]?\\d+(?:\\.\\d+)?)";
var PAIR = new RegExp(NUM + "\\s*/\\s*" + NUM);
var UNACC = new RegExp("\\(\\s*" + NUM + "\\s*/\\s*" + NUM + "\\s+unaccelerated\\s*\\)");
// Между типом события и временем libinput может вставить счётчик повторов («GESTURE_SWIPE_UPDATE   2  +3.772s»).
var HEAD = /^\s*[-+]?(\S+)\s+(\S+)\s+(?:\d+\s+)?\+?(\d+(?:\.\d+)?)s\s+(\d+)(.*)$/;

// Разбор одной строки. Возвращает null (неинтересная строка) или объект:
//   { kind: "begin"|"update"|"end", device, t (мс), fingers, dx, dy, cancelled }  — события свайпа (dx/dy — unaccelerated, если есть);
//   { kind: "added", device }   — libinput открыл устройство (доступ есть);
//   { kind: "noaccess" }        — маркер ZP_NO_ACCESS от скрипта (тачпада нет или нет прав).
function parseLine(line) {
    const s = String(line === undefined || line === null ? "" : line);
    if (/^\s*ZP_NO_ACCESS\b/.test(s))
        return { kind: "noaccess" };
    const m = /^\s*[-+]?(\S+)\s+DEVICE_ADDED\b/.exec(s);
    if (m)
        return { kind: "added", device: m[1] };
    const h = HEAD.exec(s);
    if (!h)
        return null;
    const type = h[2];
    const kinds = { GESTURE_SWIPE_BEGIN: "begin", GESTURE_SWIPE_UPDATE: "update", GESTURE_SWIPE_END: "end" };
    const kind = kinds[type];
    if (!kind)
        return null;
    const ev = { kind: kind, device: h[1], t: parseFloat(h[3]) * 1000, fingers: parseInt(h[4], 10), dx: 0, dy: 0, cancelled: false };
    const rest = h[5];
    if (kind === "update") {
        const un = UNACC.exec(rest);
        const p = un || PAIR.exec(rest);
        if (!p)
            return null;
        ev.dx = parseFloat(p[1]);
        ev.dy = parseFloat(p[2]);
    } else if (kind === "end") {
        ev.cancelled = /\bcancelled\b/.test(rest);
    }
    return ev;
}

function clamp(v, lo, hi) {
    return Math.max(lo, Math.min(hi, v));
}

// Состояние свайпа. s0 — целевая стадия обзора на начало (0..2), p0 — реальный прогресс на экране на начало (если обзор
// уже едет к цели, плитки не должны прыгать).
function swipeStart(s0, p0) {
    return { s0: s0, p0: p0 === undefined ? s0 : p0, dx: 0, dy: 0, dir: 0, samples: [], ax: 0, n: 0 };
}

// Новое смещение пальцев. dir: 0 — ещё не ясно, 1 — вертикальный, -1 — горизонтальный (им занят сам Hyprland: переключение стола).
function swipeFeed(st, dx, dy, t) {
    st.dx += dx;
    st.dy += dy;
    // Средний модуль шага по горизонтали — так Hyprland считает «скорость» свайпа столов (workspace_swipe_min_speed_to_force).
    st.ax += Math.abs(dx);
    st.n += 1;
    st.samples.push({ t: t, dy: dy });
    // Для рывка нужны только последние ~FLICK_WINDOW_MS.
    while (st.samples.length > 2 && t - st.samples[0].t > FLICK_WINDOW_MS * 2)
        st.samples.shift();
    if (st.dir === 0) {
        const ax = Math.abs(st.dx), ay = Math.abs(st.dy);
        if (ay > DIR_THRESHOLD && ay > ax * DIR_RATIO)
            st.dir = 1;
        else if (ax > DIR_THRESHOLD && ax > ay * DIR_RATIO)
            st.dir = -1;
    }
    return st;
}

// Живой прогресс 0..2: пальцы вверх (dy < 0) — к большим стадиям. За один свайп — не дальше стадии s0 ± 1.
function swipeProgress(st, dist) {
    const d = dist > 0 ? dist : STAGE_DISTANCE;
    const lo = Math.min(st.p0, Math.max(0, st.s0 - 1));
    const hi = Math.max(st.p0, Math.min(2, st.s0 + 1));
    return clamp(st.p0 - st.dy / d, lo, hi);
}

// Скорость к концу свайпа, стадий в секунду (вверх — положительная).
function swipeVelocity(st, dist) {
    const d = dist > 0 ? dist : STAGE_DISTANCE;
    if (st.samples.length === 0)
        return 0;
    const tEnd = st.samples[st.samples.length - 1].t;
    let sum = 0;
    for (const s of st.samples)
        if (tEnd - s.t <= FLICK_WINDOW_MS)
            sum += s.dy;
    return (-sum / d) / (FLICK_WINDOW_MS / 1000);
}

// Целевая стадия по окончании свайпа: s0 ± 1 при сдвиге ≥ COMMIT_SHIFT стадии или рывке, иначе s0; отмена — всегда s0.
function swipeTarget(st, cancelled, dist) {
    if (cancelled || st.dir !== 1)
        return st.s0;
    const d = dist > 0 ? dist : STAGE_DISTANCE;
    const moved = -st.dy / d;
    const v = swipeVelocity(st, d);
    let step = 0;
    if (Math.abs(v) >= FLICK_SPEED)
        step = v > 0 ? 1 : -1;
    else if (Math.abs(moved) >= COMMIT_SHIFT)
        step = moved > 0 ? 1 : -1;
    return clamp(st.s0 + step, 0, 2);
}

// --- Карусель обзора столов за горизонтальным свайпом ---
// Стол переключает сам Hyprland (gestures.workspace_swipe_distance = 300, invert), карусель лишь визуально едет за пальцами.
var WS_DISTANCE = 300;

// Смещение карусели в позициях списка столов (+1 — карточка следующего стола пришла в центр). Пальцы влево (dx < 0) — следующий.
// base — смещение на начало свайпа (карусель ещё не успокоилась после прошлого), center — номер активной позиции списка с единицы
// (индекс + 1), count — длина списка: за края списка (первый стол и «пустой следующий») карусель не уезжает.
function carouselOffset(dx, base, center, count, dist) {
    const d = dist > 0 ? dist : WS_DISTANCE;
    const lo = Math.max(-1, 1 - center);
    const hi = Math.min(1, count - center);
    return clamp((base || 0) - dx / d, Math.min(lo, 0), Math.max(hi, 0));
}

// --- Список столов карусели ---
// Карусель показывает занятые столы монитора, текущий стол (даже пустой) и один пустой — следующий после последнего занятого
// (так же ведёт себя Hyprland: пустые столы удаляет, свайп вправо за последний создаёт новый). Позиция — индекс в этом списке.
function wsList(occupied, active) {
    const set = {};
    let max = 0;
    for (const id of (occupied || [])) {
        if (id > 0) {
            set[id] = true;
            max = Math.max(max, id);
        }
    }
    if (active > 0)
        set[active] = true;
    set[max + 1] = true;
    return Object.keys(set).map(Number).sort((a, b) => a - b);
}

function listEqual(a, b) {
    if (a.length !== b.length)
        return false;
    for (let i = 0; i < a.length; i++)
        if (a[i] !== b[i])
            return false;
    return true;
}

// Позиция стола в списке: индекс; для стола вне списка — между соседями (0.5 до следующего), в пределах списка.
function wsPos(list, id) {
    const i = list.indexOf(id);
    if (i >= 0)
        return i;
    let n = 0;
    while (n < list.length && list[n] < id)
        n++;
    return clamp(n - 0.5, 0, Math.max(0, list.length - 1));
}

// Сосед стола по списку (delta = ±1): тот же стол на краю списка.
function wsStep(list, id, delta) {
    if (list.length === 0)
        return id;
    const i = clamp(Math.round(wsPos(list, id)) + delta, 0, list.length - 1);
    return list[i];
}

// Список и/или активный стол изменились (oldList/oldActive -> newList/newActive): пересчёт смещения карусели и цели доезда
// (оба — в позициях относительно активного стола). Смещение сохраняет положение карусели в числах (позиция + смещение не
// прыгает; карточки, чьи индексы сдвинулись, доезжают сами), цель — тот же стол по номеру, а не по индексу.
function carouselRebase(oldList, oldActive, newList, newActive, offset, target) {
    const oldPos = wsPos(oldList, oldActive);
    const newPos = wsPos(newList, newActive);
    const id = oldList.length > 0 ? oldList[clamp(Math.round(oldPos + (target || 0)), 0, oldList.length - 1)] : newActive;
    return { offset: oldPos + (offset || 0) - newPos, target: wsPos(newList, id) - newPos };
}

// Решение Hyprland по окончании свайпа столов (те же правила, что gestures.workspace_swipe_*: cancel_ratio 0.5, min_speed_to_force 30):
// сдвиг ≥ половины дистанции или средний шаг ≥ 30 — переключение на соседний стол, иначе отмена. Возвращает шаг карусели:
// +1 — следующий стол (пальцы влево, dx < 0, workspace_swipe_invert), -1 — предыдущий, 0 — остаёмся. Карусель едет к нему сразу,
// не дожидаясь события workspacev2 (иначе на отпускании пальцев она замирает до решения Hyprland).
var WS_CANCEL_RATIO = 0.5;
var WS_FORCE_SPEED = 30;

function carouselPredict(st, dist) {
    const d = dist > 0 ? dist : WS_DISTANCE;
    if (!st || Math.abs(st.dx) < 1)
        return 0;
    const avg = st.n > 0 ? st.ax / st.n : 0;
    if (Math.abs(st.dx) / d >= WS_CANCEL_RATIO || avg >= WS_FORCE_SPEED)
        return st.dx < 0 ? 1 : -1;
    return 0;
}
