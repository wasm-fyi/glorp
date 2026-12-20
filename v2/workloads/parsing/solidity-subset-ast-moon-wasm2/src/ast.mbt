///|
pub suberror SolidityError {
  SolLexError(String, Int, Int)
  SolParseError(String, Int, Int)
  SolSemanticError(String, Int)
}

///|
pub enum Visibility {
  VisDefault
  VisPublic
  VisExternal
  VisInternal
  VisPrivate
}

///|
pub enum StateMutability {
  MutNonPayable
  MutPure
  MutView
  MutPayable
}

///|
pub enum DataLocation {
  LocNone
  LocMemory
  LocStorage
  LocCalldata
}

///|
pub enum TypeName {
  TyElem(String) // uint256, address, bool, bytes32, bytes, string, etc.
  TyMapping(TypeName, String?, TypeName, String?)
  TyArray(TypeName, Expr?)
  TyUser(Array[String])
  TyFn(Array[ParamDecl], StateMutability, Visibility, Array[ParamDecl])
}

///|
pub struct ParamDecl {
  ty : TypeName
  loc : DataLocation
  name : String?
}

///|
pub struct EventParamDecl {
  ty : TypeName
  indexed : Bool
  name : String?
}

///|
pub enum Expr {
  EIdent(String)
  ENum(String, String?) // raw, unit (wei/ether/days...)
  EStr(String)
  EHexStr(String)
  EBool(Bool)
  EMember(Expr, String)
  EIndex(Expr, Expr?)
  ECall(Expr, Array[Expr])
  ECallOpts(Expr, Array[(String, Expr)])
  EUnary(String, Bool, Expr) // op, prefix, expr
  EBinary(String, Expr, Expr)
  ETernary(Expr, Expr, Expr)
  ETuple(Array[Expr?])
  ENew(TypeName)
  ETypeExpr(TypeName)
}

///|
pub enum YulExpr {
  YIdent(String)
  YLit(String)
  YCall(String, Array[YulExpr])
}

///|
pub enum YulStmt {
  YBlock(Array[YulStmt])
  YLet(Array[String], YulExpr?)
  YAssign(Array[String], YulExpr)
  YExpr(YulExpr)
  YIf(YulExpr, YulStmt)
  YSwitch(YulExpr, Array[(YulExpr, YulStmt)], YulStmt?)
  YFor(YulStmt, YulExpr, YulStmt, YulStmt)
  YBreak
  YContinue
  YLeave
  YFnDef(String, Array[String], Array[String], YulStmt)
}

///|
pub struct CatchClause {
  err_name : String?
  params : Array[ParamDecl]
  body : Array[Stmt]
}

///|
pub enum Stmt {
  SBlock(Array[Stmt])
  SUnchecked(Array[Stmt])
  SAssembly(Array[String], YulStmt)
  SIf(Expr, Stmt, Stmt?)
  SFor(Stmt?, Expr?, Expr?, Stmt)
  SWhile(Expr, Stmt)
  SReturn(Expr?)
  SEmit(String, Array[Expr])
  SRevert(String, Array[Expr])
  STry(Expr, Array[ParamDecl], Array[Stmt], Array[CatchClause])
  SVarDecl(Array[ParamDecl?], Expr?)
  SExpr(Expr)
  SPlaceholder // _;
  SBreak
  SContinue
}

///|
pub struct ModifierInvoc {
  name : String
  args : Array[Expr]
}

///|
pub struct StateVarDecl {
  ty : TypeName
  vis : Visibility
  is_const : Bool
  is_immutable : Bool
  is_override : Bool
  name : String
  init : Expr?
  line : Int
}

///|
pub struct StructField {
  ty : TypeName
  name : String
}

///|
pub struct StructDef {
  name : String
  fields : Array[StructField]
}

///|
pub struct EnumDef {
  name : String
  variants : Array[String]
}

///|
pub struct EventDef {
  name : String
  params : Array[EventParamDecl]
  anonymous : Bool
}

///|
pub struct ErrorDef {
  name : String
  params : Array[ParamDecl]
}

///|
pub struct ModifierDef {
  name : String
  params : Array[ParamDecl]
  is_virtual : Bool
  is_override : Bool
  body : Array[Stmt]
  line : Int
}

///|
pub enum FnKind {
  FnNormal
  FnConstructor
  FnReceive
  FnFallback
}

///|
pub struct FunctionDef {
  kind : FnKind
  name : String
  params : Array[ParamDecl]
  vis : Visibility
  mutability : StateMutability
  is_virtual : Bool
  is_override : Bool
  modifiers : Array[ModifierInvoc]
  returns : Array[ParamDecl]
  body : Array[Stmt]?
  line : Int
}

///|
pub struct UsingDir {
  lib_name : String
  for_ty : TypeName?
}

///|
pub enum ContractMember {
  CMStateVar(StateVarDecl)
  CMStruct(StructDef)
  CMEnum(EnumDef)
  CMEvent(EventDef)
  CMError(ErrorDef)
  CMModifier(ModifierDef)
  CMFunction(FunctionDef)
  CMUsing(UsingDir)
}

///|
pub enum ContractKind {
  CKContract
  CKInterface
  CKLibrary
  CKAbstract
}

///|
pub struct ContractDef {
  kind : ContractKind
  name : String
  bases : Array[String]
  members : Array[ContractMember]
}

///|
pub struct SourceUnit {
  pragmas : Array[String]
  imports : Array[String]
  contracts : Array[ContractDef]
}
