import std/math
import block_allocator
import prefix_cache

proc paPagedAttentionHead*(
  qHead: ptr float32,
  kPool: ptr float32,
  vPool: ptr float32,
  blockTable: ptr int32,
  numBlocks: int32,
  totalTokens: int32,
  blockSize: int32,
  numKVHeads: int32,
  kvHead: int32,
  headDim: int32,
  accScratch: ptr float32,
  outVec: ptr float32
) {.importc: "pa_paged_attention_head", cdecl.}

proc buildQueryForStep*(s: var SequenceState, stepIdx: int32) =
  let lastTok = s.tokens[s.tokens.len - 1]
  for qh in 0 ..< int(NumQHeads):
    let qOff = qh * int(HeadDim)
    let phase = float32(lastTok mod 71) * 0.09f + float32(stepIdx) * 0.05f + float32(qh) * 0.27f
    for d in 0 ..< int(HeadDim):
      s.lastQuery[qOff + d] = 0.6'f32 * cos(phase + float32(d) * 0.21f)

proc runPagedAttentionStep*(pool: BlockPool, s: SequenceState, outAttn: var seq[float32],
                            accScratch: var seq[float32]) =
  let numBlks = int32(s.blockTable.len)
  let totalToks = int32(s.tokens.len)
  let groupRatio = NumQHeads div NumKVHeads

  for qh in 0 ..< int(NumQHeads):
    let kvHead = qh div groupRatio
    let qOff = int(qh) * int(HeadDim)
    paPagedAttentionHead(
      unsafeAddr s.lastQuery[qOff],
      unsafeAddr pool.kPool[0],
      unsafeAddr pool.vPool[0],
      unsafeAddr s.blockTable[0],
      numBlks,
      totalToks,
      BlockSize,
      NumKVHeads,
      kvHead,
      HeadDim,
      unsafeAddr accScratch[0],
      unsafeAddr outAttn[qOff]
    )
