import tables, ltp_shaper

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  initTables()
  resetEncoderState()
  synthesizeSpeechCorpus()
  encodeAndDecodeAllFrames()

  # Physical & codec sanity invariants: must detect voiced frames & produce nonzero pulses/SNR
  if gResult.voicedFrames < 6 or gResult.nonzeroPulses < 200 or gResult.bitstreamLen <= 0:
    return 0'u64

  let hBs = XXH64(addr gResult.bitstream[0], csize_t(gResult.bitstreamLen), 0x517C0001'u64)
  let hRec = XXH64(addr gReconSpeech[0], csize_t(sizeof(gReconSpeech)), hBs)
  let snrQ = uint64(int64(gResult.snrDb * 100.0'f32))
  var h = hRec xor snrQ
  h = (h xor uint64(gResult.voicedFrames)) * 1099511628211'u64
  h = (h xor uint64(gResult.nonzeroPulses)) * 1099511628211'u64
  h
