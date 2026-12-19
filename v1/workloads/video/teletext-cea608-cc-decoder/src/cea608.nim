const
  CC_ROWS* = 15
  CC_COLS* = 32
  RING_CAP* = 256

type
  CaptionMode* = enum
    cmRollUp2
    cmRollUp3
    cmRollUp4
    cmPopOn
    cmPaintOn

  CaptionCell* = object
    ch*: uint8
    color*: uint8
    underline*: bool
    italics*: bool
    flash*: bool

  CaptionScreen* = object
    cells*: array[CC_ROWS, array[CC_COLS, CaptionCell]]

  CcBytePair* = object
    ccType*: uint8
    b1*: uint8
    b2*: uint8

  ParityRing* = object
    items*: array[RING_CAP, CcBytePair]
    head*: int32
    tail*: int32
    count*: int32
    parityErrors*: uint32
    dropped*: uint32
    accepted*: uint32

  Cea608Decoder* = object
    ring*: ParityRing
    displayed*: CaptionScreen
    nonDisplayed*: CaptionScreen
    mode*: CaptionMode
    rollupRows*: int32
    row*: int32
    col*: int32
    curColor*: uint8
    curUnderline*: bool
    curItalics*: bool
    curFlash*: bool
    lastCtrl1*: uint8
    lastCtrl2*: uint8
    hasLastCtrl*: bool
    eocFlips*: uint32
    rollCount*: uint32
    seiPackets*: uint32

proc hasOddParity*(b: uint8): bool {.inline.} =
  var x = b
  x = x xor (x shr 4)
  x = x xor (x shr 2)
  x = x xor (x shr 1)
  result = (x and 1'u8) == 1'u8

proc withOddParity*(b7: uint8): uint8 {.inline.} =
  let d = b7 and 0x7F'u8
  if hasOddParity(d): d else: (d or 0x80'u8)

proc clearScreen(s: var CaptionScreen) =
  for r in 0 ..< CC_ROWS:
    for c in 0 ..< CC_COLS:
      s.cells[r][c] = CaptionCell(ch: 0x20'u8, color: 0'u8, underline: false, italics: false, flash: false)

proc clearRow(s: var CaptionScreen, r: int32, startCol: int32 = 0) =
  if r < 0 or r >= CC_ROWS: return
  for c in startCol ..< CC_COLS:
    s.cells[r][c] = CaptionCell(ch: 0x20'u8, color: 0'u8, underline: false, italics: false, flash: false)

proc initDecoder*(d: var Cea608Decoder) =
  clearScreen(d.displayed)
  clearScreen(d.nonDisplayed)
  d.ring.head = 0
  d.ring.tail = 0
  d.ring.count = 0
  d.ring.parityErrors = 0
  d.ring.dropped = 0
  d.ring.accepted = 0
  d.mode = cmRollUp2
  d.rollupRows = 2
  d.row = 14
  d.col = 0
  d.curColor = 0
  d.curUnderline = false
  d.curItalics = false
  d.curFlash = false
  d.lastCtrl1 = 0
  d.lastCtrl2 = 0
  d.hasLastCtrl = false
  d.eocFlips = 0
  d.rollCount = 0
  d.seiPackets = 0

proc pushPair*(ring: var ParityRing, ccType, raw1, raw2: uint8): bool =
  if not hasOddParity(raw1) or not hasOddParity(raw2):
    inc ring.parityErrors
    return false
  let d1 = raw1 and 0x7F'u8
  let d2 = raw2 and 0x7F'u8
  # Ignore null padding pairs (0x00, 0x00)
  if d1 == 0'u8 and d2 == 0'u8:
    return true
  if ring.count >= RING_CAP:
    inc ring.dropped
    return false
  ring.items[ring.tail] = CcBytePair(ccType: ccType, b1: d1, b2: d2)
  ring.tail = (ring.tail + 1) mod RING_CAP
  inc ring.count
  inc ring.accepted
  result = true

proc popPair*(ring: var ParityRing, outPair: var CcBytePair): bool =
  if ring.count <= 0:
    return false
  outPair = ring.items[ring.head]
  ring.head = (ring.head + 1) mod RING_CAP
  dec ring.count
  result = true

proc activeScreen(d: var Cea608Decoder): ptr CaptionScreen {.inline.} =
  if d.mode == cmPopOn:
    addr d.nonDisplayed
  else:
    addr d.displayed

proc writeChar(d: var Cea608Decoder, ch: uint8) =
  let scr = activeScreen(d)
  if d.row < 0: d.row = 0
  if d.row >= CC_ROWS: d.row = CC_ROWS - 1
  if d.col < 0: d.col = 0
  if d.col >= CC_COLS: d.col = CC_COLS - 1
  scr[].cells[d.row][d.col] = CaptionCell(
    ch: ch,
    color: d.curColor,
    underline: d.curUnderline,
    italics: d.curItalics,
    flash: d.curFlash
  )
  if d.col < CC_COLS - 1:
    inc d.col

proc rollUpOneLine(d: var Cea608Decoder) =
  let topRow = d.row - d.rollupRows + 1
  let start = if topRow < 0: 0'i32 else: topRow
  for r in start ..< d.row:
    d.displayed.cells[r] = d.displayed.cells[r + 1]
  clearRow(d.displayed, d.row, 0)
  d.col = 0
  inc d.rollCount

proc decodePacRow(b1, b2: uint8): int32 =
  # Exact CEA-608 Table 55 row lookup (0-indexed 0..14)
  let baseIdx = int32(b1 and 0x07'u8)
  let hi = (b2 and 0x20'u8) != 0'u8
  case baseIdx
  of 1: result = (if hi: 1 else: 0)    # Rows 1, 2
  of 2: result = (if hi: 3 else: 2)    # Rows 3, 4
  of 5: result = (if hi: 5 else: 4)    # Rows 5, 6
  of 6: result = (if hi: 7 else: 6)    # Rows 7, 8
  of 7: result = (if hi: 9 else: 8)    # Rows 9, 10
  of 0: result = 10                    # Row 11
  of 3: result = (if hi: 12 else: 11)  # Rows 12, 13
  of 4: result = (if hi: 14 else: 13)  # Rows 14, 15
  else: result = 14

proc handlePac(d: var Cea608Decoder, b1, b2: uint8) =
  let newRow = decodePacRow(b1, b2)
  # When switching base row in Roll-Up mode, relocate existing roll-up window
  d.row = newRow
  d.curUnderline = (b2 and 0x01'u8) != 0'u8
  let code = (b2 shr 1) and 0x0F'u8
  if code >= 8'u8:
    # Indent PAC: 0, 4, 8, ..., 28
    d.col = int32(code - 8'u8) * 4
    d.curColor = 0'u8
    d.curItalics = false
  else:
    d.col = 0
    if code == 7'u8:
      d.curColor = 0'u8
      d.curItalics = true
    else:
      d.curColor = code
      d.curItalics = false
  d.curFlash = false

proc handleMiscControl(d: var Cea608Decoder, b2: uint8) =
  case b2
  of 0x20'u8: # RCL - Resume Caption Loading (Pop-On)
    d.mode = cmPopOn
  of 0x21'u8: # BS - Backspace
    if d.col > 0:
      dec d.col
      let scr = activeScreen(d)
      scr[].cells[d.row][d.col].ch = 0x20'u8
  of 0x24'u8: # DER - Delete to End of Row
    let scr = activeScreen(d)
    clearRow(scr[], d.row, d.col)
  of 0x25'u8: # RU2
    d.mode = cmRollUp2
    d.rollupRows = 2
    if d.row < 1: d.row = 14
  of 0x26'u8: # RU3
    d.mode = cmRollUp3
    d.rollupRows = 3
    if d.row < 2: d.row = 14
  of 0x27'u8: # RU4
    d.mode = cmRollUp4
    d.rollupRows = 4
    if d.row < 3: d.row = 14
  of 0x28'u8: # FON - Flash On
    d.curFlash = true
  of 0x29'u8: # RDC - Resume Direct Captioning (Paint-On)
    d.mode = cmPaintOn
  of 0x2C'u8: # EDM - Erase Displayed Memory
    clearScreen(d.displayed)
  of 0x2D'u8: # CR - Carriage Return
    if d.mode in {cmRollUp2, cmRollUp3, cmRollUp4}:
      rollUpOneLine(d)
    else:
      d.col = 0
      if d.row < CC_ROWS - 1: inc d.row
  of 0x2E'u8: # ENM - Erase Non-Displayed Memory
    clearScreen(d.nonDisplayed)
  of 0x2F'u8: # EOC - End of Caption (flip buffers)
    let tmp = d.displayed
    d.displayed = d.nonDisplayed
    d.nonDisplayed = tmp
    d.mode = cmPopOn
    inc d.eocFlips
  else:
    discard

proc processPair*(d: var Cea608Decoder, p: CcBytePair) =
  let b1 = p.b1
  let b2 = p.b2

  # Control code pairs have b1 in 0x10..0x1F (Channel 1: 0x11..0x17)
  if b1 >= 0x10'u8 and b1 <= 0x1F'u8:
    # Broadcast duplicate control suppression
    if d.hasLastCtrl and d.lastCtrl1 == b1 and d.lastCtrl2 == b2:
      d.hasLastCtrl = false
      return
    d.lastCtrl1 = b1
    d.lastCtrl2 = b2
    d.hasLastCtrl = true

    let ch1 = b1 and 0xF7'u8 # mask channel bit (0x08)
    if (b2 and 0x40'u8) != 0'u8:
      # Preamble Address Code (PAC)
      handlePac(d, ch1, b2)
    elif ch1 == 0x11'u8 and b2 >= 0x20'u8 and b2 <= 0x2F'u8:
      # Mid-row attribute code
      let attr = b2 and 0x0F'u8
      d.curUnderline = (attr and 0x01'u8) != 0'u8
      let c = attr shr 1
      if c == 7'u8:
        d.curColor = 0'u8
        d.curItalics = true
      else:
        d.curColor = c
        d.curItalics = false
      writeChar(d, 0x20'u8)
    elif ch1 == 0x11'u8 and b2 >= 0x30'u8 and b2 <= 0x3F'u8:
      # Special North American character (mapped to 0x80 + offset)
      writeChar(d, 0x80'u8 + (b2 - 0x30'u8))
    elif ch1 == 0x14'u8 and b2 >= 0x20'u8 and b2 <= 0x2F'u8:
      handleMiscControl(d, b2)
    elif ch1 == 0x17'u8 and b2 >= 0x21'u8 and b2 <= 0x23'u8:
      # Tab Offset 1..3
      d.col += int32(b2 - 0x20'u8)
      if d.col >= CC_COLS: d.col = CC_COLS - 1
    return

  d.hasLastCtrl = false
  if b1 >= 0x20'u8 and b1 <= 0x7F'u8:
    writeChar(d, b1)
  if b2 >= 0x20'u8 and b2 <= 0x7F'u8:
    writeChar(d, b2)

proc ingestAtscSei*(d: var Cea608Decoder, pkt: openArray[uint8]): bool =
  # ATSC A/53 SEI user_data_registered_itu_t_t35:
  #   [0]=0xB5 (USA), [1..2]=0x00,0x31, [3..6]="GA94", [7]=0x03 (cc_data),
  #   [8]=process_cc_flag|cc_count(5 bits), [9]=em_data(0xFF),
  #   then cc_count * 3 bytes: [marker_bits|cc_valid|cc_type, d1, d2]
  if pkt.len < 10: return false
  if pkt[0] != 0xB5'u8 or pkt[1] != 0x00'u8 or pkt[2] != 0x31'u8: return false
  if pkt[3] != uint8('G') or pkt[4] != uint8('A') or pkt[5] != uint8('9') or pkt[6] != uint8('4'):
    return false
  if pkt[7] != 0x03'u8: return false

  let ccCount = int(pkt[8] and 0x1F'u8)
  if 10 + ccCount * 3 > pkt.len: return false

  inc d.seiPackets
  for i in 0 ..< ccCount:
    let base = 10 + i * 3
    let hdr = pkt[base]
    let ccValid = (hdr and 0x04'u8) != 0'u8
    let ccType = hdr and 0x03'u8
    if ccValid and ccType == 0'u8: # Field 1 NTSC Line-21 CEA-608
      discard pushPair(d.ring, ccType, pkt[base + 1], pkt[base + 2])

  var pair: CcBytePair
  while popPair(d.ring, pair):
    processPair(d, pair)
  result = true
