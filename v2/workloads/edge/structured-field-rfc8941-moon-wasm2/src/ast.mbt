// WasmGC AST and strict RFC 8941 error types

priv suberror SfError {
  EmptyInput
  UnexpectedChar(Int, Int)
  RangeOverflow(Int)
  InvalidDecimal(Int)
  InvalidString(Int)
  InvalidBase64(Int)
  InvalidKey(Int)
  TrailingData(Int)
}

priv enum SfBareItem {
  SfInt(Int64)
  SfDec(Int64) // Exact milli-units (value * 1000), RFC 8941 guarantees <= 3 fractional digits
  SfStr(String)
  SfTok(String)
  SfBytes(Array[Byte])
  SfBool(Bool)
}

priv struct SfParam {
  key : String
  val : SfBareItem
}

priv struct SfItem {
  bare : SfBareItem
  params : Array[SfParam]
}

priv struct SfInnerList {
  items : Array[SfItem]
  params : Array[SfParam]
}

priv enum SfMember {
  MemberItem(SfItem)
  MemberInnerList(SfInnerList)
}

priv struct SfDictEntry {
  key : String
  member : SfMember
}

priv enum SfField {
  FieldItem(SfItem)
  FieldList(Array[SfMember])
  FieldDict(Array[SfDictEntry])
}
