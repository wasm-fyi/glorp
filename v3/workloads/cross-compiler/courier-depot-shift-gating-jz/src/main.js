function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
const accepted = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)
const waits = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)
const active_staff = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)

function __workloadChecksum() {
  let digest = 17
  let cycle = 0
  while (cycle < 33) {
    let depot = 0
    while (depot < 64) {
      accepted[depot] = 0
      waits[depot] = 0
      active_staff[depot] = 0
      depot = depot + 1
    }
    let minute = 0
    while (minute < 360) {
      depot = 0
      while (depot < 64) {
        let inbound = (31 * depot + 29 * minute + quot(minute, 17) * cycle) % 91
        let waiting = waits[depot] + inbound
        if (waiting > 81 && active_staff[depot] < 6) {
          active_staff[depot] = active_staff[depot] + 1
        } else if (waiting < 29 && active_staff[depot] > 0) {
          active_staff[depot] = active_staff[depot] - 1
        }
        let shipped = 14 + active_staff[depot] * 6 + depot % 11
        if (shipped > waiting) {
          shipped = waiting
        }
        waits[depot] = waiting - shipped
        if (waits[depot] > 137) {
          waits[depot] = 137
        }
        accepted[depot] = accepted[depot] + shipped
        depot = depot + 1
      }
      minute = minute + 1
    }
    depot = 0
    while (depot < 64) {
      digest = mix(digest, accepted[depot] + 91 * waits[depot] + active_staff[depot])
      depot = depot + 1
    }
    cycle = cycle + 1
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
