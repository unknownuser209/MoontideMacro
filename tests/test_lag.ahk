#Requires AutoHotkey v2.0
; Laggy PC mode (lib\Lag.ahk, General.laggyPc; 2026-11-29: many users with
; slow PCs said the macro gets stuck): the waits for menus, shops, the
; respawn and the rejoin get Lag.Slow times longer, so the screen is read
; after the game drew it. Walks (routes), key holds and the fishing reel
; keep their timing: a longer W hold walks somewhere else.

LgCfg(on) {
    vals := Map("General.laggyPc", on ? "1" : "0")
    cfg := {}
    cfg.DefineProp("Get", {Call: (self, k, d := "") => vals.Has(k) ? vals[k] : d})
    return cfg
}

Test_Lag_OffByDefault() {
    try {
        cfg := {}
        cfg.DefineProp("Get", {Call: (self, k, d := "") => d})
        Lag.Use(cfg)
        AssertEq(Lag.F, 1, "no key: off")
        AssertEq(Lag.Ms(300), 300, "waits unchanged")
        Lag.Use(LgCfg(true))
        AssertEq(Lag.F, Lag.Slow, "on")
        AssertEq(Lag.Ms(300), 300 * Lag.Slow, "a wait gets longer")
        AssertEq(Lag.Ms(0), 0, "no wait stays none")
    } finally Lag.F := 1
}

; every task wait (menus, shops, the obby's storage, quests, merchants,
; the rejoin's title polls) goes through TaskEnv.Wait
Test_Lag_TaskWaitsGetLonger() {
    try {
        io := FsIO()
        env := TaskEnv({io: io, ocr: (x, y, w, h, s := 1) => ""})
        Lag.Use(LgCfg(false))
        env.Wait(300)
        AssertEq(io.clock, 300, "off: 300 ms")
        Lag.Use(LgCfg(true))
        env.Wait(300)
        AssertEq(io.clock, 300 + 300 * Lag.Slow, "on: longer")
    } finally Lag.F := 1
}

; the respawn's settle waits get longer; a recorded walk does not
Test_Lag_RespawnLongerWalkTheSame() {
    try {
        Lag.F := 1
        io := FsIO()
        Input.ResetToSpawn(SchedCtx(), io, true)
        off := io.clock
        Lag.Use(LgCfg(true))
        io2 := FsIO()
        Input.ResetToSpawn(SchedCtx(), io2, true)
        AssertTrue(io2.clock >= off * 3 // 2, "respawn waits longer (" off " -> " io2.clock ")")
        route := [["w", "down", 1000], ["w", "up", 0], ["a", "down", 400], ["a", "up", 0]]
        Lag.F := 1
        io3 := FsIO()
        Input.PlayRoute(route, SchedCtx(), io3)
        Lag.Use(LgCfg(true))
        io4 := FsIO()
        Input.PlayRoute(route, SchedCtx(), io4)
        AssertEq(io4.clock, io3.clock, "the walk keeps its timing")
        AssertEq(FsJoin(io4.log), FsJoin(io3.log), "the same keys")
    } finally Lag.F := 1
}

; the sell trip: Captain Flarg's dialog and the shop get longer waits, the
; walks to him and back the same
Test_Lag_SellShopWaitsLonger() {
    t := FsMakeCfg()
    FsScreen.Install()
    try {
        Lag.F := 1
        io := FsIO()
        FsSellScreen(io, 1)
        SellTask(t.cfg, FsCaught(), FsDeps(io)).Run(SchedCtx())
        off := io.clock
        Lag.Use(LgCfg(true))
        io2 := FsIO()
        FsSellScreen(io2, 1)
        SellTask(t.cfg, FsCaught(), FsDeps(io2)).Run(SchedCtx())
        AssertTrue(io2.clock > off, "longer (" off " -> " io2.clock ")")
        AssertTrue(io2.Count("click@1289,1264") > 0, "still sells")
    } finally {
        Lag.F := 1
        FsScreen.Restore()
        FsClean(t.dir)
    }
}
