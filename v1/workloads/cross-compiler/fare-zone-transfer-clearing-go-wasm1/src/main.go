package main

var last_time [1536]int32
var last_zone [1536]int32
var paid_today [1536]int32
var day_of_card [1536]int32
var operator_money [12]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var trace int32 = 0
  for (trace < 20) {
    var card int32 = 0
    for (card < 1536) {
      day_of_card[card] = -1
      last_time[card] = -720
      last_zone[card] = 0
      paid_today[card] = 0
      card = card + 1
    }
    var day int32 = 0
    for (day < 21) {
      var operator int32 = 0
      for (operator < 12) {
        operator_money[operator] = 0
        operator = operator + 1
      }
      var event int32 = 0
      var waived int32 = 0
      for (event < 6144) {
        var minute int32 = event * 15 / 64
        var timepoint int32 = day * 1440 + minute
        var region int32 = (trace * 29 + day * 7 + event / 96) % 37
        card = (event * 109 + event / 13 * 37 + region * 41) % 1536
        operator = (card * 19 + event / 7 + trace) % 12
        var zone int32 = (event / 17 + operator * 3 + day * 5) % 8
        var baseline int32 = 140 + 53 * zone + 7 * (operator % 3)
        var cap int32 = 850 + 45 * (card % 5)
        if (card % 11 < 4) {
          baseline = baseline * 2 / 3
          cap = cap * 2 / 3
        }
        if (day_of_card[card] != day) {
          day_of_card[card] = day
          paid_today[card] = 0
        }
        var fare int32 = baseline
        if (timepoint - last_time[card] <= 87) {
          var upgrade int32 = zone - last_zone[card]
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

func main() {}
