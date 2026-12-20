private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels.
private var zone_light = InlineArray<96, Int32>(repeating: 0)
private var lighting_minutes = InlineArray<96, Int32>(repeating: 0)
private var curtain = InlineArray<96, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var day: Int32 = 0
  while (day < 30) {
    var room: Int32 = 0
    while (room < 96) {
      lighting_minutes[Int(room)] = 0
      curtain[Int(room)] = 0
      room = room + 1
    }
    var hour: Int32 = 0
    while (hour < 112) {
      room = 0
      while (room < 96) {
        var shade: Int32 = (room * 37 + 7 * (hour / 5) + day * 19) % 77
        var solar: Int32 = 48 + (hour * 31 + day * 11) % 137
        if (shade < 28) {
          solar = solar * (23 + shade) / 63
        }
        var desired: Int32 = (room + 3 * day) % 37 + 101
        if (solar > desired + 19 && curtain[Int(room)] < 4) {
          curtain[Int(room)] = curtain[Int(room)] + 1
        } else if (solar < desired - 12 && curtain[Int(room)] > 0) {
          curtain[Int(room)] = curtain[Int(room)] - 1
        }
        zone_light[Int(room)] = solar * (8 - curtain[Int(room)]) / 8
        room = room + 1
      }
      room = 0
      while (room < 96) {
        var diffuse: Int32 = (zone_light[Int(room)] * 6 + zone_light[Int((room + 95) % 96)] + zone_light[Int((room + 1) % 96)]) / 8
        if (diffuse >= 96) {
          lighting_minutes[Int(room)] = lighting_minutes[Int(room)] + 5
        }
        room = room + 1
      }
      hour = hour + 1
    }
    room = 0
    while (room < 96) {
      digest = mix(digest, lighting_minutes[Int(room)] * 3 + curtain[Int(room)])
      room = room + 1
    }
    day = day + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
