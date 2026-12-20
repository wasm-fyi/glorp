module main

__global (
    tags []int
    dirty []int
    ages []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU.
@[export: 'benchmark']
fn benchmark() int {
    if tags.len == 0 {
        tags = []int{len: 256, init: 0}
    }
    if dirty.len == 0 {
        dirty = []int{len: 256, init: 0}
    }
    if ages.len == 0 {
        ages = []int{len: 64, init: 0}
    }
  mut digest := 17
  mut trace_id := 0
  for trace_id < 32 {
    mut line := 0
    for line < 256 {
      tags[line] = -1
      dirty[line] = 0
      line = line + 1
    }
    mut set_id := 0
    for set_id < 64 {
      ages[set_id] = 0
      set_id = set_id + 1
    }
    mut misses := 0
    mut flushes := 0
    mut request := 0
    for request < 12288 {
      mut row := request / 192
      mut col := request % 192
      mut address := ((row % 12) * 193 + (col / 24) * 31 + trace_id * 17) * 64
      if col % 7 < 3 {
        address = ((row * 97 + col * 83 + trace_id * 61) % 4096) * 64
      }
      mut block := address / 64
      set_id = block % 64
      mut tag := block / 64
      mut based := 4 * set_id
      mut selected := 4
      mut way := 0
      for way < 4 {
        if tags[based + way] == tag {
          selected = way
        }
        way = way + 1
      }
      mut state := ages[set_id]
      mut root_bit := state % 2
      mut left_bit := (state / 2) % 2
      mut right_bit := state / 4
      if selected == 4 {
        misses = misses + 1
        selected = left_bit
        if root_bit == 1 {
          selected = 2 + right_bit
        }
        way = 4
        for way > 0 {
          way = way - 1
          if tags[based + way] < 0 {
            selected = way
          }
        }
        line = based + selected
        flushes = flushes + dirty[line]
        tags[line] = tag
        dirty[line] = 0
      }
      line = based + selected
      if (row + 3 * col + trace_id) % 13 < 4 {
        dirty[line] = 1
      }
      if selected < 2 {
        root_bit = 1
        left_bit = 1 - selected
      } else {
        root_bit = 0
        right_bit = 3 - selected
      }
      ages[set_id] = root_bit + 2 * left_bit + 4 * right_bit
      if request % 199 == 0 {
        digest = mix(digest, misses)
        digest = mix(digest, flushes)
      }
      request = request + 1
    }
    digest = mix(digest, misses)
    digest = mix(digest, flushes)
    trace_id = trace_id + 1
  }
  return digest
}
