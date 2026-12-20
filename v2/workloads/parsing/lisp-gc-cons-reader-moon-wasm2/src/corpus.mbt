///|
pub fn build_lisp_corpus() -> Array[String] {
  let f1 =
    #|(define-library (scheme base-eval)
    #|  (export eval-expr make-env extend-env)
    #|  (begin
    #|    #| Nested block comment |#
    #|    (define (make-env parent)
    #|      (cons '() parent))
    #|    (define (extend-env vars vals env)
    #|      (let loop ([vs vars] [as vals] [frame '()])
    #|        (cond
    #|          [(null? vs) (cons frame env)]
    #|          [(symbol? vs) (cons (cons (cons vs as) frame) env)]
    #|          [else (loop (cdr vs) (cdr as) (cons (cons (car vs) (car as)) frame))])))))
  let f2 =
    #|(defmacro with-gensyms (syms . body)
    #|  `(let ,(map (lambda (s) `(,s (gensym ,(symbol->string s)))) syms)
    #|     ,@body))
    #|
    #|(defmacro match-ast (expr . clauses)
    #|  (with-gensyms (val-sym)
    #|    `(let ((,val-sym ,expr))
    #|       (cond
    #|         ,@(map (lambda (c) `((eq? (car ,val-sym) ',(car c)) ,@(cdr c))) clauses)
    #|         (else (error "unmatched AST" ,val-sym))))))
  let f3 =
    #|(define op-dispatch
    #|  #((add . #x01) (sub . #x02) (mul . #x03) (div . #x04)
    #|    (load . #x10) (store . #x11) (call . #x20) (ret . #x21)))
    #|
    #|(define magic-header #u8(0 97 115 109 1 0 0 0 255 128))
    #|
    #|(define config-alist
    #|  '((version . (3 . 0))
    #|    (features . #(gc typed-funcref ref-types))
    #|    (flags . (#t #f #\space #\newline #\A "ok\n\"escaped\""))
    #|    (weights . (0.25 0.5 0.75 -1.25 42 -999))))
  let f4 =
    #|(define (y-comb f)
    #|  ((lambda (x) (f (lambda (a) ((x x) a))))
    #|   (lambda (x) (f (lambda (a) ((x x) a))))))
    #|
    #|(define fact5
    #|  ((y-comb
    #|     (lambda (self)
    #|       (lambda (n) (if (= n 0) 1 (* n (self (- n 1)))))))
    #|   5))
  let f5 =
    #|(define (flatten-tree tr acc)
    #|  (cond
    #|    ((null? tr) acc)
    #|    ((pair? tr) (flatten-tree (car tr) (flatten-tree (cdr tr) acc)))
    #|    (else (cons tr acc))))
    #|
    #|(flatten-tree '((a . (b c)) (d #(e f) (g . h)) (i "j" 10 20)) '())
  [f1, f2, f3, f4, f5]
}
