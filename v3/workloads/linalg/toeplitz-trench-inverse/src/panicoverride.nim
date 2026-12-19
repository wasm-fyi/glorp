proc trenchTrap() {.importc: "trench_trap", cdecl, noreturn.}
proc rawoutput(s: string) = discard
proc panic(s: string) {.noreturn.} = trenchTrap()
