#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\TaskEnv.ahk
#Include %A_LineFile%\..\..\GameLists.ahk
#Include %A_LineFile%\..\..\Auras.ahk
; ---------------------------------------------------------------------------
; ObbyTask: walk the obby with the Sailor aura and claim its Basic Blessing.
;
;   t := ObbyTask(deps)     deps as TaskEnv (cfg, webhook, log, io, cal, ocr,
;                           pixel, now) plus:
;     aura   callable aura() -> {known: bool, name: String}: the aura equipped
;            right now, from the Roblox log ("Equipped ..." in the rich
;            presence; name "" = none). App passes LogWatch.CurrentAura after
;            a poll. Default: unknown (the task never runs).
;   t.name = "obby", t.priority = 5   (Scheduler task contract)
;   t.CanRun(state)  -> cfg Obby.enabled (default 0) AND the route named by
;                       cfg Obby.route (default "obby") exists AND the aura
;                       storage steps are calibrated (aura_open, aura_search,
;                       aura_tile_rect, aura_equip, aura_close) AND the aura
;                       on now is known (deps.aura). Missing steps are
;                       logged once (env), the task is not eligible.
;                       The interval is enforced by Scheduler; App calls
;                       Scheduler.MarkRun after every run.
;   t.Run(ctx)       -> 1 when the blessing was seen, 0 otherwise.
;   t.PutOnSailor(ctx) -> {ok, had, prev, unknown, why}: Sailor on (step 2
;                       below); also used by the obby route's Test / Record
;                       buttons (App), so the route is walked as it plays.
;   t.PutBack(ctx, info) -> the aura from before PutOnSailor back (step 4);
;                       true when done or nothing to do.
;   t.Covered()      -> what covers the game now: "purchase" (a Roblox
;                       purchase prompt) | "daily rewards" (its popup) |
;                       "quest" (the Quest Board's page) |
;                       "collections" (Aura Collections) |
;                       "inventory" (its title reads) |
;                       "storage" (Aura Storage: its title or its
;                       "[ Information ]" panel reads) | "" (nothing)
;   t.ClearView(ctx) -> closes what Covered finds (Esc for a prompt, the
;                       popup's X, the quest page's Exit, the Collections close click, the inventory's X, the storage's X or its
;                       sidebar button: _ShutStorage). -> "" clear | what is
;                       still up (logged). Made for the Halloween hunt
;                       (live 2026-11-02 23:29: the storage stayed open
;                       over a whole fight).
;
; WHY SAILOR: Sailor walks on water, so the recorded route skips the jumps
; (the user records it with Sailor on).
;
; PASS
;   1. The aura on now is read (unknown -> errors webhook, nothing done).
;   2. SetAura("Sailor", equip): the storage's button says whether Sailor
;      is on already (the log can say "Sailor" for minutes after an
;      unequip: then the aura before was none). Not confirmed (the button
;      never flipped, nor the log) -> errors webhook, no run.
;   3. ResetToSpawn -> play the route. Check (buff_expand and obby_blessing
;      calibrated): the buff list only shows every buff when expanded, so
;      click buff_expand, poll the obby_blessing pixel for up to BlessingMs,
;      click buff_expand again (collapsed). Not seen -> play again, up to
;      Obby.retries more times (default 2, 0..3), then errors webhook.
;      Uncalibrated check -> one run, reported as unchecked. buff_expand is
;      clicked only while it shows its calibrated colour and no purchase
;      prompt is up (else, or a prompt after the click: no more clicks or
;      replays, errors webhook "not checked").
;   4. ResetToSpawn, then the aura goes back: the previous aura equipped
;      again, or (none before) Sailor unequipped. Failure -> errors webhook
;      naming the aura to put back by hand.
;
; SET AURA (never anything but Equip / Unequip)
;   aura_open -> the Regular / Special tab (Tabs, in turn per try) ->
;   aura_search: Input.ClearText (no Ctrl+A), type
;   the name (not found: typed again, SearchTries) -> click the result tiles
;   in turn (the first ScanTiles from aura_tile_rect, TileRect) until the
;   selected aura's name above [ Information ] (NameBox, plain text, read
;   at each NameScales scale) is exactly the aura (NameVerdict: folded
;   names equal; "Sailor" and "Sailor: Admiral" never match each other, a
;   stale or unsettled read is read again). No tile reads as it ->
;   _LogPick equips the results whose names did not read, in turn, until
;   the Roblox log names it, and stops there (a result whose name read as
;   another aura is never equipped). Not found: a stuck search only when no
;   try listed anything (an aura listed before with its name in the box:
;   the rejoin is due at once, _StuckTrip); listed but unconfirmed, a
;   put-back is owed to the next run once, no rejoin -> the button around
;   aura_equip must read "Equip" (or "Unequip" to unequip) and nothing like
;   delete / lock / sell (NeverRe) -> click it -> it must flip to the other
;   word within AuraWaitMs (else the log must already show the change) ->
;   aura_close. The change is remembered for LogLagMs: the log's "Equipped"
;   line follows an unequip only ~2 min later (live 2026-10-27).
;   Already in the wanted state (the button reads the other word) -> no
;   click on it. Every check failing -> nothing clicked on the button.
;
; EQUIP FIRST (settings.ini [Auras] equipFirst=1, default 0; for resolutions
; where the name / button reads fail, 1920x1080 and below): no read of the
; tiles' names, the name panel or the button (_SetAuraFirst). Whether the
; aura is on comes from the last swap seen, else the Roblox log (_Aura): on
; already (or off already, to unequip) -> the storage is not opened (a
; click on Equip would toggle it the wrong way). Else aura_open -> per try
; the Regular / Special tab, the search typed -> result tile 1 clicked when
; its pixels show one (an empty first slot: the other tab next try) ->
; Equip clicked at aura_equip (its calibrated point, never anywhere else)
; -> aura_close. Kept: the storage title before every click (_Refused),
; the purchase prompt guard, the Daily Rewards / Collections checks, the
; checked close. The search must list only the wanted aura first (the
; user's setup: "Sailor" lists "Sailor: Admiral" in front when owned).
;
; NO BLIND CLICKS (live 2026-11-02 09:20: "Eden" searched on the Regular
; tab left the grid empty; a click on the empty slot went through the
; storage into the world, hit a Donation board and opened Roblox's "Buy
; Robux and item ... Buy $4.99" prompt):
;   - a result tile is clicked only when its pixels show one (TileShown: an
;     aura's name / icon has bright pixels, an empty slot is the dim world
;     behind the panel); the first empty slot ends that tab's try (the next
;     try takes the other tab)
;   - every click on the storage (tabs, search box, tiles, Equip, close)
;     needs its title "Aura Storage" read right before (StorageBox)
;   - before every click, a Roblox purchase prompt on screen is closed with
;     Esc (TaskEnv.BuyPrompt, never a click) and the swap stops (0, logged,
;     errors webhook)
; ---------------------------------------------------------------------------

class ObbyTask {
    static BlessingMs := 1500      ; how long the blessing pixel is polled after the route
    static PollMs := 150
    static PixelTol := 20
    static MaxRetries := 3
    static Sailor := "Sailor"
    static AuraIds := ["aura_open", "aura_search", "aura_equip", "aura_close"]
    static MenuMs := 500           ; after opening the storage / typing the search
    static OpenRetryMs := 1000     ; a storage that did not open after its button: waited, then clicked once more
    static SelectMs := 350         ; after clicking the tile / the button
    static ExpandMs := 300         ; after clicking buff_expand
    static ButtonWaitMs := 8000    ; buff_expand hidden (respawn fade after a fall): waited for
    static SettleMs := 1500        ; after the route, before the check: a fall off the top shows first
    static AuraWaitMs := 3000      ; the button flips after Equip / Unequip
    static ClickTries := 3         ; Equip / Unequip clicks while the button keeps its old word
    static HoverMs := 300          ; the mouse rests on Equip this long before the click
    static ClickHoverMs := 150     ; ... and on tabs / the search box / tiles (_Click)
    static LogPickMs := 6000       ; the log has this long to name the aura after Equip (~2 s live; a slow PC more)
    static LogLagMs := 150000      ; the log's "Equipped" line can lag an unequip this long
    static SearchTries := 4
    static MissStreakOne := 2      ; obbies in a row with the blessing missed -> no retry until it shows
    ; Regular / Special tab buttons from aura_search (2560x1440, live
    ; 2026-10-31: search 1146,490; Regular 1248,445; Special 1693,445)
    static Tabs := [{dx: 102, dy: -45}, {dx: 547, dy: -45}]
    ; "Sailor" also lists "Sailor: Admiral" / "Sailor: Flying Dutchman", in
    ; front of plain Sailor (8th on the clip), and the tiles show the names
    ; as logos OCR cannot read live. So the tiles are clicked in turn
    ; (ScanTiles, TileCols per row, TileStep apart, 2560x1440) and the
    ; selected aura's name is read in plain text above [ Information ]
    ; (NameBox, from aura_equip like ButtonBox; live 2026-10-27: "Sailor /
    ; 1 in 12,000,000", only clean at NameScale 2).
    static ScanTiles := 16
    static TileCols := 8
    static TileStep := {dx: 108, dy: 110}
    static NameBox := {dx: -180, dy: -388, w: 350, h: 80}
    static NameScale := 2
    ; the panel is read at each of these (NameVerdict): real frames read
    ; plain Sailor at all of them, Sailor: Flying Dutchman whole only at 3
    ; ("Sailor: tchman" at 2, "Sailor:" at 4)
    static NameScales := [2, 3, 1]
    static PickMs := 300           ; after clicking a tile, before its name is read
    ; Speed (2026-11-13): this._tileHint = the tile each aura was last found
    ; on, per tab ("sailor|1" -> 11). _FindTile checks it first: Sailor was
    ; result 11 on all 52 logged swaps, ~25 s of tile reads every obby run.

    static LogPickEquips := 6      ; _LogPick: at most this many unread results equipped
    static ButtonBox := {dx: -150, dy: -35, w: 300, h: 70}
    ; "[ Information ]" lines under the name (2560x1440, live 2026-11-01:
    ; Equip 840,843, "Rolled at" ~670..900 x 650..700)
    static InfoBox := {dx: -190, dy: -205, w: 380, h: 90}
    static NeverRe := "i)delete|lock|sell|remove|discard"
    static NeverWords := ["delete", "lock", "sell", "remove", "discard"]
    ; "Aura Storage" title, from aura_search (2560x1440 frames: "Auro Storage")
    static StorageBox := {dx: -200, dy: -135, w: 650, h: 85}
    static StorageRe := "i)st[o0]r[ao][go][e3]"
    ; a title read that missed is read again at this scale (live 2026-11-02
    ; 23:27: the PUMPKIN MOON banner's flames over the title; that frame
    ; reads "Storage" at 1x, "Auro Storage" at 2x)
    static StorageScale := 2
    ; the "[ Information ]" header of the storage's left panel, from
    ; aura_equip (2560x1440, every storage frame reads it, no game screen
    ; does): the storage is up even when a banner hides its title
    static PanelBox := {dx: -210, dy: -262, w: 260, h: 66}
    static PanelRe := "i)nf[o0]rmati[o0]n"
    ; the search box's text, from aura_search (2560x1440 storage frames:
    ; "Sailor" / "Soilor" at 3x; nothing at 1x). Read only when result tile
    ; 1 stays empty: 13:54-16:17 2026-11-20 both tabs listed nothing 15 runs
    ; in a row, cleared only by a fresh client (what the box held: unknown)
    static SearchBox := {dx: -86, dy: -20, w: 300, h: 40}
    static SearchScale := 3
    ; The box's "Search" text (empty box) around aura_search: a tester
    ; (2026-12-10, 1920x1080) had aura_search left of the box, so the click
    ; missed it. Read this wide band to find where the field begins.
    static SearchFind := {dx: -500, dy: -40, w: 1000, h: 80}
    static SearchRe := "i)s[e3][a4o]r[c<(]h"
    static SearchOffPx := 40
    static ShotGapMs := 30 * 60000  ; a failure's screenshot at most this often (per kind)
    static CloseTries := 3         ; clicks on the storage's X before giving up
    static TitleWaitMs := 3000     ; panel up, title unread: re-read this long (a banner passes)
    static TitlePollMs := 250
    static ClearTries := 4         ; ClearView rounds (one menu can hide another; four can be up)
    ; a result tile shows: at least TileInk pixels of luminance >= TileLum in
    ; its name rect (real frames: tiles 30..1450 of ~5100, empty slots 0 by
    ; night, day and Hell; the dim world behind the panel peaks ~130)
    static TileLum := 170
    static TileInk := 12

    name := "obby"
    ; An obby run holds the other island tasks until it ends (App._Monitor
    ; asks Holds before a preempt). Live 1920x1080 2026-12-11 05:16: the
    ; craft timer cut in between a missed run and its retry, so the
    ; blessing was not claimed (10 such cuts in the log). Recovery and the
    ; rare-biome potions still interrupt it.
    static NoHold := Map("recovery", true, "potions", true)
    static HoldsName(name) => !ObbyTask.NoHold.Has(String(name))
    Holds(nxt) => IsObject(nxt) && HasProp(nxt, "name") && ObbyTask.HoldsName(nxt.name)
    priority := 5
    _titleSeen := false          ; the storage's title read and nothing closed it since (_Open, _ShutStorage)
    wear := ObbyTask.Sailor      ; the aura PutOnSailor puts on (always Sailor in the macro; tests swap others)
    _logMute := false            ; _LogPick saw no log line after an equip (this swap): no more equips
    logoOk := false              ; first result accepted when its name is an unreadable logo (_FindTile)

    __New(deps := "") {
        this._tileHint := Map()
        this._tabHint := Map()       ; aura -> the storage tab it was last found on (searched first)
        this._skillAuras := Map()    ; lower-case aura -> true: it has skills (SkillBarUp), never put back
        this._offAfterRoll := Map()     ; lower-case aura -> true: taken off after its roll (RolledAuraItem), never put back
        this._skillAsked := false    ; the player was asked to take a skill aura off (no storage steps)
        this._logHint := Map()       ; "aura|tab" -> the tile the Roblox log found it on (an unreadable name)
        this._tabHint["eden"] := 2   ; Eden is on the Special tab (live): a swap to it goes there at once
        ; the hints kept across restarts (speed, 2026-11-17): deps hintPath, a
        ; json next to the data files ("" = memory only, the tests)
        this._hintPath := TaskEnv.Dep(deps, "hintPath", "")
        ; respawn after the run (default yes); the App says no when the sell
        ; trip that follows an obby respawns anyway (speed, 2026-11-17)
        this._respawnAfter := TaskEnv.Dep(deps, "respawnAfter", true)
        this._LoadHints()
        this._env := TaskEnv(deps)
        ; finds text on screen (Ocr.FindText); tests that give their own ocr
        ; and no find get none (no real screen reads)
        this._findFn := TaskEnv.Dep(deps, "find", "")
        if (!IsObject(this._findFn) && !IsObject(TaskEnv.Dep(deps, "ocr", "")))
            this._findFn := (x, y, w, h, re, scale := 1) => Ocr.FindText(x, y, w, h, re, scale)
        this._searchTold := false
        this._auraFn := TaskEnv.Dep(deps, "aura", "")
        if !IsObject(this._auraFn)
            this._auraFn := () => {known: false, name: ""}
        this._set := ""              ; {name, at}: the last aura change seen on the button
        this._owed := ""             ; {prev}: the aura still to put back after a halted run
        ; ... kept across a restart (live 2026-11-29 12:22: F3 mid-obby, the
        ; macro reopened, the owed Jazz_Orchestra was gone from memory and
        ; every later obby left no aura on)
        this._owed := this._ReadOwed()
        this._pickWas := "off"       ; _LogPick: "on" when the aura was worn already
        this.finished := false       ; blessing seen, aura back (App._RunTask; bug hunt 2026-11-27)
        this._uiFailKind := ""       ; the stuck window behind the last failed swap (_UiFail)
        this._retryRestore := false  ; _Restore: failed on a stuck search, owed until after the rejoin
        this._retriedFor := ""       ; the aura that already had its rejoin retry (once per aura)
        this._stuckFor := ""         ; the aura whose stuck search already tripped the rejoin (_StuckTrip)
        this._pickMiss := false      ; the last swap: listed, but no result confirmed (_Restore owes it)
        this._missStreak := 0        ; obbies in a row where every run missed the blessing
        this._btn := ""              ; the button's last OCR read
        this._tab := 1               ; storage tab of the current search try (Tabs index)
        this._abort := false         ; a click was refused (no blind clicks): the swap stops
        if IsObject(this._env.cfg)
            ObbyTask.LoadKnown(this._env.cfg)
    }

    CanRun(state) {
        env := this._env
        if (!IsObject(env.cfg) || !env.cfg.Get("Obby.enabled", 0))
            return false
        if (env.Route(env.cfg.Get("Obby.route", "obby")) == "")
            return false
        ; the aura on now must be known (to put it back after): unknown, the
        ; obby would interrupt another task every interval only to skip itself
        return IsObject(this._AuraCal()) && this._Aura().known
    }

    Run(ctx) {
        env := this._env
        if !IsObject(env.cfg)
            return 0
        steps := env.Route(env.cfg.Get("Obby.route", "obby"))
        c := this._AuraCal()
        if (steps == "" || !IsObject(c))
            return 0
        sw := this.PutOnSailor(ctx, true)
        if !sw.ok {
            if sw.unknown {
                env.Problem("obby:aura", "obby: " sw.why ": obby skipped")
            } else if (sw.why != "stopped") {
                msg := "could not equip Sailor (" sw.why "): obby skipped"
                env.Log("obby: " msg)
                env.Report("errors", "Obby failed", msg, 0xE74C3C)
                ; the search's log pick can leave another aura on (Sailor:
                ; Admiral, live 2560x1440 11:10): the one from before back
                now := this._LogAura()
                if (sw.prev != "" && now != "?" && !ObbyTask.SameAura(now, sw.prev)) {
                    env.Log("obby: " now " went on during the search: " sw.prev " put back")
                    this.PutBack(ctx, {ok: true, had: false, prev: sw.prev})
                }
            }
            return 0
        }

        expand := env.cal.Point("buff_expand")
        pt := env.cal.Point("obby_blessing")
        check := (expand != "" && pt != "")
        retries := check ? ObbyTask.Retries(env.cfg.Get("Obby.retries", 2)) : 0
        ; the route itself misses (live 2026-11-17: every run since 12:50, the
        ; retry walked it again for ~40 s each time): after MissStreakOne
        ; obbies in a row with no blessing, one run until it shows again
        if (retries > 0 && this._missStreak >= ObbyTask.MissStreakOne) {
            retries := 0
            if (this._missStreak = ObbyTask.MissStreakOne)
                env.Log("obby: the blessing was missed " this._missStreak " obbies in a row: one run per obby until it shows (fix the route on Help > Routes)")
        }
        io := env.io
        plays := 0, seen := false, stopped := false, unchecked := false, why := ""
        try {
            Loop retries + 1 {
                if (A_Index > 1 && !this._StillWorn(c, ctx))
                    break
                if !Input.ResetToSpawn(ctx, io)
                    break
                ; the sell trip's zoom (wheel in, then out): a rejoin leaves
                ; Roblox's own zoom and the first run after it went the wrong
                ; way (live 2026-11-17 19:00); the zoom stays for the retry
                if (A_Index = 1 && !this._Zoom(ctx, io))
                    break
                al := ObbyTask.AlignSteps(env.cfg)
                if (al.Length && !Input.PlayRoute(al, ctx, io))
                    break
                if !Input.PlayRoute(steps, ctx, io)
                    break
                plays++
                if !check
                    break
                r := this._CheckBlessing(ctx, expand, pt)
                unchecked := (r < 0)
                seen := (r > 0)
                why := this._why       ; PutBack below clears _why (the error said nothing, 2026-11-17)
                if (seen || unchecked || ctx.ShouldStop())
                    break
            }
        } finally {
            ; A preempt still respawns and removes temporarily equipped Sailor.
            ; A halt defers that cleanup until the next run can send input.
            cleanup := {ok: sw.ok, had: sw.had, prev: ""}
            stopped := ctx.ShouldStop()
            if !CleanupCtx.Halted(ctx) {
                cctx := CleanupCtx(ctx)
                ra := this._respawnAfter
                if (IsObject(ra) ? ra.Call() : ra)
                    Input.ResetToSpawn(cctx, io)
                this.PutBack(cctx, cleanup)
            } else {
                this.Owe(cleanup)
            }
        }
        ; done for this interval only with the blessing and nothing owed: a
        ; preempt after that must not walk the obby again at once
        this.finished := seen && !IsObject(this._owed)
        if stopped
            return seen ? 1 : 0

        if seen
            this._missStreak := 0
        else if (check && plays > 0 && !unchecked)
            this._missStreak++
        if seen {
            env.Log("obby: Basic Blessing claimed")
            env.Report("obby", "Obby", "Basic Blessing claimed")
            return 1
        }
        if !check {
            if (plays > 0) {
                env.Log("obby: ran the obby (unchecked: buff_expand / obby_blessing not calibrated)")
                env.Report("obby", "Obby", "ran the obby (unchecked: calibrate buff_expand and obby_blessing to check it)")
            }
            return 0
        }
        if unchecked {
            msg := "ran the obby, but the Basic Blessing was not checked: " why
            env.Log("obby: " msg)
            env.Report("errors", "Obby not checked", msg, 0xE74C3C)
            return 0
        }
        if (plays > 0) {
            msg := "the Basic Blessing never showed after " plays " run(s) (a jump missed? Test the obby route on Help > Routes, or re-record it)"
            env.Log("obby: " msg)
            env.Report("errors", "Obby failed", msg, 0xE74C3C)
        }
        return 0
    }

    ; Before a retry: the Roblox log names another aura than Sailor -> Sailor
    ; put on again (live 2026-11-23 11:49 / 14:11, 2026-11-24 07:49 / 17:51:
    ; ~45 s after the swap the log said "Aura: :Flushed:_Pumpkinity equipped
    ; before", not the macro's doing, and both retries walked without
    ; Sailor: 12 misses). -> false: not on again (stopped, or the swap
    ; failed: logged), no more runs.
    _StillWorn(c, ctx) {
        now := this._LogAura()
        if (now = "?" || ObbyTask.SameAura(now, this.wear))
            return true
        env := this._env
        env.Log("obby: the Roblox log says " (now = "" ? "no aura" : now) " is on, not " this.wear " (it changed during the run): " this.wear " put on again before the retry")
        r := this._SetAura(c, this.wear, true, CleanupCtx(ctx))
        if (r = 0)
            env.Log("obby: could not put " this.wear " on again (" this._why "): no more runs")
        return r > 0
    }

    ; Sailor on. -> {ok, had (already on), prev (the aura before), unknown
    ; (the aura on now is not known: nothing done), why}.
    PutOnSailor(ctx, unequipAfter := false) {
        c := this._AuraCal()
        if !IsObject(c)
            return {ok: false, had: false, prev: "", unknown: false
                , why: "the aura storage is not calibrated (Help > Calibrate: aura_open, aura_search, aura_tile_rect, aura_equip, aura_close)"}
        ; the swap finishes on a preempt (it takes seconds); only a real halt
        ; cuts it short
        cctx := CleanupCtx(ctx)
        if IsObject(this._owed) {
            ; a run was halted with Sailor on: its aura from before still goes back
            r := this._SetAura(c, this.wear, true, cctx)
            return {ok: r > 0, had: false, prev: this._owed.prev, unknown: false, why: (r < 0) ? "stopped" : this._why}
        }
        cur := this._Aura()
        if !cur.known
            return {ok: false, had: false, prev: "", unknown: true
                , why: "the aura you have on is unknown (no 'Equipped' line in the Roblox log yet)"}
        ; the storage's button, not the log, says whether Sailor is on: after
        ; an unequip the log can say "Sailor" for minutes (live 2026-10-27),
        ; and then the aura before was none
        r := this._SetAura(c, this.wear, true, cctx, &was)
        had := (was = "on")
        prev := had ? this.wear : ObbyTask.SameAura(cur.name, this.wear) ? "" : cur.name
        if (r < 0 && !had)
            this.Owe({ok: true, had: false, prev: unequipAfter ? "" : prev})   ; Sailor may be on
        return {ok: r > 0, had: had, prev: prev, unknown: false, why: (r < 0) ? "stopped" : this._why}
    }

    ; The aura from before PutOnSailor (info) back. -> true when done / nothing
    ; to do. Halted part way, the aura stays owed to the next PutOnSailor.
    PutBack(ctx, info) {
        if (!IsObject(info) || !info.ok || info.had)
            return true
        c := this._AuraCal()
        if !IsObject(c)
            return false
        cctx := CleanupCtx(ctx)
        prev := info.prev
        if (prev != "" && this._skillAuras.Has(StrLower(prev))) {
            this._env.Log("obby: " prev " has skills (E is one of them): not put back, no aura on")
            prev := ""
        }
        if (prev != "" && this._offAfterRoll.Has(StrLower(prev))) {
            this._env.Log("obby: " prev " was taken off after its roll (Take off rolled auras): not put back, no aura on")
            prev := ""
        }
        ok := this._Restore(c, prev, cctx)
        if (ok && prev != "" && this.SkillBarUp())
            ok := this._SkillOff(c, prev, cctx) > 0
        if (!ok && (cctx.ShouldStop() || this._retryRestore))
            this.Owe(info)                              ; halted, or the search was stuck: after the rejoin
        else
            this._PayOwed()                             ; done, or failed and reported
        return ok
    }

    ; PutBack could not run (F3 / pause / Roblox not in front, or a route
    ; Record cancelled): the next PutOnSailor keeps info.prev as the aura to
    ; put back, instead of taking Sailor for the user's own aura.
    Owe(info) {
        if (IsObject(info) && info.ok && !info.had) {
            this._owed := {ok: true, had: false, prev: info.prev}
            this._WriteOwed()
        }
    }

    ; The owed aura's file: next to the hints (deps hintPath; "" = memory
    ; only). One line "prev=<aura>" ("prev=" = no aura before: Sailor off).
    _OwedPath() => (this._hintPath = "") ? "" : RegExReplace(this._hintPath, "i)\.json$", "") "_owed.txt"

    _ReadOwed() {
        p := this._OwedPath()
        if (p = "" || !FileExist(p))
            return ""
        try {
            t := Trim(FileRead(p, "UTF-8"), " `t`r`n")
            if (SubStr(t, 1, 5) = "prev=")
                return {ok: true, had: false, prev: SubStr(t, 6)}
        }
        return ""
    }

    _WriteOwed() {
        p := this._OwedPath()
        if (p = "")
            return
        try {
            f := FileOpen(p, "w", "UTF-8")
            f.Write("prev=" this._owed.prev)
            f.Close()
        }
    }

    _PayOwed() {
        this._owed := ""
        p := this._OwedPath()
        if (p != "" && FileExist(p))
            try FileDelete(p)
    }

    Owed() => IsObject(this._owed) ? this._owed.prev : ""

    ; Obby.retries as a whole number in 0..MaxRetries (junk -> 1).
    ; START ALIGNMENT (settings, default off; live 2026-11-18: a miss and a
    ; success split ~20 s in at the drop to the dock, the spawn 1-3 studs
    ; apart): Obby.align, then Obby.alignOffset, each "key:ms[,key:ms...]"
    ; (w a s d only, 1..AlignMaxMs each): every key held its ms after the
    ; camera reset (and the first run's zoom), before the route - into the
    ; spawn's walls so every run starts from one spot; the offset walks from
    ; there to where the recording started. The route recorder (Help >
    ; Routes) plays the same before an obby recording, the route test too.
    static AlignKeys := Map("w", 1, "a", 1, "s", 1, "d", 1)
    static AlignMaxMs := 5000
    static AlignGapMs := 150     ; between two holds: the character stops

    ; "key:ms, key:ms" -> [{k, ms}]; a broken or unknown entry is left out
    static ParseAlign(s) {
        out := []
        for part in StrSplit(String(s), ",") {
            if !RegExMatch(Trim(part), "i)^([a-z]+)\s*:\s*(\d+)$", &m)
                continue
            k := StrLower(m[1]), ms := Integer(m[2])
            if (ObbyTask.AlignKeys.Has(k) && ms >= 1 && ms <= ObbyTask.AlignMaxMs)
                out.Push({k: k, ms: ms})
        }
        return out
    }

    ; Obby.align then Obby.alignOffset as route steps for Input.PlayRoute
    ; ([] = off)
    static AlignSteps(cfg) {
        steps := []
        if !IsObject(cfg)
            return steps
        for name in ["Obby.align", "Obby.alignOffset"]
            for h in ObbyTask.ParseAlign(cfg.Get(name, ""))
                steps.Push([h.k, "down", h.ms]), steps.Push([h.k, "up", ObbyTask.AlignGapMs])
        return steps
    }

    static Retries(v) {
        if !IsNumber(v)
            return 1
        return Max(0, Min(ObbyTask.MaxRetries, Integer(v)))
    }

    ; Two aura names are the same aura (game font folded).
    static SameAura(a, b) => (GameLists.Fold(a) != "" && GameLists.Fold(a) == GameLists.Fold(b))

    ; The name panel's OCR names `aura`: every line but the rarity ("1 in
    ; 12,000,000", any line with a digit), joined, folds to the name, a
    ; letter of slack from 8. "Sailor:" + "Flying Dutchman" is not Sailor.
    ; What to type in the storage search: the name's longest word. The log
    ; writes names as ":Flushed:_Pumpkinity" / "Kyawthuite_Remembrance"
    ; (emoji codes, _ for spaces), which the search never matches
    ; (live 2026-11-01); the tiles are still checked by NameIs.
    static SearchText(name) {
        best := "", p := 1
        while (p := RegExMatch(String(name), "[A-Za-z]+", &m, p)) {
            if (StrLen(m[0]) > StrLen(best))
                best := m[0]
            p += m.Len
        }
        return (best != "") ? best : String(name)
    }

    static NameIs(text, aura) => ObbyTask.NameRead(text, aura) = "same"

    ; One read of the name panel against `aura` (exact name after folding:
    ; case, _ / : / spaces, the game font's o = a and l = i).
    ; -> "same" | "other" (a different aura: letters `aura` does not have,
    ; or "Sailor:" for Sailor, a name that goes on past it) | "unread"
    ; (nothing, or a partial / garbled read that could still be `aura`).
    ; "Sailor" and "Sailor: Admiral" never match each other either way.
    static NameRead(text, aura) {
        want := GameLists.Fold(aura)
        p := ObbyTask._NameParts(text)
        f := p.f
        if (f = "" || want = "")
            return "unread"
        ; stroke marks only (live 2026-11-29 15:01: Jazz : Orchestra's script
        ; font read 'I Ill', '1 111'): no name was read
        if RegExMatch(f, "^[i1]+$")
            return "unread"
        if p.cont                                       ; "Sailor:" + a name the read lost
            return (StrLen(f) < StrLen(want) && SubStr(want, 1, StrLen(f)) == f) ? "unread" : "other"
        if ((f == want) || (StrLen(want) >= 8 && GameLists.Distance(f, want) <= 1))
            return "same"
        ; small UI (16:10 at 1440x900, live 2026-11-11): plain Sailor read
        ; 'Sanor'. Two letters off a 5+ letter name counts, unless the read
        ; is itself a real aura name (the search already narrowed the tiles)
        if (StrLen(want) >= 5 && Abs(StrLen(f) - StrLen(want)) <= 2 && GameLists.Distance(f, want) <= 2 && !ObbyTask._IsKnownOther(f, want))
            return "same"
        v := ObbyTask._Extra(f, want) > Max(1, StrLen(f) // 5) ? "other" : "unread"
        ; a read that is no real aura name is noise (logo fonts: Luminosity
        ; read 'LVIßTOSITY' / 'xvnmrosrrr', live 2026-11-10), not "another
        ; aura": it stays unread so the log check may try that tile. A real
        ; lookalike (Sailor: Admiral) is a known name and stays "other".
        if (v = "other" && !ObbyTask._IsKnown(f))
            v := "unread"
        return v
    }

    ; Folded names of every aura in data\auras.json (set by __New from the
    ; config; "" = no list, then every read counts as a real name).
    static Known := ""

    static _IsKnown(f) {
        if !(IsObject(ObbyTask.Known) && ObbyTask.Known.Count)
            return true
        if ObbyTask.Known.Has(f)
            return true
        for k in ObbyTask.Known
            if (Abs(StrLen(k) - StrLen(f)) <= 1 && GameLists.Distance(f, k) <= 1)
                return true
        return false
    }

    ; f is a known aura name other than want, or one letter off one that the
    ; search for want can list (its name holds want: Sailor: Admiral for
    ; Sailor). 'Sanor' is one letter off Solar too, but a Sailor search never
    ; lists Solar (live 1366x768, 2026-11-11)
    static _IsKnownOther(f, want) {
        if !(IsObject(ObbyTask.Known) && ObbyTask.Known.Count)
            return false
        if (f != want && ObbyTask.Known.Has(f))
            return true
        for k in ObbyTask.Known
            if (k != want && InStr(k, want) && Abs(StrLen(k) - StrLen(f)) <= 1 && GameLists.Distance(f, k) <= 1)
                return true
        return false
    }

    static LoadKnown(cfg) {
        m := Map()
        try {
            for e in Auras.List(cfg) {
                n := GameLists.Fold(e["name"])
                if (n != "")
                    m[n] := true
            }
        }
        if m.Count
            ObbyTask.Known := m
    }

    ; Reads of the same panel at several scales (NameScales) -> one verdict.
    ; "same" only when no read contradicts it: a read with letters the same
    ; read lacks, or one that reads the same name and then a colon
    ; ("Sailor:" next to "Sailor" is Sailor: Admiral cut short), makes it
    ; "unread". Else
    ; "other" when any read is another aura, else "unread".
    static NameVerdict(texts, aura) {
        same := "", other := false
        for t in texts {
            v := ObbyTask.NameRead(t, aura)
            if (v = "same" && same = "")
                same := ObbyTask._NameParts(t).f
            other := other || (v = "other")
        }
        if (same = "")
            return other ? "other" : "unread"
        for t in texts {
            p := ObbyTask._NameParts(t)
            if (p.f = "")
                continue
            if ((p.cont && p.f == same) || ObbyTask._Extra(p.f, same) > Max(1, StrLen(p.f) // 5))
                return "unread"
        }
        return "same"
    }

    ; The panel text's name lines (the rarity line left out: any line with a
    ; digit, or "i in" as 3x reads "1 in 80,000,000") -> {f: folded, cont:
    ; ends with a colon (the name goes on)}.
    static _NameParts(text) {
        s := ""
        for line in StrSplit(String(text), "`n", "`r") {
            line := ObbyTask._NoBoard(line)
            ; the rarity on the name's line, misread without digits: 'Sailor
            ; npoo,ooo' / 'Sailor 12poopoo' for "1 in 100,000" (live 1600x900,
            ; 2560x1440): cut at the first word with a comma or a digit
            line := RegExReplace(RegExReplace(line, "(^|\s+)\S*[,\d]\S*.*$"), "(\s+\S{0,3})?\s+in(\s.*)?$")
            ; ...and with no digit or comma at all: "npoopoo" (live 2560x1440)
            line := RegExReplace(line, "i)(^|\s+)[nu1il2]{0,2}[po0][po0.]{3,}\s*$")
            ; ...the "1 in" before it read 'I i"' / 'l in' (live 2026-12-28
            ; and 12-31: tile 13 unread, Sailor never taken off)
            line := RegExReplace(line, "(^|\s+)[Il|]\s+i[n`"'”’]+\s*$")
            ; ...and its "in" alone on a line of its own, the digits lost
            ; ('Sailor`nin', live 2026-11-18 11:39: the verdict went unread,
            ; Sailor: Admiral and an unread result were equipped first).
            ; Lower case only: a name's "In..." stays
            if RegExMatch(line, "^\W*(\S{0,2}\s+)?in\W*$")
                continue
            if !RegExMatch(line, "\d|^\W*\S{0,2}\s+in(\s|$)")
                s .= line " "
        }
        return {f: GameLists.Fold(s), cont: RegExMatch(s, ":[^A-Za-z]*$") > 0}
    }

    ; The name panel is see-through: the spawn's world boards ("COLLECTED
    ; STAT", "MOST ROLLED") behind it get into the read ('Sailor :TED STAT',
    ; ':TED STAT Sailor', live 2026-11-17 PUMPKIN MOON: Sailor never read, the
    ; obby skipped). Their all-caps pieces (3+ letters, with the junk before
    ; them) go.
    static Boards := ["COLLECTED", "STATS", "MOST", "ROLLED"]
    static _NoBoard(line) {
        ; a garbled board word right before a board piece ('XED STAT') goes too,
        ; the piece cut short as well ('Sailor MED STA-', live 2026-11-18 12:58:
        ; Sailor never read, Sailor: Admiral equipped by the log pick)
        ; ...glued to the name in mixed case ('CTED sTATSailor', 'Sailor eTED
        ; STAT', live 2026-11-18 14:02: Sailor never read, the obby skipped):
        ; STAT glued before a capital, then a 3-letter-or-less + TED piece
        line := RegExReplace(line, "(\b[A-Za-z:]{0,3}TED\s*)?[sS]TATS?(?=[A-Z][a-z])", " ")
        line := RegExReplace(line, "(^|[\s:;}|)\]({\[]+)[A-Za-z:]{0,3}TED(?=\s+[sS]TA)", " ")
        out := RegExReplace(line, "[\s:;}|)\]({\[]*\b[A-Z]{2,}\b(?=\s+(STA(TS?)?|ROLL(ED)?)\b)", " "), pos := 1
        while RegExMatch(out, "[\s:;}|)\]({\[]*\b([A-Z]{3,})\b", &m, pos) {
            piece := false
            for w in ObbyTask.Boards
                piece := piece || InStr(w, m[1], true)
            if piece {
                out := SubStr(out, 1, m.Pos - 1) " " SubStr(out, m.Pos + m.Len)
                pos := m.Pos + 1
            } else
                pos := m.Pos + m.Len
        }
        return Trim(out)
    }

    ; Letters of a not matched in b (in order: a - the longest common
    ; subsequence). OCR drops letters; letters b lacks mean another name.
    static _Extra(a, b) {
        la := StrLen(a), lb := StrLen(b)
        if (la = 0 || lb = 0)
            return la
        prev := []
        Loop lb + 1
            prev.Push(0)
        Loop la {
            ch := SubStr(a, A_Index, 1)
            cur := [0]
            Loop lb
                cur.Push((ch == SubStr(b, A_Index, 1)) ? prev[A_Index] + 1 : Max(prev[A_Index + 1], cur[A_Index]))
            prev := cur
        }
        return la - prev[lb + 1]
    }

    ; Pure: px (Array of w*h 0xRRGGBB, a tile's name rect) shows a result
    ; tile (bright name / icon pixels), not an empty slot. Malformed -> false.
    static TileShown(px, w, h) {
        if !(px is Array && w > 0 && h > 0 && px.Length = w * h)
            return false
        n := 0
        for c in px {
            c := c & 0xFFFFFF
            if ((((c >> 16) & 0xFF) * 299 + ((c >> 8) & 0xFF) * 587 + (c & 0xFF) * 114) // 1000 >= ObbyTask.TileLum)
                if (++n >= ObbyTask.TileInk)
                    return true
        }
        return false
    }

    ; Result tile k (1 = top left) of the storage grid from the first tile's rect.
    static TileRect(first, k) {
        s := ObbyTask.TileStep, cols := ObbyTask.TileCols
        return {x: first.x + Mod(k - 1, cols) * s.dx, y: first.y + ((k - 1) // cols) * s.dy, w: first.w, h: first.h}
    }

    ; c's calibrated spots named (the ones it has), for ChatGuard.ClearFor.
    static _Spots(c, names*) {
        out := []
        for n in names
            if (IsObject(c) && c.HasOwnProp(n) && IsObject(c.%n%))
                out.Push(c.%n%)
        return out
    }

    ; -> {open, search, tile, equip, close} or "" (missing steps logged once).
    _AuraCal() {
        env := this._env
        c := {}
        for id in ObbyTask.AuraIds {
            p := env.Point(id)
            if (p == "")
                return ""
            c.%id% := p
        }
        r := env.Rect("aura_tile_rect")
        if (r == "")
            return ""
        c.aura_tile_rect := r
        ; Live 1024x768 (2026-12-09 14:55): the centred storage scale put
        ; the sidebar click at y310 on Collections. Storage spans y268..304;
        ; the stretched position lands there. A manual capture already fits.
        if (Screen.cw = 1024 && Screen.ch = 768
            && !(HasMethod(env.cal, "RecordedAt") && env.cal.RecordedAt("aura_open") = "1024x768")) {
            p := c.aura_open.Clone()
            sidebar := Screen.Convert(p, "S", "C")
            p.x := sidebar.x, p.y := sidebar.y
            c.aura_open := p
        }
        return c
    }

    ; The aura worn now: the last change this task saw on the button for
    ; LogLagMs (the log's "Equipped" line only follows an unequip ~2 min
    ; later: live 2026-10-27), else the Roblox log (deps.aura).
    _Aura() {
        if (IsObject(this._set) && this._env.Now() - this._set.at < ObbyTask.LogLagMs)
            return {known: true, name: this._set.name}
        a := ""
        try a := (this._auraFn)()
        if !IsObject(a)
            return {known: false, name: ""}
        return {known: a.known ? true : false, name: String(a.name)}
    }

    ; The selected aura's name panel read at every NameScales scale.
    ; -> {v: NameVerdict, text: the NameScale read, all: the reads joined}
    _ReadName(c, aura) {
        n := ObbyTask.NameBox, texts := [], all := ""
        for s in ObbyTask.NameScales {
            t := String((this._env.ocrFn)(c.aura_equip.x + n.dx, c.aura_equip.y + n.dy, n.w, n.h, s))
            texts.Push(t)
            all .= t "|"
        }
        return {v: ObbyTask.NameVerdict(texts, aura), text: texts[1], all: all}
    }

    ; The tile / tab / log hints from the file (a missing or broken file: none).
    _LoadHints() {
        this._hintBase := ObbyTask._ReadHints(this._hintPath)
        for name, m in this._HintMaps()
            for k, n in this._hintBase[name]
                m[k] := n
    }

    _HintMaps() => Map("tile", this._tileHint, "tab", this._tabHint, "log", this._logHint)

    ; the hint file's three maps (whole numbers only; missing / broken: empty)
    static _ReadHints(path) {
        out := Map("tile", Map(), "tab", Map(), "log", Map())
        if (path = "" || !FileExist(path))
            return out
        try {
            v := Json.Parse(FileRead(path, "UTF-8"))
            for name, m in out
                if (v is Map && v.Has(name) && v[name] is Map)
                    for k, n in v[name]
                        if IsInteger(n)
                            m[k] := n
        }
        return out
    }

    ; Each ObbyTask keeps the hints in one file (the Halloween hunt's swap did too):
    ; the file is read again and only what THIS one changed since it last
    ; read it is written over it (a whole-map save dropped the other's
    ; entries, 2026-11-18 review); both then hold the merged hints.
    _SaveHints() {
        if (this._hintPath = "")
            return
        try {
            f := ObbyTask._ReadHints(this._hintPath)
            base := this.HasOwnProp("_hintBase") ? this._hintBase : Map("tile", Map(), "tab", Map(), "log", Map())
            for name, m in this._HintMaps() {
                for k, n in m
                    if !(base[name].Has(k) && base[name][k] = n)
                        f[name][k] := n
                for k, n in base[name]
                    if (!m.Has(k) && f[name].Has(k))
                        f[name].Delete(k)
            }
            fh := FileOpen(this._hintPath, "w", "UTF-8")
            fh.Write(Json.Stringify(f))
            fh.Close()
            for name, m in this._HintMaps() {
                m.Clear()
                for k, n in f[name]
                    m[k] := n
            }
            this._hintBase := ObbyTask._ReadHints(this._hintPath)
        }
    }

    ; Speed (2026-11-13): the search starts on the tab the aura was found on
    ; last time (Eden: Special; the Regular pass before it cost ~4 s a swap).
    _TabOffset(aura) {
        t := this._tabHint.Has(StrLower(aura)) ? this._tabHint[StrLower(aura)] : 1
        return t - 1
    }

    ; Clicks the result tiles in turn until the selected aura's name is
    ; `aura` (it stays selected). -> its tile number | 0 none of the first
    ; ScanTiles | -1 stopped. first = the first tile's name (for the log).
    ; Every tile's verdict lands in this._tileReads (k -> "other" | "unread")
    ; for _LogPick, which never equips a tile that read as another aura.
    ; A read that did not settle (nothing, or the same text as the tile
    ; before: the panel still showing the last aura) is read once more
    ; after PickMs, so a stale name never marks the wanted tile "other".
    _FindTile(c, aura, ctx, &first) {
        env := this._env
        first := ""
        this._tileReads := Map()
        this._tileHas := Map()               ; k -> its reads hold the wanted name (_LogPick tries those first)
        seen := "", last := ""
        tabName := (this._tab = 2 ? "Special" : "Regular")
        hintKey := StrLower(aura) "|" this._tab
        hint := this._tileHint.Has(hintKey) ? this._tileHint[hintKey] : 0
        order := []
        ; another tab keeps its own scroll too (_ScrollTop)
        if (!this._TileHere(ObbyTask.TileRect(c.aura_tile_rect, 1)) && this._ScrollTop(c, ctx) < 0)
            return -1
        if (hint > 1 && hint <= ObbyTask.ScanTiles && this._TileHere(ObbyTask.TileRect(c.aura_tile_rect, hint)))
            order.Push(hint)                     ; where it was last time, first
        Loop ObbyTask.ScanTiles
            if !(order.Length && A_Index = hint)
                order.Push(A_Index)
        for k in order {
            if ctx.ShouldStop()
                return -1
            r := ObbyTask.TileRect(c.aura_tile_rect, k)
            here := this._TileHere(r)
            ; a tester (2026-12-23) had two tiles and the second read empty:
            ; one more look, the mouse off the grid, before believing it
            if (!here && k > 1) {
                env.io.MoveTo(c.aura_search.x, c.aura_search.y)
                if !env.Wait(ObbyTask.PickMs, ctx)
                    return -1
                here := this._TileHere(r)
            }
            if !here {
                ; an empty slot: no more results on this tab (and never a
                ; click there: it goes through into the world)
                env.Log("obby: result tile " k " on the " tabName " tab is empty: no more results there")
                break
            }
            if !this._Click({x: r.x + r.w // 2, y: r.y + r.h // 2}, ctx, c)
                return -1
            if !env.Wait(ObbyTask.PickMs, ctx)
                return -1
            rd := this._ReadName(c, aura)
            if (rd.v != "same" && (rd.v = "unread" || rd.all == last)) {
                if !env.Wait(ObbyTask.PickMs, ctx)
                    return -1
                rd := this._ReadName(c, aura)
            }
            last := rd.all
            text := rd.text
            if (k = 1)
                first := text
            this._tileReads[k] := rd.v
            this._tileHas[k] := InStr(GameLists.Fold(rd.all), GameLists.Fold(aura)) > 0
            seen .= (seen = "" ? "" : ", ") k " '" SubStr(Trim(RegExReplace(text, "\s+", " ")), 1, 24) "'"
            if (rd.v = "same") {
                env.Log("obby: " aura " is result " k " on the " tabName " tab (its name read)")
                this._tileHint[hintKey] := k
                this._tabHint[StrLower(aura)] := this._tab
                this._SaveHints()
                return k
            }
            ; the name in the first read but no match: every scale's read, to
            ; see which one said no (live 2560x1440: 'Sailor 12poopoo')
            if InStr(GameLists.Fold(text), GameLists.Fold(aura))
                env.Log("obby: tile " k " reads " rd.v ": '" SubStr(RegExReplace(rd.all, "\s+", " "), 1, 120) "'")
            ; logoOk: some auras' names show as a logo there that OCR cannot
            ; read (Eden, live 2026-10-31). Then the first result is taken
            ; when its panel reads nothing but its button reads Equip /
            ; Unequip (logoOk; the obby keeps the strict check).
            ; The button shows with nothing selected too (an empty search,
            ; live 2026-11-01), so the info panel must show the selected
            ; aura's lines ("Rolled at: ...", "With luck of ...").
            ; Special tab only: Luminosity's name is a logo too, and a search
            ; that did not take listed every Regular aura (2026-11-01: it
            ; equipped Luminosity for Eden)
            if (k = 1 && this.logoOk && this._tab = 2 && RegExReplace(rd.all, "[\s|]") = "" && this._Selected(c) && RegExMatch(this._Button(c), "^(on|off)$"))
                return 1
        }
        if (seen != "")
            env.Log("obby: no result on the " tabName " tab reads as " aura ": " SubStr(seen, 1, 300))
        ; the last screen shows the Special tab only: keep this one too
        if (seen != "" && this._tab = 1)
            this._Shot("aura search on the Regular tab")
        return 0
    }

    ; Equip (equip=true) or unequip `aura` from the aura storage. -> 1 done
    ; (confirmed by the button flipping) | 0 not (this._why says why) | -1
    ; stopped. was = the button before any click: "on" | "off" | "".
    ; Stopped part way, the storage is still closed unless halted (Roblox may
    ; not be in front then): the next task must not find it open.
    ; The Aura Collections screen left open covers the storage: closed first,
    ; and looked for once more after a search whose first tile read nothing
    ; (the chat overlaps its title, so a read can miss it), then one retry.
    ; A click refused by the checks (no blind clicks, header) stops it too:
    ; 0, this._why says why.
    ; The Aura Storage scales evenly and stays centred where the rest of the
    ; UI stretches (16:10, live 1440x900): the whole swap maps in Screen
    ; mode "C" (the same pixels at 16:9).
    _SetAura(c, aura, equip, ctx, &was := "") {
        ; an early return (stopped while closing a Collections screen left
        ; open) left `was` unset and PutOnSailor threw (live 2026-11-10 23:31
        ; and 11-11 03:26, "local variable has not been assigned", Obby:316)
        was := ""
        old := Screen.Mode
        Screen.Mode := "C"
        try
            return this._SetAuraM(c, aura, equip, ctx, &was)
        finally
            Screen.Mode := old
    }

    _SetAuraM(c, aura, equip, ctx, &was := "") {
        if (this._Uncover(ctx) < 0)
            return -1
        env := this._env
        if Input.DailyUp(env.io, env.ocrFn) {           ; its tiles would read as the storage's
            this._why := "the Daily Rewards popup is over the game: not clicked"
            was := ""
            return 0
        }
        this._empty := false
        r := this._SetAuraOnce(c, aura, equip, ctx, &was)
        ; the popup may have come up during the swap
        if (r = 0 && (this._empty || Input.DailyUp(env.io, env.ocrFn)) && this._Uncover(ctx) = 1)
            r := this._SetAuraOnce(c, aura, equip, ctx, &was)
        ; done or not: no popup or Collections screen left over the game either
        if !CleanupCtx.Halted(ctx)
            this._Uncover(CleanupCtx(ctx))
        return r
    }

    Covered() {
        env := this._env
        if Input.PurchaseUp(env.io, env.ocrFn)
            return "purchase"
        if Input.DailyUp(env.io, env.ocrFn)
            return "daily rewards"
        if this.QuestUp()
            return "quest"
        if Input.CollectionsUp(env.io, env.ocrFn)
            return "collections"
        if this.InvUp()
            return "inventory"
        if this.ShopUp()
            return "ugc shop"
        if this.RaidUp()
            return "raid"
        if this.JockUp()
            return "jock dialog"
        c := this._AuraCal()
        if (IsObject(c) && Screen.WithMode("C", () => this._Open(c) || this._Panel(c)))
            return "storage"
        return ""
    }

    ; ClearView's lines per screen: [closed, not closed] ("" = none; the
    ; popups' lines come from _Uncover / BuyPrompt / _ShutStorage)
    static ClearLogs := Map(
        "quest", ["the Quest Board page was over the game: closed it", "the Quest Board page is over the game and was not closed"],
        "raid", ["the raid window was over the game: closed it", "the raid window is over the game and was not closed"],
        "inventory", ["the Inventory was over the game: closed it", "the Inventory is over the game and was not closed"],
        "ugc shop", ["the UGC Shop was over the game: closed it", "the UGC Shop is over the game and was not closed"],
        "jock dialog", ["Jock's dialog was over the game: Leave clicked, closed", "Jock's dialog is over the game and was not closed"],
        "storage", ["the Aura Storage window was open over the game: closed it", ""])

    ClearView(ctx) {
        env := this._env
        Loop ObbyTask.ClearTries {
            what := this.Covered()
            if (what = "" || ctx.ShouldStop())          ; halted: nothing sent (Roblox may not be in front)
                return what
            r := this.CloseCovered(what, ctx)
            if ((r = 1 || r = 2) && ObbyTask.ClearLogs.Has(what) && ObbyTask.ClearLogs[what][r] != "")
                env.Log("obby: " ObbyTask.ClearLogs[what][r])
            if (r < 0 || r = 2)
                return what
        }
        what := this.Covered()
        if (what != "")
            env.Log("obby: the " what " screen is still over the game")
        return what
    }

    ; Closes one Covered() screen, each by its own checked way (a purchase
    ; prompt: Esc, never a click). quiet: no "obby:" lines (Tidy logs).
    ; -> 1 closed (or gone) | 0 not up | 2 still up or refused | -1 stopped
    CloseCovered(what, ctx, quiet := false) {
        env := this._env
        switch what {
            case "purchase":
                if quiet
                    return Input.ClosePurchase(env.io, env.ocrFn) = 2 ? 2 : 1
                env.BuyPrompt("obby")                   ; Esc, logged (never a click)
                return 1
            case "daily rewards":
                r := quiet ? Input.CloseDaily(ctx, env.io, env.ocrFn) : this._Uncover(ctx)
                return (r < 0) ? -1 : (r = 2) ? 2 : 1
            case "collections":
                r := quiet ? Input.CloseCollections(ctx, env.io, env.ocrFn) : this._Uncover(ctx)
                return (r < 0) ? -1 : (quiet && r = 2) ? 2 : 1
            case "quest":
                return this._CloseQuest(ctx)
            case "raid":
                return this._CloseRaid(ctx)
            case "inventory":
                return Screen.WithMode("C", () => this._CloseInventory(ctx))
            case "ugc shop":
                return Screen.WithMode("C", () => this._CloseByX(ctx, () => this.ShopUp(), "the UGC Shop's X"))
            case "jock dialog":
                return this._CloseByX(ctx, () => this.JockUp(), "Jock's Leave", ObbyTask.JockLeave)
            case "storage":
                return Screen.WithMode("C", () => this._ShutStorage(this._AuraCal(), ctx)) ? 1 : 2
            case "title":
                r := Input.ClickPlay(ctx, env.io, env.ocrFn)
                return (r = 0) ? 1 : r
        }
        return 0
    }

    ; Tidy's names for the Covered() screens.
    static TidyLabels := Map("title", "title screen", "purchase", "purchase prompt", "daily rewards", "Daily Rewards popup"
        , "quest", "Quest Board page", "collections", "Aura Collections screen", "inventory", "Inventory"
        , "ugc shop", "UGC Shop", "raid", "raid window", "jock dialog", "Jock dialog", "storage", "Aura Storage")

    ; The App's between-tasks leftover (Tidy): every screen Covered() knows
    ; (full), or only a purchase prompt (after fishing / limbo: they open
    ; nothing else, and run between every chat check).
    TidyItem(full := true) {
        env := this._env
        names := Map()
        for k, v in ObbyTask.TidyLabels
            names[v] := k
        up := full ? () => this._TidyLabel(Input.TitleUp(env.io, env.ocrFn) ? "title" : this.Covered())
            : () => Input.TitleUp(env.io, env.ocrFn) ? ObbyTask.TidyLabels["title"]
                : Input.PurchaseUp(env.io, env.ocrFn) ? ObbyTask.TidyLabels["purchase"] : ""
        return {up: up, close: (label, ctx) => this.CloseCovered(names.Has(label) ? names[label] : "", ctx, true)}
    }

    ; SKILL AURAS (live 2026-11-28 21:46..22:03, Tree House): an aura with
    ; skills shows them as a bar bottom right, one row per key (R F T E Q:
    ; "Enchanted Shockwave", "Nature's Guard", ...). E is one of them, and E
    ; is the key that talks to Captain Flarg and starts Memory Match: every
    ; sell walk "missed the shop" (read ''), 4 re-walks -> paused, and the
    ; obby put Tree House back after every run (the aura from before). The
    ; bar reads as 5 rows on the real frames (skill_aura_*); no other frame
    ; has 3 rows of words there.
    static SkillBox := {x: 2010, y: 1050, w: 540, h: 260}
    static SkillMinRows := 3
    ; The "Potion Auto Added" message sits in the same place and reads as 4
    ; rows (live 2026-12-09: Sailor "has skills" 13 times one night, and on a
    ; tester's 1440x1080 run); skill names never say "automatically".
    static SkillRows(text) {
        if RegExMatch(String(text), "i)automatically|auto\s*added")
            return 0
        n := 0
        for l in StrSplit(String(text), "`n", "`r")
            if RegExMatch(l, "[A-Za-z]{4}")
                n++
        return n
    }
    SkillBarUp() {
        env := this._env
        if (!IsObject(env.ocrFn) && !HasMethod(env.io, "Ocr"))
            return false
        return ObbyTask.SkillRows(Input._Read(env.io, Screen.Rect(ObbyTask.SkillBox, "BR"), env.ocrFn)) >= ObbyTask.SkillMinRows
    }

    ; The skill aura on now, for the tidy between tasks (App): taken off by
    ; the storage swap and remembered, so the obby never puts it back. No
    ; storage steps (or the aura's name unknown): nothing to close, the
    ; player is asked once.
    SkillAuraItem() {
        return {up: () => this._SkillUp(), close: (label, ctx) => this._SkillOffNow(ctx)}
    }
    _SkillUp() {
        if !this.SkillBarUp() {
            this._skillAsked := false
            return ""
        }
        name := this._Aura().name
        if (!IsObject(this._AuraCal()) || name = "" || ObbyTask.SameAura(name, this.wear)) {
            if !this._skillAsked
                this._env.Log("your aura" (name != "" ? " (" name ")" : "") " has skills on R / F / T / E / Q, and E is the key the macro "
                    . "talks to Captain Flarg and Memory Match with: take it off (or calibrate Aura Storage so the macro can)")
            this._skillAsked := true
            return ""
        }
        return "aura with skills (" name ")"
    }
    _SkillOffNow(ctx) {
        c := this._AuraCal()
        name := this._Aura().name
        return (IsObject(c) && name != "") ? this._SkillOff(c, name, ctx) : 0
    }
    ; -> 1 off | 0 not | -1 stopped
    _SkillOff(c, name, ctx) {
        this._skillAuras[StrLower(name)] := true
        r := this._SetAura(c, name, false, ctx)
        if (r > 0)
            this._env.Log("obby: " name " has skills on R / F / T / E / Q (E is the macro's talk key for Captain Flarg "
                . "and Memory Match): took it off, no aura on now")
        return r
    }

    ; ROLLED AURAS ([Auras] unequipRolled, BiomeEvents.rolledOn): the aura the
    ; game put on after a roll, for the tidy between tasks (App): taken off by
    ; the storage swap and remembered, so the obby never puts it back.
    ; getFn() -> its name or ""; clearFn() forgets it (done, failed, not on
    ; any more, or no storage steps: one try per roll).
    RolledAuraItem(getFn, clearFn) {
        return {up: () => this._RolledUp(getFn, clearFn), close: (label, ctx) => this._RolledOff(getFn, clearFn, ctx)}
    }
    _RolledUp(getFn, clearFn) {
        name := Trim(String(getFn()))
        if (name = "")
            return ""
        cur := this._Aura()
        if ObbyTask.SameAura(name, this.wear) {
            clearFn()                                   ; Sailor: the obby's own
            return ""
        }
        if (cur.known && cur.name != "" && !ObbyTask.SameAura(cur.name, name)) {
            ; another aura on now (live 2026-11-29 03:37: Matrix : Reality
            ; rolled mid-obby, the obby's put-back wore Atlas again 8 s later)
            this._env.Log("rolled aura " name " is not on any more (" cur.name " is): nothing to take off")
            clearFn()
            return ""
        }
        if !IsObject(this._AuraCal()) {
            this._env.Log("rolled aura " name " was put on by the game: calibrate Aura Storage (aura_open ... aura_close) so the macro can take it off")
            clearFn()
            return ""
        }
        return "rolled aura (" name ")"
    }
    ; -> 1 off | 0 not | -1 stopped (kept for the next tidy)
    _RolledOff(getFn, clearFn, ctx) {
        c := this._AuraCal()
        name := Trim(String(getFn()))
        if (!IsObject(c) || name = "")
            return 0
        this._offAfterRoll[StrLower(name)] := true
        r := this._SetAura(c, name, false, ctx)
        if (r >= 0)
            clearFn()
        if (r > 0)
            this._env.Log("took off " name " (the game put it on after its roll; Take off rolled auras is on): no aura on now")
        else if (r = 0)
            this._env.Log("could not take off rolled aura " name ": " this._why)
        return r
    }

    ; The title screen alone (App, before a task is launched).
    TitleItem() {
        env := this._env
        return {up: () => Input.TitleUp(env.io, env.ocrFn) ? ObbyTask.TidyLabels["title"] : ""
            , close: (label, ctx) => this.CloseCovered("title", ctx, true)}
    }

    ; The Daily Rewards popup alone (App, before every launch: claimed, closed).
    DailyItem() {
        env := this._env
        return {up: () => Input.DailyUp(env.io, env.ocrFn) ? ObbyTask.TidyLabels["daily rewards"] : ""
            , close: (label, ctx) => this.CloseCovered("daily rewards", ctx, true)}
    }

    _TidyLabel(what) => (what = "") ? "" : ObbyTask.TidyLabels.Has(what) ? ObbyTask.TidyLabels[what] : what


    ; THE INVENTORY (L22 17:11:25, L26 22:40..23:13): left open over the game
    ; it ran through whole fights. Its title reads "Inventorv" over any
    ; background; its X needs no calibration (real frames inventory_open_*).
    static InvBox := {x: 1100, y: 365, w: 360, h: 50}
    static InvRe := "i)invent[o0]r[yv]"
    static InvX := [1884, 399]

    ; The title reads (one read).
    InvUp() => Screen.WithMode("C", () => this._Reads(ObbyTask.InvBox, ObbyTask.InvRe))

    ; THE UGC SHOP (L63 01:17:39 WINDY): E is also the shop keeper's interact
    ; key at spawn; the shop came up over the fight, the orb behind it. The
    ; same frame as the Inventory: its title in InvBox, its X at InvX. Only
    ; the X is ever clicked, never Purchase (Robux).
    static ShopRe := "i)(ugc|ugg|[il1|\x22'-]{1,3}g[cg]|l[il1]gg?)\s*sh[o0][opqn]"   ; reads "UGC Shoo" in InvBox; "UGG Shon", "IIGC Shon", "I-IGC Shoo" below 1440p
    ShopUp() => Screen.WithMode("C", () => this._Reads(ObbyTask.InvBox, ObbyTask.ShopRe))

    ; Closes it by its X and checks that it went. -> 1 closed | 0 not up |
    ; 2 still up or refused | -1 stopped
    _CloseInventory(ctx) => this._CloseByX(ctx, () => this.InvUp(), "the Inventory's X")

    ; THE JOCK DIALOG (L72 04:32..04:55, SAND STORM to RAINY): E is also the
    ; pumpkin-head NPC's interact key; his dialog stayed up over hunt after
    ; hunt. His name over the panel reads "Jock" (JockBox, 1x; real crops
    ; jock_dialog_*); his Leave button is a fixed point (JockLeave). Only
    ; Leave is ever clicked, never Jock's Shop, Bounty Hunt, Roll or a
    ; purchase. The Leave word itself is not read: the faint "Player will
    ; automatically rejoin." over the buttons blanks it on some frames.
    static JockBox := {x: 975, y: 925, w: 200, h: 60}
    static JockRe := "i)^\W*j[o0a]c(k|l<?)\W*$"
    static JockLeave := [1730, 1256]
    static NudgeMs := 150        ; after the nudge, before the click (_CloseByX)

    ; His name reads (one read).
    JockUp() => this._Reads(ObbyTask.JockBox, ObbyTask.JockRe)

    ; A window in the Inventory's frame (up = its title reads), closed by
    ; InvX (or pt). -> as _CloseInventory
    _CloseByX(ctx, up, what, pt := ObbyTask.InvX) {
        env := this._env, io := env.io
        if !up()
            return 0
        Loop ObbyTask.QuestTries {
            if ctx.ShouldStop()
                return -1
            g := Input.ClickGuard(io, ctx, what)
            if (g <= 0)
                return g ? -1 : 2
            io.MoveTo(pt[1], pt[2])
            if !env.Wait(ObbyTask.ClickHoverMs, ctx)
                return -1
            if Input.PurchaseUp(io, env.ocrFn)
                return 2
            if !up()
                return 1
            ; a nudge so Roblox sees the cursor over the button (L79 21:14:04:
            ; Jock's Leave clicked 3 times, still up; moved twice and clicked
            ; by hand at the same point, it closed)
            io.MoveTo(pt[1] + 3, pt[2] + 2)
            if !env.Wait(ObbyTask.NudgeMs, ctx)
                return -1
            io.MoveTo(pt[1], pt[2])
            io.ClickHere()
            if !env.Wait(ObbyTask.QuestMs, ctx)
                return -1
            if !up()
                return 1
        }
        return 2
    }

    ; THE RAID WINDOW (L45 14:15): E is also the Bossraid Portal's interact key;
    ; "The Amalgamation" opened over the fight and stayed. Only its X is ever
    ; clicked, never Go to Lobby or Play Solo (they leave the server).
    static RaidBox := {x: 1530, y: 885, w: 230, h: 45}
    static RaidRe := "i)selectw*s*diff|difficulty"
    static RaidX := [1897, 436]

    ; "Selected Difficulty" reads (one read).
    RaidUp() => this._Reads(ObbyTask.RaidBox, ObbyTask.RaidRe)

    ; As _CloseInventory. -> 1 closed | 0 not up | 2 still up or refused | -1 stopped
    _CloseRaid(ctx) {
        env := this._env, io := env.io, pt := ObbyTask.RaidX
        if !this.RaidUp()
            return 0
        Loop ObbyTask.QuestTries {
            if ctx.ShouldStop()
                return -1
            g := Input.ClickGuard(io, ctx, "the raid window's X")
            if (g <= 0)
                return g ? -1 : 2
            io.MoveTo(pt[1], pt[2])
            if !env.Wait(ObbyTask.ClickHoverMs, ctx)
                return -1
            if Input.PurchaseUp(io, env.ocrFn)
                return 2
            if !this.RaidUp()
                return 1
            io.ClickHere()
            if !env.Wait(ObbyTask.QuestMs, ctx)
                return -1
            if !this.RaidUp()
                return 1
        }
        return 2
    }

    ; THE QUEST BOARD PAGE (live 2026-11-03 18:27 and 18:32): E is also the
    ; board's interact key, a skill pressed in its reach opened the page
    ; ("Snowy Breakthrough"...), the fight's F and V ran behind it, and it
    ; frees the cursor. Its title changes with the quest; "Objects" over
    ; the panel does not (QuestBox, 2560x1440; real crops quest_page_*).
    ; Esc opens the Roblox menu over it and a respawn leaves it up (clip
    ; 183351): only its Exit word closes it. Accept, Dismiss and the arrows
    ; are QuestsTask's: never clicked here.
    static QuestBox := {x: 2060, y: 490, w: 380, h: 80}
    static QuestRe := "i)[o0]bjects"
    static QuestExitBox := {x: 1200, y: 1236, w: 160, h: 44}
    static QuestExitRe := "i)ex[il1|]t"
    static QuestExit := [1280, 1256]
    static QuestTries := 3        ; clicks on Exit before giving up
    static QuestMs := 500         ; after the click

    ; The page reads (one read).
    QuestUp() => this._Reads(ObbyTask.QuestBox, ObbyTask.QuestRe)

    _Reads(box, re) {
        env := this._env
        if (!IsObject(env.ocrFn) && !HasMethod(env.io, "Ocr"))
            return false
        return RegExMatch(Input._Read(env.io, box, env.ocrFn), re) > 0
    }

    ; Closes the page by its Exit and checks that it went. A click only with
    ; the page and the word Exit read right then, no purchase prompt up
    ; (those: Esc, the caller's) and Input.ClickGuard's yes.
    ; -> 0 not up | 1 was up, closed | 2 still up (given up or refused) |
    ; -1 stopped
    _CloseQuest(ctx) {
        env := this._env, io := env.io, pt := ObbyTask.QuestExit
        if !this.QuestUp()
            return 0
        Loop ObbyTask.QuestTries {
            if ctx.ShouldStop()
                return -1
            g := Input.ClickGuard(io, ctx, "the Quest Board page's Exit")
            if (g <= 0)
                return g ? -1 : 2
            io.MoveTo(pt[1], pt[2])
            if !env.Wait(ObbyTask.ClickHoverMs, ctx)
                return -1
            if Input.PurchaseUp(io, env.ocrFn)
                return 2
            if !this.QuestUp()
                return 1
            if !this._Reads(ObbyTask.QuestExitBox, ObbyTask.QuestExitRe)
                return 2
            io.ClickHere()
            if !env.Wait(ObbyTask.QuestMs, ctx)
                return -1
            if !this.QuestUp()
                return 1
        }
        return 2
    }

    ; Input.CloseDaily, then Input.CloseCollections, logged. -> as they: 2
    ; one is still up, 1 one was closed
    _Uncover(ctx) {
        d := Input.CloseDaily(ctx, this._env.io, this._env.ocrFn)
        if (d < 0)
            return -1
        if (d = 1)
            this._env.Log("obby: the Daily Rewards popup was over the game: closed it")
        else if (d = 2)
            this._env.Log("obby: the Daily Rewards popup is over the game and was not closed")
        r := Input.CloseCollections(ctx, this._env.io, this._env.ocrFn)
        if (r = 1)
            this._env.Log("obby: the Aura Collections screen was open: closed it")
        else if (r = 2)
            this._env.Log("obby: the Aura Collections screen is open and would not close")
        return (r < 0) ? -1 : Max(r, d)
    }

    _SetAuraOnce(c, aura, equip, ctx, &was) {
        this._opened := false, this._closed := false, this._abort := false
        ; below 1440p the chat lies over the storage's button (and more):
        ; hidden first, shown again after the task (ChatGuard, App._Tidy)
        if (ChatGuard.ClearFor(this._env.io, ctx, ObbyTask._Spots(c, "aura_open", "aura_search", "aura_equip", "aura_close", "aura_tile_rect")*) < 0)
            return -1
        try {
            r := this._SetAuraIn(c, aura, equip, ctx, &was)
            return this._abort ? 0 : r
        } finally {
            if (this._opened && !this._closed && !CleanupCtx.Halted(ctx))
                this._ShutStorage(c, CleanupCtx(ctx))
        }
    }

    ; Closes the Aura Storage window and checks that it went (live
    ; 2026-11-02 23:29: one unchecked click on its X, and the storage stayed
    ; open over the whole hunt). Its X (aura_close) is clicked only while its
    ; title reads and no purchase prompt is up (a prompt: Esc, never a
    ; click), shift lock off (Input.ClickGuard, a refusal logged there), the
    ; mouse resting on it first (Roblox drops a click right after a move),
    ; CloseTries times at most. Its panel up but its title
    ; unread (23:27: a biome banner over the title): the title is re-read
    ; for TitleWaitMs, then the storage's own sidebar button (aura_open, a
    ; HUD button: never a click into the world) toggles it shut once.
    ; Never a click on anything inside the storage but its X.
    ; -> true closed (or never open) | false still up (logged) or halted
    _ShutStorage(c, ctx) {
        if !IsObject(c)
            return true
        env := this._env
        io := env.io
        tries := 0, waited := 0, toggled := false
        ChatGuard.ClearFor(io, ctx, ObbyTask._Spots(c, "aura_open", "aura_close")*)
        Loop ObbyTask.CloseTries + 8 + ObbyTask.TitleWaitMs // ObbyTask.TitlePollMs {
            if env.BuyPrompt("obby")
                continue
            if this._Open(c) {
                if (tries >= ObbyTask.CloseTries) {
                    CalHealth.Fail("aura_close", "the Aura Storage stayed open after " tries " clicks on it", c.aura_close)
                    break
                }
                if (Input.ClickGuard(io, ctx, "the Aura Storage X") <= 0)
                    return false
                tries++
                io.MoveTo(c.aura_close.x, c.aura_close.y)
                if !env.Wait(ObbyTask.ClickHoverMs, ctx)
                    return false
                if (Input.PurchaseUp(io, env.ocrFn) || !this._Open(c))
                    continue
                io.ClickHere()
                if !env.Wait(ObbyTask.SelectMs, ctx)
                    return false
                continue
            }
            if !this._Panel(c) {
                ; its title read before and no click closed it: neither
                ; reading now is a cover, not a closed window (live 2026-12-08
                ; 01:26: taken for closed, left open over the cauldron walk;
                ; 03:55: the sell failed under it and the macro rejoined).
                ; Looked at again for TitleWaitMs first.
                if (this._titleSeen && !tries && !toggled && waited < ObbyTask.TitleWaitMs) {
                    if !env.Wait(ObbyTask.TitlePollMs, ctx)
                        return false
                    waited += ObbyTask.TitlePollMs
                    continue
                }
                if (tries && !toggled)
                    CalHealth.Ok("aura_close", c.aura_close)
                this._titleSeen := false
                return true
            }
            if (waited < ObbyTask.TitleWaitMs) {
                if !env.Wait(ObbyTask.TitlePollMs, ctx)
                    return false
                waited += ObbyTask.TitlePollMs
                continue
            }
            if toggled
                break
            toggled := true
            if (Input.ClickGuard(io, ctx, "the Aura Storage sidebar button") <= 0)
                return false
            env.Log("obby: the Aura Storage panel shows but its title does not read: its sidebar button pressed to close it")
            io.MoveTo(c.aura_open.x, c.aura_open.y)
            if !env.Wait(ObbyTask.ClickHoverMs, ctx)
                return false
            if Input.PurchaseUp(io, env.ocrFn)
                continue
            io.ClickHere()
            if !env.Wait(ObbyTask.MenuMs, ctx)
                return false
        }
        if !(this._Open(c) || this._Panel(c)) {
            this._titleSeen := false
            return true
        }
        env.Log("obby: the Aura Storage window would not close: close it yourself (its X, top right)")
        env.Report("errors", "Aura Storage left open", "The Aura Storage window would not close: close it yourself (its X, top right).", 0xE74C3C)
        return false
    }

    ; The Aura Storage window is open: its title reads (StorageBox; a miss
    ; is read again at StorageScale).
    _Open(c) {
        b := ObbyTask.StorageBox
        x := c.aura_search.x + b.dx, y := c.aura_search.y + b.dy
        t := String((this._env.ocrFn)(x, y, b.w, b.h))
        if !RegExMatch(t, ObbyTask.StorageRe)
            t := String((this._env.ocrFn)(x, y, b.w, b.h, ObbyTask.StorageScale))
        this._titleRead := t                    ; for the log when it never reads
        if !RegExMatch(t, ObbyTask.StorageRe)
            return false
        this._titleSeen := true                 ; open for sure until _ShutStorage says closed
        UiStuck.Ok("aura storage")              ; its title read: the storage works
        return true
    }

    ; ---- package B (2026-11-20): the stuck-UI escape, search check, shots ----

    ; No tab lists `aura` though the storage listed it before (a tile or log
    ; hint) and the box holds its name: the game's search is stuck, and only
    ; a rejoin clears it (live 2026-11-24 18:15-19:18: 'Soilor' in the box,
    ; both tabs empty, 7 obbies skipped; the user's restarts kept resetting
    ; the 4-in-a-row count; the 19:52 rejoin cured it). The rejoin is made
    ; due at once, once per aura until it is listed again (an aura really
    ; gone, sold or deleted, does not rejoin every run).
    _StuckTrip(aura) {
        if (this._stuckFor = StrLower(aura) || !this._ListedBefore(aura))
            return
        if !ObbyTask.SearchHolds(this.HasOwnProp("_searchRead") ? this._searchRead : "", ObbyTask.SearchText(aura))
            return
        this._stuckFor := StrLower(aura)
        UiStuck.Fail("aura search", UiStuck.TripAt)
        this._env.Log("obby: " aura " was in the aura storage before and the search box holds its name, but no tab lists it: the game's search is stuck (a rejoin clears it)")
    }

    _ListedBefore(aura) {
        p := StrLower(aura) "|"
        for m in [this._tileHint, this._logHint]
            for k in m
                if (SubStr(k, 1, StrLen(p)) = p)
                    return true
        return false
    }

    ; The storage did not open / the search listed nothing: counted for the
    ; stuck-UI escape (lib\UiStuck.ahk), the raw read logged, a screenshot
    ; (at most once per ShotGapMs per kind: live, 235 title misses had none).
    _UiFail(kind, read := "") {
        env := this._env
        UiStuck.Fail(kind)
        this._uiFailKind := kind                    ; _Restore: a stuck window, not a missing aura
        if (read != "")
            env.Log("obby: (" kind ") the box read '" SubStr(Trim(RegExReplace(read, "\s+", " ")), 1, 40) "'")
        this._Shot(kind)
    }

    ; One screenshot per ShotGapMs per kind, its path logged.
    _Shot(kind) {
        env := this._env
        if !this.HasOwnProp("_shotAt")
            this._shotAt := Map()
        now := env.Now()
        if (this._shotAt.Has(kind) && now - this._shotAt[kind] < ObbyTask.ShotGapMs)
            return
        this._shotAt[kind] := now
        shot := HasMethod(env.io, "Shot") ? env.io.Shot() : ""
        if (shot != "")
            env.Log("obby: screen when the " kind " failed saved to " shot)
    }

    ; The search box holds `text` and little else (game font folded, a
    ; letter of slack, the caret read as a letter: "Sailorl").
    static SearchHolds(read, text) {
        r := GameLists.Fold(read), t := GameLists.Fold(text)
        if (t = "" || r = "" || StrLen(r) > StrLen(t) + 2)
            return false
        return GameLists.Distance(SubStr(r, 1, StrLen(t)), t) <= 1
    }

    ; Clicks the search box, clears it, types `text`. Result tile 1 still
    ; empty and the box not holding `text`: cleared from both ends (Home +
    ; Delete too: a caret left mid-text) and typed once more. -> 1 | -1 stopped
    ; The result list keeps its scroll position through a search: scrolled
    ; down, the few results sit above an empty view (live 1366x768,
    ; 2026-12-06: Sailor's 12 results hidden, a tester's obby went to the
    ; Special tab and gave up). Wheeled up over the first tile.
    ; -> 1 a result shows now | 0 still none | -1 stopped
    static ListWheel := 15
    _ScrollTop(c, ctx) {
        env := this._env, io := env.io
        r := ObbyTask.TileRect(c.aura_tile_rect, 1)
        io.MoveTo(r.x + r.w // 2, r.y + r.h // 2)
        if !env.Wait(ObbyTask.ClickHoverMs, ctx)
            return -1
        Input.Wheel("up", ObbyTask.ListWheel, io)
        if !env.Wait(ObbyTask.PickMs, ctx)
            return -1
        if !this._TileHere(r)
            return 0
        env.Log("obby: no result showed until the list was wheeled: scrolled the result list up (it keeps its scroll through a search)")
        return 1
    }

    static SearchPointMatches(p, hit) {
        ; The placeholder is inset from the left edge, with room to type
        ; to its right. A point left of that inset can hit the preview pane.
        if (HasProp(hit, "l") && HasProp(hit, "t") && HasProp(hit, "r") && HasProp(hit, "b"))
            return p.x >= hit.l - 24 && p.x <= hit.r + 300 && p.y >= hit.t - 10 && p.y <= hit.b + 10
        return Abs(hit.x - p.x) <= ObbyTask.SearchOffPx && Abs(hit.y - p.y) <= ObbyTask.SearchOffPx
    }

    ; Use the placeholder as the click point when calibration misses the box.
    _SearchSpot(c) {
        p := c.aura_search
        if !IsObject(this._findFn)
            return p
        b := ObbyTask.SearchFind, hit := ""
        try hit := this._findFn.Call(p.x + b.dx, p.y + b.dy, b.w, b.h, ObbyTask.SearchRe, 2)
        if !(IsObject(hit) && HasProp(hit, "x") && HasProp(hit, "y"))
            return p
        if ObbyTask.SearchPointMatches(p, hit)
            return p
        if !this._searchTold {
            this._searchTold := true
            this._env.Log("obby: aura_search is " Abs(hit.x - p.x) " px " (hit.x < p.x ? "right" : "left") " of the search box's text: clicked the text (recalibrate aura_search)")
        }
        return {x: hit.x, y: hit.y}
    }

    _TypeSearch(c, text, ctx) {
        env := this._env, io := env.io
        this._searchRead := ""
        spot := this._SearchSpot(c)
        if !this._Click(spot, ctx, c)
            return -1
        Input.ClearText(io)
        Input.TypeText(text, io)
        if !env.Wait(ObbyTask.MenuMs, ctx)
            return -1
        if (!this._TileHere(ObbyTask.TileRect(c.aura_tile_rect, 1)) && this._ScrollTop(c, ctx) < 0)
            return -1
        if this._TileHere(ObbyTask.TileRect(c.aura_tile_rect, 1)) {
            UiStuck.Ok("aura search")           ; it lists something: the search works
            this._listed := true
            return 1
        }
        b := ObbyTask.SearchBox
        rd := String((env.ocrFn)(c.aura_search.x + b.dx, c.aura_search.y + b.dy, b.w, b.h, ObbyTask.SearchScale))
        this._searchRead := rd
        if ObbyTask.SearchHolds(rd, text)
            return 1
        env.Log("obby: no result and the search box reads '" SubStr(Trim(RegExReplace(rd, "\s+", " ")), 1, 30) "', not '" text "': cleared again and typed once more")
        if !this._Click(spot, ctx, c)
            return -1
        Input.Key("Home", 30, io)
        Loop Input.ClearKeys
            Input.Key("Delete", 20, io)
        Input.ClearText(io)
        Input.TypeText(text, io)
        if !env.Wait(ObbyTask.MenuMs, ctx)
            return -1
        if this._TileHere(ObbyTask.TileRect(c.aura_tile_rect, 1)) {
            UiStuck.Ok("aura search")
            this._listed := true
            env.Log("obby: the search lists results after typing it again")
        }
        return 1
    }

    ; The storage's left panel shows ("[ Information ]", PanelBox): it is up
    ; even when its title does not read. Never a reason to click inside it.
    _Panel(c) {
        b := ObbyTask.PanelBox
        return RegExMatch(String((this._env.ocrFn)(c.aura_equip.x + b.dx, c.aura_equip.y + b.dy, b.w, b.h)), ObbyTask.PanelRe) > 0
    }

    ; The title, re-read for TitleWaitMs while the panel shows (a biome
    ; banner over the title passes). -> true when it read
    ; live 1280x720 2026-12-11 02:26: the obby began 1 s after the craft's
    ; respawn and the click on the storage's button did nothing (the saved
    ; screen: no storage; the obby was skipped). A late window gets
    ; OpenRetryMs, then the button is clicked once more.
    ; -> 1 open, 0 not open, -1 stopped
    _OpenRetry(c, clicked, ctx) {
        env := this._env
        if this._OpenWait(c)
            return 1
        ; not clicked (left open), or its title read once in this swap: open
        ; under a cover (a banner, live 2026-12-08 01:26), another click
        ; would shut it
        if (!clicked || this._titleSeen)
            return 0
        if !env.Wait(ObbyTask.OpenRetryMs, ctx)
            return -1
        if !(this._Open(c) || this._Panel(c)) {
            env.Log("obby: the Aura Storage did not open after its button: clicking it once more")
            if !this._Click(c.aura_open, ctx)
                return -1
            if !env.Wait(ObbyTask.MenuMs, ctx)
                return -1
        }
        return this._OpenWait(c) ? 1 : 0
    }

    _OpenWait(c) {
        if this._Open(c)
            return true
        ; live 2026-12-08 01:26 and 03:55: the title had read, then for an
        ; instant neither it nor the panel did (something over the whole
        ; window): refused within 1 s, no swap. Its title seen in this swap:
        ; re-read as long, panel or not.
        waited := 0
        while (waited < ObbyTask.TitleWaitMs && (this._Panel(c) || this._titleSeen)) {
            this._env.Wait(ObbyTask.TitlePollMs)
            waited += ObbyTask.TitlePollMs
            if this._Open(c)
                return true
        }
        return false
    }

    ; Result tile rect r shows a tile (TileShown on its pixels).
    _TileHere(r) {
        px := ""
        try px := (this._env.rectFn)(r.x, r.y, r.w, r.h)
        return ObbyTask.TileShown(px, r.w, r.h)
    }

    ; Right before a click: a purchase prompt up -> closed with Esc, refused;
    ; storage (c given) and its title not read -> refused. Refused ->
    ; this._abort, this._why, true.
    _Refused(c := "") {
        if this._env.BuyPrompt("obby") {
            this._abort := true
            this._why := "a Roblox purchase prompt was on screen: closed with Esc, swap stopped"
            return true
        }
        if (IsObject(c) && !this._OpenWait(c)) {
            this._abort := true
            this._why := "the Aura Storage window is not open (its title did not read): not clicked"
            this._env.Log("obby: " this._why)
            ; what covered it, for the next look (2026-12-08: no frame of either miss)
            shot := HasMethod(this._env.io, "Shot") ? this._env.io.Shot() : ""
            if (shot != "")
                this._env.Log("obby: screen when the Aura Storage title did not read saved to " shot)
            return true
        }
        return false
    }

    ; settings.ini [Auras] equipFirst: swaps equip the first search result
    ; without reading names or the button (EQUIP FIRST above).
    static EquipFirst(cfg) {
        v := 0
        if IsObject(cfg)
            try v := cfg.Get("Auras.equipFirst", 0)
        return v ? true : false
    }

    _SetAuraIn(c, aura, equip, ctx, &was) {
        env := this._env
        io := env.io
        this._why := ""
        was := ""
        this._logMute := false                  ; _LogPick: no log line once -> no more equips in this swap
        if ObbyTask.EquipFirst(env.cfg)
            return this._SetAuraFirst(c, aura, equip, ctx, &was)
        ; left open (a halted run): no click on its button (it would close it);
        ; its panel up with the title hidden (a banner) counts as open
        clickedOpen := false
        if !this._Open(c) && !this._Panel(c) {
            if !this._Click(c.aura_open, ctx)
                return -1
            clickedOpen := true
            if !env.Wait(ObbyTask.MenuMs, ctx)
                return -1
        }
        this._opened := true
        if ((ok := this._OpenRetry(c, clickedOpen, ctx)) < 0)
            return -1
        if !ok {
            if clickedOpen                      ; Test my calibration reads it (lib\CalHealth.ahk)
                CalHealth.Fail("aura_open", "the Aura Storage did not open after a click on it (its title did not read over aura_search)", c.aura_open)
            ; covered by the Aura Collections screen? (_SetAura looks once more)
            this._empty := true
            this._why := "the Aura Storage window did not open (its title did not read)"
            this._UiFail("aura storage", this.HasOwnProp("_titleRead") ? this._titleRead : "")
            return 0
        }
        if clickedOpen
            CalHealth.Ok("aura_open", c.aura_open)
        CalHealth.Ok("aura_search", c.aura_search)     ; its title reads over it
        found := 0, text := "", picked := 0
        this._listed := false                   ; a try's search listed a result (_TypeSearch)
        this._pickMiss := false                 ; listed, but no result confirmed as the aura
        Loop ObbyTask.SearchTries {
            if ctx.ShouldStop()
                return -1
            ; the storage has two tabs and searches only the open one: Eden
            ; is under Special (live 2026-10-31), Sailor under Regular. The
            ; tries take Regular, Special, Regular, ... in turn.
            this._tab := Mod(A_Index - 1 + this._TabOffset(aura), ObbyTask.Tabs.Length) + 1
            tab := ObbyTask.Tabs[this._tab]
            if !this._Click({x: c.aura_search.x + tab.dx, y: c.aura_search.y + tab.dy}, ctx, c)
                return -1
            if !env.Wait(ObbyTask.SelectMs, ctx)
                return -1
            ; hover first: a dropped click left the search empty, so the tab
            ; listed every aura (2026-11-01)
            if (this._TypeSearch(c, ObbyTask.SearchText(aura), ctx) < 0)
                return -1
            ; speed (2026-11-17): an aura whose name never reads (Eden, a
            ; Flying Dutchman) was found by the log last time: that tile is
            ; equipped first and the log asked, without reading every tile's
            ; name first (~8 s of each put-back)
            lk := StrLower(aura) "|" this._tab
            if (equip && this._logHint.Has(lk)) {
                picked := this._LogPick(c, aura, ctx, this._logHint[lk])
                if (picked < 0)
                    return -1
                if picked
                    break
            }
            found := this._FindTile(c, aura, ctx, &text)
            if (found < 0)
                return -1
            if found
                break
            ; When temporary Sailor or a rolled aura has an unreadable logo,
            ; require the equipped-aura log and an Unequip button together.
            if (!equip && (ObbyTask.SameAura(aura, this.wear) || this._offAfterRoll.Has(StrLower(aura)))
                && ObbyTask.SameAura(this._LogAura(), aura)) {
                worn := this._LogPick(c, aura, ctx, this._logHint.Has(lk) ? this._logHint[lk] : 0, true)
                if (worn < 0)
                    return -1
                if worn {
                    found := worn
                    break
                }
            }
            ; no tile's name read right (a logo, a garbled read): equip the
            ; results in turn and let the Roblox log say which went on
            if equip {
                picked := this._LogPick(c, aura, ctx)
                if (picked < 0)
                    return -1
                if picked
                    break
            }
        }
        done := false, seen := false
        if (found || picked)
            this._stuckFor := ""                ; listed again: the next stuck search trips at once again
        if picked {
            ; bug hunt 2026-11-27: "off" even when _LogPick found it worn
            ; already (Unequip read, no click): PutOnSailor took the user's
            ; own Sailor (Eden for the hunt) for none and PutBack took it off
            done := true, seen := true, was := this._pickWas
        } else if !found {
            ; a stuck search lists nothing on any try. Results listed but
            ; none confirmed is not one (live 2026-11-24 03:42 / 08:48 /
            ; 13:27: :Flushed:_Pumpkinity was result 1 on the Special tab,
            ; the last try's empty Regular tab was taken for a stuck search
            ; and the macro rejoined): no stuck-UI count, _Restore owes it
            this._empty := !this._listed
            this._pickMiss := this._listed && equip
            first := SubStr(Trim(RegExReplace(text, "\s+", " ")), 1, 40)
            this._why := this._listed
                ? "the aura storage search lists results, but none read or went on as '" aura "' (first tile's name read: '" first "')"
                : "no '" aura "' in the aura storage search (first tile's name read: '" first "')"
            if this._pickMiss {
                ; live 2026-11-29 06:06 (01:11 for Sailor): the search for
                ; Atlas listed Atlas : A.T.L.A.S. and Atlas : Yuletide but no
                ; plain Atlas on both tries; with no read of the box and no
                ; screen the cause stayed unknown
                sb := ObbyTask.SearchBox
                rd := String((env.ocrFn)(c.aura_search.x + sb.dx, c.aura_search.y + sb.dy, sb.w, sb.h, ObbyTask.SearchScale))
                env.Log("obby: " aura " not among the results: the search box read '" SubStr(Trim(RegExReplace(rd, "\s+", " ")), 1, 30) "'")
                this._Shot("aura pick")
            }
            if this._empty {
                this._UiFail("aura search", this.HasOwnProp("_searchRead") ? this._searchRead : "")
                this._StuckTrip(aura)
            }
        } else {
            st := this._Button(c)
            was := st
            if (st = "never") {
                this._why := "the button reads '" Trim(this._btn) "', not Equip: not clicked"
            } else if (st = (equip ? "on" : "off")) {
                done := true, seen := true      ; already as wanted
            } else if (st = (equip ? "off" : "on")) {
                done := true
                ; the button flips at once (Equip <-> Unequip); the log's
                ; "Equipped" line only follows an unequip ~2 min later.
                ; Roblox can drop a click on a button the mouse just reached
                ; (live 2026-10-31: Eden's Equip): still the old word after
                ; AuraWaitMs -> one more click, from a small move
                Loop ObbyTask.ClickTries {
                    if (A_Index > 1 && this._Button(c) != (equip ? "off" : "on"))
                        break                           ; neither word: no blind click
                    ; the mouse rests on the button first: a click 30 ms after
                    ; the move was dropped twice in a row (live 2026-11-01)
                    if (A_Index > 1)
                        io.MoveTo(c.aura_equip.x + 6, c.aura_equip.y + 4)      ; off and back: a fresh hover
                    io.MoveTo(c.aura_equip.x, c.aura_equip.y)
                    if !env.Wait(ObbyTask.HoverMs, ctx)
                        return -1
                    if this._Refused(c)
                        return -1
                    Auras.Quiet(Auras.QuietMs)       ; our swap: no clip (a longer join quiet stays)
                    io.ClickHere()
                    io.MoveTo(c.aura_search.x, c.aura_search.y)    ; leave the button's new label clear for OCR
                    waited := 0
                    Loop {
                        if !env.Wait(ObbyTask.PollMs, ctx)
                            return -1
                        waited += ObbyTask.PollMs
                        if (this._Button(c) = (equip ? "on" : "off")) {
                            seen := true
                            break
                        }
                        if (waited >= ObbyTask.AuraWaitMs)
                            break
                    }
                    if seen
                        break
                }
            } else {
                this._why := "the button reads '" Trim(this._btn) "', not " (equip ? "Equip" : "Unequip") ": not clicked"
            }
        }
        this._closed := this._ShutStorage(c, ctx)
        if !env.Wait(ObbyTask.SelectMs, ctx)
            return -1
        env.BuyPrompt("obby")                   ; after the last click: a prompt is closed and reported
        if !done
            return 0
        if seen {
            this._set := {name: equip ? aura : "", at: env.Now()}
            return 1
        }
        ; no log fallback: it lags an unequip by minutes and would confirm
        ; the opposite of what the click did (2026-10-27 review)
        this._why := "the button never turned to " (equip ? "Unequip" : "Equip") " after the click"
        return 0
    }

    ; [Auras] equipFirst: the first search result equipped (or unequipped),
    ; no name or button read (EQUIP FIRST above). -> as _SetAuraIn; was =
    ; "on" | "off" from the log / the last swap ("" unknown and not clicked).
    _SetAuraFirst(c, aura, equip, ctx, &was) {
        env := this._env
        io := env.io
        cur := this._Aura()
        on := (cur.known && ObbyTask.SameAura(cur.name, aura)) ? true : false
        if (cur.known && on = (equip ? true : false)) {
            ; already as wanted: a click on Equip would toggle it back
            was := on ? "on" : "off"
            return 1
        }
        ; left open (a halted run): no click on its button (it would close it)
        clickedOpen := false
        if !this._Open(c) && !this._Panel(c) {
            if !this._Click(c.aura_open, ctx)
                return -1
            clickedOpen := true
            if !env.Wait(ObbyTask.MenuMs, ctx)
                return -1
        }
        this._opened := true
        if ((ok := this._OpenRetry(c, clickedOpen, ctx)) < 0)
            return -1
        if !ok {
            if clickedOpen                      ; Test my calibration reads it (lib\CalHealth.ahk)
                CalHealth.Fail("aura_open", "the Aura Storage did not open after a click on it (its title did not read over aura_search)", c.aura_open)
            this._empty := true
            this._why := "the Aura Storage window did not open (its title did not read)"
            this._UiFail("aura storage", this.HasOwnProp("_titleRead") ? this._titleRead : "")
            return 0
        }
        if clickedOpen
            CalHealth.Ok("aura_open", c.aura_open)
        CalHealth.Ok("aura_search", c.aura_search)     ; its title reads over it
        text := ObbyTask.SearchText(aura)
        tile := "", tabName := "", done := false
        ; Regular, Special, Regular, ... (Eden is under Special). When
        ; equipping, the Roblox log says which aura went on: a first result
        ; that is another aura (live 2026-11-11: "Eden" listed something on
        ; the Regular tab) sends the search on to the other tab; no log line
        ; at all keeps the click (nothing better to go by).
        Loop ObbyTask.SearchTries {
            if (ctx.ShouldStop() || done)
                break
            this._tab := Mod(A_Index - 1 + this._TabOffset(aura), ObbyTask.Tabs.Length) + 1
            tab := ObbyTask.Tabs[this._tab]
            tabName := (this._tab = 2 ? "Special" : "Regular")
            if !this._Click({x: c.aura_search.x + tab.dx, y: c.aura_search.y + tab.dy}, ctx, c)
                return -1
            if !env.Wait(ObbyTask.SelectMs, ctx)
                return -1
            if (this._TypeSearch(c, text, ctx) < 0)
                return -1
            r := ObbyTask.TileRect(c.aura_tile_rect, 1)
            if !this._TileHere(r) {                     ; never a click on an empty slot
                env.Log("obby: no result for '" text "' on the " tabName " tab")
                continue
            }
            tile := r
            if !this._Click({x: tile.x + tile.w // 2, y: tile.y + tile.h // 2}, ctx, c)
                return -1
            if !env.Wait(ObbyTask.PickMs, ctx)
                return -1
            ; Equip at its calibrated point only, the mouse resting on it first
            io.MoveTo(c.aura_equip.x, c.aura_equip.y)
            if !env.Wait(ObbyTask.HoverMs, ctx)
                return -1
            if this._Refused(c)
                return -1
            before := this._LogAura()
            Auras.Quiet(Auras.QuietMs)
            io.ClickHere()
            was := equip ? "off" : "on"
            if !equip {
                done := true
                env.Log("obby: equip first: the first result for '" text "' on the " tabName " tab unequipped as " aura " (names not read)")
                break
            }
            ; the log's aura from before the click is no verdict: its new
            ; line follows ~2 s later (a 250 ms read named the old aura and
            ; sent the swap on to the other tab's first result, which went on)
            got := this._LogChange(before, ctx, &stopped)
            if stopped
                return -1
            ; the searched text in its name counts (the option takes what the
            ; search lists first: "Sailor: Admiral" for Sailor), anything else not
            if (got = "?" || ObbyTask.SameAura(got, aura) || InStr(GameLists.Fold(got), GameLists.Fold(text))) {
                done := true
                env.Log("obby: equip first: the first result for '" text "' on the " tabName " tab equipped as " aura (got = "?" ? " (names not read, no log line)" : " (the log agrees)"))
                break
            }
            env.Log("obby: equip first: the first result on the " tabName " tab is " got ", not " aura ": trying the other tab")
        }
        if (!done && !IsObject(tile)) {
            this._empty := true
            this._why := "no '" aura "' in the aura storage search (no result tile showed)"
            this._UiFail("aura search", this.HasOwnProp("_searchRead") ? this._searchRead : "")
        } else if !done
            this._why := "the first results were other auras (the log named them)"
        this._closed := this._ShutStorage(c, ctx)
        if !env.Wait(ObbyTask.SelectMs, ctx)
            return -1
        env.BuyPrompt("obby")                   ; after the last click: a prompt is closed and reported
        if !done
            return 0
        this._set := {name: equip ? aura : "", at: env.Now()}
        return 1
    }

    ; The button around aura_equip -> "on" (Unequip: the selected aura is
    ; worn) | "off" (Equip) | "never" (delete / lock / sell...) | "" (unread).
    ; A click after the mouse rested on the spot (Roblox drops clicks that
    ; arrive right after a move), checked right before (_Refused; c given =
    ; a click on the storage). -> false when stopped or refused.
    _Click(pt, ctx, c := "") {
        io := this._env.io
        io.MoveTo(pt.x, pt.y)
        if !this._env.Wait(ObbyTask.ClickHoverMs, ctx)
            return false
        if this._Refused(c)
            return false
        io.ClickHere()
        return true
    }

    ; The log's aura right now: name, or "?" when unknown.
    _LogAura() {
        a := ""
        try a := (this._auraFn)()
        return (IsObject(a) && a.known) ? String(a.name) : "?"
    }

    ; Equip the current results one by one until the Roblox log names aura,
    ; and stop there. A result whose name read as another aura (_FindTile's
    ; this._tileReads "other") is never equipped; at most LogPickEquips are.
    ; -> 1 on | 0 not among them (or no log) | -1 stopped
    ; hint: the tile the log found `aura` on last time (> 0): only that tile
    ; is tried (the names were not read yet).
    ; _pickWas: "on" when it was worn already (no click), else "off"
    _LogPick(c, aura, ctx, hint := 0, wornOnly := false) {
        env := this._env
        io := env.io
        this._pickWas := "off"
        if (this._LogAura() == "?" || this._logMute)
            return 0
        reads := (!hint && this.HasOwnProp("_tileReads") && this._tileReads is Map) ? this._tileReads : Map()
        equips := 0
        order := []
        if hint
            order.Push(hint)
        else {
            ; a result whose reads hold the wanted name first (live 11:39:
            ; 'Sailor|Sailor|Sailor in' at 12, results 1 and 2 equipped first,
            ; one of them Sailor: Admiral)
            has := (this.HasOwnProp("_tileHas") && this._tileHas is Map) ? this._tileHas : Map()
            Loop ObbyTask.ScanTiles
                if (has.Has(A_Index) && has[A_Index])
                    order.Push(A_Index)
            Loop ObbyTask.ScanTiles
                if !(has.Has(A_Index) && has[A_Index])
                    order.Push(A_Index)
        }
        for k in order {
            if (equips >= ObbyTask.LogPickEquips)
                return 0
            if (reads.Has(k) && reads[k] = "other")
                continue                                ; its name read: another aura
            r := ObbyTask.TileRect(c.aura_tile_rect, k)
            if !this._TileHere(r)
                return 0                                ; an empty slot: past the last result (never clicked)
            if !this._Click({x: r.x + r.w // 2, y: r.y + r.h // 2}, ctx, c)
                return -1
            if !env.Wait(ObbyTask.PickMs, ctx)
                return -1
            ; each way out says why (live 2026-11-24: four put-backs ended
            ; here without a word, then blamed the game's search)
            if !this._Selected(c) {
                env.Log("obby: result " k " clicked, but no aura's [ Information ] lines read (read '" SubStr(Trim(RegExReplace(this._infoRead, "\s+", " ")), 1, 40) "'): no more results tried")
                return 0                                ; past the last result
            }
            st := this._Button(c)
            if (st = "on") {
                if ObbyTask.SameAura(this._LogAura(), aura) {
                    this._logHint[StrLower(aura) "|" this._tab] := k
                    this._SaveHints()
                    this._pickWas := "on"
                    return 1
                }
                env.Log("obby: result " k " is worn already (Unequip) but the log names " this._LogAura() ", not " aura)
                continue
            }
            if wornOnly
                continue
            if (st != "off") {
                env.Log("obby: result " k ": the button reads '" SubStr(Trim(RegExReplace(this._btn, "\s+", " ")), 1, 30) "', not Equip: skipped")
                continue
            }
            ; the tile the log found it on last time is equipped whatever its
            ; name reads (live 2026-11-29 15:01: Jazz : Orchestra's script
            ; font read 'I Ill', taken for another aura: the put-back missed);
            ; a wrong one is caught by the log below and the hint dropped
            if (!hint && (rn := this._ReadName(c, aura)).v = "other") {
                env.Log("obby: result " k " reads as another aura ('" SubStr(Trim(RegExReplace(rn.text, "\s+", " ")), 1, 30) "'): skipped")
                continue                                ; its name reads now: another aura
            }
            io.MoveTo(c.aura_equip.x, c.aura_equip.y)
            if !env.Wait(ObbyTask.HoverMs, ctx)
                return -1
            if this._Refused(c)
                return -1
            before := this._LogAura()
            Auras.Quiet(Auras.QuietMs)
            equips++
            io.ClickHere()
            ; only a CHANGE of the log's aura belongs to this click: a late
            ; line for the result before, read while the next one was being
            ; equipped, said "found" with that other aura on
            got := this._LogChange(before, ctx, &stopped)
            if stopped
                return -1
            if (ObbyTask.SameAura(got, aura) || (got = "?" && ObbyTask.SameAura(before, aura))) {
                this._set := {name: aura, at: env.Now()}
                this._tabHint[StrLower(aura)] := this._tab
                this._logHint[StrLower(aura) "|" this._tab] := k
                this._SaveHints()
                ; with a hint the names are not read at all (speed): the
                ; line says so (151 'Sailor ... did not read' lines in two
                ; days were the hint, not a failed read)
                env.Log("obby: " aura " found by the log (" (hint ? "tile " k " from last time, names not read" : "its name did not read") ")")
                return 1
            }
            if (got = "?") {
                ; no line: which aura is on is unknown, so no more are tried
                env.Log("obby: result " k " equipped, but the Roblox log named no aura after it: no more results tried")
                this._logMute := true
                return 0
            }
            if hint {
                this._logHint.Delete(StrLower(aura) "|" this._tab)     ; moved: the full search next
                this._SaveHints()
            }
            env.Log("obby: result " k " is " got ", not " aura)
        }
        return 0
    }

    ; Waits up to LogPickMs for the log's aura to change from before (the
    ; "Equipped" line follows the click by ~2 s, live 2026-11-10; the first
    ; reads still name the aura from before). -> the new name ("" = none) |
    ; "?" no change; stopped := true when halted.
    _LogChange(before, ctx, &stopped) {
        stopped := false, waited := 0
        Loop {
            if !this._env.Wait(250, ctx) {
                stopped := true
                return "?"
            }
            waited += 250
            got := this._LogAura()
            if (got != "?" && got != before)
                return got
            if (waited >= ObbyTask.LogPickMs)
                return "?"
        }
    }

    ; An aura is selected: its info lines read in InfoBox (from aura_equip).
    ; The panel is see-through: by day the world behind it cost letters
    ; ('Rolle a : ... With luc of', live 2026-11-24 03:42; 'Roll4Ft ... lck'
    ; 08:48), the log pick took it for "nothing selected" and the put-back of
    ; :Flushed:_Pumpkinity failed. "Time Discovered" read on every frame;
    ; a 1x miss is read again at InfoScale (both frames read whole at 2x).
    static InfoRe := "i)r[o0][lI1|]{2}ed|[lI1|]uck|disc[o0]ver"
    static InfoScale := 2
    static InfoShows(t) => RegExMatch(String(t), ObbyTask.InfoRe) > 0
    _Selected(c) {
        b := ObbyTask.InfoBox
        this._infoRead := ""
        for s in [1, ObbyTask.InfoScale] {
            t := String((this._env.ocrFn)(c.aura_equip.x + b.dx, c.aura_equip.y + b.dy, b.w, b.h, s))
            this._infoRead := t
            if ObbyTask.InfoShows(t)
                return true
        }
        return false
    }

    ; A 1x read that is neither word is read again at ButtonScale (live
    ; 2026-11-24 13:27: 'Equin' at 1x on a dark frame, Equip at 2x; the
    ; log pick skipped the tile without a word).
    static ButtonScale := 2
    _Button(c) {
        b := ObbyTask.ButtonBox
        this._btn := String((this._env.ocrFn)(c.aura_equip.x + b.dx, c.aura_equip.y + b.dy, b.w, b.h))
        st := ObbyTask.ButtonState(this._btn)
        if (st = "") {
            t := String((this._env.ocrFn)(c.aura_equip.x + b.dx, c.aura_equip.y + b.dy, b.w, b.h, ObbyTask.ButtonScale))
            if ((st2 := ObbyTask.ButtonState(t)) != "")
                this._btn := t, st := st2
        }
        return st
    }

    ; The storage button's text -> "never" (Delete / Lock / Sell / Remove /
    ; Discard: never clicked) | "on" (Unequip, or "nequip" with the U lost) |
    ; "off" (Equip) | "". Read through the game-font fold (GameText): live
    ; 2026-11-20 08:58 Equip read 'ECluip' (q as Cl) and Sailor was never
    ; put on. The never-words are checked folded too (only ever stricter).
    static ButtonState(t) {
        t := String(t)
        if (RegExMatch(t, ObbyTask.NeverRe) || GameText.HasAny(t, ObbyTask.NeverWords))
            return "never"
        if (RegExMatch(t, "i)n\s*equ") || GameText.Has(t, "nequ"))
            return "on"
        ; 'Equin' (the p read as n, live 2026-11-24 13:27)
        if (GameText.Has(t, "equip") || RegExMatch(t, "i)\bequi[pn]\b"))
            return "off"
        ; 'I quip' (the E lost, live 1280x960 2026-12-11 19:29): a lone
        ; "quip" with nothing but a stray letter before it, never after Un
        return RegExMatch(Trim(t), "i)^([a-z|1]\s*)?quip$") && !RegExMatch(t, "i)u\s*n") ? "off" : ""
    }

    ; After the run: the previous aura back (or Sailor off when there was none).
    ; Live 2026-11-22 06:32: the game's aura search broke mid-run (it listed
    ; nothing, even for the aura's own name), so Kyawthuite_Remembrance was
    ; left off with "put it back by hand" at night. A put-back that failed on
    ; a stuck storage / search (_UiFail) stays owed (PutBack) and asks the
    ; stuck-UI escape for a rejoin, which fixes the search; the next obby
    ; run's PutOnSailor keeps the owed aura and puts it back after.
    _Restore(c, prev, ctx) {
        env := this._env
        this._uiFailKind := ""
        this._retryRestore := false
        this._pickMiss := false
        r := (prev != "") ? this._SetAura(c, prev, true, ctx) : this._SetAura(c, this.wear, false, ctx)
        if (r > 0) {
            env.Log("obby: " (prev != "" ? prev " equipped again" : this.wear " unequipped"))
            this._retriedFor := ""
            return true
        }
        ; once per aura: an aura that is really gone (sold, deleted) also lists
        ; nothing, and must not rejoin after every run
        if (r = 0 && prev != "" && this._uiFailKind != "" && this._retriedFor != prev) {
            UiStuck.Fail(this._uiFailKind, UiStuck.TripAt)
            this._retryRestore := true
            this._retriedFor := prev
            env.Log("obby: could not equip " prev " again (" this._why "): the game's " this._uiFailKind
                . " is stuck, so the macro rejoins and puts " prev " back after the next obby run")
            return false
        }
        ; the search listed it but no pick confirmed it (a logo name, a
        ; misread panel): no rejoin (the search works), one more try after
        ; the next obby run, once per aura
        if (r = 0 && prev != "" && this._pickMiss && this._retriedFor != prev) {
            this._retryRestore := true
            this._retriedFor := prev
            env.Log("obby: could not equip " prev " again (" this._why "): the macro tries again after the next obby run")
            return false
        }
        if (r = 0) {
            msg := (prev != "" ? "could not equip " prev " again" : "could not unequip " this.wear) " (" this._why "): put it back by hand"
            env.Log("obby: " msg)
            env.Report("errors", "Obby: aura not restored", msg, 0xE74C3C)
        }
        return false
    }

    ; The open buff list (live 2026-11-17, 61 of 61 checks failed): its
    ; button moves from buff_expand ("+", right) to a "-" left of the list,
    ; so the old collapse click found nothing and the list stayed open; and
    ; the buffs reorder (newest left), so obby_blessing's one pixel showed
    ; another buff. Both are looked for along the row, one grab each.
    static BarX := 200, BarW := 2360             ; past the currency counters
    _BarRow(y0, h) {
        arr := ""
        try arr := (this._env.rectFn)(ObbyTask.BarX, y0, ObbyTask.BarW, h)
        return (arr is Array && arr.Length = ObbyTask.BarW * h) ? arr : ""
    }

    ; The "-" (a 12-20 px white bar, dark 4 px above and below; the
    ; leftmost such) near buff_expand's row -> {x, y} design px, else "".
    _BarMinus(expand) {
        y0 := expand.y - 14, h := 24
        arr := this._BarRow(y0, h)
        ; The 2026-12-09 open buff frame at 1440x1080 has a 12 px minus.
        ; Height-scaled HUD pixels span more design columns in stretched IO.
        widthScale := Screen.IsFourThree() ? Screen.sy / Screen.sx : 1
        return arr = "" ? "" : ObbyTask.FindMinus(arr, ObbyTask.BarW, h, ObbyTask.BarX, y0, widthScale)
    }

    static FindMinus(arr, w, h, x0, y0, widthScale := 1) {
        white := (c) => ((c >> 16) & 255) >= 235 && ((c >> 8) & 255) >= 235 && (c & 255) >= 235
        dark := (c) => ((c >> 16) & 255) < 110 && ((c >> 8) & 255) < 110 && (c & 255) < 110
        best := "", minW := Round(12 * widthScale), maxW := Round(20 * widthScale)
        Loop h - 8 {
            r := A_Index + 3                        ; 0-based row, 4 from each edge
            run := 0
            Loop w + 1 {
                x := A_Index - 1
                if (x < w && white(arr[r * w + x + 1])) {
                    run++
                    continue
                }
                if (run >= minW && run <= maxW) {
                    s := x - run, ok := true
                    Loop run
                        if !(dark(arr[(r - 4) * w + s + A_Index]) && dark(arr[(r + 4) * w + s + A_Index])) {
                            ok := false
                            break
                        }
                    if (ok && (best = "" || s < best.s))
                        best := {s: s, x: x0 + s + run // 2, y: y0 + r}
                }
                run := 0
            }
        }
        return best = "" ? "" : {x: best.x, y: best.y}
    }

    ; The blessing's star anywhere in the row: a 30-70 px run of its
    ; calibrated colour (its arms; the next nearest buff, light chevrons,
    ; runs 10) in the 9 rows above obby_blessing.
    _BarStar(pt) {
        y0 := pt.y - 8, h := 9
        arr := this._BarRow(y0, h)
        return arr != "" && ObbyTask.HasStar(arr, ObbyTask.BarW, h, pt.color, ObbyTask.StarTol)
    }

    _BuffExpandPoint(expand) {
        env := this._env
        if !Screen.IsFourThree() || !HasMethod(env.io, "GrabScreen") {
            if (env.pixelFn)(expand.x, expand.y, expand.color, ObbyTask.PixelTol)
                return expand
            ; Live 1920x1080 (2026-12-10 17:21): the scaled preset point was
            ; on the dark square ~9 px right of the plus. Off 2560x1440, a
            ; miss looks for the plus's cross around the point.
            if (Screen.IsIdentity() || !HasMethod(env.io, "GrabScreen"))
                return ""
            c := Screen.Pt(expand.x, expand.y)
            return this._FindCross(c.x, c.y, Screen.s)
        }

        ; Live 1440x1080 (2026-12-09): the plus was at 1008,1048, before the
        ; row of height-scaled icons at bottom right. The stretched preset
        ; landed inside a buff icon. Look for the cross near the row's start.
        k := Screen.sy
        return this._FindCross(Screen.cx + Screen.cw - Round(576 * k), Screen.cy + Screen.ch - Round(43 * k), k)
    }

    ; The buff list's white "+" (arms of 5.5 px at 2560x1440, times k)
    ; within 42 x 12 px (times k) of screen x, y -> its design point or "".
    _FindCross(x, y, k) {
        env := this._env
        arm := Max(2, Floor(5.5 * k)), dx := Round(42 * k), dy := Round(12 * k)
        x0 := x - dx, y0 := y - dy, w := 2 * dx + 1, h := 2 * dy + 1
        px := env.io.GrabScreen(x0, y0, w, h)
        if !(px is Array && px.Length = w * h)
            return ""
        white := (i) => Pixel.Match(px[i], 0xFFFFFF, ObbyTask.PixelTol)
        v := arm * w
        Loop h - 2 * arm {
            row := (A_Index + arm - 1) * w
            Loop w - 2 * arm {
                i := row + arm + A_Index
                if (white(i) && white(i - arm) && white(i + arm) && white(i - v) && white(i + v)
                    && !white(i - v - arm) && !white(i - v + arm) && !white(i + v - arm) && !white(i + v + arm))
                    return Screen.Inv(x0 + Mod(i - 1, w), y0 + (i - 1) // w)
            }
        }
        return ""
    }

    static StarTol := 20
    static HasStar(arr, w, h, color, tol) {
        c := Pixel.ToRgb(color), cr := (c >> 16) & 255, cg := (c >> 8) & 255, cb := c & 255
        Loop h {
            r := A_Index - 1, run := 0
            Loop w + 1 {
                x := A_Index - 1
                if (x < w && (p := arr[r * w + x + 1], Abs(((p >> 16) & 255) - cr) <= tol
                    && Abs(((p >> 8) & 255) - cg) <= tol && Abs((p & 255) - cb) <= tol)) {
                    run++
                    continue
                }
                if (run >= 30 && run <= 70)
                    return true
                run := 0
            }
        }
        return false
    }

    ; Expand the buff list, poll the blessing pixel, collapse it again.
    ; buff_expand is clicked only while it shows its calibrated colour and
    ; no purchase prompt is up (a click on an empty spot can go through
    ; into the world, live 2026-11-02); the collapse click only when the
    ; blessing showed (the list is open) or the button still shows. The
    ; prompt guard runs after each click.
    ; coords sell.camera (the zoom every sell trip sets) -> false only when
    ; stopped; no camera data -> nothing sent
    _Zoom(ctx, io) {
        cam := ""
        try cam := FishLogic._Dig(this._env.cfg.Data("coords"), "sell.camera")
        if !(cam is Map && cam.Has("wheelUp"))
            return true
        return FishLogic.Zoom(io, ctx, cam)
    }

    ; -> 1 seen | 0 not seen | -1 not checked (refused or a prompt: this._why)
    _CheckBlessing(ctx, expand, pt) {
        env := this._env
        if env.BuyPrompt("obby") {
            this._why := "a Roblox purchase prompt was on screen (closed with Esc)"
            return -1
        }
        open := false
        ; a fall off the top after the blessing (live 17:30 and 17:48): the
        ; screen is black while the character respawns, the button shows
        ; again within a few seconds (the blessing is kept)
        ; (live 19:38: one read saw the button as the screen faded, the next
        ; was black. A fall starts first (SettleMs), then the SAME reading
        ; twice in a row decides.)
        env.io.MoveTo(ObbyTask.HoverOff[1], ObbyTask.HoverOff[2])     ; off the bar (_Collapse)
        if !env.Wait(ObbyTask.SettleMs, ctx)
            return -1
        waited := 0, state := "", last := "", button := ""
        Loop {
            button := this._BuffExpandPoint(expand)
            now := IsObject(button) ? "button"
                : IsObject(this._BarMinus(expand)) ? "open" : ""
            if (now != "" && now = last) {
                state := now
                break
            }
            last := now
            if (waited >= ObbyTask.ButtonWaitMs)
                break
            if !env.Wait(ObbyTask.PollMs * 2, ctx)
                return -1
            waited += ObbyTask.PollMs * 2
        }
        if (state = "open") {
            open := true                           ; left open (by an earlier run): no click
        } else if (state = "") {
            CalHealth.Fail("buff_expand", "it did not show its recorded colour (the buff list button)", expand)
            this._why := "the buff list button (buff_expand) does not show its calibrated colour: not clicked (recalibrate it if this repeats)"
            env.Log("obby: " this._why)
            ; why (live 1366x768 2026-12-11: the shot showed the open list's
            ; minus, the check found neither): the bar row's size this read
            try {
                g := this._BarRow(expand.y - 14, 24)
                env.Log("obby: buff list check: last reads '" last "', bar row " (g = "" ? "not grabbed" : g.Length " px") " at " Screen.cw "x" Screen.ch " mode " Screen.Mode)
            }
            ; what was on screen, for the next look at why (61 of 61 failed, 2026-11-17)
            shot := HasMethod(env.io, "Shot") ? env.io.Shot() : ""
            if (shot != "")
                env.Log("obby: screen when buff_expand did not show saved to " shot)
            return -1
        }
        if !open {
            CalHealth.Ok("buff_expand", expand)
            env.Click(button)
            if env.BuyPrompt("obby") {
                this._why := "a Roblox purchase prompt came up after the buff_expand click (closed with Esc)"
                return -1
            }
        }
        seen := false
        if env.Wait(ObbyTask.ExpandMs, ctx) {
            waited := 0
            Loop {
                if ((env.pixelFn)(pt.x, pt.y, pt.color, ObbyTask.PixelTol) || this._BarStar(pt)) {
                    seen := true
                    CalHealth.Ok("obby_blessing", pt)
                    break
                }
                if (waited >= ObbyTask.BlessingMs || !env.Wait(ObbyTask.PollMs, ctx))
                    break
                waited += ObbyTask.PollMs
            }
        }
        ; bug hunt 2026-11-27: F3, a pause (Roblox lost focus) or the window
        ; gone during the poll still clicked the list shut, on whatever was in
        ; front by then. A halt sends nothing more; the list left open is no
        ; click for the next check ("open" above). A plain preempt collapses.
        if CleanupCtx.Halted(ctx)
            return seen ? 1 : 0
        ; a preempt (the cauldron timer, live 2026-12-09 06:06) cut the look
        ; short: nothing was missed, so no "did not show" and no screenshot
        if (!seen && !(HasMethod(ctx, "IsPreempted") && ctx.IsPreempted())) {   ; what the open list showed (2026-11-17)
            shot := HasMethod(env.io, "Shot") ? env.io.Shot() : ""
            if (shot != "")
                env.Log("obby: screen when the blessing did not show saved to " shot)
        }
        this._Collapse(ctx, expand, seen)
        return seen ? 1 : 0
    }

    ; Collapses the open buff list again: by its "-" (left of the open
    ; list), else by buff_expand. The mouse goes off the bar first and the
    ; list gets HoverOffMs: live 1366x768 2026-12-11 01:43 and 03:11 the
    ; mouse was still where buff_expand was clicked, the "-" did not read and
    ; the list was left open (its saved screen, without the mouse, had it).
    static HoverOff := [1280, 250]
    static HoverOffMs := 300
    _Collapse(ctx, expand, seen) {
        env := this._env
        env.io.MoveTo(ObbyTask.HoverOff[1], ObbyTask.HoverOff[2])
        env.Wait(ObbyTask.HoverOffMs, ctx)
        m := this._BarMinus(expand)
        if (env.Unsafe("obby") = "" && IsObject(m)) {
            env.Click(m)                           ; collapsed again by its "-" (moved left of the open list)
            env.Wait(ObbyTask.ExpandMs, ctx)
            env.BuyPrompt("obby")
        } else if (!Screen.IsFourThree() && env.Unsafe("obby") = "" && (seen || (env.pixelFn)(expand.x, expand.y, expand.color, ObbyTask.PixelTol))) {
            env.Click(expand)                      ; collapsed again
            env.Wait(ObbyTask.ExpandMs, ctx)
            env.BuyPrompt("obby")
        } else
            env.Log("obby: buff_expand does not show: the buff list is not collapsed (no blind click)")
    }
}
