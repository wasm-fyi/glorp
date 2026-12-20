package main

var columns [384]int32
var bounds [4]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var atlas int32 = 0
  for (atlas < 12) {
    var x int32 = 0
    for (x < 384) {
      columns[x] = 0
      x = x + 1
    }
    var page int32 = 0
    for (page < 4) {
      bounds[page] = 0
      page = page + 1
    }
    var sprite int32 = 0
    for (sprite < 120) {
      var natural_w int32 = 5 + (sprite * 71 + (sprite / 9) * 19 + atlas * 31) % 29
      var natural_h int32 = 4 + (sprite * 31 + (sprite / 11) * 47 + atlas * 17) % 31
      var winner_page int32 = 4
      var winner_x int32 = 0
      var winner_y int32 = 0
      var winner_w int32 = 0
      var winner_h int32 = 0
      var best int32 = 999999
      var contact int32 = 999999
      page = 0
      for (page < 4) {
        var rotate int32 = 0
        for (rotate < 2) {
          var width int32 = natural_w
          var height int32 = natural_h
          if (rotate == 1) {
            width = natural_h
            height = natural_w
          }
          x = 0
          for (x + width <= 96) {
            var base int32 = page * 96 + x
            var y int32 = 0
            var sum int32 = 0
            var col int32 = 0
            for (col < width) {
              var level int32 = columns[base + col]
              if (level > y) {
                y = level
              }
              sum = sum + level
              col = col + 1
            }
            var top int32 = y + height
            var gap int32 = width * y - sum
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
        var col int32 = 0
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

func main() {}
