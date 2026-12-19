const
  FrameW* = 160
  FrameH* = 120
  FramePixels* = FrameW * FrameH
  BlockSz* = 8
  OvSz* = 16
  OvHalf* = 4
  BlocksX* = FrameW div BlockSz   # 20
  BlocksY* = FrameH div BlockSz   # 15
  NumBlocks* = BlocksX * BlocksY  # 300
  NumSrcFrames* = 10
  SearchRadius* = 8

type
  MotionVec* = object
    dx*: float32   # half-pel / fractional displacement in pixels
    dy*: float32
    sad*: float32
    occ*: float32  # occlusion / bidirectional consistency confidence in [0, 1]

  ObmcWorkspace* = object
    frames*: array[NumSrcFrames, array[FramePixels, float32]]
    mv_fwd*: array[NumBlocks, MotionVec]
    mv_bwd*: array[NumBlocks, MotionVec]
    mv_tmp*: array[NumBlocks, MotionVec]
    hann_ov*: array[OvSz * OvSz, float32]
    acc_num*: array[FramePixels, float32]
    acc_den*: array[FramePixels, float32]
    out_frame*: array[FramePixels, float32]
    scene_cuts*: int32
    total_interp*: int32

proc sinf*(x: float32): float32 {.importc, header: "<math.h>".}
proc cosf*(x: float32): float32 {.importc, header: "<math.h>".}
proc expf*(x: float32): float32 {.importc, header: "<math.h>".}
proc sqrtf*(x: float32): float32 {.importc, header: "<math.h>".}
proc fabsf*(x: float32): float32 {.importc, header: "<math.h>".}

const PI32* = 3.141592653589793'f32
