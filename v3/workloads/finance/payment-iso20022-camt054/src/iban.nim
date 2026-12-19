## ISO 7064 Mod-97-10 IBAN Validator & Country Length Table

proc ibanMod97Tail*(buf: ptr uint8; len: int32): int32 {.importc: "iban_mod97_tail", header: "camt_tail.h".}

proc expectedIbanLen*(c0, c1: char): int =
  let code = (int(c0) shl 8) or int(c1)
  case code
  of (int('D') shl 8) or int('E'): 22
  of (int('F') shl 8) or int('R'): 27
  of (int('G') shl 8) or int('B'): 22
  of (int('N') shl 8) or int('L'): 18
  of (int('E') shl 8) or int('S'): 24
  of (int('I') shl 8) or int('T'): 27
  of (int('C') shl 8) or int('H'): 21
  of (int('B') shl 8) or int('E'): 16
  of (int('A') shl 8) or int('T'): 20
  of (int('L') shl 8) or int('U'): 20
  of (int('P') shl 8) or int('L'): 28
  of (int('S') shl 8) or int('E'): 24
  else: 0

proc validateIban*(iban: string): bool =
  if iban.len < 15 or iban.len > 34:
    return false
  let expLen = expectedIbanLen(iban[0], iban[1])
  if expLen == 0 or iban.len != expLen:
    return false
  if iban[2] < '0' or iban[2] > '9' or iban[3] < '0' or iban[3] > '9':
    return false
  ibanMod97Tail(cast[ptr uint8](unsafeAddr iban[0]), int32(iban.len)) == 1

proc makeValidIban*(cc: string; bbanDigits: string): string =
  ## Generates a valid ISO 13616 IBAN by computing check digits = 98 - mod97(BBAN + CC + "00").
  var acc = 0
  for ch in bbanDigits:
    let d = if ch >= '0' and ch <= '9': int(ch) - int('0')
            else: int(ch) - int('A') + 10
    if ch >= '0' and ch <= '9':
      acc = (acc * 10 + d) mod 97
    else:
      acc = (acc * 100 + d) mod 97
  for ch in cc:
    let v = int(ch) - int('A') + 10
    acc = (acc * 100 + v) mod 97
  acc = (acc * 100) mod 97
  let chk = 98 - acc
  let d0 = char(int('0') + (chk div 10))
  let d1 = char(int('0') + (chk mod 10))
  result = newStringOfCap(2 + 2 + bbanDigits.len)
  result.add(cc)
  result.add(d0)
  result.add(d1)
  result.add(bbanDigits)
