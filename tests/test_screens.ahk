#Requires AutoHotkey v2.0
; ---------------------------------------------------------------------------
; Screen regression tests: the REAL Windows OCR on real 2560x1440 frames from
; the user's clips (tests\screens\*.jpg), read with the tasks' own boxes and
; scales. The other tests feed the tasks made-up OCR text, so a box in the
; wrong place or a scale too small for some lighting passed them all and
; only broke in the game (2026-10-26: Mari's name never read at 1x, the
; Fishing Shop title box read nothing, Mari's Leave did not read at night).
;
; RULE: when a clip shows a screen the macro misread, save that frame here
; (ffmpeg -ss <t> -i clip -frames:v 1 -q:v 2 tests\screens\<what>.jpg) and
; add it to a test below, so the fix can never quietly break again.
;
; Frames: mari_* (clip 2026-10-26 21:05 night, 23:32 day), jester_* (21:50),
; fishshop_hell_sell / sellconfirm_hell (22:42, red Hell lighting),
; world_day / inventory_day (23:32, no merchant dialog).
; ---------------------------------------------------------------------------

ScrPath(name) => A_ScriptDir "\screens\" name ".jpg"

; OCR of rect r on frame `name` at `scale` (the tasks' Ocr pipeline).
ScrRead(name, r, scale := 1) {
    AssertTrue(FileExist(ScrPath(name)), "frame " name " exists")
    return Ocr.ReadFile(ScrPath(name), r.x, r.y, r.w, r.h, scale)
}

Test_Screens_4By3_CatchCardCloseAndResult() {
    ScrnAt(0, 0, 1440, 1080, () => (
        fc := FsRead("coords")["fishing"],
        mapped := FishingTask.MapFishing(fc),
        close := Screen.Pt(mapped["close"][1], mapped["close"][2]),
        ; Live 2026-12-09: the Tire card's X is at client 872,343.
        AssertTrue(Abs(close.x - 872) <= 8 && Abs(close.y - 343) <= 8,
            "catch card's X; got " close.x "," close.y),
        r := mapped["result"]["rect"],
        txt := ScrMappedFileIO("catch_card_1440x1080").Ocr(r[1], r[2], r[3], r[4], FishingTask.CardScale),
        AssertEq(FishingTask.CardKindOf(txt, mapped["result"]["failWords"]), "caught", "real Tire catch reads")))
}

; Live 1366x768 (2026-12-11 00:11): a Fishing Failed card stayed up after 3
; clicks on its X. The card scales 0.752 there (its X at 816,211; the card
; 527..839), not the reel panel's 0.726: the click hit the X's bottom edge.
Test_Screens_1366_FailedCardCloseAndResult() {
    ScrnAt(0, 0, 1366, 768, () => (
        fc := FsRead("coords")["fishing"],
        mapped := FishingTask.MapFishing(fc),
        close := Screen.Pt(mapped["close"][1], mapped["close"][2]),
        AssertTrue(Abs(close.x - 816) <= 3 && Abs(close.y - 211) <= 3,
            "failed card's X; got " close.x "," close.y),
        r := mapped["result"]["rect"],
        txt := ScrMappedFileIO("fish_failed_card_1366x768").Ocr(r[1], r[2], r[3], r[4], FishingTask.CardScale),
        AssertEq(FishingTask.CardKindOf(txt, mapped["result"]["failWords"]), "failed", "the failed card reads")))
}

Test_Screens_4By3_LiveReelBarIsDetected() {
    d := FsMakeCfg()
    try {
        ScrnAt(0, 0, 1440, 1080, () => (
            g := MatchFileGrab(ScrPath("fishing_reel_1440x1080")),
            task := FishingTask(d.cfg, SchedState(), FsDeps(FsIO())),
            task.deps.grab := (x1, x2, ys, stride) => ScrStripRows(g, x1, x2, ys, stride),
            AssertTrue(task._ReelUp(), "bright reel frame, arrow and fill read at 1440x1080"),
            rc := task._Fc()["reel"], rows := task._ReelRows(rc, rc["borderYs"]),
            scan := FishLogic.ReelScan(rows[1], rows[2], rc["x1"], rc["stride"]),
            AssertTrue(scan.m && scan.p2 && scan.fill != "", "reel detects its arrow, fish and click bar")))
    } finally
        FsClean(d.dir)
}

Test_Screens_4By3_RollBoxFollowsTheButtonWidth() {
    ScrnAt(0, 0, 1440, 1080, () => (
        r := Screen.WithMode(SetupCheck.RollMode(), () => Screen.Rect(SetupCheck.RollBox)),
        ; Live 2026-12-09: the Roll outline is at client x 630..809, y 975..1014.
        AssertTrue(Abs(r.x - 630) <= 3 && Abs(r.w - 180) <= 4, "Roll box follows the full button width"),
        io := ScrMappedFileIO("world_hud_1440x1080"),
        b := SetupCheck.RollBox,
        txt := Screen.WithMode(SetupCheck.RollMode(), () => io.Ocr(b.x, b.y, b.w, b.h)),
        AssertTrue(RegExMatch(txt, SetupCheck.RollRe), "Roll reads from the game HUD")))
}

Test_Screens_4By3_CollectionsAreDetectedAndCanBeClosed() {
    ScrnAt(0, 0, 1440, 1080, () => (
        io := ScrMappedFileIO("aura_collections_1440x1080"),
        AssertTrue(Input.CollectionsUp(io), "real Collections screen reads"),
        AssertTrue(Input._ExitSeen(io), "squeezed [Exit] can be identified"),
        design := Input._ExitAt(io),
        AssertTrue(IsObject(design), "squeezed [Exit] has a click point"),
        p := Screen.Pt(design.x, design.y),
        AssertTrue(p.x >= 264 && p.x <= 315 && p.y >= 113 && p.y <= 145, "actual [Exit] hitbox; got " p.x "," p.y),
        AssertTrue(!Input.CollectionsUp(ScrMappedFileIO("world_hud_1440x1080")), "world HUD is not Collections")))
}

Test_Screens_4By3_RecoveryCanClickTheRealTitleScreen() {
    ScrnAt(0, 0, 1440, 1080, () => (
        io := ScrFisherCloseIO("title_play_1440x1080", 198, 1001),
        AssertTrue(Input.TitleUp(io), "Play and Changelogs read on the real title screen"),
        AssertEq(Input.ClickPlay(SchedCtx(), io), 1, "recovery clicks Play"),
        AssertTrue(io.closed, "click hits the actual Play button")))
}

; Dec 27: the blue Play label was visible while the macro ran sell routes.
Test_Screens_RecoveryReadsBluePlayTitle() {
    io := QmIO()
    p := ScrPng("title_play_christmas_blue"), world := ScrPath("world_day")
    read := (x, y, w, h, scale := 1) => Ocr.ReadFile(io.Clicks() ? world : p, x, y, w, h, scale)
    ScrnAt(0, 0, 2560, 1440, () => (
        AssertEq(Input.ClickPlay(SchedCtx(), io, read), 1, "blue Play and Changelogs read on the real title screen"),
        AssertEq(io.Clicks(), 1, "one click to enter the game"),
        AssertTrue(io.Index("move 352,1334") > 0, "click is inside the blue Play button")))
}

class ScrMappedFileIO extends RcFileWordIO {
    __New(name) => super.__New(ScrPath(name))

    Ocr(x, y, w, h, scale := 1) => Ocr.ReadFile(this.path, x, y, w, h, scale)
}

Test_Screens_FisherSellFindsTheMiddleButtonOnRealDialog() {
    data := FsMakeCfg()
    try {
        ScrnAt(0, 0, 1440, 1080, () => (
            io := ScrFisherCloseIO("flarg_dialog_1440x1080", 720, 893),
            task := SellTask(data.cfg, SchedState(), {io: io, log: (*) => 0}),
            task._coords["sell"]["dialog"]["b"] := [1676, 1260],
            AssertTrue(task._Dialog(SchedCtx()), "Sell Fish opened"),
            AssertTrue(io.closed, "click was on Sell Fish instead of the old Leave point")))
        ScrnAt(0, 0, 1440, 1080, () => (
            io := ScrFisherCloseIO("world_hud_1440x1080", 970, 893),
            task := SellTask(data.cfg, SchedState(), {io: io, log: (*) => 0}),
            task._coords["sell"]["dialog"]["b"] := [1676, 1260],
            AssertTrue(!task._Dialog(SchedCtx()), "unreadable options stop the interaction"),
            AssertTrue(!io.closed, "no fallback click at Leave")))
        ScrnAt(0, 0, 1440, 1080, () => (
            shop := ScrMappedFileIO("fishing_shop_sell_1440x1080"),
            task := SellTask(data.cfg, SchedState(), {io: shop, log: (*) => 0}),
            AssertTrue(task._SellOptionReads([700, 1078], false), "Sell is verified"),
            AssertTrue(task._SellOptionReads([904, 1080], true), "Sell All is verified"),
            AssertTrue(!task._SellOptionReads([904, 1080], false), "Sell All is refused in selected mode")))
    } finally
        FsClean(data.dir)
}

Test_Screens_4By3_SellClosesTheRealShopAndDialog() {
    data := FsMakeCfg()
    try {
        ScrnAt(0, 0, 1440, 1080, () => ScrFisherClose(data.cfg, "fishing_shop_1440x1080", 1088, 267, (t) => t._CloseShop(SchedCtx())))
        ScrnAt(0, 0, 1440, 1080, () => ScrFisherClose(data.cfg, "flarg_dialog_1440x1080", 970, 893, (t) => t._LeaveDialog(SchedCtx())))
    } finally
        FsClean(data.dir)
}

Test_Screens_4By3_SellSeesTheFirstFishTile() {
    data := FsMakeCfg()
    try {
        ScrnAt(0, 0, 1440, 1080, () => (
            t := SellTask(data.cfg, SchedState(), {io: ScrFisherCloseIO("fishing_shop_sell_1440x1080", 0, 0), log: (s) => 0}),
            more := t._coords["sell"]["loop"]["more"],
            xs := FishLogic.Xs(more["rect"][1], more["rect"][3], more["stride"]),
            AssertEq(ScrFishTileGrid(t, xs, more, "fishing_shop_sell_1440x1080"), 1, "Marlin is present on the first tile"),
            AssertEq(ScrFishTileGrid(t, xs, more, "world_hud_1440x1080"), 0, "the empty area is not a fish tile")))
    } finally
        FsClean(data.dir)
}

Test_Screens_4By3_StellaWorkshopTitleSearchAndClose() {
    preset := Json.Parse(FileRead(A_ScriptDir "\..\data\presets\calibration_1440x1080_100.json", "UTF-8"))["steps"]
    ScrnAt(0, 0, 1440, 1080, () => Screen.WithMode(Calibrate.ModeOf("cauldron_gui"), () => (
        io := ScrMappedFileIO("stella_workshop_1440x1080"),
        gui := preset["cauldron_gui"],
        task := CraftTask({ocr: ObjBindMethod(io, "Ocr")}),
        AssertTrue(task._WorkshopUp(Map("cauldron_gui", {x: gui["x"], y: gui["y"], w: gui["w"], h: gui["h"]})), "Stella's title reads"),
        search := Screen.Pt(preset["cauldron_search"]["x"], preset["cauldron_search"]["y"]),
        AssertTrue(search.x >= 1052 && search.x <= 1398 && search.y >= 320 && search.y <= 346, "search point is inside the field"),
        close := Screen.Pt(preset["cauldron_close"]["x"], preset["cauldron_close"]["y"]),
        AssertTrue(Abs(close.x - 1388) <= 9 && Abs(close.y - 272) <= 9, "workshop X is under the click"))))
}

Test_Screens_4By3_StellaRewalksAfterThePortalMiss() {
    ScrnAt(0, 0, 1440, 1080, ScrStellaRewalk)
}

ScrStellaRewalk() {
    ; Live 2026-12-09 14:02:59: three F presses left the player at the portal.
    ; A walk that reached Stella in the same layout opens her workshop.
    missed := ScrMappedFileIO("stella_portal_after_walk_1440x1080")
    opened := ScrMappedFileIO("stella_workshop_1440x1080")
    rig := CrMake(Map("cauldron", true, "toast", false, "gets", Map("Craft.enabled", 0)))
    io := rig.io
    rig.t._env.cal.r["cauldron_gui"] := {x: 1861, y: 222, w: 586, h: 35}
    rig.t._env.ocrFn := (x, y, w, h, scale := 1) => x = 1861
        ? (io.Count("down a") > 1 ? opened : missed).Ocr(x, y, w, h, scale)
        : CrOcrRead(rig.ocr, x, y, w, h)
    rig.t.Run(SchedCtx())
    AssertEq(io.Count("down a"), 2, "the missing workshop triggers one fresh walk")
    AssertTrue(io.Idx("type Heavenly Potion") > 0, "recipe search starts after the real Workshop title reads")
    AssertEq(rig.wh.Count("errors"), 0, "a successful retry clears the open failure")
}

Test_Screens_4By3_WidthScaledAuraStorageAndQuestPanel() {
    preset := Json.Parse(FileRead(A_ScriptDir "\..\data\presets\calibration_1440x1080_100.json", "UTF-8"))["steps"]
    ScrnAt(0, 0, 1440, 1080, () => (
        Screen.WithMode("C", () => ScrAuraStorage43(preset)),
        quest := preset["quest_board_rect"],
        area := QuestsTask.Panel({x: quest["x"], y: quest["y"], w: quest["w"], h: quest["h"]}),
        io := ScrMappedFileIO("quest_board_1440x1080"),
        read := Screen.WithMode(Calibrate.ModeOf("quest_board_rect"), () => io.Ocr(area.x, area.y, area.w, area.h)),
        AssertTrue(QuestsTask.PanelUp(read) && RegExMatch(read, "i)st[ao]rf[ao]ll"), "the current quest title reads")))
}

Test_Screens_4By3_1024AuraSidebarOpensStorage() {
    ScrnAt(0, 0, 1024, 768, ScrAuraSidebar1024)
}

ScrAuraSidebar1024() {
    ; Live 2026-12-09 14:55:15: the calibrated click opened Collections.
    AssertTrue(Input.CollectionsUp(ScrMappedFileIO("aura_collections_wrong_sidebar_1024x768")), "the failed swap opened Aura Collections")
    steps := Json.Parse(FileRead(A_ScriptDir "\..\data\presets\calibration_1024x768_100.json", "UTF-8"))["steps"]
    points := Map()
    for id in ObbyTask.AuraIds
        points[id] := {x: steps[id]["x"], y: steps[id]["y"], color: steps[id]["color"]}
    cal := CrCal(points, [], Map("aura_tile_rect", {x: 1056, y: 548, w: 78, h: 66}))
    task := ObbyTask({cal: cal})
    p := task._AuraCal().aura_open
    click := Screen.WithMode("C", () => Screen.Pt(p.x, p.y))
    ; The upper two borders in flarg_dialog_1024x768 are y268..304 and y307..343.
    AssertTrue(click.x >= 8 && click.x <= 45 && click.y >= 268 && click.y <= 304,
        "the click must hit Storage above Collections, got " click.x "," click.y)
    cal.p["aura_open"] := Screen.WithMode("C", () => Screen.Inv(21, 286))
    cal.DefineProp("RecordedAt", {Call: (self, id) => "1024x768"})
    p := task._AuraCal().aura_open
    capture := Screen.WithMode("C", () => Screen.Pt(p.x, p.y))
    AssertEq(capture.y, 286, "a manual capture at this client size is already in the current layout")
}

Test_Screens_4By3_ObbyFindsTheBuffListPlus() {
    ScrnAt(0, 0, 1440, 1080, () => (
        on := MatchFileGrab(ScrPath("obby_buff_1440x1080")),
        old := {x: 1997, y: 1400, color: 0xFFFFFF},
        task := ObbyTask({io: {GrabScreen: (self, x, y, w, h) => RsGrab(on, x, y, w, h, w, h)}}),
        p := task._BuffExpandPoint(old),
        AssertTrue(IsObject(p), "buff list plus is present"),
        click := Screen.Pt(p.x, p.y),
        AssertTrue(Abs(click.x - 1008) <= 3 && Abs(click.y - 1048) <= 3, "buff list plus, got " click.x "," click.y),
        off := MatchFileGrab(ScrPath("aura_collections_1440x1080")),
        task := ObbyTask({io: {GrabScreen: (self, x, y, w, h) => RsGrab(off, x, y, w, h, w, h)}}),
        AssertTrue(!IsObject(task._BuffExpandPoint(old)), "Aura Collections has no buff list plus")))
}

Test_Screens_4By3_ObbyFindsTheOpenBuffListMinus() {
    ScrnAt(0, 0, 1440, 1080, () => (
        on := MatchFileGrab(ScrPath("obby_buffs_open_1440x1080")),
        task := ObbyTask({rect: (x, y, w, h) => ScrGrabDesign(on, x, y, w, h)}),
        expand := {x: 1997, y: 1400, color: 0xFFFFFF},
        p := task._BarMinus(expand),
        AssertTrue(IsObject(p), "the expanded buff list's minus is found"),
        click := Screen.Pt(p.x, p.y),
        AssertTrue(Abs(click.x - 667) <= 5 && Abs(click.y - 1048) <= 3, "minus is under click, got " click.x "," click.y),
        off := MatchFileGrab(ScrPath("obby_buff_1440x1080")),
        task := ObbyTask({rect: (x, y, w, h) => ScrGrabDesign(off, x, y, w, h)}),
        AssertTrue(!IsObject(task._BarMinus(expand)), "no minus on the collapsed buff list")))
}

; Live 1920x1080 (2026-12-10 17:21): the preset's buff_expand landed on
; the dark square just right of the plus, so the obby did not check the
; Basic Blessing. A miss looks for the plus around the point.
Test_Screens_1080_ObbyFindsTheBuffListPlus() {
    ScrnAt(0, 0, 1920, 1080, () => (
        frame := MatchFileGrab(ScrPath("obby_buff_1920x1080")),
        task := ObbyTask({io: {GrabScreen: (self, x, y, w, h) => RsGrab(frame, x, y, w, h, w, h)}
            , pixel: (x, y, c, tol) => false}),
        p := task._BuffExpandPoint({x: 1997, y: 1400, color: 0xFFFFFF}),
        AssertTrue(IsObject(p), "1080 buff list plus found"),
        click := Screen.Pt(p.x, p.y),
        AssertTrue(Abs(click.x - 1489) <= 3 && Abs(click.y - 1048) <= 3, "1080 plus; got " click.x "," click.y)))
}

; Live 1366x768 (2026-12-11 00:51 and 01:03): the buff list was left open
; and its minus (6 x 2 px at 842,743) was not found, so the obby read "the
; buff list button does not show" and did not check the blessing.
Test_Screens_1366_ObbyFindsTheOpenBuffListMinus() {
    ScrnAt(0, 0, 1366, 768, () => (
        on := MatchFileGrab(ScrPath("obby_buffs_open_1366x768")),
        task := ObbyTask({rect: (x, y, w, h) => ScrGrabDesign(on, x, y, w, h)}),
        p := task._BarMinus({x: 1997, y: 1400, color: 0xFFFFFF}),
        AssertTrue(IsObject(p), "the open list's minus is found at 1366x768"),
        click := Screen.Pt(p.x, p.y),
        AssertTrue(Abs(click.x - 845) <= 3 && Abs(click.y - 743) <= 2, "minus; got " click.x "," click.y),
        t2 := ObbyTask({io: {GrabScreen: (self, x, y, w, h) => RsGrab(on, x, y, w, h, w, h)}, pixel: (x, y, c, tol) => false}),
        AssertTrue(!IsObject(t2._BuffExpandPoint({x: 1997, y: 1400, color: 0xFFFFFF})), "no plus on the open list")))
}

Test_Screens_4By3_ObbyFindsTheShortPlusAt1024() {
    ScrnAt(0, 0, 1024, 768, () => (
        frame := MatchFileGrab(ScrPath("flarg_dialog_1024x768")),
        task := ObbyTask({io: {GrabScreen: (self, x, y, w, h) => RsGrab(frame, x, y, w, h, w, h)}}),
        p := task._BuffExpandPoint({x: 1997, y: 1400, color: 0xFFFFFF}),
        AssertTrue(IsObject(p), "small buff list plus found"),
        click := Screen.Pt(p.x, p.y),
        AssertTrue(Abs(click.x - 710) <= 3 && Abs(click.y - 745) <= 3, "1024x768 plus; got " click.x "," click.y)))
}

Test_Screens_4By3_ObbyFindsTheActiveBlessing() {
    ScrnAt(0, 0, 1440, 1080, () => (
        frame := MatchFileGrab(ScrPath("obby_blessing_1440x1080")),
        task := ObbyTask({rect: (x, y, w, h) => ScrGrabDesign(frame, x, y, w, h)}),
        AssertTrue(task._BarStar({x: 1696, y: 1402, color: 0xD4FFFF}), "real Basic Blessing is visible in the expanded list")))
}

ScrGrabDesign(g, x, y, w, h) {
    r := Screen.Rect(x, y, w, h)
    return RsGrab(g, r.x, r.y, r.w, r.h, w, h)
}

ScrAuraStorage43(preset) {
    io := ScrMappedFileIO("aura_storage_1440x1080")
    search := preset["aura_search"]
    b := ObbyTask.StorageBox
    AssertTrue(RegExMatch(io.Ocr(search["x"] + b.dx, search["y"] + b.dy, b.w, b.h, 2), ObbyTask.StorageRe), "Aura Storage title reads")
    equip := preset["aura_equip"], b := ObbyTask.ButtonBox
    AssertTrue(RegExMatch(io.Ocr(equip["x"] + b.dx, equip["y"] + b.dy, b.w, b.h, 2), "i)equip"), "the Sailor Equip button reads")
    close := preset["aura_close"], p := Screen.Pt(close["x"], close["y"])
    AssertTrue(Abs(p.x - 1059) <= 8 && Abs(p.y - 359) <= 8, "Aura Storage X is under the recorded close point")
}

ScrFishTileGrid(task, xs, more, frame) {
    g := MatchFileGrab(ScrPath(frame))
    old := Pixel._getter
    Pixel._getter := (x, y) => g(x, x, [y])[1][1]
    try
        return task._GridWait(SchedCtx(), xs, more)
    finally
        Pixel._getter := old
}

ScrFisherClose(cfg, frame, x, y, close) {
    io := ScrFisherCloseIO(frame, x, y)
    point := (id) => id = "fisher_leave" ? {x: 1676, y: 1260} : {x: 865, y: 1257}
    deps := {io: io, log: (s) => 0, cal: {Point: (self, id) => point(id)}}
    t := SellTask(cfg, SchedState(), deps)
    AssertEq(close(t), 1, frame ": closed through the actual button; last click " io.p.x "," io.p.y)
    AssertTrue(io.closed, frame ": click hit the button")
}

class ScrFisherCloseIO extends ScrMappedFileIO {
    __New(frame, x, y) {
        super.__New(frame)
        this.target := {x: x, y: y}
        this.p := {x: 0, y: 0}
        this.closed := false
    }

    MoveTo(x, y) => this.p := Screen.Pt(x, y)
    Wait(ms, ctx := "") => true
    ClickHere() => this.closed := Abs(this.p.x - this.target.x) <= 10 && Abs(this.p.y - this.target.y) <= 12
    Ocr(x, y, w, h, scale := 1) => this.closed ? "" : super.Ocr(x, y, w, h, scale)
}

Test_Screens_BoundCheckRejectsOtherInventoryDescriptions() {
    r := PtRig(Map("potCfg", Map("potions", [PtEntry("Potion of Bound", "Potion of Bound", "Gives you [Binding]")])))
    try {
        for size in ["1080", "1440"] {
            xy := size = "1080" ? "x465_y270" : "x620_y360"
            path := A_ScriptDir "\screens\inv_crack_selected_" size "_" xy ".png"
            ; The preset's 648,812 description box, translated into each crop.
            for scale in [2, 3] {
                read := size = "1080" ? Ocr.ReadFile(path, 21, 339, 275, 182, scale)
                    : Ocr.ReadFile(path, 28, 452, 367, 243, scale)
                AssertTrue(Trim(read) != "", "real inventory frame contains readable text at " size " and " scale "x")
                AssertTrue(!r.safety.DescMatches(read, "Gives you [Binding]", "Potion of Bound"), "another inventory item is rejected")
            }
        }
    } finally
        r.Done()
}

; The box the merchant reads around a button point.
ScrButton(pt) {
    b := MerchantTask.ButtonBox
    return {x: pt.x + b.dx, y: pt.y + b.dy, w: b.w, h: b.h}
}

Test_Screens_MerchantNameReadsInEveryLight() {
    L := MerchantTask.Layout
    for f in ["mari_night_dialog", "mari_day_dialog", "mari_day_buttons", "mari_black_buttons"]
        AssertTrue(RegExMatch(ScrRead(f, L.dialogName, MerchantTask.NameScale), MerchantTask.NameRe["Mari"]), f ": Mari's name reads")
    for f in ["jester_dialog", "jester_buttons"]
        AssertTrue(RegExMatch(ScrRead(f, L.dialogName, MerchantTask.NameScale), MerchantTask.NameRe["Jester"]), f ": Jester's name reads")
}

Test_Screens_MerchantDialogUpNeverMissed() {
    ; "is her dialog still up?" decides whether the macro may respawn: it
    ; must be true on every frame with her dialog, whatever the light
    L := MerchantTask.Layout
    for f in ["mari_night_dialog", "mari_day_dialog", "mari_night_buttons", "mari_day_buttons", "mari_black_buttons"]
        AssertTrue(MerchantTask.DialogUp(ScrRead(f, L.dialogArea), "Mari"), f ": Mari's dialog seen")
    for f in ["jester_dialog", "jester_buttons"]
        AssertTrue(MerchantTask.DialogUp(ScrRead(f, L.dialogArea), "Jester"), f ": Jester's dialog seen")
    for f in ["world_day", "inventory_day"]
        AssertTrue(!MerchantTask.DialogUp(ScrRead(f, L.dialogArea), "Mari"), f ": no dialog")
}

; live 2026-11-24 10:57 / 15:36: Jester announced, the teleporter used, the
; player still at the fishing spot (the macro's screenshots after three E
; presses, leaderboard blacked out): the fishing panel's status line reads
; there. At the merchant once her buttons are up it does not; right after a
; real teleport (jester_dialog) it still fades out, so it is only asked
; after E found no dialog.
Test_Screens_MerchantStillAtTheFishingSpot() {
    at := (f) => MerchantTask({ocr: (x, y, w, h, scale := 1) => Ocr.ReadFile(ScrPath(f), x, y, w, h, scale)})._AtFishingSpot()
    for f in ["merchant_no_teleport_moon", "merchant_no_teleport_graveyard"] {
        AssertTrue(at(f), f ": the fishing panel reads (not moved)")
        AssertTrue(!MerchantTask.DialogUp(ScrRead(f, MerchantTask.Layout.dialogArea), "Jester"), f ": no dialog")
    }
    for f in ["mari_day_buttons", "mari_night_buttons", "mari_black_buttons", "jester_buttons", "mari_day_dialog", "mari_night_dialog", "world_day"]
        AssertTrue(!at(f), f ": no fishing panel")
}

Test_Screens_MerchantOpenOnlyWithButtons() {
    L := MerchantTask.Layout
    for f in ["mari_night_buttons", "mari_day_buttons", "mari_black_buttons", "jester_buttons"]
        AssertTrue(RegExMatch(ScrRead(f, ScrButton(L.open)), MerchantTask.OpenRe), f ": Open reads")
    ; while her line types out there is no Open yet: clicking it then does nothing
    for f in ["mari_night_dialog", "mari_day_dialog", "jester_dialog", "world_day"]
        AssertTrue(!RegExMatch(ScrRead(f, ScrButton(L.open)), MerchantTask.OpenRe), f ": no Open yet")
}

Test_Screens_MerchantLeave() {
    L := MerchantTask.Layout
    for f in ["mari_day_buttons", "mari_black_buttons", "jester_buttons"]
        AssertTrue(RegExMatch(ScrRead(f, ScrButton(L.leave), MerchantTask.LeaveScale), MerchantTask.LeaveRe), f ": Leave reads")
    ; mari_night_buttons: red Leave on green grass does not read at all; the
    ; dialog check above covers it (never "gone" while "Click to skip" reads)
}

Test_Screens_JesterShop() {
    L := MerchantTask.Layout
    AssertTrue(RegExMatch(ScrRead("jester_shop", L.title, MerchantTask.SmallScale), "i)sh[ao]p"), "shop title")
    texts := []
    for r in L.tabs
        texts.Push(ScrRead("jester_shop", r))
    AssertEq(MerchantTask.FindTab(texts, "Strange Potion I"), 1, "tab 1")
    AssertEq(MerchantTask.FindTab(texts, "Rune of Everything"), 4, "tab 4 (Everythino)")
    AssertTrue(MerchantTask.TitleNames(ScrRead("jester_shop", L.item), "Strange Potion I"), "item title")
    AssertEq(MerchantTask.Stock(ScrRead("jester_shop", L.stock, MerchantTask.SmallScale)), 20, "stock")
    AssertTrue(RegExMatch(ScrRead("jester_purchased", L.notice), "i)purch[ao]sed"), "purchased notice")
}

; 2026-11-22 .. 11-24 live: 14 Purchase clicks with no "You purchased"
; notice, 7 of them Jester's Oblivion Potion (never once bought: it costs
; 5 Void Coins, not Points) and Mari's 500,000-coin Void Coin / big Mixed
; Potion buys. The game sold nothing; the log could not say why. The
; Purchase button's own text ("Purchase for (300 Points)") reads on the real
; frames, so the log names the price; the real notice names the item, so a
; notice left over from the item before is never taken for this one.
Test_Screens_MerchantPriceAndNoticeName() {
    L := MerchantTask.Layout
    for f, want in Map("jester_shop", "15 Points", "jester_purchased", "300 Points") {
        p := ScrRead(f, L.price)
        AssertEq(MerchantTask.Price(p), want, f ": the Purchase button's price ('" p "')")
        AssertEq(MerchantTask.Currency(MerchantTask.Price(p)), "Points", f ": paid in Points")
    }
    n := ScrRead("jester_purchased", L.notice)
    AssertTrue(MerchantTask.Purchased(n), "the real notice is a purchase ('" n "')")
    AssertTrue(MerchantTask.NoticeNames(n, "Strange Potion I"), "the real notice names Strange Potion I")
    for other in ["Speed Potion", "Lucky Potion", "Heavenly Potion", "Oblivion Potion", "Rune of Everything"]
        AssertTrue(!MerchantTask.NoticeNames(n, other), "the real notice does not name " other)
    for f in ["jester_shop", "world_day", "mari_day_buttons"]
        AssertTrue(!MerchantTask.Purchased(ScrRead(f, L.notice)), f ": no purchase notice")
}

Test_Screens_FishingShopTitle() {
    ; the craft buy step must see the shop the sell left open (else E brings
    ; Captain Flarg's dialog over it), in Hell's red light too
    t := CraftTask.ShopTitle
    for f in ["fishshop_hell_sell", "sellconfirm_hell"]
        AssertTrue(RegExMatch(ScrRead(f, t), t.re), f ": craft sees the Fishing Shop")
    c := SellTask.ShopChecks.title
    AssertTrue(InStr(StrLower(ScrRead("fishshop_hell_sell", c)), "fishing"), "sell sees the Fishing Shop")
    AssertTrue(!RegExMatch(ScrRead("world_day", t), t.re), "no shop in the open world")
}

Test_Screens_SellConfirmPopup() {
    sc := SellTask.ShopChecks
    AssertTrue(SellTask.Seen(sc.popup, ScrRead("sellconfirm_hell", sc.popup)), "the Sell Confirm popup is seen")
    for f in ["fishshop_hell_sell", "world_day", "jester_shop"]
        AssertTrue(!SellTask.Seen(sc.popup, ScrRead(f, sc.popup)), f ": no popup")
    ; live 2026-10-27 the same popup read like this: the old word list missed
    ; it and the macro walked off with it open (clip 19:43)
    AssertTrue(SellTask.Seen(sc.popup, "you reo y wont to sell oll your Pironho?`""), "the game font's misread is seen")
    for t in ["Pironho Pironho Silverfin", "Captain narg Talk", "Fishing Shop", "Sell All", ""]
        AssertTrue(!SellTask.Seen(sc.popup, t), "'" t "' is not the popup")
    ; its two buttons sit where the sell presses them
    coords := Json.Parse(FileRead(A_ScriptDir "\..\data\coords.json", "UTF-8"))
    cf := coords["sell"]["loop"]["confirm"]
    AssertTrue(RegExMatch(ScrRead("sellconfirm_hell", {x: cf[1] - 150, y: cf[2] - 35, w: 300, h: 70}), "i)\bsell\b"), "confirm point is on Sell")
    cn := sc.cancel
    AssertTrue(RegExMatch(ScrRead("sellconfirm_hell", {x: cn[1] - 150, y: cn[2] - 35, w: 300, h: 70}), "i)c[ao]nc[ae]l"), "cancel point is on Cancel (the font draws Concel)")
}

Test_Screens_SellConfirmSecondLook() {
    p := SellTask.ShopChecks.popup
    AssertTrue(SellTask.Seen(p, ScrRead("sellconfirm_hell", p, 2)), "the sale popup text reads at 2x")
    for f in ["fishshop_hell_sell", "world_day", "jester_shop", "mm_prompt_ready", "inventory_day"]
        AssertTrue(!SellTask.Seen(p, ScrRead(f, p, 2)), f ": no sale popup on a second look")
}

; ---- Aura storage (live 2026-10-27 20:50) ---------------------------------
; "Sailor" searched: six Sailor: Admiral and a Sailor: Flying Dutchman come
; before plain Sailor (8th). The tiles are logos OCR cannot read live, so a
; tile is clicked and the name above [ Information ] read.
; aura_selected_sailor / aura_selected_dutchman: tile 8 / 7 selected;
; aura_search_sailor (clip 20:17): nothing selected. aura_equip is the
; user's calibrated point.

ScrAuraName(name) {
    n := ObbyTask.NameBox
    return ScrRead(name, {x: 840 + n.dx, y: 843 + n.dy, w: n.w, h: n.h}, ObbyTask.NameScale)
}

Test_Screens_AuraNameOfTheSelectedTile() {
    AssertTrue(ObbyTask.NameIs(ScrAuraName("aura_selected_sailor"), "Sailor"), "plain Sailor selected")
    AssertTrue(!ObbyTask.NameIs(ScrAuraName("aura_selected_dutchman"), "Sailor"), "Sailor: Flying Dutchman is not Sailor")
    AssertTrue(!ObbyTask.NameIs(ScrAuraName("aura_search_sailor"), "Sailor"), "nothing selected")
    b := ObbyTask.ButtonBox
    AssertTrue(RegExMatch(ScrRead("aura_selected_sailor", {x: 840 + b.dx, y: 843 + b.dy, w: b.w, h: b.h}), "i)^\W*equip\W*$"), "the button reads Equip (not Remove / Unlock)")
}

; the panel at every scale the swap reads it (ObbyTask._ReadName)
ScrAuraNames(name) {
    n := ObbyTask.NameBox, out := []
    for s in ObbyTask.NameScales
        out.Push(ScrRead(name, {x: 840 + n.dx, y: 843 + n.dy, w: n.w, h: n.h}, s))
    return out
}

; live 2026-11-10 12:34: "Sailor" equipped Sailor: Admiral first. Exact
; names on the real frames: Sailor is Sailor, never Sailor: Admiral /
; Flying Dutchman, and the log's "Sailor_Flying_Dutchman" is the 7th tile
Test_Screens_AuraNameVerdictIsExact() {
    sailor := ScrAuraNames("aura_selected_sailor"), dutch := ScrAuraNames("aura_selected_dutchman")
    AssertEq(ObbyTask.NameVerdict(sailor, "Sailor"), "same", "plain Sailor selected")
    AssertTrue(ObbyTask.NameVerdict(sailor, "Sailor_Admiral") != "same", "plain Sailor is not Sailor: Admiral")
    AssertTrue(ObbyTask.NameVerdict(sailor, "Sailor_Flying_Dutchman") != "same", "plain Sailor is not Flying Dutchman")
    AssertEq(ObbyTask.NameVerdict(dutch, "Sailor"), "other", "Flying Dutchman read as another aura than Sailor")
    AssertEq(ObbyTask.NameVerdict(dutch, "Sailor_Admiral"), "other", "Flying Dutchman is not Admiral")
    AssertEq(ObbyTask.NameVerdict(dutch, "Sailor_Flying_Dutchman"), "same", "the log's name of the 7th tile")
    AssertEq(ObbyTask.NameVerdict(ScrAuraNames("aura_search_sailor"), "Sailor"), "unread", "nothing selected")
}

; ---- Memory Match (clip 2026-10-27 18:50) ----------------------------------
; mm_prompt_ready / mm_prompt_cooldown: the notification before / after Start
; (mm_prompt_cooldown_title: clip 19:43, the title misreads);
; mm_board_start: 20 tiles face down; mm_flip_anim: tile 11 mid-flip, tile 16
; face up; mm_matched: one green pair; mm_end: every tile shown, Close.

ScrVision(name) => MatchVision(MatchFileGrab(ScrPath(name)))
ScrPng(name) => A_ScriptDir "\screens\" name ".png"

Test_Screens_MemoryMatchPrompt() {
    L := MemoryMatchTask.Layout
    AssertTrue(RegExMatch(ScrRead("mm_prompt_ready", L.notify), MemoryMatchTask.NotifyRe), "notification seen")
    btn := ScrRead("mm_prompt_ready", L.startBox)
    AssertTrue(RegExMatch(btn, MemoryMatchTask.StartRe) && !RegExMatch(btn, MemoryMatchTask.CooldownRe), "ready: Start")
    cd := ScrRead("mm_prompt_cooldown", L.startBox)
    AssertTrue(RegExMatch(cd, MemoryMatchTask.CooldownRe), "cooldown: Available after ... Left")
    AssertEq(MemoryMatchTask.ParseCooldown(cd), 43140, "11h 59m read off the button")
    AssertTrue(!RegExMatch(ScrRead("world_day", L.notify), MemoryMatchTask.NotifyRe), "no notification in the world")
    for f in ["mm_prompt_ready", "mm_prompt_cooldown", "mm_prompt_cooldown_title"]
        AssertTrue(MemoryMatchTask.NotifyUp(ScrRead(f, L.notify), ScrRead(f, L.startBox)), f ": notification seen")
    AssertTrue(!MemoryMatchTask.NotifyUp(ScrRead("world_day", L.notify), ScrRead("world_day", L.startBox)), "no notification in the world (title or button)")
    ; clip 2026-10-27 19:43: the title read "Stort Memor Moach?" and the
    ; macro reset with the notification open
    cd := ScrRead("mm_prompt_cooldown_title", L.startBox)
    AssertEq(MemoryMatchTask.ParseCooldown(cd), 40020, "11h 07m read off the button")
}

Test_Screens_MemoryMatchPromptInAnyLight() {
    ; live 2026-11-13 23:05 (Snowy, the Halloween banner behind it) and two
    ; red-tinted copies of it (a Pumpkin Moon miss at 22:57: the light
    ; garbles letters, "Stort Maemorue Motch?" / "$tnrt Memnrv Mntch")
    L := MemoryMatchTask.Layout
    for f in ["memorymatch_notify_event_1440", "memorymatch_notify_redtint35_synthetic", "memorymatch_notify_redtint50_synthetic"] {
        t := ScrRead(f, L.notify), b := ScrRead(f, L.startBox)
        AssertTrue(MemoryMatchTask.NotifyUp(t, b) || MemoryMatchTask.NotifyUp(ScrRead(f, L.notify, 2), b), f ": notification seen (1x, else 2x)")
        AssertTrue(RegExMatch(b, MemoryMatchTask.ButtonRe) && !RegExMatch(b, MemoryMatchTask.CooldownRe), f ": the button is Start")
    }
    ; the looser words still never read on a game screen without it
    Loop Files A_ScriptDir "\screens\*.*" {
        if RegExMatch(A_LoopFileName, "i)^mm_prompt|^memorymatch_notify")
            continue
        AssertTrue(!RegExMatch(Ocr.ReadFile(A_LoopFileFullPath, L.notify.x, L.notify.y, L.notify.w, L.notify.h), MemoryMatchTask.NotifyRe), A_LoopFileName ": no Memory Match notification")
    }
}

Test_Screens_MemoryMatchBoard() {
    L := MemoryMatchTask.Layout
    for f in ["mm_board_start", "mm_matched", "mm_end"]
        AssertTrue(RegExMatch(ScrRead(f, L.title), MemoryMatchTask.TitleRe), f ": board title")
    AssertTrue(RegExMatch(ScrRead("mm_end", L.closeBox), MemoryMatchTask.CloseRe), "Close at the end")
    for f in ["mm_board_start", "mm_matched"]
        AssertTrue(!RegExMatch(ScrRead(f, L.closeBox), MemoryMatchTask.CloseRe), f ": no Close mid-round")
    v := ScrVision("mm_board_start")
    Loop 20
        AssertEq(v.State(A_Index), "hidden", "start: tile " A_Index " face down")
    v := ScrVision("mm_matched")
    AssertEq(v.State(9), "matched", "green pair 9")
    AssertEq(v.State(15), "matched", "green pair 15")
    AssertEq(v.State(1), "hidden", "others face down")
    v := ScrVision("mm_flip_anim")
    AssertEq(v.State(16), "open", "flip_anim: tile 16 face up")
    AssertTrue(v.State(11) != "hidden", "flip_anim: tile 11 mid-flip is not face down")
    AssertEq(v.State(1), "hidden", "flip_anim: tile 1 face down")
}

Test_Screens_MemoryMatchPairsByPicture() {
    ; every tile shown: exactly the 9 real pairs look the same (9-15 is the
    ; green one); x100 / x200 and x3,000 / x5,000 never do
    v := ScrVision("mm_end")
    sigs := []
    Loop 20
        sigs.Push(v.Sig(A_Index))
    found := ""
    Loop 20 {
        i := A_Index
        if (v.State(i) != "open")
            continue
        Loop 20 {
            j := A_Index
            if (j > i && v.State(j) = "open" && MatchVision.Same(sigs[i], sigs[j]))
                found .= i "-" j " "
        }
    }
    AssertEq(found, "1-19 2-12 3-11 4-17 5-16 6-18 7-10 8-14 13-20 ", "the 9 pairs")
    ; value by the amount's width: x1 < x5 < x20 < x100 < x200 < x1,000 < x3,000
    order := [3, 2, 8, 1, 5, 4, 7]
    Loop order.Length - 1
        AssertTrue(sigs[order[A_Index]].width < sigs[order[A_Index + 1]].width, "width " order[A_Index] " < " order[A_Index + 1])
    AssertTrue(InStr(MemoryMatchTask.Label("w" sigs[3].width "#1"), "rare"), "x1 labelled rare")
    AssertTrue(InStr(MemoryMatchTask.Label("w" sigs[4].width "#1"), "Coins"), "x1,000 labelled coins")
}

Test_Screens_MemoryMatchFlipNotSettled() {
    ; tile 11 mid-flip is not its finished picture: the task waits for a
    ; still picture; tile 16 (face up) already is
    mid := ScrVision("mm_flip_anim"), fin := ScrVision("mm_end")
    AssertTrue(!MatchVision.Same(mid.Sig(11), fin.Sig(11)), "mid-flip picture differs")
    AssertEq(mid.State(16), "open", "tile 16 face up")
    AssertTrue(MatchVision.Same(mid.Sig(16), fin.Sig(16)), "tile 16 already its final picture")
}

; live 2026-11-20 02:35 (the board a Memory Match round left open at 00:11,
; Snowy, HDR on): 0 chances, every tile shown, a red Close over the bright
; sky that the plain read never reads. The macro took a white and a cream
; x100 potion (tiles 2 / 3, partners 17 / 18) for one picture.
Test_Screens_MemoryMatchLiveBoardPairs() {
    v := MatchVision(MatchFileGrab(ScrPng("mm_end_live_snowy_1440")))
    sigs := [], bad := ""
    Loop 20 {
        sigs.Push(v.Sig(A_Index))
        if (v.State(A_Index) != "open")
            bad .= A_Index ":" v.State(A_Index) " "
    }
    AssertEq(bad, "", "every tile face up")
    found := ""
    Loop 20 {
        i := A_Index
        Loop 20 {
            j := A_Index
            if (j > i && MatchVision.Same(sigs[i], sigs[j]))
                found .= i "-" j " "
        }
    }
    AssertEq(found, "1-4 2-17 3-18 5-11 6-10 7-20 8-9 12-15 13-14 16-19 ", "the 10 real pairs only")
    AssertTrue(MatchVision.TintDiff(sigs[2].icon, sigs[3].icon) > MatchVision.TintMax, "white vs cream potion: tinted apart")
    ; the clip's pairs are unchanged by the tint check (Test_Screens_MemoryMatchPairsByPicture)
    e := ScrVision("mm_end")
    AssertTrue(MatchVision.TintDiff(e.Sig(1).icon, e.Sig(19).icon) <= MatchVision.TintMax, "clip pair 1-19 same tint")
}

Test_Screens_MemoryMatchCloseInAnyLight() {
    L := MemoryMatchTask.Layout
    live := ScrPng("mm_end_live_snowy_1440")      ; the macro's own screenshot (lossless: JPEG blurs the red ink)
    AssertTrue(RegExMatch(Ocr.ReadFile(live, L.title.x, L.title.y, L.title.w, L.title.h), MemoryMatchTask.TitleRe), "board title")
    AssertTrue(!RegExMatch(Ocr.ReadFile(live, L.closeBox.x, L.closeBox.y, L.closeBox.w, L.closeBox.h), MemoryMatchTask.CloseRe), "the plain read misses Close (why the board was left open)")
    ink := (p) => Ocr.ReadFile(p, L.closeBox.x, L.closeBox.y, L.closeBox.w, L.closeBox.h, MemoryMatchTask.CloseInkScale, "r")
    AssertTrue(RegExMatch(ink(live), MemoryMatchTask.InkCloseRe), "red ink: Close over the bright sky")
    AssertTrue(RegExMatch(ink(ScrPath("mm_end")), MemoryMatchTask.InkCloseRe), "red ink: Close on the clip")
    ; no red-ink Close and no board title on any other frame (mid-round too)
    Loop Files A_ScriptDir "\screens\*.*" {
        if RegExMatch(A_LoopFileName, "i)^mm_end")
            continue
        f := A_LoopFileFullPath
        AssertTrue(!RegExMatch(Ocr.ReadFile(f, L.closeBox.x, L.closeBox.y, L.closeBox.w, L.closeBox.h, MemoryMatchTask.CloseInkScale, "r"), MemoryMatchTask.InkCloseRe), A_LoopFileName ": no red Close")
        if !RegExMatch(A_LoopFileName, "i)^mm_|mmboard")
            AssertTrue(!RegExMatch(Ocr.ReadFile(f, L.title.x, L.title.y, L.title.w, L.title.h), MemoryMatchTask.TitleRe), A_LoopFileName ": no Memory Match title (the tidy's check)")
    }
}

; ---- no blind clicks in the aura storage (live 2026-11-02 09:20) ------------
; A click on an empty result slot went through the storage into the world and
; opened Roblox's purchase prompt. On the three storage frames (Hell, two
; lightings of the same session) the 8 Sailor results must show as tiles and
; the 8 empty slots under them (the dim world behind the panel) must not.
; Tile 1's name rect as the user calibrates it (aura_tile_rect).

ScrTilePixels(g, r) {
    ys := []
    Loop r.h
        ys.Push(r.y + A_Index - 1)
    px := []
    for row in g(r.x, r.x + r.w - 1, ys)
        for c in row
            px.Push(c)
    return px
}

Test_Screens_AuraTilesShowEmptySlotsDoNot() {
    first := {x: 1056, y: 548, w: 78, h: 66}
    for f in ["aura_search_sailor", "aura_selected_sailor", "aura_selected_dutchman"] {
        g := MatchFileGrab(ScrPath(f))
        Loop 16 {
            r := ObbyTask.TileRect(first, A_Index)
            AssertEq(ObbyTask.TileShown(ScrTilePixels(g, r), r.w, r.h), A_Index <= 8, f ": slot " A_Index (A_Index <= 8 ? " shows a tile" : " is empty"))
        }
    }
}

Test_Screens_AuraStorageTitleReads() {
    ; aura_search 1146,490 (the user's calibration, ObbyTask.Tabs)
    b := ObbyTask.StorageBox
    box := {x: 1146 + b.dx, y: 490 + b.dy, w: b.w, h: b.h}
    for f in ["aura_search_sailor", "aura_selected_sailor", "aura_selected_dutchman"]
        AssertTrue(RegExMatch(ScrRead(f, box), ObbyTask.StorageRe), f ": the storage title reads")
    for f in ["world_day", "inventory_day", "mm_board_start", "jester_shop", "fishshop_hell_sell"]
        AssertTrue(!RegExMatch(ScrRead(f, box), ObbyTask.StorageRe), f ": no storage title")
}

; OCR of box b (2560x1440 screen px) on a crop of the screen whose top
; left is ox,oy (tests\screens\storage_crop_*.jpg: x 620..1600, y 340..660)
ScrCropRead(name, b, ox, oy, scale := 1) {
    p := A_ScriptDir "\screens\" name ".jpg"
    AssertTrue(FileExist(p), "crop " name " exists")
    return Ocr.ReadFile(p, b.x - ox, b.y - oy, b.w, b.h, scale)
}

Test_Screens_AuraStorageSeenOverTheHunt() {
    ; live 2026-11-02 (L19): pumpkin_banner = 23:27:50, the PUMPKIN MOON
    ; banner's flames over the title (the swap read "not open"); snowy_* =
    ; the 23:30 hunt clip (720p, upscaled), the storage open over the whole
    ; fight. none_* = no storage (the chat + the Auras tooltip; the respawn
    ; prompt over Eden). aura_search 1146,490 / aura_equip 840,843.
    t := ObbyTask.StorageBox, p := ObbyTask.PanelBox
    title := {x: 1146 + t.dx, y: 490 + t.dy, w: t.w, h: t.h}
    panel := {x: 840 + p.dx, y: 843 + p.dy, w: p.w, h: p.h}
    for f in ["storage_crop_pumpkin_banner", "storage_crop_snowy_hunt", "storage_crop_snowy_day"] {
        AssertTrue(RegExMatch(ScrCropRead(f, panel, 620, 340), ObbyTask.PanelRe), f ": the [ Information ] panel reads")
        AssertTrue(RegExMatch(ScrCropRead(f, title, 620, 340, ObbyTask.StorageScale), ObbyTask.StorageRe), f ": the title reads at StorageScale")
    }
    for f in ["storage_crop_none_chat", "storage_crop_none_respawn"] {
        AssertTrue(!RegExMatch(ScrCropRead(f, panel, 620, 340), ObbyTask.PanelRe), f ": no panel")
        AssertTrue(!RegExMatch(ScrCropRead(f, title, 620, 340), ObbyTask.StorageRe), f ": no title")
        AssertTrue(!RegExMatch(ScrCropRead(f, title, 620, 340, ObbyTask.StorageScale), ObbyTask.StorageRe), f ": no title at StorageScale")
    }
    ; full frames: the panel on every storage frame, never on a game screen
    for f in ["aura_search_sailor", "aura_selected_sailor", "aura_selected_dutchman"]
        AssertTrue(RegExMatch(ScrRead(f, panel), ObbyTask.PanelRe), f ": the panel reads")
    for f in ["world_day", "inventory_day", "mm_board_start", "jester_shop", "fishshop_hell_sell", "mari_night_buttons", "mari_night_dialog", "sellconfirm_hell"]
        AssertTrue(!RegExMatch(ScrRead(f, panel), ObbyTask.PanelRe), f ": no panel")
}

Test_Screens_DailyRewardsTitleReads() {
    ; live 2026-11-03 18:17 / 18:19 (L20; crops x 620.., y 480..): the title
    ; reads as "noily Rewords", the X and Claim stay out of its box
    for f in ["daily_rewards_crop_a", "daily_rewards_crop_b"] {
        rd := ((f) => (x, y, w, h) => ScrCropRead(f, {x: x, y: y, w: w, h: h}, 620, 480))(f)
        AssertTrue(Input.DailyUp("", rd), f ": the title reads")
        AssertTrue(!Input.PurchaseUp("", rd), f ": no purchase prompt")
    }
    ; every other frame, game screens and menus: never the popup
    Loop Files A_ScriptDir "\screens\*.*" {
        if InStr(A_LoopFileName, "daily_rewards")
            continue
        b := Input.DailyBox
        AssertTrue(!RegExMatch(Ocr.ReadFile(A_LoopFileFullPath, b.x, b.y, b.w, b.h), Input.DailyRe), A_LoopFileName ": no Daily Rewards popup")
    }
}

Test_Screens_QuestPageReads() {
    ; live 18:27-18:33 (L20 clips, 720p upscaled; crops x 1160.., y 480..):
    ; "Snowy Breakthrough" under the Eden banner too (b); the Exit word
    ; through the "Player will automatically rejoin" line
    for f in ["quest_page_a", "quest_page_b", "quest_page_c"] {
        AssertTrue(RegExMatch(ScrCropRead(f, ObbyTask.QuestBox, 1160, 480), ObbyTask.QuestRe), f ": Objects reads")
        AssertTrue(RegExMatch(ScrCropRead(f, ObbyTask.QuestExitBox, 1160, 480), ObbyTask.QuestExitRe), f ": Exit reads")
    }
    ; every other frame, game screens and menus: never the page
    Loop Files A_ScriptDir "\screens\*.*" {
        if InStr(A_LoopFileName, "quest_page")
            continue
        b := ObbyTask.QuestBox
        AssertTrue(!RegExMatch(Ocr.ReadFile(A_LoopFileFullPath, b.x, b.y, b.w, b.h), ObbyTask.QuestRe), A_LoopFileName ": no Quest Board page")
    }
}

; L45 14:15: the Bossraid Portal's window over a fight, E opened it
Test_Screens_RaidWindowReads() {
    AssertTrue(RegExMatch(ScrRead("raid_open_night", ObbyTask.RaidBox), ObbyTask.RaidRe), "its difficulty line reads")
    for f in ["world_day", "mari_day_dialog", "mm_board_start", "fishshop_hell_sell", "jester_shop", "inventory_open_day"]
        AssertTrue(!RegExMatch(ScrRead(f, ObbyTask.RaidBox), ObbyTask.RaidRe), f ": no window")
}

; the loops' biome items: "the inventory is not open" over an open inventory,
; left open through the hunts (1x reads "'terns")
Test_Screens_InventoryOpenReads() {
    AssertEq(TaskEnv({ocr: (*) => "Gearbox"}).InvOpen({x: 1684, y: 445}), false, "unrelated words are not inventory tabs")
    AssertEq(TaskEnv({ocr: (*) => "Items"}).InvOpen({x: 1684, y: 445}), false, "a lone tab label requires the Inventory header")
    ; live 2026-12-28: an open inventory's Items tab read "Aterns" / "'terns"
    ; while its title read "Inventorv" every time; the title alone is enough
    AssertEq(TaskEnv({ocr: (x, y, w, h, scale := 1) => x = 1100 ? "Inventorv" : "Aterns"}).InvOpen({x: 1684, y: 445}), true, "the title proves it open")
    env := (f) => TaskEnv({ocr: (x, y, w, h, scale := 1) => Ocr.ReadFile(ScrPath(f), x, y, w, h, scale)})
    tab := {x: 1684, y: 445}
    for f in ["inventory_open_sand", "inventory_open_rainy", "inventory_open_day"] {
        AssertTrue(env(f).InvOpen(tab), f ": its tabs read")
        AssertTrue(RegExMatch(ScrRead(f, ObbyTask.InvBox), ObbyTask.InvRe), f ": its title reads")
    }
    for f in ["world_day", "mari_day_dialog", "mm_board_start", "fishshop_hell_sell", "jester_shop"] {
        AssertTrue(!env(f).InvOpen(tab), f ": no tabs")
        AssertTrue(!RegExMatch(ScrRead(f, ObbyTask.InvBox), ObbyTask.InvRe), f ": no title")
    }
}

; L63 01:17:39: the UGC Shop in the Inventory's frame, told apart from it
Test_Screens_UgcShopReads() {
    AssertTrue(RegExMatch(ScrRead("ugc_shop_windy", ObbyTask.InvBox), ObbyTask.ShopRe), "its title reads")
    AssertTrue(!RegExMatch(ScrRead("ugc_shop_windy", ObbyTask.InvBox), ObbyTask.InvRe), "not the Inventory")
    for f in ["world_day", "mari_day_dialog", "mm_board_start", "fishshop_hell_sell", "jester_shop", "inventory_open_day", "inventory_open_rainy", "raid_open_night"]
        AssertTrue(!RegExMatch(ScrRead(f, ObbyTask.InvBox), ObbyTask.ShopRe), f ": no shop")
}

; L72 04:32..04:55: Jock's dialog (E near him) read by his name, in four
; biomes' light (crops at x680 y890 of the 2560x1440 frame); no other
; screen reads as it (Mari's and Jester's dialogs in the same panel)
Test_Screens_JockDialogReads() {
    b := ObbyTask.JockBox, r := {x: b.x - 680, y: b.y - 890, w: b.w, h: b.h}
    for f in ["jock_dialog_sand_x680_y890", "jock_dialog_snowy_x680_y890", "jock_dialog_windy_x680_y890", "jock_dialog_rainy_x680_y890"] {
        p := A_ScriptDir "\screens\" f ".png"
        AssertTrue(FileExist(p), "frame " f " exists")
        AssertTrue(RegExMatch(Ocr.ReadFile(p, r.x, r.y, r.w, r.h), ObbyTask.JockRe), f ": his name reads")
    }
    for f in ["world_day", "mari_day_dialog", "mari_day_buttons", "mari_night_dialog", "jester_dialog", "jester_buttons", "jester_shop", "ugc_shop_windy", "inventory_open_day", "raid_open_night", "fishshop_hell_sell", "nodeath_hell"]
        AssertTrue(!RegExMatch(ScrRead(f, b), ObbyTask.JockRe), f ": no Jock")
}

Test_Screens_NoPurchasePromptOnGameScreens() {
    ; the shops' own "Purchase" / "Buy" (coins) must never read as Roblox's
    ; prompt (an Esc there would open the Roblox menu)
    b := Input.PurchaseBox
    Loop Files A_ScriptDir "\screens\*.*"
        AssertTrue(!RegExMatch(Ocr.ReadFile(A_LoopFileFullPath, b.x, b.y, b.w, b.h), Input.PurchaseRe), A_LoopFileName ": no purchase prompt")
    for t in ["Buy Robux and item`nR$1,000 Donation`nBuy $4.99", "Your payment method will be charged", "Buy Robux", "Would you like to buy Donation for R$ 1000?"]
        AssertTrue(RegExMatch(t, Input.PurchaseRe), "'" t "' is a purchase prompt")
}
; live 2026-11-10: Eden's combo bar covers the fishing panel's Fish / Exit
; button, so it never read and every cast waited 4 s. The panel's status
; line is never covered: "Location ..." idle, a waiting phrase with the line out.
Test_Screens_FishingStatusLineReadsUnderEden() {
    s := FishingTask.StatusRect
    r := {x: s[1], y: s[2], w: s[3], h: s[4]}
    AssertTrue(RegExMatch(ScrRead("fish_status_ready_eden", r), FishingTask.ReadyRe) > 0, "idle panel reads Location")
    for f in ["fish_status_waiting_eden", "fish_status_anyminute_eden"]
        AssertEq(RegExMatch(ScrRead(f, r), FishingTask.ReadyRe), 0, f ": line out, not ready")
}

; live 2026-11-22 03:44 / 06:11: the catch card froze mid-slide with the
; panel raised ~346 px (day, night, rain frames from the macro's own
; screenshots). Its Fish button reads in RaisedRect at 2x; no normal frame
; reads it there, so the X is never clicked blind.
Test_Screens_FishingRaisedFrozenCard() {
    s := FishingTask.RaisedRect
    r := {x: s[1], y: s[2], w: s[3], h: s[4]}
    for f in ["fish_raised_card_day", "fish_raised_card_night", "fish_raised_card_rain"]
        AssertTrue(RegExMatch(ScrRead(f, r, 2), FishingTask.RaisedRe) > 0, f ": the raised panel's Fish button reads")
    for f in ["fish_status_ready_eden", "fish_status_waiting_eden", "fish_status_anyminute_eden", "world_day", "fishshop_hell_sell", "inventory_day"]
        AssertEq(RegExMatch(ScrRead(f, r, 2), FishingTask.RaisedRe), 0, f ": no raised panel")
}

; live 2026-11-24 09:40 (SNOWY): a preempted cast's "Fishing Failed" card
; sat over the fishing spot; on the snow its red title does not read at all
; and the body reads only "The fis" (scale 1, 2 and 3 alike), so neither
; failWords, FailRe nor CardRe matched: the card counted as not there, the
; next cast found no panel and re-pathed (a whole sell trip). The macro's
; own screenshot, cropped (fish_failed_card_snowy_x960_y400.png = the
; crop's top left on the 2560x1440 screen).
Test_Screens_FishingFailedCardOnSnowReads() {
    p := A_ScriptDir "\screens\fish_failed_card_snowy_x960_y400.png"
    AssertTrue(FileExist(p), "frame exists")
    c := Json.Parse(FileRead(A_ScriptDir "\..\data\coords.json", "UTF-8"))["fishing"]["result"]
    r := c["rect"]
    t := Ocr.ReadFile(p, r[1] - 960, r[2] - 400, r[3], r[4], FishingTask.CardScale)
    AssertEq(FishingTask.CardKindOf(t, c["failWords"]), "failed", "the snowy Fishing Failed card reads as a miss ('" t "')")
}

; ---- fishing at 1920x1080 (live 2026-11-10) ------------------------------
; Native 1080p frames, cropped (fish1080_<what>_x<ox>_y<oy>.png = the crop's
; top left on the 1920x1080 screen): the panel idle, the reel, the catch
; card. The fishing panel / reel / card scale x0.84, not x0.75, and their
; text keeps its pixel size (FishingTask.MapFishing). Every read goes
; through the task's own mapping, as in the game.

; Screen at 1920x1080 for a crop taken at ox, oy (callers Reset in finally)
ScrAt1080(ox, oy) => Screen.SetClient(-ox, -oy, 1920, 1080)

ScrFish1080(name) => A_ScriptDir "\screens\fish1080_" name ".png"

ScrFishMapped() {
    c := Json.Parse(FileRead(A_ScriptDir "\..\data\coords.json", "UTF-8"))
    return FishingTask.MapFishing(c["fishing"])
}

Test_Screens_Fishing1080PanelReads() {
    p := ScrFish1080("idle_x700_y600")
    AssertTrue(FileExist(p), "frame exists")
    try {
        ScrAt1080(700, 600)
        fc := ScrFishMapped()
        s := FishingTask.MapRect(FishingTask.StatusRect)
        AssertTrue(RegExMatch(Ocr.ReadFile(p, s*), FishingTask.ReadyRe) > 0, "status line reads Location")
        old := FishingTask.StatusRect     ; the x0.75 box cut the L off
        AssertEq(RegExMatch(Ocr.ReadFile(p, old*), FishingTask.ReadyRe), 0, "x0.75 status box misses it (why the mapping)")
        t := fc["panelTitle"]
        AssertTrue(InStr(StrLower(Ocr.ReadFile(p, t["rect"]*)), t["word"]), "panel title reads Fishing")
        b := fc["fishButton"]
        AssertTrue(InStr(StrLower(Ocr.ReadFile(p, b["rect"]*)), b["word"]), "button reads Fish")
        ; the rod click lands on the Fish button (crop 65..235, 222..247;
        ; Screen maps to the crop's px here)
        r := Screen.Pt(fc["rod"][1], fc["rod"][2])
        AssertTrue(r.x >= 70 && r.x <= 230 && r.y >= 224 && r.y <= 245, "rod click on the button (" r.x "," r.y ")")
    } finally
        Screen.Reset()
}

Test_Screens_Fishing1080ReelSeen() {
    p := ScrFish1080("reel_x700_y600")
    AssertTrue(FileExist(p), "frame exists")
    try {
        ScrAt1080(700, 600)
        rc := ScrFishMapped()["reel"]
        g := MatchFileGrab(p)
        grab := (x1, x2, ys, stride) => ScrStripRows(g, x1, x2, ys, stride)
        ys := [rc["arrowY"], rc["barY"]]
        for y in rc["borderYs"]
            ys.Push(y)
        rows := grab(rc["x1"], rc["x2"], ys, rc["stride"])
        s := FishLogic.ReelScan(rows[1], rows[2], rc["x1"], rc["stride"])
        AssertTrue(s.m > 0, "arrow found")
        AssertTrue(s.fill != "", "bar colour found")
        ; the arrow sits over the cyan bar's end (screen ~910 = crop 210)
        ax := Screen.X(s.m)
        AssertTrue(ax >= 195 && ax <= 225, "arrow at crop x " ax)
        ; a border row is the bar's white frame (_ReelUp's 90 %). This frame
        ; is a JPEG capture: over the cyan fill its chroma tints the line
        ; (193,244,245), so only the part past the fill (crop x > 270, where
        ; the line is 228,228,228) is counted here.
        white := false
        Loop rows.Length - 2 {
            n := 0, all := 0
            for c in rows[A_Index + 2] {
                if (Screen.X(rc["x1"] + (A_Index - 1) * rc["stride"]) <= 270)
                    continue
                all++, n += FishLogic.ReelWhite(c) ? 1 : 0
            }
            white := white || (all > 50 && n * 10 >= all * 9)
        }
        AssertTrue(white, "a border row is the bar's white frame (_ReelUp)")
    } finally
        Screen.Reset()
}

; FishingTask._ReelUnseen on the real 1080p reel: the bar's two borders are
; found where they are, and 9 screen px lower (another Roblox top bar) the
; reel rows follow by ~12 design px.
Test_Screens_Fishing1080ReelSearchFindsTheBar() {
    p := ScrFish1080("reel_x700_y600")
    g := MatchFileGrab(p)
    for shift in [0, 9] {
        t := FsMakeCfg()
        try {
            ScrAt1080(700, 600 + shift)
            logs := []
            task := FishingTask(t.cfg, SchedState(), FsDeps(FsIO(), "", true, logs))
            task.deps.grab := (x1, x2, ys, stride) => ScrStripRows(g, x1, x2, ys, stride)
            task._ReelUnseen()
            want := Round(shift / Screen.s)
            AssertTrue(Abs(FishingTask.ReelDy - want) <= 2, "shift " shift ": rows moved " FishingTask.ReelDy ", want ~" want " (" FsJoin(logs) ")")
            AssertTrue(FsHasLog(logs, "borders found"), "shift " shift ": borders found")
        } finally {
            FishLogic.WhiteMin := 220
            FishingTask.ReelDy := 0
            Screen.Reset()
            FsClean(t.dir)
        }
    }
}

Test_Screens_Fishing1080CatchCard() {
    p := ScrFish1080("card_x600_y180")
    AssertTrue(FileExist(p), "frame exists")
    try {
        ScrAt1080(600, 180)
        fc := ScrFishMapped()
        r := fc["result"]["rect"]
        t := Ocr.ReadFile(p, r[1], r[2], r[3], r[4], FishingTask.CardScale)
        AssertTrue(RegExMatch(t, FishingTask.CardRe) > 0, "card reads Fish Caught (" t ")")
        AssertEq(RegExMatch(t, FishingTask.FailRe), 0, "not a miss")
        ; the close click on the card's X (crop 503..521, 153..171)
        c := Screen.Pt(fc["close"][1], fc["close"][2])
        AssertTrue(Abs(c.x - 512) <= 10 && Abs(c.y - 162) <= 10, "close click on the X (" c.x "," c.y ")")
    } finally
        Screen.Reset()
}

; ---- fishing at 1920x991 (live, windowed, 2026-11-26) ---------------------
; A 1080p monitor at 125 % with Roblox maximized (a tester: "starts the
; minigame but it doesnt start clicking"). Wider than 16:9: the panel, the
; reel and the card are their 1920x1080 size (they scale by the width), only
; moved with their anchors. Crops of the client (fish991_<what>_x<ox>_y<oy>).

ScrAt991(ox, oy) => Screen.SetClient(-ox, -oy, 1920, 991)

ScrFish991(name) => A_ScriptDir "\screens\fish991_" name ".png"

; FishingTask.UiS swapped for fn while body runs (the old height rule)
ScrWithUiS(fn, body) {
    old := FishingTask.GetOwnPropDesc("UiS")
    FishingTask.DefineProp("UiS", {Call: (*) => fn()})
    try
        return body()
    finally
        FishingTask.DefineProp("UiS", old)
}

; a FishingTask whose grab reads frame p (Screen set by the caller)
ScrReelTask(p, t) {
    g := MatchFileGrab(p)
    task := FishingTask(t.cfg, SchedState(), FsDeps(FsIO(), "", true, []))
    task.deps.grab := (x1, x2, ys, stride) => ScrStripRows(g, x1, x2, ys, stride)
    return task
}

Test_Screens_Fishing991PanelReads() {
    p := ScrFish991("idle_x700_y530")
    AssertTrue(FileExist(p), "frame exists")
    try {
        ScrAt991(700, 530)
        fc := ScrFishMapped()
        s := FishingTask.MapRect(FishingTask.StatusRect)
        AssertTrue(RegExMatch(Ocr.ReadFile(p, s*), FishingTask.ReadyRe) > 0, "status line reads Location")
        t := fc["panelTitle"]
        AssertTrue(InStr(StrLower(Ocr.ReadFile(p, t["rect"]*)), t["word"]), "panel title reads Fishing")
        b := fc["fishButton"]
        AssertTrue(InStr(StrLower(Ocr.ReadFile(p, b["rect"]*)), b["word"]), "button reads Fish")
        ; the Fish button: crop 65..233, 220..246
        r := Screen.Pt(fc["rod"][1], fc["rod"][2])
        AssertTrue(r.x >= 70 && r.x <= 228 && r.y >= 222 && r.y <= 244, "rod click on the button (" r.x "," r.y ")")
    } finally
        Screen.Reset()
}

; The reel bar (crop: inside 57..462, borders y 160 / 181) is seen at once,
; on the arrow row as mapped. The old height rule (s 0.688 -> k 0.81) put
; the rows 6 design px under it: not seen, nothing clicked.
Test_Screens_Fishing991ReelSeen() {
    for f in ["reel_x700_y530", "reel_night_x700_y530"] {
        p := ScrFish991(f)
        AssertTrue(FileExist(p), f ": frame exists")
        t := FsMakeCfg()
        try {
            ScrAt991(700, 530)
            a := FishingTask.PanelPt(1042, 1030), b := FishingTask.PanelPt(1517, 1055)
            AssertTrue(Abs(Screen.X(a.x) - 57) <= 3 && Abs(Screen.X(b.x) - 462) <= 3, f ": bar x " Screen.X(a.x) ".." Screen.X(b.x))
            AssertTrue(Abs(Screen.Y(a.y) - 160) <= 2 && Abs(Screen.Y(b.y) - 181) <= 2, f ": borders y " Screen.Y(a.y) ", " Screen.Y(b.y))
            task := ScrReelTask(p, t)
            AssertTrue(task._ReelUp(), f ": the reel bar is seen")
            rc := task._Fc()["reel"]
            AssertTrue(Abs(task._arrowRow - rc["arrowY"]) <= 4, f ": arrow on the mapped row (+" task._arrowRow - rc["arrowY"] ")")
            old := ScrWithUiS(() => Screen.s, () => ScrReelTask(p, t)._ReelUp())
            AssertEq(old, false, f ": the height rule missed it (why the fix)")
        } finally {
            Screen.Reset()
            FsClean(t.dir)
        }
    }
}

; _ReelUnseen on the real frame: the borders are where the rows are (no move)
Test_Screens_Fishing991ReelSearchInPlace() {
    t := FsMakeCfg()
    try {
        ScrAt991(700, 530)
        task := ScrReelTask(ScrFish991("reel_x700_y530"), t)
        task._ReelUnseen()
        AssertEq(FishingTask.ReelDy, 0, "rows stay")
    } finally {
        FishLogic.WhiteMin := 220
        FishingTask.ReelDy := 0
        Screen.Reset()
        FsClean(t.dir)
    }
}

; FishingTask._FitFind measures the bar anywhere in the lower middle: on the
; real 1920x991 crops (frame 757..1162, top border y 690 on the client), the
; whole 1366x768 frame (bar 510..855, x0.726) and the 1080p crop; never on a
; frame without the reel.
Test_Screens_FishingFitFindsTheBar() {
    t := FsMakeCfg()
    try {
        for f in ["reel_x700_y530", "reel_night_x700_y530"] {
            ScrAt991(700, 530)
            r := ScrReelTask(ScrFish991(f), t)._FitFind()
            AssertTrue(IsObject(r), f ": found")
            if IsObject(r) {
                AssertTrue(Abs(r.x1 - 757) <= 2 && Abs(r.x2 - 1162) <= 2 && Abs(r.y - 690) <= 1, f ": at " r.x1 ".." r.x2 ", y " r.y)
                AssertTrue(Abs(r.k - 0.853) <= 0.01, f ": x" r.k)
            }
        }
        Screen.SetClient(0, 0, 1366, 768)
        r := ScrReelTask(A_ScriptDir "\screens\reel768_shot1.png", t)._FitFind()
        AssertTrue(IsObject(r) && Abs(r.k - 0.726) <= 0.015 && Abs(r.x1 - 510) <= 3, "768: " (IsObject(r) ? r.x1 ".." r.x2 " y " r.y " x" r.k : "not found"))
        ScrAt1080(700, 600)
        r := ScrReelTask(ScrFish1080("reel_x700_y600"), t)._FitFind()
        AssertTrue(IsObject(r) && Abs(r.k - 0.85) <= 0.02, "1080: " (IsObject(r) ? r.x1 ".." r.x2 " y " r.y " x" r.k : "not found"))
        for f in ["idle_x700_y530", "card_x600_y120"] {
            ScrAt991(700, 530)
            AssertEq(ScrReelTask(ScrFish991(f), t)._FitFind(), "", f ": no bar")
        }
        ScrAt1080(700, 600)
        AssertEq(ScrReelTask(ScrFish1080("idle_x700_y600"), t)._FitFind(), "", "1080 idle: no bar")
    } finally {
        Screen.Reset()
        FsClean(t.dir)
    }
}

; The bar drawn at another scale than the table says (the 125 % tester:
; border rows 10 bright, no border pair near them): _ReelUnseen measures it,
; the panel follows it, the next look sees the reel.
Test_Screens_FishingFitFollowsTheBar() {
    for v in [1.4, 0.45] {
        uis := v                    ; (a for variable is not kept by the closures)
        t := FsMakeCfg()
        try {
            ScrAt991(700, 530)
            p := ScrFish991("reel_x700_y530")
            try
                seen := ScrWithUiS(() => uis, () => ScrReelTask(p, t)._ReelUp())
            catch as e
                AssertTrue(false, uis ": " e.Message " at " e.File ":" e.Line " " e.What " " e.Extra)
            AssertEq(seen, false, uis ": not seen at the wrong scale")
            logs := []
            task := ScrReelTask(p, t)
            task.deps.log := (m) => logs.Push(m)
            try
                ScrWithUiS(() => uis, () => task._ReelUnseen())
            catch as e
                AssertTrue(false, uis ": " e.Message " at " e.File ":" e.Line " " e.What)
            AssertTrue(FishingTask.FitOn(), uis ": measured (" FsJoin(logs) ")")
            AssertTrue(FsHasLog(logs, "found on screen"), uis ": said")
            AssertTrue(ScrWithUiS(() => uis, () => ScrReelTask(p, t)._ReelUp()), uis ": seen after")
            Screen.SetClient(-700, -530, 1920, 1080)
            AssertTrue(!FishingTask.FitOn(), uis ": another client size drops it")
        } finally {
            FishingTask.Fit := ""
            FishingTask.ReelDy := 0
            FishLogic.WhiteMin := 220
            Screen.Reset()
            FsClean(t.dir)
        }
    }
}

Test_Screens_Fishing991CatchCard() {
    p := ScrFish991("card_x600_y120")
    AssertTrue(FileExist(p), "frame exists")
    try {
        ScrAt991(600, 120)
        fc := ScrFishMapped()
        r := fc["result"]["rect"]
        t := Ocr.ReadFile(p, r[1], r[2], r[3], r[4], FishingTask.CardScale)
        AssertTrue(RegExMatch(t, FishingTask.CardRe) > 0, "card reads Fish Caught (" t ")")
        AssertEq(RegExMatch(t, FishingTask.FailRe), 0, "not a miss")
        ; the close click on the card's X (crop ~498..516, 171..189)
        c := Screen.Pt(fc["close"][1], fc["close"][2])
        AssertTrue(Abs(c.x - 507) <= 10 && Abs(c.y - 180) <= 10, "close click on the X (" c.x "," c.y ")")
    } finally
        Screen.Reset()
}

; At 16:9 and 16:10 the width is the smaller factor (1366x768: a hair over
; it), so the panel scale is the old one there
Test_Screens_FishingUiSWidthOnlyWider() {
    try {
        for sz in [[1920, 1080], [1920, 1200], [1366, 768], [1280, 800], [1440, 900], [1680, 1050]] {
            Screen.SetClient(0, 0, sz[1], sz[2])
            AssertTrue(Abs(FishingTask.UiK(FishingTask.UiS()) - FishingTask.UiK(Screen.s)) < 0.001, sz[1] "x" sz[2] ": as before")
        }
        Screen.SetClient(0, 0, 1920, 991)
        AssertTrue(Abs(FishingTask.UiS() - 0.75) < 0.000001, "1920x991: the width")
    } finally Screen.Reset()
}

Test_Screens_FishingMappingOnlyOff1440() {
    c := Json.Parse(FileRead(A_ScriptDir "\..\data\coords.json", "UTF-8"))["fishing"]
    m := FishingTask.MapFishing(c)
    AssertEq(Json.Stringify(m), Json.Stringify(c), "identity at 2560x1440")
    AssertEq(Json.Stringify(FishingTask.MapRect(FishingTask.StatusRect)), Json.Stringify(FishingTask.StatusRect), "status box unchanged at 2560x1440")
}

; grab(x1, x2, ys, stride) over a frame in design px, each sample at its
; Screen-mapped pixel (nearest), like StripGrab.Rows
ScrStripRows(g, x1, x2, ys, stride) {
    out := []
    for y in ys {
        sy := Screen.Y(y), row := []
        x := x1
        while (x <= x2) {
            DllCall("gdiplus\GdipBitmapGetPixel", "Ptr", g._bmp, "Int", Screen.X(x), "Int", sy, "UInt*", &col := 0)
            row.Push(col & 0xFFFFFF)
            x += stride
        }
        out.Push(row)
    }
    return out
}

; the fishing panel / card scale, measured per size (live windowed, 2026-11-11)
Test_Screens_FishingUiScaleMeasured() {
    AssertTrue(Abs(FishingTask.UiK(1.0) - 1.0) < 0.001, "2560x1440")
    AssertTrue(Abs(FishingTask.UiK(0.75) - 0.84) < 0.001, "1920x1080")
    AssertTrue(Abs(FishingTask.UiK(0.5333) - 0.726) < 0.001, "1366x768")
    k := FishingTask.UiK(0.625)
    AssertTrue(k > 0.726 && k < 0.84, "1600x900 between 768p and 1080p: " k)
    AssertTrue(FishingTask.UiK(0.5) < 0.726, "1280x720 below 768p")
    AssertTrue(FishingTask.UiK(1.5) > 1, "4K above 1")
    ; 1366x768: the reel bar lands where it was measured (client 510..855)
    try {
        Screen.SetClient(0, 0, 1366, 768)
        a := FishingTask.PanelPt(1042, 1044), b := FishingTask.PanelPt(1517, 1044)
        AssertTrue(Abs(Screen.X(a.x) - 510) <= 3 && Abs(Screen.X(b.x) - 855) <= 3, "reel bar x " Screen.X(a.x) ".." Screen.X(b.x))
    } finally Screen.Reset()
}

; 1366x768 (live, 2026-11-11): Mari's name in her dialog is small text that
; reads only at the x2 variant; the name check read '' and nothing was bought
Test_Screens_MariName768() {
    try {
        Screen.SetClient(0, 0, 1366, 768)
        b := MerchantTask.Layout.dialogName
        t := Ocr.ReadFile(A_ScriptDir "\screens\mari_dialog_768.jpg", b.x, b.y, b.w, b.h, MerchantTask.NameScale)
        AssertTrue(RegExMatch(t, MerchantTask.NameRe["Mari"]) > 0, "her name reads at 768: '" t "'")
    } finally Screen.Reset()
}

Test_Screens_DailyRewardsClaimFrameReads() {
    ; live 2026-11-13 18:13 (2560x1440, today unclaimed): the title reads
    ; "noily Bewoyp" at 1x, the button "Cloim"
    rd := (x, y, w, h) => ScrRead("daily_rewards_claim_1440", {x: x, y: y, w: w, h: h})
    AssertTrue(Input.DailyUp("", rd), "the title reads")
    b := Input.DailyBox
    AssertTrue(RegExMatch(rd(b.x, b.y, b.w, b.h), "i)l[o0]gin\s*rew"), "Login Reward reads in the same box")
    AssertTrue(Input.DailyClaimUp("", rd), "Claim reads")
    AssertTrue(!Input.PurchaseUp("", rd), "no purchase prompt")
    ; never a Claim on any other frame
    Loop Files A_ScriptDir "\screens\*.*" {
        if InStr(A_LoopFileName, "daily_rewards")
            continue
        b := Input.DailyClaimBox
        AssertTrue(!RegExMatch(Ocr.ReadFile(A_LoopFileFullPath, b.x, b.y, b.w, b.h), Input.DailyClaimRe), A_LoopFileName ": no Claim button")
    }
}

; ---- fishing at 150 % Windows scale (2026-11-26) ---------------------------
; Two testers (1920x1080 at 150 %, 1920x991 at 125 %) saw the minigame start
; and nothing clicked: the reel bar "not seen". Roblox lays its UI out for
; the client divided by the Windows scale and draws it that much bigger, so
; a 1920x1080 client at 150 % shows the 1280x720 layout x1.5. These frames
; ARE that: live 1280x720 frames (windowed, 100 %) scaled x1.5 nearest
; neighbour (thin lines keep their brightness), cropped
; (fish150_<what>_x<ox>_y<oy>). The fishing panel is sized by its own
; table (UiK), read at the smaller size and grown by Screen.Ui.

ScrAt150(ox, oy) => (Screen.SetClient(-ox, -oy, 1920, 1080), Screen.dpi := 144)
ScrFish150(name) => A_ScriptDir "\screens\fish150_" name ".png"

; The bar (crop: borders y 93 / 119, inside x 107..612) is where the panel
; mapping puts it at 150 %, and is seen; read as a 100 % client it is not.
Test_Screens_Fishing150ReelSeen() {
    for f in ["reel_x600_y640", "reel_b_x600_y640"] {
        p := ScrFish150(f)
        AssertTrue(FileExist(p), f ": frame exists")
        t := FsMakeCfg()
        try {
            ScrAt150(600, 640)
            a := FishingTask.PanelPt(1042, 1030), b := FishingTask.PanelPt(1517, 1055)
            AssertTrue(Abs(Screen.X(a.x) - 107) <= 3 && Abs(Screen.X(b.x) - 612) <= 3, f ": bar x " Screen.X(a.x) ".." Screen.X(b.x))
            AssertTrue(Abs(Screen.Y(a.y) - 93) <= 2 && Abs(Screen.Y(b.y) - 119) <= 2, f ": borders y " Screen.Y(a.y) ", " Screen.Y(b.y))
            AssertTrue(ScrReelTask(p, t)._ReelUp(), f ": the reel bar is seen")
            Screen.dpi := 96                    ; the same screen taken as 100 %
            b0 := FishingTask.PanelPt(1517, 1055)
            AssertTrue(Abs(Screen.Y(b0.y) - 119) > 10, f ": at 100 % the rows miss the bar (y " Screen.Y(b0.y) ", why the fix)")
        } finally {
            Screen.Reset(), Screen.dpi := 0
            FsClean(t.dir)
        }
    }
}

Test_Screens_Fishing150PanelReads() {
    p := ScrFish150("idle_x600_y640")
    AssertTrue(FileExist(p), "frame exists")
    try {
        ScrAt150(600, 640)
        fc := ScrFishMapped()
        t := fc["panelTitle"]
        AssertTrue(InStr(StrLower(Ocr.ReadFile(p, t["rect"]*)), t["word"]), "panel title reads Fishing")
        ; mid-cast the button says Exit (crop 116..328, 170..205)
        AssertTrue(InStr(StrLower(Ocr.ReadFile(p, fc["fishButton"]["rect"]*)), "exit"), "the button box reads Exit")
        r := Screen.Pt(fc["rod"][1], fc["rod"][2])
        AssertTrue(r.x >= 120 && r.x <= 324 && r.y >= 172 && r.y <= 203, "rod click on the button (" r.x "," r.y ")")
    } finally {
        Screen.Reset(), Screen.dpi := 0
    }
}

Test_Screens_Fishing150CatchCard() {
    p := ScrFish150("card_x600_y200")
    AssertTrue(FileExist(p), "frame exists")
    try {
        ScrAt150(600, 200)
        fc := ScrFishMapped()
        r := fc["result"]["rect"]
        t := Ocr.ReadFile(p, r[1], r[2], r[3], r[4], FishingTask.CardScale)
        AssertTrue(RegExMatch(t, FishingTask.CardRe) > 0, "card reads Fish Caught (" t ")")
        ; the card: crop 130..590 x 52..628; its X sits in the top right
        c := Screen.Pt(fc["close"][1], fc["close"][2])
        AssertTrue(c.x >= 530 && c.x <= 592 && c.y >= 50 && c.y <= 112, "close click in the card's top right (" c.x "," c.y ")")
    } finally {
        Screen.Reset(), Screen.dpi := 0
    }
}

; Screen.Ui: 1 at 100 % and when unknown; the panel scale grows with it
Test_Screens_UiScaleKnow() {
    try {
        Screen.SetClient(0, 0, 1920, 1080)
        Screen.dpi := 0
        AssertEq(Screen.Ui, 1, "unknown dpi: 1")
        k100 := FishingTask.KNow()
        AssertTrue(Abs(k100 - 0.84) < 0.005, "1080p at 100 %: 0.84 as measured (" k100 ")")
        Screen.dpi := 144
        AssertEq(Screen.Ui, 1.5, "144 dpi: 1.5")
        AssertTrue(Abs(FishingTask.KNow() - 1.5 * FishingTask.UiK(0.5)) < 0.0001, "150 %: the 1280x720 size x1.5")
        Screen.SetClient(0, 0, 2560, 1440), Screen.dpi := 96
        AssertEq(FishingTask.Native(), true, "1440p at 100 %: the coords as they are")
        Screen.dpi := 192
        AssertEq(FishingTask.Native(), false, "1440p at 200 %: mapped (the 1280x720 layout x2)")
        AssertTrue(Abs(FishingTask.KNow() - 2 * FishingTask.UiK(0.5)) < 0.0001, "200 %: x2")
    } finally {
        Screen.Reset(), Screen.dpi := 0
    }
}

; Live 1366x768 (2026-12-06, a tester's Sailor never found): the result list
; keeps its scroll through a search, so Sailor's 12 results sat above an
; empty view. On the real frames the first tile (the 1440p preset's
; aura_tile_rect 1054,544,77,70 at x0.5333 = 562,290,41,37) shows once the
; list is at the top and not while it is scrolled (ObbyTask._ScrollTop), and
; the storage title reads in StorageBox at that size.
Test_Screens_Aura1366ScrolledListAndTitle() {
    r := {x: 562, y: 290, w: 41, h: 37}
    top := MatchFileGrab(ScrPng("storage_1366_sailor_top"))
    AssertTrue(ObbyTask.TileShown(ScrTilePixels(top, r), r.w, r.h), "tile 1 shows with the list at the top")
    low := MatchFileGrab(ScrPng("storage_1366_sailor_scrolled"))
    AssertTrue(!ObbyTask.TileShown(ScrTilePixels(low, r), r.w, r.h), "no tile 1 while the list is scrolled down")
    r12 := {x: 562 + 3 * 58, y: 290 + 59, w: 41, h: 37}         ; Sailor: result 12 (row 2, column 4)
    AssertTrue(ObbyTask.TileShown(ScrTilePixels(top, r12), r12.w, r12.h), "result 12 (Sailor) shows")
    try {
        Screen.SetClient(0, 0, 1366, 768)
        b := ObbyTask.StorageBox
        for f in ["storage_1366_open", "storage_1366_sailor_top", "storage_1366_sailor_scrolled"] {
            t := Ocr.ReadFile(ScrPng(f), 1146 + b.dx, 490 + b.dy, b.w, b.h, 1)
            t2 := Ocr.ReadFile(ScrPng(f), 1146 + b.dx, 490 + b.dy, b.w, b.h, 2)
            AssertTrue(RegExMatch(t, ObbyTask.StorageRe) || RegExMatch(t2, ObbyTask.StorageRe), f ": the storage title reads ('" t "' / '" t2 "')")
        }
    } finally Screen.Reset()
}

; The fish coin total comes from the shop's own balance (2026-12-23).
Test_Screens_FishCoinBalanceReads() {
    g := MatchFileGrab(ScrPath("fishshop_hell_sell"))
    AssertEq(SellTask.ReadCoins((x1, x2, ys, st) => ScrStripRows(g, x1, x2, ys, st)), 1123130, "2560x1440 Hell")
    ; other sizes: some digits match too weakly - no number, never a wrong one
    ScrnAt(0, 0, 1440, 1080, () => AssertEq(
        SellTask.ReadCoins(RsMapGrab(MatchFileGrab(ScrPath("fishing_shop_sell_1440x1080")))), -1, "1440x1080"))
    ScrnAt(0, 0, 1920, 1080, () => ScrCoinsAt1080())
}

ScrCoinsAt1080() {
    n := SellTask.ReadCoins(RsMapGrab(MatchFileGrab(RsFrame("fishshop_hell_sell", 0.75))))
    AssertTrue(n = -1 || n = 1123130, "1080p reads " n)
}

; the owner's screen of 2026-12-26: this balance read as nothing
Test_Screens_FishCoinBalance601143() {
    g := MatchFileGrab(ScrPng("fishshop_coins_601143"))
    AssertEq(SellTask.ReadCoins((x1, x2, ys, st) => ScrStripRows(g, x1, x2, ys, st)), 601143, "2560x1440, Windy night")
}

Test_Screens_FishCoinBalance602820() {
    g := MatchFileGrab(ScrPng("fishshop_coins_602820"))
    AssertEq(SellTask.ReadCoins((x1, x2, ys, st) => ScrStripRows(g, x1, x2, ys, st)), 602820, "2560x1440, Rainy day")
}

Test_Screens_FishCoinBalance592018() {
    g := MatchFileGrab(ScrPng("fishshop_coins_592018"))
    AssertEq(SellTask.ReadCoins((x1, x2, ys, st) => ScrStripRows(g, x1, x2, ys, st)), 592018, "live Dec 27 sale in Snowy")
}

Test_Screens_FishCoinReadsHudWhenShopBalanceIsUnreadable() {
    g := MatchFileGrab(ScrPng("fishshop_hud_coins_594314"))
    grab := (x1, x2, ys, st) => ScrStripRows(g, x1, x2, ys, st)
    ScrnAt(0, 0, 2560, 1440, () => (
        AssertEq(SellTask.ReadCoins(grab), -1, "shop balance stayed unreadable"),
        AssertEq(SellTask.ReadBalance(grab), 594314, "real overnight sale balance")))
}
