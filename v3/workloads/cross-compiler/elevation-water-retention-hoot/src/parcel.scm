(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-heights (make-vector 1792 0))
(define p-levels (make-vector 1792 0))
(define p-heap-cell (make-vector 1792 0))
(define p-heap-level (make-vector 1792 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-storm 0))
      (let iterate ()
        (when (< p-storm 16)
          (let ((p-used 0))
            (let ((p-cell 0))
              (let iterate ()
                (when (< p-cell 1792)
                  (let ((p-x (remainder p-cell 56)))
                    (let ((p-y (quotient p-cell 56)))
                      (let ((p-height (+ 30 (remainder (+ (+ (* p-x 37) (* p-y 19)) (* p-storm 31)) 35))))
                        (set! p-height (+ p-height (remainder (+ (* (* (quotient p-x 7) (quotient p-y 5)) 19) (* p-storm 13)) 107)))
                        (vector-set! p-heights p-cell p-height)
                        (vector-set! p-levels p-cell 0)
                        (if (or (= p-x 0) (= p-x 55) (= p-y 0) (= p-y 31))
                            (begin
                              (vector-set! p-levels p-cell p-height)
                              (let ((p-slot p-used))
                                (let ((p-sorting 1))
                                  (let iterate ()
                                    (when (and (> p-slot 0) (> p-sorting 0))
                                      (let ((p-parent (quotient (- p-slot 1) 2)))
                                        (if (> (vector-ref p-heap-level p-parent) p-height)
                                            (begin
                                              (vector-set! p-heap-level p-slot (vector-ref p-heap-level p-parent))
                                              (vector-set! p-heap-cell p-slot (vector-ref p-heap-cell p-parent))
                                              (set! p-slot p-parent))
                                            (begin
                                              (set! p-sorting 0))))
                                      (iterate)))
                                  (vector-set! p-heap-level p-slot p-height)
                                  (vector-set! p-heap-cell p-slot p-cell)
                                  (set! p-used (+ p-used 1)))))
                            (begin
                              #f))
                        (set! p-cell (+ p-cell 1)))))
                  (iterate)))
              (let iterate ()
                (when (> p-used 0)
                  (set! p-cell (vector-ref p-heap-cell 0))
                  (let ((p-height (vector-ref p-heap-level 0)))
                    (set! p-used (- p-used 1))
                    (let ((p-replacement (vector-ref p-heap-cell p-used)))
                      (let ((p-priority (vector-ref p-heap-level p-used)))
                        (let ((p-slot 0))
                          (let ((p-sorting 1))
                            (let iterate ()
                              (when (> p-sorting 0)
                                (let ((p-child (+ (* p-slot 2) 1)))
                                  (if (>= p-child p-used)
                                      (begin
                                        (set! p-sorting 0))
                                      (begin
                                        (if (< (+ p-child 1) p-used)
                                            (begin
                                              (if (< (vector-ref p-heap-level (+ p-child 1)) (vector-ref p-heap-level p-child))
                                                  (begin
                                                    (set! p-child (+ p-child 1)))
                                                  (begin
                                                    #f)))
                                            (begin
                                              #f))
                                        (if (< (vector-ref p-heap-level p-child) p-priority)
                                            (begin
                                              (vector-set! p-heap-level p-slot (vector-ref p-heap-level p-child))
                                              (vector-set! p-heap-cell p-slot (vector-ref p-heap-cell p-child))
                                              (set! p-slot p-child))
                                            (begin
                                              (set! p-sorting 0))))))
                                (iterate)))
                            (vector-set! p-heap-level p-slot p-priority)
                            (vector-set! p-heap-cell p-slot p-replacement)
                            (let ((p-direction 0))
                              (let iterate ()
                                (when (< p-direction 4)
                                  (let ((p-neighbor p-cell))
                                    (if (and (= p-direction 0) (> (remainder p-cell 56) 0))
                                        (begin
                                          (set! p-neighbor (- p-cell 1)))
                                        (begin
                                          (if (and (= p-direction 1) (< (remainder p-cell 56) 55))
                                              (begin
                                                (set! p-neighbor (+ p-cell 1)))
                                              (begin
                                                (if (and (= p-direction 2) (>= p-cell 56))
                                                    (begin
                                                      (set! p-neighbor (- p-cell 56)))
                                                    (begin
                                                      (if (and (= p-direction 3) (< p-cell 1736))
                                                          (begin
                                                            (set! p-neighbor (+ p-cell 56)))
                                                          (begin
                                                            #f))))))))
                                    (if (= (vector-ref p-levels p-neighbor) 0)
                                        (begin
                                          (let ((p-cap (vector-ref p-heights p-neighbor)))
                                            (if (< p-cap p-height)
                                                (begin
                                                  (set! p-cap p-height))
                                                (begin
                                                  #f))
                                            (vector-set! p-levels p-neighbor p-cap)
                                            (set! p-slot p-used)
                                            (set! p-sorting 1)
                                            (let iterate ()
                                              (when (and (> p-slot 0) (> p-sorting 0))
                                                (let ((p-parent (quotient (- p-slot 1) 2)))
                                                  (if (> (vector-ref p-heap-level p-parent) p-cap)
                                                      (begin
                                                        (vector-set! p-heap-level p-slot (vector-ref p-heap-level p-parent))
                                                        (vector-set! p-heap-cell p-slot (vector-ref p-heap-cell p-parent))
                                                        (set! p-slot p-parent))
                                                      (begin
                                                        (set! p-sorting 0))))
                                                (iterate)))
                                            (vector-set! p-heap-level p-slot p-cap)
                                            (vector-set! p-heap-cell p-slot p-neighbor)
                                            (set! p-used (+ p-used 1))))
                                        (begin
                                          #f))
                                    (set! p-direction (+ p-direction 1)))
                                  (iterate)))))))))
                  (iterate)))
              (set! p-cell 0)
              (let iterate ()
                (when (< p-cell 1792)
                  (set! p-digest (p-mix p-digest (- (vector-ref p-levels p-cell) (vector-ref p-heights p-cell))))
                  (set! p-cell (+ p-cell 1))
                  (iterate)))
              (set! p-storm (+ p-storm 1))))
          (iterate)))
      p-digest)))

(p-benchmark)
