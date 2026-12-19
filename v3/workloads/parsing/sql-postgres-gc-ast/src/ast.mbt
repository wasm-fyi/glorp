pub enum UnaryOpKind {
  Neg
  Pos
  LogicalNot
}

pub enum BinaryOpKind {
  Add
  Sub
  Mul
  Div
  Mod
  Pow
  Concat
  Eq
  Neq
  Lt
  Lte
  Gt
  Gte
  And
  Or
  Like
  NotLike
  ILike
  NotILike
  SimilarTo
  RegexMatch
  RegexIMatch
  RegexNotMatch
  JsonArrow
  JsonArrowText
  JsonHashArrow
  JsonHashArrowText
  JsonContains
  JsonContained
  JsonExists
  JsonExistsAny
  JsonExistsAll
}

pub enum FrameUnits {
  Rows
  Range
  Groups
}

pub enum FrameBound {
  UnboundedPreceding
  Preceding(Expr)
  CurrentRow
  Following(Expr)
  UnboundedFollowing
}

pub enum FrameExclusion {
  NoOthers
  CurrentRow
  Group
  Ties
}

pub struct WindowFrame {
  units : FrameUnits
  start_bound : FrameBound
  end_bound : FrameBound?
  exclusion : FrameExclusion
}

pub struct OrderItem {
  expr : Expr
  desc : Bool
  nulls_first : Bool?
}

pub struct WindowSpec {
  name : String?
  base_window : String?
  partition_by : Array[Expr]
  order_by : Array[OrderItem]
  frame : WindowFrame?
}

pub enum WindowRef {
  Named(String)
  Inline(WindowSpec)
}

pub enum Expr {
  Ident(String)
  CompoundIdent(Array[String])
  IntLit(Int64)
  FloatLit(String)
  StrLit(String)
  BoolLit(Bool)
  NullLit
  Param(Int)
  Unary(UnaryOpKind, Expr)
  Binary(BinaryOpKind, Expr, Expr)
  TypeCast(Expr, String)
  ArrayLit(Array[Expr])
  ArrayIndex(Expr, Expr)
  FuncCall(String, Array[Expr], Bool, Expr?, WindowRef?)
  CaseWhen(Expr?, Array[(Expr, Expr)], Expr?)
  Between(Expr, Expr, Expr, Bool)
  InList(Expr, Array[Expr], Bool)
  InSubquery(Expr, SelectStmt, Bool)
  IsNull(Expr, Bool)
  Exists(SelectStmt, Bool)
  SubqueryExpr(SelectStmt)
  Extract(String, Expr)
  Coalesce(Array[Expr])
  RowExpr(Array[Expr])
}

pub enum SelectItem {
  Wildcard
  QualifiedWildcard(String)
  ExprItem(Expr, String?)
}

pub enum JoinKind {
  Inner
  Left
  Right
  Full
  Cross
}

pub enum TableRef {
  BaseTable(String?, String, String?)
  SubqueryTable(SelectStmt, String?, Bool)
  TableFunc(String, Array[Expr], String?, Bool, Bool)
  JoinTable(JoinKind, TableRef, TableRef, Expr?, Array[String])
}

pub enum CteMaterialized {
  MatDefault
  Materialized
  NotMaterialized
}

pub struct CteItem {
  name : String
  columns : Array[String]
  materialized : CteMaterialized
  query : SelectStmt
}

pub enum SetOpKind {
  Union
  Intersect
  Except
}

pub struct SetOpTail {
  op : SetOpKind
  all : Bool
  right : SelectStmt
}

pub struct LockingClause {
  for_update : Bool
  skip_locked : Bool
}

pub struct SelectStmt {
  ctes : Array[CteItem]
  recursive : Bool
  distinct : Bool
  distinct_on : Array[Expr]
  projection : Array[SelectItem]
  from_list : Array[TableRef]
  where_clause : Expr?
  group_by : Array[Expr]
  having : Expr?
  windows : Array[WindowSpec]
  set_op : SetOpTail?
  order_by : Array[OrderItem]
  limit : Expr?
  offset : Expr?
  locking : LockingClause?
}

pub enum ConflictAction {
  DoNothing
  DoUpdate(Array[(String, Expr)], Expr?)
}

pub enum InsertSource {
  ValuesRows(Array[Array[Expr]])
  QuerySource(SelectStmt)
}

pub struct InsertStmt {
  ctes : Array[CteItem]
  recursive : Bool
  table_name : String
  columns : Array[String]
  source : InsertSource
  conflict_cols : Array[String]
  conflict_action : ConflictAction?
  returning : Array[SelectItem]
}

pub struct UpdateStmt {
  ctes : Array[CteItem]
  recursive : Bool
  table_name : String
  alias_name : String?
  assignments : Array[(String, Expr)]
  from_list : Array[TableRef]
  where_clause : Expr?
  returning : Array[SelectItem]
}

pub struct DeleteStmt {
  ctes : Array[CteItem]
  recursive : Bool
  table_name : String
  alias_name : String?
  using_list : Array[TableRef]
  where_clause : Expr?
  returning : Array[SelectItem]
}

pub enum ColConstraint {
  NotNull
  PrimaryKey
  Unique
  DefaultVal(Expr)
  CheckExpr(Expr)
  References(String, String?)
  GeneratedAlways(Expr)
}

pub struct ColumnDef {
  name : String
  type_name : String
  constraints : Array[ColConstraint]
}

pub struct CreateTableStmt {
  temp : Bool
  if_not_exists : Bool
  name : String
  columns : Array[ColumnDef]
  table_constraints : Array[(String?, ColConstraint)]
  partition_by : (String, Array[Expr])?
}

pub struct CreateIndexStmt {
  unique : Bool
  concurrently : Bool
  if_not_exists : Bool
  name : String
  table_name : String
  method_name : String
  exprs : Array[Expr]
  include_cols : Array[String]
  where_clause : Expr?
}

pub enum AlterAction {
  AddColumn(ColumnDef)
  DropColumn(String)
  SetColDefault(String, Expr)
  AddTableConstraint(String, ColConstraint)
  RenameColumn(String, String)
}

pub struct AlterTableStmt {
  table_name : String
  actions : Array[AlterAction]
}

pub enum Statement {
  Select(SelectStmt)
  Insert(InsertStmt)
  Update(UpdateStmt)
  Delete(DeleteStmt)
  CreateTable(CreateTableStmt)
  CreateIndex(CreateIndexStmt)
  AlterTable(AlterTableStmt)
}

pub enum ParseOutcome {
  Parsed(Statement)
  Recovered(Int, Int, Int, String)
}
