(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-estimate (make-vector 288 0))
(define p-target-signal (make-vector 288 0))
(define p-diagonal (make-vector 288 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-sweep-group 0))
      (let iterate ()
        (when (< p-sweep-group 20)
          (let ((p-cell 0))
            (let iterate ()
              (when (< p-cell 288)
                (vector-set! p-target-signal p-cell (+ 900 (remainder (+ (+ (* p-cell 193) (* (quotient p-cell 19) 37)) (* p-sweep-group 79)) 2800)))
                (vector-set! p-diagonal p-cell (+ 15 (remainder (+ (* p-cell 11) p-sweep-group) 8)))
                (vector-set! p-estimate p-cell 0)
                (set! p-cell (+ p-cell 1))
                (iterate)))
            (let ((p-pass-id 0))
              (let iterate ()
                (when (< p-pass-id 40)
                  (set! p-cell 0)
                  (let iterate ()
                    (when (< p-cell 288)
                      (let ((p-residual (* 32 (vector-ref p-target-signal p-cell))))
                        (if (> (remainder p-cell 24) 0)
                            (begin
                              (set! p-residual (+ p-residual (* 2 (vector-ref p-estimate (- p-cell 1))))))
                            (begin
                              #f))
                        (if (< (remainder p-cell 24) 23)
                            (begin
                              (set! p-residual (+ p-residual (vector-ref p-estimate (+ p-cell 1)))))
                            (begin
                              #f))
                        (if (>= p-cell 24)
                            (begin
                              (set! p-residual (+ p-residual (* 3 (vector-ref p-estimate (- p-cell 24))))))
                            (begin
                              #f))
                        (if (< p-cell 264)
                            (begin
                              (set! p-residual (+ p-residual (* 2 (vector-ref p-estimate (+ p-cell 24))))))
                            (begin
                              #f))
                        (let ((p-coefficient (vector-ref p-diagonal p-cell)))
                          (vector-set! p-estimate p-cell (quotient p-residual p-coefficient))
                          (set! p-cell (+ p-cell 1))))
                      (iterate)))
                  (set! p-pass-id (+ p-pass-id 1))
                  (iterate)))
              (set! p-cell 0)
              (let iterate ()
                (when (< p-cell 288)
                  (let ((p-residual (* 32 (vector-ref p-target-signal p-cell))))
                    (if (> (remainder p-cell 24) 0)
                        (begin
                          (set! p-residual (+ p-residual (* 2 (vector-ref p-estimate (- p-cell 1))))))
                        (begin
                          #f))
                    (if (< (remainder p-cell 24) 23)
                        (begin
                          (set! p-residual (+ p-residual (vector-ref p-estimate (+ p-cell 1)))))
                        (begin
                          #f))
                    (if (>= p-cell 24)
                        (begin
                          (set! p-residual (+ p-residual (* 3 (vector-ref p-estimate (- p-cell 24))))))
                        (begin
                          #f))
                    (if (< p-cell 264)
                        (begin
                          (set! p-residual (+ p-residual (* 2 (vector-ref p-estimate (+ p-cell 24))))))
                        (begin
                          #f))
                    (set! p-digest (p-mix p-digest (vector-ref p-estimate p-cell)))
                    (set! p-digest (p-mix p-digest (+ (- p-residual (* (vector-ref p-diagonal p-cell) (vector-ref p-estimate p-cell))) 256)))
                    (set! p-cell (+ p-cell 1)))
                  (iterate)))
              (set! p-sweep-group (+ p-sweep-group 1))))
          (iterate)))
      p-digest)))

(p-benchmark)
