#Requires AutoHotkey v2.0
; Tests for lib\tasks\Craft.ahk (fisher potion buying + Stella cauldron) and
; Input.TypeText. Offline: fake io / calibration / pixel / clock / webhook /
; Roblox. Shipped data\coords.json + routes.json are loaded for real.
#Include ..\lib\Json.ahk
#Include ..\lib\Config.ahk
#Include ..\lib\tasks\Craft.ahk

; ---- helpers (names must not start with Test_) -----------------------------

; Input.TypeText types one char per Type() call with a Wait(gap) between
; chars (12b). The fake joins chars of ONE TypeText back into one log line
; ("type Heavenly Potion"): a Type() right after a Type()+Wait() appends.
class CrIO {
    __New() {
        this.log := []
        this._typing := false   ; last io calls were Type(), Wait()
        this._gap := false
    }
    Down(k) => (this._typing := false, this.log.Push("down " k))
    Up(k) => (this._typing := false, this.log.Push("up " k))
    MoveTo(x, y) => (this._typing := false, this.log.Push("move " x "," y))
    ClickHere() => (this._typing := false, this.log.Push("click"))
    Type(text) {
        if (this._typing && this._gap)
            this.log[this.log.Length] .= text
        else
            this.log.Push("type " text)
        this._typing := true
        this._gap := false
    }
    Wheel(dir, n := 1, gapMs := 25) => (this._typing := false, this.log.Push("wheel " dir " " n))
    Wait(ms, ctx := "") {
        if (this._typing && !this._gap && ms = Input.TypeGapMs)
            this._gap := true
        else
            this._typing := false
        return !(IsObject(ctx) && ctx.ShouldStop())
    }
    Count(text, from := 1) {
        n := 0
        i := from
        while (i <= this.log.Length) {
            n += (this.log[i] = text) ? 1 : 0
            i++
        }
        return n
    }
    ; 1-based index of the first entry equal to text at or after `from`, else 0.
    Idx(text, from := 1) {
        i := from
        while (i <= this.log.Length) {
            if (this.log[i] = text)
                return i
            i++
        }
        return 0
    }
    ; Every key pressed was released.
    Balanced() {
        held := Map()
        for e in this.log {
            if (SubStr(e, 1, 5) = "down ")
                held[SubStr(e, 6)] := (held.Has(SubStr(e, 6)) ? held[SubStr(e, 6)] : 0) + 1
            else if (SubStr(e, 1, 3) = "up ") {
                k := SubStr(e, 4)
                held[k] := (held.Has(k) ? held[k] : 0) - 1
            }
        }
        for , n in held
            if (n != 0)
                return false
        return true
    }
}

; CrIO that saves a screen: Shot() is logged ("shot") and gives a path.
class CrShotIO extends CrIO {
    Shot() => (this.log.Push("shot"), A_Temp "\vesper_shot_test.png")
}

class CrCal {
    __New(points, pots, rects := "") {
        this.p := points
        this.pots := pots
        this.r := (rects is Map) ? rects : Map()
    }
    Point(id) => this.p.Has(id) ? this.p[id] : ""
    Rect(id) => this.r.Has(id) ? this.r[id] : ""
    Potions() => this.pots
}

class CrCfg {
    __New(gets, data) {
        this.g := gets
        this.d := data
    }
    Get(path, default := "") => this.g.Has(path) ? this.g[path] : default
    Set(path, value) => this.g[path] := value
    Save() => 0
    Data(name) => this.d.Has(name) ? this.d[name] : Map()
}

class CrWh {
    __New() {
        this.sent := []
    }
    Send(event, title, desc, color := 0, opts := "") {
        this.sent.Push({event: event, title: title, desc: desc})
    }
    Count(event) {
        n := 0
        for s in this.sent
            n += (s.event = event) ? 1 : 0
        return n
    }
    Desc(event) {
        for s in this.sent
            if (s.event = event)
                return s.desc
        return ""
    }
}

class CrRoblox {
    __New(ok := true) {
        this.canFocus := ok
        this.calls := 0
    }
    Focus() {
        this.calls += 1
        return this.canFocus
    }
}

; Pixel fake. Default true. Set(key, seq): seq is a bool or an Array of bools
; returned in order (the last one repeats). key = "x,y".
class CrPx {
    __New() {
        this.seq := Map()
        this.i := Map()
        this.queried := []
        this.cols := Map()
        this.ci := Map()
        this.dyn := Map()       ; key -> () => Bool, used when no Set() sequence
    }
    ; Colors returned by Color(x, y) in order (the last repeats); default 0x101010.
    SetSample(key, list) {
        this.cols[key] := list
        this.ci[key] := 0
    }
    Color(x, y) {
        key := x "," y
        if !this.cols.Has(key)
            return 0x101010
        this.ci[key] := Min(this.ci[key] + 1, this.cols[key].Length)
        return this.cols[key][this.ci[key]]
    }
    Queries(key) {
        n := 0
        for q in this.queried
            n += (q = key) ? 1 : 0
        return n
    }
    Set(key, seq) {
        this.seq[key] := (seq is Array) ? seq : [seq]
        this.i[key] := 0
    }
    Is(x, y, c, tol) {
        key := x "," y
        this.queried.Push(key)
        if !this.seq.Has(key)
            return this.dyn.Has(key) ? this.dyn[key].Call() : true
        this.i[key] := Min(this.i[key] + 1, this.seq[key].Length)
        return this.seq[key][this.i[key]]
    }
}

; ShouldStop turns true after `n` calls; remembers how long the io log was.
class CrStopCtx {
    __New(n, io) {
        this.n := n
        this.calls := 0
        this.io := io
        this.stopAt := -1
    }
    ShouldStop() {
        this.calls += 1
        if (this.calls > this.n) {
            if (this.stopAt < 0)
                this.stopAt := this.io.log.Length
            return true
        }
        return false
    }
}

CrPoints() {
    pt := (x, c) => {x: x, y: 100, color: c}
    return Map(
        "fisher_item_lucky_potion", pt(100, 0x111111),
        "fisher_item_speed_potion", pt(200, 0x111112),
        "fisher_qty", pt(300, 0x111113),
        "fisher_confirm", pt(400, 0x222222),
        "fisher_open_shop", pt(1300, 0x333333),
        "fisher_buy_button", pt(1400, 0x333334),
        "fisher_purchase_close", pt(1500, 0x333335),
        "cauldron_search", pt(700, 0x555555),
        "cauldron_open_recipe", pt(900, 0x555557),
        "cauldron_add_all", pt(1000, 0x555558),
        "cauldron_close", pt(1100, 0x555559)
    )
}

CrRead(name) => Json.Parse(FileRead(A_ScriptDir "\..\data\" name ".json", "UTF-8"))

; Builds a task with fakes. opts (all optional, Map):
;   "gets" Map, "drop" Array of calibration ids to remove, "pots" Array,
;   "cauldron" true -> toggle on + target + recorded cauldron routes,
;   "cauldronRoute"/"returnRoute" -> override those route steps ("DEL" removes the key),
;   "roblox" CrRoblox, "px" CrPx,
;   "lines" (x, y, w, h [, scale]) -> Array of lines with their places (the
;   screen read lib\AutoCal.ahk finds windows by; default none read),
;   "ocrFn" a whole OCR function in place of the fake (a real frame),
;   "toast" false -> no crafted notification latched (default: one is)
;   "points" Map id -> point added to / replacing the recorded points,
;   "shot" true -> the io saves screens (CrShotIO: Shot() logged as "shot")
; -> {t, io, wh, px, rb, cfg}
CrMake(opts := "") {
    if !(opts is Map)
        opts := Map()
    gets := opts.Has("gets") ? opts["gets"] : Map()
    points := CrPoints()
    ; text boxes: cauldron_gui (the "Stella's Workshop" title) OCR "600,90,200,65",
    ; cauldron_result (first result card) "800,100,300,80" (centre 950,140),
    ; stella_dialog (her name) "1200,100,100,30", notify_rect "5,6,70,80"
    rects := Map("notify_rect", {x: 5, y: 6, w: 70, h: 80}
        , "cauldron_gui", {x: 600, y: 100, w: 200, h: 40}
        , "cauldron_result", {x: 800, y: 100, w: 300, h: 80}
        , "fisher_picked_name", {x: 2000, y: 200, w: 400, h: 60})     ; the picked item's name: OCR "2000,200,400,60"
    if (opts.Has("stella") && opts["stella"])
        rects["stella_dialog"] := {x: 1200, y: 100, w: 100, h: 30}
    if (opts.Has("result2") && opts["result2"])          ; second card 90 px lower: card 2 "800,190,300,80", card 3 "800,280,300,80"
        rects["cauldron_result_2"] := {x: 800, y: 190, w: 300, h: 80}
    if (opts.Has("noNotifyRect") && opts["noNotifyRect"])
        rects.Delete("notify_rect")
    if opts.Has("drop")
        for id in opts["drop"] {
            if points.Has(id)
                points.Delete(id)
            if rects.Has(id)
                rects.Delete(id)
        }
    if opts.Has("points")
        for id, v in opts["points"]
            points[id] := v
    pots := opts.Has("pots") ? opts["pots"] : ["Lucky Potion", "Speed Potion"]
    routes := CrRead("routes")
    ; simple distinguishable fisher routes (the shipped ones are checked in Test_Craft_ShippedData)
    for variant in ["vip", "nonvip"] {
        routes[variant]["toShop"] := [["w", "down", 100], ["w", "up", 0], ["e", "down", 50], ["e", "up", 0]]
        routes[variant]["back"] := [["q", "down", 100], ["q", "up", 0]]
    }
    if (opts.Has("cauldron") && opts["cauldron"]) {
        gets["Craft.cauldron"] := 1
        if !gets.Has("Craft.craftTarget")
            gets["Craft.craftTarget"] := "Heavenly Potion"
        routes["cauldron"] := Map("steps", [["a", "down", 100], ["a", "up", 0]])
    }
    for key, name in Map("cauldronRoute", "cauldron", "jakeRoute", "jake_workshop") {
        if !opts.Has(key)
            continue
        if (opts[key] = "DEL")
            (routes.Has(name) && routes.Delete(name))
        else
            routes[name] := Map("steps", opts[key])
    }
    cfg := CrCfg(gets, Map("coords", CrRead("coords"), "routes", routes))
    io := (opts.Has("shot") && opts["shot"]) ? CrShotIO() : CrIO()
    wh := CrWh()
    px := opts.Has("px") ? opts["px"] : CrPx()
    px.dyn["400,100"] := () => CrLast(io, ["move 1400,100"]) > CrLast(io, ["move 1500,100", "move 1945,355", "move 1600,100"])
    rb := opts.Has("roblox") ? opts["roblox"] : CrRoblox()
    ; OCR fake: "1150,65,300,70" is the box around fisher_open_shop (1300,100);
    ; "5,6,70,80" is notify_rect. opts "ocr" Map rect -> text overrides.
    ; Unless overridden, the shop follows the clicks: the Open Shop box reads
    ; "Open Shop" until the shop's X, the name box the potion whose tile was
    ; clicked last (nothing once the shop is closed), and the purchase window
    ; (fisher_confirm pixel "400,100") is up from Buy until its X or the shop's.
    ocrMap := Map("600,90,200,65", "Stella's Workshop"
        , "800,100,300,80", "Heavenly Potion`nThose who take this Potion will be Blessed.")
    if opts.Has("ocr")
        for k, v in opts["ocr"]
            ocrMap[k] := v
    tiles := Map()
    for name in pots {
        id := Calibrate.PotionId(name)
        if points.Has(id)
            tiles["move " points[id].x "," points[id].y] := name
    }
    ; The Fishing Shop's title (CraftTask.ShopTitle) reads from Open Shop
    ; until its X; Captain Flarg's dialog body (CraftTask.DialogBody) from E
    ; until Open Shop, Leave or the shop's X; a Roblox purchase prompt
    ; (Input.PurchaseBox) after the opts "promptAfter" entry until an Esc.
    pa := opts.Has("promptAfter") ? opts["promptAfter"] : ""
    dyn := Map("1150,65,300,70", () => CrLast(io, ["down e"]) > CrLast(io, ["move 1945,355", "move 1600,100"]) ? "Open Shop" : ""
        , "2000,200,400,60", () => CrPicked(io, tiles)
        , "570,325,380,70", () => CrLast(io, ["move 1300,100"]) > CrLast(io, ["move 1945,355", "move 1600,100"]) ? "Fishing Shop" : ""
        , "960,915,940,265", () => CrLast(io, ["down e"]) > CrLast(io, ["move 1300,100", "move 1700,100", "move 1945,355", "move 1600,100"])
            ? "Captain Flarg`nClick to skip" : ""
        , "680,320,1200,800", () => (pa != "" && io.Idx(pa) && !io.Idx("down Esc", io.Idx(pa))) ? "Buy Robux and item`nR$1,000 Donation`nBuy $4.99" : "")
    ocr := {map: ocrMap, reads: [], dyn: dyn}
    t := CraftTask({
        cfg: cfg, io: io, webhook: wh, cal: CrCal(points, pots, rects), roblox: rb,
        ocr: opts.Has("ocrFn") ? opts["ocrFn"] : (x, y, w, h, scale := 1) => CrOcrRead(ocr, x, y, w, h),
        lines: opts.Has("lines") ? opts["lines"] : "",
        now: opts.Has("now") ? opts["now"] : "",
        pixel: (x, y, c, tol) => px.Is(x, y, c, tol),
        sample: (x, y) => px.Color(x, y)
    })
    ; a crafted notification already seen and latched: the ONLY thing that
    ; buys (the shop tests start from it). opts "toast" false = none seen.
    if !(opts.Has("toast") && !opts["toast"])
        t._notified := true
    return {t: t, io: io, wh: wh, px: px, rb: rb, cfg: cfg, ocr: ocr}
}

; ocr.map values: a String, or an Array read in order (the last repeats);
; keys not in the map but in ocr.dyn are computed from the clicks so far.
CrOcrRead(ocr, x, y, w, h) {
    k := x "," y "," w "," h
    ocr.reads.Push(k)
    if !ocr.map.Has(k)
        return (ocr.HasOwnProp("dyn") && ocr.dyn.Has(k)) ? ocr.dyn[k].Call() : ""
    v := ocr.map[k]
    if !(v is Array)
        return v
    return (v.Length > 1) ? v.RemoveAt(1) : v[1]
}

; ---- Input.TypeText / config / data -----------------------------------------

Test_Craft_TypeTextGoesThroughIo() {
    io := CrIO()
    Input.TypeText("Heavenly Potion", io)
    io.MoveTo(1, 1)
    Input.TypeText(12, io)
    AssertEq(io.log.Length, 3, "two typed texts + a move")
    AssertEq(io.log[1], "type Heavenly Potion", "text typed literally")
    AssertEq(io.log[3], "type 12", "integer typed as text")
    Input.TypeText("", io)
    AssertEq(io.log.Length, 3, "empty text types nothing")
    threw := false
    try
        Input.TypeText(Object(), io)
    catch ValueError
        threw := true
    AssertTrue(threw, "non-text rejected")
    threw := false
    try
        Input.TypeText("x", {})
    catch Error
        threw := true
    AssertTrue(threw, "backend without Type() rejected")
}

; Recorder that logs every Type/Text/Wait call separately.
class CrRawIO {
    __New(useText := false) {
        this.log := []
        if useText
            this.DefineProp("Text", {Call: (self, s) => self.log.Push("text " s)})
        else
            this.DefineProp("Type", {Call: (self, s) => self.log.Push("type " s)})
    }
    Wait(ms, ctx := "") => (this.log.Push("wait " ms), true)
}

Test_Input_TypeTextPerCharWithGap() {
    io := CrRawIO()
    Input.TypeText("Ab 1", io)
    AssertEq(io.log.Length, 7, "4 chars + 3 gaps")
    want := ["type A", "wait 80", "type b", "wait 80", "type  ", "wait 80", "type 1"]
    for w in want
        AssertEq(io.log[A_Index], w, "step " A_Index)
    ; custom gap, Text() backend
    io2 := CrRawIO(true)
    Input.TypeText("xy", io2, 25)
    AssertEq(io2.log.Length, 3, "2 chars + 1 gap")
    AssertEq(io2.log[1], "text x", "Text backend char 1")
    AssertEq(io2.log[2], "wait 25", "custom gap")
    AssertEq(io2.log[3], "text y", "Text backend char 2")
    ; gap 0: still per char, no waits
    io3 := CrRawIO()
    Input.TypeText("ok", io3, 0)
    AssertEq(io3.log.Length, 2, "no waits with gap 0")
    ; printable guard still applies before anything is sent
    io4 := CrRawIO()
    threw := false
    try Input.TypeText("a`tb", io4)
    catch ValueError
        threw := true
    AssertTrue(threw, "control char rejected")
    AssertEq(io4.log.Length, 0, "nothing sent")
    AssertEq(Input.TypeGapMs, 80, "default gap 80 ms")
}

Test_Craft_ConfigDefaultsRegistered() {
    cr := Config.IniDefaults()["Craft"]
    AssertEq(cr["potions"], "Lucky Potion", "potions default kept")
    AssertEq(cr["enabled"], "0", "enabled default: off for a new install (audit 2026-11-20; a missing key still reads 1)")
    AssertEq(cr["qty"], "1", "qty default")
    AssertEq(cr["cauldron"], "0", "cauldron toggle default off")
    AssertEq(cr["craftTarget"], "", "craftTarget default empty")
    AssertEq(cr["minIntervalMin"], "10", "minIntervalMin default 10")
    AssertTrue(!cr.Has("buyEveryMin"), "no timed buy setting: only the crafted notification buys")
}

Test_Craft_ShippedData() {
    coords := CrRead("coords")
    routes := CrRead("routes")
    c := coords["craft"]
    AssertTrue(c.Has("_source") && InStr(c["_source"], "L1961"), "craft coords carry a FishSol line-ref audit note")
    AssertEq(c["dialog"]["a"][1] "," c["dialog"]["a"][2], "1308,1073", "shop dialog click a")
    AssertEq(c["dialog"]["b"][1] "," c["dialog"]["b"][2], "870,1264", "shop dialog click b (FishSol craft value)")
    AssertEq(c["close"][1] "," c["close"][2], "1945,355", "shop close click")
    AssertTrue(!routes.Has("cauldron_return"), "no cauldron return route (craft respawns after the cauldron)")
    ; the cauldron route ships recorded by the creator (Tools > Reset restores it)
    AssertTrue(routes.Has("cauldron") && Input.ParseRoute(routes["cauldron"]).Length > 0, "cauldron route recorded")
    AssertTrue(routes["cauldron"].Has("_recorded"), "with its recording stamp")
    AssertTrue(!routes.Has("fisher"), "fisher reuses vip/nonvip toShop+back, no duplicate route")
}

; ---- CanRun ------------------------------------------------------------------

Test_Craft_ToastBuysConfiguredPotions() {
    m := CrMake(Map("gets", Map("Craft.qty_lucky_potion", 3)))
    AssertEq(m.t.name, "craft", "task name")
    AssertEq(m.t.priority, 4, "task priority")
    AssertEq(m.t.CanRun(SchedState()), true, "crafted notification latched")
    AssertEq(m.t.Run(SchedCtx()), 2, "two buys with the shop UI seen")
    io := m.io
    AssertEq(io.Count("type 3"), 1, "Lucky's qty typed once")
    AssertEq(io.Count("move 400,100"), 2, "one Confirm per potion")
    iWalk := io.Idx("down w")
    iLucky := io.Idx("move 100,100")
    iQty := io.Idx("move 300,100", iLucky)
    iType := io.Idx("type 3", iQty)
    iConf := io.Idx("move 400,100", iType)
    iSpeed := io.Idx("move 200,100", iConf)
    AssertTrue(iWalk > 0 && iWalk < iLucky, "walked to the fisher before clicking")
    AssertTrue(iLucky > 0 && iQty > iLucky && iType > iQty && iConf > iType, "lucky: item, qty box, text 3, confirm")
    AssertTrue(io.Idx("move 300,100", iSpeed) > iSpeed && io.Idx("type 1", iSpeed) > iSpeed, "speed bought with the default qty 1")
    AssertTrue(io.Idx("move 1500,100", iConf) > iConf && io.Idx("move 1500,100", iConf) < iSpeed, "purchase window closed after the Lucky confirm, before Speed")
    AssertTrue(io.Idx("move 1945,355") > io.Idx("move 1500,100", iSpeed), "then the shop itself")
    AssertTrue(io.Idx("move 1945,355") > iSpeed, "shop closed afterwards")
    AssertTrue(io.Idx("down q") > io.Idx("move 1945,355"), "back route after closing")
    AssertEq(io.Count("down f"), 0, "no cauldron key when the toggle is off")
    ; 250 Lucky (the user's real need) is typed as is; above 999 is capped
    m2 := CrMake(Map("gets", Map("Craft.qty_lucky_potion", "250")))
    m2.t.Run(SchedCtx())
    AssertTrue(m2.io.Idx("type 250") > 0, "250 typed in the qty box")
    m3 := CrMake(Map("gets", Map("Craft.qty_lucky_potion", 5000)))
    m3.t.Run(SchedCtx())
    AssertTrue(m3.io.Idx("type 999") > 0, "capped at 999")
    AssertTrue(io.Balanced(), "no key left down")
    AssertEq(m.wh.Count("craft"), 1, "one craft webhook")
    AssertEq(m.wh.Count("errors"), 0, "no errors")
    d := m.wh.Desc("craft")
    AssertTrue(InStr(d, "clicked Buy x3 for Lucky Potion (shop UI seen)"), "lucky report")
    AssertTrue(InStr(d, "clicked Buy x1 for Speed Potion (shop UI seen)"), "speed report")
    AssertEq(m.t.CanRun(SchedState()), false, "not again until the notification")
}

; Craft on a timer (2026-11-29, users asked): Craft.timer = 1 buys (and
; visits the cauldron) every Craft.timerMin minutes, counted from Start or
; the last craft, with no crafted notification read (none calibrated).
Test_Craft_TimerRunsEveryIntervalWithoutTheToast() {
    clk := {t: 3000000}
    m := CrMake(Map("now", () => clk.t, "toast", false, "noNotifyRect", true
        , "gets", Map("Craft.timer", 1, "Craft.timerMin", 10)))
    logs := CrLogs(m)
    m.t.Reset()                                 ; F1
    AssertEq(m.t.CanRun(SchedState()), false, "not at Start: it waits the interval first")
    clk.t += 9 * 60000 + 59000
    AssertEq(m.t.CanRun(SchedState()), false, "9:59 after Start: not yet")
    clk.t += 1000
    AssertEq(m.t.CanRun(SchedState()), true, "10 min after Start: due")
    AssertTrue(CrSaid(logs, "craft: timer"), "logged why")
    AssertEq(m.t.Run(SchedCtx()), 2, "both potions bought")
    AssertEq(m.t.CanRun(SchedState()), false, "right after the craft: not due")
    clk.t += 10 * 60000
    AssertEq(m.t.CanRun(SchedState()), true, "10 min after the craft: due again")
    ; the timer off: nothing without the toast (the old way)
    m2 := CrMake(Map("now", () => clk.t, "toast", false, "noNotifyRect", true))
    m2.t.Reset()
    clk.t += 60 * 60000
    AssertEq(m2.t.CanRun(SchedState()), false, "timer off, no toast: never")
}

; with the timer the cauldron waits for it too (no visit at Start), then
; the timer's run does both the Fisher buy and the cauldron
Test_Craft_TimerCauldronWaitsForTheTimer() {
    clk := {t: 3000000}
    m := CrMake(Map("now", () => clk.t, "toast", false, "cauldron", true
        , "gets", Map("Craft.timer", 1, "Craft.timerMin", 5)))
    m.t.Reset()
    AssertEq(m.t.CanRun(SchedState()), false, "no cauldron visit at Start")
    clk.t += 5 * 60000
    AssertEq(m.t.CanRun(SchedState()), true, "due after 5 min")
    AssertEq(m.t.Run(SchedCtx()), 2, "the Fisher buy")
    AssertTrue(m.io.Idx("down a") > 0, "and the cauldron route walked")
    ; a bad interval falls back to 10 min
    m3 := CrMake(Map("now", () => clk.t, "toast", false, "noNotifyRect", true
        , "gets", Map("Craft.timer", 1, "Craft.timerMin", 0)))
    m3.t.Reset()
    clk.t += 9 * 60000
    AssertEq(m3.t.CanRun(SchedState()), false, "0 min: 10 min applies (9 min: not yet)")
    clk.t += 60000
    AssertEq(m3.t.CanRun(SchedState()), true, "10 min: due")
}

Test_Craft_NotifyTriggersRerun() {
    clk := {t: 1000000}
    m := CrMake(Map("now", () => clk.t))
    AssertEq(m.t.CanRun(SchedState()), true, "notification latched")
    m.t.Run(SchedCtx())
    AssertEq(m.t.CanRun(SchedState()), false, "idle without notification")
    clk.t += 10 * 60000                 ; past the default 10 min interval
    m.ocr.map["5,6,70,80"] := "Auto crafted Lucky Potion x1"
    AssertEq(m.t.CanRun(SchedState()), true, "crafted notification read in notify_rect")
    m.ocr.map["5,6,70,80"] := ""
    clk.t += 2000
    AssertEq(m.t.CanRun(SchedState()), true, "notification latched until the run happens")
    m.io.log := []
    AssertEq(m.t.Run(SchedCtx()), 2, "second visit buys again")
    AssertTrue(m.io.Count("move 400,100") = 2, "confirm clicked for both potions again")
    AssertEq(m.t.CanRun(SchedState()), false, "latch cleared by the run")
    ; disabled in settings -> never
    m2 := CrMake(Map("gets", Map("Craft.enabled", 0)))
    AssertEq(m2.t.CanRun(SchedState()), false, "Craft.enabled=0")
}

Test_Craft_NotifyNeedsIntervalAndCraftedText() {
    clk := {t: 5000000}
    m := CrMake(Map("now", () => clk.t))
    m.t.Run(SchedCtx())                 ; first run at t0
    m.ocr.map["5,6,70,80"] := "Potion Crafted!"
    AssertEq(m.t.CanRun(SchedState()), false, "within 10 min of the last run: no rerun")
    AssertEq(CrCount(m.ocr.reads, "5,6,70,80"), 0, "notify_rect not even read during the interval")
    clk.t += 9 * 60000 + 59000
    AssertEq(m.t.CanRun(SchedState()), false, "9:59 later: still no rerun")
    clk.t += 1000
    AssertEq(m.t.CanRun(SchedState()), true, "10 min later + crafted text: rerun")
    m.t.Run(SchedCtx())
    ; other notifications do not trigger, and reads are throttled
    clk.t += 10 * 60000
    m.ocr.map["5,6,70,80"] := "There are no quests available"
    n0 := CrCount(m.ocr.reads, "5,6,70,80")
    AssertEq(m.t.CanRun(SchedState()), false, "a different notification is not a craft")
    AssertEq(m.t.CanRun(SchedState()), false, "polled again at once")
    AssertEq(CrCount(m.ocr.reads, "5,6,70,80") - n0, 1, "read at most once per NotifyPollMs")
    ; no notify_rect: no notification, so no reruns
    m3 := CrMake(Map("now", () => clk.t, "noNotifyRect", true))
    m3.t.Run(SchedCtx())
    clk.t += 60 * 60000
    AssertEq(m3.t.CanRun(SchedState()), false, "no notify_rect -> no notification reruns")
    ; configurable interval; bad values fall back to 10
    m2 := CrMake(Map("now", () => clk.t, "gets", Map("Craft.minIntervalMin", 2)))
    m2.t.Run(SchedCtx())
    m2.ocr.map["5,6,70,80"] := "Auto crafted Speed Potion"
    clk.t += 2 * 60000
    AssertEq(m2.t.CanRun(SchedState()), true, "Craft.minIntervalMin = 2 honoured")
    m4 := CrMake(Map("now", () => clk.t, "gets", Map("Craft.minIntervalMin", 0)))
    m4.t.Run(SchedCtx())
    m4.ocr.map["5,6,70,80"] := "Auto crafted Speed Potion"
    clk.t += 2 * 60000
    AssertEq(m4.t.CanRun(SchedState()), false, "0 is not allowed: default 10 min applies")
}

Test_Craft_NotifyInTheGameFont() {
    ; 2026-10-27 review: the game font draws "a" like "o", so the toast reads
    ; "Auto crofted ..." and "i)craft" never matched after the first run
    clk := {t: 2000000}
    for toast in ["Auto crofted Lucky Potion x1", "Potion Crofted!", "Auto crafted Speed Potion"] {
        m := CrMake(Map("now", () => clk.t))
        m.t.Run(SchedCtx())
        clk.t += 10 * 60000
        m.ocr.map["5,6,70,80"] := toast
        AssertEq(m.t.CanRun(SchedState()), true, "'" toast "' triggers a rerun")
        AssertEq(m.t.BuyDue(), true, "'" toast "': Sell buys in its visit too")
    }
    m := CrMake(Map("now", () => clk.t))
    m.t.Run(SchedCtx())
    clk.t += 10 * 60000
    m.ocr.map["5,6,70,80"] := "Stort Memor Moach?"
    AssertEq(m.t.CanRun(SchedState()), false, "another toast in the game font is not a craft")
}

Test_Craft_NoNotifyReadWhileARoutePlays() {
    ; CanRun runs on the App's tick: an OCR there while a route plays froze
    ; the walk with a key held (2026-10-27 review)
    clk := {t: 3000000}
    m := CrMake(Map("now", () => clk.t))
    m.t.Run(SchedCtx())
    clk.t += 10 * 60000
    m.ocr.map["5,6,70,80"] := "Auto crofted Lucky Potion x1"
    n0 := CrCount(m.ocr.reads, "5,6,70,80")
    Input.InRoute := true
    try {
        AssertEq(m.t.CanRun(SchedState()), false, "not while a route plays")
        AssertEq(CrCount(m.ocr.reads, "5,6,70,80") - n0, 0, "notify_rect not read during the walk")
    } finally {
        Input.InRoute := false
    }
    AssertEq(m.t.CanRun(SchedState()), true, "read once the walk is over")
}

; A Roblox text box as the game keeps it: its text survives between visits
; (`start`); a click on `pt` focuses it with the caret at `caretAt` ("end",
; or 0 = the click landed left of the text); End moves the caret to the end,
; Backspace deletes before it, typing inserts at it. Ctrl+A does nothing.
; Reads the io log up to entry `upto` (0 = all).
CrBox(io, pt, start, caretAt := "end", upto := 0) {
    text := start, caret := StrLen(start), focused := false
    Loop (upto ? upto : io.log.Length) {
        e := io.log[A_Index]
        if (SubStr(e, 1, 5) = "move ") {
            focused := (e = "move " pt)
            if focused
                caret := (caretAt = "end") ? StrLen(text) : caretAt
        } else if !focused {
            continue
        } else if (e = "down End") {
            caret := StrLen(text)
        } else if (e = "down Backspace") {
            if (caret > 0) {
                text := SubStr(text, 1, caret - 1) SubStr(text, caret + 1)
                caret--
            }
        } else if (SubStr(e, 1, 5) = "type ") {
            s := SubStr(e, 6)
            text := SubStr(text, 1, caret) s SubStr(text, caret + 1)
            caret += StrLen(s)
        }
    }
    return text
}

Test_Craft_CauldronSearchBoxIsClearedFirst() {
    ; the box still holds the last visit's search (or a manual one): typed on
    ; top of it the search shows no result (2026-10-27 review)
    CrCauldronWithLeftover("Heavenly Potion")
    CrCauldronWithLeftover("Fortune")
}

; One cauldron visit whose search box starts with `left`; the first result
; card shows the recipe only when the box reads exactly its name.
CrCauldronWithLeftover(left) {
    m := CrMake(Map("cauldron", true))
    io := m.io
    m.ocr.map.Delete("800,100,300,80")
    m.ocr.dyn["800,100,300,80"] := () => (CrBox(io, "700,100", left) = "Heavenly Potion")
        ? "Heavenly Potion`nThose who take this Potion will be Blessed." : ""
    m.t.Run(SchedCtx())
    AssertEq(CrBox(io, "700,100", left), "Heavenly Potion", "'" left "' left in the box: emptied, then typed")
    AssertTrue(io.Idx("move 950,140") > 0, "'" left "': the result card clicked")
    AssertEq(m.wh.Count("errors"), 0, "'" left "': no 'recipe not found' error")
}

Test_Craft_QtyBoxKeepsItsNumber() {
    ; the qty box keeps "1" and the click can put the caret before it: the old
    ; 6 Backspaces deleted nothing and "3" made "31" (2026-10-27 review)
    m := CrMake(Map("pots", ["Lucky Potion"], "gets", Map("Craft.qty_lucky_potion", 3)))
    AssertEq(m.t.Run(SchedCtx()), 1, "bought")
    iConf := m.io.Idx("move 400,100")
    AssertTrue(iConf > 0, "confirm clicked")
    AssertEq(CrBox(m.io, "300,100", "1", 0, iConf), "3", "the box reads 3 when Confirm is pressed")
}

Test_Craft_BuyHereShopNotOpenedStaysDue() {
    ; his Open Shop button never read: nothing bought, so the buy must stay
    ; due instead of waiting for the next crafted toast (2026-10-27 review)
    m := CrMake(Map("ocr", Map("1150,65,300,70", "Sell Fish")))
    r := m.t.BuyHere(SchedCtx())
    AssertEq(r, 0, "nothing bought (0, not < 0: Sell still walks back)")
    AssertEq(m.io.Count("move 100,100"), 0, "no potion clicked")
    AssertEq(m.t.BuyDue(), true, "the buy is still due")
    AssertEq(m.t.CanRun(SchedState()), true, "a craft trip retries it")
    ; a craft trip whose shop never opens is reported and does not spin
    m2 := CrMake(Map("ocr", Map("1150,65,300,70", "Sell Fish")))
    AssertEq(m2.t.Run(SchedCtx()), 0, "trip: nothing bought")
    AssertTrue(m2.io.Idx("down q") > 0, "trip: walked back")
    AssertEq(m2.t.CanRun(SchedState()), false, "trip: no instant retry loop")
}

; SchedCtx that turns preempted (or stopped: halt = true) the first time
; ShouldStop is asked after `trigger` shows in the io log. at = the log
; length at that moment.
class CrPreemptCtx extends SchedCtx {
    __New(io, trigger, halt := false) {
        super.__New()
        this.io := io
        this.trigger := trigger
        this.halt := halt
        this.at := 0
    }
    ShouldStop() {
        if (!this.at && this.io.Idx(this.trigger)) {
            this.at := this.io.log.Length
            if this.halt
                this.Stop()
            else
                this.RequestPreempt()
        }
        return super.ShouldStop()
    }
}

Test_Craft_PreemptInTheShopClosesIt() {
    ; preempted right after Buy (purchase window up, shop open, his dialog
    ; behind it): the purchase window, the shop and his dialog are closed
    ; before the next task starts (2026-10-27 review)
    m := CrMake(Map("pots", ["Lucky Potion"]))
    io := m.io
    m.t._env.cal.p["fisher_leave"] := {x: 1700, y: 100, color: 0}
    m.ocr.dyn["1150,65,300,70"] := () => CrLast(io, ["move 1700,100"]) ? "" : CrLast(io, ["down e"]) ? "Open Shop" : ""
    ctx := CrPreemptCtx(io, "move 1400,100")
    AssertEq(m.t.Run(ctx), 0, "preempted: nothing confirmed")
    AssertTrue(ctx.at > 0, "the preempt came")
    iPc := io.Idx("move 1500,100", ctx.at)
    iX := io.Idx("move 1945,355", ctx.at)
    iLeave := io.Idx("move 1700,100", ctx.at)
    AssertTrue(iPc > 0 && iX > iPc && iLeave > iX, "purchase window, shop X, then Leave")
    AssertEq(io.Count("move 400,100"), 0, "Confirm never pressed")
    AssertEq(io.Count("down q"), 0, "no walk back (the next task runs)")
    AssertTrue(io.Balanced(), "no key left down")
    AssertEq(m.t.CanRun(SchedState()), true, "retried later")
    ; F3 / pause at the same moment: nothing more is sent
    m2 := CrMake(Map("pots", ["Lucky Potion"]))
    ctx2 := CrPreemptCtx(m2.io, "move 1400,100", true)
    m2.t.Run(ctx2)
    i := ctx2.at + 1
    while (i <= m2.io.log.Length) {
        e := m2.io.log[i]
        if (SubStr(e, 1, 4) = "move" || e = "click" || SubStr(e, 1, 4) = "type")
            throw Error("'" e "' sent after a halt")
        i++
    }
}

Test_Craft_BuyHereDuringTheSellVisit() {
    ; Sell is at Captain Flarg: buy in the same visit, no respawn, no walk
    m := CrMake()
    AssertTrue(m.t.BuyDue(), "a latched crafted notification makes a buy due")
    AssertEq(m.t.BuyHere(SchedCtx()), 2, "both potions bought")
    io := m.io
    AssertEq(io.Idx("down e"), 1, "first thing: E to talk to Flarg again")
    AssertEq(io.Count("down Esc"), 0, "no respawn")
    AssertEq(io.Count("down w") + io.Count("down q"), 0, "no walking (Sell walks back afterwards)")
    AssertTrue(io.Idx("move 1300,100") > 0 && io.Idx("move 100,100") > io.Idx("move 1300,100"), "Open Shop, then the potions")
    AssertTrue(InStr(m.wh.Desc("craft"), "Lucky Potion"), "reported")
    AssertEq(m.t.BuyDue(), false, "nothing left to buy")
    AssertEq(m.t.CanRun(SchedState()), false, "no separate buying trip after it")
    ; with the cauldron step: the craft run afterwards only does the cauldron
    m2 := CrMake(Map("cauldron", true))
    m2.t.BuyHere(SchedCtx())
    m2.io.log := []
    AssertEq(m2.t.CanRun(SchedState()), true, "cauldron still to do")
    m2.t.Run(SchedCtx())
    AssertEq(m2.io.Count("move 100,100"), 0, "no second purchase")
    AssertEq(m2.io.Count("down f"), 1, "the cauldron step ran")
    ; disabled: never due
    m3 := CrMake(Map("gets", Map("Craft.enabled", 0)))
    AssertEq(m3.t.BuyDue(), false, "Craft.enabled = 0")
}

; ---- the crafted notification is the ONLY buy trigger (2026-11-23: the
; owner had 30k Lucky Potions and no fish points left: the buy on every
; Start, the timed buy every 30 min at each Sell visit and the retry after
; any cut-short run all bought without a toast) ----

Test_Craft_NoBuyWithoutTheToast() {
    clk := {t: 1000000}
    m := CrMake(Map("toast", false, "now", () => clk.t))
    AssertEq(m.t.CanRun(SchedState()), false, "first run since Start: no buy")
    AssertEq(m.t.BuyDue(), false, "first Sell visit since Start: no buy")
    AssertEq(m.t.BuyHere(SchedCtx()), 0, "BuyHere itself refuses without the toast")
    AssertEq(m.t.Run(SchedCtx()), 0, "a run anyway buys nothing")
    AssertEq(m.io.log.Length, 0, "no input at all")
    ; an hour of Sell visits (the old timed buy came after 30 min)
    Loop 12 {
        clk.t += 5 * 60000
        AssertEq(m.t.CanRun(SchedState()), false, "no own trip " A_Index * 5 " min later")
        AssertEq(m.t.BuyDue(), false, "no buy at the Sell visit " A_Index * 5 " min later")
        AssertEq(m.t.BuyHere(SchedCtx()), 0, "nothing bought at the Sell visit " A_Index * 5 " min later")
    }
    AssertEq(m.io.log.Length, 0, "still no input")
    AssertEq(m.wh.Count("craft"), 0, "no craft report")
    ; no notify_rect: never, and said once
    m2 := CrMake(Map("toast", false, "now", () => clk.t, "noNotifyRect", true))
    logs := CrLogs(m2)
    clk.t += 60 * 60000
    AssertEq(m2.t.CanRun(SchedState()), false, "no notify_rect: no buy")
    clk.t += 60 * 60000
    AssertEq(m2.t.CanRun(SchedState()), false, "no notify_rect: still none an hour later")
    AssertEq(m2.t.BuyDue(), false, "no notify_rect: no Sell buy")
    n := 0
    for l in logs
        n += InStr(l, "notify_rect is not calibrated") ? 1 : 0
    AssertEq(n, 1, "'nothing is bought without notify_rect' logged once")
    ; a cut-short cauldron visit is retried, but it never buys
    m3 := CrMake(Map("toast", false, "cauldron", true, "now", () => clk.t))
    AssertEq(m3.t.CanRun(SchedState()), true, "the cauldron's first visit since Start is due")
    AssertEq(m3.t.BuyDue(), false, "but no buy")
    c := CrPreemptCtx(m3.io, "down a")
    m3.t.Run(c)
    AssertTrue(c.at > 0, "preempted on the cauldron walk")
    AssertEq(m3.t.CanRun(SchedState()), true, "the cauldron visit is retried")
    AssertEq(m3.t.BuyDue(), false, "a cut-short run without a toast is no buy")
    m3.io.log := []
    m3.t.Run(SchedCtx())
    AssertEq(m3.io.Count("down f"), 1, "the cauldron step ran")
    AssertEq(m3.io.Count("down w") + m3.io.Count("move 100,100") + m3.io.Count("move 400,100"), 0, "no fisher walk, no potion, no Confirm")
    AssertEq(m3.t.CanRun(SchedState()), false, "nothing more due")
}

Test_Craft_OneBuyPerToast() {
    clk := {t: 2000000}
    m := CrMake(Map("toast", false, "now", () => clk.t, "gets", Map("Craft.qty_lucky_potion", 3)))
    io := m.io
    m.ocr.map["5,6,70,80"] := "Auto crafted Heavenly Potion x1"
    AssertEq(m.t.CanRun(SchedState()), true, "the toast is read")
    AssertEq(m.t.BuyDue(), true, "the next Sell visit buys")
    ; three Sell visits in a row (App._AfterSell: BuyDue ? BuyHere : 0)
    afterSell := (*) => m.t.BuyDue() ? m.t.BuyHere(SchedCtx()) : 0
    AssertEq(afterSell(), 2, "the first Sell visit after the toast buys both potions")
    AssertEq(m.t.BuyDue(), false, "and clears the toast")
    AssertEq(afterSell(), 0, "the second Sell visit buys nothing")
    AssertEq(afterSell(), 0, "the third neither")
    AssertEq(io.Count("move 400,100"), 2, "one Confirm per potion: one buy")
    AssertEq(io.Count("type 3"), 1, "Lucky's qty 3 typed once")
    AssertEq(io.Count("type 1"), 1, "Speed's qty 1 typed once")
    AssertEq(m.wh.Count("craft"), 1, "one craft report")
    ; the toast is still up: no second buy for it (minIntervalMin)
    AssertEq(m.t.CanRun(SchedState()), false, "the same toast still on screen is no new buy")
    clk.t += 9 * 60000
    AssertEq(m.t.CanRun(SchedState()), false, "9 min later: still none")
    AssertEq(m.t.BuyDue(), false, "and no Sell buy")
    ; a craft run the scheduler picked before the Sell visit bought: nothing more
    AssertEq(m.t.Run(SchedCtx()), 0, "a run after the Sell visit's buy buys nothing")
    AssertEq(io.Count("move 400,100"), 2, "still two Confirms")
    ; the next toast: the next buy, once (here by the craft trip)
    clk.t += 10 * 60000
    AssertEq(m.t.CanRun(SchedState()), true, "a toast 10 min later")
    AssertEq(m.t.Run(SchedCtx()), 2, "the craft trip buys")
    AssertEq(m.t.BuyDue(), false, "the Sell visit after it has nothing to buy")
    AssertEq(afterSell(), 0, "nothing bought at that Sell visit")
    AssertEq(m.t.CanRun(SchedState()), false, "no second trip for that toast")
    AssertEq(io.Count("move 400,100"), 4, "two buys for two toasts")
    AssertEq(io.Count("type 3"), 2, "Lucky's qty once per toast")
}

Test_Craft_CutShortBuyRetriedOnlyBeforeAConfirm() {
    ; preempted at Buy (no Confirm yet): this toast's buy is retried
    m := CrMake(Map("pots", ["Lucky Potion"]))
    AssertEq(m.t.BuyHere(CrPreemptCtx(m.io, "move 1400,100")), -1, "preempted in the shop")
    AssertEq(m.io.Count("move 400,100"), 0, "no Confirm before the preempt")
    AssertEq(m.t.BuyDue(), true, "still due: retried")
    AssertEq(m.t.BuyHere(SchedCtx()), 1, "bought on the retry")
    AssertEq(m.t.BuyDue(), false, "then cleared")
    AssertEq(m.io.Count("move 400,100"), 1, "one Confirm in all")
    ; preempted right after Lucky's Confirm: nothing is bought twice
    m2 := CrMake()
    m2.t.Run(CrPreemptCtx(m2.io, "move 400,100"))
    AssertEq(m2.io.Count("move 400,100"), 1, "one Confirm before the preempt")
    AssertEq(m2.t.BuyDue(), false, "a Confirm was clicked: this toast's buy is done")
    AssertEq(m2.t.CanRun(SchedState()), false, "no retry trip")
}

Test_Craft_ClosesPurchaseWindowThenShop() {
    ; recorded shop X wins over the FishSol spot; purchase window needed
    m := CrMake(Map("pots", ["Lucky Potion"]))
    m.t._env.cal.p["fisher_shop_close"] := {x: 1600, y: 100, color: 0}
    m.t.Run(SchedCtx())
    iPc := m.io.Idx("move 1500,100")
    iShop := m.io.Idx("move 1600,100")
    AssertTrue(iPc > 0 && iShop > iPc, "purchase window, then the recorded shop X")
    AssertEq(m.io.Count("move 1945,355"), 0, "FishSol spot not used when recorded")
    m2 := CrMake(Map("drop", ["fisher_purchase_close"]))
    AssertEq(m2.t.Run(SchedCtx()), 0, "no purchase-window close recorded: buying skipped")
    AssertEq(m2.io.log.Length, 0, "no input at all")
}

Test_Craft_OpenShopButtonMustReadShop() {
    ; Captain Flarg shows Sell Fish and Open Shop: only a button reading "shop" is clicked
    m := CrMake(Map("ocr", Map("1150,65,300,70", "Sell Fish")))
    AssertEq(m.t.Run(SchedCtx()), 0, "nothing bought")
    AssertTrue(m.io.Idx("move 1300,100") = 0, "Sell Fish never clicked as Open Shop")
    AssertTrue(m.io.Idx("move 100,100") = 0 && m.io.Idx("move 300,100") = 0 && m.io.Idx("move 400,100") = 0, "no potion, qty or confirm click")
    AssertEq(m.io.Count("type 1"), 0, "nothing typed")
    AssertEq(m.wh.Count("errors"), 1, "reported")
    AssertTrue(InStr(m.wh.Desc("craft"), "Open Shop button not seen"), "craft report says why")
    ; the button text shows a moment later: waited for, then clicked before buying
    m2 := CrMake(Map("ocr", Map("1150,65,300,70", ["", "", "Open Shop"])))
    AssertEq(m2.t.Run(SchedCtx()), 2, "bought after the button appeared")
    iShop := m2.io.Idx("move 1300,100")
    AssertTrue(iShop > 0 && iShop < m2.io.Idx("move 100,100"), "Open Shop clicked before the first potion")
    ; not calibrated: the buy part is skipped without input
    m3 := CrMake(Map("drop", ["fisher_open_shop"]))
    AssertEq(m3.t.Run(SchedCtx()), 0, "no buys")
    AssertEq(m3.io.log.Length, 0, "no input without the Open Shop step")
}

; Index of the last io log entry equal to one of `texts`, 0 if none.
CrLast(io, texts) {
    i := io.log.Length
    while (i >= 1) {
        for t in texts
            if (io.log[i] = t)
                return i
        i--
    }
    return 0
}

; The shop's X (FishSol spot or the recorded one) was clicked after Open Shop.
CrShopShut(io) => CrLast(io, ["move 1945,355", "move 1600,100"]) > CrLast(io, ["move 1300,100"])

; The potion whose tile was clicked last while the shop is open, else "".
CrPicked(io, tiles) {
    if CrShopShut(io)
        return ""
    i := io.log.Length
    while (i >= 1) {
        if tiles.Has(io.log[i])
            return tiles[io.log[i]]
        if (io.log[i] = "move 1300,100")
            return ""
        i--
    }
    return ""
}

CrCount(arr, v) {
    n := 0
    for x in arr
        n += (x = v) ? 1 : 0
    return n
}

Test_Craft_FocusFailureDoesNotSpin() {
    rb := CrRoblox(false)
    clk := {t: 1000000}
    m := CrMake(Map("roblox", rb, "now", () => clk.t))
    AssertEq(m.t.Run(SchedCtx()), 0, "nothing done")
    AssertEq(m.io.log.Length, 0, "no input without Roblox focus")
    ; live 2026-11-09 (title screen): it relaunched every ~14 s for 7+ min
    AssertEq(m.t.CanRun(SchedState()), false, "no instant relaunch")
    clk.t += CraftTask.RetryGapMs
    AssertEq(m.t.CanRun(SchedState()), true, "retried after the gap")
    m.t.Run(SchedCtx())
    clk.t += CraftTask.RetryGapMs
    AssertEq(m.t.CanRun(SchedState()), false, "a second early end in a row: the gap doubles")
    clk.t += CraftTask.RetryGapMs
    AssertEq(m.t.CanRun(SchedState()), true, "after twice the gap")
    ; cut short by a stop / preempt: again as soon as it is over
    m2 := CrMake(Map("now", () => clk.t))
    c := SchedCtx()
    c.RequestPreempt()
    m2.t.Run(c)
    AssertEq(m2.t.CanRun(SchedState()), true, "a preempted run is retried at once")
}

; ---- missing calibration -------------------------------------------------------

Test_Craft_MissingCalibrationSkipsPartWithoutClicks() {
    ; no quantity box -> the whole buying part is skipped: no walk, no clicks
    m := CrMake(Map("drop", ["fisher_qty"]))
    AssertEq(m.t.Run(SchedCtx()), 0, "no buys")
    AssertEq(m.io.log.Length, 0, "no input at all")
    AssertEq(m.wh.Count("errors"), 1, "errors webhook once")
    AssertEq(m.wh.Count("craft"), 0, "no craft claim")
    m.t.Run(SchedCtx())
    AssertEq(m.wh.Count("errors"), 1, "still once on the next run")
    ; no confirm button
    m2 := CrMake(Map("drop", ["fisher_confirm"]))
    m2.t.Run(SchedCtx())
    AssertEq(m2.io.log.Length, 0, "no confirm calibration: no input")
    ; one potion's tile not recorded: it needs none, it is placed on the
    ; shop's grid (v2: setup that calibrates itself; tests\test_autocal.ahk)
    m3 := CrMake(Map("drop", ["fisher_item_speed_potion"]))
    io3 := m3.io
    m3.ocr.dyn["2000,200,400,60"] := () => CrPicked(io3, Map("move 100,100", "Lucky Potion", "move 1368,596", "Speed Potion"))
    AssertEq(m3.t.Run(SchedCtx()), 2, "both bought")
    AssertEq(io3.Count("move 200,100"), 0, "no recorded Speed tile to click")
    AssertTrue(io3.Idx("move 1368,596") > io3.Idx("move 100,100"), "Speed Potion on tile 2 of the grid, after Lucky's recorded tile")
    AssertEq(m3.wh.Count("errors"), 0, "a missing tile step is no error")
    ; no tile recorded at all: both placed on the grid
    m4 := CrMake(Map("drop", ["fisher_item_lucky_potion", "fisher_item_speed_potion"]))
    io4 := m4.io
    m4.ocr.dyn["2000,200,400,60"] := () => CrGridName(io4)
    AssertEq(m4.t.Run(SchedCtx()), 2, "no tile steps: both bought")
    AssertTrue(io4.Idx("move 1125,596") > 0 && io4.Idx("move 1368,596") > io4.Idx("move 1125,596"), "tiles 1 and 2 of the grid")
    AssertEq(m4.wh.Count("errors"), 0, "no error")
}

; ---- purchase verification ---------------------------------------------------------

Test_Craft_VerifyFailureRetriesOnceThenReports() {
    px := CrPx()
    px.Set("400,100", false)                 ; shop UI never shows the confirm button
    m := CrMake(Map("px", px, "pots", ["Lucky Potion"]))
    px.Set("500,100", false)
    AssertEq(m.t.Run(SchedCtx()), 0, "nothing bought")
    ; purchase window never opens: the tile and Buy are tried, but nothing is
    ; typed (digits equip hotbar slots) and the qty box is never clicked
    AssertEq(m.io.Count("move 100,100"), 2, "tile picked once (hover to scroll, then the click)")
    AssertEq(m.io.Count("move 1400,100"), 2, "Buy pressed on each try")
    AssertEq(m.io.Count("move 300,100"), 0, "qty box never clicked")
    AssertEq(m.io.Count("down Backspace"), 0, "no Backspace")
    for e in m.io.log
        if (SubStr(e, 1, 4) = "type")
            throw Error("typed '" e "' with the shop closed")
    AssertEq(m.io.Count("move 400,100"), 0, "confirm never clicked blind")
    AssertEq(px.Queries("400,100"), 5, "purchase window checked on both tries, twice more to be sure it is closed, once more before calling the shop closed")
    AssertEq(m.io.Count("move 1500,100"), 0, "no purchase window to close")
    AssertEq(m.wh.Count("errors"), 1, "errors webhook after the retry")
    d := m.wh.Desc("craft")
    AssertTrue(!InStr(d, "(shop UI seen)") && !InStr(d, "clicked Buy"), "no success claimed")
    AssertTrue(InStr(d, "Lucky Potion") && InStr(d, "not seen"), "failure worded as not seen")
    AssertTrue(m.io.Idx("down q") > 0, "continues: walks back to fishing")
    AssertEq(m.t.CanRun(SchedState()), false, "no respin after a verify failure")
    ; first attempt fails, retry works
    px2 := CrPx()
    px2.Set("400,100", [false, true, true, false])       ; not up, up, up at confirm, closed
    m2 := CrMake(Map("px", px2, "pots", ["Lucky Potion"]))
    px2.Set("400,100", [false, true, true, false])
    AssertEq(m2.t.Run(SchedCtx()), 1, "retry works")
    AssertEq(m2.io.Count("move 400,100"), 1, "confirm clicked once")
    AssertEq(m2.io.Count("type 1"), 1, "typed only once the shop was seen")
    AssertEq(m2.wh.Count("errors"), 0, "no error when the retry works")
    AssertTrue(InStr(m2.wh.Desc("craft"), "clicked Buy x1 for Lucky Potion (shop UI seen)"), "shop UI seen after retry")
    ; shop seen at first but the confirm button gone after typing: retry, then clicked
    px3 := CrPx()
    px3.Set("400,100", [true, false, false, true, true, false])   ; up, gone after typing (closed), up, up, closed
    m3 := CrMake(Map("px", px3, "pots", ["Lucky Potion"]))
    px3.Set("400,100", [true, false, false, true, true, false])
    AssertEq(m3.t.Run(SchedCtx()), 1, "second attempt confirmed")
    AssertEq(m3.io.Count("move 400,100"), 1, "confirm clicked once")
    AssertEq(m3.io.Count("down Backspace"), 2 * Input.ClearKeys, "field cleared before each typing")
    AssertEq(m3.io.Count("down End"), 2, "End first each time (the caret may sit before the old number)")
}

; ---- what is bought, and that everything closes ------------------------------

Test_Craft_WrongItemIsNeverBought() {
    ; the shop was left scrolled: Lucky Potion's tile shows Eternal Flame
    m := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("2000,200,400,60", ["Eternal Flame", "Eternal Flame", "Eternal Flame", "Eternal Flame", "Eternal Flame", "Eternal Flame", "Eternal Flame", "Eternal Flame", "Eternal Flame", ""])))
    AssertEq(m.t.Run(SchedCtx()), 0, "nothing bought")
    io := m.io
    AssertEq(io.Count("move 1400,100"), 0, "Buy never pressed on the wrong item")
    AssertEq(io.Count("move 300,100") + io.Count("move 400,100"), 0, "no quantity, no confirm")
    for e in io.log
        if (SubStr(e, 1, 4) = "type")
            throw Error("typed '" e "' while the wrong item was picked")
    iShop := io.Idx("move 1300,100")                  ; Open Shop (the camera zoom before it also wheels)
    AssertEq(io.Count("wheel up " CraftTask.ScrollTopNotches, iShop), 1, "scrolled to the top first")
    AssertEq(io.Count("wheel down 1", iShop), CraftTask.ScrollTries, "then searched one notch at a time")
    AssertEq(m.wh.Count("errors"), 1, "reported")
    AssertTrue(InStr(m.wh.Desc("craft"), "not found in the shop") && InStr(m.wh.Desc("craft"), "Eternal Flame"), "report names what was picked")
    AssertTrue(io.Idx("move 1945,355") > 0, "the shop is still closed")
}

; The Fishing Shop's BUY grid as the game draws it (design coords, the live
; frame fishshop_buy_tab): 4 columns 243 apart, rows 304 apart, tile 1's
; centre 1125,596, tiles 229 x 293, two rows in sight. `stock` = what the
; shop lists in order (default GameLists.Shop). The wheel moves the list:
; "wheel up N" = the top, each "wheel down 1" after it one row down (the
; test's own model of a notch).
CrGridRowsDown(io, upTo := 0) {
    n := 0
    i := upTo ? upTo : io.log.Length
    while (i >= 1) {
        e := io.log[i]
        if (e = "move 1300,100" || SubStr(e, 1, 8) = "wheel up")
            break
        n += (e = "wheel down 1") ? 1 : 0
        i--
    }
    return n
}

; The picked name follows the last click on a tile of that grid.
CrGridName(io, stock := "") {
    if !IsObject(stock)
        stock := GameLists.Shop
    if CrShopShut(io)
        return ""
    i := io.log.Length
    while (i >= 1) {
        e := io.log[i]
        if (e = "move 1300,100")
            return ""
        if (RegExMatch(e, "^move (\d+),(\d+)$", &mm) && i < io.log.Length && io.log[i + 1] = "click") {
            c := Round((mm[1] - 1125) / 243), r := Round((mm[2] - 596) / 304)
            if (c >= 0 && c < 4 && r >= 0 && r < 2 && Abs(mm[1] - 1125 - c * 243) <= 114 && Abs(mm[2] - 596 - r * 304) <= 146) {
                n := (r + CrGridRowsDown(io, i)) * 4 + c + 1
                return n <= stock.Length ? stock[n] : ""
            }
        }
        i--
    }
    return ""
}

; The lines one read of the open shop gives: its title and the names under
; the pictures of the two rows in sight (2 px right of and 49 px under each
; tile's centre, as on the live frame).
CrGridLines(io, stock := "") {
    if !IsObject(stock)
        stock := GameLists.Shop
    ln := (text, cx, cy, hw) => {text: text, x: cx, y: cy, l: cx - hw, t: cy - 12, r: cx + hw, b: cy + 12}
    out := [{text: "Fishing Shop", x: 742, y: 360, l: 592, t: 342, r: 893, b: 378}]
    if CrShopShut(io)
        return []
    down := CrGridRowsDown(io)
    Loop 8 {
        r := (A_Index - 1) // 4, c := Mod(A_Index - 1, 4)
        n := (r + down) * 4 + c + 1
        if (n <= stock.Length)
            out.Push(ln(stock[n], 1127 + c * 243, 645 + r * 304, 100))
    }
    return out
}
CrGridLinesFn(io, stock := "") => (x, y, w, h, scale := 1) => CrGridLines(io, stock)

Test_Craft_GridTiles() {
    ; the Buy grid: 4 columns 243 apart, rows 304 apart, two rows in sight
    t := CraftTask.GridTiles({x: 1854, y: 596}, 4)      ; Icicle's tile: column 4, row 1
    AssertEq(t.Length, 8, "the 8 tiles in sight")
    AssertEq(t[1].i ":" t[1].x "," t[1].y, "1:1125,596", "tile 1 = Lucky Potion's centre on the live frame")
    AssertEq(t[5].i ":" t[5].x "," t[5].y, "5:1125,900", "Rainy Bottle: column 1, row 2")
    AssertEq(t[8].i ":" t[8].x "," t[8].y, "8:1854,900", "Gladiator Potion: column 4, row 2")
    ; the list scrolled: row 2 of the screen shows the shop's row 3
    d := CraftTask.GridTiles({x: 1125, y: 900}, 9)
    AssertEq(d.Length, 8, "8 tiles in sight when scrolled")
    AssertEq(d[1].i ":" d[1].x "," d[1].y, "5:1125,596", "the shop's row 2 on the screen's row 1")
    AssertEq(d[8].i, 12, "the shop's row 3 below it; row 4 is under the wheel")
    ; a point anywhere on a tile keeps every other tile hit
    o := CraftTask.GridTiles({x: 1127, y: 631}, 1)     ; where AutoCal found Lucky Potion live (its name)
    AssertEq(o.Length, 8, "8 tiles from a point off the tile's centre")
    AssertTrue(Abs(o[8].x - 1854) <= 114 && Abs(o[8].y - 900) <= 146, "tile 8 still on Gladiator Potion's tile")
    AssertEq(CraftTask.GridTiles({x: 100, y: 100}, 5).Length, 0, "a grid outside the shop box: no tiles, nothing clicked")
    AssertEq(CraftTask.GridTiles({x: 1125, y: 596}, 2).Length, 0, "tile 1 reading item 2 would put a column off the shop")
    AssertEq(CraftTask.GridTiles({x: 1125, y: 596}, 99).Length, 0, "no item 99")
    AssertEq(CraftTask.ShopIndex("Roinv Bottle"), 5, "'Roinv Bottle' (live read) is Rainy Bottle")
    AssertEq(CraftTask.ShopIndex("Settings"), 0, "not a shop item")
}

Test_Craft_FindsThePotionOnAnotherTile() {
    ; tester 2026-11-21 (v1.6.1): the Potion of Bound tile read 'Roinv Bottle'
    ; every try, 29 s of scrolling, nothing bought.
    ; Rainy Bottle's tile recorded on Icicle: its own place is in sight
    m := CrMake(Map("pots", ["Rainy Bottle"]))
    m.t._env.cal.p["fisher_item_rainy_bottle"] := {x: 1854, y: 596, color: 0}
    io := m.io
    m.ocr.dyn["2000,200,400,60"] := () => CrGridName(io)
    lines := []
    m.t._env._logFn := (txt) => lines.Push(txt)
    AssertEq(m.t.BuyHere(SchedCtx()), 1, "bought")
    iTile := io.Idx("move 1125,900")
    AssertTrue(iTile > 0 && io.Idx("move 1400,100") > iTile, "its own grid place clicked (column 1, row 2), then Buy")
    AssertEq(io.Count("wheel down 1"), 0, "no scrolling")
    AssertEq(io.Count("move 1125,596"), 0, "straight to its place, no scan of the other tiles")
    logged := ""
    for l in lines
        logged .= l "`n"
    AssertTrue(InStr(logged, "recalibrate fisher_item_rainy_bottle"), "the log says which tile to recalibrate")
    ; Potion of Bound (the shop's row 4) recorded on Icicle: it is under the
    ; wheel. No scan of the 7 tiles that cannot be it: scrolled to, found by
    ; its name under its picture
    m2 := CrMake(Map("pots", ["Potion of Bound"]))
    m2.t._env.cal.p["fisher_item_potion_of_bound"] := {x: 1854, y: 596, color: 0}
    io2 := m2.io
    m2.ocr.dyn["2000,200,400,60"] := () => CrGridName(io2)
    m2.t._env.linesFn := CrGridLinesFn(io2)
    logs2 := CrLogs(m2)
    AssertEq(m2.t.BuyHere(SchedCtx()), 1, "bought after scrolling")
    AssertEq(io2.Count("wheel down 1"), 2, "two rows down")
    AssertTrue(io2.Idx("move 1127,900") > 0 && io2.Idx("move 1400,100") > io2.Idx("move 1127,900"), "its tile where its name read, then Buy")
    AssertEq(CrClicksAt(io2, "move 1125,900") + CrClicksAt(io2, "move 1368,596"), 0, "no scan of the tiles in sight")
    AssertTrue(CrSaid(logs2, "recalibrate fisher_item_potion_of_bound"), "the log says which tile to recalibrate")
}

Test_Craft_GridScanWhenTheShopOrderDiffers() {
    ; the shop lists Rainy Bottle one tile on (the names under the pictures
    ; do not read here): its tile was recorded on Lucky Potion, its expected
    ; place shows Haste Potion III, the scan of the other tiles in sight
    ; finds it
    stock := ["Lucky Potion", "Speed Potion", "Wind essence", "Icicle", "Haste Potion III", "Rainy Bottle"]
    m := CrMake(Map("pots", ["Rainy Bottle"]))
    m.t._env.cal.p["fisher_item_rainy_bottle"] := {x: 1125, y: 596, color: 0}
    io := m.io
    m.ocr.dyn["2000,200,400,60"] := () => CrGridName(io, stock)
    AssertEq(m.t.BuyHere(SchedCtx()), 1, "bought")
    AssertTrue(CrClicksAt(io, "move 1125,900") > 0 && CrClicksAt(io, "move 1368,900") > 0, "its place first, then found on tile 6")
    AssertEq(io.Count("wheel down 1"), 0, "no scrolling")
    ; with the names reading, no scan: straight to the tile its name is under
    m1 := CrMake(Map("pots", ["Rainy Bottle"]))
    m1.t._env.cal.p["fisher_item_rainy_bottle"] := {x: 1125, y: 596, color: 0}
    io1 := m1.io
    m1.ocr.dyn["2000,200,400,60"] := () => CrGridName(io1, stock)
    m1.t._env.linesFn := CrGridLinesFn(io1, stock)
    AssertEq(m1.t.BuyHere(SchedCtx()), 1, "bought by its name")
    AssertTrue(CrClicksAt(io1, "move 1370,900") > 0 && CrClicksAt(io1, "move 1125,900") = 0, "tile 6 by its name, its expected place not tried")
    ; not in the shop at all: nothing bought, the wheel search still ends it
    stock2 := ["Lucky Potion", "Speed Potion", "Wind essence", "Icicle", "Rainy Bottle"]
    m2 := CrMake(Map("pots", ["Potion of Bound"]))
    m2.t._env.cal.p["fisher_item_potion_of_bound"] := {x: 1854, y: 596, color: 0}
    io2 := m2.io
    m2.ocr.dyn["2000,200,400,60"] := () => CrGridName(io2, stock2)
    m2.t._env.linesFn := CrGridLinesFn(io2, stock2)
    AssertEq(m2.t.BuyHere(SchedCtx()), 0, "nothing bought")
    AssertEq(io2.Count("move 1400,100"), 0, "Buy never pressed")
    AssertEq(io2.Count("wheel down 1"), CraftTask.ScrollTries, "looked for down the list")
    AssertTrue(InStr(m2.wh.Desc("errors"), "not found in the shop"), "reported")
}

Test_Craft_ScrollsDownToFindTheItem() {
    m := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("2000,200,400,60", ["Eternal Flame", "Eternal Flame", "Eternal Flame", "Eternal Flame", "Hour Glass", "Hour Glass", "LucI<y Potion", ""])))   ; each try reads at 1x and 2x; try 2 clicks the same tile again
    AssertEq(m.t.Run(SchedCtx()), 1, "bought once found")
    io := m.io
    iUp := io.Idx("wheel up " CraftTask.ScrollTopNotches, io.Idx("move 1300,100"))
    iBuy := io.Idx("move 1400,100")
    AssertTrue(iUp > 0 && iBuy > iUp, "top first, Buy after")
    AssertEq(io.Count("wheel down 1", iUp), 2, "two notches down to reach it")
    AssertEq(io.Count("move 1400,100"), 1, "Buy pressed once")
    AssertEq(m.wh.Count("errors"), 0, "no error")
}

Test_Craft_ShopThatWillNotCloseIsReported() {
    ; the name box keeps showing a shop item: the X is tried CloseTries times
    m := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("2000,200,400,60", "Lucky Potion")))
    AssertEq(m.t.Run(SchedCtx()), 1, "the purchase itself worked")
    AssertEq(m.io.Count("move 1945,355"), CraftTask.CloseTries, "shop X tried CloseTries times")
    AssertEq(m.wh.Count("errors"), 1, "reported")
    AssertTrue(InStr(m.wh.Desc("craft"), "still open after closing: the shop"), "report says the shop stayed open")
}

Test_Craft_FlargDialogIsLeft() {
    ; after the shop closes Captain Flarg's buttons are still up: Leave
    ; (the first read is the walk's arrival check)
    m := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("1150,65,300,70", ["Open Shop", "Open Shop", "Open Shop", ""])))
    m.t._env.cal.p["fisher_leave"] := {x: 1700, y: 100, color: 0}
    AssertEq(m.t.Run(SchedCtx()), 1, "bought")
    iShop := m.io.Idx("move 1945,355")
    AssertTrue(m.io.Idx("move 1700,100") > iShop, "Leave clicked after the shop's X")
    AssertEq(m.wh.Count("errors"), 0, "closed: no error")
    ; without the Leave step the dialog is only reported
    m2 := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("1150,65,300,70", "Open Shop")))
    m2.t.Run(SchedCtx())
    AssertEq(m2.wh.Count("errors"), 1, "reported")
    AssertTrue(InStr(m2.wh.Desc("craft"), "fisher_leave"), "report says which step to record")
}

Test_Craft_PurchaseWindowClosedAndChecked() {
    ; the purchase window needs two clicks on its X
    px := CrPx()
    px.Set("400,100", [true, true, true, true, false])   ; up, up at confirm, still up, still up, closed
    m := CrMake(Map("px", px, "pots", ["Lucky Potion"]))
    px.Set("400,100", [true, true, true, true, false])
    AssertEq(m.t.Run(SchedCtx()), 1, "bought")
    AssertEq(m.io.Count("move 1500,100"), 2, "its X clicked until it was gone")
    AssertTrue(m.io.Idx("move 1945,355") > m.io.Idx("move 1500,100"), "then the shop")
    AssertEq(m.wh.Count("errors"), 0, "no error")
}

Test_Craft_OpenShopNotSeenLeavesTheDialog() {
    ; his dialog is up but Open Shop never reads: nothing bought, Leave clicked
    m := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("1150,65,300,70", "Sell Fish")))
    m.t._env.cal.p["fisher_leave"] := {x: 1700, y: 100, color: 0}
    AssertEq(m.t.Run(SchedCtx()), 0, "nothing bought")
    AssertEq(m.io.Count("move 1300,100"), 0, "Open Shop never clicked")
    AssertEq(m.io.Count("move 1700,100"), CraftTask.CloseTries, "Leave clicked while his dialog stays up")
    AssertEq(m.wh.Count("errors"), 1, "one report")
    AssertTrue(InStr(m.wh.Desc("errors"), "still open"), "says the dialog stayed open")
    ; Leave works the first time
    m2 := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("1150,65,300,70", "Sell Fish")))
    m2.t._env.cal.p["fisher_leave"] := {x: 1700, y: 100, color: 0}
    m2.ocr.map.Delete("1150,65,300,70")
    m2.ocr.dyn["1150,65,300,70"] := () => CrLast(m2.io, ["move 1700,100"]) ? "" : "Sell Fish"
    m2.t.Run(SchedCtx())
    AssertEq(m2.io.Count("move 1700,100"), 1, "Leave once")
    AssertTrue(!InStr(m2.wh.Desc("errors"), "still open"), "closed: not reported as open")
    ; his dialog TEXT still up (no buttons yet) also counts as open
    m3 := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("1150,65,300,70", "", "960,915,940,265", "Captain Flarg / Click to skip.")))
    m3.t._env.cal.p["fisher_leave"] := {x: 1700, y: 100, color: 0}
    m3.t.Run(SchedCtx())
    AssertTrue(m3.io.Count("move 1700,100") >= 1, "Leave clicked for his dialog text")
    AssertTrue(m3.io.Idx("move 1308,1073") > 0, "skip clicks tried before giving up")
}

Test_Craft_BuyHereWithButtonsStillUp() {
    ; after the sell his Open Shop button is still showing: no E, straight to the shop
    m := CrMake(Map("ocr", Map("1150,65,300,70", ["Open Shop", "Open Shop", "Open Shop", ""])))
    AssertEq(m.t.BuyHere(SchedCtx()), 2, "both potions bought")
    AssertEq(m.io.Count("down e"), 0, "no E (it would close his dialog)")
    AssertTrue(m.io.Idx("move 1300,100") > 0, "Open Shop clicked")
    AssertEq(m.io.Count("move 1308,1073"), 0, "no skip clicks needed")
}

Test_Craft_PurchaseWindowSeenByItsTitle() {
    ; the confirm pixel sits between the price digits ("2,500"): the title
    ; "Confirm Purchase" (box "-70,-245,520,70" from fisher_confirm 400,100) still shows it
    px := CrPx()
    px.Set("400,100", false)
    m := CrMake(Map("px", px, "pots", ["Lucky Potion"]))
    px.Set("400,100", false)
    m.ocr.dyn["-70,-245,520,70"] := () => CrLast(m.io, ["move 1400,100"]) > CrLast(m.io, ["move 1500,100", "move 1945,355"]) ? "Confirm Purchose" : ""
    AssertEq(m.t.Run(SchedCtx()), 1, "bought")
    AssertEq(m.io.Count("move 400,100"), 1, "confirm clicked")
    AssertEq(m.io.Count("move 1500,100"), 1, "purchase window closed with its X")
    AssertTrue(m.io.Idx("move 1945,355") > m.io.Idx("move 1500,100"), "then the shop")
    AssertEq(m.wh.Count("errors"), 0, "no error")
}

Test_Craft_PartlyCoveredNameMeansShopOpen() {
    ; after the X the name box reads "Lucky Po": still open, the X is tried again
    m := CrMake(Map("pots", ["Lucky Potion"]))
    m.ocr.dyn["2000,200,400,60"] := () => CrLast(m.io, ["move 1945,355"]) = 0 ? CrPicked(m.io, Map("move 100,100", "Lucky Potion"))
        : (m.io.Count("move 1945,355") < 2 ? "Lucky Po" : "")
    AssertEq(m.t.Run(SchedCtx()), 1, "bought")
    AssertEq(m.io.Count("move 1945,355"), 2, "a partial name is still the shop: X clicked again")
    AssertEq(m.wh.Count("errors"), 0, "closed in the end: no error")
}

Test_Craft_LostTileClickIsClickedAgain() {
    ; the first click is lost (the panel still shows an older pick): the same
    ; tile is clicked again before any scrolling
    m := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("2000,200,400,60", ["Speed Potion", "Speed Potion", "Lucky Potion", ""])))
    AssertEq(m.t.Run(SchedCtx()), 1, "bought")
    AssertEq(m.io.Count("wheel down 1"), 0, "no scrolling needed")
    AssertEq(m.wh.Count("errors"), 0, "no error")
}

Test_Craft_ShopStillOpenAfterTheSell() {
    ; the Fishing Shop is still open when the buy starts: no E (it would bring
    ; Captain Flarg's dialog over the shop), no Open Shop, the Buy tab instead
    m := CrMake()
    m.ocr.dyn["570,325,380,70"] := () => CrLast(m.io, ["move 1945,355", "move 1600,100"]) ? "" : "Fishing Shop"
    AssertEq(m.t.BuyHere(SchedCtx()), 2, "both potions bought")
    AssertEq(m.io.Count("down e"), 0, "no E")
    AssertEq(m.io.Count("move 1300,100"), 0, "no Open Shop click")
    AssertEq(m.io.Count("move 1308,1073"), 0, "no dialog clicks")
    iTab := m.io.Idx("move 1241,397")
    AssertTrue(iTab > 0 && iTab < m.io.Idx("move 100,100"), "Buy tab before the first potion")
}

Test_Craft_NameBoxRequiredToBuy() {
    m := CrMake(Map("drop", ["fisher_picked_name"]))
    AssertEq(m.t.Run(SchedCtx()), 0, "no buys")
    AssertEq(m.io.log.Length, 0, "no input at all")
    AssertEq(m.wh.Count("errors"), 1, "reported")
    AssertTrue(InStr(m.wh.Desc("errors"), "fisher_picked_name"), "names the step to record")
}

Test_Craft_IsItem() {
    for t in [["Lucky Potion", "Lucky Potion", true], ["LucI<y Potion", "Lucky Potion", true]
            , ["Haste Potion III`nThe Power of the Wind", "Haste Potion III", true]
            , ["Fortune Potion III", "Fortune Potion II", false], ["Eternal Flame", "Lucky Potion", false]
            , ["", "Lucky Potion", false], ["NULL?", "NULL?", true]
            ; real Windows OCR reads of the creator's shop screenshots (2026-10-26)
            , ["Lucl" Chr(0xAB) "y Potion", "Lucky Potion", true], ["Roiny Bottle", "Rainy Bottle", true]
            , ["Hoste Potion III", "Haste Potion III", true], ["Eternal Flome", "Eternal Flame", true]
            , ["Curruptoine", "Curruptaine", true], ["Hour Gloss", "Hour Glass", true], ["Warp Poti", "Warp Potion", true]
            ; a near read never passes as a different potion
            , ["Fortune Potion III", "Haste Potion III", false], ["Speed Potion", "Lucky Potion", false]
            , ["Warp Poti", "Heavenly Potion", false], ["Lucl" Chr(0xAB) "y Potion", "Speed Potion", false]]
        AssertEq(CraftTask.IsItem(t[1], t[2]), t[3], "IsItem '" t[1] "' vs '" t[2] "'")
    AssertEq(GameLists.Distance("kitten", "sitting"), 3, "edit distance")
    AssertEq(GameLists.Distance("", "abc"), 3, "edit distance from empty")
}

; ---- cauldron -------------------------------------------------------------------------

Test_Craft_CauldronFullSequence() {
    m := CrMake(Map("cauldron", true))
    AssertEq(m.t.Run(SchedCtx()), 2, "buys done")
    io := m.io
    iRoute := io.Idx("down a")
    iFkey := io.Idx("down f", iRoute)
    AssertTrue(iRoute > 0, "cauldron route walked")
    AssertEq(io.Count("down f"), 1, "F pressed once (GUI opened first try)")
    AssertEq(io.Count("down e", iRoute), 0, "E never pressed for the cauldron")
    AssertTrue(iFkey > iRoute + 1, "F only after the route ended")
    iSearch := io.Idx("move 700,100", iFkey)
    iType := io.Idx("type Heavenly Potion", iSearch)
    iResult := io.Idx("move 950,140", iType)
    iOpen := io.Idx("move 900,100", iResult)
    iAdd := io.Idx("move 1000,100", iOpen)
    iClose := io.Idx("move 1100,100", iAdd)
    iReset := io.Idx("down Esc", iClose)
    AssertTrue(iSearch > 0 && iType > iSearch && iResult > iType && iOpen > iResult && iAdd > iOpen && iClose > iAdd && iReset > iClose,
        "search, type, result, open recipe, add all, close, then respawn")
    AssertTrue(io.Idx("down Enter", iReset) > iReset, "the respawn is confirmed")
    AssertEq(io.Count("down q"), 0, "no fisher back route when the cauldron follows")
    AssertTrue(io.Balanced(), "no key left down")
    d := m.wh.Desc("craft")
    AssertTrue(InStr(d, "cauldron") && InStr(d, "Heavenly Potion"), "cauldron outcome reported")
    AssertTrue(!InStr(d, "crafted"), "never claims the potion was crafted")
    AssertEq(m.wh.Count("errors"), 0, "no errors")
}

Test_Craft_CauldronWaitsForTheFade() {
    ; live 2026-11-21: F fades the screen dark, the Workshop shows ~2 s later;
    ; one look at 0.9 s missed it, S + F walked away, it never opened
    clk := {t: 1000}
    m := CrMake(Map("cauldron", true, "now", () => clk.t))
    io := m.io
    m.ocr.map.Delete("600,90,200,65")
    n := {reads: 0}
    ; dark for the first 6 reads after F (1x + 2x per look: ~3 looks, 0.9 s + 2 polls), then the title
    m.ocr.dyn["600,90,200,65"] := () => (io.Idx("down f") && ++n.reads > 6) ? "Stello's Worl<shop" : ""
    m.t.Run(SchedCtx())
    iRoute := io.Idx("down a")
    AssertEq(io.Count("down f", iRoute), 1, "one F: it waited for the Workshop")
    AssertEq(io.Count("down s", iRoute), 0, "no step back")
    AssertTrue(io.Idx("move 700,100", iRoute) > 0, "went on to the search")
    AssertEq(m.wh.Count("errors"), 0, "no error")
    AssertTrue(n.reads > 6, "the title was looked for again after the dark frames")
}

Test_Craft_PortalSplitOfTheShippedRoute() {
    ; the shipped cauldron route walks into the portal of Stella's Sanctuary
    ; at step 86 (s released at 35.95 s); its last two steps (A held 1 s) are
    ; for inside (live 2026-11-21, four recorded walks)
    steps := Input.ParseRoute(CrRead("default_routes")["cauldron"])
    sp := CraftTask.PortalSplit(steps)
    AssertTrue(IsObject(sp), "the shipped route is known")
    AssertEq(sp.to.Length, 86, "86 steps to the portal")
    AssertEq(sp.to[86].key "," sp.to[86].action "," sp.to[86].ms, "s,up,0", "the last one's wait dropped (the teleport is waited for)")
    AssertEq(steps[86].ms, 1139, "the route itself is left as it was")
    AssertEq(sp.inside.Length, 2, "two steps inside")
    AssertEq(sp.inside[1].key "," sp.inside[1].action, "a,down", "A held inside")
    short := Input.ParseRoute([["w", "down", 100], ["w", "up", 0]])
    AssertEq(CraftTask.PortalSplit(short), "", "another route: no split (played whole)")
    AssertEq(CraftTask.PortalSplit(short, 1).to.Length, 1, "its own portalAt")
    AssertEq(CraftTask.PortalSplit(short, 2), "", "portalAt at the end: no split")
}

CrPortalMake(shot := false) {
    steps := [["w", "down", 100], ["w", "up", 50], ["a", "down", 100], ["a", "up", 0]]
    m := CrMake(Map("cauldron", true, "cauldronRoute", steps, "gets", Map("Craft.enabled", 0), "shot", shot))   ; cauldron only: no Fisher walk
    m.cfg.Data("routes")["cauldron"]["portalAt"] := 2
    return m
}

Test_Craft_CauldronWalkWaitsForThePortal() {
    ; through the portal: the black frame, then light; the inside part after it
    m := CrPortalMake()
    io := m.io
    n := {s: 0}
    m.t._sample := (x, y) => (io.Idx("up w") && !io.Idx("down a") && ++n.s <= 16) ? 0x050505 : 0x808080
    m.t.Run(SchedCtx())
    AssertEq(io.Count("down w"), 1, "one walk")
    AssertTrue(io.Idx("down a") > io.Idx("up w"), "inside after the portal")
    AssertTrue(n.s > 16, "it waited through the black frame")
    AssertEq(io.Count("down f"), 1, "then F, the Workshop opened")
    ; the banner alone (the black frame missed) is enough
    m2 := CrPortalMake()
    io2 := m2.io
    m2.t._sample := (x, y) => 0x808080
    m2.ocr.map["990,225,580,75"] := "ellO's"
    lines := []
    m2.t._env._logFn := (txt) => lines.Push(txt)
    m2.t.Run(SchedCtx())
    AssertEq(io2.Count("down w"), 1, "the banner: one walk")
    ; live 1366x768 2026-12-11 17:33: taken as through, the player stood at
    ; the portal (Stella never seen): each walk says what counted
    said := ""
    for l in lines
        said .= InStr(l, "through the portal (") ? l : ""
    AssertTrue(InStr(said, "the banner read 'ellO's'"), "says the banner counted: " said)
}

Test_Craft_CauldronWalkAgainWhenThePortalMissed() {
    ; live 2026-11-21: one walk in four stopped in front of the portal
    m := CrPortalMake()
    io := m.io
    m.t._sample := (x, y) => 0x808080        ; never black, no banner
    lines := []
    m.t._env._logFn := (txt) => lines.Push(txt)
    m.t.Run(SchedCtx())
    ; each walk: the route's W, then the nudge's W (CraftTask.LastMoveKey)
    AssertEq(io.Count("down w"), 2 * CraftTask.WalkTries, "walked " CraftTask.WalkTries " times, each nudged once")
    iW2 := io.Idx("down w", io.Idx("down w", io.Idx("down w") + 1) + 1)
    AssertTrue(io.Idx("down Enter", io.Idx("down w")) < iW2, "respawned between the walks")
    AssertEq(io.Count("down a"), 1, "the inside part once, after the last walk")
    said := 0
    for l in lines
        said += InStr(l, "did not go through the portal") ? 1 : 0
    AssertEq(said, CraftTask.WalkTries, "each miss logged")
    ; missed once (nudge too), then through: two walks
    m2 := CrPortalMake()
    io2 := m2.io
    m2.t._sample := (x, y) => (CrRespawnsBefore(io2, "") >= 1 && io2.Count("up w", io2.Idx("down Enter", io2.Idx("down w"))) >= 1 && !io2.Idx("down a")) ? 0x050505 : 0x808080
    m2.t.Run(SchedCtx())
    AssertEq(CrRespawnsBefore(io2, "down a"), 1, "one respawn: through on the second walk")
}

; live 2026-11-23..24: six first walks "did not go through the portal", each
; second walk did, and nothing on screen was kept to tell why (lag, the
; black frame missed, a short walk). The first miss saves the screen and
; the log says what was seen (a dark frame, the banner's read).
Test_Craft_PortalMissSavesTheScreen() {
    m := CrPortalMake(true)
    io := m.io
    m.t._sample := (x, y) => 0x808080
    m.ocr.map["990,225,580,75"] := "Rolls"
    lines := []
    m.t._env._logFn := (txt) => lines.Push(txt)
    m.t.Run(SchedCtx())
    ; the walks start after each respawn (a nudge between presses W too)
    iW2 := io.Idx("down w", io.Idx("down Enter", io.Idx("down w"))), iW3 := io.Idx("down w", io.Idx("down Enter", iW2))
    AssertTrue(io.Idx("shot") > io.Idx("down w") && io.Idx("shot") < iW2, "the screen saved after the first miss, before walking again")
    AssertTrue(!io.Idx("shot", iW2) || io.Idx("shot", iW2) > iW3, "not again for the second miss")
    said := ""
    for l in lines
        if InStr(l, "did not go through the portal")
            said := l
    AssertTrue(InStr(said, "no dark frame") && InStr(said, "'Rolls'"), "the log says what was seen: " said)
    found := false
    for l in lines
        found := found || InStr(l, "screen where the walk missed the portal saved to")
    AssertTrue(found, "the screen's path logged")
}

; live 2026-11-25 03:24 (vesper_shot_20261125_032413_460): "did not go
; through the portal (no dark frame)" while the screen saved at the miss
; shows the player INSIDE Stella's Sanctuary (its golden beams and the
; landing glow, as in the user's clip at the teleport). The recorded walk
; enters the portal at 35.3 s and the screen is black at ~36.2 s, only
; 0.25 s after the walk to the portal ends (35.95 s): a walk a little ahead
; went black while its last steps were still playing, and nothing looked.
; The route's tail (from the last moment no key is held) is watched too.
Test_Craft_PortalDarkFrameDuringTheWalkCounts() {
    m := CrPortalMake()
    io := m.io
    ; black only while the walk to the portal is still holding W
    m.t._sample := (x, y) => (io.Idx("down w") && !io.Idx("up w")) ? 0x050505 : 0x808080
    lines := []
    m.t._env._logFn := (txt) => lines.Push(txt)
    m.t.Run(SchedCtx())
    AssertEq(CrRespawnsBefore(io, "down a"), 0, "no respawn between the walk and the inside part: it went through")
    AssertTrue(io.Idx("down a") > io.Idx("up w"), "the inside part after the walk")
    for l in lines
        AssertTrue(!InStr(l, "did not go through the portal"), "no miss logged: " l)
}

Test_Craft_PortalTailStartsWhereNoKeyIsHeld() {
    ; the shipped route: nothing is held after step 82 (S released), the last
    ; four steps (A + S into the portal, 3.95 s) are the tail
    sp := CraftTask.PortalSplit(Input.ParseRoute(CrRead("default_routes")["cauldron"]))
    tl := CraftTask.PortalTail(sp.to)
    AssertEq(tl.head.Length, 82, "82 steps before the tail")
    AssertEq(tl.tail.Length, 4, "4 steps in the tail")
    AssertEq(tl.tail[1].key "," tl.tail[1].action, "a,down", "the tail starts with A pressed")
    AssertEq(CraftTask.LastMoveKey(sp.to), "s", "S is the last key walked into the portal")
    ; no moment without a key held: the whole walk is watched
    held := Input.ParseRoute([["w", "down", 100], ["w", "up", 0]])
    AssertEq(CraftTask.PortalTail(held).head.Length, 0, "a route held throughout: no head")
    AssertEq(CraftTask.PortalTail(held).tail.Length, 2, "... all of it watched")
}

; live 2026-11-25 03:45 (vesper_shot_20261125_034506_539) and 04:37: the
; walk stopped just in front of the portal (its corridor, its glow beside
; the player) and the task respawned and walked the whole 40 s route again.
; First the last key walked into the portal is held a moment longer.
; Respawns (Enter) after the first walk's W and before `stopAt` (its first
; entry; "" or not there = up to now).
CrRespawnsBefore(io, stopAt) {
    w := io.Idx("down w")
    if !w
        return 0
    u := (stopAt = "") ? 0 : io.Idx(stopAt, w)
    n := 0, i := w
    while (i <= io.log.Length && (!u || i < u)) {
        n += (io.log[i] = "down Enter") ? 1 : 0
        i++
    }
    return n
}

Test_Craft_PortalShortWalkNudgedIn() {
    m := CrPortalMake()
    io := m.io
    ; through only on the second W press with no respawn in between
    m.t._sample := (x, y) => (io.Count("down w") >= 2 && CrRespawnsBefore(io, "") = 0 && !io.Idx("down a")) ? 0x050505 : 0x808080
    lines := []
    m.t._env._logFn := (txt) => lines.Push(txt)
    m.t.Run(SchedCtx())
    AssertEq(io.Count("down w"), 2, "the walk and one nudge")
    AssertEq(CrRespawnsBefore(io, "down a"), 0, "no respawn: the nudge went through")
    AssertTrue(io.Idx("down a") > io.Idx("down w", io.Idx("down w") + 1), "the inside part after the nudge")
    said := false
    for l in lines
        said := said || InStr(l, "nudged into the portal")
    AssertTrue(said, "the nudge logged")
}

CrFisherMake(n) {
    ; the Fisher's dialog reads only after the n-th walk's E (0 = never);
    ; the "nudge" hops as shipped (Space, W, E)
    m := CrMake(Map("pots", ["Lucky Potion"], "ocr", Map("1150,65,300,70", "")))
    io := m.io
    m.ocr.map.Delete("1150,65,300,70")
    at := () => (n > 0 && io.Count("down w") - io.Count("down Space") >= n)     ; a hop presses Space and W: walks = W - Space
    m.ocr.dyn["1150,65,300,70"] := () => (at() && CrLast(io, ["move 1308,1073"]) > CrLast(io, ["move 1945,355", "move 1600,100"])) ? "Open Shop" : ""
    m.ocr.dyn["960,915,940,265"] := () => (at() && CrLast(io, ["down e"]) > CrLast(io, ["move 1300,100", "move 1700,100", "move 1945,355", "move 1600,100"]))
        ? "Captain Flarg`nClick to skip" : ""
    return m
}

Test_Craft_FisherWalkAgainWhenItMissed() {
    ; the sell trip's check on the craft trip's walk (live: 1 Fisher walk in
    ; 241 missed him and the walk after it arrived): hops, then a respawn
    ; and the walk again
    m := CrFisherMake(2)
    io := m.io
    logs := CrLogs(m)
    AssertEq(m.t.Run(SchedCtx()), 1, "bought on the second walk")
    AssertEq(io.Count("down Space"), CraftTask.FisherNudges, "the hops first")
    AssertEq(io.Count("down w") - io.Count("down Space"), 2, "two walks")
    iHop := io.Idx("down Space")
    iW2 := 0, at := 0
    while (at := io.Idx("down w", at + 1))
        iW2 := at
    AssertTrue(io.Idx("down Enter", iHop) > iHop && io.Idx("down Enter", iHop) < iW2, "respawned between the walks")
    AssertTrue(CrSaid(logs, "the walk missed the Fisher (walk 1/"), "the miss logged")
    AssertTrue(CrSaid(logs, "at the Fisher on walk 2"), "the arrival logged")
    AssertEq(m.wh.Count("errors"), 0, "no error: it bought")
    ; there the first time: one walk, no hop
    m1 := CrFisherMake(1)
    AssertEq(m1.t.Run(SchedCtx()), 1, "bought")
    AssertEq(m1.io.Count("down Space"), 0, "no hop")
    AssertEq(m1.io.Count("down w"), 1, "one walk")
}

Test_Craft_LeftSpotAfterTheCauldron() {
    ; the cauldron part ends with a respawn: not at the fishing spot (live
    ; 2026-11-20: fishing found no panel after all 8 craft runs that fishing followed)
    m := CrMake(Map("cauldron", true))
    AssertEq(m.t.LeftSpot(), false, "before any run")
    m.t.Run(SchedCtx())
    AssertEq(m.t.LeftSpot(), true, "respawned at the cauldron")
    ; the buy trip alone walks its "back" route: at the fishing spot
    m2 := CrMake()
    m2.t.Run(SchedCtx())
    AssertTrue(m2.io.Idx("down q") > 0, "the back route played")
    AssertEq(m2.t.LeftSpot(), false, "back at the fishing spot")
    ; stopped on the way: away
    m3 := CrMake()
    ctx := SchedCtx()
    io3 := m3.io
    m3.ocr.dyn["570,325,380,70"] := () => (io3.Idx("move 1300,100") ? (ctx.Stop(), "") : "")
    m3.t.Run(ctx)
    AssertEq(m3.t.LeftSpot(), true, "stopped at the Fisher")
}

Test_Craft_FisherWalkBounded() {
    ; never there: FisherWalks walks, then reported once as before
    m := CrFisherMake(0)
    io := m.io
    logs := CrLogs(m)
    AssertEq(m.t.Run(SchedCtx()), 0, "nothing bought")
    AssertEq(io.Count("down w") - io.Count("down Space"), CraftTask.FisherWalks, "walked " CraftTask.FisherWalks " times")
    AssertEq(io.Count("down Space"), CraftTask.FisherWalks * CraftTask.FisherNudges, "the hops after each walk")
    AssertEq(io.Count("move 1308,1073"), 0, "no dialog click without his dialog")
    AssertTrue(CrSaid(logs, "dialog not seen"), "reported as before")
    AssertEq(m.wh.Count("errors"), 1, "one report")
    AssertEq(io.Count("down q"), 1, "the walk back still played")
    ; no "nudge" route: the walks alone
    m2 := CrFisherMake(0)
    m2.cfg.Data("routes").Delete("nudge")
    m2.t.Run(SchedCtx())
    AssertEq(m2.io.Count("down Space"), 0, "no hops without the nudge route")
    AssertEq(m2.io.Count("down w"), CraftTask.FisherWalks, "still " CraftTask.FisherWalks " walks")
    ; a stop during the second walk: nothing more
    m3 := CrFisherMake(0)
    ctx := SchedCtx()
    io3 := m3.io
    n := {w: 0}
    m3.ocr.dyn["960,915,940,265"] := () => (io3.Count("down w") - io3.Count("down Space") >= 2 ? (ctx.Stop(), "") : "")
    m3.t.Run(ctx)
    AssertEq(io3.Count("down w") - io3.Count("down Space"), 2, "stopped: no third walk")
}

Test_Craft_CauldronGuiNotOpenEscAndRetry() {
    ; Stella's dialog twice (her name is read), then the cauldron opens
    ; (each try now looks for the title for GuiWaitMs: the Workshop opens with the third F)
    m := CrMake(Map("cauldron", true, "stella", true, "ocr", Map("1200,100,100,30", "Stello")))
    io := m.io
    m.ocr.map.Delete("600,90,200,65")
    m.ocr.dyn["600,90,200,65"] := () => io.Count("down f") >= 3 ? "Stella's Workshop" : ""
    m.t.Run(SchedCtx())
    iRoute := io.Idx("down a")
    AssertEq(io.Count("down f", iRoute), 3, "F pressed three times")
    AssertEq(io.Count("down Esc", iRoute), 3, "Esc after each failed attempt where Stella's dialog showed (+1 = the respawn after the cauldron)")
    AssertEq(io.Count("down s", iRoute), 2, "stepped back twice")
    AssertTrue(io.Idx("move 700,100", iRoute) > 0, "carried on once the Workshop opened")
    AssertEq(m.wh.Count("errors"), 0, "no error when a retry succeeds")
    ; never opens: gives up after exactly 3 tries, no cauldron clicks
    m2 := CrMake(Map("cauldron", true, "stella", true, "ocr", Map("600,90,200,65", "", "1200,100,100,30", "Stello")))
    m2.t.Run(SchedCtx())
    io2 := m2.io
    iRoute2 := io2.Idx("down a")
    AssertEq(io2.Count("down f", iRoute2), 3, "gives up after 3 tries")
    AssertEq(io2.Count("down Esc", iRoute2), 4, "dialog closed after each try (+1 = the respawn)")
    AssertEq(io2.Count("move 700,100"), 0, "search never clicked")
    AssertEq(io2.Count("type Heavenly Potion"), 0, "nothing typed")
    AssertEq(m2.wh.Count("errors"), 1, "errors webhook")
    AssertTrue(io2.Idx("down Enter", iRoute2) > 0, "still respawns")
    AssertTrue(io2.Balanced(), "no key left down")
}

Test_Craft_StellaNotRecognisedNeverPressesEsc() {
    ; stella_dialog calibrated but her name not read: no Esc
    m := CrMake(Map("cauldron", true, "stella", true, "ocr", Map("600,90,200,65", "", "1200,100,100,30", "")))
    m.t.Run(SchedCtx())
    iRoute := m.io.Idx("down a")
    AssertEq(m.io.Count("down f", iRoute), 3, "F tried three times")
    AssertEq(m.io.Count("down Esc", iRoute), 1, "no Esc while trying (1 = only the respawn)")
    AssertEq(m.io.Count("down s", iRoute), 2, "stepped back")
    AssertEq(m.wh.Count("errors"), 1, "errors webhook")
    ; stella_dialog not calibrated: never Esc while trying
    m2 := CrMake(Map("cauldron", true, "ocr", Map("600,90,200,65", "")))
    m2.t.Run(SchedCtx())
    iRoute2 := m2.io.Idx("down a")
    AssertEq(m2.io.Count("down Esc", iRoute2), 1, "not calibrated: no Esc (1 = the respawn)")
    AssertTrue(m2.io.Idx("down Esc", iRoute2) > m2.io.Idx("down s", m2.io.Idx("down s", iRoute2) + 1), "that Esc comes after the last try")
    AssertEq(m2.io.Count("move 700,100"), 0, "search never clicked")
    AssertTrue(m2.io.Idx("down Enter", iRoute2) > 0, "still respawns")
}

Test_Craft_CauldronWrongRecipeAddsNothing() {
    ; the first result is a different recipe: nothing is opened or added
    m := CrMake(Map("cauldron", true, "gets", Map("Craft.craftTarget", "Fortune Potion I")
        , "ocr", Map("800,100,300,80", "Fortune Potion II`nThose who take this Potion will be Blessed.")))
    m.t.Run(SchedCtx())
    io := m.io
    AssertTrue(io.Idx("type Fortune Potion I") > 0, "searched")
    AssertEq(io.Count("move 950,140"), 0, "result not clicked")
    AssertEq(io.Count("move 900,100") + io.Count("move 1000,100"), 0, "no Open Recipe, no Add All")
    AssertTrue(io.Idx("move 1100,100") > 0, "cauldron closed")
    AssertEq(m.wh.Count("errors"), 1, "reported")
    AssertTrue(io.Idx("down Enter", io.Idx("move 1100,100")) > 0, "respawns afterwards")
    ; the right one: clicked in the middle of the card
    m2 := CrMake(Map("cauldron", true, "gets", Map("Craft.craftTarget", "Fortune Potion I")
        , "ocr", Map("800,100,300,80", "Fortune Potion I`nThose who take this Potion will be Blessed.")))
    m2.t.Run(SchedCtx())
    AssertTrue(m2.io.Idx("move 950,140") > 0 && m2.io.Idx("move 1000,100") > m2.io.Idx("move 950,140"), "result, then Add All")
    for pair in [["Fortune Potion I`nx", "Fortune Potion I", true], ["FORTUNE  POTION I", "fortune potion i", true]
            , ["Fortune Potion II", "Fortune Potion I", false], ["Fortune Potion I", "Fortune Potion II", false]
            , ["", "Fortune Potion I", false], ["Haste Potion I", "Fortune Potion I", false]
            , ["Worp Potion", "Warp Potion", true], ["Forbidden Potion lI", "Forbidden Potion II", true]
            , ["Forbidden Potion I", "Forbidden Potion II", false], ["Godly Potion", "Godly Potion", true]]
        AssertEq(CraftTask.IsRecipe(pair[1], pair[2]), pair[3], "IsRecipe '" pair[1] "' vs '" pair[2] "'")
}

CrGodlyOcr() => Map("800,100,300,80", "Godly Potion`nGives you 4 hours of [Lord of the Sky]"
    , "800,190,300,80", "Godly Potion`nGives you 4 hours of [Lord of the Seo]"
    , "800,280,300,80", "Godly Potion`nGives you 4 hours of [Lord of HeII]")

Test_Craft_GodlyPicksTheCardOfItsLord() {
    ; the three Godly Potions share a title: the description picks the card
    for t in [["Godly Potion (Zeus)", "move 950,140"], ["Godly Potion (Poseidon)", "move 950,230"], ["Godly Potion (Hades)", "move 950,320"]] {
        m := CrMake(Map("cauldron", true, "result2", true, "gets", Map("Craft.craftTarget", t[1]), "ocr", CrGodlyOcr()))
        m.t.Run(SchedCtx())
        AssertTrue(m.io.Idx("type Godly Potion") > 0, t[1] ": plain name typed")
        AssertEq(m.io.Count("type " t[1]), 0, t[1] ": the label is never typed")
        iCard := m.io.Idx(t[2])
        AssertTrue(iCard > 0, t[1] ": its card clicked (" t[2] ")")
        AssertTrue(m.io.Idx("move 1000,100") > iCard, t[1] ": then Add All")
        AssertEq(m.wh.Count("errors"), 0, t[1] ": no error")
    }
}

Test_Craft_GodlyWithoutSecondCardOnlyReadsTheFirst() {
    ; without cauldron_result_2 only the first card can be read: Zeus works,
    ; Hades (third card) is reported and nothing is added
    m := CrMake(Map("cauldron", true, "gets", Map("Craft.craftTarget", "Godly Potion (Zeus)"), "ocr", CrGodlyOcr()))
    m.t.Run(SchedCtx())
    AssertTrue(m.io.Idx("move 950,140") > 0, "Zeus: first card clicked")
    m2 := CrMake(Map("cauldron", true, "gets", Map("Craft.craftTarget", "Godly Potion (Hades)"), "ocr", CrGodlyOcr()))
    m2.t.Run(SchedCtx())
    AssertEq(m2.io.Count("move 950,140") + m2.io.Count("move 950,320"), 0, "Hades: no card clicked")
    AssertEq(m2.io.Count("move 1000,100"), 0, "Hades: no Add All")
    AssertEq(m2.wh.Count("errors"), 1, "Hades: reported")
}

Test_GameLists_ShopAndRecipes() {
    AssertEq(GameLists.Shop.Length, 15, "15 shop items")
    AssertEq(GameLists.Shop[1], "Lucky Potion", "shop starts with Lucky Potion")
    AssertEq(GameLists.Recipes[GameLists.Recipes.Length], "Void Heart", "Void Heart is a recipe")
    AssertEq(GameLists.SearchName("Godly Potion (Hades)"), "Godly Potion", "label dropped")
    AssertEq(GameLists.DescHint("Godly Potion (Poseidon)"), "Lord of the Sea", "Poseidon = sea")
    AssertEq(GameLists.DescHint("Godly Potion (zeus)"), "Lord of the Sky", "Zeus = sky")
    AssertEq(GameLists.DescHint("Fortune Potion II"), "", "no hint")
    AssertTrue(InStr(GameLists.Fold("[Lord of HeII]"), GameLists.Fold("Lord of Hell")), "font look-alikes folded")
    for g in ["Godly Potion (Zeus)", "Godly Potion (Poseidon)", "Godly Potion (Hades)"] {
        found := false
        for r in GameLists.Recipes
            found := found || (r = g)
        AssertTrue(found, g " is a recipe")
    }
    AssertEq(GameLists.SearchName("Fortune Potion II"), "Fortune Potion II", "plain name unchanged")
    AssertEq(GameLists.ShopName("  wind   ESSENCE "), "Wind essence", "shop spelling")
    AssertEq(GameLists.ShopName("Fortune Potion I"), "", "not sold")
    seen := Map()
    for n in GameLists.Shop {
        AssertTrue(!seen.Has(StrLower(n)), "unique " n)
        seen[StrLower(n)] := 1
    }
}

Test_Craft_EmptyOrMissingCauldronRouteSkipsWithoutF() {
    ; an empty cauldron route (as a user may leave it)
    m := CrMake(Map("gets", Map("Craft.cauldron", 1, "Craft.craftTarget", "Heavenly Potion"), "cauldronRoute", []))
    AssertEq(m.t.Run(SchedCtx()), 2, "buying unaffected")
    AssertEq(m.io.Count("down f"), 0, "no F press")
    AssertEq(m.io.Count("move 600,100") + m.io.Count("move 700,100"), 0, "no cauldron clicks")
    AssertTrue(m.wh.Count("errors") >= 1, "errors webhook for the empty route")
    AssertTrue(m.io.Idx("down q") > 0, "fisher back route used instead")
    n := m.wh.Count("errors")
    m.t.Run(SchedCtx())
    AssertEq(m.wh.Count("errors"), n, "reported once only")
    ; empty cauldron route only
    m2 := CrMake(Map("cauldron", true, "cauldronRoute", []))
    m2.t.Run(SchedCtx())
    AssertEq(m2.io.Count("down f"), 0, "empty cauldron route: no F")
    AssertEq(m2.wh.Count("errors"), 1, "one error")
    ; missing route key
    m3 := CrMake(Map("cauldron", true, "cauldronRoute", "DEL"))
    m3.t.Run(SchedCtx())
    AssertEq(m3.io.Count("down f"), 0, "missing cauldron route: no F")
    AssertEq(m3.wh.Count("errors"), 1, "one error")
    ; no craft target configured
    m5 := CrMake(Map("cauldron", true, "gets", Map("Craft.craftTarget", "")))
    m5.t.Run(SchedCtx())
    AssertEq(m5.io.Count("down f"), 0, "no target: no F")
    AssertEq(m5.wh.Count("errors"), 1, "one error")
    ; missing cauldron calibration
    m6 := CrMake(Map("cauldron", true, "drop", ["cauldron_add_all"]))
    m6.t.Run(SchedCtx())
    AssertEq(m6.io.Count("down f"), 0, "missing calibration: no F")
    AssertEq(m6.wh.Count("errors"), 1, "one error")
}

Test_Craft_CauldronOnlyWhenBuyingImpossible() {
    ; nothing to buy but the cauldron is fully set up: still goes to Stella
    m := CrMake(Map("cauldron", true, "drop", ["fisher_confirm"]))
    m.t.Run(SchedCtx())
    AssertEq(m.io.Count("move 100,100"), 0, "no fisher clicks")
    AssertEq(m.io.Count("down w"), 0, "fisher not visited")
    AssertEq(m.io.Count("down f"), 1, "cauldron still done")
}

; Fish shop (Craft.enabled) off, cauldron on: the cauldron ran never, because
; CanRun said false (the user's run, 2026-11-19). Now it is its own task.
Test_Craft_CauldronRunsOnItsOwnWithFishShopOff() {
    clk := {t: 1000000}
    m := CrMake(Map("cauldron", true, "now", () => clk.t, "gets", Map("Craft.enabled", 0)))
    AssertEq(m.t.CanRun(SchedState()), true, "first run since start: the cauldron is due")
    AssertEq(m.t.BuyDue(), false, "no buying with the Fish shop off")
    logs := CrLogs(m)
    m.t.Run(SchedCtx())
    io := m.io
    AssertEq(io.Count("down a"), 1, "the cauldron route played")
    AssertEq(io.Count("down f"), 1, "F pressed at the cauldron")
    AssertEq(io.Count("down w") + io.Count("down e") + io.Count("down q"), 0, "no fisher route, no E")
    AssertEq(io.Count("move 100,100") + io.Count("move 200,100"), 0, "no potion tile clicked")
    AssertTrue(CrSaid(logs, "cauldron only (Fish shop off)"), "the log says which part ran")
    AssertEq(m.t.CanRun(SchedState()), false, "idle without a notification")
    ; a crafted notification, latched across ticks, brings it back
    clk.t += 10 * 60000
    m.ocr.map["5,6,70,80"] := "Auto crafted Lucky Potion x1"
    AssertEq(m.t.CanRun(SchedState()), true, "crafted notification")
    m.ocr.map["5,6,70,80"] := ""
    clk.t += 20000
    AssertEq(m.t.CanRun(SchedState()), true, "latched until the run happens")
    m.io.log := []
    m.t.Run(SchedCtx())
    AssertEq(m.io.Count("down f"), 1, "second cauldron run")
    AssertEq(m.io.Count("down w") + m.io.Count("down e"), 0, "still no fisher walk")
    AssertEq(m.t.CanRun(SchedState()), false, "latch cleared")
}

Test_Craft_BothOffNeverRuns() {
    m := CrMake(Map("gets", Map("Craft.enabled", 0, "Craft.cauldron", 0)))
    AssertEq(m.t.CanRun(SchedState()), false, "both off")
    m2 := CrMake(Map("cauldron", true, "gets", Map("Craft.enabled", 0)))
    AssertEq(m2.t.CanRun(SchedState()), true, "cauldron on alone")
}

Test_Craft_BuyingOnCauldronOffIsUnchanged() {
    m := CrMake()
    AssertEq(m.t.CanRun(SchedState()), true, "notification latched")
    AssertEq(m.t.Run(SchedCtx()), 2, "both potions bought")
    AssertEq(m.io.Count("down f"), 0, "no cauldron")
    AssertTrue(m.io.Idx("down q") > 0, "back route walked")
}

Test_Craft_BuyHereNothingWithFishShopOff() {
    m := CrMake(Map("cauldron", true, "gets", Map("Craft.enabled", 0)))
    AssertEq(m.t.BuyHere(SchedCtx()), 0, "buys nothing")
    AssertEq(m.io.log.Length, 0, "no input at all")
    AssertEq(m.t.CanRun(SchedState()), true, "the cauldron is still due as its own task")
    ; a crafted notification latched during a long task that holds craft off (priority 4)
    ; is not lost: only a run or a buy clears it
    clk := {t: 1000000}
    m2 := CrMake(Map("now", () => clk.t))
    m2.t.Run(SchedCtx())
    clk.t += 10 * 60000
    m2.ocr.map["5,6,70,80"] := "Auto crafted Lucky Potion x1"
    m2.t.CanRun(SchedState())                    ; seen on the App tick during the fight
    m2.ocr.map["5,6,70,80"] := ""
    Loop 5 {
        clk.t += 60000                           ; the fight goes on, the toast is gone
        AssertEq(m2.t.CanRun(SchedState()), true, "latch survives the hold " A_Index)
    }
}

; ---- stop ------------------------------------------------------------------------------

Test_Craft_PreemptDoesNotRepeatAnAddAllClick() {
    for moment in ["move 900,100", "move 1000,100"] {
        target := moment
        clk := {t: 1000000}
        m := CrMake(Map("cauldron", true, "now", () => clk.t, "gets", Map("Craft.enabled", 0, "Craft.timer", 1)))
        m.t.Reset()
        clk.t += 10 * 60000
        state := SchedState(), ctx := SchedCtx()
        AssertTrue(m.t.CanRun(state), "timer is due")
        io := m.io
        io.DefineProp("ClickHere", {Call: (self) => (self.log.Push("click")
            , self.log[self.log.Length - 1] = target ? ctx.RequestPreempt() : 0)})
        m.t.Run(ctx)
        AssertTrue(ctx.IsPreempted(), "interrupted at the intended click")
        AssertEq(m.t.CanRun(state), target = "move 900,100", "only retry if Add All was not sent")
        clk.t += 10 * 60000
        AssertTrue(m.t.CanRun(state), "the next timer interval still runs")
    }
}

Test_Craft_StopMidFlowReleasesKeysAndAborts() {
    n := 1
    while (n <= 260) {
        m := CrMake(Map("cauldron", true))
        ctx := CrStopCtx(n, m.io)
        m.t.Run(ctx)
        if !m.io.Balanced()
            throw Error("keys left down when stopped after " n " checks")
        if (ctx.stopAt >= 0) {
            i := ctx.stopAt + 1
            while (i <= m.io.log.Length) {
                e := m.io.log[i]
                if (SubStr(e, 1, 4) = "move" || e = "click" || SubStr(e, 1, 4) = "type" || e = "down f")
                    throw Error("'" e "' after stop at check " n)
                i++
            }
            addSent := CrClicksAt(m.io, "move 1000,100") > 0
            AssertEq(m.t.CanRun(SchedState()), !addSent, "retry depends on whether Add All was sent (stop at " n ")")
        }
        n += 13
    }
    ; stopped before anything: F never pressed
    m := CrMake(Map("cauldron", true))
    c := SchedCtx()
    c.Stop()
    m.t.Run(c)
    AssertEq(m.io.log.Length, 0, "pre-stopped run does nothing")
}

; ---- no blind clicks (live 2026-11-02: a click on an empty spot went
; through a panel into the world and opened Roblox's "Buy Robux" prompt) ----

CrLogs(m) {
    logs := []
    m.t._env._logFn := (s) => logs.Push(s)
    return logs
}

CrSaid(logs, text) {
    for l in logs
        if InStr(l, text)
            return true
    return false
}

; Clicks at a point (its move followed by a click; the move over a tile
; before the wheel is not one).
CrClicksAt(io, move) {
    n := 0
    for i, e in io.log
        n += (e = move && i < io.log.Length && io.log[i + 1] = "click") ? 1 : 0
    return n
}

CrPromptReported(wh) {
    for s in wh.sent
        if (s.event = "errors" && InStr(s.title, "Purchase prompt"))
            return true
    return false
}

Test_Craft_DialogClicksOnlyWithHisDialogUp() {
    ; E did not open his dialog: the dialog clicks (1308,1073) are never made
    m := CrMake(Map("ocr", Map("1150,65,300,70", "", "960,915,940,265", "")))
    logs := CrLogs(m)
    AssertEq(m.t.Run(SchedCtx()), 0, "nothing bought")
    AssertEq(m.io.Count("move 1308,1073"), 0, "no dialog click without his dialog")
    AssertEq(m.io.Count("move 1300,100"), 0, "no Open Shop click")
    AssertTrue(CrSaid(logs, "dialog not seen"), "logged why")
    AssertEq(m.wh.Count("errors"), 1, "reported")
    ; his dialog is up but Open Shop shows late: the dialog clicks happen
    ; (the first two reads are the walk's arrival check: no button, his dialog)
    m2 := CrMake(Map("ocr", Map("1150,65,300,70", ["", "", "", "", "Open Shop"])))
    AssertEq(m2.t.Run(SchedCtx()), 2, "bought")
    AssertTrue(m2.io.Idx("move 1308,1073") > 0, "dialog clicked")
    ; the halfway skip click only while his dialog is still up
    m3 := CrMake(Map("ocr", Map("1150,65,300,70", ["", "", "", ""])))
    m3.ocr.dyn["960,915,940,265"] := () => (m3.io.Idx("down e") && m3.io.Count("click", m3.io.Idx("down e")) < 2) ? "Captain Flarg`nClick to skip" : ""
    m3.t.Run(SchedCtx())
    AssertEq(m3.io.Count("move 1308,1073"), 1, "dialog clicks once, no skip click once the dialog is gone")
}

Test_Craft_BuyTabOnlyWithTheShopOpen() {
    ; Open Shop clicked but the shop never opens: no Buy tab, no tile click
    m := CrMake(Map("ocr", Map("570,325,380,70", "")))
    logs := CrLogs(m)
    AssertEq(m.t.BuyHere(SchedCtx()), 0, "nothing bought")
    AssertTrue(m.io.Idx("move 1300,100") > 0, "Open Shop clicked")
    AssertEq(m.io.Count("move 1241,397"), 0, "Buy tab never clicked blind")
    AssertEq(m.io.Count("move 100,100") + m.io.Count("move 200,100"), 0, "no tile clicked")
    AssertTrue(CrSaid(logs, "Fishing Shop did not open"), "logged why")
    AssertEq(m.t.BuyDue(), true, "the buy stays due")
    ; a purchase prompt after the Buy tab: closed with Esc, no tile clicked
    m2 := CrMake(Map("promptAfter", "move 1241,397"))
    m2.t.BuyHere(SchedCtx())
    AssertTrue(m2.io.Idx("down Esc", m2.io.Idx("move 1241,397")) > 0, "closed with Esc")
    AssertEq(m2.io.Count("move 100,100") + m2.io.Count("move 200,100"), 0, "no tile clicked after the prompt")
    AssertTrue(CrPromptReported(m2.wh), "reported")
}

Test_Craft_TileOnlyWhileTheShopIsOpen() {
    ; the shop went away after the first purchase: the next tile is never clicked
    m := CrMake()
    io := m.io
    m.ocr.dyn["570,325,380,70"] := () => (io.Idx("move 400,100") || !io.Idx("move 1300,100")) ? "" : "Fishing Shop"
    logs := CrLogs(m)
    m.t.Run(SchedCtx())
    AssertTrue(io.Idx("move 100,100") > 0, "first tile clicked")
    AssertEq(CrClicksAt(io, "move 200,100"), 0, "second tile never clicked without the shop")
    AssertTrue(CrSaid(logs, "Fishing Shop is not open"), "logged why")
    ; a purchase prompt after a tile click: closed, Buy never pressed
    m2 := CrMake(Map("pots", ["Lucky Potion"], "promptAfter", "move 100,100"))
    m2.t.Run(SchedCtx())
    AssertTrue(m2.io.Idx("down Esc", m2.io.Idx("move 100,100")) > 0, "closed with Esc")
    AssertEq(m2.io.Count("move 1400,100"), 0, "Buy never pressed after the prompt")
    AssertTrue(CrPromptReported(m2.wh), "reported")
}

; a Roblox Robux prompt over the purchase window's confirm (seen by one pixel
; colour): Esc, never the confirm click
Test_Craft_NoConfirmClickUnderARobuxPrompt() {
    m := CrMake(Map("pots", ["Lucky Potion"], "promptAfter", "move 300,100"))
    m.t.Run(SchedCtx())
    io := m.io
    iType := io.Idx("move 300,100")
    AssertTrue(iType > 0, "the amount box clicked")
    AssertEq(io.Idx("move 400,100", iType), 0, "confirm never clicked")
    AssertTrue(io.Idx("down Esc", iType) > 0, "the prompt closed with Esc")
    AssertTrue(CrPromptReported(m.wh), "reported")
    AssertTrue(InStr(m.wh.Desc("craft"), "not bought: a Roblox purchase prompt was up"), "the summary says why")
}

Test_Craft_RetriesWhenTheRecipeDidNotSelect() {
    for selectsOnRetry in [false, true] {
        m := CrMake(Map("cauldron", true))
        io := m.io
        logs := CrLogs(m)
        willSelect := selectsOnRetry
        m.t._env.ocrFn := (x, y, w, h, scale := 1) => (x = 40 && y = 286)
            ? (willSelect && CrClicksAt(io, "move 900,100") > 1 ? "Potion of Bound" : "[ Select o Recipe ]")
            : CrOcrRead(m.ocr, x, y, w, h)
        m.t.Run(SchedCtx())
        AssertEq(CrClicksAt(io, "move 900,100"), 2, "one retry after the recipe stayed unselected")
        AssertEq(CrClicksAt(io, "move 1000,100"), selectsOnRetry ? 1 : 0, "Add All only after the recipe selects")
        if !selectsOnRetry
            AssertTrue(CrSaid(logs, "recipe stayed unselected"), "log names the failed step")
    }
}

Test_Craft_CauldronClicksOnlyWithTheWorkshopOpen() {
    ; the workshop is gone after the card click: Open Recipe, Add All and the
    ; close click are never made
    m := CrMake(Map("cauldron", true))
    io := m.io
    m.ocr.map.Delete("600,90,200,65")
    m.ocr.dyn["600,90,200,65"] := () => io.Idx("move 950,140") ? "" : "Stella's Workshop"
    logs := CrLogs(m)
    m.t.Run(SchedCtx())
    AssertTrue(io.Idx("move 950,140") > 0, "card clicked")
    AssertEq(io.Count("move 900,100") + io.Count("move 1000,100") + io.Count("move 1100,100"), 0, "nothing clicked after the workshop went")
    AssertTrue(CrSaid(logs, "Workshop is not open"), "logged why")
    ; wrong recipe and the workshop gone: no close click
    m2 := CrMake(Map("cauldron", true, "gets", Map("Craft.craftTarget", "Fortune Potion I")
        , "ocr", Map("800,100,300,80", "Fortune Potion II`nThose who take this Potion will be Blessed.")))
    io2 := m2.io
    m2.ocr.map.Delete("600,90,200,65")
    m2.ocr.dyn["600,90,200,65"] := () => io2.Idx("type Fortune Potion I") ? "" : "Stella's Workshop"
    m2.t.Run(SchedCtx())
    AssertEq(io2.Count("move 1100,100"), 0, "close never clicked without the workshop")
    ; a purchase prompt after Open Recipe: closed, Add All never clicked
    m3 := CrMake(Map("cauldron", true, "promptAfter", "move 900,100"))
    m3.t.Run(SchedCtx())
    AssertTrue(m3.io.Idx("down Esc", m3.io.Idx("move 900,100")) > 0, "closed with Esc")
    AssertEq(m3.io.Count("move 1000,100"), 0, "Add All never clicked after the prompt")
    AssertTrue(CrPromptReported(m3.wh), "reported")
}

; ---- the Craft button after Add All (owner 2026-11-23: "click add all and
; craft just in case") ------------------------------------------------------

; a line read on the screen, centred at x, y
CrLine(text, x, y) => {text: text, x: x, y: y, l: x - 50, t: y - 15, r: x + 50, b: y + 15}

Test_Craft_CauldronCraftAfterAddAll() {
    ; the fakes' Add All is at 1000,100, the Workshop's title box at x 600:
    ; the box searched is 0..1900 x 0..550. The Craft line nearest Add All
    ; is clicked; "Auto Craft", "Crafted" and the toast never are.
    lines := [CrLine("Add All", 1000, 100), CrLine("Auto Craft", 1300, 300), CrLine("Heavenly Potion was automatically crafted", 900, 400)
        , CrLine("Crafted", 500, 200), CrLine("Croft", 1000, 300), CrLine("Craft", 1600, 500)]
    m := CrMake(Map("cauldron", true, "lines", (x, y, w, h, scale := 1) => lines))
    logs := CrLogs(m)
    AssertEq(m.t.Run(SchedCtx()), 2, "buys done")
    io := m.io
    iAdd := io.Idx("move 1000,100")
    iCraft := io.Idx("move 1000,300", iAdd)
    iClose := io.Idx("move 1100,100", iCraft)
    AssertTrue(iAdd > 0 && iCraft > iAdd && iClose > iCraft, "Add All, then Craft, then the close")
    AssertEq(CrClicksAt(io, "move 1000,300"), 1, "Craft clicked once")
    AssertEq(io.Count("move 1300,300") + io.Count("move 500,200") + io.Count("move 900,400") + io.Count("move 1600,500"), 0
        , "never Auto Craft, Crafted, the toast, nor a farther Craft line")
    AssertTrue(io.Idx("down Enter", iClose) > iClose, "respawns afterwards")
    AssertTrue(CrSaid(logs, "the Craft button found on screen at 1000,300"), "logged where")
    d := m.wh.Desc("craft")
    AssertTrue(InStr(d, "clicked Open Recipe, Add All and Craft"), "the report says Craft was clicked: " d)
    AssertTrue(!InStr(d, "crafted"), "never claims the potion was crafted")
    AssertEq(m.wh.Count("errors"), 0, "no errors")
    AssertEq(m.t._cauldronDue, false, "the visit is done")
    ; read only at 2x (small letters): found on the second read
    m2 := CrMake(Map("cauldron", true, "lines", (x, y, w, h, scale := 1) => scale = 2 ? [CrLine("CRAFT!", 800, 350)] : [CrLine("Add All", 1000, 100)]))
    m2.t.Run(SchedCtx())
    AssertTrue(m2.io.Idx("move 800,350", m2.io.Idx("move 1000,100")) > 0, "found at 2x and clicked after Add All")
}

; Add All moves with the recipe (tester 2026-12-04, 1920x1080: Heavenly
; Potion's longer ingredient list put the button under the recorded point,
; "it just misses the button by going above it"). Found by its words near
; the recorded point; the Craft search follows the found button.
Test_Craft_CauldronAddAllFoundByItsWords() {
    lines := [CrLine("Add All", 1000, 260), CrLine("Craft", 1000, 460)]
    m := CrMake(Map("cauldron", true, "lines", (x, y, w, h, scale := 1) => lines))
    logs := CrLogs(m)
    m.t.Run(SchedCtx())
    io := m.io
    iAdd := io.Idx("move 1000,260")
    AssertTrue(iAdd > 0, "Add All clicked where it reads")
    AssertEq(io.Count("move 1000,100"), 0, "never the recorded spot above it")
    AssertTrue(io.Idx("move 1000,460", iAdd) > iAdd, "Craft found under the moved Add All")
    AssertTrue(CrSaid(logs, "Add All found on screen at 1000,260"), "logged where")
    ; "Add Everything" and a 2x-only read count too; other lines never do
    m2 := CrMake(Map("cauldron", true, "lines", (x, y, w, h, scale := 1) => scale = 2
        ? [CrLine("Auto ADD", 900, 200), CrLine("Add Everything", 1050, 230)] : [CrLine("Auto ADD", 900, 200)]))
    m2.t.Run(SchedCtx())
    AssertTrue(m2.io.Idx("move 1050,230") > 0, "Add Everything read at 2x")
    AssertEq(m2.io.Count("move 900,200"), 0, "never Auto ADD")
    ; nothing reads: the recorded point as before
    m3 := CrMake(Map("cauldron", true, "lines", (x, y, w, h, scale := 1) => []))
    m3.t.Run(SchedCtx())
    AssertTrue(m3.io.Idx("move 1000,100") > 0, "falls back to the recorded point")
}

Test_Craft_CauldronCraftRecordedPointFirst() {
    ; cauldron_craft recorded: clicked, the screen is never searched for it
    n := {reads: 0}
    m := CrMake(Map("cauldron", true, "points", Map("cauldron_craft", {x: 1200, y: 100, color: 0x55555A})
        , "lines", (x, y, w, h, scale := 1) => (n.reads += 1, [CrLine("Craft", 1000, 300)])))
    m.t.Run(SchedCtx())
    io := m.io
    iAdd := io.Idx("move 1000,100")
    iCraft := io.Idx("move 1200,100", iAdd)
    AssertTrue(iAdd > 0 && iCraft > iAdd && io.Idx("move 1100,100", iCraft) > iCraft, "Add All, the recorded Craft, the close")
    AssertEq(io.Count("move 1000,300"), 0, "not the one a screen read would give")
    AssertEq(n.reads, 2, "only Add All's own search reads the screen (1x, 2x): none for Craft")
    AssertTrue(InStr(m.wh.Desc("craft"), "Add All and Craft"), "reported")
    ; the found-on-screen Workshop keeps the recorded Craft point too
    p := Map("cauldron_craft", {x: 1200, y: 100}, "cauldron_add_all", {x: 1000, y: 100})
    AssertEq(m.t._CraftPoint(p).x, 1200, "the recorded point wins")
}

Test_Craft_CauldronCraftNotFoundStillCloses() {
    ; no Craft in the box (one far right in the result list, one under it):
    ; logged, a screen of the open recipe saved, not an error, the close
    ; still clicked and the visit counts as done
    m := CrMake(Map("cauldron", true, "shot", true
        , "lines", (x, y, w, h, scale := 1) => [CrLine("Craft", 2200, 300), CrLine("Craft", 1000, 900), CrLine("Open Recipe", 300, 400)]))
    logs := CrLogs(m)
    AssertEq(m.t.Run(SchedCtx()), 2, "buys done")
    io := m.io
    iAdd := io.Idx("move 1000,100")
    iShot := io.Idx("shot", iAdd)
    iClose := io.Idx("move 1100,100", iShot)
    AssertTrue(iAdd > 0 && iShot > iAdd && iClose > iShot, "Add All, the screen saved, then the close")
    AssertEq(CrClicksAt(io, "move 1100,100"), 1, "closed")
    AssertEq(io.Count("move 2200,300") + io.Count("move 1000,900") + io.Count("move 300,400"), 0, "nothing outside the box, nor Open Recipe again")
    AssertTrue(io.Idx("down Enter", iClose) > iClose, "respawns afterwards")
    AssertTrue(CrSaid(logs, "Craft button was not found"), "logged")
    AssertTrue(CrSaid(logs, "screen of the open recipe saved to"), "the screen's path logged")
    d := m.wh.Desc("craft")
    AssertTrue(InStr(d, "clicked Open Recipe and Add All") && InStr(d, "Craft button not found (screen saved)"), "reported: " d)
    AssertEq(m.wh.Count("errors"), 0, "not an error: Add All happened")
    AssertEq(m.t._cauldronDue, false, "the trip still counts")
    ; no screen could be saved: said without "(screen saved)"
    m2 := CrMake(Map("cauldron", true))
    m2.t.Run(SchedCtx())
    d2 := m2.wh.Desc("craft")
    AssertTrue(InStr(d2, "Craft button not found") && !InStr(d2, "screen saved"), "no screen, not claimed: " d2)
    AssertTrue(CrClicksAt(m2.io, "move 1100,100") = 1, "closed")
}

Test_Craft_CauldronCraftOnlyWithTheWorkshopOpen() {
    ; the Workshop's title is gone after Add All: Craft is never clicked
    m := CrMake(Map("cauldron", true, "lines", (x, y, w, h, scale := 1) => [CrLine("Craft", 1000, 300)]))
    io := m.io
    m.ocr.map.Delete("600,90,200,65")
    m.ocr.dyn["600,90,200,65"] := () => io.Idx("move 1000,100") ? "" : "Stella's Workshop"
    logs := CrLogs(m)
    m.t.Run(SchedCtx())
    AssertTrue(CrClicksAt(io, "move 1000,100") = 1, "Add All clicked")
    AssertEq(io.Count("move 1000,300"), 0, "Craft never clicked without the Workshop")
    AssertEq(io.Count("move 1100,100"), 0, "nor the close")
    AssertTrue(CrSaid(logs, "the Craft button not clicked: Stella's Workshop is not open"), "logged why")
    AssertTrue(InStr(m.wh.Desc("craft"), "Craft not clicked"), "reported")
    ; the recorded point: the same
    m2 := CrMake(Map("cauldron", true, "points", Map("cauldron_craft", {x: 1200, y: 100, color: 0x55555A})))
    io2 := m2.io
    m2.ocr.map.Delete("600,90,200,65")
    m2.ocr.dyn["600,90,200,65"] := () => io2.Idx("move 1000,100") ? "" : "Stella's Workshop"
    m2.t.Run(SchedCtx())
    AssertEq(io2.Count("move 1200,100"), 0, "the recorded Craft never clicked without the Workshop")
    ; a purchase prompt after Add All: closed, Craft never clicked
    m3 := CrMake(Map("cauldron", true, "promptAfter", "move 1000,100", "lines", (x, y, w, h, scale := 1) => [CrLine("Craft", 1000, 300)]))
    m3.t.Run(SchedCtx())
    AssertTrue(m3.io.Idx("down Esc", m3.io.Idx("move 1000,100")) > 0, "the prompt closed with Esc")
    AssertEq(m3.io.Count("move 1000,300"), 0, "Craft never clicked after the prompt")
}

Test_Craft_IsCraftButton() {
    for t in ["Craft", "Croft", "CRAFT", "Craft!", "Cratt", "Craff", "(raft", "Grafl", "Cr aft", Chr(0x2022) " Craft", "Craft o"]
        AssertTrue(CraftTask.IsCraftButton(t), "'" t "' is the Craft button")
    for t in ["Crafted", "Crafting", "Auto", "Auto Craft", "Add All", "Add All Craft", "Craft Auto", "Open Recipe"
            , "Heavenly Potion was automatically crafted", "Auto Crafted", "Draft", "Aircraft", "Soft", "", "o"]
        AssertEq(CraftTask.IsCraftButton(t), false, "'" t "' is not")
    ; the box: from the left edge to short of the Workshop's title, around Add All
    b := CraftTask.CraftSearchBox(Map("cauldron_add_all", {x: 1104, y: 911}, "cauldron_gui", {x: 1975, y: 217, w: 403, h: 59}))
    AssertEq(b.x "," b.y "," b.w "," b.h, "0,411,1955,950", "the preset's Add All with the Workshop found on screen")
    AssertEq(CraftTask.CraftSearchBox(Map("cauldron_gui", {x: 1975, y: 217, w: 403, h: 59})), "", "no Add All: no box")
}

; live 2026-11-10: 'Open Slpep' was not taken for his Open Shop button,
; nothing was bought and the craft walked a whole trip back to buy
Test_Craft_OpenShopLiveMisreads() {
    ; live 2026-11-23 05:35: 'Opw% *hop' twice (S read as *, e/n as w%):
    ; nothing bought on two trips
    for t in ["Opq6 *hoo", "ghøp_ Op", "Open Shop", "open$hop", "Opw% *hop", "Op3n #hop", "Open .hop"]
        AssertTrue(CraftTask.OpenShopUp(t), "'" t "' is his Open Shop button")
    for t in ["Sell Fish", "Leave", "Captain Flarg", "", "hope", "Shot", "Opw% *hop Sell Fish"]
        AssertEq(CraftTask.OpenShopUp(t), false, "'" t "' is not")
}

Test_Craft_OpenShopButtonReadsWhenMisread() {
    for t in ["Open Shop", "[ Open Shop ]", "Open Slpep", "Open Sh0p", "0pen Shop", "open$hop", "Open $hop"]
        AssertTrue(CraftTask.OpenShopUp(t), "'" t "' is his Open Shop button")
    for t in ["Sell Fish", "Open Shop Sell Fish", "Leave", "", "Opened"]
        AssertTrue(!CraftTask.OpenShopUp(t), "'" t "' is not")
}

; ---- gears at Jake's Workshop (users asked 2026-12-05) -----------------------
; Jake (spawn side, no portal): E, his dialog's [Open], then the same Workshop
; window as Stella's (title 'Joke's Workshop', Gear / Aura / Item tabs, cards
; "[T-I] Luck Glove [Right]", Open Recipe, then Add Everything and Craft).

CrJake(gets := "", extra := "") {
    g := Map("Craft.gear", 1, "Craft.gearTarget", "Luck Glove")
    if (gets is Map)
        for k, v in gets
            g[k] := v
    o := Map("toast", false, "gets", g, "jakeRoute", [["d", "down", 100], ["d", "up", 0]]
        , "ocr", Map("600,90,200,65", "Joke's Workshop"
            , "800,100,300,80", "[T-I] Luck Glove [Right]`nA glove with a really simple structure."))
    if (extra is Map)
        for k, v in extra
            o[k] := v
    return CrMake(o)
}

Test_Craft_GearCardTitleMatches() {
    AssertTrue(CraftTask.IsRecipe("[T-I] Luck Glove [Right]`nA glove", "Luck Glove"), "tier and hand tags dropped")
    AssertTrue(CraftTask.IsRecipe("[T-II] Frozen Gauntlet [Left]", "Frozen Gauntlet"), "T-II / Left")
    AssertTrue(CraftTask.IsRecipe("[T-1] Lunar Device [Right]", "Lunar Device"), "T-1 read")
    AssertTrue(!CraftTask.IsRecipe("[T-I] Desire Glove [Right]", "Luck Glove"), "another gear")
    AssertTrue(CraftTask.IsRecipe("Heavenly Potion", "Heavenly Potion"), "potions as before")
}

Test_Craft_GearAtJakesWorkshop() {
    m := CrJake()
    logs := CrLogs(m)
    m.t.Reset()
    AssertEq(m.t.CanRun(SchedState()), true, "a Jake visit is due at Start")
    m.t.Run(SchedCtx())
    io := m.io
    iWalk := io.Idx("down d")
    AssertTrue(iWalk > 0, "Jake's walk")
    AssertTrue(io.Idx("down e", iWalk) > iWalk, "E talks to Jake")
    AssertEq(io.Count("down f"), 0, "no F (that is the cauldron's key)")
    AssertTrue(io.Idx("type Luck Glove") > 0, "the gear typed into the search")
    AssertTrue(io.Idx("move 950,140") > 0, "its card clicked")
    AssertTrue(io.Idx("move 1000,100") > 0, "Add Everything clicked")
    AssertTrue(InStr(m.wh.Desc("craft"), "Jake's Workshop"), "reported as Jake's")
    AssertTrue(CrSaid(logs, "Luck Glove"), "logged")
}

; Jake's dialog first: its [Open] is clicked, then the Workshop opens
Test_Craft_JakeOpenClickedInHisDialog() {
    h := {io: ""}
    fn := (x, y, w, h2, scale := 1) => (x "," y "," w "," h2 = "600,90,200,65")
        ? ((IsObject(h.io) && h.io.Idx("move 870,1258")) ? "Joke's Workshop" : "")
        : (x "," y "," w "," h2 = "800,100,300,80") ? "[T-I] Luck Glove [Right]" : ""
    m := CrJake(, Map("ocrFn", fn, "lines", (x, y, w, h2, scale := 1) => [CrLine("[ Dpen ]", 870, 1258), CrLine("Who are you?", 1280, 1258)]))
    h.io := m.io
    m.t.Reset()
    m.t.Run(SchedCtx())
    io := m.io
    iOpen := io.Idx("move 870,1258")
    AssertTrue(iOpen > io.Idx("down e"), "[Open] clicked after E")
    AssertEq(io.Count("move 1280,1258"), 0, "never Who are you?")
    AssertTrue(io.Idx("type Luck Glove", iOpen) > iOpen, "then the search")
}

; both on: Stella's cauldron for switchMin, then Jake for switchMin, again
Test_Craft_SwitchesBetweenPotionsAndGears() {
    clk := {t: 3000000}
    m := CrJake(Map("Craft.cauldron", 1, "Craft.craftTarget", "Heavenly Potion", "Craft.switchMin", 20)
        , Map("now", () => clk.t, "cauldronRoute", [["a", "down", 100], ["a", "up", 0]]))
    m.t.Reset()
    AssertEq(m.t._Station(), "stella", "potions first")
    clk.t += 19 * 60000
    AssertEq(m.t._Station(), "stella", "19 min: still potions")
    clk.t += 60000
    AssertEq(m.t._Station(), "jake", "20 min: gears")
    clk.t += 20 * 60000
    AssertEq(m.t._Station(), "stella", "40 min: potions again")
    clk.t += 20 * 60000
    m.t._cauldronDue := true
    m.t.Run(SchedCtx())
    AssertTrue(m.io.Idx("down d") > 0 && m.io.Count("down a") = 0, "the gear phase walks to Jake only")
    ; one side off: always the other
    m2 := CrJake(Map("Craft.cauldron", 0), Map("now", () => clk.t))
    m2.t.Reset()
    clk.t += 25 * 60000
    AssertEq(m2.t._Station(), "jake", "gears only")
    m3 := CrJake(Map("Craft.gear", 0, "Craft.cauldron", 1), Map("now", () => clk.t))
    m3.t.Reset()
    clk.t += 25 * 60000
    AssertEq(m3.t._Station(), "stella", "potions only")
    m4 := CrJake(Map("Craft.gear", 0), Map("now", () => clk.t))
    AssertEq(m4.t._Station(), "", "neither")
    AssertEq(m4.t.CanRun(SchedState()), false, "nothing to do (no toast, no workshop)")
}

; no gear typed / no walk recorded: skipped and said once, nothing walked
Test_Craft_GearNeedsTargetAndWalk() {
    m := CrJake(Map("Craft.gearTarget", ""))
    m.t.Reset()
    m.t.Run(SchedCtx())
    AssertEq(m.io.Count("down d"), 0, "no gear: no walk")
    m2 := CrJake(Map("General.vip", 0), Map("jakeRoute", "DEL"))
    m2.t.Reset()
    m2.t.Run(SchedCtx())
    AssertEq(m2.io.Count("down e"), 0, "no walk recorded: nothing pressed")
}

; 2026-12-23: the owner woke with ~5000 extra Lucky Potions after 4 buys of
; 250 (4 x 1250: the box's own "1" stayed in front of the typed number). The
; box is read before Confirm. qtyPt 300,100: it reads "180,72,240,56".
CrQtyRun(reads) {
    m := CrMake(Map("pots", ["Lucky Potion"], "gets", Map("Craft.qty_lucky_potion", 250)
        , "ocr", Map("180,72,240,56", reads)))
    m.bought := m.t.Run(SchedCtx())
    return m
}

Test_Craft_QtyReadWrongIsTypedAgain() {
    m := CrQtyRun(["1250", "250"])
    AssertEq(m.bought, 1, "bought")
    AssertEq(m.io.Count("type 250"), 2, "typed again")
    AssertEq(m.wh.Count("errors"), 0, "no error")
}

Test_Craft_QtyKeptLeadingOneIsDeleted() {
    m := CrQtyRun(["1250", "1250", "250"])
    AssertEq(m.bought, 1, "bought")
    AssertTrue(m.io.Idx("down Delete") > m.io.Idx("down Home"), "the leading 1 deleted")
}

Test_Craft_QtyStillTooBigIsNotBought() {
    m := CrQtyRun("1250")
    AssertEq(m.bought, 0, "not bought")
    AssertEq(m.io.Idx("move 400,100"), 0, "Confirm never clicked")
    AssertEq(m.wh.Count("errors"), 1, "reported")
    AssertTrue(m.io.Idx("move 1500,100") > 0, "purchase window closed")
}

Test_Craft_QtyUnreadableStillBuys() {
    for reads in ["", "Quantity", "25"] {
        m := CrQtyRun(reads)
        AssertEq(m.bought, 1, "'" reads "': bought as before")
    }
}

; an unread box buys as before, so a 9 read as g turned the check off
Test_Craft_QtyBoxReadsTheGamesNine() {
    plan := {qtyPt: {x: 0, y: 0}}
    o := {base: CraftTask.Prototype, _env: {ocrFn: (*) => "gg9"}}
    AssertEq(o._QtyRead(plan), 999, "999")
}

; the daily shop buy: 2 Potion of Bound, 1 Warp and 1 Heavenly once every
; 24 h, from the bottom of the shop's list (users asked, 2026-12-26)
CrDaily(extra := "") {
    gets := Map("Craft.daily", 1, "Craft.enabled", 0)
    if (extra is Map)
        for k, v in extra
            gets[k] := v
    m := CrMake(Map("gets", gets, "toast", false, "pots", []))
    io := m.io
    m.ocr.dyn["2000,200,400,60"] := () => CrGridName(io)
    m.t._env.linesFn := CrGridLinesFn(io)
    return m
}

Test_Craft_DailyBuyBoundWarpHeavenlyOnce() {
    m := CrDaily()
    AssertTrue(m.t.BuyDue(), "due: never bought, even with the Fish shop off")
    AssertTrue(m.t.CanRun(SchedState()), "it makes its own trip")
    AssertEq(m.t.BuyHere(SchedCtx()), 3, "the three potions")
    AssertEq(m.io.Count("type 2"), 1, "2 Potion of Bound")
    AssertEq(m.io.Count("type 1"), 2, "1 Warp, 1 Heavenly")
    AssertTrue(m.cfg.Get("Craft.dailyAt", "") != "", "the time is kept")
    AssertEq(m.t.BuyDue(), false, "not again today")
    AssertEq(m.t.CanRun(SchedState()), false, "no second trip")
    m.cfg.Set("Craft.dailyAt", DateAdd(A_Now, -23, "Hours"))
    AssertEq(m.t.BuyDue(), false, "23 h later: not yet")
    m.cfg.Set("Craft.dailyAt", DateAdd(A_Now, -25, "Hours"))
    AssertEq(m.t.BuyDue(), true, "25 h later: due")
    AssertEq(CrDaily(Map("Craft.daily", 0)).t.BuyDue(), false, "off: nothing")
}

; nothing bought (the shop never opened): tried again later, not at once
Test_Craft_DailyBuyFailedWaitsBeforeTheNextTry() {
    m := CrDaily()
    m.ocr.dyn["570,325,380,70"] := () => ""
    m.t.BuyHere(SchedCtx())
    AssertEq(m.cfg.Get("Craft.dailyAt", ""), "", "not marked bought")
    AssertEq(m.t.BuyDue(), false, "not tried again straight away")
    AssertEq(m.t.CanRun(SchedState()), false, "no trip straight away")
}

; live 2026-12-26: all three showed [ Sold Out ] until the shop's restock; a
; try every 30 min would leave fishing for nothing
Test_Craft_DailySoldOutTriesAgainAfterHours() {
    clock := {t: 1000000}
    m := CrMake(Map("gets", Map("Craft.daily", 1, "Craft.enabled", 0), "toast", false, "pots", [], "now", () => clock.t))
    io := m.io
    m.t._env.linesFn := CrGridLinesFn(io, ["Lucky Potion", "Speed Potion"])
    logs := CrLogs(m)
    m.t.BuyHere(SchedCtx())
    AssertTrue(CrSaid(logs, "sold out"), "the log says why it may be")
    clock.t += 3 * 3600000
    AssertEq(m.t.BuyDue(), false, "3 h later: not yet")
    clock.t += 3600000 + 1000
    AssertEq(m.t.BuyDue(), true, "after 4 h: tried again")
}

; "12SO" used to read as nothing, and a box that does not read buys as before
Test_Craft_QtyBoxLookAlikes() {
    for pair in [["12SO", 1250], ["2SO", 250], ["B", -1], ["1B", 16], ["Sell", -1]] {
        txt := pair[1]
        t := {_env: {ocrFn: (x, y, w, h, scale := 1) => txt}}
        AssertEq(CraftTask.Prototype._QtyRead.Call(t, {qtyPt: {x: 500, y: 500}}), pair[2], "'" txt "'")
    }
}

; one of the three bought is not the day's buy done: the rest stays due
Test_Craft_DailyPartBoughtKeepsTheRest() {
    m := CrDaily()
    m.cfg.Set("Craft.dailyAt", A_Now)
    m.cfg.Set("Craft.dailyGot", "Potion of Bound")
    AssertEq(m.t.BuyDue(), true, "Warp and Heavenly are still to buy")
    AssertEq(m.t.BuyHere(SchedCtx()), 2, "only the two left")
    AssertEq(m.io.Count("type 2"), 0, "no second Bound")
    AssertEq(m.t.BuyDue(), false, "all three: done for today")
}

; the shop not opening (a missed walk) is not "sold out": 30 min, not 4 h
Test_Craft_DailyShopNotOpenedTriesAgainSoon() {
    clock := {t: 1000000}
    m := CrMake(Map("gets", Map("Craft.daily", 1, "Craft.enabled", 0), "toast", false, "pots", [], "now", () => clock.t))
    m.ocr.dyn["570,325,380,70"] := () => ""
    m.t.BuyHere(SchedCtx())
    clock.t += 29 * 60000
    AssertEq(m.t.BuyDue(), false, "not straight away")
    clock.t += 2 * 60000
    AssertEq(m.t.BuyDue(), true, "tried again after 30 min")
}

; a trip cut short (F3, Roblox not in front) before anything was bought is no
; try: it was marked as one and the buy waited 4 h (bug hunt 2026-12-29)
Test_Craft_DailyCutShortTripStaysDue() {
    m := CrDaily()
    ctx := CrPreemptCtx(m.io, "down w", true)          ; F3 on the walk to the shop
    m.t.Run(ctx)
    AssertTrue(ctx.at > 0, "the stop came")
    AssertEq(m.cfg.Get("Craft.dailyAt", ""), "", "nothing bought")
    AssertTrue(m.t.BuyDue(), "still due after the stop")
    m := CrDaily()
    ctx := CrPreemptCtx(m.io, "down e", true)          ; F3 right after E at the Fisher
    AssertEq(m.t.BuyHere(ctx), -1, "stopped")
    AssertTrue(m.t.BuyDue(), "same visit as the sell: still due too")
}

; a PC clock set back: a time in the future must not block the buy for days
Test_Craft_DailyClockSetBack() {
    m := CrDaily()
    m.cfg.Set("Craft.dailyAt", DateAdd(A_Now, 30, "Hours"))
    AssertEq(m.t.BuyDue(), true, "a time 30 h ahead is no buy of today")
}
