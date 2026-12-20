module main

__global (
    bucket_head []int
    chain_next []int
    extent_start []int
    extent_blocks []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Buckets archived file extents by tape and wraps contiguous requests into bounded restore reads.
@[export: 'benchmark']
fn benchmark() int {
    if bucket_head.len == 0 {
        bucket_head = []int{len: 96, init: 0}
    }
    if chain_next.len == 0 {
        chain_next = []int{len: 5120, init: 0}
    }
    if extent_start.len == 0 {
        extent_start = []int{len: 5120, init: 0}
    }
    if extent_blocks.len == 0 {
        extent_blocks = []int{len: 5120, init: 0}
    }
  mut digest := 17
  mut manifest := 0
  for manifest < 24 {
    mut tape := 0
    for tape < 96 {
      bucket_head[tape] = 0
      tape = tape + 1
    }
    mut request := 0
    for request < 5120 {
      tape = (request * 17 + request / 73 * 29 + manifest * 13) % 96
      extent_start[request] = (request * 31 + request / 5 * 17 + manifest * 47) % 8200
      extent_blocks[request] = 1 + (request * 13 + manifest * 11) % 192
      chain_next[request] = bucket_head[tape]
      bucket_head[tape] = request + 1
      request = request + 1
    }
    tape = 0
    for tape < 96 {
      mut pending := bucket_head[tape]
      mut sorted := 0
      for pending > 0 {
        request = pending - 1
        pending = chain_next[request]
        mut previous := 0
        mut cursor := sorted
        mut insert := 1
        for cursor > 0 && insert > 0 {
          if extent_start[cursor - 1] > extent_start[request] {
            insert = 0
          } else {
            previous = cursor
            cursor = chain_next[cursor - 1]
          }
        }
        chain_next[request] = cursor
        if previous == 0 {
          sorted = request + 1
        } else {
          chain_next[previous - 1] = request + 1
        }
      }
      mut seek := 0
      mut blocks := 0
      mut reads := 0
      mut left := 0
      mut right := 0
      mut cursor := sorted
      for cursor > 0 {
        mut start := extent_start[cursor - 1]
        mut end := start + extent_blocks[cursor - 1]
        if reads == 0 || start > right + 31 || end - left > 528 {
          if reads > 0 {
            blocks = blocks + right - left
          }
          if start > right {
            seek = seek + start - right
          }
          left = start
          right = end
          reads = reads + 1
        } else if end > right {
          right = end
        }
        cursor = chain_next[cursor - 1]
      }
      if reads > 0 {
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
