(import (scheme base))

(define p-terrain (make-vector 2912 0))
(define p-cost (make-vector 2912 0))
(define p-forward (make-vector 2912 0))
(define p-backward (make-vector 2912 0))
(define p-bucketHead (make-vector 8192 0))

(define (p-unlink p-pixel p-rank)
  (let ((p-predecessor (vector-ref p-backward p-pixel)))
    (let ((p-successor (vector-ref p-forward p-pixel)))
      (if (>= p-predecessor 0)
          (begin
            (vector-set! p-forward p-predecessor p-successor))
          (begin
            (vector-set! p-bucketHead p-rank p-successor)))
      (if (>= p-successor 0)
          (begin
            (vector-set! p-backward p-successor p-predecessor))
          (begin
            #f)))))

(define (p-enqueue p-pixel p-rank)
  (let ((p-next (vector-ref p-bucketHead p-rank)))
    (if (>= p-next 0)
        (begin
          (vector-set! p-backward p-next p-pixel))
        (begin
          #f))
    (vector-set! p-backward p-pixel (- 1))
    (vector-set! p-forward p-pixel p-next)
    (vector-set! p-bucketHead p-rank p-pixel)
    (vector-set! p-cost p-pixel p-rank)))

(define (p-relax p-pixel p-basin p-label)
  (let ((p-barrier (if (> (vector-ref p-terrain p-pixel) p-basin) (vector-ref p-terrain p-pixel) p-basin)))
    (let ((p-trial (+ (* 16 p-barrier) p-label)))
      (let ((p-previous (vector-ref p-cost p-pixel)))
        (if (< p-trial p-previous)
            (begin
              (if (< p-previous 8192)
                  (begin
                    (p-unlink p-pixel p-previous))
                  (begin
                    #f))
              (p-enqueue p-pixel p-trial))
            (begin
              #f))))))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-scene 0))
      (let step ()
        (when (< p-scene 28)
          (let ((p-bucket 0))
            (let step ()
              (when (< p-bucket 8192)
                (vector-set! p-bucketHead p-bucket (- 1))
                (set! p-bucket (+ p-bucket 1))
                (step))))
          (let ((p-cell 0))
            (let step ()
              (when (< p-cell 2912)
                (let ((p-y (quotient p-cell 56)))
                  (let ((p-x (remainder p-cell 56)))
                    (let ((p-dx (- p-x (+ 17 (remainder p-scene 19)))))
                      (let ((p-dy (- p-y (+ 19 (remainder p-scene 11)))))
                        (vector-set! p-terrain p-cell (remainder (+ (+ (+ (+ (* p-dx p-dx) (* p-dy p-dy)) (* (* p-x p-y) 3)) (* p-x 13)) (* p-y 17)) 503))
                        (vector-set! p-cost p-cell 8192)))))
                (set! p-cell (+ p-cell 1))
                (step))))
          (let ((p-label 1))
            (let step ()
              (when (<= p-label 8)
                (let ((p-seed (remainder (+ (* p-label 173) (* p-scene 37)) 2912)))
                  (p-enqueue p-seed (+ (* 16 (vector-ref p-terrain p-seed)) p-label)))
                (set! p-label (+ p-label 1))
                (step))))
          (let ((p-rank 0))
            (let step ()
              (when (< p-rank 8192)
                (let step ()
                  (when (>= (vector-ref p-bucketHead p-rank) 0)
                    (let ((p-cell (vector-ref p-bucketHead p-rank)))
                      (let ((p-x (remainder p-cell 56)))
                        (let ((p-y (quotient p-cell 56)))
                          (let ((p-basin (quotient p-rank 16)))
                            (let ((p-label (remainder p-rank 16)))
                              (p-unlink p-cell p-rank)
                              (if (not (= p-x 0))
                                  (begin
                                    (p-relax (- p-cell 1) p-basin p-label))
                                  (begin
                                    #f))
                              (if (< p-x 55)
                                  (begin
                                    (p-relax (+ p-cell 1) p-basin p-label))
                                  (begin
                                    #f))
                              (if (not (= p-y 0))
                                  (begin
                                    (p-relax (- p-cell 56) p-basin p-label))
                                  (begin
                                    #f))
                              (if (< p-y 51)
                                  (begin
                                    (p-relax (+ p-cell 56) p-basin p-label))
                                  (begin
                                    #f)))))))
                    (step)))
                (set! p-rank (+ p-rank 1))
                (step))))
          (let ((p-boundary 0))
            (let ((p-cell 0))
              (let step ()
                (when (< p-cell 2912)
                  (let ((p-label (remainder (vector-ref p-cost p-cell) 16)))
                    (if (and (< (remainder p-cell 56) 55) (not (= p-label (remainder (vector-ref p-cost (+ p-cell 1)) 16))))
                        (begin
                          (set! p-boundary (+ p-boundary 1)))
                        (begin
                          #f))
                    (if (and (< (quotient p-cell 56) 51) (not (= p-label (remainder (vector-ref p-cost (+ p-cell 56)) 16))))
                        (begin
                          (set! p-boundary (+ p-boundary 1)))
                        (begin
                          #f))
                    (set! p-digest (remainder (+ (+ (* p-digest 31) (* 71 p-label)) (quotient (vector-ref p-cost p-cell) 16)) 16777213)))
                  (set! p-cell (+ p-cell 1))
                  (step))))
            (set! p-digest (remainder (+ (+ (* 31 p-digest) p-boundary) p-scene) 16777213)))
          (set! p-scene (+ p-scene 1))
          (step))))
    p-digest))

(p-benchmark)
