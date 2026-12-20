(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-node-a (make-vector 768 0))
(define p-node-b (make-vector 768 0))
(define p-gate-kind (make-vector 768 0))
(define p-levels (make-vector 768 0))
(define p-previous (make-vector 768 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-board 0))
      (let iterate ()
        (when (< p-board 24)
          (let ((p-node-id 0))
            (let iterate ()
              (when (< p-node-id 768)
                (vector-set! p-previous p-node-id 2)
                (if (>= p-node-id 32)
                    (begin
                      (vector-set! p-node-a p-node-id (remainder (+ (+ (* p-node-id 17) (* (quotient p-node-id 31) 73)) (* p-board 19)) p-node-id))
                      (vector-set! p-node-b p-node-id (remainder (+ (+ (* p-node-id 71) (* (quotient p-node-id 17) 31)) (* p-board 43)) p-node-id))
                      (vector-set! p-gate-kind p-node-id (remainder (+ (* p-node-id 17) (* p-board 13)) 5)))
                    (begin
                      #f))
                (set! p-node-id (+ p-node-id 1))
                (iterate)))
            (let ((p-pattern 0))
              (let iterate ()
                (when (< p-pattern 96)
                  (set! p-node-id 0)
                  (let iterate ()
                    (when (< p-node-id 32)
                      (let ((p-seed (remainder (+ (+ (* p-node-id 13) (* p-pattern (+ 31 (remainder p-node-id 7)))) (* p-board 19)) 43)))
                        (vector-set! p-levels p-node-id (remainder p-seed 2))
                        (if (< p-seed 7)
                            (begin
                              (vector-set! p-levels p-node-id 2))
                            (begin
                              #f))
                        (set! p-node-id (+ p-node-id 1)))
                      (iterate)))
                  (let iterate ()
                    (when (< p-node-id 768)
                      (let ((p-i (vector-ref p-node-a p-node-id)))
                        (let ((p-j (vector-ref p-node-b p-node-id)))
                          (let ((p-a (vector-ref p-levels p-i)))
                            (let ((p-b (vector-ref p-levels p-j)))
                              (let ((p-op (vector-ref p-gate-kind p-node-id)))
                                (let ((p-value 2))
                                  (if (= p-op 0)
                                      (begin
                                        (if (or (= p-a 0) (= p-b 0))
                                            (begin
                                              (set! p-value 0))
                                            (begin
                                              (if (and (= p-a 1) (= p-b 1))
                                                  (begin
                                                    (set! p-value 1))
                                                  (begin
                                                    #f)))))
                                      (begin
                                        (if (= p-op 1)
                                            (begin
                                              (if (or (= p-a 1) (= p-b 1))
                                                  (begin
                                                    (set! p-value 1))
                                                  (begin
                                                    (if (and (= p-a 0) (= p-b 0))
                                                        (begin
                                                          (set! p-value 0))
                                                        (begin
                                                          #f)))))
                                            (begin
                                              (if (= p-op 2)
                                                  (begin
                                                    (if (and (< p-a 2) (< p-b 2))
                                                        (begin
                                                          (set! p-value (remainder (+ p-a p-b) 2)))
                                                        (begin
                                                          #f)))
                                                  (begin
                                                    (if (= p-op 3)
                                                        (begin
                                                          (if (< p-a 2)
                                                              (begin
                                                                (set! p-value (- 1 p-a)))
                                                              (begin
                                                                #f)))
                                                        (begin
                                                          (if (= p-a p-b)
                                                              (begin
                                                                (set! p-value p-a))
                                                              (begin
                                                                #f))))))))))
                                  (vector-set! p-levels p-node-id p-value)
                                  (if (and (>= p-node-id 704) (not (= p-value (vector-ref p-previous p-node-id))))
                                      (begin
                                        (set! p-digest (p-mix p-digest (+ (* p-node-id 3) p-value))))
                                      (begin
                                        #f))
                                  (vector-set! p-previous p-node-id p-value)
                                  (set! p-node-id (+ p-node-id 1))))))))
                      (iterate)))
                  (set! p-digest (p-mix p-digest p-pattern))
                  (set! p-pattern (+ p-pattern 1))
                  (iterate)))
              (set! p-board (+ p-board 1))))
          (iterate)))
      p-digest)))

(p-benchmark)
