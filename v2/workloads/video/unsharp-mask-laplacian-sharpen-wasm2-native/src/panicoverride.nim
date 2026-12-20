proc rawoutput*(s: string) = discard

proc panic*(s: string) {.noreturn.} =
  {.emit: "__builtin_trap();".}
