#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\..\Scheduler.ahk
#Include %A_LineFile%\..\..\Input.ahk
#Include %A_LineFile%\..\..\Pixel.ahk
#Include %A_LineFile%\..\..\Roblox.ahk
; ---------------------------------------------------------------------------
; FishLogic: shared pieces for lib\tasks\Fishing.ahk and Sell.ahk.
;
;   - Data check: FishLogic.Missing(coords, routes) lists every key the tasks
;     read from data\coords.json / data\routes.json that is absent or the wrong
;     shape (paths like "coords.fishing.rod"). Tasks refuse to start on any.
;   - Pure minigame decision: FishLogic.ShouldClick(rows, stride, bar, tol,
;     advanced, thresholdPx, extendTol := 10). `rows` = Array of Arrays of
;     sampled colors (one Array per sampled y, samples `stride` px apart).
;       normal:   click when the bar color is in NO row (bar left the zone).
;       advanced: use rows[1] only; click when the bar is missing or its first
;                 contiguous run is narrower than thresholdPx.
;     No screen access: tests inject the samples.
;   - StripGrab.Rows: one BitBlt for the whole strip (the minigame needs
;     hundreds of samples per pass; PixelGetColor is ~5 ms per pixel).
;     Single points (bite pixel, shop-loaded) and the small sell-menu grids
;     use Pixel.Is / Pixel.Get so Pixel._getter fakes work.
;   - Deps: tasks take an optional deps object {io, roblox, now, wheel, grab,
;     log} so tests never touch the game. Defaults are the real ones.
;
; SETTINGS (settings.ini [General]; defaults live in Config.IniDefaults and are
; read ONLY through FishLogic.Settings / FishLogic.SellEvery)
;   sellEvery            15   fishing catches between sells (clamped to >= 1;
;                             not a whole number -> 15)
;   vip                  1    1 = the VIP sell walk, 0 = the slower non-VIP one
;   sellAll              1    1 = Sell All button (one round), 0 = sell selected
;   advancedFishing      0    1 = bar-width minigame detection (legacy only)
;   legacyReel           0    1 = FishSol's "click when the bar colour is
;                             gone" minigame; 0 = arrow controller (ReelScan)
;   advancedThreshold    20   px; click when the bar is narrower
;   fishingFailsafeSec   31   re-cast clicks after this long without a bite
;   pathingFailsafeSec   61   give up, reset and re-path (forces a sell run)
;   repathOnStart        1    App.Start sets state.needRepath so the first task
;                             is Sell (reset, walk to the fisher, sell, walk back)
;   (a key missing from an older settings.ini falls back to the same values;
;   the failsafe seconds fall back to data\coords.json.)
; ---------------------------------------------------------------------------

class StripGrab {
    ; One BitBlt of the bounding box of the rows `ys` over x1..x2, then the
    ; requested rows are read from the buffer. PixelGetColor per pixel costs
    ; milliseconds each (measured ~5.6 ms), a strip scan has to be one copy.
    ; -> Array (one entry per y in `ys`) of Arrays of 0xRRGGBB, x1, x1+stride...
    ; x1, x2, ys, stride are DESIGN px (2560x1440): off that size every
    ; sample is read at its Screen-mapped pixel (nearest), so callers keep
    ; their design geometry, counts and strides. At 2560x1440: unchanged.
    static Rows(x1, x2, ys, stride := 1) {
        if Screen.IsIdentity()
            return StripGrab._Blit(x1, x2, ys, stride)
        m := StripGrab.Map(x1, x2, ys, stride)
        return StripGrab._Blit(m.xs[1], m.xs[m.xs.Length], m.ys, 1, m.xs)
    }

    ; Design samples -> screen px: {xs: one per column, ys: one per row}.
    static Map(x1, x2, ys, stride := 1) {
        sx := [], sy := []
        x := x1
        while (x <= x2) {
            sx.Push(Screen.X(x))
            x += stride
        }
        for y in ys
            sy.Push(Screen.Y(y))
        return {xs: sx, ys: sy}
    }

    ; Screen px. cols (optional): the absolute screen xs to read in each row
    ; instead of x1, x1+stride...
    static _Blit(x1, x2, ys, stride := 1, cols := "") {
        y1 := ys[1], y2 := ys[1]
        for y in ys {
            y1 := Min(y1, y)
            y2 := Max(y2, y)
        }
        w := x2 - x1 + 1
        h := y2 - y1 + 1
        hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
        if !hdc
            throw OSError("StripGrab: GetDC failed")
        mdc := 0, hbm := 0, old := 0
        try {
            mdc := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
            bi := Buffer(40, 0)
            NumPut("UInt", 40, bi, 0)
            NumPut("Int", w, bi, 4)
            NumPut("Int", -h, bi, 8)            ; negative = top-down rows
            NumPut("UShort", 1, bi, 12)
            NumPut("UShort", 32, bi, 14)
            pBits := 0
            hbm := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0, "Ptr*", &pBits, "Ptr", 0, "UInt", 0, "Ptr")
            if (!mdc || !hbm || !pBits)
                throw OSError("StripGrab: could not create the capture buffer")
            old := DllCall("SelectObject", "Ptr", mdc, "Ptr", hbm, "Ptr")
            if !DllCall("BitBlt", "Ptr", mdc, "Int", 0, "Int", 0, "Int", w, "Int", h
                , "Ptr", hdc, "Int", x1, "Int", y1, "UInt", 0x00CC0020)
                throw OSError("StripGrab: BitBlt failed")
            out := []
            for y in ys {
                row := []
                off := (y - y1) * w * 4
                if IsObject(cols) {
                    for cx in cols
                        row.Push(NumGet(pBits, off + (cx - x1) * 4, "UInt") & 0xFFFFFF)
                } else {
                    x := 0
                    while (x < w) {
                        row.Push(NumGet(pBits, off + x * 4, "UInt") & 0xFFFFFF)
                        x += stride
                    }
                }
                out.Push(row)
            }
            return out
        } finally {
            if (mdc && old)
                DllCall("SelectObject", "Ptr", mdc, "Ptr", old)
            if hbm
                DllCall("DeleteObject", "Ptr", hbm)
            if mdc
                DllCall("DeleteDC", "Ptr", mdc)
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
        }
    }
}

; One copy of the screen, read as often as wanted. A BitBlt of the desktop
; costs ~16 ms whatever its size (2 x 2 px as much as 2560 x 1440, measured
; live 2026-11-06: it waits for the compositor), so a tick of many readers
; takes one (Hold) and they all read it; Let ends that. Not held, each Call
; copies the screen anew. Call as StripGrab.Rows.
class ScreenFrame {
    _w := 0, _h := 0, _bits := 0, _mdc := 0, _hbm := 0, _old := 0
    Held := false

    __Delete() => this._Free()

    Hold() {
        this._Take()
        this.Held := true
    }

    Let() => this.Held := false

    Call(x1, x2, ys, stride := 1) {
        if !this.Held
            this._Take()
        if !Screen.IsIdentity()
            return this._Mapped(x1, x2, ys, stride)
        for y in ys
            if (y < 0 || y >= this._h || x1 < 0 || x2 >= this._w)
                return StripGrab.Rows(x1, x2, ys, stride)
        out := [], p := this._bits, line := this._w * 4, step := stride * 4
        n := (x2 - x1) // stride + 1
        for y in ys {
            row := []
            row.Capacity := n
            off := y * line + x1 * 4
            Loop n {
                row.Push(NumGet(p, off, "UInt") & 0xFFFFFF)
                off += step
            }
            out.Push(row)
        }
        return out
    }

    ; Design samples read at their Screen-mapped pixels of the held copy
    ; (the copy is the primary monitor; a client off it -> StripGrab.Rows).
    _Mapped(x1, x2, ys, stride) {
        m := StripGrab.Map(x1, x2, ys, stride)
        if (m.xs[1] < 0 || m.xs[m.xs.Length] >= this._w)
            return StripGrab.Rows(x1, x2, ys, stride)
        for sy in m.ys
            if (sy < 0 || sy >= this._h)
                return StripGrab.Rows(x1, x2, ys, stride)
        out := [], p := this._bits, line := this._w * 4
        for sy in m.ys {
            row := []
            row.Capacity := m.xs.Length
            base := sy * line
            for sx in m.xs
                row.Push(NumGet(p, base + sx * 4, "UInt") & 0xFFFFFF)
            out.Push(row)
        }
        return out
    }

    _Take() {
        w := DllCall("GetSystemMetrics", "Int", 0, "Int"), h := DllCall("GetSystemMetrics", "Int", 1, "Int")
        hdc := DllCall("GetDC", "Ptr", 0, "Ptr")
        if !hdc
            throw OSError("ScreenFrame: GetDC failed")
        try {
            if (w != this._w || h != this._h || !this._bits)
                this._Alloc(hdc, w, h)
            if !DllCall("BitBlt", "Ptr", this._mdc, "Int", 0, "Int", 0, "Int", w, "Int", h
                , "Ptr", hdc, "Int", 0, "Int", 0, "UInt", 0x00CC0020)
                throw OSError("ScreenFrame: BitBlt failed")
        } finally
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", hdc)
    }

    _Alloc(hdc, w, h) {
        this._Free()
        this._mdc := DllCall("CreateCompatibleDC", "Ptr", hdc, "Ptr")
        bi := Buffer(40, 0)
        NumPut("UInt", 40, bi, 0)
        NumPut("Int", w, bi, 4)
        NumPut("Int", -h, bi, 8)                ; negative = top-down rows
        NumPut("UShort", 1, bi, 12)
        NumPut("UShort", 32, bi, 14)
        pBits := 0
        this._hbm := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0, "Ptr*", &pBits, "Ptr", 0, "UInt", 0, "Ptr")
        if (!this._mdc || !this._hbm || !pBits) {
            this._Free()
            throw OSError("ScreenFrame: could not create the capture buffer")
        }
        this._old := DllCall("SelectObject", "Ptr", this._mdc, "Ptr", this._hbm, "Ptr")
        this._bits := pBits, this._w := w, this._h := h
    }

    _Free() {
        if (this._mdc && this._old)
            DllCall("SelectObject", "Ptr", this._mdc, "Ptr", this._old)
        if this._hbm
            DllCall("DeleteObject", "Ptr", this._hbm)
        if this._mdc
            DllCall("DeleteDC", "Ptr", this._mdc)
        this._mdc := 0, this._hbm := 0, this._old := 0, this._bits := 0, this._w := 0, this._h := 0
    }
}

class FishLogic {
    ; Dotted paths read by the tasks. P = [x, y] point, R = [x1, y1, x2, y2].
    static CoordsScalar := [
        "fishing.rodPreMs", "fishing.rodSettleMs", "fishing.bite.color", "fishing.bite.tol",
        "fishing.bite.pollMs", "fishing.parkSettleMs",
        "fishing.strip.x1", "fishing.strip.x2", "fishing.strip.stride", "fishing.strip.tol",
        "fishing.advanced.y", "fishing.advanced.x1", "fishing.advanced.x2", "fishing.advanced.stride",
        "fishing.advanced.tol", "fishing.advanced.extendTol", "fishing.advanced.thresholdPx",
        "fishing.advanced.afterClickMs",
        "fishing.minigameCapMs", "fishing.minigamePollMs", "fishing.afterMinigameMs",
        "fishing.closePreMs", "fishing.afterCloseMs",
        "fishing.failsafe.fishingSec", "fishing.failsafe.pathingSec", "fishing.failsafe.gapMs",
        "sell.dailyReward.stride", "sell.dailyReward.color", "sell.dailyReward.tol",
        "sell.dailyReward.maxTries", "sell.dailyReward.gapMs",
        "sell.camera.wheelUp", "sell.camera.wheelDown", "sell.camera.wheelGapMs",
        "sell.camera.pauseMs", "sell.camera.afterMs",
        "sell.dialog.aClicks", "sell.dialog.aGapMs", "sell.dialog.aAfterMs",
        "sell.dialog.bPreMs", "sell.dialog.bAfterMs",
        "sell.loop.maxRounds", "sell.loop.startDelayMs", "sell.loop.itemPreMs", "sell.loop.itemPostMs",
        "sell.loop.optionPreMs", "sell.loop.optionPostMs",
        "sell.loop.loaded.color", "sell.loop.loaded.tol", "sell.loop.loaded.timeoutMs",
        "sell.loop.loaded.pollMs", "sell.loop.loaded.closePreMs",
        "sell.loop.afterLoadMs", "sell.loop.confirmPreMs", "sell.loop.confirmPostMs",
        "sell.loop.more.stride", "sell.loop.more.color", "sell.loop.more.tol",
        "sell.closePreMs", "sell.closePostMs",
        "fishing.reel.x1", "fishing.reel.x2", "fishing.reel.stride", "fishing.reel.pollMs",
        "fishing.reel.leadMs", "fishing.reel.aim", "fishing.reel.clickGapMs",
        "fishing.reel.arrowY", "fishing.reel.barY", "fishing.fishButton.waitMs",
        "fishing.fishButton.pollMs", "fishing.fishButton.settleMs", "fishing.panelTitle.word",
        "fishing.reel.endMs", "fishing.result.waitMs", "fishing.result.pollMs"
    ]
    static CoordsPoint := [
        "fishing.rod", "fishing.bite.pixel", "fishing.parkMouse", "fishing.barSample", "fishing.close",
        "sell.dailyReward.claim", "sell.dailyReward.close",
        "sell.dialog.a", "sell.dialog.b",
        "sell.loop.item", "sell.loop.sellAll", "sell.loop.sellSelected",
        "sell.loop.loaded.pixel", "sell.loop.loaded.closeClick", "sell.loop.confirm",
        "sell.close"
    ]
    static CoordsRect := ["sell.dailyReward.rect", "sell.loop.more.rect", "fishing.fishButton.rect", "fishing.panelTitle.rect", "fishing.result.rect"]
    static CoordsList := ["fishing.result.failWords", "fishing.reel.borderYs", "fishing.strip.rows", "fishing.failsafe.clicks", "sell.dailyReward.rows", "sell.loop.more.rows"]
    static RoutePaths := ["vip.toShop", "vip.back", "nonvip.toShop", "nonvip.back"]

    ; -> Array of missing/malformed key paths ("coords.x.y" / "routes.x.y").
    static Missing(coords, routes) {
        out := []
        for p in FishLogic.CoordsScalar {
            v := FishLogic._Dig(coords, p)
            if !(v is Integer || v is Float || (v is String && v != ""))
                out.Push("coords." p)
        }
        for p in FishLogic.CoordsPoint
            if !FishLogic._IsNums(FishLogic._Dig(coords, p), 2)
                out.Push("coords." p)
        for p in FishLogic.CoordsRect
            if !FishLogic._IsNums(FishLogic._Dig(coords, p), 4)
                out.Push("coords." p)
        for p in FishLogic.CoordsList {
            v := FishLogic._Dig(coords, p)
            if !(v is Array) || v.Length = 0
                out.Push("coords." p)
        }
        for p in FishLogic.RoutePaths {
            v := FishLogic._Dig(routes, p)
            if !(v is Array) || v.Length = 0
                out.Push("routes." p)
        }
        return out
    }

    static _Dig(root, path) {
        v := root
        for part in StrSplit(path, ".") {
            if !(v is Map) || !v.Has(part)
                return ""
            v := v[part]
        }
        return v
    }

    static _IsNums(v, n) {
        if !(v is Array) || v.Length != n
            return false
        for item in v
            if !(item is Integer)
                return false
        return true
    }

    ; ---- pure decision ------------------------------------------------------

    ; x positions x1, x1+stride, ... <= x2.
    static Xs(x1, x2, stride) {
        out := []
        x := x1
        while (x <= x2) {
            out.Push(x)
            x += stride
        }
        return out
    }

    static RowHasColor(colors, bar, tol) {
        for c in colors
            if Pixel.Match(c, bar, tol)
                return true
        return false
    }

    ; Width in px of the first run of bar-colored samples: first sample within
    ; `tol`, extended right while within `extendTol`. -1 when no sample matches.
    ; Resolution is `stride` px.
    static BarWidth(colors, stride, bar, tol, extendTol) {
        i := 0
        for idx, c in colors {
            if Pixel.Match(c, bar, tol) {
                i := idx
                break
            }
        }
        if !i
            return -1
        j := i
        while (j < colors.Length && Pixel.Match(colors[j + 1], bar, extendTol))
            j++
        return (j - i) * stride
    }

    static ShouldClick(rows, stride, bar, tol, advanced, thresholdPx, extendTol := 10) {
        if advanced {
            if (rows.Length = 0)
                return true
            w := FishLogic.BarWidth(rows[1], stride, bar, tol, extendTol)
            return w < 0 || w < thresholdPx
        }
        for row in rows
            if FishLogic.RowHasColor(row, bar, tol)
                return false
        return true
    }

    ; ---- screen sampling (Pixel.Is) ------------------------------------------

    ; True when any grid sample (xs x rows) is within tol of color.
    static GridHas(xs, rows, color, tol) => Pixel.AnyIn(xs, rows, color, tol)

    ; Camera zoom (FishSol wheel sequence): wheel up, pause, wheel down, settle.
    ; `cam` = coords sell.camera {wheelUp, wheelDown, wheelGapMs, pauseMs,
    ; afterMs}. Wheel notches go out in chunks of 10 so ctx.ShouldStop() is
    ; honoured. -> false when stopped. Shared by Sell and Craft.
    ; It runs on a CleanupCtx: a preempt between the wheel up (all the way
    ; in = first person) and the wheel down left the camera in first person,
    ; where Roblox pins the cursor like shift lock and every task after it
    ; was skipped (live 2026-11-10 04:09, sell preempted by the obby). A
    ; halt (F3, pause) still stops at once.
    static Zoom(io, ctx, cam) {
        ctx := CleanupCtx(ctx)
        if !FishLogic._Wheel(io, ctx, "up", cam["wheelUp"], cam["wheelGapMs"])
            return false
        if !io.Wait(Lag.Ms(cam["pauseMs"]), ctx)
            return false
        if !FishLogic._Wheel(io, ctx, "down", cam["wheelDown"], cam["wheelGapMs"])
            return false
        return io.Wait(Lag.Ms(cam["afterMs"]), ctx)
    }

    static _Wheel(io, ctx, dir, total, gapMs) {
        left := total
        while (left > 0) {
            if ctx.ShouldStop()
                return false
            n := Min(10, left)
            io.Wheel(dir, n, gapMs)
            left -= n
        }
        return true
    }

    ; ---- input helpers ---------------------------------------------------------

    ; Move, wait pre, click, wait post. -> false when stopped.
    static ClickAt(io, ctx, pt, preMs, postMs) {
        if (IsObject(ctx) && ctx.ShouldStop())
            return false
        io.MoveTo(pt[1], pt[2])
        if !io.Wait(Lag.Ms(preMs), ctx)
            return false
        io.ClickHere()
        return io.Wait(Lag.Ms(postMs), ctx)
    }

    ; Fills any missing deps member with the real implementation.
    static Deps(d) {
        if !IsObject(d)
            d := Object()
        defaults := Map(
            "io", Input._io,
            "roblox", Roblox,
            "now", () => A_TickCount,
            "grab", (x1, x2, ys, stride) => StripGrab.Rows(x1, x2, ys, stride),
            "log", (msg) => 0,
            "webhook", "",
            "trace", ""             ; a ReelTrace (App: logs\reel_trace.log), "" = none
        )
        for name, val in defaults
            if !d.HasOwnProp(name)
                d.DefineProp(name, {value: val})
        return d
    }

    ; >= 1 always: 0 or a negative value would make a sell due before every
    ; catch (sell/fish loop without fishing).
    static SellEvery(cfg) {
        v := cfg.Get("General.sellEvery", 15)
        if !IsInteger(v)
            return 15
        return Max(1, Integer(v))
    }

    ; Sell (= re-path) due: enough catches, or a re-path was requested
    ; (state.needRepath: App.Start, fishing failsafe / false bite).
    ; A trip to the fisher is for selling fish or buying craft potions there:
    ; with fishing and crafting off it only walked there and idled
    ; (hunting only, 2026-10-31).
    static TripWanted(cfg) => (cfg.Get("General.fishing", 1) || cfg.Get("Craft.enabled", 1)) ? true : false

    ; Keep fish (General.keepFish, 2026-11-29, a user's wish): nothing is
    ; ever sold; catches never make a trip due (a re-path still walks).
    static KeepFish(cfg) => cfg.Get("General.keepFish", 0) ? true : false

    static SellDue(state, cfg) {
        if !FishLogic.TripWanted(cfg)
            return false
        if (state.HasProp("needRepath") && state.needRepath)
            return true
        if FishLogic.KeepFish(cfg)
            return false
        ; a sale that waits (rare biome switch, or the retry of an unfinished
        ; one) is not due: FishingTask stops while one is, and would stand idle
        if (FishLogic.RareHold(state, cfg) || (state.HasProp("saleRetryAt") && A_TickCount < state.saleRetryAt))
            return false
        return state.fishLoops >= FishLogic.SellEvery(cfg)
    }

    ; General.rareHoldSell (the player's switch): no sale while a rare biome is up
    static RareHold(state, cfg) => (cfg.Get("General.rareHoldSell", 0) && state.HasProp("rareActive") && state.rareActive) ? true : false

    ; The sampled bar colour must show up in the strip within this long after
    ; the minigame starts, else it was not a real bite (no clicks are sent).
    static BarSeenMs := 1000

    ; Arrow reel: the reel opens with ~1.5 s of "Ready!" where the click bar
    ; covers the fish (no purple yet), so the cyan click bar alone also
    ; counts as "reel is up", and it gets longer to show.
    static ReelSeenMs := 2500
    ; Window for the arrow's speed estimate (ReelDecide).
    static ReelSpeedMs := 80
    ; An older sample than this is from before a pause in the polls: not
    ; used for the speed. Normal polls keep the oldest under ReelSpeedMs +
    ; one gap (the owner's PC: under 80 + 94 ms).
    static ReelStaleMs := 250

    ; Right after the cast the bite pixel must stay white this long to count
    ; as white scenery (a moment of white is the panel animating).
    static BaselineMs := 1200

    ; Consecutive bite polls that must read the bite colour (one-poll
    ; flickers are ignored).
    static BitePolls := 2

    ; Consecutive non-bites (no reel bar) before giving up and re-pathing.
    static NonBiteRepath := 2

    ; All task settings in one place. -> {sellEvery, vip, sellAll, advanced,
    ; threshold, fishingSec, pathingSec}
    static Settings(cfg, coords) {
        fs := coords["fishing"]["failsafe"]
        return {
            sellEvery: FishLogic.SellEvery(cfg),
            vip: cfg.Get("General.vip", 1) ? true : false,
            sellAll: cfg.Get("General.sellAll", 1) ? true : false,
            advanced: cfg.Get("General.advancedFishing", 0) ? true : false,
            legacyReel: cfg.Get("General.legacyReel", 0) ? true : false,
            threshold: cfg.Get("General.advancedThreshold", coords["fishing"]["advanced"]["thresholdPx"]),
            fishingSec: FishLogic._Secs(cfg, "General.fishingFailsafeSec", fs["fishingSec"], FishLogic.MinFishingSec),
            pathingSec: FishLogic._Secs(cfg, "General.pathingFailsafeSec", fs["pathingSec"], FishLogic.MinPathingSec)
        }
    }

    ; The Dashboard's minimums. A hand-edited settings.ini could still say 0
    ; (every cast gives up at once and walks to the shop) or text (review).
    static MinFishingSec := 5
    static MinPathingSec := 10

    ; Whole seconds from key, at least lo; not a number -> def.
    static _Secs(cfg, key, def, lo) {
        v := cfg.Get(key, def)
        if !IsNumber(v)
            v := def
        return Max(lo, Integer(v))
    }

    ; True when every sampled color is pure black (bad capture, e.g. exclusive
    ; fullscreen): the strip must never be trusted then. Empty = black.
    ; ---- reel minigame, 2026 UI (lossless bar captures 2026-10-25) --------
    ; Bar frame y 1030/1055, inside x 1042..1517. The fish is a coloured box
    ; (purple, yellow, ... it changes per fish) that moves on its own; where
    ; the player's click bar covers it, it shows a lighter tint. The click
    ; bar fills from the left in one colour (blue/cyan, it changes with the
    ; light); the white arrow above (solid base line at y 1025, ~27 px wide)
    ; marks its right end. Clicking pushes the arrow right, it drifts left
    ; otherwise. Colours are never hard-coded: the arrow is read from its
    ; white base line, the click bar colour from the bar's left end, and the
    ; fish is the biggest block of colour that is not the click bar's.
    ; The bar's empty part is see-through: black in the dark, a dim grey
    ; over a bright scene (live 1080p SNOWY 2026-11-10: 0x3E4750, brightest
    ; channel 80). Counted as fish, that grey was the biggest block and the
    ; arrow chased it to the bar's end while the fish got away. So a dim,
    ; unsaturated grey (max < 100, channels within 24) is empty too.
    static ReelDark(c) {
        r := (c >> 16) & 0xFF, g := (c >> 8) & 0xFF, b := c & 0xFF
        mx := Max(r, g, b)
        return mx < 70 || (mx < 100 && mx - Min(r, g, b) <= 24)
    }
    ; ReelDark alone is a fixed colour rule, and the see-through part takes
    ; the scene's hue: tan (71,61,37) in HEAVEN, navy (26,51,75) in STARFALL.
    ; Both passed as "fish", the arrow chased the bar's empty end and the
    ; catch drained (HEAVEN 80 % lost, STARFALL 26 %, log 2026-11-15..18).
    ; So the empty part's level is read from the bar itself: the bar right
    ; of the arrow is the empty part (the fish covers less than half of
    ; EmptySpan px), its brightest channel's median (EmptyLevel) + EmptyMargin
    ; is "empty" too. The empty part is the scene dimmed: its brightest
    ; channel stayed under 85 in every biome recorded (night of 2026-11-15),
    ; a fish's is 225+ (251 reels), the click bar's and tints' 170+;
    ; EmptyCap keeps a fish above it
    ; even when the sample was mostly fish. A level from EmptyMinSpan..
    ; EmptySpan px (arrow far right) is less sure: used only when the reel
    ; has no better one (ReelScan's emptyMax).
    static EmptySkip := 24
    static EmptySpan := 200
    static EmptyMinSpan := 40
    static EmptyMargin := 32
    static EmptyCap := 120
    static ReelEmpty(c, emptyMax) {
        r := (c >> 16) & 0xFF, g := (c >> 8) & 0xFF, b := c & 0xFF
        mx := Max(r, g, b)
        return mx < 70 || (mx < 100 && mx - Min(r, g, b) <= 24) || mx <= emptyMax
    }
    ; The empty part's level on the bar row: the median (in steps of 8) of
    ; the brightest channel from m + EmptySkip to the bar's end, rounded up
    ; to its step's top. 0 = no arrow, or less than EmptyMinSpan px to read.
    ; span: the px read.
    static EmptyLevel(barRow, m, x1, stride, &span := 0) {
        span := 0
        if !m
            return 0
        i := Max(1, Ceil((m + FishLogic.EmptySkip - x1) / stride) + 1)
        n := barRow.Length - i + 1
        span := Max(0, n * stride)
        if (span < FishLogic.EmptyMinSpan)
            return 0
        hist := []
        hist.Length := 32
        Loop 32
            hist[A_Index] := 0
        while (i <= barRow.Length) {
            c := barRow[i++]
            hist[(Max((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF) >> 3) + 1]++
        }
        need := (n + 1) // 2, got := 0
        for k, cnt in hist {
            got += cnt
            if (got >= need)
                return k * 8 - 1
        }
        return 255
    }
    ; White: every channel above WhiteMin. FishingTask._ReelUnseen lowers it
    ; for the session when the reel is up but its white border reads dimmer
    ; (a friend's PC, 2026-11-11: the minigame ran, nothing was clicked).
    static WhiteMin := 220
    static ReelWhite(c) => Min((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF) > FishLogic.WhiteMin
    ; Largest single-channel difference. The fish under the click bar can be
    ; very close to the bar's colour: (0,255,255) on (47,255,255) by day,
    ; (75,156,255) on (71,173,255) at night, while the bar itself varies by
    ; at most ~6 per channel along its length.
    static ReelDist(a, b) => Max(Abs(((a >> 16) & 0xFF) - ((b >> 16) & 0xFF)), Abs(((a >> 8) & 0xFF) - ((b >> 8) & 0xFF)), Abs((a & 0xFF) - (b & 0xFF)))
    static ReelFishDiff := 12
    ; The arrow's white base line is ~27 px wide (captures 2026-10-26: 1028..1055
    ; at rest on the far left). Longer white runs on its row are scenery seen
    ; above the bar (snow in SNOWY), never the arrow; at the far left the
    ; arrow sticks out of the strip, so a shorter run touching an end of the
    ; strip is the arrow resting there.
    static ArrowW := 28
    static ArrowMinW := 15
    static ArrowMaxW := 44
    static ArrowEdgeMinW := 8

    ; arrowRow: y 1025 (the arrow's base line); barRow: a row inside the bar.
    ; emptyMax: the empty level learnt earlier in this reel (0 = none), used
    ; when this row has less than EmptySpan px of bar right of the arrow.
    ; -> {m: arrow x (0 = no arrow), p1, p2: fish extent (0 = no fish),
    ;     fill: click bar colour ("" = none), empty: the empty level used
    ;     (0 = none), own: true when it was read from EmptySpan+ px of this
    ;     row (the caller keeps it for the next rows)}
    static ReelScan(arrowRow, barRow, x1, stride, emptyMax := 0) {
        m := FishLogic.ReelArrow(arrowRow, x1, stride)
        lvl := FishLogic.EmptyLevel(barRow, m, x1, stride, &span)
        own := lvl && span >= FishLogic.EmptySpan
        em := (own || (lvl && !emptyMax)) ? Min(lvl + FishLogic.EmptyMargin, FishLogic.EmptyCap) : emptyMax
        ; click bar colour near the bar's left end ("" when it is empty): the
        ; most typical of a few samples a little way in (the edge pixels are
        ; anti-aliased)
        fill := "", cand := []
        i := 1 + Ceil(4 / stride)
        while (i <= barRow.Length && i <= 1 + Ceil(20 / stride)) {
            c := barRow[i]
            if !FishLogic.ReelEmpty(c, em) && !FishLogic.ReelWhite(c)
                cand.Push(c)
            i++
        }
        if (cand.Length * 2 >= Ceil(16 / stride)) {
            bestSum := ""
            for a in cand {
                sum := 0
                for b in cand
                    sum += FishLogic.ReelDist(a, b)
                if (bestSum = "" || sum < bestSum)
                    bestSum := sum, fill := a
            }
        }
        ; fish: clusters of non-dark, non-white, non-fill pixels (gaps of up
        ; to ~14 px, e.g. the timer digits, join a cluster); keep the biggest
        maxGap := Max(1, 14 // stride)
        p1 := 0, p2 := 0, bestN := 0
        c1 := 0, c2 := 0, cn := 0, gap := 0
        for c in barRow {
            x := x1 + (A_Index - 1) * stride
            isFish := !FishLogic.ReelEmpty(c, em) && !FishLogic.ReelWhite(c)
                && (fill = "" || FishLogic.ReelDist(c, fill) > FishLogic.ReelFishDiff)
            if isFish {
                if (cn && gap <= maxGap) {
                    c2 := x, cn++
                } else {
                    if (cn > bestN)
                        bestN := cn, p1 := c1, p2 := c2
                    c1 := x, c2 := x, cn := 1
                }
                gap := 0
            } else if cn {
                gap++
            }
        }
        if (cn > bestN)
            bestN := cn, p1 := c1, p2 := c2
        if (bestN * stride < 20)
            p1 := 0, p2 := 0
        return {m: m, p1: p1, p2: p2, fill: fill, empty: em, own: own ? true : false}
    }

    ; The arrow's x on its row, 0 = none: the white run whose width is closest
    ; to ArrowW among runs ArrowMinW..ArrowMaxW px wide; a run touching an end
    ; of the strip (ArrowEdgeMinW+ px, not wider than ArrowMaxW) is the arrow
    ; resting at that end (m = that end). Wider runs are scenery: ignored.
    static ReelArrow(row, x1, stride) {
        runs := [], run := 0, runA := 0
        for c in row {
            if FishLogic.ReelWhite(c) {
                if (!run)
                    runA := A_Index
                run++
            } else if run {
                runs.Push([runA, run])
                run := 0
            }
        }
        if run
            runs.Push([runA, run])
        n := row.Length
        m := 0, bestD := ""
        for r in runs {
            w := r[2] * stride
            if (w > FishLogic.ArrowMaxW)
                continue
            edge := (r[1] = 1) || (r[1] + r[2] - 1 = n)
            if (w < FishLogic.ArrowMinW && !(edge && w >= FishLogic.ArrowEdgeMinW))
                continue
            d := Abs(w - FishLogic.ArrowW)
            if (bestD != "" && d >= bestD)
                continue
            bestD := d
            if (edge && w < FishLogic.ArrowMinW)
                m := (r[1] = 1) ? x1 : x1 + (n - 1) * stride
            else
                m := x1 + Round((r[1] - 1 + (r[2] - 1) / 2) * stride)
        }
        return m
    }

    ; The reel bar's frame is on screen: borderRow (one of coords reel.borderYs)
    ; is bright across at least BorderShare of it and the row inside the bar
    ; is not mostly white. Falling snow kept a finished reel "up" (arrow-sized
    ; white runs above, bright scenery in the bar row) until the 9 s cap: 16
    ; of the 19 capped reels were SNOWY (log 2026-11-15..18). Snow scenery is
    ; white on every row, the bar's inside never is. Bright = luma, not every
    ; channel: a JPEG / video frame tints the 1 px border with the click
    ; bar's colour ((167,255,255) over cyan).
    static BorderLuma := 200
    static BorderShare := 0.9
    static ReelFrame(borderRow, barRow) {
        lo := Min(FishLogic.BorderLuma, FishLogic.WhiteMin) * 1000
        miss := 0, most := borderRow.Length * (1 - FishLogic.BorderShare)
        for c in borderRow
            if ((((c >> 16) & 0xFF) * 299 + ((c >> 8) & 0xFF) * 587 + (c & 0xFF) * 114) < lo && ++miss > most)
                return false                            ; (stops early: runs every reel pass)
        w := 0
        for c in barRow
            if FishLogic.ReelWhite(c)
                w++
        return w * 2 < barRow.Length
    }

    ; A fish box is ~76 px wide at 2560x1440 (night of 2026-11-15: median 74,
    ; 99 % under 112 over 538 caught reels). A wider reading is the fish run
    ; together with something else; ReelDecide keeps the largest width seen,
    ; so one such reading moved the aim for the rest of the reel (HEAVEN:
    ; box over 120 px in half the frames).
    static FishMaxW := 110
    ; A remembered width under this share of a box seen under the bar was a
    ; stray reading (ReelDecide).
    static StrayW := 0.6

    ; Click now? st keeps the fish width and the last arrow sample between
    ; calls (start with {}). leadMs: aim with the arrow's predicted position.
    static ReelDecide(scan, st, nowMs, leadMs, aim := 0.4) {
        if (!scan.p2 || !scan.m)
            return false
        w := st.HasProp("w") ? st.w : 0
        box := Min(scan.p2 - scan.p1, FishLogic.FishMaxW)
        if (scan.p1 > scan.m + 6)                       ; fish fully visible
            w := Max(w, box)
        ; Under the bar a box can read wider than the fish (84..104 px for a
        ; 76 px fish, live 2026-11-27 11:32: letting those grow w aimed too
        ; far left and the arrow drifted off the fish), so it only replaces
        ; a width far too small for it: a stray reading. Live 09:46 one
        ; stray 32 px box set w, the bar then stayed over the 74 px fish so
        ; it was never fully visible again; the aim sat at the fish's right
        ; end, each click threw the arrow past it and the fish got away.
        else if (w > 0 && w < box * FishLogic.StrayW)
            w := box
        st.w := w
        left := (scan.p1 <= scan.m + 6 && w > 0) ? scan.p2 - w : scan.p1
        target := left + (scan.p2 - left) * aim
        st.tg := target                                 ; for ReelTrace
        ; arrow speed over the last ~80 ms (positions come in 2 px steps, so
        ; one 10 ms sample alone is far too noisy)
        if !st.HasProp("hist")
            st.hist := []
        st.hist.Push([nowMs, scan.m])
        while (st.hist.Length > 2 && nowMs - st.hist[2][1] >= FishLogic.ReelSpeedMs)
            st.hist.RemoveAt(1)
        ; after a pause in the polls (a slow PC: 0.6..1.6 s, tester log
        ; 2026-11-23) the oldest sample is from before it: a speed over the
        ; whole pause says nothing about now (the arrow bounced meanwhile).
        ; Start again from this sample (no lead until the next one).
        if (nowMs - st.hist[1][1] > FishLogic.ReelStaleMs)
            st.hist := [[nowMs, scan.m]]
        old := st.hist[1]
        v := (nowMs - old[1] >= 20) ? (scan.m - old[2]) / (nowMs - old[1]) : 0
        return scan.m + v * leadMs < target
    }

    ; state.stats[key] += n when the state keeps stats (SchedState.Bump).
    static Bump(state, key, n := 1) {
        if IsObject(state) && HasMethod(state, "Bump")
            state.Bump(key, n)
    }

    ; Every pixel of the strip exactly 0x000000: a failed capture (exclusive
    ; fullscreen) stays so; the NULL biome's dark screen can be so for a
    ; moment (live 2026-11-25 09:29:02: one catch given up in NULL, while the
    ; two reels before it in NULL read the bar and clicked normally).
    static AllBlack(rows) {
        for row in rows
            for c in row
                if (c != 0)
                    return false
        return true
    }

    ; An all-black strip is not clicked on; the catch is given up only once
    ; it has stayed all black this long.
    static BlackGraceMs := 1500

    ; The log line for a strip that stayed all black: the NULL biome is
    ; named instead of blaming the capture.
    static BlackMsg(state, ms) {
        biome := ""
        try biome := (IsObject(state) && state.HasProp("biome")) ? String(state.biome) : ""
        if (StrUpper(Trim(biome)) = "NULL")
            return "fishing: strip all black for " Round(ms) " ms in the NULL biome (its dark screen); not clicking"
        return "fishing: strip capture is all black for " Round(ms) " ms (exclusive fullscreen?); not clicking"
    }

    static FocusRetryMs := 2000

    ; Focuses Roblox. On failure: log once, wait FocusRetryMs (ctx-aware) so a
    ; caller that returns right after cannot spin the scheduler hot. -> bool.
    static FocusOrWait(deps, ctx, who) {
        if deps.roblox.Focus()
            return true
        deps.log.Call(who ": Roblox window not focused")
        deps.io.Wait(Lag.Ms(FishLogic.FocusRetryMs), ctx)
        return false
    }

    ; Throws ValueError naming the first few bad keys. Never prints values.
    static Require(who, cfg) {
        coords := cfg.Data("coords")
        routes := cfg.Data("routes")
        bad := FishLogic.Missing(coords, routes)
        if (bad.Length) {
            names := ""
            for p in bad {
                if (A_Index > 5) {
                    names .= ", ..."
                    break
                }
                names .= (A_Index > 1 ? ", " : "") p
            }
            throw ValueError(who ": data\coords.json / routes.json incomplete: " names)
        }
        return coords
    }
}
