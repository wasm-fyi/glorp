var feature_id: [744]i32 = @splat(0);
var thresholds: [744]i32 = @splat(0);
var missing_direction: [744]i32 = @splat(0);
var leaf_class: [768]i32 = @splat(0);
var sensors: [16]i32 = @splat(0);
var scores: [8]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var scenario: i32 = 0;
  while (scenario < 22) {
    var tree: i32 = 0;
    while (tree < 24) {
      var node_id: i32 = 0;
      while (node_id < 31) {
        const index: i32 = (tree * 31) + node_id;
        feature_id[@intCast(index)] = @rem((((tree * 19) + (node_id * 31)) + (scenario * 13)), 16);
        thresholds[@intCast(index)] = 80 + @rem((((index * 97) + (scenario * 83)) + (@divTrunc(index, 17) * 31)), 364);
        missing_direction[@intCast(index)] = @rem((((tree * 71) + (node_id * 59)) + (scenario * 43)), 2);
        node_id = node_id + 1;
      }
      var leaf: i32 = 0;
      while (leaf < 32) {
        const index: i32 = (tree * 32) + leaf;
        leaf_class[@intCast(index)] = @rem((((index * 13) + (@divTrunc(index, 19) * 17)) + (scenario * 19)), 8);
        leaf = leaf + 1;
      }
      tree = tree + 1;
    }
    var observation: i32 = 0;
    while (observation < 1024) {
      var field: i32 = 0;
      while (field < 16) {
        sensors[@intCast(field)] = @rem((((observation * (13 + (field * 17))) + (scenario * 31)) + (@divTrunc(observation, 23) * 19)), 512);
        if (@rem((((observation * 31) + (field * 37)) + (scenario * 23)), 43) < 8) {
          sensors[@intCast(field)] = (-1);
        }
        field = field + 1;
      }
      var class_id: i32 = 0;
      while (class_id < 8) {
        scores[@intCast(class_id)] = 0;
        class_id = class_id + 1;
      }
      tree = 0;
      while (tree < 24) {
        var node_id: i32 = 0;
        while (node_id < 31) {
          const index: i32 = (tree * 31) + node_id;
          field = feature_id[@intCast(index)];
          const value: i32 = sensors[@intCast(field)];
          var direction: i32 = missing_direction[@intCast(index)];
          if (value >= 0) {
            direction = 0;
            if (value > thresholds[@intCast(index)]) {
              direction = 1;
            }
          }
          node_id = ((2 * node_id) + direction) + 1;
        }
        class_id = leaf_class[@intCast((((tree * 32) + node_id) - 31))];
        scores[@intCast(class_id)] = (scores[@intCast(class_id)] + 1) + @rem(tree, 4);
        tree = tree + 1;
      }
      var predicted: i32 = 0;
      class_id = 1;
      while (class_id < 8) {
        if (scores[@intCast(class_id)] > scores[@intCast(predicted)]) {
          predicted = class_id;
        }
        class_id = class_id + 1;
      }
      digest = mix(digest, ((predicted * 128) + scores[@intCast(predicted)]));
      observation = observation + 1;
    }
    scenario = scenario + 1;
  }
  return digest;
}
