package main

cooccurrence: [16384]i32
basket: [12]i32
priority: [128]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Builds an item co-occurrence index for basket data and selects top related items for each stocked product.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  period: i32 = 0
  for (period < 22) {
    pos: i32 = 0
    for (pos < 16384) {
      cooccurrence[pos] = 0
      pos = pos + 1
    }
    transaction: i32 = 0
    for (transaction < 640) {
      count: i32 = 4 + (transaction * 19 + period * 31) % 9
      item: i32 = 0
      for (item < count) {
        family: i32 = (transaction * 71 + (transaction / 17) * 13 + period * 41) % 16
        basket[item] = family * 8 + (transaction * (7 + item) + (item / 3) * 13 + period * 19) % 8
        if (item % 4 == 0) {
          basket[item] = (transaction * 97 + item * 71 + period * 19) % 128
        }
        item = item + 1
      }
      item = 0
      for (item < count) {
        first: i32 = basket[item]
        next: i32 = item + 1
        for (next < count) {
          second: i32 = basket[next]
          if (first != second) {
            pos = first * 128 + second
            cooccurrence[pos] = cooccurrence[pos] + 1
            pos = second * 128 + first
            cooccurrence[pos] = cooccurrence[pos] + 1
          }
          next = next + 1
        }
        item = item + 1
      }
      transaction = transaction + 1
    }
    sku: i32 = 0
    for (sku < 128) {
      other: i32 = 0
      for (other < 128) {
        priority[other] = cooccurrence[sku * 128 + other]
        other = other + 1
      }
      index: i32 = 0
      for (index < 6) {
        selected: i32 = 0
        other = 1
        for (other < 128) {
          if (priority[other] > priority[selected]) {
            selected = other
          }
          other = other + 1
        }
        digest = mix(digest, selected)
        digest = mix(digest, priority[selected])
        priority[selected] = -1
        index = index + 1
      }
      sku = sku + 1
    }
    period = period + 1
  }
  return digest
}
