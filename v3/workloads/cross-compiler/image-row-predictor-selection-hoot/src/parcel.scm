(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-original (make-vector 4096 0))
(define p-residuals (make-vector 4096 0))
(define p-restored (make-vector 4096 0))
(define p-modes (make-vector 64 0))

(define (p-image-predictor p-mode p-a p-b p-c)
  (let ((p-value 0))
    (if (= p-mode 1)
        (begin
          (set! p-value p-a))
        (begin
          (if (= p-mode 2)
              (begin
                (set! p-value p-b))
              (begin
                (if (= p-mode 3)
                    (begin
                      (set! p-value (quotient (+ p-a p-b) 2)))
                    (begin
                      (if (= p-mode 4)
                          (begin
                            (let ((p-guess (- (+ p-a p-b) p-c)))
                              (let ((p-da (- p-guess p-a)))
                                (let ((p-db (- p-guess p-b)))
                                  (let ((p-dc (- p-guess p-c)))
                                    (if (< p-da 0)
                                        (begin
                                          (set! p-da (- 0 p-da)))
                                        (begin
                                          #f))
                                    (if (< p-db 0)
                                        (begin
                                          (set! p-db (- 0 p-db)))
                                        (begin
                                          #f))
                                    (if (< p-dc 0)
                                        (begin
                                          (set! p-dc (- 0 p-dc)))
                                        (begin
                                          #f))
                                    (set! p-value p-c)
                                    (if (and (<= p-da p-db) (<= p-da p-dc))
                                        (begin
                                          (set! p-value p-a))
                                        (begin
                                          (if (<= p-db p-dc)
                                              (begin
                                                (set! p-value p-b))
                                              (begin
                                                #f)))))))))
                          (begin
                            #f))))))))
    p-value))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-frame 0))
      (let iterate ()
        (when (< p-frame 24)
          (let ((p-pixel 0))
            (let iterate ()
              (when (< p-pixel 4096)
                (let ((p-x (remainder p-pixel 64)))
                  (let ((p-y (quotient p-pixel 64)))
                    (let ((p-pattern (remainder (+ (+ (+ (* p-x 31) (* p-y 43)) (* (* (quotient p-x 9) (quotient p-y 7)) 71)) (* p-frame 41)) 256)))
                      (if (= (remainder (+ (+ (quotient p-x 16) (quotient p-y 17)) p-frame) 3) 0)
                          (begin
                            (set! p-pattern (remainder (+ (+ (* p-x 13) (* p-y 7)) (* p-frame 17)) 256)))
                          (begin
                            #f))
                      (vector-set! p-original p-pixel p-pattern)
                      (set! p-pixel (+ p-pixel 1)))))
                (iterate)))
            (let ((p-row 0))
              (let iterate ()
                (when (< p-row 64)
                  (let ((p-mode 0))
                    (let ((p-chosen 0))
                      (let ((p-winning 100000))
                        (let iterate ()
                          (when (< p-mode 5)
                            (let ((p-col 0))
                              (let ((p-cost 0))
                                (let iterate ()
                                  (when (< p-col 64)
                                    (set! p-pixel (+ (* p-row 64) p-col))
                                    (let ((p-a 0))
                                      (let ((p-b 0))
                                        (let ((p-c 0))
                                          (if (> p-col 0)
                                              (begin
                                                (set! p-a (vector-ref p-original (- p-pixel 1))))
                                              (begin
                                                #f))
                                          (if (> p-row 0)
                                              (begin
                                                (set! p-b (vector-ref p-original (- p-pixel 64)))
                                                (if (> p-col 0)
                                                    (begin
                                                      (set! p-c (vector-ref p-original (- p-pixel 65))))
                                                    (begin
                                                      #f)))
                                              (begin
                                                #f))
                                          (let ((p-prediction (p-image-predictor p-mode p-a p-b p-c)))
                                            (let ((p-error-value (remainder (+ (- (vector-ref p-original p-pixel) p-prediction) 256) 256)))
                                              (if (> p-error-value 127)
                                                  (begin
                                                    (set! p-error-value (- 256 p-error-value)))
                                                  (begin
                                                    #f))
                                              (set! p-cost (+ p-cost p-error-value))
                                              (set! p-col (+ p-col 1)))))))
                                    (iterate)))
                                (if (< p-cost p-winning)
                                    (begin
                                      (set! p-winning p-cost)
                                      (set! p-chosen p-mode))
                                    (begin
                                      #f))
                                (set! p-mode (+ p-mode 1))))
                            (iterate)))
                        (vector-set! p-modes p-row p-chosen)
                        (set! p-digest (p-mix p-digest p-chosen))
                        (let ((p-col 0))
                          (let iterate ()
                            (when (< p-col 64)
                              (set! p-pixel (+ (* p-row 64) p-col))
                              (let ((p-a 0))
                                (let ((p-b 0))
                                  (let ((p-c 0))
                                    (if (> p-col 0)
                                        (begin
                                          (set! p-a (vector-ref p-original (- p-pixel 1))))
                                        (begin
                                          #f))
                                    (if (> p-row 0)
                                        (begin
                                          (set! p-b (vector-ref p-original (- p-pixel 64)))
                                          (if (> p-col 0)
                                              (begin
                                                (set! p-c (vector-ref p-original (- p-pixel 65))))
                                              (begin
                                                #f)))
                                        (begin
                                          #f))
                                    (let ((p-prediction (p-image-predictor p-chosen p-a p-b p-c)))
                                      (vector-set! p-residuals p-pixel (remainder (+ (- (vector-ref p-original p-pixel) p-prediction) 256) 256))
                                      (set! p-col (+ p-col 1))))))
                              (iterate)))
                          (set! p-row (+ p-row 1))))))
                  (iterate)))
              (set! p-pixel 0)
              (let iterate ()
                (when (< p-pixel 4096)
                  (let ((p-a 0))
                    (let ((p-b 0))
                      (let ((p-c 0))
                        (if (> (remainder p-pixel 64) 0)
                            (begin
                              (set! p-a (vector-ref p-restored (- p-pixel 1))))
                            (begin
                              #f))
                        (if (>= p-pixel 64)
                            (begin
                              (set! p-b (vector-ref p-restored (- p-pixel 64)))
                              (if (> (remainder p-pixel 64) 0)
                                  (begin
                                    (set! p-c (vector-ref p-restored (- p-pixel 65))))
                                  (begin
                                    #f)))
                            (begin
                              #f))
                        (let ((p-mode (vector-ref p-modes (quotient p-pixel 64))))
                          (let ((p-prediction (p-image-predictor p-mode p-a p-b p-c)))
                            (vector-set! p-restored p-pixel (remainder (+ (vector-ref p-residuals p-pixel) p-prediction) 256))
                            (set! p-digest (p-mix p-digest (vector-ref p-restored p-pixel)))
                            (set! p-pixel (+ p-pixel 1)))))))
                  (iterate)))
              (set! p-frame (+ p-frame 1))))
          (iterate)))
      p-digest)))

(p-benchmark)
