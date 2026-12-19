## AV1 Self-Guided Restoration (SGR) constants, parameter tables, and buffer types.
## Matches AV1 Bitstream Specification Section 7.15 (Self-guided restoration process).

const
  FRAME_W* = 128
  FRAME_H* = 128
  UNIT_SIZE* = 64
  PAD* = 3
  STRIDE* = FRAME_W + 2 * PAD
  BUF_H* = FRAME_H + 2 * PAD
  UNIT_STRIDE* = UNIT_SIZE + 2 * PAD + 1

  SGRPROJ_PARAMS_BITS* = 4
  SGRPROJ_PARAMS* = 1 shl SGRPROJ_PARAMS_BITS
  SGRPROJ_PRJ_BITS* = 7
  SGRPROJ_PRJ_SUBEXP_K* = 4
  SGRPROJ_RST_BITS* = 4
  SGRPROJ_SGR_BITS* = 8
  SGRPROJ_RECIP_BITS* = 12
  SGRPROJ_MTABLE_BITS* = 20

type
  SgrParams* = object
    r0*: int32
    s0*: int32
    r1*: int32
    s1*: int32
    w0*: int32
    w1*: int32

  SgrBuffers* = object
    src*: array[STRIDE * BUF_H, uint8]
    refClean*: array[FRAME_W * FRAME_H, uint8]
    dst*: array[FRAME_W * FRAME_H, uint8]
    flt0*: array[UNIT_SIZE * UNIT_SIZE, int32]
    flt1*: array[UNIT_SIZE * UNIT_SIZE, int32]
    intSum*: array[UNIT_STRIDE * UNIT_STRIDE, int32]
    intSq*: array[UNIT_STRIDE * UNIT_STRIDE, uint32]
    aMap*: array[UNIT_STRIDE * UNIT_STRIDE, uint16]
    bMap*: array[UNIT_STRIDE * UNIT_STRIDE, uint8]

const
  ## Standard AV1 16 SGR parameter sets (r0, s0, r1, s1) paired with projection weights (w0, w1)
  ## where xq0 = w0, xq1 = w1 (fixed point shifted by SGRPROJ_PRJ_BITS = 7, i.e., 1.0 == 128).
  SGR_PARAM_TABLE*: array[16, SgrParams] = [
    SgrParams(r0: 2, s0: 12, r1: 1, s1: 4,  w0: 96,  w1: 32),
    SgrParams(r0: 2, s0: 18, r1: 1, s1: 6,  w0: 88,  w1: 40),
    SgrParams(r0: 2, s0: 24, r1: 1, s1: 8,  w0: 80,  w1: 48),
    SgrParams(r0: 2, s0: 32, r1: 1, s1: 12, w0: 72,  w1: 56),
    SgrParams(r0: 2, s0: 44, r1: 1, s1: 16, w0: 64,  w1: 64),
    SgrParams(r0: 2, s0: 56, r1: 1, s1: 22, w0: 56,  w1: 72),
    SgrParams(r0: 2, s0: 68, r1: 1, s1: 28, w0: 48,  w1: 80),
    SgrParams(r0: 2, s0: 84, r1: 1, s1: 36, w0: 40,  w1: 88),
    SgrParams(r0: 2, s0: 95, r1: 1, s1: 48, w0: 104, w1: 24),
    SgrParams(r0: 2, s0: 112, r1: 1, s1: 64, w0: 96,  w1: 32),
    SgrParams(r0: 2, s0: 12, r1: 0, s1: 0,  w0: 112, w1: 0),
    SgrParams(r0: 2, s0: 36, r1: 0, s1: 0,  w0: 104, w1: 0),
    SgrParams(r0: 2, s0: 64, r1: 0, s1: 0,  w0: 96,  w1: 0),
    SgrParams(r0: 0, s0: 0,  r1: 1, s1: 14, w0: 0,   w1: 112),
    SgrParams(r0: 0, s0: 0,  r1: 1, s1: 32, w0: 0,   w1: 104),
    SgrParams(r0: 0, s0: 0,  r1: 1, s1: 54, w0: 0,   w1: 96)
  ]

  ## AV1 x / (x + 1) reciprocal lookup table in 8-bit fixed point:
  ## sgr_x_by_x[z] = round(256 / (z + 1)), for z in 0..255
  SGR_X_BY_X*: array[256, uint8] = [
    255'u8, 128, 85, 64, 51, 43, 37, 32, 28, 26, 23, 21, 20, 18, 17, 16,
    15, 14, 13, 13, 12, 12, 11, 11, 10, 10, 9, 9, 9, 9, 8, 8,
    8, 8, 7, 7, 7, 7, 7, 6, 6, 6, 6, 6, 6, 6, 5, 5,
    5, 5, 5, 5, 5, 5, 5, 5, 4, 4, 4, 4, 4, 4, 4, 4,
    4, 4, 4, 4, 4, 4, 4, 4, 4, 3, 3, 3, 3, 3, 3, 3,
    3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
    3, 3, 3, 3, 3, 3, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1
  ]

  ## Reciprocal of box area n = (2r+1)^2 scaled by 2^12 (SGRPROJ_RECIP_BITS = 12):
  ## one_by_n[25] = round(4096 / 25) = 164, one_by_n[9] = round(4096 / 9) = 455
  RECIP_5X5* = 164'u32
  RECIP_3X3* = 455'u32
