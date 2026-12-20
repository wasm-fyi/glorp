exception StopLoop
exception NextIteration

let v_frame = Array.make 600 0
let v_encoded = Array.make 1204 0

let rec p_write_frame argument_length =
  let v_length = ref argument_length in
  let v_destination = ref (0) in
  v_encoded.(!v_destination) <- 192;
  v_destination := (!v_destination + 1);
  (begin
    let v_i = ref (0) in
    while (!v_i < !v_length) do
      let v_value = ref (v_frame.(!v_i)) in
      (if ((!v_value = 192) || (!v_value = 219)) then begin
        v_encoded.(!v_destination) <- 219;
        v_destination := (!v_destination + 1);
        v_encoded.(!v_destination) <- (if (!v_value = 192) then 220 else 221);
        ()
      end else begin
        v_encoded.(!v_destination) <- !v_value;
        ()
      end);
      v_destination := (!v_destination + 1);
      ();
      v_i := (!v_i + 1);
      ();
      ()
    done
  end);
  v_encoded.(!v_destination) <- 192;
  (!v_destination + 1)

and p_decode_frame argument_size argument_digest_before =
  let v_size = ref argument_size in
  let v_digest_before = ref argument_digest_before in
  let exception AppReturn of int in
  try
    let v_cursor = ref (1) in
    let v_decoded = ref (0) in
    let v_digest = ref (!v_digest_before) in
    (begin
      while (!v_cursor < (!v_size - 1)) do
        let v_value = ref (v_encoded.(!v_cursor)) in
        v_cursor := (!v_cursor + 1);
        (if (!v_value = 219) then begin
          let v_marker = ref (v_encoded.(!v_cursor)) in
          v_cursor := (!v_cursor + 1);
          (if (!v_marker = 220) then begin
            v_value := 192;
            ()
          end else begin
            (if (!v_marker = 221) then begin
              v_value := 219;
              ()
            end else begin
              raise (AppReturn ((~-(1))));
              ()
            end);
            ()
          end);
          ()
        end else begin
          ()
        end);
        (if (v_frame.(!v_decoded) <> !v_value) then begin
          raise (AppReturn ((~-(1))));
          ()
        end else begin
          ()
        end);
        v_digest := ((((!v_digest * 31) + !v_value) + (!v_decoded mod 29)) mod 16777213);
        v_decoded := (!v_decoded + 1);
        ();
        ()
      done
    end);
    raise (AppReturn (((((!v_digest * 31) + (!v_size * 11)) + !v_decoded) mod 16777213)));
    ();
    0
  with AppReturn result -> result

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_packet = ref (0) in
    while (!v_packet < 321) do
      let v_length = ref ((19 + (((!v_packet * 41) + ((!v_packet / 7) * 13)) mod 552))) in
      (begin
        let v_index = ref (0) in
        while (!v_index < !v_length) do
          let v_number = ref (((((!v_index * 13) + ((!v_index / 17) * 31)) + (!v_packet * 7)) mod 256)) in
          v_frame.(!v_index) <- (if ((!v_index mod 47) = 7) then 192 else !v_number);
          ();
          v_index := (!v_index + 1);
          ();
          ()
        done
      end);
      let v_encoded_size = ref ((p_write_frame (!v_length))) in
      v_digest := (p_decode_frame (!v_encoded_size) (!v_digest));
      ();
      v_packet := (!v_packet + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
