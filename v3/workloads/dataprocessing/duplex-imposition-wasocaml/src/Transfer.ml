exception StopLoop
exception NextIteration

let v_sides = Array.make 176 0

let rec p_sheet_page argument_index argument_pages =
  let v_index = ref argument_index in
  let v_pages = ref argument_pages in
  (if (!v_index < !v_pages) then (!v_index + 1) else 0)

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_order = ref (0) in
    while (!v_order < 131) do
      let v_page_count = ref ((5 + (((!v_order * 47) + ((!v_order / 7) * 31)) mod 158))) in
      let v_written = ref (0) in
      let v_start = ref (0) in
      (begin
        while (!v_start < !v_page_count) do
          let v_left = ref ((!v_page_count - !v_start)) in
          let v_max_signature = ref ((if ((!v_order mod 5) < 2) then 24 else 32)) in
          let v_pages = ref ((if (!v_left < !v_max_signature) then !v_left else !v_max_signature)) in
          let v_padded = ref ((((!v_pages + 3) / 4) * 4)) in
          (begin
            let v_sheet = ref (0) in
            while (!v_sheet < (!v_padded / 4)) do
              let v_lo = ref ((!v_sheet * 2)) in
              let v_hi = ref (((!v_padded - 1) - !v_lo)) in
              let v_a = ref ((p_sheet_page (!v_hi) (!v_pages))) in
              let v_b = ref ((p_sheet_page (!v_lo) (!v_pages))) in
              let v_c = ref ((p_sheet_page ((!v_lo + 1)) (!v_pages))) in
              let v_d = ref ((p_sheet_page ((!v_hi - 1)) (!v_pages))) in
              v_sides.(!v_written) <- (if (!v_a = 0) then 0 else (!v_a + !v_start));
              v_sides.((!v_written + 1)) <- (if (!v_b = 0) then 0 else (!v_b + !v_start));
              (if ((!v_order mod 3) = 1) then begin
                v_sides.((!v_written + 2)) <- (if (!v_d = 0) then 0 else (!v_d + !v_start));
                v_sides.((!v_written + 3)) <- (if (!v_c = 0) then 0 else (!v_c + !v_start));
                ()
              end else begin
                v_sides.((!v_written + 2)) <- (if (!v_c = 0) then 0 else (!v_c + !v_start));
                v_sides.((!v_written + 3)) <- (if (!v_d = 0) then 0 else (!v_d + !v_start));
                ()
              end);
              v_written := (!v_written + 4);
              ();
              v_sheet := (!v_sheet + 1);
              ();
              ()
            done
          end);
          v_start := (!v_start + !v_pages);
          ();
          ()
        done
      end);
      (begin
        let v_side = ref (0) in
        while (!v_side < !v_written) do
          v_digest := ((((!v_digest * 31) + (v_sides.(!v_side) * 5)) + (!v_side mod 4)) mod 16777213);
          ();
          v_side := (!v_side + 1);
          ();
          ()
        done
      end);
      ();
      v_order := (!v_order + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
