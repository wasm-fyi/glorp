(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-label (make-vector 9600 0))
(define p-size (make-vector 9600 0))
(define p-mins (make-vector 9600 0))
(define p-maxs (make-vector 9600 0))

(define (p-root p-x)
  (let ((p-node p-x))
    (let iterate ()
      (when (not (= (vector-ref p-label p-node) p-node))
        (vector-set! p-label p-node (vector-ref p-label (vector-ref p-label p-node)))
        (set! p-node (vector-ref p-label p-node))
        (iterate)))
    p-node))

(define (p-merge p-first p-second)
  (let ((p-a (p-root p-first)))
    (let ((p-b (p-root p-second)))
      (if (not (= p-a p-b))
          (begin
            (if (or (> (vector-ref p-size p-b) (vector-ref p-size p-a)) (and (= (vector-ref p-size p-b) (vector-ref p-size p-a)) (< p-b p-a)))
                (begin
                  (let ((p-temp p-a))
                    (set! p-a p-b)
                    (set! p-b p-temp)))
                (begin
                  #f))
            (vector-set! p-label p-b p-a)
            (vector-set! p-size p-a (+ (vector-ref p-size p-a) (vector-ref p-size p-b)))
            (if (< (vector-ref p-mins p-b) (vector-ref p-mins p-a))
                (begin
                  (vector-set! p-mins p-a (vector-ref p-mins p-b)))
                (begin
                  #f))
            (if (> (vector-ref p-maxs p-b) (vector-ref p-maxs p-a))
                (begin
                  (vector-set! p-maxs p-a (vector-ref p-maxs p-b)))
                (begin
                  #f)))
          (begin
            #f))
      0)))

(define (p-land p-p p-season)
  (let ((p-x (remainder p-p 120)))
    (let ((p-y (quotient p-p 120)))
      (quotient (remainder (+ (* (* (quotient p-x 9) (quotient p-y 7)) 5) (remainder (+ (+ (* p-x 79) (* p-y 43)) (* p-season 37)) 53)) 37) 17))))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-season 0))
      (let iterate ()
        (when (< p-season 30)
          (let ((p-p 0))
            (let iterate ()
              (when (< p-p 9600)
                (vector-set! p-label p-p p-p)
                (vector-set! p-size p-p 1)
                (vector-set! p-mins p-p p-p)
                (vector-set! p-maxs p-p p-p)
                (set! p-p (+ p-p 1))
                (iterate)))
            (set! p-p 0)
            (let iterate ()
              (when (< p-p 9600)
                (let ((p-h (p-land p-p p-season)))
                  (if (not (= p-h 0))
                      (begin
                        (if (and (not (= (remainder p-p 120) 0)) (= (p-land (- p-p 1) p-season) p-h))
                            (begin
                              (p-merge p-p (- p-p 1)))
                            (begin
                              #f))
                        (if (and (>= p-p 120) (= (p-land (- p-p 120) p-season) p-h))
                            (begin
                              (p-merge p-p (- p-p 120)))
                            (begin
                              #f)))
                      (begin
                        #f))
                  (set! p-p (+ p-p 1)))
                (iterate)))
            (set! p-p 0)
            (let iterate ()
              (when (< p-p 9600)
                (if (not (= (p-land p-p p-season) 0))
                    (begin
                      (let ((p-r (p-root p-p)))
                        (if (= p-p (vector-ref p-mins p-r))
                            (begin
                              (set! p-digest (p-mix p-digest p-p))
                              (set! p-digest (p-mix p-digest (vector-ref p-size p-r)))
                              (set! p-digest (p-mix p-digest (vector-ref p-maxs p-r))))
                            (begin
                              #f))))
                    (begin
                      #f))
                (set! p-p (+ p-p 1))
                (iterate)))
            (set! p-season (+ p-season 1)))
          (iterate)))
      p-digest)))

(p-benchmark)
