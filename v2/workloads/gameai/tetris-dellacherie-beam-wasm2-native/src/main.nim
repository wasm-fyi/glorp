import bitboard
import eval

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  var res = h
  for s in 0 ..< 8:
    res = (res xor ((v shr (s * 8)) and 0xFF'u64)) * 1099511628211'u64
  res

proc splitmix64(state: var uint64): uint64 =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  result = z xor (z shr 31)

proc fillBag(bag: var array[7, int], rng: var uint64) =
  for i in 0 ..< 7:
    bag[i] = i
  for i in countdown(6, 1):
    let j = int(splitmix64(rng) mod uint64(i + 1))
    let tmp = bag[i]
    bag[i] = bag[j]
    bag[j] = tmp

type GameResult = object
  piecesPlaced: int
  linesCleared: int
  tetrises: int
  maxHeight: int
  board: Board

proc playTetrisGame(maxPieces: int, seed: uint64): GameResult =
  var b: Board
  var rng = seed
  var bagA, bagB: array[7, int]
  fillBag(bagA, rng)
  fillBag(bagB, rng)
  var idx = 0

  var res: GameResult
  for step in 0 ..< maxPieces:
    let curP = bagA[idx]
    let nextP = if idx + 1 < 7: bagA[idx + 1] else: bagB[0]

    let dr = chooseBestMove(b, curP, nextP)
    if not dr.ok:
      break

    b = dr.board
    inc res.piecesPlaced
    res.linesCleared += dr.clearedLines
    if dr.clearedLines == 4:
      inc res.tetrises

    var h = 0
    for r in 0 ..< BoardH:
      if b[r] != 0'u16:
        h = r + 1
    if h > res.maxHeight:
      res.maxHeight = h

    inc idx
    if idx == 7:
      bagA = bagB
      fillBag(bagB, rng)
      idx = 0

  res.board = b
  res

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  const Seeds = [
    0x13579bdf2468ace0'u64,
    0x2468ace013579bdf'u64,
    0xdeadbeefcafebabe'u64,
    0x9876543210fedcba'u64
  ]

  var h = 14695981039346656037'u64
  for s in Seeds:
    let g = playTetrisGame(600, s)
    if g.piecesPlaced < 500 or g.linesCleared < 150:
      return 0xDEAD0000'u64 or uint64(g.piecesPlaced)
    h = fnv64(h, uint64(g.piecesPlaced))
    h = fnv64(h, uint64(g.linesCleared))
    h = fnv64(h, uint64(g.tetrises))
    h = fnv64(h, uint64(g.maxHeight))
    for r in 0 ..< BoardH:
      h = fnv64(h, uint64(g.board[r]))

  result = h
