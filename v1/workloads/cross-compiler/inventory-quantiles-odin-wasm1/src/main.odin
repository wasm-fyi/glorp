package main

bin_counts: [1025]i32
inventory: [3072]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  region: i32 = 0
  for (region < 14) {
    pos: i32 = 0
    for (pos < 1025) {
      bin_counts[pos] = 0
      pos = pos + 1
    }
    item: i32 = 0
    for (item < 3072) {
      price: i32 = 1 + (item * 23 + (item / 11) * 69 + region * 7) % 1024
      inventory[item] = price
      pos = price
      for (pos <= 1024) {
        bin_counts[pos] = bin_counts[pos] + 1
        step: i32 = 1
        for ((pos / step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      item = item + 1
    }
    order: i32 = 0
    for (order < 3072) {
      item = (order * 19 + region * 7) % 3072
      old_price: i32 = inventory[item]
      new_price: i32 = 1 + (old_price * 5 + (order % 17) * 39 + region) % 1024
      inventory[item] = new_price
      pos = old_price
      for (pos <= 1024) {
        bin_counts[pos] = bin_counts[pos] - 1
        step: i32 = 1
        for ((pos / step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      pos = new_price
      for (pos <= 1024) {
        bin_counts[pos] = bin_counts[pos] + 1
        step: i32 = 1
        for ((pos / step) % 2 == 0) {
          step = step * 2
        }
        pos = pos + step
      }
      if (order % 13 == 0) {
        target: i32 = 1 + (order * 179 + region * 7) % 3072
        jump: i32 = 1024
        pos = 0
        for (jump > 0) {
          candidate: i32 = pos + jump
          if (candidate <= 1024) {
            if (bin_counts[candidate] < target) {
              target = target - bin_counts[candidate]
              pos = candidate
            }
          }
          jump = jump / 2
        }
        digest = mix(digest, pos + 1)
      }
      order = order + 1
    }
    region = region + 1
  }
  return digest
}
