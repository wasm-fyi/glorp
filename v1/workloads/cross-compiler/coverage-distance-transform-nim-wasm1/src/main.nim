{.push checks: off.}

var base_map: array[3072, int32]
var horizontal: array[3072, int32]
var result_map: array[3072, int32]
var ridge: array[64, int32]
var boundary: array[64, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var district: int32 = 0
  while (district < 22):
    var x: int32 = 0
    while (x < 3072):
      base_map[x] = 16384
      if ((x * 97 + (x div 29) * 43 + 17 * district) mod 199 < 4):
        base_map[x] = 0
      x = x + 1
    var axis: int32 = 0
    while (axis < 2):
      var lines: int32 = 48
      var span: int32 = 64
      var stride: int32 = 1
      if (axis == 1):
        lines = 64
        span = 48
        stride = 64
      var line_id: int32 = 0
      while (line_id < lines):
        var origin: int32 = line_id * 64
        if (axis == 1):
          origin = line_id
        var size: int32 = 1
        ridge[0] = 0
        boundary[0] = -16384
        var pos: int32 = 1
        while (pos < span):
          var p: int32 = origin + pos * stride
          var current: int32 = base_map[p]
          if (axis == 1):
            current = horizontal[p]
          var start_at: int32 = 0
          var searching: int32 = 1
          while (searching > 0):
            var prior: int32 = ridge[size - 1]
            var q: int32 = origin + prior * stride
            var previous: int32 = base_map[q]
            if (axis == 1):
              previous = horizontal[q]
            var numerator: int32 = current + pos * pos - previous - prior * prior
            var denominator: int32 = 2 * (pos - prior)
            start_at = numerator div denominator
            if (numerator > 0 and numerator mod denominator > 0):
              start_at = start_at + 1
            if (start_at > boundary[size - 1]):
              searching = 0
            else:
              size = size - 1
          ridge[size] = pos
          boundary[size] = start_at
          size = size + 1
          pos = pos + 1
        var v: int32 = 0
        pos = 0
        while (pos < span):
          var next_id: int32 = v + 1
          var choosing: int32 = 1
          while (next_id < size and choosing > 0):
            if (boundary[next_id] <= pos):
              v = next_id
              next_id = next_id + 1
            else:
              choosing = 0
          var source_id: int32 = ridge[v]
          var delta: int32 = pos - source_id
          var q: int32 = origin + source_id * stride
          var p: int32 = origin + pos * stride
          if (axis == 0):
            horizontal[p] = base_map[q] + delta * delta
          else:
            result_map[p] = horizontal[q] + delta * delta
          pos = pos + 1
        line_id = line_id + 1
      axis = axis + 1
    x = 0
    while (x < 3072):
      digest = mix(digest, result_map[x])
      x = x + 1
    district = district + 1
  return digest
