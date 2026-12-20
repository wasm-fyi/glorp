private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.
private var pixels = InlineArray<4096, Int32>(repeating: 0)
private var weights = InlineArray<512, Int32>(repeating: 0)
private var group_lo = InlineArray<16, Int32>(repeating: 0)
private var group_hi = InlineArray<16, Int32>(repeating: 0)
private var palette = InlineArray<16, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var frame: Int32 = 0
  while (frame < 28) {
    var index: Int32 = 0
    while (index < 512) {
      weights[Int(index)] = 0
      index = index + 1
    }
    index = 0
    while (index < 4096) {
      var x: Int32 = index % 64
      var y: Int32 = index / 64
      var r: Int32 = (x / 9 + y / 15 + frame * 31 + index % 5) % 8
      var g: Int32 = (y / 6 + x / 11 + frame * 17 + index % 7) % 8
      var b: Int32 = (x / 11 + y / 13 + frame * 13 + index % 3) % 8
      var packed: Int32 = r * 64 + g * 8 + b
      pixels[Int(index)] = packed
      weights[Int(packed)] = weights[Int(packed)] + 1
      index = index + 1
    }
    group_lo[Int(0)] = 0
    group_hi[Int(0)] = 511
    var groups: Int32 = 1
    while (groups < 16) {
      var selected: Int32 = 0
      var best: Int32 = 0
      var group_id: Int32 = 0
      while (group_id < groups) {
        var lo: Int32 = group_lo[Int(group_id)]
        var hi: Int32 = group_hi[Int(group_id)]
        var count: Int32 = 0
        var color: Int32 = lo
        while (color <= hi) {
          count = count + weights[Int(color)]
          color = color + 1
        }
        var cost: Int32 = count * (hi - lo)
        if (cost > best) {
          best = cost
          selected = group_id
        }
        group_id = group_id + 1
      }
      var lo: Int32 = group_lo[Int(selected)]
      var hi: Int32 = group_hi[Int(selected)]
      var count: Int32 = 0
      var color: Int32 = lo
      while (color <= hi) {
        count = count + weights[Int(color)]
        color = color + 1
      }
      color = lo
      var left_count: Int32 = weights[Int(color)]
      while (2 * left_count < count && color < hi - 1) {
        color = color + 1
        left_count = left_count + weights[Int(color)]
      }
      group_hi[Int(selected)] = color
      group_lo[Int(groups)] = color + 1
      group_hi[Int(groups)] = hi
      groups = groups + 1
    }
    var group_id: Int32 = 0
    while (group_id < groups) {
      var color: Int32 = group_lo[Int(group_id)]
      var count: Int32 = 0
      var sr: Int32 = 0
      var sg: Int32 = 0
      var sb: Int32 = 0
      while (color <= group_hi[Int(group_id)]) {
        var weight: Int32 = weights[Int(color)]
        count = count + weight
        sr = sr + weight * (color / 64)
        sg = sg + weight * ((color / 8) % 8)
        sb = sb + weight * (color % 8)
        color = color + 1
      }
      palette[Int(group_id)] = 0
      if (count > 0) {
        palette[Int(group_id)] = (sr / count) * 64 + (sg / count) * 8 + sb / count
      }
      digest = mix(digest, palette[Int(group_id)])
      group_id = group_id + 1
    }
    index = 0
    while (index < 4096) {
      var color: Int32 = pixels[Int(index)]
      var r: Int32 = color / 64
      var g: Int32 = (color / 8) % 8
      var b: Int32 = color % 8
      var distance: Int32 = 1000
      var nearest: Int32 = 0
      group_id = 0
      while (group_id < groups) {
        color = palette[Int(group_id)]
        var dr: Int32 = r - color / 64
        var dg: Int32 = g - (color / 8) % 8
        var db: Int32 = b - color % 8
        var error_value: Int32 = dr * dr * 2 + dg * dg * 3 + db * db
        if (error_value < distance) {
          distance = error_value
          nearest = group_id
        }
        group_id = group_id + 1
      }
      digest = mix(digest, nearest)
      index = index + 1
    }
    frame = frame + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
