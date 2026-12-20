module main

__global (
    cooccurrence []int
    basket []int
    priority []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Builds an item co-occurrence index for basket data and selects top related items for each stocked product.
@[export: 'benchmark']
fn benchmark() int {
    if cooccurrence.len == 0 {
        cooccurrence = []int{len: 16384, init: 0}
    }
    if basket.len == 0 {
        basket = []int{len: 12, init: 0}
    }
    if priority.len == 0 {
        priority = []int{len: 128, init: 0}
    }
  mut digest := 17
  mut period := 0
  for period < 22 {
    mut pos := 0
    for pos < 16384 {
      cooccurrence[pos] = 0
      pos = pos + 1
    }
    mut transaction := 0
    for transaction < 640 {
      mut count := 4 + (transaction * 19 + period * 31) % 9
      mut item := 0
      for item < count {
        mut family := (transaction * 71 + (transaction / 17) * 13 + period * 41) % 16
        basket[item] = family * 8 + (transaction * (7 + item) + (item / 3) * 13 + period * 19) % 8
        if item % 4 == 0 {
          basket[item] = (transaction * 97 + item * 71 + period * 19) % 128
        }
        item = item + 1
      }
      item = 0
      for item < count {
        mut first := basket[item]
        mut next := item + 1
        for next < count {
          mut second := basket[next]
          if first != second {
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
    mut sku := 0
    for sku < 128 {
      mut other := 0
      for other < 128 {
        priority[other] = cooccurrence[sku * 128 + other]
        other = other + 1
      }
      mut index := 0
      for index < 6 {
        mut selected := 0
        other = 1
        for other < 128 {
          if priority[other] > priority[selected] {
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
