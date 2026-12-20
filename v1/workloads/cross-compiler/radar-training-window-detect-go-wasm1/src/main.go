package main

var spectral [576]int32
var prefix_sum [577]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var sweep int32 = 0
  for (sweep < 32) {
    var beam int32 = 0
    for (beam < 70) {
      prefix_sum[0] = 0
      var bucket int32 = 0
      for (bucket < 576) {
        var energy int32 = 12 + (bucket * 131 + beam * 71 + (bucket / 17) * sweep * 13) % 83
        var peak int32 = (beam * 29 + sweep * 43) % 539 + 15
        var offset int32 = bucket - peak
        if (offset < 0) {
          offset = 0 - offset
        }
        if (offset < 8) {
          energy = energy + 340 - offset * 26
        }
        if ((bucket * 19 + beam * 17 + sweep * 13) % 113 < 3) {
          energy = energy + 72
        }
        spectral[bucket] = energy
        prefix_sum[bucket + 1] = prefix_sum[bucket] + energy
        bucket = bucket + 1
      }
      bucket = 15
      var in_cluster int32 = 0
      var cluster_peak int32 = 0
      var cluster_energy int32 = 0
      for (bucket < 561) {
        var window_sum int32 = prefix_sum[bucket - 2] - prefix_sum[bucket - 15]
        window_sum = window_sum + prefix_sum[bucket + 16] - prefix_sum[bucket + 3]
        var energy int32 = spectral[bucket]
        var signal_bin int32 = 0
        if (energy * 26 > window_sum * 3) {
          signal_bin = 1
          if (in_cluster == 0 || energy > cluster_energy) {
            cluster_peak = bucket
            cluster_energy = energy
          }
          in_cluster = 1
        }
        if (signal_bin == 0 && in_cluster == 1) {
          digest = mix(digest, cluster_peak)
          digest = mix(digest, cluster_energy)
          in_cluster = 0
        }
        bucket = bucket + 1
      }
      if (in_cluster == 1) {
        digest = mix(digest, cluster_peak)
        digest = mix(digest, cluster_energy)
      }
      digest = mix(digest, beam)
      beam = beam + 1
    }
    sweep = sweep + 1
  }
  return digest
}

func main() {}
