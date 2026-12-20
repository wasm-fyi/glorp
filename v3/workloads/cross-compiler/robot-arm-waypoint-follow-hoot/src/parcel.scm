(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))


(define (p-arm-sine p-angle)
  (let ((p-q (remainder (+ p-angle 72) 24)))
    (let ((p-sign 1))
      (if (>= p-q 12)
          (begin
            (set! p-q (- p-q 12))
            (set! p-sign (- 1)))
          (begin
            #f))
      (if (> p-q 6)
          (begin
            (set! p-q (- 12 p-q)))
          (begin
            #f))
      (let ((p-y 0))
        (if (= p-q 1)
            (begin
              (set! p-y 265))
            (begin
              (if (= p-q 2)
                  (begin
                    (set! p-y 512))
                  (begin
                    (if (= p-q 3)
                        (begin
                          (set! p-y 724))
                        (begin
                          (if (= p-q 4)
                              (begin
                                (set! p-y 887))
                              (begin
                                (if (= p-q 5)
                                    (begin
                                      (set! p-y 989))
                                    (begin
                                      (if (= p-q 6)
                                          (begin
                                            (set! p-y 1024))
                                          (begin
                                            #f))))))))))))
        (* p-sign p-y)))))

(define (p-arm-error p-first p-second p-last p-x p-y)
  (let ((p-a1 p-first))
    (let ((p-a2 (+ p-first p-second)))
      (let ((p-a3 (+ (+ p-first p-second) p-last)))
        (let ((p-dx (- (quotient (+ (+ (* (p-arm-sine (+ p-a1 6)) 83) (* (p-arm-sine (+ p-a2 6)) 61)) (* (p-arm-sine (+ p-a3 6)) 43)) 1024) p-x)))
          (let ((p-dy (- (quotient (+ (+ (* (p-arm-sine p-a1) 83) (* (p-arm-sine p-a2) 61)) (* (p-arm-sine p-a3) 43)) 1024) p-y)))
            (+ (* p-dx p-dx) (* p-dy p-dy))))))))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-cell 0))
      (let iterate ()
        (when (< p-cell 34)
          (let ((p-a 0))
            (let ((p-b 0))
              (let ((p-c 0))
                (let ((p-waypoint 0))
                  (let iterate ()
                    (when (< p-waypoint 160)
                      (let ((p-x (- (remainder (+ (+ (* p-waypoint 71) (* (quotient p-waypoint 17) 19)) (* p-cell 83)) 273) 136)))
                        (let ((p-y (- (remainder (+ (+ (* p-waypoint 119) (* (quotient p-waypoint 11) 31)) (* p-cell 53)) 273) 136)))
                          (let ((p-error-value (p-arm-error p-a p-b p-c p-x p-y)))
                            (let ((p-trial 0))
                              (let iterate ()
                                (when (< p-trial 9)
                                  (let ((p-candidate 0))
                                    (let ((p-winner 0))
                                      (let ((p-best p-error-value))
                                        (let iterate ()
                                          (when (< p-candidate 6)
                                            (let ((p-direction 1))
                                              (if (= (remainder p-candidate 2) 0)
                                                  (begin
                                                    (set! p-direction (- 1)))
                                                  (begin
                                                    #f))
                                              (let ((p-aa p-a))
                                                (let ((p-bb p-b))
                                                  (let ((p-cc p-c))
                                                    (if (< p-candidate 2)
                                                        (begin
                                                          (set! p-aa (+ p-a p-direction)))
                                                        (begin
                                                          (if (< p-candidate 4)
                                                              (begin
                                                                (set! p-bb (+ p-b p-direction)))
                                                              (begin
                                                                (set! p-cc (+ p-c p-direction))))))
                                                    (let ((p-score (+ (p-arm-error p-aa p-bb p-cc p-x p-y) 1)))
                                                      (if (< p-score p-best)
                                                          (begin
                                                            (set! p-best p-score)
                                                            (set! p-winner (+ p-candidate 1)))
                                                          (begin
                                                            #f))
                                                      (set! p-candidate (+ p-candidate 1)))))))
                                            (iterate)))
                                        (if (> p-winner 0)
                                            (begin
                                              (let ((p-adjustment 1))
                                                (if (= (remainder p-winner 2) 1)
                                                    (begin
                                                      (set! p-adjustment (- 1)))
                                                    (begin
                                                      #f))
                                                (if (<= p-winner 2)
                                                    (begin
                                                      (set! p-a (remainder (+ (+ p-a 24) p-adjustment) 24)))
                                                    (begin
                                                      (if (<= p-winner 4)
                                                          (begin
                                                            (set! p-b (remainder (+ (+ p-b 24) p-adjustment) 24)))
                                                          (begin
                                                            (set! p-c (remainder (+ (+ p-c 24) p-adjustment) 24))))))
                                                (set! p-error-value (- p-best 1))))
                                            (begin
                                              (set! p-trial 9)))
                                        (set! p-trial (+ p-trial 1)))))
                                  (iterate)))
                              (set! p-digest (p-mix p-digest (+ (+ (* p-a 576) (* p-b 24)) p-c)))
                              (set! p-digest (p-mix p-digest p-error-value))
                              (set! p-waypoint (+ p-waypoint 1))))))
                      (iterate)))
                  (set! p-cell (+ p-cell 1))))))
          (iterate)))
      p-digest)))

(p-benchmark)
