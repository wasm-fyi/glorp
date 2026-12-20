(import (scheme base))

(define p-seen (make-vector 768 0))
(define p-high (make-vector 16 0))

(define (p-benchmark)
  (let ((p-i 0))
    (let step ()
      (when (< p-i 768)
        (vector-set! p-seen p-i (- 1))
        (set! p-i (+ p-i 1))
        (step))))
  (let ((p-i 0))
    (let step ()
      (when (< p-i 16)
        (vector-set! p-high p-i (+ 65515 p-i))
        (set! p-i (+ p-i 1))
        (step))))
  (let ((p-digest 17))
    (let ((p-tick 0))
      (let step ()
        (when (< p-tick 4832)
          (let ((p-lane (remainder (+ (* p-tick 13) (quotient p-tick 21)) 16)))
            (let ((p-absolute (+ (+ 65500 (quotient p-tick 5)) p-lane)))
              (if (< (remainder p-tick 11) 3)
                  (begin
                    (set! p-absolute (- p-absolute (remainder (* p-tick 9) 55))))
                  (begin
                    #f))
              (let ((p-wire (remainder p-absolute 65536)))
                (let ((p-center (vector-ref p-high p-lane)))
                  (let ((p-offset (- (remainder (+ (- p-wire (remainder p-center 65536)) 98304) 65536) 32768)))
                    (let ((p-sequence (+ p-center p-offset)))
                      (let ((p-status 1))
                        (if (<= p-offset (- 48))
                            (begin
                              (set! p-status 3))
                            (begin
                              (let ((p-slot (+ (* p-lane 48) (remainder p-sequence 48))))
                                (if (= (vector-ref p-seen p-slot) p-sequence)
                                    (begin
                                      (set! p-status 2))
                                    (begin
                                      (vector-set! p-seen p-slot p-sequence)
                                      (if (> p-sequence p-center)
                                          (begin
                                            (vector-set! p-high p-lane p-sequence))
                                          (begin
                                            #f)))))))
                        (set! p-digest (remainder (+ (+ (+ (* p-digest 31) (* p-lane 3)) (* p-status 113)) (remainder p-wire 149)) 16777213)))))))))
          (set! p-tick (+ p-tick 1))
          (step))))
    p-digest))

(p-benchmark)
