{.pragma: compileTime.}

import panicoverride
{.compile: "panicoverride.nim".}

proc tsMemReset() {.importc: "ts_mem_reset", cdecl.}
proc tsMemWritePkt(pktIdx: int32, userPtr: pointer) {.importc: "ts_mem_write_pkt", cdecl.}
proc tsMemReadPkt(pktIdx: int32, userPtr: pointer) {.importc: "ts_mem_read_pkt", cdecl.}
proc tsMemVerifySync(numPkts: int32): int32 {.importc: "ts_mem_verify_sync", cdecl.}

proc tsRelaxedUnpackPcr4(pcrBytes: pointer): uint64 {.importc: "ts_relaxed_unpack_pcr4", cdecl.}
proc tsRelaxedFoldPacketHdr(pkt: pointer): uint64 {.importc: "ts_relaxed_fold_packet_hdr", cdecl.}
proc xxh64(input: pointer, length: uint, seed: uint64): uint64 {.importc: "XXH64", cdecl.}

const
  TS_PKT_SIZE = 188
  TS_SYNC_BYTE = 0x47'u8
  PID_PAT = 0x0000'u16
  PID_PMT = 0x0100'u16
  PID_VIDEO = 0x0101'u16
  PID_AUDIO = 0x0102'u16

# ISO/IEC 13818-1 MPEG-2 PSI CRC32 (MSB-first polynomial 0x04C11DB7, init 0xFFFFFFFF, no final XOR)
proc mpeg2Crc32(data: openArray[uint8]): uint32 =
  var crc = 0xFFFFFFFF'u32
  for b in data:
    crc = crc xor (uint32(b) shl 24)
    for _ in 0 ..< 8:
      if (crc and 0x80000000'u32) != 0'u32:
        crc = (crc shl 1) xor 0x04C11DB7'u32
      else:
        crc = crc shl 1
  crc

proc writePcr6(dst: var openArray[uint8], off: int, base33: uint64, ext9: uint16) =
  let b = base33 and 0x1FFFFFFFF'u64
  let e = ext9 and 0x1FF'u16
  dst[off + 0] = uint8((b shr 25) and 0xFF'u64)
  dst[off + 1] = uint8((b shr 17) and 0xFF'u64)
  dst[off + 2] = uint8((b shr 9) and 0xFF'u64)
  dst[off + 3] = uint8((b shr 1) and 0xFF'u64)
  dst[off + 4] = uint8(((b and 1'u64) shl 7) or 0x7E'u64 or uint64((e shr 8) and 1'u16))
  dst[off + 5] = uint8(e and 0xFF'u16)

proc writePsiPacket(pkt: var array[TS_PKT_SIZE, uint8], pid: uint16, cc: uint8, section: openArray[uint8]) =
  for i in 0 ..< TS_PKT_SIZE:
    pkt[i] = 0xFF'u8
  pkt[0] = TS_SYNC_BYTE
  pkt[1] = 0x40'u8 or uint8((pid shr 8) and 0x1F'u16) # PUSI = 1
  pkt[2] = uint8(pid and 0xFF'u16)
  pkt[3] = 0x10'u8 or (cc and 0x0F'u8) # payload only
  pkt[4] = 0x00'u8 # pointer_field = 0
  for i in 0 ..< section.len:
    pkt[5 + i] = section[i]
  let crc = mpeg2Crc32(section)
  let cOff = 5 + section.len
  pkt[cOff + 0] = uint8((crc shr 24) and 0xFF'u32)
  pkt[cOff + 1] = uint8((crc shr 16) and 0xFF'u32)
  pkt[cOff + 2] = uint8((crc shr 8) and 0xFF'u32)
  pkt[cOff + 3] = uint8(crc and 0xFF'u32)

proc buildPatSection(sec: var array[12, uint8], tsid: uint16, progNum: uint16, pmtPid: uint16) =
  sec[0] = 0x00'u8 # table_id = PAT
  # section_syntax_indicator=1, '0', '11', section_length = 9 + 4 = 13 (0x0D) -> 0xB00D
  sec[1] = 0xB0'u8
  sec[2] = 0x0D'u8
  sec[3] = uint8(tsid shr 8)
  sec[4] = uint8(tsid and 0xFF'u16)
  sec[5] = 0xC1'u8 # current_next = 1
  sec[6] = 0x00'u8 # section_number
  sec[7] = 0x00'u8 # last_section_number
  sec[8] = uint8(progNum shr 8)
  sec[9] = uint8(progNum and 0xFF'u16)
  sec[10] = 0xE0'u8 or uint8((pmtPid shr 8) and 0x1F'u16)
  sec[11] = uint8(pmtPid and 0xFF'u16)

proc buildPmtSection(sec: var array[22, uint8], progNum: uint16, pcrPid: uint16, vidPid: uint16, audPid: uint16) =
  sec[0] = 0x02'u8 # table_id = PMT
  # section_length = 19 + 4 = 23 (0x17) -> 0xB017
  sec[1] = 0xB0'u8
  sec[2] = 0x17'u8
  sec[3] = uint8(progNum shr 8)
  sec[4] = uint8(progNum and 0xFF'u16)
  sec[5] = 0xC1'u8
  sec[6] = 0x00'u8
  sec[7] = 0x00'u8
  sec[8] = 0xE0'u8 or uint8((pcrPid shr 8) and 0x1F'u16)
  sec[9] = uint8(pcrPid and 0xFF'u16)
  sec[10] = 0xF0'u8
  sec[11] = 0x00'u8 # program_info_length = 0
  # Stream 1: H.264 video (0x1B)
  sec[12] = 0x1B'u8
  sec[13] = 0xE0'u8 or uint8((vidPid shr 8) and 0x1F'u16)
  sec[14] = uint8(vidPid and 0xFF'u16)
  sec[15] = 0xF0'u8
  sec[16] = 0x00'u8
  # Stream 2: AAC audio (0x0F)
  sec[17] = 0x0F'u8
  sec[18] = 0xE0'u8 or uint8((audPid shr 8) and 0x1F'u16)
  sec[19] = uint8(audPid and 0xFF'u16)
  sec[20] = 0xF0'u8
  sec[21] = 0x00'u8

proc writePesHeader(dst: var openArray[uint8], streamId: uint8, pesLen: uint16, pts: uint64): int =
  dst[0] = 0x00'u8
  dst[1] = 0x00'u8
  dst[2] = 0x01'u8
  dst[3] = streamId
  let totalPesLen = pesLen + 8'u16
  dst[4] = uint8(totalPesLen shr 8)
  dst[5] = uint8(totalPesLen and 0xFF'u16)
  dst[6] = 0x80'u8
  dst[7] = 0x80'u8 # PTS_DTS_flags = 10 (PTS only)
  dst[8] = 0x05'u8 # PES_header_data_length = 5
  dst[9]  = uint8(0x21'u64 or (((pts shr 30) and 0x07'u64) shl 1))
  dst[10] = uint8((pts shr 22) and 0xFF'u64)
  dst[11] = uint8(0x01'u64 or (((pts shr 15) and 0x7F'u64) shl 1))
  dst[12] = uint8((pts shr 7) and 0xFF'u64)
  dst[13] = uint8(0x01'u64 or ((pts and 0x7F'u64) shl 1))
  14

proc benchmark(): uint64 {.exportc.} =
  tsMemReset()

  var pkt: array[TS_PKT_SIZE, uint8]
  var pktIdx: int32 = 0
  var ccPat = 0'u8
  var ccPmt = 0'u8
  var ccVid = 0'u8
  var ccAud = 0'u8

  # 1. Generate deterministic H.264 & AAC elementary payloads
  var vidEs: array[4096, uint8]
  var audEs: array[1024, uint8]
  var rng = 0x4753313381811801'u64
  for i in 0 ..< vidEs.len:
    rng = (rng xor (rng shl 13))
    rng = (rng xor (rng shr 7))
    rng = (rng xor (rng shl 17))
    vidEs[i] = uint8((rng xor uint64(i * 37)) and 0xFF'u64)
  for i in 0 ..< audEs.len:
    rng = (rng xor (rng shl 13))
    rng = (rng xor (rng shr 7))
    audEs[i] = uint8((rng xor uint64(i * 19)) and 0xFF'u64)

  # 2. Emit PAT + PMT + 16 PES frames muxed into 188-byte TS packets in Memory 1
  var patSec: array[12, uint8]
  var pmtSec: array[22, uint8]
  buildPatSection(patSec, 0x0001'u16, 1'u16, PID_PMT)
  buildPmtSection(pmtSec, 1'u16, PID_VIDEO, PID_VIDEO, PID_AUDIO)

  var acc = 14695981039346656037'u64

  for frame in 0 ..< 8:
    if (frame and 1) == 0:
      writePsiPacket(pkt, PID_PAT, ccPat, patSec)
      ccPat = (ccPat + 1'u8) and 0x0F'u8
      tsMemWritePkt(pktIdx, addr pkt[0])
      pktIdx += 1

      writePsiPacket(pkt, PID_PMT, ccPmt, pmtSec)
      ccPmt = (ccPmt + 1'u8) and 0x0F'u8
      tsMemWritePkt(pktIdx, addr pkt[0])
      pktIdx += 1

    # Mux 512 bytes of video PES with PCR on first packet of each frame
    var pesBuf: array[526, uint8]
    let hdrLen = writePesHeader(pesBuf, 0xE0'u8, 512'u16, 90000'u64 + uint64(frame) * 3000'u64)
    let vOff = frame * 512
    for j in 0 ..< 512:
      pesBuf[hdrLen + j] = vidEs[vOff + j]

    var pos = 0
    var first = true
    while pos < pesBuf.len:
      for i in 0 ..< TS_PKT_SIZE:
        pkt[i] = 0xFF'u8
      pkt[0] = TS_SYNC_BYTE
      pkt[1] = (if first: 0x40'u8 else: 0x00'u8) or uint8((PID_VIDEO shr 8) and 0x1F'u16)
      pkt[2] = uint8(PID_VIDEO and 0xFF'u16)

      let rem = pesBuf.len - pos
      var payStart = 4
      if first:
        # Include adaptation field with 6-byte PCR (adaptation_field_length = 7)
        pkt[3] = 0x30'u8 or (ccVid and 0x0F'u8)
        pkt[4] = 7'u8
        pkt[5] = 0x50'u8 # random_access_indicator + PCR_flag
        writePcr6(pkt, 6, 90000'u64 + uint64(frame) * 3000'u64, uint16(42 + frame * 17))
        payStart = 12
      elif rem < (TS_PKT_SIZE - 4):
        let stuff = (TS_PKT_SIZE - 4) - rem
        pkt[3] = 0x30'u8 or (ccVid and 0x0F'u8)
        pkt[4] = uint8(stuff - 1)
        if stuff >= 2:
          pkt[5] = 0x00'u8
        payStart = 4 + stuff
      else:
        pkt[3] = 0x10'u8 or (ccVid and 0x0F'u8)
        payStart = 4

      let take = min(TS_PKT_SIZE - payStart, rem)
      for k in 0 ..< take:
        pkt[payStart + k] = pesBuf[pos + k]
      pos += take
      ccVid = (ccVid + 1'u8) and 0x0F'u8
      first = false
      tsMemWritePkt(pktIdx, addr pkt[0])
      pktIdx += 1

    # Mux 128 bytes of audio PES
    var audPes: array[142, uint8]
    let ah = writePesHeader(audPes, 0xC0'u8, 128'u16, 90000'u64 + uint64(frame) * 3000'u64)
    let aOff = frame * 128
    for j in 0 ..< 128:
      audPes[ah + j] = audEs[aOff + j]
    for i in 0 ..< TS_PKT_SIZE:
      pkt[i] = 0xFF'u8
    pkt[0] = TS_SYNC_BYTE
    pkt[1] = 0x40'u8 or uint8((PID_AUDIO shr 8) and 0x1F'u16)
    pkt[2] = uint8(PID_AUDIO and 0xFF'u16)
    pkt[3] = 0x30'u8 or (ccAud and 0x0F'u8)
    let astuff = (TS_PKT_SIZE - 4) - audPes.len
    pkt[4] = uint8(astuff - 1)
    pkt[5] = 0x00'u8
    for k in 0 ..< audPes.len:
      pkt[4 + astuff + k] = audPes[k]
    ccAud = (ccAud + 1'u8) and 0x0F'u8
    tsMemWritePkt(pktIdx, addr pkt[0])
    pktIdx += 1

  # 3. Verify all 0x47 sync bytes directly in Memory 1
  if tsMemVerifySync(pktIdx) != pktIdx:
    return 0xDEAD0001'u64

  # 4. Demux packets from Memory 1, verify PAT/PMT CRC32, unpack PCRs with relaxed-simd, reassemble ES
  var pcrBatch: array[24, uint8]
  var pcrCnt = 0
  var rxVid: array[4096, uint8]
  var rxAud: array[1024, uint8]
  var rxVidLen = 0
  var rxAudLen = 0
  var patOk = 0
  var pmtOk = 0
  var vidSkipPes = 0
  var audSkipPes = 0

  for idx in 0 ..< pktIdx:
    tsMemReadPkt(idx, addr pkt[0])
    if pkt[0] != TS_SYNC_BYTE:
      return 0xDEAD0002'u64
    acc = (acc xor tsRelaxedFoldPacketHdr(addr pkt[0])) * 1099511628211'u64

    let pusi = (pkt[1] and 0x40'u8) != 0'u8
    let pid = (uint16(pkt[1] and 0x1F'u8) shl 8) or uint16(pkt[2])
    let afc = (pkt[3] shr 4) and 0x03'u8
    var pOff = 4
    if (afc and 0x02'u8) != 0'u8:
      let afLen = int(pkt[4])
      if afLen > 0 and (pkt[5] and 0x10'u8) != 0'u8 and afLen >= 7:
        for k in 0 ..< 6:
          pcrBatch[pcrCnt * 6 + k] = pkt[6 + k]
        pcrCnt += 1
        if pcrCnt == 4:
          acc = (acc xor tsRelaxedUnpackPcr4(addr pcrBatch[0])) * 1099511628211'u64
          pcrCnt = 0
      pOff = 5 + afLen

    if (afc and 0x01'u8) != 0'u8 and pOff < TS_PKT_SIZE:
      if pid == PID_PAT and pusi:
        let secStart = pOff + 1 + int(pkt[pOff])
        let secLen = (int(pkt[secStart + 1] and 0x0F'u8) shl 8) or int(pkt[secStart + 2])
        let total = 3 + secLen
        let wireCrc = (uint32(pkt[secStart + total - 4]) shl 24) or
                      (uint32(pkt[secStart + total - 3]) shl 16) or
                      (uint32(pkt[secStart + total - 2]) shl 8) or
                      uint32(pkt[secStart + total - 1])
        let calc = mpeg2Crc32(pkt.toOpenArray(secStart, secStart + total - 5))
        if wireCrc != calc: return 0xDEAD0003'u64
        patOk += 1
      elif pid == PID_PMT and pusi:
        let secStart = pOff + 1 + int(pkt[pOff])
        let secLen = (int(pkt[secStart + 1] and 0x0F'u8) shl 8) or int(pkt[secStart + 2])
        let total = 3 + secLen
        let wireCrc = (uint32(pkt[secStart + total - 4]) shl 24) or
                      (uint32(pkt[secStart + total - 3]) shl 16) or
                      (uint32(pkt[secStart + total - 2]) shl 8) or
                      uint32(pkt[secStart + total - 1])
        let calc = mpeg2Crc32(pkt.toOpenArray(secStart, secStart + total - 5))
        if wireCrc != calc: return 0xDEAD0004'u64
        pmtOk += 1
      elif pid == PID_VIDEO:
        if pusi:
          vidSkipPes = 9 + int(pkt[pOff + 8])
        while pOff < TS_PKT_SIZE and vidSkipPes > 0:
          pOff += 1
          vidSkipPes -= 1
        while pOff < TS_PKT_SIZE and rxVidLen < rxVid.len:
          rxVid[rxVidLen] = pkt[pOff]
          rxVidLen += 1
          pOff += 1
      elif pid == PID_AUDIO:
        if pusi:
          audSkipPes = 9 + int(pkt[pOff + 8])
        while pOff < TS_PKT_SIZE and audSkipPes > 0:
          pOff += 1
          audSkipPes -= 1
        while pOff < TS_PKT_SIZE and rxAudLen < rxAud.len:
          rxAud[rxAudLen] = pkt[pOff]
          rxAudLen += 1
          pOff += 1

  if patOk != 4 or pmtOk != 4 or rxVidLen != vidEs.len or rxAudLen != audEs.len:
    return 0xDEAD0005'u64

  for i in 0 ..< vidEs.len:
    if rxVid[i] != vidEs[i]: return 0xDEAD0006'u64
  for i in 0 ..< audEs.len:
    if rxAud[i] != audEs[i]: return 0xDEAD0007'u64

  let hv = xxh64(addr rxVid[0], uint(rxVid.len), 0x13818'u64)
  let ha = xxh64(addr rxAud[0], uint(rxAud.len), 0x13818'u64)
  acc = (acc xor hv) * 1099511628211'u64
  acc = (acc xor ha) * 1099511628211'u64
  acc = (acc xor uint64(pktIdx)) * 1099511628211'u64
  acc
