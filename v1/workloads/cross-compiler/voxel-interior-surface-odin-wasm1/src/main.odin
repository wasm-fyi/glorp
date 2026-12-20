package main

voxels: [13824]i32
accessible: [13824]i32
queue: [13824]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  part: i32 = 0
  for (part < 24) {
    cell: i32 = 0
    for (cell < 13824) {
      x: i32 = cell % 24
      y: i32 = (cell / 24) % 24
      z: i32 = cell / 576
      ax: i32 = x - 11
      ay: i32 = y - 11
      az: i32 = z - 11
      radius: i32 = ax * ax + ay * ay + az * az
      shell: i32 = 0
      if (radius >= 31 + part % 11 && radius < 88 + part % 21) {
        shell = 1
      }
      if ((x * 31 + y * 19 + z * 37 + part * 13) % 97 < 5 && radius < 133) {
        shell = 1
      }
      if ((x + part) % 7 == 0 && (y + 2 * part) % 5 == 0) {
        shell = 0
      }
      voxels[cell] = shell
      accessible[cell] = 0
      cell = cell + 1
    }
    read_index: i32 = 0
    write_index: i32 = 1
    accessible[0] = 1
    queue[0] = 0
    sides: i32 = 0
    for (read_index < write_index) {
      cell = queue[read_index]
      x: i32 = cell % 24
      y: i32 = (cell / 24) % 24
      z: i32 = cell / 576
      direction: i32 = 0
      for (direction < 6) {
        neighbor: i32 = cell
        if (direction == 0 && x > 0) {
          neighbor = cell - 1
        } else if (direction == 1 && x < 23) {
          neighbor = cell + 1
        } else if (direction == 2 && y > 0) {
          neighbor = cell - 24
        } else if (direction == 3 && y < 23) {
          neighbor = cell + 24
        } else if (direction == 4 && z > 0) {
          neighbor = cell - 576
        } else if (direction == 5 && z < 23) {
          neighbor = cell + 576
        }
        if (voxels[neighbor] == 1) {
          sides = sides + 1
        } else if (accessible[neighbor] == 0) {
          accessible[neighbor] = 1
          queue[write_index] = neighbor
          write_index = write_index + 1
        }
        direction = direction + 1
      }
      read_index = read_index + 1
    }
    enclosed: i32 = 0
    cell = 0
    for (cell < 13824) {
      if (voxels[cell] == 0 && accessible[cell] == 0) {
        enclosed = enclosed + 1
      }
      cell = cell + 1
    }
    digest = mix(digest, sides)
    digest = mix(digest, write_index)
    digest = mix(digest, enclosed)
    part = part + 1
  }
  return digest
}
