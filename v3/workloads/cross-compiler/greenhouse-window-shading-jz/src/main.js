function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels.
const zone_light = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)
const lighting_minutes = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)
const curtain = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)

function __workloadChecksum() {
  let digest = 17
  let day = 0
  while (day < 30) {
    let room = 0
    while (room < 96) {
      lighting_minutes[room] = 0
      curtain[room] = 0
      room = room + 1
    }
    let hour = 0
    while (hour < 112) {
      room = 0
      while (room < 96) {
        let shade = (room * 37 + 7 * quot(hour, 5) + day * 19) % 77
        let solar = 48 + (hour * 31 + day * 11) % 137
        if (shade < 28) {
          solar = quot(solar * (23 + shade), 63)
        }
        let desired = (room + 3 * day) % 37 + 101
        if (solar > desired + 19 && curtain[room] < 4) {
          curtain[room] = curtain[room] + 1
        } else if (solar < desired - 12 && curtain[room] > 0) {
          curtain[room] = curtain[room] - 1
        }
        zone_light[room] = quot(solar * (8 - curtain[room]), 8)
        room = room + 1
      }
      room = 0
      while (room < 96) {
        let diffuse = quot(zone_light[room] * 6 + zone_light[(room + 95) % 96] + zone_light[(room + 1) % 96], 8)
        if (diffuse >= 96) {
          lighting_minutes[room] = lighting_minutes[room] + 5
        }
        room = room + 1
      }
      hour = hour + 1
    }
    room = 0
    while (room < 96) {
      digest = mix(digest, lighting_minutes[room] * 3 + curtain[room])
      room = room + 1
    }
    day = day + 1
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
