{.push checks: off.}

import math_det
import potts

proc glorp_heap_reset() {.importc.}

proc runSuite(): uint64 =
  var h = FNV_OFFSET
  let qs = [2, 3, 5, 8]
  let l = 48

  for idx, q in qs:
    # Critical inverse temperature beta_c(q) = ln(1 + sqrt(q))
    let betaC = detLn(1.0 + detSqrt(float64(q)))
    let betas = [0.90 * betaC, betaC, 1.12 * betaC]

    for bIdx, beta in betas:
      let seed = 0x504F545453303030'u64 + uint64(idx * 17 + bIdx * 31)
      let st = runPottsSimulation(l, q, beta, 20, 48, seed)
      if st.meanEnergy > 0.0 or st.meanMag < 0.0 or st.meanMag > 1.0001:
        return 0xDEAD0001'u64 + uint64(idx)

      h = fnvMixFloat(h, st.meanEnergy)
      h = fnvMixFloat(h, st.specificHeat)
      h = fnvMixFloat(h, st.meanMag)
      h = fnvMixFloat(h, st.susceptibility)
      h = fnvMixFloat(h, st.binderU4)
      h = fnvMixFloat(h, st.meanMaxClusterFrac)
      h = fnvMixFloat(h, st.meanClusterS2)

  result = h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  result = runSuite()
