@_extern(c, "clear_words")
private func bulkClear(_ output: UnsafeMutableRawPointer, _ count: Int)

private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
private var required = InlineArray<512, Int>(repeating: 0)
private var stock = InlineArray<512, Int>(repeating: 0)
private var ordered = InlineArray<512, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var forecast = 0
  while (forecast < 40) {
    var item = 0
    // Initialize contiguous working buffers before processing the records.
    if 512 > 0 {
      precondition(512 <= 512)
      withUnsafeMutablePointer(to: &required) { target in
        bulkClear(UnsafeMutableRawPointer(target), 512)
      }
      precondition(512 <= 512)
      withUnsafeMutablePointer(to: &ordered) { target in
        bulkClear(UnsafeMutableRawPointer(target), 512)
      }
    }
    while (item < 512) {
      if (item > 463) {
        required[item] = 20 + (item * 71 + forecast * 31) % 127
      }
      stock[item] = (item * 31 + (item / 19) * 17 + forecast * 43) % 93
      item = item + 1
    }
    item = 512
    while (item > 0) {
      item = item - 1
      var missing = required[item] - stock[item]
      if (missing > 0) {
        var lot = 3 + (item * 13 + forecast * 11) % 41
        var amount = ((missing + lot - 1) / lot) * lot
        ordered[item] = amount % 1000003
        if (item > 0) {
          var requirement = 0
          var count = 1 + (item * 97 + forecast * 31) % 5
          while (requirement < count) {
            var component_id = (item * (17 + requirement * 31) + forecast * 19 + (item / 11) * 7) % item
            var units = 1 + (item * 31 + requirement * 7 + forecast) % 5
            var projected = required[component_id] + amount * units
            if (projected > 8000000) {
              projected = 8000000
            }
            required[component_id] = projected
            requirement = requirement + 1
          }
        }
      }
    }
    item = 0
    while (item < 512) {
      digest = mix(digest, ordered[item])
      item = item + 1
    }
    forecast = forecast + 1
  }
  return digest
}
