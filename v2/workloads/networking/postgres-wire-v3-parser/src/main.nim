import pg_wire

proc glorp_heap_reset() {.importc.}

proc buildStartupPacket(): seq[byte] =
  result = newSeq[byte]()
  writeBE32(result, 0'u32)
  writeBE32(result, 196608'u32) # Protocol 3.0
  writeCStr(result, "user")
  writeCStr(result, "analytics_ro")
  writeCStr(result, "database")
  writeCStr(result, "telemetry_prod")
  writeCStr(result, "application_name")
  writeCStr(result, "glorp-pg-v3-client")
  writeCStr(result, "client_encoding")
  writeCStr(result, "UTF8")
  result.add(0'u8)
  let total = uint32(result.len)
  result[0] = byte((total shr 24) and 0xFF'u32)
  result[1] = byte((total shr 16) and 0xFF'u32)
  result[2] = byte((total shr 8) and 0xFF'u32)
  result[3] = byte(total and 0xFF'u32)

proc buildFrontendBatch(round: int): seq[byte] =
  result = newSeq[byte]()
  let stmtName = "q_events_" & $round
  let portalName = "p_batch_" & $round

  # 1. Parse ('P')
  var lp = beginMsg(result, 'P')
  writeCStr(result, stmtName)
  writeCStr(result, "SELECT id, tenant_id, latency_ms, ok, payload, price FROM net_events WHERE tenant_id = $1 AND id > $2 ORDER BY id LIMIT 128")
  writeBE16(result, 2'u16)
  writeBE32(result, uint32(OID_INT4))
  writeBE32(result, uint32(OID_INT8))
  endMsg(result, lp)

  # 2. Describe Statement ('D' 'S')
  lp = beginMsg(result, 'D')
  result.add(byte(ord('S')))
  writeCStr(result, stmtName)
  endMsg(result, lp)

  # 3. Bind ('B') with binary params and mixed binary/text result formats
  lp = beginMsg(result, 'B')
  writeCStr(result, portalName)
  writeCStr(result, stmtName)
  writeBE16(result, 2'u16) # 2 param format codes (binary)
  writeBE16(result, 1'u16)
  writeBE16(result, 1'u16)
  writeBE16(result, 2'u16) # 2 params
  writeBE32(result, 4'u32)
  writeBE32(result, uint32(100 + round))
  if (round and 3) == 3:
    writeBE32(result, 0xFFFFFFFF'u32) # NULL parameter
  else:
    writeBE32(result, 8'u32)
    writeBE64(result, uint64(round * 1000))
  writeBE16(result, 6'u16) # 6 result format codes
  writeBE16(result, 1'u16) # id: binary
  writeBE16(result, 1'u16) # tenant_id: binary
  writeBE16(result, 1'u16) # latency_ms: binary float8
  writeBE16(result, 1'u16) # ok: binary bool
  writeBE16(result, 0'u16) # payload: text
  writeBE16(result, 1'u16) # price: binary numeric
  endMsg(result, lp)

  # 4. Describe Portal ('D' 'P')
  lp = beginMsg(result, 'D')
  result.add(byte(ord('P')))
  writeCStr(result, portalName)
  endMsg(result, lp)

  # 5. Execute ('E') with row limit 32 (triggers PortalSuspended), then Execute unlimited
  lp = beginMsg(result, 'E')
  writeCStr(result, portalName)
  writeBE32(result, 32'u32)
  endMsg(result, lp)

  lp = beginMsg(result, 'E')
  writeCStr(result, portalName)
  writeBE32(result, 0'u32)
  endMsg(result, lp)

  # 6. Close portal & statement ('C') + Sync ('S')
  lp = beginMsg(result, 'C')
  result.add(byte(ord('P')))
  writeCStr(result, portalName)
  endMsg(result, lp)

  lp = beginMsg(result, 'C')
  result.add(byte(ord('S')))
  writeCStr(result, stmtName)
  endMsg(result, lp)

  lp = beginMsg(result, 'S')
  endMsg(result, lp)

proc buildBackendHandshake(): seq[byte] =
  result = newSeq[byte]()
  var lp = beginMsg(result, 'R')
  writeBE32(result, 0'u32) # AuthenticationOk
  endMsg(result, lp)

  let params = [
    ("server_version", "16.4"),
    ("client_encoding", "UTF8"),
    ("server_encoding", "UTF8"),
    ("integer_datetimes", "on"),
    ("TimeZone", "UTC")
  ]
  for pair in params:
    lp = beginMsg(result, 'S')
    writeCStr(result, pair[0])
    writeCStr(result, pair[1])
    endMsg(result, lp)

  lp = beginMsg(result, 'K')
  writeBE32(result, 48291'u32)
  writeBE32(result, 0xA55A19F3'u32)
  endMsg(result, lp)

  lp = beginMsg(result, 'Z')
  result.add(byte(ord('I')))
  endMsg(result, lp)

proc buildBackendResultBatch(round: int, numRows: int): seq[byte] =
  result = newSeq[byte]()
  # ParseComplete, ParameterDescription, BindComplete
  var lp = beginMsg(result, '1')
  endMsg(result, lp)

  lp = beginMsg(result, 't')
  writeBE16(result, 2'u16)
  writeBE32(result, uint32(OID_INT4))
  writeBE32(result, uint32(OID_INT8))
  endMsg(result, lp)

  lp = beginMsg(result, '2')
  endMsg(result, lp)

  # RowDescription ('T') with 6 typed columns
  lp = beginMsg(result, 'T')
  writeBE16(result, 6'u16)
  let cols = [
    ("id", OID_INT8, 8'i16, 1'i16),
    ("tenant_id", OID_INT2, 2'i16, 1'i16),
    ("latency_ms", OID_FLOAT8, 8'i16, 1'i16),
    ("ok", OID_BOOL, 1'i16, 1'i16),
    ("payload", OID_TEXT, -1'i16, 0'i16),
    ("price", OID_NUMERIC, -1'i16, 1'i16)
  ]
  for idx, c in cols:
    writeCStr(result, c[0])
    writeBE32(result, 16384'u32)
    writeBE16(result, uint16(idx + 1))
    writeBE32(result, uint32(c[1]))
    writeBE16(result, cast[uint16](c[2]))
    writeBE32(result, 0xFFFFFFFF'u32)
    writeBE16(result, cast[uint16](c[3]))
  endMsg(result, lp)

  # DataRow ('D') stream
  for r in 0 ..< numRows:
    lp = beginMsg(result, 'D')
    writeBE16(result, 6'u16)

    # Col 0: id (int8 binary)
    writeBE32(result, 8'u32)
    writeBE64(result, uint64(round * 1000 + r))

    # Col 1: tenant_id (int2 signed binary - tests negative sign-extension!)
    writeBE32(result, 2'u32)
    let tid = if (r and 7) == 7: int16(-((r + 1) * 3)) else: int16(100 + ((round + r) and 63))
    writeBE16(result, cast[uint16](tid))

    # Col 2: latency_ms (float8 binary or NULL)
    if (r mod 11) == 0:
      writeBE32(result, 0xFFFFFFFF'u32)
    else:
      writeBE32(result, 8'u32)
      let lat = 0.25'f64 + float64((r * 17 + round) and 255) * 0.125'f64
      writeBE64(result, cast[uint64](lat))

    # Col 3: ok (bool binary)
    writeBE32(result, 1'u32)
    result.add(if (r and 3) == 0: 0'u8 else: 1'u8)

    # Col 4: payload (text)
    let txt = "node=" & $(r and 15) & ";op=ack;seq=" & $(round * 100 + r)
    writeBE32(result, uint32(txt.len))
    for ch in txt: result.add(byte(ord(ch)))

    # Col 5: price (binary numeric)
    writeBE32(result, 12'u32)
    writeBE16(result, 2'u16) # ndigits = 2
    writeBE16(result, 0'u16) # weight = 0
    writeBE16(result, if (r and 1) == 1: 0x4000'u16 else: 0'u16) # sign
    writeBE16(result, 4'u16) # dscale = 4
    writeBE16(result, uint16(10 + (r and 63)))
    writeBE16(result, uint16((r * 137) mod 10000))

    endMsg(result, lp)

    if r == 31:
      lp = beginMsg(result, 's') # PortalSuspended after first Execute(max_rows=32)
      endMsg(result, lp)

  lp = beginMsg(result, 'C')
  writeCStr(result, "SELECT " & $numRows)
  endMsg(result, lp)

  lp = beginMsg(result, '3')
  endMsg(result, lp)

  lp = beginMsg(result, '3')
  endMsg(result, lp)

  lp = beginMsg(result, 'Z')
  result.add(byte(ord('I')))
  endMsg(result, lp)

proc runSession(): uint64 =
  var sess = PgSessionState(txStatus: 'I')
  var h = 14695981039346656037'u64

  let startup = buildStartupPacket()
  if processStartupPacket(sess, startup, h) <= 0:
    return 0xDEAD0001'u64

  let handshake = buildBackendHandshake()
  discard processBackendStream(sess, handshake, h)

  for round in 0 ..< 16:
    let fe = buildFrontendBatch(round)
    let feCount = processFrontendStream(sess, fe, h)
    let be = buildBackendResultBatch(round, 64)
    let beCount = processBackendStream(sess, be, h)
    h = fnv64(h, (uint64(feCount) shl 32) or uint64(beCount))

  if sess.rowCount != 16'u32 * 64'u32:
    return 0xDEAD0002'u64

  h = fnv64(h, uint64(sess.msgCount))
  h = fnv64(h, uint64(sess.rowCount))
  h = fnv64(h, uint64(sess.nullCount))
  h = fnv64(h, uint64(sess.stmts.len))
  h = fnv64(h, uint64(sess.portals.len))
  h

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  runSession()
