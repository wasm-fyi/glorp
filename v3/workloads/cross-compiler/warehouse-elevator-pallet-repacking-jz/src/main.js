function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane.
const mass = new Int32Array(new ArrayBuffer(4 * 90), 0, 90)
const overflow = new Int32Array(new ArrayBuffer(4 * 90), 0, 90)
const transferred = new Int32Array(new ArrayBuffer(4 * 90), 0, 90)

function __workloadChecksum() {
  let digest = 17
  let run_id = 0
  while (run_id < 36) {
    let bay = 0
    while (bay < 90) {
      mass[bay] = 0
      overflow[bay] = 0
      transferred[bay] = 0
      bay = bay + 1
    }
    let load_id = 0
    while (load_id < 3810) {
      bay = (13 * load_id + 19 * quot(load_id, 7) + 23 * run_id) % 90
      let pieces = 24 + (5 * load_id + 11 * run_id) % 263
      let left = pieces
      let routes = 0
      while (left > 0 && routes < 4) {
        let headroom = 1078 + (61 * bay + 19 * run_id) % 642 - mass[bay]
        let moved = left
        if (headroom < moved) {
          moved = headroom
        }
        mass[bay] = mass[bay] + moved
        transferred[bay] = transferred[bay] + routes * moved
        left = left - moved
        bay = (bay + 11) % 90
        routes = routes + 1
      }
      overflow[bay] = overflow[bay] + left
      if (load_id % 7 == 6) {
        let served_bay = (37 * load_id + run_id) % 90
        mass[served_bay] = quot(mass[served_bay], 4)
      }
      load_id = load_id + 1
    }
    bay = 0
    while (bay < 90) {
      digest = mix(digest, mass[bay] + 5 * overflow[bay] + transferred[bay])
      bay = bay + 1
    }
    run_id = run_id + 1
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
