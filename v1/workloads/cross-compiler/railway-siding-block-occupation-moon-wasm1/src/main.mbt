// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Simulates priority train reservations across ordered track blocks with time based siding release and clearances.
///|
pub fn benchmark() -> Int {
  let occupied_until : FixedArray[Int] = FixedArray::make(64, 0)
  let train_runs : FixedArray[Int] = FixedArray::make(96, 0)
  let reservation : FixedArray[Int] = FixedArray::make(96, 0)
  let mut digest = 17
  let mut dispatch = 0
  while (dispatch < 48) {
    let mut block_id = 0
    while (block_id < 64) {
      occupied_until[block_id] = 0
      block_id = block_id + 1
    }
    let mut train = 0
    while (train < 96) {
      train_runs[train] = (train * 19 + dispatch * 7) % 37
      reservation[train] = 1 + (train * 29 + dispatch * 5) % 23
      train = train + 1
    }
    train = 0
    while (train < 96) {
      let start = (train * 23 + dispatch * 11) % 61
      let mut time_slot = train_runs[train] + train / 7
      let span = 2 + (train * 13 + dispatch) % 17
      let mut position = 0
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
