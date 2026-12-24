function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Plans minimum-cost fleet charging with next-cheaper station indexes and a hard battery capacity.
const energy = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)
const price = new Int32Array(new ArrayBuffer(4 * 193), 0, 193)
const cheaper = new Int32Array(new ArrayBuffer(4 * 193), 0, 193)
const station_stack = new Int32Array(new ArrayBuffer(4 * 193), 0, 193)

function __workloadChecksum() {
  let digest = 17
  let route = 0
  while (route < 32) {
    let i = 0
    let capacity = 30 + route % 11
    while (i < 192) {
      energy[i] = 2 + (i * 17 + route * 11 + quot(i, 9) * 23) % 13
      price[i] = 3 + (i * 31 + route * 23 + quot(i, 11) * 17) % 113
      i = i + 1
    }
    price[192] = 0
    station_stack[0] = 192
    let used = 1
    i = 192
    while (i > 0) {
      i = i - 1
      let dropping = 1
      while (used > 0 && dropping > 0) {
        let ahead = station_stack[used - 1]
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
    let stored = 0
    let expense = 0
    i = 0
    while (i < 192) {
      let desired = 0
      let j = i
      while (j < cheaper[i] && desired < capacity) {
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


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
