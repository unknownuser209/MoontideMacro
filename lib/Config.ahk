#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\Json.ahk
; ---------------------------------------------------------------------------
; Config: settings.ini (user settings, secrets) + data\*.json (game data).
;
;   cfg := Config.Load(dir)        dir holds settings.ini and a data\ folder.
;                                  Missing settings.ini is created with defaults
;                                  (cfg.saveFail: that write failed, the
;                                  defaults are in memory only).
;   cfg.Get("General.sellEvery", 15)   path = "Section.key" (split at the LAST
;                                  dot). Section and key are case-insensitive.
;                                  Missing -> default. Webhook.N sections are
;                                  NOT reachable via Get/Set: use Webhooks().
;                                  Result is coerced to the default's type:
;                                  Integer default accepts ints and true/false/
;                                  yes/no/on/off (-> 1/0); Float default accepts
;                                  numbers; anything unparsable -> default.
;   cfg.Set("Section.key", value)  in memory; call cfg.Save() to persist.
;   cfg.Webhooks()                 live Array of Maps {name,url,mention,enabled,
;                                  events}. enabled is Integer 0/1, events is an
;                                  Array of lowercase event names. Edit then
;                                  cfg.SetWebhooks(arr) (normalises) + Save().
;   cfg.Data("biomes")             Map parsed from data\biomes.json. Missing or
;                                  bad JSON (or non-object root) -> built-in
;                                  Config.Defaults(name) (empty Map if unknown
;                                  name). Bad files are never overwritten by a
;                                  load. cfg.DataStatus(name) = ok|missing|bad.
;   cfg.SetData(name, obj) / cfg.SaveData(name) persist a data file.
;
; SECRETS: settings.ini holds webhook URLs and the private-server link. Nothing
; in this file prints, logs or puts those values in an error message.
; ---------------------------------------------------------------------------

class Config {
    static EventTypes := ["biome", "rare", "merchant", "quests", "craft", "errors", "startstop", "potions", "clips", "obby", "memorymatch"]

    ; Section write order in settings.ini (others follow alphabetically,
    ; then Webhook.N numerically).
    static SectionOrder := ["General", "Hotkeys", "Medal"]

    ; ---- construction ------------------------------------------------------

    static Load(dir) {
        return Config(dir)
    }

    __New(dir) {
        dir := RTrim(dir, "\/")
        if (dir = "")
            throw ValueError("Config: empty directory")
        if !DirExist(dir)
            DirCreate(dir)
        this.dir := dir
        this.iniPath := dir "\settings.ini"
        this.dataDir := dir "\data"
        this.sections := Config._CIMap()
        this.hooks := []
        this.readFail := false
        this.saveFail := false      ; the new settings.ini could not be written (the folder)
        this.dcache := Map()
        this.dstat := Map()
        if FileExist(this.iniPath) {
            this._ReadIni()
            this._DropRetired()
        } else {
            this._ApplyIniDefaults()
            ; bug hunt 2026-11-27: a first start in a folder Windows will
            ; not let it write (Program Files, Controlled folder access)
            ; threw OSError out of Config.Load: an error box, no dashboard,
            ; so the setup check's "move the macro folder" row never showed.
            ; The defaults stay in memory.
            try
                this.Save()
            catch
                this.saveFail := true
        }
    }

    ; Settings the app no longer has (2026-11-25: General.joinButton and
    ; its marker joinDefaultOn, the Join Server link is always on, the user;
    ; 2026-11-28: Plugins.hunting, the Halloween hunting plugin's switch):
    ; dropped on load, gone from the file at the next Save.
    static RetiredKeys := ["General.joinButton", "General.joinDefaultOn", "Plugins.hunting"]
    ; Whole sections the app no longer has, dropped the same way (2026-11-28:
    ; Halloween over, the orb / boss hunting plugin removed with its
    ; [Hunting] and [Minions] settings and the older [Limited] tab's).
    static RetiredSections := ["Hunting", "Minions", "Limited"]
    ; Webhook event boxes the app no longer has: left out of a webhook's
    ; event list on load (2026-11-28: the Halloween boss / orb message).
    static RetiredEvents := ["sinister"]

    ; Settings that moved (old path -> new path), on load: the old value goes
    ; to the new key unless the new key is already set, then the old key is
    ; dropped (gone from the file at the next Save). 2026-12-08: the Discord
    ; remote ([Remote]) became the Discord Control plugin file, whose
    ; settings live in [Plugin.discord_remote].
    static RenamedKeys := Map("Remote.enabled", "Plugin.discord_remote.enabled"
        , "Remote.token", "Plugin.discord_remote.token", "Remote.channel", "Plugin.discord_remote.channel"
        , "Remote.users", "Plugin.discord_remote.users", "Remote.prefix", "Plugin.discord_remote.prefix"
        , "Remote.pollSec", "Plugin.discord_remote.pollSec")

    _DropRetired() {
        for sec in Config.RetiredSections
            if this.sections.Has(sec)
                this.sections.Delete(sec)
        for old, new in Config.RenamedKeys {
            o := Config._SplitPath(old), n := Config._SplitPath(new)
            if !(this.sections.Has(o[1]) && this.sections[o[1]].Has(o[2]))
                continue
            if !this.sections.Has(n[1])
                this.sections[n[1]] := Config._CIMap()
            if !this.sections[n[1]].Has(n[2])
                this.sections[n[1]][n[2]] := this.sections[o[1]][o[2]]
            this.sections[o[1]].Delete(o[2])
            if !this.sections[o[1]].Count
                this.sections.Delete(o[1])
        }
        for path in Config.RetiredKeys {
            p := Config._SplitPath(path)
            if (this.sections.Has(p[1]) && this.sections[p[1]].Has(p[2]))
                this.sections[p[1]].Delete(p[2])
        }
        ; sections whose missing keys get their defaults (see BackfillSections)
        defs := ""
        for sec in Config.BackfillSections {
            if !IsObject(defs)
                defs := Config.IniDefaults()
            if !this.sections.Has(sec)
                this.sections[sec] := Config._CIMap()
            for k, v in defs[sec]
                if !this.sections[sec].Has(k)
                    this.sections[sec][k] := v
        }
    }

    ; A settings.ini from before the updater had no [Update], and a missing
    ; repo hid the Home page's Updates box (Check for updates) and the start
    ; check for good (the owner's PC, 2026-11-26). Its missing keys are filled
    ; on load; a key that is there, even empty (repo= : never check), stays.
    ; Other sections keep "absent = the caller's default".
    static BackfillSections := ["Update"]

    ; Quests removed from the list (2026-11-23, nobody had seen them on the
    ; board). An older quests.json loses them on load (saved with the next
    ; SaveData); a type left empty goes too.
    static RetiredQuests := ["Time of Patience", "Your First Gear"]

    static _DropRetiredQuests(data) {
        if !(data.Has("types") && data["types"] is Array)
            return
        gone := Map()
        gone.CaseSense := "Off"
        for n in Config.RetiredQuests
            gone[n] := 1
        i := data["types"].Length
        while (i >= 1) {
            t := data["types"][i]
            if (t is Map && t.Has("quests") && t["quests"] is Array) {
                had := t["quests"].Length
                j := had
                while (j >= 1) {
                    q := t["quests"][j]
                    if (q is Map && q.Has("name") && gone.Has(String(q["name"])))
                        t["quests"].RemoveAt(j)
                    j--
                }
                if (had > 0 && t["quests"].Length = 0)
                    data["types"].RemoveAt(i)
            }
            i--
        }
    }

    static _CIMap() {
        m := Map()
        m.CaseSense := "Off"
        return m
    }

    static IniDefaults() {
        d := Config._CIMap()
        g := Config._CIMap()
        g["privateServer"] := ""
        g["windowed"] := "0"          ; 1 = Roblox may be in a window (used as the player sized it); 0 = fullscreen only
        g["idleMode"] := "0"          ; 1 = Start only reads (biomes, auras, chat): no clicks, no keys, Roblox may stay behind other windows
        g["vip"] := "1"
        g["fishing"] := "1"           ; 0 = never fish (only quests, craft, merchants, potions...)
        g["sellEvery"] := "15"
        g["sellAll"] := "1"
        g["laggyPc"] := "0"           ; 1 = laggy PC mode (lib\Lag.ahk): menu / shop / respawn waits twice as long
        g["keepFish"] := "0"          ; 1 = never sell: fish only (the trip to the spot still passes the fisher)
        g["rareHoldSell"] := "0"      ; 1 = no sell / buy visit while a rare biome is up
        g["advancedFishing"] := "0"
        g["legacyReel"] := "0"        ; 1 = FishSol minigame logic (old reel UI)
        g["advancedThreshold"] := "20"
        g["fishingFailsafeSec"] := "31"
        g["pathingFailsafeSec"] := "61"
        g["repathOnStart"] := "1"     ; 1 = each Start walks to the fisher and back (Sell) before fishing
        g["awayRefocus"] := "1"       ; 1 = "Roblox lost focus" while nobody uses the PC (2 min): Roblox back in front, resumed (a few times an hour)
        g["questIntervalMin"] := "30"
        g["dryRun"] := "1"
        g["sound"] := "1"
        g["alertSound"] := "*48"      ; SoundPlay arg: *48 = Windows exclamation, or a .wav path
        g["everyonePing"] := "1"      ; 1 = live rare webhook for the biomes below also pings @everyone
        g["everyoneBiomes"] := "DREAMSPACE,GLITCHED,CYBERSPACE"
        g["biomePings"] := ""         ; BIOME=role or user ID, comma list (SINGULARITY=&123): the live rare message also pings it (2026-11-22)
        d["General"] := g
        ; Which potions the craft/fisher tasks buy: comma list of full names,
        ; each must match a name in data\potions.json.
        cr := Config._CIMap()
        cr["potions"] := "Lucky Potion"
        cr["enabled"] := "0"          ; Fish shop buys on/off: off for a new install (it spends in-game money; audit 2026-11-20). Only a NEW settings.ini gets these; a missing key still reads 1 (the code defaults), so no existing user changes
        cr["qty"] := "1"              ; units bought per potion per crafted notification (1..999)
        cr["minIntervalMin"] := "10"  ; minutes after a craft run / buy before the crafted notification is read again
        cr["daily"] := "0"            ; 1 = once every 24 h buy 2 Potion of Bound, 1 Warp and 1 Heavenly
        cr["dailyAt"] := ""           ; when that was last bought (written by the macro)
        cr["dailyGot"] := ""          ; which of them since then (written by the macro)
        cr["timer"] := "0"            ; 1 = craft on a timer (every timerMin), not after the crafted notification
        cr["timerMin"] := "10"        ; minutes between timed crafts (1..1440)
        ; Optional per-potion override: qty_<id> = number, <id> = the potion
        ; name lower-cased with non-alphanumerics as "_" (qty_lucky_potion = 3).
        cr["cauldron"] := "0"         ; 1 = also visit Stella's cauldron (needs recorded routes)
        cr["craftTarget"] := ""       ; full potion name typed into the cauldron search box
        cr["gear"] := "0"             ; 1 = also craft a gear at Jake's Workshop (needs the jake_workshop walk recorded)
        cr["gearTarget"] := ""        ; gear name typed into Jake's search box ("Luck Glove")
        cr["switchMin"] := "30"       ; both on: minutes on potions, then on gears, in turn (1..1440)
        d["Craft"] := cr
        h := Config._CIMap()
        h["start"] := "F1"
        h["pause"] := "F2"
        h["stop"] := "F3"
        d["Hotkeys"] := h
        ; Recovery task (lib/tasks/Recovery.ahk). The private-server link is
        ; General.privateServer (secret: never logged or sent).
        rc := Config._CIMap()
        rc["enabled"] := "1"
        rc["stuckMin"] := "10"          ; minutes without fishing progress
        rc["afkMin"] := "15"            ; Space tap interval (anti-AFK)
        rc["loadSec"] := "20"           ; wait after the window appears
        rc["maxRejoins"] := "3"         ; Run(link) attempts per window
        rc["rejoinWindowMin"] := "10"
        rc["antiGhost"] := "1"          ; rejoin when the game teleports you out of the private server
        d["Recovery"] := rc
        ; Biome items (lib/tasks/BiomeItems.ahk): used only in NORMAL, never the
        ; one-time Biome Randomizer.
        bi := Config._CIMap()
        bi["enabled"] := "0"
        bi["biomeRandomizer"] := "0"
        bi["strangeController"] := "0"
        bi["biomeSelector"] := "0"    ; spends one Drive per use
        bi["selectorDrive"] := ""     ; which Drive the Selector picks (BiomeItemsTask.Drives)
        bi["blacklist"] := ""         ; comma list of biomes: no items used while one is up (wait for the next biome)
        d["BiomeItems"] := bi
        ; Plugins (lib\Plugins.ahk): <id> = 1 on / 0 off, written when one is
        ; switched; no built-in one now, and a plugin dropped into plugins\ is
        ; off until switched on.
        ; Rare aura alert (2026-11-16): a new aura the player rolled, as rare
        ; as minRarity or rarer, goes to the Rare webhooks with a screenshot
        ; and pings userId.
        g0 := d["General"]
        g0["displayScale"] := "0"     ; Calibrate > Scale: 0 = Auto (read from Windows), else 100/125/150/175/200
        aa := Config._CIMap()
        aa["enabled"] := "0"
        aa["userId"] := ""            ; Discord user ID (or &role ID) to ping; "" = no ping
        aa["minRarity"] := "10000000" ; 1 in N or rarer (datauras.json)
        d["AuraAlert"] := aa
        ; Limbo (lib/tasks/Limbo.ahk): stay in THE LIMBO by Eden's spawn instead
        ; of fishing; leave for rare biomes.
        li := Config._CIMap()
        li["enabled"] := "0"
        d["Limbo"] := li
        ; Obby (lib/tasks/Obby.ahk) and Memory Match (lib/tasks/MemoryMatch.ahk).
        ob := Config._CIMap()
        ob["enabled"] := "0"
        ob["intervalMin"] := "10"     ; minutes between obby runs (1..120)
        ob["route"] := "obby"         ; routes.json route that walks to the obby
        ob["retries"] := "2"          ; extra tries after a failed run (2: a recorded walk misses ~1 in 2 from the random spawn spot)
        ob["align"] := ""             ; "key:ms, ..." (w a s d) held after the camera reset, before the route: "" = off
        ob["alignOffset"] := ""       ; the same, after align: from the aligned spot to where the recording starts
        d["Obby"] := ob
        ; Daily Quests (lib/tasks/DailyQuests.ahk): claim the finished ones,
        ; reroll (free rerolls only) the ones holding a word of reroll.
        dq := Config._CIMap()
        dq["enabled"] := "0"
        dq["intervalMin"] := "30"     ; minutes between visits (5..720)
        dq["reroll"] := ""            ; comma list: quests holding one of these words are rerolled
        dq["usePotions"] := "0"       ; "Use N <potion>" quests: the potion task uses what is left
        d["DailyQuests"] := dq
        mm := Config._CIMap()
        mm["enabled"] := "0"
        mm["route"] := "memory_match" ; routes.json route that walks to the game
        for c in ["rare", "fortune", "lucky", "coins"]
            mm[c] := "normal"         ; first | normal | skip (MatchLogic.Category)
        d["MemoryMatch"] := mm
        ; Aura swaps (ObbyTask's storage swap: Sailor for the obby, putting
        ; the aura from before back).
        au := Config._CIMap()
        au["equipFirst"] := "0"       ; 1 = equip the first search result, no name / button reads (low resolutions)
        au["unequipRolled"] := "0"    ; 1 = a rolled aura the game puts on is taken off between tasks (less lag)
        d["Auras"] := au
        m := Config._CIMap()
        m["enabled"] := "0"
        m["app"] := "medal"           ; clip app (Clip.Apps): medal, discord, nvidia, amd, obs, other
        m["clipHotkey"] := "F8"
        m["delaySec"] := "3"
        m["cooldownSec"] := "30"
        m["onRareBiome"] := "1"
        m["onRareAura"] := "0"
        m["auras"] := ""              ; comma list of aura names that always clip
        m["auraMinRarity"] := "100000000"   ; clip auras with rarity 1 in N >= this (data\auras.json; 0 = off)
        m["auraAlwaysCategories"] := "Challenged,Challenged+"   ; aura classes that always clip
        m["clipCutscenes"] := "0"     ; 1 = clip every new aura that plays a roll cutscene, whatever its rarity
        d["Medal"] := m
        ca := Config._CIMap()
        ca["captureKey"] := "F4"      ; calibration capture key (F9 = Roblox dev console; F6 / F8 Medal)
        d["Calibrate"] := ca
        q := Config._CIMap()
        q["dismissDisabled"] := "0"   ; 1 = Dismiss (abandon) unticked quests; 0 = skip them
        d["Quests"] := q
        ; UI (lib/ui/Anim.ahk): animations.
        u := Config._CIMap()
        u["animations"] := "1"        ; 0 = no UI animations
        u["setupDone"] := "0"         ; 1 = the first-run setup wizard was finished or skipped
        u["theme"] := "Moontide"      ; the theme in use: a preset (Theme.Names) or a saved theme (ThemeStore, Settings > Look)
        u["lang"] := "en"             ; window language (lib/I18n.ahk, lang\<code>.json): en, es, pt, fil, fr, de, vi
        ; the old custom theme (before saved themes): ThemeStore.Migrate turns these into the theme "My theme" once
        u["customBg"] := "0D1117"     ; window background
        u["customPanel"] := "0B2A5B"  ; panels and borders
        u["customText"] := "F7F1E8"   ; text
        u["customAccent"] := "F2A93B" ; accent: titles, buttons, the active tab
        u["customPicture"] := "Moontide"   ; background picture: none, a theme name (its picture) or file (customPictureFile)
        u["customPictureFile"] := ""  ; a picture of your own (png / jpg / bmp), darkened to fit
        d["UI"] := u
        ; Run schedule (lib/Schedule.ahk): start / stop by the clock, stop after N hours.
        sc := Config._CIMap()
        sc["enabled"] := "0"
        sc["start"] := "22:00"        ; HH:mm, local time
        sc["end"] := "08:00"          ; HH:mm; start = end means all day
        sc["maxHours"] := "0"         ; stop after this many hours of running (0 = no limit)
        d["Schedule"] := sc
        ; Daily Discord summary (lib/DailySummary.ahk), to the webhooks with Start/Stop on.
        su := Config._CIMap()
        su["enabled"] := "0"
        su["time"] := "23:55"         ; HH:mm, local time
        d["Summary"] := su
        ; Auto-updater (lib/Updater.ahk). repo empty = no update checks at all.
        up := Config._CIMap()
        up["repo"] := "unknownuser209/MoontideMacro"   ; GitHub owner/name whose Releases to follow ("" = never check)
        up["check"] := "1"            ; 1 = look for a new version once per start
        up["auto"] := "0"             ; 0 = ask in the dashboard, 1 = install without asking
        d["Update"] := up
        ; Dev copy only (Help > Dev tools): dim every monitor while the macro
        ; runs, invisible to its screen reads and recordings (lib/ScreenDim.ahk)
        dv := Config._CIMap()
        dv["dim"] := "0"
        dv["dimPct"] := "95"          ; how dark, 5..98
        dv["lights"] := "1"           ; 1 = the PC's lights fade with it (dev\lights helper, when built)
        d["Dev"] := dv
        return d
    }

    _ApplyIniDefaults() {
        this.sections := Config.IniDefaults()
        this.hooks := []
    }

    ; ---- ini read/write ----------------------------------------------------

    _ReadIni() {
        this.sections := Config._CIMap()
        text := ""
        ok := false
        Loop 4 {
            try {
                text := FileRead(this.iniPath, "UTF-8")
                ok := true
                break
            }
            Sleep(100)
        }
        if !ok {
            ; Existing file unreadable (lock etc.): never let Save() clobber it.
            this.readFail := true
            this.hooks := []
            return
        }
        sec := ""
        for line in StrSplit(text, "`n", "`r") {
            line := Trim(line)
            if (line = "" || SubStr(line, 1, 1) = ";" || SubStr(line, 1, 1) = "#")
                continue
            if (SubStr(line, 1, 1) = "[") {
                ; "[General] ; note" too (as Profiles.ImportText and Windows'
                ; own ini reads). bug hunt 2026-11-27: a commented header
                ; dropped its section's keys and the next Save deleted them
                ; (the link, the webhooks). A line that is no header ends
                ; the section.
                if RegExMatch(line, "^\[([^\]]*)\]\s*(?:[;#].*)?$", &hm) {
                    sec := Trim(hm[1])
                    if (sec != "" && !this.sections.Has(sec))
                        this.sections[sec] := Config._CIMap()
                } else
                    sec := ""
                continue
            }
            eq := InStr(line, "=")
            if (sec = "" || eq < 2)
                continue
            this.sections[sec][Trim(SubStr(line, 1, eq - 1))] := Trim(SubStr(line, eq + 1))
        }
        ; pull Webhook.N sections out into the webhook array (numeric order)
        nums := ""
        names := Map()
        for name, keys in this.sections {
            if RegExMatch(name, "^Webhook\.(\d+)$", &m) {
                nums .= (nums = "" ? "" : "`n") m[1]
                names[Integer(m[1])] := name
            }
        }
        this.hooks := []
        if (nums != "") {
            nums := Sort(nums, "N")
            for n in StrSplit(nums, "`n") {
                sect := this.sections[names[Integer(n)]]
                hook := Map()
                for k in ["name", "url", "mention", "enabled", "events"]
                    hook[k] := sect.Has(k) ? sect[k] : (k = "enabled" ? "1" : "")
                this.hooks.Push(Config._NormHook(hook))
            }
        }
        for _, name in names
            this.sections.Delete(name)
    }

    Save() {
        if this.readFail
            throw Error("Config: settings.ini exists but could not be read; refusing to overwrite it. Reload after closing whatever has it open.")
        out := ""
        done := Map()
        for name in Config.SectionOrder {
            if this.sections.Has(name) {
                out .= Config._SectionText(name, this.sections[name])
                done[name] := true
            }
        }
        rest := []
        for name, keys in this.sections {
            if (!done.Has(name))
                rest.Push(name)
        }
        for name in rest
            out .= Config._SectionText(name, this.sections[name])
        for i, hook in this.hooks {
            sect := Config._CIMap()
            sect["name"] := hook["name"]
            sect["url"] := hook["url"]
            sect["mention"] := hook["mention"]
            sect["enabled"] := String(hook["enabled"])
            ev := ""
            for e in hook["events"]
                ev .= (ev = "" ? "" : ",") e
            sect["events"] := ev
            out .= Config._SectionText("Webhook." i, sect)
        }
        Config._WriteText(this.iniPath, out)
    }

    ; A setting that must take effect only after it has been written.
    SaveSetting(path, value) {
        part := Config._SplitPath(path)
        draft := this.Clone()
        draft.sections := this.sections.Clone()
        if draft.sections.Has(part[1])
            draft.sections[part[1]] := draft.sections[part[1]].Clone()
        draft.Set(path, value)
        draft.Save()
        this.Set(path, value)
    }

    ; Reads settings.ini again and forgets the loaded data files (the next
    ; Data() reads them from disk): after Settings > Profiles "Import
    ; everything" wrote new files under this object.
    Reload() {
        this.readFail := false
        this.dcache := Map()
        this.dstat := Map()
        if FileExist(this.iniPath) {
            this._ReadIni()
            this._DropRetired()
        }
    }

    static _SectionText(name, keys) {
        s := "[" name "]`r`n"
        for k, v in keys
            s .= k "=" v "`r`n"
        return s "`r`n"
    }

    ; Atomic-ish UTF-8 (no BOM) write: temp file then replace.
    ; "Not saved: Failed" (tester 2026-12-04): the replace failed and the
    ; dashboard showed FileMove's bare "Failed". A read-only settings.ini (a
    ; copied or synced folder) or a sync / antivirus handle that blocks
    ; delete but not write made every Save fail. Now: read-only cleared, the
    ; replace retried, then the file written in place; a real failure says
    ; what and why.
    static _WriteText(path, text) {
        tmp := path ".tmp"
        f := FileOpen(tmp, "w", "UTF-8-RAW")
        f.Write(text)
        ; on disk before the rename: a crash or power cut right after could
        ; leave the renamed file empty (the dev PC blue-screened 2026-12-29)
        try DllCall("FlushFileBuffers", "Ptr", f.Handle)
        f.Close()
        try {
            if InStr(FileExist(path), "R")
                FileSetAttrib("-R", path)
        }
        Loop 3 {
            try {
                FileMove(tmp, path, 1)
                return
            }
            Sleep 60
        }
        try FileDelete(tmp)         ; tmp may hold secrets: never leave it behind
        try {
            f := FileOpen(path, "w", "UTF-8-RAW")
            f.Write(text)
            f.Close()
            return
        } catch Any as e {
            name := RegExReplace(path, "^.*\\")
            throw Error("could not write " name " (" Trim(e.Message) "). Close programs that may hold it, untick Read-only in its Properties, or move the macro folder out of OneDrive / Program Files.")
        }
    }

    ; ---- settings access ---------------------------------------------------

    static _SplitPath(path) {
        dot := InStr(path, ".", , -1)
        if (dot < 2 || dot = StrLen(path))
            throw ValueError("Config: path must look like Section.key")
        return [SubStr(path, 1, dot - 1), SubStr(path, dot + 1)]
    }

    Get(path, default := "") {
        p := Config._SplitPath(path)
        if !(this.sections.Has(p[1]) && this.sections[p[1]].Has(p[2]))
            return default
        return Config._Coerce(this.sections[p[1]][p[2]], default)
    }

    Set(path, value) {
        p := Config._SplitPath(path)
        if RegExMatch(p[1], "^Webhook\.\d+$")
            throw ValueError("Config: use SetWebhooks() for webhook entries")
        if !this.sections.Has(p[1])
            this.sections[p[1]] := Config._CIMap()
        this.sections[p[1]][p[2]] := Config._Clean(value)
    }

    static _Clean(v) {
        return Trim(RegExReplace(String(v), "[\r\n]+", " "))
    }

    static _ToBool(v) {
        if (v is Integer || v is Float)
            return v ? 1 : 0
        s := Trim(String(v))
        if (s = "1" || s = "true" || s = "yes" || s = "on")
            return 1
        return 0
    }

    static _Coerce(raw, default) {
        if (default is Integer) {
            if (raw = "true" || raw = "yes" || raw = "on")
                return 1
            if (raw = "false" || raw = "no" || raw = "off")
                return 0
            if IsInteger(raw)
                return Integer(raw)
            return default
        }
        if (default is Float)
            return IsNumber(raw) ? Float(raw) : default
        return raw
    }

    ; ---- webhooks ----------------------------------------------------------

    Webhooks() {
        return this.hooks
    }

    SetWebhooks(arr) {
        list := []
        for hook in arr
            list.Push(Config._NormHook(hook))
        this.hooks := list
    }

    ; Returns a fresh normalised Map. Error text never includes field values.
    static _NormHook(hook) {
        if !(hook is Map)
            throw TypeError("Config: webhook entry must be a Map")
        ev := hook.Has("events") ? hook["events"] : []
        events := []
        if (ev is Array)
            list := ev
        else if (ev is String)
            list := StrSplit(ev, ",")
        else
            throw TypeError("Config: webhook events must be an Array or comma-separated String")
        retired := Map()
        for e in Config.RetiredEvents
            retired[e] := true
        for e in list {
            e := StrLower(Trim(String(e)))
            if (e != "" && !retired.Has(e))
                events.Push(e)
        }
        return Map(
            "name", Config._Clean(hook.Has("name") ? hook["name"] : ""),
            "url", Config._Clean(hook.Has("url") ? hook["url"] : ""),
            "mention", Config._Clean(hook.Has("mention") ? hook["mention"] : ""),
            "enabled", Config._ToBool(hook.Has("enabled") ? hook["enabled"] : 1),
            "events", events
        )
    }

    ; ---- data json ---------------------------------------------------------

    static _CheckName(name) {
        if !RegExMatch(name, "^[A-Za-z0-9_\-]+$")
            throw ValueError("Config: invalid data name")
    }

    _LoadData(name) {
        Config._CheckName(name)
        if this.dcache.Has(name)
            return
        path := this.dataDir "\" name ".json"
        status := "ok"
        result := ""
        if !FileExist(path) {
            status := "missing"
        } else {
            try {
                v := Json.Parse(FileRead(path, "UTF-8"))
                if (v is Map)
                    result := v
                else
                    status := "bad"
            } catch
                status := "bad"
        }
        if (status != "ok")
            result := Config.Defaults(name)
        else if (name = "quests")
            Config._DropRetiredQuests(result), Config._AddMissingQuests(result)
        if (name = "biomes" && status = "ok")
            Config._AddMissingBiomes(result)
        if (name = "potions" && status = "ok")
            Config._AddMissingPotions(result)
        if (name = "potions")
            Config._FillPotionDescriptions(result)
        this.dcache[name] := result
        this.dstat[name] := status
    }

    ; A quests.json from an older version lacks quests added since (To the
    ; Temple, Your First Gear: 2026-11-18). Known default quests missing by
    ; name are appended DISABLED, in memory (saved with the next SaveData).
    static _AddMissingQuests(data) {
        if !(data.Has("types") && data["types"] is Array)
            return
        have := Map()
        have.CaseSense := "Off"
        for t in data["types"]
            if (t is Map && t.Has("quests") && t["quests"] is Array)
                for q in t["quests"]
                    if (q is Map && q.Has("name"))
                        have[String(q["name"])] := 1
        for dt in Config._DefQuests()["types"] {
            for dq in dt["quests"] {
                if have.Has(dq["name"])
                    continue
                dest := ""
                for t in data["types"]
                    if (t is Map && t.Has("name") && t["name"] = dt["name"] && t.Has("quests") && t["quests"] is Array)
                        dest := t
                if (dest = "") {
                    dest := Map("name", dt["name"], "enabled", 1, "quests", [])
                    data["types"].Push(dest)
                }
                dest["quests"].Push(Map("name", dq["name"], "enabled", 0))
            }
        }
    }

    ; A potions.json from an older version lacks potions added since
    ; (Miracle Rose: 2026-12-10). Default potions missing by id are
    ; appended as in the defaults (locked, no description), in memory.
    ; a biome the game added since the file was written (AURORA, Christmas 2026)
    static _AddMissingBiomes(data) {
        if !(data.Has("biomes") && data["biomes"] is Array)
            return
        have := Map()
        have.CaseSense := "Off"
        for b in data["biomes"]
            if (b is Map && b.Has("name"))
                have[String(b["name"])] := 1
        for db in Config._DefBiomes()["biomes"]
            if !have.Has(db["name"])
                data["biomes"].Push(db)
    }

    static _AddMissingPotions(data) {
        if !(data.Has("potions") && data["potions"] is Array)
            return
        have := Map()
        have.CaseSense := "Off"
        for p in data["potions"]
            if (p is Map && p.Has("id"))
                have[String(p["id"])] := 1
        for dp in Config._DefPotions()["potions"]
            if !have.Has(dp["id"])
                data["potions"].Push(dp)
    }

    Data(name) {
        this._LoadData(name)
        return this.dcache[name]
    }

    DataStatus(name) {
        this._LoadData(name)
        return this.dstat[name]
    }

    SetData(name, obj) {
        Config._CheckName(name)
        if !(obj is Map)
            throw TypeError("Config: data must be a Map")
        this.dcache[name] := obj
        this.dstat[name] := "ok"
    }

    ; Publish a replacement to the cache only after it has been written.
    SaveData(name, replacement?) {
        Config._CheckName(name)
        data := IsSet(replacement) ? replacement : this.Data(name)
        if !(data is Map)
            throw TypeError("Config: data must be a Map")
        if !DirExist(this.dataDir)
            DirCreate(this.dataDir)
        Config._WriteText(this.dataDir "\" name ".json", Json.Stringify(data) "`n")
        this.SetData(name, data)
    }

    ; ---- built-in data defaults (must match shipped data\*.json) -----------

    ; The game's inventory descriptions (Sol's RNG wiki item quotes,
    ; 2026-12-23; Bound and Rose 2026-12-01 / 12-15). Updaters keep the
    ; player's potions.json, so blanks are filled in memory.
    static _PotionTexts() {
        static texts := ""
        if IsObject(texts)
            return texts
        texts := Map()
        timed := (name, time, buff) => texts[name] := "Gives you " time " of [" buff "]"
        for p in [["Lucky Potion", "Lucky"], ["Speed Potion", "Quick Roll"]]
            timed(p[1], "1 minute", p[2]), timed(p[1] " L", "5 minutes", p[2]), timed(p[1] " XL", "10 minutes", p[2])
        for level in ["I", "II", "III"]
            timed("Fortune Potion " level, "5 minutes", "Fortune " level)
                , timed("Haste Potion " level, "5 minutes", "Haste " level)
        timed("Huge Fortune Potion I", "1 hour", "Fortune I")
        for p in [["Zombie Potion", "Undying"], ["Rage Potion", "Raged"]
            , ["Jewelry Potion", "Brilliant"]]
            timed(p[1], "10 minutes", p[2])
        timed("Raid Potion", "15 minutes", "RaidPotionBuff")
        ; read in game 2026-12-23; "1 minutes" is the game's own
        timed("Fortune Spoid I", "1 minute", "Fortune I")
        timed("Fortune Spoid III", "1 minutes", "Fortune III")
        texts["Red Moon Potion II"] := "+200,000 Luck for Next 1 Roll"
        texts["Mixed Potion"] := "Gives you 3 minutes of [Lucky] and [Quick Roll]"
        texts["Potion of Bound"] := "Gives you [Binding]"
        texts["Heavenly Potion"] := "Gives you [Heavenly]`n[Heavenly]: +150,000 Luck"
        texts["Oblivion Potion"] := "Gives you [Oblivion] status"
        texts["Godlike Potion"] := "Gives you [Deification]"
        texts["Popping Potion"] := "Gives you [Popping Blessing]"
        texts["Void Heart"] := "Gives you [Shattered Heart]"
        texts["Potion of the Dune"] := "Gives you [Burrower's Gift] status"
        texts["Red Moon Potion I"] := "Gives you [Fragmented Moonlight] status"
        ; the game's own "10 minute"
        timed("Diver Potion", "10 minute", "Dived")
        timed("Fortune Spoid II", "1 minute", "Fortune II")
        timed("Gladiator Potion", "15 minutes", "Warrior")
        texts["Transcendent Potion"] := "INSTANT for next 20,000 rolls"
        texts["Warp Potion"] := "INSTANT for next 2,000 rolls"
        ; their names are symbols: told apart by the first effect listed
        texts["Strange Potion I"] := "[The Chosen]: +150% Luck"
        texts["Strange Potion II"] := "[GODLIKE]: +250% Luck"
        texts["Miracle Rose"] := "Overcoming the Impossible"
        return texts
    }

    static _FillPotionDescriptions(data) {
        if !(data.Has("potions") && data["potions"] is Array)
            return
        texts := Config._PotionTexts()
        ; what the player typed stays; a filled text never clashes with it
        ; (the safety would refuse both). Lucky's short forms are ours.
        typed := [], blanks := []
        for p in data["potions"] {
            if !(p is Map && p.Has("name") && p["name"] is String)
                continue
            desc := (p.Has("desc") && p["desc"] is String) ? Trim(p["desc"], " `t`r`n") : ""
            name := Trim(p["name"])
            if (name == "Lucky Potion" && RegExMatch(desc, "i)^gives you 1 minute of( \[?lucky\]?)?$"))
                desc := ""
            else if (p.Has("desc") && !(p["desc"] is String))
                continue
            if (desc != "")
                typed.Push(PotionSafety.Canon(desc))
            else if texts.Has(name) && !(p.Has("id") && !(p["id"] is String && Trim(p["id"]) == name))
                blanks.Push(p)
        }
        for p in blanks {
            text := texts[Trim(p["name"])], c := PotionSafety.Canon(text), clash := false
            for t in typed
                if InStr(c, t, true) || InStr(t, c, true)
                    clash := true
            if !clash
                p["desc"] := text
        }
    }

    static Defaults(name) {
        switch name {
            case "biomes": return Config._DefBiomes()
            case "potions": return Config._DefPotions()
            case "quests": return Config._DefQuests()
            case "merchants": return Map("Mari", [], "Jester", [])
            case "auras": return Map("auras", [])     ; file only (data\auras.json); no built-in table
        }
        return Map()
    }

    static _DefBiomes() {
        names := ["NORMAL", "WINDY", "SNOWY", "RAINY", "SAND STORM", "HELL", "STARFALL", "CORRUPTION"
            , "LOST FOREST", "NULL", "HEAVEN", "GLITCHED", "DREAMSPACE", "CYBERSPACE", "SINGULARITY", "RADIANT FOREST"
            , "PUMPKIN MOON", "GRAVEYARD", "BLOOD RAIN", "EGGLAND", "AURORA"]
        rare := Map("GLITCHED", 1, "DREAMSPACE", 1, "CYBERSPACE", 1, "RADIANT FOREST", 1, "SINGULARITY", 1)
        list := []
        for n in names
            list.Push(Map("name", n, "rare", rare.Has(n) ? 1 : 0, "potions", []))
        return Map("biomes", list)
    }

    ; id = identity (caps/locks/biome lists), name = exact in-game tile name,
    ; desc = distinctive description substring ("" = fill in from the game;
    ; such a potion is never used outside dry run; a dry run reports the
    ; description it read). Pick text that only this potion has, e.g.
    ; "1 minute of [Lucky]" (Lucky Potion L also says "[Lucky]"). Only the
    ; first four are unlocked; the three "Godly Potion"s differ only by
    ; description.
    static _DefPotions() {
        unlocked := ["Lucky Potion", "Speed Potion", "Fortune Potion I", "Haste Potion I"]
        locked := ["Lucky Potion L", "Lucky Potion XL", "Speed Potion L", "Speed Potion XL"
            , "Fortune Potion II", "Fortune Potion III", "Huge Fortune Potion I", "Haste Potion II", "Haste Potion III"
            , "Transcendent Potion", "Heavenly Potion"
            , "Oblivion Potion", "Godlike Potion"]
        ; In the game's potion list (2026-10-26) after the ones above. Heavenly
        ; Potion I / II and Sizemax / Sizemin are deliberately absent and on
        ; PotionSafety.NeverUse.
        more := ["Potion of Bound", "Strange Potion I", "Strange Potion II", "Jewelry Potion", "Rage Potion"
            , "Diver Potion", "Zombie Potion", "Popping Potion", "Gladiator Potion", "Fortune Spoid I"
            , "Fortune Spoid II", "Fortune Spoid III", "Mixed Potion", "Raid Potion", "Potion of the Dune"
            , "Red Moon Potion I", "Red Moon Potion II", "Void Heart"]
        list := []
        mk := (id, name, desc, lk) => Map("id", id, "name", name, "desc", desc, "locked", lk, "perBiome", 1, "perDay", 3, "perRun", 3)
        for n in unlocked
            list.Push(mk(n, n, "", 0))
        for n in locked
            list.Push(mk(n, n, "", 1))
        list.Push(mk("Godly Potion (Sky)", "Godly Potion", "Lord of the Sky", 1))
        list.Push(mk("Godly Potion (Sea)", "Godly Potion", "Lord of the Sea", 1))
        list.Push(mk("Godly Potion (Hell)", "Godly Potion", "Lord of Hell", 1))
        list.Push(mk("Warp Potion", "Warp Potion", "", 1))
        for n in more
            list.Push(mk(n, n, "", 1))
        ; Ado's event potion (the owner, 2026-12-10): its tile reads "Miracle
        ; Rose", its description "...[Miracle] and [Overcoming the Impossible]"
        ; (Sol's RNG wiki, 2026-12-15). +200,000 luck for one roll: locked,
        ; like Heavenly, until the player unlocks it on the Potions page.
        list.Push(mk("Miracle Rose", "Miracle Rose", "Overcoming the Impossible", 1))
        return Map("potions", list)
    }

    static _DefQuests() {
        types := [
            ["Player Hunt", ["Player Hunt I", "Player Hunt II", "Player Hunt III"]],
            ["Aura Hunt", ["Basic Aura Hunt", "Epic Aura Hunt", "Unique Aura Hunt", "Legendary Aura Hunt", "Mythic Aura Hunt"]],
            ["Breakthroughs", ["Breakthroughs"]],
            ["Resonance", ["Resonance"]],
            ["Delivery", ["Delivery I", "Delivery II", "Delivery III", "Delivery IV", "Delivery V"]],
            ["Fishing", ["River Angler", "Minnow Rookie", "Deep-Sea Hunter", "Legendary Fisher"]],
            ["Finding a Person", ["Finding a Person"]],
            ["Lucky Clover", ["Lucky Clover"]],
            ["Meditation", ["Meditation I", "Meditation II", "Meditation III"]],   ; "play for N minutes" (2026 board)
            ["Obby", ["To the Temple"]]         ; complete the obby, get a Basic Blessing (user list 2026-11-18)
        ]   ; Time of Patience and Gear (Your First Gear) removed 2026-11-23: nobody had seen them
        out := []
        for t in types {
            qs := []
            for q in t[2]
                qs.Push(Map("name", q, "enabled", 1))
            out.Push(Map("name", t[1], "enabled", 1, "quests", qs))
        }
        return Map("types", out)
    }
}
