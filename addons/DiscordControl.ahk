; @moontide-plugin
; id: discord_remote
; name: Discord Control
; version: 1.2.0
; api: 1
; class: DiscordRemotePlugin
; author: Moontide
; description: Control Moontide from your own Discord bot. Switch it on, restart, then press Settings.

#Requires AutoHotkey v2.0
; ---------------------------------------------------------------------------
; DiscordRemote: control the macro from one Discord channel through the
; user's OWN bot. REST polling only (https://discord.com/api/v10), no
; gateway / websocket, and never a blocking request inside Tick().
;
;   r := DiscordRemote(deps)   deps Map (all optional):
;     token      the bot token ("Bot " in front is stripped)
;     channelId  the one channel read and answered (digits)
;     allowedIds csv of Discord user ids (digits) allowed to give commands
;     prefix     command prefix (default "!")
;     pollSec    seconds between polls (default 5, at least 3)
;     handlers   Map cmd -> callable(args, msg) returning the reply: a String,
;                or an object / Map {text, file} (file = a PNG path uploaded
;                with the reply). "" = no reply. msg is {id, authorId, cmd,
;                args}. Only the whitelist (DiscordRemote.Commands) is kept;
;                "help" is built in and lists the commands that have one.
;     log        (text) -> logs; text NEVER holds the token or message text
;     now        () -> ms (default A_TickCount)
;     utcMs      () -> unix time in ms (default the PC's UTC clock; only used
;                when the first read lists no message, see _Learn)
;     http       () -> a WinHttp.WinHttpRequest.5.1-like object (test seam;
;                default: the real COM object, 5/5/8/8 s timeouts)
;   r.Enabled    true when token, channelId and one allowed id are set (and
;                look valid).
;   r.Tick()     call every ~250 ms (app timer). Non-blocking: finishes the
;                request in flight (WaitForResponse(0)), else sends the next
;                queued reply, else starts a poll once pollSec has passed.
;                ONE request in flight at a time; one is dropped after 8 s.
;   r.Test()     BLOCKING (dashboard button only): GET /users/@me, the channel
;                and one message -> {ok, msg}, e.g. "Connected as MyBot, can
;                read #macro". A good test also clears a stop (see Reset).
;   r.Reset()    clears a stop after 401/403/404 and learns the newest
;                message again (old commands are never run).
;   r.State      "off" | "starting" | "listening" | "retrying" | "stopped"
;   r.LastError  the last problem logged ("" when fine), token-free
;   DiscordRemote.Parse(content, prefix) -> {cmd (lower case), args} or "".
;
; Polling: the first poll only learns the newest message id (GET ?limit=1).
; Then GET /channels/{id}/messages?after={lastId}&limit=10, handled oldest
; first; a full page polls again at once. Each command is answered with POST
; /channels/{id}/messages {content, message_reference, allowed_mentions none};
; a file reply is multipart/form-data (payload_json + files[0]), the same
; shape lib\Webhook.ahk uses for screenshots.
;
; Ignored silently: bots and webhooks (our own replies too), messages without
; the prefix, users not in allowedIds (logged ONCE per user id, never the
; text). Unknown commands get "Unknown command. Try !help".
;
; Errors: HTTP 429 waits Discord's retry_after; 401 (token rejected) and 403
; (no access) stop the remote until Reset/Test; 404 on the channel stops it
; too. Network errors, timeouts and 5xx back off 5, 10, 20, 40, 60, 60... s.
; An allowed user's message arriving with empty content means the bot has no
; Message Content intent: a hint is logged once.
;
; Security: the token is only ever put in the Authorization header. Every
; logged / returned text goes through Scrub(), which removes the token and
; anything shaped like one. Message contents are never logged.
;
; How to set up the bot (one time):
;   1. https://discord.com/developers/applications -> New Application, name
;      it (the name is what replies show).
;   2. Bot page -> Reset Token -> copy the token into the macro. It is a
;      password for the bot: never share it.
;   3. Same page, Privileged Gateway Intents: turn ON "Message Content
;      Intent" and save (without it the bot sees every message as empty).
;   4. OAuth2 -> URL Generator: scope "bot"; permissions View Channels (Read
;      Messages), Send Messages, Attach Files, Read Message History. Open the
;      generated link and add the bot to your server.
;   5. Discord Settings -> Advanced -> Developer Mode ON. Right click the
;      channel -> Copy Channel ID; right click your own name -> Copy User ID.
;      Put both in the macro, then press Test.
; ---------------------------------------------------------------------------

class DiscordRemote {
    static Api := "https://discord.com/api/v10"
    ; 403 on the channel while polling: tried again this often instead of
    ; stopping for good, so inviting the bot / fixing its permissions works
    ; without a restart (the user, 2026-11-15: set up "correctly", still dead)
    static ForbiddenRetryMs := 120000
    ; View Channel + Send Messages + Attach Files + Read Message History
    static InvitePerms := 101376
    static InviteUrl(appId) => "https://discord.com/oauth2/authorize?client_id=" appId "&scope=bot&permissions=" DiscordRemote.InvitePerms
    static UserAgent := "DiscordBot (MoontideMacro, 1.0)"
    static Commands := ["help", "status", "stats", "start", "stop", "pause", "resume", "screenshot", "log"]
    static Describe := Map("help", "this list", "status", "what the macro is doing", "stats", "today's stats (stats all: all time)"
        , "start", "start the macro", "stop", "stop the macro", "pause", "pause the macro"
        , "resume", "resume after a pause", "screenshot", "a picture of the game", "log", "the last log lines")
    static TimeoutMs := 8000
    static PageSize := 10
    static LearnSlackMs := 60000
    static DiscordEpochMs := 1420070400000
    static MaxFileBytes := 8 * 1024 * 1024
    static MaxRateLimited := 5

    __New(deps := "") {
        d := (deps is Map) ? deps : Map()
        g := (k, def) => d.Has(k) ? d[k] : def
        tok := Trim(String(g("token", "")))
        if (SubStr(tok, 1, 4) = "Bot ")
            tok := Trim(SubStr(tok, 5))
        this.token := tok
        this.channelId := Trim(String(g("channelId", "")))
        this.allowed := Map()
        for part in StrSplit(String(g("allowedIds", "")), [",", ";", " ", "`t", "`n", "`r"]) {
            id := Trim(part)
            if RegExMatch(id, "^\d{5,25}$")
                this.allowed[id] := true
        }
        p := Trim(String(g("prefix", "!")))
        this.prefix := (p = "") ? "!" : p
        try
            ps := Integer(g("pollSec", 5))
        catch
            ps := 5
        this.pollSec := Max(3, ps)
        this._logFn := g("log", "")
        this._clock := g("now", "")
        this._utcFn := g("utcMs", "")
        this._httpFn := g("http", "")
        this.handlers := Map()
        h := g("handlers", "")
        if (h is Map) {
            for k, fn in h {
                k := StrLower(Trim(String(k)))
                if (k != "help" && DiscordRemote._IsCommand(k) && HasMethod(fn, "Call"))
                    this.handlers[k] := fn
            }
        }
        this.LastError := ""
        this._queue := []           ; replies {text, file, refId, attempts, limited}
        this._inflight := ""        ; {kind: learn|poll|reply, req, started, item}
        this._unknownLogged := Map()
        this._emptyHint := false
        this._forbidLogged := false   ; the 403 hint was told (until the channel reads again)
        this._listeningLogged := false
        this.Reset()
    }

    Enabled => (DiscordRemote._ValidToken(this.token) && RegExMatch(this.channelId, "^\d{5,25}$")
        && this.allowed.Count > 0) ? true : false

    State {
        get {
            if !this.Enabled
                return "off"
            if this._halted
                return "stopped"
            if (this._backoff > 0)
                return "retrying"
            return this._learned ? "listening" : "starting"
        }
    }

    Reset() {
        this._halted := false
        this._forbidLogged := false
        this._learned := false
        this._lastId := ""
        this._floorId := ""         ; set by an empty learn: older ids are never run
        this._nextPollAt := 0
        this._holdUntil := 0
        this._backoff := 0
        this._netLogged := false
    }

    ; ---- parsing -----------------------------------------------------------

    static Parse(content, prefix := "!") {
        prefix := String(prefix) = "" ? "!" : String(prefix)
        s := LTrim(String(content), " `t`r`n")
        if (StrLen(s) <= StrLen(prefix) || SubStr(s, 1, StrLen(prefix)) != prefix)
            return ""
        if !RegExMatch(SubStr(s, StrLen(prefix) + 1), "s)^([A-Za-z][A-Za-z0-9_]{0,31})(?:\s+(.*))?$", &m)
            return ""
        return {cmd: StrLower(m[1]), args: Trim(m[2], " `t`r`n")}
    }

    ; ---- the timer ---------------------------------------------------------

    Close() {
        this._halted := true
        request := this._inflight
        this._inflight := ""
        if IsObject(request)
            try request.req.Abort()
    }

    Tick() {
        if (!this.Enabled || this._halted)
            return
        now := this._Now()
        if IsObject(this._inflight) {
            this._Finish(this._inflight, now)
            if IsObject(this._inflight)
                return
        }
        if (this._halted || now < this._holdUntil)
            return
        if (this._queue.Length > 0) {
            this._SendReply(this._queue.RemoveAt(1))
            return
        }
        if (now >= this._nextPollAt) {
            this._nextPollAt := now + this.pollSec * 1000
            path := "/channels/" this.channelId "/messages?"
            if this._learned
                this._Start("poll", "GET", path "after=" this._lastId "&limit=" DiscordRemote.PageSize)
            else
                this._Start("learn", "GET", path "limit=1")
        }
    }

    _Start(kind, method, path, body := "", ctype := "", item := "") {
        try {
            req := this._NewRequest()
            req.Open(method, DiscordRemote.Api path, true)
            req.SetRequestHeader("Authorization", "Bot " this.token)
            req.SetRequestHeader("User-Agent", DiscordRemote.UserAgent)
            if (ctype != "")
                req.SetRequestHeader("Content-Type", ctype)
            if IsObject(body)
                req.Send(body)
            else
                req.Send()
            this._inflight := {kind: kind, req: req, started: this._Now(), item: item}
        } catch Any as e {
            this._inflight := ""
            this._NetFail({kind: kind, item: item}, e is Error ? e.Message : "error")
        }
    }

    _Finish(rec, now) {
        try {
            if !rec.req.WaitForResponse(0) {
                if (now - rec.started > DiscordRemote.TimeoutMs) {
                    try rec.req.Abort()
                    rec.req := ""
                    this._inflight := ""
                    this._NetFail(rec, "timed out")
                }
                return
            }
            status := Integer(rec.req.Status)
            body := ""
            try body := String(rec.req.ResponseText)
            wait := (status = 429) ? DiscordRemote._RetryAfterMs(body, rec.req) : 0
        } catch Any as e {
            rec.req := ""
            this._inflight := ""
            this._NetFail(rec, e is Error ? e.Message : "error")
            return
        }
        rec.req := ""
        this._inflight := ""
        if (status >= 200 && status < 300) {
            this._Ok()
            if (rec.kind = "reply")
                return
            try
                msgs := Json.Parse(body)
            catch
                msgs := ""
            if !(msgs is Array) {
                this._NetFail(rec, "unexpected reply from Discord")
                return
            }
            if (rec.kind = "learn")
                this._Learn(msgs)
            else
                this._Handle(msgs)
            return
        }
        if (status = 429) {
            this._holdUntil := now + wait
            this._Log("Remote: Discord rate limit, waiting " Round(wait / 1000, 1) " s")
            if (rec.kind = "reply") {
                rec.item.limited++
                if (rec.item.limited <= DiscordRemote.MaxRateLimited)
                    this._queue.InsertAt(1, rec.item)
                else
                    this._Log("Remote: gave up on a reply (rate limited " DiscordRemote.MaxRateLimited " times)")
            }
            return
        }
        if (status = 401)
            return this._Halt("Remote: bot token rejected - copy the token again from the Bot page. Remote control stopped.")
        if (status = 403) {
            if (rec.kind = "reply")
                return this._Halt("Remote: the bot cannot send messages in that channel - give it Send Messages and Attach Files. Remote control stopped.")
            ; not stopped for good: inviting the bot or fixing its permissions
            ; must work without a restart; told once until it can read again
            this._holdUntil := now + DiscordRemote.ForbiddenRetryMs
            if !this._forbidLogged {
                this._forbidLogged := true
                this._Problem("Remote: the bot cannot see that channel (Discord: Missing Access). Press Test connection in Plugins > Discord Control > Settings to see why (usually: the bot was never invited to your server). Trying again every 2 min.")
            }
            return
        }
        if (status = 404 && rec.kind != "reply")
            return this._Halt("Remote: channel not found - check the channel id. Remote control stopped.")
        if (status >= 500 || status = 0) {
            this._NetFail(rec, "HTTP " status)
            return
        }
        if (rec.kind = "reply")
            this._Log("Remote: Discord refused a reply (HTTP " status ")")
        else
            this._NetFail(rec, "HTTP " status)
    }

    _Ok() {
        if this._netLogged
            this._Log("Remote: connected to Discord again")
        if this._forbidLogged
            this._Log("Remote: the bot can see the channel now")
        this._forbidLogged := false
        this._backoff := 0
        this._netLogged := false
        if (this.LastError != "" && !this._halted)
            this.LastError := ""
    }

    ; Network error / timeout / 5xx: back off 5, 10, 20 ... 60 s. A reply is
    ; tried up to 3 times.
    _NetFail(rec, why) {
        this._backoff := this._backoff ? Min(60, this._backoff * 2) : 5
        this._holdUntil := this._Now() + this._backoff * 1000
        if !this._netLogged {
            this._Problem("Remote: cannot reach Discord (" why "), retrying in " this._backoff " s")
            this._netLogged := true
        }
        if (rec.kind = "reply" && IsObject(rec.item)) {
            rec.item.attempts++
            if (rec.item.attempts < 3)
                this._queue.InsertAt(1, rec.item)
            else
                this._Log("Remote: gave up on a reply after 3 tries")
        }
    }

    _Halt(text) {
        this._halted := true
        this._Problem(text)
    }

    ; ---- messages ----------------------------------------------------------

    _Learn(msgs) {
        newest := ""
        for m in msgs {
            id := DiscordRemote._Get(m, "id")
            if (RegExMatch(id, "^\d{1,25}$") && (newest = "" || DiscordRemote.IdLess(newest, id)))
                newest := id
        }
        this._lastId := newest != "" ? newest : "0"
        ; bug hunt 2026-11-27: Discord answers 200 [] (not 403) when the bot
        ; lacks Read Message History, so "0" was learnt for a channel full of
        ; messages too; once the permission came, after=0 listed the OLDEST
        ; ones and every old !start / !stop ran. Ids from before now (minus
        ; LearnSlackMs for a PC clock that runs ahead) are never run (_Handle).
        this._floorId := newest != "" ? "" : DiscordRemote.SnowflakeAt(this._UtcMs() - DiscordRemote.LearnSlackMs)
        this._learned := true
        if !this._listeningLogged {
            this._Log("Remote: listening for commands (prefix " this.prefix ")")
            this._listeningLogged := true
        }
    }

    _Handle(msgs) {
        ; still nothing readable: the floor moves on to now, so a command
        ; typed while the bot could not read the channel never runs late
        ; (bug hunt 2026-11-27 review)
        if (this._floorId != "" && IsObject(msgs) && msgs.Length = 0)
            this._floorId := DiscordRemote.SnowflakeAt(this._UtcMs() - DiscordRemote.LearnSlackMs)
        list := []
        for m in msgs {
            if !(m is Map)
                continue
            id := DiscordRemote._Get(m, "id")
            if !RegExMatch(id, "^\d{1,25}$")
                continue
            ; insertion sort, oldest first
            i := list.Length
            while (i >= 1 && DiscordRemote.IdLess(id, DiscordRemote._Get(list[i], "id")))
                i--
            list.InsertAt(i + 1, m)
        }
        for m in list {
            if this._halted
                return
            id := DiscordRemote._Get(m, "id")
            if !DiscordRemote.IdLess(this._lastId, id)
                continue
            if (this._floorId != "") {
                if !DiscordRemote.IdLess(this._floorId, id) {
                    ; older than the empty first read: history the bot could
                    ; not read then. Nothing of it runs; the newest is learnt.
                    this._floorId := ""
                    this._learned := false
                    this._nextPollAt := 0
                    this._Log("Remote: the bot can read the channel now; older messages skipped")
                    return
                }
                this._floorId := ""
            }
            this._lastId := id
            this._OnMessage(m)
        }
        if (msgs.Length >= DiscordRemote.PageSize)
            this._nextPollAt := 0               ; more waiting: poll again at once
    }

    _OnMessage(m) {
        author := m.Has("author") ? m["author"] : ""
        if !(author is Map)
            return
        if (DiscordRemote._Get(author, "bot") = "1" || DiscordRemote._Get(m, "webhook_id") != "")
            return
        uid := DiscordRemote._Get(author, "id")
        if !this.allowed.Has(uid) {
            if (!this._unknownLogged.Has(uid) && this._unknownLogged.Count < 100) {
                this._unknownLogged[uid] := true
                this._Log("Remote: ignored a message from a user who is not allowed (id " RegExReplace(uid, "\D") ")")
            }
            return
        }
        typ := DiscordRemote._Get(m, "type")
        if !(typ = "" || typ = "0" || typ = "19")
            return
        content := m.Has("content") ? String(m["content"]) : ""
        if (content = "") {
            if (!this._emptyHint && DiscordRemote._Empty(m, "attachments") && DiscordRemote._Empty(m, "embeds")
                && DiscordRemote._Empty(m, "sticker_items") && !m.Has("message_snapshots") && !m.Has("poll")) {
                this._emptyHint := true
                this._Problem("Remote: an allowed user sent a message but Discord gave the bot no text. Turn on the MESSAGE CONTENT INTENT in the Discord developer portal (Bot page).")
            }
            return
        }
        p := DiscordRemote.Parse(content, this.prefix)
        if !IsObject(p)
            return
        if (p.cmd = "help") {
            this._AddReply(this._HelpText(), "", DiscordRemote._Get(m, "id"))
            return
        }
        if !this.handlers.Has(p.cmd) {
            this._AddReply("Unknown command. Try " this.prefix "help", "", DiscordRemote._Get(m, "id"))
            return
        }
        this._Log("Remote: " this.prefix p.cmd " from user " uid)
        info := {id: DiscordRemote._Get(m, "id"), authorId: uid, cmd: p.cmd, args: p.args}
        try {
            r := this.handlers[p.cmd].Call(p.args, info)
        } catch Any as e {
            this._Log("Remote: " this.prefix p.cmd " failed: " (e is Error ? e.Message : "error"))
            r := "That command failed."
        }
        rep := DiscordRemote._ReplyOf(r)
        this._AddReply(rep.text, rep.file, info.id)
    }

    _HelpText() {
        lines := ["Commands:"]
        for c in DiscordRemote.Commands {
            if (c = "help" || this.handlers.Has(c))
                lines.Push("``" this.prefix c "`` - " DiscordRemote.Describe[c])
        }
        out := ""
        for l in lines
            out .= (out = "" ? "" : "`n") l
        return out
    }

    _AddReply(text, file, refId) {
        text := this.Scrub(text)
        if (text = "" && file = "")
            return
        if (StrLen(text) > 2000)
            text := SubStr(text, 1, 1990) " [...]"
        this._queue.Push({text: text, file: file, refId: refId, attempts: 0, limited: 0})
    }

    _SendReply(item) {
        payload := Map("content", item.text, "allowed_mentions", Map("parse", []))
        if RegExMatch(item.refId, "^\d{1,25}$")
            payload["message_reference"] := Map("message_id", item.refId, "fail_if_not_exists", Json.Raw("false"))
        fileBuf := ""
        if (item.file != "") {
            try {
                fileBuf := FileRead(item.file, "RAW")
                if (fileBuf.Size > DiscordRemote.MaxFileBytes || fileBuf.Size = 0)
                    throw Error("size")
            } catch {
                fileBuf := ""
                item.file := ""
                payload["content"] := item.text := Trim(item.text "`n(the picture could not be attached)", "`n")
            }
        }
        jsonText := Json.Stringify(payload, 0)
        if IsObject(fileBuf) {
            SplitPath(item.file, &name)
            name := RegExReplace(name, '[^\w.\-]', "_")
            boundary := "----MoontideBoundary" A_TickCount Random(100000, 999999)
            body := DiscordRemote.BuildMultipart(jsonText, name, fileBuf, boundary)
            ctype := "multipart/form-data; boundary=" boundary
        } else {
            body := Buffer(StrPut(jsonText, "UTF-8") - 1)
            StrPut(jsonText, body, body.Size, "UTF-8")
            ctype := "application/json; charset=utf-8"
        }
        this._Start("reply", "POST", "/channels/" this.channelId "/messages", DiscordRemote._ToSafeArray(body), ctype, item)
    }

    ; ---- the blocking check (dashboard button) ------------------------------

    Test() {
        if (this.token = "" || this.channelId = "")
            return {ok: false, msg: "Fill in the bot token and the channel id first."}
        if !DiscordRemote._ValidToken(this.token)
            return {ok: false, msg: "That does not look like a bot token - copy it again from the Bot page."}
        if !RegExMatch(this.channelId, "^\d{5,25}$")
            return {ok: false, msg: "The channel id must be digits only (Developer Mode -> right click the channel -> Copy Channel ID)."}
        try {
            r := this._Sync("/users/@me")
            if (r.status = 401)
                return {ok: false, msg: "Bot token rejected - copy it again from the Bot page (Reset Token)."}
            if (r.status != 200)
                return {ok: false, msg: "Discord answered HTTP " r.status " for the bot account."}
            me := Json.Parse(r.body)
            who := DiscordRemote._Get(me, "username")
            disc := DiscordRemote._Get(me, "discriminator")
            if (disc != "" && disc != "0")
                who .= "#" disc
            who := this.Scrub(who)
            appId := RegExReplace(DiscordRemote._Get(me, "id"), "\D")
            r := this._Sync("/channels/" this.channelId)
            if (r.status = 403) {
                ; in no server at all = never invited (or kicked): the usual case
                g := this._Sync("/users/@me/guilds")
                if (g.status = 200 && (gl := Json.Parse(g.body)) is Array && gl.Length = 0)
                    return {ok: false, msg: "Connected as " who ", but the bot is not in any server yet. Invite it with this link, pick your server, then press Test again: "
                        . DiscordRemote.InviteUrl(appId)}
                return {ok: false, msg: "Connected as " who ", but the bot cannot see that channel - give it View Channel there (channel settings > Permissions), or check the channel id."}
            }
            if (r.status = 404)
                return {ok: false, msg: "Connected as " who ", but that channel was not found - check the channel id."}
            if (r.status != 200)
                return {ok: false, msg: "Connected as " who ", but Discord answered HTTP " r.status " for the channel."}
            chan := Json.Parse(r.body)
            ch := this.Scrub(DiscordRemote._Get(chan, "name"))
            r := this._Sync("/channels/" this.channelId "/messages?limit=1")
            if (r.status = 403)
                return {ok: false, msg: "Connected as " who " and sees #" ch ", but cannot read it - give it Read Message History."}
            if (r.status != 200)
                return {ok: false, msg: "Connected as " who ", but reading #" ch " gave HTTP " r.status "."}
            ; bug hunt 2026-11-27: without Read Message History Discord lists
            ; no message (200 []), not a 403: a channel that has a last message
            ; but lists none hides its history from the bot
            lst := ""
            try lst := Json.Parse(r.body)
            if (lst is Array && lst.Length = 0 && RegExMatch(DiscordRemote._Get(chan, "last_message_id"), "^\d{1,25}$"))
                return {ok: false, msg: "Connected as " who " and sees #" ch ", but Discord shows the bot no messages there - give it Read Message History."}
        } catch Any as e {
            return {ok: false, msg: "Could not reach Discord: " this.Scrub(e is Error ? e.Message : "error")}
        }
        msg := "Connected as " who ", can read #" ch
        ; the Message Content intent: off = every command arrives empty
        try {
            a := this._Sync("/oauth2/applications/@me")
            if (a.status = 200) {
                flags := Integer("0" RegExReplace(DiscordRemote._Get(Json.Parse(a.body), "flags"), "\D"))
                if !(flags & 0xC0000)              ; GATEWAY_MESSAGE_CONTENT (1<<18) or its LIMITED twin (1<<19)
                    msg .= ". Turn on MESSAGE CONTENT INTENT on the bot's Bot page (developer portal), or your commands arrive empty"
            }
        }
        if (this.allowed.Count = 0)
            msg .= ". Add your Discord user id to the allowed users."
        if this._halted
            this.Reset()
        return {ok: true, msg: msg}
    }

    _Sync(path) {
        req := this._NewRequest()
        req.Open("GET", DiscordRemote.Api path, false)
        req.SetRequestHeader("Authorization", "Bot " this.token)
        req.SetRequestHeader("User-Agent", DiscordRemote.UserAgent)
        req.Send()
        return {status: Integer(req.Status), body: String(req.ResponseText)}
    }

    ; ---- helpers -----------------------------------------------------------

    ; Removes the token and anything shaped like a bot token or an
    ; Authorization value from text.
    Scrub(text) {
        text := String(text)
        if (StrLen(this.token) >= 8)
            text := StrReplace(text, this.token, "[token]")
        text := RegExReplace(text, "i)\bBot\s+[\w-]{20,}\.[\w.-]+", "Bot [token]")
        return RegExReplace(text, "[\w-]{20,}\.[\w-]{4,}\.[\w-]{20,}", "[token]")
    }

    _Log(text) {
        if HasMethod(this._logFn, "Call")
            try this._logFn.Call(this.Scrub(text))
    }

    ; A problem the dashboard can show (LastError) and the log gets.
    _Problem(text) {
        this.LastError := this.Scrub(text)
        this._Log(text)
    }

    _Now() => HasMethod(this._clock, "Call") ? this._clock.Call() : A_TickCount

    _UtcMs() => HasMethod(this._utcFn, "Call") ? this._utcFn.Call() : DateDiff(A_NowUTC, "19700101000000", "Seconds") * 1000

    ; unix ms -> the smallest Discord snowflake id of that moment (a string)
    static SnowflakeAt(ms) => String(Max(0, Integer(ms) - DiscordRemote.DiscordEpochMs) << 22)

    _NewRequest() {
        if HasMethod(this._httpFn, "Call")
            return this._httpFn.Call()
        req := ComObject("WinHttp.WinHttpRequest.5.1")
        req.SetTimeouts(5000, 5000, 8000, 8000)    ; resolve, connect, send, receive (ms)
        return req
    }

    ; Snowflake ids as strings: a < b ?
    static IdLess(a, b) {
        a := String(a), b := String(b)
        if (StrLen(a) != StrLen(b))
            return StrLen(a) < StrLen(b)
        return StrCompare(a, b, true) < 0
    }

    static _ValidToken(t) => (StrLen(t) >= 20 && StrLen(t) <= 200 && RegExMatch(t, "^[\w.\-]+$")) ? true : false

    static _IsCommand(c) {
        for x in DiscordRemote.Commands
            if (x = c)
                return true
        return false
    }

    static _Get(m, key) {
        if !(m is Map) || !m.Has(key)
            return ""
        v := m[key]
        return IsObject(v) ? "" : String(v)
    }

    static _Empty(m, key) => !m.Has(key) || !(m[key] is Array) || m[key].Length = 0

    ; handler result -> {text, file}
    static _ReplyOf(r) {
        if (r is Map)
            return {text: r.Has("text") ? String(r["text"]) : "", file: r.Has("file") ? String(r["file"]) : ""}
        if IsObject(r)
            return {text: r.HasProp("text") ? String(r.text) : "", file: r.HasProp("file") ? String(r.file) : ""}
        return {text: String(r), file: ""}
    }

    ; Discord's 429 wait: "retry_after" (seconds) in the body, else the
    ; Retry-After header -> ms, 250..60000 (default 2000).
    static _RetryAfterMs(body, req) {
        secs := ""
        if RegExMatch(body, '"retry_after"\s*:\s*(\d+(?:\.\d+)?)', &m)
            secs := m[1]
        if (secs = "") {
            try {
                h := Trim(String(req.GetResponseHeader("Retry-After")))
                if RegExMatch(h, "^\d+(?:\.\d+)?$")
                    secs := h
            }
        }
        if (secs = "")
            return 2000
        return Max(250, Min(60000, Ceil(Float(secs) * 1000)))
    }

    ; multipart/form-data: payload_json + files[0] (a PNG) -> Buffer.
    static BuildMultipart(jsonText, fileName, fileBuf, boundary) {
        crlf := "`r`n"
        name := RegExReplace(fileName, '["\r\n\\]', "_")
        head := "--" boundary crlf
            . 'Content-Disposition: form-data; name="payload_json"' crlf
            . "Content-Type: application/json" crlf crlf
            . jsonText crlf
            . "--" boundary crlf
            . 'Content-Disposition: form-data; name="files[0]"; filename="' name '"' crlf
            . "Content-Type: image/png" crlf crlf
        tail := crlf "--" boundary "--" crlf
        hn := StrPut(head, "UTF-8") - 1
        tn := StrPut(tail, "UTF-8") - 1
        body := Buffer(hn + fileBuf.Size + tn)
        StrPut(head, body.Ptr, hn, "UTF-8")
        if (fileBuf.Size > 0)
            DllCall("RtlMoveMemory", "Ptr", body.Ptr + hn, "Ptr", fileBuf.Ptr, "UPtr", fileBuf.Size)
        StrPut(tail, body.Ptr + hn + fileBuf.Size, tn, "UTF-8")
        return body
    }

    ; Buffer -> VT_UI1 SAFEARRAY (WinHttp's binary body type).
    static _ToSafeArray(buf) {
        arr := ComObjArray(0x11, buf.Size)
        if (buf.Size > 0) {
            pv := NumGet(ComObjValue(arr), 8 + A_PtrSize, "Ptr")   ; SAFEARRAY.pvData
            DllCall("RtlMoveMemory", "Ptr", pv, "Ptr", buf.Ptr, "UPtr", buf.Size)
        }
        return arr
    }
}

class DiscordRemotePlugin extends MoontidePlugin {
    _client := ""
    _needsSetup := true

    OnTick() {
        if this._needsSetup {
            this._needsSetup := false
            settings := this._Settings()
            if (IsObject(settings) && settings["enabled"]) {
                client := this._NewClient(settings)
                if client.Enabled {
                    this._client := client
                    this.api.Log("Listening for commands in your Discord channel")
                } else
                    this.api.Log("Set the bot token, channel ID and at least one user ID in Plugins > Discord Control > Settings")
            }
        }
        if IsObject(this._client)
            this._client.Tick()
    }

    OnOff() => this.ReloadSettings()

    ReloadSettings() {
        client := this._client
        this._client := ""
        this._needsSetup := true
        if IsObject(client)
            client.Close()
    }

    ; [Plugin.discord_remote] in settings.ini (Config moves an older [Remote] there)
    _Settings() {
        a := this.api
        s := Map("enabled", a.Get("enabled", 0), "token", a.Get("token", "")
            , "channelId", Trim(a.Get("channel", "")), "allowedIds", a.Get("users", "")
            , "prefix", a.Get("prefix", "!"), "pollSec", a.Get("pollSec", 5))
        try a.Secret(s["token"])                 ; kept out of the log, its view and the support zip
        return s
    }

    TestConnection() {
        settings := this._Settings()
        if !IsObject(settings)
            return "Discord Control settings are unavailable."
        client := this._NewClient(settings)
        if !client.Enabled
            return "Save the bot token, channel ID and a user ID first."
        result := client.Test()
        if (result.ok && IsObject(this._client))
            this.ReloadSettings()
        return result.msg
    }

    BuildPage(dash, page, hooks) {
        this._dash := dash
        g := dash._gui
        dirty := (*) => dash._MarkDirty(page)
        dash._Panel(204, 152, 396, 464, "Discord bot", "Only the user IDs you list can send commands.")
        this._enabled := Theme.Check(g, 220, 186, "Allow commands from Discord", 0, dirty, "pill")
        Theme.Label(g, "x220 y228 w160 h20", "Bot token")
        this._token := Theme.Edit(g, 380, 224, 136, 28, "", "Password")
        this._token.OnEvent("Change", dirty)
        Theme.Button(g, "x524 y224 w60 h28", "Clear", (*) => this._ClearToken(page), "quiet")
        this._mask := Theme.Label(g, "x380 y254 w204 h18", "", "small")
        this._channel := this._Edit(g, 280, "Channel id", dirty)
        this._users := this._Edit(g, 318, "Allowed user ids", dirty)
        this._prefix := this._Edit(g, 356, "Command prefix", dirty)
        Theme.Button(g, "x220 y402 w170 h30", "Test connection", (*) => this._TestFromPage())
        this._status := Theme.Label(g, "x220 y442 w364 h56", "", "muted")
        Theme.Label(g, "x220 y516 w364 h80", "Several user ids: separate them with commas.", "muted")
        dash._Panel(616, 152, 396, 464, "Set it up")
        Theme.Label(g, "x632 y184 w364 h300", "1. discord.com/developers: New Application, then Bot: Reset Token and paste it here.`n`n"
            . "2. On the same Bot page turn on MESSAGE CONTENT INTENT.`n`n"
            . "3. OAuth2 > URL Generator: tick bot, then View Channels, Send Messages, Attach Files and Read Message History. Open the link and add the bot to your server.`n`n"
            . "4. Discord Settings > Advanced: Developer Mode on. Right-click your channel: Copy Channel ID. Right-click yourself: Copy User ID.", "body", Theme.CardBg)
        Theme.Label(g, "x632 y500 w364 h16", "COMMANDS", "caps", Theme.CardBg)
        Theme.Label(g, "x632 y520 w364 h80", "!status   !stats   !screenshot   !log`n!start   !stop   !pause   !resume   !help", "body", Theme.CardBg)
        hooks.load := ObjBindMethod(this, "_LoadPage")
        hooks.save := ObjBindMethod(this, "_SavePage")
        hooks.validate := ObjBindMethod(this, "_CheckPage")
    }

    _Edit(gui, y, label, dirty) {
        Theme.Label(gui, "x220 y" y + 4 " w160 h20", label)
        field := Theme.Edit(gui, 380, y, 204)
        field.OnEvent("Change", dirty)
        return field
    }

    _LoadPage() {
        settings := this._Settings()
        this._enabled.Value := settings["enabled"] ? 1 : 0
        this._channel.Value := settings["channelId"]
        this._users.Value := settings["allowedIds"]
        this._prefix.Value := settings["prefix"]
        this._ShowSavedToken(settings["token"])
        Theme.SetText(this._status, "")
    }

    _ShowSavedToken(token) {
        this._wipeToken := false
        this._token.Value := ""
        Theme.SetText(this._mask, token = "" ? I18n.T("(not set)") : UiLogic.MaskSecret(token))
    }

    _ClearToken(page) {
        this._wipeToken := true
        this._token.Value := ""
        Theme.SetText(this._mask, I18n.T("(clear on Save)"))
        this._dash._MarkDirty(page)
    }

    _EditedToken() => this._wipeToken ? "" : UiLogic.NewSecret(this._Settings()["token"], this._token.Value)

    _SavePage() {
        a := this.api
        token := this._EditedToken()
        a.Set("token", token)
        a.Set("enabled", this._enabled.Value)
        a.Set("channel", Trim(this._channel.Value))
        a.Set("users", Trim(this._users.Value))
        a.Set("prefix", Trim(this._prefix.Value))
        try a.Secret(token)
        this._ShowSavedToken(token)
        this.ReloadSettings()
    }

    _TestFromPage() {
        Theme.SetText(this._status, I18n.T("Testing..."))
        notice := this.api.IsOn() ? this.TestConnection() : "Enable Discord Control in Plugins first."
        Theme.SetText(this._status, UiLogic.Scrub(notice, this._dash._Secrets()))
    }

    _CheckPage() {
        ch := Trim(this._channel.Value)
        users := Trim(this._users.Value)
        if (ch != "" && !RegExMatch(ch, "^\d{15,21}$"))
            return "remote: the channel id is a long number (right-click the channel, Copy Channel ID)"
        hasUser := false
        for u in StrSplit(users, ",", " `t") {
            if (u = "")
                continue
            if !RegExMatch(u, "^\d{15,21}$")
                return "remote: user ids are long numbers separated by commas"
            hasUser := true
        }
        pre := Trim(this._prefix.Value)
        if (StrLen(pre) < 1 || StrLen(pre) > 3 || InStr(pre, " "))
            return "remote: the prefix is 1 to 3 characters, like !"
        if this._enabled.Value {
            tok := this._EditedToken()
            if (tok = "" || ch = "" || !hasUser)
                return "remote: needs the bot token, the channel id and at least one user id"
        }
        return ""
    }

    _NewClient(settings) {
        settings["handlers"] := DiscordMacroCommands(this.api).Handlers()
        settings["log"] := (message) => this.api.Log(message)
        return DiscordRemote(settings)
    }
}

; The commands, through the plugin API only (PluginApi.Status / Start / ...,
; Moontide v2.2.0 and newer; an older macro answers "update").
class DiscordMacroCommands {
    __New(api) {
        this.api := api
    }
    _Has(name) => HasMethod(this.api, name)
    static Old := "This needs Moontide Macro v2.2.0 or newer: update the macro."
    Handlers() {
        return Map(
            "status", (args, msg) => this._Status(),
            "stats", (args, msg) => this._Stats(args),
            "start", (args, msg) => this._Start(),
            "stop", (args, msg) => !this._Has("Stop") ? DiscordMacroCommands.Old : this.api.Stop("Discord") ? "Stopped." : "It was not running.",
            "pause", (args, msg) => !this._Has("Pause") ? DiscordMacroCommands.Old : this.api.Pause() ? "Paused." : "It is not running.",
            "resume", (args, msg) => this._Resume(),
            "screenshot", (args, msg) => this._Shot(),
            "log", (args, msg) => this._Log())
    }
    _St() => this._Has("Status") ? this.api.Status() : ""
    _Start() {
        st := this._St()
        if !IsObject(st)
            return DiscordMacroCommands.Old
        if (st.started && !st.paused)
            return "Already running."
        if st.started
            return this.api.Resume() ? "Resumed." : "Not resumed: " (st.why != "" ? st.why : "see the log.")
        return this.api.Start() ? "Started." : "Not started: see the log."
    }
    _Resume() {
        st := this._St()
        if !IsObject(st)
            return DiscordMacroCommands.Old
        if !st.started
            return "It is not running."
        if !st.paused
            return "It is not paused."
        return this.api.Resume() ? "Resumed." : "Not resumed: " (st.why != "" ? st.why : "see the log.")
    }
    _Status() {
        st := this._St()
        if !IsObject(st)
            return DiscordMacroCommands.Old
        state := !st.started ? "Stopped" : st.paused ? "Paused" : "Running"
        task := (st.why != "") ? st.why : (st.task != "") ? StrTitle(st.task) : ""
        t := "**" state "**" (task != "" ? " - " task : "")
        if (st.biome != "")
            t .= "`nBiome: " st.biome (st.rare ? " (rare)" : "")
        if st.started
            t .= "`nUptime: " DiscordMacroCommands.Uptime(st.upMs)
        return t
    }
    static Uptime(ms) {
        m := Max(0, Integer(ms)) // 60000
        return (m >= 60) ? (m // 60) "h " Mod(m, 60) "m" : m "m"
    }
    ; "!stats" today's numbers, "!stats all" the all-time totals
    _Stats(args := "") {
        if !this._Has("Daily")
            return DiscordMacroCommands.Old
        d := this.api.Daily()
        if !IsObject(d)
            return "No stats yet."
        if (StrLower(Trim(String(args))) = "all" && HasMethod(d, "AllTime")) {
            since := d.Since()
            b := DailySummary.Build(d.AllTime(), "")
            t := "**All time**" (RegExMatch(since, "^\d{8}$") ? " (since " FormatTime(since "000000", "d MMM yyyy") ")" : "")
            for f in b.fields
                t .= "`n" f["name"] ": " f["value"]
            return t
        }
        b := DailySummary.Build(d.Day(), FormatTime(A_Now, "yyyyMMdd"))
        t := "**Today**"
        for f in b.fields
            t .= "`n" f["name"] ": " f["value"]
        return t
    }
    _Shot() {
        if !this._Has("Shot")
            return DiscordMacroCommands.Old
        path := this.api.Shot()
        return (path != "" && FileExist(path)) ? {text: "Screenshot", file: path} : "Roblox is not open."
    }
    _Log() {
        if !this._Has("LogTail")
            return DiscordMacroCommands.Old
        t := String(this.api.LogTail(10))
        t := StrReplace(t, "``", "'")            ; a backtick in a line would end the code block
        return (Trim(t, "`r`n ") = "") ? "The log is empty." : "``````" SubStr(t, -1800) "``````"
    }
}
