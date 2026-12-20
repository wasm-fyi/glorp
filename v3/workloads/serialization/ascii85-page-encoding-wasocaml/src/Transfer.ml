exception StopLoop
exception NextIteration

let v_drawing = Array.make 384 0
let v_encoded = Array.make 480 0
let v_digits = Array.make 5 0

let rec p_encode argument_length =
  let v_length = ref argument_length in
  let v_used = ref (0) in
  (begin
    let v_offset = ref (0) in
    while (!v_offset < !v_length) do
      let v_available = ref ((!v_length - !v_offset)) in
      let v_count = ref ((if (!v_available > 4) then 4 else !v_available)) in
      let v_nonzero = ref (0) in
      (begin
        let v_digit = ref (0) in
        while (!v_digit < 5) do
          v_digits.(!v_digit) <- 0;
          ();
          v_digit := (!v_digit + 1);
          ();
          ()
        done
      end);
      (begin
        let v_octet = ref (0) in
        while (!v_octet < 4) do
          let v_carry = ref ((if (!v_octet < !v_count) then v_drawing.((!v_offset + !v_octet)) else 0)) in
          v_nonzero := (!v_nonzero + !v_carry);
          (begin
            let v_digit = ref (4) in
            while (!v_digit >= 0) do
              let v_amount = ref (((256 * v_digits.(!v_digit)) + !v_carry)) in
              v_digits.(!v_digit) <- (!v_amount mod 85);
              v_carry := (!v_amount / 85);
              ();
              v_digit := (!v_digit - 1);
              ();
              ()
            done
          end);
          ();
          v_octet := (!v_octet + 1);
          ();
          ()
        done
      end);
      (if ((!v_nonzero = 0) && (!v_count = 4)) then begin
        v_encoded.(!v_used) <- 122;
        v_used := (!v_used + 1);
        ()
      end else begin
        (begin
          let v_digit = ref (0) in
          while (!v_digit < (!v_count + 1)) do
            v_encoded.(!v_used) <- (33 + v_digits.(!v_digit));
            v_used := (!v_used + 1);
            ();
            v_digit := (!v_digit + 1);
            ();
            ()
          done
        end);
        ()
      end);
      v_offset := (!v_offset + 3);
      ();
      v_offset := (!v_offset + 1);
      ();
      ()
    done
  end);
  !v_used

and benchmark () =
  let v_digest = ref (17) in
  (begin
    let v_page = ref (0) in
    while (!v_page < 253) do
      let v_length = ref ((39 + (((71 * !v_page) + (29 * (!v_page / 7))) mod 319))) in
      (begin
        let v_pos = ref (0) in
        while (!v_pos < !v_length) do
          let v_word = ref ((!v_pos / 4)) in
          let v_value = ref ((if (((!v_word + (3 * !v_page)) mod 11) < 2) then 0 else ((((19 * !v_pos) + (11 * !v_page)) + (31 * !v_word)) mod 256))) in
          v_drawing.(!v_pos) <- !v_value;
          ();
          v_pos := (!v_pos + 1);
          ();
          ()
        done
      end);
      let v_used = ref ((p_encode (!v_length))) in
      (begin
        let v_i = ref (0) in
        while (!v_i < !v_used) do
          v_digest := ((((31 * !v_digest) + v_encoded.(!v_i)) + (!v_i mod 17)) mod 16777213);
          ();
          v_i := (!v_i + 1);
          ();
          ()
        done
      end);
      v_digest := (((31 * !v_digest) + !v_used) mod 16777213);
      ();
      v_page := (!v_page + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
