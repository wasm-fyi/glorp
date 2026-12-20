package main

var occupied_until [64]int32
var train_runs [96]int32
var reservation [96]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Simulates priority train reservations across ordered track blocks with time based siding release and clearances.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var dispatch int32 = 0
  for (dispatch < 48) {
    clear(occupied_until[:])
    var block_id int32 = 0
    var train int32 = 0
    for (train < 96) {
      train_runs[train] = (train * 19 + dispatch * 7) % 37
      reservation[train] = 1 + (train * 29 + dispatch * 5) % 23
      train = train + 1
    }
    train = 0
    for (train < 96) {
      var start int32 = (train * 23 + dispatch * 11) % 61
      var time_slot int32 = train_runs[train] + train / 7
      var span int32 = 2 + (train * 13 + dispatch) % 17
      var position int32 = 0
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

func main() {}
