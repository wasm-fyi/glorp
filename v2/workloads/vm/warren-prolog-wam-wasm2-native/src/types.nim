{.push checks: off.}

const
  HEAP_MAX*   = 8192'i32
  STK_BASE*   = 8192'i32
  STORE_SIZE* = 16384'i32
  TRAIL_SIZE* = 8192'i32
  PDL_SIZE*   = 2048'i32
  MAX_XREGS*  = 32
  MAX_CODE*   = 2048

type
  WamTag* = enum
    tagRef = 0
    tagStr = 1
    tagFnc = 2
    tagCon = 3
    tagInt = 4
    tagLis = 5

  WamCell* = object
    tag*: WamTag
    val*: int32

  WamMode* = enum
    wmRead = 0
    wmWrite = 1

  WamOpcode* = enum
    opNop = 0
    opPutVarX
    opPutVarY
    opPutValX
    opPutValY
    opPutUnsafeValY
    opPutCon
    opPutInt
    opPutStr
    opPutLis
    opPutVoid

    opGetVarX
    opGetVarY
    opGetValX
    opGetValY
    opGetCon
    opGetInt
    opGetStr
    opGetLis

    opUnifyVarX
    opUnifyVarY
    opUnifyValX
    opUnifyValY
    opUnifyLocalValX
    opUnifyLocalValY
    opUnifyCon
    opUnifyInt
    opUnifyVoid

    opAllocate
    opDeallocate
    opCall
    opExecute
    opProceed

    opTryMeElse
    opRetryMeElse
    opTrustMe
    opTry
    opRetry
    opTrust

    opNeckCut
    opGetLevel
    opCut
    opSwitchOnTerm

    # Arithmetic / comparison / solution collection builtins
    opBuiltinAdd
    opBuiltinSub
    opBuiltinNeq
    opBuiltinLt
    opBuiltinAbsDiffNeq
    opRecordSolution
    opFail
    opHalt

  WamInstr* = object
    op*: WamOpcode
    a*: int32
    b*: int32
    c*: int32
    d*: int32
    e*: int32

proc packFnc*(nameId: int32, arity: int32): int32 {.inline.} =
  (nameId shl 8) or (arity and 0xFF'i32)

proc fncArity*(packed: int32): int32 {.inline.} =
  packed and 0xFF'i32

proc fnv1a64U64*(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xFF'u64)
    acc *= 1099511628211'u64
  acc
