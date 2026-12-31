#Requires AutoHotkey v2.0
#Include %A_LineFile%\..\Json.ahk
#Include %A_LineFile%\..\Config.ahk
; ---------------------------------------------------------------------------
; Small local lists, newest first, for the Stats page:
;   data\rare_history.json   {at: yyyyMMddHHmmss, biome}
;   data\merchant_log.json   {at, merchant, item, qty, price}  (confirmed buys)
; Each PC's own: never shipped, never replaced by an update.
; ---------------------------------------------------------------------------

class History {
    static Max := 200

    ; path "" = keeps nothing
    __New(path) {
        this.path := String(path)
    }

    ; -> Array of Maps, newest first; [] for no or unreadable file
    List() {
        try {
            if (this.path != "" && FileExist(this.path)) {
                v := Json.Parse(FileRead(this.path, "UTF-8"))
                if (v is Array)
                    return v
            }
        }
        return []
    }

    ; -> true when saved. A file that cannot be opened (locked) is left alone.
    Add(entry) {
        if (this.path = "")
            return false
        try {
            if FileExist(this.path)
                FileRead(this.path, "UTF-8")
            list := this.List()
            list.InsertAt(1, entry)
            while (list.Length > History.Max)
                list.Pop()
            Config._WriteText(this.path, Json.Stringify(list))
            return true
        }
        return false
    }

    ; "1,500,000 Coins, 315 Points": the prices of `list` summed per currency
    ; (a price that did not read is left out), "" for none
    static Spent(list) {
        sums := Map()
        for e in list {
            if !(e is Map) || !RegExMatch(String(e.Get("price", "")), "^\s*(\d{1,3}(?:,\d{3})+|\d{1,12})\s+(\S.*?)\s*$", &m)
                continue
            cur := m[2]
            sums[cur] := (sums.Has(cur) ? sums[cur] : 0) + Integer(StrReplace(m[1], ","))
        }
        out := ""
        for cur, n in sums
            out .= (out = "" ? "" : ", ") History.Grouped(n) " " cur
        return out
    }

    ; 1500000 -> "1,500,000"
    static Grouped(n) => RegExReplace(String(n), "\B(?=(\d{3})+$)", ",")
}
