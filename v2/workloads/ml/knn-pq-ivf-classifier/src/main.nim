{.push checks: off.}

import dataset
import ivf_pq

proc glorp_heap_reset() {.importc.}

proc fnv1a64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc runKnnIvfPq(): uint64 =
  let ds = buildEmbeddingDataset(0x49564650514B4E4E'u64)
  let index = buildIvfPqIndex(ds)

  var resBuf = newSeq[float32](DIM)
  var lutBuf = newSeq[float32](PQ_M * PQ_KSUB)
  var distBuf = newSeq[float32](DB_N)

  var h = 14695981039346656037'u64
  var correct2 = 0
  var correct4 = 0
  var totalScanned4 = 0

  # Pass 1: fast nprobe = 2 evaluation
  for q in 0 ..< QUERY_N:
    let res = queryIvfPqKnn(index, unsafeAddr ds.queryVecs[q * DIM], 2, resBuf, lutBuf, distBuf)
    if res.predClass == ds.queryLabels[q]:
      inc correct2
    h = fnv1a64(h, uint64(res.predClass))

  # Pass 2: high-recall nprobe = 4 evaluation
  for q in 0 ..< QUERY_N:
    let res = queryIvfPqKnn(index, unsafeAddr ds.queryVecs[q * DIM], 4, resBuf, lutBuf, distBuf)
    if res.predClass == ds.queryLabels[q]:
      inc correct4
    totalScanned4 += res.scanned
    h = fnv1a64(h, uint64(res.predClass))
    h = fnv1a64(h, uint64(int32(res.top1Dist * 10000.0'f32)))

  # Verify strong PQ-IVF k-NN classification accuracy (>= 85% at nprobe=4)
  if correct4 * 100 < QUERY_N * 85:
    return 0xDEAD0001'u64 or uint64(correct4)

  h = fnv1a64(h, uint64(correct2))
  h = fnv1a64(h, uint64(correct4))
  h = fnv1a64(h, uint64(totalScanned4))
  h

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  runKnnIvfPq()
