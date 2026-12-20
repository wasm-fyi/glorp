{.push checks: off.}

import math_dsp
import vocoder
import corpus

var
  gVocoder: PhaseVocoder
  gInPcm: array[MAX_IN_SAMPLES, float32]
  gStretched: array[MAX_OUT_SAMPLES, float32]
  gResampled: array[MAX_IN_SAMPLES, float32]
  gQuant: array[MAX_OUT_SAMPLES, int16]

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc.} =
  initVocoder(gVocoder)

  let katErr = verifyVocoderKat(gVocoder, addr gInPcm[0], addr gStretched[0])
  if katErr != 0'u64:
    return katErr

  var h = 14695981039346656037'u64

  # Pass 0: 1.5x time stretch (hopSyn = 384) with Laroche-Dolson phase locking
  # Pass 1: 0.75x time compression (hopSyn = 192) with Laroche-Dolson phase locking
  # Pass 2: +4 semitone pitch shift (stretch by 2^(4/12)=1.2599, hopSyn=323, then cubic resample back)
  let hopSyns = [384'i32, 192'i32, 323'i32]

  for pass in 0 ..< 3:
    synthVocoderCorpus(addr gInPcm[0], int32(MAX_IN_SAMPLES), 0x9e3779b97f4a7c15'u64 xor uint64(pass) * 0x10003'u64)
    let st = timeStretch(gVocoder, addr gInPcm[0], int32(MAX_IN_SAMPLES), hopSyns[pass], true, addr gStretched[0])

    h = fnv1a64(h, uint64(st.framesProcessed))
    h = fnv1a64(h, uint64(st.totalPeaks))
    h = fnv1a64(h, uint64(st.transientResets))

    if pass == 2:
      # Pitch shift +4 semitones back to original duration
      let ratio = float32(st.outLen) / float32(MAX_IN_SAMPLES)
      pitchShiftResample(addr gStretched[0], st.outLen, addr gResampled[0], int32(MAX_IN_SAMPLES), ratio)
      simdQuantizeSatI16(addr gResampled[0], addr gQuant[0], int32(MAX_IN_SAMPLES))
      var i = 0
      while i + 3 < MAX_IN_SAMPLES:
        let packed = (uint64(uint16(gQuant[i])) shl 48) or
                     (uint64(uint16(gQuant[i + 1])) shl 32) or
                     (uint64(uint16(gQuant[i + 2])) shl 16) or
                      uint64(uint16(gQuant[i + 3]))
        h = fnv1a64(h, packed)
        i += 4
    else:
      simdQuantizeSatI16(addr gStretched[0], addr gQuant[0], st.outLen)
      var i = 0
      let lim = int(st.outLen)
      while i + 3 < lim:
        let packed = (uint64(uint16(gQuant[i])) shl 48) or
                     (uint64(uint16(gQuant[i + 1])) shl 32) or
                     (uint64(uint16(gQuant[i + 2])) shl 16) or
                      uint64(uint16(gQuant[i + 3]))
        h = fnv1a64(h, packed)
        i += 4

  h
