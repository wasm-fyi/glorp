// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation.
///|
pub fn benchmark() -> Int {
  let spectral : FixedArray[Int] = FixedArray::make(576, 0)
  let prefix_sum : FixedArray[Int] = FixedArray::make(577, 0)
  let mut digest = 17
  let mut sweep = 0
  while (sweep < 32) {
    let mut beam = 0
    while (beam < 70) {
      prefix_sum[0] = 0
      let mut bucket = 0
      while (bucket < 576) {
        let mut energy = 12 + (bucket * 131 + beam * 71 + (bucket / 17) * sweep * 13) % 83
        let peak = (beam * 29 + sweep * 43) % 539 + 15
        let mut offset = bucket - peak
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
      let mut in_cluster = 0
      let mut cluster_peak = 0
      let mut cluster_energy = 0
      while (bucket < 561) {
        let mut window_sum = prefix_sum[bucket - 2] - prefix_sum[bucket - 15]
        window_sum = window_sum + prefix_sum[bucket + 16] - prefix_sum[bucket + 3]
        let energy = spectral[bucket]
        let mut signal_bin = 0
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
