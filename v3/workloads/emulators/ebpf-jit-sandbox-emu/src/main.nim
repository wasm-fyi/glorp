# eBPF Sandbox VM & Static Verifier Benchmark Entry Point
import ebpf_isa, verifier, maps, programs

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc wasmTrap() {.importc: "__builtin_trap", nodecl, noreturn.}
proc ebpf_vm_run_tail(vm: ptr BpfVmState, insns: ptr BpfInsn, count: int32): uint64 {.importc, cdecl.}

var
  gSandbox: BpfSandbox
  gVm: BpfVmState
  gProgXdp: ProgBuf
  gProgL4: ProgBuf
  gBadProg: ProgBuf
  gPackets: array[PKT_COUNT, array[PKT_LEN, uint8]]
  gVerdicts: array[PKT_COUNT, uint64]

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()
  initSandbox(gSandbox)
  generatePackets(gPackets)

  buildXdpClassifierProg(gProgXdp)
  buildL4TelemetryProg(gProgL4)

  # 1. Verify valid programs with static CFG DAG + Abstract-Interpretation verifier
  let repXdp = verifyBpfProgram(cast[ptr UncheckedArray[BpfInsn]](addr gProgXdp.insns[0]), gProgXdp.len)
  if repXdp.err != verOk:
    wasmTrap()
  let repL4 = verifyBpfProgram(cast[ptr UncheckedArray[BpfInsn]](addr gProgL4.insns[0]), gProgL4.len)
  if repL4.err != verOk:
    wasmTrap()

  # 2. Audit negative verifier test suite (must reject each unsafe program with exact reason)
  var verifierAudit = 0'u64
  buildBadCycleProg(gBadProg)
  let rCycle = verifyBpfProgram(cast[ptr UncheckedArray[BpfInsn]](addr gBadProg.insns[0]), gBadProg.len)
  if rCycle.err != verCfgCycle: wasmTrap()
  verifierAudit = (verifierAudit shl 8) or uint64(ord(rCycle.err))

  buildBadPktOobProg(gBadProg)
  let rPkt = verifyBpfProgram(cast[ptr UncheckedArray[BpfInsn]](addr gBadProg.insns[0]), gBadProg.len)
  if rPkt.err != verPktOob: wasmTrap()
  verifierAudit = (verifierAudit shl 8) or uint64(ord(rPkt.err))

  buildBadUninitRegProg(gBadProg)
  let rUninit = verifyBpfProgram(cast[ptr UncheckedArray[BpfInsn]](addr gBadProg.insns[0]), gBadProg.len)
  if rUninit.err != verUninitReg: wasmTrap()
  verifierAudit = (verifierAudit shl 8) or uint64(ord(rUninit.err))

  buildBadStackOobProg(gBadProg)
  let rStack = verifyBpfProgram(cast[ptr UncheckedArray[BpfInsn]](addr gBadProg.insns[0]), gBadProg.len)
  if rStack.err != verStackOob: wasmTrap()
  verifierAudit = (verifierAudit shl 8) or uint64(ord(rStack.err))

  buildBadMapNullProg(gBadProg)
  let rMap = verifyBpfProgram(cast[ptr UncheckedArray[BpfInsn]](addr gBadProg.insns[0]), gBadProg.len)
  if rMap.err != verMapNullDeref: wasmTrap()
  verifierAudit = (verifierAudit shl 8) or uint64(ord(rMap.err))

  # Register verified tail-call target in PROG_ARRAY[0]
  gSandbox.progArray[0] = ProgSlot(
    insns: addr gProgL4.insns[0],
    count: gProgL4.len,
    verified: 1'u32
  )

  # 3. Execute verified XDP + Tail-Call + Ring-Buffer pipeline across 256 packets
  var totalInsnsExec = 0'u64
  var totalTailCalls = 0'u64
  for i in 0 ..< PKT_COUNT:
    let pktPtr = cast[uint32](addr gPackets[i][0])
    gVm.xdpMd.data = pktPtr
    gVm.xdpMd.dataEnd = pktPtr + uint32(PKT_LEN)
    gVm.ctxPtr = addr gSandbox
    let verdict = ebpf_vm_run_tail(addr gVm, addr gProgXdp.insns[0], gProgXdp.len)
    if gVm.trapped != 0'u32:
      wasmTrap()
    gVerdicts[i] = verdict
    if verdict < uint64(BPF_ARRAY_SLOTS):
      gSandbox.arrayMap[verdict] += 1'u64
    totalInsnsExec += uint64(gVm.insnsExecuted)
    totalTailCalls += uint64(gVm.tailCalls)

  if totalTailCalls == 0'u64 or gSandbox.ringEvents == 0'u64:
    wasmTrap()

  let hVerdicts = XXH64(addr gVerdicts[0], csize_t(sizeof(gVerdicts)), 0xEB0F0001'u64)
  let hHash = XXH64(addr gSandbox.hashMap[0], csize_t(sizeof(gSandbox.hashMap)), hVerdicts)
  let hArr = XXH64(addr gSandbox.arrayMap[0], csize_t(sizeof(gSandbox.arrayMap)), hHash)
  let hRing = XXH64(addr gSandbox.ringBuf[0], csize_t(sizeof(gSandbox.ringBuf)), hArr)

  let telemetry = verifierAudit xor (uint64(repXdp.insnsWalked) shl 11) xor
                  (uint64(repL4.insnsWalked) shl 19) xor (totalInsnsExec shl 5) xor
                  (totalTailCalls shl 29) xor (gSandbox.ringEvents shl 37)
  return hRing xor telemetry
