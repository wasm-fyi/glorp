private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
private var heads = InlineArray<1024, Int32>(repeating: 0)
private var links = InlineArray<3072, Int32>(repeating: 0)
private var sku = InlineArray<3072, Int32>(repeating: 0)
private var price = InlineArray<3072, Int32>(repeating: 0)
private var totals = InlineArray<96, Int32>(repeating: 0)
private var counts = InlineArray<96, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var week: Int32 = 0
  while (week < 18) {
    var i: Int32 = 0
    while (i < 1024) {
      heads[Int(i)] = -1
      i = i + 1
    }
    i = 0
    while (i < 96) {
      totals[Int(i)] = 0
      counts[Int(i)] = 0
      i = i + 1
    }
    i = 0
    while (i < 3072) {
      var key: Int32 = (i * 853 + (i / 9) * 149 + week * 67) % 2707
      var slot: Int32 = (key * 677) % 1024
      sku[Int(i)] = key
      price[Int(i)] = (i * 557 + week * 17) % 1909 + 1
      links[Int(i)] = heads[Int(slot)]
      heads[Int(slot)] = i
      i = i + 1
    }
    i = 0
    while (i < 8192) {
      var key: Int32 = (i * 619 + (i / 21) * 411 + week * 107) % 3019
      var quantity: Int32 = ((i * 17) % 23) + 1
      var record: Int32 = heads[Int((key * 677) % 1024)]
      var region: Int32 = (i / 63) % 12
      while (record >= 0) {
        if (sku[Int(record)] == key) {
          var group: Int32 = region * 8 + (record * 11 + week) % 8
          totals[Int(group)] = totals[Int(group)] + price[Int(record)] * quantity
          counts[Int(group)] = counts[Int(group)] + 1
        }
        record = links[Int(record)]
      }
      i = i + 1
    }
    i = 0
    while (i < 96) {
      digest = mix(digest, totals[Int(i)])
      digest = mix(digest, counts[Int(i)])
      i = i + 1
    }
    week = week + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
