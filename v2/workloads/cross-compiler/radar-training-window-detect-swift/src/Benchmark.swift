private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation.
private var spectral = InlineArray<576, Int>(repeating: 0)
private var prefix_sum = InlineArray<577, Int>(repeating: 0)
private func blockOfPrefixSums(_ first: Int) -> SIMD4<Int32> {
  withUnsafePointer(to: &prefix_sum) { buffer in
    UnsafeRawPointer(buffer).loadUnaligned(
      fromByteOffset: first * MemoryLayout<Int>.stride, as: SIMD4<Int32>.self)
  }
}

@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var sweep = 0
  while (sweep < 32) {
    var beam = 0
    while (beam < 70) {
      prefix_sum[0] = 0
      var bucket = 0
      while (bucket < 576) {
        var energy = 12 + (bucket * 131 + beam * 71 + (bucket / 17) * sweep * 13) % 83
        var peak = (beam * 29 + sweep * 43) % 539 + 15
        var offset = bucket - peak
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
      var in_cluster = 0
      var cluster_peak = 0
      var cluster_energy = 0
      while bucket + 4 <= 561 {
        // The four training-window thresholds are independent. Keep peak
        // consolidation in order when feeding the mask to the cluster state.
        let a = blockOfPrefixSums(bucket - 2)
        let b = blockOfPrefixSums(bucket - 15)
        let c = blockOfPrefixSums(bucket + 16)
        let d = blockOfPrefixSums(bucket + 3)
        let windows = a &- b &+ c &- d
        let powers = withUnsafePointer(to: &spectral) { buffer in
          UnsafeRawPointer(buffer).loadUnaligned(
            fromByteOffset: bucket * MemoryLayout<Int>.stride, as: SIMD4<Int32>.self)
        }
        let exceeds = (powers &* SIMD4(repeating: 26)) .> (windows &* SIMD4(repeating: 3))
        for lane in 0..<4 {
          let power = Int(powers[lane])
          if exceeds[lane] {
            if in_cluster == 0 || power > cluster_energy {
              cluster_peak = bucket + lane
              cluster_energy = power
            }
            in_cluster = 1
          } else if in_cluster == 1 {
            digest = mix(digest, cluster_peak)
            digest = mix(digest, cluster_energy)
            in_cluster = 0
          }
        }
        bucket += 4
      }
      while (bucket < 561) {
        var window_sum = prefix_sum[bucket - 2] - prefix_sum[bucket - 15]
        window_sum = window_sum + prefix_sum[bucket + 16] - prefix_sum[bucket + 3]
        var energy = spectral[bucket]
        var signal_bin = 0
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
