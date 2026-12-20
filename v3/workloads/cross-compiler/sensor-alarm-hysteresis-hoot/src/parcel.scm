(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-calibration (make-vector 64 0))
(define p-filtered (make-vector 64 0))
(define p-state-at (make-vector 64 0))
(define p-persistence (make-vector 64 0))
(define p-faults (make-vector 64 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-installation 0))
      (let iterate ()
        (when (< p-installation 28)
          (let ((p-station 0))
            (let iterate ()
              (when (< p-station 64)
                (vector-set! p-calibration p-station (+ 100 (remainder (+ (* p-station 97) (* p-installation 71)) 281)))
                (vector-set! p-filtered p-station (vector-ref p-calibration p-station))
                (vector-set! p-state-at p-station 0)
                (vector-set! p-persistence p-station 0)
                (vector-set! p-faults p-station 0)
                (set! p-station (+ p-station 1))
                (iterate)))
            (let ((p-t 0))
              (let iterate ()
                (when (< p-t 768)
                  (set! p-station 0)
                  (let iterate ()
                    (when (< p-station 64)
                      (let ((p-phase (remainder (+ (+ (* p-t 17) (* p-station 31)) (* p-installation 71)) 157)))
                        (let ((p-signal (- (+ (vector-ref p-calibration p-station) (remainder (+ (+ (* p-t 71) (* (quotient p-t 27) 19)) (* p-station 31)) 67)) 31)))
                          (if (> p-phase 91)
                              (begin
                                (set! p-signal (+ (+ p-signal 81) (remainder (+ (* p-phase 13) (* p-station 17)) 61))))
                              (begin
                                #f))
                          (if (< (remainder (+ (+ (* p-station 47) (* p-installation 37)) (* p-t 31)) 87) 3)
                              (begin
                                (vector-set! p-faults p-station (+ (vector-ref p-faults p-station) 1)))
                              (begin
                                (let ((p-smoothed (quotient (+ (* (vector-ref p-filtered p-station) 3) p-signal) 4)))
                                  (vector-set! p-filtered p-station p-smoothed)
                                  (let ((p-state (vector-ref p-state-at p-station)))
                                    (let ((p-goal-state p-state))
                                      (let ((p-center (vector-ref p-calibration p-station)))
                                        (if (and (= p-state 0) (>= p-smoothed (+ p-center 62)))
                                            (begin
                                              (set! p-goal-state 1))
                                            (begin
                                              (if (and (= p-state 1) (>= p-smoothed (+ p-center 94)))
                                                  (begin
                                                    (set! p-goal-state 2))
                                                  (begin
                                                    (if (and (= p-state 2) (< p-smoothed (+ p-center 75)))
                                                        (begin
                                                          (set! p-goal-state 1))
                                                        (begin
                                                          (if (and (= p-state 1) (< p-smoothed (+ p-center 45)))
                                                              (begin
                                                                (set! p-goal-state 0))
                                                              (begin
                                                                #f))))))))
                                        (if (not (= p-state p-goal-state))
                                            (begin
                                              (let ((p-timer (+ (vector-ref p-persistence p-station) 1)))
                                                (vector-set! p-persistence p-station p-timer)
                                                (if (>= p-timer (+ 2 (remainder p-station 5)))
                                                    (begin
                                                      (vector-set! p-state-at p-station p-goal-state)
                                                      (vector-set! p-persistence p-station 0)
                                                      (set! p-digest (p-mix p-digest (+ (+ (* 192 p-t) (* 3 p-station)) p-goal-state))))
                                                    (begin
                                                      #f))))
                                            (begin
                                              (vector-set! p-persistence p-station 0)))))))))
                          (set! p-station (+ p-station 1))))
                      (iterate)))
                  (set! p-t (+ p-t 1))
                  (iterate)))
              (set! p-station 0)
              (let iterate ()
                (when (< p-station 64)
                  (set! p-digest (p-mix p-digest (vector-ref p-faults p-station)))
                  (set! p-digest (p-mix p-digest (vector-ref p-filtered p-station)))
                  (set! p-station (+ p-station 1))
                  (iterate)))
              (set! p-installation (+ p-installation 1))))
          (iterate)))
      p-digest)))

(p-benchmark)
