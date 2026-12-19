import wl_wire

proc wlDispatchTyped*(slot: int32, objId: int32, opcode: int32, payloadPtr: pointer, payloadLen: int32): uint64 {.importc: "wl_dispatch_typed", cdecl.}

type
  WlIface* = enum
    ifaceNone = 0
    ifaceDisplay = 1
    ifaceRegistry = 2
    ifaceShm = 3
    ifaceShmPool = 4
    ifaceCompositor = 5
    ifaceSurface = 6
    ifaceRegion = 7
    ifaceBuffer = 8
    ifaceCallback = 9

  WlObjectEntry* = object
    iface*: WlIface
    aux0*: int32
    aux1*: int32

  WlCompositorState* = object
    objects*: array[64, WlObjectEntry]
    committedFrames*: int32
    totalDamageArea*: int64
    shmBytesAllocated*: int64
    digest*: uint64

proc mix64*(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc initCompositor*(st: var WlCompositorState) =
  for i in 0 ..< len(st.objects):
    st.objects[i] = WlObjectEntry(iface: ifaceNone, aux0: 0, aux1: 0)
  st.objects[1] = WlObjectEntry(iface: ifaceDisplay, aux0: 1, aux1: 0)
  st.committedFrames = 0
  st.totalDamageArea = 0
  st.shmBytesAllocated = 0
  st.digest = 0xcbf29ce484222325'u64

proc bindObject(st: var WlCompositorState, id: uint32, iface: WlIface, a0: int32 = 0, a1: int32 = 0) =
  if id < 64'u32:
    st.objects[int(id)] = WlObjectEntry(iface: iface, aux0: a0, aux1: a1)

proc dispatchStream*(st: var WlCompositorState, data: ptr uint8, length: int, fds: openArray[int32], fdCount: int): bool =
  var r: WlReader
  initReader(r, data, length, fds, fdCount)
  let baseArr = cast[ptr UncheckedArray[uint8]](data)

  while r.pos + 8 <= r.len:
    let objId = r.readU32()
    let word = r.readU32()
    let opcode = uint16(word and 0xffff'u32)
    let msgSize = int(word shr 16)
    if msgSize < 8 or (msgSize and 3) != 0 or r.pos - 8 + msgSize > r.len:
      return false
    let payloadPtr = addr baseArr[r.pos]
    let payloadLen = int32(msgSize - 8)
    let nextPos = r.pos + int(payloadLen)

    if objId >= 64'u32:
      return false
    let iface = st.objects[int(objId)].iface
    if iface == ifaceNone:
      return false

    var slot: int32 = 0
    case iface
    of ifaceDisplay:
      slot = 0
      if opcode == 0'u16: # sync(callback)
        let cbId = r.readU32()
        st.bindObject(cbId, ifaceCallback, int32(objId), 0)
      elif opcode == 1'u16: # get_registry(registry)
        let regId = r.readU32()
        st.bindObject(regId, ifaceRegistry, 1, 0)
    of ifaceRegistry:
      slot = 1
      if opcode == 0'u16: # bind(name, iface_str, version, new_id)
        let gname = r.readU32()
        let ifaceHash = r.skipStr()
        let ver = r.readU32()
        let newId = r.readU32()
        if ifaceHash == 0x7b33a91c'u32 or gname == 1'u32:
          st.bindObject(newId, ifaceCompositor, int32(ver), 0)
        else:
          st.bindObject(newId, ifaceShm, int32(ver), 0)
    of ifaceShm:
      slot = 2
      if opcode == 0'u16: # create_pool(id, fd, size)
        let poolId = r.readU32()
        let fd = r.readFd()
        let sz = r.readI32()
        st.bindObject(poolId, ifaceShmPool, fd, sz)
        st.shmBytesAllocated += int64(sz)
    of ifaceShmPool:
      slot = 3
      if opcode == 0'u16: # create_buffer(id, offset, width, height, stride, format)
        let bufId = r.readU32()
        let off = r.readI32()
        let w = r.readI32()
        let h = r.readI32()
        let stride = r.readI32()
        let fmt = r.readU32()
        if off < 0 or w <= 0 or h <= 0 or stride < w * 4:
          return false
        st.bindObject(bufId, ifaceBuffer, w, h)
        st.digest = mix64(st.digest, uint64(fmt) xor uint64(stride))
      elif opcode == 1'u16: # destroy
        st.objects[int(objId)].iface = ifaceNone
      elif opcode == 2'u16: # resize(size)
        let nsz = r.readI32()
        st.objects[int(objId)].aux1 = nsz
        st.shmBytesAllocated += int64(nsz)
    of ifaceCompositor:
      slot = 4
      if opcode == 0'u16: # create_surface(id)
        let sid = r.readU32()
        st.bindObject(sid, ifaceSurface, 0, 1)
      elif opcode == 1'u16: # create_region(id)
        let rid = r.readU32()
        st.bindObject(rid, ifaceRegion, 0, 0)
    of ifaceSurface:
      if opcode == 1'u16: # attach(buffer, x, y)
        slot = 5
        let bufId = r.readU32()
        let dx = r.readI32()
        let dy = r.readI32()
        st.objects[int(objId)].aux0 = int32(bufId)
        st.digest = mix64(st.digest, uint64(dx * 31 + dy))
      elif opcode == 2'u16 or opcode == 9'u16: # damage / damage_buffer(x, y, w, h)
        slot = 5
        discard r.readI32()
        discard r.readI32()
        let dw = r.readI32()
        let dh = r.readI32()
        st.totalDamageArea += int64(dw) * int64(dh)
      elif opcode == 3'u16: # frame(callback)
        slot = 6
        let cbId = r.readU32()
        st.bindObject(cbId, ifaceCallback, int32(objId), 1)
      elif opcode == 6'u16: # commit
        slot = 6
        inc st.committedFrames
      elif opcode == 8'u16: # set_buffer_scale(scale)
        slot = 6
        let sc = r.readI32()
        st.objects[int(objId)].aux1 = sc
      else:
        slot = 6
    of ifaceBuffer:
      slot = 7
      if opcode == 0'u16:
        st.objects[int(objId)].iface = ifaceNone
    else:
      slot = 0

    let h = wlDispatchTyped(slot, int32(objId), int32(opcode), payloadPtr, payloadLen)
    st.digest = mix64(st.digest, h)
    r.pos = nextPos

  r.pos == r.len
