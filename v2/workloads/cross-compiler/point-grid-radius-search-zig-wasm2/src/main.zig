var buckets: [256]i32 = @splat(0);
var next_point: [2049]i32 = @splat(0);
var point_x: [2049]i32 = @splat(0);
var point_y: [2049]i32 = @splat(0);

noinline fn resetWorkingSet() void {
    @memset(&buckets, 0);
}

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Uses a bucketed planar index to answer density and nearest-distance queries for survey point clouds.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var survey: i32 = 0;
  while (survey < 28) {
    resetWorkingSet();
    var slot: i32 = 256;
    var entity_id: i32 = 1;
    while (entity_id <= 2048) {
      const x: i32 = @rem((((entity_id * 109) + ((@divTrunc(entity_id, 37) * survey) * 43)) + (survey * 71)), 1024);
      const y: i32 = @rem((((entity_id * 157) + (@divTrunc(entity_id, 19) * 31)) + (survey * 37)), 1024);
      slot = (@divTrunc(y, 64) * 16) + @divTrunc(x, 64);
      point_x[@intCast(entity_id)] = x;
      point_y[@intCast(entity_id)] = y;
      next_point[@intCast(entity_id)] = buckets[@intCast(slot)];
      buckets[@intCast(slot)] = entity_id;
      entity_id = entity_id + 1;
    }
    var request: i32 = 0;
    while (request < 160) {
      const x: i32 = @rem((((request * 71) + ((@divTrunc(request, 11) * survey) * 37)) + (survey * 17)), 1024);
      const y: i32 = @rem((((request * 193) + (@divTrunc(request, 17) * 47)) + (survey * 53)), 1024);
      const radius: i32 = 14 + @rem(((request * 13) + (survey * 17)), 119);
      const cutoff: i32 = radius * radius;
      var closest: i32 = cutoff + 1;
      var count: i32 = 0;
      var low_y: i32 = 0;
      var high_y: i32 = 15;
      var low_x: i32 = 0;
      var high_x: i32 = 15;
      if (x >= radius) {
        low_x = @divTrunc((x - radius), 64);
      }
      if (y >= radius) {
        low_y = @divTrunc((y - radius), 64);
      }
      if ((x + radius) < 1024) {
        high_x = @divTrunc((x + radius), 64);
      }
      if ((y + radius) < 1024) {
        high_y = @divTrunc((y + radius), 64);
      }
      var box_y: i32 = low_y;
      while (box_y <= high_y) {
        var box_x: i32 = low_x;
        while (box_x <= high_x) {
          entity_id = buckets[@intCast(((16 * box_y) + box_x))];
          while (entity_id > 0) {
            const dx: i32 = x - point_x[@intCast(entity_id)];
            const dy: i32 = y - point_y[@intCast(entity_id)];
            const distance: i32 = (dx * dx) + (dy * dy);
            if (distance <= cutoff) {
              count = count + 1;
              if (distance < closest) {
                closest = distance;
              }
            }
            entity_id = next_point[@intCast(entity_id)];
          }
          box_x = box_x + 1;
        }
        box_y = box_y + 1;
      }
      digest = mix(digest, count);
      digest = mix(digest, closest);
      request = request + 1;
    }
    survey = survey + 1;
  }
  return digest;
}
