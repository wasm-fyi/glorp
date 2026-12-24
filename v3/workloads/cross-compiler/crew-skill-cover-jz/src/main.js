function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
const optimal = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const next_cost = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)
const merged_map = new Int32Array(new ArrayBuffer(4 * 512), 0, 512)

function __workloadChecksum() {
  let digest = 17
  let project = 0
  while (project < 48) {
    let subset = 0
    while (subset < 512) {
      optimal[subset] = 20000
      subset = subset + 1
    }
    optimal[0] = 0
    let worker = 0
    while (worker < 57) {
      let skills = (worker * 53 + project * 31 + quot(worker, 11) * 173) % 512
      let charge = 31 + (worker * 71 + project * 13 + quot(worker, 5) * 19) % 877
      subset = 0
      while (subset < 512) {
        next_cost[subset] = optimal[subset]
        subset = subset + 1
      }
      merged_map[0] = skills
      let stride = 1
      while (stride < 512) {
        let added = 0
        if (quot(skills, stride) % 2 == 0) {
          added = stride
        }
        subset = 0
        while (subset < stride) {
          merged_map[subset + stride] = merged_map[subset] + added
          subset = subset + 1
        }
        stride = stride * 2
      }
      subset = 0
      while (subset < 512) {
        let merged = merged_map[subset]
        let quote = optimal[subset] + charge
        if (quote < next_cost[merged]) {
          next_cost[merged] = quote
        }
        subset = subset + 1
      }
      subset = 0
      while (subset < 512) {
        optimal[subset] = next_cost[subset]
        subset = subset + 1
      }
      worker = worker + 1
    }
    let bit = 1
    while (bit < 512) {
      subset = 0
      while (subset < 512) {
        if (quot(subset, bit) % 2 == 0) {
          let bigger = subset + bit
          if (optimal[bigger] < optimal[subset]) {
            optimal[subset] = optimal[bigger]
          }
        }
        subset = subset + 1
      }
      bit = bit * 2
    }
    subset = 0
    while (subset < 512) {
      digest = mix(digest, optimal[subset])
      subset = subset + 1
    }
    project = project + 1
  }
  return digest
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
