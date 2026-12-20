var dist: [768]i32 = @splat(0);
var todo: [768]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Dijkstra routing over a directed cost grid with intermittent blocked roads.
fn relax(here: i32, there: i32, weight: i32) i32 {
  if ((todo[@intCast(there)] == 0 and (dist[@intCast(here)] + weight) < dist[@intCast(there)])) {
    dist[@intCast(there)] = dist[@intCast(here)] + weight;
  }
  return 0;
}
export fn benchmark() i32 {
  var digest: i32 = 17;
  var source: i32 = 0;
  while (source < 8) {
    var i: i32 = 0;
    while (i < 768) {
      dist[@intCast(i)] = 100000;
      todo[@intCast(i)] = 0;
      i = i + 1;
    }
    dist[@intCast((source * 91))] = 0;
    var work: i32 = 0;
    while (work < 768) {
      var here: i32 = (-1);
      var best: i32 = 100000;
      i = 0;
      while (i < 768) {
        if ((todo[@intCast(i)] == 0 and dist[@intCast(i)] < best)) {
          here = i;
          best = dist[@intCast(i)];
        }
        i = i + 1;
      }
      if (here < 0) {
        break;
      }
      todo[@intCast(here)] = 1;
      const cost: i32 = @rem(((here * 97) + (source * 11)), 31);
      if ((@rem(here, 32) != 0 and cost != 5)) {
        _ = relax(here, (here - 1), (cost + 1));
      }
      if ((@rem(here, 32) != 31 and cost != 7)) {
        _ = relax(here, (here + 1), (cost + 3));
      }
      if ((here >= 32 and cost != 11)) {
        _ = relax(here, (here - 32), (@rem((cost * 3), 19) + 2));
      }
      if ((here < 736 and cost != 13)) {
        _ = relax(here, (here + 32), (@rem((cost * 7), 23) + 1));
      }
      work = work + 1;
    }
    i = 0;
    while (i < 768) {
      digest = mix(digest, dist[@intCast(i)]);
      i = i + 1;
    }
    source = source + 1;
  }
  return digest;
}
