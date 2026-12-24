function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Allocates recurring journal advertisements to fixed page sections while balancing late editorial reservations.
const occupancy = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)
const base_section = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)
const revenue = new Int32Array(new ArrayBuffer(4 * 8), 0, 8)

function __workloadChecksum() {
  let digest = 17
  let issue = 0
  while (issue < 71) {
    let page = 0
    while (page < 64) {
      base_section[page] = 0
      occupancy[page] = 0
      page = page + 1
    }
    let service = 0
    while (service < 8) {
      revenue[service] = 0
      service = service + 1
    }
    page = 0
    while (page < 64) {
      base_section[page] = (3 * page + 11 * issue) % 8
      occupancy[page] = (17 * page + 13 * issue) % 40
      page = page + 1
    }
    let job = 0
    while (job < 243) {
      let section = (job * 67 + 19 * issue) % 8
      let needed = 7 + (job * 29 + issue * 7) % 37
      let bid = 47 + (job * 31 + issue * 13) % 204
      let best = 64
      let peak = 0
      page = 0
      while (page < 64) {
        if (base_section[page] == section && occupancy[page] + needed <= 100 && occupancy[page] >= peak) {
          peak = occupancy[page]
          best = page
        }
        page = page + 1
      }
      if (best < 64) {
        occupancy[best] = occupancy[best] + needed
        revenue[section] = revenue[section] + needed * bid
      } else {
        revenue[section] = revenue[section] + quot(bid, 3)
      }
      job = job + 1
    }
    service = 0
    while (service < 8) {
      digest = mix(digest, revenue[service])
      service = service + 1
    }
    issue = issue + 1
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
