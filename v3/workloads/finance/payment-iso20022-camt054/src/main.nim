## ISO 20022 camt.054 Streaming Parser & Mod-97 IBAN Validator Benchmark Entry Point

import corpus, sax_parser

proc glorpHeapReset() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}
proc xxh64(input: pointer; len: csize_t; seed: uint64): uint64 {.importc: "XXH64", header: "xxhash.h".}

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()
  let xml = buildCamt054Corpus(1200)
  let summary = parseCamtStream(xml)

  var pack: array[18, uint64]
  pack[0] = uint64(summary.entriesParsed)
  pack[1] = uint64(summary.entriesRecovered)
  pack[2] = uint64(summary.validIbans)
  pack[3] = uint64(summary.invalidIbans)
  pack[4] = uint64(summary.creditCount)
  pack[5] = uint64(summary.debitCount)
  pack[6] = uint64(summary.errTagMismatch)
  pack[7] = uint64(summary.errInvalidAmt)
  pack[8] = uint64(summary.errTruncated)
  pack[9] = summary.entryDigest
  for i in 0 ..< 4:
    pack[10 + i] = cast[uint64](summary.netCentsByCcy[i])
    pack[14 + i] = cast[uint64](summary.grossCentsByCcy[i])

  xxh64(addr pack[0], csize_t(sizeof(pack)), 0x49534f32_30303232'u64)
