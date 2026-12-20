exception StopLoop
exception NextIteration

let v_current = Array.make 1280 0
let v_source = Array.make 1280 0
let v_missing = Array.make 1280 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_plate = ref (0) in
    while (!v_plate < 27) do
      (begin
        let v_index = ref (0) in
        while (!v_index < 1280) do
          let v_x = ref ((!v_index mod 40)) in
          let v_y = ref ((!v_index / 40)) in
          let v_intensity = ref ((((((!v_x * 7) + (!v_y * 13)) + (!v_x * !v_y)) + (!v_plate * 11)) mod 256)) in
          let v_center_x = ref ((10 + ((!v_plate * 3) mod 22))) in
          let v_center_y = ref ((6 + ((!v_plate * 5) mod 20))) in
          let v_dx = ref ((!v_x - !v_center_x)) in
          let v_dy = ref ((!v_y - !v_center_y)) in
          let v_damaged = ref ((((((!v_x > 0) && (!v_x < 39)) && (!v_y > 0)) && (!v_y < 31)) && ((((!v_dx * !v_dx) * 2) + (!v_dy * !v_dy)) < 40))) in
          v_missing.(!v_index) <- (if !v_damaged then 1 else 0);
          v_source.(!v_index) <- (if !v_damaged then 128 else !v_intensity);
          v_current.(!v_index) <- v_source.(!v_index);
          ();
          v_index := (!v_index + 1);
          ();
          ()
        done
      end);
      (begin
        let v_iteration_0 = ref (0) in
        while (!v_iteration_0 < 28) do
          (begin
            let v_index = ref (41) in
            while (!v_index < 1239) do
              (if (v_missing.(!v_index) = 1) then begin
                v_current.(!v_index) <- (((((v_source.((!v_index - 1)) + v_source.((!v_index + 1))) + v_source.((!v_index - 40))) + v_source.((!v_index + 40))) + 2) / 4);
                ()
              end else begin
                ()
              end);
              ();
              v_index := (!v_index + 1);
              ();
              ()
            done
          end);
          (begin
            let v_index = ref (41) in
            while (!v_index < 1239) do
              (if (v_missing.(!v_index) = 1) then begin
                v_source.(!v_index) <- v_current.(!v_index);
                ()
              end else begin
                ()
              end);
              ();
              v_index := (!v_index + 1);
              ();
              ()
            done
          end);
          ();
          v_iteration_0 := (!v_iteration_0 + 1);
          ();
          ()
        done
      end);
      (begin
        let v_index = ref (0) in
        while (!v_index < 1280) do
          (if (v_missing.(!v_index) = 1) then begin
            v_digest := ((((!v_digest * 31) + (!v_index * 3)) + v_current.(!v_index)) mod 16777213);
            ()
          end else begin
            ()
          end);
          ();
          v_index := (!v_index + 1);
          ();
          ()
        done
      end);
      ();
      v_plate := (!v_plate + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
