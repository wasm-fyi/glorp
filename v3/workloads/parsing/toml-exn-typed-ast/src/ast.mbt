///|
pub suberror TomlError {
  UnterminatedString(String, Int, Int)
  InvalidEscape(String, Int, Int)
  DuplicateKey(String, Int, Int)
  TableRedefinition(String, Int, Int)
  ClosedInlineTable(String, Int, Int)
  InvalidNumber(String, Int, Int)
  InvalidDateTime(String, Int, Int)
  SyntaxError(String, Int, Int)
}

///|
pub enum TableOrigin {
  Implicit
  ExplicitHeader
  DottedDefined
  InlineClosed
  ArrayTableRoot
}

///|
pub struct TomlTable {
  entries : @hashmap.HashMap[String, TomlValue]
  order : Array[String]
  mut origin : TableOrigin
}

///|
pub fn TomlTable::new(origin : TableOrigin) -> TomlTable {
  { entries: @hashmap.HashMap::new(), order: [], origin }
}

///|
pub enum TomlValue {
  TTable(TomlTable)
  TArray(Array[TomlValue])
  TArrayOfTables(Array[TomlTable])
  TString(String)
  TInt(Int64)
  TFloat(String)
  TBool(Bool)
  TDateTime(String)
}
