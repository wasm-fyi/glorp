function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.
const voxels = new Int32Array(new ArrayBuffer(4 * 13824), 0, 13824)
const accessible = new Int32Array(new ArrayBuffer(4 * 13824), 0, 13824)
const queue = new Int32Array(new ArrayBuffer(4 * 13824), 0, 13824)

function __workloadChecksum() {
  let digest = 17
  let part = 0
  while (part < 24) {
    let cell = 0
    while (cell < 13824) {
      let x = cell % 24
      let y = quot(cell, 24) % 24
      let z = quot(cell, 576)
      let ax = x - 11
      let ay = y - 11
      let az = z - 11
      let radius = ax * ax + ay * ay + az * az
      let shell = 0
      if (radius >= 31 + part % 11 && radius < 88 + part % 21) {
        shell = 1
      }
      if ((x * 31 + y * 19 + z * 37 + part * 13) % 97 < 5 && radius < 133) {
        shell = 1
      }
      if ((x + part) % 7 == 0 && (y + 2 * part) % 5 == 0) {
        shell = 0
      }
      voxels[cell] = shell
      accessible[cell] = 0
      cell = cell + 1
    }
    let read_index = 0
    let write_index = 1
    accessible[0] = 1
    queue[0] = 0
    let sides = 0
    while (read_index < write_index) {
      cell = queue[read_index]
      let x = cell % 24
      let y = quot(cell, 24) % 24
      let z = quot(cell, 576)
      let direction = 0
      while (direction < 6) {
        let neighbor = cell
        if (direction == 0 && x > 0) {
          neighbor = cell - 1
        } else if (direction == 1 && x < 23) {
          neighbor = cell + 1
        } else if (direction == 2 && y > 0) {
          neighbor = cell - 24
        } else if (direction == 3 && y < 23) {
          neighbor = cell + 24
        } else if (direction == 4 && z > 0) {
          neighbor = cell - 576
        } else if (direction == 5 && z < 23) {
          neighbor = cell + 576
        }
        if (voxels[neighbor] == 1) {
          sides = sides + 1
        } else if (accessible[neighbor] == 0) {
          accessible[neighbor] = 1
          queue[write_index] = neighbor
          write_index = write_index + 1
        }
        direction = direction + 1
      }
      read_index = read_index + 1
    }
    let enclosed = 0
    cell = 0
    while (cell < 13824) {
      if (voxels[cell] == 0 && accessible[cell] == 0) {
        enclosed = enclosed + 1
      }
      cell = cell + 1
    }
    digest = mix(digest, sides)
    digest = mix(digest, write_index)
    digest = mix(digest, enclosed)
    part = part + 1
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
