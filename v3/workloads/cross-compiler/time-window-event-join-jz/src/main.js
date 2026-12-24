function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Joins observations across timestamp streams with a sliding keyed window and independent value sums.
const timestamps = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const codes = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const amounts = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const active = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)
const total_value = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)

function __workloadChecksum() {
  let digest = 17
  let scenario = 0
  while (scenario < 35) {
    let key = 0
    while (key < 96) {
      active[key] = 0
      total_value[key] = 0
      key = key + 1
    }
    let sensor_time = 0
    let item = 0
    while (item < 3072) {
      sensor_time = sensor_time + (item * 17 + scenario * 23 + quot(item, 19) * 31) % 9
      timestamps[item] = sensor_time
      codes[item] = (item * 119 + scenario * 61 + quot(item, 13) * 31) % 96
      amounts[item] = 2 + (item * 97 + scenario * 23) % 193
      item = item + 1
    }
    let lower = 0
    let upper = 0
    let query_time = 0
    let query_id = 0
    while (query_id < 2048) {
      query_time = query_time + (query_id * 29 + scenario * 47 + quot(query_id, 17) * 13) % 13
      let until = query_time + 15
      let after = query_time - 35
      let adding = 1
      while (upper < 3072 && adding > 0) {
        if (timestamps[upper] <= until) {
          key = codes[upper]
          active[key] = active[key] + 1
          total_value[key] = total_value[key] + amounts[upper]
          upper = upper + 1
        } else {
          adding = 0
        }
      }
      let removing = 1
      while (lower < upper && removing > 0) {
        if (timestamps[lower] < after) {
          key = codes[lower]
          active[key] = active[key] - 1
          total_value[key] = total_value[key] - amounts[lower]
          lower = lower + 1
        } else {
          removing = 0
        }
      }
      key = (query_id * 71 + quot(query_id, 9) * 41 + scenario * 131) % 96
      digest = mix(digest, active[key])
      digest = mix(digest, total_value[key])
      query_id = query_id + 1
    }
    scenario = scenario + 1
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
