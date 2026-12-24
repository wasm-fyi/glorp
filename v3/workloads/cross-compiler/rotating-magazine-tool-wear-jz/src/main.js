function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Dispatches milling jobs across a rotating tool magazine and accounts for wear dependent tool retirement.
const wear = new Int32Array(new ArrayBuffer(4 * 72), 0, 72)
const installed = new Int32Array(new ArrayBuffer(4 * 72), 0, 72)
const renewals = new Int32Array(new ArrayBuffer(4 * 12), 0, 12)

function __workloadChecksum() {
  let digest = 17
  let batch = 0
  while (batch < 34) {
    let tool = 0
    while (tool < 72) {
      wear[tool] = 0
      installed[tool] = 0
      tool = tool + 1
    }
    let band = 0
    while (band < 12) {
      renewals[band] = 0
      band = band + 1
    }
    let operation = 0
    let cursor = batch % 72
    let service_time = 0
    while (operation < 2550) {
      band = (29 * operation + 7 * quot(operation, 11) + 5 * batch) % 12
      let depth = 2 + (31 * operation + 3 * batch) % 35
      let distance = 0
      let found = 0
      while (distance < 72 && found == 0) {
        tool = (cursor + distance) % 72
        if (tool % 12 == band) {
          if (wear[tool] + depth < 210) {
            wear[tool] = wear[tool] + depth
            installed[tool] = installed[tool] + 1
            cursor = tool
            service_time = service_time + distance + depth
            found = 1
          } else {
            wear[tool] = 0
            renewals[band] = renewals[band] + 1
            service_time = service_time + 23 + distance
          }
        }
        distance = distance + 1
      }
      operation = operation + 1
    }
    band = 0
    while (band < 12) {
      digest = mix(digest, renewals[band])
      band = band + 1
    }
    tool = 0
    while (tool < 72) {
      digest = mix(digest, installed[tool] + wear[tool])
      tool = tool + 1
    }
    digest = mix(digest, service_time)
    batch = batch + 1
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
