import os
import re
import subprocess
import tempfile
import unittest

from tests.test_barlayout import NEEDS_NODE
from tests.test_hypr import REAL_ROOT
from zsettings import binds
from tests.test_barlayout import schema
from zsettings import model

QS_DIR = os.path.join(REAL_ROOT, "quickshell")


def read(*parts):
    with open(os.path.join(REAL_ROOT, *parts), encoding="utf-8") as f:
        return f.read()


class WindowNavTests(unittest.TestCase):
    def test_files_exist(self):
        for rel in ("services/WindowNav.qml", "windows/AltTabWindow.qml", "windows/Overview.qml",
                    "windows/WindowPreview.qml", "windows/overview-layout.js",
                    "windows/overview-layout-test.js", "services/TouchpadGestures.qml",
                    "services/gesture-parse.js", "services/gesture-parse-test.js",
                    "scripts/touchpad-gestures.sh", "settings/parts/OverviewCard.qml"):
            self.assertTrue(os.path.isfile(os.path.join(QS_DIR, rel)), rel)
        qmldir = read("quickshell", "services", "qmldir")
        self.assertIn("singleton WindowNav WindowNav.qml", qmldir)
        self.assertIn("singleton TouchpadGestures TouchpadGestures.qml", qmldir)
        self.assertIn("OverviewCard OverviewCard.qml", read("quickshell", "settings", "parts", "qmldir"))
        for rel in ("windows/AppOverview.qml", "windows/WorkspaceOverview.qml"):
            self.assertFalse(os.path.exists(os.path.join(QS_DIR, rel)), rel)

    def test_ipc_handler(self):
        src = read("quickshell", "services", "WindowNav.qml")
        self.assertIn('target: "windowNav"', src)
        for fn in ("nextWindow", "prevWindow", "commitAltTab", "cancelAltTab",
                   "toggleAppOverview", "toggleWorkspaceOverview", "closeAll", "gestureUp", "gestureDown"):
            self.assertRegex(src, r"function %s\(\): void" % fn)
        self.assertIn('hl.dsp.submap("reset")', src)

    def test_shell_wiring(self):
        src = read("quickshell", "shell.qml")
        self.assertIn("AltTabWindow {}", src)
        self.assertIn("active: WindowNav.overviewShown", src)
        self.assertEqual(src.count("Overview {}"), 1)
        self.assertNotIn("AppOverview", src)
        self.assertNotIn("WorkspaceOverview", src)

    def test_overview_stages(self):
        nav = read("quickshell", "services", "WindowNav.qml")
        for ident in ("property int overviewStage", "property bool overviewShown", "property bool overviewAnimating",
                      "readonly property bool appOverviewActive: overviewStage === 1",
                      "readonly property bool workspaceOverviewActive: overviewStage === 2",
                      "function overviewTransitionDone()"):
            self.assertIn(ident, nav)
        self.assertRegex(nav, r"toggleAppOverview\(\) \{\s*setOverviewStage\(targetStage\(\) === 1 \? 0 : 1\)")
        self.assertRegex(nav, r"toggleWorkspaceOverview\(\) \{\s*setOverviewStage\(targetStage\(\) === 2 \? 0 : 2\)")
        ov = read("quickshell", "windows", "Overview.qml")
        # одно вещественное progress 0..2, три набора прямоугольников и Behavior
        self.assertIn("property real progress", ov)
        self.assertIn("Behavior on progress", ov)
        for fn in ("realRect", "gridRect", "cardRect"):
            self.assertIn("function %s(" % fn, ov)
        self.assertIn("Layout.stageRect(", ov)
        self.assertIn("WindowNav.overviewTransitionDone()", ov)
        self.assertIn("keyboardFocus: win.target > 0 ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None", ov)

    def test_gesture_cooldown(self):
        nav = read("quickshell", "services", "WindowNav.qml")
        self.assertIn("gestureCooldownMs: 350", nav)
        ready = nav[nav.index("function gestureReady()"):]
        ready = ready[:ready.index("function gestureUp()")]
        self.assertIn("overviewAnimating", ready)
        self.assertIn("_gestureAt", ready)
        for fn in ("gestureUp", "gestureDown"):
            body = nav[nav.index("function %s()" % fn):]
            body = body[:body.index("\n    }\n")]
            self.assertIn("gestureReady()", body)
            self.assertIn("_gestureAt = Date.now()", body)
        # клавиатурные переключатели кулдауну не подчиняются
        for fn in ("toggleAppOverview", "toggleWorkspaceOverview"):
            body = nav[nav.index("function %s()" % fn):]
            body = body[:body.index("\n    }\n")]
            self.assertNotIn("gestureReady", body)

    def test_hyprland_binds(self):
        lua = read(".config", "hypr", "hyprland.lua")
        self.assertIn('pcall(hl.define_submap, "zp_alttab"', lua)
        body = lua[lua.index('"zp_alttab", function()'):]
        body = body[:body.index("end)")]
        self.assertIn("release = true", body)
        # сброс submap делает сама команда, не Quickshell
        self.assertRegex(body, r'ALT \+ Alt_L", hl\.dsp\.exec_cmd\(resetSubmap \.\. qsIpc \.\. "windowNav commitAltTab"\)')
        self.assertIn("windowNav cancelAltTab", body)
        self.assertIn('hl.dsp.submap(\\"reset\\")', lua)
        for ident in ("zp:alttab ·", "zp:alttab-prev ·", "zp:expose ·", "zp:wsoverview ·"):
            self.assertIn(ident, lua)

    def test_alttab_catches_alt_release(self):
        # release-бинд в submap не срабатывает (Alt нажат до входа в submap) — отпускание Alt ловит сам оверлей
        src = read("quickshell", "windows", "AltTabWindow.qml")
        self.assertIn("keyboardFocus: open ? WlrKeyboardFocus.Exclusive", src)
        self.assertIn("Keys.onReleased", src)
        self.assertIn("Qt.Key_Alt", src)
        self.assertIn("WindowNav.commitAltTab()", src)

    def test_touchpad_gestures(self):
        lua = read(".config", "hypr", "hyprland.lua")
        for direction, fn in (("up", "gestureUp"), ("down", "gestureDown")):
            self.assertRegex(lua, r'fingers\s*=\s*3,\s*direction\s*=\s*"%s",\s*action\s*=\s*function\(\) '
                                  r'hl\.exec_cmd\(qsIpc \.\. "windowNav %s"\) end' % (direction, fn))

    def test_live_gestures_wiring(self):
        nav = read("quickshell", "services", "WindowNav.qml")
        # живой свайп: прогресс из libinput, IPC-жесты Hyprland при live игнорируются, а без live работают как раньше
        for ident in ("property bool gestureActive", "property real gestureProgress", "signal gestureDone()",
                      "function swipeEnd(", "target: TouchpadGestures", "function feedGesture(line: string): void"):
            self.assertIn(ident, nav)
        for fn in ("gestureUp", "gestureDown"):
            body = nav[nav.index("function %s()" % fn):]
            body = body[:body.index("\n    }\n")]
            self.assertIn("TouchpadGestures.live", body)
        # стадию выставляем до сброса gestureActive: окно обзора доезжает без скачка
        end = nav[nav.index("function swipeEnd("):]
        end = end[:end.index("\n    }\n")]
        self.assertLess(end.index("overviewStage = tgt"), end.index("gestureActive = false"))
        ov = read("quickshell", "windows", "Overview.qml")
        self.assertIn("enabled: !win.fading && !WindowNav.gestureActive", ov)
        self.assertIn("WindowNav.gestureProgress", ov)
        self.assertIn("function onGestureDone()", ov)
        tg = read("quickshell", "services", "TouchpadGestures.qml")
        for ident in ("gesture-parse.js", "touchpad-gestures.sh", "SplitParser", "readonly property bool live",
                      "noAccess", "Math.pow(2"):
            self.assertIn(ident, tg)
        # бинды Hyprland остаются запасным путём
        self.assertIn("windowNav gestureUp", read(".config", "hypr", "hyprland.lua"))

    def test_follow_active_workspace(self):
        nav = read("quickshell", "services", "WindowNav.qml")
        self.assertIn('case "workspacev2":', nav)
        self.assertIn("function followWorkspace(", nav)
        ov = read("quickshell", "windows", "Overview.qml")
        # центр карусели — активный стол, стрелки/колесо переключают реальный стол
        self.assertRegex(ov, r"readonly property int centerId: .*WindowNav\.activeWorkspaceId")
        shift = ov[ov.index("function shift("):]
        shift = shift[:shift.index("\n    }\n")]
        self.assertIn("WindowNav.switchWorkspace(id)", shift)

    def test_carousel_follows_horizontal_swipe(self):
        nav = read("quickshell", "services", "WindowNav.qml")
        gp = read("quickshell", "services", "gesture-parse.js")
        ov = read("quickshell", "windows", "Overview.qml")
        for ident in ("property bool gestureCarousel", "property real gestureCarouselOffset", "carouselWaitMs: 350",
                      "GP.carouselOffset(", "GP.carouselRebase(", "carouselAnim",
                      "GP.carouselPredict(sw)", "_carouselTarget"):
            self.assertIn(ident, nav)
        for fn in ("function carouselOffset(", "function carouselRebase(", "function carouselPredict(",
                   "function wsList(", "function wsPos(", "function wsStep("):
            self.assertIn(fn, gp)
        # только стадия 2 с открытым обзором; стол сам не переключаем
        upd = nav[nav.index("function carouselUpdate()"):]
        upd = upd[:upd.index("function carouselEnd(")]
        self.assertIn("targetStage() !== 2", upd)
        self.assertNotIn("switchWorkspace", nav[nav.index("function carouselUpdate()"):nav.index("function swipeEnd(")])
        # смена стола по workspacev2 и смена списка столов пересчитывают смещение (refreshList -> carouselRebase), без скачка
        fw = nav[nav.index("function followWorkspace("):]
        fw = fw[:fw.index("\n    }\n")]
        self.assertIn("activeWorkspaceId = id", fw)
        self.assertIn("onActiveWorkspaceIdChanged: refreshList()", nav)
        rl = nav[nav.index("function refreshList()"):]
        rl = rl[:rl.index("\n    }\n")]
        self.assertIn("GP.carouselRebase(", rl)
        self.assertIn("carouselGo(", rl)
        # окно обзора: прямое следование без Behavior, позиция — индекс в списке столов
        self.assertIn("WindowNav.gestureCarousel ? WindowNav.activeIdx + WindowNav.gestureCarouselOffset", ov)
        self.assertIn("enabled: !WindowNav.gestureCarousel", ov)

    def test_overview_tiles_independent_of_active_workspace(self):
        ov = read("quickshell", "windows", "Overview.qml")
        # модель плиток — стабильный список адресов, не зависящий от активного стола и порядка MRU
        self.assertIn("model: win.tileAddrs", ov)
        self.assertNotIn("model: win.stageWindows", ov)
        sync = ov[ov.index("function syncTiles()"):]
        sync = sync[:sync.index("\n    }\n")]
        self.assertNotIn("activeWs", sync)
        self.assertIn(".sort()", sync)
        # окна рисуют только общие плитки: карточки столов превью не создают
        card = ov[ov.index("// Карточки столов"):ov.index("// Плитки окон: одни и те же")]
        self.assertNotIn("WindowPreview", card)
        self.assertIn("readonly property bool other:", ov)

    def test_carousel_lists_occupied_workspaces_only(self):
        nav = read("quickshell", "services", "WindowNav.qml")
        ov = read("quickshell", "windows", "Overview.qml")
        # список столов (занятые + текущий + один пустой) считает WindowNav, карусель живёт по индексу в нём
        self.assertIn("property var wsList", nav)
        self.assertIn("GP.wsList(", nav)
        self.assertNotIn("Config.workspaceCount", nav)
        self.assertNotIn("workspaceCount", ov)
        self.assertIn("GP.wsStep(win.wsList, win.wantWs, delta)", ov)
        # карточки: стабильный Repeater по номерам, позиция (slot) анимируется; номера на карточках не рисуются
        card = ov[ov.index("// Карточки столов"):ov.index("// Плитки окон: одни и те же")]
        self.assertIn("id: cardRep", card)
        self.assertIn("Behavior on slot", card)
        self.assertNotIn("text: card.wsId", card)
        self.assertNotIn("WindowPreview", card)
        # обои и копия панели на карточке (один экземпляр BarContent, копии через ShaderEffectSource)
        self.assertIn("wallpaper-desktop", card)
        self.assertIn("ShaderEffectSource", card)
        self.assertIn("BarContent {", ov)
        self.assertEqual(ov.count("BarContent {"), 1)
        # плитки окон по-прежнему не зависят от списка столов
        sync = ov[ov.index("function syncTiles()"):]
        sync = sync[:sync.index("\n    }\n")]
        self.assertNotIn("wsList", sync)
        # полоса миниатюр: только стадия 2, клик переключает стол
        strip = ov[ov.index("// Полоса миниатюр"):ov.index("// Панель для карточек")]
        self.assertIn("opacity: win.s2", strip)
        self.assertIn("win.goTo(th.wsId)", strip)
        self.assertNotIn("ScreencopyView", strip)
        goto = ov[ov.index("function goTo("):]
        goto = goto[:goto.index("\n    }\n")]
        self.assertIn("WindowNav.switchWorkspace(id)", goto)

    def test_bar_content_shared_with_bar_window(self):
        bar = read("quickshell", "Bar.qml")
        content = read("quickshell", "BarContent.qml")
        self.assertIn("BarContent {", bar)
        self.assertNotIn("readonly property var registry", bar)
        self.assertIn("readonly property var registry", content)
        self.assertNotIn("PanelWindow", content)
        self.assertIn("BarContent BarContent.qml", read("quickshell", "qmldir"))

    def test_overview_windows_option(self):
        s = schema()
        self.assertEqual(s.default("overview.windows"), "workspace")
        self.assertEqual(s.validate("overview.windows", "all"), "all")
        self.assertEqual(s.validate("overview.windows", "workspace"), "workspace")
        for bad in ("current", "", None, True, 1):
            with self.assertRaises(model.ValidationError):
                s.validate("overview.windows", bad)
        prefs = read("quickshell", "Prefs.qml")
        self.assertIn('"overview.windows"', prefs)
        self.assertIn('overviewWindowsModes: ["workspace", "all"]', prefs)
        self.assertIn("readonly property string overviewWindows: Prefs.overviewWindows", read("quickshell", "Config.qml"))
        self.assertIn("Config.overviewWindows", read("quickshell", "windows", "Overview.qml"))
        card = read("quickshell", "settings", "parts", "OverviewCard.qml")
        self.assertIn('"overview.windows"', card)
        self.assertIn('value: "all"', card)
        self.assertIn("OverviewCard {", read("quickshell", "settings", "pages", "SystemSection.qml"))

    def test_exposed_tiles_are_thumbnails(self):
        ov = read("quickshell", "windows", "Overview.qml")
        self.assertRegex(ov, r"areaW, areaH, gap, 1, labelH, tileFrac\)")
        frac = float(re.search(r"property real tileFrac: ([0-9.]+)", ov).group(1))
        self.assertTrue(0.5 <= frac <= 0.7, frac)

    def test_touchpad_script_and_udev_rule(self):
        script = os.path.join(QS_DIR, "scripts", "touchpad-gestures.sh")
        self.assertTrue(os.access(script, os.X_OK))
        src = read("quickshell", "scripts", "touchpad-gestures.sh")
        for ident in ("ID_INPUT_TOUCHPAD=1", "ZP_NO_ACCESS", "stdbuf -oL", "debug-events", "--device"):
            self.assertIn(ident, src)
        rule = read("udev", "70-zephyrine-touchpad.rules")
        self.assertIn('ENV{ID_INPUT_TOUCHPAD}=="1"', rule)
        self.assertIn('TAG+="uaccess"', rule)
        self.assertIn('SUBSYSTEM=="input"', rule)
        # скрипта экспорта в публичном пакете нет — там правило уже лежит на месте
        if os.path.exists(os.path.join(REAL_ROOT, "export-to-shell.sh")):
            self.assertIn("udev/70-zephyrine-touchpad.rules", read("export-to-shell.sh"))

    def run_script(self, files, env):
        with tempfile.TemporaryDirectory() as d:
            for name, body in files.items():
                p = os.path.join(d, name)
                with open(p, "w") as f:
                    f.write(body)
                os.chmod(p, 0o755)
            e = dict(os.environ)
            e.update(env)
            e["PATH"] = d + os.pathsep + e.get("PATH", "")
            return subprocess.run(["bash", os.path.join(QS_DIR, "scripts", "touchpad-gestures.sh")],
                                  capture_output=True, text=True, env=e, timeout=20)

    def test_script_passes_readable_devices_to_libinput(self):
        r = self.run_script({"libinput": '#!/bin/sh\necho "ARGS: $*"\n'},
                            {"ZP_TOUCHPADS": "/dev/null /nonexistent/event9"})
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), "ARGS: debug-events --device /dev/null")

    def test_script_marker_without_access_or_touchpad(self):
        for tp in ("/nonexistent/event9", ""):
            env = {"ZP_TOUCHPADS": tp}
            r = self.run_script({"libinput": "#!/bin/sh\necho SHOULD-NOT-RUN\n"}, env)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertEqual(r.stdout.strip(), "ZP_NO_ACCESS")

    def test_actions_in_catalog(self):
        lua = read(".config", "hypr", "hyprland.lua")
        for aid in ("alttab", "alttab-prev", "expose", "wsoverview"):
            a = binds.BY_ID[aid]
            self.assertIn("zp:%s · %s" % (aid, a[1]), lua)
        self.assertEqual(binds.BY_ID["expose"][2], ["SUPER + W"])
        self.assertEqual(binds.BY_ID["wsoverview"][2], ["SUPER + Tab"])

    @NEEDS_NODE
    def test_layout_node(self):
        r = subprocess.run(["node", os.path.join(QS_DIR, "windows", "overview-layout-test.js")],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)

    @NEEDS_NODE
    def test_gesture_parse_node(self):
        r = subprocess.run(["node", os.path.join(QS_DIR, "services", "gesture-parse-test.js")],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)


if __name__ == "__main__":
    unittest.main()
