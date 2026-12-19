proc ldltTrap() {.importc: "ldlt_trap", cdecl, noreturn.}
proc rawoutput(s: string) = discard
proc panic(s: string) {.noreturn.} = ldltTrap()
