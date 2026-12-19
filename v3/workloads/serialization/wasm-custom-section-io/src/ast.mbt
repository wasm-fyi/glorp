///|
/// WasmGC AST representing WebAssembly 3.0 modules, GC types, and custom sections.

pub enum ValType {
  I32
  I64
  F32
  F64
  FuncRef
  ExternRef
  RefIdx(Int, Bool) // (type_idx, nullable)
}

pub enum CompType {
  FuncType(Array[ValType], Array[ValType])
  StructType(Array[(ValType, Bool)])
  ArrayType(ValType, Bool)
}

pub struct SubType {
  is_final : Bool
  supers : Array[Int]
  comp : CompType
}

pub struct RecGroup {
  types : Array[SubType]
}

pub struct ExportItem {
  name : String
  kind : Byte
  index : UInt
}

pub struct CodeBody {
  locals : Array[(UInt, ValType)]
  expr : Array[Byte]
}

pub struct NameSection {
  mut module_name : String?
  func_names : Array[(UInt, String)]
  type_names : Array[(UInt, String)]
}

pub struct FuncBranchHints {
  func_idx : UInt
  hints : Array[(UInt, Byte)] // (pc_offset, hint_val: 0 or 1)
}

pub struct RawCustomSection {
  name : String
  payload : Array[Byte]
}

pub struct WasmModule {
  rec_groups : Array[RecGroup]
  func_types : Array[UInt]
  exports : Array[ExportItem]
  codes : Array[CodeBody]
  name_sec : NameSection
  branch_hints : Array[FuncBranchHints]
  other_customs : Array[RawCustomSection]
}
