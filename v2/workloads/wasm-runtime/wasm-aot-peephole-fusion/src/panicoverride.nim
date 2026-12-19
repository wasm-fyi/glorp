proc rawoutput*(s: string) = discard

proc cTrap() {.importc: "__builtin_trap", nodecl, noreturn.}

proc panic*(s: string) {.noreturn.} =
  cTrap()
