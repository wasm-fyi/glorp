function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
const residual = new Int32Array(new ArrayBuffer(4 * 2304), 0, 2304)
const queue = new Int32Array(new ArrayBuffer(4 * 48), 0, 48)
const parent_node = new Int32Array(new ArrayBuffer(4 * 48), 0, 48)

function __workloadChecksum() {
  let digest = 17
  let network = 0
  while (network < 25) {
    let i = 0
    while (i < 2304) {
      residual[i] = 0
      i = i + 1
    }
    let node_id = 1
    while (node_id < 47) {
      if (node_id < 13) {
        residual[node_id] = 6 + (node_id * 19 + network * 23) % 37
      }
      if (node_id > 34) {
        residual[node_id * 48 + 47] = 9 + (node_id * 43 + network * 11) % 29
      }
      let target = node_id + 1
      while (target < 47) {
        if ((node_id * 31 + target * 19 + network * 11) % 83 < 11 || target == node_id + 1) {
          residual[node_id * 48 + target] = 1 + (node_id * 13 + target * 29 + network * 37) % 24
        }
        target = target + 1
      }
      node_id = node_id + 1
    }
    let total = 0
    let searching = 1
    while (searching > 0) {
      i = 0
      while (i < 48) {
        parent_node[i] = -1
        i = i + 1
      }
      parent_node[0] = 0
      queue[0] = 0
      let read_index = 0
      let write_index = 1
      while (read_index < write_index && parent_node[47] < 0) {
        node_id = queue[read_index]
        let target = 0
        while (target < 48) {
          if (parent_node[target] < 0 && residual[node_id * 48 + target] > 0) {
            parent_node[target] = node_id
            queue[write_index] = target
            write_index = write_index + 1
          }
          target = target + 1
        }
        read_index = read_index + 1
      }
      if (parent_node[47] < 0) {
        searching = 0
      } else {
        let water = 1000
        node_id = 47
        while (node_id > 0) {
          let from_id = parent_node[node_id]
          let capacity = residual[from_id * 48 + node_id]
          if (capacity < water) {
            water = capacity
          }
          node_id = from_id
        }
        node_id = 47
        while (node_id > 0) {
          let from_id = parent_node[node_id]
          let forward_index = from_id * 48 + node_id
          let reverse_index = node_id * 48 + from_id
          residual[forward_index] = residual[forward_index] - water
          residual[reverse_index] = residual[reverse_index] + water
          node_id = from_id
        }
        total = total + water
      }
    }
    digest = mix(digest, total)
    network = network + 1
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
