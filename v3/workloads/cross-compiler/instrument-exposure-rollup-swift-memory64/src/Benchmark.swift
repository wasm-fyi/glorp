private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Accumulates optical exposure and saturation counts over masked tiles from a bank of inspection sensors.
private var luminance = InlineArray<20480, Int32>(repeating: 0)
private var usable = InlineArray<20480, Int32>(repeating: 0)
private var tile_exposure = InlineArray<80, Int32>(repeating: 0)
private var tile_saturation = InlineArray<80, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var frame: Int32 = 0
  while (frame < 18) {
    var i: Int32 = 0
    while (i < 20480) {
      var x: Int32 = i % 160
      var y: Int32 = i / 160
      luminance[Int(i)] = (x * 31 + y * 19 + x * y * 13 + (x / 17) * frame * 47) % 1024
      var mask_value: Int32 = 1
      if ((x * 11 + y * 17 + frame * 31) % 73 < 7) {
        mask_value = 0
      }
      usable[Int(i)] = mask_value
      i = i + 1
    }
    i = 0
    while (i < 80) {
      tile_exposure[Int(i)] = 0
      tile_saturation[Int(i)] = 0
      i = i + 1
    }
    i = 0
    while (i < 20480) {
      var x: Int32 = i % 160
      var y: Int32 = i / 160
      var tile: Int32 = (x / 16) + 10 * (y / 16)
      var reading: Int32 = luminance[Int(i)]
      tile_exposure[Int(tile)] = tile_exposure[Int(tile)] + reading * usable[Int(i)]
      if (reading >= 984 && usable[Int(i)] > 0) {
        tile_saturation[Int(tile)] = tile_saturation[Int(tile)] + 1
      }
      i = i + 1
    }
    i = 0
    while (i < 80) {
      digest = mix(digest, tile_exposure[Int(i)])
      digest = mix(digest, tile_saturation[Int(i)])
      i = i + 1
    }
    frame = frame + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
