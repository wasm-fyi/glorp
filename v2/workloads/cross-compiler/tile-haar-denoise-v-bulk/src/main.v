module main

__global (
    image []int
    lifting []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Performs three levels of reversible integer Haar lifting and hard-threshold denoising on tiled scanner images.
@[export: 'benchmark']
fn benchmark() int {
    if image.len == 0 {
        image = []int{len: 4096, init: 0}
    }
    if lifting.len == 0 {
        lifting = []int{len: 64, init: 0}
    }
  mut digest := 17
  mut tile := 0
  for tile < 28 {
    mut pos := 0
    for pos < 4096 {
      mut y := pos / 64
      mut x := pos % 64
      image[pos] = (x * 13 + y * 17 + (x / 9) * (y / 13) * 71 + tile * 19) % 257 + (x * y * 31 + tile) % 23
      pos = pos + 1
    }
    mut span := 64
    for span > 8 {
      mut axis := 0
      for axis < 2 {
        mut scan := 0
        for scan < span {
          mut starting := scan * 64
          mut stride := 1
          if axis == 1 {
            starting = scan
            stride = 64
          }
          mut pair := 0
          mut half := span / 2
          for pair < half {
            mut p := starting + pair * 2 * stride
            mut a := image[p]
            mut d := image[p + stride] - a
            lifting[pair] = a + d / 2
            lifting[pair + half] = d
            pair = pair + 1
          }
          mut pixel := 0
          for pixel < span {
            image[starting + pixel * stride] = lifting[pixel]
            pixel = pixel + 1
          }
          scan = scan + 1
        }
        axis = axis + 1
      }
      span = span / 2
    }
    pos = 0
    for pos < 4096 {
      if pos / 64 >= 8 || pos % 64 >= 8 {
        mut detail := image[pos]
        if detail > -13 && detail < 13 {
          image[pos] = 0
        }
      }
      pos = pos + 1
    }
    span = 16
    for span <= 64 {
      mut axis := 0
      for axis < 2 {
        mut scan := 0
        for scan < span {
          mut starting := scan
          mut stride := 64
          if axis == 1 {
            starting = scan * 64
            stride = 1
          }
          mut pair := 0
          mut half := span / 2
          for pair < half {
            mut avg := image[starting + pair * stride]
            mut d := image[starting + (pair + half) * stride]
            mut a := avg - d / 2
            lifting[2 * pair] = a
            lifting[2 * pair + 1] = a + d
            pair = pair + 1
          }
          mut pixel := 0
          for pixel < span {
            image[starting + pixel * stride] = lifting[pixel]
            pixel = pixel + 1
          }
          scan = scan + 1
        }
        axis = axis + 1
      }
      span = span * 2
    }
    pos = 0
    for pos < 4096 {
      digest = mix(digest, image[pos] + 1024)
      pos = pos + 1
    }
    tile = tile + 1
  }
  return digest
}
