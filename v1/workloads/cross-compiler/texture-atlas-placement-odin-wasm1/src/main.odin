package main

columns: [384]i32
bounds: [4]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  atlas: i32 = 0
  for (atlas < 12) {
    x: i32 = 0
    for (x < 384) {
      columns[x] = 0
      x = x + 1
    }
    page: i32 = 0
    for (page < 4) {
      bounds[page] = 0
      page = page + 1
    }
    sprite: i32 = 0
    for (sprite < 120) {
      natural_w: i32 = 5 + (sprite * 71 + (sprite / 9) * 19 + atlas * 31) % 29
      natural_h: i32 = 4 + (sprite * 31 + (sprite / 11) * 47 + atlas * 17) % 31
      winner_page: i32 = 4
      winner_x: i32 = 0
      winner_y: i32 = 0
      winner_w: i32 = 0
      winner_h: i32 = 0
      best: i32 = 999999
      contact: i32 = 999999
      page = 0
      for (page < 4) {
        rotate: i32 = 0
        for (rotate < 2) {
          width: i32 = natural_w
          height: i32 = natural_h
          if (rotate == 1) {
            width = natural_h
            height = natural_w
          }
          x = 0
          for (x + width <= 96) {
            base: i32 = page * 96 + x
            y: i32 = 0
            sum: i32 = 0
            col: i32 = 0
            for (col < width) {
              level: i32 = columns[base + col]
              if (level > y) {
                y = level
              }
              sum = sum + level
              col = col + 1
            }
            top: i32 = y + height
            gap: i32 = width * y - sum
            if (top <= 384 && (top < best || (top == best && gap < contact))) {
              best = top
              contact = gap
              winner_page = page
              winner_x = x
              winner_y = y
              winner_w = width
              winner_h = height
            }
            x = x + 4
          }
          rotate = rotate + 1
        }
        page = page + 1
      }
      digest = mix(digest, winner_page)
      if (winner_page < 4) {
        digest = mix(digest, winner_x)
        digest = mix(digest, winner_y)
        digest = mix(digest, winner_w * 64 + winner_h)
        col: i32 = 0
        for (col < winner_w) {
          columns[winner_page * 96 + winner_x + col] = best
          col = col + 1
        }
        if (best > bounds[winner_page]) {
          bounds[winner_page] = best
        }
      }
      sprite = sprite + 1
    }
    page = 0
    for (page < 4) {
      digest = mix(digest, bounds[page])
      page = page + 1
    }
    atlas = atlas + 1
  }
  return digest
}
