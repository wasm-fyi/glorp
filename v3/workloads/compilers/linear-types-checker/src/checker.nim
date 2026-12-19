import session_ir

proc linGcReset() {.importc: "lin_gc_reset", cdecl.}
proc linAllocRes(qual: int32, protoKind: int32): int32 {.importc: "lin_alloc_res", cdecl.}
proc linCtxSaveA() {.importc: "lin_ctx_save_a", cdecl.}
proc linCtxSaveBAndRestoreA() {.importc: "lin_ctx_save_b_and_restore_a", cdecl.}
proc linExecStep(resId: int32, op: int32, pc: int32): int32 {.importc: "lin_exec_step", cdecl.}
proc linCheckBranchJoin(): int32 {.importc: "lin_check_branch_join", cdecl.}
proc linCheckScopeEnd(): int32 {.importc: "lin_check_scope_end", cdecl.}
proc linDiagHash(): int32 {.importc: "lin_diag_hash", cdecl.}

proc checkProgram*(prog: LinProgram): uint64 =
  linGcReset()
  var resMap: array[8, int32]
  var errCode: int32 = 0
  var i: int32 = 0
  while i < prog.len:
    let st = prog.steps[i]
    case st.op
    of opAlloc:
      resMap[st.resSlot] = linAllocRes(ord(st.qual).int32, ord(st.proto).int32)
    of opSend, opRecv, opWrite, opClose, opCapture:
      let rc = linExecStep(resMap[st.resSlot], ord(st.op).int32, st.pc)
      if rc < 0 and errCode == 0:
        errCode = rc
    of opBranchStart:
      linCtxSaveA()
    of opBranchElse:
      linCtxSaveBAndRestoreA()
    of opBranchJoin:
      let jc = linCheckBranchJoin()
      if jc < 0 and errCode == 0:
        errCode = jc
    i += 1

  let endRc = linCheckScopeEnd()
  if endRc < 0 and errCode == 0:
    errCode = endRc

  let dh = uint32(linDiagHash())
  let ec = uint32(errCode)
  result = (uint64(ec) shl 32) or uint64(dh)
