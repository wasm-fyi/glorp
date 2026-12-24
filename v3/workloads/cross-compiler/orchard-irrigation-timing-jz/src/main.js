function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Integrates water usage and threshold driven valve duty in a multi-zone orchard across varying soil retention.
const moisture = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)
const duty = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)
const flow = new Int32Array(new ArrayBuffer(4 * 128), 0, 128)

function __workloadChecksum() {
  let digest = 17
  let weather = 0
  while (weather < 36) {
    let sector = 0
    while (sector < 128) {
      duty[sector] = 0
      flow[sector] = 0
      sector = sector + 1
    }
    sector = 0
    while (sector < 128) {
      moisture[sector] = (19 * sector + 23 * weather) % 213 + 310
      sector = sector + 1
    }
    let tick = 0
    while (tick < 218) {
      sector = 0
      while (sector < 128) {
        let dry = (17 * sector + 11 * tick + weather * 5) % 14 + 2
        let rain_amount = (7 * tick + weather * 19) % 89
        if (rain_amount < 9) {
          dry = dry - 17
        }
        if (moisture[sector] < 290 && duty[sector] < 5) {
          duty[sector] = duty[sector] + 1
        } else if (moisture[sector] > 431 && duty[sector] > 0) {
          duty[sector] = duty[sector] - 1
        }
        let delivered = duty[sector] * (3 + sector % 4)
        flow[sector] = flow[sector] + delivered
        moisture[sector] = moisture[sector] - dry + delivered
        sector = sector + 1
      }
      tick = tick + 1
    }
    sector = 0
    while (sector < 128) {
      digest = mix(digest, moisture[sector] + flow[sector] * 3 + duty[sector])
      sector = sector + 1
    }
    weather = weather + 1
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
