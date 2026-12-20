var min_x: [512]i32 = @splat(0);
var max_x: [512]i32 = @splat(0);
var min_y: [512]i32 = @splat(0);
var max_y: [512]i32 = @splat(0);
var pending: [512]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var scene: i32 = 0;
  while (scene < 26) {
    var item: i32 = 0;
    while (item < 256) {
      const sector_x: i32 = @rem(@divTrunc(item, 16), 4);
      const sector_y: i32 = @rem(@divTrunc(item, 64), 4);
      const x: i32 = (sector_x * 128) + @rem(((item * 97) + (scene * 71)), 113);
      const y: i32 = (sector_y * 128) + @rem(((item * 71) + (scene * 97)), 113);
      min_x[@intCast((256 + item))] = x;
      min_y[@intCast((256 + item))] = y;
      max_x[@intCast((256 + item))] = (x + 4) + @rem(((item * 43) + (scene * 17)), 29);
      max_y[@intCast((256 + item))] = (y + 4) + @rem(((item * 37) + (scene * 23)), 25);
      item = item + 1;
    }
    var node_id: i32 = 255;
    while (node_id > 0) {
      const left: i32 = 2 * node_id;
      const right: i32 = left + 1;
      min_x[@intCast(node_id)] = min_x[@intCast(left)];
      min_y[@intCast(node_id)] = min_y[@intCast(left)];
      max_x[@intCast(node_id)] = max_x[@intCast(left)];
      max_y[@intCast(node_id)] = max_y[@intCast(left)];
      if (min_x[@intCast(right)] < min_x[@intCast(node_id)]) {
        min_x[@intCast(node_id)] = min_x[@intCast(right)];
      }
      if (min_y[@intCast(right)] < min_y[@intCast(node_id)]) {
        min_y[@intCast(node_id)] = min_y[@intCast(right)];
      }
      if (max_x[@intCast(right)] > max_x[@intCast(node_id)]) {
        max_x[@intCast(node_id)] = max_x[@intCast(right)];
      }
      if (max_y[@intCast(right)] > max_y[@intCast(node_id)]) {
        max_y[@intCast(node_id)] = max_y[@intCast(right)];
      }
      node_id = node_id - 1;
    }
    var ray_id: i32 = 0;
    while (ray_id < 320) {
      const x: i32 = @rem(((ray_id * 29) + (scene * 47)), 99);
      const y: i32 = @rem((((ray_id * 31) + (scene * 67)) + (@divTrunc(ray_id, 17) * 13)), 512);
      const slope: i32 = @rem(((ray_id * 53) + (scene * 23)), 145) - 72;
      var hits: i32 = 0;
      var hit_ids: i32 = 0;
      pending[@intCast(0)] = 1;
      var depth: i32 = 1;
      while (depth > 0) {
        depth = depth - 1;
        node_id = pending[@intCast(depth)];
        var start_x: i32 = min_x[@intCast(node_id)];
        const stop_x: i32 = max_x[@intCast(node_id)];
        if (x > start_x) {
          start_x = x;
        }
        if (start_x <= stop_x) {
          const at_start: i32 = (64 * y) + (slope * (start_x - x));
          const at_stop: i32 = (64 * y) + (slope * (stop_x - x));
          var bottom: i32 = at_start;
          var top: i32 = at_stop;
          if (at_start > at_stop) {
            bottom = at_stop;
            top = at_start;
          }
          if ((top >= (64 * min_y[@intCast(node_id)]) and bottom <= (64 * max_y[@intCast(node_id)]))) {
            if (node_id >= 256) {
              hits = hits + 1;
              hit_ids = (hit_ids + node_id) - 255;
            } else {
              pending[@intCast(depth)] = (2 * node_id) + 1;
              pending[@intCast((depth + 1))] = 2 * node_id;
              depth = depth + 2;
            }
          }
        }
      }
      digest = mix(digest, hits);
      digest = mix(digest, hit_ids);
      ray_id = ray_id + 1;
    }
    scene = scene + 1;
  }
  return digest;
}
