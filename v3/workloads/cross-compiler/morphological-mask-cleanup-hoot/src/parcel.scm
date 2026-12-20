(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-coverage-mask (make-vector 4096 0))
(define p-pending-mask (make-vector 4096 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-frame 0))
      (let iterate ()
        (when (< p-frame 25)
          (let ((p-pixel 0))
            (let iterate ()
              (when (< p-pixel 4096)
                (let ((p-x (remainder p-pixel 64)))
                  (let ((p-y (quotient p-pixel 64)))
                    (let ((p-footprint (remainder (+ (+ (+ (* (quotient p-x 9) (quotient p-y 7)) (* p-frame (quotient p-y 11))) (* p-x 3)) (* p-y 5)) 47)))
                      (let ((p-assigned 0))
                        (if (or (< p-footprint 18) (and (< (remainder (+ (+ p-x p-y) p-frame) 16) 10) (< (remainder (+ (+ p-x (* 3 p-y)) p-frame) 37) 25)))
                            (begin
                              (set! p-assigned 1))
                            (begin
                              #f))
                        (if (< (remainder (+ (+ (* p-x 13) (* p-y 19)) (* p-frame 17)) 61) 4)
                            (begin
                              (set! p-assigned (- 1 p-assigned)))
                            (begin
                              #f))
                        (vector-set! p-coverage-mask p-pixel p-assigned)
                        (set! p-pixel (+ p-pixel 1))))))
                (iterate)))
            (let ((p-phase 0))
              (let iterate ()
                (when (< p-phase 4)
                  (set! p-pixel 0)
                  (let iterate ()
                    (when (< p-pixel 4096)
                      (let ((p-count (vector-ref p-coverage-mask p-pixel)))
                        (if (> (remainder p-pixel 64) 0)
                            (begin
                              (set! p-count (+ p-count (vector-ref p-coverage-mask (- p-pixel 1)))))
                            (begin
                              #f))
                        (if (< (remainder p-pixel 64) 63)
                            (begin
                              (set! p-count (+ p-count (vector-ref p-coverage-mask (+ p-pixel 1)))))
                            (begin
                              #f))
                        (if (>= p-pixel 64)
                            (begin
                              (set! p-count (+ p-count (vector-ref p-coverage-mask (- p-pixel 64)))))
                            (begin
                              #f))
                        (if (< p-pixel 4032)
                            (begin
                              (set! p-count (+ p-count (vector-ref p-coverage-mask (+ p-pixel 64)))))
                            (begin
                              #f))
                        (let ((p-assigned 0))
                          (if (or (= p-phase 0) (= p-phase 3))
                              (begin
                                (if (= p-count 5)
                                    (begin
                                      (set! p-assigned 1))
                                    (begin
                                      #f)))
                              (begin
                                (if (> p-count 0)
                                    (begin
                                      (set! p-assigned 1))
                                    (begin
                                      #f))))
                          (vector-set! p-pending-mask p-pixel p-assigned)
                          (set! p-pixel (+ p-pixel 1))))
                      (iterate)))
                  (set! p-pixel 0)
                  (let iterate ()
                    (when (< p-pixel 4096)
                      (vector-set! p-coverage-mask p-pixel (vector-ref p-pending-mask p-pixel))
                      (set! p-pixel (+ p-pixel 1))
                      (iterate)))
                  (set! p-phase (+ p-phase 1))
                  (iterate)))
              (let ((p-y 0))
                (let iterate ()
                  (when (< p-y 64)
                    (let ((p-x 0))
                      (let ((p-runs 0))
                        (let ((p-prev 0))
                          (let ((p-pixels 0))
                            (let iterate ()
                              (when (< p-x 64)
                                (let ((p-value (vector-ref p-coverage-mask (+ (* p-y 64) p-x))))
                                  (if (> p-value p-prev)
                                      (begin
                                        (set! p-runs (+ p-runs 1)))
                                      (begin
                                        #f))
                                  (set! p-pixels (+ p-pixels p-value))
                                  (set! p-prev p-value)
                                  (set! p-x (+ p-x 1)))
                                (iterate)))
                            (set! p-digest (p-mix p-digest (+ (* 65 p-runs) p-pixels)))
                            (set! p-y (+ p-y 1))))))
                    (iterate)))
                (set! p-frame (+ p-frame 1)))))
          (iterate)))
      p-digest)))

(p-benchmark)
