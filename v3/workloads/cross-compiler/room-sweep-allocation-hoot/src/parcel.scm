(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-active-heap (make-vector 2048 0))
(define p-start-heads (make-vector 720 0))
(define p-event-links (make-vector 2048 0))
(define p-release-times (make-vector 2048 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-day 0))
      (let iterate ()
        (when (< p-day 24)
          (let ((p-minute 0))
            (let iterate ()
              (when (< p-minute 720)
                (vector-set! p-start-heads p-minute 0)
                (set! p-minute (+ p-minute 1))
                (iterate)))
            (let ((p-event-id 1))
              (let iterate ()
                (when (< p-event-id 2048)
                  (let ((p-start (remainder (+ (* p-event-id 101) (* (* (remainder p-event-id 17) p-day) 13)) 720)))
                    (if (< (remainder p-event-id 5) 2)
                        (begin
                          (set! p-start (+ 220 (remainder p-event-id 96))))
                        (begin
                          #f))
                    (vector-set! p-event-links p-event-id (vector-ref p-start-heads p-start))
                    (vector-set! p-start-heads p-start p-event-id)
                    (vector-set! p-release-times p-event-id (+ (+ p-start 5) (remainder (+ (* p-event-id 19) (* p-day 11)) 125)))
                    (set! p-event-id (+ p-event-id 1)))
                  (iterate)))
              (let ((p-used 0))
                (let ((p-peak 0))
                  (set! p-minute 0)
                  (let iterate ()
                    (when (< p-minute 720)
                      (let ((p-removing 1))
                        (let iterate ()
                          (when (> p-removing 0)
                            (if (= p-used 0)
                                (begin
                                  (set! p-removing 0))
                                (begin
                                  (if (> (vector-ref p-active-heap 0) p-minute)
                                      (begin
                                        (set! p-removing 0))
                                      (begin
                                        (set! p-used (- p-used 1))
                                        (let ((p-replacement (vector-ref p-active-heap p-used)))
                                          (let ((p-slot 0))
                                            (let ((p-fixing 1))
                                              (let iterate ()
                                                (when (> p-fixing 0)
                                                  (let ((p-child (+ (* 2 p-slot) 1)))
                                                    (if (>= p-child p-used)
                                                        (begin
                                                          (set! p-fixing 0))
                                                        (begin
                                                          (if (< (+ p-child 1) p-used)
                                                              (begin
                                                                (if (< (vector-ref p-active-heap (+ p-child 1)) (vector-ref p-active-heap p-child))
                                                                    (begin
                                                                      (set! p-child (+ p-child 1)))
                                                                    (begin
                                                                      #f)))
                                                              (begin
                                                                #f))
                                                          (if (>= (vector-ref p-active-heap p-child) p-replacement)
                                                              (begin
                                                                (set! p-fixing 0))
                                                              (begin
                                                                (vector-set! p-active-heap p-slot (vector-ref p-active-heap p-child))
                                                                (set! p-slot p-child))))))
                                                  (iterate)))
                                              (vector-set! p-active-heap p-slot p-replacement))))))))
                            (iterate)))
                        (set! p-event-id (vector-ref p-start-heads p-minute))
                        (let iterate ()
                          (when (> p-event-id 0)
                            (let ((p-release (vector-ref p-release-times p-event-id)))
                              (let ((p-slot p-used))
                                (let ((p-fixing 1))
                                  (let iterate ()
                                    (when (and (> p-slot 0) (> p-fixing 0))
                                      (let ((p-parent (quotient (- p-slot 1) 2)))
                                        (if (<= (vector-ref p-active-heap p-parent) p-release)
                                            (begin
                                              (set! p-fixing 0))
                                            (begin
                                              (vector-set! p-active-heap p-slot (vector-ref p-active-heap p-parent))
                                              (set! p-slot p-parent))))
                                      (iterate)))
                                  (vector-set! p-active-heap p-slot p-release)
                                  (set! p-used (+ p-used 1))
                                  (if (> p-used p-peak)
                                      (begin
                                        (set! p-peak p-used))
                                      (begin
                                        #f))
                                  (set! p-event-id (vector-ref p-event-links p-event-id)))))
                            (iterate)))
                        (set! p-digest (p-mix p-digest p-used))
                        (set! p-minute (+ p-minute 1)))
                      (iterate)))
                  (set! p-digest (p-mix p-digest p-peak))
                  (set! p-day (+ p-day 1))))))
          (iterate)))
      p-digest)))

(p-benchmark)
