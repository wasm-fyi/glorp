import {
  CON_BRANCH,
  CON_CONS,
  CON_LEAF,
  CON_NIL,
  PRIM_ADD,
  PRIM_EQ,
  PRIM_LE,
  PRIM_LT,
  PRIM_MOD,
  PRIM_MUL,
  PRIM_SUB,
  StgAlt,
  StgBind,
  StgExpr,
  bindCon,
  bindFun,
  bindThk,
  mkApp,
  mkCase,
  mkCon,
  mkLet,
  mkLit,
  mkPrim,
  mkVar,
} from "./stg_ast";

// Variable ID helper generator for clean readable STG AST construction
class Names {
  private nextId: i32 = 1;
  fresh(): i32 {
    const id = this.nextId;
    this.nextId += 1;
    return id;
  }
}

// Helper: case lhs of l -> case rhs of r -> prim(op, l, r)
function strictPrim(n: Names, op: i32, lhs: StgExpr, rhs: StgExpr): StgExpr {
  const lv = n.fresh();
  const rv = n.fresh();
  return mkCase(
    lhs,
    lv,
    [],
    mkCase(rhs, rv, [], mkPrim(op, mkVar(lv), mkVar(rv)))
  );
}

// Helper: strict if (condExpr == 0) then elseBr else thenBr
function stgIfEqZero(
  n: Names,
  condExpr: StgExpr,
  thenBr: StgExpr,
  elseBr: StgExpr
): StgExpr {
  const cv = n.fresh();
  return mkCase(condExpr, cv, [new StgAlt(0, [], thenBr)], elseBr);
}

// Program 1: Shared call-by-need diamond (evaluates thunk once, hits indirection 4x)
export function buildSharedCallByNeed(): StgExpr {
  const n = new Names();
  const sumRec = n.fresh();
  const lo = n.fresh();
  const hi = n.fresh();
  const acc = n.fresh();
  const sharedThk = n.fresh();
  const v1 = n.fresh();
  const v2 = n.fresh();
  const v3 = n.fresh();
  const v4 = n.fresh();
  const nextLo = n.fresh();
  const nextAcc = n.fresh();

  const sumFn = bindFun(
    sumRec,
    [lo, hi, acc],
    mkLit(0)
  );
  sumFn.body = stgIfEqZero(
    n,
    strictPrim(n, PRIM_LE, mkVar(lo), mkVar(hi)),
    mkVar(acc),
    mkLet(
      false,
      [
        bindThk(nextLo, strictPrim(n, PRIM_ADD, mkVar(lo), mkLit(1))),
        bindThk(
          nextAcc,
          strictPrim(
            n,
            PRIM_ADD,
            mkVar(acc),
            strictPrim(n, PRIM_MUL, mkVar(lo), mkVar(lo))
          )
        ),
      ],
      mkApp(sumRec, [nextLo, hi, nextAcc])
    )
  );

  const one = n.fresh();
  const thirty = n.fresh();
  const zero = n.fresh();

  return mkLet(
    true,
    [
      sumFn,
      bindThk(one, mkLit(1)),
      bindThk(thirty, mkLit(30)),
      bindThk(zero, mkLit(0)),
      bindThk(sharedThk, mkApp(sumRec, [one, thirty, zero])),
    ],
    mkCase(
      mkVar(sharedThk),
      v1,
      [],
      mkCase(
        mkVar(sharedThk),
        v2,
        [],
        mkCase(
          mkVar(sharedThk),
          v3,
          [],
          mkCase(
            mkVar(sharedThk),
            v4,
            [],
            mkPrim(
              PRIM_ADD,
              mkPrim(PRIM_ADD, mkVar(v1), mkVar(v2)),
              mkPrim(PRIM_ADD, mkVar(v3), mkVar(v4))
            )
          )
        )
      )
    )
  );
}

// Program 2: Cyclic blackhole trap: letrec x = case x of v -> v + 1 in x
export function buildBlackholeCycle(): StgExpr {
  const n = new Names();
  const x = n.fresh();
  const v = n.fresh();
  return mkLet(
    true,
    [
      bindThk(
        x,
        mkCase(mkVar(x), v, [], mkPrim(PRIM_ADD, mkVar(v), mkLit(1)))
      ),
    ],
    mkVar(x)
  );
}

// Common lazy list combinators builder
class ListLib {
  take: i32;
  sumList: i32;
  zipWith: i32;
  map: i32;
  tail: i32;
  filterNotDiv: i32;
  natsFrom: i32;
  binds: StgBind[];

  constructor(n: Names) {
    this.take = n.fresh();
    this.sumList = n.fresh();
    this.zipWith = n.fresh();
    this.map = n.fresh();
    this.tail = n.fresh();
    this.filterNotDiv = n.fresh();
    this.natsFrom = n.fresh();
    this.binds = [];

    // tail xs = case xs of Cons _ t -> t; Nil -> Nil
    {
      const xs = n.fresh();
      const h = n.fresh();
      const t = n.fresh();
      this.binds.push(
        bindFun(
          this.tail,
          [xs],
          mkCase(
            mkVar(xs),
            -1,
            [
              new StgAlt(CON_CONS, [h, t], mkVar(t)),
              new StgAlt(CON_NIL, [], mkCon(CON_NIL, [])),
            ],
            mkCon(CON_NIL, [])
          )
        )
      );
    }

    // take k xs = if k <= 0 then Nil else case xs of Cons h t -> Cons h (take (k-1) t)
    {
      const k = n.fresh();
      const xs = n.fresh();
      const kv = n.fresh();
      const h = n.fresh();
      const t = n.fresh();
      const km1 = n.fresh();
      const rest = n.fresh();
      this.binds.push(
        bindFun(
          this.take,
          [k, xs],
          mkCase(
            mkVar(k),
            kv,
            [],
            stgIfEqZero(
              n,
              mkPrim(PRIM_LE, mkVar(kv), mkLit(0)),
              mkCase(
                mkVar(xs),
                -1,
                [
                  new StgAlt(CON_NIL, [], mkCon(CON_NIL, [])),
                  new StgAlt(
                    CON_CONS,
                    [h, t],
                    mkLet(
                      false,
                      [
                        bindThk(km1, mkPrim(PRIM_SUB, mkVar(kv), mkLit(1))),
                        bindThk(rest, mkApp(this.take, [km1, t])),
                      ],
                      mkCon(CON_CONS, [h, rest])
                    )
                  ),
                ],
                mkCon(CON_NIL, [])
              ),
              mkCon(CON_NIL, [])
            )
          )
        )
      );
    }

    // sumList xs = sumAcc xs 0 (strict tail accumulator)
    {
      const sumAcc = n.fresh();
      const xs = n.fresh();
      const acc = n.fresh();
      const h = n.fresh();
      const t = n.fresh();
      const hv = n.fresh();
      const av = n.fresh();
      const nextAcc = n.fresh();
      this.binds.push(
        bindFun(
          sumAcc,
          [xs, acc],
          mkCase(
            mkVar(xs),
            -1,
            [
              new StgAlt(CON_NIL, [], mkVar(acc)),
              new StgAlt(
                CON_CONS,
                [h, t],
                mkCase(
                  mkVar(h),
                  hv,
                  [],
                  mkCase(
                    mkVar(acc),
                    av,
                    [],
                    mkLet(
                      false,
                      [
                        bindThk(
                          nextAcc,
                          mkPrim(PRIM_ADD, mkVar(av), mkVar(hv))
                        ),
                      ],
                      mkApp(sumAcc, [t, nextAcc])
                    )
                  )
                )
              ),
            ],
            mkVar(acc)
          )
        )
      );
      const xsTop = n.fresh();
      const zero = n.fresh();
      this.binds.push(
        bindFun(
          this.sumList,
          [xsTop],
          mkLet(false, [bindThk(zero, mkLit(0))], mkApp(sumAcc, [xsTop, zero]))
        )
      );
    }

    // zipWith f xs ys = case xs of Cons x xt -> case ys of Cons y yt -> Cons (f x y) (zipWith f xt yt)
    {
      const f = n.fresh();
      const xs = n.fresh();
      const ys = n.fresh();
      const x = n.fresh();
      const xt = n.fresh();
      const y = n.fresh();
      const yt = n.fresh();
      const hd = n.fresh();
      const tl = n.fresh();
      this.binds.push(
        bindFun(
          this.zipWith,
          [f, xs, ys],
          mkCase(
            mkVar(xs),
            -1,
            [
              new StgAlt(
                CON_CONS,
                [x, xt],
                mkCase(
                  mkVar(ys),
                  -1,
                  [
                    new StgAlt(
                      CON_CONS,
                      [y, yt],
                      mkLet(
                        false,
                        [
                          bindThk(hd, mkApp(f, [x, y])),
                          bindThk(tl, mkApp(this.zipWith, [f, xt, yt])),
                        ],
                        mkCon(CON_CONS, [hd, tl])
                      )
                    ),
                  ],
                  mkCon(CON_NIL, [])
                )
              ),
            ],
            mkCon(CON_NIL, [])
          )
        )
      );
    }

    // map f xs = case xs of Cons x xt -> Cons (f x) (map f xt); Nil -> Nil
    {
      const f = n.fresh();
      const xs = n.fresh();
      const x = n.fresh();
      const xt = n.fresh();
      const hd = n.fresh();
      const tl = n.fresh();
      this.binds.push(
        bindFun(
          this.map,
          [f, xs],
          mkCase(
            mkVar(xs),
            -1,
            [
              new StgAlt(
                CON_CONS,
                [x, xt],
                mkLet(
                  false,
                  [
                    bindThk(hd, mkApp(f, [x])),
                    bindThk(tl, mkApp(this.map, [f, xt])),
                  ],
                  mkCon(CON_CONS, [hd, tl])
                )
              ),
            ],
            mkCon(CON_NIL, [])
          )
        )
      );
    }

    // filterNotDiv p xs = case xs of Cons x xt -> if x % p == 0 then filterNotDiv p xt else Cons x (filterNotDiv p xt)
    {
      const p = n.fresh();
      const xs = n.fresh();
      const x = n.fresh();
      const xt = n.fresh();
      const xv = n.fresh();
      const pv = n.fresh();
      const tl = n.fresh();
      this.binds.push(
        bindFun(
          this.filterNotDiv,
          [p, xs],
          mkCase(
            mkVar(xs),
            -1,
            [
              new StgAlt(
                CON_CONS,
                [x, xt],
                mkCase(
                  mkVar(x),
                  xv,
                  [],
                  mkCase(
                    mkVar(p),
                    pv,
                    [],
                    stgIfEqZero(
                      n,
                      mkPrim(PRIM_MOD, mkVar(xv), mkVar(pv)),
                      mkApp(this.filterNotDiv, [p, xt]),
                      mkLet(
                        false,
                        [bindThk(tl, mkApp(this.filterNotDiv, [p, xt]))],
                        mkCon(CON_CONS, [x, tl])
                      )
                    )
                  )
                )
              ),
            ],
            mkCon(CON_NIL, [])
          )
        )
      );
    }

    // natsFrom k = Cons k (natsFrom (k + 1))
    {
      const k = n.fresh();
      const kp1 = n.fresh();
      const tl = n.fresh();
      this.binds.push(
        bindFun(
          this.natsFrom,
          [k],
          mkLet(
            false,
            [
              bindThk(kp1, strictPrim(n, PRIM_ADD, mkVar(k), mkLit(1))),
              bindThk(tl, mkApp(this.natsFrom, [kp1])),
            ],
            mkCon(CON_CONS, [k, tl])
          )
        )
      );
    }
  }
}

// Program 3: Infinite Fibonacci stream: fibs = 0 : 1 : zipWith (+) fibs (tail fibs); sum (take 22 fibs)
export function buildInfiniteFibs(): StgExpr {
  const n = new Names();
  const lib = new ListLib(n);

  const addFn = n.fresh();
  const a = n.fresh();
  const b = n.fresh();
  const zero = n.fresh();
  const one = n.fresh();
  const fibs = n.fresh();
  const fibs1 = n.fresh();
  const tailFibs = n.fresh();
  const restFibs = n.fresh();
  const count = n.fresh();
  const taken = n.fresh();

  const allBinds = lib.binds.concat([
    bindFun(addFn, [a, b], strictPrim(n, PRIM_ADD, mkVar(a), mkVar(b))),
    bindThk(zero, mkLit(0)),
    bindThk(one, mkLit(1)),
    bindThk(tailFibs, mkApp(lib.tail, [fibs])),
    bindThk(restFibs, mkApp(lib.zipWith, [addFn, fibs, tailFibs])),
    bindCon(fibs1, CON_CONS, [one, restFibs]),
    bindCon(fibs, CON_CONS, [zero, fibs1]),
    bindThk(count, mkLit(22)),
    bindThk(taken, mkApp(lib.take, [count, fibs])),
  ]);

  return mkLet(true, allBinds, mkApp(lib.sumList, [taken]));
}

// Program 4: Infinite Sieve of Eratosthenes: primes = sieve (natsFrom 2); sum (take 28 primes)
export function buildLazySievePrimes(): StgExpr {
  const n = new Names();
  const lib = new ListLib(n);

  const sieve = n.fresh();
  const xs = n.fresh();
  const p = n.fresh();
  const rest = n.fresh();
  const filtered = n.fresh();
  const nextPrimes = n.fresh();
  const two = n.fresh();
  const stream = n.fresh();
  const primes = n.fresh();
  const k = n.fresh();
  const taken = n.fresh();

  const allBinds = lib.binds.concat([
    bindFun(
      sieve,
      [xs],
      mkCase(
        mkVar(xs),
        -1,
        [
          new StgAlt(
            CON_CONS,
            [p, rest],
            mkLet(
              false,
              [
                bindThk(filtered, mkApp(lib.filterNotDiv, [p, rest])),
                bindThk(nextPrimes, mkApp(sieve, [filtered])),
              ],
              mkCon(CON_CONS, [p, nextPrimes])
            )
          ),
        ],
        mkCon(CON_NIL, [])
      )
    ),
    bindThk(two, mkLit(2)),
    bindThk(stream, mkApp(lib.natsFrom, [two])),
    bindThk(primes, mkApp(sieve, [stream])),
    bindThk(k, mkLit(28)),
    bindThk(taken, mkApp(lib.take, [k, primes])),
  ]);

  return mkLet(true, allBinds, mkApp(lib.sumList, [taken]));
}

// Program 5: Partial Application (PAP) chain & lazy map pipeline
export function buildPapPipeline(): StgExpr {
  const n = new Names();
  const lib = new ListLib(n);

  const mulAdd3 = n.fresh();
  const pa = n.fresh();
  const pb = n.fresh();
  const pc = n.fresh();
  const three = n.fresh();
  const five = n.fresh();
  const pap1 = n.fresh();
  const pap2 = n.fresh();
  const one = n.fresh();
  const nats = n.fresh();
  const k = n.fresh();
  const taken = n.fresh();
  const mapped = n.fresh();

  const allBinds = lib.binds.concat([
    bindFun(
      mulAdd3,
      [pa, pb, pc],
      strictPrim(
        n,
        PRIM_ADD,
        strictPrim(n, PRIM_MUL, mkVar(pa), mkVar(pb)),
        mkVar(pc)
      )
    ),
    bindThk(three, mkLit(3)),
    bindThk(five, mkLit(5)),
    bindThk(pap1, mkApp(mulAdd3, [three])), // PAP arity 3 with 1 arg
    bindThk(pap2, mkApp(pap1, [five])), // PAP arity 3 with 2 args!
    bindThk(one, mkLit(1)),
    bindThk(nats, mkApp(lib.natsFrom, [one])),
    bindThk(k, mkLit(25)),
    bindThk(taken, mkApp(lib.take, [k, nats])),
    bindThk(mapped, mkApp(lib.map, [pap2, taken])),
  ]);

  return mkLet(true, allBinds, mkApp(lib.sumList, [mapped]));
}

// Program 6: Infinite lazy binary tree pruned to depth 6
export function buildLazyTreePrune(): StgExpr {
  const n = new Names();
  const genTree = n.fresh();
  const pruneSum = n.fresh();
  const val = n.fresh();
  const lv = n.fresh();
  const rv = n.fresh();
  const ltree = n.fresh();
  const rtree = n.fresh();
  const d = n.fresh();
  const t = n.fresh();
  const dv = n.fresh();
  const nodeVal = n.fresh();
  const lsub = n.fresh();
  const rsub = n.fresh();
  const dm1 = n.fresh();
  const ls = n.fresh();
  const rs = n.fresh();

  const genBind = bindFun(
    genTree,
    [val],
    mkLet(
      false,
      [
        bindThk(
          lv,
          strictPrim(
            n,
            PRIM_ADD,
            strictPrim(n, PRIM_MUL, mkVar(val), mkLit(2)),
            mkLit(1)
          )
        ),
        bindThk(
          rv,
          strictPrim(
            n,
            PRIM_ADD,
            strictPrim(n, PRIM_MUL, mkVar(val), mkLit(2)),
            mkLit(2)
          )
        ),
        bindThk(ltree, mkApp(genTree, [lv])),
        bindThk(rtree, mkApp(genTree, [rv])),
      ],
      mkCon(CON_BRANCH, [val, ltree, rtree])
    )
  );

  const pruneBind = bindFun(
    pruneSum,
    [d, t],
    mkCase(
      mkVar(d),
      dv,
      [],
      stgIfEqZero(
        n,
        mkPrim(PRIM_LE, mkVar(dv), mkLit(0)),
        mkCase(
          mkVar(t),
          -1,
          [
            new StgAlt(
              CON_BRANCH,
              [nodeVal, lsub, rsub],
              mkLet(
                false,
                [
                  bindThk(dm1, mkPrim(PRIM_SUB, mkVar(dv), mkLit(1))),
                  bindThk(ls, mkApp(pruneSum, [dm1, lsub])),
                  bindThk(rs, mkApp(pruneSum, [dm1, rsub])),
                ],
                strictPrim(
                  n,
                  PRIM_ADD,
                  mkVar(nodeVal),
                  strictPrim(n, PRIM_ADD, mkVar(ls), mkVar(rs))
                )
              )
            ),
            new StgAlt(CON_LEAF, [], mkLit(0)),
          ],
          mkLit(0)
        ),
        mkLit(0)
      )
    )
  );

  const one = n.fresh();
  const six = n.fresh();
  const rootTree = n.fresh();

  return mkLet(
    true,
    [
      genBind,
      pruneBind,
      bindThk(one, mkLit(1)),
      bindThk(six, mkLit(6)),
      bindThk(rootTree, mkApp(genTree, [one])),
    ],
    mkApp(pruneSum, [six, rootTree])
  );
}
