function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Clears dated transit fare events with transfer windows, zone upgrades, daily caps, and operator settlement.
const last_time = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)
const last_zone = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)
const paid_today = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)
const day_of_card = new Int32Array(new ArrayBuffer(4 * 1536), 0, 1536)
const operator_money = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)

function __workloadChecksum() {
  let digest = 17
  let trace = 0
  while (trace < 20) {
    let card = 0
    while (card < 1536) {
      day_of_card[card] = -1
      last_time[card] = -720
      last_zone[card] = 0
      paid_today[card] = 0
      card = card + 1
    }
    let day = 0
    while (day < 21) {
      let operator = 0
      while (operator < 12) {
        operator_money[operator] = 0
        operator = operator + 1
      }
      let event = 0
      let waived = 0
      while (event < 6144) {
        let minute = quot(event * 15, 64)
        let timepoint = day * 1440 + minute
        let region = (trace * 29 + day * 7 + quot(event, 96)) % 37
        card = (event * 109 + quot(event, 13) * 37 + region * 41) % 1536
        operator = (card * 19 + quot(event, 7) + trace) % 12
        let zone = (quot(event, 17) + operator * 3 + day * 5) % 8
        let baseline = 140 + 53 * zone + 7 * (operator % 3)
        let cap = 850 + 45 * (card % 5)
        if (card % 11 < 4) {
          baseline = quot(baseline * 2, 3)
          cap = quot(cap * 2, 3)
        }
        if (day_of_card[card] != day) {
          day_of_card[card] = day
          paid_today[card] = 0
        }
        let fare = baseline
        if (timepoint - last_time[card] <= 87) {
          let upgrade = zone - last_zone[card]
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
      while (operator < 12) {
        digest = mix(digest, operator_money[operator])
        operator = operator + 1
      }
      day = day + 1
    }
    trace = trace + 1
  }
  return digest
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
