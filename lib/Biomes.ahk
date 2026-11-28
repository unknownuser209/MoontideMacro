#Requires AutoHotkey v2.0
; ---------------------------------------------------------------------------
; Biomes: lookup in cfg.Data("biomes") (data\biomes.json).
;
;   Biomes.Norm(name)       trim, collapse whitespace, uppercase
;   Biomes.Find(cfg, name)  -> Map{name, rare 0|1, potions Array, known bool}
;     Unknown names (e.g. a new game biome) -> rare 0, potions [], known false.
;     rare is 1 ONLY for JSON true / 1 (anything else = not rare).
;     potions entries are expected as {"name": "<potion id>", "qty": N} (or
;     "id" instead of "name"); the id is the data\potions.json entry id (=
;     the in-game name, except "Godly Potion (Sky)" / "(Sea)" / "(Hell)").
;     They are validated by the potions task, not here.
;   Biomes.IsNormal(name)   true for the game's everyday biomes (Normal):
;     an event biome (PUMPKIN MOON, GRAVEYARD, BLOOD RAIN ...), a rare one or
;     a name not listed (a new game biome) is not. Biome items only change a
;     normal biome away.
; ---------------------------------------------------------------------------

class Biomes {
    static Normal := ["NORMAL", "WINDY", "RAINY", "SNOWY", "SAND STORM", "HELL", "STARFALL", "CORRUPTION", "LOST FOREST", "HEAVEN"]

    static Norm(n) => StrUpper(Trim(RegExReplace(String(n), "[\s\x{00A0}]+", " "), " "))

    static IsNormal(name) {
        n := Biomes.Norm(name)
        for b in Biomes.Normal
            if (n == b)
                return true
        return false
    }

    ; Ado's Takeover (event, live 2026-11-28): Ado's songs play as biomes.
    ; Each is a cutscene on a stage that replaces the island (letterboxed
    ; camera, no fishing panel, "Aura equipping is disabled during this
    ; event"): App runs no task until it ends. Sol's own biomes are Latin
    ; capitals, so any name with kana / kanji is a song (a new one too).
    static TakeoverSongs := ["うっせぇわ", "唱", "踊", "ビバリウム", "モンストロ"]

    static IsTakeover(name) {
        n := Trim(String(name), " `t")
        if (n = "")
            return false
        for s in Biomes.TakeoverSongs
            if (n == s)
                return true
        return RegExMatch(n, "[\x{3040}-\x{30FF}\x{3400}-\x{9FFF}\x{FF66}-\x{FF9F}]") ? true : false
    }

    static Find(cfg, name) {
        n := Biomes.Norm(name)
        list := []
        try {
            d := cfg.Data("biomes")
            if (d is Map && d.Has("biomes") && d["biomes"] is Array)
                list := d["biomes"]
        }
        if (n != "") {
            for b in list {
                if !(b is Map && b.Has("name") && b["name"] is String && Biomes.Norm(b["name"]) == n)
                    continue
                rare := (b.Has("rare") && b["rare"] is Integer && b["rare"] = 1) ? 1 : 0
                pots := (b.Has("potions") && b["potions"] is Array) ? b["potions"] : []
                return Map("name", name, "rare", rare, "potions", pots, "known", true)
            }
        }
        return Map("name", name, "rare", 0, "potions", [], "known", false)
    }
}
