// Embedded R5RS Scheme Standard Library + 8 Substantive Real Scheme Workloads.

pub fn get_scheme_prelude() -> String {
  let s =
    #|;; Standard higher-order list & closure combinators
    #|(define (map f xs)
    #|  (let loop ((rest xs) (acc '()))
    #|    (if (null? rest)
    #|        (reverse acc)
    #|        (loop (cdr rest) (cons (f (car rest)) acc)))))
    #|
    #|(define (filter pred xs)
    #|  (let loop ((rest xs) (acc '()))
    #|    (cond ((null? rest) (reverse acc))
    #|          ((pred (car rest)) (loop (cdr rest) (cons (car rest) acc)))
    #|          (else (loop (cdr rest) acc)))))
    #|
    #|(define (fold-left f init xs)
    #|  (let loop ((rest xs) (acc init))
    #|    (if (null? rest)
    #|        acc
    #|        (loop (cdr rest) (f acc (car rest))))))
    #|
    #|(define (fold-right f init xs)
    #|  (if (null? xs)
    #|      init
    #|      (f (car xs) (fold-right f init (cdr xs)))))
    #|
    #|(define (iota n . start-opt)
    #|  (let ((start (if (null? start-opt) 0 (car start-opt))))
    #|    (let loop ((k (- n 1)) (acc '()))
    #|      (if (< k 0)
    #|          acc
    #|          (loop (- k 1) (cons (+ start k) acc))))))
    #|
    #|(define (compose f g) (lambda (x) (f (g x))))
    #|(define (curry2 f) (lambda (a) (lambda (b) (f a b))))
    #|
    #|(define (take xs n)
    #|  (let loop ((rest xs) (k n) (acc '()))
    #|    (if (or (<= k 0) (null? rest))
    #|        (reverse acc)
    #|        (loop (cdr rest) (- k 1) (cons (car rest) acc)))))
    #|
    #|(define (drop xs n)
    #|  (let loop ((rest xs) (k n))
    #|    (if (or (<= k 0) (null? rest))
    #|        rest
    #|        (loop (cdr rest) (- k 1)))))
  s
}

pub struct SchemeSuite {
  name : String
  code : String
  expected_int : Int? // Some(n) if program returns a specific fixnum to assert
}

pub fn get_scheme_suites() -> Array[SchemeSuite] {
  [
    // 1. Symbolic Differentiator & Algebraic Simplifier using Cons ASTs + Quasiquote
    {
      name: "symbolic_differentiator",
      code:
        #|(define (make-sum a b)
        #|  (cond ((equal? a 0) b)
        #|        ((equal? b 0) a)
        #|        ((and (number? a) (number? b)) (+ a b))
        #|        (else `(+ ,a ,b))))
        #|
        #|(define (make-prod a b)
        #|  (cond ((or (equal? a 0) (equal? b 0)) 0)
        #|        ((equal? a 1) b)
        #|        ((equal? b 1) a)
        #|        ((and (number? a) (number? b)) (* a b))
        #|        (else `(* ,a ,b))))
        #|
        #|(define (deriv exp var)
        #|  (cond ((number? exp) 0)
        #|        ((symbol? exp) (if (eq? exp var) 1 0))
        #|        ((eq? (car exp) '+)
        #|         (make-sum (deriv (cadr exp) var) (deriv (caddr exp) var)))
        #|        ((eq? (car exp) '*)
        #|         (make-sum (make-prod (cadr exp) (deriv (caddr exp) var))
        #|                   (make-prod (deriv (cadr exp) var) (caddr exp))))
        #|        ((eq? (car exp) 'pow)
        #|         (let ((base (cadr exp)) (e (caddr exp)))
        #|           (make-prod (make-prod e (if (= e 2) base `(pow ,base ,(- e 1))))
        #|                      (deriv base var))))
        #|        (else (raise (list 'unknown-op (car exp))))))
        #|
        #|(define (eval-poly exp env)
        #|  (cond ((number? exp) exp)
        #|        ((symbol? exp)
        #|         (let ((cell (assoc exp env)))
        #|           (if cell (cdr cell) 0)))
        #|        ((eq? (car exp) '+) (+ (eval-poly (cadr exp) env) (eval-poly (caddr exp) env)))
        #|        ((eq? (car exp) '*) (* (eval-poly (cadr exp) env) (eval-poly (caddr exp) env)))
        #|        ((eq? (car exp) 'pow)
        #|         (let loop ((b (eval-poly (cadr exp) env)) (e (eval-poly (caddr exp) env)) (acc 1))
        #|           (if (<= e 0) acc (loop b (- e 1) (* acc b)))))
        #|        (else 0)))
        #|
        #|;; p(x) = (x^3 + 2x^2 + 5x + 7) * (3x + 4) = 3x^4 + 10x^3 + 23x^2 + 41x + 28
        #|;; p'(x) = 12x^3 + 30x^2 + 46x + 41 -> at x=3: 324 + 270 + 138 + 41 = 773
        #|;; p''(x) = 36x^2 + 60x + 46        -> at x=3: 324 + 180 + 46 = 550
        #|(let* ((poly '(* (+ (pow x 3) (+ (* 2 (pow x 2)) (+ (* 5 x) 7))) (+ (* 3 x) 4)))
        #|       (dp1 (deriv poly 'x))
        #|       (dp2 (deriv dp1 'x))
        #|       (v1 (eval-poly dp1 '((x . 3))))
        #|       (v2 (eval-poly dp2 '((x . 3)))))
        #|  (+ (* v1 1000) v2))
      ,
      expected_int: Some(773550),
    },
    // 2. N-Queens Backtracking Solver (N=8 -> 92 solutions)
    {
      name: "n_queens_8",
      code:
        #|(define (safe? q row placed)
        #|  (let loop ((rest placed) (dist 1))
        #|    (if (null? rest)
        #|        #t
        #|        (let ((prev (car rest)))
        #|          (if (or (= prev q)
        #|                  (= (abs (- prev q)) dist))
        #|              #f
        #|              (loop (cdr rest) (+ dist 1)))))))
        #|
        #|(define (queens n)
        #|  (let solve ((row 0) (placed '()))
        #|    (if (= row n)
        #|        (list placed)
        #|        (let try-col ((col 0) (acc '()))
        #|          (if (= col n)
        #|              acc
        #|              (if (safe? col row placed)
        #|                  (try-col (+ col 1) (append (solve (+ row 1) (cons col placed)) acc))
        #|                  (try-col (+ col 1) acc)))))))
        #|
        #|(let ((sols (queens 8)))
        #|  (+ (* (length sols) 100) (length (queens 6))))
      ,
      expected_int: Some(9204),
    },
    // 3. Merge Sort + Quick Sort over Procedurally Synthesized Cons Lists
    {
      name: "cons_merge_quick_sort",
      code:
        #|(define (merge xs ys)
        #|  (cond ((null? xs) ys)
        #|        ((null? ys) xs)
        #|        ((<= (car xs) (car ys)) (cons (car xs) (merge (cdr xs) ys)))
        #|        (else (cons (car ys) (merge xs (cdr ys))))))
        #|
        #|(define (mergesort xs)
        #|  (let ((n (length xs)))
        #|    (if (<= n 1)
        #|        xs
        #|        (let ((mid (quotient n 2)))
        #|          (merge (mergesort (take xs mid))
        #|                 (mergesort (drop xs mid)))))))
        #|
        #|(define (quicksort xs)
        #|  (if (or (null? xs) (null? (cdr xs)))
        #|      xs
        #|      (let ((piv (car xs))
        #|            (rest (cdr xs)))
        #|        (append (quicksort (filter (lambda (x) (< x piv)) rest))
        #|                (cons piv (quicksort (filter (lambda (x) (>= x piv)) rest)))))))
        #|
        #|(define (gen-lcg n seed)
        #|  (let loop ((k n) (s seed) (acc '()))
        #|    (if (<= k 0)
        #|        acc
        #|        (let ((ns (modulo (+ (* s 1103515245) 12345) 65536)))
        #|          (loop (- k 1) ns (cons (modulo ns 997) acc))))))
        #|
        #|(let* ((data (gen-lcg 160 42))
        #|       (s1 (mergesort data))
        #|       (s2 (quicksort data))
        #|       (same (if (equal? s1 s2) 1 0)))
        #|  (+ (* same 1000000)
        #|     (fold-left (lambda (acc x) (modulo (+ (* acc 31) x) 999983)) 7 s1)))
      ,
      expected_int: None,
    },
    // 4. Deep Tail-Call Optimization (TCO), Mutual Tail Recursion & CPS Closures
    {
      name: "tco_mutual_cps",
      code:
        #|;; Mutual tail recursion (4000 tail hops — verifies O(1) Wasm stack via TCO!)
        #|(define (tco-even-odd n)
        #|  (letrec ((my-even? (lambda (k) (if (= k 0) #t (my-odd? (- k 1)))))
        #|           (my-odd?  (lambda (k) (if (= k 0) #f (my-even? (- k 1))))))
        #|    (if (my-even? n) 1 0)))
        #|
        #|;; Continuation-Passing Style (CPS) Fibonacci & Sum of Squares
        #|(define (fib-cps n k)
        #|  (if (< n 2)
        #|      (k n)
        #|      (fib-cps (- n 1)
        #|               (lambda (a)
        #|                 (fib-cps (- n 2)
        #|                          (lambda (b) (k (+ a b))))))))
        #|
        #|;; Tail-recursive Collatz step counter over 1..120
        #|(define (collatz-len n)
        #|  (let loop ((x n) (steps 0))
        #|    (cond ((<= x 1) steps)
        #|          ((even? x) (loop (quotient x 2) (+ steps 1)))
        #|          (else (loop (+ (* 3 x) 1) (+ steps 1))))))
        #|
        #|(let ((m (tco-even-odd 3000))
        #|      (f15 (fib-cps 15 (lambda (v) v)))
        #|      (csum (fold-left + 0 (map collatz-len (iota 120 1)))))
        #|  (+ (* m 100000) (* f15 100) csum))
      ,
      expected_int: Some(165073),
    },
    // 5. Stateful Lexical Closures, Mutable Env Cells (`set!`), & Lazy Sieve Streams
    {
      name: "closures_streams_sieve",
      code:
        #|;; Memoized delay/force thunks capturing mutable lexical state via set!
        #|(define (make-memo thunk)
        #|  (let ((done #f) (val #f))
        #|    (lambda ()
        #|      (if done
        #|          val
        #|          (begin
        #|            (set! val (thunk))
        #|            (set! done #t)
        #|            val)))))
        #|
        #|(define (stream-cons head tail-thunk)
        #|  (cons head (make-memo tail-thunk)))
        #|(define (stream-car s) (car s))
        #|(define (stream-cdr s) ((cdr s)))
        #|
        #|(define (stream-from n)
        #|  (stream-cons n (lambda () (stream-from (+ n 1)))))
        #|
        #|(define (stream-filter pred s)
        #|  (let loop ((cur s))
        #|    (if (pred (stream-car cur))
        #|        (stream-cons (stream-car cur)
        #|                     (lambda () (stream-filter pred (stream-cdr cur))))
        #|        (loop (stream-cdr cur)))))
        #|
        #|(define (sieve s)
        #|  (let ((p (stream-car s)))
        #|    (stream-cons p
        #|                 (lambda ()
        #|                   (sieve (stream-filter (lambda (x) (not (= (remainder x p) 0)))
        #|                                         (stream-cdr s)))))))
        #|
        #|(define (stream-take s n)
        #|  (let loop ((cur s) (k n) (acc '()))
        #|    (if (<= k 0)
        #|        (reverse acc)
        #|        (loop (stream-cdr cur) (- k 1) (cons (stream-car cur) acc)))))
        #|
        #|;; Stateful counter closure object with message dispatch
        #|(define (make-ledger init)
        #|  (let ((bal init) (ops 0))
        #|    (lambda (msg . args)
        #|      (cond ((eq? msg 'add) (set! bal (+ bal (car args))) (set! ops (+ ops 1)) bal)
        #|            ((eq? msg 'bal) bal)
        #|            ((eq? msg 'ops) ops)
        #|            (else 0)))))
        #|
        #|(let* ((primes (stream-take (sieve (stream-from 2)) 35))
        #|       (ledger (make-ledger 0)))
        #|  (let loop ((ps primes))
        #|    (if (not (null? ps))
        #|        (begin (ledger 'add (car ps)) (loop (cdr ps)))))
        #|  (+ (* (ledger 'ops) 10000) (ledger 'bal)))
      ,
      expected_int: Some(352276),
    },
    // 6. Binary Search Tree Insert, Lookup & In-Order Fold using Nested Cons Lists
    {
      name: "cons_bst_tree",
      code:
        #|(define (make-node k v l r) (list k v l r))
        #|(define (node-key t) (car t))
        #|(define (node-val t) (cadr t))
        #|(define (node-left t) (caddr t))
        #|(define (node-right t) (cadddr t))
        #|
        #|(define (bst-insert t k v)
        #|  (cond ((null? t) (make-node k v '() '()))
        #|        ((< k (node-key t))
        #|         (make-node (node-key t) (node-val t) (bst-insert (node-left t) k v) (node-right t)))
        #|        ((> k (node-key t))
        #|         (make-node (node-key t) (node-val t) (node-left t) (bst-insert (node-right t) k v)))
        #|        (else (make-node k (+ (node-val t) v) (node-left t) (node-right t)))))
        #|
        #|(define (bst-lookup t k)
        #|  (cond ((null? t) -1)
        #|        ((= k (node-key t)) (node-val t))
        #|        ((< k (node-key t)) (bst-lookup (node-left t) k))
        #|        (else (bst-lookup (node-right t) k))))
        #|
        #|(define (bst-inorder t acc)
        #|  (if (null? t)
        #|      acc
        #|      (bst-inorder (node-left t)
        #|                   (cons (cons (node-key t) (node-val t))
        #|                         (bst-inorder (node-right t) acc)))))
        #|
        #|(let loop ((i 0) (s 17) (tree '()))
        #|  (if (= i 180)
        #|      (let* ((ordered (bst-inorder tree '()))
        #|             (hits (fold-left (lambda (a k) (+ a (max 0 (bst-lookup tree k)))) 0 (iota 64))))
        #|        (+ (* (length ordered) 1000)
        #|           (modulo (+ hits (fold-left (lambda (a p) (+ a (* (car p) (cdr p)))) 0 ordered)) 997)))
        #|      (let* ((ns (modulo (+ (* s 73) 29) 127))
        #|             (val (+ 1 (modulo i 13))))
        #|        (loop (+ i 1) ns (bst-insert tree ns val)))))
      ,
      expected_int: None,
    },
    // 7. Scheme `guard` / `raise` Exception Handling & Cross-Closure Recovery Suite
    {
      name: "guard_raise_exceptions",
      code:
        #|(define (safe-div a b)
        #|  (guard (exn
        #|          ((and (pair? exn) (eq? (car exn) 'div-by-zero)) -999)
        #|          (else -1))
        #|    (/ a b)))
        #|
        #|(define (checked-eval x)
        #|  (cond ((< x 0) (raise (list 'neg-input x)))
        #|        ((= x 0) (/ 100 0))
        #|        ((> x 50) (raise (list 'overflow (- x 50))))
        #|        (else (* x x))))
        #|
        #|(define (run-with-nested-guards xs)
        #|  (fold-left
        #|    (lambda (acc x)
        #|      (+ acc
        #|         (guard (outer
        #|                 ((and (pair? outer) (eq? (car outer) 'overflow)) (+ 5000 (cadr outer)))
        #|                 (else 7777))
        #|           (guard (inner
        #|                   ((and (pair? inner) (eq? (car inner) 'neg-input)) (- 100 (cadr inner)))
        #|                   ((and (pair? inner) (eq? (car inner) 'div-by-zero)) 4242))
        #|             ;; Note: 'overflow is NOT caught by inner -> re-raises to outer!
        #|             (checked-eval x)))))
        #|    0
        #|    xs))
        #|
        #|(let ((r1 (safe-div 42 0))
        #|      (r2 (safe-div 42 6))
        #|      (r3 (run-with-nested-guards '(-5 0 4 10 62 -12 0 75 7))))
        #|  (+ r1 r2 r3))
      ,
      expected_int: Some(17911),
    },
    // 8. User-Defined Macros (`define-macro`) + Quasiquote/Unquote-Splicing Suite
    {
      name: "macros_quasiquote_splice",
      code:
        #|(define-macro (when test . body)
        #|  `(if ,test (begin ,@body) #f))
        #|
        #|(define-macro (unless test . body)
        #|  `(if (not ,test) (begin ,@body) #f))
        #|
        #|(define-macro (pipe val . fns)
        #|  (if (null? fns)
        #|      val
        #|      `(pipe (,(car fns) ,val) ,@(cdr fns))))
        #|
        #|(define (inc x) (+ x 1))
        #|(define (dbl x) (* x 2))
        #|(define (sq x) (* x x))
        #|
        #|(let ((vec (make-vector 8 0))
        #|      (total 0))
        #|  (let loop ((i 0))
        #|    (when (< i 8)
        #|      (let ((v (pipe i inc dbl inc)))
        #|        (vector-set! vec i v)
        #|        (unless (= (remainder i 3) 0)
        #|          (set! total (+ total (sq v)))))
        #|      (loop (+ i 1))))
        #|  (let ((vlist (vector->list vec)))
        #|    (+ total (apply + vlist))))
      ,
      expected_int: None,
    },
  ]
}
