function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Resolves render-pass prerequisites into execution order and computes the resource graph critical path.
const consumers = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const edge_next = new Int32Array(new ArrayBuffer(4 * 3072), 0, 3072)
const head_out = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const indegree = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const earliest = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const durations = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const pending = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)

function __workloadChecksum() {
  let digest = 17
  let scene = 0
  while (scene < 32) {
    let pass_id = 0
    while (pass_id < 1024) {
      head_out[pass_id] = 0
      indegree[pass_id] = 0
      earliest[pass_id] = 0
      durations[pass_id] = 1 + (pass_id * 19 + quot(pass_id, 17) * 31 + scene * 13) % 57
      pass_id = pass_id + 1
    }
    let edge = 0
    pass_id = 1
    while (pass_id < 1024) {
      let count = 1 + (pass_id * 31 + scene * 11) % 3
      let j = 0
      while (j < count) {
        let producer = (pass_id * (19 + j) + scene * (13 + j * 19) + quot(pass_id, 31) * 11) % pass_id
        consumers[edge] = pass_id
        edge_next[edge] = head_out[producer]
        head_out[producer] = edge + 1
        indegree[pass_id] = indegree[pass_id] + 1
        edge = edge + 1
        j = j + 1
      }
      pass_id = pass_id + 1
    }
    let read_index = 0
    let write_index = 1
    pending[0] = 0
    while (read_index < write_index) {
      pass_id = pending[read_index]
      edge = head_out[pass_id]
      let finish = earliest[pass_id] + durations[pass_id]
      while (edge > 0) {
        let consumer = consumers[edge - 1]
        if (finish > earliest[consumer]) {
          earliest[consumer] = finish
        }
        indegree[consumer] = indegree[consumer] - 1
        if (indegree[consumer] == 0) {
          pending[write_index] = consumer
          write_index = write_index + 1
        }
        edge = edge_next[edge - 1]
      }
      read_index = read_index + 1
    }
    pass_id = 0
    while (pass_id < 1024) {
      digest = mix(digest, earliest[pass_id])
      pass_id = pass_id + 1
    }
    digest = mix(digest, write_index)
    scene = scene + 1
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
