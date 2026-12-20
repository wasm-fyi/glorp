var heads: [8]i32 = @splat(0);
var tails: [8]i32 = @splat(0);
var task_ids: [8192]i32 = @splat(0);
var completed: [8]i32 = @splat(0);
var busy_until: [8]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var execution: i32 = 0;
  while (execution < 28) {
    var worker: i32 = 0;
    while (worker < 8) {
      heads[@intCast(worker)] = 0;
      tails[@intCast(worker)] = 0;
      completed[@intCast(worker)] = 0;
      busy_until[@intCast(worker)] = 0;
      worker = worker + 1;
    }
    var next_task: i32 = 1;
    var tick_index: i32 = 0;
    var total: i32 = 0;
    var stolen: i32 = 0;
    while (tick_index < 2048) {
      if ((@rem(tick_index, 11) == 0 and next_task < 900)) {
        worker = @rem(((tick_index * 71) + (execution * 13)), 8);
        const tail_pos: i32 = tails[@intCast(worker)];
        task_ids[@intCast(((worker * 1024) + tail_pos))] = next_task;
        tails[@intCast(worker)] = tail_pos + 1;
        next_task = next_task + 1;
      }
      worker = 0;
      while (worker < 8) {
        if (tick_index >= busy_until[@intCast(worker)]) {
          var job: i32 = 0;
          if (heads[@intCast(worker)] < tails[@intCast(worker)]) {
            const tail_pos: i32 = tails[@intCast(worker)] - 1;
            job = task_ids[@intCast(((worker * 1024) + tail_pos))];
            tails[@intCast(worker)] = tail_pos;
          } else {
            var offset: i32 = 1;
            while ((offset < 8 and job == 0)) {
              const victim: i32 = @rem((worker + offset), 8);
              if ((tails[@intCast(victim)] - heads[@intCast(victim)]) > 1) {
                const head_pos: i32 = heads[@intCast(victim)];
                job = task_ids[@intCast(((victim * 1024) + head_pos))];
                heads[@intCast(victim)] = head_pos + 1;
                stolen = stolen + 1;
              }
              offset = offset + 1;
            }
          }
          if (job > 0) {
            const duration: i32 = 1 + @rem(((job * 71) + (execution * 37)), 19);
            busy_until[@intCast(worker)] = tick_index + duration;
            if ((@rem(((job * 31) + execution), 7) < 3 and next_task < 898)) {
              const tail_pos: i32 = tails[@intCast(worker)];
              task_ids[@intCast(((worker * 1024) + tail_pos))] = next_task;
              task_ids[@intCast((((worker * 1024) + tail_pos) + 1))] = next_task + 1;
              tails[@intCast(worker)] = tail_pos + 2;
              next_task = next_task + 2;
            }
            completed[@intCast(worker)] = completed[@intCast(worker)] + duration;
            total = total + 1;
          }
        }
        worker = worker + 1;
      }
      tick_index = tick_index + 1;
    }
    digest = mix(digest, total);
    digest = mix(digest, stolen);
    worker = 0;
    while (worker < 8) {
      digest = mix(digest, completed[@intCast(worker)]);
      worker = worker + 1;
    }
    execution = execution + 1;
  }
  return digest;
}
