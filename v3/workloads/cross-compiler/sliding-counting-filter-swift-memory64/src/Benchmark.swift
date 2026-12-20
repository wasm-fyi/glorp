private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.
private var recent = InlineArray<384, Int32>(repeating: 0)
private var exact = InlineArray<4096, Int32>(repeating: 0)
private var hashed = InlineArray<1024, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var site: Int32 = 0
  while (site < 30) {
    var pos: Int32 = 0
    while (pos < 1024) {
      hashed[Int(pos)] = 0
      pos = pos + 1
    }
    pos = 0
    while (pos < 4096) {
      exact[Int(pos)] = 0
      pos = pos + 1
    }
    var packet: Int32 = 0
    var predicted: Int32 = 0
    var duplicate: Int32 = 0
    var false_positive: Int32 = 0
    while (packet < 8192) {
      var slot: Int32 = packet % 384
      if (packet >= 384) {
        var previous_id: Int32 = recent[Int(slot)]
        var a: Int32 = (previous_id * 73 + (previous_id / 13) * 31 + site * 29) % 1024
        var b: Int32 = (previous_id * 19 + (previous_id / 31) * 47 + site * 17) % 1024
        var c: Int32 = (previous_id * 47 + (previous_id / 11) * 73 + site * 13) % 1024
        hashed[Int(a)] = hashed[Int(a)] - 1
        hashed[Int(b)] = hashed[Int(b)] - 1
        hashed[Int(c)] = hashed[Int(c)] - 1
        exact[Int(previous_id)] = exact[Int(previous_id)] - 1
      }
      var device_id: Int32 = (packet * 193 + (packet / 17) * 71 + site * 83) % 4096
      if ((packet * 71 + site * 29) % 83 < 34) {
        device_id = (packet * 53 + (packet / 23) * 71 + site * 17) % 384
      }
      var a: Int32 = (device_id * 73 + (device_id / 13) * 31 + site * 29) % 1024
      var b: Int32 = (device_id * 19 + (device_id / 31) * 47 + site * 17) % 1024
      var c: Int32 = (device_id * 47 + (device_id / 11) * 73 + site * 13) % 1024
      if (hashed[Int(a)] > 0 && hashed[Int(b)] > 0 && hashed[Int(c)] > 0) {
        predicted = predicted + 1
        if (exact[Int(device_id)] == 0) {
          false_positive = false_positive + 1
        }
      }
      if (exact[Int(device_id)] > 0) {
        duplicate = duplicate + 1
      }
      hashed[Int(a)] = hashed[Int(a)] + 1
      hashed[Int(b)] = hashed[Int(b)] + 1
      hashed[Int(c)] = hashed[Int(c)] + 1
      exact[Int(device_id)] = exact[Int(device_id)] + 1
      recent[Int(slot)] = device_id
      if (packet % 67 == 0) {
        digest = mix(digest, predicted)
        digest = mix(digest, duplicate)
        digest = mix(digest, false_positive)
      }
      packet = packet + 1
    }
    digest = mix(digest, predicted)
    digest = mix(digest, duplicate)
    digest = mix(digest, false_positive)
    site = site + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
