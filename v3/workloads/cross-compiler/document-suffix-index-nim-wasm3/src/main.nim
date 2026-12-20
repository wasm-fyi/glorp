{.push checks: off.}

var trans: array[24576, int32]
var links: array[3072, int32]
var lengths: array[3072, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Builds a suffix automaton for symbolized document blocks and checks streaming substring membership.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var document: int32 = 0
  while (document < 26):
    var i: int32 = 0
    while (i < 24576):
      trans[i] = 0
      i = i + 1
    links[1] = 0
    lengths[1] = 0
    var used: int32 = 2
    var last: int32 = 1
    var pos: int32 = 0
    while (pos < 1440):
      var symbol: int32 = (pos * 31 + (pos div 13) * 19 + document * (pos mod 37)) mod 8
      var fresh: int32 = used
      used = used + 1
      lengths[fresh] = lengths[last] + 1
      var cursor: int32 = last
      var updating: int32 = 1
      while (cursor > 0 and updating > 0):
        var edge: int32 = 8 * cursor + symbol
        if (trans[edge] == 0):
          trans[edge] = fresh
          cursor = links[cursor]
        else:
          updating = 0
      if (cursor == 0):
        links[fresh] = 1
      else:
        var target: int32 = trans[8 * cursor + symbol]
        if (lengths[cursor] + 1 == lengths[target]):
          links[fresh] = target
        else:
          var copy: int32 = used
          used = used + 1
          lengths[copy] = lengths[cursor] + 1
          links[copy] = links[target]
          i = 0
          while (i < 8):
            trans[8 * copy + i] = trans[8 * target + i]
            i = i + 1
          updating = 1
          while (cursor > 0 and updating > 0):
            var edge: int32 = 8 * cursor + symbol
            if (trans[edge] == target):
              trans[edge] = copy
              cursor = links[cursor]
            else:
              updating = 0
          links[target] = copy
          links[fresh] = copy
      last = fresh
      pos = pos + 1
    var query_id: int32 = 0
    while (query_id < 512):
      var origin: int32 = (query_id * 71 + document * 29) mod 1384
      var size: int32 = 3 + (query_id * 31 + document * 21) mod 53
      var state: int32 = 1
      var matched: int32 = 0
      while (matched < size and state > 0):
        pos = origin + matched
        var symbol: int32 = (pos * 31 + (pos div 13) * 19 + document * (pos mod 37)) mod 8
        if (query_id mod 3 == 0 and matched == size div 2):
          symbol = (symbol + 3) mod 8
        state = trans[8 * state + symbol]
        if (state > 0):
          matched = matched + 1
      digest = mix(digest, matched)
      query_id = query_id + 1
    document = document + 1
  return digest
