{.push checks: off.}

import intern
import ast
import reader
import corpus

const
  ProgramBufCap = 16384
  MaxTopForms = 128

var
  progBuf: array[ProgramBufCap, char]
  topForms: array[MaxTopForms, int32]

proc cstrLen(s: cstring): int32 {.inline.} =
  var n: int32 = 0
  while s[n] != '\0':
    n += 1
  n

proc parseLit(s: cstring, outNode: var int32): bool =
  parseSingle(s, cstrLen(s), outNode)

proc verifyGoldenTests(checksum: var uint64): bool =
  # 1. Dotted pair vs proper list equivalence: (a . (b . (c . ()))) == (a b c)
  var n1: int32 = -1
  var n2: int32 = -1
  if not parseLit("(a . (b . (c . ())))", n1): return false
  if not parseLit("(a b c)", n2): return false
  if not sexprEqual(n1, n2): return false
  if listLen(n1) != 3: return false

  # Improper list check
  var imp: int32 = -1
  if not parseLit("(alpha beta . gamma)", imp): return false
  if listLen(imp) != -1: return false

  # 2. Quote, quasiquote, unquote, unquote-splicing expansion equivalence
  var q1, q2, qq1, qq2: int32 = -1
  if not parseLit("'(x y)", q1): return false
  if not parseLit("(quote (x y))", q2): return false
  if not sexprEqual(q1, q2): return false

  if not parseLit("`(a ,b ,@c #(1 ,d))", qq1): return false
  if not parseLit("(quasiquote (a (unquote b) (unquote-splicing c) #(1 (unquote d))))", qq2): return false
  if not sexprEqual(qq1, qq2): return false

  # Expand quasiquote AST and verify cons/append/quote structure
  let expanded = expandQuasiquote(nodes[nodes[qq1].b].a, 1)
  if expanded < 0: return false
  checksum = checksum xor hashSexpr(expanded)

  # 3. Symbol interning identity (same symbol id across separate occurrences)
  var s1, s2: int32 = -1
  if not parseLit("(my-interned-sym . my-interned-sym)", s1): return false
  if not parseLit("my-interned-sym", s2): return false
  if nodes[nodes[s1].a].a != nodes[nodes[s1].b].a: return false
  if nodes[nodes[s1].a].a != nodes[s2].a: return false

  # 4. Nested block comments, strings with escapes, radix literals, chars, vectors
  var rich: int32 = -1
  let richSrc: cstring = "#| outer #| inner |# outer |# #( #t #f #x1f #b1010 #\\space \"hi\\n\\x41\" (1 . 2) )"
  if not parseLit(richSrc, rich): return false
  if nodes[rich].kind != nkVector or nodes[rich].b != 7: return false
  checksum = checksum xor hashSexpr(rich)

  # 5. Malformed S-expression rejections
  var bad: int32 = -1
  if parseLit("(a . b c)", bad): return false
  if parseLit("(a . )", bad): return false
  if parseLit("((a b)", bad): return false
  if parseLit("'(a b", bad): return false
  if parseLit(".(a)", bad): return false
  if parseLit("#| unclosed", bad): return false
  if parseLit("\"unclosed", bad): return false

  true

const StaticLispSuite: cstring = """
;; Classic metacircular eval & macro definitions
(define (eval exp env)
  (cond ((self-evaluating? exp) exp)
        ((variable? exp) (lookup-variable-value exp env))
        ((quoted? exp) (text-of-quotation exp))
        ((assignment? exp) (eval-assignment exp env))
        ((definition? exp) (eval-definition exp env))
        ((if? exp) (eval-if exp env))
        ((lambda? exp) (make-procedure (lambda-parameters exp) (lambda-body exp) env))
        ((begin? exp) (eval-sequence (begin-actions exp) env))
        ((application? exp) (apply-proc (eval (operator exp) env) (list-of-values (operands exp) env)))
        (else (error "Unknown expression type" exp))))

(defmacro when (test . body)
  `(if ,test (begin ,@body) #f))

(defmacro let* (bindings . body)
  (if (null? bindings)
      `(begin ,@body)
      `(let (,(car bindings)) (let* ,(cdr bindings) ,@body))))

(define dispatch-table
  #((+ . 2) (- . 2) (* . 2) (/ . 2)
    (car . 1) (cdr . 1) (cons . 2)
    (#\newline #\tab #\space "escapes\"\\")))
"""

proc benchmark*(): uint64 {.exportc.} =
  initInternTable()
  resetAst()

  var checksum = 14695981039346656037'u64
  if not verifyGoldenTests(checksum):
    return 0xDEAD0001'u64

  # Parse static metacircular & macro suite
  var formCnt: int32 = 0
  if not parseAll(StaticLispSuite, cstrLen(StaticLispSuite), cast[ptr UncheckedArray[int32]](addr topForms[0]), MaxTopForms, formCnt):
    return 0xDEAD0002'u64
  if formCnt != 4:
    return 0xDEAD0003'u64
  for i in 0 ..< formCnt:
    checksum = (checksum xor hashSexpr(topForms[i])) * 1099511628211'u64

  # Synthesize & parse 8 procedural Lisp/Scheme corpora
  for round in 0'u64 ..< 8'u64:
    let plen = synthesizeLispProgram(cast[ptr UncheckedArray[char]](addr progBuf[0]), ProgramBufCap, 0x2468ace013579bdf'u64 + round * 0x9e3779b97f4a7c15'u64)
    if plen <= 0:
      return 0xDEAD0004'u64
    var cnt: int32 = 0
    if not parseAll(cast[cstring](addr progBuf[0]), plen, cast[ptr UncheckedArray[int32]](addr topForms[0]), MaxTopForms, cnt):
      return 0xDEAD0005'u64
    checksum = (checksum xor uint64(cnt)) * 1099511628211'u64
    for i in 0 ..< cnt:
      let f = topForms[i]
      checksum = (checksum xor hashSexpr(f)) * 1099511628211'u64
      # Also exercise quasiquote expansion on forms containing quasiquotes
      if nodes[f].kind == nkCons and nodes[f].b > 0 and nodes[nodes[f].b].kind == nkCons:
        let third = nodes[nodes[f].b].b
        if third > 0 and nodes[third].kind == nkCons:
          let body = nodes[third].a
          if nodes[body].kind == nkCons and nodes[nodes[body].a].kind == nkSymbol and nodes[nodes[body].a].a == symQuasiquote:
            let exp = expandQuasiquote(nodes[nodes[body].b].a, 1)
            if exp < 0:
              return 0xDEAD0006'u64
            checksum = (checksum xor hashSexpr(exp)) * 1099511628211'u64

  checksum = (checksum xor uint64(symCount)) * 1099511628211'u64
  checksum = (checksum xor uint64(nodeCount)) * 1099511628211'u64
  checksum
