proc stqrTrap() {.importc: "stqr_trap", cdecl, noreturn.}
proc rawoutput(s: string) = discard
proc panic(s: string) {.noreturn.} = stqrTrap()
