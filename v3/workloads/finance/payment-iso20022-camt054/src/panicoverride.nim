proc camtTrap() {.importc: "camt_trap", cdecl, noreturn.}
proc rawoutput*(s: string) = discard
proc panic*(s: string) {.noreturn.} = camtTrap()
