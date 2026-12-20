// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.
///|
pub fn benchmark() -> Int {
  let pixels : FixedArray[Int] = FixedArray::make(4096, 0)
  let weights : FixedArray[Int] = FixedArray::make(512, 0)
  let group_lo : FixedArray[Int] = FixedArray::make(16, 0)
  let group_hi : FixedArray[Int] = FixedArray::make(16, 0)
  let palette : FixedArray[Int] = FixedArray::make(16, 0)
  let mut digest = 17
  let mut frame = 0
  while (frame < 28) {
    let mut index = 0
    while (index < 512) {
      weights[index] = 0
      index = index + 1
    }
    index = 0
    while (index < 4096) {
      let x = index % 64
      let y = index / 64
      let r = (x / 9 + y / 15 + frame * 31 + index % 5) % 8
      let g = (y / 6 + x / 11 + frame * 17 + index % 7) % 8
      let b = (x / 11 + y / 13 + frame * 13 + index % 3) % 8
      let packed = r * 64 + g * 8 + b
      pixels[index] = packed
      weights[packed] = weights[packed] + 1
      index = index + 1
    }
    group_lo[0] = 0
    group_hi[0] = 511
    let mut groups = 1
    while (groups < 16) {
      let mut selected = 0
      let mut best = 0
      let mut group_id = 0
      while (group_id < groups) {
        let lo = group_lo[group_id]
        let hi = group_hi[group_id]
        let mut count = 0
        let mut color = lo
        while (color <= hi) {
          count = count + weights[color]
          color = color + 1
        }
        let cost = count * (hi - lo)
        if (cost > best) {
          best = cost
          selected = group_id
        }
        group_id = group_id + 1
      }
      let lo = group_lo[selected]
      let hi = group_hi[selected]
      let mut count = 0
      let mut color = lo
      while (color <= hi) {
        count = count + weights[color]
        color = color + 1
      }
      color = lo
      let mut left_count = weights[color]
      while (2 * left_count < count && color < hi - 1) {
        color = color + 1
        left_count = left_count + weights[color]
      }
      group_hi[selected] = color
      group_lo[groups] = color + 1
      group_hi[groups] = hi
      groups = groups + 1
    }
    let mut group_id = 0
    while (group_id < groups) {
      let mut color = group_lo[group_id]
      let mut count = 0
      let mut sr = 0
      let mut sg = 0
      let mut sb = 0
      while (color <= group_hi[group_id]) {
        let weight = weights[color]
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
    while (index < 4096) {
      let mut color = pixels[index]
      let r = color / 64
      let g = (color / 8) % 8
      let b = color % 8
      let mut distance = 1000
      let mut nearest = 0
      group_id = 0
      while (group_id < groups) {
        color = palette[group_id]
        let dr = r - color / 64
        let dg = g - (color / 8) % 8
        let db = b - color % 8
        let error_value = dr * dr * 2 + dg * dg * 3 + db * db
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
