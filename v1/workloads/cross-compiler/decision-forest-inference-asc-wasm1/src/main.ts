// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation.
const feature_id = new StaticArray<i32>(744);
const thresholds = new StaticArray<i32>(744);
const missing_direction = new StaticArray<i32>(744);
const leaf_class = new StaticArray<i32>(768);
const sensors = new StaticArray<i32>(16);
const scores = new StaticArray<i32>(8);
export function benchmark(): i32 {
  let digest = 17;
  let scenario = 0;
  while (scenario < 22) {
    let tree = 0;
    while (tree < 24) {
      let node_id = 0;
      while (node_id < 31) {
        let index = tree * 31 + node_id;
        feature_id[index] = (tree * 19 + node_id * 31 + scenario * 13) % 16;
        thresholds[index] = 80 + (index * 97 + scenario * 83 + (index / 17) * 31) % 364;
        missing_direction[index] = (tree * 71 + node_id * 59 + scenario * 43) % 2;
        node_id = node_id + 1;
      }
      let leaf = 0;
      while (leaf < 32) {
        let index = tree * 32 + leaf;
        leaf_class[index] = (index * 13 + (index / 19) * 17 + scenario * 19) % 8;
        leaf = leaf + 1;
      }
      tree = tree + 1;
    }
    let observation = 0;
    while (observation < 1024) {
      let field = 0;
      while (field < 16) {
        sensors[field] = (observation * (13 + field * 17) + scenario * 31 + (observation / 23) * 19) % 512;
        if ((observation * 31 + field * 37 + scenario * 23) % 43 < 8) {
          sensors[field] = -1;
        }
        field = field + 1;
      }
      let class_id = 0;
      while (class_id < 8) {
        scores[class_id] = 0;
        class_id = class_id + 1;
      }
      tree = 0;
      while (tree < 24) {
        let node_id = 0;
        while (node_id < 31) {
          let index = tree * 31 + node_id;
          field = feature_id[index];
          let value = sensors[field];
          let direction = missing_direction[index];
          if (value >= 0) {
            direction = 0;
            if (value > thresholds[index]) {
              direction = 1;
            }
          }
          node_id = 2 * node_id + direction + 1;
        }
        class_id = leaf_class[tree * 32 + node_id - 31];
        scores[class_id] = scores[class_id] + 1 + tree % 4;
        tree = tree + 1;
      }
      let predicted = 0;
      class_id = 1;
      while (class_id < 8) {
        if (scores[class_id] > scores[predicted]) {
          predicted = class_id;
        }
        class_id = class_id + 1;
      }
      digest = mix(digest, predicted * 128 + scores[predicted]);
      observation = observation + 1;
    }
    scenario = scenario + 1;
  }
  return digest;
}
