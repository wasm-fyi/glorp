{.push checks: off.}

var start: array[384, int32]
var finish: array[384, int32]
var reward: array[384, int32]
var prev: array[384, int32]
var optimum: array[385, int32]
var take: array[384, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Stable sort, binary-search predecessor index, DP and optimal job reconstruction.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var calendar: int32 = 0
  while (calendar < 60):
    var i: int32 = 0
    while (i < 384):
      var s: int32 = (i * 941 + (i div 17) * 53 + calendar * 829) mod 4096
      var e: int32 = s + (i * i + calendar * 23) mod 127 + 1
      var w: int32 = (i * 127 + calendar * (i mod 19)) mod 281 + 1
      var j: int32 = i
      while (j > 0 and finish[j - 1] > e):
        finish[j] = finish[j - 1]
        reward[j] = reward[j - 1]
        start[j] = start[j - 1]
        j = j - 1
      finish[j] = e
      reward[j] = w
      start[j] = s
      i = i + 1
    optimum[0] = 0
    i = 0
    while (i < 384):
      var lo: int32 = 0
      var hi: int32 = i
      while (lo < hi):
        var mid: int32 = (lo + hi) div 2
        if (finish[mid] <= start[i]):
          lo = mid + 1
        else:
          hi = mid
      prev[i] = lo
      var gain: int32 = reward[i] + optimum[lo]
      take[i] = 0
      optimum[i + 1] = optimum[i]
      if (gain > optimum[i]):
        take[i] = 1
        optimum[i + 1] = gain
      i = i + 1
    i = 384
    digest = mix(digest, optimum[i])
    while (i > 0):
      var j: int32 = i - 1
      if (take[j] != 0):
        digest = mix(digest, start[j])
        digest = mix(digest, finish[j])
        i = prev[j]
      else:
        i = j
    calendar = calendar + 1
  return digest
