/// Benchmark suite of 8 real Mini-ML programs exercising Hindley-Milner let-polymorphism,
/// recursive ADTs, curried higher-order closures, tuples, and deep nested pattern matching.
pub const MINIML_SUITE: &[(&str, &str)] = &[
    (
        "poly_list_pipeline",
        r#"
type 'a list = Nil | Cons of 'a * 'a list ;;

let rec map f xs =
  match xs with
  | Nil -> Nil
  | Cons(h, t) -> Cons(f h, map f t) ;;

let rec filter p xs =
  match xs with
  | Nil -> Nil
  | Cons(h, t) -> if p h then Cons(h, filter p t) else filter p t ;;

let rec fold_left f acc xs =
  match xs with
  | Nil -> acc
  | Cons(h, t) -> fold_left f (f acc h) t ;;

let rec rev_append xs acc =
  match xs with
  | Nil -> acc
  | Cons(h, t) -> rev_append t (Cons(h, acc)) ;;

let rec range a b =
  if a > b then Nil else Cons(a, range (a + 1) b) ;;

let make_affine a b = fun x -> a * x + b ;;

let xs = range 1 24 in
let ys = map (make_affine 3 2) xs in
let zs = filter (fun n -> n % 2 = 1 || n % 5 = 0) ys in
let rs = rev_append zs Nil in
fold_left (fun acc v -> acc * 3 + v) 7 rs
"#,
    ),
    (
        "bst_operations",
        r#"
type 'a tree = Leaf | Node of 'a tree * 'a * 'a tree ;;

let rec insert x t =
  match t with
  | Leaf -> Node(Leaf, x, Leaf)
  | Node(l, v, r) ->
      if x < v then Node(insert x l, v, r)
      else if x > v then Node(l, v, insert x r)
      else Node(l, v, r) ;;

let rec member x t =
  match t with
  | Leaf -> false
  | Node(l, v, r) ->
      if x = v then true
      else if x < v then member x l
      else member x r ;;

let rec tree_fold f acc t =
  match t with
  | Leaf -> acc
  | Node(l, v, r) ->
      let a1 = tree_fold f acc l in
      let a2 = f a1 v in
      tree_fold f a2 r ;;

let rec tree_map f t =
  match t with
  | Leaf -> Leaf
  | Node(l, v, r) -> Node(tree_map f l, f v, tree_map f r) ;;

let rec build_bst n seed t =
  if n = 0 then t
  else
    let next = (seed * 37 + 13) % 97 in
    build_bst (n - 1) next (insert next t) ;;

let t0 = build_bst 18 11 Leaf in
let t1 = tree_map (fun k -> k * 2 + 1) t0 in
let s = tree_fold (fun a v -> a + v) 0 t1 in
let bonus = (if member 25 t0 then 100 else 0) + (if member 50 t0 then 200 else 17) in
s + bonus
"#,
    ),
    (
        "expr_const_fold_opt",
        r#"
type expr =
  | Lit of int
  | Var of int
  | Neg of expr
  | Add of expr * expr
  | Mul of expr * expr ;;

let rec eval env e =
  match e with
  | Lit n -> n
  | Var id -> env id
  | Neg x -> -(eval env x)
  | Add(a, b) -> eval env a + eval env b
  | Mul(a, b) -> eval env a * eval env b ;;

let rec simplify e =
  match e with
  | Lit n -> Lit n
  | Var id -> Var id
  | Neg x ->
      (match simplify x with
       | Lit n -> Lit (-n)
       | Neg y -> y
       | sx -> Neg sx)
  | Add(a, b) ->
      (match (simplify a, simplify b) with
       | (Lit 0, r) -> r
       | (l, Lit 0) -> l
       | (Lit x, Lit y) -> Lit (x + y)
       | (l, r) -> Add(l, r))
  | Mul(a, b) ->
      (match (simplify a, simplify b) with
       | (Lit 0, _) -> Lit 0
       | (_, Lit 0) -> Lit 0
       | (Lit 1, r) -> r
       | (l, Lit 1) -> l
       | (Lit x, Lit y) -> Lit (x * y)
       | (l, r) -> Mul(l, r)) ;;

let rec ast_size e =
  match e with
  | Lit _ -> 1
  | Var _ -> 1
  | Neg x -> 1 + ast_size x
  | Add(a, b) -> 1 + ast_size a + ast_size b
  | Mul(a, b) -> 1 + ast_size a + ast_size b ;;

let env = fun id -> id * 7 + 3 in
let raw =
  Add(
    Mul(Add(Lit 0, Var 1), Add(Lit 2, Lit 3)),
    Add(
      Neg(Neg(Mul(Lit 1, Var 2))),
      Mul(Var 3, Lit 0)
    )
  ) in
let opt = simplify raw in
eval env raw * 31 + eval env opt * 17 + ast_size raw * 7 + ast_size opt
"#,
    ),
    (
        "okasaki_rbtree_balance",
        r#"
type color = Red | Black ;;
type rbt = Empty | Tree of color * rbt * int * rbt ;;

let balance c l v r =
  match (c, l, v, r) with
  | (Black, Tree(Red, Tree(Red, a, x, b), y, c2), z, d) ->
      Tree(Red, Tree(Black, a, x, b), y, Tree(Black, c2, z, d))
  | (Black, Tree(Red, a, x, Tree(Red, b, y, c2)), z, d) ->
      Tree(Red, Tree(Black, a, x, b), y, Tree(Black, c2, z, d))
  | (Black, a, x, Tree(Red, Tree(Red, b, y, c2), z, d)) ->
      Tree(Red, Tree(Black, a, x, b), y, Tree(Black, c2, z, d))
  | (Black, a, x, Tree(Red, b, y, Tree(Red, c2, z, d))) ->
      Tree(Red, Tree(Black, a, x, b), y, Tree(Black, c2, z, d))
  | (col, a, x, b) -> Tree(col, a, x, b) ;;

let rec ins x t =
  match t with
  | Empty -> Tree(Red, Empty, x, Empty)
  | Tree(c, l, y, r) ->
      if x < y then balance c (ins x l) y r
      else if x > y then balance c l y (ins x r)
      else Tree(c, l, y, r) ;;

let rb_insert x t =
  match ins x t with
  | Empty -> Empty
  | Tree(_, l, y, r) -> Tree(Black, l, y, r) ;;

let rec rb_checksum depth t =
  match t with
  | Empty -> 0
  | Tree(c, l, v, r) ->
      let cw = match c with | Red -> 3 | Black -> 5 in
      rb_checksum (depth + 1) l + v * (depth + 1) * cw + rb_checksum (depth + 1) r ;;

let rec insert_seq n t =
  if n = 0 then t
  else insert_seq (n - 1) (rb_insert ((n * 19 + 5) % 41) t) ;;

let t = insert_seq 22 Empty in
rb_checksum 1 t
"#,
    ),
    (
        "higher_order_combinators",
        r#"
let compose f g = fun x -> f (g x) ;;
let flip f = fun a b -> f b a ;;
let rec iter_n n f x =
  if n <= 0 then x else iter_n (n - 1) f (f x) ;;

let mk_poly a b c =
  let lin = fun x -> a * x + b in
  fun x -> lin x * x + c ;;

let rec fold_range a b f acc =
  if a > b then acc
  else fold_range (a + 1) b f (f acc a) ;;

let step = compose (fun x -> x + 3) (fun y -> y * 2) in
let f1 = iter_n 5 step 1 in
let p = mk_poly 2 5 11 in
let f2 = fold_range 1 12 (fun acc i -> acc + p i) 0 in
let sub = flip (fun x y -> x - y) in
f1 * 13 + f2 + sub 10 47
"#,
    ),
    (
        "option_result_monad",
        r#"
type 'a opt = None | Some of 'a ;;
type ('a, 'b) res = Ok of 'a | Err of 'b ;;

let bind_opt m f =
  match m with
  | None -> None
  | Some x -> f x ;;

let map_opt f m =
  match m with
  | None -> None
  | Some x -> Some (f x) ;;

let unwrap_or d m =
  match m with
  | None -> d
  | Some x -> x ;;

let safe_div a b =
  if b = 0 then Err 1 else Ok (a / b) ;;

let res_to_opt r =
  match r with
  | Ok v -> Some v
  | Err _ -> None ;;

let compute k =
  let o1 = res_to_opt (safe_div 1000 k) in
  let o2 = bind_opt o1 (fun q -> res_to_opt (safe_div (q + 45) (k - 3))) in
  unwrap_or (-7) (map_opt (fun v -> v * 3 + k) o2) ;;

let rec sum_k i acc =
  if i > 15 then acc
  else sum_k (i + 1) (acc + compute i) ;;

sum_k 0 0
"#,
    ),
    (
        "mergesort_algebraic_lists",
        r#"
type 'a list = Nil | Cons of 'a * 'a list ;;

let rec split xs =
  match xs with
  | Nil -> (Nil, Nil)
  | Cons(x, Nil) -> (Cons(x, Nil), Nil)
  | Cons(x, Cons(y, rest)) ->
      (match split rest with
       | (l, r) -> (Cons(x, l), Cons(y, r))) ;;

let rec merge xs ys =
  match (xs, ys) with
  | (Nil, r) -> r
  | (l, Nil) -> l
  | (Cons(x, xt), Cons(y, yt)) ->
      if x <= y then Cons(x, merge xt ys)
      else Cons(y, merge xs yt) ;;

let rec msort xs =
  match xs with
  | Nil -> Nil
  | Cons(x, Nil) -> Cons(x, Nil)
  | _ ->
      (match split xs with
       | (l, r) -> merge (msort l) (msort r)) ;;

let rec gen_list n seed =
  if n = 0 then Nil
  else
    let next = (seed * 29 + 17) % 89 in
    Cons(next, gen_list (n - 1) next) ;;

let rec weighted_hash idx xs =
  match xs with
  | Nil -> 0
  | Cons(h, t) -> h * idx + weighted_hash (idx + 1) t ;;

let unsorted = gen_list 24 7 in
let sorted = msort unsorted in
weighted_hash 1 sorted
"#,
    ),
    (
        "symbolic_differentiation",
        r#"
type sym =
  | Const of int
  | X
  | Sum of sym * sym
  | Prod of sym * sym ;;

let rec deriv e =
  match e with
  | Const _ -> Const 0
  | X -> Const 1
  | Sum(u, v) -> Sum(deriv u, deriv v)
  | Prod(u, v) -> Sum(Prod(deriv u, v), Prod(u, deriv v)) ;;

let rec simp e =
  match e with
  | Const n -> Const n
  | X -> X
  | Sum(a, b) ->
      (match (simp a, simp b) with
       | (Const 0, r) -> r
       | (l, Const 0) -> l
       | (Const x, Const y) -> Const (x + y)
       | (l, r) -> Sum(l, r))
  | Prod(a, b) ->
      (match (simp a, simp b) with
       | (Const 0, _) -> Const 0
       | (_, Const 0) -> Const 0
       | (Const 1, r) -> r
       | (l, Const 1) -> l
       | (Const x, Const y) -> Const (x * y)
       | (l, r) -> Prod(l, r)) ;;

let rec eval_at x e =
  match e with
  | Const n -> n
  | X -> x
  | Sum(a, b) -> eval_at x a + eval_at x b
  | Prod(a, b) -> eval_at x a * eval_at x b ;;

let poly = Sum(Prod(Prod(X, X), Sum(X, Const 2)), Sum(Prod(Const 5, X), Const 7)) in
let d1 = simp (deriv poly) in
let d2 = simp (deriv d1) in
eval_at 4 poly + eval_at 4 d1 * 11 + eval_at 4 d2 * 23
"#,
    ),
];
