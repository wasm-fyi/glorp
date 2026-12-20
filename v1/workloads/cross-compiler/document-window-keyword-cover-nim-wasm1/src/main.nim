{.push checks: off.}

var terms: array[2048, int32]
var required: array[64, int32]
var seen: array[64, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var volume: int32 = 0
  while (volume < 26):
    var pos: int32 = 0
    while (pos < 2048):
      terms[pos] = (pos * 23 + (pos div 11) * 73 + volume * 19 + (pos div 91) * volume) mod 64
      pos = pos + 1
    var request: int32 = 0
    while (request < 80):
      var term: int32 = 0
      while (term < 64):
        required[term] = 0
        seen[term] = 0
        term = term + 1
      var remaining: int32 = 5 + request mod 11
      var size: int32 = remaining
      var keyword: int32 = 0
      while (keyword < size):
        term = (request * 137 + keyword * 71 + (keyword div 3) * 31 + volume * 97) mod 64
        required[term] = required[term] + 1
        keyword = keyword + 1
      var left: int32 = 0
      var right: int32 = 0
      var best: int32 = 2049
      var earliest: int32 = 2048
      while (right < 2048):
        term = terms[right]
        if (seen[term] < required[term]):
          remaining = remaining - 1
        seen[term] = seen[term] + 1
        while (remaining == 0):
          var length: int32 = right - left + 1
          if (length < best):
            best = length
            earliest = left
          term = terms[left]
          seen[term] = seen[term] - 1
          if (seen[term] < required[term]):
            remaining = remaining + 1
          left = left + 1
        right = right + 1
      digest = mix(digest, earliest)
      digest = mix(digest, best)
      request = request + 1
    volume = volume + 1
  return digest
