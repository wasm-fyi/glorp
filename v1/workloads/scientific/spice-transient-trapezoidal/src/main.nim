import circuits
import math_det
import types

# Static global circuit workspace ensures zero stack overflow and zero heap leaks.
var gCircuit: Circuit

proc mixMetrics(h: uint64, m: TransientMetrics): uint64 =
  var res = fnvMixU64(h, m.waveHash)
  res = fnvMixU64(res, uint64(m.acceptedSteps))
  res = fnvMixU64(res, uint64(m.rejectedSteps))
  res = fnvMixU64(res, uint64(m.newtonIters))
  res = fnvMixU64(res, uint64(m.gear2Switches))
  res = fnvMixFloat(res, m.rmsOut)
  res = fnvMixFloat(res, m.maxOut - m.minOut)
  return res

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  var h = FNV_OFFSET

  let mRect = simBridgeRectifier(gCircuit)
  h = mixMetrics(h, mRect)

  let mBuckTrap = simBuckConverter(gCircuit, forceGear2 = false)
  h = mixMetrics(h, mBuckTrap)

  let mBuckGear = simBuckConverter(gCircuit, forceGear2 = true)
  h = mixMetrics(h, mBuckGear)

  let mLadder = simRLCLadder(gCircuit)
  h = mixMetrics(h, mLadder)

  let mBjt = simBJTClipperAmp(gCircuit)
  h = mixMetrics(h, mBjt)

  # Physical sanity invariants: all circuits stepped cleanly and produced expected voltage ranges
  var sanity: uint64 = 0
  if mRect.acceptedSteps > 100 and mRect.rmsOut > 8.0 and mRect.rmsOut < 18.0:
    sanity = sanity or 1'u64
  if mBuckTrap.acceptedSteps > 200 and mBuckTrap.rmsOut > 3.0 and mBuckTrap.gear2Switches > 0:
    sanity = sanity or 2'u64
  if mBuckGear.acceptedSteps > 200 and mBuckGear.rmsOut > 3.0:
    sanity = sanity or 4'u64
  if mLadder.acceptedSteps > 80 and mLadder.maxOut > 3.0 and mLadder.maxOut < 4.8:
    sanity = sanity or 8'u64
  if mBjt.acceptedSteps > 80 and mBjt.maxOut > 0.4 and mBjt.minOut < -0.4:
    sanity = sanity or 16'u64

  h = fnvMixU64(h, sanity)
  return h
