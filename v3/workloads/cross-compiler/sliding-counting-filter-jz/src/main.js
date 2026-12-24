function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Tracks duplicate sensor sessions with three counting-filter projections and an exact active-window audit.
const recent = new Int32Array(new ArrayBuffer(4 * 384), 0, 384)
const exact = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const hashed = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)

function __workloadChecksum() {
  let digest = 17
  let site = 0
  while (site < 30) {
    let pos = 0
    while (pos < 1024) {
      hashed[pos] = 0
      pos = pos + 1
    }
    pos = 0
    while (pos < 4096) {
      exact[pos] = 0
      pos = pos + 1
    }
    let packet = 0
    let predicted = 0
    let duplicate = 0
    let false_positive = 0
    while (packet < 8192) {
      let slot = packet % 384
      if (packet >= 384) {
        let previous_id = recent[slot]
        let a = (previous_id * 73 + quot(previous_id, 13) * 31 + site * 29) % 1024
        let b = (previous_id * 19 + quot(previous_id, 31) * 47 + site * 17) % 1024
        let c = (previous_id * 47 + quot(previous_id, 11) * 73 + site * 13) % 1024
        hashed[a] = hashed[a] - 1
        hashed[b] = hashed[b] - 1
        hashed[c] = hashed[c] - 1
        exact[previous_id] = exact[previous_id] - 1
      }
      let device_id = (packet * 193 + quot(packet, 17) * 71 + site * 83) % 4096
      if ((packet * 71 + site * 29) % 83 < 34) {
        device_id = (packet * 53 + quot(packet, 23) * 71 + site * 17) % 384
      }
      let a = (device_id * 73 + quot(device_id, 13) * 31 + site * 29) % 1024
      let b = (device_id * 19 + quot(device_id, 31) * 47 + site * 17) % 1024
      let c = (device_id * 47 + quot(device_id, 11) * 73 + site * 13) % 1024
      if (hashed[a] > 0 && hashed[b] > 0 && hashed[c] > 0) {
        predicted = predicted + 1
        if (exact[device_id] == 0) {
          false_positive = false_positive + 1
        }
      }
      if (exact[device_id] > 0) {
        duplicate = duplicate + 1
      }
      hashed[a] = hashed[a] + 1
      hashed[b] = hashed[b] + 1
      hashed[c] = hashed[c] + 1
      exact[device_id] = exact[device_id] + 1
      recent[slot] = device_id
      if (packet % 67 == 0) {
        digest = mix(digest, predicted)
        digest = mix(digest, duplicate)
        digest = mix(digest, false_positive)
      }
      packet = packet + 1
    }
    digest = mix(digest, predicted)
    digest = mix(digest, duplicate)
    digest = mix(digest, false_positive)
    site = site + 1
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
