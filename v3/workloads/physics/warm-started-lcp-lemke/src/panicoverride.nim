proc lemkeTrap() {.importc: "lemke_trap", cdecl, noreturn.}
proc rawoutput(s: string) = discard
proc panic(s: string) {.noreturn.} = lemkeTrap()
