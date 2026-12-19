## 2D integral image (summed-area table) builders for AV1 SGR local variance computation.
import types

proc buildIntegralMaps*(
  src: openArray[uint8],
  ux, uy: int,
  intSum: var openArray[int32],
  intSq: var openArray[uint32]
) =
  ## Builds inclusive 2D prefix sums over the padded (UNIT_SIZE + 2*PAD) x (UNIT_SIZE + 2*PAD) window
  ## centered on restoration unit (ux, uy).
  ## intSum[y][x] holds sum_{j<=y, i<=x} src[j][i], with a 1-row/1-col zero sentinel at index 0.
  for i in 0 ..< UNIT_STRIDE:
    intSum[i] = 0
    intSq[i] = 0'u32

  let baseY = uy - PAD
  let baseX = ux - PAD

  for y in 1 ..< UNIT_STRIDE:
    let sy = baseY + (y - 1) + PAD
    let rowOff = y * UNIT_STRIDE
    let prevRowOff = (y - 1) * UNIT_STRIDE
    let srcRowOff = sy * STRIDE + baseX + PAD - 1
    var rowSum: int32 = 0
    var rowSq: uint32 = 0'u32
    intSum[rowOff] = 0
    intSq[rowOff] = 0'u32
    for x in 1 ..< UNIT_STRIDE:
      let px = int32(src[srcRowOff + x])
      rowSum += px
      rowSq += uint32(px * px)
      intSum[rowOff + x] = intSum[prevRowOff + x] + rowSum
      intSq[rowOff + x] = intSq[prevRowOff + x] + rowSq

proc boxSumRect*(
  intSum: openArray[int32],
  intSq: openArray[uint32],
  cx, cy, r: int,
  sumOut: var int32,
  sqOut: var uint32
) {.inline.} =
  ## Queries (2r+1)x(2r+1) box sum and sum-of-squares centered at (cx, cy) in 1-based integral coords.
  let y0 = cy - r - 1
  let y1 = cy + r
  let x0 = cx - r - 1
  let x1 = cx + r
  let r0 = y0 * UNIT_STRIDE
  let r1 = y1 * UNIT_STRIDE
  sumOut = intSum[r1 + x1] - intSum[r0 + x1] - intSum[r1 + x0] + intSum[r0 + x0]
  sqOut = intSq[r1 + x1] - intSq[r0 + x1] - intSq[r1 + x0] + intSq[r0 + x0]
