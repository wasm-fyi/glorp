///|
/// Typed exception hierarchy raised during lexing, parsing, and semantic analysis.
pub suberror TsError {
  LexError(String, Int, Int)
  ParseError(String, Int, Int)
  TypeCheckError(String, Int)
}

///|
/// Primitive TypeScript built-in type kinds.
pub enum PrimKind {
  TString
  TNumber
  TBoolean
  TVoid
  TNull
  TUndefined
  TNever
  TUnknown
  TAny
  TBigInt
}

///|
/// Literal type payload for discriminated unions (e.g. "ok" | "err", 200 | 404, true).
pub enum LitVal {
  LitStr(String)
  LitNum(Int)
  LitBool(Bool)
}

///|
/// Generic type parameter: `<T extends Constraint = Default>`.
pub struct TypeParam {
  name : String
  constraint : TypeExpr?
  default_ty : TypeExpr?
}

///|
/// Object/Interface property or method signature.
pub struct PropSig {
  name : String
  optional : Bool
  is_readonly : Bool
  is_method : Bool
  type_params : Array[TypeParam]
  params : Array[Param]
  ty : TypeExpr
}

///|
/// Function/method/arrow parameter.
pub struct Param {
  name : String
  optional : Bool
  is_rest : Bool
  ty : TypeExpr?
  default_val : Expr?
}

///|
/// WasmGC algebraic type expression AST.
pub enum TypeExpr {
  PrimType(PrimKind)
  LiteralType(LitVal)
  TypeRef(String, Array[TypeExpr])
  Union(Array[TypeExpr])
  Intersection(Array[TypeExpr])
  ArrayType(TypeExpr)
  TupleType(Array[TypeExpr])
  ObjectType(Array[PropSig])
  FnType(Array[TypeParam], Array[Param], TypeExpr)
  ConditionalType(TypeExpr, TypeExpr, TypeExpr, TypeExpr)
  KeyOf(TypeExpr)
  ReadonlyType(TypeExpr)
  InferType(String)
  Generic(String, Array[TypeParam], TypeExpr)
}

///|
pub enum UnOp {
  Neg
  Pos
  Not
  BitNot
  TypeOfOp
}

///|
pub enum BinOp {
  Add
  Sub
  Mul
  Div
  Mod
  Pow
  Eq
  Neq
  StrictEq
  StrictNeq
  Lt
  Lte
  Gt
  Gte
  LogAnd
  LogOr
  Nullish
  BitAnd
  BitOr
  BitXor
  Shl
  Shr
  InOp
}

///|
pub enum AssignOp {
  AssignEq
  AddAssign
  SubAssign
  MulAssign
  DivAssign
}

///|
pub enum ArrowBody {
  ExprBody(Expr)
  BlockBody(Array[Stmt])
}

///|
/// WasmGC algebraic expression AST (produced by Pratt expression parser).
pub enum Expr {
  NumLit(Int)
  FloatLit(String)
  StrLit(String)
  BoolLit(Bool)
  NullLit
  UndefinedLit
  Ident(String)
  TemplateLit(Array[String], Array[Expr])
  ArrayLit(Array[Expr])
  ObjectLit(Array[(String, Expr)])
  Unary(UnOp, Expr)
  Binary(BinOp, Expr, Expr)
  Assign(AssignOp, Expr, Expr)
  Ternary(Expr, Expr, Expr)
  Call(Expr, Array[TypeExpr], Array[Expr])
  Member(Expr, String, Bool)
  Index(Expr, Expr)
  Await(Expr)
  AsExpr(Expr, TypeExpr)
  NonNull(Expr)
  ArrowFn(Bool, Array[TypeParam], Array[Param], TypeExpr?, ArrowBody)
  NewExpr(Expr, Array[TypeExpr], Array[Expr])
}

///|
pub enum VarKind {
  ConstVar
  LetVar
  MutVar
}

///|
pub enum Visibility {
  PubVis
  PrivVis
  ProtVis
}

///|
pub enum ClassMember {
  ClassField(Visibility, Bool, String, TypeExpr?, Expr?)
  ClassCtor(Array[Param], Array[Stmt])
  ClassMethod(Visibility, Bool, String, Array[TypeParam], Array[Param], TypeExpr?, Array[Stmt])
}

///|
/// WasmGC algebraic statement and declaration AST.
pub enum Stmt {
  Interface(String, Array[TypeParam], Array[TypeExpr], Array[PropSig], Bool)
  TypeAlias(String, Array[TypeParam], TypeExpr, Bool)
  EnumDecl(String, Array[(String, Expr?)], Bool)
  FnDecl(String, Bool, Array[TypeParam], Array[Param], TypeExpr?, Array[Stmt], Bool)
  ClassDecl(String, Array[TypeParam], TypeExpr?, Array[TypeExpr], Array[ClassMember], Bool)
  VarDecl(VarKind, String, TypeExpr?, Expr?, Bool)
  Return(Expr?)
  BreakStmt
  ContinueStmt
  IfStmt(Expr, Array[Stmt], Array[Stmt]?)
  WhileStmt(Expr, Array[Stmt])
  ForOfStmt(String, Expr, Array[Stmt])
  TryCatch(Array[Stmt], String?, Array[Stmt], Array[Stmt]?)
  ThrowStmt(Expr)
  ImportDecl(Array[String], String)
  ExprStmt(Expr)
}

///|
pub struct Program {
  stmts : Array[Stmt]
}
