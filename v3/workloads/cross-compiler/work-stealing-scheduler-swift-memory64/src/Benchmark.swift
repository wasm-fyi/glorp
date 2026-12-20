private func mix(_ digest: Int32, _ value: Int32) -> Int32 {
    (digest * 31 + value) % 16777213
}

// Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.
private var heads = InlineArray<8, Int32>(repeating: 0)
private var tails = InlineArray<8, Int32>(repeating: 0)
private var task_ids = InlineArray<8192, Int32>(repeating: 0)
private var completed = InlineArray<8, Int32>(repeating: 0)
private var busy_until = InlineArray<8, Int32>(repeating: 0)
private func computeResult() -> Int32 {
  var digest: Int32 = 17
  var execution: Int32 = 0
  while (execution < 28) {
    var worker: Int32 = 0
    while (worker < 8) {
      heads[Int(worker)] = 0
      tails[Int(worker)] = 0
      completed[Int(worker)] = 0
      busy_until[Int(worker)] = 0
      worker = worker + 1
    }
    var next_task: Int32 = 1
    var tick_index: Int32 = 0
    var total: Int32 = 0
    var stolen: Int32 = 0
    while (tick_index < 2048) {
      if (tick_index % 11 == 0 && next_task < 900) {
        worker = (tick_index * 71 + execution * 13) % 8
        var tail_pos: Int32 = tails[Int(worker)]
        task_ids[Int(worker * 1024 + tail_pos)] = next_task
        tails[Int(worker)] = tail_pos + 1
        next_task = next_task + 1
      }
      worker = 0
      while (worker < 8) {
        if (tick_index >= busy_until[Int(worker)]) {
          var job: Int32 = 0
          if (heads[Int(worker)] < tails[Int(worker)]) {
            var tail_pos: Int32 = tails[Int(worker)] - 1
            job = task_ids[Int(worker * 1024 + tail_pos)]
            tails[Int(worker)] = tail_pos
          } else {
            var offset: Int32 = 1
            while (offset < 8 && job == 0) {
              var victim: Int32 = (worker + offset) % 8
              if (tails[Int(victim)] - heads[Int(victim)] > 1) {
                var head_pos: Int32 = heads[Int(victim)]
                job = task_ids[Int(victim * 1024 + head_pos)]
                heads[Int(victim)] = head_pos + 1
                stolen = stolen + 1
              }
              offset = offset + 1
            }
          }
          if (job > 0) {
            var duration: Int32 = 1 + (job * 71 + execution * 37) % 19
            busy_until[Int(worker)] = tick_index + duration
            if ((job * 31 + execution) % 7 < 3 && next_task < 898) {
              var tail_pos: Int32 = tails[Int(worker)]
              task_ids[Int(worker * 1024 + tail_pos)] = next_task
              task_ids[Int(worker * 1024 + tail_pos + 1)] = next_task + 1
              tails[Int(worker)] = tail_pos + 2
              next_task = next_task + 2
            }
            completed[Int(worker)] = completed[Int(worker)] + duration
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
      digest = mix(digest, completed[Int(worker)])
      worker = worker + 1
    }
    execution = execution + 1
  }
  return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
