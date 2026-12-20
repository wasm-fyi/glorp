var head_weight: [257]i32 = @splat(0);
var next_edge: [3073]i32 = @splat(0);
var from_node: [3073]i32 = @splat(0);
var to_node: [3073]i32 = @splat(0);
var leader: [512]i32 = @splat(0);
var size_group: [512]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var district: i32 = 0;
  while (district < 24) {
    var weight: i32 = 0;
    while (weight < 257) {
      head_weight[@intCast(weight)] = 0;
      weight = weight + 1;
    }
    var node_id: i32 = 0;
    while (node_id < 512) {
      leader[@intCast(node_id)] = node_id;
      size_group[@intCast(node_id)] = 1;
      node_id = node_id + 1;
    }
    var edge: i32 = 1;
    while (edge <= 3072) {
      var from_id: i32 = @rem((((edge * 31) + (@divTrunc(edge, 19) * 71)) + (district * 43)), 512);
      var to_id: i32 = @rem(((from_id + 1) + @rem(((edge * 173) + (district * 13)), 511)), 512);
      weight = 1 + @rem((((edge * 97) + (@divTrunc(edge, 37) * 29)) + (district * 137)), 256);
      if (edge <= 512) {
        from_id = edge - 1;
        to_id = @rem(edge, 512);
      }
      from_node[@intCast(edge)] = from_id;
      to_node[@intCast(edge)] = to_id;
      next_edge[@intCast(edge)] = head_weight[@intCast(weight)];
      head_weight[@intCast(weight)] = edge;
      edge = edge + 1;
    }
    var connected: i32 = 0;
    var total: i32 = 0;
    weight = 1;
    while ((weight < 257 and connected < 511)) {
      edge = head_weight[@intCast(weight)];
      while ((edge > 0 and connected < 511)) {
        var a: i32 = from_node[@intCast(edge)];
        var b: i32 = to_node[@intCast(edge)];
        while (leader[@intCast(a)] != a) {
          const prior: i32 = leader[@intCast(a)];
          leader[@intCast(a)] = leader[@intCast(prior)];
          a = leader[@intCast(a)];
        }
        while (leader[@intCast(b)] != b) {
          const prior: i32 = leader[@intCast(b)];
          leader[@intCast(b)] = leader[@intCast(prior)];
          b = leader[@intCast(b)];
        }
        if (a != b) {
          if (size_group[@intCast(a)] < size_group[@intCast(b)]) {
            const swap: i32 = a;
            a = b;
            b = swap;
          }
          leader[@intCast(b)] = a;
          size_group[@intCast(a)] = size_group[@intCast(a)] + size_group[@intCast(b)];
          connected = connected + 1;
          total = total + weight;
        }
        edge = next_edge[@intCast(edge)];
      }
      weight = weight + 1;
    }
    digest = mix(digest, total);
    digest = mix(digest, connected);
    district = district + 1;
  }
  return digest;
}
