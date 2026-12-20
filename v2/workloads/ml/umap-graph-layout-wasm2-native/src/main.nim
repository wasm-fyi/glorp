{.push checks: off.}

import math_det
import knn_graph
import sgd_embed

proc glorp_heap_reset() {.importc.}

proc benchmark*(): uint64 {.exportc: "benchmark".} =
  glorp_heap_reset()
  var digest = 0xcbf29ce484222325'u64

  # Workload 1: 6 well-separated 8D clusters (144 points)
  let blobs = generateClusterBlobs(nPerCluster = 24, nClusters = 6, dim = 8, seed = 0x517cc1b727220a95'u64)
  let paramsBlobs = UmapParams(
    nNeighbors: 12,
    minDist: 0.1,
    spread: 1.0,
    nEpochs: 90,
    learningRate: 1.0,
    repulsionStrength: 1.0,
    negativeSampleRate: 5
  )
  let resBlobs = runUmapPipeline(blobs, paramsBlobs, 0x13579bdf2468ace0'u64)

  # Sanity checks: clusters must remain well-separated and k-NN preserved
  if resBlobs.clusterSeparation < 2.2 or resBlobs.knnPreservation < 0.30:
    return 0xDEAD000100000001'u64

  digest = fnvMixF64(digest, resBlobs.a)
  digest = fnvMixF64(digest, resBlobs.b)
  digest = fnvMixF64(digest, resBlobs.knnPreservation)
  digest = fnvMixF64(digest, resBlobs.clusterSeparation)
  for v in resBlobs.embedding:
    digest = fnvMixF64(digest, v)

  # Workload 2: 3D Swiss Roll manifold unrolling (140 points)
  let swiss = generateSwissRoll(nPoints = 140, seed = 0x9e3779b97f4a7c15'u64)
  let paramsSwiss = UmapParams(
    nNeighbors: 10,
    minDist: 0.25,
    spread: 1.2,
    nEpochs: 80,
    learningRate: 1.0,
    repulsionStrength: 1.0,
    negativeSampleRate: 5
  )
  let resSwiss = runUmapPipeline(swiss, paramsSwiss, 0x2468ace013579bdf'u64)

  if resSwiss.knnPreservation < 0.35:
    return 0xDEAD000100000002'u64

  digest = fnvMixF64(digest, resSwiss.a)
  digest = fnvMixF64(digest, resSwiss.b)
  digest = fnvMixF64(digest, resSwiss.knnPreservation)
  for v in resSwiss.embedding:
    digest = fnvMixF64(digest, v)

  digest
