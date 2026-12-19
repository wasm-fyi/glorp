{.push checks: off.}

import math_det
import unionfind

type
  PottsStats* = object
    meanEnergy*: float64
    specificHeat*: float64
    meanMag*: float64
    susceptibility*: float64
    binderU4*: float64
    meanMaxClusterFrac*: float64
    meanClusterS2*: float64

  PottsLattice* = object
    l*: int
    n*: int
    q*: int
    spins*: seq[uint8]
    bondH*: seq[uint8]
    bondV*: seq[uint8]
    siteCluster*: seq[int32]
    clusterSpin*: seq[uint8]
    spinHist*: seq[int32]
    ds*: ClusterDisjointSet

proc initPotts*(l, q: int, seed: uint64): PottsLattice =
  let n = l * l
  result.l = l
  result.n = n
  result.q = q
  result.spins = newSeq[uint8](n)
  result.bondH = newSeq[uint8](n)
  result.bondV = newSeq[uint8](n)
  result.siteCluster = newSeq[int32](n)
  result.clusterSpin = newSeq[uint8](n)
  result.spinHist = newSeq[int32](q)
  result.ds = initDisjointSet(n)

  var rng = initRng(seed)
  let qu = uint32(q)
  for i in 0 ..< n:
    result.spins[i] = uint8(rng.nextRange(qu))

proc swendsenWangSweep*(lat: var PottsLattice, pThresh: uint64, rng: var Rng): (int, int, float64) =
  let l = lat.l
  let n = lat.n
  var alignedBonds = 0

  # 1. Activate bonds between aligned nearest neighbors with p = 1 - exp(-beta)
  for y in 0 ..< l:
    let row = y * l
    let nextRow = (if y + 1 < l: y + 1 else: 0) * l
    for x in 0 ..< l:
      let idx = row + x
      let s = lat.spins[idx]
      let rightIdx = row + (if x + 1 < l: x + 1 else: 0)
      let downIdx = nextRow + x

      if s == lat.spins[rightIdx]:
        inc alignedBonds
        lat.bondH[idx] = if rng.nextU64() <= pThresh: 1'u8 else: 0'u8
      else:
        lat.bondH[idx] = 0'u8

      if s == lat.spins[downIdx]:
        inc alignedBonds
        lat.bondV[idx] = if rng.nextU64() <= pThresh: 1'u8 else: 0'u8
      else:
        lat.bondV[idx] = 0'u8

  # 2. Union-find over active bond percolation graph
  lat.ds.reset()
  for y in 0 ..< l:
    let row = y * l
    let nextRow = (if y + 1 < l: y + 1 else: 0) * l
    for x in 0 ..< l:
      let idx = row + x
      if lat.bondH[idx] != 0'u8:
        let rightIdx = row + (if x + 1 < l: x + 1 else: 0)
        lat.ds.unite(int32(idx), int32(rightIdx))
      if lat.bondV[idx] != 0'u8:
        let downIdx = nextRow + x
        lat.ds.unite(int32(idx), int32(downIdx))

  # 3. Canonical cluster label relabeling and global cluster spin flip
  let (maxCluster, sumSq) = lat.ds.relabelClusters(lat.siteCluster)
  let qu = uint32(lat.q)
  for c in 0 ..< lat.ds.numClusters:
    lat.clusterSpin[c] = uint8(rng.nextRange(qu))

  for i in 0 ..< n:
    lat.spins[i] = lat.clusterSpin[lat.siteCluster[i]]

  result = (alignedBonds, maxCluster, sumSq)

proc runPottsSimulation*(l, q: int, beta: float64, thermSweeps, measSweeps: int, seed: uint64): PottsStats =
  var lat = initPotts(l, q, seed)
  var rng = initRng(seed xor 0xA5A5A5A55A5A5A5A'u64)

  let pAct = 1.0 - detExp(-beta)
  # Map probability in [0, 1] to uint64 threshold
  let pThresh = if pAct >= 1.0: high(uint64)
                elif pAct <= 0.0: 0'u64
                else: uint64(pAct * 18446744073709551615.0)

  for _ in 0 ..< thermSweeps:
    discard lat.swendsenWangSweep(pThresh, rng)

  var sumE = 0.0
  var sumE2 = 0.0
  var sumM = 0.0
  var sumM2 = 0.0
  var sumM4 = 0.0
  var sumMaxC = 0.0
  var sumS2 = 0.0

  let invN = 1.0 / float64(lat.n)
  let qf = float64(q)

  for _ in 0 ..< measSweeps:
    let (alignedBonds, maxCluster, sumSq) = lat.swendsenWangSweep(pThresh, rng)
    let eSite = -float64(alignedBonds) * invN

    for s in 0 ..< q:
      lat.spinHist[s] = 0
    for i in 0 ..< lat.n:
      inc lat.spinHist[int(lat.spins[i])]
    var maxSpinCount = 0
    for s in 0 ..< q:
      if int(lat.spinHist[s]) > maxSpinCount:
        maxSpinCount = int(lat.spinHist[s])

    let mag = (qf * float64(maxSpinCount) * invN - 1.0) / (qf - 1.0)
    let mag2 = mag * mag

    sumE += eSite
    sumE2 += eSite * eSite
    sumM += mag
    sumM2 += mag2
    sumM4 += mag2 * mag2
    sumMaxC += float64(maxCluster) * invN
    sumS2 += sumSq * invN

  let invMeas = 1.0 / float64(measSweeps)
  let meanE = sumE * invMeas
  let meanE2 = sumE2 * invMeas
  let meanM = sumM * invMeas
  let meanM2 = sumM2 * invMeas
  let meanM4 = sumM4 * invMeas

  result.meanEnergy = meanE
  result.specificHeat = beta * beta * float64(lat.n) * detSqrt((meanE2 - meanE * meanE) * (meanE2 - meanE * meanE))
  result.meanMag = meanM
  result.susceptibility = float64(lat.n) * (meanM2 - meanM * meanM)
  result.binderU4 = if meanM2 > 1e-12: 1.0 - meanM4 / (3.0 * meanM2 * meanM2) else: 0.0
  result.meanMaxClusterFrac = sumMaxC * invMeas
  result.meanClusterS2 = sumS2 * invMeas
