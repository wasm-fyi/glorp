const
  BoardW* = 10
  BoardH* = 20
  FullRowMask* = 0x3FF'u16

type
  Board* = array[BoardH, uint16]

  PieceShape* = object
    rows*: array[4, uint16] # row 0 = bottom of piece bounding box
    w*: int
    h*: int

  PieceDef* = object
    numRots*: int
    rots*: array[4, PieceShape]

  DropResult* = object
    ok*: bool
    board*: Board
    landingHeight*: float64
    clearedLines*: int
    erodedCells*: int

# Tetromino rotation tables (row 0 is bottom of bounding box, LSB = left col)
const Pieces*: array[7, PieceDef] = [
  # 0: I
  PieceDef(numRots: 2, rots: [
    PieceShape(rows: [0b1111'u16, 0, 0, 0], w: 4, h: 1),
    PieceShape(rows: [1'u16, 1, 1, 1], w: 1, h: 4),
    PieceShape(), PieceShape()
  ]),
  # 1: O
  PieceDef(numRots: 1, rots: [
    PieceShape(rows: [0b11'u16, 0b11'u16, 0, 0], w: 2, h: 2),
    PieceShape(), PieceShape(), PieceShape()
  ]),
  # 2: T
  PieceDef(numRots: 4, rots: [
    PieceShape(rows: [0b111'u16, 0b010'u16, 0, 0], w: 3, h: 2),
    PieceShape(rows: [0b01'u16, 0b11'u16, 0b01'u16, 0], w: 2, h: 3),
    PieceShape(rows: [0b010'u16, 0b111'u16, 0, 0], w: 3, h: 2),
    PieceShape(rows: [0b10'u16, 0b11'u16, 0b10'u16, 0], w: 2, h: 3)
  ]),
  # 3: S
  PieceDef(numRots: 2, rots: [
    PieceShape(rows: [0b011'u16, 0b110'u16, 0, 0], w: 3, h: 2),
    PieceShape(rows: [0b10'u16, 0b11'u16, 0b01'u16, 0], w: 2, h: 3),
    PieceShape(), PieceShape()
  ]),
  # 4: Z
  PieceDef(numRots: 2, rots: [
    PieceShape(rows: [0b110'u16, 0b011'u16, 0, 0], w: 3, h: 2),
    PieceShape(rows: [0b01'u16, 0b11'u16, 0b10'u16, 0], w: 2, h: 3),
    PieceShape(), PieceShape()
  ]),
  # 5: J
  PieceDef(numRots: 4, rots: [
    PieceShape(rows: [0b111'u16, 0b001'u16, 0, 0], w: 3, h: 2),
    PieceShape(rows: [0b11'u16, 0b01'u16, 0b01'u16, 0], w: 2, h: 3),
    PieceShape(rows: [0b100'u16, 0b111'u16, 0, 0], w: 3, h: 2),
    PieceShape(rows: [0b10'u16, 0b10'u16, 0b11'u16, 0], w: 2, h: 3)
  ]),
  # 6: L
  PieceDef(numRots: 4, rots: [
    PieceShape(rows: [0b111'u16, 0b100'u16, 0, 0], w: 3, h: 2),
    PieceShape(rows: [0b01'u16, 0b01'u16, 0b11'u16, 0], w: 2, h: 3),
    PieceShape(rows: [0b001'u16, 0b111'u16, 0, 0], w: 3, h: 2),
    PieceShape(rows: [0b11'u16, 0b10'u16, 0b10'u16, 0], w: 2, h: 3)
  ])
]

proc popcount16*(x: uint16): int {.inline.} =
  var v = x
  var c = 0
  while v != 0'u16:
    v = v and (v - 1'u16)
    inc c
  c

proc collides*(b: Board, sh: PieceShape, baseRow, col: int): bool {.inline.} =
  if baseRow < 0 or baseRow + sh.h > BoardH:
    return true
  for r in 0 ..< sh.h:
    let mask = sh.rows[r] shl col
    if (b[baseRow + r] and mask) != 0'u16:
      return true
  false

proc dropPiece*(b: Board, pieceIdx, rot, col: int): DropResult =
  let sh = Pieces[pieceIdx].rots[rot]
  if col < 0 or col + sh.w > BoardW:
    return DropResult(ok: false)

  var r = BoardH - sh.h
  if collides(b, sh, r, col):
    return DropResult(ok: false)

  while r > 0 and not collides(b, sh, r - 1, col):
    dec r

  var nb = b
  for i in 0 ..< sh.h:
    nb[r + i] = nb[r + i] or (sh.rows[i] shl col)

  let landH = float64(r) + 0.5 * float64(sh.h - 1)

  # Compact cleared lines and count eroded piece cells
  var cleared = 0
  var pieceElim = 0
  var dst = 0
  for src in 0 ..< BoardH:
    if nb[src] == FullRowMask:
      inc cleared
      if src >= r and src < r + sh.h:
        pieceElim += popcount16(sh.rows[src - r])
    else:
      nb[dst] = nb[src]
      inc dst
  while dst < BoardH:
    nb[dst] = 0'u16
    inc dst

  DropResult(
    ok: true,
    board: nb,
    landingHeight: landH,
    clearedLines: cleared,
    erodedCells: cleared * pieceElim
  )
