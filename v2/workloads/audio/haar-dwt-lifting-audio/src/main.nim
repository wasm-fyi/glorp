{.push checks: off.}

import haar

proc glorp_heap_reset() {.importc.}

proc mix64(x_in: uint64): uint64 {.inline.} =
  var x = x_in + 0x9e3779b97f4a7c15'u64
  x = (x xor (x shr 30)) * 0xbf58476d1ce4e5b9'u64
  x = (x xor (x shr 27)) * 0x94d049bb133111eb'u64
  return x xor (x shr 31)

var
  gPcm16: array[BLOCK_LEN, int16]
  gDwt: array[BLOCK_LEN, int32]
  gQuant: array[BLOCK_LEN, int32]
  gScratch: array[BLOCK_LEN div 2, int32]

proc synthesizeAudioFrame(frameIdx: int) =
  var rng = 0x4841415244575431'u64 xor uint64(frameIdx * 0x9e3779b9)
  # Piecewise smooth tonal + transient audio signal (ideal for wavelet subband analysis)
  var acc: int32 = 0
  for i in 0..<BLOCK_LEN:
    rng = mix64(rng + uint64(i))
    let phase = (i + frameIdx * 137) and 127
    let tri = if phase < 64: (phase - 32) * 320 else: (96 - phase) * 320
    let transient: int32 = if (i >= 240 and i < 256) or (i >= 700 and i < 712): 8192 else: 0
    let tex = int32(int16(uint16(rng and 0xFF'u64))) - 128
    acc = (acc * 3 + tri + transient + tex) shr 2
    gPcm16[i] = int16(acc)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  var checksum = 14695981039346656037'u64

  for frame in 0..<16:
    synthesizeAudioFrame(frame)
    haar_unpack_i16_to_i32(addr gPcm16[0], addr gDwt[0], cint(BLOCK_LEN))

    forwardHaarDwt(addr gDwt[0], addr gScratch[0], BLOCK_LEN, DWT_LEVELS)

    # Copy subbands for quantized sparsity check while keeping gDwt intact for lossless roundtrip
    for i in 0..<BLOCK_LEN:
      checksum = checksum xor uint64(uint32(gDwt[i]))
      checksum *= 1099511628211'u64
      gQuant[i] = gDwt[i]

    let nz = deadzoneQuantizeDetail(gQuant, BLOCK_LEN, DWT_LEVELS, 48)
    checksum = mix64(checksum xor uint64(nz))

    # Lossless integer-reversible inverse DWT verification
    inverseHaarDwt(addr gDwt[0], addr gScratch[0], BLOCK_LEN, DWT_LEVELS)
    for i in 0..<BLOCK_LEN:
      if gDwt[i] != int32(gPcm16[i]):
        return 0xdead0000'u64 or uint64(frame shl 12) or uint64(i)

  return checksum
