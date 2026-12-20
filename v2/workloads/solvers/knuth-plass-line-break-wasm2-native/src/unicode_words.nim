{.push checks: off.}

type
  ItemKind* = enum
    ikBox
    ikGlue
    ikPenalty

  KPItem* = object
    kind*: ItemKind
    width*: float64
    stretch*: float64
    shrink*: float64
    penalty*: float64
    flagged*: bool
    runeOffset*: int32

const
  InfinityPenalty* = 10000.0
  NegInfinityPenalty* = -10000.0

proc decodeUtf8*(s: string, idx: var int): uint32 {.inline.} =
  let b0 = uint32(ord(s[idx]))
  if b0 < 0x80'u32:
    inc idx
    return b0
  elif (b0 and 0xE0'u32) == 0xC0'u32 and idx + 1 < s.len:
    let b1 = uint32(ord(s[idx + 1])) and 0x3F'u32
    idx += 2
    return ((b0 and 0x1F'u32) shl 6) or b1
  elif (b0 and 0xF0'u32) == 0xE0'u32 and idx + 2 < s.len:
    let b1 = uint32(ord(s[idx + 1])) and 0x3F'u32
    let b2 = uint32(ord(s[idx + 2])) and 0x3F'u32
    idx += 3
    return ((b0 and 0x0F'u32) shl 12) or (b1 shl 6) or b2
  elif (b0 and 0xF8'u32) == 0xF0'u32 and idx + 3 < s.len:
    let b1 = uint32(ord(s[idx + 1])) and 0x3F'u32
    let b2 = uint32(ord(s[idx + 2])) and 0x3F'u32
    let b3 = uint32(ord(s[idx + 3])) and 0x3F'u32
    idx += 4
    return ((b0 and 0x07'u32) shl 18) or (b1 shl 12) or (b2 shl 6) or b3
  else:
    inc idx
    return 0xFFFD'u32

proc runeAdvance*(cp: uint32, emSize: float64): float64 {.inline.} =
  if cp == 0x00AD'u32: # soft hyphen
    return 0.0
  if cp == 0x0020'u32 or cp == 0x00A0'u32:
    return emSize * 0.28
  if cp >= 0x4E00'u32 and cp <= 0x9FFF'u32: # CJK ideograph
    return emSize * 1.0
  if cp == 0x2014'u32: # em-dash
    return emSize * 1.0
  if cp == 0x2013'u32: # en-dash
    return emSize * 0.55
  if cp == uint32('i') or cp == uint32('l') or cp == uint32('!') or cp == uint32('.') or cp == uint32(',') or cp == uint32(':'):
    return emSize * 0.28
  if cp == uint32('f') or cp == uint32('j') or cp == uint32('r') or cp == uint32('t') or cp == uint32('I'):
    return emSize * 0.36
  if cp == uint32('m') or cp == uint32('w') or cp == uint32('M') or cp == uint32('W'):
    return emSize * 0.78
  if cp >= uint32('A') and cp <= uint32('Z'):
    return emSize * 0.64
  if cp >= 0x00C0'u32 and cp <= 0x024F'u32: # Accented Latin
    return emSize * 0.54
  emSize * 0.52

proc isVowel(cp: uint32): bool {.inline.} =
  case cp
  of uint32('a'), uint32('e'), uint32('i'), uint32('o'), uint32('u'), uint32('y'),
     uint32('A'), uint32('E'), uint32('I'), uint32('O'), uint32('U'), uint32('Y'),
     0x00E9'u32, 0x00E8'u32, 0x00EA'u32, 0x00FC'u32, 0x00F6'u32, 0x00E4'u32, 0x00E1'u32:
    true
  else:
    false

proc isAlpha(cp: uint32): bool {.inline.} =
  (cp >= uint32('a') and cp <= uint32('z')) or
  (cp >= uint32('A') and cp <= uint32('Z')) or
  (cp >= 0x00C0'u32 and cp <= 0x024F'u32)

proc isCJK(cp: uint32): bool {.inline.} =
  cp >= 0x4E00'u32 and cp <= 0x9FFF'u32

proc appendTokenWithHyphens(items: var seq[KPItem], cps: seq[uint32], offsets: seq[int32],
                            emSize: float64, hyphenPen: float64) =
  if cps.len == 0:
    return
  let hyphW = emSize * 0.34
  let n = cps.len
  # Check if pure alphabetic word of length >= 6 for syllable-based discretionary hyphens
  var allAlpha = n >= 6
  for i in 0 ..< n:
    if cps[i] == 0x00AD'u32:
      allAlpha = false
      break
    if not isAlpha(cps[i]):
      allAlpha = false
      break

  var curBoxW = 0.0
  var startOff = offsets[0]
  var i = 0
  while i < n:
    let cp = cps[i]
    if cp == 0x00AD'u32:
      if curBoxW > 0.0:
        items.add(KPItem(kind: ikBox, width: curBoxW, runeOffset: startOff))
        curBoxW = 0.0
      items.add(KPItem(kind: ikPenalty, width: hyphW, penalty: hyphenPen, flagged: true, runeOffset: offsets[i]))
      if i + 1 < n:
        startOff = offsets[i + 1]
      inc i
      continue

    let adv = runeAdvance(cp, emSize)
    curBoxW += adv

    # Discretionary hyphen after V-C-C or V-C-V boundary with >=2 chars before and >=3 chars after
    if allAlpha and i >= 2 and i <= n - 4:
      let prevV = isVowel(cps[i - 1])
      let curC = not isVowel(cp)
      let nextC = not isVowel(cps[i + 1])
      let next2V = isVowel(cps[i + 2])
      # Avoid breaking common clusters like "th", "ch", "sh", "ph", "qu"
      let clusterBlock = (cp == uint32('t') and cps[i + 1] == uint32('h')) or
                         (cp == uint32('c') and cps[i + 1] == uint32('h')) or
                         (cp == uint32('s') and cps[i + 1] == uint32('h')) or
                         (cp == uint32('q') and cps[i + 1] == uint32('u'))
      if not clusterBlock and ((prevV and curC and nextC and next2V) or (isVowel(cp) and nextC and next2V)):
        items.add(KPItem(kind: ikBox, width: curBoxW, runeOffset: startOff))
        curBoxW = 0.0
        items.add(KPItem(kind: ikPenalty, width: hyphW, penalty: hyphenPen, flagged: true, runeOffset: offsets[i]))
        startOff = offsets[i + 1]

    # Allow breaks after em-dash/en-dash or between CJK characters
    if (cp == 0x2014'u32 or cp == 0x2013'u32 or isCJK(cp)) and i + 1 < n:
      items.add(KPItem(kind: ikBox, width: curBoxW, runeOffset: startOff))
      curBoxW = 0.0
      items.add(KPItem(kind: ikPenalty, width: 0.0, penalty: 20.0, flagged: false, runeOffset: offsets[i]))
      startOff = offsets[i + 1]

    inc i

  if curBoxW > 0.0:
    items.add(KPItem(kind: ikBox, width: curBoxW, runeOffset: startOff))

proc tokenizeParagraph*(text: string, emSize: float64, indent: float64,
                        hyphenPen: float64, raggedRight: bool): seq[KPItem] =
  var items: seq[KPItem] = @[]
  if indent > 0.0:
    items.add(KPItem(kind: ikBox, width: indent, runeOffset: 0))

  let spaceW = emSize * 0.28
  let spaceStretch = if raggedRight: emSize * 0.9 else: emSize * 0.16
  let spaceShrink = if raggedRight: 0.0 else: emSize * 0.095

  var wordCps: seq[uint32] = @[]
  var wordOffs: seq[int32] = @[]

  var i = 0
  while i < text.len:
    let off = int32(i)
    let cp = decodeUtf8(text, i)
    if cp == 0x0020'u32 or cp == uint32('\n') or cp == uint32('\t'):
      if wordCps.len > 0:
        appendTokenWithHyphens(items, wordCps, wordOffs, emSize, hyphenPen)
        wordCps.setLen(0)
        wordOffs.setLen(0)
        if raggedRight:
          items.add(KPItem(kind: ikGlue, width: 0.0, stretch: emSize * 1.4, shrink: 0.0, runeOffset: off))
          items.add(KPItem(kind: ikPenalty, width: 0.0, penalty: 0.0, flagged: false, runeOffset: off))
          items.add(KPItem(kind: ikGlue, width: spaceW, stretch: -(emSize * 1.4), shrink: 0.0, runeOffset: off))
        else:
          items.add(KPItem(kind: ikGlue, width: spaceW, stretch: spaceStretch, shrink: spaceShrink, runeOffset: off))
    else:
      wordCps.add(cp)
      wordOffs.add(off)

  if wordCps.len > 0:
    appendTokenWithHyphens(items, wordCps, wordOffs, emSize, hyphenPen)

  # Standard Knuth-Plass finishing glue + forced break penalty
  items.add(KPItem(kind: ikPenalty, width: 0.0, penalty: InfinityPenalty, flagged: false, runeOffset: int32(text.len)))
  items.add(KPItem(kind: ikGlue, width: 0.0, stretch: 1.0e6, shrink: 0.0, runeOffset: int32(text.len)))
  items.add(KPItem(kind: ikPenalty, width: 0.0, penalty: NegInfinityPenalty, flagged: true, runeOffset: int32(text.len)))
  items
