// Fold benchmark outputs in the same order as the independent model.
function mix(digest: i32, value: i32): i32 {
  return (digest * 31 + value) % 16777213;
}

// Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
const coordinates_y = new StaticArray<i32>(512);
const selected = new StaticArray<i32>(512);
const stack_left = new StaticArray<i32>(512);
const stack_right = new StaticArray<i32>(512);
export function benchmark(): i32 {
  let digest = 17;
  let survey = 0;
  while (survey < 42) {
    memory.fill(changetype<usize>(selected), 0, 512 * 4);
    let point = 0;
    while (point < 512) {
      let phase = (point * (3 + survey % 5)) % 190;
      if (phase >= 95) {
        phase = 190 - phase;
      }
      coordinates_y[point] = phase * (2 + (point / 113) % 3) + (point * 19 + survey * 23) % 27;
      point = point + 1;
    }
    selected[0] = 1;
    selected[511] = 1;
    stack_left[0] = 0;
    stack_right[0] = 511;
    let depth = 1;
    let tolerance = 4 + survey % 14;
    while (depth > 0) {
      depth = depth - 1;
      let left = stack_left[depth];
      let right = stack_right[depth];
      let dy = coordinates_y[right] - coordinates_y[left];
      let dx = right - left;
      let scale = dx + dy;
      if (dy < 0) {
        scale = dx - dy;
      }
      let furthest = 0;
      let error_value = scale * tolerance;
      point = left + 1;
      while (point < right) {
        let vertical = coordinates_y[point] - coordinates_y[left];
        let cross = vertical * dx - (point - left) * dy;
        if (cross < 0) {
          cross = 0 - cross;
        }
        if (cross > error_value) {
          error_value = cross;
          furthest = point;
        }
        point = point + 1;
      }
      if (furthest > 0) {
        selected[furthest] = 1;
        stack_left[depth] = left;
        stack_right[depth] = furthest;
        stack_left[depth + 1] = furthest;
        stack_right[depth + 1] = right;
        depth = depth + 2;
      }
    }
    point = 0;
    while (point < 512) {
      if (selected[point] == 1) {
        digest = mix(digest, point);
        digest = mix(digest, coordinates_y[point]);
      }
      point = point + 1;
    }
    survey = survey + 1;
  }
  return digest;
}
