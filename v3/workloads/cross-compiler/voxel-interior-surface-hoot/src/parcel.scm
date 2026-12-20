(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-voxels (make-vector 13824 0))
(define p-accessible (make-vector 13824 0))
(define p-queue (make-vector 13824 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-part 0))
      (let iterate ()
        (when (< p-part 24)
          (let ((p-cell 0))
            (let iterate ()
              (when (< p-cell 13824)
                (let ((p-x (remainder p-cell 24)))
                  (let ((p-y (remainder (quotient p-cell 24) 24)))
                    (let ((p-z (quotient p-cell 576)))
                      (let ((p-ax (- p-x 11)))
                        (let ((p-ay (- p-y 11)))
                          (let ((p-az (- p-z 11)))
                            (let ((p-radius (+ (+ (* p-ax p-ax) (* p-ay p-ay)) (* p-az p-az))))
                              (let ((p-shell 0))
                                (if (and (>= p-radius (+ 31 (remainder p-part 11))) (< p-radius (+ 88 (remainder p-part 21))))
                                    (begin
                                      (set! p-shell 1))
                                    (begin
                                      #f))
                                (if (and (< (remainder (+ (+ (+ (* p-x 31) (* p-y 19)) (* p-z 37)) (* p-part 13)) 97) 5) (< p-radius 133))
                                    (begin
                                      (set! p-shell 1))
                                    (begin
                                      #f))
                                (if (and (= (remainder (+ p-x p-part) 7) 0) (= (remainder (+ p-y (* 2 p-part)) 5) 0))
                                    (begin
                                      (set! p-shell 0))
                                    (begin
                                      #f))
                                (vector-set! p-voxels p-cell p-shell)
                                (vector-set! p-accessible p-cell 0)
                                (set! p-cell (+ p-cell 1))))))))))
                (iterate)))
            (let ((p-read-index 0))
              (let ((p-write-index 1))
                (vector-set! p-accessible 0 1)
                (vector-set! p-queue 0 0)
                (let ((p-sides 0))
                  (let iterate ()
                    (when (< p-read-index p-write-index)
                      (set! p-cell (vector-ref p-queue p-read-index))
                      (let ((p-x (remainder p-cell 24)))
                        (let ((p-y (remainder (quotient p-cell 24) 24)))
                          (let ((p-z (quotient p-cell 576)))
                            (let ((p-direction 0))
                              (let iterate ()
                                (when (< p-direction 6)
                                  (let ((p-neighbor p-cell))
                                    (if (and (= p-direction 0) (> p-x 0))
                                        (begin
                                          (set! p-neighbor (- p-cell 1)))
                                        (begin
                                          (if (and (= p-direction 1) (< p-x 23))
                                              (begin
                                                (set! p-neighbor (+ p-cell 1)))
                                              (begin
                                                (if (and (= p-direction 2) (> p-y 0))
                                                    (begin
                                                      (set! p-neighbor (- p-cell 24)))
                                                    (begin
                                                      (if (and (= p-direction 3) (< p-y 23))
                                                          (begin
                                                            (set! p-neighbor (+ p-cell 24)))
                                                          (begin
                                                            (if (and (= p-direction 4) (> p-z 0))
                                                                (begin
                                                                  (set! p-neighbor (- p-cell 576)))
                                                                (begin
                                                                  (if (and (= p-direction 5) (< p-z 23))
                                                                      (begin
                                                                        (set! p-neighbor (+ p-cell 576)))
                                                                      (begin
                                                                        #f))))))))))))
                                    (if (= (vector-ref p-voxels p-neighbor) 1)
                                        (begin
                                          (set! p-sides (+ p-sides 1)))
                                        (begin
                                          (if (= (vector-ref p-accessible p-neighbor) 0)
                                              (begin
                                                (vector-set! p-accessible p-neighbor 1)
                                                (vector-set! p-queue p-write-index p-neighbor)
                                                (set! p-write-index (+ p-write-index 1)))
                                              (begin
                                                #f))))
                                    (set! p-direction (+ p-direction 1)))
                                  (iterate)))
                              (set! p-read-index (+ p-read-index 1))))))
                      (iterate)))
                  (let ((p-enclosed 0))
                    (set! p-cell 0)
                    (let iterate ()
                      (when (< p-cell 13824)
                        (if (and (= (vector-ref p-voxels p-cell) 0) (= (vector-ref p-accessible p-cell) 0))
                            (begin
                              (set! p-enclosed (+ p-enclosed 1)))
                            (begin
                              #f))
                        (set! p-cell (+ p-cell 1))
                        (iterate)))
                    (set! p-digest (p-mix p-digest p-sides))
                    (set! p-digest (p-mix p-digest p-write-index))
                    (set! p-digest (p-mix p-digest p-enclosed))
                    (set! p-part (+ p-part 1)))))))
          (iterate)))
      p-digest)))

(p-benchmark)
