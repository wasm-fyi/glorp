var start: [384]i32 = @splat(0);
var finish: [384]i32 = @splat(0);
var reward: [384]i32 = @splat(0);
var prev: [384]i32 = @splat(0);
var optimum: [385]i32 = @splat(0);
var take: [384]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var calendar: i32 = 0;
  while (calendar < 60) {
    var i: i32 = 0;
    while (i < 384) {
      const s: i32 = @rem((((i * 941) + (@divTrunc(i, 17) * 53)) + (calendar * 829)), 4096);
      const e: i32 = (s + @rem(((i * i) + (calendar * 23)), 127)) + 1;
      const w: i32 = @rem(((i * 127) + (calendar * @rem(i, 19))), 281) + 1;
      var j: i32 = i;
      while ((j > 0 and finish[@intCast((j - 1))] > e)) {
        finish[@intCast(j)] = finish[@intCast((j - 1))];
        reward[@intCast(j)] = reward[@intCast((j - 1))];
        start[@intCast(j)] = start[@intCast((j - 1))];
        j = j - 1;
      }
      finish[@intCast(j)] = e;
      reward[@intCast(j)] = w;
      start[@intCast(j)] = s;
      i = i + 1;
    }
    optimum[@intCast(0)] = 0;
    i = 0;
    while (i < 384) {
      var lo: i32 = 0;
      var hi: i32 = i;
      while (lo < hi) {
        const mid: i32 = @divTrunc((lo + hi), 2);
        if (finish[@intCast(mid)] <= start[@intCast(i)]) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      prev[@intCast(i)] = lo;
      const gain: i32 = reward[@intCast(i)] + optimum[@intCast(lo)];
      take[@intCast(i)] = 0;
      optimum[@intCast((i + 1))] = optimum[@intCast(i)];
      if (gain > optimum[@intCast(i)]) {
        take[@intCast(i)] = 1;
        optimum[@intCast((i + 1))] = gain;
      }
      i = i + 1;
    }
    i = 384;
    digest = mix(digest, optimum[@intCast(i)]);
    while (i > 0) {
      const j: i32 = i - 1;
      if (take[@intCast(j)] != 0) {
        digest = mix(digest, start[@intCast(j)]);
        digest = mix(digest, finish[@intCast(j)]);
        i = prev[@intCast(j)];
      } else {
        i = j;
      }
    }
    calendar = calendar + 1;
  }
  return digest;
}
