#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\GameLists.ahk
; ---------------------------------------------------------------------------
; MatchLogic: the thinking half of the Memory Match task. Pure functions over
; a board; no screen, no clicks (the task reads tiles and flips them).
;
;   MatchLogic.Key(text)       "item|amount" off a tile's OCR text, or "" when
;                              the text has no letters. item = the first name
;                              of the reward tier it matches (GameLists.
;                              MatchTier), else its folded letters. amount =
;                              the last number (commas dropped, the font's
;                              O/o = 0 and I/l/| = 1 inside digits), else 1.
;   MatchLogic.Value(key)      lower is better: tier * 1000000 - Min(amount,
;                              999999). Tiers: GameLists.MatchRewards. The
;                              task's picture keys "w<width>#<n>" (MatchVision)
;                              -> the amount text width (narrow = rare).
;   MatchLogic.Category(key)   a picture key's kind by its amount's width:
;                              rare (x1) | fortune (x5..x25) | lucky
;                              (x100 / x200) | coins.
;   prefs (First / Second)     Map category -> "first" | "skip" (else normal).
;                              A "first" pair goes before the others. A "skip"
;                              pair is left while a tile is still hidden and
;                              chances are spare, and taken once every tile
;                              was seen or the chances left need it.
;   MatchLogic.NewBoard(n)     n tiles (default 20), each a Map with "state"
;                              (hidden | seen | matched | unreadable) and "key".
;   MatchLogic.First(board, turnsLeft)         tile to flip first this turn.
;   MatchLogic.Second(board, first, turnsLeft) tile to flip second; call it
;                              after Record() wrote the first tile.
;   MatchLogic.Record(board, i, key)           seen + key, or unreadable
;                              when key is "".
;   MatchLogic.Matched(board, a [, b])         both tiles matched (b = 0: only
;                              a, a tile found green when flipped).
;   MatchLogic.NotPair(board, a, b)            a and b looked alike but the
;                              game did not match them: never picked as a
;                              pair again (each may still pair with another).
;
; CHOOSING FLIPS
;   First:  the most valuable pair of two seen tiles with equal keys (the
;           lower index of the two); else on the last turn the most valuable
;           seen single; else the first hidden tile; else the first seen
;           tile; else 0.
;   Second: the seen partner of `first` (same key); else the first hidden
;           tile other than `first`; else the first seen, then the first
;           unreadable one other than `first`; else 0.
;   Unreadable tiles never count toward a pair. All indices are 1-based; 0
;   means "no tile to flip".
; ---------------------------------------------------------------------------

class MatchLogic {
    static Key(text) {
        text := String(text)
        if (GameLists.Fold(text) = "")
            return ""
        amount := 1
        pos := 1, last := ""
        while (pos := RegExMatch(text, "\d[\d,OoIl|SB]*", &m, pos)) {
            last := m[0]
            pos += m.Len
        }
        if (last != "") {
            d := StrReplace(last, ",")
            d := RegExReplace(RegExReplace(d, "[Oo]", "0"), "[Il|]", "1")
            d := StrReplace(StrReplace(d, "S", "5", true), "B", "8", true)
            amount := Integer(SubStr(d, 1, 15))
        }
        tier := GameLists.MatchTier(text)
        if (tier <= GameLists.MatchRewards.Length)
            return GameLists.MatchRewards[tier][1] "|" amount
        rest := RegExReplace(text, "[xX]?\d[\d,OoIl|SB]*")
        rest := RegExReplace(rest, "(?<![A-Za-z])[xX](?![A-Za-z])")
        item := GameLists.Fold(rest)
        return item = "" ? "" : item "|" amount
    }

    static Value(key) {
        key := String(key)
        ; the task's picture keys "w<amount width>#<n>": a narrower amount is rarer
        if RegExMatch(key, "^w(\d+)#", &m)
            return Integer(m[1])
        pos := InStr(key, "|", , -1)
        item := pos ? SubStr(key, 1, pos - 1) : key
        amount := 1
        if (pos && RegExMatch(SubStr(key, pos + 1), "^\d+$"))
            amount := Integer(SubStr(key, pos + 1, 15))
        return GameLists.MatchTier(item) * 1000000 - Min(amount, 999999)
    }

    static Category(key) {
        if !RegExMatch(String(key), "^w(\d+)#", &m)
            return ""
        w := Integer(m[1])
        return (w <= 18) ? "rare" : (w <= 38) ? "fortune" : (w <= 52) ? "lucky" : "coins"
    }

    static _Pref(key, prefs) {
        c := MatchLogic.Category(key)
        return (IsObject(prefs) && prefs.Has(c)) ? prefs[c] : "normal"
    }

    ; lower is better: wanted, then normal, then skipped, each by value
    static _Rank(key, prefs) {
        p := MatchLogic._Pref(key, prefs)
        return (p = "first" ? 0 : p = "skip" ? 2 : 1) * 100000000 + MatchLogic.Value(key)
    }

    ; skipped kinds with two seen tiles: each is one chance to cash in
    static _SkipPairs(board, prefs) {
        n := Map()
        for t in board
            if (t["state"] = "seen" && t["key"] != "" && MatchLogic._Pref(t["key"], prefs) = "skip")
                n[t["key"]] := (n.Has(t["key"]) ? n[t["key"]] : 0) + 1
        pairs := 0
        for k, c in n
            pairs += c // 2
        return pairs
    }

    static NewBoard(n := 20) {
        board := []
        Loop n
            board.Push(Map("state", "hidden", "key", "", "not", Map()))
        return board
    }

    ; live 2026-11-20: tiles 2 and 3 (a white and a cream x100 potion) read
    ; alike, did not turn green, and were flipped together 29 times in a row
    static NotPair(board, a, b) {
        for t in [a, b]
            if !board[t].Has("not")
                board[t]["not"] := Map()
        board[a]["not"][b] := true
        board[b]["not"][a] := true
    }

    static _Paired(board, i, j) => !(board[i].Has("not") && board[i]["not"].Has(j))

    static Record(board, i, key) {
        board[i]["key"] := key
        board[i]["state"] := (key = "") ? "unreadable" : "seen"
    }

    static Matched(board, a, b := 0) {
        board[a]["state"] := "matched"
        if b
            board[b]["state"] := "matched"
    }

    static First(board, turnsLeft, prefs := "") {
        ; rule 1: the most valuable known pair.
        bestI := 0, bestV := 0
        skipI := 0, skipV := 0, skips := 0
        for i, t in board {
            if (t["state"] != "seen" || t["key"] = "")
                continue
            for j, u in board {
                if (j <= i)
                    continue
                if (u["state"] = "seen" && u["key"] == t["key"] && MatchLogic._Paired(board, i, j)) {
                    v := MatchLogic._Rank(t["key"], prefs)
                    if (MatchLogic._Pref(t["key"], prefs) = "skip") {
                        skips += 1
                        if (skipI = 0 || v < skipV)
                            skipI := i, skipV := v
                    } else if (bestI = 0 || v < bestV)
                        bestI := i, bestV := v
                    break
                }
            }
        }
        if bestI
            return bestI
        ; a skipped pair: once nothing is hidden, or each chance left has one
        if skipI {
            hidden := false
            for t in board
                if (t["state"] = "hidden")
                    hidden := true
            if (!hidden || turnsLeft <= skips)
                return skipI
        }
        ; last turn: the best single is the only thing worth a guess.
        if (turnsLeft <= 1) {
            for i, t in board {
                if (t["state"] != "seen" || MatchLogic._Pref(t["key"], prefs) = "skip")
                    continue
                v := MatchLogic._Rank(t["key"], prefs)
                if (bestI = 0 || v < bestV)
                    bestI := i, bestV := v
            }
            if bestI
                return bestI
        }
        for state in ["hidden", "seen"] {
            for i, t in board {
                if (t["state"] = state)
                    return i
            }
        }
        return 0
    }

    static Second(board, first, turnsLeft, prefs := "") {
        key := board[first]["key"]
        ; a skipped partner: a new tile instead, while there is one to learn
        ; from and a chance after this one
        explore := false
        if (key != "" && turnsLeft > MatchLogic._SkipPairs(board, prefs) && turnsLeft > 1
            && MatchLogic._Pref(key, prefs) = "skip") {
            for i, t in board
                if (i != first && t["state"] = "hidden")
                    explore := true
        }
        if (key != "" && !explore) {
            for i, t in board {
                if (i != first && t["state"] = "seen" && t["key"] == key && MatchLogic._Paired(board, first, i))
                    return i
            }
        }
        for state in ["hidden", "seen", "unreadable"] {
            for i, t in board {
                if (i != first && t["state"] = state)
                    return i
            }
        }
        return 0
    }
}
