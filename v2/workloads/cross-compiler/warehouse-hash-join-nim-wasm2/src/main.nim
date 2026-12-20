{.push checks: off.}

var heads: array[1024, int32]
var links: array[3072, int32]
var sku: array[3072, int32]
var price: array[3072, int32]
var totals: array[96, int32]
var counts: array[96, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Build-side chaining and grouped fact/dimension aggregation with duplicate keys.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var week: int32 = 0
  while (week < 18):
    var i: int32 = 0
    while (i < 1024):
      heads[i] = -1
      i = i + 1
    zeroMem(addr totals[0], sizeof(totals))
    zeroMem(addr counts[0], sizeof(counts))
    i = 96
    i = 0
    while (i < 3072):
      var key: int32 = (i * 853 + (i div 9) * 149 + week * 67) mod 2707
      var slot: int32 = (key * 677) mod 1024
      sku[i] = key
      price[i] = (i * 557 + week * 17) mod 1909 + 1
      links[i] = heads[slot]
      heads[slot] = i
      i = i + 1
    i = 0
    while (i < 8192):
      var key: int32 = (i * 619 + (i div 21) * 411 + week * 107) mod 3019
      var quantity: int32 = ((i * 17) mod 23) + 1
      var record: int32 = heads[(key * 677) mod 1024]
      var region: int32 = (i div 63) mod 12
      while (record >= 0):
        if (sku[record] == key):
          var group: int32 = region * 8 + (record * 11 + week) mod 8
          totals[group] = totals[group] + price[record] * quantity
          counts[group] = counts[group] + 1
        record = links[record]
      i = i + 1
    i = 0
    while (i < 96):
      digest = mix(digest, totals[i])
      digest = mix(digest, counts[i])
      i = i + 1
    week = week + 1
  return digest
