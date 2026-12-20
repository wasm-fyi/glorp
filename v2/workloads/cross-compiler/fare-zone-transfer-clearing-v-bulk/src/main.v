module main

__global (
    last_time []int
    last_zone []int
    paid_today []int
    day_of_card []int
    operator_money []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
@[export: 'benchmark']
fn benchmark() int {
    if last_time.len == 0 {
        last_time = []int{len: 1536, init: 0}
    }
    if last_zone.len == 0 {
        last_zone = []int{len: 1536, init: 0}
    }
    if paid_today.len == 0 {
        paid_today = []int{len: 1536, init: 0}
    }
    if day_of_card.len == 0 {
        day_of_card = []int{len: 1536, init: 0}
    }
    if operator_money.len == 0 {
        operator_money = []int{len: 12, init: 0}
    }
  mut digest := 17
  mut trace := 0
  for trace < 20 {
    mut card := 0
    for card < 1536 {
      day_of_card[card] = -1
      last_time[card] = -720
      last_zone[card] = 0
      paid_today[card] = 0
      card = card + 1
    }
    mut day := 0
    for day < 21 {
      mut operator := 0
      for operator < 12 {
        operator_money[operator] = 0
        operator = operator + 1
      }
      mut event := 0
      mut waived := 0
      for event < 6144 {
        mut minute := event * 15 / 64
        mut timepoint := day * 1440 + minute
        mut region := (trace * 29 + day * 7 + event / 96) % 37
        card = (event * 109 + event / 13 * 37 + region * 41) % 1536
        operator = (card * 19 + event / 7 + trace) % 12
        mut zone := (event / 17 + operator * 3 + day * 5) % 8
        mut baseline := 140 + 53 * zone + 7 * (operator % 3)
        mut cap := 850 + 45 * (card % 5)
        if card % 11 < 4 {
          baseline = baseline * 2 / 3
          cap = cap * 2 / 3
        }
        if day_of_card[card] != day {
          day_of_card[card] = day
          paid_today[card] = 0
        }
        mut fare := baseline
        if timepoint - last_time[card] <= 87 {
          mut upgrade := zone - last_zone[card]
          fare = 0
          if upgrade > 0 {
            fare = 53 * upgrade
          }
          if fare > baseline {
            fare = baseline
          }
        }
        if paid_today[card] + fare > cap {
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
      for operator < 12 {
        digest = mix(digest, operator_money[operator])
        operator = operator + 1
      }
      day = day + 1
    }
    trace = trace + 1
  }
  return digest
}
