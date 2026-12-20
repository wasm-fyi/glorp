(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-spectral (make-vector 576 0))
(define p-prefix-sum (make-vector 577 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-sweep 0))
      (let iterate ()
        (when (< p-sweep 32)
          (let ((p-beam 0))
            (let iterate ()
              (when (< p-beam 70)
                (vector-set! p-prefix-sum 0 0)
                (let ((p-bucket 0))
                  (let iterate ()
                    (when (< p-bucket 576)
                      (let ((p-energy (+ 12 (remainder (+ (+ (* p-bucket 131) (* p-beam 71)) (* (* (quotient p-bucket 17) p-sweep) 13)) 83))))
                        (let ((p-peak (+ (remainder (+ (* p-beam 29) (* p-sweep 43)) 539) 15)))
                          (let ((p-offset (- p-bucket p-peak)))
                            (if (< p-offset 0)
                                (begin
                                  (set! p-offset (- 0 p-offset)))
                                (begin
                                  #f))
                            (if (< p-offset 8)
                                (begin
                                  (set! p-energy (- (+ p-energy 340) (* p-offset 26))))
                                (begin
                                  #f))
                            (if (< (remainder (+ (+ (* p-bucket 19) (* p-beam 17)) (* p-sweep 13)) 113) 3)
                                (begin
                                  (set! p-energy (+ p-energy 72)))
                                (begin
                                  #f))
                            (vector-set! p-spectral p-bucket p-energy)
                            (vector-set! p-prefix-sum (+ p-bucket 1) (+ (vector-ref p-prefix-sum p-bucket) p-energy))
                            (set! p-bucket (+ p-bucket 1)))))
                      (iterate)))
                  (set! p-bucket 15)
                  (let ((p-in-cluster 0))
                    (let ((p-cluster-peak 0))
                      (let ((p-cluster-energy 0))
                        (let iterate ()
                          (when (< p-bucket 561)
                            (let ((p-window-sum (- (vector-ref p-prefix-sum (- p-bucket 2)) (vector-ref p-prefix-sum (- p-bucket 15)))))
                              (set! p-window-sum (- (+ p-window-sum (vector-ref p-prefix-sum (+ p-bucket 16))) (vector-ref p-prefix-sum (+ p-bucket 3))))
                              (let ((p-energy (vector-ref p-spectral p-bucket)))
                                (let ((p-signal-bin 0))
                                  (if (> (* p-energy 26) (* p-window-sum 3))
                                      (begin
                                        (set! p-signal-bin 1)
                                        (if (or (= p-in-cluster 0) (> p-energy p-cluster-energy))
                                            (begin
                                              (set! p-cluster-peak p-bucket)
                                              (set! p-cluster-energy p-energy))
                                            (begin
                                              #f))
                                        (set! p-in-cluster 1))
                                      (begin
                                        #f))
                                  (if (and (= p-signal-bin 0) (= p-in-cluster 1))
                                      (begin
                                        (set! p-digest (p-mix p-digest p-cluster-peak))
                                        (set! p-digest (p-mix p-digest p-cluster-energy))
                                        (set! p-in-cluster 0))
                                      (begin
                                        #f))
                                  (set! p-bucket (+ p-bucket 1)))))
                            (iterate)))
                        (if (= p-in-cluster 1)
                            (begin
                              (set! p-digest (p-mix p-digest p-cluster-peak))
                              (set! p-digest (p-mix p-digest p-cluster-energy)))
                            (begin
                              #f))
                        (set! p-digest (p-mix p-digest p-beam))
                        (set! p-beam (+ p-beam 1))))))
                (iterate)))
            (set! p-sweep (+ p-sweep 1)))
          (iterate)))
      p-digest)))

(p-benchmark)
