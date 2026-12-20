(import (scheme base))

(define (p-mix digest value)
  (remainder (+ (* digest 31) value) 16777213))

(define p-ask-at (make-vector 256 0))
(define p-bid-at (make-vector 256 0))
(define p-limit-price (make-vector 1536 0))
(define p-quantity (make-vector 1536 0))
(define p-side (make-vector 1536 0))

(define (p-benchmark)
  (let ((p-digest 17))
    (let ((p-auction 0))
      (let iterate ()
        (when (< p-auction 32)
          (let ((p-price 0))
            (let iterate ()
              (when (< p-price 256)
                (vector-set! p-ask-at p-price 0)
                (vector-set! p-bid-at p-price 0)
                (set! p-price (+ p-price 1))
                (iterate)))
            (let ((p-order 0))
              (let ((p-total-buy 0))
                (let iterate ()
                  (when (< p-order 1536)
                    (let ((p-direction (remainder (+ (+ (* p-order 37) (* (quotient p-order 17) 31)) (* p-auction 41)) 2)))
                      (let ((p-price (+ 60 (remainder (+ (+ (* p-order 59) (* (* (quotient p-order 37) p-auction) 73)) (* p-auction 19)) 137))))
                        (let ((p-shares (+ 1 (remainder (+ (+ (* p-order 71) (* p-auction 31)) (* (quotient p-order 13) 37)) 105))))
                          (vector-set! p-limit-price p-order p-price)
                          (vector-set! p-quantity p-order p-shares)
                          (vector-set! p-side p-order p-direction)
                          (if (= p-direction 0)
                              (begin
                                (vector-set! p-ask-at p-price (+ (vector-ref p-ask-at p-price) p-shares)))
                              (begin
                                (vector-set! p-bid-at p-price (+ (vector-ref p-bid-at p-price) p-shares))
                                (set! p-total-buy (+ p-total-buy p-shares))))
                          (set! p-order (+ p-order 1)))))
                    (iterate)))
                (set! p-price 0)
                (let ((p-open-sell 0))
                  (let ((p-open-buy p-total-buy))
                    (let ((p-best-count 0))
                      (let ((p-imbalance 1000000))
                        (let ((p-proximity 1000000))
                          (let ((p-clearing 0))
                            (let iterate ()
                              (when (< p-price 256)
                                (set! p-open-sell (+ p-open-sell (vector-ref p-ask-at p-price)))
                                (let ((p-count p-open-sell))
                                  (if (< p-open-buy p-count)
                                      (begin
                                        (set! p-count p-open-buy))
                                      (begin
                                        #f))
                                  (let ((p-diff (- p-open-buy p-open-sell)))
                                    (if (< p-diff 0)
                                        (begin
                                          (set! p-diff (- 0 p-diff)))
                                        (begin
                                          #f))
                                    (let ((p-distance (- p-price (+ 119 (remainder p-auction 16)))))
                                      (if (< p-distance 0)
                                          (begin
                                            (set! p-distance (- 0 p-distance)))
                                          (begin
                                            #f))
                                      (if (or (> p-count p-best-count) (and (= p-count p-best-count) (< p-diff p-imbalance)) (and (= p-count p-best-count) (= p-diff p-imbalance) (< p-distance p-proximity)))
                                          (begin
                                            (set! p-best-count p-count)
                                            (set! p-imbalance p-diff)
                                            (set! p-proximity p-distance)
                                            (set! p-clearing p-price))
                                          (begin
                                            #f))
                                      (set! p-open-buy (- p-open-buy (vector-ref p-bid-at p-price)))
                                      (set! p-price (+ p-price 1)))))
                                (iterate)))
                            (set! p-digest (p-mix p-digest p-clearing))
                            (set! p-digest (p-mix p-digest p-best-count))
                            (let ((p-remaining-buy p-best-count))
                              (let ((p-remaining-sell p-best-count))
                                (set! p-order 0)
                                (let iterate ()
                                  (when (< p-order 1536)
                                    (let ((p-filled 0))
                                      (let ((p-shares (vector-ref p-quantity p-order)))
                                        (if (and (= (vector-ref p-side p-order) 0) (<= (vector-ref p-limit-price p-order) p-clearing))
                                            (begin
                                              (set! p-filled p-remaining-sell)
                                              (if (< p-shares p-filled)
                                                  (begin
                                                    (set! p-filled p-shares))
                                                  (begin
                                                    #f))
                                              (set! p-remaining-sell (- p-remaining-sell p-filled)))
                                            (begin
                                              #f))
                                        (if (and (= (vector-ref p-side p-order) 1) (>= (vector-ref p-limit-price p-order) p-clearing))
                                            (begin
                                              (set! p-filled p-remaining-buy)
                                              (if (< p-shares p-filled)
                                                  (begin
                                                    (set! p-filled p-shares))
                                                  (begin
                                                    #f))
                                              (set! p-remaining-buy (- p-remaining-buy p-filled)))
                                            (begin
                                              #f))
                                        (if (> p-filled 0)
                                            (begin
                                              (set! p-digest (p-mix p-digest p-order))
                                              (set! p-digest (p-mix p-digest p-filled)))
                                            (begin
                                              #f))
                                        (set! p-order (+ p-order 1))))
                                    (iterate)))
                                (set! p-auction (+ p-auction 1)))))))))))))
          (iterate)))
      p-digest)))

(p-benchmark)
