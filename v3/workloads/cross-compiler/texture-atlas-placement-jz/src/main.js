function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
const columns = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const bounds = new Int32Array(new ArrayBuffer(4 * 4), 0, 4)

function __workloadChecksum() {
  let digest = 17
  let atlas = 0
  while (atlas < 12) {
    let x = 0
    while (x < 384) {
      columns[x] = 0
      x = x + 1
    }
    let page = 0
    while (page < 4) {
      bounds[page] = 0
      page = page + 1
    }
    let sprite = 0
    while (sprite < 120) {
      let natural_w = 5 + (sprite * 71 + quot(sprite, 9) * 19 + atlas * 31) % 29
      let natural_h = 4 + (sprite * 31 + quot(sprite, 11) * 47 + atlas * 17) % 31
      let winner_page = 4
      let winner_x = 0
      let winner_y = 0
      let winner_w = 0
      let winner_h = 0
      let best = 999999
      let contact = 999999
      page = 0
      while (page < 4) {
        let rotate = 0
        while (rotate < 2) {
          let width = natural_w
          let height = natural_h
          if (rotate == 1) {
            width = natural_h
            height = natural_w
          }
          x = 0
          while (x + width <= 96) {
            let base = page * 96 + x
            let y = 0
            let sum = 0
            let col = 0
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
        let col = 0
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
