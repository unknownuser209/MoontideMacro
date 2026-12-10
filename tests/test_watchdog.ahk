; Task watchdog (tester's support zip, 2026-12-09 20:56..21:40, 1366x745):
; "task: memorymatch start", then nothing for 44 minutes while biomes still
; logged; the same on 2026-12-07 ("task: recovery start", 48 min). A task
; that sends no click or key for App.StallMs is ended so the next one runs.

Test_Watchdog_StalledOnlyAfterTheLimit() {
    AssertEq(App.Stalled("memorymatch", 1000, 1000 + App.StallMs - 1), false, "just under the limit")
    AssertEq(App.Stalled("memorymatch", 1000, 1000 + App.StallMs), true, "at the limit")
    AssertEq(App.Stalled("sell", 0, App.StallMs * 2), true, "any task")
    ; recovery waits for Roblox to rejoin with no input (its own limits)
    AssertEq(App.Stalled("recovery", 0, App.StallMs * 2), false, "recovery has its own limits")
    AssertEq(App.StallMs, 10 * 60000, "10 minutes")
}

; every click and key counts as the task doing something
Test_Watchdog_InputMarksActivity() {
    hits := 0
    old := Input.OnAct
    Input.OnAct := () => hits++
    try {
        io := RsChatIO()
        Input.Click(35, 534, io)
        Input.Key("e", 0, io)
    } finally
        Input.OnAct := old
    AssertEq(hits, 2, "a click and a key")
}
