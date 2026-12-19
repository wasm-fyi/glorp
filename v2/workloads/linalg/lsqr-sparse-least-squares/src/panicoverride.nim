proc rawoutput*(s: string) = discard

proc wasmTrap() {.importc: "__builtin_trap", nodecl, noreturn.}

proc panic*(s: string) {.noreturn.} =
  wasmTrap()
