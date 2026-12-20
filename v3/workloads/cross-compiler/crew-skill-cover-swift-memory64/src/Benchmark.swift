private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
private var optimal = InlineArray<512, Int32>(repeating: 0)
private var next_cost = InlineArray<512, Int32>(repeating: 0)
private var merged_map = InlineArray<512, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var project: Int32 = 0
  while (project < 48) {
    var subset: Int32 = 0
    while (subset < 512) {
      optimal[Int(subset)] = 20000
      subset = subset + 1
    }
    optimal[Int(0)] = 0
    var worker: Int32 = 0
    while (worker < 57) {
      var skills: Int32 = (worker * 53 + project * 31 + (worker / 11) * 173) % 512
      var charge: Int32 = 31 + (worker * 71 + project * 13 + (worker / 5) * 19) % 877
      subset = 0
      while (subset < 512) {
        next_cost[Int(subset)] = optimal[Int(subset)]
        subset = subset + 1
      }
      merged_map[Int(0)] = skills
      var value_stride: Int32 = 1
      while (value_stride < 512) {
        var added: Int32 = 0
        if ((skills / value_stride) % 2 == 0) {
          added = value_stride
        }
        subset = 0
        while (subset < value_stride) {
          merged_map[Int(subset + value_stride)] = merged_map[Int(subset)] + added
          subset = subset + 1
        }
        value_stride = value_stride * 2
      }
      subset = 0
      while (subset < 512) {
        var merged: Int32 = merged_map[Int(subset)]
        var quote: Int32 = optimal[Int(subset)] + charge
        if (quote < next_cost[Int(merged)]) {
          next_cost[Int(merged)] = quote
        }
        subset = subset + 1
      }
      subset = 0
      while (subset < 512) {
        optimal[Int(subset)] = next_cost[Int(subset)]
        subset = subset + 1
      }
      worker = worker + 1
    }
    var bit: Int32 = 1
    while (bit < 512) {
      subset = 0
      while (subset < 512) {
        if ((subset / bit) % 2 == 0) {
          var bigger: Int32 = subset + bit
          if (optimal[Int(bigger)] < optimal[Int(subset)]) {
            optimal[Int(subset)] = optimal[Int(bigger)]
          }
        }
        subset = subset + 1
      }
      bit = bit * 2
    }
    subset = 0
    while (subset < 512) {
      digest = mix(digest, optimal[Int(subset)])
      subset = subset + 1
    }
    project = project + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
