module main

__global (
    feature_id []int
    thresholds []int
    missing_direction []int
    leaf_class []int
    sensors []int
    scores []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation.
@[export: 'benchmark']
fn benchmark() int {
    if feature_id.len == 0 {
        feature_id = []int{len: 744, init: 0}
    }
    if thresholds.len == 0 {
        thresholds = []int{len: 744, init: 0}
    }
    if missing_direction.len == 0 {
        missing_direction = []int{len: 744, init: 0}
    }
    if leaf_class.len == 0 {
        leaf_class = []int{len: 768, init: 0}
    }
    if sensors.len == 0 {
        sensors = []int{len: 16, init: 0}
    }
    if scores.len == 0 {
        scores = []int{len: 8, init: 0}
    }
  mut digest := 17
  mut scenario := 0
  for scenario < 22 {
    mut tree := 0
    for tree < 24 {
      mut node_id := 0
      for node_id < 31 {
        mut index := tree * 31 + node_id
        feature_id[index] = (tree * 19 + node_id * 31 + scenario * 13) % 16
        thresholds[index] = 80 + (index * 97 + scenario * 83 + (index / 17) * 31) % 364
        missing_direction[index] = (tree * 71 + node_id * 59 + scenario * 43) % 2
        node_id = node_id + 1
      }
      mut leaf := 0
      for leaf < 32 {
        mut index := tree * 32 + leaf
        leaf_class[index] = (index * 13 + (index / 19) * 17 + scenario * 19) % 8
        leaf = leaf + 1
      }
      tree = tree + 1
    }
    mut observation := 0
    for observation < 1024 {
      mut field := 0
      for field < 16 {
        sensors[field] = (observation * (13 + field * 17) + scenario * 31 + (observation / 23) * 19) % 512
        if (observation * 31 + field * 37 + scenario * 23) % 43 < 8 {
          sensors[field] = -1
        }
        field = field + 1
      }
      mut class_id := 0
      for class_id < 8 {
        scores[class_id] = 0
        class_id = class_id + 1
      }
      tree = 0
      for tree < 24 {
        mut node_id := 0
        for node_id < 31 {
          mut index := tree * 31 + node_id
          field = feature_id[index]
          mut value := sensors[field]
          mut direction := missing_direction[index]
          if value >= 0 {
            direction = 0
            if value > thresholds[index] {
              direction = 1
            }
          }
          node_id = 2 * node_id + direction + 1
        }
        class_id = leaf_class[tree * 32 + node_id - 31]
        scores[class_id] = scores[class_id] + 1 + tree % 4
        tree = tree + 1
      }
      mut predicted := 0
      class_id = 1
      for class_id < 8 {
        if scores[class_id] > scores[predicted] {
          predicted = class_id
        }
        class_id = class_id + 1
      }
      digest = mix(digest, predicted * 128 + scores[predicted])
      observation = observation + 1
    }
    scenario = scenario + 1
  }
  return digest
}
