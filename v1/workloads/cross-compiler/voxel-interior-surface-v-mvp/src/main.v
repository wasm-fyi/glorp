module main

__global (
    voxels []int
    accessible []int
    queue []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.
@[export: 'benchmark']
fn benchmark() int {
    if voxels.len == 0 {
        voxels = []int{len: 13824, init: 0}
    }
    if accessible.len == 0 {
        accessible = []int{len: 13824, init: 0}
    }
    if queue.len == 0 {
        queue = []int{len: 13824, init: 0}
    }
  mut digest := 17
  mut part := 0
  for part < 24 {
    mut cell := 0
    for cell < 13824 {
      mut x := cell % 24
      mut y := (cell / 24) % 24
      mut z := cell / 576
      mut ax := x - 11
      mut ay := y - 11
      mut az := z - 11
      mut radius := ax * ax + ay * ay + az * az
      mut shell := 0
      if radius >= 31 + part % 11 && radius < 88 + part % 21 {
        shell = 1
      }
      if (x * 31 + y * 19 + z * 37 + part * 13) % 97 < 5 && radius < 133 {
        shell = 1
      }
      if (x + part) % 7 == 0 && (y + 2 * part) % 5 == 0 {
        shell = 0
      }
      voxels[cell] = shell
      accessible[cell] = 0
      cell = cell + 1
    }
    mut read_index := 0
    mut write_index := 1
    accessible[0] = 1
    queue[0] = 0
    mut sides := 0
    for read_index < write_index {
      cell = queue[read_index]
      mut x := cell % 24
      mut y := (cell / 24) % 24
      mut z := cell / 576
      mut direction := 0
      for direction < 6 {
        mut neighbor := cell
        if direction == 0 && x > 0 {
          neighbor = cell - 1
        } else if direction == 1 && x < 23 {
          neighbor = cell + 1
        } else if direction == 2 && y > 0 {
          neighbor = cell - 24
        } else if direction == 3 && y < 23 {
          neighbor = cell + 24
        } else if direction == 4 && z > 0 {
          neighbor = cell - 576
        } else if direction == 5 && z < 23 {
          neighbor = cell + 576
        }
        if voxels[neighbor] == 1 {
          sides = sides + 1
        } else if accessible[neighbor] == 0 {
          accessible[neighbor] = 1
          queue[write_index] = neighbor
          write_index = write_index + 1
        }
        direction = direction + 1
      }
      read_index = read_index + 1
    }
    mut enclosed := 0
    cell = 0
    for cell < 13824 {
      if voxels[cell] == 0 && accessible[cell] == 0 {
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
