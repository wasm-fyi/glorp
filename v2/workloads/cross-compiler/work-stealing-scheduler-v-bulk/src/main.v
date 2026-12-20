module main

__global (
    heads []int
    tails []int
    task_ids []int
    completed []int
    busy_until []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.
@[export: 'benchmark']
fn benchmark() int {
    if heads.len == 0 {
        heads = []int{len: 8, init: 0}
    }
    if tails.len == 0 {
        tails = []int{len: 8, init: 0}
    }
    if task_ids.len == 0 {
        task_ids = []int{len: 8192, init: 0}
    }
    if completed.len == 0 {
        completed = []int{len: 8, init: 0}
    }
    if busy_until.len == 0 {
        busy_until = []int{len: 8, init: 0}
    }
  mut digest := 17
  mut execution := 0
  for execution < 28 {
    mut worker := 0
    for worker < 8 {
      heads[worker] = 0
      tails[worker] = 0
      completed[worker] = 0
      busy_until[worker] = 0
      worker = worker + 1
    }
    mut next_task := 1
    mut tick_index := 0
    mut total := 0
    mut stolen := 0
    for tick_index < 2048 {
      if tick_index % 11 == 0 && next_task < 900 {
        worker = (tick_index * 71 + execution * 13) % 8
        mut tail_pos := tails[worker]
        task_ids[worker * 1024 + tail_pos] = next_task
        tails[worker] = tail_pos + 1
        next_task = next_task + 1
      }
      worker = 0
      for worker < 8 {
        if tick_index >= busy_until[worker] {
          mut job := 0
          if heads[worker] < tails[worker] {
            mut tail_pos := tails[worker] - 1
            job = task_ids[worker * 1024 + tail_pos]
            tails[worker] = tail_pos
          } else {
            mut offset := 1
            for offset < 8 && job == 0 {
              mut victim := (worker + offset) % 8
              if tails[victim] - heads[victim] > 1 {
                mut head_pos := heads[victim]
                job = task_ids[victim * 1024 + head_pos]
                heads[victim] = head_pos + 1
                stolen = stolen + 1
              }
              offset = offset + 1
            }
          }
          if job > 0 {
            mut duration := 1 + (job * 71 + execution * 37) % 19
            busy_until[worker] = tick_index + duration
            if (job * 31 + execution) % 7 < 3 && next_task < 898 {
              mut tail_pos := tails[worker]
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
    for worker < 8 {
      digest = mix(digest, completed[worker])
      worker = worker + 1
    }
    execution = execution + 1
  }
  return digest
}
