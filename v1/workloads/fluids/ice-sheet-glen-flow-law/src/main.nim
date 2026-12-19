import glacier

proc fnv1aMix(h: uint64, val: uint64): uint64 {.inline.} =
  var x = h xor val
  x = x * 1099511628211'u64
  return x

proc benchmark*(): uint64 {.exportc.} =
  initContinent(simGrid)

  for step in 0 ..< NumSteps:
    stepIceSheet(simGrid, step)

  var totalVol = 0.0'f64
  var maxThick = 0.0'f64
  var hash = 14695981039346656037'u64

  for i in 0 ..< GridCells:
    let h = simGrid.thick[i]
    totalVol += h
    if h > maxThick:
      maxThick = h
    let bits = cast[uint64](h)
    hash = fnv1aMix(hash, bits)

  # Sanity guard: non-trivial continental ice sheet persisted with bounded peak thickness
  if totalVol <= 1000.0'f64 or maxThick > 10000.0'f64:
    return 0'u64

  return hash
