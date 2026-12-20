{.push checks: off.}

import grammar
import lalr_gen
import lexer
import driver
import corpus

proc cstrlen(s: cstring): int =
  var i = 0
  while s[i] != '\0':
    i += 1
  i

proc mixU64(h: uint64, v: uint64): uint64 {.inline.} =
  var x = h xor v
  x *= 1099511628211'u64
  x

proc benchmark*(): uint64 {.exportc.} =
  initGrammar()
  if not buildLALR1Tables():
    return 0xDEAD0001'u64

  # KAT 1: Valid typed program must accept with 0 syntax errors & 0 type errors
  let n1 = cstrlen(KAT_VALID_SRC)
  discard tokenize(KAT_VALID_SRC, n1)
  let r1 = parseTokens()
  if not r1.accepted or r1.numErrors != 0'u32 or r1.typeErrors != 0'u32:
    return 0xDEAD0002'u64

  # KAT 2: Panic-mode error recovery must detect errors, recover on ';', and accept rest
  let n2 = cstrlen(KAT_PANIC_SRC)
  discard tokenize(KAT_PANIC_SRC, n2)
  let r2 = parseTokens()
  if not r2.accepted or r2.numErrors == 0'u32 or r2.numRecovered < 2'u32:
    return 0xDEAD0003'u64

  var checksum = 14695981039346656037'u64
  checksum = mixU64(checksum, uint64(gNumStates))
  checksum = mixU64(checksum, uint64(gConflictsResolved))
  checksum = mixU64(checksum, r1.semHash)
  checksum = mixU64(checksum, r2.semHash)
  checksum = mixU64(checksum, uint64(r2.numErrors) or (uint64(r2.numRecovered) shl 16))

  for trial in 0 ..< 24:
    let injectErr = (trial mod 3) == 2
    let ln = generateProgram(0x20261200'u64 + uint64(trial) * 977'u64, injectErr)
    discard tokenize(cast[cstring](addr gGenBuf[0]), ln)
    let pr = parseTokens()
    if not pr.accepted:
      return 0xDEAD0100'u64 + uint64(trial)
    if injectErr and pr.numRecovered < 2'u32:
      return 0xDEAD0200'u64 + uint64(trial)
    if (not injectErr) and pr.numErrors != 0'u32:
      return 0xDEAD0300'u64 + uint64(trial)
    checksum = mixU64(checksum, pr.semHash)
    checksum = mixU64(checksum, uint64(pr.numShifts) or (uint64(pr.numReduces) shl 20) or (uint64(pr.astCount) shl 40))

  return checksum
