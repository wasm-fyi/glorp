// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.
///|
pub fn benchmark() -> Int {
  let heads : FixedArray[Int] = FixedArray::make(8, 0)
  let tails : FixedArray[Int] = FixedArray::make(8, 0)
  let task_ids : FixedArray[Int] = FixedArray::make(8192, 0)
  let completed : FixedArray[Int] = FixedArray::make(8, 0)
  let busy_until : FixedArray[Int] = FixedArray::make(8, 0)
  let mut digest = 17
  let mut execution = 0
  while (execution < 28) {
    let mut worker = 0
    while (worker < 8) {
      heads[worker] = 0
      tails[worker] = 0
      completed[worker] = 0
      busy_until[worker] = 0
      worker = worker + 1
    }
    let mut next_task = 1
    let mut tick_index = 0
    let mut total = 0
    let mut stolen = 0
    while (tick_index < 2048) {
      if (tick_index % 11 == 0 && next_task < 900) {
        worker = (tick_index * 71 + execution * 13) % 8
        let tail_pos = tails[worker]
        task_ids[worker * 1024 + tail_pos] = next_task
        tails[worker] = tail_pos + 1
        next_task = next_task + 1
      }
      worker = 0
      while (worker < 8) {
        if (tick_index >= busy_until[worker]) {
          let mut job = 0
          if (heads[worker] < tails[worker]) {
            let tail_pos = tails[worker] - 1
            job = task_ids[worker * 1024 + tail_pos]
            tails[worker] = tail_pos
          } else {
            let mut offset = 1
            while (offset < 8 && job == 0) {
              let victim = (worker + offset) % 8
              if (tails[victim] - heads[victim] > 1) {
                let head_pos = heads[victim]
                job = task_ids[victim * 1024 + head_pos]
                heads[victim] = head_pos + 1
                stolen = stolen + 1
              }
              offset = offset + 1
            }
          }
          if (job > 0) {
            let duration = 1 + (job * 71 + execution * 37) % 19
            busy_until[worker] = tick_index + duration
            if ((job * 31 + execution) % 7 < 3 && next_task < 898) {
              let tail_pos = tails[worker]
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
    while (worker < 8) {
      digest = mix(digest, completed[worker])
      worker = worker + 1
    }
    execution = execution + 1
  }
  return digest
}
