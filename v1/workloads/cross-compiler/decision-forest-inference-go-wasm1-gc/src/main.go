package main

var feature_id [744]int32
var thresholds [744]int32
var missing_direction [744]int32
var leaf_class [768]int32
var sensors [16]int32
var scores [8]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Executes a fixed-point decision forest over equipment readings with missing-value routing and class aggregation.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var scenario int32 = 0
  for (scenario < 22) {
    var tree int32 = 0
    for (tree < 24) {
      var node_id int32 = 0
      for (node_id < 31) {
        var index int32 = tree * 31 + node_id
        feature_id[index] = (tree * 19 + node_id * 31 + scenario * 13) % 16
        thresholds[index] = 80 + (index * 97 + scenario * 83 + (index / 17) * 31) % 364
        missing_direction[index] = (tree * 71 + node_id * 59 + scenario * 43) % 2
        node_id = node_id + 1
      }
      var leaf int32 = 0
      for (leaf < 32) {
        var index int32 = tree * 32 + leaf
        leaf_class[index] = (index * 13 + (index / 19) * 17 + scenario * 19) % 8
        leaf = leaf + 1
      }
      tree = tree + 1
    }
    var observation int32 = 0
    for (observation < 1024) {
      var field int32 = 0
      for (field < 16) {
        sensors[field] = (observation * (13 + field * 17) + scenario * 31 + (observation / 23) * 19) % 512
        if ((observation * 31 + field * 37 + scenario * 23) % 43 < 8) {
          sensors[field] = -1
        }
        field = field + 1
      }
      var class_id int32 = 0
      for (class_id < 8) {
        scores[class_id] = 0
        class_id = class_id + 1
      }
      tree = 0
      for (tree < 24) {
        var node_id int32 = 0
        for (node_id < 31) {
          var index int32 = tree * 31 + node_id
          field = feature_id[index]
          var value int32 = sensors[field]
          var direction int32 = missing_direction[index]
          if (value >= 0) {
            direction = 0
            if (value > thresholds[index]) {
              direction = 1
            }
          }
          node_id = 2 * node_id + direction + 1
        }
        class_id = leaf_class[tree * 32 + node_id - 31]
        scores[class_id] = scores[class_id] + 1 + tree % 4
        tree = tree + 1
      }
      var predicted int32 = 0
      class_id = 1
      for (class_id < 8) {
        if (scores[class_id] > scores[predicted]) {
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

func main() {}
