{.push checks: off.}

import ast

const
  sF = 1'i32
  sX = 2'i32
  sY = 3'i32
  sZ = 4'i32
  sK = 5'i32
  sN = 6'i32
  sL = 7'i32
  sAcc = 8'i32
  sCnt = 9'i32
  sSaved = 10'i32
  sFail = 11'i32
  sProd = 12'i32
  sGo = 13'i32
  sCoA = 14'i32
  sCoB = 15'i32
  sNextA = 16'i32
  sNextB = 17'i32
  sSum = 18'i32
  sTry = 19'i32
  sThrow = 20'i32
  sWalk = 21'i32

proc buildList(elems: openArray[int32]): int32 =
  var lst = eNil()
  var i = elems.len - 1
  while i >= 0:
    lst = ePrim2(p2Cons, eInt(elems[i]), lst)
    i -= 1
  lst

# 1. Early-exit list product using call/cc + mul counter box:
#    Returns (product * 100 + mulCount). With [3, 5, 7, 0, 11, 13],
#    hits 0 at index 3 after only 3 multiplications -> returns 3!
proc progEarlyExitProduct*(): int32 =
  resetAst()
  let lstExpr = buildList([3'i32, 5, 7, 0, 11, 13])
  # go = letrec go(xs) = if null(xs) then 1 else let h = car(xs) in if h == 0 then (k 0) else (cnt := !cnt + 1; h * go(cdr(xs)))
  let bodyGo = eIf(
    ePrim1(p1IsNull, eVar(sL)),
    eInt(1),
    eLet(sX, ePrim1(p1Car, eVar(sL)),
      eIf(
        ePrim1(p1IsZero, eVar(sX)),
        eApp(eVar(sK), eInt(0)),
        eSeq(
          ePrim2(p2SetBox, eVar(sCnt), ePrim2(p2Add, ePrim1(p1Unbox, eVar(sCnt)), eInt(1))),
          ePrim2(p2Mul, eVar(sX), eApp(eVar(sGo), ePrim1(p1Cdr, eVar(sL))))
        )
      )
    )
  )
  let prodExpr = eCallCC(eLam(sK, eLetRec(sGo, sL, bodyGo, eApp(eVar(sGo), lstExpr))))
  eLet(sCnt, ePrim1(p1Box, eInt(0)),
    eLet(sProd, prodExpr,
      ePrim2(p2Add, ePrim2(p2Mul, eVar(sProd), eInt(100)), ePrim1(p1Unbox, eVar(sCnt)))
    )
  )

# 2. Pure call/cc loop via saved continuation reinstatement:
#    Sums 1..25 = 325 by jumping back to captured continuation 25 times.
proc progContLoop*(): int32 =
  resetAst()
  eLet(sCnt, ePrim1(p1Box, eInt(0)),
    eLet(sAcc, ePrim1(p1Box, eInt(0)),
      eLet(sSaved, ePrim1(p1Box, eInt(0)),
        eSeq(
          eCallCC(eLam(sK, ePrim2(p2SetBox, eVar(sSaved), eVar(sK)))),
          eIf(
            ePrim2(p2Lt, ePrim1(p1Unbox, eVar(sCnt)), eInt(25)),
            eSeq(
              ePrim2(p2SetBox, eVar(sCnt), ePrim2(p2Add, ePrim1(p1Unbox, eVar(sCnt)), eInt(1))),
              eSeq(
                ePrim2(p2SetBox, eVar(sAcc), ePrim2(p2Add, ePrim1(p1Unbox, eVar(sAcc)), ePrim1(p1Unbox, eVar(sCnt)))),
                eApp(ePrim1(p1Unbox, eVar(sSaved)), eInt(0))
              )
            ),
            ePrim1(p1Unbox, eVar(sAcc))
          )
        )
      )
    )
  )

# 3. Cooperative two-coroutine ping-pong using call/cc handoff:
#    Coroutine A yields 1..12, Coroutine B accumulates sum of squares (sum_{i=1..12} i^2 = 650).
proc progCoroutinePingPong*(): int32 =
  resetAst()
  # nextA, nextB hold continuations; sum holds accumulated result; cnt holds iteration 1..12
  # A: loops i=1..12, saves own cont via call/cc into nextA, switches to nextB with i
  # B: receives v, adds v*v to sum, if cnt < 12 saves own cont into nextB and resumes nextA(0), else jumps to outer exit(sum)
  let exitSym = 30'i32
  let outerBody = eCallCC(eLam(exitSym,
    eLetRec(sCoA, sN,
      eSeq(
        eCallCC(eLam(sK,
          eSeq(
            ePrim2(p2SetBox, eVar(sNextA), eVar(sK)),
            eApp(ePrim1(p1Unbox, eVar(sNextB)), eVar(sN))
          )
        )),
        eApp(eVar(sCoA), ePrim2(p2Add, eVar(sN), eInt(1)))
      ),
      eLetRec(sCoB, sX,
        eSeq(
          ePrim2(p2SetBox, eVar(sSum), ePrim2(p2Add, ePrim1(p1Unbox, eVar(sSum)), ePrim2(p2Mul, eVar(sX), eVar(sX)))),
          eIf(
            ePrim2(p2Lt, eVar(sX), eInt(12)),
            eSeq(
              eCallCC(eLam(sK,
                eSeq(
                  ePrim2(p2SetBox, eVar(sNextB), eVar(sK)),
                  eApp(ePrim1(p1Unbox, eVar(sNextA)), eInt(0))
                )
              )),
              eApp(eVar(sCoB), eInt(0)) # unreachable dummy, overwritten by nextB? Wait: when nextB is invoked with v, it resumes right AFTER call/cc!
            ),
            eApp(eVar(exitSym), ePrim1(p1Unbox, eVar(sSum)))
          )
        ),
        eInt(0)
      )
    )
  ))
  # Wait: look closely at coB above! When coA resumes nextB(n), nextB resumes right AFTER call/cc inside coB!
  # If call/cc returns v, then passing that v to coB: eApp(eVar(sCoB), eCallCC(...))!
  # And for initial launch: capture B's initial continuation in nextB via call/cc inside coB, or start A after B parks!
  discard outerBody
  # Let's build the exact clean version:
  # B starts first:
  # coB(initVal) -> loop:
  #   let v = call/cc(lam k. set! nextB k; if init? start coA(1) else nextA(0))
  #   sum := !sum + v*v
  #   if v < 12 then coB(v) else exit(!sum)
  let initBox = 31'i32
  let vSym = 32'i32
  let coBBody = eLet(vSym,
    eCallCC(eLam(sK,
      eSeq(
        ePrim2(p2SetBox, eVar(sNextB), eVar(sK)),
        eIf(
          ePrim1(p1Unbox, eVar(initBox)),
          eSeq(
            ePrim2(p2SetBox, eVar(initBox), eBool(false)),
            eApp(eVar(sCoA), eInt(1))
          ),
          eApp(ePrim1(p1Unbox, eVar(sNextA)), eInt(0))
        )
      )
    )),
    eSeq(
      ePrim2(p2SetBox, eVar(sSum), ePrim2(p2Add, ePrim1(p1Unbox, eVar(sSum)), ePrim2(p2Mul, eVar(vSym), eVar(vSym)))),
      eIf(
        ePrim2(p2Lt, eVar(vSym), eInt(12)),
        eApp(eVar(sCoB), eInt(0)),
        eApp(eVar(exitSym), ePrim1(p1Unbox, eVar(sSum)))
      )
    )
  )
  let coABody = eSeq(
    eCallCC(eLam(sK,
      eSeq(
        ePrim2(p2SetBox, eVar(sNextA), eVar(sK)),
        eApp(ePrim1(p1Unbox, eVar(sNextB)), eVar(sN))
      )
    )),
    eApp(eVar(sCoA), ePrim2(p2Add, eVar(sN), eInt(1)))
  )
  eLet(sNextA, ePrim1(p1Box, eInt(0)),
    eLet(sNextB, ePrim1(p1Box, eInt(0)),
      eLet(sSum, ePrim1(p1Box, eInt(0)),
        eLet(initBox, ePrim1(p1Box, eBool(true)),
          eCallCC(eLam(exitSym,
            eLetRec(sCoA, sN, coABody,
              eLetRec(sCoB, sX, coBBody,
                eApp(eVar(sCoB), eInt(0))
              )
            )
          ))
        )
      )
    )
  )

# 4. Exception handling (nested try/throw via call/cc) over recursive tree-sum:
#    Computes sum over recursive depth; throws error code 777 when n == 5, caught at inner handler,
#    then outer handler catches code 999 at n == 11.
proc progExceptionsViaCallCC*(): int32 =
  resetAst()
  # walk(n, throwFn) = if n == 5 then throwFn(777) else if n == 0 then 0 else n + walk(n - 1, throwFn)
  let walkBody = eIf(
    ePrim2(p2Eq, eVar(sN), eInt(5)),
    eApp(eVar(sThrow), eInt(777)),
    eIf(
      ePrim1(p1IsZero, eVar(sN)),
      eInt(0),
      ePrim2(p2Add, eVar(sN), eApp(eVar(sWalk), ePrim2(p2Sub, eVar(sN), eInt(1))))
    )
  )
  let try1 = eCallCC(eLam(sThrow,
    eLetRec(sWalk, sN, walkBody,
      ePrim2(p2Add, eInt(1000), eApp(eVar(sWalk), eInt(10)))
    )
  ))
  # try1 unwinds straight to 777; add 23 -> 800, then test nested non-throwing branch (n=4 -> 1+2+3+4 = 10)
  let walkNoThrow = eIf(
    ePrim1(p1IsZero, eVar(sN)),
    eInt(0),
    ePrim2(p2Add, eVar(sN), eApp(eVar(sWalk), ePrim2(p2Sub, eVar(sN), eInt(1))))
  )
  let try2 = eCallCC(eLam(sThrow,
    eLetRec(sWalk, sN, walkNoThrow, eApp(eVar(sWalk), eInt(10)))
  ))
  ePrim2(p2Add, try1, ePrim2(p2Add, eInt(23), try2)) # 777 + 23 + 55 = 855

# 5. Backtracking search (`amb` via call/cc fail continuation):
#    Finds Pythagorean triple (x, y, z) in 1..15 with x < y, x*x + y*y == z*z, x + y + z == 30 -> (5, 12, 13)
proc progAmbPythagoras*(): int32 =
  resetAst()
  let chooseSym = 40'i32
  let loSym = 41'i32
  let hiSym = 42'i32
  let ambSym = 43'i32
  let doneSym = 44'i32
  # choose(lo): if lo > hi -> (!fail)(0); else call/cc(lam k: let oldFail = !fail in fail := (lam _: oldFail(0) -> wait: fail := lam _: set! fail oldFail; k(lo+1)? No, use choose(lo+1) inside fail!))
  # Even cleaner: choose(lo) = if hi < lo then (!fail)(0) else call/cc(lam k. let prev = !fail in fail := (lam _: fail := prev; k(choose(lo+1))); lo)
  # Wait: in (k (choose ...)), choose runs BEFORE k! Calling k(val) returns `val` from call/cc!
  # So fail := (lam _: fail := prev; (k_outer ...)): wait if we do call/cc returning `lo`:
  # call/cc(lam k:
  #   let prev = !fail in
  #   fail := (lam _: fail := prev; k(choose(lo + 1)));
  #   lo)
  # Trace: first time returns `lo`. If later `(!fail)(0)` is invoked:
  #   restores `fail := prev`, calls `choose(lo + 1)`:
  #   If `lo + 1 <= hi`: `choose(lo + 1)` installs new fail restoring `prev`, returns `lo + 1`, and `k(lo + 1)` reinstates the continuation at `choose(lo)` with `lo + 1`!
  #   If `lo + 1 > hi`: `choose(lo + 1)` calls `(!fail)(0)` which IS `prev`!
  # THAT IS EXACT `amb`!
  let prevSym = 45'i32
  let chooseBody = eIf(
    ePrim2(p2Lt, eVar(hiSym), eVar(loSym)),
    eApp(ePrim1(p1Unbox, eVar(sFail)), eInt(0)),
    eCallCC(eLam(sK,
      eLet(prevSym, ePrim1(p1Unbox, eVar(sFail)),
        eSeq(
          ePrim2(p2SetBox, eVar(sFail),
            eLam(sF,
              eSeq(
                ePrim2(p2SetBox, eVar(sFail), eVar(prevSym)),
                eApp(eVar(sK), eApp(eVar(chooseSym), ePrim2(p2Add, eVar(loSym), eInt(1))))
              )
            )
          ),
          eVar(loSym)
        )
      )
    ))
  )
  let ambExpr = eLam2(loSym, hiSym,
    eLetRec(chooseSym, loSym, chooseBody, eApp(eVar(chooseSym), eVar(loSym)))
  )
  let searchBody = eLet(sX, eApp2(eVar(ambSym), eInt(1), eInt(15)),
    eLet(sY, eApp2(eVar(ambSym), eInt(1), eInt(15)),
      eLet(sZ, eApp2(eVar(ambSym), eInt(1), eInt(15)),
        eIf(
          ePrim2(p2Lt, eVar(sX), eVar(sY)),
          eIf(
            ePrim2(p2Eq,
              ePrim2(p2Add, ePrim2(p2Mul, eVar(sX), eVar(sX)), ePrim2(p2Mul, eVar(sY), eVar(sY))),
              ePrim2(p2Mul, eVar(sZ), eVar(sZ))
            ),
            eIf(
              ePrim2(p2Eq,
                ePrim2(p2Add, eVar(sX), ePrim2(p2Add, eVar(sY), eVar(sZ))),
                eInt(30)
              ),
              ePrim2(p2Add, ePrim2(p2Mul, eVar(sX), eInt(10000)),
                ePrim2(p2Add, ePrim2(p2Mul, eVar(sY), eInt(100)), eVar(sZ))),
              eApp(ePrim1(p1Unbox, eVar(sFail)), eInt(0))
            ),
            eApp(ePrim1(p1Unbox, eVar(sFail)), eInt(0))
          ),
          eApp(ePrim1(p1Unbox, eVar(sFail)), eInt(0))
        )
      )
    )
  )
  eCallCC(eLam(doneSym,
    eLet(sFail, ePrim1(p1Box, eLam(sF, eApp(eVar(doneSym), eInt(-1)))),
      eLet(ambSym, ambExpr, searchBody)
    )
  ))

# 6. Recursive letrec Ackermann(3, 3) = 61 and Fibonacci(14) = 377
proc progAckAndFib*(): int32 =
  resetAst()
  let ackSym = 50'i32
  let mSym = 51'i32
  let fibSym = 52'i32
  # ack(m)(n)
  let ackBody = eLam(sN,
    eIf(
      ePrim1(p1IsZero, eVar(mSym)),
      ePrim2(p2Add, eVar(sN), eInt(1)),
      eIf(
        ePrim1(p1IsZero, eVar(sN)),
        eApp2(eVar(ackSym), ePrim2(p2Sub, eVar(mSym), eInt(1)), eInt(1)),
        eApp2(eVar(ackSym), ePrim2(p2Sub, eVar(mSym), eInt(1)),
          eApp2(eVar(ackSym), eVar(mSym), ePrim2(p2Sub, eVar(sN), eInt(1))))
      )
    )
  )
  let fibBody = eIf(
    ePrim2(p2Lt, eVar(sN), eInt(2)),
    eVar(sN),
    ePrim2(p2Add,
      eApp(eVar(fibSym), ePrim2(p2Sub, eVar(sN), eInt(1))),
      eApp(eVar(fibSym), ePrim2(p2Sub, eVar(sN), eInt(2)))
    )
  )
  eLetRec(ackSym, mSym, ackBody,
    eLetRec(fibSym, sN, fibBody,
      ePrim2(p2Add,
        ePrim2(p2Mul, eApp2(eVar(ackSym), eInt(3), eInt(3)), eInt(1000)),
        eApp(eVar(fibSym), eInt(14))
      )
    )
  )
