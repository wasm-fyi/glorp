# Cray-1 Vector Supercomputer Architecture State & Instruction Set
# Models:
#   - 8 x 64-element 64-bit Vector registers (V0..V7)
#   - Vector Length (VL, 1..64) and 64-bit Vector Mask (VM)
#   - 8 Scalar registers (S0..S7), 8 Address registers (A0..A7)
#   - 64 B-registers (Address backup) & 64 T-registers (Scalar backup)
#   - 16-bank interleaved 64-bit main memory (16,384 words = 128 KB)

const
  CRAY_NUM_VREGS* = 8
  CRAY_VLEN_MAX* = 64
  CRAY_MEM_WORDS* = 16384
  CRAY_MEM_MASK* = CRAY_MEM_WORDS - 1
  CRAY_NUM_BANKS* = 16

  # C SIMD/tail-call operation codes matching cray_simd.c
  CRAY_VOP_ADD* = 0'i32
  CRAY_VOP_SUB* = 1'i32
  CRAY_VOP_MADD_FMA* = 2'i32
  CRAY_VOP_MERGE* = 3'i32
  CRAY_VOP_COMPRESS* = 4'i32
  CRAY_VOP_XOR* = 5'i32
  CRAY_VOP_AND* = 6'i32
  CRAY_VOP_SHIFT* = 7'i32

type
  CrayFuncUnit* = enum
    fuControl = 0   # Scalar / Address / Branch / B&T transfer
    fuVAdd = 1      # Vector Integer/FP Add (chain latency 3)
    fuVShift = 2    # Vector Shift / Compress (chain latency 4)
    fuVLogical = 3  # Vector Logical / Mask Merge (chain latency 2)
    fuFpMul = 4     # Vector Multiply / FMA Chaining (chain latency 7)
    fuMem = 5       # Vector / Scalar Memory Port (chain latency 6, 16-bank conflicts)

  CrayOpcode* = enum
    opHalt = 0
    opSetA          # A[dst] = imm
    opAddA          # A[dst] = A[src1] + A[src2]
    opSetVL         # VL = clamp(A[src1], 1, 64)
    opStoreB        # B[imm] = A[src1]
    opLoadB         # A[dst] = B[imm]
    opSetS          # S[dst] = imm64
    opAddS          # S[dst] = S[src1] + S[src2]
    opMulS          # S[dst] = S[src1] * S[src2]
    opStoreT        # T[imm] = S[src1]
    opLoadT         # S[dst] = T[imm]
    opVLoadStride   # V[dst][k] = Mem[(A[src1] + k * A[src2]) & mask]
    opVStoreStride  # Mem[(A[src1] + k * A[src2]) & mask] = V[dst][k]
    opVGatherIdx    # V[dst][k] = Mem[(A[src1] + V[src2][k]) & mask]
    opVScatterIdx   # Mem[(A[src1] + V[src2][k]) & mask] = V[dst][k]
    opVAdd          # V[dst] = V[src1] + V[src2]
    opVSub          # V[dst] = V[src1] - V[src2]
    opVMaddS        # V[dst] = S[imm] * V[src1] + V[src2] (relaxed-SIMD FMA)
    opVShiftL       # V[dst] = V[src1] << A[src2]
    opVShiftR       # V[dst] = V[src1] >> A[src2]
    opVAnd          # V[dst] = V[src1] and V[src2]
    opVXor          # V[dst] = V[src1] xor V[src2]
    opVTestGtS      # VM bit k = (int64(V[src1][k]) > int64(S[src2]))
    opVMerge        # V[dst] = VM ? V[src1] : V[src2] (relaxed_laneselect)
    opVCompress     # V[dst] = compress(V[src1], VM), A[src2] = count (relaxed_swizzle)
    opVIota         # V[dst][k] = prefix count of VM bits < k (or k if bit set)
    opVReduceSum    # S[dst] = sum_{k=0..VL-1} V[src1][k]
    opAddMemS       # Mem[A[src1] & mask] += S[src2]
    opBranchZ       # if A[dst] == 0: pc = imm
    opLoopDecNZ     # A[dst] -= 1; if A[dst] > 0: pc = imm

  CrayInsn* = object
    op*: CrayOpcode
    dst*: uint8
    src1*: uint8
    src2*: uint8
    imm*: int32

  CrayChainUnitState* = object
    busyUntil*: uint32
    lastDestV*: int8

  CrayCpu* = object
    # Vector & Scalar Architectural State
    v*: array[CRAY_NUM_VREGS, array[CRAY_VLEN_MAX, uint64]]
    s*: array[8, uint64]
    a*: array[8, int32]
    b*: array[64, int32]
    t*: array[64, uint64]
    vl*: int32
    vm*: uint64
    pc*: int32

    # 16-bank Interleaved Main Memory
    mem*: array[CRAY_MEM_WORDS, uint64]
    bankBusyUntil*: array[CRAY_NUM_BANKS, uint32]

    # Functional-Unit Chaining & Timing Model
    currentCycle*: uint32
    unitState*: array[6, CrayChainUnitState]
    vChainReady*: array[CRAY_NUM_VREGS, uint32]   # Element 0 chain-slot cycle
    vFullReady*: array[CRAY_NUM_VREGS, uint32]    # Full vector drain cycle
    vWriterUnit*: array[CRAY_NUM_VREGS, int8]     # Producing unit (-1 if idle)
    vChainedUsed*: array[CRAY_NUM_VREGS, uint8]   # 1 if already chained once

    # Telemetry Counters
    totalCycles*: uint64
    totalInsns*: uint64
    chainedIssues*: uint64
    missedChainStalls*: uint64
    bankConflicts*: uint64
    totalVecElements*: uint64

proc initCrayCpu*(cpu: var CrayCpu) =
  for r in 0 ..< CRAY_NUM_VREGS:
    for k in 0 ..< CRAY_VLEN_MAX:
      cpu.v[r][k] = 0'u64
    cpu.vChainReady[r] = 0'u32
    cpu.vFullReady[r] = 0'u32
    cpu.vWriterUnit[r] = -1'i8
    cpu.vChainedUsed[r] = 0'u8
  for i in 0 ..< 8:
    cpu.s[i] = 0'u64
    cpu.a[i] = 0'i32
  for i in 0 ..< 64:
    cpu.b[i] = 0'i32
    cpu.t[i] = 0'u64
  for i in 0 ..< CRAY_MEM_WORDS:
    cpu.mem[i] = 0'u64
  for i in 0 ..< CRAY_NUM_BANKS:
    cpu.bankBusyUntil[i] = 0'u32
  for u in 0 ..< 6:
    cpu.unitState[u].busyUntil = 0'u32
    cpu.unitState[u].lastDestV = -1'i8
  cpu.vl = 64'i32
  cpu.vm = 0'u64
  cpu.pc = 0'i32
  cpu.currentCycle = 0'u32
  cpu.totalCycles = 0'u64
  cpu.totalInsns = 0'u64
  cpu.chainedIssues = 0'u64
  cpu.missedChainStalls = 0'u64
  cpu.bankConflicts = 0'u64
  cpu.totalVecElements = 0'u64
