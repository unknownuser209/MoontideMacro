; Ado's Takeover (Sol's RNG event, live 2026-11-28 02:54..09:06): the event
; plays Ado's songs as biomes (うっせぇわ, 唱, 踊, ビバリウム, モンストロ). Each
; one is a cutscene on a stage that replaces the island: letterboxed camera,
; no fishing panel, aura equipping disabled ("Aura equipping is disabled
; during this event"). The macro walked, fished and equipped through them:
; 4 re-walks without a fish -> a rejoin -> paused, every time.

Test_Takeover_SongNamesAreTakeover() {
    for n in ["うっせぇわ", "唱", "踊", "ビバリウム", "モンストロ", " 唱 "]
        AssertEq(Biomes.IsTakeover(n), true, "song " n)
    ; a song the event adds later (any Japanese name: Sol's own biomes are Latin)
    AssertEq(Biomes.IsTakeover("新時代"), true, "a new song")
    for n in ["NORMAL", "GLITCHED", "PUMPKIN MOON", "SAND STORM", "", "Café"]
        AssertEq(Biomes.IsTakeover(n), false, "not a song: " n)
}

Test_Takeover_AppRunsNoTaskDuringASong() {
    fish := AppFakeTask("fishing", 99)
    sell := AppFakeTask("sell", 6, false)
    t := AppTestMake(Map("tasks", Map("fishing", fish, "sell", sell)))
    t.app.Start()
    st := t.app.state
    st.biome := "唱"
    AssertEq(t.app._Pick(t.app.Now(), "ok"), "", "no task while a song plays")
    AssertEq(st.takeover, true, "state says so")
    AssertEq(InStr(t.app._WaitNote(), "Ado's takeover") > 0, true, "the status says why: " t.app._WaitNote())
    st.biome := "踊"                                  ; the next song
    AssertEq(t.app._Pick(t.app.Now(), "ok"), "", "still none on the next song")
    n := 0
    for l in t.ui.logs
        n += InStr(l, "Ado's takeover is playing") ? 1 : 0
    AssertEq(n, 1, "told once")
    st.needRepath := false
    st.biome := "NORMAL"
    AssertEq(t.app._Pick(t.app.Now(), "ok").name, "fishing", "the takeover ended: fishing again")
    AssertEq(st.takeover, false, "state cleared")
    AssertEq(st.needRepath, true, "the stage moved the player: walk back first")
}

Test_Takeover_RunningTaskIsInterrupted() {
    seen := {pre: ""}
    fish := AppFakeTask("fishing", 99, true, (self, ctx) => (seen.t.app.state.biome := "モンストロ"
        , seen.t.clk.t += App.LogPollMs, seen.t.app.Tick(), seen.pre := ctx.IsPreempted()))
    t := AppTestMake(Map("tasks", Map("fishing", fish)))
    seen.t := t
    t.app.Start()
    t.app.Tick()
    AppTestRunLaunched(t)
    AssertEq(fish.runs, 1, "fishing ran")
    AssertEq(seen.pre, true, "a song starting interrupts it")
    hit := false
    for l in t.ui.logs
        hit := hit || InStr(l, "interrupted for Ado's takeover")
    AssertEq(hit ? true : false, true, "logged")
}

Test_Takeover_RecoveryIsNotStuckDuringASong() {
    rig := RcRig(, Map("recovery.afkMin", 9999))
    rig.task.CanRun(rig.state)
    rig.state.takeover := true
    Loop 30 {                                         ; 15 min of songs
        rig.clock.t += 30000
        AssertEq(rig.task.CanRun(rig.state), false, "no stuck reset during a song " A_Index)
    }
    rig.state.takeover := false
    Loop 18 {                                         ; 9 min after it ended
        rig.clock.t += 30000
        AssertEq(rig.task.CanRun(rig.state), false, "the clock restarted at the end " A_Index)
    }
}

; The same update (v5.10.3, live 2026-11-28 13:01..13:38): the owner's own
; recorded walk back (fisher_to_fishing, 2026-11-13) now stops a few steps
; short of the fishing arch every time (the stage moved things), and hops
; were only given to the shipped walks: every cast saw no panel, 4 re-walks,
; a rejoin, then the stuck pause. A recorded walk gets the hops too.
Test_Takeover_RecordedWalkBackGetsTheHops() {
    t := FsMakeCfg()
    FsScreen.Install()
    try {
        io := FsIO()
        FsSellScreen(io, 1)
        st := FsCaught()
        task := SellTask(t.cfg, st, FsDeps(io))
        task._routes["fisher_to_fishing"] := Map("steps", [["s", "down", 555], ["s", "up", 0]])
        task.Run(SchedCtx())
        AssertEq(st.backHops, SellTask.BackHops, "hops after a recorded walk back")
    } finally {
        FsScreen.Restore()
        FsClean(t.dir)
    }
}

; the hint after a hop names the recorded walk, not the VIP switch
Test_Takeover_HopHintNamesTheRecordedWalk() {
    t := FsMakeCfg()
    try {
        st := SchedState()
        st.backOwn := true
        logs := []
        f := FishingTask(t.cfg, st, FsDeps(FsIO(), "", true, logs))
        f._HintVip()
        AssertEq(logs.Length, 1, "one hint")
        AssertEq(InStr(logs[1], "recorded walk") > 0 && !InStr(logs[1], "VIP"), true, "names the recorded walk")
    } finally {
        FsClean(t.dir)
    }
}

; The song cards carry the stage picture like any biome (assets\biomes\NAME.png,
; Japanese file names work; 踊 and うっせぇわ cut from the owner's screenshots of 2026-11-28,
; ビバリウム and 唱 from 2026-11-29, モンストロ from 2026-11-30: every song has one).
; The songs without a picture yet send their card without one.
Test_Takeover_SongCardHasItsPicture() {
    p := BiomeEvents.Picture("踊")
    AssertEq(p != "" && FileExist(p) != "", true, "踊 has a picture: " p)
    AssertEq(InStr(p, "\踊.png") > 0, true, "named after the song: " p)
    ; the upload name stays plain ASCII (attachment://thumb_... must match it)
    AssertEq(RegExMatch("thumb_" Webhook._BaseName(p), "^[!-~]+$") > 0, true, "ascii upload name")
    AssertEq(InStr(BiomeEvents.Picture("うっせぇわ"), "\うっせぇわ.png") > 0, true, "うっせぇわ has a picture")
    AssertEq(InStr(BiomeEvents.Picture("ビバリウム"), "\ビバリウム.png") > 0, true, "ビバリウム has a picture")
    AssertEq(InStr(BiomeEvents.Picture("唱"), "\唱.png") > 0, true, "唱 has a picture")
    AssertEq(InStr(BiomeEvents.Picture("モンストロ"), "\モンストロ.png") > 0, true, "モンストロ has a picture")
    AssertEq(BiomeEvents.Picture("新時代"), "", "no picture: none sent")
}
