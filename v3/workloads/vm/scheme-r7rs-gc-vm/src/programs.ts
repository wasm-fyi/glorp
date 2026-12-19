// Five Real-World R7RS Scheme Benchmark Programs parsed, compiled to bytecode,
// and executed end-to-end on the R7RS Scheme GC VM.

// 1. Proper Tail Recursion, Mutual letrec Tail Calls & CPS Fibonacci/Factorial
export const PROG_TAIL_CPS: string = `
(define (collatz-steps n acc)
  (if (<= n 1)
      acc
      (if (= (modulo n 2) 0)
          (collatz-steps (/ n 2) (+ acc 1))
          (collatz-steps (+ (* 3 n) 1) (+ acc 1)))))

(define (sum-collatz n acc)
  (if (= n 0)
      acc
      (sum-collatz (- n 1) (+ acc (collatz-steps n 0)))))

(define (check-parity n)
  (letrec ((my-even? (lambda (k) (if (= k 0) #t (my-odd? (- k 1)))))
           (my-odd?  (lambda (k) (if (= k 0) #f (my-even? (- k 1))))))
    (if (my-even? n) 1 0)))

(define (fib-cps n k)
  (if (< n 2)
      (k n)
      (fib-cps (- n 1)
        (lambda (a)
          (fib-cps (- n 2)
            (lambda (b) (k (+ a b))))))))

(define (fact-cps n k)
  (if (<= n 1)
      (k 1)
      (fact-cps (- n 1) (lambda (r) (k (* n r))))))

(define r1 (sum-collatz 120 0))
(define r2 (+ (check-parity 1500) (* 10 (check-parity 1501))))
(define r3 (fib-cps 14 (lambda (x) x)))
(define r4 (fact-cps 10 (lambda (x) x)))
(+ (* r1 31) (* r2 97) (* r3 131) r4)
`;

// 2. Symbolic Algebraic Differentiator, Simplifier & Evaluator (SICP Classic)
export const PROG_SYMBOLIC_DERIV: string = `
(define (cadr x) (car (cdr x)))
(define (caddr x) (car (cdr (cdr x))))

(define (make-sum a b)
  (cond ((and (number? a) (= a 0)) b)
        ((and (number? b) (= b 0)) a)
        ((and (number? a) (number? b)) (+ a b))
        (else (list '+ a b))))

(define (make-prod a b)
  (cond ((or (and (number? a) (= a 0)) (and (number? b) (= b 0))) 0)
        ((and (number? a) (= a 1)) b)
        ((and (number? b) (= b 1)) a)
        ((and (number? a) (number? b)) (* a b))
        (else (list '* a b))))

(define (deriv exp var)
  (cond ((number? exp) 0)
        ((symbol? exp) (if (eq? exp var) 1 0))
        ((eq? (car exp) '+)
         (make-sum (deriv (cadr exp) var) (deriv (caddr exp) var)))
        ((eq? (car exp) '*)
         (make-sum (make-prod (cadr exp) (deriv (caddr exp) var))
                   (make-prod (deriv (cadr exp) var) (caddr exp))))
        (else 0)))

(define (eval-poly exp xval)
  (cond ((number? exp) exp)
        ((symbol? exp) xval)
        ((eq? (car exp) '+) (+ (eval-poly (cadr exp) xval) (eval-poly (caddr exp) xval)))
        ((eq? (car exp) '*) (* (eval-poly (cadr exp) xval) (eval-poly (caddr exp) xval)))
        (else 0)))

(define poly '(+ (* (* x x) (* x x))
                 (+ (* 3 (* x (* x x)))
                    (+ (* 5 (* x x))
                       (+ (* 7 x) 11)))))

(define d1 (deriv poly 'x))
(define d2 (deriv d1 'x))
(define d3 (deriv d2 'x))

(define (sum-evals f n acc)
  (if (= n 0)
      acc
      (sum-evals f (- n 1) (+ (* acc 17) (eval-poly f n)))))

(+ (sum-evals d1 12 0) (sum-evals d2 12 0) (sum-evals d3 12 0))
`;

// 3. Higher-Order Functional Pipelines & Recursive List Mergesort/Quicksort
export const PROG_HOF_SORT: string = `
(define (my-map f xs)
  (if (null? xs) '() (cons (f (car xs)) (my-map f (cdr xs)))))

(define (my-filter p xs)
  (if (null? xs)
      '()
      (if (p (car xs))
          (cons (car xs) (my-filter p (cdr xs)))
          (my-filter p (cdr xs)))))

(define (foldl f acc xs)
  (if (null? xs) acc (foldl f (f acc (car xs)) (cdr xs))))

(define (qsort xs)
  (if (null? xs)
      '()
      (let ((piv (car xs))
            (rest (cdr xs)))
        (append (qsort (my-filter (lambda (x) (< x piv)) rest))
                (cons piv (qsort (my-filter (lambda (x) (>= x piv)) rest)))))))

(define (gen-list n seed acc)
  (if (= n 0)
      acc
      (let ((next (bitwise-and (+ (* seed 1103515245) 12345) 1048575)))
        (gen-list (- n 1) next (cons (modulo next 997) acc)))))

(define raw (gen-list 90 1337 '()))
(define sorted (qsort raw))
(define transformed (my-map (lambda (x) (+ (* x 3) 1)) (my-filter (lambda (x) (= (modulo x 2) 1)) sorted)))
(foldl (lambda (acc x) (bitwise-xor (* acc 31) x)) 1357913 transformed)
`;

// 4. First-Class call/cc (Escape & Re-Entrant Backtracking) + R7RS guard/raise Prompts
export const PROG_CALLCC_PROMPTS: string = `
; Escape continuation: short-circuit product immediately on zero
(define (fast-product xs)
  (call/cc
    (lambda (escape)
      (letrec ((loop (lambda (ls acc)
                       (cond ((null? ls) acc)
                             ((= (car ls) 0) (escape -777))
                             (else (loop (cdr ls) (* acc (car ls))))))))
        (loop xs 1)))))

; Re-entrant call/cc nondeterministic backtracking (amb) for Pythagorean triples & subset sum!
(define fail-stack '())

(define (fail!)
  (if (null? fail-stack)
      -1
      (let ((k (car fail-stack)))
        (set! fail-stack (cdr fail-stack))
        (k #f))))

(define (amb-list choices)
  (if (null? choices)
      (fail!)
      (call/cc
        (lambda (cc)
          (set! fail-stack
                (cons (lambda (ignored) (cc (amb-list (cdr choices))))
                      fail-stack))
          (cc (car choices))))))

(define (assert! cond-val)
  (if (not cond-val) (fail!) #t))

(define (find-triples)
  (let ((found 0))
    (call/cc
      (lambda (done)
        (set! fail-stack (list (lambda (ignored) (done found))))
        (let ((a (amb-list '(3 4 5 6 7 8 9 10 12)))
              (b (amb-list '(4 5 6 7 8 9 10 12 15)))
              (c (amb-list '(5 10 13 15 17))))
          (assert! (<= a b))
          (assert! (= (+ (* a a) (* b b)) (* c c)))
          (set! found (+ (* found 37) (* a 100) (* b 10) c))
          (fail!))))))

; R7RS guard / raise exception unwinding across nested frames
(define (safe-eval-div a b)
  (guard (exn
          ((= exn 1001) (+ a 5000))
          ((= exn 9999) (- a 77))
          (else -1))
    (if (< a 0) (raise 9999) (/ a b))))

(define (test-guards n acc)
  (if (= n 0)
      acc
      (let ((b (- (modulo n 5) 2))
            (a (- (* n 3) 20)))
        (test-guards (- n 1) (+ (* acc 19) (safe-eval-div a b))))))

(define p1 (fast-product '(2 3 5 7 11)))
(define p2 (fast-product '(2 3 0 99 101)))
(define p3 (find-triples))
(define p4 (test-guards 30 0))
(+ p1 p2 (* p3 13) p4)
`;

// 5. R7RS Vector Matrix Ops + Cons-Cell Tree Churn & Explicit Mark-Sweep GC
export const PROG_VEC_GC: string = `
(define (make-tree depth seed)
  (if (= depth 0)
      seed
      (cons (make-tree (- depth 1) (+ (* seed 2) 1))
            (make-tree (- depth 1) (+ (* seed 2) 2)))))

(define (sum-tree t)
  (if (pair? t)
      (+ (sum-tree (car t)) (sum-tree (cdr t)))
      t))

(define (vec-dot v1 v2 i n acc)
  (if (= i n)
      acc
      (vec-dot v1 v2 (+ i 1) n (+ acc (* (vector-ref v1 i) (vector-ref v2 i))))))

(define (run-epochs e acc)
  (if (= e 0)
      acc
      (let ((t (make-tree 7 e))
            (v1 (make-vector 32 0))
            (v2 (make-vector 32 0)))
        (letrec ((fill (lambda (i)
                         (if (< i 32)
                             (begin
                               (vector-set! v1 i (+ (* i 3) e))
                               (vector-set! v2 i (+ (* i 5) (* e 2)))
                               (fill (+ i 1)))
                             0))))
          (fill 0))
        (let ((s (+ (sum-tree t) (vec-dot v1 v2 0 32 0)))
              (g (gc-collect)))
          (run-epochs (- e 1) (bitwise-xor (* acc 29) (+ s g)))))))

(run-epochs 8 17)
`;
