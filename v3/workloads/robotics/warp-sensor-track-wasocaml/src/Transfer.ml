exception StopLoop
exception NextIteration

let v_previous = Array.make 65 0
let v_current = Array.make 65 0

let rec benchmark () =
  let v_infinity = ref (1000000) in
  let v_digest = ref (17) in
  (begin
    let v_sensor = ref (0) in
    while (!v_sensor < 91) do
      (begin
        let v_j = ref (0) in
        while (!v_j < 65) do
          v_previous.(!v_j) <- !v_infinity;
          ();
          v_j := (!v_j + 1);
          ();
          ()
        done
      end);
      v_previous.(0) <- 0;
      (begin
        let v_i = ref (1) in
        while (!v_i < 65) do
          (begin
            let v_j = ref (0) in
            while (!v_j < 65) do
              v_current.(!v_j) <- !v_infinity;
              ();
              v_j := (!v_j + 1);
              ();
              ()
            done
          end);
          let v_first = ref ((if (!v_i > 9) then (!v_i - 9) else 1)) in
          let v_last = ref ((if (!v_i < 55) then (!v_i + 9) else 64)) in
          let v_position_a = ref ((!v_i + (!v_sensor mod 7))) in
          let v_a = ref (((((!v_position_a * 13) + ((!v_position_a / 9) * 17)) + (!v_sensor * 31)) mod 97)) in
          (begin
            let v_j = ref (!v_first) in
            while (!v_j < (!v_last + 1)) do
              let v_position_b = ref ((!v_j + ((!v_sensor + (!v_j / 13)) mod 7))) in
              let v_b = ref (((((!v_position_b * 13) + ((!v_position_b / 9) * 17)) + (!v_sensor * 31)) mod 97)) in
              let v_best = ref (v_previous.((!v_j - 1))) in
              let v_cost = ref (!v_best) in
              (if ((v_previous.(!v_j) + 5) < !v_cost) then begin
                v_cost := (v_previous.(!v_j) + 5);
                ()
              end else begin
                ()
              end);
              (if ((v_current.((!v_j - 1)) + 5) < !v_cost) then begin
                v_cost := (v_current.((!v_j - 1)) + 5);
                ()
              end else begin
                ()
              end);
              let v_difference = ref ((if (!v_a >= !v_b) then (!v_a - !v_b) else (!v_b - !v_a))) in
              v_current.(!v_j) <- (!v_cost + !v_difference);
              ();
              v_j := (!v_j + 1);
              ();
              ()
            done
          end);
          (begin
            let v_j = ref (0) in
            while (!v_j < 65) do
              v_previous.(!v_j) <- v_current.(!v_j);
              ();
              v_j := (!v_j + 1);
              ();
              ()
            done
          end);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      v_digest := ((((!v_digest * 31) + (11 * v_previous.(64))) + !v_sensor) mod 16777213);
      ();
      v_sensor := (!v_sensor + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
