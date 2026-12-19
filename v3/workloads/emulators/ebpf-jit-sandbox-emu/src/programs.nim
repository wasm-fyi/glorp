# eBPF Programs (Valid XDP Classifier + Tail-Call Telemetry + Negative Verifier Suite)
# and Deterministic Synthetic Ethernet/IPv4/TCP/UDP/ICMP Packet Stream

import ebpf_isa

const
  PKT_COUNT* = 256
  PKT_LEN* = 64

type
  ProgBuf* = object
    insns*: array[BPF_MAX_INSNS, BpfInsn]
    len*: int32

proc emit(p: var ProgBuf, code: uint8, dst = 0, src = 0, off: int16 = 0'i16, imm: int32 = 0'i32) {.inline.} =
  p.insns[p.len] = bpfInsn(code, dst, src, off, imm)
  p.len += 1'i32

proc patchOff(p: var ProgBuf, idx: int32, target: int32) {.inline.} =
  p.insns[idx].off = int16(target - idx - 1'i32)

# Program 0: XDP L3/L4 Classifier + Token-Bucket Hash Map + Tail-Call to Program 1
proc buildXdpClassifierProg*(p: var ProgBuf) =
  p.len = 0'i32
  # R6 = R1 (save xdp_md ctx)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 6, src = 1)
  # R2 = ctx->data, R3 = ctx->data_end
  p.emit(BPF_LDX or BPF_MEM or BPF_W, dst = 2, src = 1, off = 0)
  p.emit(BPF_LDX or BPF_MEM or BPF_W, dst = 3, src = 1, off = 4)
  # R7 = R2 (pkt base), R4 = R2 + 34
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 7, src = 2)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 4, src = 2)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 4, imm = 34)
  let jBounds = p.len
  p.emit(BPF_JMP or BPF_JGT or BPF_X, dst = 4, src = 3) # if data+34 > data_end -> pass

  # Check EtherType == 0x0800 (0x0008 LE)
  p.emit(BPF_LDX or BPF_MEM or BPF_H, dst = 4, src = 7, off = 12)
  let jEth = p.len
  p.emit(BPF_JMP or BPF_JNE or BPF_K, dst = 4, imm = 0x0008)

  # R8 = IP proto (pkt[23]), R9 = SrcIP (pkt[26..29])
  p.emit(BPF_LDX or BPF_MEM or BPF_B, dst = 8, src = 7, off = 23)
  p.emit(BPF_LDX or BPF_MEM or BPF_W, dst = 9, src = 7, off = 26)

  # Flow key = (R9 << 8) | R8 -> store at [R10 - 8]
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 4, src = 9)
  p.emit(BPF_ALU64 or BPF_LSH or BPF_K, dst = 4, imm = 8)
  p.emit(BPF_ALU64 or BPF_OR or BPF_X, dst = 4, src = 8)
  p.emit(BPF_STX or BPF_MEM or BPF_DW, dst = 10, src = 4, off = -8)

  # bpf_map_lookup_elem(map=1, keyPtr=R10-8)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 1, imm = 1)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 2, src = 10)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 2, imm = -8)
  p.emit(BPF_JMP or BPF_CALL, imm = BPF_FUNC_map_lookup_elem)

  let jNull = p.len
  p.emit(BPF_JMP or BPF_JEQ or BPF_K, dst = 0, imm = 0)

  # Flow hit: increment packets [R0+16], decrement tokens [R0+0]
  p.emit(BPF_LDX or BPF_MEM or BPF_DW, dst = 2, src = 0, off = 16)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 2, imm = 1)
  p.emit(BPF_STX or BPF_MEM or BPF_DW, dst = 0, src = 2, off = 16)

  p.emit(BPF_LDX or BPF_MEM or BPF_DW, dst = 3, src = 0, off = 0)
  p.emit(BPF_ALU64 or BPF_SUB or BPF_K, dst = 3, imm = 1)
  p.emit(BPF_STX or BPF_MEM or BPF_DW, dst = 0, src = 3, off = 0)
  let jRate = p.len
  p.emit(BPF_JMP or BPF_JSLT or BPF_K, dst = 3, imm = 0) # if tokens < 0 -> drop

  let jSkipInsert = p.len
  p.emit(BPF_JMP or BPF_JA)

  # lbl_insert: initialize FlowValue at [R10 - 40 .. R10 - 16]
  let lblInsert = p.len
  p.patchOff(jNull, lblInsert)
  p.emit(BPF_ST or BPF_MEM or BPF_DW, dst = 10, off = -40, imm = 3)   # tokens = 3
  p.emit(BPF_ST or BPF_MEM or BPF_DW, dst = 10, off = -32, imm = 100) # lastTs
  p.emit(BPF_ST or BPF_MEM or BPF_DW, dst = 10, off = -24, imm = 1)   # packets
  p.emit(BPF_ST or BPF_MEM or BPF_DW, dst = 10, off = -16, imm = 64)  # bytes
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 1, imm = 1)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 2, src = 10)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 2, imm = -8)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 3, src = 10)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 3, imm = -40)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 4, imm = 0)
  p.emit(BPF_JMP or BPF_CALL, imm = BPF_FUNC_map_update_elem)

  # lbl_tail_check: TCP (6) or UDP (17) -> tail call prog 1
  let lblTailCheck = p.len
  p.patchOff(jSkipInsert, lblTailCheck)
  let jTcp = p.len
  p.emit(BPF_JMP or BPF_JEQ or BPF_K, dst = 8, imm = 6)
  let jNotUdp = p.len
  p.emit(BPF_JMP or BPF_JNE or BPF_K, dst = 8, imm = 17)

  let lblTail = p.len
  p.patchOff(jTcp, lblTail)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 1, src = 6)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 2, imm = 0)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 3, imm = 0)
  p.emit(BPF_JMP or BPF_CALL, imm = BPF_FUNC_tail_call)

  # lbl_pass:
  let lblPass = p.len
  p.patchOff(jBounds, lblPass)
  p.patchOff(jEth, lblPass)
  p.patchOff(jNotUdp, lblPass)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 0, imm = int32(XDP_PASS))
  p.emit(BPF_JMP or BPF_EXIT)

  # lbl_drop:
  let lblDrop = p.len
  p.patchOff(jRate, lblDrop)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 0, imm = int32(XDP_DROP))
  p.emit(BPF_JMP or BPF_EXIT)

# Program 1: Tail-Call Target — L4 Port Filter + Relaxed-SIMD Classifier + Ring-Buffer Telemetry
proc buildL4TelemetryProg*(p: var ProgBuf) =
  p.len = 0'i32
  p.emit(BPF_LDX or BPF_MEM or BPF_W, dst = 2, src = 1, off = 0)
  p.emit(BPF_LDX or BPF_MEM or BPF_W, dst = 3, src = 1, off = 4)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 7, src = 2)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 4, src = 2)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 4, imm = 54)
  let jBounds = p.len
  p.emit(BPF_JMP or BPF_JGT or BPF_X, dst = 4, src = 3)

  # R8 = DstPort (pkt[36..37])
  p.emit(BPF_LDX or BPF_MEM or BPF_H, dst = 8, src = 7, off = 36)
  p.emit(BPF_STX or BPF_MEM or BPF_DW, dst = 10, src = 8, off = -24)
  p.emit(BPF_ST or BPF_MEM or BPF_DW, dst = 10, off = -16, imm = 0)
  p.emit(BPF_ST or BPF_MEM or BPF_DW, dst = 10, off = -8, imm = 0)

  # Call relaxed-SIMD classifier: R1 = pkt, R2 = 64, R3 = R10 - 16
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 1, src = 7)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 2, imm = 64)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 3, src = 10)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 3, imm = -16)
  p.emit(BPF_JMP or BPF_CALL, imm = BPF_FUNC_simd_classify)

  # R6 = R0; store telemetry record [R10 - 32] = R6, emit 32B to ringbuf
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 6, src = 0)
  p.emit(BPF_STX or BPF_MEM or BPF_DW, dst = 10, src = 6, off = -32)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 1, imm = 0)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 2, src = 10)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 2, imm = -32)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 3, imm = 32)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 4, imm = 0)
  p.emit(BPF_JMP or BPF_CALL, imm = BPF_FUNC_ringbuf_output)

  # Check high_risk = (R6 >> 32) != 0 -> XDP_DROP
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 4, src = 6)
  p.emit(BPF_ALU64 or BPF_RSH or BPF_K, dst = 4, imm = 32)
  let jRisk = p.len
  p.emit(BPF_JMP or BPF_JNE or BPF_K, dst = 4, imm = 0)

  # If HTTPS (443 BE = 0xBB01 LE) -> XDP_TX
  let jHttps = p.len
  p.emit(BPF_JMP or BPF_JEQ or BPF_K, dst = 8, imm = 0xBB01)

  # lbl_pass:
  let lblPass = p.len
  p.patchOff(jBounds, lblPass)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 0, imm = int32(XDP_PASS))
  p.emit(BPF_JMP or BPF_EXIT)

  let lblDrop = p.len
  p.patchOff(jRisk, lblDrop)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 0, imm = int32(XDP_DROP))
  p.emit(BPF_JMP or BPF_EXIT)

  let lblTx = p.len
  p.patchOff(jHttps, lblTx)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 0, imm = int32(XDP_TX))
  p.emit(BPF_JMP or BPF_EXIT)

# Adversarial Invalid Programs for Static Verifier Audit
proc buildBadCycleProg*(p: var ProgBuf) =
  p.len = 0'i32
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 0, imm = 0)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 0, imm = 1)
  p.emit(BPF_JMP or BPF_JA, off = -2'i16) # backward cycle!
  p.emit(BPF_JMP or BPF_EXIT)

proc buildBadPktOobProg*(p: var ProgBuf) =
  p.len = 0'i32
  p.emit(BPF_LDX or BPF_MEM or BPF_W, dst = 2, src = 1, off = 0)
  # Missing data_end bounds check before reading pkt[20]!
  p.emit(BPF_LDX or BPF_MEM or BPF_W, dst = 0, src = 2, off = 20)
  p.emit(BPF_JMP or BPF_EXIT)

proc buildBadUninitRegProg*(p: var ProgBuf) =
  p.len = 0'i32
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 0, src = 7) # R7 uninitialized!
  p.emit(BPF_JMP or BPF_EXIT)

proc buildBadStackOobProg*(p: var ProgBuf) =
  p.len = 0'i32
  p.emit(BPF_ST or BPF_MEM or BPF_DW, dst = 10, off = -520, imm = 1) # < -512!
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 0, imm = 0)
  p.emit(BPF_JMP or BPF_EXIT)

proc buildBadMapNullProg*(p: var ProgBuf) =
  p.len = 0'i32
  p.emit(BPF_ST or BPF_MEM or BPF_DW, dst = 10, off = -8, imm = 42)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_K, dst = 1, imm = 1)
  p.emit(BPF_ALU64 or BPF_MOV or BPF_X, dst = 2, src = 10)
  p.emit(BPF_ALU64 or BPF_ADD or BPF_K, dst = 2, imm = -8)
  p.emit(BPF_JMP or BPF_CALL, imm = BPF_FUNC_map_lookup_elem)
  # Dereference R0 directly without NULL check!
  p.emit(BPF_LDX or BPF_MEM or BPF_DW, dst = 0, src = 0, off = 0)
  p.emit(BPF_JMP or BPF_EXIT)

# Synthesize 256 deterministic 64-byte Ethernet + IPv4 + TCP/UDP/ICMP packets
proc generatePackets*(pkts: var array[PKT_COUNT, array[PKT_LEN, uint8]]) =
  var rng = 0xCAFEBABE'u32
  for i in 0 ..< PKT_COUNT:
    rng = rng * 1664525'u32 + 1013904223'u32
    for b in 0 ..< PKT_LEN:
      pkts[i][b] = uint8((rng shr ((b and 3) * 8)) and 0xFF'u32)

    # Ethernet header: EtherType = 0x0800 (IPv4) for 90% of packets, 0x0806 (ARP) for 10%
    if (i mod 10) == 9:
      pkts[i][12] = 0x08'u8; pkts[i][13] = 0x06'u8
    else:
      pkts[i][12] = 0x08'u8; pkts[i][13] = 0x00'u8

    # IPv4 header
    pkts[i][14] = 0x45'u8 # version=4, IHL=5
    pkts[i][22] = 64'u8   # TTL
    let protoChoice = i mod 5
    pkts[i][23] = if protoChoice == 0 or protoChoice == 1 or protoChoice == 2: 6'u8 # TCP
                  elif protoChoice == 3: 17'u8 # UDP
                  else: 1'u8                   # ICMP

    # SrcIP: 16 distinct flows in 10.0.0.x so token bucket triggers hits + drops
    pkts[i][26] = 10'u8
    pkts[i][27] = 0'u8
    pkts[i][28] = 0'u8
    pkts[i][29] = uint8((i and 15) + 1)

    # DstIP: 192.168.1.x
    pkts[i][30] = 192'u8; pkts[i][31] = 168'u8; pkts[i][32] = 1'u8; pkts[i][33] = uint8(i and 7)

    # L4 Ports (big endian)
    let sport = if (i and 3) == 0: 80'u16 else: uint16(1024 + (i * 13))
    let dport = case (i mod 6)
      of 0: 443'u16
      of 1: 80'u16
      of 2: 23'u16   # high-risk telnet
      of 3: 445'u16  # high-risk SMB
      of 4: 53'u16
      else: 8080'u16
    pkts[i][34] = uint8(sport shr 8); pkts[i][35] = uint8(sport and 0xFF'u16)
    pkts[i][36] = uint8(dport shr 8); pkts[i][37] = uint8(dport and 0xFF'u16)

    # TCP flags at byte 47 (SYN=0x02, ACK=0x10)
    pkts[i][47] = if (i and 7) == 0: 0x02'u8 else: 0x10'u8
