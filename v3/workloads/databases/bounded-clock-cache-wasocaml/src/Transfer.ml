exception StopLoop
exception NextIteration

let v_pages = Array.make 27 0
let v_accessed = Array.make 27 0
let v_dirty = Array.make 27 0
let v_owner = Array.make 176 0

let rec benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_tenant = ref (0) in
    while (!v_tenant < 53) do
      (begin
        let v_i = ref (0) in
        while (!v_i < 176) do
          v_owner.(!v_i) <- (~-(1));
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < 27) do
          v_pages.(!v_i) <- (~-(1));
          v_accessed.(!v_i) <- 0;
          v_dirty.(!v_i) <- 0;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      let v_hand = ref (0) in
      (begin
        let v_operation = ref (0) in
        while (!v_operation < 2411) do
          let v_phase = ref ((((!v_operation / 113) + (!v_tenant * 5)) mod 8)) in
          let v_page = ref (((((!v_phase * 17) + (!v_operation * 13)) + ((!v_operation / 41) * 31)) mod 176)) in
          let v_entry = ref (v_owner.(!v_page)) in
          let v_outcome = ref (1) in
          (if (!v_entry < 0) then begin
            v_outcome := 5;
            (begin
              while (v_accessed.(!v_hand) <> 0) do
                v_accessed.(!v_hand) <- 0;
                v_hand := ((!v_hand + 1) mod 27);
                ();
                ()
              done
            end);
            v_entry := !v_hand;
            (if (v_pages.(!v_entry) >= 0) then begin
              v_owner.(v_pages.(!v_entry)) <- (~-(1));
              (if (v_dirty.(!v_entry) <> 0) then begin
                v_outcome := (!v_outcome + 17);
                ()
              end else begin
                ()
              end);
              ()
            end else begin
              ()
            end);
            v_dirty.(!v_entry) <- 0;
            v_pages.(!v_entry) <- !v_page;
            v_owner.(!v_page) <- !v_entry;
            v_hand := ((!v_hand + 1) mod 27);
            ()
          end else begin
            ()
          end);
          v_accessed.(!v_entry) <- 1;
          (if (((!v_operation + (!v_tenant * 7)) mod 31) < 7) then begin
            v_dirty.(!v_entry) <- 1;
            ()
          end else begin
            ()
          end);
          v_digest := (((((!v_digest * 31) + (11 * !v_page)) + (7 * !v_outcome)) + !v_hand) mod 16777213);
          ();
          v_operation := (!v_operation + 1);
          ();
          ()
        done
      end);
      ();
      v_tenant := (!v_tenant + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
