(import (scheme base))

(define p-readings (make-vector 1536 0))

(define (p-gray p-index)
  (let ((p-value (remainder p-index 4)))
    (if (< p-value 2) p-value (- 5 p-value))))

(define (p-phase p-state)
  (if (< p-state 2) p-state (- 5 p-state)))

(define (p-benchmark)
  (let ((p-position 4096))
    (let ((p-tick 0))
      (let step ()
        (when (< p-tick 1536)
          (if (< (remainder p-tick 93) 49)
              (begin
                (set! p-position (+ p-position 1)))
              (begin
                (set! p-position (- p-position 1))))
          (let ((p-observed p-position))
            (if (= (remainder p-tick 43) 11)
                (begin
                  (set! p-observed (- p-observed 1)))
                (begin
                  (if (= (remainder p-tick 107) 29)
                      (begin
                        (set! p-observed (+ p-observed 1)))
                      (begin
                        #f))))
            (vector-set! p-readings p-tick (p-gray p-observed)))
          (set! p-tick (+ p-tick 1))
          (step))))
    (let ((p-previous 0))
      (let ((p-count 4096))
        (let ((p-invalid 0))
          (let ((p-digest 17))
            (let ((p-tick 0))
              (let step ()
                (when (< p-tick 1536)
                  (let ((p-next (p-phase (vector-ref p-readings p-tick))))
                    (let ((p-difference (remainder (+ (- p-next p-previous) 4) 4)))
                      (if (= p-difference 1)
                          (begin
                            (set! p-count (+ p-count 1)))
                          (begin
                            (if (= p-difference 3)
                                (begin
                                  (set! p-count (- p-count 1)))
                                (begin
                                  (if (= p-difference 2)
                                      (begin
                                        (set! p-invalid (+ p-invalid 1)))
                                      (begin
                                        #f))))))
                      (if (= (remainder p-tick 13) 0)
                          (begin
                            (set! p-digest (remainder (+ (+ (* p-digest 31) p-count) (* p-invalid 3)) 16777213)))
                          (begin
                            #f))
                      (set! p-previous p-next)))
                  (set! p-tick (+ p-tick 1))
                  (step))))
            (remainder (+ (+ (* p-digest 31) p-count) (* p-invalid 7)) 16777213)))))))

(p-benchmark)
