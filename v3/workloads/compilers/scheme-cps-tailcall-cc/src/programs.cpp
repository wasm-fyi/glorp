#include "programs.hpp"

namespace scm {

const SchemeCase SCHEME_SUITE[] = {
    {
        "callcc_early_exit_product",
        R"SCM(
; First-class call/cc short-circuit product & nested continuation recovery
(define (list-product xs)
  (call/cc
    (lambda (exit)
      (letrec ((go (lambda (ls)
                     (cond ((null? ls) 1)
                           ((zero? (car ls)) (exit 0))
                           (else (* (car ls) (go (cdr ls))))))))
        (go xs)))))

(define (safe-search xs target)
  (call/cc
    (lambda (found)
      (let loop ((ls xs) (idx 0))
        (cond ((null? ls) -1)
              ((= (car ls) target) (found (+ (* idx 100) target)))
              (else (loop (cdr ls) (+ idx 1))))))))

(define p1 (list-product (list 2 3 5 7 11)))
(define p2 (list-product (list 9 8 7 0 99 101)))
(define s1 (safe-search (list 14 27 33 42 58 61) 42))
(define s2 (safe-search (list 14 27 33 42 58 61) 99))
(+ p1 (* p2 17) (* s1 3) s2)
)SCM",
    },
    {
        "cps_tail_fib_gcd_collatz",
        R"SCM(
; Deep tail-recursive named-let loops compiled via CPS to guaranteed tail calls
(define (fib-tail n)
  (let loop ((i n) (a 0) (b 1))
    (if (zero? i) a (loop (- i 1) b (+ a b)))))

(define (gcd a b)
  (if (zero? b) a (gcd b (modulo a b))))

(define (collatz-steps n)
  (let loop ((x n) (steps 0))
    (cond ((<= x 1) steps)
          ((zero? (modulo x 2)) (loop (/ x 2) (+ steps 1)))
          (else (loop (+ (* 3 x) 1) (+ steps 1))))))

(define (sum-collatz k)
  (let loop ((i 1) (acc 0))
    (if (> i k) acc (loop (+ i 1) (+ acc (collatz-steps i))))))

(+ (fib-tail 28) (* (gcd 1071 462) 13) (sum-collatz 35))
)SCM",
    },
    {
        "mutual_rec_hofstadter",
        R"SCM(
; Mutually recursive letrec functions exercising WasmGC mutable box cells & CPS closures
(letrec ((even? (lambda (n) (if (zero? n) #t (odd? (- n 1)))))
         (odd?  (lambda (n) (if (zero? n) #f (even? (- n 1)))))
         (hof-f (lambda (n) (if (zero? n) 1 (- n (hof-m (hof-f (- n 1)))))))
         (hof-m (lambda (n) (if (zero? n) 0 (- n (hof-f (hof-m (- n 1))))))))
  (let loop ((i 0) (acc 0))
    (if (> i 14)
        acc
        (let ((w (if (even? i) 3 5)))
          (loop (+ i 1) (+ acc (* w (+ (hof-f i) (hof-m i)))))))))
)SCM",
    },
    {
        "higher_order_list_pipeline",
        R"SCM(
; R5RS higher-order list transformations with cons/car/cdr GC pair structs
(define (iota n)
  (let loop ((i n) (acc '()))
    (if (zero? i) acc (loop (- i 1) (cons i acc)))))

(define (map f xs)
  (if (null? xs) '() (cons (f (car xs)) (map f (cdr xs)))))

(define (filter p xs)
  (cond ((null? xs) '())
        ((p (car xs)) (cons (car xs) (filter p (cdr xs))))
        (else (filter p (cdr xs)))))

(define (foldl f acc xs)
  (if (null? xs) acc (foldl f (f acc (car xs)) (cdr xs))))

(define (reverse xs)
  (foldl (lambda (acc x) (cons x acc)) '() xs))

(define (make-scale a b)
  (lambda (x) (+ (* a x) b)))

(let* ((ns (iota 24))
       (mapped (map (make-scale 4 3) ns))
       (kept (filter (lambda (v) (or (= (modulo v 3) 1) (= (modulo v 5) 0))) mapped))
       (revd (reverse kept)))
  (foldl (lambda (acc v) (+ (* acc 5) v)) 11 revd))
)SCM",
    },
    {
        "callcc_backtracking_subset",
        R"SCM(
; Continuation-based backtracking search for subset-sum with call/cc escape
(define (subset-sum xs target)
  (call/cc
    (lambda (found)
      (letrec ((dfs (lambda (ls rem chosen)
                      (cond ((zero? rem) (found chosen))
                            ((or (null? ls) (< rem 0)) #f)
                            (else
                              (begin
                                (dfs (cdr ls) (- rem (car ls)) (+ (* chosen 31) (car ls)))
                                (dfs (cdr ls) rem chosen)))))))
        (dfs xs target 1)
        -1))))

(define nums (list 17 23 11 29 7 13 19 5))
(+ (subset-sum nums 47) (* (subset-sum nums 61) 7) (subset-sum nums 999))
)SCM",
    },
    {
        "mergesort_scheme_lists",
        R"SCM(
; Functional merge sort on R5RS cons lists
(define (split-odd xs)
  (cond ((null? xs) '())
        ((null? (cdr xs)) (list (car xs)))
        (else (cons (car xs) (split-odd (cddr xs))))))

(define (split-even xs)
  (cond ((null? xs) '())
        ((null? (cdr xs)) '())
        (else (cons (cadr xs) (split-even (cddr xs))))))

(define (merge xs ys)
  (cond ((null? xs) ys)
        ((null? ys) xs)
        ((<= (car xs) (car ys)) (cons (car xs) (merge (cdr xs) ys)))
        (else (cons (car ys) (merge xs (cdr ys))))))

(define (msort xs)
  (cond ((null? xs) '())
        ((null? (cdr xs)) xs)
        (else (merge (msort (split-odd xs)) (msort (split-even xs))))))

(define (gen-seq n seed)
  (let loop ((k n) (s seed) (acc '()))
    (if (zero? k)
        acc
        (let ((ns (modulo (+ (* s 37) 19) 97)))
          (loop (- k 1) ns (cons ns acc))))))

(define (weighted-sum xs)
  (let loop ((ls xs) (idx 1) (acc 0))
    (if (null? ls) acc (loop (cdr ls) (+ idx 1) (+ acc (* idx (car ls)))))))

(weighted-sum (msort (gen-seq 22 13)))
)SCM",
    },
    {
        "church_numerals_closures",
        R"SCM(
; Curried Church numerals & higher-order closure composition
(define zero (lambda (f) (lambda (x) x)))
(define (succ n) (lambda (f) (lambda (x) (f ((n f) x)))))
(define (c-add m n) (lambda (f) (lambda (x) ((m f) ((n f) x)))))
(define (c-mul m n) (lambda (f) (m (n f))))
(define (to-int n) ((n (lambda (x) (+ x 1))) 0))

(define c1 (succ zero))
(define c2 (succ c1))
(define c3 (succ c2))
(define c5 (c-add c2 c3))
(define c15 (c-mul c3 c5))
(define c20 (c-add c15 c5))
(define c100 (c-mul c5 c20))
(+ (to-int c100) (* (to-int (c-add c15 c3)) 11))
)SCM",
    },
    {
        "meta_expr_interpreter",
        R"SCM(
; Tagged AST interpreter written inside R5RS Scheme (tags: 0=lit, 1=add, 2=sub, 3=mul, 4=var)
(define (lit n) (cons 0 n))
(define (e-add a b) (cons 1 (cons a b)))
(define (e-sub a b) (cons 2 (cons a b)))
(define (e-mul a b) (cons 3 (cons a b)))
(define (e-var id) (cons 4 id))

(define (eval-ast env e)
  (let ((tag (car e)) (payload (cdr e)))
    (cond ((= tag 0) payload)
          ((= tag 1) (+ (eval-ast env (car payload)) (eval-ast env (cdr payload))))
          ((= tag 2) (- (eval-ast env (car payload)) (eval-ast env (cdr payload))))
          ((= tag 3) (* (eval-ast env (car payload)) (eval-ast env (cdr payload))))
          ((= tag 4) (env payload))
          (else 0))))

(define tree
  (e-add
    (e-mul (e-add (e-var 1) (lit 5)) (e-sub (e-var 2) (lit 3)))
    (e-mul (e-var 3) (e-add (e-var 1) (e-var 2)))))

(let loop ((k 1) (acc 0))
  (if (> k 12)
      acc
      (let ((env (lambda (id) (+ (* id k) 7))))
        (loop (+ k 1) (+ acc (eval-ast env tree))))))
)SCM",
    },
};

const uint32_t SCHEME_SUITE_LEN = sizeof(SCHEME_SUITE) / sizeof(SCHEME_SUITE[0]);

} // namespace scm
