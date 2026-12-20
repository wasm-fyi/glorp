
// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Tracks planar waypoints with a three-link arm using discrete coordinate descent and joint-motion costs.
fn arm_sine(angle: i32) i32 {
  var q: i32 = @rem((angle + 72), 24);
  var sign: i32 = 1;
  if (q >= 12) {
    q = q - 12;
    sign = (-1);
  }
  if (q > 6) {
    q = 12 - q;
  }
  var y: i32 = 0;
  if (q == 1) {
    y = 265;
  } else if (q == 2) {
    y = 512;
  } else if (q == 3) {
    y = 724;
  } else if (q == 4) {
    y = 887;
  } else if (q == 5) {
    y = 989;
  } else if (q == 6) {
    y = 1024;
  }
  return sign * y;
}
fn arm_error(first: i32, second: i32, last: i32, x: i32, y: i32) i32 {
  const a1: i32 = first;
  const a2: i32 = first + second;
  const a3: i32 = (first + second) + last;
  const dx: i32 = @divTrunc((((arm_sine((a1 + 6)) * 83) + (arm_sine((a2 + 6)) * 61)) + (arm_sine((a3 + 6)) * 43)), 1024) - x;
  const dy: i32 = @divTrunc((((arm_sine(a1) * 83) + (arm_sine(a2) * 61)) + (arm_sine(a3) * 43)), 1024) - y;
  return (dx * dx) + (dy * dy);
}
export fn benchmark() i32 {
  var digest: i32 = 17;
  var cell: i32 = 0;
  while (cell < 34) {
    var a: i32 = 0;
    var b: i32 = 0;
    var c: i32 = 0;
    var waypoint: i32 = 0;
    while (waypoint < 160) {
      const x: i32 = @rem((((waypoint * 71) + (@divTrunc(waypoint, 17) * 19)) + (cell * 83)), 273) - 136;
      const y: i32 = @rem((((waypoint * 119) + (@divTrunc(waypoint, 11) * 31)) + (cell * 53)), 273) - 136;
      var error_value: i32 = arm_error(a, b, c, x, y);
      var trial: i32 = 0;
      while (trial < 9) {
        var candidate: i32 = 0;
        var winner: i32 = 0;
        var best: i32 = error_value;
        while (candidate < 6) {
          var direction: i32 = 1;
          if (@rem(candidate, 2) == 0) {
            direction = (-1);
          }
          var aa: i32 = a;
          var bb: i32 = b;
          var cc: i32 = c;
          if (candidate < 2) {
            aa = a + direction;
          } else if (candidate < 4) {
            bb = b + direction;
          } else {
            cc = c + direction;
          }
          const score: i32 = arm_error(aa, bb, cc, x, y) + 1;
          if (score < best) {
            best = score;
            winner = candidate + 1;
          }
          candidate = candidate + 1;
        }
        if (winner > 0) {
          var adjustment: i32 = 1;
          if (@rem(winner, 2) == 1) {
            adjustment = (-1);
          }
          if (winner <= 2) {
            a = @rem(((a + 24) + adjustment), 24);
          } else if (winner <= 4) {
            b = @rem(((b + 24) + adjustment), 24);
          } else {
            c = @rem(((c + 24) + adjustment), 24);
          }
          error_value = best - 1;
        } else {
          trial = 9;
        }
        trial = trial + 1;
      }
      digest = mix(digest, (((a * 576) + (b * 24)) + c));
      digest = mix(digest, error_value);
      waypoint = waypoint + 1;
    }
    cell = cell + 1;
  }
  return digest;
}
