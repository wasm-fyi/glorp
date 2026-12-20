package main

var accepted [64]int32
var waits [64]int32
var active_staff [64]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
//go:wasmexport benchmark
func benchmark() int32 {
  var digest int32 = 17
  var cycle int32 = 0
  for (cycle < 33) {
    var depot int32 = 0
    for (depot < 64) {
      accepted[depot] = 0
      waits[depot] = 0
      active_staff[depot] = 0
      depot = depot + 1
    }
    var minute int32 = 0
    for (minute < 360) {
      depot = 0
      for (depot < 64) {
        var inbound int32 = (31 * depot + 29 * minute + (minute / 17) * cycle) % 91
        var waiting int32 = waits[depot] + inbound
        if (waiting > 81 && active_staff[depot] < 6) {
          active_staff[depot] = active_staff[depot] + 1
        } else if (waiting < 29 && active_staff[depot] > 0) {
          active_staff[depot] = active_staff[depot] - 1
        }
        var shipped int32 = 14 + active_staff[depot] * 6 + depot % 11
        if (shipped > waiting) {
          shipped = waiting
        }
        waits[depot] = waiting - shipped
        if (waits[depot] > 137) {
          waits[depot] = 137
        }
        accepted[depot] = accepted[depot] + shipped
        depot = depot + 1
      }
      minute = minute + 1
    }
    depot = 0
    for (depot < 64) {
      digest = mix(digest, accepted[depot] + 91 * waits[depot] + active_staff[depot])
      depot = depot + 1
    }
    cycle = cycle + 1
  }
  return digest
}

func main() {}
