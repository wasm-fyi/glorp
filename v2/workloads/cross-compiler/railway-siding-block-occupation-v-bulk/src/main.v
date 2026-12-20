module main

__global (
    occupied_until []int
    train_runs []int
    reservation []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Simulates priority train reservations across ordered track blocks with time based siding release and clearances.
@[export: 'benchmark']
fn benchmark() int {
    if occupied_until.len == 0 {
        occupied_until = []int{len: 64, init: 0}
    }
    if train_runs.len == 0 {
        train_runs = []int{len: 96, init: 0}
    }
    if reservation.len == 0 {
        reservation = []int{len: 96, init: 0}
    }
  mut digest := 17
  mut dispatch := 0
  for dispatch < 48 {
    mut block_id := 0
    for block_id < 64 {
      occupied_until[block_id] = 0
      block_id = block_id + 1
    }
    mut train := 0
    for train < 96 {
      train_runs[train] = (train * 19 + dispatch * 7) % 37
      reservation[train] = 1 + (train * 29 + dispatch * 5) % 23
      train = train + 1
    }
    train = 0
    for train < 96 {
      mut start := (train * 23 + dispatch * 11) % 61
      mut time_slot := train_runs[train] + train / 7
      mut span := 2 + (train * 13 + dispatch) % 17
      mut position := 0
      for position < span {
        block_id = (start + position * (1 + train % 4)) % 64
        if occupied_until[block_id] > time_slot {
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
    for block_id < 64 {
      digest = mix(digest, occupied_until[block_id])
      block_id = block_id + 1
    }
    dispatch = dispatch + 1
  }
  return digest
}
