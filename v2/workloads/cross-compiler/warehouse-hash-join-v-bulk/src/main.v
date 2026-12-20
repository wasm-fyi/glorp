module main

__global (
    heads []int
    links []int
    sku []int
    price []int
    totals []int
    counts []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Build-side chaining and grouped fact/dimension aggregation with duplicate keys.
@[export: 'benchmark']
fn benchmark() int {
    if heads.len == 0 {
        heads = []int{len: 1024, init: 0}
    }
    if links.len == 0 {
        links = []int{len: 3072, init: 0}
    }
    if sku.len == 0 {
        sku = []int{len: 3072, init: 0}
    }
    if price.len == 0 {
        price = []int{len: 3072, init: 0}
    }
    if totals.len == 0 {
        totals = []int{len: 96, init: 0}
    }
    if counts.len == 0 {
        counts = []int{len: 96, init: 0}
    }
  mut digest := 17
  mut week := 0
  for week < 18 {
    mut i := 0
    for i < 1024 {
      heads[i] = -1
      i = i + 1
    }
    i = 0
    for i < 96 {
      totals[i] = 0
      counts[i] = 0
      i = i + 1
    }
    i = 0
    for i < 3072 {
      mut key := (i * 853 + (i / 9) * 149 + week * 67) % 2707
      mut slot := (key * 677) % 1024
      sku[i] = key
      price[i] = (i * 557 + week * 17) % 1909 + 1
      links[i] = heads[slot]
      heads[slot] = i
      i = i + 1
    }
    i = 0
    for i < 8192 {
      mut key := (i * 619 + (i / 21) * 411 + week * 107) % 3019
      mut quantity := ((i * 17) % 23) + 1
      mut record := heads[(key * 677) % 1024]
      mut region := (i / 63) % 12
      for record >= 0 {
        if sku[record] == key {
          mut group := region * 8 + (record * 11 + week) % 8
          totals[group] = totals[group] + price[record] * quantity
          counts[group] = counts[group] + 1
        }
        record = links[record]
      }
      i = i + 1
    }
    i = 0
    for i < 96 {
      digest = mix(digest, totals[i])
      digest = mix(digest, counts[i])
      i = i + 1
    }
    week = week + 1
  }
  return digest
}
