(import (scheme base))

(define p-heights (make-vector 2576 0))
(define p-cuts (make-vector 4 0))

(define (p-interpolate p-start p-finish p-threshold)
  (call-with-current-continuation (lambda (finish)
    (if (= p-start p-finish)
        (begin
          (finish 0))
        (begin
          #f))
    (finish (quotient (* (- p-threshold p-start) 64) (- p-finish p-start))))))

(define (p-addSegment p-digest p-start p-finish p-cell)
  (remainder (+ (+ (+ (* p-digest 31) (* p-start 13)) (* p-finish 17)) p-cell) 16777213))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-map 0))
      (let step ()
        (when (< p-map 39)
          (let ((p-y 0))
            (let step ()
              (when (< p-y 46)
                (let ((p-x 0))
                  (let step ()
                    (when (< p-x 56)
                      (let ((p-basin (+ (* (- p-x 20) (- p-x 20)) (* (- p-y 29) (- p-y 29)))))
                        (let ((p-ridge (remainder (+ (+ (* p-x 11) (* p-y 17)) (* p-map 19)) 61)))
                          (let ((p-terrain (remainder (+ (+ (+ p-basin (* p-y 31)) (* (* p-x p-y) 2)) (* p-map 29)) 317)))
                            (vector-set! p-heights (+ (* p-y 56) p-x) (+ (- p-terrain 100) p-ridge)))))
                      (set! p-x (+ p-x 1))
                      (step))))
                (set! p-y (+ p-y 1))
                (step))))
          (let ((p-level 0))
            (let step ()
              (when (< p-level 7)
                (let ((p-threshold (+ (+ (- 24) (* p-level 41)) (remainder p-map 11))))
                  (let ((p-y 0))
                    (let step ()
                      (when (< p-y 45)
                        (let ((p-x 0))
                          (let step ()
                            (when (< p-x 55)
                              (let ((p-cell (+ (* p-y 56) p-x)))
                                (let ((p-topLeft (vector-ref p-heights p-cell)))
                                  (let ((p-topRight (vector-ref p-heights (+ p-cell 1))))
                                    (let ((p-bottomLeft (vector-ref p-heights (+ p-cell 56))))
                                      (let ((p-bottomRight (vector-ref p-heights (+ p-cell 57))))
                                        (let ((p-count 0))
                                          (if (not (eq? (>= p-topLeft p-threshold) (>= p-topRight p-threshold)))
                                              (begin
                                                (vector-set! p-cuts p-count (p-interpolate p-topLeft p-topRight p-threshold))
                                                (set! p-count (+ p-count 1)))
                                              (begin
                                                #f))
                                          (if (not (eq? (>= p-topRight p-threshold) (>= p-bottomRight p-threshold)))
                                              (begin
                                                (vector-set! p-cuts p-count (+ 65 (p-interpolate p-topRight p-bottomRight p-threshold)))
                                                (set! p-count (+ p-count 1)))
                                              (begin
                                                #f))
                                          (if (not (eq? (>= p-bottomRight p-threshold) (>= p-bottomLeft p-threshold)))
                                              (begin
                                                (vector-set! p-cuts p-count (+ 130 (p-interpolate p-bottomRight p-bottomLeft p-threshold)))
                                                (set! p-count (+ p-count 1)))
                                              (begin
                                                #f))
                                          (if (not (eq? (>= p-bottomLeft p-threshold) (>= p-topLeft p-threshold)))
                                              (begin
                                                (vector-set! p-cuts p-count (+ 195 (p-interpolate p-bottomLeft p-topLeft p-threshold)))
                                                (set! p-count (+ p-count 1)))
                                              (begin
                                                #f))
                                          (if (= p-count 2)
                                              (begin
                                                (set! p-digest (p-addSegment p-digest (vector-ref p-cuts 0) (vector-ref p-cuts 1) p-cell)))
                                              (begin
                                                (if (= p-count 4)
                                                    (begin
                                                      (let ((p-interiorHigh (>= (+ (+ (+ p-topLeft p-topRight) p-bottomLeft) p-bottomRight) (* 4 p-threshold))))
                                                        (if (eq? p-interiorHigh (>= p-topLeft p-threshold))
                                                            (begin
                                                              (set! p-digest (p-addSegment p-digest (vector-ref p-cuts 0) (vector-ref p-cuts 1) p-cell))
                                                              (set! p-digest (p-addSegment p-digest (vector-ref p-cuts 2) (vector-ref p-cuts 3) p-cell)))
                                                            (begin
                                                              (set! p-digest (p-addSegment p-digest (vector-ref p-cuts 0) (vector-ref p-cuts 3) p-cell))
                                                              (set! p-digest (p-addSegment p-digest (vector-ref p-cuts 1) (vector-ref p-cuts 2) p-cell))))))
                                                    (begin
                                                      #f))))))))))
                              (set! p-x (+ p-x 1))
                              (step))))
                        (set! p-y (+ p-y 1))
                        (step))))
                  (set! p-digest (remainder (+ (+ (* 31 p-digest) p-threshold) 100) 16777213)))
                (set! p-level (+ p-level 1))
                (step))))
          (set! p-map (+ p-map 1))
          (step))))
    p-digest))

(p-benchmark)
