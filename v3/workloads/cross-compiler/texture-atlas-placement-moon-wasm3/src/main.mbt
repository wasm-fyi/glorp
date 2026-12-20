// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
///|
pub fn benchmark() -> Int {
  let columns : FixedArray[Int] = FixedArray::make(384, 0)
  let bounds : FixedArray[Int] = FixedArray::make(4, 0)
  let mut digest = 17
  let mut atlas = 0
  while (atlas < 12) {
    let mut x = 0
    while (x < 384) {
      columns[x] = 0
      x = x + 1
    }
    let mut page = 0
    while (page < 4) {
      bounds[page] = 0
      page = page + 1
    }
    let mut sprite = 0
    while (sprite < 120) {
      let natural_w = 5 + (sprite * 71 + (sprite / 9) * 19 + atlas * 31) % 29
      let natural_h = 4 + (sprite * 31 + (sprite / 11) * 47 + atlas * 17) % 31
      let mut winner_page = 4
      let mut winner_x = 0
      let mut winner_y = 0
      let mut winner_w = 0
      let mut winner_h = 0
      let mut best = 999999
      let mut contact = 999999
      page = 0
      while (page < 4) {
        let mut rotate = 0
        while (rotate < 2) {
          let mut width = natural_w
          let mut height = natural_h
          if (rotate == 1) {
            width = natural_h
            height = natural_w
          }
          x = 0
          while (x + width <= 96) {
            let base = page * 96 + x
            let mut y = 0
            let mut sum = 0
            let mut col = 0
            while (col < width) {
              let level = columns[base + col]
              if (level > y) {
                y = level
              }
              sum = sum + level
              col = col + 1
            }
            let top = y + height
            let gap = width * y - sum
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
        let mut col = 0
        while (col < winner_w) {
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
    while (page < 4) {
      digest = mix(digest, bounds[page])
      page = page + 1
    }
    atlas = atlas + 1
  }
  return digest
}
