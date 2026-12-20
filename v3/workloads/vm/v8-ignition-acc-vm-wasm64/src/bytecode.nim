type
  IgnitionOp* = enum
    opNop = 0
    # Accumulator & register transfers
    opLdaZero
    opLdaSmi
    opLdaTrue
    opLdaFalse
    opLdaNull
    opLdaUndefined
    opLdar       # acc = reg[a]
    opStar       # reg[a] = acc
    opMov        # reg[b] = reg[a]

    # Object / Array / IC property ops
    opCreateEmptyObj     # acc = new {}
    opCreateObjWithProto # acc = Object.create(reg[a])
    opCloneObj           # acc = clone(reg[a]) via SIMD slot copy
    opCreateArray        # acc = new Array(imm)
    opLdaNamedProperty   # acc = reg[a].prop[b] (ic slot = c)
    opStaNamedProperty   # reg[a].prop[b] = acc (ic slot = c)
    opLdaKeyedProperty   # acc = reg[a][acc]
    opStaKeyedProperty   # reg[a][reg[b]] = acc
    opDeleteProperty     # acc = delete reg[a].prop[b]
    opArrayLen           # acc = reg[a].length

    # Accumulator arithmetic & bitwise ops (V8 Ignition convention: acc = reg[a] <op> acc)
    opAdd
    opSub
    opMul
    opDiv
    opMod
    opBitAnd
    opBitOr
    opBitXor
    opShiftLeft
    opShiftRight
    opAddSmi     # acc = acc + imm
    opMulSmi     # acc = acc * imm
    opInc        # acc = acc + 1
    opDec        # acc = acc - 1
    opNegate     # acc = -acc

    # Comparisons (set acc to vkBool)
    opTestEqual              # acc = (reg[a] == acc)
    opTestLessThan           # acc = (reg[a] < acc)
    opTestLessThanOrEqual    # acc = (reg[a] <= acc)
    opTestGreaterThan        # acc = (reg[a] > acc)
    opTestNotNull            # acc = (acc != null && acc != undefined)

    # Control flow & calls
    opJump                   # pc = a
    opJumpIfTrue             # if truthy(acc): pc = a
    opJumpIfFalse            # if !truthy(acc): pc = a
    opCallFunc               # acc = call funcId=a with args reg[b .. b+c-1]
    opReturn                 # return acc

  IgnitionInsn* = object
    op*: IgnitionOp
    a*: uint32
    b*: uint32
    c*: uint32
    imm*: int64

  FuncDesc* = object
    funcId*: uint32
    codeStart*: uint32
    codeLen*: uint32
    argCount*: uint32
    regCount*: uint32

const
  MAX_BYTECODE* = 4096
  MAX_FUNCS*    = 32

type
  BytecodeImage* = object
    code*: array[MAX_BYTECODE, IgnitionInsn]
    codeLen*: uint32
    funcs*: array[MAX_FUNCS, FuncDesc]
    funcCount*: uint32

proc imageReset*(img: var BytecodeImage) =
  img.codeLen = 0
  img.funcCount = 0

proc beginFunc*(img: var BytecodeImage, argCount: uint32, regCount: uint32): uint32 =
  let id = img.funcCount
  inc img.funcCount
  img.funcs[id].funcId = id
  img.funcs[id].codeStart = img.codeLen
  img.funcs[id].codeLen = 0
  img.funcs[id].argCount = argCount
  img.funcs[id].regCount = regCount
  return id

proc endFunc*(img: var BytecodeImage, funcId: uint32) =
  img.funcs[funcId].codeLen = img.codeLen - img.funcs[funcId].codeStart

proc emit*(img: var BytecodeImage, funcId: uint32, op: IgnitionOp, a: uint32 = 0, b: uint32 = 0, c: uint32 = 0, imm: int64 = 0): uint32 =
  let absPc = img.codeLen
  inc img.codeLen
  let relPc = absPc - img.funcs[funcId].codeStart
  img.code[absPc] = IgnitionInsn(op: op, a: a, b: b, c: c, imm: imm)
  return relPc

proc patchJump*(img: var BytecodeImage, funcId: uint32, relJumpPc: uint32, relTargetPc: uint32) =
  let absPc = img.funcs[funcId].codeStart + relJumpPc
  img.code[absPc].a = relTargetPc
