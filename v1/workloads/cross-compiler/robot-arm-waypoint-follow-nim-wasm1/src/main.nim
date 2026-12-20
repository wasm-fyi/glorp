{.push checks: off.}

# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.

proc arm_sine(angle: int32): int32 =
  var q: int32 = (angle + 72) mod 24
  var sign: int32 = 1
  if (q >= 12):
    q = q - 12
    sign = -1
  if (q > 6):
    q = 12 - q
  var y: int32 = 0
  if (q == 1):
    y = 265
  elif (q == 2):
    y = 512
  elif (q == 3):
    y = 724
  elif (q == 4):
    y = 887
  elif (q == 5):
    y = 989
  elif (q == 6):
    y = 1024
  return sign * y

proc arm_error(first: int32, second: int32, last: int32, x: int32, y: int32): int32 =
  var a1: int32 = first
  var a2: int32 = first + second
  var a3: int32 = first + second + last
  var dx: int32 = (arm_sine(a1 + 6) * 83 + arm_sine(a2 + 6) * 61 + arm_sine(a3 + 6) * 43) div 1024 - x
  var dy: int32 = (arm_sine(a1) * 83 + arm_sine(a2) * 61 + arm_sine(a3) * 43) div 1024 - y
  return dx * dx + dy * dy

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var cell: int32 = 0
  while (cell < 34):
    var a: int32 = 0
    var b: int32 = 0
    var c: int32 = 0
    var waypoint: int32 = 0
    while (waypoint < 160):
      var x: int32 = (waypoint * 71 + (waypoint div 17) * 19 + cell * 83) mod 273 - 136
      var y: int32 = (waypoint * 119 + (waypoint div 11) * 31 + cell * 53) mod 273 - 136
      var error_value: int32 = arm_error(a, b, c, x, y)
      var trial: int32 = 0
      while (trial < 9):
        var candidate: int32 = 0
        var winner: int32 = 0
        var best: int32 = error_value
        while (candidate < 6):
          var direction: int32 = 1
          if (candidate mod 2 == 0):
            direction = -1
          var aa: int32 = a
          var bb: int32 = b
          var cc: int32 = c
          if (candidate < 2):
            aa = a + direction
          elif (candidate < 4):
            bb = b + direction
          else:
            cc = c + direction
          var score: int32 = arm_error(aa, bb, cc, x, y) + 1
          if (score < best):
            best = score
            winner = candidate + 1
          candidate = candidate + 1
        if (winner > 0):
          var adjustment: int32 = 1
          if (winner mod 2 == 1):
            adjustment = -1
          if (winner <= 2):
            a = (a + 24 + adjustment) mod 24
          elif (winner <= 4):
            b = (b + 24 + adjustment) mod 24
          else:
            c = (c + 24 + adjustment) mod 24
          error_value = best - 1
        else:
          trial = 9
        trial = trial + 1
      digest = mix(digest, a * 576 + b * 24 + c)
      digest = mix(digest, error_value)
      waypoint = waypoint + 1
    cell = cell + 1
  return digest
