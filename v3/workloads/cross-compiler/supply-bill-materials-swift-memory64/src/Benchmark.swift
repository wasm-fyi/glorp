private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
private var required = InlineArray<512, Int32>(repeating: 0)
private var stock = InlineArray<512, Int32>(repeating: 0)
private var ordered = InlineArray<512, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var forecast: Int32 = 0
  while (forecast < 40) {
    var item: Int32 = 0
    while (item < 512) {
      required[Int(item)] = 0
      if (item > 463) {
        required[Int(item)] = 20 + (item * 71 + forecast * 31) % 127
      }
      stock[Int(item)] = (item * 31 + (item / 19) * 17 + forecast * 43) % 93
      ordered[Int(item)] = 0
      item = item + 1
    }
    item = 512
    while (item > 0) {
      item = item - 1
      var missing: Int32 = required[Int(item)] - stock[Int(item)]
      if (missing > 0) {
        var lot: Int32 = 3 + (item * 13 + forecast * 11) % 41
        var amount: Int32 = ((missing + lot - 1) / lot) * lot
        ordered[Int(item)] = amount % 1000003
        if (item > 0) {
          var requirement: Int32 = 0
          var count: Int32 = 1 + (item * 97 + forecast * 31) % 5
          while (requirement < count) {
            var component_id: Int32 = (item * (17 + requirement * 31) + forecast * 19 + (item / 11) * 7) % item
            var units: Int32 = 1 + (item * 31 + requirement * 7 + forecast) % 5
            var projected: Int32 = required[Int(component_id)] + amount * units
            if (projected > 8000000) {
              projected = 8000000
            }
            required[Int(component_id)] = projected
            requirement = requirement + 1
          }
        }
      }
    }
    item = 0
    while (item < 512) {
      digest = mix(digest, ordered[Int(item)])
      item = item + 1
    }
    forecast = forecast + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
