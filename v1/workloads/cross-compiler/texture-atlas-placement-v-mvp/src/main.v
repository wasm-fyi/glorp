module main

__global (
    columns []int
    bounds []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
@[export: 'benchmark']
fn benchmark() int {
    if columns.len == 0 {
        columns = []int{len: 384, init: 0}
    }
    if bounds.len == 0 {
        bounds = []int{len: 4, init: 0}
    }
  mut digest := 17
  mut atlas := 0
  for atlas < 12 {
    mut x := 0
    for x < 384 {
      columns[x] = 0
      x = x + 1
    }
    mut page := 0
    for page < 4 {
      bounds[page] = 0
      page = page + 1
    }
    mut sprite := 0
    for sprite < 120 {
      mut natural_w := 5 + (sprite * 71 + (sprite / 9) * 19 + atlas * 31) % 29
      mut natural_h := 4 + (sprite * 31 + (sprite / 11) * 47 + atlas * 17) % 31
      mut winner_page := 4
      mut winner_x := 0
      mut winner_y := 0
      mut winner_w := 0
      mut winner_h := 0
      mut best := 999999
      mut contact := 999999
      page = 0
      for page < 4 {
        mut rotate := 0
        for rotate < 2 {
          mut width := natural_w
          mut height := natural_h
          if rotate == 1 {
            width = natural_h
            height = natural_w
          }
          x = 0
          for x + width <= 96 {
            mut base := page * 96 + x
            mut y := 0
            mut sum := 0
            mut col := 0
            for col < width {
              mut level := columns[base + col]
              if level > y {
                y = level
              }
              sum = sum + level
              col = col + 1
            }
            mut top := y + height
            mut gap := width * y - sum
            if top <= 384 && (top < best || (top == best && gap < contact)) {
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
      if winner_page < 4 {
        digest = mix(digest, winner_x)
        digest = mix(digest, winner_y)
        digest = mix(digest, winner_w * 64 + winner_h)
        mut col := 0
        for col < winner_w {
          columns[winner_page * 96 + winner_x + col] = best
          col = col + 1
        }
        if best > bounds[winner_page] {
          bounds[winner_page] = best
        }
      }
      sprite = sprite + 1
    }
    page = 0
    for page < 4 {
      digest = mix(digest, bounds[page])
      page = page + 1
    }
    atlas = atlas + 1
  }
  return digest
}
