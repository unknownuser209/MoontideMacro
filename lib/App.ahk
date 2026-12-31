#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\Brand.ahk
#Include %A_LineFile%\..\Config.ahk
#Include %A_LineFile%\..\Scheduler.ahk
#Include %A_LineFile%\..\LogWatch.ahk
#Include %A_LineFile%\..\Webhook.ahk
#Include %A_LineFile%\..\Screenshot.ahk
#Include %A_LineFile%\..\Roblox.ahk
#Include %A_LineFile%\..\Input.ahk
#Include %A_LineFile%\..\Calibrate.ahk
#Include %A_LineFile%\..\PotionSafety.ahk
#Include %A_LineFile%\..\BiomeEvents.ahk
#Include %A_LineFile%\..\Clip.ahk
#Include %A_LineFile%\..\ChatWatch.ahk
#Include %A_LineFile%\..\RouteRecorder.ahk
#Include %A_LineFile%\..\tasks\Fishing.ahk
#Include %A_LineFile%\..\tasks\Sell.ahk
#Include %A_LineFile%\..\tasks\Craft.ahk
#Include %A_LineFile%\..\tasks\Quests.ahk
#Include %A_LineFile%\..\tasks\DailyQuests.ahk
#Include %A_LineFile%\..\tasks\BiomeItems.ahk
#Include %A_LineFile%\..\tasks\InvFind.ahk
#Include %A_LineFile%\..\tasks\Obby.ahk
#Include %A_LineFile%\..\Plugins.ahk
#Include %A_LineFile%\..\tasks\MemoryMatch.ahk
#Include %A_LineFile%\..\tasks\Limbo.ahk
#Include %A_LineFile%\..\tasks\Merchant.ahk
#Include %A_LineFile%\..\tasks\Recovery.ahk
#Include %A_LineFile%\..\tasks\Potions.ahk
#Include %A_LineFile%\..\Updater.ahk
#Include %A_LineFile%\..\ScreenDim.ahk
#Include %A_LineFile%\..\Stats.ahk
#Include %A_LineFile%\..\Schedule.ahk
#Include %A_LineFile%\..\DailySummary.ahk
#Include %A_LineFile%\..\SetupCheck.ahk
#Include %A_LineFile%\..\CalTest.ahk
#Include %A_LineFile%\..\LogBundle.ahk
#Include %A_LineFile%\..\ui\Dashboard.ahk
#Include %A_LineFile%\..\ui\Overlay.ahk
#Include %A_LineFile%\..\ui\Wizard.ahk
#Include %A_LineFile%\..\FixIt.ahk
#Include %A_LineFile%\..\ui\FixCard.ahk
#Include %A_LineFile%\..\ui\WhatsNew.ahk
; ---------------------------------------------------------------------------
; App: wires every module into the running macro (Task 14b). Vesper.ahk only
; calls App.Main(A_ScriptDir, A_Args).
;
;   app := App(deps)     deps Map; only cfg is required. Every other key is a
;                        test seam (default = the real module):
;     cfg, root (repo dir, absolute), now () -> ms, state (SchedState),
;     ctx (SchedCtx), roblox (Hwnd/ClientOk/Focus), clip (Clip),
;     input (Input: ReleaseAll), calibrate (Calibrate), wh (Webhook),
;     logWatch (LogWatch), biomeEvents, chatWatch ("" = none),
;     tasks (Map name -> task; when given, ONLY these are used),
;     safetyFactory () -> PotionSafety, potionsFactory (safety) -> PotionsTask,
;     ui (Array of objects with Log/SetStatus; default built by Boot),
;     launch (fn) -> runs fn in a new thread (default SetTimer(fn, -1)),
;     timer (fn, ms) (default SetTimer; ms 0 = off), shotFn / soundFn
;     (passed to BiomeEvents).
;   START ANNOUNCEMENT: each Start sends ONE embed (title Emoji.Moon + Brand.Name, "## Macro started" + fields) to every
;   ENABLED webhook (Webhook.Broadcast: event boxes ignored, never a mention
;   or @everyone) listing what will run (App.StartFields) and the Discord
;   invite. It replaces the old `startstop` start message (no duplicates);
;   the stop message is unchanged.
;   app.OnTestWebhook(i)  Dashboard Webhooks "Test": one message to saved
;                        webhook i only; returns scrubbed status text.
;   app.Boot(mode)       Screenshot.Cleanup, UI, Calibrate.Use(<root>\data\
;                        calibration.json, cfg), Clip.Setup, OnExit hook.
;                        mode "normal" shows the windows; "hidden" /
;                        "offscreen" are for tools\app_smoke.ahk only.
;   app.InstallHotkeys() F1 start, F2 pause/resume, F3 stop ([Hotkeys] keys,
;                        F1-F24 only, else the defaults).
;
; THREADS AND TIMERS
;   One repeating timer: Tick every 250 ms, only between Start and the end
;   of Stop. Each Start after the first makes a fresh LogWatch (silent
;   backfill), so a restart never alerts on biome lines from before. LogWatch is polled inside Tick at most once per second. A task
;   is started with a one-shot SetTimer(fn, -1) so it runs in its own thread
;   and blocks there (tasks Sleep in small steps); the 250 ms tick keeps
;   interrupting it, so Flush, LogWatch, Recovery.CanRun (stuck clock needs
;   gaps < 2 min) and the preempt check keep running during long tasks.
;   Re-entrancy: _running is set at launch and cleared in the task's
;   finally; while it is set no task is started. PollLogs has its own guard
;   (the PotionsTask poll callback and the tick can both call it).
;
; PER TASK  (thread started by _Launch)
;   ctx.ClearPreempt -> state.busy := name -> task.Run(ctx) -> finally:
;   busy := "", Scheduler.MarkRun, _running := "", deferred potion rebuild.
;   A throw is logged + `errors` webhook, then no task starts for
;   ErrorHoldMs (no hot loop on a broken task).
; PREEMPT: while a task runs, each tick asks Scheduler.Next; a runnable task
;   with a lower priority number -> ctx.RequestPreempt() (the task returns at
;   its next checkpoint).
; WINDOW (spec 7): Start / Resume with Roblox missing or not fullscreen
;   (any resolution; windowed / minimized are not supported) -> paused with
;   that status (F2 resumes after a re-check). A fullscreen size other than
;   the verified 2560x1440 runs, with a status note and a "Display:" log line.
;   During any task except recovery (checked every tick): not fullscreen
;   -> pause; window gone -> preempt for recovery (recovery off -> pause
;   "Roblox not found"); Roblox not the active window (alt-tab) -> pause
;   "Roblox lost focus". Every pause also releases held keys.
;   Between tasks: window missing -> only RecoveryTask may run (rejoin).
;   Window ok -> Roblox.Focus FIRST (merchant, quests and potions do not
;   focus it themselves; focus fails -> wait), then re-check started / not
;   stopped / not paused (hotkeys can fire during WinWaitActive), ChatWatch,
;   re-check, and only then pick + launch. _Launch also swaps a replaced
;   PotionsTask for the current one (rebuild race).
; LOG EVENTS: biome/aura -> BiomeEvents.Handle (it ignores non-live except
;   for state); merchant + live -> MerchantTask.OnLogEvent.
; CHAT: ChatWatch.Check (it moves the mouse) only between tasks, running,
;   not paused, window ok, merchant.enabled, NOT during a rare biome. It
;   throttles itself to merchant.chatPollSec. onFound -> MerchantTask.Notify.
;   A chat a task hid (ChatGuard: below 1440p it lies over clicks) is shown
;   again after the task (_Tidy) and before each chat read.
;   Fishing runs until a sell, so while it runs the tick sets state.chatDue
;   every merchant.chatPollSec (chat watching on, chat_rect calibrated, no
;   rare biome); FishingTask returns after its current catch, the chat is
;   read between tasks and fishing starts again.
; TICK GUARD: the whole Tick body runs in try/catch; an error is logged
;   (scrubbed) + `errors` webhook (once per distinct text until the next
;   Resume) and the macro is PAUSED (keys released): a broken CanRun can
;   never leave a task sending input with a dead scheduler.
; TEST EVENTS (Dashboard > Tools, dev only): FakeEvent("biome" | "merchant")
;   routes a synthetic LIVE event (fake GLITCHED biome / Mari arrival, ts
;   "TEST-...") through RouteEvent. REFUSED unless General.dryRun = 1, the
;   macro is started and no real rare biome is active. Webhooks sent while
;   routing it get "[TEST] " in the title. PotionsTask never clicks Use for
;   a TEST- event outside dry run. After the fake biome's potion pass, the
;   previous biome is restored with a silent (non-live) event.
; ROUTES: OnRecordRoute(name) (Dashboard > Tools) stops the macro, respawns
;   the player with the SAME Input.ResetToSpawn playback uses (same spot,
;   camera re-aimed), then runs RouteRecorder (watches keys only) and reloads
;   cfg routes. Without Roblox open/fullscreen/focused it records without the
;   respawn (logged). dep "recordRespawn" (ctx) -> bool.
;   OnTestRoute(name) (Tools "Test") stops the macro, needs Roblox open,
;   fullscreen and focused, then respawns, walks the route and presses its
;   interaction key (E / F) so the user sees whether the board / cauldron
;   opens. F3 or Roblox losing focus stops it. dep "walkRoute"
;   (steps, key, ctx) -> "" ok | reason.
; POTIONS: ONE PotionSafety (absolute PotionsTask.DefaultUsagePath()).
;   "potionsChanged" rebuilds PotionSafety + PotionsTask unless the potion
;   task is running (then preempt it and rebuild after it ends). A waiting event (a quest
;   or a paused one too) goes to the new task as it was, with the inventory
;   left open by an interrupted run (it re-checks everything). A failed
;   build leaves NO potion task (BiomeEvents logs "could not queue").
;   Rebuild only when the serialized potions.json + biomes.json changed;
;   the new PotionSafety gets TransferRunCountsFrom(old) so per-run counts,
;   open events and a halt survive (per-biome / per-day are in the file).
; STOP (F3 / buttons): ctx.Stop (potion use stops before its next click),
;   Clip.CancelAll, Input.ReleaseAll, `startstop` webhook (F2 pause also
;   releases keys and cancels clips); the tick runs on
;   until the task thread ended, then Webhook.Drain and the timer stops.
; EXIT: OnExit(cb) ADDS a callback (verified: callbacks run in registration
;   order while each returns 0), so Input's own ReleaseAll hook stays. Ours
;   sends the stop webhook if running, CancelAll, ReleaseAll, Drain,
;   Screenshot.Cleanup and returns 0.
; ---------------------------------------------------------------------------

class AppPotionsProxy {
    ; BiomeEvents holds this; the real PotionsTask can be rebuilt behind it.
    __New(app) {
        this._app := app
        this.last := ""
    }
    Queue(biome, ts) {
        this.last := {biome: String(biome), ts: String(ts)}
        p := this._app.potions
        if !IsObject(p)
            throw Error("potion task not available")
        return p.Queue(biome, ts)
    }
}

; Webhook wrapper: adds "[TEST] " to titles while App routes a fake test
; event; everything else is passed through unchanged.
class AppTagWh {
    __New(app, inner) {
        this._app := app
        this._inner := inner
    }
    Send(ev, title, desc, color := 0, opts := "") {
        if this._app._testTag {
            title := "[TEST] " title
            ; fake events never mention anyone and never ping @everyone
            opts := {screenshot: Webhook._Opt(opts, "screenshot", ""), fields: Webhook._Opt(opts, "fields", "")}
        }
        return this._inner.Send(ev, title, desc, color, opts)
    }
    __Call(name, params) => this._inner.%name%(params*)
}

class App {
    static TickMs := 250
    static LogPollMs := 1000
    static ErrorHoldMs := 5000
    static SkipHoldMaxMs := 120000   ; longest wait after repeated shift lock skips
    static SkipRejoinAt := 3         ; that many skips in a row: rejoin (RecoveryTask.RequestUnlock)
    ; tasks that leave you away from the fishing spot: the sell trip (back
    ; to the spot through the Fisher) runs next when fishing is on
    static MovesAway := Map("quests", 1, "obby", 1, "merchant", 1, "memorymatch", 1)
    static DrainMs := 5000
    static Order := ["potions", "recovery", "merchant", "craft", "autocal", "biomeitems", "quests", "obby", "memorymatch", "dailyquests", "sell", "limbo", "fishing"]
    static KeyNames := ["start", "pause", "stop"]
    static KeyDefaults := Map("start", "F1", "pause", "F2", "stop", "F3")
    static Msg := Map(
        "missing", ["Roblox not found", "Roblox not found. Open Roblox fullscreen, then press F2."],
        "notfs", ["Roblox window not usable", "The Roblox window can't be used (minimized, too small or partly off the screen). Restore it or make it fullscreen (F11), then press F2."],
        "unfocused", ["Roblox lost focus", "Roblox is not the active window (alt-tab?). Input stopped. Click into Roblox, then press F2."],
        "notprivate", ["Not in your private server", "You are not in your private server and recovery is off, so the macro does not rejoin it. Join your private server, then press F2."])

    ; Absolute repo dir (lib\App.ahk -> repo).
    static DefaultRoot() => RegExReplace(A_LineFile, "\\lib\\[^\\]+$")

    static _Dep(d, k, def := "") => d.Has(k) ? d[k] : def

    ; The built-in plugins (lib\plugins\), always loaded: [class name, manifest].
    ; None now: the Halloween "Orb & boss hunting" one was removed 2026-11-28
    ; (the event is over); kept for a future built-in plugin.
    static BuiltinPlugins() => []

    __New(deps) {
        d := (deps is Map) ? deps : Map()
        if !d.Has("cfg")
            throw ValueError("App: cfg is required")
        this.cfg := d["cfg"]
        ; Windowed: Yes / No (Help > Calibrate): a window is used only with Yes
        try Roblox.AllowWindowed := (this.cfg.Get("General.windowed", 0) = 1)
        try Calibrate.ScaleOverride := Calibrate.ScaleFromText(this.cfg.Get("General.displayScale", 0))   ; Scale: Auto / picked
        this.root := App._Dep(d, "root", App.DefaultRoot())
        try ChatGuard.FlagPath := this.root "\logs\chat_hidden.flag"
        this.nowFn := App._Dep(d, "now", () => A_TickCount)
        this._frontFn := App._Dep(d, "front", "")     ; () -> exe in front (focus pause note); "" = the real one
        this._refocusAt := []                        ; _Refocus times (ms)
        ; _PauseWatch: ms since the last keyboard / mouse use (the real one
        ; only with the real Roblox: a test rig never looks away) and "a
        ; fullscreen app or the lock screen is up" (never refocused then)
        this._idleMsFn := App._Dep(d, "idleMs", (App._Dep(d, "roblox", Roblox) == Roblox) ? (() => A_TimeIdlePhysical) : (() => 0))
        this._userBusyFn := App._Dep(d, "userBusy", () => App.UserBusy())
        this._f11Fn := App._Dep(d, "f11", () => Send("{F11}"))
        this._awayAt := []                           ; _AwayRefocus tries (ms)
        this._stall := {key: "", since: "", at: 0, told: false, failTold: false}
        this._handPause := false                     ; paused by F2 / a button / Discord
        this.fixit := FixIt()                        ; fix-it cards (idea 10): rules over the log
        this._fixOn := false                         ; cards only in the real app (Boot), never in tests
        this._fixCard := ""
        real := App._Dep(d, "roblox", Roblox) == Roblox
        this._awakeFn := App._Dep(d, "keepAwake", real ? ((on) => App.KeepAwake(on)) : ((on) => 0))
        this._lidFn := App._Dep(d, "lid", real ? (() => SetupCheck.Lid()) : (() => {has: 0, ac: ""}))
        this._hiResOn := App._Dep(d, "hiRes", true)  ; Start / Stop hold the 1 ms timer (tests: off)
        ; v1.6 services (Boot "normal" makes the real ones; tests may pass them)
        this.daily := App._Dep(d, "daily", "")       ; DailyStats: today / this run / 30 days
        this.sched := App._Dep(d, "schedule", "")    ; RunSchedule
        this._wizard := ""
        this._wizLang := ""          ; a language picked in the setup wizard (restart on close)
        this._whatsNew := ""
        this._stopSerial := 0                      ; a Stop cancels a Start that's waiting on Roblox
        this._svc := Map("sched", 0, "sum", 0, "save", 0, "stats", 0, "hist", 0, "shots", -3600000)
        this._svcErr := Map()
        this.state := App._Dep(d, "state", "")
        if !IsObject(this.state)
            this.state := SchedState()
        this.ctx := App._Dep(d, "ctx", "")
        if !IsObject(this.ctx)
            this.ctx := SchedCtx()
        this.roblox := App._Dep(d, "roblox", Roblox)
        this.clip := App._Dep(d, "clip", Clip)
        this.input := App._Dep(d, "input", Input)
        this.calibrate := App._Dep(d, "calibrate", Calibrate)
        this._recordFn := App._Dep(d, "recordRoute", (name, path) => RouteRecorder.Run(name, path))
        this._walkFn := App._Dep(d, "walkRoute", ObjBindMethod(this, "_WalkRoute"))
        this._walkName := ""         ; route OnTestRoute is walking (for _WalkRoute)
        this._recRespawnFn := App._Dep(d, "recordRespawn", (ctx) => this.input.ResetToSpawn(ctx))
        this._sleepFn := App._Dep(d, "sleep", (ms) => Sleep(ms))
        this._exitFn := App._Dep(d, "exit", () => ExitApp(0))
        this._restartFn := App._Dep(d, "reload", () => Reload())   ; after "Import everything" (tests: a counter)
        this._testCtx := ""
        this._toolBusy := false      ; a route Record / Test or Calibrate is running (Start refused)
        ; timers off for the rest of the launching thread (the Tick, which
        ; ends right after): the task thread never starts on top of it
        this.launchFn := App._Dep(d, "launch", (fn) => (Thread("NoTimers", true), SetTimer(fn, -1)))
        this.timerFn := App._Dep(d, "timer", (fn, ms) => SetTimer(fn, ms))
        this._creditsFn := App._Dep(d, "creditsVerify", () => Credits.Verify())     ; NO root: the compiled-in values
        this._splashFn := App._Dep(d, "splash", "")
        this._uiGiven := d.Has("ui")
        this.ui := this._uiGiven ? d["ui"] : []
        this.dash := ""
        this.overlay := ""
        this._updater := App._Dep(d, "updater", "")
        this._early := []
        this._logFn := ObjBindMethod(this, "Log")
        this._tickFn := ObjBindMethod(this, "Tick")
        this._kickFn := ObjBindMethod(this, "Tick")  ; its own one-shot timer (the tick's period stays)
        this._inTick := false        ; a Tick is running (the kick and the period never overlap)
        this._toLaunch := ""         ; the task thread a Tick picked: started once that Tick is done
        this._leavingLimbo := false  ; LimboTask is running the recovery rejoin (_ToIsland)
        this._freshAt := Map()       ; _Fresh: what the last tidy found clean ("title", "dq") -> ms
        this._lastTask := ""         ; the task that ran last (not skipped); "" at Start

        ; run state
        this._started := false
        this._idle := false          ; this run is idle mode (General.idleMode at Start): reads only
        this._running := ""
        this._startedAt := 0
        this._uptime := 0
        this._loops := 0
        this._lastLoops := 0
        this._lastPoll := ""
        this._pauseReason := ""
        this._note := ""
        this._limboTrip := false     ; App._Pick: the walk to fishing asked for since the last time in Limbo
        this._limboChecked := false  ; inLimbo restored from the flag after Start (first poll)
        this._limboMarked := false   ; logs\limbo_session.flag written for the current inLimbo
        this._limboFlagPath := ""        ; that file ("" = <root>\logs\limbo_session.flag)
        this._display := ""          ; "Roblox 1280x1024 (x0.5): not tested at this size yet ...
        this._displayLogged := ""
        this._holdUntil := 0
        this._polling := false
        this._rebuildPending := false
        this._timerOn := false
        this._problems := Map()

        this._testTag := false       ; true while a fake test event is routed
        this._fakeRestore := ""      ; {biome, ts} after a fake rare biome
        this._lastChat := ""         ; ms of the last chat check
        this._joinKind := ""         ; the last join's kind (LogWatch): "private" / "other" / ""
        this._ghostHoldUntil := 0    ; HoldGhost: ms until a non-private join is no ghost server (PluginApi.HoldRejoin)
        this.wh := AppTagWh(this, d.Has("wh") ? d["wh"] : Webhook(this.cfg, this._logFn))
        ; LogWatch is re-created on every Start after the first, so a restart
        ; backfills silently (live=false) instead of alerting on old lines.
        this.lwFactory := App._Dep(d, "logWatchFactory", "")
        if !IsObject(this.lwFactory) {
            given := App._Dep(d, "logWatch", "")
            this.lwFactory := IsObject(given) ? (() => given) : (() => LogWatch())
        }
        this.lw := this.lwFactory.Call()
        this._everStarted := false

        ; tasks
        this._taskMap := Map()
        if d.Has("tasks") {
            for name, t in d["tasks"]
                this._taskMap[name] := t
        } else {
            for name in ["recovery", "merchant", "craft", "autocal", "biomeitems", "quests", "obby", "memorymatch", "dailyquests", "sell", "limbo", "fishing"] {
                t := this._DefaultTask(name)
                if IsObject(t)
                    this._taskMap[name] := t
            }
        }
        if d.Has("tidyScreen")
            this._tidyScr := d["tidyScreen"]
        this.merchant := this._taskMap.Has("merchant") ? this._taskMap["merchant"] : ""
        this.recovery := this._taskMap.Has("recovery") ? this._taskMap["recovery"] : ""

        ; potions: one PotionSafety, rebuilt on potionsChanged
        this.safetyFactory := App._Dep(d, "safetyFactory", "")
        if !IsObject(this.safetyFactory)
            this.safetyFactory := () => PotionSafety(this.cfg.Data("potions"), PotionsTask.DefaultUsagePath())
        this.potionsFactory := App._Dep(d, "potionsFactory", "")
        if !IsObject(this.potionsFactory)
            this.potionsFactory := (safety) => PotionsTask(Map("cfg", this.cfg, "safety", safety, "state", this.state
                , "wh", this.wh, "log", this._logFn, "poll", ObjBindMethod(this, "PollLogs")))
        this.potions := ""
        this._safety := ""
        this._snap := ""
        this._proxy := AppPotionsProxy(this)
        this._BuildPotions()
        ; plugins (lib\Plugins.ahk): the built-in ones now (always loaded),
        ; the ones in plugins\ at Boot (a real start only, never in tests)
        this.plugins := d.Has("plugins") ? d["plugins"]
            : PluginHost({cfg: this.cfg, root: this.root, log: this._logFn, app: this, builtins: App.BuiltinPlugins()})
        try this.plugins.Boot()
        catch Any as e
            this._Error("Plugins: " App._ErrText(e))
        this._tasks := this._TaskList()

        ; log consumers
        if d.Has("biomeEvents") {
            this.be := d["biomeEvents"]
        } else {
            bd := Map("cfg", this.cfg, "state", this.state, "wh", this.wh, "potions", this._proxy
                , "log", this._logFn, "clip", this.clip)
            if (IsObject(this.cfg) && this.cfg.HasProp("dataDir"))   ; biome changes while stopped
                bd["lastFile"] := this.cfg.dataDir "\last_biome.txt"
            if (IsObject(this.cfg) && this.cfg.HasProp("dataDir"))   ; rare biomes with times
                bd["rareFile"] := this.cfg.dataDir "\rare_history.json"
            if (IsObject(this.cfg) && this.cfg.HasProp("dataDir"))   ; auras you own: no clip on equip
                bd["hadFile"] := this.cfg.dataDir "\auras_had.txt"
            for k in ["shotFn", "soundFn", "hadLogDir"]
                if d.Has(k)
                    bd[k] := d[k]
            this.be := BiomeEvents(bd)
        }
        if d.Has("chatWatch") {
            this.chat := d["chatWatch"]
        } else {
            this.chat := ChatWatch({cfg: this.cfg, webhook: this.wh, log: this._logFn
                , onFound: ObjBindMethod(this, "_OnChatMerchant"), startOld: true})
        }
    }

    Now() => (this.nowFn).Call()
    TaskRunning() => IsObject(this._running)
    IsStarted() => this._started

    _DefaultTask(name) {
        cfg := this.cfg
        ; tasks that walk away skip their last respawn when the sell trip back
        ; to the fishing spot comes next and respawns anyway (speed, 2026-11-17)
        ra := () => !(this.cfg.Get("General.fishing", 1) && this._taskMap.Has("sell"))
        try {
            switch name {
                case "fishing": return FishingTask(cfg, this.state, {log: this._logFn, webhook: this.wh, trace: this._ReelTrace()})
                case "sell": return SellTask(cfg, this.state, {log: this._logFn, afterSell: (ctx) => this._AfterSell(ctx)
                    , stuck: (msg) => this._Error("Stuck: " msg), cal: Calibrate})
                case "craft": return CraftTask({cfg: cfg, webhook: this.wh, log: this._logFn})
                case "quests": return QuestsTask({cfg: cfg, webhook: this.wh, log: this._logFn, cards: (c) => this._ClearCards(c), respawnAfter: ra})
                case "dailyquests": return DailyQuestsTask({cfg: cfg, webhook: this.wh, log: this._logFn
                    , potionQuest: (p, n) => this._PotionQuest(p, n)})
                case "biomeitems": return BiomeItemsTask({cfg: cfg, webhook: this.wh, log: this._logFn})
                ; one look at the inventory when one of its steps is missing or
                ; it failed its own read (never with a full calibration that works)
                case "autocal": return InvFindTask({cfg: cfg, webhook: this.wh, log: this._logFn})
                case "obby": return ObbyTask({cfg: cfg, webhook: this.wh, log: this._logFn, aura: () => this._AuraNow()
                    , hintPath: App.DefaultRoot() "\data\aura_hints.json"
                    , respawnAfter: ra})
                case "memorymatch": return MemoryMatchTask({cfg: cfg, webhook: this.wh, log: this._logFn, respawnAfter: ra})
                case "merchant":
                    buys := History((IsObject(cfg) && cfg.HasProp("dataDir")) ? cfg.dataDir "\merchant_log.json" : "")
                    return MerchantTask({cfg: cfg, webhook: this.wh, log: this._logFn, respawnAfter: ra
                        , onBought: (e) => buys.Add(e)})
                case "recovery": return RecoveryTask({cfg: cfg, webhook: this.wh, log: this._logFn})
                case "limbo": return LimboTask({cfg: cfg, webhook: this.wh, log: this._logFn
                    , toIsland: (ctx) => this._ToIsland(ctx)})
            }
        } catch Any as e {
            this._Error(StrTitle(name) " task disabled: " App._ErrText(e))
        }
        return ""
    }

    ; LimboTask leaving THE LIMBO: the recovery task rejoins the private server.
    _ToIsland(ctx) {
        r := this.recovery
        if !(IsObject(r) && HasMethod(r, "ReturnToIsland")) {
            this.Log("Limbo: no recovery task to rejoin with; staying in Limbo")
            return false
        }
        ; the rejoin closes the Limbo client: the monitor leaves it alone
        ; (_Monitor)
        this._leavingLimbo := true
        try return r.ReturnToIsland(ctx)
        finally this._leavingLimbo := false
    }

    ; Sell is at the fisher: buy in the same visit when a buy is due.
    _AfterSell(ctx) {
        c := this._taskMap.Has("craft") ? this._taskMap["craft"] : ""
        if !(IsObject(c) && HasMethod(c, "BuyDue") && HasMethod(c, "BuyHere"))
            return 0
        return c.BuyDue() ? c.BuyHere(ctx) : 0
    }

    _TaskList() {
        out := []
        for name in App.Order {
            if (name = "potions") {
                if IsObject(this.potions)
                    out.Push(this.potions)
            } else if this._taskMap.Has(name)
                out.Push(this._taskMap[name])
        }
        ; plugins' tasks: they ask for turns only while their plugin is on (PluginTask)
        if (this.HasOwnProp("plugins") && IsObject(this.plugins) && HasMethod(this.plugins, "Tasks"))
            for t in this.plugins.Tasks()
                out.Push(t)
        return out
    }

    ; ---- potions --------------------------------------------------------------

    ; old = the previous PotionSafety (rebuild) or "" (first build).
    _BuildPotions(old := "") {
        this._snap := this._PotionsSnapshot()
        try {
            safety := this.safetyFactory.Call()
            ; keep per-run caps across settings rebuilds (fails closed: a
            ; transfer error leaves no potion task)
            if (IsObject(old) && HasMethod(safety, "TransferRunCountsFrom"))
                safety.TransferRunCountsFrom(old)
            this.potions := this.potionsFactory.Call(safety)
            this._safety := safety
            return true
        } catch Any as e {
            this.potions := ""
            this._Error("Potions: potion safety could not load (" App._ErrText(e) "); potion use is OFF")
            return false
        }
    }

    ; Serialized potions.json + biomes.json (rebuild only when it changed).
    _PotionsSnapshot() {
        s := ""
        for name in ["potions", "biomes"] {
            try s .= name "=" Json.Stringify(this.cfg.Data(name), 0) "`n"
            catch
                s .= name "=?" A_TickCount "`n"     ; unreadable -> always "changed"
        }
        return s
    }

    _PotionsBusy() {
        if (IsObject(this._running) && this._running.name = "potions")
            return true
        return PotionsTask.busy ? true : false
    }

    ; Dashboard "potionsChanged".
    OnPotionsChanged() {
        if this._PotionsBusy() {
            if (this._PotionsSnapshot() == this._snap)
                return false
            this._rebuildPending := true
            this.ctx.RequestPreempt()
            this.Log("Potions: interrupting the current task to apply the new settings")
            return false
        }
        this._RebuildPotions()
        return true
    }

    _MaybeRebuild() {
        if (this._rebuildPending && !this._PotionsBusy())
            this._RebuildPotions()
    }

    _RebuildPotions() {
        this._rebuildPending := false
        if (IsObject(this.potions) && this._PotionsSnapshot() == this._snap)
            return false                        ; Save without changes: keep the instance
        old := this.potions
        hadPending := false
        try hadPending := IsObject(old) && old.CanRun(this.state)
        ; the old task's own waiting event, handed over whole (bug hunt
        ; 2026-11-27: re-queued from _proxy.last, a daily-quest event became
        ; an hours-old rare biome, and a paused event lost "resumes", so
        ; BeginEvent refused it and every potion left was event_claimed)
        ev := "", needClose := false
        if (IsObject(old) && old.HasOwnProp("_pending")) {
            ev := old._pending
            needClose := old.HasOwnProp("_needClose") && old._needClose
        } else
            ev := this._proxy.last
        ok := this._BuildPotions(this._safety)
        this._tasks := this._TaskList()
        if ok
            this.Log("Potions: settings reloaded")
        if !ok
            return
        p := this.potions
        this._CheckRarePotionSetup()
        if (needClose && p.HasOwnProp("_needClose"))
            p._needClose := true                ; the inventory an interrupted run left open
        if (hadPending && IsObject(ev)) {
            if p.HasOwnProp("_pending")
                p._pending := ev                ; keeps quest and resumes
            else
                try p.Queue(ev.biome, ev.ts)
        }
    }

    ; ---- control (hotkeys, buttons) ------------------------------------------

    Start(bySchedule := false, stopSerial := this._stopSerial) {
        if (stopSerial != this._stopSerial)
            return false
        if this._UpdaterApplying() {
            this.Log("Wait for the update to finish before starting the macro")
            return false
        }
        if this._started {
            if this.ctx.IsPaused()
                return this.Resume()
            return false
        }
        if IsObject(this._running) {
            this.Log("Still stopping the last task; press Start again in a moment")
            return false
        }
        ; a route Record / Test / Calibrate holds keys in the dashboard's
        ; thread: a task started now would run with them down (review)
        if this._toolBusy {
            this.Log("Finish the route record / test / calibration first (F3 stops it)")
            return false
        }
        ; the biome comes again from the log's backfill: a rare biome kept
        ; from the last session blocked tasks for minutes after it ended
        this.state.rareActive := false
        this.state.rareTs := ""
        this.state.biome := ""
        ; a ghost server is decided again from the log at the first poll
        ; (live 2026-11-12: a rejoin stopped by F3 left it set, and the next
        ; Start closed the healthy private server again)
        this.state.ghost := false
        if this._everStarted {
            try {
                this.lw := this.lwFactory.Call()
            } catch Any as e {
                this._Error("LogWatch: could not restart (" App._ErrText(e) ")")
            }
        }
        if (stopSerial != this._stopSerial)
            return false
        this._everStarted := true
        this.ctx.Reset()
        this._idle := this._IdleOn()            ; idle mode: reads only, no input (see _IdleTick)
        try this.fixit.Reset()                  ; a new run: cards may show again
        this._StuckUiStart()                    ; package B: last run's fix card and stuck-UI streak gone
        if (this._fixOn && !this._idle)         ; windowed: the overlay off the game
            try this._WindowedStart()
        if this._fixOn                          ; the real app: the preset that fits Roblox's screen now
            try this._UseCalibration()
        if (stopSerial != this._stopSerial)
            return false
        this._started := true
        Input.OnAct := () => (this._actAt := this.Now())     ; the task watchdog's clock
        ; speed (2026-11-13): 1 ms timer while running, so every wait and
        ; screen poll lands on time (Windows' default 15.6 ms ticks rounded
        ; each one up; counted with the walks' own requests)
        if this._hiResOn
            try Input.HiRes(true)
        this._awakeFn.Call(true)
        try {
            why := SetupCheck.LidWarning(this._lidFn.Call())
            if (why != "")
                this.Log("Sleep: " why " (see Help > Check & help)")
        }
        Lag.Use(this.cfg)                       ; laggy PC mode (General.laggyPc): longer waits this run
        if (Lag.F > 1)
            this.Log("laggy PC mode: menu, shop and respawn waits x" Lag.F)
        this._startedAt := this.Now()
        this._uptime := 0
        this._loops := 0
        this._lastLoops := this.state.fishLoops
        this.state.stats := Map()          ; this session's counters (stop summary)
        if IsObject(this.daily)
            try this.daily.StartSession()
        this._pauseReason := ""
        this._handPause := false
        this._note := ""
        this._holdUntil := 0
        this._lastPoll := ""
        this._lastChat := ""
        this._lastTask := ""                    ; nothing ran in this session yet: every check before the first task
        this._freshAt := Map()
        this.state.chatDue := false
        ; Quests first, then one trip: Sell (reset to spawn, walk to the
        ; fisher, sell, buy in the same visit, walk to the fishing spot), then
        ; fishing. Quests / biome items (priority 5) run before Sell (6); craft
        ; waits for the trip (state.startSell). Only with a Sell task: without
        ; one the flag would block craft forever.
        this.state.startSell := false
        this.state.needRepath := false          ; a re-path left from the last run is not this one's
        this.state.repathStreak := 0
        this.state.repathRejoin := false
        this.state.shopRejoin := false
        this.state.limboHeld := false
        this._limboChecked := false             ; the first poll restores inLimbo (_LimboRestore)
        this._limboTrip := false
        if (this._taskMap.Has("merchant") && HasMethod(this._taskMap["merchant"], "Reset"))
            this._taskMap["merchant"].Reset()   ; a merchant announced before Stop is long gone
        if (this._taskMap.Has("fishing") && HasMethod(this._taskMap["fishing"], "Reset"))
            try this._taskMap["fishing"].Reset()    ; the slow-PC warning counts this session's reels
        ; the first cauldron visit since Start (bug hunt 2026-11-27: armed
        ; once per launch, an F1 before the cauldron was set up never
        ; visited it until the macro was reopened)
        if (this._taskMap.Has("craft") && HasMethod(this._taskMap["craft"], "Reset"))
            try this._taskMap["craft"].Reset()
        if (IsObject(this.recovery) && HasMethod(this.recovery, "Reset"))
            try this.recovery.Reset()           ; a disconnect / hold from the last run is not this one's
        this.state.limboMode := this._LimboMode()
        if this._idle {
            this.Log(App.IdleStartMsg)
        } else if this.state.limboMode {
            this.Log("Limbo is on: using the Portable Crack and waiting for Eden (fishing, selling, crafting, quests and merchants are off;"
                . " when the crack cannot be used they run until the next try)")
        } else if (this.cfg.Get("General.repathOnStart", 1) && FishLogic.TripWanted(this.cfg) && this._taskMap.Has("sell")) {
            ; (fishing and crafting off: no trip; it walked there and idled, 2026-10-31)
            this.state.needRepath := true
            this.state.startSell := true
            this.Log("Quests first, then sell + buy at the Fisher, then fishing (start)")
        }
        qi :=this.cfg.Get("General.questIntervalMin", 30)
        if (IsInteger(qi) && qi > 0)
            this.state.questIntervalMs := qi * 60000
        this.state.obbyIntervalMs := Sched.ObbyIntervalFrom(this.cfg.Get("Obby.intervalMin", 10))
        dry := this._DryRun()
        this.Log("Started. Potion dry run " (dry ? "ON" : "OFF") (bySchedule ? " (schedule)" : ""))
        if !this._idle
            this._CheckRarePotionSetup()
        if (IsObject(this.chat) && HasMethod(this.chat, "Rebase"))
            this.chat.Rebase()                  ; a merchant line already in the chat is old
        ; One start message per ENABLED webhook (whatever its event boxes say),
        ; no mention, no @everyone. It replaces the old `startstop` start
        ; message, so a webhook never gets two. Stop still routes `startstop`.
        this._Broadcast(App.StartTitle(this.cfg), "Made by " Credits.Name() "`n" App.DiscordLine, 0xF2A93B, App.StartFields(this.cfg))
        this.CheckCredits()
        if (stopSerial != this._stopSerial)
            return false
        win := this._idle ? "idle" : this._Window()
        if (win = "idle")
            this._IdleStart()                   ; no focus, no pause for the window, no input
        else if (win = "missing" && this._RejoinReady())
            this.Log("Roblox is not open: auto-rejoin opens your private server")
        else if (win != "ok")
            this._PauseFor(win)
        else if (this._Active() && this._taskMap.Has("fishing") && HasMethod(this._taskMap["fishing"], "LineInAtStart"))
            this._taskMap["fishing"].LineInAtStart(this.ctx)     ; a line a stop left out
        if (stopSerial != this._stopSerial)
            return false
        this.timerFn.Call(this._tickFn, App.TickMs)
        this._timerOn := true
        if IsObject(this.sched)
            try this.sched.NoteStart(bySchedule)
        this._PluginCall("OnStart")
        this._Status()
        return true
    }

    ; a plugin hook on every plugin that is on (PluginHost guards each call)
    _PluginCall(hook, args*) {
        if (this.HasOwnProp("plugins") && IsObject(this.plugins))
            try this.plugins.Call(hook, args*)
    }

    TogglePause() {
        if !this._started
            return false
        return this.ctx.IsPaused() ? this.Resume() : this.Pause()
    }

    Pause() {
        if !this._started
            return false
        this.ctx.Pause()
        this._pauseReason := ""          ; by hand: never resumed by the macro
        this._handPause := true
        this._freshAt := Map()           ; the player may change the screen while paused
        this._lastTask := ""
        try this.input.ReleaseAll()
        try this.clip.CancelAll()
        this.Log("Paused")
        this._Status()
        return true
    }

    Resume() {
        if !this._started
            return false
        win := this._idle ? "ok" : this._Window()          ; idle mode needs no usable window
        if (win != "ok" && !(win = "missing" && this._RejoinReady())) {
            this._PauseFor(win)
            this._Status()
            return false
        }
        this._pauseReason := ""
        this._handPause := false
        if this._problems.Has("tick")
            this._problems.Delete("tick")      ; a repeat of a tick error is reported again
        this.ctx.Resume()
        this.Log("Resumed")
        this._Status()
        return true
    }

    ; F3 / Stop buttons. Also the potion kill switch (spec 4.6a).
    Stop(why := "F3", bySchedule := false) {
        this._stopSerial += 1
        if (!bySchedule && IsObject(this.sched))
            try this.sched.Hold()
        this.ctx.Stop()
        if IsObject(this._testCtx)
            this._testCtx.Stop()
        try this.clip.CancelAll()
        try this.input.ReleaseAll()
        if HasMethod(this.potions, "CancelPending")
            this.potions.CancelPending()
        was := this._started
        ; a halted hunt can leave it on: other clicks would miss. Only for a
        ; run (bug hunt 2026-11-27: F3 while stopped, the player playing by
        ; hand, moved the mouse, tapped Shift and zoomed the camera out)
        if (!this._idle && (was || IsObject(this._running)))     ; idle mode never touches the mouse or keys
            this._ShiftOff()
        this._IdleOff()
        this._started := false
        if was
            this._awakeFn.Call(false)
        if (was && this._hiResOn)
            try Input.HiRes(false)
        this._pauseReason := ""
        this._note := ""
        try this._RestoreFake(true)
        if was {
            this._uptime := this.Now() - this._startedAt
            if IsObject(this.daily)
                try this.daily.StopSession(), this.daily.Save()
            if (bySchedule && IsObject(this.sched))
                try this.sched.NoteStop()
            this.Log("Stopped (" why ")")
            this._Send("startstop", App._StopTitle(this._uptime, why), "", 0x0B2A5B, this._StopFields(this._uptime))
            this._PluginCall("OnStop")
        }
        this._Status()
        return was
    }

    _PauseFor(kind) {
        if (kind = "unfocused" && this._Refocus())
            return
        m := App.Msg[kind]
        if (this._pauseReason != m[1]) {
            this.Log("Paused: " m[2] (kind = "unfocused" ? App.FrontNote(this._frontFn) : "")
                . ((kind = "notfs" && Roblox.Problem != "") ? " (" Roblox.Problem ")" : ""))
            this._pausedAt := this.Now()         ; _PauseWatch: how long it has lasted
        }
        this._pauseReason := m[1]
        this.ctx.Pause()
        this._freshAt := Map()           ; what the last tidy saw is not proof after a pause
        this._lastTask := ""
        try this.input.ReleaseAll()
    }

    ; Apps that pull focus away from Roblox on their own (exe -> what to do).
    static FocusThieves := Map("mspcmanager.exe", "Microsoft PC Manager's toolbar takes focus: close PC Manager or turn its toolbar off"
        , "medal.exe", "Medal's overlay or a clip notice took focus: turn off Medal's in-game notifications")

    ; A known focus thief (FocusThieves) took the focus: Roblox is put back in
    ; front, at most RefocusMax times in RefocusWindowMs (live 2026-11-12: PC
    ; Manager's toolbar took it 1.5 s after every F1 and every run paused).
    ; -> true when Roblox is in front again (no pause).
    static RefocusMax := 3
    static RefocusWindowMs := 60000
    _Refocus() {
        exe := ""
        try exe := IsObject(this._frontFn) ? this._frontFn.Call() : WinGetProcessName("A")
        if !App.FocusThieves.Has(StrLower(exe))
            return false
        now := this.Now()
        while (this._refocusAt.Length && now - this._refocusAt[1] > App.RefocusWindowMs)
            this._refocusAt.RemoveAt(1)
        if (this._refocusAt.Length >= App.RefocusMax)
            return false
        this._refocusAt.Push(now)
        try this.roblox.Focus(2)
        if !this._Active()
            return false
        this.Log("Roblox put back in front (" exe " took the focus)")
        return true
    }

    ; " In front: <exe>." (+ a hint for a known focus thief) or "" when it
    ; cannot be told. frontFn: () -> exe name of the foreground window.
    static FrontNote(frontFn := "") {
        exe := ""
        try exe := IsObject(frontFn) ? frontFn.Call() : WinGetProcessName("A")
        if (exe = "")
            return ""
        k := StrLower(exe)
        return " In front: " exe "." (App.FocusThieves.Has(k) ? " " App.FocusThieves[k] "." : "")
    }

    ; ---- pauses nobody hears about (2026-11-26) -------------------------------
    ; A tester came back after an hour or two to a macro that had done
    ; nothing, and only the log knew why: the window / focus pauses
    ; (_PauseFor) and "Waiting for Roblox focus" sent no Discord message.
    ; Now, PauseTellMs into one of them, ONE `errors` message says why and
    ; what to do (once per pause; a quick alt-tab and back sends nothing).
    ; And "Roblox lost focus" while nobody uses the PC (no key or mouse use
    ; for AwayMs, no fullscreen app or lock screen in front:
    ; General.awayRefocus, on by default) puts Roblox back in front and
    ; resumes, at most AwayMax times per AwayWindowMs and AwayRetryMs apart;
    ; logged and sent. F2 pauses are never touched.
    static PauseTellMs := 60000
    static AwayMs := 120000
    static AwayMax := 3
    static AwayWindowMs := 3600000
    static AwayRetryMs := 60000
    static FullscreenWaitMs := 2000
    static StallNotes := Map("Waiting for Roblox focus", "Roblox would not come to the front, so no task can start. Close or minimize what is in front of it (a window that runs as administrator can block it), or click into Roblox.")

    _PauseWatch(now, win) {
        key := "", what := ""
        if (this._started && !this.ctx.IsStopped()) {
            if (this.ctx.IsPaused() && !this._handPause) {
                for kind, m in App.Msg
                    if (this._pauseReason = m[1])
                        key := kind, what := m[2]
            } else if (!this.ctx.IsPaused() && !IsObject(this._running) && App.StallNotes.Has(this._note))
                key := this._note, what := App.StallNotes[this._note]
        }
        s := this._stall
        since := (App.Msg.Has(key) && this.HasOwnProp("_pausedAt")) ? this._pausedAt : ""   ; a new pause = a new story
        if (key != s.key || since != s.since)
            s.key := key, s.since := since, s.failTold := false, s.told := false, s.at := (since != "") ? since : now
        if (key = "")
            return
        if ((key = "unfocused" || key = "notfs") && this._AwayRefocus(now, win))
            return
        if (s.told || now - s.at < App.PauseTellMs)
            return
        s.told := true
        mins := Max(1, Round((now - s.at) / 60000))
        desc := (this.ctx.IsPaused() ? "Paused" : "Nothing has run") " for " mins " min: " what
        if (key = "unfocused") {
            desc .= App.FrontNote(this._frontFn)
            if (this._AwayOn() && this._awayAt.Length < App.AwayMax)
                desc .= " It goes on by itself once nobody has used the PC for " App.AwayMs // 60000 " min (at most " App.AwayMax " times an hour)."
        }
        this.Log("Still " (this.ctx.IsPaused() ? "paused" : "waiting") " after " mins " min (" (this._pauseReason != "" ? this._pauseReason : this._note) "): told Discord (errors)")
        this._Send("errors", this.ctx.IsPaused() ? "Macro paused" : "Macro waiting", desc, 0xE74C3C)
    }

    _AwayOn() {
        try return this.cfg.Get("General.awayRefocus", 1) ? true : false
        return true
    }

    ; "Roblox lost focus" and the player is away: Roblox back in front and
    ; resumed. The same for a Roblox that left fullscreen (not in windowed
    ; play): one F11. -> true when resumed.
    _AwayRefocus(now, win) {
        fs := (win = "notfs" && this._pauseReason = App.Msg["notfs"][1])
        if (!this._AwayOn() || IsObject(this._running) || (win != "ok" && !fs))
            return false
        if (fs && this.cfg.Get("General.windowed", 0))
            return false
        idle := 0, busy := true
        try idle := this._idleMsFn.Call()
        if (idle < App.AwayMs)
            return false
        try busy := this._userBusyFn.Call() ? true : false
        if busy
            return false
        while (this._awayAt.Length && now - this._awayAt[1] > App.AwayWindowMs)
            this._awayAt.RemoveAt(1)
        if (this._awayAt.Length >= App.AwayMax || (this._awayAt.Length && now - this._awayAt[this._awayAt.Length] < App.AwayRetryMs))
            return false
        this._awayAt.Push(now)
        front := App.FrontNote(this._frontFn)
        stopSerial := this._stopSerial
        try this.roblox.Focus(2)
        if (stopSerial != this._stopSerial || this._handPause)
            return false
        if !this._Active() {
            if !this._stall.failTold
                this.Log("Roblox could not be put back in front (nobody used the PC for " idle // 60000 " min); still paused." front)
            this._stall.failTold := true
            return false
        }
        if (fs && this._Window() = "notfs") {      ; focusing restores a minimized one
            this._f11Fn.Call()
            this._sleepFn.Call(App.FullscreenWaitMs)
            if (stopSerial != this._stopSerial || this._handPause || this._Window() != "ok")
                return false
        }
        mins := idle // 60000
        line := (fs ? "The Roblox window could not be used" : "Roblox lost focus") " and nobody used the PC for " mins " min, so "
            . (fs ? "Roblox was put back to fullscreen" : "Roblox was put back in front") " and the macro goes on." front
            . " (" this._awayAt.Length " of " App.AwayMax " this hour; switch: Settings > Recovery > Bring Roblox back when I'm away)"
        this.Log("Resumed: " line)
        this._Send("errors", "Macro resumed", line, 0xF2A93B)
        this._pauseReason := ""
        this._freshAt := Map()
        this._lastTask := ""
        this.ctx.Resume()
        return true
    }

    ; Someone else's fullscreen app, presentation mode, the lock screen or a
    ; screen saver is up: Roblox is never pulled over it.
    ; SHQueryUserNotificationState says "a fullscreen app runs" (2, 3) for
    ; Roblox itself (it runs fullscreen) and for the screen dim, the macro's
    ; own fullscreen window: that blocked every away refocus all night
    ; (2026-11-27 02:50: an iCUE crash dialog took the focus, the macro sat
    ; paused 44 min). So for 2 / 3 only the window in front counts, and only
    ; when it is someone else's and covers its monitor.
    static UserBusy() {
        s := 0
        try {
            if (DllCall("shell32\SHQueryUserNotificationState", "Int*", &s, "Int") != 0)
                return false
        } catch
            return false
        return App.BusyFrom(s, (s = 2 || s = 3) ? App.FrontInfo() : "")
    }

    ; state: SHQueryUserNotificationState; front: {mine, roblox, full} of the
    ; window in front ("" = not looked at). -> true = leave the PC alone
    static BusyFrom(state, front) {
        if (state = 1 || state = 4)                     ; locked / screen saver, presentation mode
            return true
        if (state != 2 && state != 3)
            return false
        if !IsObject(front)
            return true
        return (!front.mine && !front.roblox && front.full) ? true : false
    }

    ; the window in front: the macro's own, Roblox, covering its monitor
    static FrontInfo() {
        r := {mine: false, roblox: false, full: false}
        try {
            hwnd := DllCall("GetForegroundWindow", "Ptr")
            if !hwnd
                return r
            DllCall("GetWindowThreadProcessId", "Ptr", hwnd, "UInt*", &pid := 0)
            r.mine := (pid = DllCall("GetCurrentProcessId", "UInt"))
            try r.roblox := (WinGetProcessName(hwnd) = Roblox.Exe)
            rc := Buffer(16, 0), mi := Buffer(40, 0)
            NumPut("UInt", 40, mi, 0)
            if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rc)
                return r
            mon := DllCall("MonitorFromWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
            if !(mon && DllCall("GetMonitorInfoW", "Ptr", mon, "Ptr", mi))
                return r
            r.full := NumGet(rc, 0, "Int") <= NumGet(mi, 4, "Int") && NumGet(rc, 4, "Int") <= NumGet(mi, 8, "Int")
                && NumGet(rc, 8, "Int") >= NumGet(mi, 12, "Int") && NumGet(rc, 12, "Int") >= NumGet(mi, 16, "Int")
        }
        return r
    }

    ; ---- idle mode ----------------------------------------------------------------
    ; General.idleMode=1 (the owner, 2026-11-17): Start only WATCHES. Biomes
    ; and auras come from the Roblox log (no focus needed); the chat is read
    ; from Roblox's own window image (Ocr.Win:
    ; PrintWindow, so Roblox may sit behind other windows, not minimized);
    ; rare biome / aura screenshots likewise (Screenshot.FromWindow). No task
    ; runs and nothing is sent: no clicks, no mouse moves (ChatWatch.NoHover),
    ; no keys (Clip idle: no clip hotkey), no focus taking, no pause for the
    ; window. No anti-AFK either: Roblox's own 20 minute idle kick can still
    ; disconnect an untouched client.

    static IdleStartMsg := "Idle mode: reading biomes, auras and chat only; no clicks or keys, Roblox can stay behind other windows."
        . " No anti-AFK or auto-rejoin either: Roblox's 20 minute idle kick ends the watch"
    static IdleNote := "Idle (watching)"

    _IdleOn() {
        try return (this.cfg.Get("General.idleMode", 0) = 1) ? true : false
        return false
    }

    _IdleStart() {
        Screenshot.FromWindow := true
        ChatWatch.NoHover := true
        if HasMethod(this.clip, "SetIdle")
            try this.clip.SetIdle(true)
        this._IdleWin()
    }

    ; back to normal (every Stop; harmless when idle mode was not on)
    _IdleOff() {
        this._idle := false
        Ocr.Win := 0
        Screenshot.FromWindow := false
        ChatWatch.NoHover := false
        if HasMethod(this.clip, "SetIdle")
            try this.clip.SetIdle(false)
    }

    ; Ocr.Win := the Roblox window (0 when it is missing or minimized: no
    ; read then) and Screen mapped to its client, which may be covered or
    ; partly off the screen (PrintWindow reads it anyway). Sets the status.
    _IdleWin() {
        h := 0
        try h := this.roblox.Hwnd()
        mini := false
        if h {
            try mini := DllCall("IsIconic", "Ptr", h, "Int") ? true : false
            if !mini {
                ; the usual check maps Screen; a window it refuses (Windowed
                ; No, partly off the screen) is mapped as it is
                if (this._Window() != "ok" && this.roblox == Roblox)
                    try Screen.Refresh(h)
            }
        }
        Ocr.Win := (h && !mini) ? h : 0
        this._note := !h ? "Idle: Roblox not open" : mini ? "Idle: Roblox minimized" : App.IdleNote
    }

    ; One idle tick (the log poll and the webhooks ran already): the window
    ; source refreshed, then the chat read (ChatWatch throttles itself to
    ; merchant.chatPollSec) without a hover. Paused (F2): nothing is read.
    _IdleTick(now) {
        this._IdleWin()
        if (this.ctx.IsPaused() || !Ocr.Win || !IsObject(this.chat) || !this._ChatOn())
            return
        try {
            this.chat.Check()
        } catch Any as e {
            this._Problem("chat", "ChatWatch: " App._ErrText(e))
        }
    }

    ; ---- tick -------------------------------------------------------------------

    ; Timer callback. Nothing may escape it: an uncaught error would show an
    ; AHK dialog and freeze the tick while a task may still send input.
    ; The end of a task kicks one at once (_RunTask: the next task started
    ; within ms instead of up to TickMs later); a Tick that finds another
    ; one running (the kick and the period: AHK threads interrupt each
    ; other) returns, so two can never launch two tasks.
    Tick() {
        if this._inTick
            return
        this._inTick := true
        t0 := this.Now()
        this._pollMs := 0
        try {
            this._TickBody()
        } catch Any as e {
            this._TickError(e)
        } finally {
            this._inTick := false
        }
        try this._TickTime(this.Now() - t0, t0)
        ; the task thread only once the Tick is done (bug hunt 2026-11-27:
        ; armed inside it, the -1 timer ran the task ON TOP of the Tick, so
        ; _inTick stayed set until the task returned: one fishing task of 18
        ; catches with no log poll and no preempt, four biomes logged late in
        ; the same second, a Mari missed)
        ; taken and cleared in one line: a Tick interrupting between two
        ; lines could otherwise launch the same task a second time
        fn := this._toLaunch, this._toLaunch := ""
        if IsObject(fn) {
            try this.launchFn.Call(fn)
            catch Any as e {
                this._running := ""
                this._TickError(e)
            }
        }
    }

    ; A Tick that takes longer than TickMs comes again the moment it ends,
    ; and the task thread under it only runs in the gaps (measured: 400 ms
    ; ticks leave a task 13-17 % of its speed, and each short wait in the
    ; task then costs a whole tick). A tester's 1366x768 PC, 2026-12-07
    ; 23:15: "task: recovery start", then nothing for 48 min while biomes
    ; still logged, and log lines written minutes after their stamp. The
    ; log never said how long a tick took: SlowTickMin slow ones in
    ; SlowTickWindowMs are said once per window, with the log poll's share.
    static SlowTickMs := 500
    static SlowTickWindowMs := 60000
    static SlowTickMin := 10
    _slow := {from: "", n: 0, all: 0, max: 0, poll: 0}
    _TickTime(ms, now) {
        s := this._slow
        if (s.from = "")
            s.from := now
        s.all++
        if (ms > App.SlowTickMs) {
            s.n++
            if (ms > s.max)
                s.max := ms, s.poll := this._pollMs
        }
        if (now - s.from < App.SlowTickWindowMs)
            return
        if (s.n >= App.SlowTickMin)
            this.Log(Format("tick: slow: {} of {} checks in the last {} s took over {} ms (longest {} ms, log poll {} ms of it): tasks start and run late on this PC"
                , s.n, s.all, (now - s.from) // 1000, App.SlowTickMs, s.max, s.poll))
        this._slow := {from: "", n: 0, all: 0, max: 0, poll: 0}
    }

    _TickError(e) {
        try this._Problem("tick", "Scheduler error: " App._ErrText(e) ". Macro paused; fix the cause, then press F2.")
        try this.Pause()
        this._pauseReason := "Scheduler error: see the log"    ; the status says why, not a bare "Paused"
        try this.input.ReleaseAll()
        try this._Status()
    }

    ; An error nothing caught (a GUI or feature timer): AHK would show a
    ; dialog over Roblox and the macro sat paused until someone clicked it.
    ; Logged and reported once instead; only that thread ends. -> 1
    _Uncaught(e, mode := "") {
        try {
            at := ""
            if (e is Error) {
                SplitPath(e.File, &f)
                at := " (" f ":" e.Line ")"
            }
            this._Problem("uncaught", UiLogic.Scrub("Unexpected error" at ": " App._ErrText(e) ". The macro carried on.", this._Secrets()))
        }
        return 1
    }

    _TickBody() {
        now := this.Now()
        ; a timed walk is playing: a Roblox log read or a webhook post here
        ; runs between the walk's key down and up and holds the key longer,
        ; so the walk overshoots (live 2026-11-10: the sell route missed the
        ; Fisher 1 in 3 inside the macro, 6 of 6 alone). Both wait for it,
        ; and for the fishing reel (Input.InReel: a pause there loses the fish).
        walking := Input.Hot()           ; Input.PlayRoute (every walk), FishingTask._Reel
        if (!walking && (this._lastPoll == "" || now - this._lastPoll >= App.LogPollMs)) {
            this._lastPoll := now
            this.PollLogs()
            this._pollMs := this.Now() - now
        }
        if !walking {
            ; an error here stops every Discord message without a word: say it
            ; (once a minute) - 2026-11-16, the boss card that never came
            try this.wh.Flush()
            catch Any as e {
                if (!this.HasOwnProp("_flushErrAt") || now - this._flushErrAt > 60000) {
                    this._flushErrAt := now
                    this.Log("Webhook: sending failed: " Webhook.ScrubText(e is Error ? e.Message " (" e.What ", line " e.Line ")" : String(e)))
                }
            }
        }
        this._TrackLoops()
        this._MaybeRestoreFake()
        if (!this._started || this.ctx.IsStopped()) {
            if !IsObject(this._running)
                this._Finish()
            this._Status()
            return
        }
        if this._idle {
            this._IdleTick(now)
            this._Status()
            return
        }
        win := this._Window()
        this._MaybeAutoResume(win)
        this._PauseWatch(now, win)
        if IsObject(this._running) {
            this._Monitor(now, win)
            this._Status()
            return
        }
        this._MaybeRebuild()
        if (!this.ctx.IsPaused() && now >= this._holdUntil)
            this._StartNext(now, win)
        this._Status()
    }

    _Finish() {
        if !this._timerOn
            return
        try this.wh.Drain(App.DrainMs)
        ; Drain sleeps: F1 pressed meanwhile re-armed the timer for the new
        ; run, and deleting it now left "Running" with nothing ticking
        if this._started
            return
        this.timerFn.Call(this._tickFn, 0)
        this._timerOn := false
    }

    ; TASK WATCHDOG (tester's support zip, 2026-12-09 20:56..21:40 at
    ; 1366x745): "task: memorymatch start", then nothing for 44 min while
    ; biomes still logged (and "task: recovery start", 48 min, 2026-12-07).
    ; A task that sends no click or key for StallMs is preempted once, so it
    ; cleans up and the next task runs. Recovery waits on a rejoin with no
    ; input and has its own limits. Paused time does not count.
    static StallMs := 10 * 60000
    static Stalled(name, actAt, now) => (name != "recovery" && now - actAt >= App.StallMs)
    _actAt := 0
    _stallTold := false
    _Watchdog(now) {
        cur := this._running
        if !IsObject(cur) || this.ctx.IsPaused() {
            this._actAt := now, this._stallTold := false
            return
        }
        if (this._stallTold || !App.Stalled(cur.name, this._actAt, now))
            return
        this._stallTold := true
        this.Log("watchdog: " cur.name " sent no click or key for " App.StallMs // 60000 " min: stopping it so the next task runs")
        this.ctx.RequestPreempt()
    }

    _Monitor(now, win) {
        cur := this._running
        try this._Watchdog(now)
        if this.ctx.IsPaused()
            return
        ; the Limbo leave IS the recovery rejoin (_ToIsland): no window or
        ; focus check and no preempt, as for the recovery task (bug hunt
        ; 2026-11-27: halted or interrupted for Recovery when the Limbo client
        ; closed, the leave ended as a "Recovery: rejoined" error)
        if this._leavingLimbo
            return
        ; Input must never land outside Roblox. Recovery is exempt: it
        ; rejoins (no window yet) and focuses Roblox itself.
        if (cur.name != "recovery") {
            ; a rejoin is waiting (disconnect screen, ghost server): a crashed
            ; client that loses focus or shrinks is halted for recovery, not
            ; paused (live 2026-11-16: paused 14 s after the disconnect was
            ; read, recovery never ran, 2.5 h lost)
            if ((win = "notfs" || win = "missing" || !this._Active()) && this._RejoinWaiting()) {
                if !this.ctx.IsHalted() {
                    this.ctx.RequestPreempt(true)
                    try this.input.ReleaseAll()
                    this.Log(StrTitle(cur.name) ": Roblox " (win = "ok" ? "lost focus" : win = "missing" ? "window gone" : "window not usable") " with a rejoin waiting, stopping for recovery")
                }
                return
            }
            if (win = "notfs") {
                this._PauseFor("notfs")
                return
            }
            if (win = "missing") {
                if this._RecoveryOn() {
                    ; a halt too, even on top of a plain preempt: the task's
                    ; closing steps (CleanupCtx) must not click with no window
                    if !this.ctx.IsHalted() {
                        this.ctx.RequestPreempt(true)
                        this.Log(StrTitle(cur.name) ": Roblox window gone, stopping for recovery")
                    }
                } else
                    this._PauseFor("missing")
                return
            }
            if !this._Active() {
                this._PauseFor("unfocused")
                return
            }
        }
        ; mid-reel: no task's CanRun (their screen reads paused the reel ~1 s
        ; on a tester's PC and the fish got away), and an interrupt there
        ; would lose the fish anyway. Picked on the first tick after the reel
        ; (~8 s at most); the focus / window checks above still run.
        if Input.InReel
            return
        this._MaybeChatDue(now, cur)
        if this.ctx.IsPreempted()
            return
        ; an Ado's Takeover song started: the stage replaces the island, so
        ; the task stops (live 2026-11-28: fishing and sell walked into it)
        this._TakeoverSync()
        if (this.state.takeover && cur.name != "recovery") {
            this.ctx.RequestPreempt()
            this.Log(StrTitle(cur.name) ": interrupted for Ado's takeover")
            return
        }
        nxt := this._Pick(now, win)
        if (IsObject(nxt) && nxt !== cur && nxt.priority < cur.priority && !(HasMethod(cur, "Holds") && cur.Holds(nxt))) {
            this.ctx.RequestPreempt()
            this.Log(StrTitle(cur.name) ": interrupted for " StrTitle(nxt.name))
        }
    }

    ; Limbo mode: Limbo on, except while the crack is on hold (LimboTask.Held:
    ; it could not be used, the next try is RetryMin away), when the island
    ; tasks run until that try (2026-11-20: nothing could run for those 10
    ; minutes and the status said "Idle", read as idle mode)
    _LimboMode() => (this._taskMap.Has("limbo") && this.cfg.Get("Limbo.enabled", 0) && !this._LimboHeld()) ? true : false

    _LimboHeld() {
        if !(this._taskMap.Has("limbo") && this.cfg.Get("Limbo.enabled", 0))
            return false
        ; the last join was not the private server (a ghost server) while one
        ; is set: the island tasks wait for the rejoin / the crack (2026-11-20
        ; review). No private server (public play): the hold applies.
        if (this._joinKind = "other" && RecoveryTask.LinkOk(Trim(String(this.cfg.Get("General.privateServer", "")))))
            return false
        l := this._taskMap["limbo"], held := false
        if HasMethod(l, "Held")
            try held := l.Held(this.state) ? true : false
        return held
    }

    _Pick(now, win) {
        held := this._LimboHeld()
        if (held && !this.state.limboHeld) {
            ; Limbo mode never walked to the fishing spot: the sell trip
            ; walks there first (once until the player is in Limbo again:
            ; a crack try only opens the inventory)
            if (!this._limboTrip && FishLogic.TripWanted(this.cfg) && this._taskMap.Has("sell")) {
                this.state.needRepath := true
                this._limboTrip := true
            }
        }
        if this.state.inLimbo
            this._limboTrip := false
        this._LimboSync()
        this.state.limboHeld := held
        this.state.limboMode := this._LimboMode()     ; follows the Fishing page switch
        this._TakeoverSync()
        list := this._tasks
        ; no window, or an Ado's Takeover song: recovery only (a rejoin, a
        ; ghost server; its stuck reset waits for the song to end)
        if (win = "missing" || this.state.takeover) {
            list := []
            if IsObject(this.recovery)
                list.Push(this.recovery)
        }
        return Scheduler.Next(list, this.state, now)
    }

    ; state.takeover follows the biome (Biomes.IsTakeover). Live 2026-11-28
    ; 02:54..03:34: five songs in a row; every task walked into the stage,
    ; 4 re-walks without a fish rejoined, then paused the macro, twice.
    ; When the songs end the player is not at the fishing spot: re-path.
    _TakeoverSync() {
        on := Biomes.IsTakeover(this.state.biome)
        if (on && !this.state.takeover) {
            this.state.takeover := true
            this.Log("Ado's takeover is playing (" this.state.biome "): the macro waits until it ends")
        } else if (!on && this.state.takeover) {
            this.state.takeover := false
            this.state.needRepath := true
            this.Log("Ado's takeover ended: back to the tasks")
        }
    }

    _StartNext(now, win) {
        ; a rejoin is waiting: recovery runs first, without the focus / window
        ; checks (it closes the client and focuses Roblox itself)
        if this._RejoinWaiting() {
            nxt := Scheduler.Next([this.recovery], this.state, now)
            if IsObject(nxt) {
                this._note := ""
                this._Launch(nxt)
            } else
                this._note := "Waiting to rejoin"
            return
        }
        if (win = "notfs") {
            this._PauseFor("notfs")
            return
        }
        if (win = "ok") {
            ; overnight review: Roblox was focused on every idle tick, taking
            ; it back from the browser within 250 ms. Idle (nothing to pick),
            ; chat is read only when Roblox is already in front, and focus is
            ; taken only when something will launch.
            if !IsObject(this._Pick(now, win)) {
                if this._Active()
                    this._CheckChat()               ; a merchant may make a task eligible
                if !IsObject(this._Pick(now, win)) {
                    this._note := this._WaitNote()
                    return
                }
            }
            ; Focus first (may block up to 2 s in WinWaitActive): hotkeys and
            ; dashboard events can run meanwhile, so everything is re-checked
            ; and the task is picked again AFTER focus and chat.
            if !this._Focus() {
                if (this._note != "Waiting for Roblox focus")
                    this.Log("Roblox did not take focus; waiting")
                this._note := "Waiting for Roblox focus"
                return
            }
            if !this._CanLaunch()
                return
            this._CheckChat()
            if !this._CanLaunch()
                return
            this._TitleGate()
            if !this._CanLaunch()
                return
        }
        nxt := this._Pick(now, win)
        if !IsObject(nxt) {
            if (win = "missing") {
                if (!IsObject(this.recovery) || !this.cfg.Get("recovery.enabled", 1))
                    this._PauseFor("missing")
                else
                    this._note := "Waiting for Roblox"
            } else
                this._note := this._WaitNote()
            return
        }
        this._note := ""
        this._Launch(nxt)
    }

    ; The status when nothing can run: why the macro waits, never a bare
    ; "Idle" (2026-11-20: a user read it as idle mode while the Portable
    ; Crack was on hold). Dashboard / overlay translate it (UiLogic.TaskText).
    _WaitNote() {
        if (HasProp(this.state, "takeover") && this.state.takeover)
            return "Waiting: Ado's takeover is playing"
        if (this._taskMap.Has("limbo") && this.cfg.Get("Limbo.enabled", 0) && !this.state.inLimbo) {
            l := this._taskMap["limbo"], at := ""
            if HasMethod(l, "HoldClock")
                try at := l.HoldClock()
            if (at != "")
                return "Waiting: next Portable Crack try at " at
        }
        if !this.cfg.Get("General.fishing", 1)
            return "Waiting: fishing is off and nothing else is due"
        return "Waiting: nothing is due right now"
    }

    ; Stop / pause pressed (e.g. during _Focus) -> do not launch.
    _CanLaunch() => this._started && !this.ctx.IsStopped() && !this.ctx.IsPaused()

    _Launch(task) {
        this._running := task
        ; Once _running is set a potion rebuild is deferred, so this check
        ; cannot race: never launch a PotionsTask that a rebuild replaced.
        if (task.name = "potions" && task !== this.potions) {
            task := this.potions
            if !(IsObject(task) && task.CanRun(this.state)) {
                this._running := ""
                return false
            }
            this._running := task
        }
        fn := ObjBindMethod(this, "_RunTask", task)
        if this._inTick
            this._toLaunch := fn                ; Tick starts it when it is done
        else
            this.launchFn.Call(fn)
        return true
    }

    ; Runs in its own thread (one-shot timer). Blocks until the task returns.
    _RunTask(task) {
        this.ctx.ClearPreempt()
        this.state.busy := task.name
        skipped := false
        failed := false
        ; fishing again right after its own clean return (FishingTask.
        ; YieldedClean: its last click closed the catch card, no other task
        ; ran since, only the chat was read): that click landed, so shift
        ; lock is off; no probe (a mouse move and 150 ms on every catch)
        again := (task.name = "fishing" && this._lastTask = "fishing" && HasMethod(task, "YieldedClean") && task.YieldedClean())
        this._lastTask := ""
        this._actAt := this.Now(), this._stallTold := false
        this.Log("task: " task.name " start")
        try {
            ; A settings save can interrupt between scheduling and this timer.
            ; Leave the queued event for the rebuild in finally.
            if (task.name = "potions" && this._rebuildPending) {
                skipped := true
                return
            }
            ; a Daily Quests window left open (a Stop in the middle of it)
            ; covers the whole game: the sell after it clicked Open Shop under
            ; it and Captain Flarg's dialog stuck with the mouse locked (live
            ; 2026-11-14). Closed before any other task starts (the tidy
            ; that just found it closed counts: no second read).
            if (task.name != "dailyquests" && this._taskMap.Has("dailyquests") && !this._Fresh("dq"))
                try this._taskMap["dailyquests"]._Close(this.ctx)
            this._freshAt := Map()                  ; only for this one launch
            ; shift lock on makes every UI click miss (live 2026-11-02: a
            ; click at the screen centre opened the Donation prompt): not
            ; confirmed off after one more try -> the task is skipped
            ; the unlock rejoin itself never waits on the check that keeps failing
            unlocking := (task.name = "recovery" && HasMethod(task, "Unlocking") && task.Unlocking())
            if (!again && !unlocking && !this._ShiftOff(this.ctx) && !this._ShiftOff(this.ctx)) {
                skipped := true
                ; skipped again and again: wait longer each time (5 s, 10 s
                ; ... up to SkipHoldMaxMs), not a retry every 7 s all night
                this._skipStreak := (this.HasOwnProp("_skipStreak") ? this._skipStreak : 0) + 1
                this._holdUntil := this.Now() + Min(App.ErrorHoldMs * (2 ** Min(this._skipStreak - 1, 6)), App.SkipHoldMaxMs)
                if !this.ctx.ShouldStop()
                    this.Log(StrTitle(task.name) ": shift lock may still be on - skipped (no click)")
                ; still locked after SkipRejoinAt skips in a row: game windows
                ; stacked on each other hold the mouse and only a rejoin frees
                ; it (live 2026-11-15: 35 min of skips until a manual rejoin)
                if (this._skipStreak >= App.SkipRejoinAt && this._RecoveryOn() && HasMethod(this.recovery, "RequestUnlock")
                    && !this.ctx.ShouldStop() && this.recovery.RequestUnlock("shift lock check, " this._skipStreak " tasks skipped")) {
                    this._holdUntil := this.Now()
                    this.Log("still locked after " this._skipStreak " skips: rejoining to clear the game's windows")
                } else if (this._skipStreak >= App.SkipRejoinAt && !(this._RecoveryOn() && HasMethod(this.recovery, "RequestUnlock"))
                    && !this.ctx.ShouldStop() && !(this.HasOwnProp("_skipTold") && this._skipTold)) {
                    ; nothing can rejoin (auto-rejoin off): every task is skipped
                    ; for as long as it lasts; said once, to Discord too (2026-11-26)
                    this._skipTold := true
                    this._Error("Every task is skipped: shift lock may be on or a game window keeps the mouse locked, and auto-rejoin is off, so nothing clears it."
                        . " Press Shift in Roblox or close the game's windows (or rejoin): the macro goes on by itself.")
                }
                return
            }
            if !unlocking {                         ; the rejoin skipped the check: not proof the lock is gone
                this._skipStreak := 0
                this._skipTold := false
            }
            Prof.on := this.cfg.Get("General.timing", 0) = 1     ; where the time goes (speed work)
            if (Prof.on && this.HasOwnProp("_endedAt")) {          ; the gap since the last task ended
                this._gapMs := (this.HasOwnProp("_gapMs") ? this._gapMs : 0) + Prof.Now() - this._endedAt
                this._gapN := (this.HasOwnProp("_gapN") ? this._gapN : 0) + 1
                if (this._gapN >= 50) {
                    this.Log(Format("time: between tasks {:.2f} s on average (50 tasks)", this._gapMs / this._gapN / 1000))
                    this._gapMs := 0, this._gapN := 0
                }
            }
            Prof.Start(task.name)
            if task.HasOwnProp("finished")
                task.finished := false              ; this run's own (see MarkRun below)
            task.Run(this.ctx)
        } catch Any as e {
            failed := true
            this._holdUntil := this.Now() + App.ErrorHoldMs
            this._Error(StrTitle(task.name) ": error: " App._ErrText(e) App._ErrWhere(e))
        } finally {
            how := this._EndHow(failed)
            ; the task paused the macro itself (Sell's stuck pause, Limbo
            ; off): the status says so, not a bare "Paused" (2026-11-26)
            if (how = "paused" && this._pauseReason = "" && !this._handPause)
                this._pauseReason := StrTitle(task.name) " paused the macro: see the log"
            this._lastTask := (skipped || how != "") ? "" : task.name     ; returned on its own (a pause from here on clears it)
            pt := Prof.Text(), Prof.Stop()
            if (pt != "")
                this.Log(pt)
            this._endedAt := Prof.Now()
            this.Log("task: " task.name " end" (how != "" ? " (" how ")" : ""))
            if !skipped
                try this._Tidy(task)
            try this._UiStuckCheck()               ; game windows that keep failing: rejoin
            this.state.busy := ""
            ; SellTask clears the startup flag only after a resolved sale.
            ; Alternate sell tasks keep the existing App-managed contract.
            if (task.name = "sell" && !skipped && !(task is SellTask))
                this.state.startSell := false
            ; the board run ends at spawn: go back through the Fisher (sell +
            ; buy if due) to the fishing spot right away, instead of fishing
            ; failing to find its panel first
            ; the same after every task that walks away from the fishing spot
            ; (live 2026-11-10: after an obby / merchant run fishing
            ; looked for its panel, failed, saved a screen, then re-pathed)
            ; craft (its cauldron part ends with a respawn) and recovery (a
            ; stuck reset, a rejoin) only sometimes: they say so themselves
            ; (LeftSpot). Live 2026-11-20: 11 of 17 "no fishing panel"
            ; re-paths came right after one of the two, ~7 s and a saved
            ; screen each before the walk back started.
            away := App.MovesAway.Has(task.name)
            if (!away && HasMethod(task, "LeftSpot"))
                try away := task.LeftSpot() ? true : false
            if (away && !skipped && this._taskMap.Has("sell") && this.cfg.Get("General.fishing", 1))
                this.state.needRepath := true
            if !skipped                            ; a skipped task did not run: due again
                try this.state.Bump("runs." task.name)
            ; an interval task cut short (preempt, pause) did nothing yet: it
            ; may run again right away instead of in 30 / 10 min (review).
            ; Not when it says its work got done first (task.finished; bug
            ; hunt 2026-11-27: the board closed, a craft notice preempted
            ; quests in its last moment and it walked to the board again)
            cut := (task.name = "quests" || task.name = "obby") && (this.ctx.IsPreempted() || this.ctx.IsPaused())
                && !(task.HasOwnProp("finished") && task.finished)
            if !(skipped || cut)
                try Scheduler.MarkRun(this.state, task, this.Now())
            this._running := ""
            this._MaybeRebuild()
            ; the next task now, not on the next tick (0..TickMs later:
            ; ~125 ms on every transition)
            try this.timerFn.Call(this._kickFn, -1)
        }
    }

    ; How a task ended, for its "task: <name> end (...)" line: "error" |
    ; "stopped" | "paused" | "preempted" | "" (returned on its own).
    _EndHow(failed) {
        c := this.ctx
        return failed ? "error" : c.IsStopped() ? "stopped" : c.IsPaused() ? "paused" : c.IsPreempted() ? "preempted" : ""
    }

    ; Between tasks (after every one, a preempted one too): what the task
    ; may have left on screen is closed before the next task starts (Tidy:
    ; the tasks' own detectors, one log line per item closed, nothing on a
    ; clean screen). Only with Roblox in front and not stopped / paused /
    ; halted: then nothing is sent.
    _Tidy(task) {
        c := this.ctx
        if (c.IsStopped() || c.IsPaused() || CleanupCtx.Halted(c) || !this._Active())
            return
        ; fishing came back for the chat: the mouse goes over the chat now,
        ; so its background is back by the time the chat is read (the tidy's
        ; reads take that wait instead of ChatWatch's hover)
        if (task.name = "fishing" && this.state.chatDue && HasMethod(task, "YieldedClean") && task.YieldedClean()
            && IsObject(this.chat) && HasMethod(this.chat, "HoverAhead") && !ChatGuard.Hidden() && this._ChatWanted())
            try this.chat.HoverAhead()
        items := this._TidyItems(task)
        if items.Length
            Tidy.Run(task.name, items, c, this._logFn)
        this._ChatBack(c)
    }

    ; The chat a task hid (ChatGuard: it lay over a click below 1440p) is
    ; shown again between tasks, so ChatWatch can read the merchants' lines.
    ; Nothing read or sent when no task hid it.
    _ChatBack(c) {
        if ChatGuard.Hidden()
            try ChatGuard.Restore(CleanupCtx(c), "", this._logFn)
    }

    ; The task's own leftovers (Leftovers()), Captain Flarg's after craft
    ; (it buys at the fisher), then the shared screens (ObbyTask.TidyItem:
    ; purchase prompt, Daily Rewards, Quest Board page, Collections,
    ; Inventory, UGC Shop, raid window, Jock, Aura Storage). Fishing only
    ; gets the purchase prompt: it opens nothing else and returns before
    ; every chat check.
    _TidyItems(task) {
        items := []
        owners := [task]
        if (task.name = "craft" && this._taskMap.Has("sell"))
            owners.Push(this._taskMap["sell"])
        ; fishing back for the chat with its catch card seen closing
        ; (YieldedClean): the card was read over the middle of the screen
        ; and closed by its X a moment ago, so no Daily Quests window (it
        ; covers the whole game) is open: not read again
        clean := (task.name = "fishing" && HasMethod(task, "YieldedClean") && task.YieldedClean())
        ; the catch card after EVERY task: a preempted cast fails only once
        ; the next task walks off, so "Fishing Failed" shows up after the
        ; fishing tidy (live 2026-11-10 02:29: it sat over the obby's Aura
        ; Storage, the hunt and the sell walk for 2 minutes). After a task
        ; that walked off (or the sell trip) a card that is not there now
        ; never comes (FishingTask.Leftovers(true): no more reads of it
        ; until fishing runs again).
        walked := App.MovesAway.Has(task.name) || task.name = "sell"
        if (!walked && HasMethod(task, "LeftSpot"))
            try walked := task.LeftSpot() ? true : false
        fish := (task.name != "fishing" && this._taskMap.Has("fishing")) ? this._taskMap["fishing"] : ""
        if IsObject(fish)
            owners.Push(fish)
        ; the Daily Quests window covers everything too (2026-11-14)
        dq := (task.name != "dailyquests" && this._taskMap.Has("dailyquests")) ? this._taskMap["dailyquests"] : ""
        if (IsObject(dq) && clean)
            this._freshAt["dq"] := this.Now()
        else if IsObject(dq)
            owners.Push(dq)
        for t in owners
            if HasMethod(t, "Leftovers")
                try {
                    list := (t == fish && walked && HasMethod(t, "Leftovers", 1)) ? t.Leftovers(true) : t.Leftovers()
                    for it in list
                        items.Push(t == dq ? this._FreshItem(it, "dq") : it)
                }
        scr := this._TidyScreen()
        if IsObject(scr)
            try items.Push(this._FreshItem(scr.TidyItem(task.name != "fishing"), "title"   ; the title screen is read first
                , task.name != "fishing" ? "daily" : ""))                                  ; only the full one reads Daily Rewards
        ; an aura with skills takes E, the talk key (ObbyTask.SkillAuraItem, live
        ; 2026-11-28: Tree House on, every sell walk missed Captain Flarg): off
        ; before the next walk; not between catches
        if (IsObject(scr) && task.name != "fishing" && HasMethod(scr, "SkillAuraItem"))
            try items.Push(scr.SkillAuraItem())
        ; a rolled aura the game put on ([Auras] unequipRolled, BiomeEvents.rolledOn,
        ; 2026-11-29: its effects lag the game): off after any task, fishing
        ; too (rolls come mid-fishing), once per roll
        be := this.HasOwnProp("be") ? this.be : ""
        if (IsObject(scr) && IsObject(be) && be.HasOwnProp("rolledOn") && be.rolledOn != "" && HasMethod(scr, "RolledAuraItem"))
            try items.Push(scr.RolledAuraItem(() => be.rolledOn, () => be.rolledOn := ""))
        return items
    }

    ; A tidy item whose up() reading nothing marks `key` fresh (_Fresh): the
    ; launch right after it does not read the same screen again.
    _FreshItem(it, key, key2 := "") {
        up := it.up
        return {up: () => this._Mark(up.Call(), key, key2), close: it.close}
    }

    _Mark(v, key, key2 := "") {
        if (v = "" || v = 0) {
            this._freshAt[key] := this.Now()
            if (key2 != "")
                this._freshAt[key2] := this.Now()
        }
        return v
    }

    ; The last tidy found `key` clean within TidyFreshMs (and no task was
    ; launched since): the launch skips its own read of it.
    static TidyFreshMs := 2000
    _Fresh(key) => this._freshAt.Has(key) && this.Now() - this._freshAt[key] <= App.TidyFreshMs

    ; A fishing catch card over the screen closed (the fishing task's
    ; leftovers, as in the tidy) -> true when one was. Quests: the board did
    ; not open after E.
    _ClearCards(c) {
        if !this._taskMap.Has("fishing")
            return false
        f := this._taskMap["fishing"]
        if !HasMethod(f, "Leftovers")
            return false
        try
            return Tidy.Run("quests", f.Leftovers(), c, this._logFn).Length > 0
        return false
    }

    ; Before a launch (Roblox in front): the title screen a disconnect or a
    ; teleport can land on (live 2026-11-09) is left by its Play first, so
    ; no task starts on it. One small read when it is not up; nothing sent.
    _TitleGate() {
        scr := this._TidyScreen()
        if !(IsObject(scr) && HasMethod(scr, "TitleItem"))
            return
        ; the tidy just read it: not up (as a read finding nothing)
        if !this._Fresh("title")
            try {
                it := scr.TitleItem()
                if (it.up.Call() != "") {
                    r := it.close.Call("title screen", CleanupCtx(this.ctx))
                    if (r >= 0)
                        this.Log(r = 1 ? "title screen: clicked Play" : "title screen: clicked Play, it is still up")
                }
            }
        ; The tidy after fishing reads the title and the purchase prompt
        ; only, yet a fresh title used to skip this read too. Live
        ; 2026-12-08 18:01: the popup came up at the daily reset during
        ; fishing, the catch card under it did not read, and the cauldron
        ; walk ran under it (portal missed 3 of 3, nothing crafted). Only
        ; the full tidy's clean read skips it.
        if !this._Fresh("daily")
            this._DailyGate(scr)
    }

    ; Before a launch too: the Daily Rewards popup (it shows after a join)
    ; claimed and closed, always (no setting). One small read when it is
    ; not up.
    _DailyGate(scr) {
        if !HasMethod(scr, "DailyItem")
            return
        try {
            it := scr.DailyItem()
            if (it.up.Call() = "")
                return
            r := it.close.Call("Daily Rewards popup", CleanupCtx(this.ctx))
            if (r >= 0)
                this.Log(r = 1 ? "Daily Rewards: claimed and closed" : "Daily Rewards: still up after the X")
        }
    }

    ; The shared screen detectors: deps "tidyScreen", else the obby task's.
    _TidyScreen() {
        if this.HasOwnProp("_tidyScr")
            return this._tidyScr
        t := this._taskMap.Has("obby") ? this._taskMap["obby"] : ""
        return (IsObject(t) && HasMethod(t, "TidyItem")) ? t : ""
    }

    ; Moves the mouse over the chat: only between tasks and only while Roblox
    ; is the active window.
    _CheckChat() {
        this.state.chatDue := false
        this._lastChat := this.Now()
        if this.state.rareActive
            return                              ; no chat reads during a rare biome
        if !IsObject(this.chat)
            return
        if !this._ChatOn()
            return
        if !this._Active()
            return
        this._ChatBack(this.ctx)                ; a tidy that was skipped (paused, unfocused) left it hidden
        try {
            this.chat.Check()
        } catch Any as e {
            this._Problem("chat", "ChatWatch: " App._ErrText(e))
        }
    }

    ; Fishing is running: ask it to yield between catches when a chat check is
    ; due (merchant.chatPollSec since the last one).
    _MaybeChatDue(now, cur) {
        if (cur.name != "fishing" || this.state.chatDue)
            return
        if !this._ChatWanted()
            return
        if (this._lastChat !== "" && now - this._lastChat < this._ChatPollMs())
            return
        this.state.chatDue := true
    }

    _ChatWanted() {
        if (!IsObject(this.chat) || !this._ChatOn() || this.state.rareActive || this._LimboMode())
            return false
        try {
            if !IsObject(this.calibrate.Rect("chat_rect"))
                return false                    ; not calibrated: ChatWatch would read nothing
        }
        return true
    }

    ; the chat is read for the merchants only (the Halloween boss / orb lines
    ; went with the hunting plugin, 2026-11-28)
    _ChatOn() => this.cfg.Get("merchant.enabled", 1) ? true : false

    _ChatPollMs() {
        s := this.cfg.Get("merchant.chatPollSec", ChatWatch.DefaultPollSec)
        if (!IsNumber(s) || s < 1)
            s := ChatWatch.DefaultPollSec
        return Round(s * 1000)
    }

    _OnChatMerchant(name) {
        if !this.cfg.Get("merchant.enabled", 1)  ; merchants off: no visits
            return
        if IsObject(this.merchant)
            try this.merchant.Notify(name)
    }

    _Focus() {
        try return this.roblox.Focus() ? true : false
        return false
    }

    ; Roblox in front and staying there. Record / Test minimize the
    ; dashboard first, and Windows hands the focus to the next window a
    ; moment AFTER _Focus returned (2026-10-27: the browser took it, so every
    ; Record / Test stopped at once with "Roblox lost focus" before Sailor
    ; was equipped). -> true when Roblox is still active after the settle.
    static FocusSettleMs := 500
    static FocusTries := 3
    _FocusSettled() {
        Loop App.FocusTries {
            if !this._Focus()
                return false
            this._sleepFn.Call(App.FocusSettleMs)
            if this._Active()
                return true
        }
        return false
    }

    ; Shift lock off (Input.ShiftLock: only toggles when on; never clicks).
    ; Best effort; only with Roblox in front (it moves the mouse and taps
    ; Left Shift). No ctx on stop: the stopped ctx would refuse it.
    ; -> false only when it was tried and not confirmed off (or stopped).
    _ShiftOff(ctx := "") {
        try {
            if (this._Active() && HasMethod(this.input, "ShiftLock"))
                return this.input.ShiftLock(false, "", ctx) ? true : false
        }
        return true
    }

    ; Roblox is the foreground window.
    _Active() {
        try {
            if HasMethod(this.roblox, "IsActive")
                return this.roblox.IsActive() ? true : false
            h := this.roblox.Hwnd()
            return (h && WinActive("ahk_id " h)) ? true : false
        }
        return false
    }

    _RecoveryOn() => IsObject(this.recovery) && this.cfg.Get("recovery.enabled", 1)

    ; RecoveryTask has a rejoin waiting (disconnect screen seen, ghost server,
    ; locked mouse) that it can do (link ok).
    _RejoinWaiting() {
        if !(this._RecoveryOn() && HasMethod(this.recovery, "Rejoining"))
            return false
        try return this.recovery.Rejoining(this.state) ? true : false
        return false
    }

    ; Paused by the macro itself (focus / window), never by F2: Roblox closed
    ; or a rejoin is waiting -> resumed so recovery rejoins (live 2026-11-16:
    ; a crash left it paused for hours). No screen read here: Roblox is not
    ; in front, an OCR would read whatever is.
    _MaybeAutoResume(win) {
        if this._handPause || !this.ctx.IsPaused() || this.ctx.IsStopped() || IsObject(this._running)
            return
        if !(this._pauseReason = App.Msg["unfocused"][1] || this._pauseReason = App.Msg["notfs"][1] || this._pauseReason = App.Msg["missing"][1])
            return
        if !((win = "missing" && this._RejoinReady()) || this._RejoinWaiting())
            return
        this.Log("Resumed: Roblox " (win = "missing" ? "closed" : "needs a rejoin") " while paused (" this._pauseReason "), auto-rejoin takes over")
        this._pauseReason := ""
        this.ctx.Resume()
    }
    ; Roblox closed at F1 / F2: auto-rejoin can open the private server (on,
    ; with a usable link). Before, Start paused ("Roblox not found") and F2
    ; was refused until Roblox was opened by hand (live 2026-11-11: Roblox
    ; had closed after a rejoin).
    ; A daily quest's "Use N <potion>": the name as read -> the potions.json
    ; id with the same canonical name, queued on the potion task (only when
    ; potion use is set up). -> true when queued.
    _PotionQuest(potion, n) {
        if !IsObject(this.potions) {
            this.Log("Potions: '" potion "' for a daily quest not used: potion use is not set up (Potions page)")
            return false
        }
        want := PotionSafety.Canon(potion), id := ""
        try for e in this.cfg.Data("potions")["potions"] {
            if (e is Map && e.Has("name") && PotionSafety.Canon(e["name"]) == want) {
                id := (e.Has("id") && Trim(e["id"]) != "") ? Trim(e["id"]) : Trim(e["name"])
                break
            }
        }
        if (id = "") {
            this.Log("Potions: '" potion "' (a daily quest) is not in the potion list: not used")
            return false
        }
        this.potions.onQuestDropped := () => this._taskMap["dailyquests"].Forget()
        return this.potions.QueueQuest(id, n)
    }

    _RejoinReady() => this._RecoveryOn() && RecoveryTask.LinkOk(Trim(String(this.cfg.Get("General.privateServer", ""))))

    ; Windowed Roblox (General.windowed=1, 2026-11-14): the window is used as
    ; the player sized it (never moved or resized); at Start the overlay
    ; moves off the game if it covers it.
    _WindowedStart() {
        Roblox.AllowWindowed := (this.cfg.Get("General.windowed", 0) = 1)
        try Calibrate.ScaleOverride := Calibrate.ScaleFromText(this.cfg.Get("General.displayScale", 0))
        if !(Roblox.AllowWindowed && Roblox.Hwnd())
            return
        if (Roblox.ClientOk() = "ok" && Roblox.Windowed && IsObject(this.overlay) && HasMethod(this.overlay, "AvoidRect"))
            try this.overlay.AvoidRect(Screen.cx, Screen.cy, Screen.cw, Screen.ch)
    }

    ; "ok" | "missing" | "notfs" (minimized / unusable window). "ok" also refreshes
    ; Screen's mapping to the client (Roblox.ClientOk) and logs the display
    ; once per change.
    _Window() {
        try {
            if !this.roblox.Hwnd()
                return "missing"
            win := this.roblox.ClientOk()
            if (win = "ok")
                this._DisplayCheck()
            return win
        }
        return "missing"
    }

    ; Self-check line (client size, DPI scale, mapping) when it changes, and
    ; the status note when the size is not the verified 2560x1440.
    _DisplayCheck() {
        if !HasMethod(this.roblox, "Describe")
            return
        d := this.roblox.Describe()
        if (d != this._displayLogged) {
            this._displayLogged := d
            this.Log("Display: " d)
        }
        this._display := this.roblox.Verified() ? "" : "Roblox " this.roblox.SizeText() ": " Screen.NotTestedNote
    }

    ; Below 2560x1440 Roblox's chat keeps its pixel size and covers the left
    ; menu (Aura Storage / Collections): ChatGuard hides it right before such
    ; a click and _Tidy opens it again, so merchants work there too (the old
    ; "turn Merchants off" warning is gone, 2026-11-11).

    ; ---- log events -------------------------------------------------------------

    ; LogWatch.Poll -> routed events. Also the PotionsTask poll callback.
    PollLogs() {
        if this._polling
            return 0
        this._polling := true
        n := 0
        try {
            for ev in this.lw.Poll() {
                this.RouteEvent(ev)
                n++
            }
        } catch Any as e {
            this._Problem("logwatch", "LogWatch: " App._ErrText(e))
        } finally {
            this._polling := false
        }
        if (this._started && !this._limboChecked) {
            this._limboChecked := true
            this._LimboRestore()
        }
        return n
    }

    RouteEvent(ev) {
        try {
            type := ev["type"]
            if (type = "biome" || type = "aura" || type = "roll") {
                prev := this.state.biome
                this.be.Handle(ev)
                if (type = "biome" && this.state.biome != prev)
                    this._PluginCall("OnBiome", this.state.biome, prev)
            } else if (type = "merchant") {
                live := ev.Has("live") && ev["live"] is Integer && ev["live"] = 1
                if (live && IsObject(this.merchant))
                    this.merchant.OnLogEvent(ev)
            } else if (type = "join") {
                this._OnJoin(ev)
            }
        } catch Any as e {
            this._Problem("route", "Event handling failed: " App._ErrText(e))
        }
    }

    ; A plugin (PluginApi.HoldRejoin, e.g. a plugin that moves the player)
    ; joined someone's server: for ms the join is not a ghost server (no
    ; auto-rejoin of the private one). 0 ends it.
    HoldGhost(ms) {
        this._ghostHoldUntil := ms > 0 ? this.Now() + ms : 0
        if (ms > 0)
            this.state.ghost := false
    }

    ; ---- PluginApi's calls into the macro (PluginHost.AppCall) ----------------

    ; StopTask: the running task halts at its next checkpoint, held keys go up
    ; (when the macro is started; a stopped macro has no task to stop)
    PluginStopTask() {
        if !this.IsStarted()
            return false
        try this.ctx.RequestPreempt(true)
        try this.input.ReleaseAll()
        return true
    }
    ; BackToPrivate: in someone else's server now -> recovery joins the private one
    PluginBackToPrivate() {
        this.HoldGhost(0)
        if (this._joinKind != "other")
            return false
        this.state.ghost := true
        return true
    }
    PluginRepath() {
        this.state.needRepath := true
        return true
    }
    PluginRareHere() => (this.state.rareActive && !this.state.ghost) ? true : false

    ; ---- macro control for plugins (PluginApi.Start / Stop / Resume / Status /
    ; Daily / Shot / LogTail). 2026-12-08: the Discord remote became a file
    ; players drop into plugins\ (addons\DiscordControl.ahk), which only has
    ; the plugin API; Start / Resume bring Roblox to the front first, as F1 does.
    PluginStart() {
        stopSerial := this._stopSerial
        try this._FrontRoblox()
        return this.Start(false, stopSerial) ? true : false
    }
    PluginStop(why := "plugin") => this.Stop(why) ? true : false
    PluginResume() {
        try this._FrontRoblox()
        return this.Resume() ? true : false
    }
    PluginStatus() => {started: this._started ? true : false
        , paused: (this._started && this.ctx.IsPaused()) ? true : false
        , why: this._pauseReason, task: IsObject(this._running) ? this._running.name : ""
        , biome: this.state.biome, rare: this.state.rareActive ? true : false
        , upMs: this._started ? this.Now() - this._startedAt : 0}
    PluginDaily() => this.HasOwnProp("daily") ? this.daily : ""
    PluginShot() {
        path := ""
        try path := Screenshot.Capture(this.roblox.Hwnd())
        return (path != "" && FileExist(path)) ? path : ""
    }
    ; the last n lines of the log view, private links and secrets scrubbed
    PluginLogTail(n := 10) {
        lines := []
        try {
            for ln in StrSplit(RTrim(this.dash.LogText(), "`r`n"), "`n")
                lines.Push(RTrim(ln, "`r"))
        }
        t := ""
        i := Max(1, lines.Length - Max(1, Integer(n)) + 1)
        while (i <= lines.Length)
            t .= lines[i] "`n", i++
        return UiLogic.Scrub(t, this._Secrets(), true)
    }

    ; The aura equipped now, from the Roblox log (ObbyTask's Sailor swap).
    _AuraNow() {
        this.PollLogs()
        lw := this.lw
        return {known: IsObject(lw) && HasProp(lw, "AuraKnown") && lw.AuraKnown, name: IsObject(lw) && HasProp(lw, "CurrentAura") ? lw.CurrentAura : ""}
    }

    ; A join (live, or the last one at startup): a teleport / public join is a
    ; ghost server (RecoveryTask rejoins the private server), a private one
    ; clears it. A live join quiets aura clips for Auras.JoinQuietMs (the new
    ; client's first "Equipped" line is no roll).
    _OnJoin(ev) {
        if (ev.Has("live") && ev["live"])
            Auras.Quiet(Auras.JoinQuietMs)
        this._joinKind := ev["name"]
        this._LimboJoin(ev)
        d := RecoveryTask.GhostDecision(ev["name"], this.state, this.cfg)
        ; a server a plugin joined (HoldGhost): no rejoin until the hold ends
        if (d = "ghost" && this.Now() < this._ghostHoldUntil) {
            this.Log("In a server a plugin joined: no rejoin of the private server for now")
            d := ""
        }
        if (d = "clear") {
            this.state.ghost := false
        } else if (d = "ghost" && !this.state.ghost) {
            this.state.ghost := true
            ; recovery off with a private server set: not rejoined, so the
            ; island tasks would run in the wrong server: paused with why
            ; (2026-11-20 live: tasks ran in a server that was not the private one)
            link := Trim(String(this.cfg.Get("General.privateServer", "")))
            if (!this._RecoveryOn() && RecoveryTask.LinkOk(link) && this._started && !this._idle) {
                this.Log("Ghost server: you are not in your private server and recovery is off")
                this._PauseFor("notprivate")
            } else
                this.Log("Ghost server: the game moved you to a server your friends can't join; rejoining your private server")
        }
    }

    ; THE LIMBO across restarts (live 2026-11-20 16:16): the Portable Crack
    ; takes the player to THE LIMBO inside the same server (Workspace
    ; .GlobalRolls.Limbo; no join in the Roblox log), so after a Stop + Start
    ; or an app restart nothing in the log says the player is still there:
    ; with Limbo switched off the macro ran quests and the obby in
    ; it. inLimbo is kept in logs\limbo_session.flag with the Roblox session
    ; it was set in (log file + last join): the first poll after Start puts
    ; it back while that session goes on (Limbo on: waits by Eden; Limbo off:
    ; LimboTask rejoins Sol's Island first, only limbo / recovery run until
    ; then). Any new join is a fresh server on Sol's Island: cleared.
    _LimboFlag() => this._limboFlagPath != "" ? this._limboFlagPath : this.root "\logs\limbo_session.flag"

    ; One ReelTrace for the run (the last reels survive the fishing task being
    ; rebuilt): logs\reel_trace.log, packed into the support zip.
    _ReelTrace() {
        if !this.HasOwnProp("_reelTraceObj")
            this._reelTraceObj := ReelTrace(this.root "\logs\reel_trace.log")
        return this._reelTraceObj
    }

    ; the Roblox session now: "<log file name>|<ts of its last join>" or ""
    _LimboKey() {
        k := ""
        if (IsObject(this.lw) && HasMethod(this.lw, "JoinKey"))
            try k := String(this.lw.JoinKey())
        return k
    }

    _LimboRestore() {
        f := this._LimboFlag(), mark := ""
        try mark := Trim(FileRead(f, "UTF-8"), " `t`r`n")
        key := this._LimboKey()
        if (mark != "" && key != "" && mark == key) {
            this._limboMarked := true
            if !this.state.inLimbo {
                this.state.inLimbo := true
                off := !this.cfg.Get("Limbo.enabled", 0)
                this.Log("Limbo: still in THE LIMBO (the Portable Crack was used in this Roblox session, no rejoin since)"
                    . (off ? ": Limbo is off, so the macro rejoins Sol's Island first" : ": waiting by Eden"))
            }
            return
        }
        if (mark != "")
            try FileDelete(f)
        this._limboMarked := false
        ; kept in memory from the last run, but Roblox joined again since
        if (this.state.inLimbo && mark != "" && key != "") {
            this.state.inLimbo := false
            this.Log("Limbo: Roblox joined a server since THE LIMBO: on Sol's Island")
        }
    }

    ; the flag follows state.inLimbo (only once the first poll restored it)
    _LimboSync() {
        if (!this._limboChecked || this._limboMarked == (this.state.inLimbo ? true : false))
            return
        f := this._LimboFlag()
        if this.state.inLimbo {
            key := this._LimboKey()
            if (key = "")
                return
            try {
                DirCreate(RegExReplace(f, "\\[^\\]+$"))
                if FileExist(f)
                    FileDelete(f)
                FileAppend(key, f, "UTF-8")
                this._limboMarked := true
            }
        } else {
            try FileDelete(f)
            this._limboMarked := false
        }
    }

    ; A new join (live) is a fresh server on Sol's Island: never THE LIMBO.
    ; The backfilled last join at Start is _LimboRestore's.
    _LimboJoin(ev) {
        if !(ev.Has("live") && ev["live"])
            return
        if (IsObject(this.recovery) && HasMethod(this.recovery, "OnJoin"))
            try this.recovery.OnJoin()
        if this.state.inLimbo {
            this.state.inLimbo := false
            this.Log("Limbo: Roblox joined a server: on Sol's Island")
        }
        this._LimboSync()
    }

    ; ---- status -----------------------------------------------------------------

    _TrackLoops() {
        n := this.state.fishLoops
        d := n - this._lastLoops
        if (d > 0 && d <= 3)        ; bigger jumps are the repath shortcut, not catches
            this._loops += d
        this._lastLoops := n
    }

    ; Home's NEXT UP (idea 8, 2026-11-13): the soonest timed task while
    ; running -> "Quests in 12 min" / "Obby now" / "" (stopped, none on)
    NextUp() {
        if (!this._started || this._idle)       ; idle mode runs no timed task
            return ""
        now := this.Now()
        best := "", bestMs := -1
        ; t[5]: the switch's default, as the task reads it (quests on: a
        ; missing key never showed Quests here, audit 2026-11-20)
        for t in [["quests", "Quests", "quests.enabled", "questIntervalMs", 1], ["obby", "Obby", "Obby.enabled", "obbyIntervalMs", 0]] {
            if !(this._taskMap.Has(t[1]) && this.cfg.Get(t[3], t[5]))
                continue
            ms := this.state.lastRun.Has(t[1]) ? Max(0, this.state.lastRun[t[1]] + this.state.%t[4]% - now) : 0
            if (bestMs < 0 || ms < bestMs)
                best := t[2], bestMs := ms
        }
        if (this._taskMap.Has("memorymatch") && this.cfg.Get("MemoryMatch.enabled", 0)) {
            ms := 0
            try {
                if (!this.HasOwnProp("_mmNext") || A_TickCount - this._mmNext.at > 30000)
                    this._mmNext := {at: A_TickCount, v: this._taskMap["memorymatch"].NextTry()}
                nt := this._mmNext.v
                if (nt != "")
                    ms := Max(0, DateDiff(nt, A_Now, "Seconds") * 1000)
            }
            if (bestMs < 0 || ms < bestMs)
                best := "Memory Match", bestMs := ms
        }
        if (bestMs < 0)
            return ""
        if (bestMs < 60000)
            return best " now"
        m := bestMs // 60000
        return best " in " (m < 60 ? m " min" : (m // 60) "h " Mod(m, 60) "m")
    }

    ; Dev copy only (Help > Dev tools, [Dev] dim / dimPct): every monitor
    ; dimmed while the macro runs, undimmed when it pauses or stops. The dim
    ; is invisible to the screen reads and recordings (ScreenDim); where
    ; Windows cannot hide it from them nothing is dimmed. -> ScreenDim.Last
    ; ("" when the dim does not apply here: tests, not the dev copy)
    _dimDev := ""
    _dimNoted := false
    _DimSync(running) {
        if !this._fixOn                         ; the real app only (never in tests)
            return ""
        if (this._dimDev = "")
            this._dimDev := Updater.IsDevCopy(this.root) ? 1 : 0
        if !this._dimDev
            return ""
        on := running && this.cfg.Get("Dev.dim", 0)
        r := ""
        try r := ScreenDim.Apply(on, this.cfg.Get("Dev.dimPct", 95))
        if (r != "unsupported")
            this._LightsSync(on && this.cfg.Get("Dev.lights", 1))
        if (r = "unsupported" && !this._dimNoted) {
            this._dimNoted := true
            this.Log("Dim screens: this Windows cannot hide the dim from screen captures, so the screens stay bright (the reads would see it)")
        }
        return r
    }

    ; Dev copy: iCUE lights follow the dim via the local helper. It runs as
    ; the macro itself (an elevated client times out on iCUE). The flag tells
    ; it to fade back up and return control to iCUE. MSI brightness changes
    ; can reset the Mystic Light preset, so leave those lights to MSI.
    _lightsOn := false
    _LightsSync(on) {
        if (on = this._lightsOn)
            return
        dir := this.root "\dev\lights"
        exe := dir "\MoontideLights.exe"
        if !FileExist(exe)
            return
        this._lightsOn := on
        flag := dir "\lights_up.flag"
        if on {
            try FileDelete(flag)
            try Run('"' exe '" cue 10', dir, "Hide")
            this.Log("PC lights: iCUE fade requested")
        } else {
            try FileAppend("", flag)
            this.Log("PC lights: iCUE restore requested")
        }
    }

    _Status() {
        st := !this._started ? "Stopped" : this.ctx.IsPaused() ? "Paused" : "Running"
        this._DimSync(st = "Running")
        if (this._pauseReason != "")
            task := this._pauseReason
        else if IsObject(this._running)
            task := StrTitle(this._running.name)
        else
            task := this._started ? this._note : ""
        if (this._display != "" && (task = "" || task = "Idle" || SubStr(task, 1, 8) = "Waiting:"))
            task := (task = "" ? "" : task ". ") this._display
        up :=this._started ? this.Now() - this._startedAt : this._uptime
        biome := this.state.biome
        rare := this.state.rareActive ? true : false
        stats := (this.state.HasProp("stats") && this.state.stats is Map) ? this.state.stats : Map()
        for u in this.ui {
            try u.SetStatus(st, task, biome, rare, up, this._loops)
            if HasMethod(u, "SetNext")
                try u.SetNext(this.NextUp())
            if HasMethod(u, "SetStats")            ; Dashboard Home tiles (cheap when unchanged)
                try u.SetStats(stats)
        }
    }

    ; Every log line also goes to <root>\logs\macro.log (date, time, secrets
    ; scrubbed): the dashboard keeps its log only in memory, so after a bad
    ; run there was nothing to read back (2026-10-27). Moved to
    ; macro.old.log past LogFileMax. A line that cannot be written (another
    ; program holds the file without write sharing, e.g. Git Bash tail -F) is
    ; kept and written with the next line, up to LogPendingMax characters
    ; (oldest dropped), so a lock never loses the run's log (2026-11-10).
    static LogFileMax := 1048576
    static LogPendingMax := 262144
    _logPending := ""
    _LogFile(text) {
        if (this.root = "")
            return
        line := ""
        try line := FormatTime(, "yyyy-MM-dd ") UiLogic.LogLine(text, this._Secrets()) "`n"
        this._logPending .= line
        if (StrLen(this._logPending) > App.LogPendingMax)
            this._logPending := SubStr(this._logPending, -App.LogPendingMax)
        try {
            dir := this.root "\logs"
            if !DirExist(dir)
                DirCreate(dir)
            path := dir "\macro.log"
            if (FileExist(path) && FileGetSize(path) > App.LogFileMax)
                FileMove(path, dir "\macro.old.log", 1)
            FileAppend(this._logPending, path, "UTF-8")
            this._logPending := ""
        }
    }

    Log(text) {
        this._LogFile(text)
        this._FixCheck(text)
        if (this.ui.Length = 0) {
            if (this._early.Length < 100)
                this._early.Push(text)
            return
        }
        for u in this.ui
            try u.Log(text)
    }

    ; ---- fix-it cards (idea 10, 2026-11-13) ----

    ; Rare setup checks run at Start and on relevant saves, so silence alone
    ; can't tell us the user repaired the potion settings.
    _CheckRarePotionSetup() {
        if !(this._started && !this._idle) && !this.fixit.shown.Has("potionsetup")
            return
        if !HasMethod(this.potions, "CheckRareSetup") || this.potions.CheckRareSetup()
            return
        c := this._fixCard
        if IsObject(c) && c.rule.key = "potionsetup" {
            try c.Destroy()
            this._fixCard := ""
        }
        this.fixit.Forget("potionsetup")
    }

    ; a log line that makes a FixIt rule trip -> its card (no focus taken)
    _FixCheck(text) {
        if !(this._fixOn && IsObject(this.fixit) && IsObject(this.dash))
            return
        r := ""
        try r := this.fixit.Seen(text, this.Now())
        if !IsObject(r)
            return
        try this._fixCard.Destroy()
        try {
            this._fixCard := FixCard(r, Map("page", (n) => this._FixPage(n), "act", (a) => this._FixAct(a)
                , "zip", () => this._FixZip(), "dismiss", (k) => (this.fixit.Dismiss(k), this._fixCard := "")))
            this._fixHid := false
            this._FixCardPlace()
        }
    }

    ; ---- package B (2026-11-20): the fix card off the game, the stuck-UI escape ----

    static FixQuietMs := 10 * 60000      ; the card's line not seen for this long: the problem is gone, card closed
    ; only rules whose line keeps coming while the problem lasts (a missing
    ; link or calibration is logged once and stays a problem)
    static FixAutoClose := Map("shift", 1, "focus", 1, "notfs", 1, "inventory", 1, "rejoins", 1)
    static UiRejoinGapMs := 20 * 60000   ; stuck-UI rejoins at most this often (a misread must not rejoin all night)

    ; Start: the last run's card closed (FixIt.Reset lets it come back), the
    ; stuck-UI streak cleared.
    _StuckUiStart() {
        try this._fixCard.Destroy()
        this._fixCard := ""
        UiStuck.Reset()
        this._uiStuckTold := false
    }

    ; The card where it covers no game (FixCard.Spot); with no room it is
    ; hidden while the macro runs and shown when paused or stopped.
    _FixCardPlace() {
        c := this._fixCard
        if !IsObject(c)
            return
        running := this._started && !this.ctx.IsPaused() && !this.ctx.IsStopped()
        w := Theme.Dpi(FixCard.W), h := Theme.Dpi(FixCard.H)
        mons := []
        Loop MonitorGetCount() {
            MonitorGetWorkArea(A_Index, &l, &t, &r, &b)
            mons.Push({l: l, t: t, r: r, b: b})
        }
        MonitorGetWorkArea(MonitorGetPrimary(), , , &pr, &pb)
        pref := FixCard.Pos(pr, pb)
        game := ""
        if (running && Roblox.Hwnd() && Screen.cw > 0)
            game := {x: Screen.cx, y: Screen.cy, w: Screen.cw, h: Screen.ch}
        p := FixCard.Spot(w, h, game, mons, pref)
        if IsObject(p) {
            c.ShowAt(p.x, p.y)
            this._fixHid := false
            return
        }
        c.Hide()
        if !(this.HasOwnProp("_fixHid") && this._fixHid) {
            this._fixHid := true
            this.Log("fix card '" c.rule.title "' waits until the macro pauses or stops (it would cover the game)")
        }
    }

    ; ServiceTick: placed again (pause, stop, a moved window), and closed
    ; once its line has not come back for FixQuietMs.
    _FixCardTick() {
        c := this._fixCard
        if !IsObject(c)
            return
        q := this.fixit.QuietFor(c.rule.key, this.Now())
        ; its pause still on: "Paused: ..." is logged once per pause, so the
        ; line is quiet while the problem lasts (bug hunt 2026-11-27: the
        ; window card closed after 10 min, Roblox still minimized)
        k := c.rule.key, pr := this._pauseReason
        if ((k = "notfs" && pr = App.Msg["notfs"][1]) || (k = "focus" && pr = App.Msg["unfocused"][1])) {
            this._FixCardPlace()
            return
        }
        if (App.FixAutoClose.Has(c.rule.key) && q >= App.FixQuietMs) {
            try c.Destroy()
            this._fixCard := ""
            this.fixit.Forget(c.rule.key)
            this.Log("fix card '" c.rule.title "' closed: the problem has not shown for " App.FixQuietMs // 60000 " min")
            return
        }
        this._FixCardPlace()
    }

    ; After every task: UiStuck.TripAt game windows in a row did not read
    ; (Aura Storage, inventory, aura search, a Memory Match board left
    ; open) -> the recovery task rejoins, at most once per UiRejoinGapMs.
    ; Live 2026-11-20: a board left open locked the macro out 00:12-06:39.
    _UiStuckCheck() {
        if (!UiStuck.Due() || this.ctx.IsStopped() || this.ctx.IsPaused())
            return
        if !(this._RecoveryOn() && HasMethod(this.recovery, "RequestUnlock")) {
            if !(this.HasOwnProp("_uiStuckTold") && this._uiStuckTold)       ; to Discord too (2026-11-26)
                this._Error("the game's windows look stuck (" UiStuck.Text() "); auto-rejoin is off, so nothing clears them: close them in Roblox or rejoin")
            this._uiStuckTold := true
            UiStuck.Reset()
            return
        }
        now := this.Now()
        if (this.HasOwnProp("_uiRejoinAt") && now - this._uiRejoinAt < App.UiRejoinGapMs)
            return
        if !this.recovery.RequestUnlock(UiStuck.Text())
            return                              ; a rejoin is already asked for
        this._uiRejoinAt := now
        this.Log("the game's windows look stuck (" UiStuck.Text() "): rejoining to clear them")
        UiStuck.Reset()
        this._holdUntil := now
    }

    _FixPage(name) {
        i := Dashboard.PageIndex(name)
        if !i
            return
        try this.dash.Show()
        this.dash.SelectPage(i)
    }

    ; "Fix it for me" -> a line for the card
    _FixAct(act) {
        if (act = "fullscreen") {
            if !WinExist("ahk_exe RobloxPlayerBeta.exe")
                return "Roblox is not open."
            if (this._Window() != "notfs")
                return "The Roblox window is fine now: press F2 (or F1)."
            try {
                if DllCall("IsIconic", "Ptr", WinExist("ahk_exe RobloxPlayerBeta.exe"), "Int") {
                    WinRestore("ahk_exe RobloxPlayerBeta.exe")
                    WinActivate("ahk_exe RobloxPlayerBeta.exe")
                    return "Restored the Roblox window. Press F2 (or F1)."
                }
                WinActivate("ahk_exe RobloxPlayerBeta.exe")
                WinWaitActive("ahk_exe RobloxPlayerBeta.exe", , 2)
                Sleep(250)
                ; F11 goes to whatever is in front: never press it elsewhere
                if !WinActive("ahk_exe RobloxPlayerBeta.exe")
                    return "Roblox did not come to the front. Click it and press F11."
                Send("{F11}")
                return "Pressed F11 in Roblox. When it is fullscreen, press F2."
            }
            return "Roblox did not come to the front. Click it and press F11."
        }
        return ""
    }

    _FixZip() {
        r := this.OnLogBundle(false)
        if !(IsObject(r) && r.ok)
            return "Not made: " (IsObject(r) ? r.msg : "the macro is not ready")
        try Run('explorer.exe /select,"' r.path '"')
        return "Made " RegExReplace(r.path, "^.*\\") ": send it to whoever helps you."
    }

    _Send(ev, title, desc, color, fields := "") {
        if IsObject(this.wh)
            try this.wh.Send(ev, title, UiLogic.Scrub(desc, this._Secrets(), true), color, {fields: this._ScrubFields(fields)})
    }

    _Broadcast(title, desc, color, fields := "") {
        if IsObject(this.wh)
            try this.wh.Broadcast(title, UiLogic.Scrub(desc, this._Secrets(), true), color, {fields: this._ScrubFields(fields)})
    }

    _ScrubFields(fields) {
        if !(fields is Array)
            return ""
        out := []
        sec := this._Secrets()
        for f in fields
            out.Push(Webhook.Field(Webhook._Opt(f, "name", ""), UiLogic.Scrub(String(Webhook._Opt(f, "value", "")), sec, true)
                , Webhook._Opt(f, "inline", false)))
        return out
    }

    ; The stop message (the owner's pick of five designs, 2026-12-23: the old
    ; one field per number filled the screen): the time and reason in the
    ; title, then Fishing / Selling / World columns and one line for the rest.
    static _StopTitle(upMs, why) => "Macro stopped " Chr(0xB7) " " App._Duration(upMs) " " Chr(0xB7) " " why

    ; "" when nothing ran (state.stats, reset on Start); zero lines are left
    ; out, except lost and the catch rate once anything was reeled.
    _StopFields(upMs) {
        st := (this.state.HasProp("stats") && this.state.stats is Map) ? this.state.stats : Map()
        if !this._loops && upMs <= 0 && st.Count = 0
            return ""
        g := (k) => st.Has(k) ? st[k] : 0
        join := (rows, sep) => (out := "", this._JoinInto(&out, rows, sep, g), out)
        caught := g("fishCaught"), lost := g("fishFailed")
        fish := ""
        if (caught + lost > 0)
            fish := App._Num(caught) " caught`n" App._Num(lost) " lost (" Round(100 * caught / (caught + lost)) "%)`n"
        fish .= App._Num(this._loops) " loops"
        sell := join([["sells", "", " trips"], ["fishTypesSold", "", " types"], ["fishCoins", "+", " coins"]], "`n")
        world := join([["biomes", "", " biomes"], ["rareBiomes", "", " rare"], ["runs.merchant", "", " merchant"]], "`n")
        also := join([["runs.potions", "", " potion"], ["runs.craft", "", " craft"], ["runs.quests", "", " quest"]
            , ["falseBites", "", " false bites"], ["repaths", "", " re-walks"]], " " Chr(0xB7) " ")
        ; an empty value drops its field (Webhook._NormFields)
        return [Webhook.Field(Emoji.Fish " Fishing", fish), Webhook.Field(Emoji.Money " Selling", sell)
            , Webhook.Field(Emoji.Globe " World", world), Webhook.Field(Chr(0x1F527) " Also", also, false)]
    }

    _JoinInto(&out, rows, sep, g) {
        for r in rows
            if g(r[1])
                out .= (out = "" ? "" : sep) r[2] App._Num(g(r[1])) r[3]
    }

    ; no sleep and no screen off during a run (ES_CONTINUOUS | SYSTEM |
    ; DISPLAY): a laptop left alone slept through waits and rejoins
    static KeepAwake(on) => DllCall("SetThreadExecutionState", "UInt", on ? 0x80000003 : 0x80000000)

    ; 3725000 -> "1h 2m 5s"
    static _Duration(ms) {
        s := Max(0, Integer(ms // 1000))
        h := s // 3600, m := Mod(s // 60, 60), sec := Mod(s, 60)
        return (h ? h "h " : "") ((h || m) ? m "m " : "") sec "s"
    }

    ; 1234567 -> "1,234,567"
    static _Num(n) {
        t := String(Integer(n)), out := ""
        while (StrLen(t) > 3)
            out := "," SubStr(t, -3) out, t := SubStr(t, 1, StrLen(t) - 3)
        return t out
    }


    ; The start message, small like the stop one (2026-12-26): the route and
    ; the potion mode in the title, what runs in four fields.
    static StartTitle(cfg) => Emoji.Moon " " Brand.Name " started " Chr(0xB7) " " (cfg.Get("General.vip", 1) ? "VIP" : "Standard")
        . " " Chr(0xB7) " potions " (cfg.Get("General.dryRun", 1) ? "dry run" : "LIVE")

    static StartFields(cfg) {
        lines := (arr, sep := "`n") => (out := "", App._JoinText(&out, arr, sep), out)
        fish := "off"
        if cfg.Get("General.fishing", 1)
            fish := cfg.Get("General.keepFish", 0) ? "keeps the fish" : "sells every " cfg.Get("General.sellEvery", 15)
                . (cfg.Get("General.sellAll", 1) ? "`nall fish" : "")     ; the sell's own default (FishLogic.Settings)
        buy := []
        if cfg.Get("Craft.enabled", 1)
            for p in StrSplit(cfg.Get("Craft.potions", "Lucky Potion"), ",", " `t")
                if (p != "")
                    buy.Push(p)
        if cfg.Get("Craft.daily", 0)
            buy.Push("Daily: 2 Bound, 1 Warp, 1 Heavenly")
        if cfg.Get("merchant.enabled", 1)
            buy.Push("Mari, Jester")
        ping := []
        if cfg.Get("General.everyonePing", 1)
            for b in StrSplit(cfg.Get("General.everyoneBiomes", BiomeEvents.EveryoneDefault), ",", " `t")
                if (b != "")
                    ping.Push(StrTitle(b))
        on := [], off := []
        for it in [["Quests", cfg.Get("quests.enabled", 1)], ["Auto-rejoin", cfg.Get("recovery.enabled", 1)]
            , ["Obby", cfg.Get("Obby.enabled", 0)], ["Memory match", cfg.Get("MemoryMatch.enabled", 0)]
            , ["Biome items", cfg.Get("BiomeItems.enabled", 0)]]
            (it[2] ? on : off).Push(it[1])
        if cfg.Get("Medal.enabled", 0)
            on.Push("Clips (" StrReplace(App._MedalDetail(cfg), "`n", ", ") ")")
        else
            off.Push("Clips")
        dot := " " Chr(0xB7) " "
        also := (on.Length ? Emoji.Check " " lines(on, dot) : "")
            . (on.Length && off.Length ? "`n" : "") (off.Length ? Emoji.Cross " " lines(off, dot) : "")
        ; an empty value drops its field (Webhook._NormFields)
        return [Webhook.Field(Emoji.Fish " Fishing", fish), Webhook.Field(Emoji.Cart " Buying", lines(buy))
            , Webhook.Field(Emoji.Megaphone " @everyone", lines(ping)), Webhook.Field(Chr(0x1F527) " Also", also, false)]
    }

    ; Big clickable invite line for an embed description (Discord does not
    ; render [text](url) links inside field values from webhooks).
    static DiscordLine => Emoji.Chat " [Join our Discord](" Brand.DiscordUrl ")"

    static _JoinText(&out, arr, sep) {
        for v in arr
            out .= (out = "" ? "" : sep) v
    }

    ; What the Medal clips field lists, from config: key, rare biomes, aura rule.
    static _MedalDetail(cfg) {
        key := Trim(cfg.Get("Medal.clipHotkey", "") != "" ? cfg.Get("Medal.clipHotkey", "") : cfg.Get("Medal.hotkey", ""))
        L := []
        a := Clip.App(cfg.Get("Medal.app", "medal"))
        L.Push(a.id = "other" ? "Other app" : a.name)       ; the clip app (2026-11-16)
        if (key = "")
            key := a.key
        if (key != "")
            L.Push("Key " key)
        if cfg.Get("Medal.onRareBiome", 1)
            L.Push("rare biomes")
        if cfg.Get("Medal.onRareAura", 0) {
            s := Chr(0x2265) " 1 in " Auras.Format(Auras.MinRarity(cfg))
            cats := ""
            for c in StrSplit(cfg.Get("Medal.auraAlwaysCategories", Auras.DefaultAlways), ",", " `t")
                cats .= (c = "" ? "" : (cats = "" ? "" : ", ") c)
            L.Push("auras " s (cats != "" ? " + " cats : ""))
        }
        out := ""
        for line in L
            out .= (out = "" ? "" : "`n") line
        return out
    }

    ; Dashboard > Webhooks "Test" (row i of the SAVED list). Sends one message
    ; to that webhook only: no mention, no @everyone, ignores its enabled box
    ; and event boxes. Blocks (<= 8 s) until delivered or failed. Returns the
    ; page-status text (scrubbed: never a URL).
    OnTestWebhook(i) {
        hooks := this.cfg.Webhooks()
        if !(IsInteger(i) && i >= 1 && i <= hooks.Length)
            return "Test not sent: this webhook row is not saved yet. Save first."
        h := hooks[i]
        name := (h.Has("name") && Trim(h["name"]) != "") ? Trim(h["name"]) : "row " i
        if !(h.Has("url") && UiLogic.IsWebhookUrl(h["url"]))
            return "Test not sent: " name " has no valid Discord webhook URL. Paste one and Save."
        res := {ok: -1, why: ""}
        try {
            this.wh.SendTo(h, Emoji.Check " Webhook test"
                , "## Connected`nIf you can read this, **" name "** works. Sent by the Test button; nothing is routed from it.`n## " App.DiscordLine, 0xF2A93B
                , {event: "test", done: (ok, why) => (res.ok := ok, res.why := why)})
            this.wh.Drain(8000)
        } catch Any as e {
            res.ok := 0
            res.why := App._ErrText(e)
        }
        if (res.ok = 1)
            msg := "Test sent to " name
        else if (res.ok = 0)
            msg := "Test failed for " name ": " res.why
        else
            msg := "Test queued for " name ", no answer yet (see the Log)"
        msg := UiLogic.Scrub(msg, this._Secrets())
        this.Log("Webhook test: " msg)
        return msg
    }

    _Error(text) {
        this.Log(UiLogic.Scrub(text, this._Secrets()))
        this._Send("errors", Brand.Name " error", text, 0xE74C3C)
    }

    ; Logs once per distinct text for a key (polling callers would spam).
    _Problem(key, text) {
        if (this._problems.Has(key) && this._problems[key] == text)
            return
        this._problems[key] := text
        this._Error(text)
    }

    _Secrets() {
        arr := []
        try {
            link := this.cfg.Get("General.privateServer", "")
            arr.Push(link)
            ; the share / link code alone is as secret as the whole link
            pos := 1
            while (pos := RegExMatch(link, "i)(?:code|privateServerLinkCode|linkCode)=([^&\s]+)", &m, pos)) {
                if (StrLen(m[1]) >= 6)
                    arr.Push(m[1])
                pos += m.Len
            }
        }
        try arr.Push(this.cfg.Get("Remote.token", ""))
        try {                                           ; secrets plugins handed in (PluginApi.Secret)
            if (this.HasOwnProp("plugins") && IsObject(this.plugins) && HasMethod(this.plugins, "Secrets"))
                for s in this.plugins.Secrets()
                    arr.Push(s)
        }
        try {
            for w in this.cfg.Webhooks()
                arr.Push(w["url"])
        }
        return arr
    }

    _DryRun() => this.cfg.Get("General.dryRun", 1) ? true : false

    static _ErrText(e) => (e is Error) ? e.Message : String(e)

    ; " (Obby.ahk:812 in _Swap, x)" for a code error, so a log line points at
    ; it (the message alone named no variable or line, 2026-11-10)
    static _ErrWhere(e) {
        if !(e is Error)
            return ""
        f := ""
        try SplitPath(e.File, &f)
        w := ""
        try w := (f != "" ? f ":" e.Line : "") (e.What != "" ? " in " e.What : "") (e.Extra != "" ? ", " SubStr(String(e.Extra), 1, 40) : "")
        return (w != "") ? " (" w ")" : ""
    }

    ; ---- dashboard callbacks ----------------------------------------------------

    OnSaved(page) {
        qi := this.cfg.Get("General.questIntervalMin", 30)
        if (IsInteger(qi) && qi > 0)
            this.state.questIntervalMs := qi * 60000
        this.state.obbyIntervalMs := Sched.ObbyIntervalFrom(this.cfg.Get("Obby.intervalMin", 10))
        if (page = "Craft")
            this._UseCalibration()
        ; fishing switched off while it runs: stop it now, not after the next
        ; sell (it only checks its switch before it starts; review)
        cur := this._running
        if (IsObject(cur) && cur.name = "fishing" && !cur.CanRun(this.state))
            this.ctx.RequestPreempt()
    }

    _UseCalibration() {
        try {
            this.calibrate.Use(this.root "\data\calibration.json", this.cfg)
            note := ""
            try note := this.calibrate.AutoNote
            if (note != "")
                this.Log("Calibration: " note)
        } catch Any as e {
            this._Error("Calibration: data\calibration.json could not be loaded (" App._ErrText(e) "); calibrated steps are skipped")
        }
    }

    ; ---- test events (dev only) --------------------------------------------------

    static TestBiome := "GLITCHED"
    static TestMerchant := "Mari"

    ; kind "biome" | "merchant" -> message for the UI (always a String).
    FakeEvent(kind) {
        if (this.cfg.Get("General.dryRun", 1) != 1)
            return this._TestRefused("dry run is OFF. Test events only run with dry run ON, so no potion can be used.")
        if !this._started
            return this._TestRefused("the macro is not running. Start it (F1) first; the scheduler handles the event.")
        if (kind = "biome" && this.state.rareActive)
            return this._TestRefused("a rare biome is active right now.")
        ts := "TEST-" FormatTime(, "yyyyMMddHHmmss") "-" Mod(this.Now(), 100000)
        prev := "", what := "", ev := ""
        switch kind {
            case "biome":
                prev := this.state.biome
                ev := Map("type", "biome", "name", App.TestBiome, "ts", ts, "live", 1, "test", 1)
                what := "fake " App.TestBiome " biome"
            case "merchant":
                ev := Map("type", "merchant", "name", App.TestMerchant, "ts", ts, "live", 1, "test", 1)
                what := "fake " App.TestMerchant " arrival"
            default:
                return this._TestRefused("unknown test event '" kind "'.")
        }
        this.Log("Test event: " what " (dry run)")
        this._testTag := true
        try {
            this.RouteEvent(ev)
        } finally {
            this._testTag := false
        }
        if (kind = "biome")
            this._fakeRestore := {biome: prev, ts: ts}
        return "Sent " what ". Webhooks are marked [TEST]."
    }

    ; Dev tools (2026-11-16): kind "aura" -> that alert sent to
    ; the webhook named hookName only, marked [TEST]; "disconnect" -> the
    ; running macro closes Roblox and rejoins (a real rejoin). -> message.
    FakeAlert(kind, hookName := "") {
        if (kind = "disconnect") {
            if !this._started
                return this._TestRefused("the macro is not running. Start it (F1) first.")
            if !(this._RecoveryOn() && HasMethod(this.recovery, "FakeDisconnect"))
                return this._TestRefused("auto-rejoin is off (Settings > General, Recovery).")
            if !this.recovery.FakeDisconnect()
                return this._TestRefused("auto-rejoin needs your private server link (Settings).")
            this.Log("Test event: fake disconnect (Dev tools)")
            return "Fake disconnect: the macro closes Roblox and rejoins your private server now. Watch the log."
        }
        hook := ""
        for w in this.cfg.Webhooks()
            if (w.Has("name") && w["name"] = hookName && w.Has("url") && Trim(w["url"]) != "")
                hook := w
        if !IsObject(hook)
            return this._TestRefused("pick a webhook with a saved URL first.")
        switch kind {
            case "aura":
                name := ""
                try name := this.be.AuraAlertTo(hook)
                if (name = "")
                    return this._TestRefused("no aura in data\auras.json is as rare as the alert's threshold.")
                return "Sent a fake rare aura alert (" name ") to " hookName "."
        }
        return this._TestRefused("unknown test event '" kind "'.")
    }

    _TestRefused(why) {
        msg := "Test event refused: " why
        this.Log(msg)
        return msg
    }

    ; After a fake rare biome: once its potion pass is over (not pending, not
    ; running), put the previous biome back with a silent non-live event.
    ; A real biome event since then (rareTs changed) -> nothing to restore.
    _MaybeRestoreFake() {
        if !IsObject(this._fakeRestore)
            return
        if this._PotionsBusy()
            return
        p := this.potions
        pending := false
        try pending := IsObject(p) && p.CanRun(this.state)
        if pending
            return
        this._RestoreFake(false)
    }

    _RestoreFake(force) {
        fr := this._fakeRestore
        if !IsObject(fr)
            return
        this._fakeRestore := ""
        if (String(this.state.rareTs) !== fr.ts)
            return                              ; a real biome event replaced the fake one
        b := (Trim(fr.biome) = "") ? "NORMAL" : fr.biome
        try this.be.Handle(Map("type", "biome", "name", b, "ts", "", "live", 0, "test", 1))
        this.Log("Test event: biome state restored to " b)
    }

    ; ---- routes ---------------------------------------------------------------

    ; Dashboard > Tools "Record". Blocks while recording (watches keys only).
    ; One route tool at a time: a Record started during a Test took over its
    ; F3 handle (review).
    OnRecordRoute(name) {
        if this._toolBusy
            return {ok: false, msg: "a route record / test is already running", steps: [], routes: ""}
        this._toolBusy := true
        try {
            return this._RecordRoute(name)
        } finally {
            this._toolBusy := false
        }
    }

    _RecordRoute(name) {
        if this._started
            this.Stop("recording a route")
        if IsObject(this._running)
            return {ok: false, msg: "the macro is still finishing a task; press Record again in a moment", steps: [], routes: ""}
        ; start exactly where playback starts: the macro's own respawn
        ; (Esc, R, Enter + Aura Collections, which re-aims the camera); a
        ; Limbo route has no respawn (Input.NoRespawn): only the re-aim
        ob := "", sw := ""
        if (this._Window() = "ok" && this._FocusSettled()) {
            ctx := App.RouteTestCtx(() => this._Active())
            this._testCtx := ctx
            ok := false
            ob := this._SailorTask(name)
            if IsObject(ob) {
                this.Log("Route recorder: equipping Sailor first (the obby is walked with it on)")
                try sw := ob.PutOnSailor(ctx)
                if (IsObject(sw) && !sw.ok)
                    this.Log("Route recorder: could not equip Sailor (" sw.why "): equip it yourself before pressing " RouteRecorder.Key)
            }
            if Input.NoRespawn.Has(name) {
                this.Log(name = "fisher_to_fishing"
                    ? "Route recorder: no respawn: stand at Captain Flarg (dialog closed); re-aiming the camera (Aura Collections)"
                    : "Route recorder: no respawn in THE LIMBO: stand where the Portable Crack puts you; re-aiming the camera (Aura Collections)")
                ok := true
                if HasMethod(this.input, "ReAim")
                    try ok := this.input.ReAim(ctx)
            } else {
                this.Log("Route recorder: respawning first, so the recording starts like playback does")
                try ok := this._recRespawnFn.Call(ctx)
            }
            this._testCtx := ""
            if ctx.stopped {
                this._SailorOwed(ob, sw, "Route recorder")
                return {ok: false, msg: "cancelled (F3)", steps: [], routes: ""}
            }
            if !ok
                this.Log("Route recorder: the respawn did not finish; respawn yourself (Esc, R, Enter) before pressing " RouteRecorder.Key)
            cam := Input.CameraSteps(name)
            if (ok && cam.Length && HasMethod(this.input, "PlayRoute")) {
                this.Log("Route recorder: camera top-down, like playback does")
                try this.input.PlayRoute(cam, ctx)
            }
            ; the obby's start alignment (Obby.align / alignOffset), as its runs play it
            al := IsObject(ob) ? ObbyTask.AlignSteps(this.cfg) : []
            if (ok && al.Length && HasMethod(this.input, "PlayRoute")) {
                this.Log("Route recorder: the obby's start alignment first, like its runs")
                try this.input.PlayRoute(al, ctx)
            }
        } else {
            this.Log("Route recorder: Roblox is not open, fullscreen and focused: no automatic respawn; respawn yourself before pressing " RouteRecorder.Key)
        }
        res := this._recordFn.Call(name, this.root "\data\routes.json")
        if (res.ok && IsObject(res.routes))
            try this.cfg.SetData("routes", res.routes)
        this.Log("Route recorder: " res.msg)
        if (IsObject(ob) && IsObject(sw) && sw.ok && !sw.had && this._FocusSettled()) {
            this.Log("Route recorder: putting your aura back")
            ctx := App.RouteTestCtx(() => this._Active())
            this._testCtx := ctx
            try ob.PutBack(ctx, sw)
            this._testCtx := ""
        }
        return res
    }

    ; Sailor was put on for a route tool that ended before PutBack (F3,
    ; Roblox lost focus): the obby keeps the aura to put back on its next run,
    ; and the user is told (review: it was silently lost).
    _SailorOwed(ob, sw, who) {
        if !(IsObject(ob) && IsObject(sw) && sw.ok && !sw.had)
            return
        try ob.Owe(sw)
        this.Log(who ": Sailor stays on; " (sw.prev != "" ? sw.prev : "no aura") " goes back on the next obby run (or put it back yourself)")
    }

    ; The obby task when route `name` is walked with Sailor on, else "".
    _SailorTask(name) {
        if (name != "obby" || !this._taskMap.Has("obby"))
            return ""
        t := this._taskMap["obby"]
        return HasMethod(t, "PutOnSailor") ? t : ""
    }

    ; Dashboard > Tools "Test". Blocks while walking. -> {ok, msg}
    OnTestRoute(name) {
        if this._toolBusy
            return {ok: false, msg: "a route record / test is already running"}
        this._toolBusy := true
        try {
            return this._TestRoute(name)
        } finally {
            this._toolBusy := false
        }
    }

    _TestRoute(name) {
        if this._started
            this.Stop("testing a route")
        if IsObject(this._running)
            return {ok: false, msg: "the macro is still finishing a task; press Test again in a moment"}
        if IsObject(this._testCtx)
            return {ok: false, msg: "a route test is already running"}
        steps := this._RouteSteps(name)
        if !(steps is Array)
            return {ok: false, msg: steps}
        steps := Input.WithCamera(name, steps)          ; e.g. top-down for limbo_eden
        win := this._Window()
        if (win != "ok")
            return {ok: false, msg: (win = "notfs") ? "the Roblox window can't be used (minimized, too small or off the screen)" : "Roblox is not open"}
        if !this._FocusSettled()
            return {ok: false, msg: "Roblox did not take focus; click into it and press Test again"}
        key := RouteRecorder.InteractKey(name)
        ctx := App.RouteTestCtx(() => this._Active())
        this._testCtx := ctx
        this._ShiftOff(ctx)
        this._walkName := name
        ob := this._SailorTask(name)
        sw := ""
        this.Log("Route test '" name "': respawning, then walking " steps.Length " steps (F3 stops)")
        try {
            why := ""
            if IsObject(ob) {
                ; walked as it plays: with Sailor on (it walks on water)
                this.Log("Route test 'obby': equipping Sailor first")
                sw := ob.PutOnSailor(ctx)
                if !sw.ok
                    why := (sw.why = "stopped") ? "" : "could not equip Sailor: " sw.why
            }
            if (why = "" && !ctx.ShouldStop())
                why := this._walkFn.Call(steps, key, ctx)
        } catch Any as e {
            why := App._ErrText(e)
        } finally {
            if (IsObject(ob) && IsObject(sw) && sw.ok && !ctx.ShouldStop()) {
                try ob.PutBack(ctx, sw)
            } else {
                this._SailorOwed(ob, sw, "Route test 'obby'")
            }
            this._testCtx := ""
            try this.input.ReleaseAll()
        }
        if (why = "" && ctx.stopped)
            why := "stopped (F3)"
        else if (why = "" && ctx.ShouldStop())
            why := "stopped: Roblox lost focus"
        if (why != "") {
            this.Log("Route test '" name "': " why)
            return {ok: false, msg: why}
        }
        took := ""
        if (Input.LastRouteMs > 0)
            took := " in " Round(Input.LastRouteMs / 1000, 2) " s (recorded " Round(Input.RouteMs(steps) / 1000, 2) " s)"
        msg := "walked " steps.Length " steps" took (key != "" ? " and pressed " StrUpper(key) : "")
            . ". If the " (name = "quest_board" ? "quest board" : name = "cauldron" ? "cauldron" : name = "jake_workshop" ? "Jake dialog" : "target") " opened, the route works. If not, record it again."
        this.Log("Route test '" name "': " msg)
        return {ok: true, msg: msg}
    }

    ; Validated steps, or the reason as a String.
    _RouteSteps(name) {
        r := ""
        try r := this.cfg.Data("routes")
        if (r is Map && r.Has("routes") && r["routes"] is Map)
            r := r["routes"]
        ; without the VIP gamepass the walk the task plays (TaskEnv.Route):
        ; the shipped non-VIP one over the creator's VIP recording (bug hunt
        ; 2026-11-27: Test walked the VIP quest_board, which ends short)
        vip := this.cfg.Get("General.vip", 1)
        if !vip {
            nv := RouteRecorder.NonVipFor(name, (r is Map && r.Has(name)) ? r[name] : "")
            if IsObject(nv)
                return Input.RouteList(nv)
        }
        ; the walk TaskEnv.Route plays: the creator's newer shipped one over
        ; the creator's older recording (Memory Match moved, 2026-11-30)
        own := (r is Map && r.Has(name)) ? r[name] : ""
        sh := RouteRecorder.ShippedFor(name, own, , vip)
        if IsObject(sh)
            return Input.RouteList(sh)
        if (!IsObject(own) || !RouteRecorder.RouteFitsVip(own, vip)) {
            b := RouteRecorder.BuiltinWalk(r, name, vip != 0)
            return IsObject(b) ? b.steps : "not recorded yet: press Record first"
        }
        e := r[name]
        steps := (e is Map && e.Has("steps")) ? e["steps"] : e
        try {
            if (Input.ParseRoute(steps).Length > 0)
                return steps
        }
        return "not recorded yet (empty or broken): press Record again"
    }

    ; Default walkRoute: respawn (screen-checked; a Limbo route only re-aims
    ; the camera, Input.NoRespawn), walk, press the key.
    _WalkRoute(steps, key, ctx) {
        io := ""
        if Input.NoRespawn.Has(this._walkName) {
            if !this.input.ReAim(ctx, io)
                return ctx.ShouldStop() ? "" : "camera re-aim failed: " (Input.LastResetError != "" ? Input.LastResetError : "Aura Collections did not open")
        } else if !this.input.ResetToSpawn(ctx, io)
            return ctx.ShouldStop() ? "" : "respawn failed: " (Input.LastResetError != "" ? Input.LastResetError : "Esc, R, Enter did not work")
        al := (this._walkName = "obby") ? ObbyTask.AlignSteps(this.cfg) : []
        if (al.Length && !this.input.PlayRoute(al, ctx, io))
            return ""
        if !this.input.PlayRoute(steps, ctx, io)
            return ""
        if (key != "" && !ctx.ShouldStop())
            this.input.Key(key, 80, io)
        return ""
    }

    ; ctx for a route test: Stop() (F3) or Roblox losing focus stops it.
    class RouteTestCtx {
        __New(activeFn) {
            this._activeFn := activeFn
            this.stopped := false
        }
        Stop() => (this.stopped := true)
        ShouldStop() => this.stopped || !this._activeFn.Call()
    }

    OnCalibrate(ids) {
        if (this._started || IsObject(this._running)) {
            this.Log("Stop the macro (F3) before calibrating")
            return 0
        }
        if this._toolBusy
            return 0
        this._toolBusy := true
        try {
            return this.calibrate.Run(ids)
        } finally {
            this._toolBusy := false
        }
    }

    ; ---- boot, hotkeys, exit ----------------------------------------------------

    Boot(mode := "normal") {
        if (mode = "normal") {
            Theme.Cfg := this.cfg                               ; saved themes live next to settings.ini
            ThemeStore.Migrate(this.cfg)                        ; [UI] custom* (and theme=Custom) -> "My theme", once
            want := this.cfg.Get("UI.theme", "Moontide")
            lt := ThemeStore.LoadWhy(this.cfg, want)
            Theme.Apply(lt.theme)                               ; before any window
            line := ThemeStore.FallbackLine(want, lt.why != "" ? lt.why : Theme.ApplyWhy)
            if (line != "")
                this.Log(line)                                  ; spec 7: the log says why
            I18n.Use(this.cfg.Get("UI.lang", "en"))             ; texts are translated when made
        }
        this._fixOn := (mode = "normal")
        ; speed: every respawn with the quick waits, over at Roblox's respawn
        ; lines when the aura writes them (Input.FastReset)
        if (mode = "normal") {
            try {
                tail := RespawnTail()
                Input.SettledFn := () => tail.Poll()
                Input.RespawnSyncFn := () => tail.Sync()
            }
            Input.FastReset := true
            Input.DailyPointFn := (id) => Calibrate.Point(id)   ; Setup's daily_claim / daily_close
            ; how each recorded spot did when a task used it (Test my calibration)
            try CalHealth.Use(this.root "\data\cal_health.json")
        }
        this.ShowSplash(mode)
        try Screenshot.Cleanup()
        ; calibration first: the Dashboard's Calibrate list is built from it
        ; (the potion steps follow [Craft] potions; unbound it would list the
        ; built-in defaults, steps the wizard then refuses as unknown)
        if (this.calibrate == Calibrate)
            Calibrate.Logger := this._logFn
        this._UseCalibration()
        ; plugins in plugins\ (a normal start only): before the dashboard
        ; builds its Plugins tab from them
        if (mode = "normal" && IsObject(this.plugins) && HasMethod(this.plugins, "BootExternal")) {
            try this.plugins.BootExternal()
            catch Any as e
                this._Error("Plugins: " App._ErrText(e))
            this._tasks := this._TaskList()
        }
        if !this._uiGiven
            this._BuildUi()
        this.FlushEarly()
        this.clip.Setup(this.cfg, this.wh, this._logFn, Map("stopFn", () => (!this._started || this.ctx.IsStopped())))
        OnExit(ObjBindMethod(this, "OnExitApp"))
        if IsObject(this.dash)
            OnMessage(0x0005, ObjBindMethod(this, "_OnSize"))      ; WM_SIZE: trim when minimized
        if (mode = "normal" && IsObject(this.dash)) {
            A_IconTip := Brand.Name " " Chr(0xB7) " " Credits.ByLine()
            A_TrayMenu.Add("Show " Brand.Name, (*) => this.dash.Show())
            A_TrayMenu.Default := "Show " Brand.Name
            A_TrayMenu.Add("Show the small window", (*) => this.overlay.ResetPos())
            this.dash.Show()
            this.overlay.Show()
            this.Log("Small window: " this.overlay.Where())
        } else if (mode = "offscreen" && IsObject(this.dash)) {
            x := SysGet(76) + SysGet(78) + 200        ; right of the virtual desktop
            sz := this.dash.ShownSize()
            this.dash._gui.Show("x" x " y0 w" sz.w " h" sz.h " NoActivate")
            this.dash._shown := true
            this.overlay._gui.Show("x" (x + 1100) " y0 w" Overlay.W " h" Overlay.H " NoActivate")
            this.overlay._shown := true
        }
        this._Status()
        this.Log(Brand.Name " ready. F1 start, F2 pause/resume, F3 stop. Potion dry run " (this._DryRun() ? "ON" : "OFF"))
        this.CheckCredits()
        ; update check shortly after start, off the boot path (silent when [Update] repo is empty)
        if (mode = "normal" && this.Updater().Enabled)
            SetTimer(ObjBindMethod(this, "OnCheckUpdate", false), -2500)
        if (mode = "normal") {
            this.RefreshRollback()
            if (IsObject(this.dash) && FileExist(this.root "\" Updater.WhatsNewFile))
                SetTimer(ObjBindMethod(this, "ShowWhatsNew"), -800)
            this.StartServices()
            if (IsObject(this.dash) && SetupWizard.ShouldShow(this.cfg))
                SetTimer(ObjBindMethod(this, "OpenWizard"), -1500)
        }
    }

    ; ---- v1.6 services: stats, schedule, daily summary --------------

    ; Normal start only (tests build them by hand): the day counters, the
    ; schedule, and one 500 ms service timer that runs while the
    ; macro is stopped too.
    StartServices() {
        if !IsObject(this.daily) {
            this.daily := DailyStats(this.root "\data\stats.json")
            try this.daily.Load()
        }
        this.state.onBump := ObjBindMethod(this, "_DailyAdd")
        if !IsObject(this.sched)
            this.sched := RunSchedule(this.cfg, this.root "\data\schedule_state.txt")
        SetTimer(ObjBindMethod(this, "ServiceTick"), 500)
    }

    _DailyAdd(key, n) {
        if IsObject(this.daily)
            this.daily.Add(key, n)
    }

    ; Never throws (a timer). Plugin hooks wait while a timed walk plays:
    ; a request there would hold its key down longer (see _TickBody).
    ServiceTick() {
        ; mid-reel: everything here can wait the ~8 s (plugin hooks,
        ; webhook posts, the stats page); its own timestamps run
        ; each step on the first tick after the reel
        if Input.InReel
            return
        now := A_TickCount
        ; plugins' OnTick waits for walks and reels
        if (IsObject(this.plugins) && !Input.InRoute)
            this._ServiceStep("plugins", () => this.plugins.Call("OnTick"))
        ; the run's tick sends Discord messages, but it only runs while the
        ; macro is started: stopped, Dev tools' fake alerts (and the dashboard's
        ; messages) sat in the queue (2026-11-16, "theres nothing in discord")
        if (!this._timerOn && !Input.InRoute && IsObject(this.wh))
            this._ServiceStep("webhooks", () => this.wh.Flush())
        if (now - this._svc["sched"] >= 15000) {
            this._svc["sched"] := now
            this._ServiceStep("schedule", () => this._ScheduleTick())
        }
        if (now - this._svc["sum"] >= 30000) {
            this._svc["sum"] := now
            this._ServiceStep("daily summary", () => this._SummaryTick())
        }
        if (now - this._svc["save"] >= 60000) {
            this._svc["save"] := now
            if IsObject(this.daily)
                this._ServiceStep("stats save", () => this.daily.Save())
        }
        ; a PC that runs for days (24/7): not only at boot and exit
        if (now - this._svc["shots"] >= 3600000) {
            this._svc["shots"] := now
            this._ServiceStep("old screenshots", () => Screenshot.Cleanup())
        }
        if (now - this._svc["stats"] >= 3000) {
            this._svc["stats"] := now
            this._ServiceStep("stats page", () => this._StatsPageTick())
        }
        if IsObject(this._fixCard)                 ; package B: off the game, closed when the problem is gone
            this._ServiceStep("fix card", () => this._FixCardTick())
    }

    ; one service step; its first error of each kind is logged, never thrown
    _ServiceStep(what, fn) {
        try {
            fn.Call()
        } catch Any as e {
            k := what ": " e.Message
            if !this._svcErr.Has(k) {
                this._svcErr[k] := true
                try this.Log("Service " what " failed: " App._ErrText(e))
            }
        }
    }

    ; Run schedule: start (Roblox brought to the front first) / stop.
    _ScheduleTick() {
        if !IsObject(this.sched)
            return
        stopSerial := this._stopSerial
        runMs := this._started ? this.Now() - this._startedAt : 0
        act := this.sched.Tick(A_Now, this._started, runMs)
        if (stopSerial != this._stopSerial)
            return
        if (act = "start") {
            if this._UpdaterApplying()
                return
            ; a route tool or a task still stopping refuses Start: no focus
            ; grab every 15 s (review 2026-11-12); told once, tried again
            if (this._toolBusy || IsObject(this._running)) {
                if !(this.HasOwnProp("_schedBusyTold") && this._schedBusyTold)
                    this.Log("Schedule: start time, but a route tool or the last task is still busy; starting when it is done")
                this._schedBusyTold := true
                return
            }
            this._schedBusyTold := false
            this.Log("Schedule: start time, starting")
            this._FrontRoblox()
            if !this._started
                this.Start(true, stopSerial)
        } else if (act = "stop") {
            ; which rule stopped it: "stop time" read wrong after Schedule's
            ; "stop after N h" ended a manual run (2026-11-26)
            why := App.SchedStopWhy(this.cfg, runMs)
            this.Log("Schedule: " why "; stopping")
            this.Stop("schedule: " why, true)
        }
    }

    ; "ran 2 h, its Stop after limit" | "its Stop at time"
    static SchedStopWhy(cfg, runMs) {
        v := 0
        try v := cfg.Get("Schedule.maxHours", 0)
        mh := IsNumber(v) ? Max(0, v + 0) : 0
        if (mh > 0 && runMs >= mh * 3600000)
            return "ran " ((mh = Integer(mh)) ? Integer(mh) : Round(mh, 1)) " h, its Stop after limit"
        return "its Stop at time"
    }

    ; Roblox to the front before a start that no key press made (schedule,
    ; Discord): Start pauses at once while another window is in front.
    _FrontRoblox() {
        if this._IdleOn()                       ; idle mode: Roblox may stay behind
            return
        try this.roblox.Focus(3)
    }

    ; ---- daily summary ----

    _SummaryPath() => this.root "\data\summary_last.txt"

    _SummaryLast() {
        try return Trim(FileRead(this._SummaryPath()))
        return ""
    }

    _SummaryTick() {
        if (IsObject(this.daily) && DailySummary.Due(this.cfg, A_Now, this._SummaryLast()))
            this.SendSummary(true)
    }

    ; Today's numbers to the webhooks with Stop (startstop) ticked. -> a line
    ; for the dashboard. scheduled (the daily time): the day counts as sent,
    ; even with no webhook (asked again tomorrow, not every 30 s). "Send one
    ; now" marks nothing, so tonight's summary still goes (review 2026-11-12).
    SendSummary(scheduled := false) {
        if !IsObject(this.daily)
            return "Not sent: the macro is not ready"
        today := FormatTime(A_Now, "yyyyMMdd")
        if scheduled {
            try {
                f := FileOpen(this._SummaryPath(), "w", "UTF-8-RAW")
                f.Write(today), f.Close()
            }
        }
        n := 0
        try n := this.wh.Route("startstop").Length
        if !n {
            this.Log("Daily summary: no webhook has Stop ticked (Discord & Clips > Discord)")
            return "Not sent: no webhook has Stop ticked (Discord & Clips > Discord)"
        }
        b := DailySummary.Build(this.daily.Day(), today)
        this._Send("startstop", b.title, b.desc, 0xF2A93B, b.fields)
        this.Log("Daily summary sent")
        return "Sent to " n " webhook" (n = 1 ? "" : "s")
    }

    ; ---- stats page ----

    static WithDerived(m) {
        out := (m is Map) ? m.Clone() : Map()
        try {
            for k, v in DailyStats.Derived(out)
                out[k] := v
        }
        return out
    }

    _StatsPageTick() {
        if !(IsObject(this.daily) && IsObject(this.dash) && this.dash._shown && this.dash.ActivePage = "Stats")
            return
        hist := ""
        if (A_TickCount - this._svc["hist"] >= 30000) {
            this._svc["hist"] := A_TickCount
            hist := []
            Loop 7 {
                ts := DateAdd(A_Now, 1 - A_Index, "Days")
                hist.Push({label: A_Index = 1 ? "Today" : FormatTime(ts, "ddd d MMM"), m: App.WithDerived(this.daily.Day(FormatTime(ts, "yyyyMMdd")))})
            }
        }
        all := "", since := ""
        if HasMethod(this.daily, "AllTime")
            all := App.WithDerived(this.daily.AllTime()), since := this.daily.Since()
        this.dash.SetStatsPage(App.WithDerived(this.daily.Day()), App.WithDerived(this.daily.Session()), hist, all, since)
        ; with the 7 days, every 30 s: the rare biomes and merchant buys
        if (IsObject(hist) && IsObject(this.cfg) && this.cfg.HasProp("dataDir") && HasMethod(this.dash, "SetStatsLogs"))
            this.dash.SetStatsLogs(History(this.cfg.dataDir "\rare_history.json").List(), History(this.cfg.dataDir "\merchant_log.json").List())
    }

    ; Settings > Look "Apply": a new theme needs new windows, so the macro
    ; restarts (only while stopped: a run is never cut short for a colour).
    OnRestart() {
        if (this._started || IsObject(this._running)) {
            this.Log("Theme: stop the macro first (F3), then press Apply")
            return false
        }
        if this._toolBusy {
            this.Log("Theme: finish the route record / test first, then press Apply")
            return false
        }
        this.Log("Theme: restarting to show " Trim(String(this.cfg.Get("UI.theme", "Moontide"))))
        Reload()
        return true
    }

    ; Plugins tab "Restart": loads (or unloads) plugins switched on / off in
    ; plugins\. Only while stopped, like OnRestart. -> true when restarting
    OnPluginRestart() {
        if (this._started || IsObject(this._running)) {
            this.Log("Plugins: stop the macro first (F3), then press Restart")
            return false
        }
        if this._toolBusy {
            this.Log("Plugins: finish the route record / test first, then press Restart")
            return false
        }
        this.Log("Plugins: restarting to load the plugins")
        this._restartFn.Call()
        return true
    }

    ; Settings > Profiles "Move to another PC" (lib\Backup.ahk). An import
    ; is refused while the macro runs or a route record / test / calibration
    ; is on: "busy", else "".
    BackupBusy() => (this._started || IsObject(this._running) || this._toolBusy) ? "busy" : ""

    ; before an export: the day counters on disk are the ones in memory
    OnBackupFlush() {
        if IsObject(this.daily)
            try this.daily.Save()
        try CalHealth.Flush()
    }

    ; after an import: the day counters are read from the imported file (the
    ; exit hook saves them, it must not write the old ones back), then the
    ; macro restarts so every part loads the new files.
    OnBackupImported() {
        if IsObject(this.daily)
            try this.daily.Load()
        this.Log("Backup: restarting to load the imported settings")
        this._restartFn.Call()
    }

    ; ---- check & help, setup wizard ----

    OnCheckSetup() => SetupCheck.Run(this.cfg)

    ; "Test my calibration" (lib\CalTest.ahk): the live part (inventory,
    ; Aura Storage) only while the macro is stopped; the dashboard comes
    ; back to the front afterwards.
    OnTestCalibration() {
        try CalHealth.Flush()
        rows := CalTest.Run(this.cfg, Map("running", () => this._started))
        if IsObject(this.dash)
            try WinActivate("ahk_id " this.dash._gui.Hwnd)
        this.Log("Calibration test: " CalTest.Summary(rows))
        return rows
    }

    OnTestRejoin() {
        if (this._started || IsObject(this._running) || this._toolBusy)
            return "Stop Moontide before testing rejoin."
        transcript := [""]
        this._toolBusy := true
        this._testCtx := App.RouteTestCtx(() => true)
        try {
            start := this.Now()
            task := RecoveryTask({cfg: this.cfg, log: (line) => (transcript[1] .= Format("{:.1f} s  ", (this.Now() - start) / 1000) line "`n")})
            task.TestLaunch(this._testCtx)
            return RTrim(transcript[1], "`n")
        } finally {
            this._testCtx := "", this._toolBusy := false
        }
    }

    OnRehearseBiome(biome) {
        if (this._started || IsObject(this._running) || this._toolBusy)
            return "Stop Moontide before rehearsing a biome."
        if !IsObject(this._safety)
            return "Potion safety could not be loaded."
        transcript := [""]
        this._toolBusy := true
        this._testCtx := App.RouteTestCtx(() => this._Active())
        try {
            if !(this._FocusSettled() && this._Window() = "ok")
                return "Open Sol's RNG and make sure Roblox is in front."
            if this._testCtx.ShouldStop()
                return "Rehearsal cancelled."
            task := PotionsTask(Map("cfg", this.cfg, "safety", this._safety, "state", this.state,
                "active", () => this._Active(), "log", (line) => (transcript[1] .= line "`n")))
            end := task.Rehearse(biome, this._testCtx)
            return end "`n`n" RTrim(transcript[1], "`n")
        } finally {
            this._testCtx := "", this._toolBusy := false
        }
    }

    OnOcrPreview(id) {
        if (this._started || IsObject(this._running) || this._toolBusy)
            return "Stop Moontide before previewing OCR."
        r := this.calibrate.Rect(id)
        if !IsObject(r) {
            pt := this.calibrate.Point(id)
            if !IsObject(pt)
                return "Choose a recorded text box or point."
            r := {x: pt.x - 90, y: pt.y - 25, w: 180, h: 50}
        }
        this._toolBusy := true
        try {
            if !(this._FocusSettled() && this._Window() = "ok" && this._Active())
                return "Open the relevant panel in Roblox before previewing it."
            mode := RegExMatch(id, "i)^(inv_|aura_)") ? "C" : RegExMatch(id, "i)^quest_") ? "RH" : "S"
            return Screen.WithMode(mode, () => Ocr.Preview(r))
        } finally {
            this._toolBusy := false
        }
    }

    OnLogBundle(shots := false) {
        rep := ""
        try rep := SetupCheck.Report(SetupCheck.Run(this.cfg))
        r := LogBundle.Make(this.root, Map("report", rep, "shots", shots ? true : false))
        if r.ok
            this.Log("Support zip made: " RegExReplace(r.path, "^.*\\"))
        return r
    }

    OpenWizard() {
        if !IsObject(this.dash)
            return
        ; an open wizard goes; a language picked there (saved in UI.lang, not
        ; yet shown) still restarts the window when the new one closes
        dropped := ""
        try dropped := this._wizard.Destroy()
        this._wizLang := dropped
        this._wizard := SetupWizard(this.cfg, Map("checkSetup", () => this.OnCheckSetup()
            , "lang", (code) => this._wizLang := code, "done", (f) => this._WizardDone(f)))
        this._wizard.Show(this.dash._gui)
    }

    _WizardDone(finished) {
        this._wizard := ""
        this.Log("Setup wizard " (finished ? "finished" : "skipped") (finished ? "" : " (Help > Check & help runs it again)"))
        for page in ["Settings", "Fishing", "Craft", "Quests", "Merchants", "Obby & Memory", "Webhooks"]
            try this.dash.RevertPage(page)
        ; a language picked in the wizard: the windows were built in the old
        ; one, so restart to show it (only while stopped, like Look > Apply)
        code := this._wizLang, this._wizLang := ""
        if (code != "") {
            if (this._started || IsObject(this._running) || this._toolBusy) {
                this.Log("Language " code " saved: it shows after the next start")
                return
            }
            this.Log("Language: restarting to show " code)
            Reload()
        }
    }

    ; ---- updates (lib\Updater.ahk) -----------------------------------------------

    ; The Updater (built once from [Update]; a dep "updater" replaces it in tests).
    Updater() {
        if !IsObject(this._updater) {
            c := this.cfg
            this._updater := Updater(Map("root", this.root
                , "repo", c.Get("Update.repo", ""), "check", c.Get("Update.check", 1), "auto", c.Get("Update.auto", 0)
                , "log", this._logFn, "isStopped", () => this._UpdateSafe()))
        }
        return this._updater
    }

    ; Installing is only safe while nothing runs.
    _UpdateSafe() => !this._started && !IsObject(this._running)
    _UpdaterApplying() => IsObject(this._updater) && HasProp(this._updater, "Applying") && this._updater.Applying

    ; Dashboard "Check for updates" (manual) and the start-up check (false).
    OnCheckUpdate(manual := true) {
        u := this.Updater()
        try {
            res := u.Check(manual)
            st := res["status"]
            if (st = "available") {
                if (u.auto && this._UpdateSafe())
                    return u.Install(res)
                if IsObject(this.dash)
                    this.dash.SetUpdate(res["version"])
            } else if (manual && IsObject(this.dash)) {
                this.dash.SetUpdate("", st = "uptodate" ? I18n.F("Up to date (v{1})", Brand.Version) : I18n.T("Update check failed, see Log"))
            }
        } catch Any as e {
            this.Log("Update check failed: " App._ErrText(e))
        }
    }

    ; Dashboard "Install".
    OnInstallUpdate() {
        u := this.Updater()
        if !(u.last is Map && u.last["status"] = "available")
            return
        if IsObject(this.dash)              ; the download can take a while: said, Install hidden
            try this.dash.SetUpdate("", I18n.T("Installing the update..."))
        res := u.Install(u.last)
        if (!res["ok"] && IsObject(this.dash))
            this.dash.SetUpdate("", res["msg"])
    }

    ; "What's new in vX" once after the updater put this version in
    ; (data\whatsnew.json; deleted when read, also when it is for another version).
    ; -> the Map shown, or "".
    ShowWhatsNew() {
        wn := ""
        try wn := Updater.TakeWhatsNew(this.root, Brand.Version)
        if !IsObject(wn)
            return ""
        this.Log("Updated to v" Brand.Version)
        if (IsObject(this.dash) && this.dash is Dashboard) {
            try this._whatsNew.Close()
            try {
                this._whatsNew := WhatsNewWindow(Brand.Version, wn["notes"])
                this._whatsNew.Show(this.dash._gui)
            } catch Any as e {
                this.Log("What's new: could not show it (" App._ErrText(e) ")")
            }
        }
        return wn
    }

    ; Dashboard "Go back to vX": shown only while a backup of the version
    ; before this update exists (backup\<ver>\manifest.json).
    RefreshRollback() {
        if !IsObject(this.dash)
            return
        ver := ""
        try {
            b := this.Updater().LastBackup()
            if IsObject(b)
                ver := b["from"]
        }
        try this.dash.SetRollback(ver)
    }

    ; Dashboard "Go back to vX" (after its Yes/No): only while stopped, like OnRestart.
    OnRollback() {
        if (this._started || IsObject(this._running)) {
            this.Log("Go back: stop the macro first (F3), then try again")
            return false
        }
        if this._toolBusy {
            this.Log("Go back: finish the route record / test first")
            return false
        }
        res := this.Updater().Rollback()
        if (!res["ok"] && IsObject(this.dash)) {
            this.dash.SetUpdate("", res["msg"])
            this.RefreshRollback()
        }
        return res["ok"]
    }

    ; Startup splash: blocks ~1.6 s, before the Dashboard exists. Normal mode only;
    ; the real Splash only when the app builds its own UI (not with a given ui / splash dep).
    ShowSplash(mode) {
        if (mode != "normal")
            return
        fn := this._splashFn
        if !IsObject(fn) {
            if this._uiGiven
                return
            fn := (o) => Splash.Show(o)
        }
        try fn.Call(Map("animations", String(this.cfg.Get("UI.animations", 1)) = "0" ? 0 : 1))
    }

    ; The creator by-line is always the first log line; the lines logged before
    ; the UI existed follow it.
    FlushEarly() {
        this.LogCreditLine()
        for t in this._early
            this.Log(t)
        this._early := []
    }

    LogCreditLine() {
        this.Log(Brand.Name " by " Credits.Name())
    }

    ; Banner on when Credits.Verify() fails (called with NO root, so it checks the
    ; compiled-in values) or the window's own credit text was changed (Dashboard.LiveCheck).
    CheckCredits() {
        if !IsObject(this.dash)
            return
        ok := false
        try ok := this._creditsFn.Call().ok
        this.dash.SetModified(!ok)
        this.dash.LiveCheck()
    }

    ; Dashboard minimized -> hand idle pages back to Windows (memory target
    ; spec 6). Pages are faulted back in when needed; no timer involved.
    _OnSize(wParam, lParam, msg, hwnd) {
        if (IsObject(this.dash) && hwnd = this.dash.Hwnd && wParam = 1)     ; SIZE_MINIMIZED
            App.TrimMemory()
    }

    static TrimMemory() {
        try DllCall("psapi\EmptyWorkingSet", "Ptr", DllCall("GetCurrentProcess", "Ptr"))
    }

    _BuildUi() {
        cb := Map(
            "start", () => this.Start(),
            "pause", () => this.TogglePause(),
            "stop", () => this.Stop("button"),
            "potionsChanged", () => this.OnPotionsChanged(),
            "potionDryChanged", () => this._CheckRarePotionSetup(),
            "saved", (page) => this.OnSaved(page),
            "calibrate", (ids) => this.OnCalibrate(ids),
            "recordRoute", (name) => this.OnRecordRoute(name),
            "testRoute", (name) => this.OnTestRoute(name),
            "testEvent", (kind) => this.FakeEvent(kind),
            "testAlert", (kind, hook) => this.FakeAlert(kind, hook),
            "testWebhook", (i) => this.OnTestWebhook(i),
            "checkUpdate", () => this.OnCheckUpdate(true),
            "installUpdate", () => this.OnInstallUpdate(),
            "rollback", () => this.OnRollback(),
            "checkSetup", () => this.OnCheckSetup(),
            "testCalibration", () => this.OnTestCalibration(),
            "testRejoin", () => this.OnTestRejoin(),
            "ocrPreview", (id) => this.OnOcrPreview(id),
            "rehearseBiome", (biome) => this.OnRehearseBiome(biome),
            "logBundle", (shots := false) => this.OnLogBundle(shots),
            "wizard", () => this.OpenWizard(),
            "sendSummary", () => this.SendSummary(),
            "restart", () => this.OnRestart(),
            "plugins", () => this.plugins,
            "pluginRestart", () => this.OnPluginRestart(),
            "backupBusy", () => this.BackupBusy(),
            "backupFlush", () => this.OnBackupFlush(),
            "backupImported", () => this.OnBackupImported(),
            "close", () => this.OnDashClose())
        this.dash := Dashboard(this.cfg, cb)
        this.overlay := Overlay(this.cfg, Map("start", cb["start"], "pause", cb["pause"], "stop", cb["stop"]))
        this.ui := [this.dash, this.overlay]
    }

    ; F1-F24 only (never combos, letters or mouse buttons).
    static HotkeyName(v, default) {
        k := Trim(String(v))
        if RegExMatch(k, "i)^F([1-9]|1\d|2[0-4])$")
            return StrUpper(k)
        return default
    }

    ; -> Map start/pause/stop -> key; any duplicate -> all defaults.
    static HotkeyKeys(cfg) {
        keys := Map()
        seen := Map()
        for name in App.KeyNames {
            k := App.HotkeyName(cfg.Get("Hotkeys." name, App.KeyDefaults[name]), App.KeyDefaults[name])
            if seen.Has(k)
                return App.KeyDefaults.Clone()
            seen[k] := true
            keys[name] := k
        }
        return keys
    }

    InstallHotkeys() {
        keys := App.HotkeyKeys(this.cfg)
        fns := Map("start", (*) => this.Start(), "pause", (*) => this.TogglePause(), "stop", (*) => this.Stop("F3"))
        for name in App.KeyNames {
            try {
                Hotkey(keys[name], fns[name], "On")
            } catch {
                try {
                    Hotkey(App.KeyDefaults[name], fns[name], "On")
                    this.Log("Hotkey " keys[name] " could not be set; using " App.KeyDefaults[name])
                } catch Any as e {
                    this._Error("Hotkey for " name " could not be set (" App._ErrText(e) "); use the dashboard buttons")
                }
            }
        }
    }

    ; Dashboard X. Stopped: the macro quits, so the overlay and the tray
    ; icon go with it (a tester closed the dashboard, the overlay stayed, and
    ; the next launch from another folder left two overlays). Running: only
    ; the dashboard hides; the overlay stays as the way back in.
    ; -> "exit" | "hidden"
    OnDashClose() {
        if (this._started || IsObject(this._running) || this._toolBusy) {
            if IsObject(this.dash)
                try this.dash.Hide()
            App.TrimMemory()
            this.Log("Dashboard hidden; the macro keeps running. Stop it (F3), then close the dashboard to quit")
            return "hidden"
        }
        this._exitFn.Call()
        return "exit"
    }

    ; A normal launch closes any other copy of the macro first: #SingleInstance
    ; only catches the same file, so a copy from another folder (an older
    ; download) would keep its own overlay. WM_CLOSE lets it run its OnExit
    ; (stop webhook, potion log); it is forced after 5 s. -> copies closed
    static CloseOtherCopies() {
        own := DllCall("GetCurrentProcessId", "UInt")
        hidden := A_DetectHiddenWindows
        DetectHiddenWindows(true)
        pids := Map()
        try {
            for hwnd in WinGetList(Brand.Name " Overlay ahk_class AutoHotkeyGUI") {
                try {
                    pid := WinGetPID(hwnd)
                    if (pid && pid != own)
                        pids[pid] := true
                }
            }
            for pid in pids {
                try PostMessage(0x0010, 0, 0, , "ahk_class AutoHotkey ahk_pid " pid)
                if !ProcessWaitClose(pid, 5)
                    continue
                try ProcessClose(pid)
            }
        }
        DetectHiddenWindows(hidden)
        return pids.Count
    }

    ; Added with OnExit (Input's ReleaseAll hook stays registered). -> 0.
    OnExitApp(reason := "", code := 0) {
        try {
            if this._started {
                this._started := false
                this.ctx.Stop()
                up := this.Now() - this._startedAt
                this._Send("startstop", App._StopTitle(up, "app exited"), "", 0x0B2A5B, this._StopFields(up))
                if IsObject(this.daily)
                    try this.daily.StopSession()
            }
        }
        if IsObject(this.daily)
            try this.daily.Save()
        try CalHealth.Flush()
        try this.clip.CancelAll()
        try this.input.ReleaseAll()
        try this.wh.Drain(3000)
        try Screenshot.Cleanup()
        return 0
    }

    ; ---- entry --------------------------------------------------------------------

    ; Vesper.ahk entry. args: none = normal run. Dev harness only:
    ;   /harness hidden|offscreen <holdMs>   boot, print memory, exit
    ;   (never starts the scheduler, installs no hotkeys, touches no window
    ;   but its own).
    static Main(root, args) {
        mode := "normal"
        holdMs := 1000
        if (args.Length && args[1] = "/harness") {
            mode := (args.Length > 1 && args[2] = "offscreen") ? "offscreen" : "hidden"
            if (args.Length > 2 && IsInteger(args[3]))
                holdMs := Integer(args[3])
            OnError((e, *) => (FileAppend(App.HarnessErrorText(e, App._harnessCfg) "`n", "*"), ExitApp(3)))
        }
        if (mode = "normal")
            App.CloseOtherCopies()
        cfg := Config.Load(root)
        App._harnessCfg := cfg
        inst := App(Map("cfg", cfg, "root", root))
        inst.Boot(mode)
        if (mode = "normal") {
            ; display self-check (Vesper.ahk set the DPI awareness first)
            inst.Log("Display: DPI awareness " (Screen.dpiSet = "" ? "not set" : Screen.dpiSet)
                . ", main monitor " A_ScreenWidth "x" A_ScreenHeight " at " Screen.ScaleAt() "%, " Screen.HdrText())
            try {
                if (inst._Window() != "ok")
                    inst.Log("Display: Roblox is not open (or minimized) yet; it is checked again at F1")
            }
            inst.InstallHotkeys()
            OnError((e, m) => inst._Uncaught(e, m))
        }
        else
            inst._Harness(mode, holdMs)
        return inst
    }

    static _harnessCfg := ""

    ; Harness error line; message scrubbed (webhook URLs, roblox links and the
    ; configured secrets never reach stdout).
    static HarnessErrorText(e, cfg := "") {
        sec := []
        if IsObject(cfg) {
            try sec.Push(cfg.Get("General.privateServer", ""))
            try sec.Push(cfg.Get("Remote.token", ""))
            try {
                for w in cfg.Webhooks()
                    sec.Push(w["url"])
            }
        }
        msg := (e is Error) ? e.Message : String(e)
        line := (e is Error) ? e.Line : ""
        file := (e is Error) ? e.File : ""
        return "ERROR " UiLogic.Scrub(msg, sec) " | line " line " | " UiLogic.Scrub(file, sec)
    }

    _Harness(mode, holdMs) {
        out := (s) => FileAppend(s "`n", "*")
        out("VESPER BOOT OK mode=" mode " started=" (this._started ? 1 : 0) " tasks=" this._tasks.Length
            . " potions=" (IsObject(this.potions) ? 1 : 0) " dryRun=" this.cfg.Get("General.dryRun", 1))
        Sleep(holdMs // 2)
        out("MEM " (mode = "offscreen" ? "visible " : "idle ") App.MemLine())
        if (mode = "offscreen" && IsObject(this.dash)) {
            DllCall("ShowWindow", "Ptr", this.dash.Hwnd, "Int", 7)     ; SW_SHOWMINNOACTIVE
            Sleep(holdMs // 2)
            out("MEM minimized " App.MemLine())
        }
        out("VESPER EXIT OK")
        ExitApp(0)
    }

    static MemLine() {
        pmc := Buffer(A_PtrSize = 8 ? 72 : 40, 0)
        NumPut("UInt", pmc.Size, pmc, 0)
        DllCall("psapi\GetProcessMemoryInfo", "Ptr", DllCall("GetCurrentProcess", "Ptr"), "Ptr", pmc, "UInt", pmc.Size)
        ws := NumGet(pmc, A_PtrSize = 8 ? 16 : 12, "UPtr")
        priv := NumGet(pmc, A_PtrSize = 8 ? 56 : 32, "UPtr")
        return Format("ws={:.1f}MB private={:.1f}MB pid={}", ws / 1048576, priv / 1048576, DllCall("GetCurrentProcessId"))
    }
}
