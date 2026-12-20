{.push checks: off.}

var cooccurrence: array[16384, int32]
var basket: array[12, int32]
var priority: array[128, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Builds an item co-occurrence index for basket data and selects top related items for each stocked product.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var period: int32 = 0
  while (period < 22):
    var pos: int32 = 0
    while (pos < 16384):
      cooccurrence[pos] = 0
      pos = pos + 1
    var transaction: int32 = 0
    while (transaction < 640):
      var count: int32 = 4 + (transaction * 19 + period * 31) mod 9
      var item: int32 = 0
      while (item < count):
        var family: int32 = (transaction * 71 + (transaction div 17) * 13 + period * 41) mod 16
        basket[item] = family * 8 + (transaction * (7 + item) + (item div 3) * 13 + period * 19) mod 8
        if (item mod 4 == 0):
          basket[item] = (transaction * 97 + item * 71 + period * 19) mod 128
        item = item + 1
      item = 0
      while (item < count):
        var first: int32 = basket[item]
        var next: int32 = item + 1
        while (next < count):
          var second: int32 = basket[next]
          if (first != second):
            pos = first * 128 + second
            cooccurrence[pos] = cooccurrence[pos] + 1
            pos = second * 128 + first
            cooccurrence[pos] = cooccurrence[pos] + 1
          next = next + 1
        item = item + 1
      transaction = transaction + 1
    var sku: int32 = 0
    while (sku < 128):
      var other: int32 = 0
      while (other < 128):
        priority[other] = cooccurrence[sku * 128 + other]
        other = other + 1
      var index: int32 = 0
      while (index < 6):
        var selected: int32 = 0
        other = 1
        while (other < 128):
          if (priority[other] > priority[selected]):
            selected = other
          other = other + 1
        digest = mix(digest, selected)
        digest = mix(digest, priority[selected])
        priority[selected] = -1
        index = index + 1
      sku = sku + 1
    period = period + 1
  return digest
