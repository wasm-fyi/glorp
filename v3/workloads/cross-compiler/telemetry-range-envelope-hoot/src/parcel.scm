(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-floor-tree (make-vector 4096 0))
(define p-ceil-tree (make-vector 4096 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-station 0))
      (let iterate ()
        (when (< p-station 28)
          (let ((p-pos 0))
            (let iterate ()
              (when (< p-pos 2048)
                (let ((p-value (remainder (+ (+ (* p-pos 113) (* (quotient p-pos 31) 73)) (* p-station 19)) 2048)))
                  (vector-set! p-floor-tree (+ p-pos 2048) p-value)
                  (vector-set! p-ceil-tree (+ p-pos 2048) p-value)
                  (set! p-pos (+ p-pos 1)))
                (iterate)))
            (set! p-pos 2047)
            (let iterate ()
              (when (> p-pos 0)
                (let ((p-lo (vector-ref p-floor-tree (* 2 p-pos))))
                  (let ((p-hi (vector-ref p-ceil-tree (* 2 p-pos))))
                    (if (< (vector-ref p-floor-tree (+ (* 2 p-pos) 1)) p-lo)
                        (begin
                          (set! p-lo (vector-ref p-floor-tree (+ (* 2 p-pos) 1))))
                        (begin
                          #f))
                    (if (> (vector-ref p-ceil-tree (+ (* 2 p-pos) 1)) p-hi)
                        (begin
                          (set! p-hi (vector-ref p-ceil-tree (+ (* 2 p-pos) 1))))
                        (begin
                          #f))
                    (vector-set! p-floor-tree p-pos p-lo)
                    (vector-set! p-ceil-tree p-pos p-hi)
                    (set! p-pos (- p-pos 1))))
                (iterate)))
            (let ((p-operation 0))
              (let iterate ()
                (when (< p-operation 4096)
                  (if (= (remainder p-operation 3) 0)
                      (begin
                        (set! p-pos (+ 2048 (remainder (+ (* p-operation 73) (* p-station 19)) 2048)))
                        (let ((p-value (remainder (+ (+ (* p-operation 29) (* p-station 131)) (* (quotient p-operation 13) 337)) 2048)))
                          (vector-set! p-floor-tree p-pos p-value)
                          (vector-set! p-ceil-tree p-pos p-value)
                          (set! p-pos (quotient p-pos 2))
                          (let iterate ()
                            (when (> p-pos 0)
                              (let ((p-lo (vector-ref p-floor-tree (* 2 p-pos))))
                                (let ((p-hi (vector-ref p-ceil-tree (* 2 p-pos))))
                                  (if (< (vector-ref p-floor-tree (+ (* 2 p-pos) 1)) p-lo)
                                      (begin
                                        (set! p-lo (vector-ref p-floor-tree (+ (* 2 p-pos) 1))))
                                      (begin
                                        #f))
                                  (if (> (vector-ref p-ceil-tree (+ (* 2 p-pos) 1)) p-hi)
                                      (begin
                                        (set! p-hi (vector-ref p-ceil-tree (+ (* 2 p-pos) 1))))
                                      (begin
                                        #f))
                                  (vector-set! p-floor-tree p-pos p-lo)
                                  (vector-set! p-ceil-tree p-pos p-hi)
                                  (set! p-pos (quotient p-pos 2))))
                              (iterate)))))
                      (begin
                        (let ((p-left (remainder (+ (+ (* p-operation 79) (* p-station 89)) (* (quotient p-operation 17) 189)) 1976)))
                          (let ((p-right (+ (+ p-left 2) (remainder (+ (* p-operation 13) (* p-station 17)) 71))))
                            (set! p-left (+ p-left 2048))
                            (set! p-right (+ p-right 2048))
                            (let ((p-low 2048))
                              (let ((p-high 0))
                                (let iterate ()
                                  (when (< p-left p-right)
                                    (if (= (remainder p-left 2) 1)
                                        (begin
                                          (if (< (vector-ref p-floor-tree p-left) p-low)
                                              (begin
                                                (set! p-low (vector-ref p-floor-tree p-left)))
                                              (begin
                                                #f))
                                          (if (> (vector-ref p-ceil-tree p-left) p-high)
                                              (begin
                                                (set! p-high (vector-ref p-ceil-tree p-left)))
                                              (begin
                                                #f))
                                          (set! p-left (+ p-left 1)))
                                        (begin
                                          #f))
                                    (if (= (remainder p-right 2) 1)
                                        (begin
                                          (set! p-right (- p-right 1))
                                          (if (< (vector-ref p-floor-tree p-right) p-low)
                                              (begin
                                                (set! p-low (vector-ref p-floor-tree p-right)))
                                              (begin
                                                #f))
                                          (if (> (vector-ref p-ceil-tree p-right) p-high)
                                              (begin
                                                (set! p-high (vector-ref p-ceil-tree p-right)))
                                              (begin
                                                #f)))
                                        (begin
                                          #f))
                                    (set! p-left (quotient p-left 2))
                                    (set! p-right (quotient p-right 2))
                                    (iterate)))
                                (set! p-digest (p-mix p-digest p-high))
                                (set! p-digest (p-mix p-digest p-low))))))))
                  (set! p-operation (+ p-operation 1))
                  (iterate)))
              (set! p-station (+ p-station 1))))
          (iterate)))
      p-digest)))

(p-benchmark)
