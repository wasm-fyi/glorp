{.push checks: off.}

var keys: array[15, int32]
var scores: array[15, int32]
var exact: array[15, int32]
var orders: array[19200, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Detects heavy-selling catalog items with a bounded Misra-Gries candidate set and an exact reconciliation pass.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var market: int32 = 0
  while (market < 24):
    zeroMem(addr keys[0], sizeof(keys))
    zeroMem(addr scores[0], sizeof(scores))
    zeroMem(addr exact[0], sizeof(exact))
    var slot: int32 = 15
    var order: int32 = 0
    while (order < 19200):
      var sku: int32 = (order * 83 + (order div 91) * 31 + market * 37) mod 8192
      var channel: int32 = (order * 31 + (order div 41) * 9 + market * 11) mod 89
      if (channel < 35):
        sku = (market * 11 + channel mod 3 * 79) mod 8192
      elif (channel < 51):
        sku = (market * 13 + channel mod 5 * 7) mod 8192
      orders[order] = sku
      var vacancy: int32 = 15
      var match_slot: int32 = 15
      slot = 0
      while (slot < 15):
        if (scores[slot] == 0 and vacancy == 15):
          vacancy = slot
        if (scores[slot] > 0 and keys[slot] == sku):
          match_slot = slot
        slot = slot + 1
      if (match_slot < 15):
        scores[match_slot] = scores[match_slot] + 1
      elif (vacancy < 15):
        scores[vacancy] = 1
        keys[vacancy] = sku
      else:
        slot = 0
        while (slot < 15):
          scores[slot] = scores[slot] - 1
          slot = slot + 1
      order = order + 1
    order = 0
    while (order < 19200):
      slot = 0
      while (slot < 15):
        if (scores[slot] > 0 and keys[slot] == orders[order]):
          exact[slot] = exact[slot] + 1
        slot = slot + 1
      order = order + 1
    var cutoff: int32 = 0
    var emitted: int32 = 1
    while (emitted > 0):
      var winner: int32 = 8192
      var count: int32 = 0
      slot = 0
      while (slot < 15):
        if (exact[slot] > 1200 and keys[slot] >= cutoff and keys[slot] < winner):
          winner = keys[slot]
          count = exact[slot]
        slot = slot + 1
      if (winner < 8192):
        digest = mix(digest, winner)
        digest = mix(digest, count)
        cutoff = winner + 1
      else:
        emitted = 0
    digest = mix(digest, market)
    market = market + 1
  return digest
