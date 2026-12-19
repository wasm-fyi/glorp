const
  TRACK_SAMPLES* = 32768
  FRAME_LEN* = 1024
  HOP_LEN* = 512
  AR_ORDER* = 20
  MAX_GAP* = 48
  MAX_CLICKS_PER_FRAME* = 32

type
  ClickSpan* = object
    startIdx*: int32
    endIdx*: int32
    peakResid*: float32

  FrameStats* = object
    numClicks*: int32
    repairedSamples*: int32
    arGainDb*: float32
    maxGapLen*: int32
