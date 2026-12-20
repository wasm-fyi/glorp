(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-extrema (make-vector 3072 0))
(define p-cycle-histogram (make-vector 144 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-sensor 0))
      (let iterate ()
        (when (< p-sensor 32)
          (let ((p-bucket 0))
            (let iterate ()
              (when (< p-bucket 144)
                (vector-set! p-cycle-histogram p-bucket 0)
                (set! p-bucket (+ p-bucket 1))
                (iterate)))
            (let ((p-count 0))
              (let ((p-direction 0))
                (let ((p-prev 0))
                  (let ((p-sample 0))
                    (let iterate ()
                      (when (< p-sample 3072)
                        (let ((p-phase (remainder (* p-sample (+ 3 (remainder p-sensor 5))) 190)))
                          (if (> p-phase 95)
                              (begin
                                (set! p-phase (- 190 p-phase)))
                              (begin
                                #f))
                          (let ((p-reading (+ (+ 768 (* p-phase (+ 5 (remainder (quotient p-sample 317) 5)))) (remainder (+ (* p-sample 19) (* p-sensor 71)) 143))))
                            (let ((p-following 0))
                              (if (> p-reading p-prev)
                                  (begin
                                    (set! p-following 1))
                                  (begin
                                    (if (< p-reading p-prev)
                                        (begin
                                          (set! p-following 2))
                                        (begin
                                          #f))))
                              (let ((p-reversal 0))
                                (if (= p-sample 0)
                                    (begin
                                      (set! p-reversal 1)
                                      (set! p-following 0)
                                      (set! p-prev p-reading))
                                    (begin
                                      (if (and (not (= p-direction 0)) (not (= p-following 0)) (not (= p-direction p-following)))
                                          (begin
                                            (set! p-reversal 1))
                                          (begin
                                            #f))))
                                (if (> p-reversal 0)
                                    (begin
                                      (vector-set! p-extrema p-count p-prev)
                                      (set! p-count (+ p-count 1))
                                      (let ((p-more 1))
                                        (let iterate ()
                                          (when (and (>= p-count 4) (> p-more 0))
                                            (let ((p-left (- (vector-ref p-extrema (- p-count 3)) (vector-ref p-extrema (- p-count 4)))))
                                              (let ((p-middle (- (vector-ref p-extrema (- p-count 2)) (vector-ref p-extrema (- p-count 3)))))
                                                (let ((p-right (- (vector-ref p-extrema (- p-count 1)) (vector-ref p-extrema (- p-count 2)))))
                                                  (if (< p-left 0)
                                                      (begin
                                                        (set! p-left (- 0 p-left)))
                                                      (begin
                                                        #f))
                                                  (if (< p-middle 0)
                                                      (begin
                                                        (set! p-middle (- 0 p-middle)))
                                                      (begin
                                                        #f))
                                                  (if (< p-right 0)
                                                      (begin
                                                        (set! p-right (- 0 p-right)))
                                                      (begin
                                                        #f))
                                                  (if (and (<= p-middle p-left) (<= p-middle p-right))
                                                      (begin
                                                        (set! p-bucket (quotient p-middle 8))
                                                        (vector-set! p-cycle-histogram p-bucket (+ (vector-ref p-cycle-histogram p-bucket) 2))
                                                        (vector-set! p-extrema (- p-count 3) (vector-ref p-extrema (- p-count 1)))
                                                        (set! p-count (- p-count 2)))
                                                      (begin
                                                        (set! p-more 0))))))
                                            (iterate)))))
                                    (begin
                                      #f))
                                (if (> p-following 0)
                                    (begin
                                      (set! p-direction p-following))
                                    (begin
                                      #f))
                                (set! p-prev p-reading)
                                (set! p-sample (+ p-sample 1))))))
                        (iterate)))
                    (if (not (= p-prev (vector-ref p-extrema (- p-count 1))))
                        (begin
                          (vector-set! p-extrema p-count p-prev)
                          (set! p-count (+ p-count 1)))
                        (begin
                          #f))
                    (let ((p-i 1))
                      (let iterate ()
                        (when (< p-i p-count)
                          (let ((p-partial (- (vector-ref p-extrema p-i) (vector-ref p-extrema (- p-i 1)))))
                            (if (< p-partial 0)
                                (begin
                                  (set! p-partial (- 0 p-partial)))
                                (begin
                                  #f))
                            (set! p-bucket (quotient p-partial 8))
                            (vector-set! p-cycle-histogram p-bucket (+ (vector-ref p-cycle-histogram p-bucket) 1))
                            (set! p-i (+ p-i 1)))
                          (iterate)))
                      (set! p-bucket 0)
                      (let iterate ()
                        (when (< p-bucket 144)
                          (set! p-digest (p-mix p-digest (vector-ref p-cycle-histogram p-bucket)))
                          (set! p-bucket (+ p-bucket 1))
                          (iterate)))
                      (set! p-sensor (+ p-sensor 1))))))))
          (iterate)))
      p-digest)))

(p-benchmark)
