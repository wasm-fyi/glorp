package main

var heads [8]int32
var tails [8]int32
var task_ids [8192]int32
var completed [8]int32
var busy_until [8]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var execution int32 = 0
  for (execution < 28) {
    var worker int32 = 0
    for (worker < 8) {
      heads[worker] = 0
      tails[worker] = 0
      completed[worker] = 0
      busy_until[worker] = 0
      worker = worker + 1
    }
    var next_task int32 = 1
    var tick_index int32 = 0
    var total int32 = 0
    var stolen int32 = 0
    for (tick_index < 2048) {
      if (tick_index % 11 == 0 && next_task < 900) {
        worker = (tick_index * 71 + execution * 13) % 8
        var tail_pos int32 = tails[worker]
        task_ids[worker * 1024 + tail_pos] = next_task
        tails[worker] = tail_pos + 1
        next_task = next_task + 1
      }
      worker = 0
      for (worker < 8) {
        if (tick_index >= busy_until[worker]) {
          var job int32 = 0
          if (heads[worker] < tails[worker]) {
            var tail_pos int32 = tails[worker] - 1
            job = task_ids[worker * 1024 + tail_pos]
            tails[worker] = tail_pos
          } else {
            var offset int32 = 1
            for (offset < 8 && job == 0) {
              var victim int32 = (worker + offset) % 8
              if (tails[victim] - heads[victim] > 1) {
                var head_pos int32 = heads[victim]
                job = task_ids[victim * 1024 + head_pos]
                heads[victim] = head_pos + 1
                stolen = stolen + 1
              }
              offset = offset + 1
            }
          }
          if (job > 0) {
            var duration int32 = 1 + (job * 71 + execution * 37) % 19
            busy_until[worker] = tick_index + duration
            if ((job * 31 + execution) % 7 < 3 && next_task < 898) {
              var tail_pos int32 = tails[worker]
              task_ids[worker * 1024 + tail_pos] = next_task
              task_ids[worker * 1024 + tail_pos + 1] = next_task + 1
              tails[worker] = tail_pos + 2
              next_task = next_task + 2
            }
            completed[worker] = completed[worker] + duration
            total = total + 1
          }
        }
        worker = worker + 1
      }
      tick_index = tick_index + 1
    }
    digest = mix(digest, total)
    digest = mix(digest, stolen)
    worker = 0
    for (worker < 8) {
      digest = mix(digest, completed[worker])
      worker = worker + 1
    }
    execution = execution + 1
  }
  return digest
}

func main() {}
