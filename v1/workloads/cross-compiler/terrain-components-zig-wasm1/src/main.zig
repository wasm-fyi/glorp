var label: [9600]i32 = @splat(0);
var size: [9600]i32 = @splat(0);
var mins: [9600]i32 = @splat(0);
var maxs: [9600]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Union-find labeling of islands in tiled categorical terrain with per-region bounds.
fn root(x: i32) i32 {
  var node: i32 = x;
  while (label[@intCast(node)] != node) {
    label[@intCast(node)] = label[@intCast(label[@intCast(node)])];
    node = label[@intCast(node)];
  }
  return node;
}
fn merge(first: i32, second: i32) i32 {
  var a: i32 = root(first);
  var b: i32 = root(second);
  if (a != b) {
    if ((size[@intCast(b)] > size[@intCast(a)] or (size[@intCast(b)] == size[@intCast(a)] and b < a))) {
      const temp: i32 = a;
      a = b;
      b = temp;
    }
    label[@intCast(b)] = a;
    size[@intCast(a)] = size[@intCast(a)] + size[@intCast(b)];
    if (mins[@intCast(b)] < mins[@intCast(a)]) {
      mins[@intCast(a)] = mins[@intCast(b)];
    }
    if (maxs[@intCast(b)] > maxs[@intCast(a)]) {
      maxs[@intCast(a)] = maxs[@intCast(b)];
    }
  }
  return 0;
}
fn land(p: i32, season: i32) i32 {
  const x: i32 = @rem(p, 120);
  const y: i32 = @divTrunc(p, 120);
  return @divTrunc(@rem((((@divTrunc(x, 9) * @divTrunc(y, 7)) * 5) + @rem((((x * 79) + (y * 43)) + (season * 37)), 53)), 37), 17);
}
export fn benchmark() i32 {
  var digest: i32 = 17;
  var season: i32 = 0;
  while (season < 30) {
    var p: i32 = 0;
    while (p < 9600) {
      label[@intCast(p)] = p;
      size[@intCast(p)] = 1;
      mins[@intCast(p)] = p;
      maxs[@intCast(p)] = p;
      p = p + 1;
    }
    p = 0;
    while (p < 9600) {
      const h: i32 = land(p, season);
      if (h != 0) {
        if ((@rem(p, 120) != 0 and land((p - 1), season) == h)) {
          _ = merge(p, (p - 1));
        }
        if ((p >= 120 and land((p - 120), season) == h)) {
          _ = merge(p, (p - 120));
        }
      }
      p = p + 1;
    }
    p = 0;
    while (p < 9600) {
      if (land(p, season) != 0) {
        const r: i32 = root(p);
        if (p == mins[@intCast(r)]) {
          digest = mix(digest, p);
          digest = mix(digest, size[@intCast(r)]);
          digest = mix(digest, maxs[@intCast(r)]);
        }
      }
      p = p + 1;
    }
    season = season + 1;
  }
  return digest;
}
