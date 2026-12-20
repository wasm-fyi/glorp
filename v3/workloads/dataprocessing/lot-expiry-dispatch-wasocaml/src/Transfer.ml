exception StopLoop
exception NextIteration

let v_quantity = Array.make 128 0
let v_expiry = Array.make 128 0
let v_item = Array.make 128 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_shipment = ref (0) in
    try
      while (!v_shipment < 43) do
        let v_issued = ref (0) in
        let v_spoiled = ref (0) in
        (begin
          let v_day = ref (0) in
          try
            while (!v_day < 76) do
              (if ((!v_day < 65) && ((!v_day mod 4) <> 3)) then begin
                let v_loads = ref ((if (((!v_day + !v_shipment) mod 7) < 2) then 2 else 1)) in
                (begin
                  let v_lane = ref (0) in
                  while (!v_lane < !v_loads) do
                    v_quantity.(!v_issued) <- (5 + ((((!v_day * 7) + (!v_lane * 13)) + (!v_shipment * 3)) mod 29));
                    v_expiry.(!v_issued) <- ((!v_day + 2) + ((((!v_day * 11) + (!v_lane * 7)) + (!v_shipment * 17)) mod 12));
                    v_item.(!v_issued) <- ((((!v_day * 3) + (!v_lane * 7)) + !v_shipment) mod 5);
                    v_issued := (!v_issued + 1);
                    ();
                    v_lane := (!v_lane + 1);
                    ();
                    ()
                  done
                end);
                ()
              end else begin
                ()
              end);
              (begin
                let v_lot = ref (0) in
                while (!v_lot < !v_issued) do
                  (if ((v_expiry.(!v_lot) < !v_day) && (v_quantity.(!v_lot) > 0)) then begin
                    v_spoiled := (!v_spoiled + v_quantity.(!v_lot));
                    v_quantity.(!v_lot) <- 0;
                    ()
                  end else begin
                    ()
                  end);
                  ();
                  v_lot := (!v_lot + 1);
                  ();
                  ()
                done
              end);
              let v_product = ref (((((!v_day * 3) + (!v_day / 9)) + (!v_shipment * 7)) mod 5)) in
              let v_asked = ref ((((!v_day * 31) + (!v_shipment * 11)) mod 23)) in
              let v_requested = ref (!v_asked) in
              (begin
                try
                  while (!v_requested > 0) do
                    let v_candidate = ref ((~-(1))) in
                    (begin
                      let v_lot = ref (0) in
                      while (!v_lot < !v_issued) do
                        (if ((v_item.(!v_lot) = !v_product) && (v_quantity.(!v_lot) > 0)) then begin
                          (if ((!v_candidate < 0) || (v_expiry.(!v_lot) < v_expiry.(!v_candidate))) then begin
                            v_candidate := !v_lot;
                            ()
                          end else begin
                            ()
                          end);
                          ()
                        end else begin
                          ()
                        end);
                        ();
                        v_lot := (!v_lot + 1);
                        ();
                        ()
                      done
                    end);
                    (if (!v_candidate < 0) then begin
                      raise StopLoop;
                      ()
                    end else begin
                      ()
                    end);
                    let v_used = ref ((if (v_quantity.(!v_candidate) > !v_requested) then !v_requested else v_quantity.(!v_candidate))) in
                    v_quantity.(!v_candidate) <- (v_quantity.(!v_candidate) - !v_used);
                    v_requested := (!v_requested - !v_used);
                    v_digest := (((((!v_digest * 31) + (7 * !v_candidate)) + (!v_used * 3)) + (11 * !v_product)) mod 16777213);
                    ();
                    ()
                  done
                with StopLoop -> ()
              end);
              v_digest := (((((!v_digest * 31) + (!v_requested * 27)) + !v_spoiled) + !v_day) mod 16777213);
              ();
              v_day := (!v_day + 1);
              ();
              ()
            done
          with StopLoop -> ()
        end);
        ();
        v_shipment := (!v_shipment + 1);
        ();
        ()
      done
    with StopLoop -> ()
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
