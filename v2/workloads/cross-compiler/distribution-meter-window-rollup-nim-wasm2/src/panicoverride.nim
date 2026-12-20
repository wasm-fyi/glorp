proc rawoutput*(s: string) = discard
proc trap() {.importc: "__builtin_trap", nodecl, noreturn.}
proc panic*(s: string) {.noreturn.} = trap()
