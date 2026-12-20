{.push checks: off.}

import memory
import glulx
import story

var gMem: GlulxMem
var gStory: StoryBuilder

proc fnv1a64U64(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

proc benchmark*(): uint64 {.exportc.} =
  var checksum = 14695981039346656037'u64

  for seed in 0'u32 ..< 8'u32:
    gStory.buildInteractiveFictionStory(seed)
    if not gMem.loadImage(gStory.buf, gStory.len):
      return 0xDEAD0001'u64
    let steps = gMem.runGlulx(200000'u32)
    if gMem.trapped != 0'u32 or not gMem.halted:
      return 0xDEAD0002'u64 xor uint64(gMem.trapped)
    if gMem.outChars < 24'u32:
      return 0xDEAD0003'u64
    checksum = fnv1a64U64(checksum, uint64(steps))
    checksum = fnv1a64U64(checksum, uint64(gMem.retVal))
    checksum = fnv1a64U64(checksum, gMem.outHash)
    checksum = fnv1a64U64(checksum, uint64(gMem.outChars))

  checksum
