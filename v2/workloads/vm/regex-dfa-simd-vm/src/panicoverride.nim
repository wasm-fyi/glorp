proc rawoutput*(s: string) {.inline.} =
  discard

proc panic*(s: string) {.noreturn, inline.} =
  while true:
    discard
