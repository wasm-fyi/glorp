package main

energy: [192]i32
price: [193]i32
cheaper: [193]i32
station_stack: [193]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  route: i32 = 0
  for (route < 32) {
    i: i32 = 0
    capacity: i32 = 30 + route % 11
    for (i < 192) {
      energy[i] = 2 + (i * 17 + route * 11 + (i / 9) * 23) % 13
      price[i] = 3 + (i * 31 + route * 23 + (i / 11) * 17) % 113
      i = i + 1
    }
    price[192] = 0
    station_stack[0] = 192
    used: i32 = 1
    i = 192
    for (i > 0) {
      i = i - 1
      dropping: i32 = 1
      for (used > 0 && dropping > 0) {
        ahead: i32 = station_stack[used - 1]
        if (price[ahead] >= price[i]) {
          used = used - 1
        } else {
          dropping = 0
        }
      }
      cheaper[i] = station_stack[used - 1]
      station_stack[used] = i
      used = used + 1
    }
    stored: i32 = 0
    expense: i32 = 0
    i = 0
    for (i < 192) {
      desired: i32 = 0
      j: i32 = i
      for (j < cheaper[i] && desired < capacity) {
        desired = desired + energy[j]
        j = j + 1
      }
      if (desired > capacity) {
        desired = capacity
      }
      if (desired > stored) {
        expense = expense + (desired - stored) * price[i]
        stored = desired
      }
      stored = stored - energy[i]
      i = i + 1
    }
    digest = mix(digest, expense)
    route = route + 1
  }
  return digest
}
