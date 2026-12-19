proc wenoTrap() {.importc: "weno_trap", cdecl, noreturn.}
proc rawoutput(s: string) = discard
proc panic(s: string) {.noreturn.} = wenoTrap()
