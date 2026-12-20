package main

var required [512]int32
var stock [512]int32
var ordered [512]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Expands dependent purchase demand through a multi-tier bill of materials with lot rounding and stock offsets.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var forecast int32 = 0
  for (forecast < 40) {
    var item int32 = 0
    for (item < 512) {
      required[item] = 0
      if (item > 463) {
        required[item] = 20 + (item * 71 + forecast * 31) % 127
      }
      stock[item] = (item * 31 + (item / 19) * 17 + forecast * 43) % 93
      ordered[item] = 0
      item = item + 1
    }
    item = 512
    for (item > 0) {
      item = item - 1
      var missing int32 = required[item] - stock[item]
      if (missing > 0) {
        var lot int32 = 3 + (item * 13 + forecast * 11) % 41
        var amount int32 = ((missing + lot - 1) / lot) * lot
        ordered[item] = amount % 1000003
        if (item > 0) {
          var requirement int32 = 0
          var count int32 = 1 + (item * 97 + forecast * 31) % 5
          for (requirement < count) {
            var component_id int32 = (item * (17 + requirement * 31) + forecast * 19 + (item / 11) * 7) % item
            var units int32 = 1 + (item * 31 + requirement * 7 + forecast) % 5
            var projected int32 = required[component_id] + amount * units
            if (projected > 8000000) {
              projected = 8000000
            }
            required[component_id] = projected
            requirement = requirement + 1
          }
        }
      }
    }
    item = 0
    for (item < 512) {
      digest = mix(digest, ordered[item])
      item = item + 1
    }
    forecast = forecast + 1
  }
  return digest
}

func main() {}
