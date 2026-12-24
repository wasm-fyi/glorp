function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
const keys = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const clocks = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const entries = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const heads = new Int32Array(new ArrayBuffer(4 * 3), 0, 3)

function __workloadChecksum() {
  let digest = 17
  let shard = 0
  while (shard < 32) {
    let replica = 0
    while (replica < 3) {
      heads[replica] = 0
      let key = 0
      let index = 0
      while (index < 1024) {
        key = key + (index * 29 + shard * 13 + replica * 7) % 4
        let offset = replica * 1024 + index
        keys[offset] = key
        clocks[offset] = 1 + (key * 17 + index * 37 + shard * 13 + replica * 23) % 213
        entries[offset] = (key * 13 + index * 19 + replica * 31) % 107
        if ((key + replica * 7 + index) % 11 == 0) {
          entries[offset] = 0
        }
        index = index + 1
      }
      replica = replica + 1
    }
    let pending = 1
    while (pending > 0) {
      let key = 8192
      replica = 0
      while (replica < 3) {
        let cursor = heads[replica]
        if (cursor < 1024) {
          let offset = replica * 1024 + cursor
          if (keys[offset] < key) {
            key = keys[offset]
          }
        }
        replica = replica + 1
      }
      if (key == 8192) {
        pending = 0
      } else {
        let winning_clock = 0
        let winning_value = 0
        replica = 0
        while (replica < 3) {
          let cursor = heads[replica]
          let reading = 1
          while (cursor < 1024 && reading > 0) {
            let offset = replica * 1024 + cursor
            if (keys[offset] == key) {
              if (clocks[offset] >= winning_clock) {
                winning_clock = clocks[offset]
                winning_value = entries[offset]
              }
              cursor = cursor + 1
            } else {
              reading = 0
            }
          }
          heads[replica] = cursor
          replica = replica + 1
        }
        if (winning_value > 0) {
          digest = mix(digest, key)
          digest = mix(digest, winning_clock * 113 + winning_value)
        }
      }
    }
    digest = mix(digest, shard)
    shard = shard + 1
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
