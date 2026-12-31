#Requires AutoHotkey v2.0
; Offline tests for lib\SetupCheck.ahk: every system call is a fake probe.
; Helpers are prefixed Sc (must not start with Test_).
#Include ..\lib\SetupCheck.ahk

class ScCfg {
    __New(link := "", hooks := "", extra := "") {
        this.v := Map("general.privateserver", link)
        this.hooks := hooks is Array ? hooks : []
        if IsObject(extra)
            for k, val in extra
                this.v[StrLower(k)] := val
    }
    Get(path, default := "") {
        p := StrLower(path)
        return this.v.Has(p) ? this.v[p] : default
    }
    Webhooks() => this.hooks
}

ScThrow() {
    throw Error("probe failed")
}

ScSeen(list, n) {
    list.Push(n)
    return n = "MSPCManager.exe"
}

ScCount(c) {
    c.n++
    return "Roll"
}

ScLink() =>"https://www.roblox.com/games/1/x?privateServerLinkCode=SECRETCODE99"
ScHook() => "https://discord.com/api/webhooks/123456789/AbCdEfTokenSECRET"

; Every probe answered with a healthy PC; overrides replace single keys.
ScProbes(over := "") {
    p := Map(
        "hwnd", () => 4242,
        "clientOk", () => "ok",
        "sizeText", () => "1920x1080",
        "verified", () => true,
        "scale", () => 100,
        "hdr", () => 0,
        "logAge", () => 30,
        "logCount", () => 12,
        "calMissing", () => [],
        "calPreset", () => "",
        "procs", (n) => false,
        "ahkVersion", () => "2.0.19",
        "front", () => 1,
        "rollText", () => "Roll",
        "reelPause", () => "",
        "ocr", () => {tag: "en-US", english: true},
        "root", () => "C:\Games\MoontideMacro",
        "temp", () => "C:\Users\Player\AppData\Local\Temp",
        "writable", (dir) => true,
        "lid", () => {has: false, ac: ""})
    if IsObject(over)
        for k, v in over
            p[k] := v
    return p
}

ScGoodCfg() => ScCfg(ScLink(), [Map("url", ScHook(), "enabled", 1)])

ScFind(res, id) {
    for r in res
        if (r.id = id)
            return r
    return ""
}

ScAllText(res) {
    s := ""
    for r in res
        s .= r.id "|" r.name "|" r.level "|" r.detail "|" r.fix "`n"
    return s
}

Test_SetupCheck_HealthyPc() {
    res := SetupCheck.Run(ScGoodCfg(), ScProbes())
    for r in res
        AssertTrue(r.level = "ok" || r.level = "info", "no warning or problem: " r.id " " r.level " " r.detail)
    for id in ["roblox", "size", "scale", "hdr", "ocr", "folder", "logs", "private", "webhooks", "calibration", "focus", "ahk", "live"]
        AssertTrue(IsObject(ScFind(res, id)), "row " id)
    AssertEq(ScFind(res, "live").level, "ok", "live read ok")
    AssertEq(SetupCheck.Summary(res), "13 ok, 0 warnings, 0 problems", "summary")
    for r in res {
        AssertTrue(r.name != "" && r.detail != "", "plain text on " r.id)
        AssertTrue(HasProp(r, "fix"), "fix field on " r.id)
    }
}

; a laptop left running with the lid shut stops the macro (a user 2026-12-26
; asked about "Do nothing"): said only for a PC that has a lid
Test_SetupCheck_LaptopLid() {
    AssertTrue(!IsObject(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes()), "lid")), "a desktop: no row")
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("lid", () => {has: true, ac: 1}))), "lid")
    AssertEq(r.level, "warn", "sleeps when shut")
    AssertTrue(InStr(r.fix, "Do nothing"), "says what to set")
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("lid", () => {has: true, ac: 0}))), "lid")
    AssertEq(r.level, "ok", "set to Do nothing")
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("lid", () => {has: true, ac: ""}))), "lid")
    AssertEq(r.level, "info", "setting unreadable: no false warning")
    AssertEq(SetupCheck.LidWarning({has: true, ac: 2}) != "", true, "hibernate warns too")
    AssertEq(SetupCheck.LidWarning({has: true, ac: 0}), "", "Do nothing: quiet")
    AssertEq(SetupCheck.LidWarning({has: false, ac: 1}), "", "no lid: quiet")
    real := SetupCheck.Lid()                  ; this PC's own answer has the shape the row reads
    AssertTrue(real.has = 0 || real.has = 1, "has")
    AssertTrue(real.ac = "" || (IsInteger(real.ac) && real.ac >= 0 && real.ac <= 3), "ac")
}

Test_SetupCheck_RobloxClosed() {
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("hwnd", () => 0, "clientOk", () => "missing", "front", () => 0)))
    AssertEq(ScFind(res, "roblox").level, "warn", "closed warns")
    AssertEq(ScFind(res, "size").level, "info", "size skipped")
    AssertEq(ScFind(res, "live").level, "info", "live read skipped")
    AssertTrue(InStr(ScFind(res, "live").detail, "not in front"), "says why")
}

Test_SetupCheck_WindowedIsAProblem() {
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("clientOk", () => "notfs")))
    r := ScFind(res, "size")
    AssertEq(r.level, "fail", "an unusable window fails")
    AssertTrue(InStr(r.detail, "window can't be used"), "says the window can't be used")
    AssertTrue(r.fix != "", "has a fix")
    AssertEq(SetupCheck.Summary(res), "12 ok, 0 warnings, 1 problem", "summary with a problem")
}

Test_SetupCheck_UntestedSizeWarns() {
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("sizeText", () => "1234x777", "verified", () => false)))
    r := ScFind(res, "size")
    AssertEq(r.level, "warn", "untested size warns")
    AssertTrue(InStr(r.detail, "1234x777"), "names the size")
    AssertTrue(InStr(r.detail, Screen.NotTestedNote), "reuses Screen.NotTestedNote")
}

Test_SetupCheck_Hdr() {
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("hdr", () => 1)))
    r := ScFind(res, "hdr")
    AssertEq(r.level, "info", "HDR on is info")
    AssertTrue(InStr(r.detail, "most PCs"), "works on most PCs")
    AssertTrue(InStr(r.fix, "turning HDR off"), "try turning it off")
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("hdr", () => "")))
    AssertEq(ScFind(res, "hdr").level, "info", "unknown HDR is info")
}

Test_SetupCheck_Scale() {
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("scale", () => 150)))
    r := ScFind(res, "scale")
    AssertEq(r.level, "ok", "any scale is supported")
    AssertTrue(InStr(r.detail, "150%"), "shows the scale")
}

Test_SetupCheck_Logs() {
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("logAge", () => "")))
    AssertEq(ScFind(res, "logs").level, "warn", "no log warns")
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("logAge", () => 7200)))
    AssertEq(ScFind(res, "logs").level, "warn", "stale log while Roblox is open warns")
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("logAge", () => 3600, "hwnd", () => 0, "front", () => 0)))
    AssertEq(ScFind(res, "logs").level, "ok", "an old log is normal while Roblox is closed")
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("logAge", () => ScThrow())))
    AssertEq(ScFind(res, "logs").level, "info", "a failing probe is an info row")
}

Test_SetupCheck_PrivateServer() {
    res := SetupCheck.Run(ScCfg("", []), ScProbes())
    r := ScFind(res, "private")
    AssertEq(r.level, "warn", "no link warns")
    AssertTrue(InStr(r.detail, "auto-rejoin"), "says what it is for")
    res := SetupCheck.Run(ScCfg(ScLink(), []), ScProbes())
    r := ScFind(res, "private")
    AssertEq(r.level, "ok", "a good link is ok (real RecoveryTask.LinkOk)")
    AssertTrue(!InStr(ScAllText(res), "SECRETCODE99") && !InStr(ScAllText(res), "roblox.com/games"), "the link is never printed")
    res := SetupCheck.Run(ScCfg("http://example.com/abc", []), ScProbes())
    AssertEq(ScFind(res, "private").level, "warn", "a wrong-looking link warns")
    AssertTrue(!InStr(ScAllText(res), "example.com"), "a bad link is not printed either")
}

Test_SetupCheck_Webhooks() {
    AssertEq(ScFind(SetupCheck.Run(ScCfg(ScLink(), []), ScProbes()), "webhooks").level, "info", "none enabled is info")
    hooks := [Map("url", ScHook(), "enabled", 1), Map("url", ScHook(), "enabled", 1), Map("url", "not a url", "enabled", 1)
        , Map("url", ScHook(), "enabled", 0)]
    res := SetupCheck.Run(ScCfg(ScLink(), hooks), ScProbes())
    r := ScFind(res, "webhooks")
    AssertEq(r.level, "warn", "an enabled webhook with a bad address warns")
    AssertTrue(InStr(r.detail, "2 of 3"), "counts enabled and valid: " r.detail)
    AssertTrue(!InStr(ScAllText(res), "discord.com") && !InStr(ScAllText(res), "AbCdEfToken"), "URLs never printed")
    res := SetupCheck.Run(ScCfg(ScLink(), [Map("url", ScHook(), "enabled", 1)]), ScProbes())
    AssertEq(ScFind(res, "webhooks").level, "ok", "one good webhook")
    AssertTrue(InStr(ScFind(res, "webhooks").detail, "1 webhook is"), "singular")
}

Test_SetupCheck_Calibration() {
    miss := ["fisher_buy_button", "quest_accept", "selector_confirm", "obby_blessing", "chat_rect", "stella_dialog"]
    ; Craft and quests on (their defaults), BiomeItems and Obby off
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("calMissing", () => miss)))
    r := ScFind(res, "calibration")
    AssertEq(r.level, "warn", "needed points missing warns")
    AssertTrue(InStr(r.detail, "3 calibration points"), "only the needed ones counted: " r.detail)
    AssertTrue(InStr(r.detail, "fisher_buy_button") && InStr(r.detail, "quest_accept") && InStr(r.detail, "chat_rect"), "names them (the chat for merchants)")
    AssertTrue(!InStr(r.detail, "selector_confirm") && !InStr(r.detail, "obby_blessing"), "features that are off are not listed")
    ; BiomeItems on too
    cfg := ScCfg(ScLink(), [], Map("BiomeItems.enabled", 1, "Obby.enabled", 1))
    r := ScFind(SetupCheck.Run(cfg, ScProbes(Map("calMissing", () => miss))), "calibration")
    AssertTrue(InStr(r.detail, "5 calibration points"), "BiomeItems and Obby add theirs: " r.detail)
    ; everything needed is there: the rest is only counted
    cfg := ScCfg(ScLink(), [], Map("Craft.enabled", 0, "quests.enabled", 0, "merchant.enabled", 0))
    r := ScFind(SetupCheck.Run(cfg, ScProbes(Map("calMissing", () => miss))), "calibration")
    AssertEq(r.level, "info", "nothing needed missing is info")
    AssertTrue(InStr(r.detail, "6 calibration points"), "counts all: " r.detail)
    ; optional steps never warn
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("calMissing", () => ["stella_dialog", "fisher_leave", "cauldron_result_2"]))), "calibration")
    AssertEq(r.level, "info", "optional steps do not warn")
    AssertEq(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes()), "calibration").level, "ok", "none missing")
}

; audit 2026-11-20: the inventory (Limbo, merchants, potions, biome items),
; aura storage (obby) and chat (merchants) steps count as needed. The
; Halloween hunt's switches (removed 2026-11-28) need nothing any more.
Test_SetupCheck_InventoryAuraChatNeeded() {
    off := Map("Craft.enabled", 0, "quests.enabled", 0, "merchant.enabled", 0)
    miss := ["inv_open", "inv_desc_rect", "aura_equip", "chat_rect", "inv_tile2_rect", "inv_count_rect"]
    lvl := (extra) => ScFind(SetupCheck.Run(ScCfg(ScLink(), [], ScMerge(off, extra)), ScProbes(Map("calMissing", () => miss))), "calibration")
    r := lvl(Map())
    AssertEq(r.level, "info", "every feature off: only counted (" r.detail ")")
    for k in ["Limbo.enabled", "BiomeItems.enabled", "merchant.enabled", "DailyQuests.usePotions"] {
        r := lvl(Map(k, 1))
        AssertEq(r.level, "warn", k ": the inventory steps are needed")
        AssertTrue(InStr(r.detail, "inv_open") && InStr(r.detail, "inv_desc_rect") && !InStr(r.detail, "inv_tile2_rect"), k ": " r.detail)
    }
    r := lvl(Map("Obby.enabled", 1))
    AssertTrue(r.level = "warn" && InStr(r.detail, "aura_equip"), "Obby.enabled: the aura storage steps (" r.detail ")")
    r := lvl(Map("merchant.enabled", 1))
    AssertTrue(InStr(r.detail, "chat_rect"), "merchants: the chat too (" r.detail ")")
    r := lvl(Map("Minions.enabled", 1, "Hunting.bossAlert", 1, "Hunting.orbAlert", 1, "Hunting.cursedRune", 1))
    AssertEq(r.level, "info", "the old hunting switches need nothing (" r.detail ")")
    ; defaults (merchants on): inventory + chat
    r := ScFind(SetupCheck.Run(ScCfg(ScLink()), ScProbes(Map("calMissing", () => miss))), "calibration")
    AssertTrue(InStr(r.detail, "inv_open") && InStr(r.detail, "chat_rect") && !InStr(r.detail, "aura_equip"), "defaults: " r.detail)
    ; the preset row: only when the nearest preset is in use
    AssertTrue(!IsObject(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes()), "preset")), "no row by default")
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("calPreset", () => {fit: "aspect", label: "2560x1440", display: "3440x1440"}))), "preset")
    AssertTrue(IsObject(r) && r.level = "warn" && InStr(r.detail, "3440x1440"), "another shape warns")
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("calPreset", () => {fit: "scaled", label: "2560x1440", display: "3840x2160"}))), "preset")
    AssertTrue(IsObject(r) && r.level = "info", "the same shape is info")
}

Test_SetupCheck_JakeNeedsCraftNotificationCalibration() {
    opts := Map("Craft.enabled", 0, "Craft.cauldron", 0, "Craft.gear", 1, "quests.enabled", 0, "merchant.enabled", 0)
    probes := ScProbes(Map("calMissing", () => ["notify_rect"]))
    row := ScFind(SetupCheck.Run(ScCfg(ScLink(), [], opts), probes), "calibration")
    AssertEq(row.level, "warn", "Jake-only crafting needs the notification spot")
    AssertTrue(InStr(row.detail, "notify_rect"), "names the missing spot")
    opts["Craft.timer"] := 1
    row := ScFind(SetupCheck.Run(ScCfg(ScLink(), [], opts), probes), "calibration")
    AssertEq(row.level, "info", "timer-only crafting never reads the notification")
}

ScMerge(a, b) {
    m := Map()
    for k, v in a
        m[k] := v
    for k, v in b
        m[k] := v
    return m
}

Test_SetupCheck_FocusStealers() {
    AssertEq(SetupCheck.FocusStealers[1], "MSPCManager.exe", "PC Manager is first")
    seen := []
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("procs", (n) => ScSeen(seen, n))))
    r := ScFind(res, "focus")
    AssertEq(r.level, "warn", "PC Manager running warns")
    AssertEq(r.detail, "Microsoft PC Manager's toolbar can pull focus away from Roblox; close it or turn its toolbar off", "detail text")
    AssertEq(seen[1], "MSPCManager.exe", "asked for the process by name")
    AssertEq(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes()), "focus").level, "ok", "none running")
}

Test_SetupCheck_AhkVersion() {
    AssertEq(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("ahkVersion", () => "2.0.10"))), "ahk").level, "ok", "2.0.10 ok")
    AssertEq(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("ahkVersion", () => "2.0.9"))), "ahk").level, "fail", "2.0.9 too old")
    AssertEq(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("ahkVersion", () => "2.1-alpha.3"))), "ahk").level, "ok", "2.1 alpha ok")
}

Test_SetupCheck_LiveRead() {
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("rollText", () => "Auto Roll"))), "live")
    AssertEq(r.level, "ok", "Roll found in the text")
    AssertTrue(InStr(r.detail, "can read your screen"), "says it can read the screen")
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("rollText", () => "xx"))), "live")
    AssertEq(r.level, "warn", "unreadable warns")
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("rollText", () => ""))), "live")
    AssertEq(r.level, "warn", "empty read warns")
    called := {n: 0}
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("front", () => 0, "rollText", () => ScCount(called)))), "live")
    AssertEq(r.level, "info", "not in front is info")
    AssertEq(called.n, 0, "no OCR while Roblox is not in front")
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("rollText", () => ScThrow()))), "live")
    AssertEq(r.level, "info", "a throwing OCR is info")
}

Test_SetupCheck_SummaryAndReport() {
    res := [{id: "a", name: "A", level: "ok", detail: "fine", fix: ""}
        , {id: "b", name: "B", level: "warn", detail: "hmm", fix: "do this"}
        , {id: "c", name: "C", level: "info", detail: "fyi", fix: ""}]
    AssertEq(SetupCheck.Summary(res), "1 ok, 1 warning, 0 problems", "summary, singular warning")
    AssertEq(SetupCheck.Summary([]), "0 ok, 0 warnings, 0 problems", "summary of nothing")
    rep := SetupCheck.Report(res)
    AssertTrue(InStr(rep, "Setup check: 1 ok, 1 warning, 0 problems"), "report header")
    AssertTrue(InStr(rep, "[WARN] B: hmm"), "warn line")
    AssertTrue(InStr(rep, "What to do: do this"), "fix line")
    AssertTrue(!InStr(rep, "What to do: `r`n"), "no empty fix lines")
    full := SetupCheck.Report(SetupCheck.Run(ScGoodCfg(), ScProbes()))
    AssertTrue(!InStr(full, "SECRETCODE99") && !InStr(full, "AbCdEfToken"), "the report holds no secrets")
}

Test_SetupCheck_NoCfgDoesNotThrow() {
    res := SetupCheck.Run("", ScProbes())
    AssertEq(ScFind(res, "private").level, "warn", "no cfg = no link")
    AssertEq(ScFind(res, "webhooks").level, "info", "no cfg = no webhooks")
}

; The slow-PC warning fired this session (ReelPause.Last): a "reels" warn
; row with its advice; none without one, and a throwing probe adds nothing.
Test_SetupCheck_ReelsPausedRow() {
    AssertEq(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes()), "reels"), "", "no warning: no row")
    w := {n: 4, of: 10, longest: 1200, lost: 2, part: "grab", advice: ReelPause.Advice("grab")}
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("reelPause", () => w))), "reels")
    AssertTrue(IsObject(r), "warned: a row")
    AssertEq(r.level, "warn", "a warning")
    AssertEq(r.name, "Reels paused on this PC", "its name")
    AssertTrue(InStr(r.detail, "4 of 10") && InStr(r.detail, "1200 ms"), "how many and how long: " r.detail)
    AssertTrue(InStr(r.fix, "Graphics Quality") && InStr(r.fix, "OBS"), "the capture advice: " r.fix)
    AssertEq(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("reelPause", () => ScThrow()))), "reels"), "", "a throwing probe: no row")
    ; the default probe reads ReelPause.Last
    old := ReelPause.Last
    try {
        ReelPause.Last := w
        p := ScProbes()
        p.Delete("reelPause")
        AssertTrue(IsObject(ScFind(SetupCheck.Run(ScGoodCfg(), p), "reels")), "default probe: ReelPause.Last")
    } finally {
        ReelPause.Last := old
    }
}

; Tester 2026-11-24: no VIP gamepass, "VIP gamepass routes" on by default,
; every walk back stopped short of the fishing spot. The check says so.
class ScRouteCfg extends ScCfg {
    Data(name) => Map("sell_to_fisher", Map("steps", [["w", "down", 100], ["w", "up", 0]])
        , "fisher_to_fishing", Map("steps", [["a", "down", 100], ["a", "up", 0]]))
}

Test_SetupCheck_WalksVipRow() {
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes()), "walks")
    AssertEq(r.level, "info", "VIP routes on by default: info")
    AssertTrue(InStr(r.fix, "VIP gamepass routes"), "says which setting")
    r := ScFind(SetupCheck.Run(ScCfg(ScLink(), [], Map("General.vip", 0)), ScProbes()), "walks")
    AssertEq(r.level, "ok", "standard walks")
    r := ScFind(SetupCheck.Run(ScRouteCfg(ScLink()), ScProbes()), "walks")
    AssertEq(r.level, "ok", "own recordings")
    AssertTrue(InStr(r.detail, "own recorded"), "names the own walks")
}

; Bug hunt 2026-11-26: a Spanish / Brazilian Windows has no English text
; recognizer (every read came back empty); the check says how to add one.
Test_SetupCheck_OcrRow() {
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes()), "ocr")
    AssertEq(r.level, "ok", "English recognizer: ok")
    AssertTrue(InStr(r.detail, "en-US"), "names it: " r.detail)
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("ocr", () => {tag: "en-GB", english: true}))), "ocr")
    AssertEq(r.level, "ok", "UK English is English")
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("ocr", () => {tag: "pt-BR", english: false}))), "ocr")
    AssertEq(r.level, "warn", "only the Windows language's recognizer: warn")
    AssertTrue(InStr(r.detail, "pt-BR") && InStr(r.fix, "English (United States)"), "says which and how to add English: " r.fix)
    r := ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("ocr", () => {tag: "", english: false}))), "ocr")
    AssertEq(r.level, "fail", "no recognizer at all: a problem")
    AssertEq(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("ocr", () => ScThrow()))), "ocr").level, "info", "a throwing probe: info")
}

; Run from a zip opened in Explorer (Windows unpacks it to Temp) or from a
; folder Windows will not let it write: settings and calibration are lost.
Test_SetupCheck_FolderRow() {
    tmp := "C:\Users\Player\AppData\Local\Temp"
    lvl := (root, writable := true) => ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("root", () => root, "writable", (d) => writable))), "folder")
    AssertEq(lvl("C:\Games\MoontideMacro").level, "ok", "a normal folder")
    r := lvl(tmp "\Temp1_MoontideMacro-v2.1.7.zip\MoontideMacro")
    AssertEq(r.level, "fail", "inside a zip opened in Explorer")
    AssertTrue(InStr(r.fix, "Extract All"), "says to extract it")
    AssertEq(lvl(tmp "\7zO4A1B2C3D").level, "fail", "a 7-Zip temp folder")
    AssertEq(lvl("D:\stuff\MoontideMacro.zip\MoontideMacro").level, "fail", "a .zip folder in the path")
    AssertEq(lvl("c:\users\player\appdata\local\temp\x").level, "fail", "case does not matter")
    r := lvl("C:\Program Files\MoontideMacro", false)
    AssertEq(r.level, "fail", "a folder it cannot write")
    AssertTrue(InStr(r.fix, "Program Files") && InStr(r.fix, "Controlled folder access"), "says where to move it: " r.fix)
    AssertEq(lvl("C:\Program Files\MoontideMacro", "").level, "ok", "writable unknown: not a problem")
    AssertEq(lvl("C:\Users\Player\OneDrive\Documents\MoontideMacro").level, "info", "OneDrive: a hint")
    AssertEq(lvl("C:\Users\Player\AppData\Local\TempStuff\Moontide").level, "ok", "a folder that only starts like Temp is fine")
    AssertEq(ScFind(SetupCheck.Run(ScGoodCfg(), ScProbes(Map("root", () => ScThrow()))), "folder").level, "info", "a throwing probe: info")
}

; the real write check: a folder that exists can be written, one that does
; not cannot, and the check file is never left behind
Test_SetupCheck_WritableProbe() {
    d := A_Temp "\vesper_sc_w_" A_TickCount
    DirCreate(d)
    try {
        AssertEq(SetupCheck._Writable(d), true, "a temp folder is writable")
        AssertEq(FileExist(d "\.moontide_write_check"), "", "no check file left")
        AssertEq(SetupCheck._Writable(d "\no\such\dir"), false, "a missing folder is not")
        AssertEq(SetupCheck._Writable(""), "", "no folder: unknown")
    } finally {
        DirDelete(d, true)
    }
}

Test_SetupCheck_ManyOldRobloxLogs() {
    ; the macro lists the Roblox log folder every second (LogWatch.PickLog):
    ; thousands of old logs make every tick slow (a tester, 2026-12-07)
    res := SetupCheck.Run(ScGoodCfg(), ScProbes())
    AssertEq(ScFind(res, "logcount"), "", "a few logs: no row")
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("logCount", () => 2400)))
    r := ScFind(res, "logcount")
    AssertTrue(IsObject(r), "a row")
    AssertEq(r.level, "warn", "warns")
    AssertTrue(InStr(r.detail, "2400") > 0, "says how many")
    res := SetupCheck.Run(ScGoodCfg(), ScProbes(Map("logCount", () => ScThrow())))
    AssertEq(ScFind(res, "logcount"), "", "an unreadable folder: no row, no throw")
}

; "Im also worried if I get rare biome my potions will not auto pop" (2026-12-23)
ScPotionCfg(biomes, desc := "Gives you 1 minute of") {
    cfg := ScGoodCfg()
    pots := Map("potions", [Map("id", "Lucky Potion", "name", "Lucky Potion", "desc", desc, "locked", 0
        , "perBiome", 1, "perDay", 3, "perRun", 3)
        , Map("id", "Speed Potion", "name", "Speed Potion", "desc", "", "locked", 0, "perBiome", 1, "perDay", 3, "perRun", 3)])
    cfg.DefineProp("Data", {Call: (self, n) => n = "potions" ? pots : n = "biomes" ? Map("biomes", biomes) : Map()})
    return cfg
}

ScBiome(name, ids*) {
    list := []
    for id in ids
        list.Push(Map("id", id, "qty", 1))
    return Map("name", name, "rare", 1, "potions", list)
}

Test_SetupCheck_PotionsNoneSet() {
    r := ScFind(SetupCheck.Run(ScPotionCfg([ScBiome("GLITCHED")]), ScProbes()), "potions")
    AssertEq(r.level, "info", "not using potions is no problem")
    AssertTrue(InStr(r.detail, "pops nothing"), r.detail)
}

Test_SetupCheck_PotionsReady() {
    r := ScFind(SetupCheck.Run(ScPotionCfg([ScBiome("GLITCHED", "Lucky Potion")]), ScProbes()), "potions")
    AssertEq(r.level, "ok", r.detail)
}

Test_SetupCheck_PotionsProblemsNamed() {
    res := SetupCheck.Run(ScPotionCfg([ScBiome("GLITCHED", "Speed Potion"), ScBiome("DREAMSPACE")]), ScProbes())
    r := ScFind(res, "potions")
    AssertEq(r.level, "warn", r.detail)
    AssertTrue(InStr(r.detail, "GLITCHED: Speed Potion (no description)"), r.detail)
    AssertTrue(InStr(r.detail, "no potion set for DREAMSPACE"), r.detail)
    AssertTrue(r.fix != "", "says what to do")
}
