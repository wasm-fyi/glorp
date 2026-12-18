proc rawoutput*(s: string) {.inline.} =
  discard

proc panic*(s: string) {.noreturn.} =
  while true:
    discard
