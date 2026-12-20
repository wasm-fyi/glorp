package main

var voxels [13824]int32
var accessible [13824]int32
var queue [13824]int32

// Fold benchmark outputs in the same order as the independent model.
func mix(digest int32, value int32) int32 {
  return (digest * 31 + value) % 16777213
}
// Flood-fills the air around a voxel part to distinguish exposed surfaces from sealed cavities.
//export benchmark
func benchmark() int32 {
  var digest int32 = 17
  var part int32 = 0
  for (part < 24) {
    var cell int32 = 0
    for (cell < 13824) {
      var x int32 = cell % 24
      var y int32 = (cell / 24) % 24
      var z int32 = cell / 576
      var ax int32 = x - 11
      var ay int32 = y - 11
      var az int32 = z - 11
      var radius int32 = ax * ax + ay * ay + az * az
      var shell int32 = 0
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
    var read_index int32 = 0
    var write_index int32 = 1
    accessible[0] = 1
    queue[0] = 0
    var sides int32 = 0
    for (read_index < write_index) {
      cell = queue[read_index]
      var x int32 = cell % 24
      var y int32 = (cell / 24) % 24
      var z int32 = cell / 576
      var direction int32 = 0
      for (direction < 6) {
        var neighbor int32 = cell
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
    var enclosed int32 = 0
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

func main() {}
