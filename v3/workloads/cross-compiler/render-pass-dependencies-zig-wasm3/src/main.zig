var consumers: [3072]i32 = @splat(0);
var edge_next: [3072]i32 = @splat(0);
var head_out: [1024]i32 = @splat(0);
var indegree: [1024]i32 = @splat(0);
var earliest: [1024]i32 = @splat(0);
var durations: [1024]i32 = @splat(0);
var pending: [1024]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Resolves render-pass prerequisites into execution order and computes the resource graph critical path.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var scene: i32 = 0;
  while (scene < 32) {
    var pass_id: i32 = 0;
    while (pass_id < 1024) {
      head_out[@intCast(pass_id)] = 0;
      indegree[@intCast(pass_id)] = 0;
      earliest[@intCast(pass_id)] = 0;
      durations[@intCast(pass_id)] = 1 + @rem((((pass_id * 19) + (@divTrunc(pass_id, 17) * 31)) + (scene * 13)), 57);
      pass_id = pass_id + 1;
    }
    var edge: i32 = 0;
    pass_id = 1;
    while (pass_id < 1024) {
      const count: i32 = 1 + @rem(((pass_id * 31) + (scene * 11)), 3);
      var j: i32 = 0;
      while (j < count) {
        const producer: i32 = @rem((((pass_id * (19 + j)) + (scene * (13 + (j * 19)))) + (@divTrunc(pass_id, 31) * 11)), pass_id);
        consumers[@intCast(edge)] = pass_id;
        edge_next[@intCast(edge)] = head_out[@intCast(producer)];
        head_out[@intCast(producer)] = edge + 1;
        indegree[@intCast(pass_id)] = indegree[@intCast(pass_id)] + 1;
        edge = edge + 1;
        j = j + 1;
      }
      pass_id = pass_id + 1;
    }
    var read_index: i32 = 0;
    var write_index: i32 = 1;
    pending[@intCast(0)] = 0;
    while (read_index < write_index) {
      pass_id = pending[@intCast(read_index)];
      edge = head_out[@intCast(pass_id)];
      const finish: i32 = earliest[@intCast(pass_id)] + durations[@intCast(pass_id)];
      while (edge > 0) {
        const consumer: i32 = consumers[@intCast((edge - 1))];
        if (finish > earliest[@intCast(consumer)]) {
          earliest[@intCast(consumer)] = finish;
        }
        indegree[@intCast(consumer)] = indegree[@intCast(consumer)] - 1;
        if (indegree[@intCast(consumer)] == 0) {
          pending[@intCast(write_index)] = consumer;
          write_index = write_index + 1;
        }
        edge = edge_next[@intCast((edge - 1))];
      }
      read_index = read_index + 1;
    }
    pass_id = 0;
    while (pass_id < 1024) {
      digest = mix(digest, earliest[@intCast(pass_id)]);
      pass_id = pass_id + 1;
    }
    digest = mix(digest, write_index);
    scene = scene + 1;
  }
  return digest;
}
