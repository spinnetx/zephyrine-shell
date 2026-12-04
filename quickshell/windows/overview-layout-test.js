// Тестирование раскладки обзора окон (overview-layout.js):
// node quickshell/windows/overview-layout-test.js

const fs = require("fs");
const path = require("path");
const vm = require("vm");
const assert = require("assert");

const ctx = {};
const code = fs.readFileSync(path.join(__dirname, "overview-layout.js"), "utf8").replace(/^\.pragma.*$/m, "");
vm.runInNewContext(code, ctx);

const layout = ctx.layoutWindows;
const filter = ctx.filterWindows;
const EPS = 1e-6;

// Все плитки внутри области, сохраняют пропорции и не пересекаются.
function check(sizes, W, H, gap) {
    const r = layout(sizes, W, H, gap, 1);
    assert.strictEqual(r.rects.length, sizes.length);
    r.rects.forEach((q, i) => {
        assert.ok(q.x >= -EPS && q.y >= -EPS && q.x + q.w <= W + EPS && q.y + q.h <= H + EPS, "плитка " + i + " вне области");
        assert.ok(Math.abs(q.w / q.h - sizes[i].w / sizes[i].h) < 1e-6, "пропорции плитки " + i);
        assert.ok(q.w <= sizes[i].w + EPS, "плитка " + i + " не должна быть больше окна");
    });
    for (let i = 0; i < r.rects.length; i++)
        for (let j = i + 1; j < r.rects.length; j++) {
            const a = r.rects[i], b = r.rects[j];
            assert.ok(a.x + a.w <= b.x + EPS || b.x + b.w <= a.x + EPS || a.y + a.h <= b.y + EPS || b.y + b.h <= a.y + EPS,
                "плитки " + i + " и " + j + " пересекаются");
        }
    return r;
}

// 1. Пустой список и некорректная область
assert.deepStrictEqual(layout([], 800, 600, 10, 1).rects, []);
assert.deepStrictEqual(layout([{ w: 1, h: 1 }], 0, 600, 10, 1).rects, []);

// 2. Одно окно: одна колонка, окно уменьшается до области с сохранением пропорций
let r = check([{ w: 1600, h: 900 }], 800, 600, 16);
assert.strictEqual(r.cols, 1);
assert.ok(Math.abs(r.rects[0].w - 800) < EPS && Math.abs(r.rects[0].h - 450) < EPS);

// 3. Мелкое окно не увеличивается при maxScale = 1
r = layout([{ w: 200, h: 100 }], 800, 600, 10, 1);
assert.ok(Math.abs(r.rects[0].w - 200) < EPS);
r = layout([{ w: 200, h: 100 }], 800, 600, 10, 2);
assert.ok(Math.abs(r.rects[0].w - 400) < EPS);

// 4. Два широких окна на широкой области — в ряд лучше, чем в столбик, если область широкая и низкая
r = check([{ w: 800, h: 800 }, { w: 800, h: 800 }], 1600, 500, 10);
assert.strictEqual(r.cols, 2);
// ... и в столбик, если область узкая и высокая
r = check([{ w: 800, h: 800 }, { w: 800, h: 800 }], 500, 1600, 10);
assert.strictEqual(r.cols, 1);

// 5. Много окон разных размеров
check([{ w: 1200, h: 800 }, { w: 400, h: 700 }, { w: 900, h: 900 }, { w: 1920, h: 1080 }, { w: 300, h: 300 }], 1800, 1000, 20);
r = check(new Array(7).fill({ w: 1000, h: 700 }), 1800, 1000, 20);
assert.ok(r.cols >= 3 && r.cols <= 4);

// 6. Неполный последний ряд центрируется: три равных окна, 2 колонки -> третье по центру
r = layout(new Array(3).fill({ w: 100, h: 100 }), 210, 210, 10, 1);
if (r.cols === 2)
    assert.ok(Math.abs(r.rects[2].x + r.rects[2].w / 2 - 105) < EPS);

// 6a. Подпись резервируется: плитка + labelH помещаются в область
r = layout(new Array(4).fill({ w: 1000, h: 700 }), 1000, 800, 10, 1, 30);
r.rects.forEach(q => assert.ok(q.y + q.h + 30 <= 800 + EPS, "подпись не помещается"));

// 6b. maxFrac: одно развёрнутое окно — заметная карточка (не больше 65% области по каждой стороне), по центру
r = layout([{ w: 1920, h: 1080 }], 1792, 880, 24, 1, 30, 0.65);
// без ограничения s = min(1792/1920, 850/1080) = 0.787; с ним s = min(0.787, 0.65*1792/1920 = 0.6067, 0.65*880/1080 = 0.5296) = 0.5296
assert.ok(Math.abs(r.rects[0].h - 572) < 1e-6, "высота карточки " + r.rects[0].h);
assert.ok(Math.abs(r.rects[0].w - 572 * 16 / 9) < 1e-6, "ширина карточки " + r.rects[0].w);
assert.ok(Math.abs(r.rects[0].x - (1792 - 572 * 16 / 9) / 2) < 1e-6 && Math.abs(r.rects[0].y - (880 - 30 - 572) / 2) < 1e-6);
// без maxFrac (или при 0 / 1) раскладка прежняя
assert.ok(Math.abs(layout([{ w: 1920, h: 1080 }], 1792, 880, 24, 1, 30).rects[0].h - 850) < 1e-6);
assert.ok(Math.abs(layout([{ w: 1920, h: 1080 }], 1792, 880, 24, 1, 30, 0).rects[0].h - 850) < 1e-6);
// мелкое окно ограничение не трогает; много окон — ячейки и так меньше предела
assert.ok(Math.abs(layout([{ w: 200, h: 100 }], 1792, 880, 24, 1, 30, 0.65).rects[0].w - 200) < EPS);
const many = new Array(9).fill({ w: 1920, h: 1080 });
assert.deepStrictEqual(layout(many, 1792, 880, 24, 1, 30, 0.65).rects, layout(many, 1792, 880, 24, 1, 30).rects);

// 7. Нулевые размеры не ломают раскладку
r = layout([{ w: 0, h: 0 }, { w: 500, h: 300 }], 800, 600, 10, 1);
assert.strictEqual(r.rects.length, 2);
assert.ok(r.rects.every(q => isFinite(q.x) && isFinite(q.w) && q.w > 0));

// 8. Фильтр по заголовку и классу без учёта регистра
const list = [
    { title: "Document — Zed", "class": "dev.zed.Zed" },
    { title: "~ : fish", "class": "kitty" },
    { title: "Inbox", "class": "thunderbird" }
];
assert.strictEqual(filter(list, "").length, 3);
assert.strictEqual(filter(list, "ZED").length, 1);
assert.strictEqual(filter(list, "kit")[0].title, "~ : fish");
assert.strictEqual(filter(list, "inbox")[0]["class"], "thunderbird");
assert.strictEqual(filter(list, "нет такого").length, 0);

// 8a. Порядок «все столы»: по номеру стола, внутри стола — исходный (MRU); исходный список не меняется
const mixed = [{ id: "a", workspaceId: 2 }, { id: "b", workspaceId: 1 }, { id: "c", workspaceId: 2 }, { id: "d", workspaceId: 1 }];
assert.deepStrictEqual(ctx.sortByWorkspace(mixed).map(w => w.id), ["b", "d", "a", "c"]);
assert.deepStrictEqual(mixed.map(w => w.id), ["a", "b", "c", "d"]);

// 9. Интерполяция стадий: 0 — реальное место, 1 — сетка, 2 — карточка; между ними линейно, без скачков
const R = { x: 0, y: 0, w: 100, h: 50 }, G = { x: 200, y: 100, w: 50, h: 25 }, C = { x: 400, y: 300, w: 20, h: 10 };
assert.deepStrictEqual(ctx.stageRect(R, G, C, 0), R);
assert.deepStrictEqual(ctx.stageRect(R, G, C, 1), G);
assert.deepStrictEqual(ctx.stageRect(R, G, C, 2), C);
assert.deepStrictEqual(ctx.stageRect(R, G, C, 0.5), { x: 100, y: 50, w: 75, h: 37.5 });
assert.deepStrictEqual(ctx.stageRect(R, G, C, 1.5), { x: 300, y: 200, w: 35, h: 17.5 });
assert.deepStrictEqual(ctx.stageRect(R, G, C, -1), R);
assert.deepStrictEqual(ctx.stageRect(R, G, C, 5), C);

// 10. Карусель: непрерывность смещения, масштаба и прозрачности
assert.strictEqual(ctx.cardOffset(0, 800, 0.85, 28), 0);
assert.ok(Math.abs(ctx.cardOffset(1, 800, 0.85, 28) - (400 + 28 + 340)) < EPS);
assert.ok(Math.abs(ctx.cardOffset(-1, 800, 0.85, 28) + (400 + 28 + 340)) < EPS);
assert.ok(Math.abs(ctx.cardOffset(1.0001, 800, 0.85, 28) - ctx.cardOffset(0.9999, 800, 0.85, 28)) < 0.5);
assert.strictEqual(ctx.cardScale(0, 0.85), 1);
assert.ok(Math.abs(ctx.cardScale(3, 0.85) - 0.85) < EPS);
assert.strictEqual(ctx.cardOpacity(0), 1);
assert.strictEqual(ctx.cardOpacity(1), 0.5);
assert.strictEqual(ctx.cardOpacity(2), 0);
assert.strictEqual(ctx.cardOpacity(-3), 0);

console.log("overview-layout: OK");
