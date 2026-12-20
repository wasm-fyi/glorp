(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-pool (make-vector 48 0))
(define p-previous-release (make-vector 48 0))
(define p-capacity (make-vector 48 0))
(define p-irrigation-shortfall (make-vector 48 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-basin 0))
      (let iterate ()
        (when (< p-basin 24)
          (let ((p-station 0))
            (let iterate ()
              (when (< p-station 48)
                (vector-set! p-capacity p-station (+ 11000 (remainder (+ (* p-station 1717) (* p-basin 1277)) 27001)))
                (vector-set! p-pool p-station (quotient (* (vector-ref p-capacity p-station) 2) 3))
                (vector-set! p-previous-release p-station 0)
                (vector-set! p-irrigation-shortfall p-station 0)
                (set! p-station (+ p-station 1))
                (iterate)))
            (let ((p-day 0))
              (let iterate ()
                (when (< p-day 365)
                  (let ((p-upstream 0))
                    (let ((p-storm-cycle (remainder (+ (+ (* p-day 13) (quotient p-day 17)) (* p-basin 31)) 97)))
                      (let ((p-energy 0))
                        (let ((p-overflow 0))
                          (set! p-station 0)
                          (let iterate ()
                            (when (< p-station 48)
                              (let ((p-inflow (remainder (+ (+ (* p-day 151) (* p-station 83)) (* p-basin 47)) 989)))
                                (if (and (> p-storm-cycle 78) (< (remainder (+ (* p-station 19) (* p-day 7)) 39) 23))
                                    (begin
                                      (set! p-inflow (+ (+ p-inflow 1017) (* p-storm-cycle 43))))
                                    (begin
                                      #f))
                                (let ((p-demand (+ 850 (remainder (+ (+ (* p-station 59) (* p-basin 173)) (* p-day 23)) 2400))))
                                  (let ((p-stored (+ (+ (vector-ref p-pool p-station) p-upstream) p-inflow)))
                                    (let ((p-reserve (quotient (vector-ref p-capacity p-station) 7)))
                                      (let ((p-target (+ (quotient (- p-stored p-reserve) 6) (* (remainder p-station 11) 73))))
                                        (let ((p-release p-target))
                                          (let ((p-ramp (+ 230 (remainder (+ (* p-station 17) (* p-basin 7)) 200))))
                                            (if (> p-release (+ (vector-ref p-previous-release p-station) p-ramp))
                                                (begin
                                                  (set! p-release (+ (vector-ref p-previous-release p-station) p-ramp)))
                                                (begin
                                                  #f))
                                            (if (< p-release (- (vector-ref p-previous-release p-station) p-ramp))
                                                (begin
                                                  (set! p-release (- (vector-ref p-previous-release p-station) p-ramp)))
                                                (begin
                                                  #f))
                                            (if (< p-release 0)
                                                (begin
                                                  (set! p-release 0))
                                                (begin
                                                  #f))
                                            (if (> p-release p-stored)
                                                (begin
                                                  (set! p-release p-stored))
                                                (begin
                                                  #f))
                                            (if (> p-release 3460)
                                                (begin
                                                  (set! p-release 3460))
                                                (begin
                                                  #f))
                                            (let ((p-remaining (- p-stored p-release)))
                                              (let ((p-spill 0))
                                                (if (> p-remaining (vector-ref p-capacity p-station))
                                                    (begin
                                                      (set! p-spill (- p-remaining (vector-ref p-capacity p-station)))
                                                      (set! p-remaining (vector-ref p-capacity p-station)))
                                                    (begin
                                                      #f))
                                                (let ((p-supply (+ p-release p-spill)))
                                                  (if (< p-supply p-demand)
                                                      (begin
                                                        (vector-set! p-irrigation-shortfall p-station (- (+ (vector-ref p-irrigation-shortfall p-station) p-demand) p-supply)))
                                                      (begin
                                                        #f))
                                                  (let ((p-allocation p-demand))
                                                    (if (> p-allocation (quotient p-supply 3))
                                                        (begin
                                                          (set! p-allocation (quotient p-supply 3)))
                                                        (begin
                                                          #f))
                                                    (set! p-upstream (- p-supply p-allocation))
                                                    (set! p-energy (+ p-energy (* p-release (+ 12 (quotient p-remaining 1024)))))
                                                    (set! p-overflow (+ p-overflow p-spill))
                                                    (vector-set! p-pool p-station p-remaining)
                                                    (vector-set! p-previous-release p-station p-release)
                                                    (set! p-station (+ p-station 1)))))))))))))
                              (iterate)))
                          (set! p-digest (p-mix p-digest p-energy))
                          (set! p-digest (p-mix p-digest p-overflow))
                          (set! p-day (+ p-day 1))))))
                  (iterate)))
              (set! p-station 0)
              (let iterate ()
                (when (< p-station 48)
                  (set! p-digest (p-mix p-digest (vector-ref p-pool p-station)))
                  (set! p-digest (p-mix p-digest (vector-ref p-irrigation-shortfall p-station)))
                  (set! p-station (+ p-station 1))
                  (iterate)))
              (set! p-basin (+ p-basin 1))))
          (iterate)))
      p-digest)))

(p-benchmark)
