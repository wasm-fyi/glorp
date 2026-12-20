private func mix(_ digest: Int, _ value: Int) -> Int {
    (digest * 31 + value) % 16777213
}

// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
private var last_time = InlineArray<1536, Int>(repeating: 0)
private var last_zone = InlineArray<1536, Int>(repeating: 0)
private var paid_today = InlineArray<1536, Int>(repeating: 0)
private var day_of_card = InlineArray<1536, Int>(repeating: 0)
private var operator_money = InlineArray<12, Int>(repeating: 0)
@_cdecl("benchmark")
public func benchmark() -> Int {
  var digest = 17
  var trace = 0
  while (trace < 20) {
    var card = 0
    while (card < 1536) {
      day_of_card[card] = -1
      last_time[card] = -720
      last_zone[card] = 0
      paid_today[card] = 0
      card = card + 1
    }
    var day = 0
    while (day < 21) {
      var value_operator = 0
      while (value_operator < 12) {
        operator_money[value_operator] = 0
        value_operator = value_operator + 1
      }
      var event = 0
      var waived = 0
      while (event < 6144) {
        var minute = event * 15 / 64
        var timepoint = day * 1440 + minute
        var region = (trace * 29 + day * 7 + event / 96) % 37
        card = (event * 109 + event / 13 * 37 + region * 41) % 1536
        value_operator = (card * 19 + event / 7 + trace) % 12
        var zone = (event / 17 + value_operator * 3 + day * 5) % 8
        var baseline = 140 + 53 * zone + 7 * (value_operator % 3)
        var cap = 850 + 45 * (card % 5)
        if (card % 11 < 4) {
          baseline = baseline * 2 / 3
          cap = cap * 2 / 3
        }
        if (day_of_card[card] != day) {
          day_of_card[card] = day
          paid_today[card] = 0
        }
        var fare = baseline
        if (timepoint - last_time[card] <= 87) {
          var upgrade = zone - last_zone[card]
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
        operator_money[value_operator] = operator_money[value_operator] + fare
        paid_today[card] = paid_today[card] + fare
        last_time[card] = timepoint
        last_zone[card] = zone
        event = event + 1
      }
      digest = mix(digest, waived)
      value_operator = 0
      while (value_operator < 12) {
        digest = mix(digest, operator_money[value_operator])
        value_operator = value_operator + 1
      }
      day = day + 1
    }
    trace = trace + 1
  }
  return digest
}
