#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\TaskEnv.ahk
#Include %A_LineFile%\..\..\Auras.ahk
; ---------------------------------------------------------------------------
; RecoveryTask: rejoin the private server, anti-AFK, stuck reset (spec 4.8).
;
;   t := RecoveryTask(deps)   deps as TaskEnv (cfg, webhook, log, io, cal,
;                             pixel, now) plus, all optional:
;     hwnd    callable hwnd() -> window id or 0   (default Roblox.Hwnd)
;     active  callable active() -> bool, Roblox window focused
;                                                 (default WinActive on it)
;     run     callable run(link)                  (default AHK Run)
;     focus   callable focus() -> bool, bring Roblox to the foreground
;                                                 (default Roblox.Focus)
;     close   callable close() -> bool, close the Roblox client (default:
;             WinClose, then ProcessClose RobloxPlayerBeta.exe after 10 s;
;             once the window is gone its process gets ExitWaitSec to end,
;             then it is ended: a relaunch next to it crashed; then any
;             tray-only client Roblox started meanwhile is ended too)
;   t.name = "recovery", t.priority = 2   (Scheduler task contract)
;
; CanRun(state) is true when ANY of (checked in this order):
;   1. DISCONNECTED: no Roblox window, or Roblox's disconnect screen is up:
;      OCR of DiscBox (screen centre, read at most every DiscPollMs) matches
;      DiscRe ("Disconnected", "lost connection", "Error Code", "kicked").
;      There is no Reconnect button to press: the client is closed and the
;      private server link opened again. Only while the rejoin hold (below)
;      has passed.
;   1b. GHOST SERVER: state.ghost (App sets it from LogWatch "join" events
;      through GhostDecision: the game moved the player to a server the
;      private server link does not reach, so nobody can join). Handled like
;      a disconnect: the client is closed and the link opened again; a
;      successful rejoin clears state.ghost. Same rejoin limits and hold.
;   2. STUCK: Roblox is up and no fishing progress for Recovery.stuckMin
;      minutes (default 10). Never while General.fishing = 0.
;   3. ANTI-AFK: Roblox is up AND focused, state.busy == "" (truly idle:
;      deferred while any task, fishing included, is running) and Recovery.afkMin minutes
;      (default 15) passed since the last tap / rejoin / first observation.
;   Disabled with Recovery.enabled=0.
;
; Run(ctx) does the first reason that applies; -> 1 if it acted, else 0.
;   Offline (roblox.com gives no answer): nothing is closed or opened; looked
;     at again every OfflineRetryMs, tried anyway after OfflineMaxMs.
;   Rejoin: link = cfg General.privateServer (SECRET: never logged, sent or
;     put in an error text; AHK's own Run error text contains it, so it is
;     never used either). Empty -> log + errors webhook once, then hold
;     RetryMs. Not starting with https://www.roblox.com/ (or containing
;     whitespace / quotes / <>`\|^) -> refused, same handling, value not
;     logged. At most Recovery.maxRejoins (3) Run(link) calls per
;     Recovery.rejoinWindowMin (10) minutes; beyond that: errors webhook
;     (once until a rejoin works), no pause, and no more attempts until the
;     oldest one leaves the window. On the disconnect screen the old client is closed first
;     (close(), then wait up to CloseWaitMs for the window to go). Then
;     Open the web link and wait up to WindowWaitMs (90 s, aborts on Stop).
;     If neither player nor launcher starts, try a recognised private invite
;     directly in Roblox once within that wait. Then wait for the title,
;     focus Roblox and reset to spawn. A window timeout holds RetryMs and
;     reports once until a rejoin works or the macro is restarted.
;   Stuck: Roblox.Focus, Input.ResetToSpawn, then errors webhook and progress
;     clock restart (an aborted/unfocused reset does neither); the
;     scheduler re-paths (fishing resumes by itself).
;   Anti-AFK: one Space tap via Input.Key.
;   ReturnToIsland(ctx): LimboTask leaving THE LIMBO: the running client is
;     closed and the private server joined again (same limits as a rejoin).
;   Any successful rejoin clears state.inLimbo (a fresh join is on Sol's
;   Island).
;
;   Keys/clicks are NEVER sent unless Roblox took focus: if focus fails the
;   action is skipped, logged, one errors webhook (once per key), hold RetryMs.
;
; PROGRESS (stuck detection) is observed in CanRun: state.busy names a task
;   other than "fishing"/"recovery" (a long craft/quest/merchant is never
;   stuck), or state.fishLoops changed
;   (it also resets to 0 on sell: still progress) or the newest
;   state.lastRun stamp of any task other than "recovery" changed (a task
;   completed). RecoveryTask writes state.progressAt (ms; see SchedState).
;   If CanRun was not polled for GapMs (2 min: macro paused, or one long
;   task) the clock is restarted, so unpausing never causes a false reset.
;   Run() uses the state object most recently passed to CanRun.
;
;   ROBLOX UPDATE: a rejoin after a Roblox update starts the launcher /
;   installer, which downloads the update before any game window exists. While
;   no window is up and one of RecoveryTask.Launchers is running, the window
;   wait keeps going (that time does not count toward WindowWaitMs: no failed
;   rejoin, no second Run(link)), for at most UpdateMaxMs (10 min) in total;
;   logged once as "Roblox is updating - waiting for it to finish". Dep
;   procs(name) -> bool, a process with that name runs (default ProcessExist).
; ---------------------------------------------------------------------------

class RecoveryTask {
    static WindowWaitMs := 90000
    static BrowserHandoffMs := 30000
    static UpdateMaxMs := 600000    ; most time a Roblox update may add to the window wait
    static TitleWaitMs := 30000    ; past loadSec: the title screen shows within this
    static TitlePollMs := 1000
    static Launchers := ["RobloxPlayerInstaller.exe", "RobloxPlayerLauncher.exe", "Bloxstrap.exe", "Fishstrap.exe", "Voidstrap.exe"]
    static RetryMs := 60000         ; hold after a failed/refused rejoin
    ; failed resets after one join before the client is closed and joined
    ; again (live 2026-12-30 01:19: only the reset was retried, for ever)
    static MaxJoinResets := 3
    static JoinResetWhy := "the reset to spawn kept failing after the rejoin"
    _joinResets := 0
    static OfflineRetryMs := 15000  ; no internet: look again after this
    static OfflineMaxMs := 600000   ; offline this long: try the link anyway (the check can be wrong)
    static GapMs := 120000
    static PixelTol := 30
    static AfkKey := "Space"
    static LinkPrefix := "https://www.roblox.com/"
    static DiscBox := {x: 780, y: 420, w: 1000, h: 560}     ; centre of a 2560x1440 screen
    static DiscRe := "i)\bdisconnected\b|lost connection|error code|\bkicked\b|shut ?down"
    static DiscPollMs := 5000
    static CloseWaitMs := 10000

    name := "recovery"
    priority := 2

    __New(deps := "") {
        this._env := TaskEnv(deps)
        this._hwndFn := TaskEnv.Dep(deps, "hwnd", "")
        if !IsObject(this._hwndFn)
            this._hwndFn := () => Roblox.Hwnd()
        this._activeFn := TaskEnv.Dep(deps, "active", "")
        if !IsObject(this._activeFn)
            this._activeFn := () => (h := Roblox.Hwnd()) && WinActive("ahk_id " h)
        this._runFn := TaskEnv.Dep(deps, "run", "")
        if !IsObject(this._runFn)
            this._runFn := (target) => RecoveryTask._Launch(target)
        this._clientFn := TaskEnv.Dep(deps, "client", "")
        if !IsObject(this._clientFn)
            this._clientFn := () => Roblox.ClientOk()
        this._focusFn := TaskEnv.Dep(deps, "focus", "")
        if !IsObject(this._focusFn)
            this._focusFn := () => Roblox.Focus()
        this._procsFn := TaskEnv.Dep(deps, "procs", "")
        if !IsObject(this._procsFn)
            this._procsFn := (name) => ProcessExist(name)
        ; browser windows (their front tab's title); a fake Run has none
        this._tabsFn := TaskEnv.Dep(deps, "tabs", "")
        if !IsObject(this._tabsFn)
            this._tabsFn := IsObject(TaskEnv.Dep(deps, "run", "")) ? (() => []) : (() => RecoveryTask._BrowserTabs())
        this._closeTabFn := TaskEnv.Dep(deps, "closeTab", "")
        if !IsObject(this._closeTabFn)
            this._closeTabFn := (hwnd, title) => RecoveryTask._CloseTab(hwnd, title)
        this._tabsBefore := ""      ; titles up before the link was opened
        this._readyFn := TaskEnv.Dep(deps, "gameReady", "")
        if !IsObject(this._readyFn)
            this._readyFn := () => this._ReadGameHud()
        this._closeFn := TaskEnv.Dep(deps, "close", "")
        this._closeStaleFn := IsObject(this._closeFn) ? ((pid) => (this._closeFn)()) : ((pid) => RecoveryTask._CloseRoblox(, pid))
        if !IsObject(this._closeFn)
            this._closeFn := () => RecoveryTask._CloseRoblox()
        this._netFn := TaskEnv.Dep(deps, "net", "")
        if !IsObject(this._netFn)     ; tests with a fake Run never ask the network
            this._netFn := IsObject(TaskEnv.Dep(deps, "run", "")) ? (() => true) : (() => RecoveryTask.Online())
        this._offlineAt := ""
        this._discAt := ""          ; env.Now() of the last disconnect-screen read
        this._discSeen := false     ; disconnect screen seen, not yet handled
        this._discFake := false     ; that one came from Dev tools (FakeDisconnect)
        this._ghostTold := false    ; the ghost server webhook was sent for this ghost
        this._state := ""
        this._seen := false
        this._stuckHold := 0        ; a failed stuck reset: not again before this
        this._lastObs := 0
        this._lastLoops := 0
        this._lastStamp := 0
        this._afkAt := 0
        this._holdUntil := 0
        this._attempts := []        ; ms of each Run(link) call
        this._limitTold := false    ; the rejoin limit was reported (until a rejoin works)
        this._windowTimeoutTold := false
        this._pendingWindow := false
        this._stalePlayer := 0
        this._leaving := false      ; ReturnToIsland: close the healthy client too
        this._ghosting := false     ; rejoining out of a ghost server: close its client too
        this._unlock := false       ; App: the mouse stays locked (stacked game windows): rejoin
        this._leftSpot := false     ; the last Run respawned (stuck reset, rejoin): not at the fishing spot
    }

    ; The last Run left the player at spawn (a stuck reset or a rejoin): the
    ; App then runs the sell trip next (it walks to the fishing spot),
    ; instead of fishing failing to find its panel first.
    LeftSpot() => this._leftSpot

    ; App.Start: nothing from the last run carries over (2026-11-20 audit
    ; H3: a disconnect seen then, the rejoin limit or a hold kept the next
    ; run "Waiting to rejoin" and then closed a client already rejoined).
    Reset() {
        this._discSeen := false, this._discFake := false, this._discAt := ""
        this._unlock := false, this._ghostTold := false
        this._attempts := [], this._holdUntil := 0, this._limitTold := false
        this._windowTimeoutTold := false
        this._pendingWindow := false, this._stalePlayer := 0
        this._offlineAt := "", this._stuckHold := 0
        this._tabsBefore := ""
    }

    ; App, on a join seen live: a fresh client, so a disconnect screen seen
    ; before it is gone, along with any locked dialog in the old session.
    OnJoin() {
        if this._discSeen
            this._env.Log("recovery: Roblox joined a server: the disconnect seen before is over")
        this._discSeen := false, this._discFake := false, this._discAt := ""
        this._unlock := false
        this._offlineAt := ""        ; a join: the internet is back
    }

    ; App, after task after task was skipped because the mouse stayed locked
    ; (live 2026-11-15: a Memory Match board and Captain Flarg's dialog left
    ; open together; every task skipped for 35 min). Only a rejoin clears
    ; it. -> true when newly asked (false: already pending).
    RequestUnlock(why := "") {
        if this._unlock
            return false
        this._unlockWhy := why
        this._unlock := true
        return true
    }

    ; The unlock rejoin is pending: App lets this task run without the
    ; shift lock check (that check is what keeps failing).
    Unlocking() => this._unlock

    ; A rejoin is waiting and can be done: the disconnect screen was seen, a
    ; ghost server, or the locked mouse; recovery on with a usable link. No
    ; screen read (App asks while Roblox may not be in front). state: the
    ; App's (default: the one CanRun saw last).
    Rejoining(state := "") {
        env := this._env
        if IsObject(env.cfg) && !env.cfg.Get("recovery.enabled", 1)
            return false
        if !RecoveryTask.LinkOk(this._Link())
            return false
        return (this._pendingWindow || this._discSeen || this._unlock || this._Ghost(IsObject(state) ? state : this._state)) ? true : false
    }

    ; Dev tools: act as if the disconnect screen were up, so the next tick
    ; closes Roblox and rejoins (a real rejoin). -> false when it could not
    ; rejoin anyway (off, or no usable private server link).
    FakeDisconnect() {
        env := this._env
        if IsObject(env.cfg) && !env.cfg.Get("recovery.enabled", 1)
            return false
        if !RecoveryTask.LinkOk(this._Link())
            return false
        this._discSeen := true, this._discFake := true     ; no screen re-read before the close
        this._holdUntil := 0
        env.Log("recovery: TEST disconnect from Dev tools: closing Roblox and rejoining")
        return true
    }

    ; A LogWatch join kind ("private" | "other") -> "ghost" | "clear" | ""
    ; (no change). Off with Recovery.antiGhost=0, and while the player is in
    ; THE LIMBO. With Limbo on it applies too: the Portable Crack stays in
    ; the same server (no join in the Roblox log, live 2026-11-20), so a
    ; non-private join is a ghost server, never Limbo (audit H1: it was
    ; taken for Limbo and E was pressed on the island for good).
    static GhostDecision(kind, state, cfg) {
        if (kind = "private")
            return "clear"
        if (kind != "other")
            return ""
        if IsObject(cfg) && !cfg.Get("recovery.antiGhost", 1)
            return ""
        if (IsObject(state) && HasProp(state, "inLimbo") && state.inLimbo)
            return ""
        return "ghost"
    }

    _Ghost(state) => IsObject(state) && HasProp(state, "ghost") && state.ghost

    ; LimboTask: back to Sol's Island by rejoining. -> true when back.
    ReturnToIsland(ctx) {
        this._leaving := true
        try {
            return this._Rejoin(ctx) ? true : false
        } finally {
            this._leaving := false
        }
    }

    ; ---- config ----------------------------------------------------------

    _Cfg(key, default) {
        env := this._env
        v := IsObject(env.cfg) ? env.cfg.Get("recovery." key, default) : default
        return (IsInteger(v) && v > 0) ? Integer(v) : default
    }

    _Link() {
        env := this._env
        v := IsObject(env.cfg) ? env.cfg.Get("General.privateServer", "") : ""
        return RecoveryTask.FixLink(v)
    }

    ; Pure: is this link acceptable to hand to Run()?
    ; The Settings tab takes any text. A link copied without "https://" or
    ; "www." (or in <> from Discord) is completed; anything else stays as typed.
    static FixLink(link) {
        link := Trim(String(link), " `t`r`n<>")
        if RegExMatch(link, "i)^(?:https://)?(?:www\.)?roblox\.com/(.*)$", &m)
            return RecoveryTask.LinkPrefix m[1]
        return link
    }

    static LinkOk(link) {
        link := RecoveryTask.FixLink(link)
        return (StrLen(link) > StrLen(RecoveryTask.LinkPrefix)
            && SubStr(link, 1, StrLen(RecoveryTask.LinkPrefix)) = RecoveryTask.LinkPrefix
            && !RegExMatch(link, "[\s`"<>``\\|^]"))
    }

    ; Build a direct launch only from a recognised private-server URL. A
    ; share code is an invite token, not a legacy privateServerLinkCode.
    static DirectPrivateLink(link) {
        link := RecoveryTask.FixLink(link)
        if !RecoveryTask.LinkOk(link) || !RegExMatch(link, "i)^https://www\.roblox\.com/([^?#]+)\?([^#]+)", &url)
            return ""
        params := Map()
        params.CaseSense := "Off"
        for part in StrSplit(url[2], "&") {
            kv := StrSplit(part, "=", , 2)
            if (kv.Length != 2)
                continue
            if params.Has(kv[1])
                return ""                         ; ambiguous: keep the original web link
            params[kv[1]] := kv[2]
        }
        if (RTrim(url[1], "/") = "share" && params.Get("type", "") = "Server"
            && RegExMatch(params.Get("code", ""), "^[A-Za-z0-9_-]+$"))
            return "roblox://navigation/share_links?code=" params["code"] "&type=Server"
        if (RegExMatch(url[1], "i)^games/([1-9][0-9]*)(?:/[^/]*)?/?$", &game)
            && RegExMatch(params.Get("privateServerLinkCode", ""), "^[A-Za-z0-9_-]+$"))
            return "roblox://placeId=" game[1] "&linkCode=" params["privateServerLinkCode"]
        return ""
    }

    static _Launch(target) {
        ; Avoid opening Windows' app chooser on PCs without the desktop
        ; protocol registered. Recovery can keep waiting for the web launch.
        if (InStr(target, "roblox://") = 1 && RegRead("HKCR\roblox\shell\open\command", , "") = "")
            throw Error("Roblox protocol handler is not registered")
        Run(target)
    }

    ; any HTTP answer from roblox.com = online
    static Online() {
        try {
            w := ComObject("WinHttp.WinHttpRequest.5.1")
            w.SetTimeouts(3000, 3000, 3000, 3000)
            w.Open("HEAD", "https://www.roblox.com/", false)
            w.Send()
            return true
        } catch Any {
            return false
        }
    }

    ; ---- Scheduler contract ------------------------------------------------

    CanRun(state) {
        env := this._env
        if IsObject(env.cfg) && !env.cfg.Get("recovery.enabled", 1)
            return false
        this._state := state
        now := env.Now()
        this._Observe(state, now)
        if (this._pendingWindow || this._Disconnected())
            return now >= this._holdUntil
        ; a ghost server can only be left with a usable private server link:
        ; without one the task interrupted fishing every minute only to
        ; refuse (review). Told once.
        if this._Ghost(state) {
            if !RecoveryTask.LinkOk(this._Link()) {
                env.Problem("recovery:ghostnolink", "recovery: you are in a server your friends can't join, but there is no usable private server link (Settings) to rejoin with")
                return false
            }
            return now >= this._holdUntil
        }
        if this._unlock {
            if !RecoveryTask.LinkOk(this._Link()) {
                this._unlock := false
                env.Problem("recovery:unlocknolink", "recovery: the mouse stays locked by game windows, but there is no usable private server link (Settings) to rejoin with")
                return false
            }
            return now >= this._holdUntil
        }
        if (now >= this._holdUntil && now >= this._stuckHold && this._Stuck(state, now))
            return true
        return this._AfkDue(now)
    }

    Run(ctx) {
        env := this._env
        state := this._state
        now := env.Now()
        this._leftSpot := false
        if (this._pendingWindow || this._Disconnected()) {
            ok := this._Rejoin(ctx)
            if ok
                this._unlock := false               ; a fresh client: nothing left locked
            return ok ? 1 : 0
        }
        if this._Ghost(state) {
            msg := "ghost server: the game moved you to a server your friends can't join (a teleport, not your private server link): rejoining your private server"
            env.Log("recovery: " msg)
            if !this._ghostTold                 ; once per ghost, not per retry
                env.Report("errors", "Ghost server", msg, 0xF2A93B)
            this._ghostTold := true
            this._ghosting := true
            try {
                ok := this._Rejoin(ctx)
            } finally {
                this._ghosting := false
            }
            if ok
                state.ghost := false, this._ghostTold := false, this._unlock := false
            return ok ? 1 : 0
        }
        if this._unlock {
            msg := "the mouse stays locked (game windows that would not close): rejoining your private server to clear them"
            why := this.HasOwnProp("_unlockWhy") ? this._unlockWhy : ""
            if (why = RecoveryTask.JoinResetWhy)
                msg := why ": rejoining your private server again"
            else if (why != "")
                msg .= ". What failed: " why
            env.Log("recovery: " msg)
            env.Report("errors", "Mouse locked", msg, 0xF2A93B)
            try {
                ok := this._Rejoin(ctx)
            } finally {
                this._unlock := false      ; still locked after this: App asks again
            }
            return ok ? 1 : 0
        }
        if (IsObject(state) && now >= this._stuckHold && this._Stuck(state, now)) {
            msg := "no fishing progress for " this._Cfg("stuckMin", 10) " min: reset to spawn"
            env.Log("recovery: " msg)
            if !this._FocusOk()
                return 0
            if !Input.ResetToSpawn(ctx, env.io) {
                env.Log("recovery: stuck reset aborted")
                ; a reset that fails (shift lock stuck) took every turn from fishing
                if !(IsObject(ctx) && ctx.ShouldStop())
                    this._stuckHold := env.Now() + RecoveryTask.RetryMs
                return 0
            }
            env.Report("errors", "Recovery: stuck", msg)
            this._leftSpot := true
            state.progressAt := env.Now()
            this._afkAt := env.Now()
            return 1
        }
        if this._AfkDue(now) {
            this._afkAt := now
            Input.Key(RecoveryTask.AfkKey, 50, env.io)
            return 1
        }
        return 0
    }

    ; ---- detection -----------------------------------------------------------

    _Observe(state, now) {
        busy := HasProp(state, "busy") ? state.busy : ""
        loops := HasProp(state, "fishLoops") ? state.fishLoops : 0
        stamp := 0
        if HasProp(state, "lastRun") && (state.lastRun is Map) {
            for name, ms in state.lastRun {
                if (name != "recovery" && IsNumber(ms) && ms > stamp)
                    stamp := ms
            }
        }
        if !this._seen {
            this._seen := true
            this._afkAt := now
            state.progressAt := now
        } else if (now - this._lastObs > RecoveryTask.GapMs) {
            state.progressAt := now          ; paused / long task: restart clock
        } else if (HasProp(state, "takeover") && state.takeover) {
            state.progressAt := now          ; an Ado's Takeover song: no task may run (App)
        } else if (busy != "" && busy != "fishing" && busy != "recovery") {
            state.progressAt := now          ; another task is working
        } else if (loops != this._lastLoops || stamp != this._lastStamp) {
            state.progressAt := now
        } else if (!HasProp(state, "progressAt") || state.progressAt = 0) {
            state.progressAt := now
        }
        this._lastLoops := loops
        this._lastStamp := stamp
        this._lastObs := now
    }

    _Disconnected() {
        if !(this._hwndFn)()
            return true
        return this._DiscScreen()
    }

    ; Roblox's disconnect screen (read at most every DiscPollMs; a hit is
    ; kept until a rejoin handles it).
    _DiscScreen() {
        env := this._env
        if this._discSeen
            return true
        ; this runs from CanRun on the App's tick: a 1000x560 OCR there froze
        ; a walk mid-route with a key held (review). A route is not walked on
        ; a disconnect screen anyway. Nor mid-reel (Input.InReel): the same
        ; read paused a tester's reels ~1 s and the fish got away.
        if Input.Hot()
            return false
        now := env.Now()
        if (this._discAt !== "" && now - this._discAt < RecoveryTask.DiscPollMs)
            return false
        this._discAt := now
        b := RecoveryTask.DiscBox
        t := ""
        try t := (env.ocrFn)(b.x, b.y, b.w, b.h)
        if RegExMatch(t, RecoveryTask.DiscRe) {
            this._discSeen := true
            env.Log("recovery: Roblox shows a disconnect screen")
        }
        return this._discSeen
    }

    static ExitWaitSec := 10       ; after the window went: its process ends within this, else it is ended

    ; the real window / process calls _CloseRoblox makes (tests pass fakes;
    ; each is called as a method: the first parameter is this object)
    static _RealCloseApi() => {
        hwnd: (_) => Roblox.Hwnd(),
        pid: (_, h) => WinGetPID("ahk_id " h),
        winClose: (_, h) => WinClose("ahk_id " h),
        winWaitClose: (_, h, sec) => WinWaitClose("ahk_id " h, , sec),
        procWait: (_, pid, sec) => ProcessWaitClose(pid, sec),     ; 0 = ended, else the pid
        procClose: (_, x) => ProcessClose(x),
        procExist: (_, n) => ProcessExist(n),                      ; the first pid by that name, else 0
        sleep: (_, ms) => Sleep(ms)
    }

    static TrayWaitMs := 5000      ; after the old client ended: look this long at most for a tray client
    static TrayStepMs := 250
    static TrayQuietMs := 1000     ; none seen for this long: done
    static TrayEnded := 0          ; leftover clients the last _CloseRoblox ended (logged by _Rejoin)

    ; live 2026-11-27 14:11 and 04:42: while the old client exited, Roblox
    ; started a tray-only RobloxPlayerBeta itself; the link's launcher handed
    ; the join to it ("WebPlay NoReload with Tray only!") and it died 120 s
    ; after it started ("Roblox window gone", a second rejoin; every rejoin
    ; made with no client left survived). So every RobloxPlayerBeta still there
    ; or showing up is ended before the link opens (bounded).
    static _EndTrayClients(api) {
        quiet := 0, last := 0
        Loop RecoveryTask.TrayWaitMs // RecoveryTask.TrayStepMs {
            p := 0
            try p := api.procExist(Roblox.Exe)
            if p {
                quiet := 0
                if (p != last)
                    RecoveryTask.TrayEnded++, last := p
                try api.procClose(p)
            } else if ((quiet += RecoveryTask.TrayStepMs) >= RecoveryTask.TrayQuietMs)
                return
            try api.sleep(RecoveryTask.TrayStepMs)
        }
    }

    static _CloseRoblox(api := "", stalePid := 0) {
        RecoveryTask.TrayEnded := 0
        if !IsObject(api)
            api := RecoveryTask._RealCloseApi()
        h := api.hwnd()
        if stalePid {
            if (h || api.procExist(Roblox.Exe) != stalePid)
                return false
            api.procClose(stalePid)
            return !api.procWait(stalePid, RecoveryTask.ExitWaitSec)
        }
        if !h
            return true
        pid := 0
        try pid := api.pid(h)
        try api.winClose(h)
        if api.winWaitClose(h, 10) {
            ; the window gone is not the client gone: a relaunch while the
            ; old process still exited crashed the new client within 2 min
            ; (live 2026-11-24 23:23: the old one ran 8 s past its window,
            ; the new one crashed at 23:25:04; 5 of 8 such rejoins)
            if pid {
                left := 0
                try left := api.procWait(pid, RecoveryTask.ExitWaitSec)
                if left
                    try api.procClose(pid)
            }
            RecoveryTask._EndTrayClients(api)
            return true
        }
        ; the process that owns the window: Roblox runs two
        ; RobloxPlayerBeta.exe, and closing "the" one by name could hit the
        ; small helper and leave the game window up (live 2026-11-11 15:23:
        ; "the old Roblox window did not close")
        if pid
            try api.procClose(pid)
        if api.hwnd()
            try api.procClose("RobloxPlayerBeta.exe")
        return !api.hwnd()
    }

    _Stuck(state, now) {
        env := this._env
        if (IsObject(env.cfg) && (!env.cfg.Get("General.fishing", 1) || env.cfg.Get("Limbo.enabled", 0)))
            return false                    ; not fishing (or waiting in Limbo): idle is normal
        if !HasProp(state, "progressAt") || state.progressAt = 0
            return false
        return now - state.progressAt >= this._Cfg("stuckMin", 10) * 60000
    }

    _AfkDue(now) {
        if (IsObject(this._state) && HasProp(this._state, "busy")
            && this._state.busy != "" && this._state.busy != "recovery")
            return false
        if (now - this._afkAt < this._Cfg("afkMin", 15) * 60000)
            return false
        return (this._activeFn)() ? true : false
    }

    ; A window title whose page is on the Roblox site: one of its " - " parts
    ; is just "Roblox" ("Sol's RNG - Roblox - Brave"), not followed by a video
    ; or search site. A video or search that only names Roblox is the player's.
    static _RobloxPage(title) {
        t := RegExReplace(String(title), " and \d+ more pages?")
        parts := StrSplit(RegExReplace(t, " [\x{2013}\x{2014}] ", " - "), [" - "])
        for i, p in parts {
            if (Trim(p) !== "Roblox")
                continue
            next := i < parts.Length ? Trim(parts[i + 1]) : ""
            if !RegExMatch(next, "i)^(YouTube|Google Search|Search|Brave Search|Bing|Yahoo|Wikipedia)\b")
                return true
        }
        return false
    }

    ; Once in the game, close the browser tab the link opened (memory). Only a
    ; front tab of a Roblox page, in a window that has more Roblox tabs than
    ; before the link was opened (or, where tabs cannot be counted, a title
    ; that was not up then). -> true a browser was brought forward.
    _CloseJoinTab() {
        before := this._tabsBefore
        this._tabsBefore := ""
        if !IsObject(before)
            return false
        try for t in (this._tabsFn)() {
            if !RecoveryTask._RobloxPage(t.title)
                continue
            n := t.HasOwnProp("n") ? t.n : -1
            had := before.counts.Has(t.hwnd) ? before.counts[t.hwnd] : 0
            if ((n >= 0 && had >= 0) ? n <= had : before.titles.Has(t.title))
                continue
            this._env.Log((this._closeTabFn)(t.hwnd, t.title)
                ? "recovery: closed the browser tab used to join"
                : "recovery: could not close the browser tab used to join")
            return true
        }
        return false
    }

    static Browsers := ["chrome.exe", "msedge.exe", "firefox.exe", "brave.exe", "opera.exe", "vivaldi.exe"]

    static _BrowserTabs() {
        tabs := []
        for exe in RecoveryTask.Browsers
            for hwnd in WinGetList("ahk_exe " exe)
                try tabs.Push({hwnd: hwnd, title: WinGetTitle(hwnd), n: RecoveryTask._RobloxTabs(hwnd)})
        return tabs
    }

    ; How many of the window's tabs name Roblox (UI Automation), -1 unknown.
    ; vtable: IUIAutomation 6 ElementFromHandle, 23 CreatePropertyCondition;
    ; element 6 FindAll, 23 get_CurrentName; array 3 Length, 4 GetElement.
    static _RobloxTabs(hwnd) {
        try {
            uia := ComObject("{ff48dba4-60ef-4201-aa87-54103eef594e}", "{30cbe57d-d9d0-452a-ab13-7ac5ac4825ee}")
            ComCall(6, uia, "ptr", hwnd, "ptr*", &el := 0)
            root := ComValue(13, el)
            v := Buffer(24, 0)                  ; VARIANT VT_I4 50019 = TabItem
            NumPut("ushort", 3, v), NumPut("int", 50019, v, 8)
            ComCall(23, uia, "int", 30003, "ptr", v, "ptr*", &pc := 0)
            cond := ComValue(13, pc)
            ComCall(6, root, "int", 4, "ptr", cond, "ptr*", &pa := 0)
            arr := ComValue(13, pa)
            ComCall(3, arr, "int*", &len := 0)
            if !len
                return -1                       ; no tab strip to read
            n := 0
            Loop len {
                ComCall(4, arr, "int", A_Index - 1, "ptr*", &pe := 0)
                item := ComValue(13, pe)
                ComCall(23, item, "ptr*", &bs := 0)
                n += InStr(StrGet(bs, "UTF-16"), "Roblox") ? 1 : 0
                DllCall("oleaut32\SysFreeString", "ptr", bs)
            }
            return n
        }
        return -1
    }

    ; Ctrl+W, only with that window in front and still on that tab. Live
    ; 2026-12-28: sent right as a minimized Brave came up, the key did nothing;
    ; so it settles first, and true means the tab is really gone.
    static _CloseTab(hwnd, title) {
        WinActivate(hwnd)
        if !WinWaitActive(hwnd, , 2)
            return false
        Sleep(700)
        if (!WinActive(hwnd) || WinGetTitle(hwnd) != title)
            return false
        n := RecoveryTask._RobloxTabs(hwnd)
        Send("^w")
        Sleep(800)
        if !WinExist(hwnd)
            return true                     ; it was the window's only tab
        after := RecoveryTask._RobloxTabs(hwnd)
        return (n >= 0 && after >= 0) ? after < n : WinGetTitle(hwnd) != title
    }

    ; Roblox must own the keyboard before any key/click. -> false (hold, once-
    ; per-key errors webhook) when it does not.
    _FocusOk() {
        env := this._env
        ok := false
        try ok := (this._focusFn)() ? true : false
        if !ok {
            this._holdUntil := env.Now() + RecoveryTask.RetryMs
            env.Problem("recovery:focus", "recovery: could not focus the Roblox window: no keys sent")
        }
        return ok
    }

    ; A Roblox launcher / installer is running (the update is downloading).
    _Updating() {
        for name in RecoveryTask.Launchers {
            running := false
            try running := (this._procsFn)(name) ? true : false
            if running
                return true
        }
        return false
    }

    ; ---- rejoin ---------------------------------------------------------------

    ; -> true when the window is back and the game was reset to spawn.
    TestLaunch(ctx) {
        if ((this._hwndFn)() || (this._procsFn)(Roblox.Exe) || this._Updating()) {
            this._env.Log("Close Roblox before testing a fresh launch.")
            return false
        }
        return this._Rejoin(ctx, true)
    }

    _Rejoin(ctx, test := false) {
        env := this._env
        if this._pendingWindow {
            if (this._hwndFn)()
                return this._FinishJoin(ctx, test)
            this._pendingWindow := false
        }
        link := this._Link()
        if (link = "") {
            this._holdUntil := env.Now() + RecoveryTask.RetryMs
            env.Problem("recovery:nolink", "recovery: no private server link set (General.privateServer): cannot rejoin")
            return false
        }
        if !RecoveryTask.LinkOk(link) {
            this._holdUntil := env.Now() + RecoveryTask.RetryMs
            env.Problem("recovery:badlink", "recovery: private server link refused (not an https roblox.com link): cannot rejoin")
            return false
        }

        now := env.Now()
        winMs := this._Cfg("rejoinWindowMin", 10) * 60000
        fresh := []
        for t in this._attempts {
            if (now - t < winMs)
                fresh.Push(t)
        }
        this._attempts := fresh
        ; overnight review: this used to ctx.Pause(), and nothing resumed the
        ; macro until F2 (a 10 min outage at 3 AM = no recovery all night).
        ; Now it is held until the oldest attempt leaves the window, then
        ; tries again; reported once until a rejoin works.
        if (fresh.Length >= this._Cfg("maxRejoins", 3)) {
            this._holdUntil := fresh[1] + winMs
            if !this._limitTold {
                this._limitTold := true
                msg := "rejoin limit reached (" fresh.Length " in " (winMs // 60000) " min): trying again when the oldest attempt is "
                    . (winMs // 60000) " min old"
                env.Log("recovery: " msg)
                env.Report("errors", "Recovery on hold", msg)
            }
            return false
        }

        ; a disconnect seen a while ago (the rejoin waited for its limit or a
        ; hold): read the screen again before closing a client that may be
        ; healthy now (audit H3)
        if (this._discSeen && !this._discFake && !this._leaving && !this._ghosting && !this._unlock && (this._hwndFn)()) {
            b := RecoveryTask.DiscBox, t := ""
            try t := (env.ocrFn)(b.x, b.y, b.w, b.h)
            if !RegExMatch(t, RecoveryTask.DiscRe) {
                this._discSeen := false
                env.Log("recovery: the disconnect screen is gone: the client is kept, no rejoin")
                return false
            }
        }
        ; already told to stop (F3 / F2): a healthy client is not closed
        ; with nothing launched after it (bug hunt 2026-11-27 review)
        if (IsObject(ctx) && ctx.ShouldStop())
            return false
        ; offline: each launch opens a browser tab that cannot load (a tester,
        ; 2026-12-23: 76 tabs in a 4 h outage). Wait for the internet.
        if !(this._netFn)() {
            if (this._offlineAt = "") {
                this._offlineAt := now
                env.Log("recovery: no internet - waiting for it before the rejoin")
            }
            if (now - this._offlineAt < RecoveryTask.OfflineMaxMs) {
                this._holdUntil := now + RecoveryTask.OfflineRetryMs
                return false
            }
        }
        this._offlineAt := ""
        if (this._stalePlayer && !(this._hwndFn)() && !this._Updating()
            && (this._procsFn)(Roblox.Exe) = this._stalePlayer) {
            env.Log("recovery: clearing the windowless player left by the previous timeout")
            cleared := false
            try cleared := (this._closeStaleFn)(this._stalePlayer)
            if (this._hwndFn)() {
                this._pendingWindow := true
                return this._FinishJoin(ctx, test)
            }
            if (!cleared && (this._procsFn)(Roblox.Exe) = this._stalePlayer) {
                this._holdUntil := env.Now() + RecoveryTask.RetryMs
                env.Log("recovery: the windowless player is still running; waiting before retrying")
                return false
            }
        }
        this._stalePlayer := 0
        this._attempts.Push(now)
        RecoveryTask.TrayEnded := 0
        if ((this._discSeen || this._leaving || this._ghosting || this._unlock) && (this._hwndFn)()) {
            env.Log(this._leaving ? "recovery: closing Roblox to leave Limbo"
                : this._ghosting ? "recovery: closing the ghost server's Roblox client"
                : this._unlock ? "recovery: closing the locked Roblox client"
                : "recovery: closing the disconnected Roblox client")
            try (this._closeFn)()
            deadline := env.Now() + RecoveryTask.CloseWaitMs
            while (this._hwndFn)() {
                if (env.Now() >= deadline) {
                    this._holdUntil := env.Now() + RecoveryTask.RetryMs
                    env.Log("recovery: the old Roblox window did not close")
                    env.Report("errors", "Recovery failed", "the disconnected Roblox window did not close")
                    return false
                }
                if !env.Wait(500, ctx) {
                    this._attempts.Pop()           ; nothing launched
                    return false
                }
            }
        }
        ; bug hunt 2026-11-27: a stop while the old client closed (F3 / F2,
        ; or the App's halt when a Limbo leave's window went) was not seen:
        ; the link opened anyway, and after the halt recovery opened it a
        ; second time. Stopped: no launch, the disconnect stays pending. A
        ; Limbo leave with auto-rejoin off still opens it: the App pauses for
        ; the missing window then, and nothing else would reopen the game.
        if RecoveryTask.TrayEnded
            env.Log("recovery: ended " RecoveryTask.TrayEnded " leftover Roblox process" (RecoveryTask.TrayEnded = 1 ? "" : "es") " before the rejoin")
        off := IsObject(env.cfg) && !env.cfg.Get("recovery.enabled", 1)
        if (IsObject(ctx) && ctx.ShouldStop() && !(this._leaving && off)) {
            this._attempts.Pop()                   ; nothing launched
            return false
        }
        this._discSeen := false, this._discFake := false
        env.Log("recovery: rejoining private server")
        ; the new client's first "Equipped" line is the aura you wear, not a
        ; roll (2026-10-31: a Medal clip after every rejoin): quiet from the
        ; launch through the window wait, and again once it is in
        Auras.Quiet(RecoveryTask.WindowWaitMs + this._Cfg("loadSec", 20) * 1000 + Auras.JoinQuietMs)
        ; kept over failed attempts: their tabs are ours too
        if !IsObject(this._tabsBefore) {
            this._tabsBefore := {titles: Map(), counts: Map()}
            try for t in (this._tabsFn)() {
                this._tabsBefore.titles[t.title] := true
                this._tabsBefore.counts[t.hwnd] := t.HasOwnProp("n") ? t.n : -1
            }
        }
        try {
            (this._runFn)(link)
        } catch Any {
            ; AHK's error text contains the link: report generically only.
            this._holdUntil := env.Now() + RecoveryTask.RetryMs
            env.Log("recovery: could not open the link")
            env.Report("errors", "Recovery failed", "could not open the private server link")
            return false
        }

        lastTick := env.Now()
        deadline := lastTick + Lag.Ms(RecoveryTask.WindowWaitMs)      ; laggy PC mode: longer
        handoffAt := lastTick + Lag.Ms(RecoveryTask.BrowserHandoffMs)
        direct := RecoveryTask.DirectPrivateLink(link)
        sawPlayer := false
        updMs := 0
        updTold := false
        while !(this._hwndFn)() {
            tick := env.Now()
            player := (this._procsFn)(Roblox.Exe)
            sawPlayer := sawPlayer || player
            updating := this._Updating()
            if (updMs < RecoveryTask.UpdateMaxMs && updating) {
                if !updTold {
                    updTold := true
                    env.Log("recovery: Roblox is updating - waiting for it to finish")
                    Auras.Quiet(RecoveryTask.UpdateMaxMs)
                }
                updMs += tick - lastTick
                deadline += tick - lastTick      ; update time is not a failed wait
            }
            lastTick := tick
            if (tick >= deadline) {
                this._holdUntil := env.Now() + RecoveryTask.RetryMs
                if !updating
                    this._stalePlayer := player
                reason := updating ? "the Roblox launcher was still running"
                    : sawPlayer ? "the Roblox player started but never showed a detectable window"
                    : "the Roblox player never started; check that the private server link opens Roblox on this PC"
                msg := "Roblox window did not appear within " (Lag.Ms(RecoveryTask.WindowWaitMs) // 1000) " s of launch time: " reason
                env.Log("recovery: " msg)
                if !this._windowTimeoutTold {
                    this._windowTimeoutTold := true
                    env.Report("errors", "Recovery failed", msg)
                }
                return false
            }
            ; Dec 28: repeated browser launches ran out the full wait with
            ; no window. Give Windows one direct handoff within the same
            ; attempt, only when neither the launcher nor the player is up.
            if (direct != "" && tick >= handoffAt && !player && !updating) {
                if (IsObject(ctx) && ctx.ShouldStop())
                    return false
                if (this._hwndFn)()
                    break
                env.Log("recovery: no Roblox client yet after opening the link; trying the Roblox app directly")
                try (this._runFn)(direct)
                catch Any
                    env.Log("recovery: Windows could not open the Roblox app directly")
                direct := ""
            }
            if !env.Wait(1000, ctx)
                return false
        }
        this._pendingWindow := true
        env.Log("recovery: Roblox window opened")
        return this._FinishJoin(ctx, test)
    }

    _ReadGameHud() {
        h := (this._hwndFn)()
        if (!h || !WinActive("ahk_id " h))
            return false
        Screen.Refresh(h)
        return Screen.WithMode(Screen.IsFourThree() ? "H" : "S", () =>
            RegExMatch((this._env.ocrFn)(1160, 1290, 240, 70, 2), "i)\broll\b") > 0)
    }

    _FinishJoin(ctx, test) {
        env := this._env
        if (!test && !this._Fullscreen(ctx))
            return false
        if (IsObject(this._state) && HasProp(this._state, "inLimbo"))
            this._state.inLimbo := false        ; a fresh join starts on Sol's Island
        ; the title screen after every join (live 2026-11-09): every reset
        ; failed on it, the rejoins ran to their limit, then every task failed.
        ; It is looked for from the moment the window is up (live 2026-11-12:
        ; it showed during the blind loadSec wait, or after it when checked
        ; once, and Play was never clicked): Play as soon as it reads, else
        ; loadSec + TitleWaitMs at most.
        waited := 0, limit := this._Cfg("loadSec", 20) * 1000 + RecoveryTask.TitleWaitMs
        if !this._FocusOk()
            return false
        focused := {ShouldStop: (*) => (IsObject(ctx) && ctx.ShouldStop()) || !(this._activeFn)()}
        while (waited < limit && !Input.TitleUp(env.io, env.ocrFn) && !(this._readyFn)()) {
            if !env.Wait(RecoveryTask.TitlePollMs, ctx)
                return false
            waited += RecoveryTask.TitlePollMs
        }
        if (waited >= limit)
            env.Log("recovery: no title screen " (limit // 1000) " s after the window opened; going on")
        if !this._FocusOk()
            return false
        p := Input.ClickPlay(focused, env.io, env.ocrFn)
        if (p < 0)
            return false
        if (p = 1)
            env.Log("recovery: title screen: clicked Play")
        else if (p = 2) {
            this._holdUntil := env.Now() + RecoveryTask.RetryMs
            env.Log("recovery: the title screen is still up; waiting before retrying Play")
            return false
        }
        waited := 0
        while !(this._readyFn)() {
            if (waited >= this._Cfg("loadSec", 20) * 1000) {
                this._holdUntil := env.Now() + RecoveryTask.RetryMs
                env.Log("recovery: Roblox opened but the game HUD did not read; waiting for the game")
                return false
            }
            if !env.Wait(RecoveryTask.TitlePollMs, ctx)
                return false
            waited += RecoveryTask.TitlePollMs
        }
        if focused.ShouldStop()
            return false
        if this._CloseJoinTab() {
            ; the browser had the front for the key: back to the game
            if (!this._FocusOk() || !env.Wait(500, ctx))
                return false
        }
        if test {
            env.Log("recovery: game HUD verified; launch test passed")
            this._pendingWindow := false
            return true
        }
        if !Input.ResetToSpawn(focused, env.io) {
            this._holdUntil := env.Now() + RecoveryTask.RetryMs
            if !(IsObject(ctx) && ctx.ShouldStop())
                env.Log("recovery: reset to spawn after the rejoin failed (" Input.LastResetError ")")
            if (!(IsObject(ctx) && ctx.ShouldStop()) && ++this._joinResets >= RecoveryTask.MaxJoinResets) {
                this._joinResets := 0
                this._pendingWindow := false
                this.RequestUnlock(RecoveryTask.JoinResetWhy)
            }
            return false
        }
        this._pendingWindow := false
        this._joinResets := 0
        this._leftSpot := true
        if IsObject(this._state)
            this._state.progressAt := env.Now()
        this._afkAt := env.Now()
        this._limitTold := false
        this._windowTimeoutTold := false
        ; joined through the private server link: no ghost server, whatever
        ; started the rejoin (live 2026-11-23 15:37: Start with Roblox closed
        ; and the last log's public join; the no-window rejoin kept
        ; state.ghost and the next tick closed the fresh private client)
        if (IsObject(this._state) && HasProp(this._state, "ghost"))
            this._state.ghost := false
        this._ghostTold := false
        Auras.Quiet(Auras.JoinQuietMs)
        env.Log("recovery: rejoined")
        if (IsObject(this._state) && HasMethod(this._state, "Bump"))
            this._state.Bump("rejoins")         ; Stats / daily summary
        if !this._leaving
            env.Report("errors", "Recovery: rejoined", "Roblox window is back, reset to spawn", 0xF2A93B)
        return true
    }

    ; A tester (2026-12-14): Roblox came back from a rejoin as a window,
    ; General.windowed was off, and the App paused for fullscreen while
    ; nobody was home. With windowed off and the new window not usable,
    ; Roblox is focused and gets ONE F11 (Roblox's own fullscreen toggle: a
    ; second would leave fullscreen again), then FullscreenWaitMs.
    ; -> false only when stopped
    static FullscreenWaitMs := 2000
    _Fullscreen(ctx) {
        env := this._env
        if (this._Cfg2("General.windowed", 0) || (this._clientFn)() != "notfs")
            return true
        if !env.Wait(RecoveryTask.FullscreenWaitMs, ctx)
            return false
        if !(this._focusFn)() {
            env.Log("recovery: Roblox came back as a window and could not be focused for fullscreen")
            return true
        }
        Input.Key("F11", Input.TapHoldMs, env.io)
        if !env.Wait(RecoveryTask.FullscreenWaitMs, ctx)
            return false
        env.Log((this._clientFn)() = "notfs" ? "recovery: Roblox came back as a window: F11 pressed, still not fullscreen"
            : "recovery: Roblox came back as a window: fullscreen again (F11)")
        return true
    }

    _Cfg2(path, default) {
        v := default
        try v := this._env.cfg.Get(path, default)
        return v
    }
}
