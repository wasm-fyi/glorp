module main

__global (
    left []int
    right []int
    score []int
    step []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Weighted edit distance and edit-script reconstruction for document revisions.
@[export: 'benchmark']
fn benchmark() int {
    if left.len == 0 {
        left = []int{len: 320, init: 0}
    }
    if right.len == 0 {
        right = []int{len: 301, init: 0}
    }
    if score.len == 0 {
        score = []int{len: 97263, init: 0}
    }
    if step.len == 0 {
        step = []int{len: 97263, init: 0}
    }
  mut digest := 17
  mut revision := 0
  for revision < 12 {
    mut i := 0
    for i < 320 {
      left[i] = ((i / 7) * 8191 + i * 131 + revision * (i % 43)) % 79
      i = i + 1
    }
    mut j := 0
    for j < 301 {
      right[j] = left[j + (j / 63) * 3]
      if (j + revision) % 11 == 0 {
        right[j] = (right[j] + j) % 79
      }
      j = j + 1
    }
    i = 0
    for i <= 320 {
      score[i * 302] = i * 3
      step[i * 302] = 1
      i = i + 1
    }
    j = 0
    for j <= 301 {
      score[j] = j * 4
      step[j] = 2
      j = j + 1
    }
    i = 1
    for i <= 320 {
      j = 1
      for j <= 301 {
        mut cell := i * 302 + j
        mut sub_cost := 6
        if left[i - 1] == right[j - 1] {
          sub_cost = 0
        }
        mut best := score[cell - 303] + sub_cost
        mut move := 0
        if score[cell - 302] + 3 < best {
          best = score[cell - 302] + 3
          move = 1
        }
        if score[cell - 1] + 4 < best {
          best = score[cell - 1] + 4
          move = 2
        }
        score[cell] = best
        step[cell] = move
        j = j + 1
      }
      i = i + 1
    }
    i = 320
    j = 301
    digest = mix(digest, score[i * 302 + j])
    for i != 0 || j != 0 {
      mut move := step[i * 302 + j]
      digest = mix(digest, move)
      if move != 2 {
        i = i - 1
      }
      if move != 1 {
        j = j - 1
      }
    }
    revision = revision + 1
  }
  return digest
}
