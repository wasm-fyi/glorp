exception StopLoop
exception NextIteration

let v_state = Array.make 640 0
let v_conductance = Array.make 641 0
let v_factor = Array.make 640 0
let v_solution = Array.make 640 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_experiment = ref (0) in
    while (!v_experiment < 34) do
      (begin
        let v_segment = ref (0) in
        while (!v_segment < 640) do
          v_state.(!v_segment) <- (2000 + ((((37 * !v_segment) + (23 * !v_experiment)) + ((!v_segment / 11) * 53)) mod 331));
          ();
          v_segment := (!v_segment + 1);
          ();
          ()
        done
      end);
      (begin
        let v_interfaceIndex = ref (0) in
        while (!v_interfaceIndex <= 640) do
          v_conductance.(!v_interfaceIndex) <- (12 + ((((7 * !v_interfaceIndex) + (61 * !v_experiment)) + ((!v_interfaceIndex / 31) * 19)) mod 57));
          ();
          v_interfaceIndex := (!v_interfaceIndex + 1);
          ();
          ()
        done
      end);
      (begin
        let v_x = ref (0) in
        while (!v_x < 640) do
          let v_lower = ref (v_conductance.(!v_x)) in
          let v_upper = ref (v_conductance.((!v_x + 1))) in
          let v_denominator = ref (((256 + !v_lower) + !v_upper)) in
          (if (!v_x > 0) then begin
            v_denominator := (!v_denominator - ((!v_lower * v_factor.((!v_x - 1))) / 4096));
            ()
          end else begin
            ()
          end);
          v_factor.(!v_x) <- ((!v_upper * 4096) / !v_denominator);
          ();
          v_x := (!v_x + 1);
          ();
          ()
        done
      end);
      (begin
        let v_step = ref (0) in
        while (!v_step < 76) do
          let v_inlet = ref ((1997 + (((17 * !v_step) + (71 * !v_experiment)) mod 493))) in
          let v_outlet = ref ((1884 + (((11 * !v_step) + (19 * !v_experiment)) mod 421))) in
          (begin
            let v_x = ref (0) in
            while (!v_x < 640) do
              let v_lower = ref (v_conductance.(!v_x)) in
              let v_upper = ref (v_conductance.((!v_x + 1))) in
              let v_denominator = ref (((256 + !v_lower) + !v_upper)) in
              let v_rhs = ref ((256 * v_state.(!v_x))) in
              (if ((((!v_x + (29 * !v_step)) + (31 * !v_experiment)) mod 79) < 17) then begin
                v_rhs := (!v_rhs + (((!v_x mod 31) + 23) * ((!v_step mod 11) + 4)));
                ()
              end else begin
                ()
              end);
              (if (!v_x = 0) then begin
                v_rhs := (!v_rhs + (!v_lower * !v_inlet));
                ()
              end else begin
                v_denominator := (!v_denominator - ((!v_lower * v_factor.((!v_x - 1))) / 4096));
                v_rhs := (!v_rhs + (!v_lower * v_solution.((!v_x - 1))));
                ()
              end);
              (if (!v_x = 639) then begin
                v_rhs := (!v_rhs + (!v_upper * !v_outlet));
                ()
              end else begin
                ()
              end);
              v_solution.(!v_x) <- (!v_rhs / !v_denominator);
              ();
              v_x := (!v_x + 1);
              ();
              ()
            done
          end);
          let v_downstream = ref (0) in
          (begin
            let v_x = ref (639) in
            while (!v_x >= 0) do
              (if (!v_x <> 639) then begin
                v_downstream := (v_solution.(!v_x) + ((v_factor.(!v_x) * !v_downstream) / 4096));
                ()
              end else begin
                v_downstream := v_solution.(!v_x);
                ()
              end);
              v_state.(!v_x) <- !v_downstream;
              ();
              v_x := (!v_x - 1);
              ();
              ()
            done
          end);
          (begin
            let v_x = ref (0) in
            while (!v_x < 640) do
              v_digest := ((((31 * !v_digest) + v_state.(!v_x)) + (7 * !v_x)) mod 16777213);
              ();
              v_x := (!v_x + 9);
              ();
              ()
            done
          end);
          ();
          v_step := (!v_step + 1);
          ();
          ()
        done
      end);
      ();
      v_experiment := (!v_experiment + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
