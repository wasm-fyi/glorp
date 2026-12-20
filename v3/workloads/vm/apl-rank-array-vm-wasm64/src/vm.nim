import array_desc

type
  Opcode* = enum
    opPushScalarF64 = 0
    opPushScalarI32 = 1
    opIotaF64        = 2
    opIotaI32        = 3
    opReshape       = 4
    opTranspose     = 5
    opBinop         = 6
    opFoldLast      = 7
    opScanLast      = 8
    opOuter         = 9
    opInnerMatmul   = 10
    opGradeUp       = 11
    opDup           = 12
    opSwap          = 13

  Insn* = object
    op*:   Opcode
    imm0*: int32
    imm1*: int32
    imm2*: int32
    imm3*: int32
    flt*:  float64

  AplVM* = object
    stack*: array[16, ArrayDesc]
    sp*:    int32
    opsExecuted*: uint64

proc vmInit*(vm: var AplVM) =
  vm.sp = 0
  vm.opsExecuted = 0

proc pushDesc(vm: var AplVM; d: ArrayDesc): bool =
  if vm.sp >= 16: return false
  vm.stack[vm.sp] = d
  inc vm.sp
  return true

proc popDesc(vm: var AplVM; d: var ArrayDesc): bool =
  if vm.sp <= 0: return false
  dec vm.sp
  d = vm.stack[vm.sp]
  return true

proc execReshape(src: ptr ArrayDesc; rank: int32; s0, s1, s2, s3: int32; outD: var ArrayDesc): bool =
  var csrc: ArrayDesc
  if not isContiguous(src):
    if not makeContiguous(src, csrc): return false
  else:
    csrc = src[]

  outD.rank = rank
  outD.dtype = csrc.dtype
  outD.shape = [s0, s1, s2, s3]
  computeRowMajorStrides(outD)
  if outD.totalLen <= 0 or csrc.totalLen <= 0: return false

  if outD.dtype == dtF64:
    let off = allocF64(outD.totalLen)
    if off < 0: return false
    outD.dataOff = off
    if outD.totalLen == csrc.totalLen:
      apl_bulk_copy(addr gF64Slab[off], addr gF64Slab[csrc.dataOff], outD.totalLen * 8)
    else:
      for i in 0 ..< outD.totalLen:
        gF64Slab[off + i] = gF64Slab[csrc.dataOff + (i mod csrc.totalLen)]
  else:
    let off = allocI32(outD.totalLen)
    if off < 0: return false
    outD.dataOff = off
    if outD.totalLen == csrc.totalLen:
      apl_bulk_copy(addr gI32Slab[off], addr gI32Slab[csrc.dataOff], outD.totalLen * 4)
    else:
      for i in 0 ..< outD.totalLen:
        gI32Slab[off + i] = gI32Slab[csrc.dataOff + (i mod csrc.totalLen)]
  return true

proc execBinop(opCode: int32; a, b: ptr ArrayDesc; outD: var ArrayDesc): bool =
  # Supports same-shape, scalar-broadcast, or contiguous vector-broadcast
  var ca, cb: ArrayDesc
  if not makeContiguous(a, ca): return false
  if not makeContiguous(b, cb): return false
  if ca.dtype != cb.dtype: return false

  let target = if ca.rank >= cb.rank: addr ca else: addr cb
  outD = target[]
  let n = outD.totalLen

  if outD.dtype == dtF64:
    let off = allocF64(n)
    if off < 0: return false
    outD.dataOff = off
    if ca.totalLen == cb.totalLen:
      apl_binop_f64_simd(opCode, addr gF64Slab[ca.dataOff], addr gF64Slab[cb.dataOff], addr gF64Slab[off], n)
    elif cb.totalLen == 1:
      let s = gF64Slab[cb.dataOff]
      let tmpOff = allocF64(n)
      if tmpOff < 0: return false
      for i in 0 ..< n: gF64Slab[tmpOff + i] = s
      apl_binop_f64_simd(opCode, addr gF64Slab[ca.dataOff], addr gF64Slab[tmpOff], addr gF64Slab[off], n)
    elif ca.totalLen == 1:
      let s = gF64Slab[ca.dataOff]
      let tmpOff = allocF64(n)
      if tmpOff < 0: return false
      for i in 0 ..< n: gF64Slab[tmpOff + i] = s
      apl_binop_f64_simd(opCode, addr gF64Slab[tmpOff], addr gF64Slab[cb.dataOff], addr gF64Slab[off], n)
    else:
      # Leading-axis cyclic/trailing-axis agreement
      for i in 0 ..< n:
        let va = gF64Slab[ca.dataOff + (i mod ca.totalLen)]
        let vb = gF64Slab[cb.dataOff + (i mod cb.totalLen)]
        case opCode
        of 0: gF64Slab[off + i] = va + vb
        of 1: gF64Slab[off + i] = va - vb
        of 2: gF64Slab[off + i] = va * vb
        of 3: gF64Slab[off + i] = if va < vb: va else: vb
        else: gF64Slab[off + i] = if va > vb: va else: vb
  else:
    let off = allocI32(n)
    if off < 0: return false
    outD.dataOff = off
    if ca.totalLen == cb.totalLen:
      apl_binop_i32_simd(opCode, addr gI32Slab[ca.dataOff], addr gI32Slab[cb.dataOff], addr gI32Slab[off], n)
    elif cb.totalLen == 1:
      let s = gI32Slab[cb.dataOff]
      let tmpOff = allocI32(n)
      if tmpOff < 0: return false
      for i in 0 ..< n: gI32Slab[tmpOff + i] = s
      apl_binop_i32_simd(opCode, addr gI32Slab[ca.dataOff], addr gI32Slab[tmpOff], addr gI32Slab[off], n)
    else:
      for i in 0 ..< n:
        let va = gI32Slab[ca.dataOff + (i mod ca.totalLen)]
        let vb = gI32Slab[cb.dataOff + (i mod cb.totalLen)]
        case opCode
        of 0: gI32Slab[off + i] = va + vb
        of 1: gI32Slab[off + i] = va - vb
        of 2: gI32Slab[off + i] = va * vb
        of 3: gI32Slab[off + i] = if va < vb: va else: vb
        else: gI32Slab[off + i] = if va > vb: va else: vb
  return true

proc execFoldLast(opCode: int32; a: ptr ArrayDesc; outD: var ArrayDesc): bool =
  var ca: ArrayDesc
  if not makeContiguous(a, ca): return false
  if ca.rank == 0:
    outD = ca
    return true
  let axisLen = ca.shape[ca.rank - 1]
  let outerCount = ca.totalLen div axisLen
  if ca.rank == 1:
    outD.rank = 0
    outD.totalLen = 1
    outD.shape = [1'i32, 0, 0, 0]
    outD.strides = [1'i32, 0, 0, 0]
  else:
    outD.rank = ca.rank - 1
    for i in 0 ..< outD.rank: outD.shape[i] = ca.shape[i]
    computeRowMajorStrides(outD)
  outD.dtype = ca.dtype

  if ca.dtype == dtF64:
    let off = allocF64(outerCount)
    if off < 0: return false
    outD.dataOff = off
    for r in 0 ..< outerCount:
      gF64Slab[off + r] = apl_fold_f64_simd(opCode, addr gF64Slab[ca.dataOff + r * axisLen], axisLen)
  else:
    let off = allocI32(outerCount)
    if off < 0: return false
    outD.dataOff = off
    for r in 0 ..< outerCount:
      gI32Slab[off + r] = apl_fold_i32_simd(opCode, addr gI32Slab[ca.dataOff + r * axisLen], axisLen)
  return true

proc execScanLast(opCode: int32; a: ptr ArrayDesc; outD: var ArrayDesc): bool =
  var ca: ArrayDesc
  if not makeContiguous(a, ca): return false
  outD = ca
  let axisLen = if ca.rank == 0: 1'i32 else: ca.shape[ca.rank - 1]
  let outerCount = ca.totalLen div axisLen
  if ca.dtype == dtF64:
    let off = allocF64(ca.totalLen)
    if off < 0: return false
    outD.dataOff = off
    for r in 0 ..< outerCount:
      apl_scan_f64_simd(opCode, addr gF64Slab[ca.dataOff + r * axisLen], addr gF64Slab[off + r * axisLen], axisLen)
  else:
    let off = allocI32(ca.totalLen)
    if off < 0: return false
    outD.dataOff = off
    for r in 0 ..< outerCount:
      apl_scan_i32_simd(opCode, addr gI32Slab[ca.dataOff + r * axisLen], addr gI32Slab[off + r * axisLen], axisLen)
  return true

proc execOuter(opCode: int32; a, b: ptr ArrayDesc; outD: var ArrayDesc): bool =
  if a.rank + b.rank > MAX_RANK or a.dtype != b.dtype: return false
  var ca, cb: ArrayDesc
  if not makeContiguous(a, ca): return false
  if not makeContiguous(b, cb): return false

  outD.rank = ca.rank + cb.rank
  outD.dtype = ca.dtype
  for i in 0 ..< ca.rank: outD.shape[i] = ca.shape[i]
  for j in 0 ..< cb.rank: outD.shape[ca.rank + j] = cb.shape[j]
  computeRowMajorStrides(outD)

  if ca.dtype == dtF64:
    let off = allocF64(outD.totalLen)
    if off < 0: return false
    outD.dataOff = off
    for i in 0 ..< ca.totalLen:
      let va = gF64Slab[ca.dataOff + i]
      for j in 0 ..< cb.totalLen:
        let vb = gF64Slab[cb.dataOff + j]
        let idx = off + i * cb.totalLen + j
        case opCode
        of 0: gF64Slab[idx] = va + vb
        of 1: gF64Slab[idx] = va - vb
        of 2: gF64Slab[idx] = va * vb
        of 3: gF64Slab[idx] = if va < vb: va else: vb
        else: gF64Slab[idx] = if va > vb: va else: vb
  else:
    let off = allocI32(outD.totalLen)
    if off < 0: return false
    outD.dataOff = off
    for i in 0 ..< ca.totalLen:
      let va = gI32Slab[ca.dataOff + i]
      for j in 0 ..< cb.totalLen:
        let vb = gI32Slab[cb.dataOff + j]
        let idx = off + i * cb.totalLen + j
        case opCode
        of 0: gI32Slab[idx] = va + vb
        of 1: gI32Slab[idx] = va - vb
        of 2: gI32Slab[idx] = va * vb
        of 3: gI32Slab[idx] = if va < vb: va else: vb
        else: gI32Slab[idx] = if va > vb: va else: vb
  return true

proc execGradeUp(a: ptr ArrayDesc; outD: var ArrayDesc): bool =
  var ca: ArrayDesc
  if not makeContiguous(a, ca): return false
  let n = if ca.rank == 0: 1'i32 else: ca.shape[0]
  let rowStride = ca.totalLen div n
  outD.rank = 1
  outD.shape = [n, 0, 0, 0]
  outD.strides = [1'i32, 0, 0, 0]
  outD.totalLen = n
  outD.dtype = dtI32
  let off = allocI32(n)
  if off < 0: return false
  outD.dataOff = off
  apl_iota_i32_simd(addr gI32Slab[off], n, 0)

  # Insertion/shell sort on indices comparing rows lexicographically
  var gap = n shr 1
  while gap > 0:
    for i in gap ..< n:
      let tmp = gI32Slab[off + i]
      var j = i
      while j >= gap:
        let prev = gI32Slab[off + j - gap]
        var less = false
        for c in 0 ..< rowStride:
          if ca.dtype == dtF64:
            let va = gF64Slab[ca.dataOff + tmp * rowStride + c]
            let vb = gF64Slab[ca.dataOff + prev * rowStride + c]
            if va != vb:
              less = va < vb
              break
          else:
            let va = gI32Slab[ca.dataOff + tmp * rowStride + c]
            let vb = gI32Slab[ca.dataOff + prev * rowStride + c]
            if va != vb:
              less = va < vb
              break
        if not less: break
        gI32Slab[off + j] = prev
        j -= gap
      gI32Slab[off + j] = tmp
    gap = gap shr 1
  return true

proc runProgram*(vm: var AplVM; prog: openArray[Insn]): bool =
  for pc in 0 ..< prog.len:
    let insn = prog[pc]
    inc vm.opsExecuted
    case insn.op
    of opPushScalarF64:
      let off = allocF64(1)
      if off < 0: return false
      gF64Slab[off] = insn.flt
      var d = ArrayDesc(rank: 0, shape: [1'i32, 0, 0, 0], strides: [1'i32, 0, 0, 0], totalLen: 1, dtype: dtF64, dataOff: off)
      if not pushDesc(vm, d): return false
    of opPushScalarI32:
      let off = allocI32(1)
      if off < 0: return false
      gI32Slab[off] = insn.imm0
      var d = ArrayDesc(rank: 0, shape: [1'i32, 0, 0, 0], strides: [1'i32, 0, 0, 0], totalLen: 1, dtype: dtI32, dataOff: off)
      if not pushDesc(vm, d): return false
    of opIotaF64:
      let n = insn.imm0
      let off = allocF64(n)
      if off < 0: return false
      apl_iota_f64_simd(addr gF64Slab[off], n, insn.flt)
      var d = ArrayDesc(rank: 1, shape: [n, 0, 0, 0], strides: [1'i32, 0, 0, 0], totalLen: n, dtype: dtF64, dataOff: off)
      if not pushDesc(vm, d): return false
    of opIotaI32:
      let n = insn.imm0
      let off = allocI32(n)
      if off < 0: return false
      apl_iota_i32_simd(addr gI32Slab[off], n, insn.imm1)
      var d = ArrayDesc(rank: 1, shape: [n, 0, 0, 0], strides: [1'i32, 0, 0, 0], totalLen: n, dtype: dtI32, dataOff: off)
      if not pushDesc(vm, d): return false
    of opReshape:
      var src, outD: ArrayDesc
      if not popDesc(vm, src): return false
      if not execReshape(addr src, insn.imm0, insn.imm1, insn.imm2, insn.imm3, 1, outD): return false
      if not pushDesc(vm, outD): return false
    of opTranspose:
      var src: ArrayDesc
      if not popDesc(vm, src): return false
      if not pushDesc(vm, transposeArray(addr src)): return false
    of opBinop:
      var a, b, outD: ArrayDesc
      if not popDesc(vm, b) or not popDesc(vm, a): return false
      if not execBinop(insn.imm0, addr a, addr b, outD): return false
      if not pushDesc(vm, outD): return false
    of opFoldLast:
      var a, outD: ArrayDesc
      if not popDesc(vm, a): return false
      if not execFoldLast(insn.imm0, addr a, outD): return false
      if not pushDesc(vm, outD): return false
    of opScanLast:
      var a, outD: ArrayDesc
      if not popDesc(vm, a): return false
      if not execScanLast(insn.imm0, addr a, outD): return false
      if not pushDesc(vm, outD): return false
    of opOuter:
      var a, b, outD: ArrayDesc
      if not popDesc(vm, b) or not popDesc(vm, a): return false
      if not execOuter(insn.imm0, addr a, addr b, outD): return false
      if not pushDesc(vm, outD): return false
    of opInnerMatmul:
      var a, b, ca, cb: ArrayDesc
      if not popDesc(vm, b) or not popDesc(vm, a): return false
      if a.rank != 2 or b.rank != 2 or a.shape[1] != b.shape[0]: return false
      if a.dtype != dtF64 or b.dtype != dtF64: return false
      if not makeContiguous(addr a, ca) or not makeContiguous(addr b, cb): return false
      let M = ca.shape[0]
      let K = ca.shape[1]
      let N = cb.shape[1]
      let off = allocF64(M * N)
      if off < 0: return false
      apl_matmul_f64_simd(addr gF64Slab[ca.dataOff], addr gF64Slab[cb.dataOff], addr gF64Slab[off], M, K, N)
      var outD = ArrayDesc(rank: 2, shape: [M, N, 0, 0], strides: [N, 1'i32, 0, 0], totalLen: M * N, dtype: dtF64, dataOff: off)
      if not pushDesc(vm, outD): return false
    of opGradeUp:
      var a, outD: ArrayDesc
      if not popDesc(vm, a): return false
      if not execGradeUp(addr a, outD): return false
      if not pushDesc(vm, outD): return false
    of opDup:
      if vm.sp <= 0: return false
      if not pushDesc(vm, vm.stack[vm.sp - 1]): return false
    of opSwap:
      if vm.sp < 2: return false
      let tmp = vm.stack[vm.sp - 1]
      vm.stack[vm.sp - 1] = vm.stack[vm.sp - 2]
      vm.stack[vm.sp - 2] = tmp
  return true
