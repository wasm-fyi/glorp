package main

var mass [90]int32
var overflow [90]int32
var transferred [90]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Reconciles pallet mass against bay axle limits and moves overflow stock through a neighboring consolidation lane.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var run_id int32 = 0
  for (run_id < 36) {
    clear(mass[:])
    clear(overflow[:])
    clear(transferred[:])
    var bay int32 = 0
    var load_id int32 = 0
    for (load_id < 3810) {
      bay = (13 * load_id + 19 * (load_id / 7) + 23 * run_id) % 90
      var pieces int32 = 24 + (5 * load_id + 11 * run_id) % 263
      var left int32 = pieces
      var routes int32 = 0
      for (left > 0 && routes < 4) {
        var headroom int32 = 1078 + (61 * bay + 19 * run_id) % 642 - mass[bay]
        var moved int32 = left
        if (headroom < moved) {
          moved = headroom
        }
        mass[bay] = mass[bay] + moved
        transferred[bay] = transferred[bay] + routes * moved
        left = left - moved
        bay = (bay + 11) % 90
        routes = routes + 1
      }
      overflow[bay] = overflow[bay] + left
      if (load_id % 7 == 6) {
        var served_bay int32 = (37 * load_id + run_id) % 90
        mass[served_bay] = mass[served_bay] / 4
      }
      load_id = load_id + 1
    }
    bay = 0
    for (bay < 90) {
      digest = mix(digest, mass[bay] + 5 * overflow[bay] + transferred[bay])
      bay = bay + 1
    }
    run_id = run_id + 1
  }
  return digest
}

func main() {}
