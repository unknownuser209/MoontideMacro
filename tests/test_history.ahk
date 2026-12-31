#Requires AutoHotkey v2.0
#Include ..\lib\History.ahk

; the two local lists the Stats page shows: rare biomes seen and merchant buys

HiPath() => A_Temp "\vesper_hist_" A_TickCount "_" Random(100000, 999999) ".json"

Test_History_NewestFirstAndCapped() {
    path := HiPath(), h := History(path), max := History.Max
    try {
        AssertEq(h.List().Length, 0, "no file yet")
        History.Max := 3
        for name in ["a", "b", "c", "d"]
            AssertTrue(h.Add(Map("at", "20261229000000", "biome", name)), "saved " name)
        list := h.List()
        AssertEq(list.Length, 3, "capped")
        AssertEq(list[1]["biome"], "d", "newest first")
        AssertEq(list[3]["biome"], "b", "the oldest dropped")
    } finally {
        History.Max := max
        try FileDelete(path)
    }
}

Test_History_BrokenFileStartsOver() {
    path := HiPath()
    try {
        FileAppend("{not json", path, "UTF-8")
        h := History(path)
        AssertEq(h.List().Length, 0, "unreadable: empty, no throw")
        AssertTrue(h.Add(Map("biome", "GLITCHED")), "written again")
        AssertEq(h.List().Length, 1, "one entry")
        AssertEq(History("").Add(Map()), false, "no path: nothing written")
    } finally {
        try FileDelete(path)
    }
}

Test_History_SpentPerCurrency() {
    list := [Map("price", "300 Points"), Map("price", "1,500,000 Coins"), Map("price", "15 Points")
        , Map("price", ""), Map("price", "?? Coins"), Map()]
    AssertEq(History.Spent(list), "1,500,000 Coins, 315 Points", "summed per currency, unread prices left out")
    AssertEq(History.Spent([]), "", "nothing bought")
}

; a live rare biome is kept with its time; a normal one and a test event are not
Test_History_RareBiomeSaved() {
    r := WfRig()
    path := HiPath()
    try {
        r.be._rareLog := History(path)
        r.be.Handle(Map("type", "biome", "name", "RAINY", "ts", "2026-12-29T01:00:00.000Z", "live", true))
        r.be.Handle(Map("type", "biome", "name", "GLITCHED", "ts", "TEST-1", "live", true))
        r.be.Handle(Map("type", "biome", "name", "DREAMSPACE", "ts", "2026-12-29T01:05:00.000Z", "live", true))
        list := History(path).List()
        AssertEq(list.Length, 1, "only the real rare one")
        AssertEq(list[1]["biome"], "DREAMSPACE", "its name")
        AssertTrue(RegExMatch(list[1]["at"], "^\d{14}$"), "with the time")
    } finally {
        try FileDelete(path)
    }
}

; a confirmed buy goes in the log with the button's price; an unconfirmed click
; does not (the game sold nothing)
Test_History_MerchantBuySaved() {
    for confirm in [true, false] {
        io := QmIO(), bought := []
        shop := QmShop(io, ["Lucky Potion", "", "", "", ""])
        shop.confirm := confirm
        t := MerchantTask({cfg: QmCfg("", Map("merchants", Map("Mari", [Map("name", "Lucky Potion", "qty", 1)], "Jester", [])))
            , io: io, webhook: QmWh(), cal: QmMerchCal(), log: (m) => 0, onBought: (e) => bought.Push(e)
            , ocr: (x, y, w, h, scale := 1) => shop.Ocr(x, y, w, h, scale)})
        t.Notify("Mari")
        t.Run(SchedCtx())
        AssertEq(bought.Length, confirm ? 1 : 0, confirm ? "logged" : "nothing bought, nothing logged")
        if !confirm
            continue
        e := bought[1]
        AssertEq(e["item"], "Lucky Potion", "item")
        AssertEq(e["merchant"], "Mari", "who")
        AssertEq(e["price"], "5 Void Coins", "what the button asked")
        AssertEq(e["qty"], "1", "how many")
    }
}
