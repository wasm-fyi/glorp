(import (scheme base))

(define p-endpoints (make-vector 1920 0))

(define (p-clip p-x0 p-y0 p-x1 p-y1)
  (call-with-current-continuation (lambda (finish)
    (let ((p-dx (- p-x1 p-x0)))
      (let ((p-dy (- p-y1 p-y0)))
        (let ((p-lower-n 0))
          (let ((p-lower-d 1))
            (let ((p-upper-n 1))
              (let ((p-upper-d 1))
                (let ((p-edge 0))
                  (let step ()
                    (when (< p-edge 4)
                      (call-with-current-continuation (lambda (next-step)
                        (let ((p-direction 0))
                          (let ((p-capacity 0))
                            (if (= p-edge 0)
                                (begin
                                  (set! p-direction (- p-dx))
                                  (set! p-capacity p-x0))
                                (begin
                                  (if (= p-edge 1)
                                      (begin
                                        (set! p-direction p-dx)
                                        (set! p-capacity (- 191 p-x0)))
                                      (begin
                                        (if (= p-edge 2)
                                            (begin
                                              (set! p-direction (- p-dy))
                                              (set! p-capacity p-y0))
                                            (begin
                                              (set! p-direction p-dy)
                                              (set! p-capacity (- 127 p-y0))))))))
                            (if (= p-direction 0)
                                (begin
                                  (if (< p-capacity 0)
                                      (begin
                                        (finish 0))
                                      (begin
                                        #f))
                                  (next-step #f))
                                (begin
                                  #f))
                            (if (< p-direction 0)
                                (begin
                                  (let ((p-divisor (- p-direction)))
                                    (let ((p-numerator (- p-capacity)))
                                      (if (> (* p-numerator p-lower-d) (* p-lower-n p-divisor))
                                          (begin
                                            (set! p-lower-n p-numerator)
                                            (set! p-lower-d p-divisor))
                                          (begin
                                            #f)))))
                                (begin
                                  (if (< (* p-capacity p-upper-d) (* p-upper-n p-direction))
                                      (begin
                                        (set! p-upper-n p-capacity)
                                        (set! p-upper-d p-direction))
                                      (begin
                                        #f))))))))
                      (set! p-edge (+ p-edge 1))
                      (step))))
                (if (> (* p-lower-n p-upper-d) (* p-upper-n p-lower-d))
                    (begin
                      (finish 0))
                    (begin
                      #f))
                (let ((p-ax (quotient (+ (* p-x0 p-lower-d) (* p-dx p-lower-n)) p-lower-d)))
                  (let ((p-ay (quotient (+ (* p-y0 p-lower-d) (* p-dy p-lower-n)) p-lower-d)))
                    (let ((p-bx (quotient (+ (* p-x0 p-upper-d) (* p-dx p-upper-n)) p-upper-d)))
                      (let ((p-by (quotient (+ (* p-y0 p-upper-d) (* p-dy p-upper-n)) p-upper-d)))
                        (finish (+ (+ (+ (+ 1 (* 13 p-ax)) (* 17 p-ay)) (* 23 p-bx)) (* 31 p-by))))))))))))))))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-view 0))
      (let step ()
        (when (< p-view 63)
          (let ((p-line 0))
            (let step ()
              (when (< p-line (quotient 1920 4))
                (let ((p-offset (* p-line 4)))
                  (vector-set! p-endpoints p-offset (- (remainder (+ (+ (* p-line 61) (* p-view 17)) (* (quotient p-line 37) 11)) 339) 76))
                  (vector-set! p-endpoints (+ p-offset 1) (- (remainder (+ (* p-line 19) (* p-view 31)) 281) 70))
                  (vector-set! p-endpoints (+ p-offset 2) (- (remainder (+ (+ (* p-line 23) (* p-view 47)) (* (quotient p-line 17) 3)) 340) 75))
                  (vector-set! p-endpoints (+ p-offset 3) (- (remainder (+ (* p-line 53) (* p-view 11)) 278) 67)))
                (set! p-line (+ p-line 1))
                (step))))
          (let ((p-line 0))
            (let step ()
              (when (< p-line (quotient 1920 4))
                (let ((p-offset (* p-line 4)))
                  (let ((p-measured (p-clip (vector-ref p-endpoints p-offset) (vector-ref p-endpoints (+ p-offset 1)) (vector-ref p-endpoints (+ p-offset 2)) (vector-ref p-endpoints (+ p-offset 3)))))
                    (set! p-digest (remainder (+ (+ (* p-digest 31) p-measured) (remainder p-line 11)) 16777213))))
                (set! p-line (+ p-line 1))
                (step))))
          (set! p-view (+ p-view 1))
          (step))))
    p-digest))

(p-benchmark)
