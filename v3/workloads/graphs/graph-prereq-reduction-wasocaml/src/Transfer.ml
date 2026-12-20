exception StopLoop
exception NextIteration

let v_direct = Array.make 1024 0
let v_closure = Array.make 1024 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_plan = ref (0) in
    try
      while (!v_plan < 371) do
        (try
          (begin
            let v_source = ref (0) in
            while (!v_source < 32) do
              (begin
                let v_target = ref (0) in
                while (!v_target < 32) do
                  let v_relationship = ref (((!v_target > !v_source) && ((((((!v_source * 13) + (!v_target * 19)) + (!v_plan * 41)) + (!v_source * !v_target)) mod 83) < (8 + (!v_plan mod 23))))) in
                  v_direct.(((!v_source * 32) + !v_target)) <- (if !v_relationship then 1 else 0);
                  v_closure.(((!v_source * 32) + !v_target)) <- v_direct.(((!v_source * 32) + !v_target));
                  ();
                  v_target := (!v_target + 1);
                  ();
                  ()
                done
              end);
              ();
              v_source := (!v_source + 1);
              ();
              ()
            done
          end);
          (begin
            let v_update = ref (30) in
            while (!v_update >= 0) do
              (begin
                let v_child = ref ((!v_update + 1)) in
                while (!v_child < 32) do
                  (if (v_direct.(((!v_update * 32) + !v_child)) <> 0) then begin
                    (begin
                      let v_descendant = ref ((!v_child + 1)) in
                      while (!v_descendant < 32) do
                        (if (v_closure.(((!v_child * 32) + !v_descendant)) <> 0) then begin
                          v_closure.(((!v_update * 32) + !v_descendant)) <- 1;
                          ()
                        end else begin
                          ()
                        end);
                        ();
                        v_descendant := (!v_descendant + 1);
                        ();
                        ()
                      done
                    end);
                    ()
                  end else begin
                    ()
                  end);
                  ();
                  v_child := (!v_child + 1);
                  ();
                  ()
                done
              end);
              ();
              v_update := (!v_update - 1);
              ();
              ()
            done
          end);
          (begin
            let v_step = ref (0) in
            try
              while (!v_step < 32) do
                (try
                  (begin
                    let v_dependency = ref ((!v_step + 1)) in
                    try
                      while (!v_dependency < 32) do
                        (try
                          (if (v_direct.(((!v_step * 32) + !v_dependency)) = 0) then begin
                            raise NextIteration;
                            ()
                          end else begin
                            ()
                          end);
                          let v_covered = ref (false) in
                          (begin
                            let v_child = ref ((!v_step + 1)) in
                            try
                              while (!v_child < !v_dependency) do
                                (if ((v_direct.(((!v_step * 32) + !v_child)) <> 0) && (v_closure.(((!v_child * 32) + !v_dependency)) <> 0)) then begin
                                  v_covered := true;
                                  raise StopLoop;
                                  ()
                                end else begin
                                  ()
                                end);
                                ();
                                v_child := (!v_child + 1);
                                ();
                                ()
                              done
                            with StopLoop -> ()
                          end);
                          (if (not (!v_covered)) then begin
                            v_digest := ((((!v_digest * 31) + (11 * !v_step)) + (17 * !v_dependency)) mod 16777213);
                            ()
                          end else begin
                            ()
                          end);
                          ()
                         with NextIteration -> ());
                        v_dependency := (!v_dependency + 1);
                        ();
                        ()
                      done
                    with StopLoop -> ()
                  end);
                  ()
                 with NextIteration -> ());
                v_step := (!v_step + 1);
                ();
                ()
              done
            with StopLoop -> ()
          end);
          ()
         with NextIteration -> ());
        v_plan := (!v_plan + 1);
        ();
        ()
      done
    with StopLoop -> ()
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
