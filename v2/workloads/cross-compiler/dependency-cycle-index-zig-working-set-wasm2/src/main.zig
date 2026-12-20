var inputs: [2048]i32 = @splat(0);
var rev_start: [513]i32 = @splat(0);
var reverse_next: [513]i32 = @splat(0);
var reverse_edge: [2048]i32 = @splat(0);
var visited: [512]i32 = @splat(0);
var component_label: [512]i32 = @splat(0);
var vertex_stack: [512]i32 = @splat(0);
var edge_stack: [512]i32 = @splat(0);
var finish_order: [512]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var repository: i32 = 0;
  while (repository < 24) {
    var vertex: i32 = 0;
    while (vertex <= 512) {
      rev_start[@intCast(vertex)] = 0;
      vertex = vertex + 1;
    }
    @memset(@as([*]u8, @ptrCast(&visited))[0..@as(usize, @intCast(512 * 4))], 0);
    @memset(@as([*]u8, @ptrCast(&component_label))[0..@as(usize, @intCast(512 * 4))], 0);
    vertex = 0;
    while (vertex < 512) {
      var j: i32 = 0;
      while (j < 4) {
        var target: i32 = (@divTrunc(vertex, 32) * 32) + @rem((((vertex * (j + 3)) + (j * 17)) + (repository * 11)), 32);
        if ((j == 3 and vertex < 480 and @rem((vertex + repository), 19) == 0)) {
          target = target + 32;
        }
        inputs[@intCast(((vertex * 4) + j))] = target;
        rev_start[@intCast((target + 1))] = rev_start[@intCast((target + 1))] + 1;
        j = j + 1;
      }
      vertex = vertex + 1;
    }
    vertex = 0;
    while (vertex < 512) {
      rev_start[@intCast((vertex + 1))] = rev_start[@intCast((vertex + 1))] + rev_start[@intCast(vertex)];
      reverse_next[@intCast(vertex)] = rev_start[@intCast(vertex)];
      vertex = vertex + 1;
    }
    var edge: i32 = 0;
    while (edge < 2048) {
      const target: i32 = inputs[@intCast(edge)];
      const slot: i32 = reverse_next[@intCast(target)];
      reverse_edge[@intCast(slot)] = @divTrunc(edge, 4);
      reverse_next[@intCast(target)] = slot + 1;
      edge = edge + 1;
    }
    var finished: i32 = 0;
    var root: i32 = 0;
    while (root < 512) {
      if (visited[@intCast(root)] == 0) {
        visited[@intCast(root)] = 1;
        vertex_stack[@intCast(0)] = root;
        edge_stack[@intCast(0)] = 0;
        var depth: i32 = 1;
        while (depth > 0) {
          vertex = vertex_stack[@intCast((depth - 1))];
          const probe: i32 = edge_stack[@intCast((depth - 1))];
          if (probe == 4) {
            finish_order[@intCast(finished)] = vertex;
            finished = finished + 1;
            depth = depth - 1;
          } else {
            edge_stack[@intCast((depth - 1))] = probe + 1;
            const target: i32 = inputs[@intCast(((vertex * 4) + probe))];
            if (visited[@intCast(target)] == 0) {
              visited[@intCast(target)] = 1;
              vertex_stack[@intCast(depth)] = target;
              edge_stack[@intCast(depth)] = 0;
              depth = depth + 1;
            }
          }
        }
      }
      root = root + 1;
    }
    var group: i32 = 1;
    while (finished > 0) {
      finished = finished - 1;
      root = finish_order[@intCast(finished)];
      if (component_label[@intCast(root)] == 0) {
        component_label[@intCast(root)] = group;
        vertex_stack[@intCast(0)] = root;
        var depth: i32 = 1;
        var size: i32 = 0;
        var smallest: i32 = root;
        while (depth > 0) {
          depth = depth - 1;
          vertex = vertex_stack[@intCast(depth)];
          size = size + 1;
          if (vertex < smallest) {
            smallest = vertex;
          }
          edge = rev_start[@intCast(vertex)];
          const limit: i32 = rev_start[@intCast((vertex + 1))];
          while (edge < limit) {
            const target: i32 = reverse_edge[@intCast(edge)];
            if (component_label[@intCast(target)] == 0) {
              component_label[@intCast(target)] = group;
              vertex_stack[@intCast(depth)] = target;
              depth = depth + 1;
            }
            edge = edge + 1;
          }
        }
        component_label[@intCast(smallest)] = 512 + (size * 1024);
        group = group + 1;
      }
    }
    vertex = 0;
    while (vertex < 512) {
      if (component_label[@intCast(vertex)] > 512) {
        const encoded: i32 = component_label[@intCast(vertex)];
        digest = mix(digest, vertex);
        digest = mix(digest, @divTrunc(encoded, 1024));
      }
      vertex = vertex + 1;
    }
    repository = repository + 1;
  }
  return digest;
}
