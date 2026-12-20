import timecode

var
  gRing: PtsDtsRing
  gSync: AvSyncTracker

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc packTc(tc: SmpteTimecode): uint64 {.inline.} =
  uint64(tc.hours) or
  (uint64(tc.minutes) shl 8) or
  (uint64(tc.seconds) shl 16) or
  (uint64(tc.frames) shl 24) or
  (uint64(ord(tc.dropFrame)) shl 32)

proc verifyKat(): uint64 =
  # 1. Exact SMPTE 29.97 DF boundary jumps
  let tc1799 = frameToSmpte2997DF(1799'u64) # 00:00:59;29
  if tc1799.hours != 0 or tc1799.minutes != 0 or tc1799.seconds != 59 or tc1799.frames != 29:
    return 0xDEAD0001'u64
  let tc1800 = frameToSmpte2997DF(1800'u64) # 00:01:00;02
  if tc1800.hours != 0 or tc1800.minutes != 1 or tc1800.seconds != 0 or tc1800.frames != 2:
    return 0xDEAD0002'u64
  let tc17981 = frameToSmpte2997DF(17981'u64) # 00:09:59;29
  if tc17981.hours != 0 or tc17981.minutes != 9 or tc17981.seconds != 59 or tc17981.frames != 29:
    return 0xDEAD0003'u64
  let tc17982 = frameToSmpte2997DF(17982'u64) # 00:10:00;00 (no drop on 10th minute)
  if tc17982.hours != 0 or tc17982.minutes != 10 or tc17982.seconds != 0 or tc17982.frames != 0:
    return 0xDEAD0004'u64
  let tcHour = frameToSmpte2997DF(107892'u64) # 01:00:00;00
  if tcHour.hours != 1 or tcHour.minutes != 0 or tcHour.seconds != 0 or tcHour.frames != 0:
    return 0xDEAD0005'u64

  # 2. Bijectivity check across 2000 frames spanning 1-hour and 24-hour boundaries
  for offset in 0'u64 ..< 2000'u64:
    let f = 107000'u64 + offset
    let tc = frameToSmpte2997DF(f)
    if smpte2997DFToFrame(tc) != (f mod FRAMES_PER_24H_DF):
      return 0xDEAD0006'u64

  for offset in 0'u64 ..< 200'u64:
    let f = FRAMES_PER_24H_DF - 100'u64 + offset
    let tc = frameToSmpte2997DF(f)
    if smpte2997DFToFrame(tc) != (f mod FRAMES_PER_24H_DF):
      return 0xDEAD0007'u64

  # 3. 33-bit PTS rollover check
  initRing(gRing)
  let basePts = PTS_33_MOD - 1500'u64
  let s0 = pushPtsDts(gRing, 0'u64, basePts, basePts)
  let s1 = pushPtsDts(gRing, 1'u64, (basePts + 3003'u64) and (PTS_33_MOD - 1'u64), (basePts + 3003'u64) and (PTS_33_MOD - 1'u64))
  if s1.unwrappedPts - s0.unwrappedPts != 3003'u64 or gRing.wrapCount != 1'u32:
    return 0xDEAD0008'u64

  result = 0'u64

proc benchmark(): uint64 {.exportc.} =
  let err = verifyKat()
  if err != 0'u64:
    return err

  initRing(gRing)
  # Start near 33-bit wrap boundary so wrap happens mid-stream
  let startPts = PTS_33_MOD - uint64(180 * TICKS_PER_2997_FRAME)
  initAvSync(gSync, int64(startPts))

  # Reorder pattern for IBBP (decode order vs presentation order)
  # Group of 4 frames: decode order (0, 3, 1, 2) -> presentation offsets (+0, +3, +1, +2)
  const reorderOffsets = [0'i64, 3'i64, 1'i64, 2'i64]

  var h = 14695981039346656037'u64

  for decodeIdx in 0 ..< 480:
    let gopBase = (decodeIdx div 4) * 4
    let gopSlot = decodeIdx mod 4
    let presIdx = gopBase + int(reorderOffsets[gopSlot])
    let frameNum = 1790'u64 + uint64(presIdx) # crosses 00:01:00;02 drop-frame boundary early

    let dtsOffset = int64(decodeIdx) * TICKS_PER_2997_FRAME
    let ptsOffset = int64(presIdx + 1) * TICKS_PER_2997_FRAME # +1 frame decode delay

    let rawDts = (startPts + uint64(dtsOffset)) and (PTS_33_MOD - 1'u64)
    let rawPts = (startPts + uint64(ptsOffset)) and (PTS_33_MOD - 1'u64)

    let sample = pushPtsDts(gRing, frameNum, rawPts, rawDts)
    let ndf = frameToSmpteNDF(frameNum, 30'u64)

    # Simulate realistic 48kHz audio clock drift:
    # nominal samples per 29.97 frame = 1601.6 (48000 * 1001 / 30000)
    # Phase 0..239: audio slightly slow (-6 samples/frame) -> video pulls ahead -> repeat
    # Phase 240..479: audio slightly fast (+8 samples/frame) -> video falls behind -> drop
    let audioDelta: int64 = if decodeIdx < 240: 1595'i64 else: 1610'i64
    let action = stepAvSync(gSync, sample.unwrappedPts, audioDelta)

    h = fnv64(h, packTc(sample.tc))
    h = fnv64(h, packTc(ndf))
    h = fnv64(h, sample.unwrappedPts)
    h = fnv64(h, sample.unwrappedDts)
    h = fnv64(h, uint64(ord(action)))
    h = fnv64(h, uint64(gSync.driftTicks))
    h = fnv64(h, uint64(gSync.estPpm))

  h = fnv64(h, uint64(gRing.wrapCount))
  h = fnv64(h, uint64(gRing.dtsViolations))
  h = fnv64(h, uint64(gSync.droppedCount))
  h = fnv64(h, uint64(gSync.repeatedCount))

  result = h
