{.push checks: off.}

import strpool

const
  MaxMessages* = 64
  MaxFields* = 256
  MaxOneofs* = 64
  MaxEnums* = 32
  MaxEnumVals* = 128
  MaxServices* = 16
  MaxRpcs* = 64
  MaxReserved* = 64
  MaxOptions* = 128

type
  FieldLabel* = enum
    flSingular = 0
    flOptional
    flRepeated
    flMap

  FieldDef* = object
    name*: StrSpan
    typeName*: StrSpan
    mapKeyType*: StrSpan
    mapValType*: StrSpan
    label*: FieldLabel
    number*: int32
    oneofIdx*: int16  # -1 if not in oneof (exercises sign-extension)
    optStart*: int16
    optCount*: int16

  OneofDef* = object
    name*: StrSpan
    fieldStart*: int16
    fieldCount*: int16

  EnumValDef* = object
    name*: StrSpan
    number*: int32

  EnumDef* = object
    name*: StrSpan
    allowAlias*: bool
    valStart*: int16
    valCount*: int16

  ReservedRange* = object
    lo*: int32
    hi*: int32
    isName*: bool
    name*: StrSpan

  MessageDef* = object
    name*: StrSpan
    parentMsg*: int16
    fieldStart*: int16
    fieldCount*: int16
    oneofStart*: int16
    oneofCount*: int16
    resStart*: int16
    resCount*: int16

  RpcDef* = object
    name*: StrSpan
    reqType*: StrSpan
    respType*: StrSpan
    clientStream*: bool
    serverStream*: bool

  ServiceDef* = object
    name*: StrSpan
    rpcStart*: int16
    rpcCount*: int16

  OptionDef* = object
    key*: StrSpan
    val*: StrSpan

  ProtoSchema* = object
    syntax*: StrSpan
    pkg*: StrSpan
    msgCount*: int32
    msgs*: array[MaxMessages, MessageDef]
    fieldCount*: int32
    fields*: array[MaxFields, FieldDef]
    oneofCount*: int32
    oneofs*: array[MaxOneofs, OneofDef]
    enumCount*: int32
    enums*: array[MaxEnums, EnumDef]
    enumValCount*: int32
    enumVals*: array[MaxEnumVals, EnumValDef]
    svcCount*: int32
    svcs*: array[MaxServices, ServiceDef]
    rpcCount*: int32
    rpcs*: array[MaxRpcs, RpcDef]
    resCount*: int32
    reserved*: array[MaxReserved, ReservedRange]
    optCount*: int32
    options*: array[MaxOptions, OptionDef]
    errorCount*: int32
    duplicateTagCount*: int32

proc initSchema*(s: var ProtoSchema) =
  s.syntax = StrSpan(off: 0, len: 0)
  s.pkg = StrSpan(off: 0, len: 0)
  s.msgCount = 0
  s.fieldCount = 0
  s.oneofCount = 0
  s.enumCount = 0
  s.enumValCount = 0
  s.svcCount = 0
  s.rpcCount = 0
  s.resCount = 0
  s.optCount = 0
  s.errorCount = 0
  s.duplicateTagCount = 0

proc findMessage*(s: ProtoSchema, p: StrPool, name: StrSpan): int32 =
  for i in 0 ..< s.msgCount:
    if p.spanEq(s.msgs[i].name, name):
      return i
  -1

proc findField*(s: ProtoSchema, p: StrPool, msgIdx: int32, name: StrSpan): int32 =
  if msgIdx < 0 or msgIdx >= s.msgCount:
    return -1
  let m = s.msgs[msgIdx]
  let fstart = int32(m.fieldStart)
  let fend = fstart + int32(m.fieldCount)
  for i in fstart ..< fend:
    if p.spanEq(s.fields[i].name, name):
      return i
  -1
