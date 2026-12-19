proc xyTrap() {.importc: "xy_trap", cdecl, noreturn.}
proc rawoutput(s: string) = discard
proc panic(s: string) {.noreturn.} = xyTrap()
