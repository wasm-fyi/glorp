private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
private var energy = InlineArray<192, Int32>(repeating: 0)
private var price = InlineArray<193, Int32>(repeating: 0)
private var cheaper = InlineArray<193, Int32>(repeating: 0)
private var station_stack = InlineArray<193, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var route: Int32 = 0
  while (route < 32) {
    var i: Int32 = 0
    var capacity: Int32 = 30 + route % 11
    while (i < 192) {
      energy[Int(i)] = 2 + (i * 17 + route * 11 + (i / 9) * 23) % 13
      price[Int(i)] = 3 + (i * 31 + route * 23 + (i / 11) * 17) % 113
      i = i + 1
    }
    price[Int(192)] = 0
    station_stack[Int(0)] = 192
    var used: Int32 = 1
    i = 192
    while (i > 0) {
      i = i - 1
      var dropping: Int32 = 1
      while (used > 0 && dropping > 0) {
        var ahead: Int32 = station_stack[Int(used - 1)]
        if (price[Int(ahead)] >= price[Int(i)]) {
          used = used - 1
        } else {
          dropping = 0
        }
      }
      cheaper[Int(i)] = station_stack[Int(used - 1)]
      station_stack[Int(used)] = i
      used = used + 1
    }
    var stored: Int32 = 0
    var expense: Int32 = 0
    i = 0
    while (i < 192) {
      var desired: Int32 = 0
      var j: Int32 = i
      while (j < cheaper[Int(i)] && desired < capacity) {
        desired = desired + energy[Int(j)]
        j = j + 1
      }
      if (desired > capacity) {
        desired = capacity
      }
      if (desired > stored) {
        expense = expense + (desired - stored) * price[Int(i)]
        stored = desired
      }
      stored = stored - energy[Int(i)]
      i = i + 1
    }
    digest = mix(digest, expense)
    route = route + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
