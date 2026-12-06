; Rolled auras ([Auras] unequipRolled, 2026-11-29, the owner: "the macro
; sensing you got a aura and it forced equipped to unequip, to lessen lag"):
; the game puts a rolled aura on by itself (its Equipped line after its roll
; event); with the switch on, the tidy between tasks takes it off by the
; Aura Storage swap, and the obby never puts it back.

RaRig(on := 1) {
    r := AcRollRig()
    r.cfg.Set("Auras.unequipRolled", on)
    return r
}

; the roll, then its Equipped line: marked for the tidy; off: nothing
Test_RolledAura_MarkedWhenTheGamePutsItOn() {
    r := RaRig()
    try {
        AssertEq(r.be.rolledOn, "", "nothing yet")
        r.Roll("Gargantua")
        AssertEq(r.be.rolledOn, "", "the roll alone (not put on yet)")
        r.Aura("Gargantua")
        AssertEq(r.be.rolledOn, "Gargantua", "put on by the game after its roll")
        AssertEq(AcCount(r.logs, "taken off before the next task"), 1, "the log says so")
    } finally {
        r.Done()
    }
    r := RaRig(0)
    try {
        r.Roll("Gargantua"), r.Aura("Gargantua")
        AssertEq(r.be.rolledOn, "", "switch off: left on")
    } finally {
        r.Done()
    }
}

; an aura put on by hand (no roll), a test event, or an Equipped line long
; after its roll (the player put it on later): never marked
Test_RolledAura_HandEquipsAndOldRollsLeftAlone() {
    r := RaRig()
    try {
        r.Aura("Equinox")
        AssertEq(r.be.rolledOn, "", "put on by hand")
        r.be.Handle(Map("type", "roll", "name", "Gargantua", "ts", "TEST-1", "live", 1, "test", 1, "delayMs", 1))
        r.Aura("Gargantua", 1, 1)
        AssertEq(r.be.rolledOn, "", "a test event")
        r.Roll("Pixelation")
        r.be._rollAt[Auras.Key("Pixelation")] := A_TickCount - BiomeEvents.RolledOnMs - 1000
        r.Aura("Pixelation")
        AssertEq(r.be.rolledOn, "", "equipped long after its roll")
    } finally {
        r.Done()
    }
}

; the obby task with a rolled aura on and Aura Storage calibrated
RaObby(aura := "Gargantua", cal := "") => QmObbyTask(aura, , , , ["Sailor", aura, "Glock"], cal)

; between tasks: taken off by the storage swap, the mark cleared, said why
Test_RolledAura_TidyTakesItOff() {
    o := RaObby()
    pending := "Gargantua"
    it := o.t.RolledAuraItem(() => pending, () => pending := "")
    label := it.up.Call()
    AssertTrue(InStr(label, "Gargantua"), "seen, named: " label)
    AssertTrue(it.close.Call(label, SchedCtx()) > 0, "taken off")
    AssertEq(o.s.State().eq, "", "no aura on now")
    AssertEq(pending, "", "the mark cleared")
    AssertTrue(QmObbyLogHas(o.logs, "after its roll"), "the log says why")
    AssertEq(it.up.Call(), "", "nothing more to do")
}

Test_RolledAura_UnreadableNameUsesOnlyTheWornTile() {
    o := RaObby()
    o.s.logo := ["Gargantua"]
    pending := "Gargantua"
    it := o.t.RolledAuraItem(() => pending, () => pending := "")
    AssertTrue(it.close.Call(it.up.Call(), SchedCtx()) > 0, "the game log and Unequip button identify the worn aura")
    AssertEq(o.s.State().eq, "", "rolled aura off")
    AssertEq(QmCountMoves(o.io, "move 300,300"), 1, "no other aura equipped to guess its identity")
}

; the player put another aura on since the roll: theirs stays on
Test_RolledAura_OtherAuraOnNowLeftAlone() {
    o := RaObby("Glock")
    pending := "Gargantua"
    it := o.t.RolledAuraItem(() => pending, () => pending := "")
    AssertEq(it.up.Call(), "", "Glock is on, not the rolled aura")
    AssertEq(pending, "", "the mark cleared")
    AssertEq(o.s.State().eq, "Glock", "Glock still on")
    ; live 2026-11-29 03:37: Matrix : Reality rolled mid-obby, the put-back wore Atlas again: say so
    AssertTrue(QmObbyLogHas(o.logs, "Gargantua is not on any more (Glock is)"), "the log says why nothing was taken off")
}

; no Aura Storage steps: nothing the tidy can close, the player told once
Test_RolledAura_NoStorageSaysSo() {
    o := RaObby("Gargantua", QmCal(Map(), Map()))
    pending := "Gargantua"
    it := o.t.RolledAuraItem(() => pending, () => pending := "")
    AssertEq(it.up.Call(), "", "nothing the tidy can close")
    AssertEq(pending, "", "not asked again for this roll")
    AssertTrue(QmObbyLogHas(o.logs, "calibrate Aura Storage"), "says how")
}

; taken off after its roll: the obby's put-back never wears it again, even
; while the log still names it (it lags an unequip)
Test_RolledAura_ObbyDoesNotPutItBack() {
    o := RaObby()
    pending := "Gargantua"
    it := o.t.RolledAuraItem(() => pending, () => pending := "")
    it.close.Call(it.up.Call(), SchedCtx())
    o.t._set := ""                     ; minutes later: the task's own memory of the swap is gone
    o.s.logName := "Gargantua"
    sw := o.t.PutOnSailor(SchedCtx())
    o.s.logName := "-"
    AssertTrue(sw.ok, "Sailor on")
    o.t.PutBack(SchedCtx(), sw)
    AssertEq(o.s.State().eq, "", "nothing put back")
    AssertTrue(QmObbyLogHas(o.logs, "not put back"), "the log says why")
}

; the App hands BiomeEvents' mark to the tidy after every task (fishing too:
; a roll comes mid-fishing and the lag is now)
class RaScreen extends TdScreen {
    RolledAuraItem(getFn, clearFn) {
        return {up: () => (getFn() != "" ? "rolled aura (" getFn() ")" : ""), close: (l, c) => (clearFn(), 1)}
    }
}
Test_App_TidyTakesOffARolledAura() {
    scr := RaScreen()
    fish := TdTask("fishing", 99)
    t := AppTestMake(Map("tasks", Map("fishing", fish), "tidyScreen", scr))
    be := {rolledOn: "Gargantua", Handle: (self, ev) => 0}
    t.app.be := be
    t.app.Start()
    t.app._RunTask(fish)
    AssertTrue(TdLogIdx(t.ui.logs, "tidy after fishing: closed the rolled aura (Gargantua)") > 0, "taken off after fishing")
    AssertEq(be.rolledOn, "", "the mark cleared")
}

; the switch: on the Obby & Memory page (Aura swaps), off by default, saved
Test_RolledAura_SwitchOnTheObbyPage() {
    dir := UiDashTmp()
    d := ""
    try {
        AssertEq(Config.IniDefaults()["Auras"]["unequipRolled"], "0", "off by default in settings.ini")
        cfg := Config.Load(dir)
        d := Dashboard(cfg)
        AssertEq(d.PageOf(d.Ctrl("Auras.unequipRolled")), "Obby & Memory", "on the page")
        AssertEq(d.Ctrl("Auras.unequipRolled").Value, 0, "off")
        d.Ctrl("Auras.unequipRolled").Flip()
        AssertTrue(d.SavePage("Obby & Memory"), "saved")
        AssertEq(Config.Load(dir).Get("Auras.unequipRolled", 0), 1, "persisted")
        AssertTrue(HelpTexts.Map.Has("auras.unequiprolled"), "has a ? text")
    } finally {
        UiDashClose(d)
        try DirDelete(dir, true)
    }
}

; The whole chain on the real lines (LwRollLine: the Pixelation roll of
; 2026-11-18, its stale presence line with it, the real Equipped line 67 s
; later): LogWatch's roll then aura events reach BiomeEvents in that order
; and mark the aura. Live 2026-11-29: Tree House's roll at 01:58:10Z had its
; Equipped line 65 ms after it; BLOODLUST at 03:44:34Z (rarer aura on) none.
Test_RolledAura_RealLogLines() {
    r := RaRig()
    d := LwTmpDir()
    try {
        path := d "\0.748.0.7481526_20261118T025700Z_Player_40AD3_last.log"
        FileAppend(LwRpc("2026-11-18T10:40:00.000Z", 'Equipped \"Eden\"', "NORMAL") "`n", path, "UTF-8-RAW")
        lw := LogWatch(d)
        for ev in lw.Poll()
            r.be.Handle(ev)
        AssertEq(lw.CurrentAura, "Eden", "Eden on before the roll")
        FileAppend(LwRollLine() "`n" LwRpc("2026-11-18T10:49:44.828Z", 'Equipped \"Eden\"', "NORMAL") "`n", path, "UTF-8-RAW")
        for ev in lw.Poll()
            r.be.Handle(ev)
        AssertEq(r.be.rolledOn, "", "the roll and the stale Eden line: not on yet")
        FileAppend(LwRpc("2026-11-18T10:50:51.000Z", 'Equipped \"Pixelation\"', "WINDY") "`n", path, "UTF-8-RAW")
        evs := lw.Poll()
        AssertEq(LwEvStr(evs), "biome:WINDY|aura:Pixelation", "the real Equipped line")
        for ev in evs
            r.be.Handle(ev)
        AssertEq(r.be.rolledOn, "Pixelation", "put on by the game after its roll: marked")
    } finally {
        LwTmpClean(d)
        r.Done()
    }
}
