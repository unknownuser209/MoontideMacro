#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\Screen.ahk
#Include %A_LineFile%\..\Roblox.ahk
#Include %A_LineFile%\..\LogWatch.ahk
#Include %A_LineFile%\..\Calibrate.ahk
#Include %A_LineFile%\..\Ocr.ahk
#Include %A_LineFile%\..\ui\UiLogic.ahk
#Include %A_LineFile%\..\tasks\Recovery.ahk
#Include %A_LineFile%\..\tasks\ReelPause.ahk
#Include %A_LineFile%\..\Biomes.ahk
#Include %A_LineFile%\..\PotionSafety.ahk
; ---------------------------------------------------------------------------
; SetupCheck: the "Check my setup" button. Plain-English checks of everything
; the macro needs from the PC. Reads only; it never sends a key or a click.
;
;   SetupCheck.Run(cfg, probes := "") -> Array of
;       {id, name, level: "ok"|"warn"|"fail"|"info", detail, fix}
;     cfg     the Config (General.privateServer, Webhooks(), the feature
;             switches); "" is allowed (everything unset).
;     probes  optional Map of callables; EVERY system call goes through one,
;             so tests run offline. Keys (defaults use the real functions):
;       hwnd ()            Roblox window id or 0          (Roblox.Hwnd)
;       clientOk ()        "ok" | "missing" | "notfs"     (Roblox.ClientOk)
;       sizeText ()        "1920x1080"                    (Screen.SizeText)
;       verified ()        size was tested in game        (Screen.Verified)
;       scale ()           Windows display scale, percent (Screen.ScaleAt)
;       hdr ()             1 on, 0 off, "" unknown        (Screen.HdrOn)
;       ocr ()             {tag, english} Windows' recognizer (Ocr.EngineInfo)
;       root ()            the macro folder               (A_ScriptDir)
;       temp ()            the temp folder, long form     (A_Temp)
;       writable (dir)     a file can be saved there, "" unknown (makes and
;                          deletes one small file: the check's only write)
;       logAge ()          seconds since the newest Roblox log was written,
;                          "" = no log found  (LogWatch folder, PickLog)
;       privateOk (link)   the link looks right           (RecoveryTask.LinkOk)
;       calMissing ()      Array of calibration step ids not recorded yet
;                          (steps the macro finds on screen by itself,
;                          Calibrate.IsAuto, are never missing)
;       calPreset ()       Calibrate.PresetFit: "" or {fit, label, display}
;                          (no preset made at this display: the nearest used)
;       procs (name)       a process with that name runs  (ProcessExist)
;       ahkVersion ()      A_AhkVersion
;       front ()           Roblox is the foreground window
;       rollText ()        OCR text of the Roll button box (design px
;                          1160,1290,240,70), read only when Roblox is in front
;       reelPause ()       "" or this session's slow-PC warning
;                          {n, of, longest, advice, ...} (ReelPause.Last); a
;                          "reels" warn row only when there is one
;     A probe that throws gives an "info" row ("could not check"), never an error.
;   SetupCheck.Summary(results) -> "8 ok, 1 warning, 0 problems"
;   SetupCheck.Report(results)  -> plain text block (for the support zip)
;
; SECRETS: the private server link and the webhook URLs are only counted /
; tested, never printed.
; ---------------------------------------------------------------------------

class SetupCheck {
    ; Programs that pull focus away from Roblox mid-run (the macro pauses when
    ; Roblox loses focus). First entry: Microsoft PC Manager's floating toolbar
    ; took focus 1.5 s after F1 in a live test.
    static FocusStealers := ["MSPCManager.exe"]
    static StealerText := Map("mspcmanager.exe", "Microsoft PC Manager's toolbar can pull focus away from Roblox; close it or turn its toolbar off")
    static MinAhk := "2.0.10"
    static LogFreshSec := 1800         ; Roblox open and no log line this long = stalled
    static RollBox := {x: 1160, y: 1290, w: 240, h: 70}
    static RollMode() => Screen.IsFourThree() ? "H" : Screen.Mode
    static RollRe := "i)\broll\b"

    ; calibration step id prefix -> [config key, default] pairs: the step is
    ; needed when ANY of them is on. Prefixes not listed here are only counted.
    ; (audit 2026-11-20: the inventory, aura storage and chat steps were not
    ; listed, so "none is needed" showed while Limbo, merchants, potions,
    ; biome items or the obby skipped for want of them)
    static InvNeeds := [["merchant.enabled", 1], ["Limbo.enabled", 0], ["BiomeItems.enabled", 0], ["DailyQuests.usePotions", 0]]
    static CalNeeds := [
        ["inv_open", SetupCheck.InvNeeds], ["inv_items_tab", SetupCheck.InvNeeds], ["inv_search", SetupCheck.InvNeeds],
        ["inv_use", SetupCheck.InvNeeds], ["inv_tile1_rect", SetupCheck.InvNeeds], ["inv_desc_rect", SetupCheck.InvNeeds],
        ["aura_", [["Obby.enabled", 0]]],
        ["chat_rect", [["merchant.enabled", 1]]],
        ["fisher_", [["Craft.enabled", 1], ["Craft.daily", 0]]],
        ["cauldron_", [["Craft.cauldron", 0], ["Craft.gear", 0]]],
        ["stella_", [["Craft.cauldron", 0]]],
        ["quest_", [["quests.enabled", 1]]],
        ["selector_", [["BiomeItems.enabled", 0]]],
        ["buff_expand", [["Obby.enabled", 0]]],
        ["obby_", [["Obby.enabled", 0]]]]
    ; recorded when the user wants them, never needed (the tasks work without)
    static CalOptional := ["cauldron_result_2", "cauldron_craft", "fisher_leave", "fisher_shop_close", "stella_dialog", "daily_claim", "daily_close", "daily_quests_open"]

    static Run(cfg, probes := "") {
        out := []
        P := (key) => (probes is Map && probes.Has(key)) ? probes[key] : ""
        add := (id, name, level, detail, fix := "") => out.Push({id: id, name: name, level: level, detail: detail, fix: fix})
        ; call a probe (own or default); -> {ok, v}
        call := (key, def, args*) => SetupCheck._Call(P(key), def, args*)

        ; ---- Roblox window, size ------------------------------------------
        h := call("hwnd", () => Roblox.Hwnd())
        open := h.ok && h.v ? true : false
        if !h.ok
            add("roblox", "Roblox is open", "info", "could not look for the Roblox window")
        else if !open
            add("roblox", "Roblox is open", "warn", "Roblox is not running", "Open Roblox and join your server before you press F1")
        else
            add("roblox", "Roblox is open", "ok", "the Roblox window was found")

        if !open {
            add("size", "Roblox screen size", "info", "skipped: Roblox is not open")
        } else {
            c := call("clientOk", () => Roblox.ClientOk())
            st := call("sizeText", () => Screen.SizeText())
            vf := call("verified", () => Screen.Verified())
            sz := st.ok ? st.v : "unknown size"
            if !c.ok
                add("size", "Roblox screen size", "info", "could not read the Roblox window size")
            else if (c.v = "notfs")
                add("size", "Roblox screen size", "fail", "the Roblox window can't be used" (Roblox.Problem != "" ? ": " Roblox.Problem : ""), "Restore the Roblox window and keep it on the screen, or press F11 for fullscreen")
            else if (c.v != "ok")
                add("size", "Roblox screen size", "info", "skipped: Roblox is not open")
            else if (vf.ok && vf.v)
                add("size", "Roblox screen size", "ok", (Roblox.Windowed ? "windowed" : "fullscreen") " at " sz ", a size the macro was tested at")
            else
                add("size", "Roblox screen size", "warn", (Roblox.Windowed ? "windowed" : "fullscreen") " at " sz ": " Screen.NotTestedNote
                    , (Roblox.Windowed ? "If something misbehaves, size the Roblox window to one of: " : "If something misbehaves, switch Windows to one of: ") Screen.TestedText())
        }

        ; ---- Windows scale, HDR -------------------------------------------
        sc := call("scale", () => Screen.ScaleAt())
        if !sc.ok || !IsNumber(sc.v)
            add("scale", "Windows display scale", "info", "could not read the display scale")
        else
            add("scale", "Windows display scale", "ok", "Windows display scale is " Round(sc.v) "%")
        hd := call("hdr", () => Screen.HdrOn())
        if (!hd.ok || hd.v = "")
            add("hdr", "HDR", "info", "could not tell whether HDR is on")
        else if (hd.v = 1)
            add("hdr", "HDR", "info", "HDR is on: this works on most PCs", "If fishing or Memory Match misbehave, try turning HDR off in Windows display settings")
        else
            add("hdr", "HDR", "ok", "HDR is off")

        ; ---- Windows' text recognizer (OCR language) --------------------------
        SetupCheck._OcrRow(call("ocr", () => Ocr.EngineInfo()), add)

        ; ---- the macro's folder: a real, writable one ----------------------------
        rt := call("root", () => A_ScriptDir)
        tp := call("temp", () => SetupCheck._LongPath(A_Temp))
        wr := call("writable", (dir) => SetupCheck._Writable(dir), rt.ok ? rt.v : "")
        SetupCheck._FolderRow(rt.ok ? rt.v : "", tp.ok ? tp.v : "", wr.ok ? wr.v : "", add)

        ; ---- Roblox logs --------------------------------------------------
        la := call("logAge", () => SetupCheck._LogAge())
        if !la.ok
            add("logs", "Roblox logs", "info", "could not read the Roblox log folder")
        else if (la.v = "")
            add("logs", "Roblox logs", "warn", "no Roblox log was found (the macro reads biome and aura changes from it)"
                , "Start Roblox once, then check again. Logs live in %LOCALAPPDATA%\Roblox\logs")
        else if (open && IsNumber(la.v) && la.v > SetupCheck.LogFreshSec)
            add("logs", "Roblox logs", "warn", "the newest Roblox log was last written " SetupCheck._Ago(la.v) " ago while Roblox is open"
                , "Restart Roblox so it writes a fresh log")
        else if open
            add("logs", "Roblox logs", "ok", "the Roblox log is readable and recent (" SetupCheck._Ago(la.v) " ago)")
        else
            add("logs", "Roblox logs", "ok", "a Roblox log was found (last written " SetupCheck._Ago(la.v) " ago)")
        ; the macro lists this folder every second (LogWatch.PickLog): with
        ; thousands of old logs every tick is slow and tasks start late (a
        ; tester, 2026-12-07)
        lc := call("logCount", () => SetupCheck._LogCount())
        if (lc.ok && IsNumber(lc.v) && lc.v > SetupCheck.LogManyFiles)
            add("logcount", "Roblox log folder", "warn", lc.v " old log files are in the Roblox log folder; the macro looks through it every second, so it runs slow"
                , "Close Roblox, then delete the files in %LOCALAPPDATA%\Roblox\logs")

        ; ---- private server link (never printed) ---------------------------
        link := IsObject(cfg) ? Trim(String(cfg.Get("General.privateServer", ""))) : ""
        if (link = "") {
            add("private", "Private server link", "warn", "no private server link is set, so auto-rejoin cannot work"
                , "Paste your private server link in Settings (General)")
        } else {
            po := call("privateOk", (l) => RecoveryTask.LinkOk(l), link)
            if (po.ok && !po.v)
                add("private", "Private server link", "warn", "a private server link is set, but it does not look like a roblox.com link"
                    , "Copy the link again from your private server's page on roblox.com")
            else
                add("private", "Private server link", "ok", "a private server link is set")
        }

        ; ---- walks: VIP routes without VIP stop short (tester 2026-11-24) ----
        SetupCheck._WalkRow(cfg, add)

        SetupCheck._PotionRow(cfg, add)

        ; ---- Discord webhooks (never printed) ------------------------------
        hooks := []
        try hooks := cfg.Webhooks()
        total := 0, good := 0
        if (hooks is Array) {
            for w in hooks {
                if !(w is Map) || !w.Has("enabled") || !w["enabled"]
                    continue
                total++
                if UiLogic.IsWebhookUrl(w.Has("url") ? w["url"] : "")
                    good++
            }
        }
        if (total = 0)
            add("webhooks", "Discord webhooks", "info", "no Discord webhook is turned on (optional: it sends you updates)")
        else if (good < total)
            add("webhooks", "Discord webhooks", "warn", good " of " total " enabled webhooks have a valid-looking address"
                , "Open Settings and paste the webhook address again (Discord: channel settings, Integrations, Webhooks)")
        else
            add("webhooks", "Discord webhooks", "ok", good . (good = 1 ? " webhook is" : " webhooks are") . " turned on with a valid-looking address")

        ; ---- calibration ----------------------------------------------------
        cm := call("calMissing", () => SetupCheck._CalMissing())
        if !cm.ok || !(cm.v is Array)
            add("calibration", "Calibration", "info", "could not read the calibration")
        else
            SetupCheck._CalRow(cfg, cm.v, add)
        ; no preset made at this display: the nearest one is in use
        pf := call("calPreset", () => Calibrate.PresetFit)
        if (pf.ok && IsObject(pf.v) && pf.v.HasProp("fit"))
            add("preset", "Calibration preset", pf.v.fit = "scaled" ? "info" : "warn", Calibrate.FitNote(pf.v)
                , "Help > Calibrate: check the steps your features use, or record your own")

        ; ---- focus stealers --------------------------------------------------
        found := []
        for n in SetupCheck.FocusStealers {
            r := call("procs", (nm) => ProcessExist(nm) ? true : false, n)
            if (r.ok && r.v)
                found.Push(n)
        }
        if (found.Length = 0) {
            add("focus", "Apps that steal focus", "ok", "none of the known focus-stealing apps are running")
        } else {
            det := ""
            for n in found {
                k := StrLower(n)
                txt := SetupCheck.StealerText.Has(k) ? SetupCheck.StealerText[k] : n " can pull focus away from Roblox; close it"
                det .= (det = "" ? "" : "; ") . txt
            }
            add("focus", "Apps that steal focus", "warn", det, "Close it before you press F1; the macro pauses when Roblox loses focus")
        }

        ; ---- laptop lid: shut = asleep = nothing runs ----------------------------
        lid := call("lid", () => SetupCheck.Lid())
        if (lid.ok && IsObject(lid.v) && lid.v.has) {
            if (lid.v.ac = "")
                add("lid", "Closing the laptop lid", "info", "could not read what closing the lid does")
            else if (lid.v.ac = 0)
                add("lid", "Closing the laptop lid", "ok", "closing the lid does nothing while plugged in")
            else
                add("lid", "Closing the laptop lid", "warn", SetupCheck.LidWarning(lid.v)
                    , "Windows Settings: search for lid, open the lid setting and pick Do nothing for Plugged in")
        }

        ; ---- AutoHotkey --------------------------------------------------------
        av := call("ahkVersion", () => A_AhkVersion)
        if (!av.ok || av.v = "")
            add("ahk", "AutoHotkey version", "info", "could not read the AutoHotkey version")
        else if (VerCompare(av.v, SetupCheck.MinAhk) >= 0)
            add("ahk", "AutoHotkey version", "ok", "AutoHotkey " av.v)
        else
            add("ahk", "AutoHotkey version", "fail", "AutoHotkey " av.v " is too old (needs " SetupCheck.MinAhk " or newer)"
                , "Install the latest AutoHotkey v2 from autohotkey.com")

        ; ---- reels paused (the slow-PC warning fired this session) ----------------
        rp := call("reelPause", () => ReelPause.Last)
        if (rp.ok && IsObject(rp.v) && rp.v.HasProp("n"))
            add("reels", "Reels paused on this PC", "warn", "your PC paused during " rp.v.n " of " rp.v.of " fishing reels (longest " rp.v.longest " ms), which can lose fish"
                , "Try: " (rp.v.HasProp("advice") ? rp.v.advice : ReelPause.Advice("")))

        ; ---- live read ----------------------------------------------------------
        fr := call("front", () => WinActive("ahk_exe " Roblox.Exe) ? 1 : 0)
        if !(open && fr.ok && fr.v) {
            add("live", "Reading your screen", "info", "skipped: Roblox is not in front (click Roblox, then check again)")
        } else {
            rt := call("rollText", () => SetupCheck._ReadRoll())
            if !rt.ok
                add("live", "Reading your screen", "info", "could not try reading the screen")
            else if RegExMatch(String(rt.v), SetupCheck.RollRe)
                add("live", "Reading your screen", "ok", "the macro can read your screen (it read the Roll button)")
            else
                add("live", "Reading your screen", "warn", "the macro could not read the Roll button on your screen"
                    , "Close anything covering the game, and check HDR, the Windows scale and that Roblox is fullscreen")
        }
        return out
    }

    ; "" or why closing this laptop's lid stops the macro. The macro keeps an
    ; awake PC from sleeping (App.KeepAwake); the lid goes past that.
    static LidWarning(lid) {
        if !(IsObject(lid) && lid.has && IsInteger(lid.ac) && lid.ac != 0)
            return ""
        return "closing the lid puts this PC to sleep or turns it off, and the macro stops"
    }

    ; -> {has: 0/1, ac: 0 nothing | 1 sleep | 2 hibernate | 3 shut down | ""}
    ; for the plugged-in power plan in use.
    static Lid() {
        out := {has: 0, ac: ""}
        try {
            caps := Buffer(256, 0)                  ; SYSTEM_POWER_CAPABILITIES
            if !DllCall("powrprof\GetPwrCapabilities", "ptr", caps, "char")    ; BOOLEAN
                return out
            out.has := NumGet(caps, 2, "uchar") ? 1 : 0     ; LidPresent
            if !out.has
                return out
            buttons := SetupCheck._Guid("{4f971e89-eebd-4455-a8de-9e59040e7347}")
            close := SetupCheck._Guid("{5ca83367-6e45-459f-a27b-476b1d01c936}")
            if DllCall("powrprof\PowerGetActiveScheme", "ptr", 0, "ptr*", &plan := 0, "uint")
                return out
            r := DllCall("powrprof\PowerReadACValueIndex", "ptr", 0, "ptr", plan
                , "ptr", buttons, "ptr", close, "uint*", &v := 0, "uint")
            DllCall("LocalFree", "ptr", plan, "ptr")
            if (r = 0 && v <= 3)
                out.ac := v
        }
        return out
    }

    static _Guid(s) {
        b := Buffer(16, 0)
        DllCall("ole32\CLSIDFromString", "wstr", s, "ptr", b)
        return b
    }

    static Summary(results) {
        ok := 0, warn := 0, fail := 0
        for r in results {
            if (r.level = "ok")
                ok++
            else if (r.level = "warn")
                warn++
            else if (r.level = "fail")
                fail++
        }
        return ok . " ok, " . warn . (warn = 1 ? " warning, " : " warnings, ") . fail . (fail = 1 ? " problem" : " problems")
    }

    static Report(results) {
        tag := Map("ok", "[ OK ]", "warn", "[WARN]", "fail", "[FAIL]", "info", "[INFO]")
        s := "Setup check: " SetupCheck.Summary(results) "`r`n`r`n"
        for r in results {
            s .= (tag.Has(r.level) ? tag[r.level] : "[ ?? ]") " " r.name ": " r.detail "`r`n"
            if (r.level != "ok" && r.fix != "")
                s .= "        What to do: " r.fix "`r`n"
        }
        return s
    }

    ; ---- helpers --------------------------------------------------------------

    ; -> {ok, v}; a missing probe uses def; a throwing probe gives ok false.
    static _Call(fn, def, args*) {
        try {
            return {ok: true, v: IsObject(fn) ? fn(args*) : def(args*)}
        } catch Any {
            return {ok: false, v: ""}
        }
    }

    static _Ago(sec) {
        sec := Round(sec)
        return sec < 90 ? sec " s" : sec < 5400 ? Round(sec / 60) " min" : Round(sec / 3600, 1) " h"
    }

    ; seconds since the newest Roblox *_Player_* log was written, "" = none
    static LogManyFiles := 300
    static _LogCount() {
        n := 0
        Loop Files, EnvGet("LOCALAPPDATA") "\Roblox\logs\*.log", "F"
            n++
        return n
    }

    static _LogAge() {
        dir := EnvGet("LOCALAPPDATA") "\Roblox\logs"
        p := LogWatch.PickLog(dir)
        if (p = "")
            return ""
        return Max(0, DateDiff(A_Now, FileGetTime(p, "M"), "Seconds"))
    }

    ; calibration step ids that have no recording and need one (a step
    ; found on screen by the macro, lib\AutoCal.ahk, needs none)
    static _CalMissing() {
        miss := []
        for st in Calibrate.Steps() {
            if !Calibrate.Ready(st["id"])
                miss.Push(st["id"])
        }
        return miss
    }

    ; the Roll button box, as the tasks read it (design px; Screen maps it)
    static _ReadRoll() {
        if (Roblox.ClientOk() != "ok")
            return ""
        b := SetupCheck.RollBox
        return Screen.WithMode(SetupCheck.RollMode(), () => Ocr.Read(b.x, b.y, b.w, b.h, 1))
    }

    ; Windows reads text only in the languages it has installed (Ocr._Engine).
    static OcrFix := "Windows Settings > Time & language > Language & region > Add a language > English (United States), then restart the macro"
    static _OcrRow(oc, add) {
        if !(oc.ok && IsObject(oc.v) && oc.v.HasProp("tag"))
            add("ocr", "Reading game text", "info", "could not check Windows' text recognizer")
        else if (oc.v.tag = "")
            add("ocr", "Reading game text", "fail", "Windows has no text recognizer (OCR) installed, so the macro cannot read any text in the game", SetupCheck.OcrFix)
        else if !oc.v.english
            add("ocr", "Reading game text", "warn", "Windows has no English text recognizer: the macro reads the game with the " oc.v.tag " one, which misreads some English words", SetupCheck.OcrFix)
        else
            add("ocr", "Reading game text", "ok", "Windows' English text recognizer (" oc.v.tag ") is installed")
    }

    ; Pure: the macro folder row. Run from a temporary folder (a zip opened
    ; in Explorer / 7-Zip / WinRAR, not extracted: Windows deletes it, and
    ; the rest of the zip is missing), or a folder Windows will not let it
    ; write (Program Files, a read-only copy, Controlled folder access): the
    ; settings, calibration and logs are lost. writable "" = unknown.
    static _FolderRow(root, temp, writable, add) {
        r := StrLower(RTrim(String(root), "\/")) "\", t := StrLower(RTrim(String(temp), "\/")) "\"
        if (root = "")
            return add("folder", "Macro folder", "info", "could not check the macro's folder")
        if ((t != "\" && SubStr(r, 1, StrLen(t)) = t) || InStr(r, ".zip\"))
            return add("folder", "Macro folder", "fail", "the macro runs from inside a zip or a temporary folder: settings and calibration are lost when it closes"
                , "Right-click the zip, Extract All, and start the macro from the extracted folder")
        if (writable != "" && !writable)
            return add("folder", "Macro folder", "fail", "Windows does not let the macro save files in its folder (settings, calibration and logs are not kept)"
                , "Move the macro folder somewhere of your own, e.g. C:\Games\MoontideMacro (not Program Files); if Windows Security's Controlled folder access is on, allow AutoHotkey")
        if InStr(r, "\onedrive")
            return add("folder", "Macro folder", "info", "the macro folder is inside OneDrive, which can hold files while it syncs"
                , "If settings ever fail to save, move the macro folder out of OneDrive")
        add("folder", "Macro folder", "ok", writable = "" ? "the macro runs from a normal folder" : "the macro can save its settings and logs")
    }

    ; true when a file can be made and deleted in dir
    static _Writable(dir) {
        if (dir = "")
            return ""
        p := RTrim(dir, "\/") "\.moontide_write_check"
        try {
            f := FileOpen(p, "w"), f.Write("x"), f.Close()
            FileDelete(p)
            return true
        } catch {
            try FileDelete(p)
            return false
        }
    }

    static _LongPath(p) {
        buf := Buffer(2048, 0)
        n := DllCall("GetLongPathNameW", "Str", p, "Ptr", buf, "UInt", 1024, "UInt")
        return (n > 0 && n < 1024) ? StrGet(buf) : p
    }

    ; The shipped walks were recorded with the VIP gamepass (faster walking).
    ; Without it they stop short of the fisher and the fishing spot.
    static _WalkRow(cfg, add) {
        if !(IsObject(cfg) && HasMethod(cfg, "Get"))
            return
        own := 0
        try {
            r := cfg.Data("routes")
            for k in ["sell_to_fisher", "fisher_to_fishing"]
                if (r.Has(k) && r[k] is Map && r[k].Has("steps") && r[k]["steps"] is Array && r[k]["steps"].Length)
                    own++
        }
        if (own = 2)
            add("walks", "Walks", "ok", "your own recorded walks to the Fisher and back are used")
        else if cfg.Get("General.vip", 1)
            add("walks", "Walks", "info", "VIP gamepass routes are on: the walks expect the VIP gamepass's faster walking"
                , "If you don't own the VIP gamepass in Sol's RNG, untick VIP gamepass routes (Settings page), or the walks stop short of the fishing spot")
        else
            add("walks", "Walks", "ok", "standard walks (no VIP gamepass)")
    }

    static PotionIssues := Map("unknown", "not on the Potions page", "locked", "locked"
        , "no_desc", "no description", "desc_not_unique", "description matches another potion"
        , "never_use", "never used by the macro", "never_use_prefix", "never used by the macro"
        , "bad_qty", "no amount", "zero_biome", "per biome is 0", "zero_day", "per day is 0", "zero_run", "per run is 0")

    ; Will a rare biome pop potions? By default none are set, and a potion
    ; without a description is skipped: players found out after the biome.
    static _PotionRow(cfg, add) {
        list := "", safety := ""
        try {
            d := cfg.Data("biomes")
            if (d is Map && d.Has("biomes") && d["biomes"] is Array)
                list := d["biomes"]
            safety := PotionSafety.ForCheck(cfg.Data("potions"))
        }
        if !IsObject(list) || !IsObject(safety)
            return
        configured := false, empty := "", bad := []
        for b in list {
            if !(b is Map && b.Has("name") && b["name"] is String)
                continue
            biome := Biomes.Find(cfg, b["name"])
            if !biome["potions"].Length {
                if biome["rare"]
                    empty .= (empty = "" ? "" : ", ") b["name"]
                continue
            }
            configured := true
            if !biome["rare"] {
                bad.Push(b["name"] " has potions but is not marked rare")
                continue
            }
            for entry in biome["potions"] {
                id := ""
                if (entry is Map)
                    id := entry.Has("id") ? entry["id"] : entry.Has("name") ? entry["name"] : ""
                qty := (entry is Map && entry.Has("qty")) ? entry["qty"] : ""
                if (qty is String && RegExMatch(Trim(qty), "i)^(all|max)$"))
                    qty := 100
                issue := safety.BiomeSetupIssue(id, qty)
                if (issue != "")
                    bad.Push(b["name"] ": " id " (" (SetupCheck.PotionIssues.Has(issue) ? SetupCheck.PotionIssues[issue] : issue) ")")
            }
        }
        fix := "Potions page: add potions to each rare biome, unlock them and give each one a description"
        if !configured {
            add("potions", "Rare biome potions", "info", "no biome has potions set, so a rare biome pops nothing (fine if you don't want that)", fix)
            return
        }
        det := ""
        for t in bad {
            if (A_Index > 4) {
                det .= "; +" (bad.Length - 4) " more"
                break
            }
            det .= (det = "" ? "" : "; ") t
        }
        if (empty != "")
            det .= (det = "" ? "" : "; ") "no potion set for " empty
        if (det != "")
            add("potions", "Rare biome potions", "warn", det, fix)
        else
            add("potions", "Rare biome potions", "ok", "every rare biome has potions ready to use")
    }

    static _CalRow(cfg, missing, add) {
        if (missing.Length = 0) {
            add("calibration", "Calibration", "ok", "every calibration point is recorded")
            return
        }
        needed := [], other := 0
        for id in missing {
            if SetupCheck._CalNeeded(cfg, id)
                needed.Push(id)
            else
                other++
        }
        if (needed.Length > 0) {
            list := ""
            for id in needed {
                if (A_Index > 4) {
                    list .= ", +" (needed.Length - 4) " more"
                    break
                }
                list .= (list = "" ? "" : ", ") id
            }
            add("calibration", "Calibration", "warn", needed.Length " calibration point" (needed.Length = 1 ? "" : "s")
                " needed by the features you turned on " (needed.Length = 1 ? "is" : "are") " missing (" list ")"
                , "Open the Calibrate page and record the missing points, or apply the preset it picks for your screen")
        } else {
            add("calibration", "Calibration", "info", other " calibration point" (other = 1 ? " is" : "s are")
                " not recorded; none is needed by the features you turned on")
        }
    }

    ; the step is needed by a feature that is switched on
    static _CalNeeded(cfg, id) {
        if (id = "notify_rect") {
            try return cfg.Get("quests.enabled", 1) || (!cfg.Get("Craft.timer", 0)
                && (cfg.Get("Craft.enabled", 1) || cfg.Get("Craft.daily", 0) || cfg.Get("Craft.cauldron", 0) || cfg.Get("Craft.gear", 0)))
            return false
        }
        for o in SetupCheck.CalOptional {
            if (o = id)
                return false
        }
        for row in SetupCheck.CalNeeds {
            p := row[1]
            if (SubStr(id, 1, StrLen(p)) != p)
                continue
            for kv in row[2] {
                v := kv[2]
                try v := cfg.Get(kv[1], kv[2])
                if v
                    return true
            }
            return false
        }
        return false
    }
}
