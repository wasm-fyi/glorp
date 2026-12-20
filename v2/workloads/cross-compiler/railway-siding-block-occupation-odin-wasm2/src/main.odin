package main

occupied_until: [64]i32
train_runs: [96]i32
reservation: [96]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Simulates priority train reservations across ordered track blocks with time based siding release and clearances.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  dispatch: i32 = 0
  for (dispatch < 48) {
    occupied_until = {}
    block_id: i32 = 0
    train: i32 = 0
    for (train < 96) {
      train_runs[train] = (train * 19 + dispatch * 7) % 37
      reservation[train] = 1 + (train * 29 + dispatch * 5) % 23
      train = train + 1
    }
    train = 0
    for (train < 96) {
      start: i32 = (train * 23 + dispatch * 11) % 61
      time_slot: i32 = train_runs[train] + train / 7
      span: i32 = 2 + (train * 13 + dispatch) % 17
      position: i32 = 0
      for (position < span) {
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
    for (block_id < 64) {
      digest = mix(digest, occupied_until[block_id])
      block_id = block_id + 1
    }
    dispatch = dispatch + 1
  }
  return digest
}
