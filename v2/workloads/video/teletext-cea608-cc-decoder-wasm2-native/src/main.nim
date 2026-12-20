import cea608

proc glorp_heap_reset() {.importc.}

var
  gDec: Cea608Decoder

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc buildSeiPacket(pairs: openArray[(uint8, uint8)], corruptIdx: int = -1): seq[uint8] =
  let n = pairs.len
  result = newSeq[uint8](10 + n * 3)
  result[0] = 0xB5'u8
  result[1] = 0x00'u8
  result[2] = 0x31'u8
  result[3] = uint8('G')
  result[4] = uint8('A')
  result[5] = uint8('9')
  result[6] = uint8('4')
  result[7] = 0x03'u8
  result[8] = 0x40'u8 or uint8(n and 0x1F)
  result[9] = 0xFF'u8
  for i in 0 ..< n:
    let base = 10 + i * 3
    result[base] = 0xFC'u8 # cc_valid=1, cc_type=0 (Line-21 Field 1)
    var b1 = withOddParity(pairs[i][0])
    let b2 = withOddParity(pairs[i][1])
    if i == corruptIdx:
      b1 = b1 xor 0x80'u8 # flip parity bit to simulate VBI bit error
    result[base + 1] = b1
    result[base + 2] = b2

proc rowTextMatches(scr: CaptionScreen, row: int32, expected: string): bool =
  for i in 0 ..< expected.len:
    if scr.cells[row][i].ch != uint8(expected[i]):
      return false
  result = true

proc verifyKat(): uint64 =
  initDecoder(gDec)

  # 1. Parity error rejection KAT
  let badPkt = buildSeiPacket([(0x14'u8, 0x25'u8), (uint8('B'), uint8('A'))], corruptIdx = 1)
  if not ingestAtscSei(gDec, badPkt): return 0xDEAD0001'u64
  if gDec.ring.parityErrors != 1'u32: return 0xDEAD0002'u64

  # 2. Pop-on caption buffer swap KAT (RCL -> PAC -> "HI" -> EOC)
  initDecoder(gDec)
  let popOn1 = buildSeiPacket([
    (0x14'u8, 0x20'u8), # RCL
    (0x14'u8, 0x70'u8), # PAC row 15 (baseIdx=5 -> row 14)
    (uint8('H'), uint8('I')),
  ])
  if not ingestAtscSei(gDec, popOn1): return 0xDEAD0003'u64
  # Displayed screen must still be blank before EOC
  if gDec.displayed.cells[14][0].ch != 0x20'u8: return 0xDEAD0004'u64
  let popOnFlip = buildSeiPacket([(0x14'u8, 0x2F'u8)]) # EOC
  if not ingestAtscSei(gDec, popOnFlip): return 0xDEAD0005'u64
  if not rowTextMatches(gDec.displayed, 14, "HI"): return 0xDEAD0006'u64

  # 3. Roll-up 2 lines + duplicate control suppression KAT
  initDecoder(gDec)
  let rollPkt = buildSeiPacket([
    (0x14'u8, 0x25'u8), # RU2
    (0x14'u8, 0x25'u8), # duplicate RU2 (suppressed)
    (0x14'u8, 0x70'u8), # PAC row 15
    (uint8('L'), uint8('1')),
    (0x14'u8, 0x2D'u8), # CR
    (0x14'u8, 0x2D'u8), # duplicate CR (must NOT double-scroll!)
    (uint8('L'), uint8('2')),
    (0x14'u8, 0x2D'u8), # CR
    (uint8('L'), uint8('3')),
  ])
  if not ingestAtscSei(gDec, rollPkt): return 0xDEAD0007'u64
  if not rowTextMatches(gDec.displayed, 13, "L2"): return 0xDEAD0008'u64
  if not rowTextMatches(gDec.displayed, 14, "L3"): return 0xDEAD0009'u64
  if gDec.rollCount != 2'u32: return 0xDEAD000A'u64

  result = 0'u64

proc hashScreen(hIn: uint64, scr: CaptionScreen): uint64 =
  var h = hIn
  for r in 0 ..< CC_ROWS:
    for c in 0 ..< CC_COLS:
      let cell = scr.cells[r][c]
      let packed = uint64(cell.ch) or
                   (uint64(cell.color) shl 8) or
                   (uint64(ord(cell.underline)) shl 16) or
                   (uint64(ord(cell.italics)) shl 17) or
                   (uint64(ord(cell.flash)) shl 18)
      h = fnv64(h, packed)
  result = h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  let err = verifyKat()
  if err != 0'u64:
    return err

  initDecoder(gDec)
  var h = 14695981039346656037'u64

  # Broadcast caption stream: Live RU3 news ticker -> mid-row yellow -> special chars -> Pop-on promo
  let pkt1 = buildSeiPacket([
    (0x14'u8, 0x26'u8), # RU3
    (0x14'u8, 0x70'u8), # PAC row 15, white
    (uint8('B'), uint8('R')),
    (uint8('E'), uint8('A')),
    (uint8('K'), uint8('I')),
    (uint8('N'), uint8('G')),
    (uint8(':'), uint8(' ')),
    (0x11'u8, 0x29'u8), # mid-row yellow + underline
    (uint8('S'), uint8('T')),
    (uint8('O'), uint8('R')),
    (uint8('M'), uint8(' ')),
    (0x11'u8, 0x31'u8), # special char (degree)
    (0x14'u8, 0x2D'u8), # CR
  ])

  let pkt2 = buildSeiPacket([
    (0x17'u8, 0x22'u8), # Tab Offset 2
    (uint8('W'), uint8('I')),
    (uint8('N'), uint8('D')),
    (uint8(' '), uint8('4')),
    (uint8('5'), uint8('K')),
    (uint8('T'), uint8('X')), # typo 'X'
    (0x14'u8, 0x21'u8), # BS removes 'X'
    (uint8('S'), 0x00'u8),
    (0x14'u8, 0x2D'u8), # CR
    (0x14'u8, 0x62'u8), # PAC row 14 green
    (uint8('C'), uint8('O')),
    (uint8('A'), uint8('S')),
    (uint8('T'), uint8('!')),
  ], corruptIdx = 4) # simulate 1 parity glitch inside stream

  let pkt3 = buildSeiPacket([
    (0x14'u8, 0x20'u8), # RCL (Pop-On)
    (0x14'u8, 0x2E'u8), # ENM
    (0x14'u8, 0x54'u8), # PAC row 13
    (0x17'u8, 0x23'u8), # Tab Offset 3
    (uint8('S'), uint8('T')),
    (uint8('A'), uint8('Y')),
    (uint8(' '), uint8('S')),
    (uint8('A'), uint8('F')),
    (uint8('E'), 0x00'u8),
  ])

  let pkt4 = buildSeiPacket([
    (0x14'u8, 0x2F'u8), # EOC flip
    (0x14'u8, 0x29'u8), # RDC Paint-On
    (0x14'u8, 0x70'u8), # PAC row 15
    (0x14'u8, 0x28'u8), # FON flash on
    (uint8('L'), uint8('I')),
    (uint8('V'), uint8('E')),
  ])

  for pass in 0 ..< 8:
    discard ingestAtscSei(gDec, pkt1)
    h = hashScreen(h, gDec.displayed)
    discard ingestAtscSei(gDec, pkt2)
    h = hashScreen(h, gDec.displayed)
    discard ingestAtscSei(gDec, pkt3)
    h = hashScreen(h, gDec.nonDisplayed)
    discard ingestAtscSei(gDec, pkt4)
    h = hashScreen(h, gDec.displayed)

  h = fnv64(h, uint64(gDec.ring.accepted))
  h = fnv64(h, uint64(gDec.ring.parityErrors))
  h = fnv64(h, uint64(gDec.eocFlips))
  h = fnv64(h, uint64(gDec.rollCount))
  h = fnv64(h, uint64(gDec.seiPackets))

  result = h
