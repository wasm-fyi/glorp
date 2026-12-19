proc shellTrap() {.importc: "shell_trap", cdecl, noreturn.}
proc rawoutput(s: string) = discard
proc panic(s: string) {.noreturn.} = shellTrap()
