// Тестирование разбора жестов тачпада (gesture-parse.js):
// node quickshell/services/gesture-parse-test.js

const fs = require("fs");
const path = require("path");
const vm = require("vm");
const assert = require("assert");

const ctx = {};
const code = fs.readFileSync(path.join(__dirname, "gesture-parse.js"), "utf8").replace(/^\.pragma.*$/m, "");
vm.runInNewContext(code, ctx);

const parse = ctx.parseLine;
const near = (a, b, m) => assert.ok(Math.abs(a - b) < 1e-9, (m || "") + " " + a + " != " + b);

// 1. Строки libinput 1.32: BEGIN / UPDATE (с unaccelerated) / END
let e = parse(" event0   GESTURE_SWIPE_BEGIN     +1.234s\t3");
assert.strictEqual(e.kind, "begin");
assert.strictEqual(e.fingers, 3);
assert.strictEqual(e.device, "event0");
near(e.t, 1234);

e = parse(" event0   GESTURE_SWIPE_UPDATE    +1.240s\t3  0.52/-4.10 ( 0.40/-3.20 unaccelerated)");
assert.strictEqual(e.kind, "update");
assert.strictEqual(e.fingers, 3);
near(e.dx, 0.40, "unaccelerated dx");
near(e.dy, -3.20, "unaccelerated dy");

e = parse(" event0   GESTURE_SWIPE_END       +1.500s\t3");
assert.strictEqual(e.kind, "end");
assert.strictEqual(e.cancelled, false);
e = parse(" event0   GESTURE_SWIPE_END       +1.500s\t3 cancelled");
assert.strictEqual(e.cancelled, true);

// 1a. Реальный вывод libinput 1.32 (Apple SPI Trackpad): счётчик повторов между типом и временем
e = parse(" event0   GESTURE_SWIPE_UPDATE      2  +3.772s\t3 -0.07/-8.36 (-0.07/-8.36 unaccelerated)");
assert.strictEqual(e.kind, "update");
near(e.t, 3772);
near(e.dx, -0.07);
near(e.dy, -8.36);
e = parse(" event0   GESTURE_SWIPE_UPDATE      3  +3.780s\t3  0.29/-11.76 ( 0.29/-11.69 unaccelerated)");
near(e.dy, -11.69, "unaccelerated dy со счётчиком");

// 2. Устойчивость: табы вместо пробелов, нет unaccelerated, пробелы после слэша, несколько устройств, префикс «-»
e = parse("\tevent3\tGESTURE_SWIPE_UPDATE\t+12.005s\t3\t 10.00/ -2.50");
assert.strictEqual(e.kind, "update");
near(e.dx, 10);
near(e.dy, -2.5);
assert.strictEqual(e.device, "event3");
near(e.t, 12005);
e = parse("-event0   GESTURE_SWIPE_UPDATE    +100.001s  4  -0.5/ 6.25 (-0.4/ 5.00 unaccelerated)");
assert.strictEqual(e.fingers, 4);
near(e.dx, -0.4);
near(e.dy, 5);

// 3. Маркеры, добавление устройства, мусор
assert.strictEqual(parse("ZP_NO_ACCESS").kind, "noaccess");
assert.strictEqual(parse("  ZP_NO_ACCESS  ").kind, "noaccess");
e = parse("-event0   DEVICE_ADDED            Apple MTP trackpad                seat0 default group1  cap:pg  size 139x106mm tap");
assert.strictEqual(e.kind, "added");
assert.strictEqual(e.device, "event0");
for (const bad of ["", "   ", "libinput version: 1.32.0", " event0   POINTER_MOTION       +1.2s\t 0.1/ 0.2",
    " event0   GESTURE_PINCH_BEGIN     +1.234s\t2", " event0   GESTURE_SWIPE_UPDATE    +1.240s\t3  garbage", null, undefined])
    assert.strictEqual(parse(bad), null, String(bad));

// 4. Свайп: направление, прогресс, цель. Вспомогательная подача: n шагов по (dx, dy) с интервалом dtMs
function swipe(s0, p0, steps, dx, dy, dtMs, t0) {
    const st = ctx.swipeStart(s0, p0);
    let t = t0 || 1000;
    for (let i = 0; i < steps; i++) {
        t += dtMs;
        ctx.swipeFeed(st, dx, dy, t);
    }
    return st;
}

// 4a. Направление не выбрано, пока смещение мало; потом вертикальное; горизонтальное игнорируется
let st = swipe(0, 0, 2, 1, -3, 10);
assert.strictEqual(st.dir, 0);
st = swipe(0, 0, 10, 1, -3, 10);
assert.strictEqual(st.dir, 1);
st = swipe(0, 0, 10, 5, 1, 10);
assert.strictEqual(st.dir, -1);
st = swipe(0, 0, 10, 3, -3, 10);   // диагональ: ни одна ось не перевешивает в 1.2 раза
assert.strictEqual(st.dir, 0);

// 4b. Пальцы вверх (dy < 0) ведут прогресс к большим стадиям; вниз — к меньшим
st = swipe(0, 0, 10, 0, -15, 10);   // dy = -150 -> 0.5 стадии
near(ctx.swipeProgress(st, 300), 0.5);
st = swipe(1, 1, 10, 0, 15, 10);    // dy = +150 -> 1 - 0.5
near(ctx.swipeProgress(st, 300), 0.5);
st = swipe(1, 1, 10, 0, -15, 10);
near(ctx.swipeProgress(st, 300), 1.5);

// 4c. Один свайп не уходит дальше s0 ± 1, и не выходит за 0..2
st = swipe(0, 0, 100, 0, -30, 10);  // dy = -3000
near(ctx.swipeProgress(st, 300), 1);
st = swipe(1, 1, 100, 0, -30, 10);
near(ctx.swipeProgress(st, 300), 2);
st = swipe(2, 2, 100, 0, -30, 10);
near(ctx.swipeProgress(st, 300), 2);
st = swipe(2, 2, 100, 0, 30, 10);
near(ctx.swipeProgress(st, 300), 1);
st = swipe(0, 0, 100, 0, 30, 10);
near(ctx.swipeProgress(st, 300), 0);
// обзор ещё едет (p0 между стадиями): прогресс стартует с p0 без скачка
st = ctx.swipeStart(1, 0.6);
near(ctx.swipeProgress(st, 300), 0.6);

// 4d. Цель: сдвиг ≥ 0.25 стадии — шаг; меньше и медленно — возврат; отмена — возврат; горизонтальный — возврат
st = swipe(0, 0, 10, 0, -9, 100);   // dy = -90 = 0.3 стадии, медленно (скорость 0.3 ст/с)
assert.strictEqual(ctx.swipeTarget(st, false, 300), 1);
st = swipe(1, 1, 10, 0, -6, 100);   // 0.2 стадии, медленно
assert.strictEqual(ctx.swipeTarget(st, false, 300), 1);
st = swipe(1, 1, 10, 0, -9, 100);
assert.strictEqual(ctx.swipeTarget(st, false, 300), 2);
st = swipe(1, 1, 10, 0, 9, 100);
assert.strictEqual(ctx.swipeTarget(st, false, 300), 0);
st = swipe(1, 1, 10, 0, -30, 100);
assert.strictEqual(ctx.swipeTarget(st, true, 300), 1, "отмена");
st = swipe(1, 1, 10, 5, 0, 10);
assert.strictEqual(ctx.swipeTarget(st, false, 300), 1, "горизонтальный свайп игнорируется");

// 4e. Один длинный свайп не уходит дальше s0 ± 1
st = swipe(0, 0, 100, 0, -30, 10);
assert.strictEqual(ctx.swipeTarget(st, false, 300), 1);
st = swipe(2, 2, 100, 0, -30, 10);
assert.strictEqual(ctx.swipeTarget(st, false, 300), 2);
st = swipe(2, 2, 100, 0, 30, 10);
assert.strictEqual(ctx.swipeTarget(st, false, 300), 1);
st = swipe(0, 0, 100, 0, 30, 10);
assert.strictEqual(ctx.swipeTarget(st, false, 300), 0);

// 4f. Рывок: короткий (0.15 стадии = 45 единиц), но быстрый (за 50 мс) — шаг; рывок против сдвига — по направлению рывка
st = swipe(0, 0, 5, 0, -9, 10);     // 45 единиц за 50 мс = 3 ст/с
assert.ok(ctx.swipeVelocity(st, 300) > 1.2);
assert.strictEqual(ctx.swipeTarget(st, false, 300), 1);
st = swipe(1, 1, 30, 0, -4, 20);    // медленно вверх (120 за 0.6 с), в конце рывок вниз
for (let i = 1; i <= 5; i++)
    ctx.swipeFeed(st, 0, 12, 1000 + 30 * 20 + i * 10);   // +60 единиц за 50 мс
assert.ok(ctx.swipeVelocity(st, 300) < -1.2);
assert.strictEqual(ctx.swipeTarget(st, false, 300), 0);

// 5. Карусель столов: знак, клампы, компенсация смены стола
near(ctx.carouselOffset(-150, 0, 3, 5), 0.5, "влево — следующий стол");
near(ctx.carouselOffset(150, 0, 3, 5), -0.5, "вправо — предыдущий");
near(ctx.carouselOffset(-900, 0, 3, 5), 1, "кламп +1");
near(ctx.carouselOffset(900, 0, 3, 5), -1, "кламп -1");
near(ctx.carouselOffset(300, 0, 1, 5), 0, "левее стола 1 не уезжает");
near(ctx.carouselOffset(-300, 0, 5, 5), 0, "правее последнего не уезжает");
near(ctx.carouselOffset(-30, 0.5, 3, 5), 0.6, "от базы");
near(ctx.carouselOffset(-600, 0, 3, 5, 600), 1, "своя дистанция");
assert.strictEqual(ctx.carouselPredict({ dx: -160, ax: 160, n: 20 }), 1, "больше половины влево — следующий");
assert.strictEqual(ctx.carouselPredict({ dx: 160, ax: 160, n: 20 }), -1, "больше половины вправо — предыдущий");
assert.strictEqual(ctx.carouselPredict({ dx: -100, ax: 100, n: 20 }), 0, "меньше половины и медленно — отмена");
assert.strictEqual(ctx.carouselPredict({ dx: -100, ax: 100, n: 3 }), 1, "рывок (средний шаг ≥ 30)");
assert.strictEqual(ctx.carouselPredict(null), 0);

// 4. Список столов карусели: занятые + текущий + один пустой после последнего занятого
const eq = (a, b, m) => assert.deepStrictEqual(a, b, m);
eq(ctx.wsList([1, 2, 3, 4, 5], 4), [1, 2, 3, 4, 5, 6], "занятые + пустой следующий");
eq(ctx.wsList([1, 3], 2), [1, 2, 3, 4], "текущий пустой между занятыми");
eq(ctx.wsList([1, 3, 3, 1], 3), [1, 3, 4], "дубли схлопываются");
eq(ctx.wsList([1, 2], 3), [1, 2, 3], "текущий — он же пустой следующий");
eq(ctx.wsList([2], 1), [1, 2, 3], "текущий слева от занятых");
eq(ctx.wsList([], 1), [1], "ничего не занято: только текущий");
eq(ctx.wsList([1, 2], 7), [1, 2, 3, 7], "текущий дальше следующего пустого");
eq(ctx.wsList([-1, 0, 2], 2), [2, 3], "особые столы не считаются");
assert.ok(ctx.listEqual([1, 2], [1, 2]) && !ctx.listEqual([1, 2], [1, 3]) && !ctx.listEqual([1], [1, 2]));
assert.strictEqual(ctx.wsPos([1, 3, 4], 3), 1);
assert.strictEqual(ctx.wsPos([1, 3, 4], 2), 0.5, "вне списка — между соседями");
assert.strictEqual(ctx.wsPos([1, 3, 4], 9), 2, "за краем — крайняя позиция");
assert.strictEqual(ctx.wsStep([1, 3, 4], 3, 1), 4);
assert.strictEqual(ctx.wsStep([1, 3, 4], 3, -1), 1, "сосед по списку, а не по номеру");
assert.strictEqual(ctx.wsStep([1, 3, 4], 4, 1), 4, "край списка");
assert.strictEqual(ctx.wsStep([1, 3, 4], 1, -1), 1);
// Смещение по индексу списка: в списке [1,3,4] стол 3 — позиция 1 (center = 2)
near(ctx.carouselOffset(-150, 0, 2, 3), 0.5, "по индексу списка");
near(ctx.carouselOffset(-600, 0, 3, 3), 0, "правее «пустого следующего» не уезжает");
near(ctx.carouselOffset(300, 0, 1, 3), 0, "левее первого не уезжает");
// Пересчёт при смене активного стола и списка
let r = ctx.carouselRebase([1, 2, 3, 4], 2, [1, 2, 3, 4], 3, 0.8, 1);
near(r.offset, -0.2, "тот же список: смещение уменьшается на шаг");
near(r.target, 0, "цель — стол 3, он стал центром");
// Пустой стол 2 исчез, пока карусель ехала к столу 3: картинка не прыгает, цель — тот же стол 3
r = ctx.carouselRebase([1, 2, 3, 4], 2, [1, 3, 4], 3, 0.6, 1);
near(r.offset, 1 + 0.6 - 1, "позиция + смещение сохраняется");
near(r.target, 0, "цель — стол 3");
// Список изменился без смены активного стола (слева закрыли окно, стол ушёл из списка): цель остаётся тем же столом
r = ctx.carouselRebase([1, 2, 3, 4], 3, [1, 3, 4], 3, 0.4, 1);
near(r.offset, 2 + 0.4 - 1, "позиция не прыгает");
near(r.target, 1, "цель — стол 4, он по-прежнему следующий");
r = ctx.carouselRebase([1, 2, 3], 2, [1, 2, 3], 2, -0.3, 0);
near(r.offset, -0.3);
near(r.target, 0);

console.log("gesture-parse: OK");
