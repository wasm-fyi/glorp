function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Simulates priority train reservations across ordered track blocks with time based siding release and clearances.
const occupied_until = new Int32Array(new ArrayBuffer(4 * 64), 0, 64)
const train_runs = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)
const reservation = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)

function __workloadChecksum() {
  let digest = 17
  let dispatch = 0
  while (dispatch < 48) {
    let block_id = 0
    while (block_id < 64) {
      occupied_until[block_id] = 0
      block_id = block_id + 1
    }
    let train = 0
    while (train < 96) {
      train_runs[train] = (train * 19 + dispatch * 7) % 37
      reservation[train] = 1 + (train * 29 + dispatch * 5) % 23
      train = train + 1
    }
    train = 0
    while (train < 96) {
      let start = (train * 23 + dispatch * 11) % 61
      let time_slot = train_runs[train] + quot(train, 7)
      let span = 2 + (train * 13 + dispatch) % 17
      let position = 0
      while (position < span) {
        block_id = (start + position * (1 + train % 4)) % 64
        if (occupied_until[block_id] > time_slot) {
          time_slot = occupied_until[block_id]
        }
        time_slot = time_slot + 1 + reservation[train] % 4
        occupied_until[block_id] = time_slot + 2 + reservation[train]
        position = position + 1
      }
      digest = mix(digest, time_slot)
      train = train + 1
    }
    block_id = 0
    while (block_id < 64) {
      digest = mix(digest, occupied_until[block_id])
      block_id = block_id + 1
    }
    dispatch = dispatch + 1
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
