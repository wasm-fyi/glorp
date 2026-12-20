{.push checks: off.}

import arena

const
  MAX_ROOTS*      = 512'u32
  MAX_GRAY_STACK* = 256'u32 # Intentionally moderate to also exercise gray-overflow fallback!

type
  MarkSweepGC* = object
    arena*: Arena
    roots*: array[MAX_ROOTS, uint32]
    numRoots*: uint32
    grayStack*: array[MAX_GRAY_STACK, uint32]
    grayTop*: uint32
    grayOverflow*: bool
    grayCap*: uint32
    gcCycles*: uint32
    lastLiveCount*: uint32
    lastSweptCount*: uint32
    totalSweptCount*: uint64
    totalSweptBytes*: uint64
    overflowCount*: uint32

proc init*(gc: var MarkSweepGC, grayCap: uint32 = MAX_GRAY_STACK) =
  gc.arena.reset()
  gc.numRoots = 0'u32
  gc.grayTop = 0'u32
  gc.grayOverflow = false
  gc.grayCap = if grayCap > MAX_GRAY_STACK: MAX_GRAY_STACK else: grayCap
  gc.gcCycles = 0'u32
  gc.lastLiveCount = 0'u32
  gc.lastSweptCount = 0'u32
  gc.totalSweptCount = 0'u64
  gc.totalSweptBytes = 0'u64
  gc.overflowCount = 0'u32

proc pushRoot*(gc: var MarkSweepGC, val: uint32): uint32 =
  if gc.numRoots >= MAX_ROOTS: return MAX_ROOTS - 1'u32
  let idx = gc.numRoots
  gc.roots[idx] = val
  gc.numRoots += 1'u32
  idx

proc popRoots*(gc: var MarkSweepGC, savedTop: uint32) {.inline.} =
  if savedTop <= gc.numRoots:
    gc.numRoots = savedTop

proc shadeGray(gc: var MarkSweepGC, v: uint32) {.inline.} =
  if not isPtrVal(v): return
  if gc.arena.getMagic(v) != ALLOC_MAGIC: return
  if gc.arena.getColor(v) != CLR_WHITE: return
  gc.arena.setColor(v, CLR_GRAY)
  if gc.grayTop < gc.grayCap:
    gc.grayStack[gc.grayTop] = v
    gc.grayTop += 1'u32
  else:
    gc.grayOverflow = true
    gc.overflowCount += 1'u32

proc blackenObject(gc: var MarkSweepGC, blk: uint32) =
  gc.arena.setColor(blk, CLR_BLACK)
  let nslots = gc.arena.getNumSlots(blk)
  for i in 0'u32 ..< nslots:
    let child = gc.arena.getSlot(blk, i)
    gc.shadeGray(child)

proc markPhase(gc: var MarkSweepGC) =
  gc.grayTop = 0'u32
  gc.grayOverflow = false

  # 1. Shade all roots WHITE -> GRAY
  for i in 0'u32 ..< gc.numRoots:
    gc.shadeGray(gc.roots[i])

  # 2. Drain gray worklist stack + handle gray-stack overflow rescans
  while true:
    while gc.grayTop > 0'u32:
      gc.grayTop -= 1'u32
      let blk = gc.grayStack[gc.grayTop]
      if gc.arena.getColor(blk) == CLR_GRAY:
        gc.blackenObject(blk)
    if not gc.grayOverflow:
      break
    gc.grayOverflow = false
    for s in 0'u32 ..< gc.arena.numSlabs:
      let sc = uint32(gc.arena.slabClass[s])
      let bsize = CLASS_SIZES[sc]
      let base = ARENA_BASE + s * SLAB_BYTES
      let cnt = SLAB_BYTES div bsize
      for i in 0'u32 ..< cnt:
        let blk = base + i * bsize
        if gc.arena.getMagic(blk) == ALLOC_MAGIC and gc.arena.getColor(blk) == CLR_GRAY:
          gc.blackenObject(blk)

proc sweepPhase(gc: var MarkSweepGC) =
  for c in 0'u32 ..< NUM_CLASSES:
    gc.arena.freeHead[c] = 0'u32

  var liveCnt = 0'u32
  var sweptCnt = 0'u32
  var sweptBytes = 0'u64

  for s in 0'u32 ..< gc.arena.numSlabs:
    let sc = uint32(gc.arena.slabClass[s])
    let bsize = CLASS_SIZES[sc]
    let base = ARENA_BASE + s * SLAB_BYTES
    let cnt = SLAB_BYTES div bsize
    # Iterate backwards so freeHead pops low-to-high
    var i = cnt
    while i > 0'u32:
      i -= 1'u32
      let blk = base + i * bsize
      let mag = gc.arena.getMagic(blk)
      if mag == ALLOC_MAGIC:
        if gc.arena.getColor(blk) == CLR_BLACK:
          gc.arena.setColor(blk, CLR_WHITE)
          liveCnt += 1'u32
        else:
          # Unreachable: sweep back to segregated free list
          let nslots = gc.arena.getNumSlots(blk)
          for k in 0'u32 ..< nslots:
            gc.arena.setSlot(blk, k, 0xDEADDEAD'u32)
          gc.arena.setMagic(blk, FREE_MAGIC)
          gc.arena.setMeta(blk, sc, CLR_WHITE, 0'u32, 0'u32)
          gc.arena.setNextFree(blk, gc.arena.freeHead[sc])
          gc.arena.freeHead[sc] = blk
          sweptCnt += 1'u32
          sweptBytes += uint64(bsize)
      else:
        gc.arena.setNextFree(blk, gc.arena.freeHead[sc])
        gc.arena.freeHead[sc] = blk

  gc.lastLiveCount = liveCnt
  gc.lastSweptCount = sweptCnt
  gc.totalSweptCount += uint64(sweptCnt)
  gc.totalSweptBytes += sweptBytes

proc collect*(gc: var MarkSweepGC) =
  gc.gcCycles += 1'u32
  gc.markPhase()
  gc.sweepPhase()

proc allocObj*(gc: var MarkSweepGC, kind: uint32, numSlots: uint32, aux: uint32 = 0'u32): uint32 =
  let sc = classForSlots(numSlots)
  var blk = gc.arena.popFree(sc, kind, numSlots, aux)
  if blk != 0'u32:
    return blk
  if gc.arena.carveSlab(sc):
    return gc.arena.popFree(sc, kind, numSlots, aux)
  # Arena slabs exhausted -> stop-the-world mark-sweep!
  gc.collect()
  blk = gc.arena.popFree(sc, kind, numSlots, aux)
  if blk != 0'u32:
    return blk
  0'u32
