#Requires AutoHotkey v2.0
; Offline tests for lib\tasks\Recovery.ahk: fake clock, io, window, webhook.
; Helpers are prefixed Rc (must not start with Test_).
#Include ..\lib\Config.ahk
#Include ..\lib\tasks\Recovery.ahk

class RcClock {
    __New(t := 1000000) {
        this.t := t
    }
}

; Input io that records keys and advances the fake clock on Wait.
class RcIO {
    __New(clock) {
        this.clock := clock
        this.ev := []
    }
    Down(k) {
        this.ev.Push("d:" k)
    }
    Up(k) {
        this.ev.Push("u:" k)
    }
    MoveTo(x, y) {
        this.ev.Push("m")
    }
    ClickHere() {
        this.ev.Push("c")
    }
    Wait(ms, ctx := "") {
        if (IsObject(ctx) && ctx.ShouldStop())
            return false
        this.clock.t += ms
        return true
    }
    Count(e) {
        n := 0
        for x in this.ev
            if (x = e)
                n++
        return n
    }
}

class RcHook {
    __New() {
        this.sent := []
    }
    Send(event, title, desc, color := 0) {
        this.sent.Push({event: event, title: title, desc: desc})
    }
    Text() {
        s := ""
        for m in this.sent
            s .= m.event "|" m.title "|" m.desc "`n"
        return s
    }
}

class RcCfg {
    __New(link := "", extra := "") {
        this.v := Map("general.privateserver", link)
        if IsObject(extra)
            for k, val in extra
                this.v[StrLower(k)] := val
    }
    Get(path, default := "") {
        p := StrLower(path)
        return this.v.Has(p) ? this.v[p] : default
    }
    Data(name) => Map()
}

class RcCal {
    Point(id) => ""
    Rect(id) => ""
}

; Bundles all fakes. win: whether the Roblox window currently exists.
class RcRig {
    __New(link := "https://www.roblox.com/games/1/x?privateServerLinkCode=SECRET123", cfgExtra := "", cal := "") {
        this.clock := RcClock()
        this.io := RcIO(this.clock)
        this.hook := RcHook()
        this.logs := []
        this.win := true
        this.focus := true
        this.canFocus := true       ; result of the focus() dep
        this.focusCalls := 0
        this.runs := []
        this.windowAt := 0          ; set by Run(link): window appears at this fake time
        this.openMs := 5000         ; delay between Run(link) and the window
        this.screen := ""           ; OCR text of the screen centre
        this.ocrFn := ""            ; (x, y) -> text, instead of .screen
        this.ocrCalls := 0
        this.closes := 0
        this.paused := 0
        this.updateUntil := 0       ; a Roblox launcher process runs until this fake time
        this.updateName := "RobloxPlayerInstaller.exe"
        this.client := "ok"         ; Roblox.ClientOk() of the new window ("notfs": windowed)
        this.f11Works := true       ; an F11 makes it fullscreen
        this.gameReady := () => (this.io.Count("c") > 0 || this.clock.t >= this.windowAt + 50000)
        this.state := SchedState()
        this.tabs := [], this.closedTabs := []
        rig := this
        this.task := RecoveryTask({
            cfg: RcCfg(link, cfgExtra),
            webhook: this.hook,
            log: (s) => rig.logs.Push(s),
            io: this.io,
            cal: IsObject(cal) ? cal : RcCal(),
            now: () => rig.clock.t,
            hwnd: () => (rig.win && rig.clock.t >= rig.windowAt) ? 1234 : 0,
            active: () => rig.focus,
            focus: () => (rig.focusCalls++, rig.canFocus),
            gameReady: () => rig.gameReady.Call(),
            ocr: (x, y, w, h, scale := 1) => (rig.ocrCalls++, IsObject(rig.ocrFn) ? rig.ocrFn.Call(x, y) : rig.screen),
            client: () => (rig.f11Works && rig.io.Count("d:F11") = 1) ? "ok" : rig.client,
            procs: (name) => (name = rig.updateName && rig.clock.t < rig.updateUntil),
            close: () => (rig.closes++, rig.win := false, true),
            tabs: () => rig.tabs,
            closeTab: (hwnd, title) => (rig.closedTabs.Push(hwnd), true),
            run: (target) => (rig.runs.Push(target), rig.windowAt := rig.clock.t + rig.openMs, rig.win := true)
        })
    }
    Ctx() {
        rig := this
        return {
            ShouldStop: (*) => false,
            Pause: (*) => rig.paused++
        }
    }
    AllText() {
        s := this.hook.Text()
        for l in this.logs
            s .= l "`n"
        return s
    }
}

RcThrowRun(target) {
    throw Error("Failed attempt to launch program or document: " target)
}

Test_Recovery_Contract() {
    rig := RcRig()
    AssertEq(rig.task.name, "recovery", "name")
    AssertEq(rig.task.priority, 2, "priority")
    AssertEq(rig.task.priority, Sched.Priority["recovery"], "matches scheduler table")
}

Test_Recovery_CanRun_MissingWindow() {
    rig := RcRig()
    AssertEq(rig.task.CanRun(rig.state), false, "healthy and idle: no")
    rig.win := false
    AssertEq(rig.task.CanRun(rig.state), true, "window gone: yes")
}

Test_Recovery_DisconnectScreenClosesAndRejoins() {
    ; no Reconnect button in game: the disconnect screen is read, the client
    ; closed and the private server opened again
    rig := RcRig()
    AssertEq(rig.task.CanRun(rig.state), false, "normal screen: no")
    rig.screen := "Disconnected`nLost connection to the game server, please reconnect (Error Code: 277)"
    AssertEq(rig.task.CanRun(rig.state), false, "screen read at most every 5 s")
    rig.clock.t += 5000
    n := rig.ocrCalls
    AssertEq(rig.task.CanRun(rig.state), true, "disconnect screen seen")
    AssertEq(rig.ocrCalls - n, 1, "one read")
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
    AssertEq(rig.closes, 1, "old client closed first")
    AssertEq(rig.runs.Length, 1, "then the link opened once")
    AssertTrue(!InStr(rig.AllText(), "SECRET123"), "link never logged")
    rig.screen := ""
    rig.clock.t += 5000
    AssertEq(rig.task.CanRun(rig.state), false, "handled: back to normal")
    ; no link: the client is NOT closed (nothing to rejoin with)
    rig2 := RcRig("")
    rig2.screen := "You were kicked from this experience"
    AssertEq(rig2.task.CanRun(rig2.state), true, "kicked screen seen")
    AssertEq(rig2.task.Run(rig2.Ctx()), 0, "cannot rejoin")
    AssertEq(rig2.closes, 0, "Roblox left open without a link")
}

; Mid-reel (Input.InReel) the 1000x560 disconnect read waits: on a tester's
; PC it paused the reel ~1 s and the fish got away (log 2026-11-23).
Test_Recovery_NoDisconnectReadMidReel() {
    rig := RcRig()
    rig.screen := "Disconnected`nLost connection (Error Code: 277)"
    Input.InReel := true
    try {
        AssertEq(rig.task.CanRun(rig.state), false, "mid-reel: not read")
        AssertEq(rig.ocrCalls, 0, "no OCR mid-reel")
    } finally {
        Input.InReel := false
    }
    AssertEq(rig.task.CanRun(rig.state), true, "read on the first check after the reel")
    AssertEq(rig.ocrCalls, 1, "one read")
}

Test_Recovery_CanRun_StuckTimeout() {
    rig := RcRig()
    rig.task.CanRun(rig.state)
    ; 9 min with polls every 30 s: not stuck yet
    Loop 18 {
        rig.clock.t += 30000
        AssertEq(rig.task.CanRun(rig.state), false, "not stuck at poll " A_Index)
    }
    ; keep polling: stuck once 10 min have passed since the baseline
    rig.clock.t += 30000
    AssertEq(rig.task.CanRun(rig.state), false, "9:30")
    rig.clock.t += 30000
    AssertEq(rig.task.CanRun(rig.state), true, "10:00 stuck")
    ; fishing switched off: waiting between quest runs is not "stuck"
    rig2 := RcRig(, Map("General.fishing", 0))
    rig2.task.CanRun(rig2.state)
    Loop 25 {                           ; 12.5 min (anti-AFK is 15)
        rig2.clock.t += 30000
        AssertEq(rig2.task.CanRun(rig2.state), false, "not stuck without fishing, poll " A_Index)
    }
}

Test_Recovery_Stuck_ProgressResetsClock() {
    rig := RcRig(, Map("recovery.afkMin", 9999))
    rig.task.CanRun(rig.state)
    Loop 16 {
        rig.clock.t += 30000             ; 8 min
        rig.task.CanRun(rig.state)
    }
    rig.state.fishLoops := 1             ; progress
    rig.task.CanRun(rig.state)
    Loop 18 {
        rig.clock.t += 30000             ; +9 min since progress
        AssertEq(rig.task.CanRun(rig.state), false, "fishLoops progress restarted clock " A_Index)
    }
    ; a completed task (lastRun stamp) is progress too
    rig.state.lastRun["sell"] := rig.clock.t
    rig.task.CanRun(rig.state)
    Loop 18 {
        rig.clock.t += 30000
        AssertEq(rig.task.CanRun(rig.state), false, "task completion restarted clock " A_Index)
    }
    ; recovery's own stamp is NOT progress
    rig.state.lastRun["recovery"] := rig.clock.t
    rig.clock.t += 60000
    AssertEq(rig.task.CanRun(rig.state), true, "recovery stamp ignored -> stuck")
}

Test_Recovery_Stuck_PollGapIsNotStuck() {
    ; macro paused for an hour: the first poll afterwards must not reset.
    rig := RcRig(, Map("recovery.afkMin", 9999))
    rig.task.CanRun(rig.state)
    rig.clock.t += 3600000
    AssertEq(rig.task.CanRun(rig.state), false, "gap restarts clock")
}

Test_Recovery_Stuck_RunResetsToSpawn() {
    rig := RcRig()
    rig.task.CanRun(rig.state)
    Loop 20 {
        rig.clock.t += 30000
        rig.task.CanRun(rig.state)
    }
    AssertEq(rig.task.CanRun(rig.state), true, "stuck")
    AssertEq(rig.task.Run(rig.Ctx()), 1, "acted")
    AssertEq(rig.io.Count("d:Esc"), 1, "ResetToSpawn pressed Esc")
    AssertEq(rig.io.Count("d:Enter"), 1, "ResetToSpawn pressed Enter")
    AssertEq(rig.runs.Length, 0, "no rejoin when window exists")
    AssertEq(rig.task.CanRun(rig.state), false, "clock restarted after reset")
    AssertTrue(InStr(rig.hook.Text(), "errors|Recovery: stuck"), "errors webhook")
    AssertEq(rig.task.LeftSpot(), true, "at spawn now: the App walks back to the fishing spot")
    rig.task.Run(rig.Ctx())
    AssertEq(rig.task.LeftSpot(), false, "a run that did not respawn: stayed put")
}

Test_Recovery_Rejoin_WaitsAndSucceeds() {
    rig := RcRig()
    rig.win := false
    AssertEq(rig.task.CanRun(rig.state), true, "can run")
    t0 := rig.clock.t
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
    AssertEq(rig.runs.Length, 1, "Run(link) once")
    AssertEq(rig.runs[1], "https://www.roblox.com/games/1/x?privateServerLinkCode=SECRET123", "link passed to Run")
    el := rig.clock.t - t0
    AssertTrue(el >= 5000 + 20000, "waited for window + load, elapsed " el)
    AssertEq(rig.io.Count("d:Esc"), 1, "reset to spawn after load")
    AssertEq(rig.state.progressAt, rig.clock.t, "progress clock restarted")
    AssertEq(rig.task.LeftSpot(), true, "rejoined at spawn: the App walks back to the fishing spot")
    AssertTrue(InStr(rig.hook.Text(), "errors|Recovery: rejoined"), "errors webhook")
    AssertTrue(!InStr(rig.AllText(), "SECRET123"), "link never logged or sent")
    AssertTrue(!InStr(rig.AllText(), "roblox.com"), "no url fragment logged or sent")
}

Test_Recovery_Rejoin_LoadSecConfigurable() {
    rig := RcRig(, Map("recovery.loadSec", 40))
    rig.openMs := 0
    rig.win := false
    t0 := rig.clock.t
    rig.task.Run(rig.Ctx())
    AssertTrue(rig.clock.t - t0 >= 40000, "loadSec=40 honored")
}

Test_Recovery_Rejoin_Timeout() {
    rig := RcRig("https://www.roblox.com/games/1/x")
    rig.win := false
    rig.openMs := 10 ** 9                ; window never appears
    t0 := rig.clock.t
    AssertEq(rig.task.Run(rig.Ctx()), 0, "failed")
    el := rig.clock.t - t0
    AssertTrue(el >= 90000 && el < 95000, "waited ~90 s, elapsed " el)
    AssertEq(rig.io.Count("d:Esc"), 0, "no reset without window")
    AssertTrue(InStr(rig.hook.Text(), "errors|Recovery failed"), "errors webhook")
    ; backoff: CanRun false right away, true after RetryMs
    rig.win := false
    AssertEq(rig.task.CanRun(rig.state), false, "held after failure")
    rig.clock.t += RecoveryTask.RetryMs
    AssertEq(rig.task.CanRun(rig.state), true, "retry allowed later")
}

Test_Recovery_Rejoin_ClosesTheTabItJoinedFrom() {
    rig := RcRig()
    rig.win := false
    mine := {hwnd: 1, title: "Sol's RNG wiki - Roblox - Brave"}
    rig.tabs := [mine]
    rig.task._runFn := (target) => (rig.runs.Push(target), rig.windowAt := rig.clock.t + rig.openMs, rig.win := true
        , rig.tabs := [mine, {hwnd: 2, title: "Sol's RNG - Roblox - Brave"}, {hwnd: 3, title: "Inbox - Brave"}])
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
    AssertEq(rig.closedTabs.Length, 1, "one tab closed")
    AssertEq(rig.closedTabs[1], 2, "the new Roblox tab, never one that was already open")
}

; live 2026-12-28: an earlier join's tab was still in front, so the new one had
; the same title; the window's Roblox tab count shows there is a new one
Test_Recovery_Rejoin_SameTitleAsAnOlderTabStillCloses() {
    rig := RcRig()
    rig.win := false
    title := "Sol's RNG - Roblox - Brave"
    rig.tabs := [{hwnd: 2, title: title, n: 1}]
    rig.task._runFn := (target) => (rig.runs.Push(target), rig.windowAt := rig.clock.t + rig.openMs, rig.win := true
        , rig.tabs := [{hwnd: 2, title: title, n: 2}])
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
    AssertEq(rig.closedTabs.Length, 1, "the added tab closed")
}

Test_Recovery_Rejoin_NoNewRobloxTabClosesNothing() {
    rig := RcRig()
    rig.win := false
    rig.tabs := [{hwnd: 1, title: "Games - Roblox - Brave"}]
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
    AssertEq(rig.closedTabs.Length, 0, "nothing closed")
}

; only a Roblox site page is ever closed: a video, a search or a chat that
; merely names Roblox is the player's own
Test_Recovery_RobloxPageTitles() {
    for title in ["Sol's RNG - Roblox - Brave", "Roblox - Brave", "Sol's RNG - Roblox - Google Chrome"
        , "Sol's RNG - Roblox " Chr(0x2014) " Mozilla Firefox", "Sol's RNG - Roblox and 2 more pages - Personal - Microsoft" Chr(0x200B) " Edge"
        , "Sol's RNG - Roblox - Opera", "Roblox"]
        AssertTrue(RecoveryTask._RobloxPage(title), title)
    for title in ["Roblox Sol's RNG guide - YouTube - Brave", "How to get auras - Roblox - YouTube - Brave"
        , "Roblox - Google Search - Google Chrome", "roblox macro - Roblox - Search - Personal - Microsoft Edge"
        , "Discord | #roblox | My Server - Brave", "Inbox - Brave", "Sol's RNG Wiki - Roblox | Fandom - Brave"
        , "Anti-Roblox rant - Brave", "Roblox - Brave Search - Brave", "Roblox - Bing - Personal - Microsoft Edge"
        , "Roblox - Wikipedia - Google Chrome", ""]
        AssertEq(RecoveryTask._RobloxPage(title), false, title)
}

Test_Recovery_Rejoin_NeverClosesAVideoTabNamingRoblox() {
    rig := RcRig()
    rig.win := false
    rig.task._runFn := (target) => (rig.runs.Push(target), rig.windowAt := rig.clock.t + rig.openMs, rig.win := true
        , rig.tabs := [{hwnd: 7, title: "Best Roblox macro - YouTube - Brave"}])
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
    AssertEq(rig.closedTabs.Length, 0, "the video stays open")
}

Test_Recovery_Rejoin_StalledBrowserUsesDirectPrivateLink() {
    code := "test" "-invite"
    rig := RcRig("https://www.roblox.com/share?type=Server&code=" code)
    rig.win := false
    rig.task._runFn := (target) => (rig.runs.Push(target),
        rig.win := InStr(target, "roblox://") = 1, rig.windowAt := rig.clock.t + 1000)
    AssertEq(rig.task.Run(rig.Ctx()), 1, "direct launch reached the window after the browser stalled")
    AssertEq(rig.runs.Length, 2, "one browser request and one direct request")
    AssertTrue(rig.runs[2] = "roblox://navigation/share_links?code=" code "&type=Server", "fallback preserves the private invite")
    AssertTrue(!InStr(rig.AllText(), code), "invite stays out of logs")
    AssertEq(rig.task._attempts.Length, 1, "one recovery attempt")
}

Test_Recovery_Rejoin_NeverLaunchesTwiceWhilePlayerStarts() {
    rig := RcRig()
    rig.win := false
    rig.openMs := 60000
    rig.task._procsFn := (name) => name = Roblox.Exe
    AssertEq(rig.task.Run(rig.Ctx()), 1, "slow client was allowed to finish opening")
    AssertEq(rig.runs.Length, 1, "no double launch while the player is starting")
}

Test_Recovery_Rejoin_StillOnTitleNeverResets() {
    rig := RcRig()
    rig.win := false
    p := TdTitle()
    rig.task._env.ocrFn := (x, y, w, h, scale := 1) => Ocr.ReadFile(p, x, y, w, h, scale)
    AssertEq(rig.task.Run(rig.Ctx()), 0, "title stayed open")
    AssertEq(rig.io.Count("d:Esc"), 0, "no reset while Play is still up")
    AssertTrue(rig.task.Rejoining(rig.state), "blocks farming until the game is ready")
}

Test_Recovery_Rejoin_CleansUpTimedOutWindowlessPlayerBeforeRetry() {
    rig := RcRig()
    rig.win := false, rig.openMs := 10 ** 9
    rig.task._procsFn := (name) => name = Roblox.Exe ? 77 : 0
    AssertEq(rig.task.Run(rig.Ctx()), 0, "player had time to show a window")
    AssertEq(rig.closes, 0, "no cleanup on the initial wait")
    rig.clock.t += RecoveryTask.RetryMs
    rig.openMs := 1000
    AssertEq(rig.task.Run(rig.Ctx()), 1, "retry reached the game")
    AssertEq(rig.closes, 1, "stale windowless player cleaned up once")
}

Test_Recovery_TestRejoinStopsAtVerifiedGameHud() {
    rig := RcRig()
    rig.win := false
    rig.gameReady := () => true
    AssertEq(rig.task.TestLaunch(rig.Ctx()), 1, "launch reaches verified game HUD")
    AssertEq(rig.io.Count("d:Esc"), 0, "test does not reset the character")
    AssertEq(rig.task.TestLaunch(rig.Ctx()), false, "test refuses an already open client")
    AssertEq(rig.runs.Length, 1, "no extra launch over the existing client")
}

Test_Recovery_Rejoin_StopsBeforeDirectLaunch() {
    rig := RcRig()
    rig.win := false, rig.openMs := 10 ** 9
    stopAt := rig.clock.t + 10000
    ctx := {ShouldStop: (*) => rig.clock.t >= stopAt}
    AssertEq(rig.task.Run(ctx), 0, "stopped during the browser wait")
    AssertEq(rig.runs.Length, 1, "no direct launch after Stop")
}

Test_Recovery_DirectLinkRequiresAnUnambiguousPrivateServer() {
    code := "test" "-legacy"
    site := "https://www.roblox.com/"
    AssertTrue(RecoveryTask.DirectPrivateLink(site "games/1/Example?privateServerLinkCode=" code)
        = "roblox://placeId=1&linkCode=" code, "legacy link preserves the place and private code")
    for path in ["games/1/Example", "share?code=" code "&type=ExperienceInvite",
        "share?code=" code "&code=other&type=Server", "games/1?privateServerLinkCode=a%26other"]
        AssertEq(RecoveryTask.DirectPrivateLink(site path), "", "unsupported links stay on the browser path")
}

Test_Recovery_Rejoin_AbortsOnStop() {
    rig := RcRig()
    rig.win := false
    rig.openMs := 10 ** 9
    ctx := {ShouldStop: (*) => true, Pause: (*) => 0}
    t0 := rig.clock.t
    AssertEq(rig.task.Run(ctx), 0, "aborted")
    AssertTrue(rig.clock.t - t0 < 5000, "did not sit out the 90 s")
}

Test_Recovery_Rejoin_RateLimit() {
    rig := RcRig("https://www.roblox.com/games/1/x")
    rig.openMs := 10 ** 9                ; every attempt times out
    rig.win := false
    Loop 3 {
        AssertEq(rig.task.CanRun(rig.state), true, "attempt " A_Index " allowed")
        rig.task.Run(rig.Ctx())
        rig.win := false
        rig.clock.t += RecoveryTask.RetryMs
    }
    AssertEq(rig.runs.Length, 3, "three attempts")
    failures := 0
    for line in StrSplit(rig.hook.Text(), "`n")
        failures += InStr(line, "Recovery failed") ? 1 : 0
    AssertEq(failures, 1, "one launch timeout alert per outage")
    ; 4th within 10 min of the first: refused and held, the macro NOT paused
    ; (overnight review: a pause stopped recovery until someone pressed F2)
    AssertEq(rig.task.CanRun(rig.state), true, "polled")
    AssertEq(rig.task.Run(rig.Ctx()), 0, "limited")
    AssertEq(rig.runs.Length, 3, "no 4th Run(link)")
    AssertEq(rig.paused, 0, "the macro is not paused")
    AssertTrue(InStr(rig.hook.Text(), "errors|Recovery on hold"), "errors webhook")
    AssertEq(rig.task.CanRun(rig.state), false, "held while limited")
    ; once the oldest attempt leaves the 10 min window it tries again
    rig.clock.t += 11 * 60000
    AssertEq(rig.task.CanRun(rig.state), true, "allowed again")
    Loop 3 {
        rig.task.Run(rig.Ctx())
        rig.win := false
        rig.clock.t += RecoveryTask.RetryMs
    }
    AssertEq(rig.runs.Length, 6, "three more attempts after the window")
    ; the limit again: held again, but the hold is reported only once
    AssertEq(rig.task.Run(rig.Ctx()), 0, "limited again")
    n := 0
    for l in StrSplit(rig.hook.Text(), "`n")
        n += InStr(l, "Recovery on hold") ? 1 : 0
    AssertEq(n, 1, "the hold reported once")
    AssertEq(rig.paused, 0, "still not paused")
    rig.clock.t += 11 * 60000
    rig.openMs := 1000
    rig.task.Run(rig.Ctx())
    AssertEq(rig.runs.Length, 7, "next attempt after the window")
}

Test_Recovery_Rejoin_QuietsAuraClips() {
    ; 2026-10-31: the fresh client's first "Equipped" line (your own aura)
    ; clipped as a roll after every rejoin
    try {
        Auras.QuietUntil := 0
        rig := RcRig()
        rig.win := false
        AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
        AssertTrue(Auras.QuietUntil >= A_TickCount + Auras.JoinQuietMs - 1000, "auras quiet after the rejoin")
    } finally {
        Auras.QuietUntil := 0
    }
}

Test_Recovery_EmptyLink_NeverRuns() {
    rig := RcRig("")
    rig.win := false
    AssertEq(rig.task.CanRun(rig.state), true, "disconnected")
    AssertEq(rig.task.Run(rig.Ctx()), 0, "cannot rejoin")
    AssertEq(rig.runs.Length, 0, "Run(link) never called")
    AssertEq(rig.hook.sent.Length, 1, "one errors webhook")
    AssertEq(rig.hook.sent[1].event, "errors", "event is errors")
    ; backoff, and no second webhook even when retried
    AssertEq(rig.task.CanRun(rig.state), false, "backs off (no spin)")
    rig.clock.t += RecoveryTask.RetryMs
    AssertEq(rig.task.CanRun(rig.state), true, "polled again later")
    rig.task.Run(rig.Ctx())
    AssertEq(rig.runs.Length, 0, "still never Run")
    AssertEq(rig.hook.sent.Length, 1, "webhook only once")
}

Test_Recovery_InvalidLink_NeverRuns() {
    bad := [
        "http://www.roblox.com/games/1",
        "https://www.roblox.com.evil.test/x",
        "https://evil.test/https://www.roblox.com/",
        "file:///C:/Windows/System32/calc.exe",
        "calc.exe",
        "https://www.roblox.com/",
        "https://www.roblox.com/x y",
        "https://www.roblox.com/x`"y"
    ]
    for link in bad {
        rig := RcRig(link)
        rig.win := false
        rig.task.CanRun(rig.state)
        rig.task.Run(rig.Ctx())
        AssertEq(rig.runs.Length, 0, "never Run: " A_Index)
        AssertEq(rig.hook.sent.Length, 1, "one webhook: " A_Index)
        AssertEq(rig.hook.sent[1].event, "errors", "errors event: " A_Index)
        AssertTrue(!InStr(rig.AllText(), link), "value not in logs/webhook: " A_Index)
    }
    AssertTrue(RecoveryTask.LinkOk("https://www.roblox.com/games/1/x?privateServerLinkCode=1"), "valid accepted")
    AssertTrue(RecoveryTask.LinkOk("https://www.roblox.com/share?code=abc&type=Server"), "share link accepted")
}

Test_Recovery_RunError_NeverLeaksLink() {
    rig := RcRig()
    rig.win := false
    rig.task._runFn := RcThrowRun
    rig.task.Run(rig.Ctx())
    AssertTrue(!InStr(rig.AllText(), "SECRET123"), "error text not forwarded")
    AssertEq(rig.hook.sent.Length, 1, "errors webhook sent")
}

Test_Recovery_AntiAfk_Interval() {
    rig := RcRig()
    AssertEq(rig.task.CanRun(rig.state), false, "not due at start")
    Loop 14 {
        rig.clock.t += 60000
        rig.state.fishLoops++
        AssertEq(rig.task.CanRun(rig.state), false, "not due at min " A_Index)
    }
    rig.clock.t += 60000                 ; 15 min
    rig.state.fishLoops++
    AssertEq(rig.task.CanRun(rig.state), true, "due at 15 min")
    AssertEq(rig.task.Run(rig.Ctx()), 1, "tapped")
    AssertEq(rig.io.Count("d:Space"), 1, "one Space down")
    AssertEq(rig.io.Count("u:Space"), 1, "one Space up")
    AssertEq(rig.runs.Length, 0, "no rejoin")
    AssertEq(rig.task.CanRun(rig.state), false, "not due right after tap")
    Loop 14 {
        rig.clock.t += 60000
        rig.state.fishLoops++
        rig.task.CanRun(rig.state)
    }
    rig.clock.t += 60000
    rig.state.fishLoops++
    AssertEq(rig.task.CanRun(rig.state), true, "due again 15 min later")
}

Test_Recovery_AntiAfk_NeedsFocus_AndConfigurable() {
    rig := RcRig(, Map("recovery.afkMin", 5))
    rig.task.CanRun(rig.state)
    rig.focus := false
    Loop 6 {
        rig.clock.t += 60000
        rig.state.fishLoops++
        AssertEq(rig.task.CanRun(rig.state), false, "unfocused: no tap " A_Index)
    }
    rig.focus := true
    AssertEq(rig.task.CanRun(rig.state), true, "focused and past afkMin=5")
}

Test_Recovery_Disabled() {
    rig := RcRig(, Map("recovery.enabled", 0))
    rig.win := false
    AssertEq(rig.task.CanRun(rig.state), false, "recovery.enabled=0")
}

Test_Recovery_ConfigDefaults() {
    d := Config.IniDefaults()
    AssertEq(d["Recovery"]["stuckMin"], "10", "stuckMin default")
    AssertEq(d["Recovery"]["afkMin"], "15", "afkMin default")
    AssertEq(d["Recovery"]["loadSec"], "20", "loadSec default")
    AssertEq(d["Recovery"]["maxRejoins"], "3", "maxRejoins default")
    AssertEq(d["Recovery"]["rejoinWindowMin"], "10", "window default")
    AssertEq(d["General"]["privateServer"], "", "link default empty")
}

Test_Recovery_Busy_LongTaskNotStuck() {
    rig := RcRig(, Map("recovery.afkMin", 9999))
    rig.task.CanRun(rig.state)
    ; a craft task runs 30 min; main loop polls CanRun while busy
    rig.state.busy := "craft"
    Loop 60 {
        rig.clock.t += 30000
        AssertEq(rig.task.CanRun(rig.state), false, "busy craft is never stuck " A_Index)
    }
    rig.state.busy := ""
    ; progress clock was refreshed by the last busy poll: not stuck right away
    rig.clock.t += 30000
    AssertEq(rig.task.CanRun(rig.state), false, "fresh clock after the task")
    ; fishing busy is NOT progress: a truly stuck fisher is still caught
    rig.state.busy := "fishing"
    Loop 20 {
        rig.clock.t += 30000
        rig.task.CanRun(rig.state)
    }
    AssertEq(rig.task.CanRun(rig.state), true, "stuck while busy=fishing")
}

Test_Recovery_Busy_AfkDeferred() {
    rig := RcRig()
    rig.task.CanRun(rig.state)
    rig.state.busy := "fishing"
    Loop 16 {
        rig.clock.t += 60000
        rig.state.fishLoops++
        AssertEq(rig.task.CanRun(rig.state), false, "no AFK tap while busy " A_Index)
    }
    rig.state.busy := ""
    AssertEq(rig.task.CanRun(rig.state), true, "AFK once idle")
    rig.state.busy := "recovery"         ; main loop marks recovery itself busy
    AssertEq(rig.task.Run(rig.Ctx()), 1, "tap runs while busy=recovery")
    AssertEq(rig.io.Count("d:Space"), 1, "Space tapped")
}

Test_Recovery_Focus_FailureSendsNoKeys() {
    ; stuck path
    rig := RcRig()
    rig.task.CanRun(rig.state)
    Loop 21 {
        rig.clock.t += 30000
        rig.task.CanRun(rig.state)
    }
    rig.canFocus := false
    AssertEq(rig.task.CanRun(rig.state), true, "stuck")
    AssertEq(rig.task.Run(rig.Ctx()), 0, "skipped")
    AssertEq(rig.io.ev.Length, 0, "zero key events (stuck)")
    AssertEq(rig.hook.sent.Length, 1, "one errors webhook")
    AssertEq(rig.hook.sent[1].event, "errors", "errors event")
    AssertEq(rig.task.CanRun(rig.state), false, "backs off")
    rig.clock.t += RecoveryTask.RetryMs
    AssertEq(rig.task.CanRun(rig.state), true, "retries later")
    rig.task.Run(rig.Ctx())
    AssertEq(rig.hook.sent.Length, 1, "webhook once per key")
    AssertEq(rig.io.ev.Length, 0, "still zero key events")
    ; focus returns: the reset goes through
    rig.canFocus := true
    rig.clock.t += RecoveryTask.RetryMs
    AssertEq(rig.task.Run(rig.Ctx()), 1, "reset once focused")
    AssertTrue(rig.io.Count("d:Esc") = 1, "Esc sent")
}

Test_Recovery_Focus_RejoinPath() {
    rig := RcRig()
    rig.win := false
    rig.canFocus := false
    AssertEq(rig.task.Run(rig.Ctx()), 0, "not completed")
    AssertEq(rig.runs.Length, 1, "link opened")
    AssertEq(rig.io.ev.Length, 0, "zero key events after rejoin without focus")
    AssertTrue(rig.focusCalls >= 1, "focus attempted")
    ; focus is requested before the reset on success
    rig2 := RcRig()
    rig2.win := false
    AssertEq(rig2.task.Run(rig2.Ctx()), 1, "rejoined")
    AssertTrue(rig2.focusCalls >= 1, "focus called before reset")
}

Test_Recovery_Stuck_AbortedResetKeepsClock() {
    rig := RcRig()
    rig.task.CanRun(rig.state)
    Loop 20 {
        rig.clock.t += 30000
        rig.task.CanRun(rig.state)
    }
    AssertEq(rig.task.CanRun(rig.state), true, "stuck")
    stopCtx := {ShouldStop: (*) => true, Pause: (*) => 0}
    AssertEq(rig.task.Run(stopCtx), 0, "aborted reset is not success")
    AssertEq(rig.hook.sent.Length, 0, "no stuck webhook for an aborted reset")
    AssertEq(rig.task.CanRun(rig.state), true, "progress clock not restarted")
    AssertEq(rig.task.Run(rig.Ctx()), 1, "completes next time")
    AssertEq(rig.task.CanRun(rig.state), false, "clock restarted after success")
}

; ---- Roblox update: the launcher downloads before the window exists --------

Test_Recovery_Update_WaitsForTheLauncher() {
    rig := RcRig()
    rig.win := false
    rig.openMs := 250000                 ; window after 250 s: the update downloaded
    rig.updateUntil := rig.clock.t + 250000
    t0 := rig.clock.t
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined after the update")
    AssertEq(rig.runs.Length, 1, "the link was opened once (no second attempt)")
    AssertTrue(rig.clock.t - t0 >= 250000, "waited the whole update")
    AssertTrue(!InStr(rig.hook.Text(), "Recovery failed"), "no failed-rejoin report")
    log := rig.AllText()
    AssertTrue(InStr(log, "Roblox is updating - waiting for it to finish"), "update logged")
    StrReplace(log, "Roblox is updating", , , &n)
    AssertEq(n, 1, "update logged once")
    AssertEq(rig.task.CanRun(rig.state), false, "no hold after a good rejoin")
}

Test_Recovery_Update_CappedAtTenMinutes() {
    rig := RcRig()
    rig.win := false
    rig.openMs := 10 ** 9
    rig.updateUntil := 10 ** 12          ; the launcher never ends
    t0 := rig.clock.t
    AssertEq(rig.task.Run(rig.Ctx()), 0, "gave up")
    el := rig.clock.t - t0
    AssertTrue(el >= 90000 + RecoveryTask.UpdateMaxMs && el < 90000 + RecoveryTask.UpdateMaxMs + 5000, "90 s + 10 min, elapsed " el)
    AssertTrue(InStr(rig.hook.Text(), "errors|Recovery failed"), "errors webhook after the cap")
}

Test_Recovery_Update_NoLauncherNoExtraWait() {
    rig := RcRig()
    rig.win := false
    rig.openMs := 10 ** 9
    t0 := rig.clock.t
    rig.task.Run(rig.Ctx())
    AssertTrue(rig.clock.t - t0 < 95000, "90 s wait when no launcher runs")
    AssertTrue(!InStr(rig.AllText(), "Roblox is updating"), "nothing logged")
}

Test_Recovery_Update_LauncherList() {
    for n in ["RobloxPlayerInstaller.exe", "RobloxPlayerLauncher.exe", "Bloxstrap.exe", "Fishstrap.exe", "Voidstrap.exe"] {
        found := false
        for l in RecoveryTask.Launchers
            if (l = n)
                found := true
        AssertTrue(found, "launcher listed: " n)
    }
    ; each name alone counts as an update
    for n in RecoveryTask.Launchers {
        rig := RcRig()
        rig.win := false
        rig.openMs := 120000
        rig.updateName := n
        rig.updateUntil := rig.clock.t + 120000
        AssertEq(rig.task.Run(rig.Ctx()), 1, "waited for " n)
    }
}

; live 2026-11-12: after the rejoin the title screen came after loadSec; Play
; was looked for once, not up yet, never clicked. It is waited for now.
Test_Recovery_Rejoin_WaitsForALateTitleScreen() {
    rig := RcRig()
    rig.win := false
    rig.ocrFn := (x, y) => (rig.windowAt && rig.clock.t >= rig.windowAt + 32000 && rig.io.Count("c") = 0)
        ? ((x = Input.TitlePlayBox.x && y = Input.TitlePlayBox.y) ? "Play"
        : (x = Input.TitleLogsBox.x && y = Input.TitleLogsBox.y) ? "Change logs" : "") : ""
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
    AssertTrue(InStr(rig.AllText(), "recovery: title screen: clicked Play"), "Play clicked on the late title screen")
    AssertTrue(!InStr(rig.AllText(), "no title screen"), "not given up")
    ; up during the load wait: Play at once, not after loadSec
    rig3 := RcRig()
    rig3.win := false
    rig3.ocrFn := (x, y) => (rig3.windowAt && rig3.clock.t >= rig3.windowAt + 6000 && rig3.io.Count("c") = 0)
        ? ((x = Input.TitlePlayBox.x && y = Input.TitlePlayBox.y) ? "Play"
        : (x = Input.TitleLogsBox.x && y = Input.TitleLogsBox.y) ? "Change logs" : "") : ""
    clickAt := 0
    rig3.io.DefineProp("ClickHere", {call: (self) => (clickAt := clickAt ? clickAt : rig3.clock.t, self.ev.Push("c"))})
    AssertEq(rig3.task.Run(rig3.Ctx()), 1, "rejoined (early title)")
    AssertTrue(clickAt && clickAt - rig3.windowAt < 12000, "Play clicked soon after the title showed (" (clickAt - rig3.windowAt) " ms after the window)")
    ; no title screen at all: given up after TitleWaitMs, the rejoin goes on
    rig2 := RcRig()
    rig2.win := false
    AssertEq(rig2.task.Run(rig2.Ctx()), 1, "rejoined without a title screen")
    AssertTrue(InStr(rig2.AllText(), "no title screen"), "said so")
}

; live 2026-11-15: a Memory Match board and Captain Flarg's dialog stayed open
; together and held the mouse; every task skipped for 35 min. App asks for
; this rejoin; the old client is closed first.
Test_Recovery_UnlockRejoins() {
    rig := RcRig()
    AssertEq(rig.task.CanRun(rig.state), false, "nothing to do")
    AssertEq(rig.task.RequestUnlock(), true, "asked")
    AssertEq(rig.task.RequestUnlock(), false, "already pending")
    AssertEq(rig.task.Unlocking(), true, "pending")
    AssertEq(rig.task.CanRun(rig.state), true, "runs")
    rig.task.Run(rig.Ctx())
    AssertEq(rig.closes, 1, "the locked client closed")
    AssertEq(rig.runs.Length, 1, "link opened once")
    t := rig.AllText()
    AssertTrue(InStr(t, "the mouse stays locked") > 0, "logged")
    AssertTrue(InStr(t, "closing the locked Roblox client") > 0, "close logged")
    AssertTrue(!InStr(t, "SECRET123"), "link never logged")
    AssertEq(rig.task.Unlocking(), false, "cleared after the rejoin")
    ; no usable link: dropped, told
    rig2 := RcRig("")
    rig2.task.RequestUnlock()
    AssertEq(rig2.task.CanRun(rig2.state), false, "no link: no run")
    AssertEq(rig2.task.Unlocking(), false, "dropped")
}

; live 2026-12-30 01:19: the reset failed after the rejoin and only the reset
; was tried again every minute - all night if whatever blocked it stayed
Test_Recovery_ResetFailingAfterJoinRejoinsAgain() {
    rig := RcRig()
    rig.win := false
    rig.io.DefineProp("Ocr", {Call: (self, args*) => ""})     ; no respawn prompt
    Loop RecoveryTask.MaxJoinResets {
        AssertEq(rig.task.CanRun(rig.state), true, "try " A_Index)
        AssertEq(rig.task.Run(rig.Ctx()), 0, "the reset failed")
        rig.clock.t += RecoveryTask.RetryMs
    }
    AssertEq(rig.runs.Length, 1, "one launch so far")
    AssertEq(rig.task.CanRun(rig.state), true, "runs again")
    rig.task.Run(rig.Ctx())
    AssertEq(rig.closes, 1, "the stuck client closed")
    AssertEq(rig.runs.Length, 2, "and the server rejoined")
}

; review: a disconnect rejoin also clears a pending unlock, so the fresh client
; is not closed by a second rejoin
Test_Recovery_DisconnectRejoinClearsAPendingUnlock() {
    rig := RcRig()
    rig.task.RequestUnlock()
    rig.win := false                            ; the client went away first
    AssertEq(rig.task.CanRun(rig.state), true, "disconnected: runs")
    rig.task.Run(rig.Ctx())
    AssertEq(rig.runs.Length, 1, "one rejoin")
    AssertEq(rig.task.Unlocking(), false, "the unlock is done with it")
}

; live 2026-11-23 15:37: Start with Roblox closed; the last session's log
; ended in a public join (state.ghost set). The no-window rejoin opened the
; private server, state.ghost stayed set and the next tick closed the fresh
; private client and rejoined a second time.
Test_Recovery_DisconnectRejoinClearsAGhost() {
    rig := RcRig()
    rig.state.ghost := true
    rig.win := false                            ; Roblox is not open
    AssertEq(rig.task.CanRun(rig.state), true, "no window: runs")
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined the private server")
    AssertEq(rig.runs.Length, 1, "one rejoin")
    AssertEq(rig.state.ghost, false, "a private server join is no ghost server")
    AssertEq(rig.task.CanRun(rig.state), false, "nothing left to do")
    AssertEq(rig.task.Rejoining(rig.state), false, "no rejoin waiting")
    AssertEq(rig.closes, 0, "the fresh client is not closed")
}

; live 2026-11-24 23:23: WinClose shut the locked client's window at once and
; the link was opened the same second; the old RobloxPlayerBeta.exe still
; ran until 23:23:10 (its log), the new client started at 23:23:05 and
; crashed at 23:25:04 (Roblox's crash handler log): "Roblox window gone", a
; second rejoin. 5 of 8 such close-and-relaunch rejoins in the logs crashed
; within 2 min, none of the 6 that launched with no old client left.
RcCloseApi(f) {
    return {
        hwnd: (_) => f.win ? 77 : 0,
        pid: (_, h) => 4242,
        winClose: (_, h) => (f.log.Push("winclose " h), f.win := false),
        winWaitClose: (_, h, sec) => !f.win,
        procWait: (_, pid, sec) => (f.log.Push("wait " pid), f.alive ? pid : 0),
        procClose: (_, x) => (f.log.Push("kill " x), f.alive := false)
    }
}
RcLogHas(arr, s) {
    for l in arr
        if (l = s)
            return true
    return false
}
Test_Recovery_CloseWaitsForTheOldProcess() {
    f := {win: true, alive: true, log: []}
    AssertEq(RecoveryTask._CloseRoblox(RcCloseApi(f)), true, "closed")
    AssertTrue(RcLogHas(f.log, "wait 4242"), "waited for the window's process to end, not only its window")
    AssertTrue(RcLogHas(f.log, "kill 4242"), "a process still there after the wait is ended before the relaunch")
    g := {win: true, alive: false, log: []}
    AssertEq(RecoveryTask._CloseRoblox(RcCloseApi(g)), true, "closed")
    AssertTrue(RcLogHas(g.log, "wait 4242") && !RcLogHas(g.log, "kill 4242"), "a process that ended by itself is left alone")
    h := {win: false, alive: true, log: []}
    AssertEq(RecoveryTask._CloseRoblox(RcCloseApi(h)), true, "no window: nothing to close")
    AssertEq(h.log.Length, 0, "nothing done")
}

; App asks this (no screen read) to let a waiting rejoin win over a focus
; pause (live 2026-11-16: a crash paused the macro for 2.5 h)
Test_Recovery_RejoiningTellsAWaitingRejoin() {
    rig := RcRig()
    AssertEq(rig.task.Rejoining(rig.state), false, "nothing waiting")
    n := rig.ocrCalls
    rig.task.Rejoining(rig.state)
    AssertEq(rig.ocrCalls, n, "no screen read")
    rig.screen := "Disconnected`nLost connection to the game server, please reconnect (Error Code: 277)"
    rig.clock.t += 5000
    rig.task.CanRun(rig.state)
    AssertEq(rig.task.Rejoining(rig.state), true, "disconnect screen seen")
    rig.task.Run(rig.Ctx())
    AssertEq(rig.task.Rejoining(rig.state), false, "handled by the rejoin")
    rig.state.ghost := true
    AssertEq(rig.task.Rejoining(rig.state), true, "ghost server")
    rig2 := RcRig("")
    rig2.state.ghost := true
    AssertEq(rig2.task.Rejoining(rig2.state), false, "no usable link: nothing it can do")
}

; Dev tools: a fake disconnect makes the next tick close Roblox and rejoin
Test_Recovery_FakeDisconnect() {
    rig := RcRig()
    AssertEq(rig.task.CanRun(rig.state), false, "nothing to do")
    AssertEq(rig.task.FakeDisconnect(), true, "taken")
    AssertEq(rig.task.CanRun(rig.state), true, "a disconnect now")
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
    AssertEq(rig.closes, 1, "the client closed first")
    AssertEq(rig.runs.Length, 1, "the link opened")
    rig2 := RcRig("")
    AssertEq(rig2.task.FakeDisconnect(), false, "no usable link: refused")
}

Test_Recovery_ManualJoinClearsPendingMouseUnlock() {
    rig := RcRig()
    AssertTrue(rig.task.RequestUnlock(), "the previous client had a locked mouse")
    AssertTrue(rig.task.CanRun(rig.state), "a recovery was queued")
    rig.task.OnJoin()
    AssertTrue(!rig.task.Unlocking(), "the new session has no pending unlock")
    AssertTrue(!rig.task.CanRun(rig.state), "the healthy client is left alone")
    AssertEq(rig.closes, 0, "nothing closes Roblox")
}

; A tester (2026-12-14): Roblox came back from a rejoin as a window, Windowed
; was No, and the macro paused for fullscreen while nobody was home. After
; its own rejoin the macro puts Roblox back to fullscreen with one F11.
Test_Recovery_Rejoin_BackToFullscreen() {
    rig := RcRig()
    rig.win := false, rig.client := "notfs"
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined")
    AssertEq(rig.io.Count("d:F11"), 1, "F11 once")
    AssertTrue(InStr(rig.AllText(), "fullscreen again"), "logged")
    AssertTrue(rig.focusCalls >= 1, "Roblox focused first")
}

Test_Recovery_Rejoin_NoF11WhenNotNeeded() {
    rig := RcRig()
    rig.win := false
    rig.task.Run(rig.Ctx())
    AssertEq(rig.io.Count("d:F11"), 0, "already fullscreen: no F11 (it would leave fullscreen)")
    rig2 := RcRig(, Map("General.windowed", 1))
    rig2.win := false, rig2.client := "notfs"
    rig2.task.Run(rig2.Ctx())
    AssertEq(rig2.io.Count("d:F11"), 0, "Windowed on: a window is fine")
}

Test_Recovery_Rejoin_F11DidNotHelpIsTriedOnce() {
    rig := RcRig()
    rig.win := false, rig.client := "notfs", rig.f11Works := false
    AssertEq(rig.task.Run(rig.Ctx()), 1, "the rejoin still goes on")
    AssertEq(rig.io.Count("d:F11"), 1, "F11 once only (a second would toggle back)")
    AssertTrue(InStr(rig.AllText(), "still not fullscreen"), "logged")
}

; A tester (2026-12-23): the internet was out for 4 h and the link was
; opened 76 times, each time a new browser tab, until the PC crawled.
Test_Recovery_NoInternetOpensNothing() {
    rig := RcRig()
    rig.win := false
    online := {v: false}
    rig.task._netFn := () => online.v
    AssertEq(rig.task.CanRun(rig.state), true, "can run")
    AssertEq(rig.task.Run(rig.Ctx()), 0, "waits")
    AssertEq(rig.runs.Length, 0, "no link opened offline")
    AssertEq(rig.task.CanRun(rig.state), false, "holds a moment")
    online.v := true
    rig.clock.t += RecoveryTask.OfflineRetryMs
    AssertEq(rig.task.CanRun(rig.state), true, "looks again soon")
    AssertEq(rig.task.Run(rig.Ctx()), 1, "rejoined once online")
    AssertEq(rig.runs.Length, 1, "one launch")
}

; the check itself can be wrong (proxy, firewall): it never blocks for good
Test_Recovery_NoInternetStillTriesAfterAWhile() {
    rig := RcRig()
    rig.win := false
    rig.task._netFn := () => false
    AssertEq(rig.task.Run(rig.Ctx()), 0, "waits")
    rig.clock.t += RecoveryTask.OfflineMaxMs
    rig.task.Run(rig.Ctx())
    AssertEq(rig.runs.Length, 1, "tried anyway")
}

; a reset that fails (shift lock stuck) is not tried again at once: it took every
; turn from fishing
Test_Recovery_Stuck_FailedResetBacksOff() {
    rig := RcRig()
    rig.task.CanRun(rig.state)
    Loop 20 {
        rig.clock.t += 30000
        rig.task.CanRun(rig.state)
    }
    rig.io.DefineProp("Wait", {call: (*) => false})
    AssertEq(rig.task.Run(rig.Ctx()), 0, "the reset failed")
    AssertEq(rig.task.CanRun(rig.state), false, "backs off: the other tasks get turns")
    rig.clock.t += RecoveryTask.RetryMs
    AssertEq(rig.task.CanRun(rig.state), true, "tried again later")
}

; the Settings tab takes any text: a link without https:// or www. was saved
; and then refused at every rejoin
Test_Recovery_Link_SchemeAndWwwAreAdded() {
    full := "https://www.roblox.com/share?code=abc&type=Server"
    for given in ["roblox.com/share?code=abc&type=Server", "www.roblox.com/share?code=abc&type=Server"
        , "https://roblox.com/share?code=abc&type=Server", "<" full ">"] {
        AssertTrue(RecoveryTask.LinkOk(given), "accepted: " A_Index)
        AssertEq(RecoveryTask.FixLink(given), full, "completed: " A_Index)
    }
    AssertEq(RecoveryTask.FixLink("http://www.roblox.com/games/1"), "http://www.roblox.com/games/1", "http stays refused")
    rig := RcRig("roblox.com/share?code=abc&type=Server")
    rig.win := false
    rig.task.CanRun(rig.state)
    rig.task.Run(rig.Ctx())
    AssertEq(rig.runs.Length ? rig.runs[1] : "", full, "the full link is opened")
}

; the internet was out once, then Roblox got back on its own: the next outage
; still gets its full wait (the old start time sent the rejoin at once)
Test_Recovery_Offline_ANewOutageWaitsAgain() {
    rig := RcRig()
    rig.win := false
    net := {up: false}
    rig.task._netFn := (*) => net.up
    rig.task.CanRun(rig.state)
    rig.task.Run(rig.Ctx())
    AssertEq(rig.runs.Length, 0, "offline: waiting")
    rig.task.OnJoin()
    rig.clock.t += RecoveryTask.OfflineMaxMs * 3
    rig.task.Run(rig.Ctx())
    AssertEq(rig.runs.Length, 0, "a new outage: waiting again")
}

; a user's "Mouse locked" (2026-12-24) said nothing about which window: the
; report carries what failed
Test_Recovery_UnlockSaysWhy() {
    rig := RcRig()
    rig.task.RequestUnlock("4 in a row: aura search 4")
    rig.task.Run(rig.Ctx())
    AssertTrue(InStr(rig.AllText(), "What failed: 4 in a row: aura search 4") > 0, "the cause is told")
}
