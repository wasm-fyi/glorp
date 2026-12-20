{.push checks: off.}

var weights: array[128, int32]
var parent_node: array[128, int32]
var left_child: array[128, int32]
var right_child: array[128, int32]
var active: array[128, int32]
var path_bits: array[64, int32]
var symbols: array[1024, int32]
# Fold benchmark outputs in the same order as the independent model.

proc mix(digest: int32, value: int32): int32 =
  return (digest * 31 + value) mod 16777213
# Builds a deterministic Huffman tree for telemetry symbols and traverses its emitted prefix codes.

proc benchmark*(): int32 {.exportc.} =
  var digest: int32 = 17
  var segment: int32 = 0
  while (segment < 30):
    zeroMem(addr active[0], sizeof(active))
    zeroMem(addr weights[0], sizeof(weights))
    zeroMem(addr parent_node[0], sizeof(parent_node))
    var i: int32 = 128
    i = 0
    while (i < 1024):
      var symbol: int32 = (i * 71 + segment * 17 + (i div 19) * 13) mod 64
      if (i mod 7 < 4):
        symbol = (i * 3 + segment * 11 + (i div 13) * 17) mod 19
      symbols[i] = symbol
      weights[symbol] = weights[symbol] + 1
      active[symbol] = 1
      i = i + 1
    var used: int32 = 64
    var creating: int32 = 1
    var root: int32 = 0
    while (creating > 0):
      var first: int32 = 128
      var second: int32 = 128
      var first_cost: int32 = 2048
      var second_cost: int32 = 2048
      i = 0
      while (i < used):
        if (active[i] == 1):
          var cost: int32 = weights[i]
          if (cost < first_cost):
            second_cost = first_cost
            second = first
            first_cost = cost
            first = i
          elif (cost < second_cost):
            second_cost = cost
            second = i
        i = i + 1
      if (second == 128):
        creating = 0
        root = first
      else:
        weights[used] = first_cost + second_cost
        parent_node[first] = used
        parent_node[second] = used
        left_child[used] = first
        right_child[used] = second
        active[first] = 0
        active[second] = 0
        active[used] = 1
        used = used + 1
    var bit_count: int32 = 0
    i = 0
    while (i < 1024):
      var symbol: int32 = symbols[i]
      var depth: int32 = 0
      var node_id: int32 = symbol
      while (node_id != root):
        var parent: int32 = parent_node[node_id]
        var branch: int32 = 0
        if (right_child[parent] == node_id):
          branch = 1
        path_bits[depth] = branch
        depth = depth + 1
        node_id = parent
      bit_count = bit_count + depth
      node_id = root
      while (depth > 0):
        depth = depth - 1
        if (path_bits[depth] == 0):
          node_id = left_child[node_id]
        else:
          node_id = right_child[node_id]
      digest = mix(digest, node_id)
      i = i + 1
    digest = mix(digest, bit_count)
    segment = segment + 1
  return digest
