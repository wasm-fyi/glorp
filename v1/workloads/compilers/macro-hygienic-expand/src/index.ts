import {
  hashAst,
  nodeA,
  nodeB,
  nodeKind,
  NODE_PAIR,
  parseProgramForms,
  resetAst,
} from "./ast";
import {
  evalExpanded,
  expandForm,
  getExpansionCounter,
  resetExpander,
} from "./expander";
import { getBindingCount, resetScopes } from "./scopes";

const SCHEME_SUITE: string = `
(define-syntax my-or
  (syntax-rules ()
    ((my-or) 0)
    ((my-or e) e)
    ((my-or e1 e2 ...)
     (let ((tmp e1))
       (if tmp tmp (my-or e2 ...))))))

(define-syntax my-and
  (syntax-rules ()
    ((my-and) 1)
    ((my-and e) e)
    ((my-and e1 e2 ...)
     (if e1 (my-and e2 ...) 0))))

(define-syntax my-let*
  (syntax-rules ()
    ((my-let* () body ...)
     (begin body ...))
    ((my-let* ((v1 e1) (v2 e2) ...) body ...)
     (let ((v1 e1))
       (my-let* ((v2 e2) ...) body ...)))))

(define-syntax my-cond
  (syntax-rules (else)
    ((my-cond (else res ...))
     (begin res ...))
    ((my-cond (test res ...) rest ...)
     (if test (begin res ...) (my-cond rest ...)))))

(define-syntax bind-tmp-hygienic
  (syntax-rules ()
    ((bind-tmp-hygienic val body)
     (let ((tmp val))
       (+ tmp body)))))

(define-syntax pipe
  (syntax-rules ()
    ((pipe x) x)
    ((pipe x (fn args ...) rest ...)
     (pipe (fn x args ...) rest ...))))

(define-syntax sum-all
  (syntax-rules ()
    ((sum-all item ...)
     (+ item ...))))

;; Test 1: Hygiene check — macro-introduced 'tmp' must NOT capture caller's 'tmp'
(let ((tmp 42))
  (bind-tmp-hygienic 100 (+ tmp 8)))

;; Test 2: my-or evaluates e1 once and does NOT capture caller's 'tmp'
(let ((tmp 77))
  (my-or 0 0 tmp 999))

;; Test 3: Recursive my-let* + cond + else literal + variadic ellipsis sum-all
(my-let* ((a 5)
          (b (+ a 7))
          (c (* a b)))
  (my-cond
    ((< c 50) 1)
    ((= c 60) (sum-all a b c 10))
    (else 0)))

;; Test 4: Threading macro + lambda closures + nested let
(pipe 10
  (+ 5)
  (* 3)
  ((lambda (x y) (- x y)) 7))

;; Test 5: Shadowing core 'let' or '+' inside hygienic macro vs caller
(let ((a 11) (b 22))
  (my-and (= (+ a a) b)
          (my-or 0 (sum-all a b 33))))
`;

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

const RESULTS_MEM: usize = memory.data(32);

export function benchmark(): u64 {
  let acc: u64 = 14695981039346656037;

  for (let round: i32 = 0; round < 6; round++) {
    resetScopes();
    resetAst();
    resetExpander();

    let forms = parseProgramForms(SCHEME_SUITE);
    let idx: i32 = 0;

    while (nodeKind(forms) == NODE_PAIR) {
      const form = nodeA(forms);
      const expanded = expandForm(form, 0);
      if (expanded != 0) {
        acc = hashAst(expanded, acc);
        const val = evalExpanded(expanded, -1, 256);
        if (idx < 8) {
          store<i32>(RESULTS_MEM + <usize>(idx * 4), val);
          idx++;
        }
        acc = mix64(acc, <u64><u32>val);
      }
      forms = nodeB(forms);
    }

    // Verify exact semantic hygiene & macro expansion results:
    // Test 1: 100 + (42 + 8) = 150 (would be 208 if tmp were captured!)
    if (load<i32>(RESULTS_MEM + 0) != 150) return 0xdead0001;
    // Test 2: my-or returns 77 (would be 0 if tmp were captured!)
    if (load<i32>(RESULTS_MEM + 4) != 77) return 0xdead0002;
    // Test 3: a=5, b=12, c=60 => sum-all(5, 12, 60, 10) = 87
    if (load<i32>(RESULTS_MEM + 8) != 87) return 0xdead0003;
    // Test 4: ((10 + 5) * 3) - 7 = 38
    if (load<i32>(RESULTS_MEM + 12) != 38) return 0xdead0004;
    // Test 5: sum-all(11, 22, 33) = 66
    if (load<i32>(RESULTS_MEM + 16) != 66) return 0xdead0005;

    acc = mix64(acc, <u64>getExpansionCounter());
    acc = mix64(acc, <u64>getBindingCount());
  }

  return acc;
}
