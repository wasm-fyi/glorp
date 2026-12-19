proc kerrTrap() {.importc: "kerr_trap", cdecl, noreturn.}
proc rawoutput(s: string) = discard
proc panic(s: string) {.noreturn.} = kerrTrap()
