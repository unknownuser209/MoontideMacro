#Requires AutoHotkey v2.0
; ---------------------------------------------------------------------------
; Lag: laggy PC mode (General.laggyPc, 2026-11-29). Many users with slow PCs
; said the macro gets stuck: it read the screen before the game had drawn
; the menu, shop or respawn, and gave up or clicked too soon. With the mode
; on, those settle waits and polls are Lag.Slow times longer (a counted
; poll loop, "waited += PollMs", gets the longer time limit too).
; NOT scaled: walks (Input.PlayRoute), key holds, typing gaps and the
; fishing reel, whose timing is the movement or the minigame itself.
;
;   Lag.Use(cfg)   App.Start: reads General.laggyPc
;   Lag.Ms(ms)     a settle wait / poll -> ms (off) or ms * Lag.Slow (on)
;   Lag.Scale(m)   a Map of waits (Input.ResetTiming) -> a scaled copy
; ---------------------------------------------------------------------------
class Lag {
    static Slow := 2
    static F := 1

    static Use(cfg) {
        on := false
        try on := cfg.Get("General.laggyPc", 0) ? true : false
        Lag.F := on ? Lag.Slow : 1
        return on
    }

    static Ms(ms) => (Lag.F = 1 || !IsNumber(ms) || ms <= 0) ? ms : Round(ms * Lag.F)

    static Scale(m) {
        if (Lag.F = 1 || !(m is Map))
            return m
        out := Map()
        out.CaseSense := m.CaseSense
        for k, v in m
            out[k] := Lag.Ms(v)
        return out
    }
}
