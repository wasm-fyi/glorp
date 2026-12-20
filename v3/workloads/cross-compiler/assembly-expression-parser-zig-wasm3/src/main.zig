var token_stream: [8192]i32 = @splat(0);
var costs: [128]i32 = @splat(0);
var leaves: [128]i32 = @splat(0);
var multiplier: [128]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Parses nested assembly expressions into checked material costs, leaf counts and component depth.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var plant: i32 = 0;
  while (plant < 30) {
    var used: i32 = 0;
    var batch: i32 = 0;
    while (batch < 128) {
      const layers: i32 = 1 + @rem(((batch * 37) + (plant * 13)), 9);
      var level: i32 = 0;
      while (level < layers) {
        const count: i32 = 1 + @rem((((batch * 7) + (level * 17)) + (plant * 13)), 3);
        token_stream[@intCast(used)] = 1000 + count;
        token_stream[@intCast((used + 1))] = 13 + @rem((((batch * 19) + (level * 31)) + (plant * 43)), 113);
        used = used + 2;
        level = level + 1;
      }
      level = layers;
      while (level > 0) {
        level = level - 1;
        token_stream[@intCast(used)] = 21 + @rem((((batch * 17) + (level * 13)) + (plant * 37)), 107);
        token_stream[@intCast((used + 1))] = 0;
        used = used + 2;
      }
      batch = batch + 1;
    }
    var pos: i32 = 0;
    var depth: i32 = 0;
    var most_nested: i32 = 0;
    var total_cost: i32 = 0;
    var total_leaves: i32 = 0;
    while (pos < used) {
      const token: i32 = token_stream[@intCast(pos)];
      if (token >= 1000) {
        costs[@intCast(depth)] = 0;
        leaves[@intCast(depth)] = 0;
        multiplier[@intCast(depth)] = token - 1000;
        depth = depth + 1;
        if (depth > most_nested) {
          most_nested = depth;
        }
      } else if (token == 0) {
        depth = depth - 1;
        const product: i32 = costs[@intCast(depth)] * multiplier[@intCast(depth)];
        const count: i32 = leaves[@intCast(depth)] * multiplier[@intCast(depth)];
        if (depth == 0) {
          total_cost = total_cost + product;
          total_leaves = total_leaves + count;
          digest = mix(digest, product);
          digest = mix(digest, count);
        } else {
          costs[@intCast((depth - 1))] = costs[@intCast((depth - 1))] + product;
          leaves[@intCast((depth - 1))] = leaves[@intCast((depth - 1))] + count;
        }
      } else {
        costs[@intCast((depth - 1))] = costs[@intCast((depth - 1))] + token;
        leaves[@intCast((depth - 1))] = leaves[@intCast((depth - 1))] + 1;
      }
      pos = pos + 1;
    }
    digest = mix(digest, @rem(total_cost, 16777213));
    digest = mix(digest, total_leaves);
    digest = mix(digest, most_nested);
    plant = plant + 1;
  }
  return digest;
}
