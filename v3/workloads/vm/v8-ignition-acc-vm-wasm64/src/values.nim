type
  ValKind* = enum
    vkUndefined = 0
    vkNull = 1
    vkBool = 2
    vkSmi = 3
    vkObj = 4
    vkArray = 5
    vkFunc = 6

  JsVal* = object
    kind*: ValKind
    payload*: int64

const
  # Interned property symbol IDs (1-based; 0 = invalid/empty sentinel for SIMD search)
  PROP_X*           = 1'u32
  PROP_Y*           = 2'u32
  PROP_VX*          = 3'u32
  PROP_VY*          = 4'u32
  PROP_MASS*        = 5'u32
  PROP_DRAG*        = 6'u32
  PROP_KIND*        = 7'u32
  PROP_RADIUS*      = 8'u32
  PROP_W*           = 9'u32
  PROP_H*           = 10'u32
  PROP_BASE*        = 11'u32
  PROP_HEIGHT*      = 12'u32
  PROP_SCORE*       = 13'u32
  PROP_TAG*         = 14'u32
  PROP_PROTO_SCALE* = 15'u32
  PROP_PROTO_BIAS*  = 16'u32
  PROP_LEFT*        = 17'u32
  PROP_RIGHT*       = 18'u32
  PROP_OP*          = 19'u32
  PROP_VAL*         = 20'u32
  PROP_A*           = 21'u32
  PROP_B*           = 22'u32
  PROP_C*           = 23'u32
  PROP_D*           = 24'u32
  PROP_E*           = 25'u32
  PROP_F*           = 26'u32
  PROP_LENGTH*      = 27'u32

proc valUndef*(): JsVal {.inline.} = JsVal(kind: vkUndefined, payload: 0)
proc valNull*(): JsVal {.inline.} = JsVal(kind: vkNull, payload: 0)
proc valBool*(b: bool): JsVal {.inline.} = JsVal(kind: vkBool, payload: if b: 1 else: 0)
proc valSmi*(v: int64): JsVal {.inline.} = JsVal(kind: vkSmi, payload: v)
proc valObj*(id: uint32): JsVal {.inline.} = JsVal(kind: vkObj, payload: int64(id))
proc valArr*(id: uint32): JsVal {.inline.} = JsVal(kind: vkArray, payload: int64(id))
proc valFunc*(id: uint32): JsVal {.inline.} = JsVal(kind: vkFunc, payload: int64(id))

proc isTruthy*(v: JsVal): bool {.inline.} =
  case v.kind
  of vkUndefined, vkNull: false
  of vkBool, vkSmi: v.payload != 0
  of vkObj, vkArray, vkFunc: v.payload > 0

proc asInt*(v: JsVal): int64 {.inline.} =
  case v.kind
  of vkSmi, vkBool: v.payload
  of vkNull, vkUndefined: 0
  else: v.payload

proc fnvMix*(h: uint64, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64
