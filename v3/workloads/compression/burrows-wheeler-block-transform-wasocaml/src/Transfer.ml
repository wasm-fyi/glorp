exception StopLoop
exception NextIteration

let v_text = Array.make 512 0
let v_rows = Array.make 512 0
let v_temporary = Array.make 512 0
let v_classes = Array.make 512 0
let v_nextClass = Array.make 512 0
let v_counts = Array.make 512 0
let v_column = Array.make 512 0
let v_mapping = Array.make 512 0

let rec p_offsets argument_size =
  let v_size = ref argument_size in
  let v_previous = ref (0) in
  (begin
    let v_i = ref (0) in
    while (!v_i < !v_size) do
      let v_old = ref (v_counts.(!v_i)) in
      v_counts.(!v_i) <- !v_previous;
      v_previous := (!v_previous + !v_old);
      ();
      v_i := (!v_i + 1);
      ();
      ()
    done
  end);
  ()

and p_transform argument_length =
  let v_length = ref argument_length in
  (begin
    let v_shift = ref (0) in
    while (!v_shift < !v_length) do
      v_classes.(!v_shift) <- v_text.(!v_shift);
      ();
      v_shift := (!v_shift + 1);
      ();
      ()
    done
  end);
  let v_bound = ref (128) in
  let v_width = ref (1) in
  (begin
    while (!v_width < !v_length) do
      (begin
        let v_i = ref (0) in
        while (!v_i < !v_bound) do
          v_counts.(!v_i) <- 0;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < !v_length) do
          v_counts.(v_classes.(((!v_i + !v_width) mod !v_length))) <- (v_counts.(v_classes.(((!v_i + !v_width) mod !v_length))) + 1);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      ignore (p_offsets (!v_bound));
      (begin
        let v_i = ref (0) in
        while (!v_i < !v_length) do
          let v_key = ref (v_classes.(((!v_i + !v_width) mod !v_length))) in
          v_temporary.(v_counts.(!v_key)) <- !v_i;
          v_counts.(!v_key) <- (v_counts.(!v_key) + 1);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < !v_bound) do
          v_counts.(!v_i) <- 0;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      (begin
        let v_i = ref (0) in
        while (!v_i < !v_length) do
          v_counts.(v_classes.(v_temporary.(!v_i))) <- (v_counts.(v_classes.(v_temporary.(!v_i))) + 1);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      ignore (p_offsets (!v_bound));
      (begin
        let v_i = ref (0) in
        while (!v_i < !v_length) do
          let v_row = ref (v_temporary.(!v_i)) in
          let v_key = ref (v_classes.(!v_row)) in
          v_rows.(v_counts.(!v_key)) <- !v_row;
          v_counts.(!v_key) <- (v_counts.(!v_key) + 1);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      let v_group = ref (0) in
      v_nextClass.(v_rows.(0)) <- !v_group;
      (begin
        let v_i = ref (1) in
        while (!v_i < !v_length) do
          let v_a = ref (v_rows.((!v_i - 1))) in
          let v_b = ref (v_rows.(!v_i)) in
          (if ((v_classes.(!v_a) <> v_classes.(!v_b)) || (v_classes.(((!v_a + !v_width) mod !v_length)) <> v_classes.(((!v_b + !v_width) mod !v_length)))) then begin
            v_group := (!v_group + 1);
            ()
          end else begin
            ()
          end);
          v_nextClass.(!v_b) <- !v_group;
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      v_bound := (!v_group + 1);
      (begin
        let v_i = ref (0) in
        while (!v_i < !v_length) do
          v_classes.(!v_i) <- v_nextClass.(!v_i);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      v_width := (!v_width * 2);
      ();
      ()
    done
  end);
  let v_origin = ref ((~-(1))) in
  (begin
    let v_row = ref (0) in
    while (!v_row < !v_length) do
      let v_shift = ref (v_rows.(!v_row)) in
      v_column.(!v_row) <- v_text.((((!v_shift + !v_length) - 1) mod !v_length));
      (if (!v_shift = 0) then begin
        v_origin := !v_row;
        ()
      end else begin
        ()
      end);
      ();
      v_row := (!v_row + 1);
      ();
      ()
    done
  end);
  !v_origin

and p_invert argument_length argument_origin =
  let v_length = ref argument_length in
  let v_origin = ref argument_origin in
  let exception AppReturn of bool in
  try
    (begin
      let v_letter = ref (0) in
      while (!v_letter < 128) do
        v_counts.(!v_letter) <- 0;
        ();
        v_letter := (!v_letter + 1);
        ();
        ()
      done
    end);
    (begin
      let v_i = ref (0) in
      while (!v_i < !v_length) do
        v_counts.(v_column.(!v_i)) <- (v_counts.(v_column.(!v_i)) + 1);
        ();
        v_i := (!v_i + 1);
        ();
        ()
      done
    end);
    ignore (p_offsets (128));
    (begin
      let v_i = ref (0) in
      while (!v_i < !v_length) do
        let v_letter = ref (v_column.(!v_i)) in
        v_mapping.(!v_i) <- v_counts.(!v_letter);
        v_counts.(!v_letter) <- (v_counts.(!v_letter) + 1);
        ();
        v_i := (!v_i + 1);
        ();
        ()
      done
    end);
    let v_row = ref (!v_origin) in
    (begin
      let v_pos = ref ((!v_length - 1)) in
      while (!v_pos >= 0) do
        (if (v_text.(!v_pos) <> v_column.(!v_row)) then begin
          raise (AppReturn (false));
          ()
        end else begin
          ()
        end);
        v_row := v_mapping.(!v_row);
        ();
        v_pos := (!v_pos - 1);
        ();
        ()
      done
    end);
    raise (AppReturn (true));
    ();
    false
  with AppReturn result -> result

and benchmark () =
  let exception AppReturn of int in
  try
    let v_digest = ref (17) in
    (begin
      let v_block = ref (0) in
      while (!v_block < 211) do
        let v_size = ref ((257 + (((!v_block * 137) + ((!v_block / 7) * 71)) mod 255))) in
        (begin
          let v_offset = ref (0) in
          while (!v_offset < (!v_size - 1)) do
            let v_segment = ref ((!v_offset / 31)) in
            v_text.(!v_offset) <- (21 + ((((!v_segment * 29) + (!v_block * 37)) + ((!v_offset mod 31) * (1 + (!v_segment mod 5)))) mod 97));
            ();
            v_offset := (!v_offset + 1);
            ();
            ()
          done
        end);
        v_text.((!v_size - 1)) <- 0;
        let v_origin = ref ((p_transform (!v_size))) in
        (if ((!v_origin < 0) || (not ((p_invert (!v_size) (!v_origin))))) then begin
          raise (AppReturn ((~-(1))));
          ()
        end else begin
          ()
        end);
        v_digest := (p_modFold (!v_digest) (!v_origin));
        (begin
          let v_i = ref (0) in
          while (!v_i < !v_size) do
            v_digest := (p_modFold (!v_digest) ((v_column.(!v_i) + (!v_i mod 17))));
            ();
            v_i := (!v_i + 1);
            ();
            ()
          done
        end);
        ();
        v_block := (!v_block + 1);
        ();
        ()
      done
    end);
    raise (AppReturn (!v_digest));
    ();
    0
  with AppReturn result -> result

and p_modFold argument_digest argument_value =
  let v_digest = ref argument_digest in
  let v_value = ref argument_value in
  (((31 * !v_digest) + !v_value) mod 16777213)

let () = Callback.register "benchmark" benchmark
