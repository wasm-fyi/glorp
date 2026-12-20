import bitboard

# El-Tetris feature weights (Thiery & Scherrer 2009 / Dellacherie extension)
const
  WLandingHeight    = -4.500158825082766'f64
  WErodedCells      =  3.4181268101392694'f64
  WRowTransitions   = -3.2178882868487753'f64
  WColTransitions   = -9.348695305445199'f64
  WHoles            = -7.899265427351652'f64
  WWellSums         = -3.3855972247263626'f64

  BeamWidth* = 8

type
  BeamCandidate* = object
    rot*: int
    col*: int
    score1*: float64
    dr*: DropResult

proc evalBoard*(dr: DropResult): float64 =
  let b = dr.board

  # 1. Row transitions (walls on left/right count as filled)
  var rowTrans = 0
  for r in 0 ..< BoardH:
    let full = (uint16(b[r]) shl 1) or 1'u16 or (1'u16 shl 11)
    let diff = (full xor (full shr 1)) and 0x7FF'u16
    rowTrans += popcount16(diff)

  # 2. Column transitions (floor counts as filled, above top row counts as empty)
  var colTrans = 0
  var prevRow = FullRowMask # floor is solid
  for r in 0 ..< BoardH:
    let cur = b[r]
    colTrans += popcount16(prevRow xor cur)
    prevRow = cur
  colTrans += popcount16(prevRow) # top row to empty ceiling

  # 3. Holes (empty cells below highest filled cell in each column)
  var holes = 0
  var seenFilled = 0'u16
  for r in countdown(BoardH - 1, 0):
    let row = b[r]
    seenFilled = seenFilled or row
    holes += popcount16(seenFilled and (not row) and FullRowMask)

  # 4. Cumulative well sums
  var wellSums = 0
  for c in 0 ..< BoardW:
    let bit = 1'u16 shl c
    let leftMask = if c == 0: 0'u16 else: (1'u16 shl (c - 1))
    let rightMask = if c == BoardW - 1: 0'u16 else: (1'u16 shl (c + 1))
    var streak = 0
    for r in countdown(BoardH - 1, 0):
      let row = b[r]
      let emptyHere = (row and bit) == 0'u16
      let leftFilled = (c == 0) or ((row and leftMask) != 0'u16)
      let rightFilled = (c == BoardW - 1) or ((row and rightMask) != 0'u16)
      if emptyHere and leftFilled and rightFilled:
        inc streak
        wellSums += streak
      else:
        streak = 0

  result = WLandingHeight * dr.landingHeight +
           WErodedCells * float64(dr.erodedCells) +
           WRowTransitions * float64(rowTrans) +
           WColTransitions * float64(colTrans) +
           WHoles * float64(holes) +
           WWellSums * float64(wellSums)

proc chooseBestMove*(b: Board, curPiece, nextPiece: int): DropResult =
  var beam: array[40, BeamCandidate]
  var nCand = 0

  let def1 = Pieces[curPiece]
  for rot in 0 ..< def1.numRots:
    let sh = def1.rots[rot]
    for col in 0 .. (BoardW - sh.w):
      let dr = dropPiece(b, curPiece, rot, col)
      if dr.ok:
        let s1 = evalBoard(dr)
        beam[nCand] = BeamCandidate(rot: rot, col: col, score1: s1, dr: dr)
        inc nCand

  if nCand == 0:
    return DropResult(ok: false)

  # Sort candidates descending by immediate 1-ply El-Tetris score
  for i in 1 ..< nCand:
    let key = beam[i]
    var j = i - 1
    while j >= 0 and beam[j].score1 < key.score1:
      beam[j + 1] = beam[j]
      dec j
    beam[j + 1] = key

  let limit = if nCand < BeamWidth: nCand else: BeamWidth
  let def2 = Pieces[nextPiece]

  var bestIdx = 0
  var bestTotal = -1e30

  for i in 0 ..< limit:
    let b1 = beam[i].dr.board
    var best2 = -1e30
    var any2 = false
    for rot2 in 0 ..< def2.numRots:
      let sh2 = def2.rots[rot2]
      for col2 in 0 .. (BoardW - sh2.w):
        let dr2 = dropPiece(b1, nextPiece, rot2, col2)
        if dr2.ok:
          let s2 = evalBoard(dr2)
          if not any2 or s2 > best2:
            best2 = s2
            any2 = true
    let total = if any2: best2 + 0.05 * beam[i].score1 else: -1e25 + beam[i].score1
    if total > bestTotal:
      bestTotal = total
      bestIdx = i

  result = beam[bestIdx].dr
