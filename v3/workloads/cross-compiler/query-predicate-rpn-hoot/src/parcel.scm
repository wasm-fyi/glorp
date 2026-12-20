(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-instructions (make-vector 9 0))
(define p-stack-state (make-vector 9 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-query-id 0))
      (let iterate ()
        (when (< p-query-id 42)
          (vector-set! p-instructions 0 0)
          (vector-set! p-instructions 1 1)
          (vector-set! p-instructions 2 (+ 4 (remainder p-query-id 2)))
          (vector-set! p-instructions 3 2)
          (vector-set! p-instructions 4 3)
          (vector-set! p-instructions 5 (- 5 (remainder p-query-id 2)))
          (vector-set! p-instructions 6 (+ 4 (remainder (quotient p-query-id 2) 2)))
          (vector-set! p-instructions 7 6)
          (vector-set! p-instructions 8 (+ 6 (remainder p-query-id 2)))
          (let ((p-row 0))
            (let ((p-matches 0))
              (let ((p-nulls 0))
                (let iterate ()
                  (when (< p-row 4096)
                    (let ((p-index 0))
                      (let ((p-depth 0))
                        (let iterate ()
                          (when (< p-index 9)
                            (let ((p-opcode (vector-ref p-instructions p-index)))
                              (if (< p-opcode 4)
                                  (begin
                                    (let ((p-sample (remainder (+ (+ (* p-row (+ 53 (* p-opcode 11))) (* (quotient p-row 19) 17)) (* p-query-id 23)) 251)))
                                      (let ((p-missing (remainder (+ (* p-row (+ 31 (* p-opcode 4))) (* p-query-id 13)) 37)))
                                        (let ((p-limit (+ 61 (remainder (+ (* p-query-id 11) (* p-opcode 31)) 119))))
                                          (let ((p-value 2))
                                            (if (> p-missing 4)
                                                (begin
                                                  (set! p-value 0)
                                                  (if (> p-sample p-limit)
                                                      (begin
                                                        (set! p-value 1))
                                                      (begin
                                                        #f)))
                                                (begin
                                                  #f))
                                            (vector-set! p-stack-state p-depth p-value)
                                            (set! p-depth (+ p-depth 1)))))))
                                  (begin
                                    (if (< p-opcode 6)
                                        (begin
                                          (let ((p-left (vector-ref p-stack-state (- p-depth 2))))
                                            (let ((p-right (vector-ref p-stack-state (- p-depth 1))))
                                              (let ((p-value 2))
                                                (if (= p-opcode 4)
                                                    (begin
                                                      (if (or (= p-left 0) (= p-right 0))
                                                          (begin
                                                            (set! p-value 0))
                                                          (begin
                                                            (if (and (= p-left 1) (= p-right 1))
                                                                (begin
                                                                  (set! p-value 1))
                                                                (begin
                                                                  #f)))))
                                                    (begin
                                                      (if (or (= p-left 1) (= p-right 1))
                                                          (begin
                                                            (set! p-value 1))
                                                          (begin
                                                            (if (and (= p-left 0) (= p-right 0))
                                                                (begin
                                                                  (set! p-value 0))
                                                                (begin
                                                                  #f))))))
                                                (set! p-depth (- p-depth 1))
                                                (vector-set! p-stack-state (- p-depth 1) p-value)))))
                                        (begin
                                          (if (= p-opcode 6)
                                              (begin
                                                (let ((p-value (vector-ref p-stack-state (- p-depth 1))))
                                                  (if (< p-value 2)
                                                      (begin
                                                        (vector-set! p-stack-state (- p-depth 1) (- 1 p-value)))
                                                      (begin
                                                        #f))))
                                              (begin
                                                (let ((p-value (vector-ref p-stack-state (- p-depth 1))))
                                                  (if (= p-value 2)
                                                      (begin
                                                        (vector-set! p-stack-state (- p-depth 1) 0))
                                                      (begin
                                                        #f)))))))))
                              (let ((p-observed (vector-ref p-stack-state 0)))
                                (if (= p-index 8)
                                    (begin
                                      (if (= p-observed 1)
                                          (begin
                                            (set! p-matches (+ p-matches 1))
                                            (set! p-digest (p-mix p-digest p-row)))
                                          (begin
                                            (if (= p-observed 2)
                                                (begin
                                                  (set! p-nulls (+ p-nulls 1)))
                                                (begin
                                                  #f)))))
                                    (begin
                                      #f))
                                (set! p-index (+ p-index 1))))
                            (iterate)))
                        (set! p-row (+ p-row 1))))
                    (iterate)))
                (set! p-digest (p-mix p-digest p-matches))
                (set! p-digest (p-mix p-digest p-nulls))
                (set! p-query-id (+ p-query-id 1)))))
          (iterate)))
      p-digest)))

(p-benchmark)
