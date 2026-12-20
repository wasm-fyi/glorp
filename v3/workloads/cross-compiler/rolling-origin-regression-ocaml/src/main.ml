(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let past_input = Array.make 89 0
let past_output = Array.make 89 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let channel = ref (0) in
    while (!channel < 32) do
      let n = ref (0) in
      let slot = ref (0) in
      let sx = ref (0) in
      let sy = ref (0) in
      let sxx = ref (0) in
      let sxy = ref (0) in
      let t = ref (0) in
      while (!t < 8192) do
        let input_value = ref (((((!t * 37) + (!channel * 13)) + ((!t / 41) * 17)) mod 128)) in
        let response = ref (((160 + (!input_value * (4 + (((!t / 641) + !channel) mod 5)))) + (((!t * 113) + (!channel * 31)) mod 61))) in
        if (!n > 4) then begin
          let variance = ref (((!n * !sxx) - (!sx * !sx))) in
          let covariance = ref (((!n * !sxy) - (!sx * !sy))) in
          let slope = ref (0) in
          if (!variance > 0) then begin
            slope := ((4 * !covariance) / !variance);
          end;
          let center = ref ((!sy / !n)) in
          let origin = ref ((!sx / !n)) in
          let forecast = ref ((!center + ((!slope * (!input_value - !origin)) / 4))) in
          let deviation = ref ((!response - !forecast)) in
          if (!deviation < 0) then begin
            deviation := (0 - !deviation);
          end;
          digest := (mix (!digest) ((((!deviation * 31) + (4 * !forecast)) + 8192)));
        end;
        if (!n = 89) then begin
          let old_x = ref (past_input.(!slot)) in
          let old_y = ref (past_output.(!slot)) in
          sx := (!sx - !old_x);
          sy := (!sy - !old_y);
          sxx := (!sxx - (!old_x * !old_x));
          sxy := (!sxy - (!old_x * !old_y));
        end else begin
          n := (!n + 1);
        end;
        past_input.(!slot) <- !input_value;
        past_output.(!slot) <- !response;
        sx := (!sx + !input_value);
        sy := (!sy + !response);
        sxx := (!sxx + (!input_value * !input_value));
        sxy := (!sxy + (!input_value * !response));
        slot := ((!slot + 1) mod 89);
        t := (!t + 1);
      done;
      channel := (!channel + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
