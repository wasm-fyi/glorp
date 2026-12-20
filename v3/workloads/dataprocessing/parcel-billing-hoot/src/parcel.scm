(import (scheme base))

(define (day-charges distance-boxes)
  (let loop ((rows distance-boxes) (total 0))
    (if (null? rows)
        total
        (let* ((row (car rows))
               (distance (car row))
               (BoxCount (cdr row))
               (fee (cond ((<= distance 20) 40)
                          ((<= distance 80) 60)
                          (else 95))))
          (loop (cdr rows) (+ total (* BoxCount fee)))))))

(day-charges '((12 . 4) (29 . 6) (80 . 1) (136 . 2) (75 . 1)))
