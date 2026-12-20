(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-queue-head (make-vector 8 0))
(define p-queue-tail (make-vector 8 0))
(define p-remaining (make-vector 8193 0))
(define p-arrival (make-vector 8193 0))
(define p-next-ticket (make-vector 8193 0))
(define p-promoted (make-vector 8193 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-desk 0))
      (let iterate ()
        (when (< p-desk 34)
          (let ((p-queue-id 0))
            (let iterate ()
              (when (< p-queue-id 8)
                (vector-set! p-queue-head p-queue-id 0)
                (vector-set! p-queue-tail p-queue-id 0)
                (set! p-queue-id (+ p-queue-id 1))
                (iterate)))
            (let ((p-next-id 1))
              (let ((p-tick 0))
                (let ((p-finished 0))
                  (let ((p-waiting 0))
                    (let iterate ()
                      (when (< p-tick 4880)
                        (if (< (remainder (+ (* p-tick 19) (* p-desk 17)) 13) 4)
                            (begin
                              (let ((p-ticket p-next-id))
                                (set! p-next-id (+ p-next-id 1))
                                (set! p-queue-id (remainder (+ (+ (* p-ticket 71) (* (quotient p-ticket 17) 53)) (* p-desk 31)) 8))
                                (vector-set! p-remaining p-ticket (+ 1 (remainder (+ (* p-ticket 43) (* p-desk 17)) 13)))
                                (vector-set! p-arrival p-ticket p-tick)
                                (vector-set! p-promoted p-ticket 0)
                                (vector-set! p-next-ticket p-ticket 0)
                                (if (= (vector-ref p-queue-head p-queue-id) 0)
                                    (begin
                                      (vector-set! p-queue-head p-queue-id p-ticket))
                                    (begin
                                      (let ((p-tail-pos (vector-ref p-queue-tail p-queue-id)))
                                        (vector-set! p-next-ticket p-tail-pos p-ticket))))
                                (vector-set! p-queue-tail p-queue-id p-ticket)))
                            (begin
                              #f))
                        (set! p-queue-id 7)
                        (let iterate ()
                          (when (> p-queue-id 0)
                            (let ((p-ticket (vector-ref p-queue-head p-queue-id)))
                              (if (and (> p-ticket 0) (> (- p-tick (vector-ref p-arrival p-ticket)) (- 240 (* 17 p-queue-id))))
                                  (begin
                                    (vector-set! p-queue-head p-queue-id (vector-ref p-next-ticket p-ticket))
                                    (if (= (vector-ref p-queue-head p-queue-id) 0)
                                        (begin
                                          (vector-set! p-queue-tail p-queue-id 0))
                                        (begin
                                          #f))
                                    (vector-set! p-next-ticket p-ticket 0)
                                    (vector-set! p-promoted p-ticket (+ (vector-ref p-promoted p-ticket) 1))
                                    (let ((p-faster (- p-queue-id 1)))
                                      (if (= (vector-ref p-queue-head p-faster) 0)
                                          (begin
                                            (vector-set! p-queue-head p-faster p-ticket))
                                          (begin
                                            (let ((p-tail-pos (vector-ref p-queue-tail p-faster)))
                                              (vector-set! p-next-ticket p-tail-pos p-ticket))))
                                      (vector-set! p-queue-tail p-faster p-ticket)))
                                  (begin
                                    #f))
                              (set! p-queue-id (- p-queue-id 1)))
                            (iterate)))
                        (set! p-queue-id 0)
                        (let ((p-scheduled 0))
                          (let iterate ()
                            (when (and (< p-queue-id 8) (= p-scheduled 0))
                              (if (not (= (vector-ref p-queue-head p-queue-id) 0))
                                  (begin
                                    (set! p-scheduled (+ p-queue-id 1)))
                                  (begin
                                    #f))
                              (set! p-queue-id (+ p-queue-id 1))
                              (iterate)))
                          (if (> p-scheduled 0)
                              (begin
                                (set! p-queue-id (- p-scheduled 1))
                                (let ((p-ticket (vector-ref p-queue-head p-queue-id)))
                                  (vector-set! p-remaining p-ticket (- (vector-ref p-remaining p-ticket) 1))
                                  (vector-set! p-queue-head p-queue-id (vector-ref p-next-ticket p-ticket))
                                  (if (= (vector-ref p-queue-head p-queue-id) 0)
                                      (begin
                                        (vector-set! p-queue-tail p-queue-id 0))
                                      (begin
                                        #f))
                                  (if (= (vector-ref p-remaining p-ticket) 0)
                                      (begin
                                        (set! p-finished (+ p-finished 1))
                                        (set! p-waiting (- (+ p-waiting p-tick) (vector-ref p-arrival p-ticket)))
                                        (set! p-digest (p-mix p-digest p-ticket))
                                        (set! p-digest (p-mix p-digest (vector-ref p-promoted p-ticket))))
                                      (begin
                                        (vector-set! p-next-ticket p-ticket 0)
                                        (if (= (vector-ref p-queue-head p-queue-id) 0)
                                            (begin
                                              (vector-set! p-queue-head p-queue-id p-ticket))
                                            (begin
                                              (let ((p-tail-pos (vector-ref p-queue-tail p-queue-id)))
                                                (vector-set! p-next-ticket p-tail-pos p-ticket))))
                                        (vector-set! p-queue-tail p-queue-id p-ticket)))))
                              (begin
                                #f))
                          (set! p-tick (+ p-tick 1)))
                        (iterate)))
                    (set! p-digest (p-mix p-digest p-finished))
                    (set! p-digest (p-mix p-digest p-waiting))
                    (set! p-desk (+ p-desk 1)))))))
          (iterate)))
      p-digest)))

(p-benchmark)
