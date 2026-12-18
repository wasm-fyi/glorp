{.push checks: off.}

import memory

# Glulx string decoding:
# 0xE0: null-terminated C-string
# 0xE1: Huffman compressed bitstring using decodingtbl
# 0xE2: null-terminated 32-bit Unicode string

proc streamString*(m: var GlulxMem, addr0: uint32) =
  if addr0 >= m.memSize:
    m.trapped = 3'u32
    m.halted = true
    return
  let stype = m.read8(addr0)
  if stype == 0xE0'u32:
    var p = addr0 + 1'u32
    while p < m.memSize:
      let ch = m.read8(p)
      if ch == 0'u32: break
      m.emitChar(ch)
      p += 1'u32
  elif stype == 0xE2'u32:
    var p = addr0 + 4'u32
    while p + 3'u32 < m.memSize:
      let ch = m.read32(p)
      if ch == 0'u32: break
      m.emitChar(ch)
      p += 4'u32
  elif stype == 0xE1'u32:
    if m.decodingTbl == 0'u32:
      m.trapped = 4'u32
      m.halted = true
      return
    let rootNode = m.read32(m.decodingTbl + 8'u32)
    var bytePos = addr0 + 1'u32
    var bitPos = 0'u32
    var node = rootNode
    var guard = 0'u32
    while guard < 8192'u32:
      guard += 1'u32
      let ntype = m.read8(node)
      if ntype == 0'u32:
        # Branch node: read 1 bit LSB-first
        let curByte = m.read8(bytePos)
        let bit = (curByte shr bitPos) and 1'u32
        bitPos += 1'u32
        if bitPos == 8'u32:
          bitPos = 0'u32
          bytePos += 1'u32
        if bit == 0'u32:
          node = m.read32(node + 1'u32)
        else:
          node = m.read32(node + 5'u32)
      elif ntype == 1'u32:
        # End of compressed string
        break
      elif ntype == 2'u32:
        m.emitChar(m.read8(node + 1'u32))
        node = rootNode
      elif ntype == 3'u32:
        var p = node + 1'u32
        while p < m.memSize:
          let ch = m.read8(p)
          if ch == 0'u32: break
          m.emitChar(ch)
          p += 1'u32
        node = rootNode
      elif ntype == 4'u32:
        m.emitChar(m.read32(node + 1'u32))
        node = rootNode
      elif ntype == 5'u32:
        var p = node + 1'u32
        while p + 3'u32 < m.memSize:
          let ch = m.read32(p)
          if ch == 0'u32: break
          m.emitChar(ch)
          p += 4'u32
        node = rootNode
      else:
        m.trapped = 5'u32
        m.halted = true
        break
  else:
    m.trapped = 6'u32
    m.halted = true
