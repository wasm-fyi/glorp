proc gkTrap() {.importc: "gk_trap", cdecl, noreturn.}
proc rawoutput(s: string) = discard
proc panic(s: string) {.noreturn.} = gkTrap()
