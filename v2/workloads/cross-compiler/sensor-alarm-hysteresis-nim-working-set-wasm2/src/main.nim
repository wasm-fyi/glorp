proc glorpBulkFill(dst: pointer, value: cint, length: csize_t) {.importc: "glorp_bulk_fill".}
proc glorpBulkCopy(dst, source: pointer, length: csize_t) {.importc: "glorp_bulk_copy".}
{.push checks: off.}

var calibration: array[64, int32]
var filtered: array[64, int32]
var state_at: array[64, int32]
var persistence: array[64, int32]
var faults: array[64, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Classifies sampled equipment alarms with filtered readings, asymmetric thresholds and persistence timers.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var installation: int32 = 0
  while (installation < 28):
    glorpBulkFill(addr state_at[0], 0, csize_t(64 * 4))
    glorpBulkFill(addr persistence[0], 0, csize_t(64 * 4))
    glorpBulkFill(addr faults[0], 0, csize_t(64 * 4))
    var station: int32 = 0
    while (station < 64):
      calibration[station] = 100 + (station * 97 + installation * 71) mod 281
      filtered[station] = calibration[station]
      station = station + 1
    var t: int32 = 0
    while (t < 768):
      station = 0
      while (station < 64):
        var phase: int32 = (t * 17 + station * 31 + installation * 71) mod 157
        var signal: int32 = calibration[station] + (t * 71 + (t div 27) * 19 + station * 31) mod 67 - 31
        if (phase > 91):
          signal = signal + 81 + (phase * 13 + station * 17) mod 61
        if ((station * 47 + installation * 37 + t * 31) mod 87 < 3):
          faults[station] = faults[station] + 1
        else:
          var smoothed: int32 = (filtered[station] * 3 + signal) div 4
          filtered[station] = smoothed
          var state: int32 = state_at[station]
          var goal_state: int32 = state
          var center: int32 = calibration[station]
          if (state == 0 and smoothed >= center + 62):
            goal_state = 1
          elif (state == 1 and smoothed >= center + 94):
            goal_state = 2
          elif (state == 2 and smoothed < center + 75):
            goal_state = 1
          elif (state == 1 and smoothed < center + 45):
            goal_state = 0
          if (state != goal_state):
            var timer: int32 = persistence[station] + 1
            persistence[station] = timer
            if (timer >= 2 + (station mod 5)):
              state_at[station] = goal_state
              persistence[station] = 0
              digest = mix(digest, 192 * t + 3 * station + goal_state)
          else:
            persistence[station] = 0
        station = station + 1
      t = t + 1
    station = 0
    while (station < 64):
      digest = mix(digest, faults[station])
      digest = mix(digest, filtered[station])
      station = station + 1
    installation = installation + 1
  return digest
