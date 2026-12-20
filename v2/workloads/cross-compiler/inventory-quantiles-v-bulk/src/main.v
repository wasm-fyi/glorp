module main

__global (
    bin_counts []int
    inventory []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.
@[export: 'benchmark']
fn benchmark() int {
    if bin_counts.len == 0 {
        bin_counts = []int{len: 1025, init: 0}
    }
    if inventory.len == 0 {
        inventory = []int{len: 3072, init: 0}
    }
  mut digest := 17
  mut region := 0
  for region < 14 {
    mut pos := 0
    for pos < 1025 {
      bin_counts[pos] = 0
      pos = pos + 1
    }
    mut item := 0
    for item < 3072 {
      mut price := 1 + (item * 23 + (item / 11) * 69 + region * 7) % 1024
      inventory[item] = price
      pos = price
      for pos <= 1024 {
        bin_counts[pos] = bin_counts[pos] + 1
        mut step := 1
        for (pos / step) % 2 == 0 {
          step = step * 2
        }
        pos = pos + step
      }
      item = item + 1
    }
    mut order := 0
    for order < 3072 {
      item = (order * 19 + region * 7) % 3072
      mut old_price := inventory[item]
      mut new_price := 1 + (old_price * 5 + (order % 17) * 39 + region) % 1024
      inventory[item] = new_price
      pos = old_price
      for pos <= 1024 {
        bin_counts[pos] = bin_counts[pos] - 1
        mut step := 1
        for (pos / step) % 2 == 0 {
          step = step * 2
        }
        pos = pos + step
      }
      pos = new_price
      for pos <= 1024 {
        bin_counts[pos] = bin_counts[pos] + 1
        mut step := 1
        for (pos / step) % 2 == 0 {
          step = step * 2
        }
        pos = pos + step
      }
      if order % 13 == 0 {
        mut target := 1 + (order * 179 + region * 7) % 3072
        mut jump := 1024
        pos = 0
        for jump > 0 {
          mut candidate := pos + jump
          if candidate <= 1024 {
            if bin_counts[candidate] < target {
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
