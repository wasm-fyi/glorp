(import (scheme base))

(define p-remaining (make-vector 384 0))
(define p-due (make-vector 384 0))

(define (p-benchmark)
  (let ((p-issued 0))
    (let ((p-completed 0))
      (let ((p-expired 0))
        (let ((p-digest 17))
          (let ((p-tick 0))
            (let step ()
              (when (< p-tick 980)
                (if (and (< p-tick 900) (< (remainder p-tick 7) 2))
                    (begin
                      (let ((p-bursts (if (< (remainder p-tick 47) 4) 2 1)))
                        (let ((p-lane 0))
                          (let step ()
                            (when (< p-lane p-bursts)
                              (vector-set! p-remaining p-issued (+ 1 (remainder (+ (* p-tick 13) (* p-lane 3)) 7)))
                              (vector-set! p-due p-issued (+ (+ p-tick 5) (remainder (+ (* p-tick 17) (* p-lane 11)) 46)))
                              (set! p-issued (+ p-issued 1))
                              (set! p-lane (+ p-lane 1))
                              (step))))))
                    (begin
                      #f))
                (let ((p-job (- 1)))
                  (let ((p-i 0))
                    (let step ()
                      (when (< p-i p-issued)
                        (if (> (vector-ref p-remaining p-i) 0)
                            (begin
                              (if (< (vector-ref p-due p-i) p-tick)
                                  (begin
                                    (vector-set! p-remaining p-i 0)
                                    (set! p-expired (+ p-expired 1)))
                                  (begin
                                    (if (or (< p-job 0) (< (vector-ref p-due p-i) (vector-ref p-due p-job)))
                                        (begin
                                          (set! p-job p-i))
                                        (begin
                                          #f)))))
                            (begin
                              #f))
                        (set! p-i (+ p-i 1))
                        (step))))
                  (if (>= p-job 0)
                      (begin
                        (vector-set! p-remaining p-job (- (vector-ref p-remaining p-job) 1))
                        (if (= (vector-ref p-remaining p-job) 0)
                            (begin
                              (set! p-completed (+ p-completed 1))
                              (set! p-digest (remainder (+ (+ (* p-digest 31) (* p-job 13)) p-tick) 16777213)))
                            (begin
                              #f)))
                      (begin
                        #f)))
                (set! p-tick (+ p-tick 1))
                (step))))
          (remainder (+ (+ (* p-digest 31) (* p-completed 17)) (* p-expired 43)) 16777213))))))

(p-benchmark)
