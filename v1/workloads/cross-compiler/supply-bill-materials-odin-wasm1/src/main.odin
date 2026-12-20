package main

required: [512]i32
stock: [512]i32
ordered: [512]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  forecast: i32 = 0
  for (forecast < 40) {
    item: i32 = 0
    for (item < 512) {
      required[item] = 0
      if (item > 463) {
        required[item] = 20 + (item * 71 + forecast * 31) % 127
      }
      stock[item] = (item * 31 + (item / 19) * 17 + forecast * 43) % 93
      ordered[item] = 0
      item = item + 1
    }
    item = 512
    for (item > 0) {
      item = item - 1
      missing: i32 = required[item] - stock[item]
      if (missing > 0) {
        lot: i32 = 3 + (item * 13 + forecast * 11) % 41
        amount: i32 = ((missing + lot - 1) / lot) * lot
        ordered[item] = amount % 1000003
        if (item > 0) {
          requirement: i32 = 0
          count: i32 = 1 + (item * 97 + forecast * 31) % 5
          for (requirement < count) {
            component_id: i32 = (item * (17 + requirement * 31) + forecast * 19 + (item / 11) * 7) % item
            units: i32 = 1 + (item * 31 + requirement * 7 + forecast) % 5
            projected: i32 = required[component_id] + amount * units
            if (projected > 8000000) {
              projected = 8000000
            }
            required[component_id] = projected
            requirement = requirement + 1
          }
        }
      }
    }
    item = 0
    for (item < 512) {
      digest = mix(digest, ordered[item])
      item = item + 1
    }
    forecast = forecast + 1
  }
  return digest
}
