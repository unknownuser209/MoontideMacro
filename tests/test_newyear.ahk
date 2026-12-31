#Include ..\lib\ui\Theme.ahk
#Include ..\lib\ui\ThemeStore.ahk

Test_NewYear_OfferedOnlyUntilItEnds() {
    has := (arr) => InStr("|" NewYear_Join(arr), "|New Year|") > 0
    AssertTrue(has(Theme.Offered("20261231150000")), "listed on New Year's Eve")
    AssertTrue(has(Theme.Offered("20270115235959")), "listed on the last day")
    AssertTrue(!has(Theme.Offered("20270116000000")), "gone after 15 January 2027")
    AssertEq(Theme.ThemeName("new year"), "New Year", "a saved choice keeps working")
}

NewYear_Join(arr) {
    s := ""
    for x in arr
        s .= x "|"
    return s
}

Test_NewYear_FramesShip() {
    for n in ["newyear"]
        AssertTrue(FileExist(Theme.AssetPath("themes\" n ".png")) != "", n " exists")
}
