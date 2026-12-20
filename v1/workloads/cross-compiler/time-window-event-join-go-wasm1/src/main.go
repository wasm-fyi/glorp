package main

var timestamps [3072]int32
var codes [3072]int32
var amounts [3072]int32
var active [96]int32
var total_value [96]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Joins observations across timestamp streams with a sliding keyed window and independent value sums.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var scenario int32 = 0
  for (scenario < 35) {
    var key int32 = 0
    for (key < 96) {
      active[key] = 0
      total_value[key] = 0
      key = key + 1
    }
    var sensor_time int32 = 0
    var item int32 = 0
    for (item < 3072) {
      sensor_time = sensor_time + (item * 17 + scenario * 23 + (item / 19) * 31) % 9
      timestamps[item] = sensor_time
      codes[item] = (item * 119 + scenario * 61 + (item / 13) * 31) % 96
      amounts[item] = 2 + (item * 97 + scenario * 23) % 193
      item = item + 1
    }
    var lower int32 = 0
    var upper int32 = 0
    var query_time int32 = 0
    var query_id int32 = 0
    for (query_id < 2048) {
      query_time = query_time + (query_id * 29 + scenario * 47 + (query_id / 17) * 13) % 13
      var until int32 = query_time + 15
      var after int32 = query_time - 35
      var adding int32 = 1
      for (upper < 3072 && adding > 0) {
        if (timestamps[upper] <= until) {
          key = codes[upper]
          active[key] = active[key] + 1
          total_value[key] = total_value[key] + amounts[upper]
          upper = upper + 1
        } else {
          adding = 0
        }
      }
      var removing int32 = 1
      for (lower < upper && removing > 0) {
        if (timestamps[lower] < after) {
          key = codes[lower]
          active[key] = active[key] - 1
          total_value[key] = total_value[key] - amounts[lower]
          lower = lower + 1
        } else {
          removing = 0
        }
      }
      key = (query_id * 71 + (query_id / 9) * 41 + scenario * 131) % 96
      digest = mix(digest, active[key])
      digest = mix(digest, total_value[key])
      query_id = query_id + 1
    }
    scenario = scenario + 1
  }
  return digest
}

func main() {}
