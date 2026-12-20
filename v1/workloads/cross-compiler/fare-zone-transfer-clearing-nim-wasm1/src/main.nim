{.push checks: off.}

var last_time: array[1536, int32]
var last_zone: array[1536, int32]
var paid_today: array[1536, int32]
var day_of_card: array[1536, int32]
var operator_money: array[12, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var trace: int32 = 0
  while (trace < 20):
    var card: int32 = 0
    while (card < 1536):
      day_of_card[card] = -1
      last_time[card] = -720
      last_zone[card] = 0
      paid_today[card] = 0
      card = card + 1
    var day: int32 = 0
    while (day < 21):
      var operator: int32 = 0
      while (operator < 12):
        operator_money[operator] = 0
        operator = operator + 1
      var event: int32 = 0
      var waived: int32 = 0
      while (event < 6144):
        var minute: int32 = event * 15 div 64
        var timepoint: int32 = day * 1440 + minute
        var region: int32 = (trace * 29 + day * 7 + event div 96) mod 37
        card = (event * 109 + event div 13 * 37 + region * 41) mod 1536
        operator = (card * 19 + event div 7 + trace) mod 12
        var zone: int32 = (event div 17 + operator * 3 + day * 5) mod 8
        var baseline: int32 = 140 + 53 * zone + 7 * (operator mod 3)
        var cap: int32 = 850 + 45 * (card mod 5)
        if (card mod 11 < 4):
          baseline = baseline * 2 div 3
          cap = cap * 2 div 3
        if (day_of_card[card] != day):
          day_of_card[card] = day
          paid_today[card] = 0
        var fare: int32 = baseline
        if (timepoint - last_time[card] <= 87):
          var upgrade: int32 = zone - last_zone[card]
          fare = 0
          if (upgrade > 0):
            fare = 53 * upgrade
          if (fare > baseline):
            fare = baseline
        if (paid_today[card] + fare > cap):
          fare = cap - paid_today[card]
        waived = waived + baseline - fare
        operator_money[operator] = operator_money[operator] + fare
        paid_today[card] = paid_today[card] + fare
        last_time[card] = timepoint
        last_zone[card] = zone
        event = event + 1
      digest = mix(digest, waived)
      operator = 0
      while (operator < 12):
        digest = mix(digest, operator_money[operator])
        operator = operator + 1
      day = day + 1
    trace = trace + 1
  return digest
