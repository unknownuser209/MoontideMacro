#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\..\lib\MatchLogic.ahk

Test_MatchTier_Order() {
    AssertEq(GameLists.MatchTier("Godlike Potion"), 1, "godlike")
    AssertEq(GameLists.MatchTier("Heovenly Potion"), 2, "heavenly misread")
    AssertEq(GameLists.MatchTier("Godly Potion (Zeus)"), 3, "godly")
    AssertEq(GameLists.MatchTier("Fortune Potion III"), 7, "fortune III")
    AssertEq(GameLists.MatchTier("Haste Potion I"), 9, "haste I")
    AssertEq(GameLists.MatchTier("Void Coin"), 5, "void coin beats coin")
    AssertEq(GameLists.MatchTier("Coins"), 11, "coins")
    AssertEq(GameLists.MatchTier("Banana"), 12, "unknown")
}

Test_MatchKey_Parses() {
    AssertEq(MatchLogic.Key("Lucky Potion`nx100"), "Lucky Potion|100", "x100")
    AssertEq(MatchLogic.Key("Coins 10,000"), "Coins|10000", "commas")
    AssertEq(MatchLogic.Key("Heavenly Potion"), "Heavenly Potion|1", "no number")
    AssertEq(MatchLogic.Key("Lucky Potion x1O"), "Lucky Potion|10", "O is zero")
    AssertEq(MatchLogic.Key(""), "", "empty")
    AssertEq(MatchLogic.Key("  12 "), "", "no letters")
}

Test_MatchValue_Order() {
    AssertTrue(MatchLogic.Value("Godlike Potion|1") < MatchLogic.Value("Heavenly Potion|1"), "godlike first")
    AssertTrue(MatchLogic.Value("Heavenly Potion|1") < MatchLogic.Value("Coins|10000"), "potion over coins")
    AssertTrue(MatchLogic.Value("Lucky Potion|200") < MatchLogic.Value("Lucky Potion|10"), "more is better")
    AssertTrue(MatchLogic.Value("Coins|1000") < MatchLogic.Value("banana|1"), "unknown last")
}

Test_MatchLogic_PicksBestKnownPair() {
    b := MatchLogic.NewBoard()
    for i in [1, 7]
        MatchLogic.Record(b, i, "Coins|1000")
    for i in [3, 9]
        MatchLogic.Record(b, i, "Godlike Potion|1")
    for i in [4, 5]
        MatchLogic.Record(b, i, "Heavenly Potion|1")
    AssertEq(MatchLogic.First(b, 5), 3, "first")
    AssertEq(MatchLogic.Second(b, 3, 5), 9, "second")
}

Test_MatchLogic_NewTileThenItsPartner() {
    b := MatchLogic.NewBoard()
    MatchLogic.Record(b, 2, "Void Coin|1")
    AssertEq(MatchLogic.First(b, 9), 1, "first hidden")
    MatchLogic.Record(b, 1, "Void Coin|1")
    AssertEq(MatchLogic.Second(b, 1, 9), 2, "partner")
}

Test_MatchLogic_LearnsWhenNoPartner() {
    b := MatchLogic.NewBoard()
    AssertEq(MatchLogic.First(b, 10), 1, "first")
    MatchLogic.Record(b, 1, "Lucky Potion|10")
    AssertEq(MatchLogic.Second(b, 1, 10), 2, "next hidden")
}

Test_MatchLogic_LastTurnGuess() {
    b := MatchLogic.NewBoard()
    MatchLogic.Record(b, 1, "Heavenly Potion|1")
    MatchLogic.Record(b, 2, "Coins|1000")
    AssertEq(MatchLogic.First(b, 1), 1, "best single")
    AssertEq(MatchLogic.Second(b, 1, 1), 3, "hidden")
}

Test_MatchLogic_NeverPairsUnreadable() {
    b := MatchLogic.NewBoard()
    MatchLogic.Record(b, 1, "")
    MatchLogic.Record(b, 2, "")
    AssertEq(b[1]["state"], "unreadable", "state")
    AssertEq(MatchLogic.First(b, 5), 3, "skips unreadable pair")
}

Test_MatchLogic_PlaysAFullBoard() {
    content := ["Coins|1000", "Lucky Potion|10", "Godlike Potion|1", "Heavenly Potion|1", "Void Coin|1"
        , "Rune|1", "Speed Potion|50", "Fortune Potion I|1", "Haste Potion II|1", "Coins|50"]
    b := MatchLogic.NewBoard()
    pairs := 0, godlike := false
    Loop 10 {
        turnsLeft := 11 - A_Index
        a := MatchLogic.First(b, turnsLeft)
        AssertTrue(a > 0 && b[a]["state"] != "matched", "first not matched, turn " A_Index)
        MatchLogic.Record(b, a, content[Mod(a - 1, 10) + 1])
        c := MatchLogic.Second(b, a, turnsLeft)
        AssertTrue(c > 0 && c != a && b[c]["state"] != "matched", "second not matched, turn " A_Index)
        MatchLogic.Record(b, c, content[Mod(c - 1, 10) + 1])
        if (b[a]["key"] != "" && b[a]["key"] == b[c]["key"]) {
            MatchLogic.Matched(b, a, c)
            pairs++
            if (b[a]["key"] = "Godlike Potion|1")
                godlike := true
        }
    }
    AssertEq(pairs, 5, "pairs")
    AssertTrue(godlike, "godlike pair matched")
}

; live 2026-11-20: a white and a cream x100 potion read alike and were picked
; as a pair 29 times. Not matched once -> never that pair again; each still
; pairs with its real partner.
Test_MatchLogic_NotPairIsNeverPickedAgain() {
    b := MatchLogic.NewBoard()
    for i in [2, 3]
        MatchLogic.Record(b, i, "w42#1")
    AssertEq(MatchLogic.First(b, 5), 2, "a known pair first")
    MatchLogic.NotPair(b, 2, 3)
    AssertEq(MatchLogic.First(b, 5), 1, "no pair known: a hidden tile")
    AssertEq(MatchLogic.Second(b, 2, 5), 1, "2's partner is not 3: a hidden tile")
    MatchLogic.Record(b, 17, "w42#1")
    AssertEq(MatchLogic.First(b, 5), 2, "2 pairs with 17")
    AssertEq(MatchLogic.Second(b, 2, 5), 17, "its partner 17")
    AssertEq(MatchLogic.Second(b, 3, 5), 17, "3 may pair with 17 too")
    ; a board without the "not" maps (older callers) still works
    b2 := [Map("state", "seen", "key", "k"), Map("state", "seen", "key", "k")]
    AssertEq(MatchLogic.First(b2, 5), 1, "plain board")
    MatchLogic.NotPair(b2, 1, 2)
    AssertEq(MatchLogic.First(b2, 5), 1, "no pair: the first seen tile")
    AssertEq(MatchLogic.Second(b2, 1, 5), 2, "only tile left")
}

; The owner's ask (2026-12-23): choose what Memory Match goes for.
; keys are "w<amount width>#<n>": 16 rare, 22 x5, 34 x20, 45 x100/x200, 62 coins
MtBoard(keys) {
    b := MatchLogic.NewBoard()
    for i, k in keys
        MatchLogic.Record(b, i, k)
    return b
}

Test_MatchPrefs_Category() {
    AssertEq(MatchLogic.Category("w16#1"), "rare", "x1")
    AssertEq(MatchLogic.Category("w22#1"), "fortune", "x5")
    AssertEq(MatchLogic.Category("w34#1"), "fortune", "x20")
    AssertEq(MatchLogic.Category("w45#1"), "lucky", "x200")
    AssertEq(MatchLogic.Category("w62#1"), "coins", "x3,000")
}

Test_MatchPrefs_WantedPairGoesFirst() {
    b := MtBoard(["w16#1", "w16#1", "w62#2", "w62#2"])
    AssertEq(MatchLogic.First(b, 8), 1, "no choice: rare first")
    AssertEq(MatchLogic.First(b, 8, Map("coins", "first")), 3, "coins wanted")
}

Test_MatchPrefs_SkippedPairLeftWhileTilesAreHidden() {
    b := MtBoard(["w45#1", "w45#1"])
    p := Map("lucky", "skip")
    AssertEq(MatchLogic.First(b, 8, p), 3, "a new tile, not the lucky pair")
    ; a new tile is another lucky: its partner is known, but skipped
    MatchLogic.Record(b, 3, "w45#1")
    AssertEq(MatchLogic.Second(b, 3, 8, p), 4, "explores")
}

Test_MatchPrefs_SkippedPairTakenOnceEveryTileWasSeen() {
    b := MatchLogic.NewBoard()
    Loop 20
        MatchLogic.Record(b, A_Index, "w16#" A_Index)
    MatchLogic.Record(b, 7, "w45#99")
    MatchLogic.Record(b, 12, "w45#99")
    p := Map("lucky", "skip")
    AssertEq(MatchLogic.First(b, 8, p), 7, "nothing hidden: the remembered match")
    AssertEq(MatchLogic.Second(b, 7, 8, p), 12, "its partner")
}

Test_MatchPrefs_NoChanceWastedOnTheLastTurns() {
    b := MtBoard(["w45#1", "w45#1", "w45#2", "w45#2"])
    p := Map("lucky", "skip")
    AssertEq(MatchLogic.First(b, 2, p), 1, "2 chances, 2 known pairs: cash them")
    AssertEq(MatchLogic.Second(b, 1, 2, p), 2, "partner")
    MatchLogic.Matched(b, 1, 2)
    b2 := MtBoard(["w45#1", "w45#1"])
    AssertEq(MatchLogic.Second(b2, 1, 1, p), 2, "last chance: take the match")
}
