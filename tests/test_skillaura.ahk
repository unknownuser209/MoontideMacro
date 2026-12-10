; Skill auras (live 2026-11-28 21:46..22:03): Tree House has skills on R F
; T E Q, shown as a bar bottom right. E is the key that talks to Captain
; Flarg and starts Memory Match, so with it on every sell walk "missed the
; shop" (read ''), 4 re-walks -> paused, and the obby put it back on after
; every run (it was the aura from before). Real frames: skill_aura_*.

SkFrameOcr(path) => (x, y, w, h, scale := 1) => Ocr.ReadFile(path, x, y, w, h, scale)

Test_SkillAura_BarSeenOnRealFrames() {
    for f in ["skill_aura_treehouse_sell", "skill_aura_treehouse_fish"] {
        o := QmObbyTask("Tree House")
        o.t._env.ocrFn := SkFrameOcr(A_ScriptDir "\screens\" f ".jpg")
        AssertEq(o.t.SkillBarUp(), true, f ": the skill bar")
    }
}

; no other real frame reads as a skill bar (the world, shops, storage,
; Collections, quest board, dialogs, fishing, biomes); the ones that do
; really show one (Eden's: Taunt, Darkmatter Barrage, Cut Into Nothing...)
Test_SkillAura_NoBarOnOtherFrames() {
    n := 0, hits := ""
    Loop Files A_ScriptDir "\screens\*.jpg" {
        o := QmObbyTask("Glock")
        o.t._env.ocrFn := SkFrameOcr(A_LoopFileFullPath)
        if o.t.SkillBarUp()
            hits .= A_LoopFileName " "
        n++
    }
    AssertTrue(n > 50, "frames checked: " n)
    ; each of these shows a skill bar (checked by eye): Tree House, and Eden's
    ; from the Halloween hunts (inventory / raid / shop frames were shot mid-hunt)
    ; (nodeath_hell_b and nodeath_voidrush_rainy_clip show one too, but under a
    ; "Potion Auto Added" message: not read while the message is up, 2026-12-09)
    AssertEq(hits, "fish_status_anyminute_eden.jpg fish_status_ready_eden.jpg fish_status_waiting_eden.jpg "
        . "inventory_open_day.jpg inventory_open_rainy.jpg inventory_open_sand.jpg nodeath_barrage_snowy_clip.jpg "
        . "nodeath_graveyard_prompt.jpg nodeath_hell.jpg "
        . "raid_open_night.jpg skill_aura_treehouse_fish.jpg skill_aura_treehouse_sell.jpg ugc_shop_windy.jpg ", "frames with a skill bar")
}

; The "Potion Auto Added" message (live 2026-12-09, the owner's run and a
; tester's 1440x1080 log): it sits where the skill bar does and reads as 4
; rows ("Potion Auto Added / Your Lucky Potion ... automatically added to
; Heavenly Potion"), so every tidy said Sailor "has skills on R / F / T / E
; / Q" (13 times one night). It is not a skill bar.
Test_SkillAura_PotionToastIsNoBar() {
    o := QmObbyTask("Sailor")
    o.t._env.ocrFn := SkFrameOcr(A_ScriptDir "\screens\potion_auto_added_toast.jpg")
    AssertEq(o.t.SkillBarUp(), false, "the potion message")
    AssertEq(ObbyTask.SkillRows("Potion Auto Added`nVourl Lucky patio ( )`nn automatically added to He`navenlv Pati"), 0, "read as no rows")
}

; the storage fake with the skill bar shown while Tree House is on
SkObby(initial := "Tree House", cal := "") {
    o := QmObbyTask(initial, , , , ["Sailor", "Tree House", "Glock"], cal)
    frame := A_ScriptDir "\screens\skill_aura_treehouse_sell.jpg"
    s := o.s
    o.t._env.ocrFn := (x, y, w, h, scale := 1) => (x >= 1900 && y >= 1000)
        ? (s.State().eq = "Tree House" ? Ocr.ReadFile(frame, x, y, w, h, scale) : "")
        : s.Ocr(x, y, w, h, scale)
    return o
}

; between tasks the tidy takes a skill aura off (the storage swap) and says why
Test_SkillAura_TidyTakesItOff() {
    o := SkObby()
    it := o.t.SkillAuraItem()
    label := it.up.Call()
    AssertTrue(InStr(label, "Tree House"), "seen, named: " label)
    AssertTrue(it.close.Call(label, SchedCtx()), "taken off")
    AssertEq(o.s.State().eq, "", "no aura on now")
    AssertTrue(QmObbyLogHas(o.logs, "skills on"), "the log says why")
    AssertEq(it.up.Call(), "", "gone")
    ; no skill bar: nothing to do
    o2 := SkObby("Glock")
    AssertEq(o2.t.SkillAuraItem().up.Call(), "", "Glock has no skills")
}

; the obby never puts a skill aura back: it equips it, sees the bar, takes
; it off and remembers it, so the next runs put nothing back at all
Test_SkillAura_ObbyLeavesItOff() {
    o := SkObby()
    sw := o.t.PutOnSailor(SchedCtx())
    AssertTrue(sw.ok, "Sailor on")
    AssertEq(sw.prev, "Tree House", "Tree House before")
    o.t.PutBack(SchedCtx(), sw)
    AssertEq(o.s.State().eq, "", "Tree House left off")
    AssertTrue(QmObbyLogHas(o.logs, "skills on"), "the log says why")
    ; next run: the log may still say Tree House (it lags an unequip)
    o.s.logName := "Tree House"
    sw2 := o.t.PutOnSailor(SchedCtx())
    o.s.logName := "-"
    o.t.PutBack(SchedCtx(), sw2)
    AssertEq(o.s.State().eq, "", "nothing put back")
    n := 0
    for h in o.s.State().hist
        n += (h = "Tree House") ? 1 : 0
    AssertEq(n, 1, "Tree House equipped once only (the first put-back)")
}

; no Aura Storage steps calibrated: the tidy cannot take it off, so it
; offers nothing to close (no false "closed" line) and asks the player once
Test_SkillAura_NoStorageSaysSoOnce() {
    o := SkObby("Tree House", QmCal(Map(), Map()))
    it := o.t.SkillAuraItem()
    AssertEq(it.up.Call(), "", "nothing the tidy can close")
    AssertEq(it.up.Call(), "", "still nothing")
    n := 0
    for l in o.logs
        n += InStr(l, "take it off") ? 1 : 0
    AssertEq(n, 1, "asked once")
}
