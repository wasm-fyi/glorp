(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-cooling (make-vector 32 0))
(define p-evaporator (make-vector 32 0))
(define p-defrost (make-vector 32 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-week 0))
      (let iterate ()
        (when (< p-week 46)
          (let ((p-circuit 0))
            (let iterate ()
              (when (< p-circuit 32)
                (vector-set! p-cooling p-circuit 0)
                (vector-set! p-defrost p-circuit 0)
                (set! p-circuit (+ p-circuit 1))
                (iterate)))
            (set! p-circuit 0)
            (let iterate ()
              (when (< p-circuit 32)
                (vector-set! p-evaporator p-circuit (+ 190 (remainder (+ (* 17 p-circuit) (* p-week 11)) 79)))
                (set! p-circuit (+ p-circuit 1))
                (iterate)))
            (let ((p-clock 0))
              (let iterate ()
                (when (< p-clock 1320)
                  (let ((p-draw 0))
                    (set! p-circuit 0)
                    (let iterate ()
                      (when (< p-circuit 32)
                        (let ((p-ambient (+ 1 (remainder (+ (+ (* 9 (quotient p-clock 11)) (* p-week 7)) p-circuit) 7))))
                          (if (= (remainder (+ p-clock (* 23 p-circuit)) 137) 0)
                              (begin
                                (vector-set! p-defrost p-circuit (+ 4 (remainder p-circuit 7))))
                              (begin
                                #f))
                          (if (> (vector-ref p-defrost p-circuit) 0)
                              (begin
                                (vector-set! p-cooling p-circuit 0)
                                (vector-set! p-defrost p-circuit (- (vector-ref p-defrost p-circuit) 1)))
                              (begin
                                (if (> (vector-ref p-evaporator p-circuit) (+ 211 (remainder p-circuit 11)))
                                    (begin
                                      (vector-set! p-cooling p-circuit 1))
                                    (begin
                                      (if (< (vector-ref p-evaporator p-circuit) (+ 174 (remainder p-circuit 7)))
                                          (begin
                                            (vector-set! p-cooling p-circuit 0))
                                          (begin
                                            #f))))))
                          (vector-set! p-evaporator p-circuit (- (+ (vector-ref p-evaporator p-circuit) p-ambient) (* (vector-ref p-cooling p-circuit) (+ 5 (remainder p-circuit 6)))))
                          (set! p-draw (+ (+ p-draw (* (vector-ref p-cooling p-circuit) (+ 83 p-circuit))) (* (vector-ref p-defrost p-circuit) 9)))
                          (set! p-circuit (+ p-circuit 1)))
                        (iterate)))
                    (if (= (remainder p-clock 13) 12)
                        (begin
                          (set! p-digest (p-mix p-digest p-draw)))
                        (begin
                          #f))
                    (set! p-clock (+ p-clock 1)))
                  (iterate)))
              (set! p-week (+ p-week 1))))
          (iterate)))
      p-digest)))

(p-benchmark)
