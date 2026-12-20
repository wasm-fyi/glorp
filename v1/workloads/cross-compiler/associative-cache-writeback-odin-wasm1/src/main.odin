package main

tags: [256]i32
dirty: [256]i32
ages: [64]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  trace_id: i32 = 0
  for (trace_id < 32) {
    line: i32 = 0
    for (line < 256) {
      tags[line] = -1
      dirty[line] = 0
      line = line + 1
    }
    set_id: i32 = 0
    for (set_id < 64) {
      ages[set_id] = 0
      set_id = set_id + 1
    }
    misses: i32 = 0
    flushes: i32 = 0
    request: i32 = 0
    for (request < 12288) {
      row: i32 = request / 192
      col: i32 = request % 192
      address: i32 = ((row % 12) * 193 + (col / 24) * 31 + trace_id * 17) * 64
      if (col % 7 < 3) {
        address = ((row * 97 + col * 83 + trace_id * 61) % 4096) * 64
      }
      block: i32 = address / 64
      set_id = block % 64
      tag: i32 = block / 64
      based: i32 = 4 * set_id
      selected: i32 = 4
      way: i32 = 0
      for (way < 4) {
        if (tags[based + way] == tag) {
          selected = way
        }
        way = way + 1
      }
      state: i32 = ages[set_id]
      root_bit: i32 = state % 2
      left_bit: i32 = (state / 2) % 2
      right_bit: i32 = state / 4
      if (selected == 4) {
        misses = misses + 1
        selected = left_bit
        if (root_bit == 1) {
          selected = 2 + right_bit
        }
        way = 4
        for (way > 0) {
          way = way - 1
          if (tags[based + way] < 0) {
            selected = way
          }
        }
        line = based + selected
        flushes = flushes + dirty[line]
        tags[line] = tag
        dirty[line] = 0
      }
      line = based + selected
      if ((row + 3 * col + trace_id) % 13 < 4) {
        dirty[line] = 1
      }
      if (selected < 2) {
        root_bit = 1
        left_bit = 1 - selected
      } else {
        root_bit = 0
        right_bit = 3 - selected
      }
      ages[set_id] = root_bit + 2 * left_bit + 4 * right_bit
      if (request % 199 == 0) {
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
