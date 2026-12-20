module main

__global (
    pixels []int
    weights []int
    group_lo []int
    group_hi []int
    palette []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Selects a 16-color palette with weighted mixture splitting and remaps pixels by nearest color.
@[export: 'benchmark']
fn benchmark() int {
    if pixels.len == 0 {
        pixels = []int{len: 4096, init: 0}
    }
    if weights.len == 0 {
        weights = []int{len: 512, init: 0}
    }
    if group_lo.len == 0 {
        group_lo = []int{len: 16, init: 0}
    }
    if group_hi.len == 0 {
        group_hi = []int{len: 16, init: 0}
    }
    if palette.len == 0 {
        palette = []int{len: 16, init: 0}
    }
  mut digest := 17
  mut frame := 0
  for frame < 28 {
    mut index := 0
    for index < 512 {
      weights[index] = 0
      index = index + 1
    }
    index = 0
    for index < 4096 {
      mut x := index % 64
      mut y := index / 64
      mut r := (x / 9 + y / 15 + frame * 31 + index % 5) % 8
      mut g := (y / 6 + x / 11 + frame * 17 + index % 7) % 8
      mut b := (x / 11 + y / 13 + frame * 13 + index % 3) % 8
      mut packed := r * 64 + g * 8 + b
      pixels[index] = packed
      weights[packed] = weights[packed] + 1
      index = index + 1
    }
    group_lo[0] = 0
    group_hi[0] = 511
    mut groups := 1
    for groups < 16 {
      mut selected := 0
      mut best := 0
      mut group_id := 0
      for group_id < groups {
        mut lo := group_lo[group_id]
        mut hi := group_hi[group_id]
        mut count := 0
        mut color := lo
        for color <= hi {
          count = count + weights[color]
          color = color + 1
        }
        mut cost := count * (hi - lo)
        if cost > best {
          best = cost
          selected = group_id
        }
        group_id = group_id + 1
      }
      mut lo := group_lo[selected]
      mut hi := group_hi[selected]
      mut count := 0
      mut color := lo
      for color <= hi {
        count = count + weights[color]
        color = color + 1
      }
      color = lo
      mut left_count := weights[color]
      for 2 * left_count < count && color < hi - 1 {
        color = color + 1
        left_count = left_count + weights[color]
      }
      group_hi[selected] = color
      group_lo[groups] = color + 1
      group_hi[groups] = hi
      groups = groups + 1
    }
    mut group_id := 0
    for group_id < groups {
      mut color := group_lo[group_id]
      mut count := 0
      mut sr := 0
      mut sg := 0
      mut sb := 0
      for color <= group_hi[group_id] {
        mut weight := weights[color]
        count = count + weight
        sr = sr + weight * (color / 64)
        sg = sg + weight * ((color / 8) % 8)
        sb = sb + weight * (color % 8)
        color = color + 1
      }
      palette[group_id] = 0
      if count > 0 {
        palette[group_id] = (sr / count) * 64 + (sg / count) * 8 + sb / count
      }
      digest = mix(digest, palette[group_id])
      group_id = group_id + 1
    }
    index = 0
    for index < 4096 {
      mut color := pixels[index]
      mut r := color / 64
      mut g := (color / 8) % 8
      mut b := color % 8
      mut distance := 1000
      mut nearest := 0
      group_id = 0
      for group_id < groups {
        color = palette[group_id]
        mut dr := r - color / 64
        mut dg := g - (color / 8) % 8
        mut db := b - color % 8
        mut error_value := dr * dr * 2 + dg * dg * 3 + db * db
        if error_value < distance {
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
