package main

last_time: [1536]i32
last_zone: [1536]i32
paid_today: [1536]i32
day_of_card: [1536]i32
operator_money: [12]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  trace: i32 = 0
  for (trace < 20) {
    card: i32 = 0
    for (card < 1536) {
      day_of_card[card] = -1
      last_time[card] = -720
      last_zone[card] = 0
      paid_today[card] = 0
      card = card + 1
    }
    day: i32 = 0
    for (day < 21) {
      operator: i32 = 0
      for (operator < 12) {
        operator_money[operator] = 0
        operator = operator + 1
      }
      event: i32 = 0
      waived: i32 = 0
      for (event < 6144) {
        minute: i32 = event * 15 / 64
        timepoint: i32 = day * 1440 + minute
        region: i32 = (trace * 29 + day * 7 + event / 96) % 37
        card = (event * 109 + event / 13 * 37 + region * 41) % 1536
        operator = (card * 19 + event / 7 + trace) % 12
        zone: i32 = (event / 17 + operator * 3 + day * 5) % 8
        baseline: i32 = 140 + 53 * zone + 7 * (operator % 3)
        cap: i32 = 850 + 45 * (card % 5)
        if (card % 11 < 4) {
          baseline = baseline * 2 / 3
          cap = cap * 2 / 3
        }
        if (day_of_card[card] != day) {
          day_of_card[card] = day
          paid_today[card] = 0
        }
        fare: i32 = baseline
        if (timepoint - last_time[card] <= 87) {
          upgrade: i32 = zone - last_zone[card]
          fare = 0
          if (upgrade > 0) {
            fare = 53 * upgrade
          }
          if (fare > baseline) {
            fare = baseline
          }
        }
        if (paid_today[card] + fare > cap) {
          fare = cap - paid_today[card]
        }
        waived = waived + baseline - fare
        operator_money[operator] = operator_money[operator] + fare
        paid_today[card] = paid_today[card] + fare
        last_time[card] = timepoint
        last_zone[card] = zone
        event = event + 1
      }
      digest = mix(digest, waived)
      operator = 0
      for (operator < 12) {
        digest = mix(digest, operator_money[operator])
        operator = operator + 1
      }
      day = day + 1
    }
    trace = trace + 1
  }
  return digest
}
