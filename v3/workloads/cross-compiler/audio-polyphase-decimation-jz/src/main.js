function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Decimates multi-channel recording segments with an integer polyphase FIR and a soft output limiter.
const signal_block = new Int32Array(new ArrayBuffer(4 * 4128), 0, 4128)
const filter_tap = new Int32Array(new ArrayBuffer(4 * 32), 0, 32)

function __workloadChecksum() {
  let digest = 17
  let track = 0
  while (track < 30) {
    let slot = 0
    while (slot < 32) {
      let distance = slot
      if (slot >= 16) {
        distance = 31 - slot
      }
      let coefficient = distance * (distance + 1)
      if (distance % 6 < 3 && distance < 12) {
        coefficient = 0 - coefficient
      }
      filter_tap[slot] = coefficient
      signal_block[slot] = 0
      slot = slot + 1
    }
    let i = 0
    while (i < 4096) {
      let phase = (i * (31 + track % 11)) % 1024
      if (phase >= 512) {
        phase = 1023 - phase
      }
      let overtone = (i * (47 + track % 13) + quot(i, 79) * 17) % 576
      if (overtone >= 288) {
        overtone = 575 - overtone
      }
      signal_block[i + 32] = (phase - 256) * 31 + (overtone - 144) * 13 + (i * 157 + track * 13) % 89
      i = i + 1
    }
    let current = 0
    while (current < 4096) {
      let phase = 0
      let filtered = 0
      while (phase < 4) {
        slot = phase
        let partial = 0
        while (slot < 32) {
          partial = partial + filter_tap[slot] * signal_block[current + 32 - slot]
          slot = slot + 4
        }
        filtered = filtered + partial
        phase = phase + 1
      }
      let sample = quot(filtered, 256)
      if (sample > 16000) {
        let excess = sample - 16000
        sample = 16000 + quot(excess, 4)
      } else if (sample < -16000) {
        let excess = sample + 16000
        sample = -16000 + quot(excess, 4)
      }
      digest = mix(digest, sample + 65536)
      current = current + 4
    }
    track = track + 1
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
