package main

pixels: [4096]i32
weights: [512]i32
group_lo: [16]i32
group_hi: [16]i32
palette: [16]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  frame: i32 = 0
  for (frame < 28) {
    index: i32 = 0
    for (index < 512) {
      weights[index] = 0
      index = index + 1
    }
    index = 0
    for (index < 4096) {
      x: i32 = index % 64
      y: i32 = index / 64
      r: i32 = (x / 9 + y / 15 + frame * 31 + index % 5) % 8
      g: i32 = (y / 6 + x / 11 + frame * 17 + index % 7) % 8
      b: i32 = (x / 11 + y / 13 + frame * 13 + index % 3) % 8
      packed: i32 = r * 64 + g * 8 + b
      pixels[index] = packed
      weights[packed] = weights[packed] + 1
      index = index + 1
    }
    group_lo[0] = 0
    group_hi[0] = 511
    groups: i32 = 1
    for (groups < 16) {
      selected: i32 = 0
      best: i32 = 0
      group_id: i32 = 0
      for (group_id < groups) {
        lo: i32 = group_lo[group_id]
        hi: i32 = group_hi[group_id]
        count: i32 = 0
        color: i32 = lo
        for (color <= hi) {
          count = count + weights[color]
          color = color + 1
        }
        cost: i32 = count * (hi - lo)
        if (cost > best) {
          best = cost
          selected = group_id
        }
        group_id = group_id + 1
      }
      lo: i32 = group_lo[selected]
      hi: i32 = group_hi[selected]
      count: i32 = 0
      color: i32 = lo
      for (color <= hi) {
        count = count + weights[color]
        color = color + 1
      }
      color = lo
      left_count: i32 = weights[color]
      for (2 * left_count < count && color < hi - 1) {
        color = color + 1
        left_count = left_count + weights[color]
      }
      group_hi[selected] = color
      group_lo[groups] = color + 1
      group_hi[groups] = hi
      groups = groups + 1
    }
    group_id: i32 = 0
    for (group_id < groups) {
      color: i32 = group_lo[group_id]
      count: i32 = 0
      sr: i32 = 0
      sg: i32 = 0
      sb: i32 = 0
      for (color <= group_hi[group_id]) {
        weight: i32 = weights[color]
        count = count + weight
        sr = sr + weight * (color / 64)
        sg = sg + weight * ((color / 8) % 8)
        sb = sb + weight * (color % 8)
        color = color + 1
      }
      palette[group_id] = 0
      if (count > 0) {
        palette[group_id] = (sr / count) * 64 + (sg / count) * 8 + sb / count
      }
      digest = mix(digest, palette[group_id])
      group_id = group_id + 1
    }
    index = 0
    for (index < 4096) {
      color: i32 = pixels[index]
      r: i32 = color / 64
      g: i32 = (color / 8) % 8
      b: i32 = color % 8
      distance: i32 = 1000
      nearest: i32 = 0
      group_id = 0
      for (group_id < groups) {
        color = palette[group_id]
        dr: i32 = r - color / 64
        dg: i32 = g - (color / 8) % 8
        db: i32 = b - color % 8
        error_value: i32 = dr * dr * 2 + dg * dg * 3 + db * db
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
