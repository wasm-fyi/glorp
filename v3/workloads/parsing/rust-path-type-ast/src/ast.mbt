///|
pub suberror RustSyntaxError {
  RustLexError(String, Int, Int)
  RustParseError(String, Int, Int)
}

///|
pub enum Mutability {
  NotMut
  Mut
}

///|
pub enum TraitBoundModifier {
  BoundNone
  BoundMaybe
  BoundMaybeConst
}

///|
pub struct Lifetime {
  name : String
}

///|
pub enum ConstExpr {
  ConstLit(Int64)
  ConstBool(Bool)
  ConstIdent(String)
  ConstBinOp(String, ConstExpr, ConstExpr)
  ConstNeg(ConstExpr)
  ConstBlock(String)
}

///|
pub struct TypePath {
  leading_colon : Bool
  segments : Array[PathSegment]
}

///|
pub struct QSelfPath {
  self_ty : RustType
  trait_path : TypePath?
  segments : Array[PathSegment]
}

///|
pub struct PathSegment {
  ident : String
  args : PathArguments
}

///|
pub enum PathArguments {
  NoArgs
  AngleBracketed(Bool, Array[GenericArg]) // turbofish_colon, args
  Parenthesized(Array[RustType], RustType?)
}

///|
pub enum GenericArg {
  ArgLifetime(Lifetime)
  ArgType(RustType)
  ArgConst(ConstExpr)
  ArgAssocType(String, Array[GenericArg], RustType)
  ArgAssocConst(String, ConstExpr)
  ArgConstraint(String, Array[GenericArg], Array[TypeParamBound])
}

///|
pub struct PolyTraitRef {
  bound_lifetimes : Array[GenericParam]
  path : TypePath
}

///|
pub enum TypeParamBound {
  TraitBound(PolyTraitRef, TraitBoundModifier)
  LifetimeBound(Lifetime)
  UseBound(Array[String])
}

///|
pub enum GenericParam {
  LifetimeParam(Lifetime, Array[Lifetime])
  TypeParam(String, Array[TypeParamBound], RustType?)
  ConstParam(String, RustType, ConstExpr?)
}

///|
pub enum WherePredicate {
  BoundPredicate(Array[GenericParam], RustType, Array[TypeParamBound])
  LifetimePredicate(Lifetime, Array[Lifetime])
}

///|
pub enum RustType {
  TyPath(TypePath)
  TyQSelf(QSelfPath)
  TyRef(Lifetime?, Mutability, RustType)
  TyPtr(Mutability, RustType)
  TyTuple(Array[RustType])
  TySlice(RustType)
  TyArray(RustType, ConstExpr)
  TyFnPtr(Array[GenericParam], Array[RustType], Bool, RustType?)
  TyImplTrait(Array[TypeParamBound])
  TyDynTrait(Array[TypeParamBound])
  TyInfer
  TyNever
  TyParen(RustType)
  TyMacro(TypePath, String)
}

///|
pub enum ExprNode {
  ExprPath(TypePath)
  ExprQSelf(QSelfPath)
  ExprLit(String)
  ExprCall(ExprNode, Array[ExprNode])
  ExprMethodCall(ExprNode, PathSegment, Array[ExprNode])
  ExprField(ExprNode, String)
  ExprClosure(Array[String], ExprNode)
  ExprTuple(Array[ExprNode])
  ExprBlock(Array[ExprNode])
}

///|
pub struct FnParamDecl {
  name : String
  ty : RustType
}

///|
pub enum RustItem {
  ItemFn(String, Array[GenericParam], Array[FnParamDecl], RustType?, Array[WherePredicate])
  ItemTypeAlias(String, Array[GenericParam], Array[WherePredicate], RustType)
  ItemImpl(Array[GenericParam], TypePath?, RustType, Array[WherePredicate], Array[RustItem])
  ItemTrait(String, Array[GenericParam], Array[TypeParamBound], Array[WherePredicate], Array[RustItem])
  ItemExpr(ExprNode)
  ItemStandaloneType(RustType)
}
