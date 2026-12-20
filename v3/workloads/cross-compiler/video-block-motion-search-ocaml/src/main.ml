(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let first_frame = Array.make 3072 0
let second_frame = Array.make 3072 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let pair_id = ref (0) in
    while (!pair_id < 18) do
      let sample = ref (0) in
      while (!sample < 3072) do
        let y = ref ((!sample / 64)) in
        let x = ref ((!sample mod 64)) in
        first_frame.(!sample) <- (((((!x * 97) + (!y * 131)) + (((!x / 9) * (!y / 7)) * 43)) + (!pair_id * 19)) mod 256);
        sample := (!sample + 1);
      done;
      sample := 0;
      while (!sample < 3072) do
        let y = ref ((!sample / 64)) in
        let x = ref ((!sample mod 64)) in
        let sx = ref ((((((!x + 64) + ((!x / 21) * 2)) - (!pair_id mod 5)) - 1) mod 64)) in
        let sy = ref ((((((!y + 48) + ((!y / 17) * 3)) - (!pair_id mod 7)) - 1) mod 48)) in
        second_frame.(!sample) <- ((first_frame.(((!sy * 64) + !sx)) + (((!sample * 17) + (!pair_id * 19)) mod 7)) mod 256);
        sample := (!sample + 1);
      done;
      let y = ref (4) in
      while (!y < 36) do
        let x = ref (4) in
        while (!x < 52) do
          let vertical = ref (0) in
          let winner = ref (100000) in
          let mv = ref (0) in
          while (!vertical < 9) do
            let horizontal = ref (0) in
            while (!horizontal < 9) do
              let fx = ref (((!x + !horizontal) - 4)) in
              let fy = ref (((!y + !vertical) - 4)) in
              let error_value = ref (0) in
              let j = ref (0) in
              while (!j < 8) do
                let i = ref (0) in
                while (!i < 8) do
                  let diff = ref ((first_frame.(((((!fy + !j) * 64) + !fx) + !i)) - second_frame.(((((!y + !j) * 64) + !x) + !i)))) in
                  if (!diff < 0) then begin
                    diff := (0 - !diff);
                  end;
                  error_value := (!error_value + !diff);
                  i := (!i + 1);
                done;
                j := (!j + 1);
              done;
              let dx = ref ((!horizontal - 4)) in
              let dy = ref ((!vertical - 4)) in
              error_value := (((!error_value * 17) + (!dx * !dx)) + (!dy * !dy));
              if (!error_value < !winner) then begin
                winner := !error_value;
                mv := ((9 * !vertical) + !horizontal);
              end;
              horizontal := (!horizontal + 1);
            done;
            vertical := (!vertical + 1);
          done;
          digest := (mix (!digest) (!mv));
          digest := (mix (!digest) (!winner));
          x := (!x + 8);
        done;
        y := (!y + 8);
      done;
      pair_id := (!pair_id + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
