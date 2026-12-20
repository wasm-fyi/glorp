package main

occupancy: [3072]i32
weight_map: [3072]i32
feature_x: [176]i32
feature_y: [176]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Places map labels at candidate anchors for scoring overlap, viewport clipping and crowding.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  map_tile: i32 = 0
  for (map_tile < 18) {
    pos: i32 = 0
    for (pos < 3072) {
      occupancy[pos] = 0
      col: i32 = pos % 64
      row: i32 = pos / 64
      weight_map[pos] = (col * 17 + row * 29 + map_tile * 47 + (col / 7) * (row / 5) * 13) % 11
      pos = pos + 1
    }
    feature: i32 = 0
    for (feature < 176) {
      x: i32 = (feature * 73 + (feature / 13) * map_tile * 17 + map_tile * 19) % 64
      y: i32 = (feature * 31 + (feature / 11) * map_tile * 17 + map_tile * 73) % 48
      if ((feature + map_tile) % 5 < 3) {
        x = 21 + (feature * 97 + map_tile * 17) % 24
        y = 12 + (feature * 53 + map_tile * 43) % 21
      }
      feature_x[feature] = x
      feature_y[feature] = y
      occupancy[y * 64 + x] = occupancy[y * 64 + x] + 1
      feature = feature + 1
    }
    feature = 0
    for (feature < 176) {
      width: i32 = 4 + (feature * 13 + map_tile * 17) % 18
      height: i32 = 2 + (feature * 43 + map_tile * 31) % 5
      chosen: i32 = 8
      best_x: i32 = 0
      best_y: i32 = 0
      winning: i32 = 1000000
      anchor: i32 = 0
      for (anchor < 8) {
        left: i32 = feature_x[feature]
        top: i32 = feature_y[feature]
        if (anchor % 4 == 0) {
          left = left + 2
        } else if (anchor % 4 == 1) {
          left = left - width - 1
        } else if (anchor % 4 == 2) {
          left = left - width / 2
        } else {
          left = left - width / 3
        }
        if (anchor < 4) {
          top = top + 1
        } else {
          top = top - height - 1
        }
        if (left >= 0 && top >= 0 && left + width <= 64 && top + height <= 48) {
          score: i32 = anchor
          row: i32 = 0
          for (row < height) {
            col: i32 = 0
            for (col < width) {
              pos = (top + row) * 64 + left + col
              score = score + weight_map[pos] + occupancy[pos] * 31
              col = col + 1
            }
            row = row + 1
          }
          if (score < winning) {
            winning = score
            chosen = anchor
            best_x = left
            best_y = top
          }
        }
        anchor = anchor + 1
      }
      digest = mix(digest, chosen)
      if (chosen < 8) {
        row: i32 = 0
        for (row < height) {
          col: i32 = 0
          for (col < width) {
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
