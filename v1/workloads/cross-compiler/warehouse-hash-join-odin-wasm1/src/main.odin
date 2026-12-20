package main

heads: [1024]i32
links: [3072]i32
sku: [3072]i32
price: [3072]i32
totals: [96]i32
counts: [96]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  week: i32 = 0
  for (week < 18) {
    i: i32 = 0
    for (i < 1024) {
      heads[i] = -1
      i = i + 1
    }
    i = 0
    for (i < 96) {
      totals[i] = 0
      counts[i] = 0
      i = i + 1
    }
    i = 0
    for (i < 3072) {
      key: i32 = (i * 853 + (i / 9) * 149 + week * 67) % 2707
      slot: i32 = (key * 677) % 1024
      sku[i] = key
      price[i] = (i * 557 + week * 17) % 1909 + 1
      links[i] = heads[slot]
      heads[slot] = i
      i = i + 1
    }
    i = 0
    for (i < 8192) {
      key: i32 = (i * 619 + (i / 21) * 411 + week * 107) % 3019
      quantity: i32 = ((i * 17) % 23) + 1
      record: i32 = heads[(key * 677) % 1024]
      region: i32 = (i / 63) % 12
      for (record >= 0) {
        if (sku[record] == key) {
          group: i32 = region * 8 + (record * 11 + week) % 8
          totals[group] = totals[group] + price[record] * quantity
          counts[group] = counts[group] + 1
        }
        record = links[record]
      }
      i = i + 1
    }
    i = 0
    for (i < 96) {
      digest = mix(digest, totals[i])
      digest = mix(digest, counts[i])
      i = i + 1
    }
    week = week + 1
  }
  return digest
}
