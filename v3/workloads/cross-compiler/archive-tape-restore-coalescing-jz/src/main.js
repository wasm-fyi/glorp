function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Buckets archived file extents by tape and wraps contiguous requests into bounded restore reads.
const bucket_head = new Int32Array(new ArrayBuffer(4 * 96), 0, 96)
const chain_next = new Int32Array(new ArrayBuffer(4 * 5120), 0, 5120)
const extent_start = new Int32Array(new ArrayBuffer(4 * 5120), 0, 5120)
const extent_blocks = new Int32Array(new ArrayBuffer(4 * 5120), 0, 5120)

function __workloadChecksum() {
  let digest = 17
  let manifest = 0
  while (manifest < 24) {
    let tape = 0
    while (tape < 96) {
      bucket_head[tape] = 0
      tape = tape + 1
    }
    let request = 0
    while (request < 5120) {
      tape = (request * 17 + quot(request, 73) * 29 + manifest * 13) % 96
      extent_start[request] = (request * 31 + quot(request, 5) * 17 + manifest * 47) % 8200
      extent_blocks[request] = 1 + (request * 13 + manifest * 11) % 192
      chain_next[request] = bucket_head[tape]
      bucket_head[tape] = request + 1
      request = request + 1
    }
    tape = 0
    while (tape < 96) {
      let pending = bucket_head[tape]
      let sorted = 0
      while (pending > 0) {
        request = pending - 1
        pending = chain_next[request]
        let previous = 0
        let cursor = sorted
        let insert = 1
        while (cursor > 0 && insert > 0) {
          if (extent_start[cursor - 1] > extent_start[request]) {
            insert = 0
          } else {
            previous = cursor
            cursor = chain_next[cursor - 1]
          }
        }
        chain_next[request] = cursor
        if (previous == 0) {
          sorted = request + 1
        } else {
          chain_next[previous - 1] = request + 1
        }
      }
      let seek = 0
      let blocks = 0
      let reads = 0
      let left = 0
      let right = 0
      let cursor = sorted
      while (cursor > 0) {
        let start = extent_start[cursor - 1]
        let end = start + extent_blocks[cursor - 1]
        if (reads == 0 || start > right + 31 || end - left > 528) {
          if (reads > 0) {
            blocks = blocks + right - left
          }
          if (start > right) {
            seek = seek + start - right
          }
          left = start
          right = end
          reads = reads + 1
        } else if (end > right) {
          right = end
        }
        cursor = chain_next[cursor - 1]
      }
      if (reads > 0) {
        blocks = blocks + right - left
      }
      digest = mix(digest, seek)
      digest = mix(digest, blocks)
      digest = mix(digest, reads)
      tape = tape + 1
    }
    manifest = manifest + 1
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
