#Requires AutoHotkey v2.0
; Tests for lib\QuestMatch.ahk, lib\ChatWatch.ahk, lib\tasks\Quests.ahk and
; lib\tasks\Merchant.ahk. Offline: fake IO, calibration, OCR, clock, webhook.
#Include ..\lib\Json.ahk
#Include ..\lib\QuestMatch.ahk
#Include ..\lib\ChatWatch.ahk
#Include ..\lib\tasks\Quests.ahk
#Include ..\lib\tasks\Merchant.ahk

; ---- helpers (names must not start with Test_) -----------------------------

; Recording IO: never sleeps, never touches the screen.
class QmIO {
    __New() {
        this.log := []
    }
    Wheel(dir, n := 1, gapMs := 25) => this.log.Push("wheel " dir " " n)
    Down(k) => this.log.Push("down " k)
    Up(k) => this.log.Push("up " k)
    MoveTo(x, y) => this.log.Push("move " x "," y)
    Look(dx, dy) => this.log.Push("look " dx "," dy)
    ClickHere() => this.log.Push("click")
    Type(t) => this.log.Push("type " t)
    Wait(ms, ctx := "") => !(IsObject(ctx) && ctx.ShouldStop())
    Index(entry) {
        for i, e in this.log
            if (e = entry)
                return i
        return 0
    }
    Clicks() {
        n := 0
        for e in this.log
            n += (e = "click") ? 1 : 0
        return n
    }
    Moved(x, y) {
        for e in this.log
            if (e = "move " x "," y)
                return true
        return false
    }
    ; The merchant fakes' inventory: open after an odd number of clicks on
    ; inv_open (QmMerchCal: 100,100).
    InvOpen() => Mod(QmCountMoves(this, "move 100,100"), 2) = 1
}

; Calibration fake: points Map id -> {x,y,color}, rects Map id -> {x,y,w,h}.
class QmCal {
    __New(points := "", rects := "") {
        this.p := points is Map ? points : Map()
        this.r := rects is Map ? rects : Map()
    }
    Point(id) => this.p.Has(id) ? this.p[id] : ""
    Rect(id) => this.r.Has(id) ? this.r[id] : ""
}

class QmWh {
    __New() {
        this.sent := []
    }
    Send(event, title, desc, color, opts := "") {
        this.sent.Push({event: event, title: title, desc: desc, opts: opts})
    }
    Count(event) {
        n := 0
        for s in this.sent
            n += (s.event = event) ? 1 : 0
        return n
    }
}

class QmCfg {
    __New(gets := "", data := "") {
        this.g := gets is Map ? gets : Map()
        this.d := data is Map ? data : Map()
    }
    Get(path, default := "") => this.g.Has(path) ? this.g[path] : default
    Data(name) => this.d.Has(name) ? this.d[name] : Map()
}

class QmClock {
    __New(t := 0) {
        this.t := t
    }
    Now() => this.t
}

; OCR fake: returns texts in order, repeating the last one.
; Board OCR fake. Reads of the board rect (QmBoardCal: 1000,300,400,500)
; walk `texts`; the first one (the "did the board open" check after E)
; does not advance. Any other rect returns other["x,y,w,h"] or "" (e.g. the
; Accept/Claim button box or notify_rect).
class QmOcr {
    __New(texts, other := "", board := "") {
        this.texts := texts
        this.i := 0
        this.rects := []
        this.other := (other is Map) ? other : Map()
        this.opened := (board = "")         ; no board rect: every read walks texts
        this.board := board
    }
    Read(x, y, w, h) {
        r := x "," y "," w "," h
        this.rects.Push(r)
        if (this.board != "" && r != this.board)
            return this.other.Has(r) ? this.other[r] : ""
        if !this.opened {
            this.opened := true
            return this.texts.Length ? this.texts[1] : ""
        }
        this.i := Min(this.i + 1, this.texts.Length)
        return this.texts[this.i]
    }
}

QmBoardOcr(texts, other := "") => QmOcr(texts, other, "1000,300,400,500")

QmQuestsCfg() {
    q := (n, on := 1) => Map("name", n, "enabled", on)
    return Map("types", [
        Map("name", "Delivery", "enabled", 1, "quests", [q("Delivery I"), q("Delivery II"), q("Delivery IV")]),
        Map("name", "Aura Hunt", "enabled", 1, "quests", [q("Basic Aura Hunt"), q("Mythic Aura Hunt", 0)]),
        Map("name", "Fishing", "enabled", 0, "quests", [q("Deep-Sea Hunter"), q("River Angler")]),
        Map("name", "Resonance", "enabled", 1, "quests", [q("Resonance")])
    ])
}

QmBoardCal() {
    return QmCal(Map(
        "quest_accept", {x: 100, y: 200, color: 0x00FF00},
        "quest_dismiss", {x: 300, y: 400, color: 0xFF0000},
        "quest_close", {x: 700, y: 800, color: 0x0000FF},
        "quest_next", {x: 900, y: 950, color: 0x000000}
    ), Map("quest_board_rect", {x: 1000, y: 300, w: 400, h: 500}, "notify_rect", {x: 1, y: 2, w: 30, h: 40}))
}

QmRoutesData() {
    return Map("routes", Map(
        "quest_board", [["w", "down", 100], ["w", "up", 0]],
        "mari", [["w", "down", 100], ["w", "up", 0]],
        "jester", [["a", "down", 100], ["a", "up", 0]]
    ))
}

; ---- QuestMatch ------------------------------------------------------------

Test_QuestMatch_ExactAndFuzzy() {
    cfg := QmQuestsCfg()
    m := QuestMatch.Match("Quest: Basic Aura Hunt`nRoll 5 auras", cfg)
    AssertEq(m.name, "Basic Aura Hunt", "exact name found in noisy text")
    AssertEq(m.enabled, true, "enabled")
    ; case and punctuation do not matter
    AssertEq(QuestMatch.Match("RESONANCE!!", cfg).name, "Resonance", "case/punct")
    ; longest name wins: "Delivery II" text also contains the words of "Delivery I"
    AssertEq(QuestMatch.Match("Delivery II", cfg).name, "Delivery II", "longest wins II")
    AssertEq(QuestMatch.Match("Delivery I", cfg).name, "Delivery I", "I alone")
    AssertEq(QuestMatch.Match("Delivery IV", cfg).name, "Delivery IV", "IV")
    ; whole words: a longer token does not match the shorter name
    AssertEq(QuestMatch.Match("Delivery IIII", cfg), "", "IIII is not II")
    ; fuzzy: OCR typos
    AssertEq(QuestMatch.Match("Basic Aura Hnnt", cfg).name, "Basic Aura Hunt", "fuzzy typo")
    AssertEq(QuestMatch.Match("Reson4nce", cfg).name, "Resonance", "fuzzy digit")
    AssertEq(QuestMatch.Match("Deep Sea Hunter", cfg).name, "Deep-Sea Hunter", "hyphen normalised")
    ; ambiguous fuzzy ("Delivery Il" is one edit from both I and II) -> unknown
    AssertEq(QuestMatch.Match("Delivery Il", cfg), "", "ambiguous fuzzy is unknown")
    ; no match / empty
    AssertEq(QuestMatch.Match("Collect seven sticks", cfg), "", "no match")
    AssertEq(QuestMatch.Match("", cfg), "", "empty text")
    AssertEq(QuestMatch.Match("Resonance", Map()), "", "empty config")
    AssertEq(QuestMatch.IsComplete("Resonance - Completed"), true, "completed words")
    AssertEq(QuestMatch.IsComplete("Resonance - Roll 5 auras"), false, "not completed")
}

Test_QuestMatch_DisabledIsDenied() {
    cfg := QmQuestsCfg()
    m := QuestMatch.Match("Mythic Aura Hunt", cfg)
    AssertEq(m.name, "Mythic Aura Hunt", "disabled quest still matched")
    AssertEq(m.enabled, false, "quest disabled -> denied")
    ; whole type disabled -> every quest in it denied even if the quest is on
    m := QuestMatch.Match("River Angler", cfg)
    AssertEq(m.enabled, false, "type disabled -> denied")
    ; fuzzy match of a disabled quest is also denied
    AssertEq(QuestMatch.Match("Mythic Aurq Hunt", cfg).enabled, false, "fuzzy disabled denied")
    ; true/false forms from JSON-ish data
    cfg2 := Map("types", [Map("name", "T", "enabled", true, "quests", [Map("name", "Lucky Clover", "enabled", false)])])
    AssertEq(QuestMatch.Match("Lucky Clover", cfg2).enabled, false, "false bool denied")
}

; ---- ChatWatch -------------------------------------------------------------

Test_ChatWatch_DetectsMariAndJester() {
    AssertEq(ChatWatch.Detect("[Server]: Mari has arrived!").Length, 1, "mari one")
    AssertEq(ChatWatch.Detect("[Server]: Mari has arrived!")[1], "Mari", "mari name")
    AssertEq(ChatWatch.Detect("The Jester appeared nearby")[1], "Jester", "jester name")
    both := ChatWatch.Detect("Mari has arrived`nJester has arrived")
    AssertEq(both.Length, 2, "both on separate lines")
    AssertEq(ChatWatch.Detect("hello world").Length, 0, "no merchant")
    AssertEq(ChatWatch.Detect("Mari is my cat").Length, 0, "name without arrival word")
    AssertEq(ChatWatch.Detect("mari has arrived").Length, 0, "case-sensitive name")
    AssertEq(ChatWatch.Detect("").Length, 0, "empty")

    clock := QmClock(1000)
    io := QmIO()
    ocr := QmOcr(["Mari has arrived", "Mari has arrived", "Jester has arrived", "just chatting", "Mari has arrived", ""])
    found := []
    cw := ChatWatch({
        cfg: QmCfg(Map("merchant.chatPollSec", 5)),
        io: io,
        cal: QmCal(, Map("chat_rect", {x: 10, y: 20, w: 400, h: 200})),
        ocr: (x, y, w, h, scale := 1) => ocr.Read(x, y, w, h),
        now: () => clock.Now(),
        onFound: (n) => found.Push(n)
    })
    hits := cw.Check()
    AssertEq(hits.Length, 1, "first read finds Mari")
    AssertEq(hits[1], "Mari", "Mari")
    AssertTrue(io.Moved(210, 120), "hovered rect center")
    AssertEq(io.Clicks(), 0, "hover only: never clicks")
    AssertEq(ocr.rects[1], "10,20,400,200", "ocr on the chat rect")
    ; polled again too soon: no read at all
    clock.t := 3000
    AssertEq(cw.Check().Length, 0, "inside poll interval")
    AssertEq(ocr.i, 1, "no OCR inside poll interval")
    ; after 5 s: Mari again, within 120 s -> deduped
    clock.t := 7000
    AssertEq(cw.Check().Length, 0, "same merchant deduped")
    AssertEq(ocr.i, 2, "but chat was read")
    ; Jester is a different merchant
    clock.t := 13000
    h := cw.Check()
    AssertEq(h.Length, 1, "jester new")
    AssertEq(h[1], "Jester", "jester")
    ; a second read without Mari (absent from 2 reads in a row now)
    clock.t := 20000
    AssertEq(cw.Check().Length, 0, "chat without a merchant")
    ; Mari again, last sighting was at 7000 -> must be absent >= 120 s, and
    ; her last report (1000) 15 min ago (ReportGapSec)
    clock.t := 901000
    h := cw.Check()
    AssertEq(h.Length, 1, "mari re-reported after dedupe window")
    ; OCR failure ("") = unknown
    clock.t := 913000
    AssertEq(cw.Check().Length, 0, "empty OCR is unknown")
    AssertEq(found.Length, 3, "onFound called per hit")
    AssertEq(io.Clicks(), 0, "still no clicks")
    for e in io.log
        AssertTrue(!InStr(e, "down") && !InStr(e, "up"), "never types or presses keys")
}

Test_ChatWatch_SlidingDedupe() {
    clock := QmClock(0)
    io := QmIO()
    text := "Mari has arrived"
    cw := ChatWatch({
        io: io,
        cal: QmCal(, Map("chat_rect", {x: 10, y: 20, w: 400, h: 200})),
        ocr: (*) => text,
        now: () => clock.Now()
    })
    triggers := 0
    ; line stays visible (hover keeps chat from fading) for 300 s of 5 s polls
    Loop 61 {
        clock.t := (A_Index - 1) * 5000
        triggers += cw.Check().Length
    }
    AssertEq(triggers, 1, "visible > 120 s: still one trigger")
    ; line gone for 601 s (last sighting at 300000; the report at 0 is
    ; 15 min old by then: ReportGapSec)
    text := "just chatting"
    t := 300000
    while (t < 300000 + 601000) {
        t += 5000
        clock.t := t
        triggers += cw.Check().Length
    }
    AssertEq(triggers, 1, "absent: no trigger")
    text := "Mari has arrived"
    clock.t := t + 5000
    triggers += cw.Check().Length
    AssertEq(triggers, 2, "back after >= 120 s absence: second trigger")
    ; reappearing sooner than 120 s after the last sighting stays suppressed
    text := "x"
    clock.t += 5000
    cw.Check()
    text := "Mari has arrived"
    clock.t += 5000
    AssertEq(cw.Check().Length, 0, "short absence: suppressed")
    AssertEq(io.Clicks(), 0, "never clicks")
}

; Live 2026-11-24: after a real Jester visit (15:00:17) the same old chat
; line came back after each OCR gap: 15:06:02 and 15:11:10 "Jester
; detected", the Merchant Teleporter used and "no merchant has spawned"
; each time, with a Discord message (12:14 / 12:20 / 12:25 and 11-23 22:05 /
; 22:11 / 22:16 the same). A merchant stays a few minutes and came back no
; sooner than 19.6 min in 3 days of logs: one report per merchant per
; ReportGapSec (15 min), as the bosses.
Test_ChatWatch_OneReportPerMerchantPer15Min() {
    clock := QmClock(0)
    text := "Jester has arrived"
    logs := []
    cw := ChatWatch({io: QmIO(), cal: QmCal(, Map("chat_rect", {x: 10, y: 20, w: 400, h: 200})), ocr: (*) => text, now: () => clock.Now(), log: (t) => logs.Push(t)})
    AssertEq(cw.Check().Length, 1, "the arrival is reported")
    ; the old line misses two reads (OCR), then reads again 6 min later
    text := "chat", clock.t := 120000, cw.Check()
    clock.t := 125000, cw.Check()
    text := "Jester has arrived", clock.t := 360000
    AssertEq(cw.Check().Length, 0, "the same line 6 min after the report: not again")
    AssertTrue(QmLogHas(logs, "15 min"), "logged why")
    text := "chat", clock.t := 600000, cw.Check()
    clock.t := 605000, cw.Check()
    text := "Jester has arrived", clock.t := 840000
    AssertEq(cw.Check().Length, 0, "14 min after the report: still not")
    ; Mari is another merchant
    text := "Mari has arrived", clock.t := 845000
    AssertEq(cw.Check().Length, 1, "another merchant is reported")
    ; gone, then back 15+ min after the report: a new arrival
    text := "chat", clock.t := 850000, cw.Check()
    clock.t := 855000, cw.Check()
    text := "Jester has arrived", clock.t := 1000000
    AssertEq(cw.Check().Length, 1, "15 min later: reported")
}

QmLogHas(logs, needle) {
    for l in logs
        if InStr(l, needle)
            return true
    return false
}

; IO that logs waits too (shared log with the OCR fake).
class QmWaitIO extends QmIO {
    Wait(ms, ctx := "") => (this.log.Push("wait " ms), true)
}

Test_ChatWatch_WaitsAfterHoverBeforeOcr() {
    io := QmWaitIO()
    cw := ChatWatch({
        io: io,
        cal: QmCal(, Map("chat_rect", {x: 10, y: 20, w: 400, h: 200})),
        ocr: (*) => (io.log.Push("ocr"), "Mari has arrived"),
        now: () => 0
    })
    cw.Check()
    AssertEq(io.log.Length, 3, "move, wait, ocr")
    AssertEq(io.log[1], "move 210,120", "hover first")
    AssertEq(io.log[2], "wait 150", "default 150 ms so the chat background is back")
    AssertEq(io.log[3], "ocr", "OCR after the wait")
    ; configurable
    io2 := QmWaitIO()
    cw2 := ChatWatch({
        io: io2, cfg: QmCfg(Map("merchant.chatHoverMs", 300)),
        cal: QmCal(, Map("chat_rect", {x: 10, y: 20, w: 400, h: 200})),
        ocr: (*) => (io2.log.Push("ocr"), ""),
        now: () => 0
    })
    cw2.Check()
    AssertEq(io2.log[2], "wait 300", "merchant.chatHoverMs")
}

Test_ChatWatch_MissingCalibrationDoesNothing() {
    io := QmIO()
    wh := QmWh()
    called := 0
    cw := ChatWatch({
        io: io, webhook: wh, cal: QmCal(),
        ocr: (*) => (called++, "Mari has arrived"),
        now: () => 1000
    })
    AssertEq(cw.Check().Length, 0, "no chat_rect -> nothing")
    AssertEq(called, 0, "no OCR without a rect")
    AssertEq(io.log.Length, 0, "no mouse movement")
    AssertEq(wh.Count("errors"), 1, "one errors webhook")
    ; polling many times: logged once, webhook once
    logs := []
    cw2 := ChatWatch({io: io, webhook: wh, cal: QmCal(), log: (s) => logs.Push(s), now: () => 0})
    cw2.Check()
    AssertEq(logs.Length, 1, "first poll logs the missing rect")
    t := 0
    cw3 := ChatWatch({io: io, webhook: wh, cal: QmCal(), log: (s) => logs.Push(s), now: () => (t += 6000)})
    Loop 10
        cw3.Check()
    AssertEq(logs.Length, 2, "ten polls log once, not ten times")
}

Test_QuestMatch_DefaultsKnowTheBoardQuests() {
    ; quests seen on the 2026-10-26 board must match an entry in the default list
    q := Config._DefQuests()
    for pair in [["Meditation I`n*`nPlay the game for 10 minutes", "Meditation I"]
            , ["Meditation II`nPlay for 30 minutes", "Meditation II"]
            , ["Windy Breakthrough`n***", "Breakthroughs"]
            , ["Resonance of Flome", "Resonance"]] {
        m := QuestMatch.Match(pair[1], q)
        AssertTrue(IsObject(m), pair[2] " matched")
        AssertEq(IsObject(m) ? m.name : "", pair[2], "right entry for " pair[2])
    }
}

Test_QuestMatch_RarityHuntIsTheAuraHunt() {
    ; live 2026-11-13 22:04: the board titles aura hunts "Unique Hunt" (no
    ; "Aura"), the list says "Unique Aura Hunt": it was left alone
    q := Config._DefQuests()
    for r in ["Basic", "Epic", "Unique", "Legendary", "Mythic"] {
        m := QuestMatch.Match(r " Hunt`n***`nObjects`n- Roll Hozard_Roys.`nRewords`n- Lucky Potion [x25]", q)
        AssertEq(IsObject(m) ? m.name : "", r " Aura Hunt", r " Hunt -> " r " Aura Hunt")
    }
    m := QuestMatch.Match("Unique Hunt", q)
    AssertEq(IsObject(m) ? m.name : "", "Unique Aura Hunt", "title alone")
    m := QuestMatch.Match("Unigue Hunt", q)
    AssertEq(IsObject(m) ? m.name : "", "Unique Aura Hunt", "a misread letter (fuzzy)")
    m := QuestMatch.Match("Unique Aura Hunt", q)
    AssertEq(IsObject(m) ? m.name : "", "Unique Aura Hunt", "the full name still")
    ; Player Hunt keeps its own entries; a bare "Hunt" is nothing
    m := QuestMatch.Match("Player Hunt II", q)
    AssertEq(IsObject(m) ? m.name : "", "Player Hunt II", "player hunt")
    AssertEq(QuestMatch.Match("Hunt", q), "", "bare word")
}

Test_QuestMatch_BoardHashNumbersAreRomanNumerals() {
    ; live 2026-11-18: the board says "Player Hunt #2", the list "Player Hunt II"
    q := Config._DefQuests()
    for pair in [["Player Hunt #1", "Player Hunt I"], ["Player Hunt #2", "Player Hunt II"]
            , ["Player Hunt #3", "Player Hunt III"], ["Delivery #4", "Delivery IV"]
            , ["Player Hunt #2`nKill 10 players", "Player Hunt II"], ["Player Hunt #5", ""]] {
        m := QuestMatch.Match(pair[1], q)
        AssertEq(IsObject(m) ? m.name : "", pair[2], pair[1])
    }
    ; fuzzy misread of the title still lands on the right numeral
    m := QuestMatch.Match("Ployer Hunt #2", q)
    AssertEq(IsObject(m) ? m.name : "", "Player Hunt II", "fuzzy title, #2")
    ; exactness: #1 is never II, #2 never I or III
    m := QuestMatch.Match("Player Hunt #1", q)
    AssertTrue(!IsObject(m) || m.name != "Player Hunt II", "#1 is not II")
    m := QuestMatch.Match("Player Hunt #2", q)
    AssertTrue(!IsObject(m) || (m.name != "Player Hunt I" && m.name != "Player Hunt III"), "#2 is not I/III")
}

Test_QuestMatch_SymbolOfLuckIsLuckyClover() {
    q := Config._DefQuests()
    for t in ["A Symbol of Luck #1", "A Symbol of Luck #2", "A Symbol of Luck`nCollect 3 Lucky Clovers"] {
        m := QuestMatch.Match(t, q)
        AssertEq(IsObject(m) ? m.name : "", "Lucky Clover", t)
    }
}

Test_QuestMatch_NewBoardQuests() {
    q := Config._DefQuests()
    m := QuestMatch.Match("To the Temple`nComplete the obby", q)
    AssertEq(IsObject(m) ? m.name : "", "To the Temple", "temple")
    AssertTrue(IsObject(m) && m.enabled, "temple enabled")
    ; removed 2026-11-23 (nobody had seen them): no entry, the board's quest is left alone
    AssertEq(QuestMatch.Match("Your First Gear`nVisit Jake", q), "", "no gear quest")
    AssertEq(QuestMatch.Match("Time of Patience", q), "", "no Time of Patience")
    ; the old matches still hold
    AssertEq(QuestMatch.Match("Epic Hunt", q).name, "Epic Aura Hunt", "epic hunt")
    AssertEq(QuestMatch.Match("Storfoll Breakthrough", q).name, "Breakthroughs", "breakthrough")
    AssertEq(QuestMatch.Match("Delivery II", q).name, "Delivery II", "delivery ii")
}

Test_QuestMatch_OldQuestsFileGetsNewQuestsDisabled() {
    ; a quests.json from before 2026-11-18 lacks To the Temple / Your First Gear
    d := A_Temp "\qm_cfg_" A_TickCount
    DirCreate(d "\data")
    FileAppend('{"types":[{"name":"Obby","enabled":true,"quests":[]},{"name":"Delivery","enabled":true,"quests":[{"name":"Delivery I","enabled":false}]}]}', d "\data\quests.json", "UTF-8")
    cfg := Config.Load(d)
    data := cfg.Data("quests")
    m := QuestMatch.Match("To the Temple", data)
    AssertEq(IsObject(m) ? m.name : "", "To the Temple", "temple appended")
    AssertTrue(IsObject(m) && !m.enabled, "appended disabled")
    AssertEq(QuestMatch.Match("Your First Gear", data), "", "the removed gear quest is not appended")
    m := QuestMatch.Match("Delivery I", data)
    AssertTrue(IsObject(m) && !m.enabled, "user's own setting kept")
    n := 0
    for ty in data["types"]
        n += (ty["name"] = "Obby") ? 1 : 0
    AssertEq(n, 1, "existing type reused")
    DirDelete(d, true)
}

Test_QuestMatch_RemovedQuestsDropFromAnOldFile() {
    ; a quests.json from before 2026-11-23 still has Time of Patience and Gear
    d := A_Temp "\qm_cfg_old_" A_TickCount
    DirCreate(d "\data")
    FileAppend('{"types":[{"name":"Time of Patience","enabled":true,"quests":[{"name":"Time of Patience","enabled":true}]}'
        . ',{"name":"Gear","enabled":true,"quests":[{"name":"Your First Gear","enabled":false}]}'
        . ',{"name":"Obby","enabled":true,"quests":[{"name":"To the Temple","enabled":true}]}]}', d "\data\quests.json", "UTF-8")
    cfg := Config.Load(d)
    data := cfg.Data("quests")
    names := ""
    for ty in data["types"]
        names .= ty["name"] ","
    AssertTrue(!InStr(names, "Patience") && !InStr(names, "Gear"), "both types gone (" names ")")
    AssertEq(QuestMatch.Match("Time of Patience", data), "", "no Time of Patience")
    AssertEq(QuestMatch.Match("Your First Gear", data), "", "no gear")
    AssertEq(QuestMatch.Match("To the Temple", data).name, "To the Temple", "the rest kept")
    DirDelete(d, true)
}

; ---- QuestsTask ------------------------------------------------------------

; Fake quest board, like the 2026 UI: a carousel showing one quest. Accept
; (100,200) turns the button into "Accepted" and stays; on a "Claim Rewards"
; button it claims and removes the quest. Dismiss (300,400) removes the quest
; and shows the next one. > (900,950) moves on (wraps when wrap = true).
; OCR: the panel (QmBoardCal rect grown by QuestsTask.TitleUp) shows the
; current quest's text, the box around Accept its button word.
class QmBoard {
    __New(quests, wrap := true) {
        this.q := []
        for e in quests
            this.q.Push({text: e[1], button: e.Length > 1 ? e[2] : "Accept"})
        this.wrap := wrap
        this.i := 1
        this.notify := ""
        this.panel := "1000,170,400,630"
        this.btn := "-20,170,240,60"
        this.nexts := 0
        this.noise := false      ; true: every panel read ends in different junk (stars / objectives OCR)
        this.keepAccept := false ; true: the button still says "Accept" after accepting
        this.reads := 0
        this.accepts := Map()    ; title -> times Accept was clicked on it
        this.onClick := ""       ; (x, y) => ..., called on every click
        this.exit := "580,770,240,60"   ; the Exit button's word, around quest_close 700,800
        this.closed := false     ; Exit clicked (or the board went away): nothing reads
        this.promptOnExit := false   ; the Exit click opens a Roblox purchase prompt
        this.prompt := false     ; that prompt is up (Esc closes it)
        this.toast := 0          ; button reads left covered (the game's "Potion Auto Added" toast)
        this.cards := ""         ; QuestsTask dep "cards": closes a catch card, -> true closed
    }
    Cur() => (this.q.Length ? this.q[this.i] : "")
    Click(x, y) {
        if IsObject(this.onClick)
            this.onClick.Call(x, y)
        if (x = 700 && y = 800) {
            this.closed := true
            this.prompt := this.promptOnExit
            return
        }
        c := this.Cur()
        if !IsObject(c)
            return
        if (x = 100 && y = 200) {
            if RegExMatch(c.button, "i)c[lI][ao]im") {      ; also the game font's "Cloim Rewords"
                this.q.RemoveAt(this.i)
                this._Clamp()
            } else {
                t := StrSplit(c.text, "`n")[1]
                this.accepts[t] := (this.accepts.Has(t) ? this.accepts[t] : 0) + 1
                if !this.keepAccept
                    c.button := "Accepted"
            }
        } else if (x = 300 && y = 400) {
            this.q.RemoveAt(this.i)
            this._Clamp()
        } else if (x = 900 && y = 950) {
            this.nexts++
            if (this.i < this.q.Length)
                this.i++
            else if this.wrap
                this.i := 1
        }
    }
    _Clamp() {
        if (this.i > this.q.Length)
            this.i := this.wrap ? 1 : Max(1, this.q.Length)
    }
    Read(x, y, w, h) {
        r := x "," y "," w "," h
        pb := Input.PurchaseBox
        if (x = pb.x && y = pb.y)
            return this.prompt ? "Buy Robux and item`nR$1,000 Donation`nBuy $4.99" : ""
        if this.closed
            return ""
        if (r = this.exit)
            return "Exit"
        c := this.Cur()
        if (r = this.panel) {
            this.reads++
            return IsObject(c) ? c.text (this.noise ? "`n" Chr(65 + Mod(this.reads, 26)) "x*" this.reads : "") : ""
        }
        if (r = this.btn) {
            this.btnReads := (this.HasOwnProp("btnReads") ? this.btnReads : 0) + 1
            if (this.toast > 0) {
                this.toast--
                return ""
            }
            return IsObject(c) ? c.button : ""
        }
        if (r = "1,2,30,40")
            return this.notify
        return ""
    }
}

class QmBoardIO extends QmIO {
    __New(board) {
        super.__New()
        this.board := board
        this.x := 0, this.y := 0
    }
    MoveTo(x, y) {
        this.x := x, this.y := y
        super.MoveTo(x, y)
    }
    ClickHere() {
        super.ClickHere()
        this.board.Click(this.x, this.y)
    }
    Down(k) {
        super.Down(k)
        if (k = "Esc")
            this.board.prompt := false
        if (k = "e" && this.board.HasOwnProp("opensOnE") && --this.board.opensOnE = 0)
            this.board.closed := false      ; the board opens on this E (an earlier walk missed it)
    }
}

QmBoardTask(board, gets := "", cal := "", logs := "") {
    io := QmBoardIO(board)
    wh := QmWh()
    lg := (logs is Array) ? logs : []
    t := QuestsTask({
        cfg: QmCfg(gets, Map("quests", QmQuestsCfg(), "routes", QmRoutesData())),
        io: io, webhook: wh, cal: IsObject(cal) ? cal : QmBoardCal(), log: (s) => lg.Push(s),
        ocr: (x, y, w, h, scale := 1) => board.Read(x, y, w, h),
        cards: IsObject(board.cards) ? board.cards : "",
        ink: (x, y, w, h, scale := 1, ink := 0) => (board.HasOwnProp("green") ? board.green : ""),
        ; the button's pixels: board.colour "green" / "yellow" (QmButtonPx), else none
        ; (the Dismiss box, around 300,400: red unless board.noRed)
        rect: (x, y, w, h) => (board.HasOwnProp("colour") && !board.closed)
            ? QmButtonPx((x = 180 && y = 370) ? (board.HasOwnProp("noRed") ? "none" : "red") : board.colour, w, h) : ""
    })
    return {t: t, io: io, wh: wh, logs: lg, board: board}
}

Test_Quests_MissingCalibrationSkipsWithoutClicking() {
    io := QmIO()
    wh := QmWh()
    logs := []
    t := QuestsTask({
        cfg: QmCfg(, Map("quests", QmQuestsCfg(), "routes", QmRoutesData())),
        io: io, webhook: wh, cal: QmCal(), log: (s) => logs.Push(s),
        ocr: (*) => "Resonance"
    })
    AssertEq(t.name, "quests", "name")
    AssertEq(t.priority, 5, "priority")
    ; the board's steps need no calibration: they are found on screen once
    ; the board is open (tests\test_autocal.ahk). Nothing found here (no
    ; screen read in this test): the walk and E, then no click at all
    AssertEq(t.CanRun(SchedState()), true, "board not calibrated: still eligible (found on screen)")
    AssertEq(t.Run(SchedCtx()), 0, "no actions")
    AssertTrue(QmCountLog(io, "down e") >= 1, "walked there and pressed E")
    AssertTrue(QmSaid(logs, "did not open"), "the board was not found: said so")
    for e in io.log
        AssertTrue(!RegExMatch(e, "^move (100,200|300,400|700,800|900,950)$"), "no board button clicked (" e ")")
    AssertEq(wh.Count("errors"), 0, "a board step that is not recorded is no error")
    ; board rect present but route missing: still no input
    wh2 := QmWh()
    io2 := QmIO()
    t2 := QuestsTask({
        cfg: QmCfg(, Map("quests", QmQuestsCfg())),
        io: io2, webhook: wh2, cal: QmBoardCal(), ocr: (*) => "Resonance"
    })
    AssertEq(t2.CanRun(SchedState()), false, "route missing -> not eligible")
    AssertEq(t2.Run(SchedCtx()), 0, "route missing -> skip")
    AssertEq(io2.log.Length, 0, "no input without route")
    AssertEq(wh2.Count("errors"), 1, "route missing reported")
}

Test_Quests_CarouselHandlesEveryQuest() {
    ; the user's board: 5 quests; Dismiss moves on by itself, Accept stays (> moves on)
    board := QmBoard([
        ["Resonance`n***`nObjects`nReach resonance"],             ; ticked -> accept, then >
        ["Mythic Aura Hunt`n***`nRoll a Mythic aura"],            ; unticked -> dismiss (moves on)
        ["Delivery II`n**`nBring 3 crates"],                       ; ticked -> accept, then >
        ["Deep-Sea Hunter`n*`nCatch 5 fish"],                      ; unticked -> dismiss
        ["Basic Aura Hunt`n*`nRoll 10 auras", "Claim Rewards"]    ; finished -> claim
    ])
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    AssertEq(m.t.CanRun(SchedState()), true, "eligible")
    n := m.t.Run(SchedCtx())
    AssertEq(n, 5, "every quest on the board handled")
    d := m.wh.sent[1].desc
    for want in ["accepted Resonance", "dismissed Mythic Aura Hunt", "accepted Delivery II", "dismissed Deep-Sea Hunter", "claimed rewards for Basic Aura Hunt"]
        AssertTrue(InStr(d, want), "summary: " want)
    AssertEq(board.q.Length, 2, "the two accepted quests stay on the board")
    AssertEq(board.q[1].button, "Accepted", "Resonance accepted")
    AssertTrue(board.nexts >= 2, "> pressed after each Accept")
    AssertTrue(m.io.Moved(700, 800), "board exited at the end")
    AssertEq(m.wh.Count("quests"), 1, "one quests webhook")
    AssertEq(m.wh.Count("errors"), 0, "no errors")
}

Test_Quests_NoisyOcrNeverRepeatsAnAccept() {
    ; the 2026-10-26 in-game run: the stars / objective text OCR differently
    ; on every read and the button may still read "Accept" -> the old pass
    ; accepted the same quest 12 times. A quest is now known by its title.
    board := QmBoard([["Delivery I`n***`nObjects"], ["Basic Aura Hunt`n*`nObjects"], ["Resonance`n**`nObjects"]], true)
    board.noise := true
    board.keepAccept := true
    m := QmBoardTask(board)
    AssertEq(m.t.Run(SchedCtx()), 3, "three quests, three accepts")
    for title, n in board.accepts
        AssertEq(n, 1, title " accepted exactly once")
    AssertEq(board.accepts.Count, 3, "every quest reached")
    AssertTrue(board.nexts <= 4, "> pressed about once per quest, not in a loop")
    ; the log names every quest it saw
    seenLines := 0
    for l in m.logs
        seenLines += InStr(l, "quests: [") ? 1 : 0
    AssertEq(seenLines, 3, "one 'seen' line per quest")
}

Test_Quests_DisabledLeftAloneByDefault() {
    ; default (quests.dismissDisabled missing / 0): an unticked quest is
    ; left alone, never dismissed (abandoned); the pass still goes on with >
    board := QmBoard([["Mythic Aura Hunt`nRoll a Mythic aura"], ["Delivery II`nBring 3 crates"], ["River Angler`nCatch fish"]])
    m := QmBoardTask(board)
    AssertEq(m.t.Run(SchedCtx()), 1, "only the ticked quest accepted")
    AssertTrue(!m.io.Moved(300, 400), "dismiss NEVER clicked by default")
    AssertTrue(InStr(m.wh.sent[1].desc, "accepted Delivery II"), "Delivery II accepted after paging past Mythic")
    AssertEq(board.q.Length, 3, "nothing removed")
    AssertTrue(InStr(m.logs[1] m.logs[2], "left Mythic Aura Hunt alone"), "skip logged")
    AssertEq(Config.IniDefaults()["Quests"]["dismissDisabled"], "0", "registered in IniDefaults, default 0")
}

Test_Quests_StopsAtTheEndOrAfterGoingRound() {
    ; > does nothing on the last quest (no wrap): the pass ends there
    board := QmBoard([["Delivery I`nBring crates"], ["Delivery II`nBring crates"]], false)
    m := QmBoardTask(board)
    AssertEq(m.t.Run(SchedCtx()), 2, "both accepted")
    AssertTrue(board.nexts <= 2, "no endless > presses at the end")
    ; wrap: back at the first quest = done; nothing handled twice
    board2 := QmBoard([["Delivery I`nBring crates"], ["Mythic Aura Hunt`nRoll"]], true)
    m2 := QmBoardTask(board2)
    AssertEq(m2.t.Run(SchedCtx()), 1, "accepted once, Mythic left alone")
    AssertEq(board2.q[1].button, "Accepted", "accepted")
    AssertTrue(board2.nexts <= 3, "stopped after going round")
    ; already accepted quests (button "Accepted") are left alone
    board3 := QmBoard([["Delivery I`nBring crates", "Accepted"], ["Delivery IV`nBring crates", "Accepted"]])
    m3 := QmBoardTask(board3)
    AssertEq(m3.t.Run(SchedCtx()), 0, "nothing to do")
    AssertTrue(!m3.io.Moved(100, 200), "accept not clicked again")
    ; a quest no name matches: left alone, the rest still handled
    board4 := QmBoard([["Strange Quest`nDo a thing"], ["Delivery I`nBring crates"]])
    m4 := QmBoardTask(board4)
    AssertEq(m4.t.Run(SchedCtx()), 1, "the known quest still accepted")
    AssertTrue(InStr(m4.wh.sent[1].desc, "accepted Delivery I"), "Delivery I")
}

Test_Quests_WithoutNextArrowOnlyTheFirst() {
    cal := QmCal(Map(
        "quest_accept", {x: 100, y: 200, color: 0},
        "quest_dismiss", {x: 300, y: 400, color: 0},
        "quest_close", {x: 700, y: 800, color: 0}
    ), Map("quest_board_rect", {x: 1000, y: 300, w: 400, h: 500}))
    board := QmBoard([["Delivery I`nBring crates"], ["Delivery II`nBring crates"]])
    m := QmBoardTask(board, , cal)
    AssertEq(m.t.Run(SchedCtx()), 1, "first quest only")
    AssertEq(board.nexts, 0, "no arrow to press")
}

Test_Quests_MissingAcceptSkipsOnlyThatAction() {
    ; without quest_accept the button word (read around it) is unknown: it
    ; may be Claim Rewards, so nothing is dismissed blind (2026-10-27 review)
    cal := QmCal(Map("quest_dismiss", {x: 300, y: 400, color: 0xFF0000}, "quest_close", {x: 700, y: 800, color: 0}
        , "quest_next", {x: 900, y: 950, color: 0}), Map("quest_board_rect", {x: 1000, y: 300, w: 400, h: 500}))
    board := QmBoard([["Resonance`nReach it"], ["Mythic Aura Hunt`nRoll"]])
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1), cal)
    AssertEq(m.t.Run(SchedCtx()), 0, "no action without the accept point")
    AssertTrue(!m.io.Moved(300, 400), "dismiss not clicked blind")
    AssertEq(m.wh.Count("errors"), 0, "a step found on screen when it can be: not an error")
    AssertEq(board.q.Length, 2, "nothing abandoned")
    AssertTrue(m.io.Moved(700, 800), "board still exited")
}

Test_QuestMatch_CompleteInTheGameFont() {
    ; the game font reads "a" as "o" and l as I (2026-10-27 review)
    for t in ["Cloim Rewords", "CIoim Rewords", "Claim Rewards", "Reody to turn in", "Completed"]
        AssertEq(QuestMatch.IsComplete(t), true, "'" t "' is the turn-in wording")
    for t in ["Roll 5 auras", "Accept", "Dismiss", ""]
        AssertEq(QuestMatch.IsComplete(t), false, "'" t "' is not")
}

Test_Quests_ClaimButtonInTheGameFont() {
    ; "Claim Rewards" reads "Cloim Rewords": before, the word was "" and an
    ; unticked finished quest was DISMISSED (rewards lost; 2026-10-27 review)
    board := QmBoard([["Mythic Aura Hunt`nRoll 1 Mythic aura", "Cloim Rewords"], ["Resonance`nReach it", "CIoim Rewords"]])
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    AssertEq(m.t.Run(SchedCtx()), 2, "two claims")
    d := m.wh.sent[1].desc
    AssertTrue(InStr(d, "claimed rewards for Mythic Aura Hunt"), "the unticked quest claimed, not dismissed")
    AssertTrue(InStr(d, "claimed rewards for Resonance"), "the ticked one reported as claimed, not accepted")
    AssertTrue(!m.io.Moved(300, 400), "dismiss never clicked")
    AssertEq(board.q.Length, 0, "both claimed off the board")
}

Test_Quests_UnreadButtonNeverDismisses() {
    ; the button word did not read at all: never Dismiss (it may be Claim)
    board := QmBoard([["Mythic Aura Hunt`nRoll 1 Mythic aura", ""], ["River Angler`nCatch fish", "Accept"]])
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    AssertEq(m.t.Run(SchedCtx()), 1, "only the readable one dismissed")
    AssertEq(board.q.Length, 1, "the unread quest stays")
    AssertTrue(InStr(board.q[1].text, "Mythic"), "it is Mythic Aura Hunt")
    found := false
    for l in m.logs
        found := found || InStr(l, "never dismissed blind")
    AssertTrue(found, "logged why")
}

; Index of the last io log entry equal to `entry` (0 if none).
QmLast(io, entry) {
    i := io.log.Length
    while (i >= 1) {
        if (io.log[i] = entry)
            return i
        i--
    }
    return 0
}

Test_Quests_PreemptStillClosesTheBoard() {
    ; a higher task becomes due right after an Accept: the board is closed
    ; and the player respawned before it starts (2026-10-27 review)
    board := QmBoard([["Resonance`nReach it"], ["Delivery II`nBring 3 crates"]])
    ctx := SchedCtx()
    board.onClick := (x, y) => (x = 100 && y = 200) ? ctx.RequestPreempt() : 0
    m := QmBoardTask(board)
    AssertEq(m.t.Run(ctx), 1, "the accept before the preempt is reported")
    iClose := QmLast(m.io, "move 700,800")
    AssertTrue(iClose > 0, "board closed")
    AssertTrue(QmLast(m.io, "down Esc") > iClose, "then respawned")
    AssertEq(board.accepts.Has("Delivery II"), false, "no more quests handled after the preempt")
    ; F3 / pause at the same moment: nothing more is sent
    board2 := QmBoard([["Resonance`nReach it"], ["Delivery II`nBring 3 crates"]])
    ctx2 := SchedCtx()
    board2.onClick := (x, y) => (x = 100 && y = 200) ? ctx2.Stop() : 0
    m2 := QmBoardTask(board2)
    m2.t.Run(ctx2)
    iAcc := QmLast(m2.io, "move 100,200")
    AssertEq(QmLast(m2.io, "move 700,800"), 0, "halted: board not touched")
    AssertTrue(QmLast(m2.io, "down Esc") < iAcc, "halted: no respawn")
}

Test_Quests_ClaimButtonWordDecides() {
    ; the Accept and Claim Rewards buttons share one spot: the word on it decides
    board := QmBoard([["Mythic Aura Hunt`nRoll 1 Mythic aura", "Claim Rewards"]])
    m := QmBoardTask(board)
    AssertEq(m.t.Run(SchedCtx()), 1, "one claim")
    AssertTrue(InStr(m.wh.sent[1].desc, "claimed rewards for Mythic Aura Hunt"), "claimed, even though Mythic is unticked")
    AssertTrue(m.io.Moved(100, 200) && !m.io.Moved(300, 400), "claim clicked on the accept spot, dismiss never")
    AssertTrue(m.io.Moved(700, 800), "board exited")
}

Test_Quests_EmptyBoardNotificationClicksNothing() {
    board := QmBoard([])
    board.notify := "There are no quests available right now"
    m := QmBoardTask(board)
    AssertEq(m.t.CanRun(SchedState()), true, "eligible")
    AssertEq(m.t.Run(SchedCtx()), 0, "no actions")
    AssertTrue(!m.io.Moved(100, 200) && !m.io.Moved(300, 400) && !m.io.Moved(700, 800), "no board button clicked (not even exit: the board never opened)")
    AssertTrue(InStr(m.logs[m.logs.Length], "no quests right now"), "logged as an empty board")
    ; board never opens and no notification: says so, still no clicks
    m2 := QmBoardTask(QmBoard([]))
    AssertEq(m2.t.Run(SchedCtx()), 0, "no actions")
    AssertTrue(!m2.io.Moved(100, 200) && !m2.io.Moved(300, 400) && !m2.io.Moved(700, 800), "no board button clicked")
    AssertTrue(InStr(m2.logs[m2.logs.Length], "did not open"), "says the board did not open")
    ; exit button not calibrated: still eligible (Exit is found by its word)
    cal := QmCal(Map("quest_accept", {x: 100, y: 200, color: 0}), Map("quest_board_rect", {x: 1000, y: 300, w: 400, h: 500}))
    t3 := QuestsTask({cfg: QmCfg(, Map("quests", QmQuestsCfg(), "routes", QmRoutesData())), io: QmIO(), webhook: QmWh(), cal: cal, ocr: (*) => ""})
    AssertEq(t3.CanRun(SchedState()), true, "no exit button: still eligible")
}

Test_Quests_PanelIncludesTheTitle() {
    p := QuestsTask.Panel({x: 2024, y: 489, w: 458, h: 326})
    AssertEq(p.y, 489 - QuestsTask.TitleUp, "grown upwards to the title")
    AssertEq(p.y + p.h, 489 + 326, "same bottom")
    AssertEq(QuestsTask.Panel({x: 0, y: 50, w: 10, h: 10}).y, 0, "never above the screen")
    AssertEq(QuestsTask.Key("Delivery II`nProgress 0/3"), QuestsTask.Key("Delivery II`nProgress 1/3"), "progress digits do not change the quest identity")
}

Test_Quests_ExitOnlyWhileTheBoardIsUp() {
    ; live 2026-11-02: a click on an empty spot went through into the world.
    ; The board went away after the claim: Exit is never clicked blind.
    board := QmBoard([["Mythic Aura Hunt`nRoll 1 Mythic aura", "Claim Rewards"]])
    board.onClick := (x, y) => (x = 100 && y = 200) ? board.closed := true : 0
    m := QmBoardTask(board)
    AssertEq(m.t.Run(SchedCtx()), 1, "claimed")
    AssertTrue(!m.io.Moved(700, 800), "Exit never clicked without the board")
    found := false
    for l in m.logs
        found := found || InStr(l, "board is not open")
    AssertTrue(found, "logged why")
    ; every quest claimed (empty panel) but the Exit button still reads: closed
    board2 := QmBoard([["Mythic Aura Hunt`nRoll 1 Mythic aura", "Claim Rewards"]])
    m2 := QmBoardTask(board2)
    m2.t.Run(SchedCtx())
    AssertEq(board2.q.Length, 0, "claimed off the board")
    AssertTrue(m2.io.Moved(700, 800), "Exit clicked while its word reads")
    ; the Exit click opens a purchase prompt: closed with Esc and reported
    board3 := QmBoard([["Resonance`nReach it"]])
    board3.promptOnExit := true
    m3 := QmBoardTask(board3)
    m3.t.Run(SchedCtx())
    iExit := QmLast(m3.io, "move 700,800")
    AssertTrue(iExit > 0 && QmLast(m3.io, "down Esc") > iExit, "Esc after Exit")
    AssertEq(board3.prompt, false, "prompt closed")
    found := false
    for x in m3.wh.sent
        found := found || (x.event = "errors" && InStr(x.title, "Purchase prompt"))
    AssertTrue(found, "reported")
}

; ---- MerchantTask ----------------------------------------------------------

Test_Merchant_NotifyDedupeAndLogEvents() {
    clock := QmClock(0)
    t := MerchantTask({now: () => clock.Now()})
    AssertEq(t.name, "merchant", "name")
    AssertEq(t.priority, 3, "priority")
    AssertEq(t.CanRun(SchedState()), false, "nothing pending")
    ev := Map("type", "merchant", "name", "Mari", "ts", "x", "live", false)
    t.OnLogEvent(ev)
    AssertEq(t.CanRun(SchedState()), false, "live=false ignored")
    ev["live"] := true
    t.OnLogEvent(ev)
    AssertEq(t.CanRun(SchedState()), true, "live merchant event queues a visit")
    AssertEq(t.Notify("Mari"), false, "already pending")
    AssertEq(t.Notify("Bob"), false, "unknown merchant ignored")
    AssertEq(t.Notify("Jester"), true, "other merchant queues")
    AssertEq(t.Pending(), 2, "two pending")
    t.OnLogEvent(Map("type", "biome", "name", "Mari", "live", true))
    AssertEq(t.Pending(), 2, "non-merchant event ignored")
}

Test_Merchant_Dedupe120sSliding() {
    clock := QmClock(0)
    t := MerchantTask({now: () => clock.Now()})
    AssertEq(t.Notify("Mari"), true, "first notice queues")
    AssertEq(t.Run(SchedCtx()), 0, "visit (empty want-list) clears pending")
    clock.t := 60000
    AssertEq(t.Notify("Mari"), false, "within 120 s suppressed")
    clock.t := 150000
    AssertEq(t.Notify("Mari"), false, "still suppressed: 90 s since last notice (window slides)")
    clock.t := 269999
    AssertEq(t.Notify("Mari"), false, "119.999 s since last notice: suppressed")
    clock.t := 389999
    AssertEq(t.Notify("Mari"), true, "120 s after the last notice: queues again")
    AssertEq(t.CanRun(SchedState()), true, "second trip pending")
}

; Merchant calibration with the inventory steps the teleporter needs.
QmMerchCal(extra := "") {
    p := Map("inv_open", {x: 100, y: 100}, "inv_items_tab", {x: 110, y: 110}
        , "inv_search", {x: 120, y: 120}, "inv_use", {x: 130, y: 130})
    r := Map("inv_tile1_rect", {x: 200, y: 200, w: 100, h: 30}, "inv_desc_rect", {x: 300, y: 300, w: 200, h: 40})
    if (extra is Map)
        for k, v in extra
            p[k] := v
    return QmCal(p, r)
}

; OCR fake for the inventory: tile text, description text and the tabs
; (read around inv_items_tab 110,110 by TaskEnv.InvOpen), only while it is
; open (io.InvOpen).
QmTeleOcr(io, tile := "Merchant`nTeleporter", desc := "Teleports you to the current merchant") {
    return (x, y, w, h, scale := 1) => !io.InvOpen() ? "" : (x = 200) ? tile : (x = 300) ? desc : (x = 20 && y = 85) ? "Gears   Items" : ""
}

; A merchant shop as the clip shows it, driven by what the task clicked
; (io.log): the dialog after E, the shop after Open, 5 tabs, the selected
; item's title and stock, and the "You purchased" notice right after a
; Purchase click. Text uses the game font's "o" for "a" where OCR does.
class QmShop {
    __New(io, tabs, stock := "") {
        this.io := io
        this.tabs := tabs
        this.stock := stock is Map ? stock : Map()
        this.dialog := true
        this.shop := true
        this.confirm := true
        this.scales := Map()     ; "x,y" -> last OCR scale asked for
        this.noMerchant := false ; Use shows "There's no merchant spawned"
        this.promptAfter := ""   ; a Roblox purchase prompt shows after this log entry (Esc closes it)
        this.maxBtn := true      ; the Set to Max button reads
        this.atSpot := false     ; the fishing panel still reads (the teleport did not move the player)
    }
    _Pt(p) => "move " p.x "," p.y
    _LastMove() {
        i := this.io.log.Length
        while (i > 0) {
            if (SubStr(this.io.log[i], 1, 5) = "move ")
                return this.io.log[i]
            i--
        }
        return ""
    }
    _After(a, b) {          ; a logged after the first b
        ib := this.io.Index(b)
        if !ib
            return false
        Loop this.io.log.Length - ib
            if (this.io.log[ib + A_Index] = a)
                return true
        return false
    }
    Sel() {
        L := MerchantTask.Layout
        i := this.io.log.Length
        while (i > 0) {
            for k, r in L.tabs
                if (this.io.log[i] = "move " (r.x + r.w // 2) "," (r.y + r.h // 2))
                    return this.tabs[k]
            i--
        }
        return this.tabs[1]
    }
    Ocr(x, y, w, h, scale := 1) {
        L := MerchantTask.Layout
        this.scales[x "," y] := scale
        pb := Input.PurchaseBox
        if (x = pb.x && y = pb.y)
            return (this.promptAfter != "" && this.io.Index(this.promptAfter) && !this._After("down Esc", this.promptAfter))
                ? "Buy Robux and item`nR$1,000 Donation`nBuy $4.99" : ""
        inv := this.io.InvOpen()
        if (x = 200)
            return inv ? "Merchant`nTeleporter" : ""
        if (x = 300)
            return inv ? "Teleports you to the current merchant" : ""
        if (x = 20 && y = 85)
            return inv ? "Gears   Items" : ""
        fs := FishingTask.MapRect(FishingTask.StatusRect)
        if (x = fs[1] && y = fs[2])
            return this.atSpot ? "Location Sol's World - Moin Island" : ""
        nb := MerchantTask.NoMerchantBox
        if (x = nb.x && y = nb.y)
            return (this.noMerchant && this.io.Index("move 130,130")) ? "Warning`nThere' G no merchant gpowned_ (Event merchant iG not counted)" : ""
        talked := this.io.Index("down e") > 0
        opened := talked && this._After(this._Pt(L.open), "down e")
        left := talked && this._After(this._Pt(L.leave), "down e")
        b := MerchantTask.ButtonBox
        up := talked && this.dialog && !left
        if (x = L.dialogName.x && y = L.dialogName.y)
            return (up && !opened) ? "Mori`nI hope I have something... that catches your attention.." : ""
        ; her buttons show once her line is done (here: after the skip click)
        if (x = L.open.x + b.dx && y = L.open.y + b.dy)
            return (up && !opened && this._After(this._Pt(L.skip), "down e")) ? "[ Open ]" : ""
        if (x = L.leave.x + b.dx && y = L.leave.y + b.dy)
            return (up && (!opened || this._After(this._Pt(L.close), "down e"))) ? "[ Leave ]" : ""
        if (x = L.title.x && y = L.title.y)
            return (opened && this.shop) ? "Mori's Shop" : ""
        if !(opened && this.shop)
            return ""
        for k, r in L.tabs
            if (x = r.x && y = r.y)
                return this.tabs[k]
        sel := this.Sel()
        if (x = L.item.x && y = L.item.y)
            return StrReplace(sel, "k", "I<") " | Common"
        if (x = L.stock.x && y = L.stock.y)
            return "Stock Left: " StrReplace(StrReplace(String(this.stock.Has(sel) ? this.stock[sel] : 10), "1", "I"), "0", "O")
        if (x = L.notice.x && y = L.notice.y)
            return (this.confirm && this._LastMove() = this._Pt(L.buy)) ? "You purchosed 10 " sel "s" : ""
        if (x = L.price.x && y = L.price.y)
            return "Purchase for (5 Void Coins)"
        if (x = L.maxBtn.x && y = L.maxBtn.y)
            return this.maxBtn ? "Set to Mox" : ""
        return ""
    }
}

QmMerchTask(wants, shop, io, wh, gets := "") {
    return MerchantTask({cfg: QmCfg(gets, Map("merchants", wants)), io: io, webhook: wh, cal: QmMerchCal()
        , ocr: (x, y, w, h, scale := 1) => shop.Ocr(x, y, w, h, scale)})
}

QmTyped(io, from := 0) {
    s := ""
    for i, e in io.log
        if (i > from && SubStr(e, 1, 5) = "type ")
            s .= SubStr(e, 6)
    return s
}

Test_Merchant_MissingCalibrationOrRouteSkipsWithoutClicking() {
    wants := Map("Mari", [Map("name", "Lucky Potion", "qty", 2)], "Jester", [])
    ; no inventory calibration (the teleporter needs it)
    io := QmIO()
    wh := QmWh()
    t := MerchantTask({cfg: QmCfg(, Map("merchants", wants)), io: io, webhook: wh, cal: QmCal(), ocr: QmTeleOcr(io)})
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 0, "no visit")
    AssertEq(io.log.Length, 0, "no input without calibration")
    AssertTrue(wh.Count("errors") >= 1, "missing steps reported")
    AssertEq(t.CanRun(SchedState()), false, "pending cleared (no retry loop)")
    ; teleporter switched off: not visited, nothing pressed, no error
    io3 := QmIO()
    wh3 := QmWh()
    t3 := MerchantTask({
        cfg: QmCfg(Map("merchant.teleporter", 0), Map("merchants", wants)),
        io: io3, webhook: wh3, cal: QmMerchCal(), ocr: QmTeleOcr(io3)
    })
    t3.Notify("Mari")
    AssertEq(t3.Run(SchedCtx()), 0, "teleporter off -> no visit")
    AssertEq(io3.log.Length, 0, "no input")
    AssertEq(wh3.Count("errors"), 0, "not an error")
}

Test_Merchant_ShopTextHelpers() {
    tabs := ["Lucky Potion", "Speed Potion", "Fortune Spoid I", "Fortune Spoid II", "Mixed Potion"]
    AssertEq(MerchantTask.FindTab(tabs, "Fortune Spoid I"), 3, "I is not II")
    AssertEq(MerchantTask.FindTab(tabs, "Fortune Spoid II"), 4, "II")
    AssertEq(MerchantTask.FindTab(["Lucky Potian", "Speed Pation"], "Lucky Potion"), 1, "o/a look-alikes")
    AssertEq(MerchantTask.FindTab(["Lucky Potion", "Fortune Spoid ll"], "Fortune Spoid II"), 2, "l for I")
    AssertEq(MerchantTask.FindTab(tabs, "Heavenly Potion"), 0, "not sold")
    AssertEq(MerchantTask.FindTab(["", "", "", "", ""], "Lucky Potion"), 0, "unreadable row")
    AssertEq(MerchantTask.Stock("Stock Left: 10"), 10, "stock")
    AssertEq(MerchantTask.Stock("Stack Left: O"), 0, "font o for 0")
    ; what Windows OCR read off the clip's frames (2026-10-26)
    AssertEq(MerchantTask.Stock("Stock Left: IO"), 10, "I and O for 1 and 0")
    AssertEq(MerchantTask.Stock("Stocl< Left: O"), 0, "sold out, k misread")
    ; a letter the font mixes up (6 or 8 read "B") after a digit: not "1"
    AssertEq(MerchantTask.Stock("Stock Left: 1B"), "", "half a number is no number")
    AssertTrue(InStr(MerchantTask.Norm("LucI<Y Potion I Common"), MerchantTask.Norm("Lucky Potion")), "item title with k as I<")
    AssertTrue(RegExMatch("YOU purchased IO Lucky Potions", "i)purch[ao]sed"), "notice")
    AssertEq(MerchantTask.Stock(""), "", "unreadable stock")
    AssertTrue(RegExMatch("Mori", MerchantTask.NameRe["Mari"]), "Mari in the game font")
    AssertEq(MerchantTask.ParseItem(Map("name", "Lucky Potion", "qty", 3, "x", 1, "y", 2)).qty, 3, "old x/y entries still load")
}

Test_Merchant_OnlyTheWantedTier() {
    ; 2026-10-27 review: a shop that carries ONE tier sold the wrong one:
    ; "fartunespaidii" contains "fartunespaidi", III is one letter from II,
    ; and the title's "|" folds to "i" ("Fortune Spoid I | Common" contains
    ; "fartunespaidii"). The roman numeral must match exactly.
    AssertEq(MerchantTask.FindTab(["Lucky Potion", "Fortune Spoid II"], "Fortune Spoid I"), 0, "want I, only II sold")
    AssertEq(MerchantTask.FindTab(["Fortune Spoid I", "Fortune Spoid II"], "Fortune Spoid III"), 0, "want III, only I and II sold")
    AssertEq(MerchantTask.FindTab(["Lucky Potion", "Fortune Spoid I"], "Fortune Spoid II"), 0, "want II, only I sold")
    AssertEq(MerchantTask.FindTab(["Stronge Potion II"], "Strange Potion I"), 0, "Jester: want I, only II sold")
    AssertEq(MerchantTask.FindTab(["Stronge Potion I"], "Strange Potion II"), 0, "Jester: want II, only I sold")
    AssertEq(MerchantTask.FindTab(["Fortune Spoid ll", "Fortune Spoid lll"], "Fortune Spoid III"), 2, "III read as lll")
    AssertEq(MerchantTask.FindTab(["Lucky Potion", "Fortvne Spoid I"], "Fortune Spoid I"), 2, "slack on the base name only")
    AssertTrue(!MerchantTask.TitleNames("Fortune Spoid II | Rare", "Fortune Spoid I"), "title II is not I")
    AssertTrue(!MerchantTask.TitleNames("Fortune Spoid II | Rare", "Fortune Spoid III"), "title II is not III")
    AssertTrue(!MerchantTask.TitleNames("Fortune Spoid I | Common", "Fortune Spoid II"), "title I is not II ('|' folds to i)")
    AssertTrue(MerchantTask.TitleNames("Fortune Spoid II | Rare", "Fortune Spoid II"), "title II is II")
    AssertTrue(MerchantTask.TitleNames("Fortune Spoid II I Rare", "Fortune Spoid II"), "title II, separator read as I")
    AssertTrue(MerchantTask.TitleNames("LucI<Y Potion | Common", "Lucky Potion"), "no tier")
    AssertTrue(!MerchantTask.TitleNames("Lucky Potion I Common", "Lucky Potion L"), "no tier is not L (folds to I)")
    ; the whole visit: only II in the shop, I wanted -> nothing bought
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "Speed Potion", "Fortune Spoid II", "Mixed Potion", "Gear B"])
    t := QmMerchTask(Map("Mari", [Map("name", "Fortune Spoid I", "qty", 2)], "Jester", []), shop, io, wh)
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 1, "visited")
    L := MerchantTask.Layout
    AssertEq(io.Index("move " (L.tabs[3].x + L.tabs[3].w // 2) "," (L.tabs[3].y + L.tabs[3].h // 2)), 0, "the II tab never clicked")
    AssertEq(io.Index("move " L.buy.x "," L.buy.y), 0, "nothing bought")
    AssertTrue(InStr(wh.sent[wh.sent.Length].desc, "Fortune Spoid I: not sold this visit"), "reported as not sold")
}

Test_Merchant_BuysByNameFromTheShopTabs() {
    wants := Map("Mari", [
        Map("name", "Lucky Potion", "qty", 25),          ; stock 10 -> 10
        Map("name", "Fortune Spoid I", "qty", 2),        ; tab 4 (II is tab 3)
        "Heavenly Potion",                               ; not sold this visit
        Map("name", "Speed Potion", "qty", 3)            ; sold out
    ], "Jester", [])
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "Speed Potion", "Fortune Spoid II", "Fortune Spoid I", "Mixed Potion"]
        , Map("Speed Potion", 0))
    t := QmMerchTask(wants, shop, io, wh)
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 1, "one visit")
    L := MerchantTask.Layout
    iUse := io.Index("move 130,130")
    iE := io.Index("down e")
    iOpen := io.Index("move " L.open.x "," L.open.y)
    AssertTrue(iUse > 0 && iE > iUse, "teleported, then E")
    AssertTrue(iOpen > iE, "Open clicked after the dialog showed")
    tab := (k) => "move " (L.tabs[k].x + L.tabs[k].w // 2) "," (L.tabs[k].y + L.tabs[k].h // 2)
    AssertTrue(io.Index(tab(1)) > iOpen, "Lucky Potion tab")
    AssertTrue(io.Index(tab(4)) > io.Index(tab(1)), "Fortune Spoid I tab, not II")
    AssertEq(io.Index(tab(3)), 0, "Fortune Spoid II never clicked")
    AssertEq(QmTyped(io, iOpen), "102", "typed 10 (capped at the stock) then 2")
    buys := 0
    for e in io.log
        buys += (e = "move " L.buy.x "," L.buy.y) ? 1 : 0
    AssertEq(buys, 2, "Purchase clicked once per item bought")
    AssertTrue(io.Index("move " L.close.x "," L.close.y) > 0, "shop closed with X")
    d := wh.sent[wh.sent.Length].desc
    AssertEq(wh.Count("merchant"), 1, "one merchant webhook")
    AssertTrue(InStr(d, "bought 10 Lucky Potion"), "lucky confirmed")
    AssertTrue(InStr(d, "bought 2 Fortune Spoid I"), "spoid confirmed")
    AssertTrue(InStr(d, "Heavenly Potion: not sold this visit"), "not sold")
    AssertTrue(InStr(d, "Speed Potion: sold out"), "sold out")
    AssertEq(wh.Count("errors"), 0, "no errors")
    AssertEq(shop.scales[L.title.x "," L.title.y], 2, "title read at scale 2")
    AssertEq(shop.scales[L.stock.x "," L.stock.y], 2, "stock read at scale 2")
    ; no notice after Purchase: reported as not confirmed
    io2 := QmIO()
    wh2 := QmWh()
    shop2 := QmShop(io2, ["Lucky Potion", "", "", "", ""])
    shop2.confirm := false
    t2 := QmMerchTask(Map("Mari", [Map("name", "Lucky Potion", "qty", 1)], "Jester", []), shop2, io2, wh2)
    t2.Notify("Mari")
    t2.Run(SchedCtx())
    AssertTrue(InStr(wh2.sent[wh2.sent.Length].desc, "no 'You purchased' notice seen"), "unconfirmed purchase says so")
}

Test_Merchant_PausedItemsAreSkipped() {
    ; 2026-11-22 tester ask: a paused item stays on the list, not bought
    wants := Map("Mari", [
        Map("name", "Lucky Potion", "qty", 2, "paused", 1),
        Map("name", "Mixed Potion", "qty", 1)
    ], "Jester", [])
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "Mixed Potion", "", "", ""])
    t := QmMerchTask(wants, shop, io, wh)
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 1, "visited for the item that is not paused")
    L := MerchantTask.Layout
    tab := (k) => "move " (L.tabs[k].x + L.tabs[k].w // 2) "," (L.tabs[k].y + L.tabs[k].h // 2)
    AssertEq(io.Index(tab(1)), 0, "paused Lucky Potion never clicked")
    AssertTrue(io.Index(tab(2)) > 0, "Mixed Potion bought")
    d := wh.sent[wh.sent.Length].desc
    AssertTrue(!InStr(d, "Lucky Potion"), "the paused item is not reported")
    ; every item paused: no walk at all
    io2 := QmIO()
    wh2 := QmWh()
    t2 := QmMerchTask(Map("Mari", [Map("name", "Lucky Potion", "qty", 1, "paused", true)], "Jester", [])
        , QmShop(io2, ["Lucky Potion", "", "", "", ""]), io2, wh2)
    t2.Notify("Mari")
    t2.Run(SchedCtx())
    AssertEq(io2.Index("move 130,130"), 0, "no teleport when every item is paused")
    AssertTrue(InStr(wh2.sent[wh2.sent.Length].desc, "paused"), "the report says why")
    AssertEq(UiLogic.MerchPaused(Map("name", "x", "paused", 0)), false, "paused 0 = buying")
    AssertEq(UiLogic.MerchPaused(Map("name", "x", "paused", "true")), true, "paused true (text)")
    AssertEq(UiLogic.MerchPaused("Heavenly Potion"), false, "a plain name is never paused")
}

Test_Merchant_ShopNotOpenNothingBought() {
    L := MerchantTask.Layout
    wants := Map("Mari", [Map("name", "Lucky Potion", "qty", 1)], "Jester", [])
    ; the dialog never shows: Open is never clicked
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "", "", "", ""])
    shop.dialog := false
    t := QmMerchTask(wants, shop, io, wh)
    t.Notify("Mari")
    t.Run(SchedCtx())
    AssertEq(io.Index("move " L.open.x "," L.open.y), 0, "no Open click without the dialog")
    AssertEq(io.Index("move " L.buy.x "," L.buy.y), 0, "nothing bought")
    AssertEq(wh.Count("errors"), 1, "reported")
    ; the dialog shows but the shop does not open
    io2 := QmIO()
    wh2 := QmWh()
    shop2 := QmShop(io2, ["Lucky Potion", "", "", "", ""])
    shop2.shop := false
    t2 := QmMerchTask(wants, shop2, io2, wh2)
    t2.Notify("Mari")
    t2.Run(SchedCtx())
    AssertTrue(io2.Index("move " L.open.x "," L.open.y) > 0, "Open clicked")
    AssertEq(io2.Index("move " L.buy.x "," L.buy.y), 0, "nothing bought")
    AssertEq(wh2.Count("errors"), 1, "reported")
    ; empty want-list: no trip at all
    io3 := QmIO()
    wh3 := QmWh()
    t3 := MerchantTask({cfg: QmCfg(, Map("merchants", Map("Mari", [], "Jester", []))), io: io3, webhook: wh3, cal: QmMerchCal()})
    t3.Notify("Mari")
    AssertEq(t3.Run(SchedCtx()), 0, "empty want-list: no visit")
    AssertEq(io3.log.Length, 0, "no input")
    AssertEq(wh3.Count("merchant"), 1, "still reports the arrival")
}


Test_Merchant_TeleporterSearchRetypedWhenALetterDrops() {
    ; the first search shows nothing (a dropped letter), the second the teleporter
    wants := Map("Mari", [], "Jester", [])
    io := QmIO()
    wh := QmWh()
    reads := [0]
    ocr := (x, y, w, h, scale := 1) => (x = 200) ? (++reads[1] = 1 ? "" : "Merchant`nTeleporter") : (x = 300) ? "Teleports you to the current merchant"
        : (x = 20 && y = 85 && io.InvOpen()) ? "Gears   Items" : ""
    t :=MerchantTask({cfg: QmCfg(, Map("merchants", wants)), io: io, webhook: wh, cal: QmMerchCal(), ocr: ocr, pixel: (*) => true})
    c := t._InvCal()
    AssertEq(t._Teleport(c, SchedCtx()), true, "used after typing the search again")
    n := 0
    for e in io.log
        n += (e = "move 120,120") ? 1 : 0
    AssertEq(n, 2, "search box clicked twice (typed twice)")
    AssertTrue(io.Index("move 130,130") > 0, "Use clicked")
    AssertEq(wh.Count("errors"), 0, "no error")
}

; clip 2026-10-27 20:36: "Mari has arrived" in chat, but Use answered
; "There's no merchant spawned. (Event merchant is not counted)"; the macro
; pressed E for a dialog that never came, reported an error and respawned
Test_Merchant_NoMerchantSpawnedStopsQuietly() {
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "Speed Potion", "Fortune Spoid II", "Fortune Spoid I", "Mixed Potion"])
    shop.noMerchant := true
    t := QmMerchTask(Map("Mari", [Map("name", "Lucky Potion", "qty", 1)], "Jester", []), shop, io, wh)
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 0, "no visit")
    AssertTrue(io.Index("move 130,130") > 0, "Use clicked")
    AssertEq(io.Index("down e"), 0, "no E for a merchant who is not there")
    AssertEq(io.Index("down Esc"), 0, "no respawn: nothing moved")
    AssertEq(wh.Count("errors"), 0, "not an error")
    AssertEq(wh.Count("merchant"), 1, "one merchant webhook says why")
    AssertTrue(InStr(wh.sent[wh.sent.Length].desc, "no merchant has spawned"), "says the teleporter found none")
    AssertEq(t.Pending(), 0, "the visit is dropped, not retried")
}

; live 2026-11-24 10:57 / 15:36 (merchant_no_teleport_moon / _graveyard):
; Jester was announced, the teleporter was used, no "no merchant spawned"
; warning read, and the player stood at the fishing spot (its panel up, no
; Jester): E three times, an errors webhook, then a respawn that took the
; player off the fishing spot. With the fishing panel still up after E, the
; teleport did not happen: no respawn, no error, the merchant webhook says why.
Test_Merchant_TeleportThatDidNotMoveIsNoVisit() {
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "", "", "", ""])
    shop.dialog := false, shop.atSpot := true
    t := QmMerchTask(Map("Jester", [Map("name", "Lucky Potion", "qty", 1)], "Mari", []), shop, io, wh)
    t.Notify("Jester")
    AssertEq(t.Run(SchedCtx()), 0, "no visit")
    AssertEq(QmCountMoves(io, "down e"), MerchantTask.DialogTries, "E pressed DialogTries times")
    AssertEq(io.Index("down Esc"), 0, "no respawn: still at the fishing spot")
    AssertEq(wh.Count("errors"), 0, "not an error")
    AssertEq(wh.Count("merchant"), 1, "one merchant webhook says why")
    AssertTrue(InStr(wh.sent[wh.sent.Length].desc, "fishing spot"), "says the player is still at the fishing spot")
    ; the panel gone (the teleport moved the player) and still no dialog: as before
    io2 := QmIO()
    wh2 := QmWh()
    shop2 := QmShop(io2, ["Lucky Potion", "", "", "", ""])
    shop2.dialog := false
    t2 := QmMerchTask(Map("Jester", [Map("name", "Lucky Potion", "qty", 1)], "Mari", []), shop2, io2, wh2)
    t2.Notify("Jester")
    t2.Run(SchedCtx())
    AssertEq(wh2.Count("errors"), 1, "reported as before")
}

Test_Merchant_InventoryClosedAndChecked() {
    ; nothing found: the inventory's tabs still read after the first close click -> clicked again
    wants := Map("Mari", [], "Jester", [])
    io := QmIO()
    wh := QmWh()
    ocr := (x, y, w, h, scale := 1) => (x = 20 && y = 85) ? (QmCountMoves(io, "move 100,100") = 1 || QmCountMoves(io, "move 100,100") = 2 ? "Gears   Items" : "") : ""
    t := MerchantTask({cfg: QmCfg(, Map("merchants", wants)), io: io, webhook: wh, cal: QmMerchCal(), ocr: ocr, pixel: (*) => true})
    c := t._InvCal()
    AssertEq(t._Teleport(c, SchedCtx()), false, "not used")
    AssertEq(QmCountMoves(io, "move 100,100"), 3, "opened once, then closed with a second click after the check")
    AssertEq(wh.Count("errors"), 1, "reported")
}

QmCountMoves(io, text) {
    n := 0
    for e in io.log
        n += (e = text) ? 1 : 0
    return n
}

Test_Merchant_EPressedAgainUntilHerDialogShows() {
    ; the first E lands before her prompt: her name shows only after the second
    io := QmIO()
    ocr := (x, y, w, h, scale := 1) => (x = MerchantTask.Layout.dialogName.x && y = MerchantTask.Layout.dialogName.y) ? (QmCountMoves(io, "down e") >= 2 ? "Mori" : "") : ""
    t := MerchantTask({cfg: QmCfg(), io: io, webhook: QmWh(), cal: QmMerchCal(), ocr: ocr, pixel: (*) => true})
    AssertEq(t._OpenDialog("Mari", SchedCtx()), 1, "dialog seen after E again")
    AssertEq(QmCountMoves(io, "down e"), 2, "E pressed twice")
    ; never: DialogTries presses, then 0
    io2 := QmIO()
    t2 := MerchantTask({cfg: QmCfg(), io: io2, webhook: QmWh(), cal: QmMerchCal(), ocr: (x, y, w, h, scale := 1) => "", pixel: (*) => true})
    AssertEq(t2._OpenDialog("Mari", SchedCtx()), 0, "not seen")
    AssertEq(QmCountMoves(io2, "down e"), MerchantTask.DialogTries, "E pressed DialogTries times")
    ; her name never reads but her Leave button does (GRAVEYARD, live
    ; 2026-11-15): the dialog is open
    io3 := QmIO(), lv := MerchantTask.Layout.leave, bb := MerchantTask.ButtonBox
    t3 := MerchantTask({cfg: QmCfg(), io: io3, webhook: QmWh(), cal: QmMerchCal(), pixel: (*) => true
        , ocr: (x, y, w, h, scale := 1) => (x = lv.x + bb.dx && y = lv.y + bb.dy) ? "Leave" : ""})
    AssertEq(t3._OpenDialog("Jester", SchedCtx()), 1, "open by her Leave button")
    AssertEq(QmCountMoves(io3, "down e"), 1, "no more E presses")
}

Test_Merchant_WaitsForHerButtonsAndLeavesBeforeTheReset() {
    ; clip 2026-10-26: Open was clicked ~5 s before her buttons existed, the
    ; visit gave up and respawned with her dialog open (it stayed on screen)
    wants := Map("Mari", [Map("name", "Lucky Potion", "qty", 1)], "Jester", [])
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "Speed Potion", "Mixed Potion", "Fortune Spoid I", "Gear B"])
    t := QmMerchTask(wants, shop, io, wh)
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 1, "visited")
    L := MerchantTask.Layout
    iSkip := io.Index("move " L.skip.x "," L.skip.y)
    iOpen := io.Index("move " L.open.x "," L.open.y)
    AssertTrue(iSkip > 0 && iOpen > iSkip, "skip her line first, Open only once its button reads")
    iLeave := io.Index("move " L.leave.x "," L.leave.y)
    iEsc := io.Index("down Esc")
    AssertTrue(iLeave > iOpen, "her dialog is left after shopping")
    AssertTrue(iEsc = 0 || iEsc > iLeave, "never a reset before Leave")
    ; her buttons never show: nothing opened, she is left, then the reset
    io2 := QmIO()
    wh2 := QmWh()
    shop2 := QmShop(io2, ["Lucky Potion", "Speed Potion", "Mixed Potion", "Fortune Spoid I", "Gear B"])
    t2 := MerchantTask({cfg: QmCfg(, Map("merchants", wants)), io: io2, webhook: wh2, cal: QmMerchCal()
        , ocr: (x, y, w, h, scale := 1) => (x = L.open.x + MerchantTask.ButtonBox.dx) ? "" : shop2.Ocr(x, y, w, h, scale)})
    t2.Notify("Mari")
    AssertEq(t2.Run(SchedCtx()), 0, "not visited")
    AssertEq(io2.Index("move " L.open.x "," L.open.y), 0, "Open never clicked blind")
    AssertTrue(io2.Index("move " L.leave.x "," L.leave.y) > 0, "Leave clicked")
    AssertTrue(wh2.Count("errors") >= 1, "reported")
}

Test_Merchant_JesterClipReads() {
    ; OCR of Jester's shop (clip 2026-10-26): the game font reads "g" as "o"
    tabs := ["Stronge Potion I", "Speed Potion", "LucI<Y Potion", "Rune of Everythino", "Heavenly Potion"]
    AssertEq(MerchantTask.FindTab(tabs, "Rune of Everything"), 4, "Everythino = Everything")
    AssertEq(MerchantTask.FindTab(tabs, "Strange Potion I"), 1, "Stronge = Strange")
    AssertEq(MerchantTask.FindTab(tabs, "Lucky Potion"), 3, "LucI<Y = Lucky")
    AssertEq(MerchantTask.FindTab(tabs, "Oblivion Potion"), 0, "not sold: no near match")
    AssertEq(MerchantTask.FindTab(["Speed Potion", "Seed Potion"], "Steed Potion"), 0, "two tabs as close: none")
    AssertTrue(MerchantTask.TitleNames("Rune of Everythino I Mythic", "Rune of Everything"), "title with a misread letter")
    AssertTrue(!MerchantTask.TitleNames("Heavenly Potion I Legendary", "Rune of Everything"), "another title")
    ; the real read of jester_shop's title: the "|" separator reads as "I"
    AssertTrue(MerchantTask.TitleNames("Stronge Potion I I Uncommon", "Strange Potion I"), "tier I title, separator read as I")
    AssertTrue(!MerchantTask.TitleNames("Stronge Potion I I Uncommon", "Strange Potion II"), "tier I title is not II")
    AssertTrue(RegExMatch("Leuve", MerchantTask.LeaveRe) > 0, "Jester's Leave reads 'Leuve'")
    AssertEq(MerchantTask.Stock("Stocl< Left: 20"), 20, "stock")
}

Test_Merchant_TeleporterNeverUsesAnotherItem() {
    wants := Map("Mari", [Map("name", "Lucky Potion", "qty", 1, "x", 700, "y", 800)], "Jester", [])
    ; the search shows a potion first (no teleporter owned): Use never clicked
    io := QmIO()
    wh := QmWh()
    t := MerchantTask({cfg: QmCfg(, Map("merchants", wants)), io: io, webhook: wh, cal: QmMerchCal()
        , ocr: QmTeleOcr(io, "Lucky`nPotion", "Gives you [Lucky]"), pixel: (*) => true})
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 0, "no visit")
    AssertEq(io.Index("move 130,130"), 0, "Use never clicked")
    AssertEq(io.Index("down e"), 0, "no merchant talk")
    AssertEq(wh.Count("errors"), 1, "reported")
    AssertTrue(io.log[io.log.Length - 1] = "move 100,100" || io.Index("move 100,100") > 0, "inventory closed again")
    ; the tile says teleporter but the selected item's description does not (stale selection)
    io2 := QmIO()
    wh2 := QmWh()
    t2 := MerchantTask({cfg: QmCfg(, Map("merchants", wants)), io: io2, webhook: wh2, cal: QmMerchCal()
        , ocr: QmTeleOcr(io2, "Merchant`nTeleporter", "Gives you [Heavenly] for 1 roll"), pixel: (*) => true})
    t2.Notify("Mari")
    t2.Run(SchedCtx())
    AssertEq(io2.Index("move 130,130"), 0, "Use never clicked without the teleporter description")
    AssertEq(wh2.Count("errors"), 1, "reported")
}

; The teleporter was never used (none owned, a misread tile): nothing moved,
; so there is no dialog to leave and no respawn. A respawn there dragged the
; character off the fishing spot and cost a full re-path trip.
Test_Merchant_TeleporterNotUsedMeansNoRespawn() {
    wants := Map("Mari", [Map("name", "Lucky Potion", "qty", 1)], "Jester", [])
    io := QmIO()
    wh := QmWh()
    t := MerchantTask({cfg: QmCfg(, Map("merchants", wants)), io: io, webhook: wh, cal: QmMerchCal()
        , ocr: QmTeleOcr(io, "Lucky`nPotion", "Gives you [Lucky]"), pixel: (*) => true})
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 0, "no visit")
    AssertEq(io.Index("move 130,130"), 0, "Use never clicked")
    AssertEq(io.Index("down Esc"), 0, "no respawn: nothing moved")
    AssertEq(io.Index("down r"), 0, "no respawn reset key")
}

; ---- no blind clicks (live 2026-11-02: a click went through a panel into
; the world and opened Roblox's "Buy Robux and item" prompt) ---------------

QmSaid(logs, text) {
    for l in logs
        if InStr(l, text)
            return true
    return false
}

QmPromptReported(wh) {
    for x in wh.sent
        if (x.event = "errors" && InStr(x.title, "Purchase prompt"))
            return true
    return false
}

Test_Merchant_InventoryNotOpenNothingClicked() {
    ; the inventory button does nothing: its tabs never read, so the Items
    ; tab, the search box, a tile and Use are never clicked blind
    io := QmIO()
    wh := QmWh()
    logs := []
    t := MerchantTask({cfg: QmCfg(, Map("merchants", Map("Mari", [Map("name", "Lucky Potion")], "Jester", []))), io: io
        , webhook: wh, cal: QmMerchCal(), log: (s) => logs.Push(s)
        , ocr: (x, y, w, h, scale := 1) => (x = 200) ? "Merchant`nTeleporter" : (x = 300) ? "Teleports you" : ""})
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 0, "no visit")
    AssertEq(QmCountMoves(io, "move 100,100"), 1, "inventory button clicked once")
    for p in ["110,110", "120,120", "250,215", "130,130"]
        AssertEq(io.Index("move " p), 0, p " never clicked with the inventory shut")
    AssertEq(io.Index("down e"), 0, "no merchant talk")
    AssertEq(wh.Count("errors"), 1, "reported")
    AssertTrue(QmSaid(logs, "inventory is not open"), "logged why")
}

Test_Merchant_PurchasePromptStopsTheTeleport() {
    wants := Map("Mari", [Map("name", "Lucky Potion", "qty", 1)], "Jester", [])
    ; a prompt shows after the tile click: Use is never clicked, Esc closes it
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "", "", "", ""])
    shop.promptAfter := "move 250,215"
    t := QmMerchTask(wants, shop, io, wh)
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 0, "no visit")
    AssertEq(io.Index("move 130,130"), 0, "Use never clicked")
    AssertTrue(io.Index("down Esc") > io.Index("move 250,215"), "closed with Esc")
    AssertEq(io.Index("down e"), 0, "no merchant talk")
    AssertTrue(QmPromptReported(wh), "reported")
    ; a prompt right after Use: closed, no merchant talk
    io2 := QmIO()
    wh2 := QmWh()
    shop2 := QmShop(io2, ["Lucky Potion", "", "", "", ""])
    shop2.promptAfter := "move 130,130"
    t2 := QmMerchTask(wants, shop2, io2, wh2)
    t2.Notify("Mari")
    AssertEq(t2.Run(SchedCtx()), 0, "no visit")
    AssertTrue(io2.Index("down Esc") > io2.Index("move 130,130"), "closed with Esc after Use")
    AssertEq(io2.Index("down e"), 0, "no merchant talk after a prompt")
    AssertTrue(QmPromptReported(wh2), "reported")
}

; a purchase prompt up when Purchase is due (it lies inside the prompt's
; area): Esc, never the Purchase click (it could press Buy and spend Robux)
Test_Merchant_NoPurchaseClickUnderAPrompt() {
    L := MerchantTask.Layout
    wants := Map("Mari", [Map("name", "Lucky Potion", "qty", 1)], "Jester", [])
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "", "", "", ""])
    shop.promptAfter := "move " L.qty.x "," L.qty.y
    t := QmMerchTask(wants, shop, io, wh)
    t.Notify("Mari")
    t.Run(SchedCtx())
    AssertTrue(io.Index("move " L.qty.x "," L.qty.y) > 0, "got to the amount box")
    AssertEq(io.Index("move " L.buy.x "," L.buy.y), 0, "Purchase never clicked")
    AssertTrue(io.Index("down Esc") > io.Index("move " L.qty.x "," L.qty.y), "the prompt closed with Esc")
    AssertTrue(QmPromptReported(wh), "reported")
    AssertTrue(InStr(wh.sent[wh.sent.Length].desc, "not bought (a Roblox purchase prompt was up"), "the summary says why")
}

Test_Merchant_ShopClosedOnlyWhileItsTitleReads() {
    L := MerchantTask.Layout
    wants := Map("Mari", [Map("name", "Lucky Potion", "qty", 1)], "Jester", [])
    ; the shop is gone after Purchase (its title no longer reads): X never clicked
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "", "", "", ""])
    logs := []
    t := MerchantTask({cfg: QmCfg(, Map("merchants", wants)), io: io, webhook: wh, cal: QmMerchCal(), log: (s) => logs.Push(s)
        , ocr: (x, y, w, h, scale := 1) => (x = L.title.x && y = L.title.y && io.Index("move " L.buy.x "," L.buy.y)) ? "" : shop.Ocr(x, y, w, h, scale)})
    t.Notify("Mari")
    t.Run(SchedCtx())
    AssertTrue(io.Index("move " L.buy.x "," L.buy.y) > 0, "bought")
    AssertEq(io.Index("move " L.close.x "," L.close.y), 0, "X never clicked without the shop")
    AssertTrue(QmSaid(logs, "shop is not open"), "logged why")
    ; a prompt after X: closed with Esc and reported
    io2 := QmIO()
    wh2 := QmWh()
    shop2 := QmShop(io2, ["Lucky Potion", "", "", "", ""])
    shop2.promptAfter := "move " L.close.x "," L.close.y
    t2 := QmMerchTask(wants, shop2, io2, wh2)
    t2.Notify("Mari")
    t2.Run(SchedCtx())
    AssertTrue(io2.Index("down Esc") > io2.Index("move " L.close.x "," L.close.y), "closed with Esc after X")
    AssertTrue(QmPromptReported(wh2), "reported")
}

; live 2026-11-10: the title read 'Mori's sho' and her shop was left open
Test_Merchant_ShopTitleReadsWhenCut() {
    AssertTrue(RegExMatch("Mari's Shop", MerchantTask.ShopRe) > 0, "full title")
    AssertTrue(RegExMatch("Mori's sho", MerchantTask.ShopRe) > 0, "cut and misread")
    AssertTrue(RegExMatch("Jester's Shap", MerchantTask.ShopRe) > 0, "a for o")
    AssertTrue(RegExMatch("Mori's stin", MerchantTask.ShopRe) > 0, "h read as t")
    AssertTrue(RegExMatch("Mori•s$hop", MerchantTask.ShopRe) > 0, "S read as $")
    AssertTrue(RegExMatch("Morl s stib", MerchantTask.ShopRe) > 0, "apostrophe lost (live 2026-11-10 18:33)")
    AssertEq(RegExMatch("Open", MerchantTask.ShopRe), 0, "dialog Open button")
    AssertEq(RegExMatch("Mari", MerchantTask.ShopRe), 0, "no shop word")
    AssertEq(RegExMatch("Leave", MerchantTask.ShopRe), 0, "dialog button")
}

; live 2026-11-10: no chat reads during a hunt (minutes), the old line was
; still in the chat each time and Mari was re-queued after every hunt
Test_ChatWatch_LongGapWithoutReadsIsNoAbsence() {
    clock := QmClock(0)
    text := "Mari has arrived"
    cw := ChatWatch({io: QmIO(), cal: QmCal(, Map("chat_rect", {x: 10, y: 20, w: 400, h: 200})), ocr: (*) => text, now: () => clock.Now()})
    AssertEq(cw.Check().Length, 1, "first sighting")
    for t in [200000, 500000, 900000] {
        clock.t := t
        AssertEq(cw.Check().Length, 0, "same line, reads " t " ms apart: no re-report")
    }
    ; one bad read is not enough either
    text := "", clock.t += 5000, cw.Check()
    text := "chat", clock.t += 200000, cw.Check()
    text := "Mari has arrived", clock.t += 5000
    AssertEq(cw.Check().Length, 0, "absent from 1 read only")
    ; gone from 2 reads and > 120 s, then back: a new arrival
    text := "chat", clock.t += 5000, cw.Check()
    clock.t += 5000, cw.Check()
    text := "Mari has arrived", clock.t += 130000
    AssertEq(cw.Check().Length, 1, "really gone, then back: reported")
}

; live 2026-11-11: an hour-old "Mari has arrived" in the chat sent the macro
; to Mari (a Merchant Teleporter used) at every start
Test_ChatWatch_OldLineAtStartIsNotVisited() {
    clock := QmClock(0)
    text := "Mari has arrived"
    cw := ChatWatch({io: QmIO(), cal: QmCal(, Map("chat_rect", {x: 10, y: 20, w: 400, h: 200})), ocr: (*) => text, now: () => clock.Now(), startOld: true})
    text := "[Tip]: nothing yet"
    AssertEq(cw.Check().Length, 0, "the first read misses the line")
    text := "Mari has arrived"
    clock.t += 10000
    AssertEq(cw.Check().Length, 0, "a later read sees the old line: still not visited")
    clock.t += 10000
    AssertEq(cw.Check().Length, 0, "still the same line")
    ; she leaves the chat, then really arrives again
    text := "[Tip]: something else"
    Loop 3 {
        clock.t += 60000
        cw.Check()
    }
    text := "Mari has arrived"
    clock.t += 10000
    AssertEq(cw.Check().Length, 1, "a new arrival after it: visited")
    ; Rebase (a new Start): the line on screen now is old again
    cw.Rebase()
    clock.t += 300000
    AssertEq(cw.Check().Length, 0, "after a restart: old again")
}

; 1366x768 (live 2026-11-11): the game's "Potion Auto Added" toast (fixed
; px, bottom right) sat over the Accept button for a few seconds: every
; button read "", so unticked quests were never dismissed. The button is
; read again until the toast goes.
Test_Quests_ButtonCoveredByAToastIsReadAgain() {
    board := QmBoard([["River Angler`nCatch fish", "Accept"]])
    board.toast := 3
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    AssertEq(m.t.Run(SchedCtx()), 1, "dismissed once the toast went")
    AssertEq(board.q.Length, 0, "off the board")
    found := false
    for l in m.logs
        found := found || InStr(l, "button: accept")
    AssertTrue(found, "the button read in the end")
}

; 2026-11-11 06:58 (1920x1080): a fishing line left out when the macro was
; stopped and started again: its Fishing Failed card came up during the walk,
; E did nothing under it, and an E after it closed cast Eden's dash. The card
; is closed before E.
Test_Quests_CardOverTheBoardIsClosedBeforeE() {
    board := QmBoard([["River Angler`nCatch fish", "Accept"]])
    board.closed := true
    cleared := 0
    m := ""
    board.cards := (ctx) => (board.closed ? (cleared++, board.closed := false, true) : false)
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    AssertEq(m.t.Run(SchedCtx()), 1, "the board read")
    AssertEq(cleared, 1, "the card closed once")
    AssertEq(QmCountLog(m.io, "down e"), 1, "E once")
    AssertTrue(m.io.Index("down e") > 0, "E pressed")
}

QmCountLog(io, entry) {
    n := 0
    for e in io.log
        n += (e = entry)
    return n
}

; 2560x1440 (live 2026-11-11): Eden's skill list lies over the buttons for
; good; the toast re-read waited 4 s on every quest. A read of the skill
; names stops the re-reads.
Test_Quests_SkillListOverTheButtonIsNotReadAgain() {
    board := QmBoard([["River Angler`nCatch fish", "Taunt Darkmatter Barrage"]])
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    m.t.Run(SchedCtx())
    AssertEq(board.btnReads, 1, "the button read once")
    AssertEq(board.q.Length, 1, "never dismissed blind")
}

Test_Quests_EmptyButtonIsStillReadAgain() {
    board := QmBoard([["River Angler`nCatch fish", ""]])
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    m.t.Run(SchedCtx())
    AssertEq(board.btnReads, 1 + QuestsTask.ButtonTries, "nothing read: read again (a toast)")
}

; 2560x1440 (live 2026-11-11): under Eden's skill list the button read
; 'Accep t': an unticked quest was never dismissed
Test_Quests_AcceptSplitByTheSkillList() {
    board := QmBoard([["River Angler`nCatch fish", "Accep t"]])
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    AssertEq(m.t.Run(SchedCtx()), 1, "read as Accept: dismissed")
    AssertEq(board.q.Length, 0, "off the board")
}

; 2026-11-11 (live, several sizes): a walk missed the board (another
; player's boat, a card after a stop mid-cast) and quests waited 30 minutes.
; The board not open gets one more respawn + walk + E.
Test_Quests_MissedBoardIsWalkedToOnceMore() {
    board := QmBoard([["River Angler`nCatch fish", "Accept"]])
    board.closed := true
    board.opensOnE := 2
    logs := []
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1), , logs)
    AssertEq(m.t.Run(SchedCtx()), 1, "the board read on the second walk")
    AssertEq(QmCountLog(m.io, "down e"), 2, "E twice")
    found := false
    for l in logs
        found := found || InStr(l, "walking there once more")
    AssertTrue(found, "logged")
    ; never opens: two walks, then it gives up
    board2 := QmBoard([["River Angler`nCatch fish", "Accept"]])
    board2.closed := true
    m2 := QmBoardTask(board2, Map("quests.dismissDisabled", 1))
    AssertEq(m2.t.Run(SchedCtx()), 0, "nothing done")
    AssertEq(QmCountLog(m2.io, "down e"), 2, "two tries only")
}

Test_Quests_SkillListFragmentsStopTheReReads() {
    for t in ["rkmot", "vugrkmot Re", "Taunt", "Darkmatter Barrage"]
        AssertTrue(RegExMatch(t, QuestsTask.SkillRe) > 0, "'" t "' is the skill list (live 2560x1440)")
    for t in ["", "Accep t", "Claim Rewards"]
        AssertTrue(!RegExMatch(t, QuestsTask.SkillRe), "'" t "' is not")
}

; 2560x1440 (live 2026-11-11): Eden's skill list over the button read
; 'rkmot'; its green word alone read 'Accevi'
Test_Quests_GreenWordUnderTheSkillList() {
    board := QmBoard([["River Angler`nCatch fish", "rkmot"]])
    board.green := "Accevi"
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    AssertEq(m.t.Run(SchedCtx()), 1, "read as Accept: dismissed")
    board2 := QmBoard([["Mythic Aura Hunt`nRoll 1 Mythic aura", "rkmot"]])
    board2.green := "Cloim Re"
    m2 := QmBoardTask(board2, Map("quests.dismissDisabled", 1))
    m2.t.Run(SchedCtx())
    ; (the fake board keeps a quest whose button word is no Claim: "not finished yet")
    AssertTrue(m2.io.Moved(100, 200) && !m2.io.Moved(300, 400), "read as Claim: the Claim spot pressed, never dismissed")
    board3 := QmBoard([["River Angler`nCatch fish", "rkmot"]])
    m3 := QmBoardTask(board3, Map("quests.dismissDisabled", 1))
    AssertEq(m3.t.Run(SchedCtx()), 0, "no green word: never dismissed blind")
}

; ---- 2026-11-18: the night's misreads ----------------------------------------

; A board whose Claim Rewards does nothing (the quest is not finished yet)
class QmBoardUnfinished extends QmBoard {
    Click(x, y) {
        if (x = 100 && y = 200)
            return
        super.Click(x, y)
    }
}

; A button box like the board's: dark fill, a word of one colour (~9%)
QmButtonPx(colour, w, h) {
    c := (colour = "green") ? 0x22E050 : (colour = "red") ? 0xF05050 : (colour = "none") ? 0x1A1612 : 0xF5E23A
    out := []
    Loop w * h
        out.Push(Mod(A_Index, 11) = 0 ? c : 0x1A1612)
    return out
}

Test_Quests_ButtonWordsOfTheNight() {
    ; live 2026-11-18 (2560x1440): the button halves read for Accept, and
    ; Claim Rewards cut at the box's left edge (real frames day1118)
    for t in ["ccep", "cc:eap", "AcceOVrl<", "AccegL", "-xcceel", "Accevi", "Accep t", "Accept"]
        AssertEq(QuestsTask.WordOf(t), "accept", "'" t "' is Accept")
    for t in ["aim Rewords", "loim Rewords", "loim Re%ords", "aim Re'..ords", "aim Revvrds", "loim Rev+ords", "Cloim Rewords", "CIoim"]
        AssertEq(QuestsTask.WordOf(t), "claim", "'" t "' is Claim Rewards")
    ; never Accept: what else sits on that spot
    for t in ["", "Dismiss", "Taunt Darkmatter Barrage", "rkmot", "orkrnotl", "Nothingness Impale", "Deadeye Voidrush"]
        AssertTrue(QuestsTask.WordOf(t) != "accept", "'" t "' is no Accept")
    ; the game said the board is empty: 'Ouests' (06:07)
    AssertTrue(RegExMatch("No Ouests to are in every", QuestsTask.NoQuestRe) > 0, "'No Ouests' is the empty board")
    AssertTrue(!RegExMatch("Potion Auto Adde Impale", QuestsTask.NoQuestRe), "the potion toast is not")
}

Test_QuestMatch_GameFontKAndA() {
    ; 'Hell Breol<through' (04:18 - 05:20): no match, left alone each visit
    m := QuestMatch.Match("Hell Breol<through`nObjects", Config._DefQuests())
    AssertEq(IsObject(m) ? m.name : "", "Breakthroughs", "'Breol<through' is Breakthroughs")
    AssertEq(QuestMatch.Norm("LucI<y"), "lucky", "I< is k")
    AssertEq(QuestMatch.Norm("Collect 10 Lucl" Chr(0xAB) "y Potions"), "collect 10 lucky potions", "l + U+00AB is k (09:55)")
    m := QuestMatch.Match("Delivery II", Config._DefQuests())
    AssertEq(IsObject(m) ? m.name : "", "Delivery II", "Delivery II stays II")
}

; Real frames (day1118 09:25, 2560x1440, crops x 2000.., y 1000..): the
; button's colour decides when its words do not read
QmSeq(from, n) {
    out := []
    Loop n
        out.Push(from + A_Index - 1)
    return out
}
QmButtonFrame(name, pt, ox := 2000, oy := 1000) {
    g := MatchFileGrab(A_ScriptDir "\screens\" name ".jpg")
    b := QuestsTask.Button
    out := []
    for row in g.Call(pt.x + b.dx - ox, pt.x + b.dx - ox + b.w - 1, QmSeq(pt.y + b.dy - oy, b.h))
        for c in row
            out.Push(c)
    return out
}
QmColourOf(name, ox := 2000, oy := 1000) {
    return QuestsTask.ButtonColour(QmButtonFrame(name, {x: 2169, y: 1081}, ox, oy), QmButtonFrame(name, {x: 2371, y: 1086}, ox, oy))
}
Test_Quests_ButtonColourRealFrames() {
    pt := {x: 2169, y: 1081}            ; the live quest_accept (quest_dismiss 2371,1086)
    AssertEq(QmColourOf("quest_button_claim_1440"), "claim", "Claim Rewards: yellow")
    AssertEq(QmColourOf("quest_button_claim_toast_1440"), "claim", "under the Quest Accepted toast: yellow")
    AssertEq(QmColourOf("quest_button_accept_1440"), "accept", "Accept: green, Dismiss red beside it")
    ; 11:27 (Eden's skill list over the buttons): Snowy Breakthrough's
    ; Claim Rewards dimmed under it, Resonance's Accept under it, and under
    ; it plus the Potion Auto Added toast (too faint: left alone)
    AssertEq(QmColourOf("quest_button_claim_skills_1440"), "claim", "dim yellow under the skill list: Claim")
    AssertEq(QmColourOf("quest_button_accept_skills_1440"), "accept", "green under the skill list: Accept")
    AssertEq(QmColourOf("quest_button_accept_skills_toast_1440"), "", "under the skill list and a toast: unknown")
    ; 10:07: no board, a bright green wall behind the skill list: never Accept
    AssertEq(QmColourOf("quest_button_none_greenwall_1440"), "", "green wall, no Dismiss red: no verdict")
    AssertEq(QuestsTask.ButtonColour(QmButtonFrame("quest_button_accept_1440", pt)), "", "green without the Dismiss box: no Accept")
    b := QuestsTask.Button
    box := {x: pt.x + b.dx, y: pt.y + b.dy, w: b.w, h: b.h}
    for f in ["quest_button_claim_1440", "quest_button_claim_toast_1440"]
        AssertEq(QuestsTask.WordOf(ScrCropRead(f, box, 2000, 1000)), "claim", f ": the words read Claim")
    AssertEq(QuestsTask.WordOf(ScrCropRead("quest_button_accept_1440", box, 2000, 1000)), "accept", "the words read Accept")
    ; a world without the board (grass, sand, a shop): never a verdict
    for f in ["mari_day_dialog", "daily_quests_reroll_user_upscaled", "inventory_open_day", "daily_rewards_claim_1440", "ugc_shop_windy", "aura_selected_dutchman", "world_day"]
        AssertEq(QmColourOf(f, 0, 0), "", f ": no button colour")
}

; live 2026-11-18 09:51 - 09:57 (2560x1440, crops x 2000.., y 1040..): the
; board was empty, but its "No Quests" notification lies under Eden's skill
; list: the plain read gave 'Cut Into Nothing Impole' and the board was walked
; to twice. Its white words alone (NoticeInk) read the small line.
Test_Quests_NoQuestsUnderTheSkillListRealFrames() {
    n := {x: 2041, y: 1080, w: 497, h: 136}            ; the live notify_rect
    rd := (f, ink := 0) => Ocr.ReadFile(A_ScriptDir "\screens\" f ".jpg", n.x - 2000, n.y - 1040, n.w, n.h, ink ? 2 : 1, ink)
    AssertTrue(!RegExMatch(rd("quest_notify_noquests_skills_1440"), QuestsTask.NoQuestRe), "the plain read misses it (as live)")
    k := rd("quest_notify_noquests_skills_1440", QuestsTask.NoticeInk)
    AssertTrue(RegExMatch(k, QuestsTask.NoQuestRe) > 0, "the white words read the empty board: '" k "'")
    for f in ["quest_notify_skills_1440", "quest_button_claim_1440", "quest_button_accept_1440", "quest_button_claim_toast_1440"] {
        AssertTrue(!RegExMatch(rd(f), QuestsTask.NoQuestRe), f ": no empty board (plain)")
        AssertTrue(!RegExMatch(rd(f, QuestsTask.NoticeInk), QuestsTask.NoQuestRe), f ": no empty board (white words)")
    }
    ; 10:07: a scrap off a house sign ('lil') was taken as the board open
    AssertTrue(!QuestsTask.PanelUp("lil") && !QuestsTask.PanelUp("") && !QuestsTask.PanelUp("i`n-"), "scraps are no board")
    AssertTrue(QuestsTask.PanelUp("Windy Breakthrough`nObjects`n- Roll o biom") && QuestsTask.PanelUp("0bjects") && QuestsTask.PanelUp("Delivery II"), "the panel is")
    ; the task: one E, logged as an empty board
    board := QmBoard([])
    board.notify := "Cut Into Nothing Impole"
    board.green := "Cut Into Nothing`n-JT111Ere g no queguuo gee. (Lluegug ore creoueo rn every I nour)"
    m := QmBoardTask(board)
    AssertEq(m.t.Run(SchedCtx()), 0, "no actions")
    AssertEq(QmCountLog(m.io, "down e"), 1, "E once: not walked to again")
    AssertTrue(InStr(m.logs[m.logs.Length], "no quests right now"), "logged as an empty board")
}

Test_Quests_ButtonColourDecidesWhenTheWordsDoNot() {
    ; 06:37 an unticked 'Delivery II' (here River Angler) button read '' and
    ; was left: its green Accept dismisses it now
    board := QmBoard([["River Angler`nCatch fish", ""]])
    board.colour := "green"
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1))
    AssertEq(m.t.Run(SchedCtx()), 1, "dismissed by the green button")
    AssertTrue(m.io.Moved(300, 400), "dismiss clicked")
    ; a yellow button that read as Accept: Claim, never Dismiss
    board2 := QmBoard([["Mythic Aura Hunt`nRoll 1 Mythic aura", "ccep"]])
    board2.colour := "yellow"
    m2 := QmBoardTask(board2, Map("quests.dismissDisabled", 1))
    m2.t.Run(SchedCtx())
    AssertTrue(!m2.io.Moved(300, 400), "never dismissed")
    AssertTrue(m2.io.Moved(100, 200), "claimed on the accept spot")
    ; green but no Dismiss red beside it (not the board's buttons): never dismissed
    board4 := QmBoard([["River Angler`nCatch fish", ""]])
    board4.colour := "green", board4.noRed := true
    m4 := QmBoardTask(board4, Map("quests.dismissDisabled", 1))
    AssertEq(m4.t.Run(SchedCtx()), 0, "no red: left alone")
    AssertTrue(!m4.io.Moved(300, 400), "no red: never dismissed")
    ; 11:27: a ticked quest's unread button: only the Accept / Claim spot
    ; is pressed (and said so), never Dismiss
    lg := []
    board5 := QmBoard([["Delivery II`nBring 3 crates", ""]])
    m5 := QmBoardTask(board5, Map("quests.dismissDisabled", 1), , lg)
    m5.t.Run(SchedCtx())
    AssertTrue(m5.io.Moved(100, 200) && !m5.io.Moved(300, 400), "the accept spot only")
    found := false
    for l in lg
        found := found || InStr(l, "button unread")
    AssertTrue(found, "logged as pressed on an unread button")
    ; Claim Rewards on a quest not finished yet: it stays, not reported as claimed
    board6 := QmBoardUnfinished([["Delivery II`nBring 3 crates", "Claim Rewards"]])
    lg6 := []
    m6 := QmBoardTask(board6, , , lg6)
    AssertEq(m6.t.Run(SchedCtx()), 0, "nothing reported")
    found := false
    for l in lg6
        found := found || InStr(l, "not finished yet")
    AssertTrue(found, "said it is not finished")
    ; no colour and no word: still never dismissed blind
    board3 := QmBoard([["River Angler`nCatch fish", ""]])
    m3 := QmBoardTask(board3, Map("quests.dismissDisabled", 1))
    AssertEq(m3.t.Run(SchedCtx()), 0, "left alone")
    AssertTrue(!m3.io.Moved(300, 400), "never dismissed blind")
}

; ---- 2026-11-21: Claim Rewards on a quest not finished (tester log v1.6.1) ----

; Clicks on the Accept / Claim Rewards spot, counted
QmSpotClicks(board) {
    c := {n: 0}
    board.onClick := (x, y) => (c.n += (x = 100 && y = 200) ? 1 : 0)
    return c
}
QmLogged(logs, text) {
    for l in logs
        if InStr(l, text)
            return true
    return false
}
; A board whose Claim Rewards does nothing until .finished is set
class QmBoardBounce extends QmBoard {
    finished := false
    Click(x, y) {
        if (x = 100 && y = 200 && !this.finished) {
            if IsObject(this.onClick)
                this.onClick.Call(x, y)
            return
        }
        super.Click(x, y)
    }
}
; A board whose unread button is Claim Rewards on a finished quest: the click removes it
class QmBoardHiddenClaim extends QmBoard {
    Click(x, y) {
        if (x = 100 && y = 200 && IsObject(this.Cur())) {
            this.q.RemoveAt(this.i)
            this._Clamp()
            return
        }
        super.Click(x, y)
    }
}

Test_Quests_ClaimButtonShowsOnUnfinishedQuestsRealFrame() {
    ; the game shows a lit Claim Rewards on every accepted quest: this frame
    ; is a quest accepted a second ago (the "Quest Accepted" toast under it)
    ; and reads / colours exactly like quest_button_claim_1440. The button
    ; cannot tell a finished quest: only the click does (the quest leaves).
    pt := {x: 2169, y: 1081}
    b := QuestsTask.Button
    box := {x: pt.x + b.dx, y: pt.y + b.dy, w: b.w, h: b.h}
    ; (the toast's grey words are too faint for the OCR; they show in the frame)
    AssertEq(QuestsTask.WordOf(ScrCropRead("quest_button_claim_toast_1440", box, 2000, 1000)), "claim", "its button reads Claim Rewards")
    AssertEq(QmColourOf("quest_button_claim_toast_1440"), "claim", "and is yellow")
    AssertEq(QmColourOf("quest_button_claim_1440"), "claim", "like any Claim Rewards")
}

Test_Quests_BouncedClaimBacksOff() {
    board := QmBoardBounce([["Finding o person`nObjects`n- Find the person", "Claim Rewards"]])
    cfgQ := QmQuestsCfg()
    cfgQ["types"].Push(Map("name", "Other", "enabled", 1, "quests", [Map("name", "Finding a Person", "enabled", 1)]))
    io := QmBoardIO(board)
    wh := QmWh()
    lg := []
    t := QuestsTask({
        cfg: QmCfg("", Map("quests", cfgQ, "routes", QmRoutesData())),
        io: io, webhook: wh, cal: QmBoardCal(), log: (s) => lg.Push(s),
        ocr: (x, y, w, h, scale := 1) => board.Read(x, y, w, h)
    })
    c := QmSpotClicks(board)
    AssertEq(t.Run(SchedCtx()), 0, "visit 1: nothing reported")
    AssertEq(c.n, 1, "visit 1: Claim Rewards pressed once")
    AssertTrue(QmLogged(lg, "pressed Claim Rewards for Finding a Person"), "logged as pressed, not as claimed")
    AssertTrue(!QmLogged(lg, "claimed rewards for"), "never logged as claimed")
    AssertTrue(QmLogged(lg, "not finished yet") && QmLogged(lg, "next try in 60 min"), "said when it is tried again")
    AssertEq(wh.Count("quests"), 0, "no webhook for a claim that did nothing")
    ; the next visits: left alone
    Loop 2 {
        board.closed := false
        AssertEq(t.Run(SchedCtx()), 0, "later visit: nothing")
    }
    AssertEq(c.n, 1, "not pressed again on the next visits")
    AssertTrue(QmLogged(lg, "left Finding a Person alone (accepted, not finished at the last try"), "said why")
    AssertTrue(io.Moved(700, 800), "the board was closed")
    ; the wait is over: tried again, then a longer wait
    key := QuestsTask.Key("Finding a Person")
    AssertEq(QuestsTask.Key("Finding o person"), key, "the title's a / o is one quest")
    t._held[key].until := 0
    board.closed := false
    t.Run(SchedCtx())
    AssertEq(c.n, 2, "tried again after the wait")
    AssertTrue(QmLogged(lg, "next try in 120 min"), "the wait doubles")
    ; finished now: claimed, reported, the wait forgotten
    t._held[key].until := 0
    board.closed := false
    board.finished := true
    AssertEq(t.Run(SchedCtx()), 1, "claimed once finished")
    AssertTrue(InStr(wh.sent[1].desc, "claimed rewards for Finding a Person"), "reported as claimed")
    AssertTrue(QmLogged(lg, "quests: claimed rewards for Finding a Person"), "logged as claimed")
    AssertTrue(!t._held.Has(key), "no wait kept after a claim")
}

Test_Quests_BounceSaysWhatTheGameSaid() {
    lg := []
    board := QmBoardBounce([["Delivery II`nBring 3 crates", "Claim Rewards"]])
    board.notify := "Quest is not  completed yet"
    m := QmBoardTask(board, , , lg)
    m.t.Run(SchedCtx())
    AssertTrue(QmLogged(lg, "the game says 'Quest is not completed yet'"), "the notification is in the log")
    lg2 := []
    board2 := QmBoardBounce([["Delivery II`nBring 3 crates", "Claim Rewards"]])
    board2.notify := "Taunt Darkmatter Barrage"
    m2 := QmBoardTask(board2, , , lg2)
    m2.t.Run(SchedCtx())
    AssertTrue(QmLogged(lg2, "not finished yet") && !QmLogged(lg2, "the game says"), "the skill list is no notification")
}

Test_Quests_SameQuestReadTwoWaysIsOneQuest() {
    ; live 2026-11-20: [1] 'Minnow Rookie' and [2] 'Minnow Rool<ie' on one
    ; board, Claim Rewards pressed on each
    AssertEq(QuestsTask.Key("Minnow Rool<ie"), QuestsTask.Key("Minnow Rookie"), "l< is k")
    AssertEq(QuestsTask.Key("Bosic Hunt"), QuestsTask.Key("Basic Hunt"), "the font's a / o")
    AssertTrue(QuestsTask.Key("Delivery II") != QuestsTask.Key("Resonance"), "other quests differ")
    board := QmBoardBounce([["Minnow Rookie`nCatch fish", "Claim Rewards"]])
    cfgQ := QmQuestsCfg()
    cfgQ["types"].Push(Map("name", "Fish", "enabled", 1, "quests", [Map("name", "Minnow Rookie", "enabled", 1)]))
    flip := {n: 0}
    t := QuestsTask({
        cfg: QmCfg("", Map("quests", cfgQ, "routes", QmRoutesData())),
        io: QmBoardIO(board), webhook: QmWh(), cal: QmBoardCal(), log: (s) => 0,
        ocr: (x, y, w, h, scale := 1) => ((x "," y "," w "," h = board.panel && !board.closed)
            ? (Mod(++flip.n, 2) ? "Minnow Rookie" : "Minnow Rool<ie") "`nCatch fish" : board.Read(x, y, w, h))
    })
    c := QmSpotClicks(board)
    t.Run(SchedCtx())
    AssertEq(c.n, 1, "one press, not one per way the title reads")
}

; A board whose quest title types in: the first TypeReads panel reads after
; the board opens (set .typing before a visit), after a press on the Accept
; spot and after > show only the start of the title
class QmBoardTyping extends QmBoardBounce {
    TypeReads := 3
    typing := 3
    Click(x, y) {
        super.Click(x, y)
        if ((x = 100 && y = 200) || (x = 900 && y = 950))
            this.typing := this.TypeReads
    }
    Read(x, y, w, h) {
        c := this.Cur()
        if (x "," y "," w "," h = this.panel && !this.closed && IsObject(c) && this.typing > 0) {
            n := this.TypeReads - this.typing + 1
            this.typing--
            title := StrSplit(c.text, "`n")[1]
            return SubStr(title, 1, Ceil(StrLen(title) * n / (this.TypeReads + 1))) "`nObjects"
        }
        return super.Read(x, y, w, h)
    }
}

Test_Quests_HalfTypedTitleIsNotAnotherQuest() {
    ; live 2026-11-23 09:48: the title was still typing in when it was read
    ; ('S', 'Storfoll Breokth', 'Storfoll Breokth"ugh'): each part was taken
    ; for another quest, Claim Rewards pressed on a quest held for 120 min
    ; and "claimed rewards" reported twice for a quest that was not finished
    ; (still on the board, held, at 10:21)
    board := QmBoardTyping([["Finding a Person`nObjects`n- Find the person", "Claim Rewards"]])
    cfgQ := QmQuestsCfg()
    cfgQ["types"].Push(Map("name", "Other", "enabled", 1, "quests", [Map("name", "Finding a Person", "enabled", 1)]))
    lg := []
    wh := QmWh()
    t := QuestsTask({
        cfg: QmCfg("", Map("quests", cfgQ, "routes", QmRoutesData())),
        io: QmBoardIO(board), webhook: wh, cal: QmBoardCal(), log: (s) => lg.Push(s),
        ocr: (x, y, w, h, scale := 1) => board.Read(x, y, w, h)
    })
    c := QmSpotClicks(board)
    AssertEq(t.Run(SchedCtx()), 0, "visit 1: nothing claimed")
    AssertEq(c.n, 1, "visit 1: Claim Rewards pressed once, not once per part of the title")
    AssertTrue(!QmLogged(lg, "claimed rewards for"), "never reported as claimed")
    AssertTrue(QmLogged(lg, "Finding a Person is not finished yet"), "the whole title is the quest held")
    board.closed := false, board.typing := board.TypeReads
    t.Run(SchedCtx())
    AssertEq(c.n, 1, "visit 2: the held quest is left alone while its title types in")
    AssertTrue(!QmLogged(lg, "claimed rewards for"), "still never reported as claimed")
    AssertEq(wh.Count("quests"), 0, "no webhook for claims that did nothing")
}

; A board whose first quest's title reads one letter short once the board
; went round past a Dismiss (live 2026-11-23 04:12)
class QmBoardShort extends QmBoardBounce {
    short := false
    Click(x, y) {
        super.Click(x, y)
        if (x = 300 && y = 400)
            this.short := true
    }
    Read(x, y, w, h) {
        t := super.Read(x, y, w, h)
        if (this.short && x "," y "," w "," h = this.panel)
            t := RegExReplace(t, "^Null Breakthrough", "Null Breakthroug")
        return t
    }
}

Test_Quests_TitleReadShortAfterGoingRoundIsTheSameQuest() {
    ; live 2026-11-23 04:12: [2] 'Null Breakthrough' held, [3] Resonance
    ; dismissed, [4] 'Null Breakthroug' (the same quest, one letter short)
    ; pressed and reported claimed; at 04:42 it was still on the board,
    ; unfinished
    lg := []
    board := QmBoardShort([["Null Breakthrough`nObjects`n- Roll in Null", "Claim Rewards"], ["Mythic Aura Hunt`nObjects`n- Roll a Mythic", "Accept"]])
    m := QmBoardTask(board, Map("quests.dismissDisabled", 1), , lg)
    c := QmSpotClicks(board)
    m.t.Run(SchedCtx())
    AssertTrue(QmLogged(lg, "dismissed Mythic Aura Hunt"), "the unticked quest was dismissed")
    AssertEq(c.n, 1, "Claim Rewards pressed once: the short read is the quest already handled")
    AssertTrue(!QmLogged(lg, "claimed rewards for"), "never reported as claimed")
}

Test_Quests_SameQuestFoldsOcrVariants() {
    same := (a, b) => QuestsTask.SameQuest(QuestsTask.Key(a), QuestsTask.Key(b))
    ; the live reads of one quest (2026-11-23)
    AssertTrue(same("Null Breakthroug", "Null Breakthrough"), "a title one letter short")
    AssertTrue(same("Sto foll Breoi" Chr(0xAB) "through", "Storfoll Breakthrough"), "a letter lost, k read i<<")
    AssertTrue(same(Chr(0xDC) "nique Hunt", "Unique Hunt"), "an accented first letter")
    AssertTrue(same("Null Breol<through", "Null Breakthrough"), "the exact fold still holds")
    ; other quests stay apart
    for p in [["Delivery I", "Delivery II"], ["Delivery IV", "Delivery V"], ["Meditation I", "Meditation II"]
        , ["Null Breakthrough", "Hell Breakthrough"], ["Nul", "Null"], ["Basic Aura Hunt", "Mythic Aura Hunt"]
        , ["Windy Breakthrough", "Rainy Breakthrough"], ["S", "Storfoll Breakthrough"], ["Storfoll Breokth", "Storfoll Breakthrough"]]
        AssertTrue(!same(p[1], p[2]), "'" p[1] "' and '" p[2] "' are other quests")
}

Test_Quests_BlindPressIsNotRepeatedEveryVisit() {
    ; 5 "accepted X (button unread ...)" in 24 h: an unread button that
    ; changed nothing waits like a bounced claim
    lg := []
    board := QmBoard([["Delivery II`nBring 3 crates", ""]])
    board.keepAccept := true            ; the button never reads
    m := QmBoardTask(board, , , lg)
    c := QmSpotClicks(board)
    m.t.Run(SchedCtx())
    AssertEq(c.n, 1, "visit 1: the spot pressed once")
    board.closed := false
    AssertEq(m.t.Run(SchedCtx()), 0, "visit 2: nothing")
    AssertEq(c.n, 1, "visit 2: not pressed blind again")
    ; the word reads Accept again: a new quest of that title, accepted at once
    board.closed := false
    board.q[1].button := "Accept"
    AssertEq(m.t.Run(SchedCtx()), 1, "a readable Accept is taken")
    AssertEq(c.n, 2, "pressed")
    ; an unread button whose click removed the quest was Claim Rewards
    board2 := QmBoardHiddenClaim([["Delivery II`nBring 3 crates", ""], ["Resonance`nReach it", "Accepted"]])
    m2 := QmBoardTask(board2)
    AssertEq(m2.t.Run(SchedCtx()), 1, "one action")
    AssertTrue(InStr(m2.wh.sent[1].desc, "claimed rewards for Delivery II") && !InStr(m2.wh.sent[1].desc, "accepted"), "reported as claimed, not accepted")
}

; live 2026-11-21 01:17:34 (2560x1440, crop x 2000.., y 300..): 'Null
; Breakthrough', NOT finished (Claim Rewards was pressed on it and it stayed,
; twice that night). Its panel shows nothing a finished quest would not: a
; lit yellow Claim Rewards, no count and no "completed" in the Objects text.
Test_Quests_UnfinishedQuestPanelRealFrame() {
    f := "quest_claim_unfinished_1440"
    pt := {x: 2169, y: 1081}
    b := QuestsTask.Button
    box := {x: pt.x + b.dx, y: pt.y + b.dy, w: b.w, h: b.h}
    AssertEq(QuestsTask.WordOf(ScrCropRead(f, box, 2000, 300)), "claim", "the unfinished quest's button reads Claim Rewards")
    AssertEq(QmColourOf(f, 2000, 300), "claim", "and is yellow")
    panel := Ocr.ReadFile(A_ScriptDir "\screens\" f ".jpg", 0, 0, 560, 740)
    AssertEq(QuestsTask.Key(panel), QuestsTask.Key("Null Breakthrough"), "the title reads: '" QuestsTask.Title(panel) "'")
    AssertTrue(QuestsTask.PanelUp(panel), "the panel is up")
    AssertTrue(!QuestMatch.IsComplete(panel), "no turn-in wording in the panel")
    AssertTrue(!RegExMatch(panel, "\d\s*/\s*\d"), "no x/y progress count in the panel")
}

; ---- qty "all" (2026-11-22 tester ask: buy the whole stock) -----------------

Test_Merchant_QtyAllParsing() {
    for v in ["all", "ALL", " All ", "max", "Max"] {
        s := MerchantTask.ParseItem(Map("name", "Lucky Potion", "qty", v))
        AssertTrue(s.all, "'" v "' is all")
        AssertEq(s.qty, MerchantTask.MaxQty, "'" v "': MaxQty when the stock does not read")
    }
    s := MerchantTask.ParseItem(Map("name", "Lucky Potion", "qty", 3))
    AssertEq(s.qty "|" s.all, "3|0", "a number works as before")
    AssertEq(MerchantTask.ParseItem(Map("name", "Lucky Potion", "qty", 80)).qty, MerchantTask.MaxQty, "a number clamps to MaxQty")
    AssertEq(MerchantTask.ParseItem(Map("name", "Lucky Potion", "qty", 0)).qty, 1, "0 -> 1")
    AssertEq(MerchantTask.ParseItem(Map("name", "Lucky Potion")).qty, 1, "no qty -> 1")
    s := MerchantTask.ParseItem(Map("name", "Lucky Potion", "qty", "lots"))
    AssertEq(s.qty "|" s.all, "1|0", "other text -> 1, not all")
    s := MerchantTask.ParseItem("Lucky Potion")
    AssertEq(s.qty "|" s.all, "1|0", "a bare string is 1")
    ; the JSON file as a user writes it
    wants := Json.Parse('{"Mari":[{"name":"Lucky Potion","qty":"all"},{"name":"Speed Potion","qty":"MAX"},{"name":"Mixed Potion","qty":4},"Gear B"]}')["Mari"]
    got := ""
    for it in wants {
        s := MerchantTask.ParseItem(it)
        got .= s.name ":" (s.all ? "all" : s.qty) ","
    }
    AssertEq(got, "Lucky Potion:all,Speed Potion:all,Mixed Potion:4,Gear B:1,", "json all / max / number / bare")
}

Test_Merchant_QtyAllBuysTheWholeStock() {
    wants := Map("Mari", [
        Map("name", "Lucky Potion", "qty", "all"),      ; stock 20 -> 20
        Map("name", "Speed Potion", "qty", "Max"),      ; stock unreadable -> MaxQty
        Map("name", "Mixed Potion", "qty", "all")       ; sold out
    ], "Jester", [])
    io := QmIO()
    wh := QmWh()
    logs := []
    shop := QmShop(io, ["Lucky Potion", "Speed Potion", "Mixed Potion", "", ""]
        , Map("Lucky Potion", 20, "Speed Potion", "", "Mixed Potion", 0))
    t := MerchantTask({cfg: QmCfg(, Map("merchants", wants)), io: io, webhook: wh, cal: QmMerchCal()
        , log: (s) => logs.Push(s), ocr: (x, y, w, h, scale := 1) => shop.Ocr(x, y, w, h, scale)})
    shop.maxBtn := false                     ; Set to Max not read: the old typed path
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 1, "one visit")
    L := MerchantTask.Layout
    AssertEq(QmTyped(io, io.Index("move " L.open.x "," L.open.y)), "20" MerchantTask.MaxQty, "typed the stock (20), then MaxQty")
    buys := 0
    for e in io.log
        buys += (e = "move " L.buy.x "," L.buy.y) ? 1 : 0
    AssertEq(buys, 2, "Purchase clicked twice (sold out skipped)")
    d := wh.sent[wh.sent.Length].desc
    AssertTrue(InStr(d, "bought 20 Lucky Potion"), "the whole stock bought")
    AssertTrue(InStr(d, "bought " MerchantTask.MaxQty " Speed Potion"), "MaxQty when the stock did not read")
    AssertTrue(InStr(d, "Mixed Potion: sold out"), "sold out kept")
    seen := ""
    for s in logs
        seen .= s "`n"
    AssertTrue(InStr(seen, "Speed Potion is set to all but neither Set to Max nor its stock read"), "the fallback is logged")
    AssertTrue(InStr(seen, "Lucky Potion is set to all but Set to Max did not read: typing the stock (20)"), "typed-stock fallback logged")
    AssertEq(wh.Count("errors"), 0, "no errors")
}

Test_Merchant_QtyAllPressesSetToMax() {
    ; 2026-11-23, the owner: "all" presses the shop's Set to Max, nothing typed
    wants := Map("Mari", [
        Map("name", "Lucky Potion", "qty", "all"),
        Map("name", "Speed Potion", "qty", "Max")      ; stock unreadable: still Set to Max
    ], "Jester", [])
    io := QmIO()
    wh := QmWh()
    shop := QmShop(io, ["Lucky Potion", "Speed Potion", "", "", ""], Map("Lucky Potion", 20, "Speed Potion", ""))
    t := QmMerchTask(wants, shop, io, wh)
    t.Notify("Mari")
    AssertEq(t.Run(SchedCtx()), 1, "one visit")
    L := MerchantTask.Layout
    mb := L.maxBtn
    pMax := "move " (mb.x + mb.w // 2) "," (mb.y + mb.h // 2)
    nMax := 0, nBuy := 0, iFirstMax := 0, iFirstBuy := 0
    for i, e in io.log {
        if (e = pMax)
            nMax++, iFirstMax := iFirstMax ? iFirstMax : i
        if (e = "move " L.buy.x "," L.buy.y)
            nBuy++, iFirstBuy := iFirstBuy ? iFirstBuy : i
    }
    AssertEq(nMax, 2, "Set to Max pressed for each all item")
    AssertEq(nBuy, 2, "then Purchase for each")
    AssertTrue(iFirstMax && iFirstMax < iFirstBuy, "Set to Max before Purchase")
    AssertEq(io.Index("move " L.qty.x "," L.qty.y), 0, "the amount box never clicked")
    AssertEq(QmTyped(io, io.Index("move " L.open.x "," L.open.y)), "", "nothing typed")
    d := wh.sent[wh.sent.Length].desc
    AssertTrue(InStr(d, "bought 20 Lucky Potion"), "the stock shown is reported")
    AssertTrue(InStr(d, "bought all Speed Potion"), "no stock read: reported as all")
}

Test_Merchant_SetToMaxReadsOnTheRealShop() {
    mb := MerchantTask.Layout.maxBtn
    f := A_ScriptDir "\screens\jester_shop.jpg"
    t := Ocr.ReadFile(f, mb.x, mb.y, mb.w, mb.h, MerchantTask.SmallScale)
    AssertTrue(RegExMatch(t, MerchantTask.MaxRe) > 0, "Set to Max reads on jester_shop.jpg: '" t "'")
    ; the amount box beside it never reads as the button
    q := MerchantTask.Layout.qty
    t2 := Ocr.ReadFile(f, q.x - 230, mb.y, 460, mb.h, MerchantTask.SmallScale)
    AssertEq(RegExMatch(t2, MerchantTask.MaxRe), 0, "the amount box is not Set to Max: '" t2 "'")
}

; the same look-alikes the potion count knows (S = 5, B = 8 or 6) at every
; other number read (2026-12-26, after a user's 'x 7539B')
Test_Ocr_LookAlikeDigitsEverywhere() {
    AssertEq(MerchantTask.Stock("Stock Left: 2S"), 25, "stock: S is 5")
    AssertEq(MerchantTask.Stock("Stock Left: S"), 5, "stock: a lone S")
    AssertEq(MerchantTask.Stock("Stock Left: 1B"), "", "stock: B is 6 or 8, no guess")
    AssertEq(DailyQuestsTask.Count("S"), 5, "quest uses: S is 5")
    AssertEq(DailyQuestsTask.Count("2S"), 25, "quest uses: 2S")
    AssertTrue(RegExMatch("Use S Lucky Potion", DailyQuestsTask.UseRe), "the quest row matches")
    AssertEq(MemoryMatchTask.ParseCooldown("1Sm 4Bs"), 15 * 60 + 48, "cooldown: S and B")
    AssertEq(MemoryMatchTask.ParseCooldown("45S"), 45, "a capital unit S stays a unit")
    AssertEq(MatchLogic.Key("Lucky Potion x2S"), "Lucky Potion|25", "match tile amount")
    AssertEq(MatchLogic.Key("Lucky Potion x1B"), "Lucky Potion|18", "B: the same key on both cards")
}
