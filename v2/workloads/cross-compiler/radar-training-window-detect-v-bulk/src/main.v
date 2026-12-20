module main

__global (
    spectral []int
    prefix_sum []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation.
@[export: 'benchmark']
fn benchmark() int {
    if spectral.len == 0 {
        spectral = []int{len: 576, init: 0}
    }
    if prefix_sum.len == 0 {
        prefix_sum = []int{len: 577, init: 0}
    }
  mut digest := 17
  mut sweep := 0
  for sweep < 32 {
    mut beam := 0
    for beam < 70 {
      prefix_sum[0] = 0
      mut bucket := 0
      for bucket < 576 {
        mut energy := 12 + (bucket * 131 + beam * 71 + (bucket / 17) * sweep * 13) % 83
        mut peak := (beam * 29 + sweep * 43) % 539 + 15
        mut offset := bucket - peak
        if offset < 0 {
          offset = 0 - offset
        }
        if offset < 8 {
          energy = energy + 340 - offset * 26
        }
        if (bucket * 19 + beam * 17 + sweep * 13) % 113 < 3 {
          energy = energy + 72
        }
        spectral[bucket] = energy
        prefix_sum[bucket + 1] = prefix_sum[bucket] + energy
        bucket = bucket + 1
      }
      bucket = 15
      mut in_cluster := 0
      mut cluster_peak := 0
      mut cluster_energy := 0
      for bucket < 561 {
        mut window_sum := prefix_sum[bucket - 2] - prefix_sum[bucket - 15]
        window_sum = window_sum + prefix_sum[bucket + 16] - prefix_sum[bucket + 3]
        mut energy := spectral[bucket]
        mut signal_bin := 0
        if energy * 26 > window_sum * 3 {
          signal_bin = 1
          if in_cluster == 0 || energy > cluster_energy {
            cluster_peak = bucket
            cluster_energy = energy
          }
          in_cluster = 1
        }
        if signal_bin == 0 && in_cluster == 1 {
          digest = mix(digest, cluster_peak)
          digest = mix(digest, cluster_energy)
          in_cluster = 0
        }
        bucket = bucket + 1
      }
      if in_cluster == 1 {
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
