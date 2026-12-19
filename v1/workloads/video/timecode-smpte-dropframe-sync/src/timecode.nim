{.push overflowChecks: off.}

const
  FRAMES_PER_10MIN_DF* = 17982'u64
  FRAMES_PER_MIN_DF* = 1798'u64
  FRAMES_PER_24H_DF* = 2589408'u64
  PTS_33_MOD* = 1'u64 shl 33
  PTS_33_HALF* = 1'u64 shl 32
  TICKS_PER_2997_FRAME* = 3003'i64 # 90000 * 1001 / 30000 = 3003 exact ticks
  RING_CAP* = 64

type
  SmpteTimecode* = object
    hours*: uint8
    minutes*: uint8
    seconds*: uint8
    frames*: uint8
    dropFrame*: bool

  PtsDtsSample* = object
    frameNum*: uint64
    rawPts33*: uint64
    rawDts33*: uint64
    unwrappedPts*: uint64
    unwrappedDts*: uint64
    tc*: SmpteTimecode

  PtsDtsRing* = object
    entries*: array[RING_CAP, PtsDtsSample]
    head*: int32
    count*: int32
    wrapCount*: uint32
    dtsViolations*: uint32
    lastUnwrappedPts*: uint64
    lastUnwrappedDts*: uint64
    hasLast*: bool

  SyncAction* = enum
    saHold
    saDropFrame
    saRepeatFrame

  AvSyncTracker* = object
    audioTicksAccum*: int64
    videoTicksBase*: int64
    driftTicks*: int64
    filteredDriftQ8*: int64
    estPpm*: int32
    droppedCount*: uint32
    repeatedCount*: uint32

proc frameToSmpte2997DF*(frameIdx: uint64): SmpteTimecode =
  let f = frameIdx mod FRAMES_PER_24H_DF
  let d = f div FRAMES_PER_10MIN_DF
  let m = f mod FRAMES_PER_10MIN_DF
  let extra = if m >= 2'u64: 2'u64 * ((m - 2'u64) div FRAMES_PER_MIN_DF) else: 0'u64
  let adj = f + 18'u64 * d + extra

  let fr = adj mod 30'u64
  let totalSec = adj div 30'u64
  let sec = totalSec mod 60'u64
  let totalMin = totalSec div 60'u64
  let min = totalMin mod 60'u64
  let hr = (totalMin div 60'u64) mod 24'u64

  result = SmpteTimecode(
    hours: uint8(hr),
    minutes: uint8(min),
    seconds: uint8(sec),
    frames: uint8(fr),
    dropFrame: true
  )

proc smpte2997DFToFrame*(tc: SmpteTimecode): uint64 =
  let totalMin = uint64(tc.hours) * 60'u64 + uint64(tc.minutes)
  let dropped = 2'u64 * (totalMin - (totalMin div 10'u64))
  let raw = ((uint64(tc.hours) * 3600'u64 + uint64(tc.minutes) * 60'u64 + uint64(tc.seconds)) * 30'u64) +
            uint64(tc.frames)
  result = raw - dropped

proc frameToSmpteNDF*(frameIdx: uint64, fps: uint64): SmpteTimecode =
  let fpd = fps * 86400'u64
  let f = frameIdx mod fpd
  let fr = f mod fps
  let totalSec = f div fps
  let sec = totalSec mod 60'u64
  let totalMin = totalSec div 60'u64
  let min = totalMin mod 60'u64
  let hr = (totalMin div 60'u64) mod 24'u64
  result = SmpteTimecode(
    hours: uint8(hr),
    minutes: uint8(min),
    seconds: uint8(sec),
    frames: uint8(fr),
    dropFrame: false
  )

proc initRing*(r: var PtsDtsRing) =
  r.head = 0
  r.count = 0
  r.wrapCount = 0
  r.dtsViolations = 0
  r.lastUnwrappedPts = 0
  r.lastUnwrappedDts = 0
  r.hasLast = false

proc unwrap33*(prevUnwrapped, raw33: uint64, wrapped: var bool): uint64 =
  let r33 = raw33 and (PTS_33_MOD - 1'u64)
  let highBits = prevUnwrapped and not (PTS_33_MOD - 1'u64)
  let prevLow = prevUnwrapped and (PTS_33_MOD - 1'u64)
  wrapped = false
  if prevLow > r33 and (prevLow - r33) > PTS_33_HALF:
    wrapped = true
    result = highBits + PTS_33_MOD + r33
  elif r33 > prevLow and (r33 - prevLow) > PTS_33_HALF and highBits >= PTS_33_MOD:
    result = highBits - PTS_33_MOD + r33
  else:
    result = highBits + r33

proc pushPtsDts*(r: var PtsDtsRing, frameNum, rawPts33, rawDts33: uint64): PtsDtsSample =
  var uPts: uint64
  var uDts: uint64
  if not r.hasLast:
    uPts = rawPts33 and (PTS_33_MOD - 1'u64)
    uDts = rawDts33 and (PTS_33_MOD - 1'u64)
    r.hasLast = true
  else:
    var wPts = false
    var wDts = false
    uPts = unwrap33(r.lastUnwrappedPts, rawPts33, wPts)
    uDts = unwrap33(r.lastUnwrappedDts, rawDts33, wDts)
    if wDts:
      inc r.wrapCount
    if uDts < r.lastUnwrappedDts:
      inc r.dtsViolations

  r.lastUnwrappedPts = uPts
  r.lastUnwrappedDts = uDts

  let tc = frameToSmpte2997DF(frameNum)
  let sample = PtsDtsSample(
    frameNum: frameNum,
    rawPts33: rawPts33 and (PTS_33_MOD - 1'u64),
    rawDts33: rawDts33 and (PTS_33_MOD - 1'u64),
    unwrappedPts: uPts,
    unwrappedDts: uDts,
    tc: tc
  )
  r.entries[r.head] = sample
  r.head = (r.head + 1) mod RING_CAP
  if r.count < RING_CAP:
    inc r.count
  result = sample

proc initAvSync*(s: var AvSyncTracker, initialVideoPts: int64) =
  s.audioTicksAccum = 0
  s.videoTicksBase = initialVideoPts
  s.driftTicks = 0
  s.filteredDriftQ8 = 0
  s.estPpm = 0
  s.droppedCount = 0
  s.repeatedCount = 0

proc stepAvSync*(s: var AvSyncTracker, videoUnwrappedPts: uint64, audioSamples48kDelta: int64): SyncAction =
  # Convert 48kHz audio samples to 90kHz ticks: delta * 90000 / 48000 = delta * 15 / 8
  s.audioTicksAccum += (audioSamples48kDelta * 15'i64) div 8'i64
  let videoElapsed = int64(videoUnwrappedPts) - s.videoTicksBase
  s.driftTicks = videoElapsed - s.audioTicksAccum

  # Exponential moving average of drift in Q8 ticks
  let driftQ8 = s.driftTicks shl 8
  s.filteredDriftQ8 = (s.filteredDriftQ8 * 7'i64 + driftQ8) shr 3
  let avgDrift = s.filteredDriftQ8 shr 8

  # Estimate relative clock skew in ppm over ~1 frame window
  s.estPpm = int32((avgDrift * 1000000'i64) div (90000'i64 * 10'i64))

  let halfFrame = TICKS_PER_2997_FRAME div 2 # 1501 ticks (~16.68ms)
  if s.driftTicks > halfFrame:
    # Video ahead of audio -> repeat frame (adjust videoTicksBase forward by 1 frame)
    s.videoTicksBase -= TICKS_PER_2997_FRAME
    inc s.repeatedCount
    result = saRepeatFrame
  elif s.driftTicks < -halfFrame:
    # Video behind audio -> drop frame (advance videoTicksBase)
    s.videoTicksBase += TICKS_PER_2997_FRAME
    inc s.droppedCount
    result = saDropFrame
  else:
    result = saHold
