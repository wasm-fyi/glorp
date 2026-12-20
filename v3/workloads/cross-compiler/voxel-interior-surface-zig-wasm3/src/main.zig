var voxels: [13824]i32 = @splat(0);
var accessible: [13824]i32 = @splat(0);
var queue: [13824]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var part: i32 = 0;
  while (part < 24) {
    var cell: i32 = 0;
    while (cell < 13824) {
      const x: i32 = @rem(cell, 24);
      const y: i32 = @rem(@divTrunc(cell, 24), 24);
      const z: i32 = @divTrunc(cell, 576);
      const ax: i32 = x - 11;
      const ay: i32 = y - 11;
      const az: i32 = z - 11;
      const radius: i32 = ((ax * ax) + (ay * ay)) + (az * az);
      var shell: i32 = 0;
      if ((radius >= (31 + @rem(part, 11)) and radius < (88 + @rem(part, 21)))) {
        shell = 1;
      }
      if ((@rem(((((x * 31) + (y * 19)) + (z * 37)) + (part * 13)), 97) < 5 and radius < 133)) {
        shell = 1;
      }
      if ((@rem((x + part), 7) == 0 and @rem((y + (2 * part)), 5) == 0)) {
        shell = 0;
      }
      voxels[@intCast(cell)] = shell;
      accessible[@intCast(cell)] = 0;
      cell = cell + 1;
    }
    var read_index: i32 = 0;
    var write_index: i32 = 1;
    accessible[@intCast(0)] = 1;
    queue[@intCast(0)] = 0;
    var sides: i32 = 0;
    while (read_index < write_index) {
      cell = queue[@intCast(read_index)];
      const x: i32 = @rem(cell, 24);
      const y: i32 = @rem(@divTrunc(cell, 24), 24);
      const z: i32 = @divTrunc(cell, 576);
      var direction: i32 = 0;
      while (direction < 6) {
        var neighbor: i32 = cell;
        if ((direction == 0 and x > 0)) {
          neighbor = cell - 1;
        } else if ((direction == 1 and x < 23)) {
          neighbor = cell + 1;
        } else if ((direction == 2 and y > 0)) {
          neighbor = cell - 24;
        } else if ((direction == 3 and y < 23)) {
          neighbor = cell + 24;
        } else if ((direction == 4 and z > 0)) {
          neighbor = cell - 576;
        } else if ((direction == 5 and z < 23)) {
          neighbor = cell + 576;
        }
        if (voxels[@intCast(neighbor)] == 1) {
          sides = sides + 1;
        } else if (accessible[@intCast(neighbor)] == 0) {
          accessible[@intCast(neighbor)] = 1;
          queue[@intCast(write_index)] = neighbor;
          write_index = write_index + 1;
        }
        direction = direction + 1;
      }
      read_index = read_index + 1;
    }
    var enclosed: i32 = 0;
    cell = 0;
    while (cell < 13824) {
      if ((voxels[@intCast(cell)] == 0 and accessible[@intCast(cell)] == 0)) {
        enclosed = enclosed + 1;
      }
      cell = cell + 1;
    }
    digest = mix(digest, sides);
    digest = mix(digest, write_index);
    digest = mix(digest, enclosed);
    part = part + 1;
  }
  return digest;
}
