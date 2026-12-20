module main

__global (
    occupancy []int
    weight_map []int
    feature_x []int
    feature_y []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Places map labels at candidate anchors while scoring overlap, viewport clipping and crowding.
@[export: 'benchmark']
fn benchmark() int {
    if occupancy.len == 0 {
        occupancy = []int{len: 3072, init: 0}
    }
    if weight_map.len == 0 {
        weight_map = []int{len: 3072, init: 0}
    }
    if feature_x.len == 0 {
        feature_x = []int{len: 176, init: 0}
    }
    if feature_y.len == 0 {
        feature_y = []int{len: 176, init: 0}
    }
  mut digest := 17
  mut map_tile := 0
  for map_tile < 18 {
    mut pos := 0
    for pos < 3072 {
      occupancy[pos] = 0
      mut col := pos % 64
      mut row := pos / 64
      weight_map[pos] = (col * 17 + row * 29 + map_tile * 47 + (col / 7) * (row / 5) * 13) % 11
      pos = pos + 1
    }
    mut feature := 0
    for feature < 176 {
      mut x := (feature * 73 + (feature / 13) * map_tile * 17 + map_tile * 19) % 64
      mut y := (feature * 31 + (feature / 11) * map_tile * 17 + map_tile * 73) % 48
      if (feature + map_tile) % 5 < 3 {
        x = 21 + (feature * 97 + map_tile * 17) % 24
        y = 12 + (feature * 53 + map_tile * 43) % 21
      }
      feature_x[feature] = x
      feature_y[feature] = y
      occupancy[y * 64 + x] = occupancy[y * 64 + x] + 1
      feature = feature + 1
    }
    feature = 0
    for feature < 176 {
      mut width := 4 + (feature * 13 + map_tile * 17) % 18
      mut height := 2 + (feature * 43 + map_tile * 31) % 5
      mut chosen := 8
      mut best_x := 0
      mut best_y := 0
      mut winning := 1000000
      mut anchor := 0
      for anchor < 8 {
        mut left := feature_x[feature]
        mut top := feature_y[feature]
        if anchor % 4 == 0 {
          left = left + 2
        } else if anchor % 4 == 1 {
          left = left - width - 1
        } else if anchor % 4 == 2 {
          left = left - width / 2
        } else {
          left = left - width / 3
        }
        if anchor < 4 {
          top = top + 1
        } else {
          top = top - height - 1
        }
        if left >= 0 && top >= 0 && left + width <= 64 && top + height <= 48 {
          mut score := anchor
          mut row := 0
          for row < height {
            mut col := 0
            for col < width {
              pos = (top + row) * 64 + left + col
              score = score + weight_map[pos] + occupancy[pos] * 31
              col = col + 1
            }
            row = row + 1
          }
          if score < winning {
            winning = score
            chosen = anchor
            best_x = left
            best_y = top
          }
        }
        anchor = anchor + 1
      }
      digest = mix(digest, chosen)
      if chosen < 8 {
        mut row := 0
        for row < height {
          mut col := 0
          for col < width {
            pos = (best_y + row) * 64 + best_x + col
            occupancy[pos] = occupancy[pos] + 1
            col = col + 1
          }
          row = row + 1
        }
        digest = mix(digest, winning)
        digest = mix(digest, best_y * 64 + best_x)
      }
      feature = feature + 1
    }
    map_tile = map_tile + 1
  }
  return digest
}
