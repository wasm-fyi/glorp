{.passC: "-Isrc".}

type
  PicProbeRet* {.importc: "PicProbeRet", header: "simd_ic.h", bycopy.} = object
    found*: int32
    slot*: int32

  StoreIcRet* {.importc: "StoreIcRet", header: "simd_ic.h", bycopy.} = object
    found*: int32
    dst_map*: int32
    slot*: int32

proc picProbe4x*(picMaps: ptr uint32, picSlots: ptr uint32, targetMap: uint32, entryCount: uint32): PicProbeRet
  {.importc: "pic_probe_4x", header: "simd_ic.h".}

proc storeIcProbe4x*(srcMaps: ptr uint32, dstMaps: ptr uint32, slots: ptr uint32, curMap: uint32, entryCount: uint32): StoreIcRet
  {.importc: "store_ic_probe_4x", header: "simd_ic.h".}

proc shapeFindPropSimd*(propKeys: ptr uint32, propCount: uint32, targetKey: uint32): PicProbeRet
  {.importc: "shape_find_prop_simd", header: "simd_ic.h".}

proc simdCopyI64Slots*(dst: ptr int64, src: ptr int64, count: uint32)
  {.importc: "simd_copy_i64_slots", header: "simd_ic.h".}
