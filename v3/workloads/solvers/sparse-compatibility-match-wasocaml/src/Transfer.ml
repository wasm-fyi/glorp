exception StopLoop
exception NextIteration

let v_links = Array.make 108 0
let v_assigned = Array.make 9 0
let v_explored = Array.make 9 0

let rec p_augment argument_item argument_tag =
  let v_item = ref argument_item in
  let v_tag = ref argument_tag in
  let exception AppReturn of bool in
  try
    (begin
      let v_crate = ref (0) in
      while (!v_crate < 9) do
        (try
          (if ((v_links.(((!v_item * 9) + !v_crate)) = 0) || (v_explored.(!v_crate) = !v_tag)) then begin
            raise NextIteration;
            ()
          end else begin
            ()
          end);
          v_explored.(!v_crate) <- !v_tag;
          let v_before = ref (v_assigned.(!v_crate)) in
          (if ((!v_before = (~-(1))) || (p_augment (!v_before) (!v_tag))) then begin
            v_assigned.(!v_crate) <- !v_item;
            raise (AppReturn (true));
            ()
          end else begin
            ()
          end);
          ()
         with NextIteration -> ());
        v_crate := (!v_crate + 1);
        ();
        ()
      done
    end);
    raise (AppReturn (false));
    ();
    false
  with AppReturn result -> result

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_load = ref (0) in
    while (!v_load < 628) do
      (begin
        let v_crate = ref (0) in
        while (!v_crate < 9) do
          v_assigned.(!v_crate) <- (~-(1));
          v_explored.(!v_crate) <- 0;
          ();
          v_crate := (!v_crate + 1);
          ();
          ()
        done
      end);
      (begin
        let v_item = ref (0) in
        while (!v_item < 12) do
          (begin
            let v_crate = ref (0) in
            while (!v_crate < 9) do
              let v_compatible = ref (((((((!v_item * 7) + (!v_crate * 19)) + (!v_load * 3)) + (!v_item * !v_crate)) mod 43) < (6 + (((!v_load / 31) + !v_crate) mod 12)))) in
              v_links.(((!v_item * 9) + !v_crate)) <- (if !v_compatible then 1 else 0);
              ();
              v_crate := (!v_crate + 1);
              ();
              ()
            done
          end);
          ();
          v_item := (!v_item + 1);
          ();
          ()
        done
      end);
      let v_placed = ref (0) in
      (begin
        let v_item = ref (0) in
        while (!v_item < 12) do
          (if (p_augment (!v_item) ((!v_item + 1))) then begin
            v_placed := (!v_placed + 1);
            ()
          end else begin
            ()
          end);
          v_digest := ((((!v_digest * 31) + (7 * !v_placed)) + !v_item) mod 16777213);
          ();
          v_item := (!v_item + 1);
          ();
          ()
        done
      end);
      ();
      v_load := (!v_load + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
