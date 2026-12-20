module main

__global (
    required []int
    stock []int
    ordered []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
@[export: 'benchmark']
fn benchmark() int {
    if required.len == 0 {
        required = []int{len: 512, init: 0}
    }
    if stock.len == 0 {
        stock = []int{len: 512, init: 0}
    }
    if ordered.len == 0 {
        ordered = []int{len: 512, init: 0}
    }
  mut digest := 17
  mut forecast := 0
  for forecast < 40 {
    mut item := 0
    for item < 512 {
      required[item] = 0
      if item > 463 {
        required[item] = 20 + (item * 71 + forecast * 31) % 127
      }
      stock[item] = (item * 31 + (item / 19) * 17 + forecast * 43) % 93
      ordered[item] = 0
      item = item + 1
    }
    item = 512
    for item > 0 {
      item = item - 1
      mut missing := required[item] - stock[item]
      if missing > 0 {
        mut lot := 3 + (item * 13 + forecast * 11) % 41
        mut amount := ((missing + lot - 1) / lot) * lot
        ordered[item] = amount % 1000003
        if item > 0 {
          mut requirement := 0
          mut count := 1 + (item * 97 + forecast * 31) % 5
          for requirement < count {
            mut component_id := (item * (17 + requirement * 31) + forecast * 19 + (item / 11) * 7) % item
            mut units := 1 + (item * 31 + requirement * 7 + forecast) % 5
            mut projected := required[component_id] + amount * units
            if projected > 8000000 {
              projected = 8000000
            }
            required[component_id] = projected
            requirement = requirement + 1
          }
        }
      }
    }
    item = 0
    for item < 512 {
      digest = mix(digest, ordered[item])
      item = item + 1
    }
    forecast = forecast + 1
  }
  return digest
}
