var input_values: [2048]i32 = @splat(0);
var full_width: [33]i32 = @splat(0);
var packed_bytes: [4096]i32 = @splat(0);
var patches: [2048]i32 = @splat(0);
var patch_signatures: [2048]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Encodes narrow integer data pages with block bit widths and a sparse table of full-width exceptions.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var page: i32 = 0;
  while (page < 32) {
    var pos: i32 = 0;
    while (pos < 2048) {
      var value: i32 = @rem((((pos * 73) + (page * 97)) + (@divTrunc(pos, 31) * 191)), (31 + (29 * @rem((@divTrunc(pos, 128) + page), 13))));
      if (@rem(((pos * 31) + (page * 13)), 97) < 4) {
        value = (value + 5300) + @rem(((pos * 131) + (page * 173)), 32768);
      }
      input_values[@intCast(pos)] = value;
      pos = pos + 1;
    }
    var block_id: i32 = 0;
    var used: i32 = 0;
    var total_width: i32 = 0;
    var write_index: i32 = 0;
    var accumulator: i32 = 0;
    var factor: i32 = 1;
    while (block_id < 32) {
      const index: i32 = block_id * 64;
      var width: i32 = 0;
      var power: i32 = 1;
      var more: i32 = 1;
      while (more > 0) {
        var spikes: i32 = 0;
        var sample: i32 = 0;
        while (sample < 64) {
          if (input_values[@intCast((index + sample))] >= power) {
            spikes = spikes + 1;
          }
          sample = sample + 1;
        }
        if (spikes <= 8) {
          more = 0;
        } else {
          width = width + 1;
          power = power * 2;
        }
      }
      full_width[@intCast(block_id)] = power;
      total_width = total_width + (64 * width);
      var sample: i32 = 0;
      while (sample < 64) {
        const value: i32 = input_values[@intCast((index + sample))];
        accumulator = accumulator + (@rem(value, power) * factor);
        factor = factor * power;
        while (factor >= 256) {
          packed_bytes[@intCast(write_index)] = @rem(accumulator, 256);
          accumulator = @divTrunc(accumulator, 256);
          factor = @divTrunc(factor, 256);
          write_index = write_index + 1;
        }
        if (value >= power) {
          patches[@intCast(used)] = value;
          patch_signatures[@intCast(used)] = index + sample;
          used = used + 1;
        }
        sample = sample + 1;
      }
      block_id = block_id + 1;
    }
    if (factor > 1) {
      packed_bytes[@intCast(write_index)] = accumulator;
    }
    digest = mix(digest, total_width);
    digest = mix(digest, used);
    pos = 0;
    var next_patch: i32 = 0;
    var read_index: i32 = 0;
    accumulator = 0;
    factor = 1;
    while (pos < 2048) {
      const width_index: i32 = @divTrunc(pos, 64);
      const power: i32 = full_width[@intCast(width_index)];
      while (factor < power) {
        accumulator = accumulator + (packed_bytes[@intCast(read_index)] * factor);
        factor = factor * 256;
        read_index = read_index + 1;
      }
      var value: i32 = @rem(accumulator, power);
      accumulator = @divTrunc(accumulator, power);
      factor = @divTrunc(factor, power);
      if (next_patch < used) {
        if (patch_signatures[@intCast(next_patch)] == pos) {
          value = patches[@intCast(next_patch)];
          next_patch = next_patch + 1;
        }
      }
      digest = mix(digest, value);
      pos = pos + 1;
    }
    page = page + 1;
  }
  return digest;
}
