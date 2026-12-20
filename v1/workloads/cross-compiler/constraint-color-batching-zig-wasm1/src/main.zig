var incident: [1536]i32 = @splat(0);
var incidence_next: [3072]i32 = @splat(0);
var incidence_item: [3072]i32 = @splat(0);
var forbidden: [128]i32 = @splat(0);
var batch_color: [1536]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var scene: i32 = 0;
  while (scene < 32) {
    var node_id: i32 = 0;
    while (node_id < 1536) {
      incident[@intCast(node_id)] = 0;
      node_id = node_id + 1;
    }
    var color: i32 = 0;
    while (color < 128) {
      forbidden[@intCast(color)] = 0;
      color = color + 1;
    }
    var edge: i32 = 0;
    while (edge < 1536) {
      const first: i32 = @rem((((edge * 71) + (@divTrunc(edge, 11) * 47)) + (scene * 29)), 1536);
      const second: i32 = @rem(((first + 1) + @rem(((edge * 31) + (scene * 17)), 53)), 1536);
      var side_id: i32 = 0;
      while (side_id < 2) {
        node_id = first;
        if (side_id == 1) {
          node_id = second;
        }
        var item: i32 = incident[@intCast(node_id)];
        while (item > 0) {
          const prev: i32 = incidence_item[@intCast((item - 1))];
          color = batch_color[@intCast(prev)];
          forbidden[@intCast(color)] = edge + 1;
          item = incidence_next[@intCast((item - 1))];
        }
        side_id = side_id + 1;
      }
      color = 0;
      while (forbidden[@intCast(color)] == (edge + 1)) {
        color = color + 1;
      }
      batch_color[@intCast(edge)] = color;
      const base: i32 = 2 * edge;
      incidence_item[@intCast(base)] = edge;
      incidence_item[@intCast((base + 1))] = edge;
      incidence_next[@intCast(base)] = incident[@intCast(first)];
      incidence_next[@intCast((base + 1))] = incident[@intCast(second)];
      incident[@intCast(first)] = base + 1;
      incident[@intCast(second)] = base + 2;
      digest = mix(digest, color);
      edge = edge + 1;
    }
    scene = scene + 1;
  }
  return digest;
}
