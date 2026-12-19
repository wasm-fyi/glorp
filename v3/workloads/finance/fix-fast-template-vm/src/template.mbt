#derive(Eq)
pub enum FieldValue {
  VNull
  VUInt(UInt64)
  VInt(Int64)
  VDecimal(Int64, Int64) // (exponent, mantissa)
  VBytes(Bytes)
}

pub enum FieldOp {
  OpNone
  OpConstant(FieldValue)
  OpDefault(FieldValue)
  OpCopy
  OpIncrement
  OpDelta
  OpTail
}

pub enum FieldKind {
  KuInt64
  KInt64
  KDecimal
  KAscii
  KSequence(Array[FieldDef]) // repeating group with nested pmap per item
}

pub struct FieldDef {
  id : Int
  dict_key : Int
  optional : Bool
  kind : FieldKind
  op : FieldOp
  default_val : FieldValue
}

pub struct Template {
  id : Int
  fields : Array[FieldDef]
}

pub fn build_fast_templates() -> @hashmap.HashMap[Int, Template] {
  let map : @hashmap.HashMap[Int, Template] = @hashmap.HashMap([], capacity=8)

  // Template 101: CME MDIncrementalRefresh
  let md_entry_fields : Array[FieldDef] = [
    {
      id: 279,
      dict_key: 1001,
      optional: false,
      kind: KuInt64,
      op: OpCopy,
      default_val: VUInt(0UL),
    }, // MDUpdateAction
    {
      id: 48,
      dict_key: 1002,
      optional: false,
      kind: KuInt64,
      op: OpCopy,
      default_val: VUInt(1000UL),
    }, // SecurityID
    {
      id: 270,
      dict_key: 1003,
      optional: false,
      kind: KDecimal,
      op: OpDelta,
      default_val: VDecimal(-2L, 0L),
    }, // MDEntryPx
    {
      id: 271,
      dict_key: 1004,
      optional: true,
      kind: KInt64,
      op: OpDelta,
      default_val: VInt(0L),
    }, // MDEntrySize
    {
      id: 346,
      dict_key: 1005,
      optional: true,
      kind: KuInt64,
      op: OpDefault(VUInt(1UL)),
      default_val: VUInt(1UL),
    }, // NumberOfOrders
  ]

  let tmpl_101 : Template = {
    id: 101,
    fields: [
      {
        id: 35,
        dict_key: 101,
        optional: false,
        kind: KAscii,
        op: OpConstant(VBytes(b"X")),
        default_val: VBytes(b"X"),
      }, // MsgType
      {
        id: 34,
        dict_key: 102,
        optional: false,
        kind: KuInt64,
        op: OpIncrement,
        default_val: VUInt(1UL),
      }, // MsgSeqNum
      {
        id: 52,
        dict_key: 103,
        optional: false,
        kind: KuInt64,
        op: OpIncrement,
        default_val: VUInt(1700000000000UL),
      }, // SendingTime
      {
        id: 268,
        dict_key: 104,
        optional: false,
        kind: KSequence(md_entry_fields),
        op: OpNone,
        default_val: VNull,
      }, // MDEntries
    ],
  }

  // Template 102: MDSnapshotFullRefresh
  let tmpl_102 : Template = {
    id: 102,
    fields: [
      {
        id: 35,
        dict_key: 201,
        optional: false,
        kind: KAscii,
        op: OpConstant(VBytes(b"W")),
        default_val: VBytes(b"W"),
      },
      {
        id: 55,
        dict_key: 202,
        optional: false,
        kind: KAscii,
        op: OpTail,
        default_val: VBytes(b"ESZ6"),
      }, // Symbol
      {
        id: 83,
        dict_key: 203,
        optional: false,
        kind: KuInt64,
        op: OpIncrement,
        default_val: VUInt(1UL),
      }, // RptSeq
      {
        id: 132,
        dict_key: 204,
        optional: false,
        kind: KDecimal,
        op: OpDelta,
        default_val: VDecimal(-2L, 0L),
      }, // BidPx
      {
        id: 133,
        dict_key: 205,
        optional: false,
        kind: KDecimal,
        op: OpDelta,
        default_val: VDecimal(-2L, 0L),
      }, // OfferPx
    ],
  }

  // Template 103: SecurityDefinition
  let tmpl_103 : Template = {
    id: 103,
    fields: [
      {
        id: 35,
        dict_key: 301,
        optional: false,
        kind: KAscii,
        op: OpConstant(VBytes(b"d")),
        default_val: VBytes(b"d"),
      },
      {
        id: 207,
        dict_key: 302,
        optional: false,
        kind: KAscii,
        op: OpConstant(VBytes(b"XCME")),
        default_val: VBytes(b"XCME"),
      }, // SecurityExchange
      {
        id: 55,
        dict_key: 303,
        optional: false,
        kind: KAscii,
        op: OpDelta,
        default_val: VBytes(b""),
      }, // Symbol
      {
        id: 969,
        dict_key: 304,
        optional: true,
        kind: KDecimal,
        op: OpDefault(VDecimal(-2L, 25L)),
        default_val: VDecimal(-2L, 25L),
      }, // MinPriceIncrement
    ],
  }

  map[101] = tmpl_101
  map[102] = tmpl_102
  map[103] = tmpl_103
  map
}
