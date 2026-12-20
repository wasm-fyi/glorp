private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
private var last_time = InlineArray<1536, Int32>(repeating: 0)
private var last_zone = InlineArray<1536, Int32>(repeating: 0)
private var paid_today = InlineArray<1536, Int32>(repeating: 0)
private var day_of_card = InlineArray<1536, Int32>(repeating: 0)
private var operator_money = InlineArray<12, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var trace: Int32 = 0
  while (trace < 20) {
    var card: Int32 = 0
    while (card < 1536) {
      day_of_card[Int(card)] = -1
      last_time[Int(card)] = -720
      last_zone[Int(card)] = 0
      paid_today[Int(card)] = 0
      card = card + 1
    }
    var day: Int32 = 0
    while (day < 21) {
      var value_operator: Int32 = 0
      while (value_operator < 12) {
        operator_money[Int(value_operator)] = 0
        value_operator = value_operator + 1
      }
      var event: Int32 = 0
      var waived: Int32 = 0
      while (event < 6144) {
        var minute: Int32 = event * 15 / 64
        var timepoint: Int32 = day * 1440 + minute
        var region: Int32 = (trace * 29 + day * 7 + event / 96) % 37
        card = (event * 109 + event / 13 * 37 + region * 41) % 1536
        value_operator = (card * 19 + event / 7 + trace) % 12
        var zone: Int32 = (event / 17 + value_operator * 3 + day * 5) % 8
        var baseline: Int32 = 140 + 53 * zone + 7 * (value_operator % 3)
        var cap: Int32 = 850 + 45 * (card % 5)
        if (card % 11 < 4) {
          baseline = baseline * 2 / 3
          cap = cap * 2 / 3
        }
        if (day_of_card[Int(card)] != day) {
          day_of_card[Int(card)] = day
          paid_today[Int(card)] = 0
        }
        var fare: Int32 = baseline
        if (timepoint - last_time[Int(card)] <= 87) {
          var upgrade: Int32 = zone - last_zone[Int(card)]
          fare = 0
          if (upgrade > 0) {
            fare = 53 * upgrade
          }
          if (fare > baseline) {
            fare = baseline
          }
        }
        if (paid_today[Int(card)] + fare > cap) {
          fare = cap - paid_today[Int(card)]
        }
        waived = waived + baseline - fare
        operator_money[Int(value_operator)] = operator_money[Int(value_operator)] + fare
        paid_today[Int(card)] = paid_today[Int(card)] + fare
        last_time[Int(card)] = timepoint
        last_zone[Int(card)] = zone
        event = event + 1
      }
      digest = mix(digest, waived)
      value_operator = 0
      while (value_operator < 12) {
        digest = mix(digest, operator_money[Int(value_operator)])
        value_operator = value_operator + 1
      }
      day = day + 1
    }
    trace = trace + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
