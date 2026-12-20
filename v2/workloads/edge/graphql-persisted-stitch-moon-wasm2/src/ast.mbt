// WasmGC GraphQL AST nodes

pub enum GqlValue {
  VNull
  VBool(Bool)
  VInt(Int)
  VStr(String)
  VEnum(String)
  VVar(String)
  VList(Array[GqlValue])
  VObj(Array[(String, GqlValue)])
}

pub struct GqlArg {
  name : String
  val : GqlValue
}

pub struct GqlDirective {
  name : String
  args : Array[GqlArg]
}

pub enum Selection {
  Field(FieldSel)
  InlineFragment(InlineFrag)
  FragmentSpread(FragSpread)
}

pub struct FieldSel {
  alias_name : String?
  name : String
  args : Array[GqlArg]
  directives : Array[GqlDirective]
  selections : Array[Selection]
}

pub struct InlineFrag {
  type_cond : String?
  directives : Array[GqlDirective]
  selections : Array[Selection]
}

pub struct FragSpread {
  name : String
  directives : Array[GqlDirective]
}

pub struct VarDef {
  name : String
  type_name : String
  default_val : GqlValue?
}

pub struct OperationDef {
  op_type : String // "query" | "mutation"
  name : String?
  vars : Array[VarDef]
  directives : Array[GqlDirective]
  selections : Array[Selection]
}

pub struct FragmentDef {
  name : String
  type_cond : String
  directives : Array[GqlDirective]
  selections : Array[Selection]
}

pub struct Document {
  operations : Array[OperationDef]
  fragments : Array[FragmentDef]
}

pub fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 0x100000001b3UL
  x ^ (x >> 33)
}

pub fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = mix64(acc, s[i].to_int().to_uint64())
  }
  acc
}
