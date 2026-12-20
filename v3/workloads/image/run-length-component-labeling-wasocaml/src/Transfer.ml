exception StopLoop
exception NextIteration

let v_parent = Array.make 5600 0
let v_lo = Array.make 5600 0
let v_hi = Array.make 5600 0
let v_sizes = Array.make 5600 0

let rec p_find argument_start =
  let v_start = ref argument_start in
  let v_node = ref (!v_start) in
  (begin
    while (v_parent.(!v_node) <> !v_node) do
      v_parent.(!v_node) <- v_parent.(v_parent.(!v_node));
      v_node := v_parent.(!v_node);
      ();
      ()
    done
  end);
  !v_node

and p_active argument_x argument_y argument_plate =
  let v_x = ref argument_x in
  let v_y = ref argument_y in
  let v_plate = ref argument_plate in
  let exception AppReturn of int in
  try
    let v_field = ref (((((((!v_x / 3) * 67) + ((!v_y / 3) * 47)) + ((!v_x * !v_y) / 41)) + (!v_plate * 71)) mod 193)) in
    (if ((!v_field < 113) && ((((!v_x + !v_y) + !v_plate) mod 67) <> 0)) then begin
      raise (AppReturn (1));
      ()
    end else begin
      ()
    end);
    raise (AppReturn (0));
    ();
    0
  with AppReturn result -> result

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_plate = ref (0) in
    while (!v_plate < 57) do
      (try
        (begin
          let v_i = ref (0) in
          while (!v_i < 5600) do
            v_sizes.(!v_i) <- 0;
            ();
            v_i := (!v_i + 1);
            ();
            ()
          done
        end);
        let v_prevFirst = ref (0) in
        let v_prevEnd = ref (0) in
        let v_used = ref (0) in
        (begin
          let v_y = ref (0) in
          while (!v_y < 70) do
            (try
              let v_rowFirst = ref (!v_used) in
              let v_previous = ref (!v_prevFirst) in
              let v_x = ref (0) in
              (begin
                while (!v_x < 80) do
                  (try
                    (if ((p_active (!v_x) (!v_y) (!v_plate)) = 0) then begin
                      v_x := (!v_x + 1);
                      raise NextIteration;
                      ()
                    end else begin
                      ()
                    end);
                    let v_first = ref (!v_x) in
                    v_x := (!v_x + 1);
                    (begin
                      while ((!v_x < 80) && ((p_active (!v_x) (!v_y) (!v_plate)) <> 0)) do
                        v_x := (!v_x + 1);
                        ();
                        ()
                      done
                    end);
                    v_lo.(!v_used) <- !v_first;
                    v_hi.(!v_used) <- !v_x;
                    v_parent.(!v_used) <- !v_used;
                    (begin
                      while ((!v_previous < !v_prevEnd) && (v_hi.(!v_previous) <= !v_first)) do
                        v_previous := (!v_previous + 1);
                        ();
                        ()
                      done
                    end);
                    (begin
                      let v_j = ref (!v_previous) in
                      while ((!v_j < !v_prevEnd) && (v_lo.(!v_j) < !v_x)) do
                        let v_a = ref ((p_find (!v_used))) in
                        let v_b = ref ((p_find (!v_j))) in
                        (if (!v_a < !v_b) then begin
                          v_parent.(!v_b) <- !v_a;
                          ()
                        end else begin
                          (if (!v_b < !v_a) then begin
                            v_parent.(!v_a) <- !v_b;
                            ()
                          end else begin
                            ()
                          end);
                          ()
                        end);
                        ();
                        v_j := (!v_j + 1);
                        ();
                        ()
                      done
                    end);
                    v_used := (!v_used + 1);
                    ()
                   with NextIteration -> ());
                  ()
                done
              end);
              v_prevFirst := !v_rowFirst;
              v_prevEnd := !v_used;
              ()
             with NextIteration -> ());
            v_y := (!v_y + 1);
            ();
            ()
          done
        end);
        let v_area = ref (0) in
        let v_components = ref (0) in
        (begin
          let v_run = ref (0) in
          while (!v_run < !v_used) do
            let v_length = ref ((v_hi.(!v_run) - v_lo.(!v_run))) in
            v_sizes.((p_find (!v_run))) <- (v_sizes.((p_find (!v_run))) + !v_length);
            v_area := (!v_area + !v_length);
            ();
            v_run := (!v_run + 1);
            ();
            ()
          done
        end);
        (begin
          let v_run = ref (0) in
          while (!v_run < !v_used) do
            (if (v_sizes.(!v_run) <> 0) then begin
              let v_region = ref (v_sizes.(!v_run)) in
              v_digest := ((((31 * !v_digest) + (!v_region * !v_region)) + (3 * !v_region)) mod 16777213);
              v_components := (!v_components + 1);
              ()
            end else begin
              ()
            end);
            ();
            v_run := (!v_run + 1);
            ();
            ()
          done
        end);
        v_digest := ((((31 * !v_digest) + (11 * !v_area)) + !v_components) mod 16777213);
        ()
       with NextIteration -> ());
      v_plate := (!v_plate + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
