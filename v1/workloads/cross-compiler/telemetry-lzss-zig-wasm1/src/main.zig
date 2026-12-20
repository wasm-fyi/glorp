var input: [4096]i32 = @splat(0);
var output: [4096]i32 = @splat(0);
var tokens: [8192]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Greedy LZSS over a 256-byte window with 4..31 byte overlapping matches.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var batch: i32 = 0;
  while (batch < 10) {
    var i: i32 = 0;
    while (i < 4096) {
      const channel: i32 = @rem(@divTrunc(i, 19), 6);
      input[@intCast(i)] = @rem((((@rem(i, 19) * 59) + (channel * 41)) + batch), 251);
      if (@rem(i, 277) < 11) {
        input[@intCast(i)] = @rem(((i * 199) + (batch * 143)), 251);
      }
      i = i + 1;
    }
    i = 0;
    var used: i32 = 0;
    while (i < 4096) {
      var best: i32 = 3;
      var offset: i32 = 0;
      var distance: i32 = 1;
      while ((distance <= 256 and distance <= i)) {
        if (input[@intCast((i - distance))] == input[@intCast(i)]) {
          var length: i32 = 1;
          while ((length < 31 and (i + length) < 4096 and input[@intCast(((i + length) - distance))] == input[@intCast((i + length))])) {
            length = length + 1;
          }
          if (length > best) {
            best = length;
            offset = distance;
          }
        }
        distance = distance + 1;
      }
      if (offset == 0) {
        tokens[@intCast(used)] = input[@intCast(i)];
        used = used + 1;
        i = i + 1;
      } else {
        tokens[@intCast(used)] = 256 + best;
        tokens[@intCast((used + 1))] = offset;
        used = used + 2;
        i = i + best;
      }
    }
    var pos: i32 = 0;
    i = 0;
    while (i < used) {
      const token: i32 = tokens[@intCast(i)];
      digest = mix(digest, token);
      i = i + 1;
      if (token < 256) {
        output[@intCast(pos)] = token;
        pos = pos + 1;
      } else {
        const distance: i32 = tokens[@intCast(i)];
        digest = mix(digest, distance);
        i = i + 1;
        var left: i32 = token - 256;
        while (left > 0) {
          output[@intCast(pos)] = output[@intCast((pos - distance))];
          pos = pos + 1;
          left = left - 1;
        }
      }
    }
    if (pos != 4096) {
      return (-1);
    }
    i = 0;
    while (i < pos) {
      if (output[@intCast(i)] != input[@intCast(i)]) {
        return (-1);
      }
      digest = mix(digest, output[@intCast(i)]);
      i = i + 1;
    }
    batch = batch + 1;
  }
  return digest;
}
