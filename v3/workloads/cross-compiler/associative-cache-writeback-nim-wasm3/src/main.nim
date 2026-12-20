{.push checks: off.}

var tags: array[256, int32]
var dirty: array[256, int32]
var ages: array[64, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Replays tiled memory traffic through a four-way write-back cache with per-set tree pseudo-LRU.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var trace_id: int32 = 0
  while (trace_id < 32):
    var line: int32 = 0
    while (line < 256):
      tags[line] = -1
      dirty[line] = 0
      line = line + 1
    var set_id: int32 = 0
    while (set_id < 64):
      ages[set_id] = 0
      set_id = set_id + 1
    var misses: int32 = 0
    var flushes: int32 = 0
    var request: int32 = 0
    while (request < 12288):
      var row: int32 = request div 192
      var col: int32 = request mod 192
      var address: int32 = ((row mod 12) * 193 + (col div 24) * 31 + trace_id * 17) * 64
      if (col mod 7 < 3):
        address = ((row * 97 + col * 83 + trace_id * 61) mod 4096) * 64
      var block_value: int32 = address div 64
      set_id = block_value mod 64
      var tag: int32 = block_value div 64
      var based: int32 = 4 * set_id
      var selected: int32 = 4
      var way: int32 = 0
      while (way < 4):
        if (tags[based + way] == tag):
          selected = way
        way = way + 1
      var state: int32 = ages[set_id]
      var root_bit: int32 = state mod 2
      var left_bit: int32 = (state div 2) mod 2
      var right_bit: int32 = state div 4
      if (selected == 4):
        misses = misses + 1
        selected = left_bit
        if (root_bit == 1):
          selected = 2 + right_bit
        way = 4
        while (way > 0):
          way = way - 1
          if (tags[based + way] < 0):
            selected = way
        line = based + selected
        flushes = flushes + dirty[line]
        tags[line] = tag
        dirty[line] = 0
      line = based + selected
      if ((row + 3 * col + trace_id) mod 13 < 4):
        dirty[line] = 1
      if (selected < 2):
        root_bit = 1
        left_bit = 1 - selected
      else:
        root_bit = 0
        right_bit = 3 - selected
      ages[set_id] = root_bit + 2 * left_bit + 4 * right_bit
      if (request mod 199 == 0):
        digest = mix(digest, misses)
        digest = mix(digest, flushes)
      request = request + 1
    digest = mix(digest, misses)
    digest = mix(digest, flushes)
    trace_id = trace_id + 1
  return digest
