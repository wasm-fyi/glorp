import panicoverride
import wl_wire
import wl_session

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc xxh64(input: pointer, len: csize_t, seed: uint64): uint64 {.importc: "XXH64", cdecl.}

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorpHeapReset()

  var st: WlCompositorState
  initCompositor(st)

  var w: WlWriter
  initWriter(w)

  # 1. wl_display(1).get_registry(2)
  var m = beginMsg(w, 1'u32, 1'u16)
  w.writeU32(2'u32)
  endMsg(w, m)

  # 2. wl_registry(2).bind(name=1, "wl_compositor", ver=6, id=3)
  m = beginMsg(w, 2'u32, 0'u16)
  w.writeU32(1'u32)
  w.writeStr(cstring("wl_compositor"), 13)
  w.writeU32(6'u32)
  w.writeU32(3'u32)
  endMsg(w, m)

  # 3. wl_registry(2).bind(name=2, "wl_shm", ver=2, id=4)
  m = beginMsg(w, 2'u32, 0'u16)
  w.writeU32(2'u32)
  w.writeStr(cstring("wl_shm"), 6)
  w.writeU32(2'u32)
  w.writeU32(4'u32)
  endMsg(w, m)

  # 4. wl_compositor(3).create_surface(id=5) + create_region(id=6)
  m = beginMsg(w, 3'u32, 0'u16)
  w.writeU32(5'u32)
  endMsg(w, m)
  m = beginMsg(w, 3'u32, 1'u16)
  w.writeU32(6'u32)
  endMsg(w, m)

  # 5. wl_shm(4).create_pool(id=7, fd=14, size=1920*1080*4)
  m = beginMsg(w, 4'u32, 0'u16)
  w.writeU32(7'u32)
  w.writeFd(14'i32)
  w.writeI32(1920'i32 * 1080'i32 * 4'i32)
  endMsg(w, m)

  # 6. Double-buffered buffers 8 & 9
  for bufIdx in 0 ..< 2:
    m = beginMsg(w, 7'u32, 0'u16)
    w.writeU32(uint32(8 + bufIdx))
    w.writeI32(int32(bufIdx) * 1920 * 1080 * 4)
    w.writeI32(1920'i32)
    w.writeI32(1080'i32)
    w.writeI32(1920'i32 * 4'i32)
    w.writeU32(0'u32) # WL_SHM_FORMAT_ARGB8888
    endMsg(w, m)

  # 7. Multi-frame attach + damage_buffer + set_buffer_scale + frame + commit
  for frame in 0 ..< 6:
    let bufId = uint32(8 + (frame and 1))
    m = beginMsg(w, 5'u32, 1'u16) # attach
    w.writeU32(bufId)
    w.writeI32(int32(frame * 2))
    w.writeI32(int32(frame))
    endMsg(w, m)

    m = beginMsg(w, 5'u32, 9'u16) # damage_buffer
    w.writeI32(int32(frame * 16))
    w.writeI32(int32(frame * 8))
    w.writeI32(int32(320 + frame * 32))
    w.writeI32(int32(240 + frame * 16))
    endMsg(w, m)

    m = beginMsg(w, 5'u32, 8'u16) # set_buffer_scale
    w.writeI32(2'i32)
    endMsg(w, m)

    m = beginMsg(w, 5'u32, 3'u16) # frame(callback)
    w.writeU32(uint32(10 + frame))
    endMsg(w, m)

    m = beginMsg(w, 5'u32, 6'u16) # commit
    endMsg(w, m)

  # 8. Resize SHM pool, destroy buffers, sync display
  m = beginMsg(w, 7'u32, 2'u16)
  w.writeI32(1920'i32 * 1080'i32 * 8'i32)
  endMsg(w, m)

  m = beginMsg(w, 8'u32, 0'u16)
  endMsg(w, m)
  m = beginMsg(w, 9'u32, 0'u16)
  endMsg(w, m)

  m = beginMsg(w, 1'u32, 0'u16) # wl_display.sync(cb=20)
  w.writeU32(20'u32)
  endMsg(w, m)

  let ok = dispatchStream(st, addr w.buf[0], w.pos, w.fds, w.fdCount)
  if not ok:
    return 0xdead0001'u64

  let wireHash = xxh64(addr w.buf[0], csize_t(w.pos), 0x574c'u64)
  var acc = mix64(st.digest, wireHash)
  acc = mix64(acc, uint64(st.committedFrames))
  acc = mix64(acc, uint64(st.totalDamageArea))
  acc = mix64(acc, uint64(st.shmBytesAllocated))
  acc
