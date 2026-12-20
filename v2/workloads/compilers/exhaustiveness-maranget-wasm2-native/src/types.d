module types;

extern(C) @nogc nothrow:

enum int MAX_TYPES = 16;
enum int MAX_CTORS_PER_TYPE = 8;
enum int MAX_ARITY = 4;

enum TypeId : int {
    Int = 0,
    Bool = 1,
    Option = 2,
    List = 3,
    Pair = 4,
    Op = 5,
    Expr = 6,
    Tree = 7,
    Color = 8,
    Result = 9,
    Packet = 10,
}

struct CtorDef {
    int type_id;
    int tag;
    int arity;
    int[MAX_ARITY] arg_types;
}

struct TypeDef {
    int id;
    bool is_open;
    int num_ctors;
    CtorDef[MAX_CTORS_PER_TYPE] ctors;
}

struct TypeRegistry {
    TypeDef[MAX_TYPES] defs;
    int num_types;
}

void init_type_registry(TypeRegistry* reg) {
    reg.num_types = 11;

    // 0: Int (open infinite type)
    reg.defs[TypeId.Int].id = TypeId.Int;
    reg.defs[TypeId.Int].is_open = true;
    reg.defs[TypeId.Int].num_ctors = 0;

    // 1: Bool = False | True
    reg.defs[TypeId.Bool].id = TypeId.Bool;
    reg.defs[TypeId.Bool].is_open = false;
    reg.defs[TypeId.Bool].num_ctors = 2;
    reg.defs[TypeId.Bool].ctors[0] = CtorDef(TypeId.Bool, 0, 0, [0, 0, 0, 0]);
    reg.defs[TypeId.Bool].ctors[1] = CtorDef(TypeId.Bool, 1, 0, [0, 0, 0, 0]);

    // 2: Option = None | Some(Int)
    reg.defs[TypeId.Option].id = TypeId.Option;
    reg.defs[TypeId.Option].is_open = false;
    reg.defs[TypeId.Option].num_ctors = 2;
    reg.defs[TypeId.Option].ctors[0] = CtorDef(TypeId.Option, 0, 0, [0, 0, 0, 0]);
    reg.defs[TypeId.Option].ctors[1] = CtorDef(TypeId.Option, 1, 1, [TypeId.Int, 0, 0, 0]);

    // 3: List = Nil | Cons(Int, List)
    reg.defs[TypeId.List].id = TypeId.List;
    reg.defs[TypeId.List].is_open = false;
    reg.defs[TypeId.List].num_ctors = 2;
    reg.defs[TypeId.List].ctors[0] = CtorDef(TypeId.List, 0, 0, [0, 0, 0, 0]);
    reg.defs[TypeId.List].ctors[1] = CtorDef(TypeId.List, 1, 2, [TypeId.Int, TypeId.List, 0, 0]);

    // 4: Pair = MkPair(Bool, Option)
    reg.defs[TypeId.Pair].id = TypeId.Pair;
    reg.defs[TypeId.Pair].is_open = false;
    reg.defs[TypeId.Pair].num_ctors = 1;
    reg.defs[TypeId.Pair].ctors[0] = CtorDef(TypeId.Pair, 0, 2, [TypeId.Bool, TypeId.Option, 0, 0]);

    // 5: Op = Add | Sub | Mul | Div
    reg.defs[TypeId.Op].id = TypeId.Op;
    reg.defs[TypeId.Op].is_open = false;
    reg.defs[TypeId.Op].num_ctors = 4;
    for (int t = 0; t < 4; t++) {
        reg.defs[TypeId.Op].ctors[t] = CtorDef(TypeId.Op, t, 0, [0, 0, 0, 0]);
    }

    // 6: Expr = Lit(Int) | Var(Int) | Neg(Expr) | Bin(Op, Expr, Expr)
    reg.defs[TypeId.Expr].id = TypeId.Expr;
    reg.defs[TypeId.Expr].is_open = false;
    reg.defs[TypeId.Expr].num_ctors = 4;
    reg.defs[TypeId.Expr].ctors[0] = CtorDef(TypeId.Expr, 0, 1, [TypeId.Int, 0, 0, 0]);
    reg.defs[TypeId.Expr].ctors[1] = CtorDef(TypeId.Expr, 1, 1, [TypeId.Int, 0, 0, 0]);
    reg.defs[TypeId.Expr].ctors[2] = CtorDef(TypeId.Expr, 2, 1, [TypeId.Expr, 0, 0, 0]);
    reg.defs[TypeId.Expr].ctors[3] = CtorDef(TypeId.Expr, 3, 3, [TypeId.Op, TypeId.Expr, TypeId.Expr, 0]);

    // 7: Tree = Leaf(Int) | Node(Tree, Bool, Tree)
    reg.defs[TypeId.Tree].id = TypeId.Tree;
    reg.defs[TypeId.Tree].is_open = false;
    reg.defs[TypeId.Tree].num_ctors = 2;
    reg.defs[TypeId.Tree].ctors[0] = CtorDef(TypeId.Tree, 0, 1, [TypeId.Int, 0, 0, 0]);
    reg.defs[TypeId.Tree].ctors[1] = CtorDef(TypeId.Tree, 1, 3, [TypeId.Tree, TypeId.Bool, TypeId.Tree, 0]);

    // 8: Color = Red | Green | Blue | Alpha(Int)
    reg.defs[TypeId.Color].id = TypeId.Color;
    reg.defs[TypeId.Color].is_open = false;
    reg.defs[TypeId.Color].num_ctors = 4;
    reg.defs[TypeId.Color].ctors[0] = CtorDef(TypeId.Color, 0, 0, [0, 0, 0, 0]);
    reg.defs[TypeId.Color].ctors[1] = CtorDef(TypeId.Color, 1, 0, [0, 0, 0, 0]);
    reg.defs[TypeId.Color].ctors[2] = CtorDef(TypeId.Color, 2, 0, [0, 0, 0, 0]);
    reg.defs[TypeId.Color].ctors[3] = CtorDef(TypeId.Color, 3, 1, [TypeId.Int, 0, 0, 0]);

    // 9: Result = Ok(Tree) | Err(Color)
    reg.defs[TypeId.Result].id = TypeId.Result;
    reg.defs[TypeId.Result].is_open = false;
    reg.defs[TypeId.Result].num_ctors = 2;
    reg.defs[TypeId.Result].ctors[0] = CtorDef(TypeId.Result, 0, 1, [TypeId.Tree, 0, 0, 0]);
    reg.defs[TypeId.Result].ctors[1] = CtorDef(TypeId.Result, 1, 1, [TypeId.Color, 0, 0, 0]);

    // 10: Packet = Ping(Int) | Data(Option, List) | Close(Bool, Result)
    reg.defs[TypeId.Packet].id = TypeId.Packet;
    reg.defs[TypeId.Packet].is_open = false;
    reg.defs[TypeId.Packet].num_ctors = 3;
    reg.defs[TypeId.Packet].ctors[0] = CtorDef(TypeId.Packet, 0, 1, [TypeId.Int, 0, 0, 0]);
    reg.defs[TypeId.Packet].ctors[1] = CtorDef(TypeId.Packet, 1, 2, [TypeId.Option, TypeId.List, 0, 0]);
    reg.defs[TypeId.Packet].ctors[2] = CtorDef(TypeId.Packet, 2, 2, [TypeId.Bool, TypeId.Result, 0, 0]);
}

const(CtorDef)* get_ctor(const(TypeRegistry)* reg, int type_id, int tag) {
    if (type_id < 0 || type_id >= reg.num_types) return null;
    const(TypeDef)* td = &reg.defs[type_id];
    if (tag < 0 || tag >= td.num_ctors) return null;
    return &td.ctors[tag];
}
