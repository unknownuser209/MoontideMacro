#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\Json.ahk
; ---------------------------------------------------------------------------
; LogWatch: parse + tail the newest Roblox *_Player_*.log.
;
;   LogWatch.ParseLine(line)  -> Map{biome, aura, ts, hasAura} or ""
;   LogWatch.ParseMerchant(line) -> "Mari" | "Jester" | ""
;   LogWatch.PickLog(dir)     -> full path of newest Player log (not
;                                CrashHandler, not Studio), or ""
;   LogWatch.Refresh(dir, n, skip) opens + closes the n newest-made Player
;                                logs so a folder listing shows their real
;                                time (Poll does it every REFRESH_MS)
;   lw := LogWatch(dir)       dir defaults to %LOCALAPPDATA%\Roblox\logs
;   lw.Poll()                 -> Array of events, each a LogWatchEvent (a Map
;                                with keys type/name/ts/live; ev.type etc. also work):
;       type "biome"    name = largeImage.hoverText (e.g. "SAND STORM")
;       type "aura"     name = aura name; "" = aura removed
;       type "roll"     name = aura the player just rolled (the game's own
;                       aura_rolled event, at the roll; ParseRoll), plus
;                       delayMs = the game's clip capture delay. Live only.
;       type "merchant" name = "Mari" | "Jester"
;       type "join"     name = "private" (the join came from the private
;                       server link: launch request "RequestPrivateGame")
;                       | "other" (a game teleport, e.g. Sol's "Player will
;                       automatically rejoin", or a public join): a server
;                       the private server link does not reach
;       ts   = leading ISO timestamp of the log line that caused the event
;              (the dedupe key for consumers: biome name + ts).
;       live = false for the single startup-backfill biome event, true for
;              everything else (see "Startup backfill").
;
; Startup backfill (first successful read since construction):
;   The first read replays up to ~64 KB of old log so the current state is
;   known. It updates CurrentBiome/CurrentAura silently and emits at most ONE
;   event: the biome the log ended in, with live := false (consumers must not
;   alert/trigger potions on it, only record state). No aura or merchant
;   events come from backfill. Every later event has live := true (including
;   events from a newer log file picked up after startup).
;
; Errors: only file I/O (OSError from open/seek/read) is tolerated and retried
;   next Poll. Any other error propagates to the caller; Offset advances only
;   after a chunk was fully processed.
;
; Rules:
;   - Only bytes after the stored offset are read; only complete lines
;     (up to the last LF) are consumed. First open starts ~64 KB from the
;     end so the current biome is known. Offset resets when the picked file
;     changes or shrinks; a log read before goes on from its own offset
;     when it is the newest again (the old client's last lines after a
;     rejoin: its old biomes are no news). Current biome/aura persist
;     across files, so a re-read or a new log with the same biome emits
;     nothing.
;   - biome/aura events fire only when the value differs from the previous
;     one. The very first aura "none" is not an event (start state is none).
;   - "In Main Menu" and "Equipped _None_" mean no aura. "In Main Menu"
;     carries no biome either (its image is not a biome).
;   - Merchant lines: a merchant name (case-sensitive whole word) plus an
;     arrival word. Same merchant within MERCHANT_DEDUPE_SEC (by log ts) is
;     one event. Unconfirmed in real logs: edit the constants below.
; ---------------------------------------------------------------------------

class LogWatchEvent extends Map {
    ; Allow ev.type / ev.name / ev.ts as well as ev["type"].
    __Get(name, params) {
        return this[name]
    }
}

class LogWatch {
    ; ---- easy-to-edit constants -------------------------------------------
    static MERCHANTS := ["Mari", "Jester"]                                  ; case-sensitive whole words
    static ARRIVAL_WORDS := ["arrived", "has arrived", "appeared", "spawned"] ; case-insensitive whole words
    static MERCHANT_DEDUPE_SEC := 120
    static NO_AURA_STATES := ["Equipped _None_", "In Main Menu"]
    static MENU_STATE := "In Main Menu"
    static PRIVATE_REQUEST := "RequestPrivateGame"   ; launch request of a private server join
    static TAIL_BYTES := 65536       ; first open: start this far from the end
    static MAX_READ := 1048576       ; bytes per read chunk
    ; a live join waits this long for its GameJoinLoadTime line before it
    ; counts as "other": a read can end between the two lines (live
    ; 2026-11-11: the macro's own private rejoin read as a ghost server and
    ; it rejoined until the limit)
    static JOIN_WAIT_MS := 15000
    ; a game teleport into the private server itself (live 2026-11-12 20:57:
    ; Sol's restart moved the user into a new copy of their own private
    ; server; it read as a ghost server and every Start rejoined): the
    ; teleport ticket says RequestType 2 (a private game) and JoinTypeId 4.
    ; The game's reserved boss arenas are JoinTypeId 6, public servers
    ; RequestType 0 / JoinTypeId 10: those stay "other".
    static PRIVATE_TELEPORT := {req: 2, jt: 4}
    static TickFn := () => A_TickCount

    ; ---- instance state ----------------------------------------------------
    Dir := ""
    Path := ""
    Offset := -1                     ; -1 = not started on this file
    CurrentBiome := ""
    CurrentAura := ""
    _lastTs := ""                    ; newest rich presence ts read, in any log (_Stale)
    AuraKnown := false               ; an "Equipped ..." state was read (CurrentAura "" = none, not unknown)
    CurrentJoin := ""                ; "private" | "other" | "" (no join seen in this log)
    _tele := ""                      ; the last teleport ticket {req, jt} (PRIVATE_TELEPORT)
    _lastReq := ""                   ; requestType of the last launch request, until its join
    _pending := false                ; a join waits for its GameJoinLoadTime line (_JoinLine)
    _pendingAt := 0                  ; TickFn when that join was seen
    _pendingTs := ""
    _pendingJob := ""                ; the job (server) id of that join
    _samePriv := false               ; that join reconnects to _privJob's server
    _privJob := ""                   ; job id of the last private join in this log (memory only, never logged)
    _dropped := false                ; a Client:Disconnect line since the last join
    _joinTs := ""                    ; ts of the last join seen during backfill / the prefix scan
    _skipFirst := false
    _backfilling := true             ; true until the first read completes
    _backfillTs := ""                ; ts of the last biome change seen during backfill
    _merchantSeen := Map()           ; name -> YYYYMMDDHH24MISS of last emitted event
    _seen := Map()                   ; path -> read position and join state of logs read before (Poll)

    __New(dir := "") {
        this.Dir := (dir != "") ? RTrim(dir, "\/") : EnvGet("LOCALAPPDATA") "\Roblox\logs"
    }

    ; ---- pure parsing ------------------------------------------------------

    static ParseLine(line) {
        marker := "[BloxstrapRPC] "
        p := InStr(line, marker)
        if !p
            return ""
        payload := Trim(SubStr(line, p + StrLen(marker)), " `t`r`n")
        try {
            obj := Json.Parse(payload)
        } catch {
            return ""
        }
        if !(obj is Map) || !obj.Has("command") || obj["command"] != "SetRichPresence"
            return ""
        data := obj.Has("data") ? obj["data"] : ""
        if !(data is Map)
            return ""
        biome := ""
        if (data.Has("largeImage") && data["largeImage"] is Map && data["largeImage"].Has("hoverText")) {
            hv := data["largeImage"]["hoverText"]
            if (hv is String)
                biome := hv
        }
        aura := ""
        hasAura := false
        if (data.Has("state") && data["state"] is String) {
            hasAura := true
            state := data["state"]
            if (state == LogWatch.MENU_STATE)
                biome := ""
            else if (RegExMatch(state, '^Equipped "(.*)"$', &m))
                aura := m[1]
            ; anything else (incl. "Equipped _None_") = no aura
        }
        r := Map()
        r["biome"] := biome
        r["aura"] := aura
        r["ts"] := LogWatch._Ts(line)
        r["hasAura"] := hasAura
        return r
    }

    ; The game's own aura roll event (live 2026-11-18): written AT the roll,
    ;   ...,Info [FLog::CreatorOutput] [_MAPIEvent][v1/event/invoke] <base64>
    ; base64 of {"gameEvent":{"eventId":"aura_rolled","eventName":"Aura
    ; Rolled: \"Pixelation\"","clipOptions":{"captureDelayMs":15000,...}}}.
    ; The rich presence line (Equipped "X") can come a minute later, only
    ; with the next presence update (Pixelation: 67 s, with a biome change).
    ; -> Map{name, delayMs, ts} or "". delayMs: the game's capture delay
    ; (the cutscene is over by then), ROLL_DELAY_MS when missing, 0..60 s.
    static ROLL_MARKER := "[_MAPIEvent][v1/event/invoke] "
    static ROLL_DELAY_MS := 15000
    static ParseRoll(line) {
        p := InStr(line, LogWatch.ROLL_MARKER)
        if !p
            return ""
        b64 := Trim(SubStr(line, p + StrLen(LogWatch.ROLL_MARKER)), " `t`r`n")
        text := LogWatch._B64Text(b64)
        if (text = "" || !InStr(text, "aura_rolled"))
            return ""
        try {
            obj := Json.Parse(text)
        } catch {
            return ""
        }
        ge := (obj is Map && obj.Has("gameEvent")) ? obj["gameEvent"] : ""
        if !(ge is Map) || ge.Get("eventId", "") != "aura_rolled"
            return ""
        en := ge.Get("eventName", "")
        if !(en is String) || !RegExMatch(en, 's)^Aura Rolled: "(.+)"$', &m)
            return ""
        delay := LogWatch.ROLL_DELAY_MS
        co := ge.Get("clipOptions", "")
        if (co is Map && co.Has("captureDelayMs") && IsNumber(co["captureDelayMs"]))
            delay := Min(60000, Max(0, Round(co["captureDelayMs"])))
        r := Map()
        r["name"] := m[1]
        r["delayMs"] := delay
        r["ts"] := LogWatch._Ts(line)
        return r
    }

    ; base64 -> UTF-8 text, "" when it is not base64
    static _B64Text(s) {
        if (s = "" || !RegExMatch(s, "^[A-Za-z0-9+/]+=*$"))
            return ""
        n := 0
        if !DllCall("Crypt32\CryptStringToBinaryW", "Str", s, "UInt", 0, "UInt", 1, "Ptr", 0, "UInt*", &n, "Ptr", 0, "Ptr", 0) || n = 0
            return ""
        buf := Buffer(n)
        if !DllCall("Crypt32\CryptStringToBinaryW", "Str", s, "UInt", 0, "UInt", 1, "Ptr", buf, "UInt*", &n, "Ptr", 0, "Ptr", 0)
            return ""
        return StrGet(buf, n, "UTF-8")
    }

    ; Merchant name if the line has a merchant word and an arrival word, else "".
    static ParseMerchant(line) {
        best := ""
        bestPos := 0
        for name in LogWatch.MERCHANTS {
            if (RegExMatch(line, "\b" name "\b", &m) && (bestPos = 0 || m.Pos < bestPos)) {
                best := name
                bestPos := m.Pos
            }
        }
        if (best = "")
            return ""
        alt := ""
        for w in LogWatch.ARRIVAL_WORDS
            alt .= (alt = "" ? "" : "|") w
        return RegExMatch(line, "i)\b(?:" alt ")\b") ? best : ""
    }

    static _Ts(line) {
        return RegExMatch(line, "^(\d{4}-\d\d-\d\dT[\d:.]+Z),", &m) ? m[1] : ""
    }

    static PickLog(dir) {
        best := ""
        bestTime := ""
        Loop Files, RTrim(dir, "\/") "\*.log", "F" {
            if (!InStr(A_LoopFileName, "_Player_") || InStr(A_LoopFileName, "CrashHandler"))
                continue
            t := A_LoopFileTimeModified
            if (best = "" || t > bestTime || (t = bestTime && StrCompare(A_LoopFileName, best) > 0)) {
                best := A_LoopFileName
                bestTime := t
            }
        }
        return best = "" ? "" : RTrim(dir, "\/") "\" best
    }

    ; ---- tail --------------------------------------------------------------

    ; Windows updates the time a folder listing (PickLog) shows for a file
    ; only when a handle on it closes, not on each write. Roblox keeps its
    ; log open, so only the macro's own reads refresh it: a dead log closed
    ; a moment after the new client's log was made (a rejoin) looked newest
    ; for good, and the running client's log was never opened again (live
    ; 2026-11-23 15:38 .. 11-24 03:06: no biome or aura read in 11.5 h).
    ; So every REFRESH_MS the few newest Player logs (by when they were made;
    ; skip: the one read anyway) are opened and closed, which brings their
    ; listing time up to date.
    static REFRESH_MS := 5000
    static REFRESH_LOGS := 3
    _refreshAt := ""

    static Refresh(dir, n := 3, skip := "") {
        made := []
        Loop Files RTrim(dir, "\/") "\*.log", "F" {
            if (!InStr(A_LoopFileName, "_Player_") || InStr(A_LoopFileName, "CrashHandler") || A_LoopFileFullPath = skip)
                continue
            made.Push(A_LoopFileTimeCreated "|" A_LoopFileFullPath)
        }
        if (made.Length = 0)
            return
        s := ""
        for m in made
            s .= (s = "" ? "" : "`n") m
        s := Sort(s, "R")
        for line in StrSplit(s, "`n") {
            if (A_Index > n)
                break
            try FileOpen(SubStr(line, InStr(line, "|") + 1), 0x700).Close()   ; read, all shared
        }
    }

    Poll() {
        events := []
        now := (LogWatch.TickFn)()
        if (this._refreshAt = "" || now - this._refreshAt >= LogWatch.REFRESH_MS) {
            this._refreshAt := now
            LogWatch.Refresh(this.Dir, LogWatch.REFRESH_LOGS, this.Path)
        }
        path := LogWatch.PickLog(this.Dir)
        if (path = "")
            return events
        if (path !== this.Path) {
            ; a log read before (the old client's, newest again for a moment
            ; when it writes its last lines after the new client's log was
            ; made): on from where it was left, its old lines are no news
            ; (live 2026-11-24 13:27:47: three old biomes came again, cards too)
            if (this.Path != "" && this.Offset >= 0)
                this._seen[this.Path] := {offset: this.Offset, skip: this._skipFirst, join: this.CurrentJoin
                    , joinTs: this._joinTs, privJob: this._privJob, dropped: this._dropped
                    , lastReq: this._lastReq, tele: this._tele, pending: this._pending
                    , pendingAt: this._pendingAt, pendingTs: this._pendingTs, pendingJob: this._pendingJob, samePriv: this._samePriv}
            this.Path := path
            this.Offset := -1
            this._ClearJoinState()
            if this._seen.Has(path) {
                s := this._seen.Delete(path)
                this.Offset := s.offset, this._skipFirst := s.skip, this.CurrentJoin := s.join, this._joinTs := s.joinTs
                this._privJob := s.privJob, this._dropped := s.dropped
                this._lastReq := s.lastReq, this._tele := s.tele, this._pending := s.pending
                this._pendingAt := s.pendingAt, this._pendingTs := s.pendingTs, this._pendingJob := s.pendingJob, this._samePriv := s.samePriv
            }
            if (this._seen.Count > 16)
                this._seen.Clear()
        }
        try {
            f := FileOpen(path, "r")
        } catch OSError {
            return events      ; locked/vanished: retry next poll
        }
        try {
            this._ReadNew(f, events)
        } finally {
            f.Close()
        }
        ; a live join whose GameJoinLoadTime line never came: "other" now
        if (!this._backfilling && this._JoinWaitOver() && (kind := this._FlushJoin()) != "")
            events.Push(LogWatch._Ev("join", kind, this._pendingTs, true))
        return events
    }

    ; The Roblox session the player is in: "<log file name>|<ts of its last
    ; join>" ("" before a join is known). The same key after a restart =
    ; no rejoin since (App keeps THE LIMBO across restarts with it, which
    ; is in the same server: no join marks it, live 2026-11-20).
    JoinKey() => (this.Path = "" || this._joinTs = "") ? "" : RegExReplace(this.Path, ".*[\\/]") "|" this._joinTs

    _JoinWaitOver() => this._pending && ((LogWatch.TickFn)() - this._pendingAt >= LogWatch.JOIN_WAIT_MS)

    _ClearJoinState() {
        this.CurrentJoin := "", this._lastReq := "", this._joinTs := "", this._tele := ""
        this._privJob := "", this._dropped := false
        this._pending := false, this._pendingAt := 0, this._pendingTs := "", this._pendingJob := "", this._samePriv := false
    }

    _ReadNew(f, events) {
        try {
            size := f.Length
        } catch OSError {
            return
        }
        backfill := this._backfilling
        if (this.Offset < 0 || this.Offset > size) {
            ; first open on this file, or it was truncated/rewritten
            if (this.Offset > size)
                this._ClearJoinState()
            start := (this.Offset < 0) ? Max(0, size - LogWatch.TAIL_BYTES) : 0
            if (start > 0) {
                ; the join is near the top of a session's log, far above the
                ; tail: find the last one in the part that is skipped
                if (this.Offset < 0 && this._ScanJoins(f, start) && !backfill)
                    events.Push(LogWatch._Ev("join", this.CurrentJoin, this._joinTs, true))
                this.Offset := start - 1   ; read one byte early so a window edge exactly on a line start loses nothing
                this._skipFirst := true
            } else {
                this.Offset := 0
                this._skipFirst := false
            }
        }
        while (this.Offset < size) {
            n := Min(size - this.Offset, LogWatch.MAX_READ)
            buf := Buffer(n)
            try {
                f.Seek(this.Offset, 0)
                got := f.RawRead(buf, n)
            } catch OSError {
                return            ; I/O only: Offset untouched, retry next poll
            }
            last := got
            while (last > 0 && NumGet(buf, last - 1, "UChar") != 10)
                last--
            if (last = 0) {
                if (got < LogWatch.MAX_READ)
                    break             ; incomplete line: wait for the rest
                last := got           ; absurdly long line: consume it
            }
            first := 0
            if this._skipFirst {
                this._skipFirst := false
                while (first < last && NumGet(buf, first, "UChar") != 10)
                    first++
                first++               ; step past the LF itself
                if (first > last)
                    first := last
            }
            text := StrGet(buf.Ptr + first, last - first, "UTF-8")
            this._Process(text, events, backfill)
            this.Offset += last   ; only after the chunk was fully processed
        }
        if backfill {
            this._backfilling := false
            if (this.CurrentBiome != "")
                events.Push(LogWatch._Ev("biome", this.CurrentBiome, this._backfillTs, false))
            if (this.CurrentJoin != "")
                events.Push(LogWatch._Ev("join", this.CurrentJoin, this._joinTs, false))
        }
    }

    ; A line older than one already read is from a session that is over (a log
    ; read for the first time that turned up as newest): no state, no event.
    ; A biome from it would alert and pop potions as if it were live.
    _Stale(ts) => ts != "" && this._lastTs != "" && StrCompare(ts, this._lastTs) < 0

    ; Join lines in bytes [0, upTo) of f, silently, and the last aura state
    ; there (AuraKnown / CurrentAura): the log grows ~100 KB a minute, so
    ; the tail often has no "Equipped" line, and the aura was unknown until
    ; the game wrote a new one (2026-10-27: the obby skipped itself every
    ; minute). -> true when a join was found.
    _ScanJoins(f, upTo) {
        try {
            buf := Buffer(upTo)
            f.Seek(0, 0)
            got := f.RawRead(buf, upTo)
        } catch OSError {
            return false
        }
        found := false
        aura := "", hasAura := false, biome := "", biomeTs := ""
        Loop Parse, StrGet(buf.Ptr, got, "UTF-8"), "`n" {
            line := RTrim(A_LoopField, "`r")
            if (this._JoinLine(line) != "") {
                found := true
                this._joinTs := LogWatch._Ts(line)
            } else if InStr(line, "[BloxstrapRPC]") {
                r := LogWatch.ParseLine(line)
                if (r is Map && r["hasAura"])
                    aura := r["aura"], hasAura := true
                ; the biome too: rich presence lines come only on a change, so
                ; the tail can hold none for many minutes (2026-10-27 review)
                if (r is Map && r["biome"] != "")
                    biome := r["biome"], biomeTs := r["ts"]
            }
        }
        if (this._FlushJoin() != "") {
            found := true
            this._joinTs := this._pendingTs
        }
        if hasAura {
            this.AuraKnown := true
            this.CurrentAura := aura
        }
        if (biome != "" && !this._Stale(biomeTs)) {
            this.CurrentBiome := biome
            this._backfillTs := biomeTs
        }
        return found
    }

    ; A launch request is remembered; a "Joining game" line -> "private" |
    ; "other" (and CurrentJoin set). Anything else -> "".
    ; Roblox 0.745 warm starts (the macro's own rejoin, 2026-10-27) log no
    ; "requestType" line: the only private marker is the GameJoinLoadTime
    ; line right after the join, "referral_page:RequestPrivateGame" (a
    ; teleport has "referral_page:" empty). So a join without a private
    ; request waits for that line; _FlushJoin ends the wait as "other".
    ; Before this every such rejoin read as a ghost server.
    ; A join to the server (job id) of the last private join, after a
    ; Client:Disconnect, is that private server again (live 2026-11-27
    ; 19:08: Roblox's own reconnect, "referral_page:" empty, read as a ghost
    ; server; Start closed a client that was in the private server all along,
    ; and the macro's rejoin joined the very same job). So were the game's
    ; teleports into the same job (05:26 .. 06:46, ticket 1 / 6).
    _JoinLine(line) {
        if InStr(line, "[DFLog::NetworkClient] Client:Disconnect") {
            this._dropped := true
            return ""
        }
        if InStr(line, "doTeleport: joinScriptUrl") {
            this._tele := LogWatch.TeleportKind(line)
            this._tele.at := (LogWatch.TickFn)()
            return ""
        }
        if InStr(line, '"requestType":"') {
            if RegExMatch(line, '"requestType":"(\w+)"', &m)
                this._lastReq := m[1]
            this._tele := ""                ; a new launch: an older teleport ticket is not this join's
            return ""
        }
        if InStr(line, "! Joining game ") {
            job := RegExMatch(line, "! Joining game '([^']+)'", &jm) ? jm[1] : ""
            same := (job != "" && job == this._privJob && this._dropped)
            this._dropped := false
            if (this._lastReq == LogWatch.PRIVATE_REQUEST) {
                this._lastReq := "", this._pending := false, this._tele := ""
                this.CurrentJoin := "private", this._privJob := job
                return "private"
            }
            this._lastReq := ""
            this._pending := true, this._pendingTs := LogWatch._Ts(line), this._pendingAt := (LogWatch.TickFn)()
            this._pendingJob := job, this._samePriv := same
            ; a ticket from a teleport that never joined (> 10 s ago) is not this join's
            if (IsObject(this._tele) && this._tele.HasOwnProp("at") && this._pendingAt - this._tele.at > 10000)
                this._tele := ""
            return ""
        }
        if (this._pending && InStr(line, "[FLog::GameJoinLoadTime]")) {
            this._pending := false
            this.CurrentJoin := (InStr(line, "referral_page:" LogWatch.PRIVATE_REQUEST) || this._PrivateTeleport() || this._samePriv) ? "private" : "other"
            return this._Resolved()
        }
        return ""
    }

    ; the pending join got its kind (CurrentJoin): a private one's server is
    ; remembered (a reconnect to it stays private) -> CurrentJoin
    _Resolved() {
        if (this.CurrentJoin = "private")
            this._privJob := this._pendingJob
        this._tele := "", this._pendingJob := "", this._samePriv := false
        return this.CurrentJoin
    }

    ; The teleport ticket on a doTeleport joinScriptUrl line (URL-encoded
    ; JSON) -> {req, jt} (-1 when missing). No ids are kept.
    static TeleportKind(line) {
        req := RegExMatch(line, 'i)"RequestType"(?:%3a|:)\s*(\d+)', &a) ? Integer(a[1]) : -1
        jt := RegExMatch(line, 'i)"JoinTypeId"(?:%3a|:)\s*(\d+)', &b) ? Integer(b[1]) : -1
        return {req: req, jt: jt}
    }

    ; the pending join came from a teleport into the private server itself
    _PrivateTeleport() => IsObject(this._tele) && this._tele.req = LogWatch.PRIVATE_TELEPORT.req && this._tele.jt = LogWatch.PRIVATE_TELEPORT.jt

    ; A join still waiting for its GameJoinLoadTime line -> "other" (and
    ; CurrentJoin set), else "".
    _FlushJoin() {
        if !this._pending
            return ""
        this._pending := false
        this.CurrentJoin := (this._PrivateTeleport() || this._samePriv) ? "private" : "other"
        return this._Resolved()
    }

    _Process(text, events, backfill) {
        Loop Parse, text, "`n" {
            line := RTrim(A_LoopField, "`r")
            if (line = "")
                continue
            if ((kind := this._JoinLine(line)) != "") {
                if backfill
                    this._joinTs := LogWatch._Ts(line)
                else
                    events.Push(LogWatch._Ev("join", kind, LogWatch._Ts(line), true))
                continue
            }
            if InStr(line, "[BloxstrapRPC]") {
                r := LogWatch.ParseLine(line)
                if (r is Map && !this._Stale(r["ts"])) {
                    if (r["ts"] != "")
                        this._lastTs := r["ts"]
                    if (r["biome"] != "" && r["biome"] !== this.CurrentBiome) {
                        this.CurrentBiome := r["biome"]
                        if backfill
                            this._backfillTs := r["ts"]
                        else
                            events.Push(LogWatch._Ev("biome", r["biome"], r["ts"], true))
                    }
                    if r["hasAura"]
                        this.AuraKnown := true
                    if (r["hasAura"] && r["aura"] !== this.CurrentAura) {
                        this.CurrentAura := r["aura"]
                        if !backfill
                            events.Push(LogWatch._Ev("aura", r["aura"], r["ts"], true))
                    }
                }
            }
            if (!backfill && InStr(line, "[_MAPIEvent]")) {
                r := LogWatch.ParseRoll(line)
                if (r is Map) {
                    ev := LogWatch._Ev("roll", r["name"], r["ts"], true)
                    ev["delayMs"] := r["delayMs"]
                    events.Push(ev)
                }
                continue
            }
            if (!backfill && (InStr(line, "Mari") || InStr(line, "Jester"))) {
                who := LogWatch.ParseMerchant(line)
                if (who != "")
                    this._Merchant(who, LogWatch._Ts(line), events)
            }
        }
        ; the GameJoinLoadTime line is written with the join: one missing by
        ; the end of the chunk is not coming (older logs): a plain join. Live,
        ; it may still be on its way: only after JOIN_WAIT_MS (Poll flushes)
        if ((backfill || this._JoinWaitOver()) && (kind := this._FlushJoin()) != "") {
            if backfill
                this._joinTs := this._pendingTs
            else
                events.Push(LogWatch._Ev("join", kind, this._pendingTs, true))
        }
    }

    _Merchant(who, ts, events) {
        stamp := ""
        if RegExMatch(ts, "^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)", &m)
            stamp := m[1] m[2] m[3] m[4] m[5] m[6]
        if (stamp != "" && this._merchantSeen.Has(who)) {
            if (Abs(DateDiff(stamp, this._merchantSeen[who], "Seconds")) < LogWatch.MERCHANT_DEDUPE_SEC)
                return
        }
        if (stamp != "")
            this._merchantSeen[who] := stamp
        events.Push(LogWatch._Ev("merchant", who, ts, true))
    }

    static _Ev(type, name, ts, live) {
        ev := LogWatchEvent()
        ev["type"] := type
        ev["name"] := name
        ev["ts"] := ts
        ev["live"] := live
        return ev
    }
}

; ---------------------------------------------------------------------------
; RespawnTail: tells a respawn of the player's character from the log (made
; for the Halloween fights, now Input.FastReset's quick respawn: App). The
; game's skill script prints one line per skill when it
; binds them to a new character:
;   ...,Info [FLog::CreatorOutput] Taunt function: 0x1af0... false Enum.KeyCode.T Enum.KeyCode.ButtonL1
; Measured over the fights of loops L22..L26 (2026-11-05): each of the 9
; deaths the macro saw has such lines within 1.5 s, and 12 more came with no
; death seen, among them SNOWY 22:14:56 and the fall in the L26 clip 22:41:59
; (in its black frame). A cast only writes Begin / End lines, a menu Cancel
; lines. The game's own reset (Input.ResetToSpawn) and a new aura print them
; too: Sync after those.
;
;   t := RespawnTail(dir)   dir as LogWatch
;   t.Sync()                from the end of the newest log on (a fight's start)
;   t.Poll()                -> true when a respawn was written since (read
;                           from the file Sync picked; false when none, before
;                           any Sync, or when the file cannot be read)
;   t.Seen                  true once a Poll found such a line: this log has
;                           shown it tells respawns. Sync keeps it; the owner
;                           clears it when another aura goes on (only Eden's
;                           and Equinox's lines are measured, a silent aura
;                           or log must not count as "no respawn")
;   RespawnTail.IsRespawn(text)  -> true when text has such a line
; ---------------------------------------------------------------------------
class RespawnTail {
    static LINE := "\[FLog::CreatorOutput\] [^\r\n]* function: 0x[0-9a-fA-F]+ \w+ Enum\.KeyCode\."
    Dir := ""
    Path := ""
    Offset := -1
    Seen := false
    _f := ""                      ; the log, kept open: Poll runs every tick, and an
                                  ; open + close of it cost 29 ms (live 2026-11-06)

    __New(dir := "") {
        this.Dir := (dir != "") ? RTrim(dir, "\/") : EnvGet("LOCALAPPDATA") "\Roblox\logs"
    }

    __Delete() => this._Close()

    _Close() {
        if IsObject(this._f)
            try this._f.Close()
        this._f := ""
    }

    static IsRespawn(text) => RegExMatch(text, RespawnTail.LINE) > 0

    Sync() {
        this._Close()
        this.Path := LogWatch.PickLog(this.Dir), this.Offset := -1
        if (this.Path != "")
            try this.Offset := FileGetSize(this.Path)
    }

    ; Roblox writes a newer log now (a rejoin, a restart).
    Stale() => this.Path != LogWatch.PickLog(this.Dir)

    Poll() {
        if (this.Offset < 0)
            return false
        try {
            if !IsObject(this._f)
                this._f := FileOpen(this.Path, 0x700)      ; read, all shared
            return this._Read(this._f)
        } catch OSError {
            this._Close()
            return false
        }
    }

    ; the whole lines written after Offset
    _Read(f) {
        size := f.Length
        if (size < this.Offset)
            this.Offset := size
        found := false
        while (this.Offset < size) {
            n := Min(size - this.Offset, LogWatch.MAX_READ)
            buf := Buffer(n)
            f.Seek(this.Offset, 0)
            got := f.RawRead(buf, n)
            last := got
            while (last > 0 && NumGet(buf, last - 1, "UChar") != 10)
                last--
            if (last = 0) {
                if (got < LogWatch.MAX_READ)
                    break                 ; a line still being written
                last := got
            }
            found := RespawnTail.IsRespawn(StrGet(buf.Ptr, last, "UTF-8")) || found
            this.Offset += last
        }
        this.Seen := this.Seen || found
        return found
    }
}
