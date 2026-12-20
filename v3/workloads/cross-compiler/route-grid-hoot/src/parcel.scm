(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-dist (make-vector 768 0))
(define p-todo (make-vector 768 0))

(define (p-relax p-here p-there p-weight)
  (if (and (= (vector-ref p-todo p-there) 0) (< (+ (vector-ref p-dist p-here) p-weight) (vector-ref p-dist p-there)))
      (begin
        (vector-set! p-dist p-there (+ (vector-ref p-dist p-here) p-weight)))
      (begin
        #f))
  0)

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-source 0))
      (call-with-current-continuation (lambda (exit-loop)
        (let iterate ()
          (when (< p-source 8)
            (let ((p-i 0))
              (let iterate ()
                (when (< p-i 768)
                  (vector-set! p-dist p-i 100000)
                  (vector-set! p-todo p-i 0)
                  (set! p-i (+ p-i 1))
                  (iterate)))
              (vector-set! p-dist (* p-source 91) 0)
              (let ((p-work 0))
                (call-with-current-continuation (lambda (exit-loop)
                  (let iterate ()
                    (when (< p-work 768)
                      (let ((p-here (- 1)))
                        (let ((p-best 100000))
                          (set! p-i 0)
                          (let iterate ()
                            (when (< p-i 768)
                              (if (and (= (vector-ref p-todo p-i) 0) (< (vector-ref p-dist p-i) p-best))
                                  (begin
                                    (set! p-here p-i)
                                    (set! p-best (vector-ref p-dist p-i)))
                                  (begin
                                    #f))
                              (set! p-i (+ p-i 1))
                              (iterate)))
                          (if (< p-here 0)
                              (begin
                                (exit-loop #f))
                              (begin
                                #f))
                          (vector-set! p-todo p-here 1)
                          (let ((p-cost (remainder (+ (* p-here 97) (* p-source 11)) 31)))
                            (if (and (not (= (remainder p-here 32) 0)) (not (= p-cost 5)))
                                (begin
                                  (p-relax p-here (- p-here 1) (+ p-cost 1)))
                                (begin
                                  #f))
                            (if (and (not (= (remainder p-here 32) 31)) (not (= p-cost 7)))
                                (begin
                                  (p-relax p-here (+ p-here 1) (+ p-cost 3)))
                                (begin
                                  #f))
                            (if (and (>= p-here 32) (not (= p-cost 11)))
                                (begin
                                  (p-relax p-here (- p-here 32) (+ (remainder (* p-cost 3) 19) 2)))
                                (begin
                                  #f))
                            (if (and (< p-here 736) (not (= p-cost 13)))
                                (begin
                                  (p-relax p-here (+ p-here 32) (+ (remainder (* p-cost 7) 23) 1)))
                                (begin
                                  #f))
                            (set! p-work (+ p-work 1)))))
                      (iterate)))))
                (set! p-i 0)
                (let iterate ()
                  (when (< p-i 768)
                    (set! p-digest (p-mix p-digest (vector-ref p-dist p-i)))
                    (set! p-i (+ p-i 1))
                    (iterate)))
                (set! p-source (+ p-source 1))))
            (iterate)))))
      p-digest)))

(p-benchmark)
