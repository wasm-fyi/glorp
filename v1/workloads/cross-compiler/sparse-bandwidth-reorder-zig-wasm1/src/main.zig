var head_edge: [384]i32 = @splat(0);
var edge_next: [3072]i32 = @splat(0);
var target_node: [3072]i32 = @splat(0);
var degrees: [384]i32 = @splat(0);
var order_id: [384]i32 = @splat(0);
var queue: [384]i32 = @splat(0);
var candidates: [384]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var mesh_case: i32 = 0;
  while (mesh_case < 24) {
    var vertex: i32 = 0;
    while (vertex < 384) {
      head_edge[@intCast(vertex)] = 0;
      degrees[@intCast(vertex)] = 0;
      order_id[@intCast(vertex)] = (-1);
      vertex = vertex + 1;
    }
    var edge: i32 = 0;
    vertex = 0;
    while (vertex < 384) {
      var side_no: i32 = 0;
      while (side_no < 3) {
        var destination: i32 = @rem(((vertex + 1) + @rem((((vertex * (side_no + 7)) + (mesh_case * 13)) + (side_no * 17)), 79)), 384);
        if (side_no == 0) {
          destination = @rem((vertex + 1), 384);
        }
        target_node[@intCast(edge)] = destination;
        edge_next[@intCast(edge)] = head_edge[@intCast(vertex)];
        head_edge[@intCast(vertex)] = edge + 1;
        target_node[@intCast((edge + 1))] = vertex;
        edge_next[@intCast((edge + 1))] = head_edge[@intCast(destination)];
        head_edge[@intCast(destination)] = edge + 2;
        degrees[@intCast(vertex)] = degrees[@intCast(vertex)] + 1;
        degrees[@intCast(destination)] = degrees[@intCast(destination)] + 1;
        edge = edge + 2;
        side_no = side_no + 1;
      }
      vertex = vertex + 1;
    }
    var root: i32 = 0;
    vertex = 1;
    while (vertex < 384) {
      if (degrees[@intCast(vertex)] < degrees[@intCast(root)]) {
        root = vertex;
      }
      vertex = vertex + 1;
    }
    var read_index: i32 = 0;
    var write_index: i32 = 1;
    order_id[@intCast(root)] = 0;
    queue[@intCast(0)] = root;
    while (read_index < write_index) {
      vertex = queue[@intCast(read_index)];
      edge = head_edge[@intCast(vertex)];
      var candidate_count: i32 = 0;
      while (edge > 0) {
        const neighbor: i32 = target_node[@intCast((edge - 1))];
        if (order_id[@intCast(neighbor)] < 0) {
          order_id[@intCast(neighbor)] = 0;
          var position: i32 = candidate_count;
          const key: i32 = (degrees[@intCast(neighbor)] * 384) + neighbor;
          var sorting: i32 = 1;
          while ((position > 0 and sorting > 0)) {
            const previous_id: i32 = candidates[@intCast((position - 1))];
            if (((degrees[@intCast(previous_id)] * 384) + previous_id) > key) {
              candidates[@intCast(position)] = previous_id;
              position = position - 1;
            } else {
              sorting = 0;
            }
          }
          candidates[@intCast(position)] = neighbor;
          candidate_count = candidate_count + 1;
        }
        edge = edge_next[@intCast((edge - 1))];
      }
      var i: i32 = 0;
      while (i < candidate_count) {
        const neighbor: i32 = candidates[@intCast(i)];
        order_id[@intCast(neighbor)] = write_index;
        queue[@intCast(write_index)] = neighbor;
        write_index = write_index + 1;
        i = i + 1;
      }
      read_index = read_index + 1;
    }
    var prior_width: i32 = 0;
    var reordered_width: i32 = 0;
    var distance_sum: i32 = 0;
    vertex = 0;
    while (vertex < 384) {
      edge = head_edge[@intCast(vertex)];
      while (edge > 0) {
        const neighbor: i32 = target_node[@intCast((edge - 1))];
        var old_delta: i32 = vertex - neighbor;
        var new_delta: i32 = order_id[@intCast(vertex)] - order_id[@intCast(neighbor)];
        if (old_delta < 0) {
          old_delta = 0 - old_delta;
        }
        if (new_delta < 0) {
          new_delta = 0 - new_delta;
        }
        if (old_delta > prior_width) {
          prior_width = old_delta;
        }
        if (new_delta > reordered_width) {
          reordered_width = new_delta;
        }
        distance_sum = distance_sum + new_delta;
        edge = edge_next[@intCast((edge - 1))];
      }
      vertex = vertex + 1;
    }
    digest = mix(digest, prior_width);
    digest = mix(digest, reordered_width);
    digest = mix(digest, distance_sum);
    mesh_case = mesh_case + 1;
  }
  return digest;
}
