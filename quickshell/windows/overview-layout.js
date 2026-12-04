.pragma library

// Раскладка плиток окон для обзора (Exposé): подбор числа колонок и прямоугольников.
// sizes — [{w, h}] размеры окон; width/height — доступная область; gap — зазор между плитками;
// maxScale — во сколько раз можно увеличить мелкое окно (1 — не увеличивать); labelH — высота подписи под каждой плиткой
// (резервируется в ячейке, на размер самой плитки не влияет); maxFrac (необязательный, 0..1) — предельная доля области по ширине
// и по высоте для одной плитки: одно развёрнутое окно становится заметной карточкой по центру, а не копией настоящего окна.
// Возвращает { cols, rows, rects: [{x, y, w, h}] } в порядке sizes. Пропорции каждого окна сохраняются,
// число колонок выбирается так, чтобы суммарная видимая площадь плиток была наибольшей.
// Неполный последний ряд центрируется по горизонтали.

function layoutWindows(sizes, width, height, gap, maxScale, labelH, maxFrac) {
    const n = Array.isArray(sizes) ? sizes.length : 0;
    if (n === 0 || !(width > 0) || !(height > 0))
        return { cols: 0, rows: 0, rects: [] };
    const g = gap > 0 ? gap : 0;
    const cap = maxScale > 0 ? maxScale : 1;
    const lh = labelH > 0 ? labelH : 0;
    const fr = (maxFrac > 0 && maxFrac < 1) ? maxFrac : 0;
    // Нулевые/некорректные размеры заменяем квадратом, чтобы не делить на ноль.
    const ws = sizes.map(s => (s && s.w > 0) ? s.w : 100);
    const hs = sizes.map(s => (s && s.h > 0) ? s.h : 100);

    let best = null;
    for (let cols = 1; cols <= n; cols++) {
        const rows = Math.ceil(n / cols);
        const cw = (width - g * (cols - 1)) / cols;
        const ch = (height - g * (rows - 1)) / rows;
        if (cw <= 0 || ch - lh <= 0)
            continue;
        let area = 0;
        const sc = [];
        for (let i = 0; i < n; i++) {
            let s = Math.min(cw / ws[i], (ch - lh) / hs[i], cap);
            if (fr > 0)
                s = Math.min(s, fr * width / ws[i], fr * height / hs[i]);
            sc.push(s);
            area += ws[i] * s * hs[i] * s;
        }
        if (best === null || area > best.area + 1e-6)
            best = { cols: cols, rows: rows, cw: cw, ch: ch, sc: sc, area: area };
    }
    if (best === null)
        return { cols: 0, rows: 0, rects: [] };

    const rects = [];
    const totalH = best.rows * best.ch + g * (best.rows - 1);
    const offY = (height - totalH) / 2;
    for (let i = 0; i < n; i++) {
        const r = Math.floor(i / best.cols);
        const c = i % best.cols;
        const inRow = r === best.rows - 1 ? n - r * best.cols : best.cols;
        const rowW = inRow * best.cw + g * (inRow - 1);
        const offX = (width - rowW) / 2;
        const w = ws[i] * best.sc[i];
        const h = hs[i] * best.sc[i];
        rects.push({
            x: offX + c * (best.cw + g) + (best.cw - w) / 2,
            y: offY + r * (best.ch + g) + (best.ch - lh - h) / 2,
            w: w,
            h: h
        });
    }
    return { cols: best.cols, rows: best.rows, rects: rects };
}

// Фильтр окон по подстроке (заголовок или класс, без учёта регистра); пустой запрос — все.
function filterWindows(list, query) {
    const q = String(query || "").trim().toLowerCase();
    if (q === "")
        return list.slice();
    return list.filter(w => String(w.title || "").toLowerCase().indexOf(q) >= 0
        || String(w["class"] || "").toLowerCase().indexOf(q) >= 0
        || String(w.initialClass || "").toLowerCase().indexOf(q) >= 0);
}

// Порядок окон для режима «все столы»: по номеру стола, внутри стола — как пришли (MRU). Исходный список не меняется.
function sortByWorkspace(list) {
    return list.map((w, i) => ({ w: w, i: i }))
        .sort((a, b) => (a.w.workspaceId - b.w.workspaceId) || (a.i - b.i))
        .map(x => x.w);
}

// --- Анимация переходов обзора (стадии: 0 — реальные места окон, 1 — сетка Exposé, 2 — карточка стола) ---

function lerp(a, b, t) {
    return a + (b - a) * t;
}

// Линейная интерполяция прямоугольников {x, y, w, h}.
function lerpRect(a, b, t) {
    return { x: lerp(a.x, b.x, t), y: lerp(a.y, b.y, t), w: lerp(a.w, b.w, t), h: lerp(a.h, b.h, t) };
}

// Прямоугольник плитки при прогрессе p (0..2): 0..1 — между реальным местом и сеткой, 1..2 — между сеткой и карточкой стола.
function stageRect(real, grid, card, p) {
    const q = Math.max(0, Math.min(2, p));
    return q <= 1 ? lerpRect(real, grid, q) : lerpRect(grid, card, q - 1);
}

// Карусель столов. d — смещение стола от центра карусели (вещественное, во время прокрутки дробное).
// Центральная карточка — масштаб 1, соседняя (|d| = 1) — side, дальше карточки идут встык с зазором gap.
function cardOffset(d, cardW, side, gap) {
    const a = Math.abs(d);
    const sgn = d < 0 ? -1 : 1;
    const first = cardW / 2 + gap + cardW * side / 2;
    return sgn * (a <= 1 ? a * first : first + (a - 1) * (cardW * side + gap));
}

function cardScale(d, side) {
    return lerp(1, side, Math.min(1, Math.abs(d)));
}

// Прозрачность карточки: центр 1, сосед 0.5, дальше гаснет до 0 на |d| = 2.
function cardOpacity(d) {
    const a = Math.abs(d);
    return a <= 1 ? lerp(1, 0.5, a) : Math.max(0, 0.5 * (2 - a));
}
