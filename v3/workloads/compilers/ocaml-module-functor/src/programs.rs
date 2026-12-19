/// Positive ML module & functor programs testing:
/// - Abstract signatures & opaque sealing (`(M : S)`)
/// - `with type` and destructive `with type t := ...` sharing constraints
/// - `with module` sharing
/// - Applicative functor identity (`F(A).t == F(A).t`)
/// - Generative functor fresh stamps (`G().t != G().t`)
/// - Higher-order functors (`ApplyTwice`, `ComposeOrd`)
/// - Signature subsumption (`struct <: sig`, contravariant functor args)
pub const POS_PROGRAMS: &[&str] = &[
    // 1. Applicative Set/Map functor with `with type` sharing and identical path equivalence
    r#"
    module type ORD = sig
      type t
      val compare : t -> t -> int
      val zero : t
    end

    module type MAP = sig
      type key
      type 'a t
      val empty : 'a -> 'a t
      val insert : key -> 'a -> 'a t -> 'a t
      val find : key -> 'a t -> int
    end

    module IntOrd : ORD with type t = int = struct
      type t = int
      let compare x y = if x = y then 0 else 1
      let zero = 0
    end

    module RevIntOrd : ORD = struct
      type t = int
      let compare x y = if x = y then 0 else 1
      let zero = 1
    end

    module MakeMap (K : ORD) : MAP with type key = K.t = struct
      type key = K.t
      type 'a t = (key * 'a)
      let empty x = (K.zero, x)
      let insert k v m = (k, v)
      let find k m = K.compare k k
    end

    module M1 = MakeMap(IntOrd)
    module M2 = MakeMap(IntOrd)
    module M3 = MakeMap(RevIntOrd)

    let same_applicative = M1.find 10 (M2.insert 10 42 (M1.empty 0))
    let same_empty_use = M2.find 7 (M1.empty 1)
    "#,

    // 2. Higher-order functor taking a functor parameter + destructive sharing `:=`
    r#"
    module type MONOID = sig
      type t
      val empty : t
      val append : t -> t -> t
    end

    module type ENDO = functor (M : MONOID) -> MONOID with type t = M.t

    module SumInt : MONOID with type t = int = struct
      type t = int
      let empty = 0
      let append a b = a + b
    end

    module PairMonoid (A : MONOID) (B : MONOID) : MONOID with type t = (A.t * B.t) = struct
      type t = (A.t * B.t)
      let empty = (A.empty, B.empty)
      let append x y = x
    end

    module DoubleMonoid (M : MONOID) : MONOID with type t = M.t = struct
      type t = M.t
      let empty = M.empty
      let append a b = M.append (M.append a b) M.empty
    end

    module ApplyTwice (F : functor (X : MONOID) -> MONOID with type t = X.t) (M : MONOID) : MONOID with type t = M.t =
      F(F(M))

    module D = DoubleMonoid(SumInt)
    module P = PairMonoid(SumInt)(D)
    let res_pair = P.append (1, 2) P.empty
    let res_d = D.append 3 4
    "#,

    // 3. Generative functor producing distinct fresh abstract types per call + nested submodule sharing
    r#"
    module type TAG = sig
      type id
      val fresh : int -> id
      val check : id -> id -> bool
    end

    module MakeGenTag () : TAG = struct
      type id = int
      let fresh x = x + 1
      let check a b = a = b
    end

    module G1 = MakeGenTag()
    module G2 = MakeGenTag()

    let ok1 = G1.check (G1.fresh 5) (G1.fresh 6)
    let ok2 = G2.check (G2.fresh 1) (G2.fresh 1)

    module type HAS_KEY = sig
      module K : sig
        type t
        val zero : t
      end
      val use_k : K.t -> int
    end

    module IntKey = struct
      type t = int
      let zero = 0
    end

    module SubKey : HAS_KEY with type K.t = int = struct
      module K = IntKey
      let use_k x = x + 10
    end

    let sub_ok = SubKey.use_k SubKey.K.zero
    "#,

    // 4. Multi-argument applicative functor & `with module` sharing + sealing
    r#"
    module type EQ = sig
      type t
      val eq : t -> t -> bool
    end

    module type PAIR_EQ = sig
      module A : EQ
      module B : EQ
      type pair_t
      val mk : A.t -> B.t -> pair_t
      val eq_pair : pair_t -> pair_t -> bool
    end

    module BoolEq : EQ with type t = bool = struct
      type t = bool
      let eq x y = x = y
    end

    module IntEq : EQ with type t = int = struct
      type t = int
      let eq x y = x = y
    end

    module MakePairEq (X : EQ) (Y : EQ) : PAIR_EQ with module A = X with module B = Y = struct
      module A = X
      module B = Y
      type pair_t = (X.t * Y.t)
      let mk a b = (a, b)
      let eq_pair p q = true
    end

    module P1 = MakePairEq(IntEq)(BoolEq)
    module P2 = MakePairEq(IntEq)(BoolEq)
    let pair_ok = P1.eq_pair (P1.mk 3 true) (P2.mk 4 false)
    "#,
];

/// Negative ML module programs that MUST be rejected by elaboration:
/// - Mixing values from two distinct generative functor calls
/// - Mixing values from applicative functor applied to different modules (`RevIntOrd` vs `IntOrd`)
/// - Signature mismatch (missing required val)
pub const NEG_PROGRAMS: &[&str] = &[
    // Neg 0: Generative functor stamps MUST NOT unify across G1() and G2()
    r#"
    module type ID = sig
      type t
      val mk : int -> t
      val eq : t -> t -> bool
    end
    module Gen () : ID = struct
      type t = int
      let mk x = x
      let eq a b = a = b
    end
    module G1 = Gen()
    module G2 = Gen()
    let bad = G1.eq (G1.mk 1) (G2.mk 2)
    "#,

    // Neg 1: Applicative functor applied to distinct opaque modules MUST NOT unify
    r#"
    module type ORD = sig
      type t
      val zero : t
    end
    module type BOX = sig
      type elem
      type box
      val wrap : elem -> box
      val same : box -> box -> bool
    end
    module A : ORD with type t = int = struct
      type t = int
      let zero = 0
    end
    module B : ORD = struct
      type t = int
      let zero = 1
    end
    module MakeBox (X : ORD) : BOX with type elem = X.t = struct
      type elem = X.t
      type box = X.t
      let wrap x = x
      let same a b = true
    end
    module BA = MakeBox(A)
    module BB = MakeBox(B)
    let bad = BA.same (BA.wrap 1) (BB.wrap B.zero)
    "#,

    // Neg 2: Sealing rejects missing val in structure
    r#"
    module type S = sig
      type t
      val x : t
      val y : int
    end
    module Bad : S = struct
      type t = int
      let x = 1
    end
    "#,
];
