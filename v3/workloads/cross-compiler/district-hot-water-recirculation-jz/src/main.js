function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Solves hot water delivery and return temperatures across a district ring with weather driven withdrawal.
const supply = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)
const return_water = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)
const demand = new Int32Array(new ArrayBuffer(4 * 192), 0, 192)

function __workloadChecksum() {
  let digest = 17
  let weather = 0
  while (weather < 30) {
    let node = 0
    while (node < 192) {
      supply[node] = 0
      return_water[node] = 0
      node = node + 1
    }
    node = 0
    while (node < 192) {
      supply[node] = 520 + (13 * node + 31 * weather) % 270
      demand[node] = 8 + (11 * node + 5 * quot(weather, 3)) % 83
      node = node + 1
    }
    let sweep = 0
    while (sweep < 22) {
      node = 0
      while (node < 192) {
        let inlet = supply[(node + 191) % 192]
        let outlet = quot(3 * supply[node] + inlet + 4 * (780 - demand[node]), 8)
        return_water[node] = quot(3 * outlet + return_water[(node + 1) % 192], 4)
        supply[node] = outlet
        node = node + 1
      }
      sweep = sweep + 1
    }
    node = 0
    while (node < 192) {
      digest = mix(digest, supply[node] - return_water[node] + 900)
      node = node + 1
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
