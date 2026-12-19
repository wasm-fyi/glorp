///|
pub enum OpType {
  Query
  Mutation
  Subscription
}

///|
pub enum GqlValue {
  Var(String)
  IntVal(Int)
  FloatVal(String)
  StringVal(String)
  BoolVal(Bool)
  NullVal
  EnumVal(String)
  ListVal(Array[GqlValue])
  ObjectVal(Array[(String, GqlValue)])
}

///|
pub struct Argument {
  name : String
  value : GqlValue
}

///|
pub struct Directive {
  name : String
  args : Array[Argument]
}

///|
pub enum Selection {
  FieldSel(Field)
  FragmentSpreadSel(FragmentSpread)
  InlineFragmentSel(InlineFragment)
}

///|
pub struct Field {
  alias_name : String?
  name : String
  args : Array[Argument]
  directives : Array[Directive]
  selections : Array[Selection]
}

///|
pub struct FragmentSpread {
  name : String
  directives : Array[Directive]
}

///|
pub struct InlineFragment {
  type_cond : String?
  directives : Array[Directive]
  selections : Array[Selection]
}

///|
pub struct VariableDef {
  name : String
  type_name : String
  default_val : GqlValue?
}

///|
pub struct OperationDef {
  op_type : OpType
  name : String?
  vars : Array[VariableDef]
  directives : Array[Directive]
  selections : Array[Selection]
}

///|
pub struct FragmentDef {
  name : String
  type_cond : String
  directives : Array[Directive]
  selections : Array[Selection]
}

///|
pub enum Definition {
  Op(OperationDef)
  Frag(FragmentDef)
}

///|
pub struct Document {
  definitions : Array[Definition]
}
