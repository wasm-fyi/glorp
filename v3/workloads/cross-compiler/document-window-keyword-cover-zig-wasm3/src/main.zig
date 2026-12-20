var terms: [2048]i32 = @splat(0);
var required: [64]i32 = @splat(0);
var seen: [64]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var volume: i32 = 0;
  while (volume < 26) {
    var pos: i32 = 0;
    while (pos < 2048) {
      terms[@intCast(pos)] = @rem(((((pos * 23) + (@divTrunc(pos, 11) * 73)) + (volume * 19)) + (@divTrunc(pos, 91) * volume)), 64);
      pos = pos + 1;
    }
    var request: i32 = 0;
    while (request < 80) {
      var term: i32 = 0;
      while (term < 64) {
        required[@intCast(term)] = 0;
        seen[@intCast(term)] = 0;
        term = term + 1;
      }
      var remaining: i32 = 5 + @rem(request, 11);
      const size: i32 = remaining;
      var keyword: i32 = 0;
      while (keyword < size) {
        term = @rem(((((request * 137) + (keyword * 71)) + (@divTrunc(keyword, 3) * 31)) + (volume * 97)), 64);
        required[@intCast(term)] = required[@intCast(term)] + 1;
        keyword = keyword + 1;
      }
      var left: i32 = 0;
      var right: i32 = 0;
      var best: i32 = 2049;
      var earliest: i32 = 2048;
      while (right < 2048) {
        term = terms[@intCast(right)];
        if (seen[@intCast(term)] < required[@intCast(term)]) {
          remaining = remaining - 1;
        }
        seen[@intCast(term)] = seen[@intCast(term)] + 1;
        while (remaining == 0) {
          const length: i32 = (right - left) + 1;
          if (length < best) {
            best = length;
            earliest = left;
          }
          term = terms[@intCast(left)];
          seen[@intCast(term)] = seen[@intCast(term)] - 1;
          if (seen[@intCast(term)] < required[@intCast(term)]) {
            remaining = remaining + 1;
          }
          left = left + 1;
        }
        right = right + 1;
      }
      digest = mix(digest, earliest);
      digest = mix(digest, best);
      request = request + 1;
    }
    volume = volume + 1;
  }
  return digest;
}
