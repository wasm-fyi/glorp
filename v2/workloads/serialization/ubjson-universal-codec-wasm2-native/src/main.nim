{.push checks: off.}

import ubjson

var
  gSrcArena: UbArena
  gDstArena: UbArena
  gTypedStream: UbStream
  gUntypedStream: UbStream

proc mix64(hIn, x: uint64): uint64 {.inline.} =
  var h = hIn xor x
  h *= 0x100000001b3'u64
  h = h xor (h shr 33)
  h *= 0xff51afd7ed558ccd'u64
  h xor (h shr 33)

proc hashBytes(hIn: uint64, buf: openArray[uint8]): uint64 =
  var h = hIn
  for b in buf:
    h = (h xor uint64(b)) * 0x100000001b3'u64
  h

proc buildTelemetryDocument(a: var UbArena, seed: int32): int32 =
  let root = a.makeObject()
  a.putField(root, "schema", a.makeString("ubjson.telemetry.v2"))
  a.putField(root, "seq", a.makeInt(int64(100000 + seed * 17)))
  a.putField(root, "active", a.makeBool((seed and 1) == 0))
  a.putField(root, "err_flag", a.makeNull())
  a.putField(root, "grade", a.makeChar(uint8('A') + uint8(seed and 3)))

  # Homogeneous uint8 status mask array -> [$U#...
  let flags = a.makeArray()
  for i in 0 ..< 48:
    a.appendItem(flags, a.makeInt(int64((i * 13 + seed * 7) and 0xff)))
  a.putField(root, "status_bytes", flags)

  # Homogeneous int16 ADC waveform -> [$I#...
  let adc = a.makeArray()
  for i in 0 ..< 64:
    let sample = ((i * 521 + seed * 97) and 0x7fff) - 16384
    a.appendItem(adc, a.makeInt(int64(sample)))
  a.putField(root, "adc_wave", adc)

  # Homogeneous int32 event deltas -> [$l#...
  let deltas = a.makeArray()
  for i in 0 ..< 32:
    let d = ((i * 19937 + seed * 4099) mod 500000) - 250000
    a.appendItem(deltas, a.makeInt(int64(d)))
  a.putField(root, "deltas_ns", deltas)

  # Homogeneous float32 IMU quaternion/gyro vector -> [$d#...
  let imu = a.makeArray()
  for i in 0 ..< 24:
    let f = float32((i - 12) * 3 + seed) * 0.0625'f32
    a.appendItem(imu, a.makeFloat32(f))
  a.putField(root, "imu_vec", imu)

  # Homogeneous float64 GPS trajectory -> [$D#...
  let gps = a.makeArray()
  for i in 0 ..< 16:
    let coord = 37.4220'f64 + float64(i) * 0.000125'f64 + float64(seed) * 0.001'f64
    a.appendItem(gps, a.makeFloat64(coord))
  a.putField(root, "coords", gps)

  # Strongly-typed homogeneous object {$l#...
  let counters = a.makeObject()
  a.putField(counters, "rx_frames", a.makeInt(int64(90000 + seed * 111)))
  a.putField(counters, "tx_frames", a.makeInt(int64(85000 + seed * 99)))
  a.putField(counters, "crc_errors", a.makeInt(int64(seed and 7)))
  a.putField(counters, "dropped", a.makeInt(int64(120000 + seed * 31)))
  a.putField(root, "counters", counters)

  # Homogeneous string array -> [$S#...
  let tags = a.makeArray()
  a.appendItem(tags, a.makeString("imu"))
  a.appendItem(tags, a.makeString("gps-rtk"))
  a.appendItem(tags, a.makeString("can-bus"))
  a.appendItem(tags, a.makeString("lidar"))
  a.putField(root, "subsystems", tags)

  # Mixed nested array of sensor packets
  let packets = a.makeArray()
  for k in 0 ..< 4:
    let pkt = a.makeObject()
    a.putField(pkt, "id", a.makeInt(int64(k + seed * 10)))
    a.putField(pkt, "ok", a.makeBool((k and 1) == 0))
    a.putField(pkt, "temp_c", a.makeFloat32(21.5'f32 + float32(k) * 1.25'f32))
    a.putField(pkt, "ts", a.makeInt(1766000000000'i64 + int64(k * 500)))
    a.appendItem(packets, pkt)
  a.putField(root, "packets", packets)

  root

proc benchmark*(): uint64 {.exportc.} =
  var h = 14695981039346656037'u64

  for round in 0 ..< 10:
    gSrcArena.reset()
    let root = buildTelemetryDocument(gSrcArena, int32(round))

    var typedStats: UbEncodeStats
    var untypedStats: UbEncodeStats
    gTypedStream.initWrite()
    gTypedStream.encodeNode(gSrcArena, root, true, typedStats)
    gUntypedStream.initWrite()
    gUntypedStream.encodeNode(gSrcArena, root, false, untypedStats)

    if gTypedStream.err or gUntypedStream.err:
      return 0xDEAD0001'u64
    if gTypedStream.len >= gUntypedStream.len:
      return 0xDEAD0002'u64

    # Round-trip decode typed stream (also injects and skips a leading NOOP byte)
    gDstArena.reset()
    gTypedStream.initRead(gTypedStream.len)
    let decTyped = gTypedStream.decodeNode(gDstArena)
    if gTypedStream.err or not nodesEqual(gSrcArena, root, gDstArena, decTyped):
      return 0xDEAD0003'u64

    # Round-trip decode untyped stream
    gDstArena.reset()
    gUntypedStream.initRead(gUntypedStream.len)
    let decUntyped = gUntypedStream.decodeNode(gDstArena)
    if gUntypedStream.err or not nodesEqual(gSrcArena, root, gDstArena, decUntyped):
      return 0xDEAD0004'u64

    h = hashBytes(h, gTypedStream.buf.toOpenArray(0, int(gTypedStream.len) - 1))
    h = mix64(h, uint64(gTypedStream.len))
    h = mix64(h, uint64(gUntypedStream.len))
    h = mix64(h, uint64(typedStats.typedArrays))
    h = mix64(h, uint64(typedStats.typedObjects))
    h = mix64(h, uint64(typedStats.markerBytesSaved))

  h

{.pop.}
