(* OCaml bytecode compiled directly by wasm_of_ocaml. *)
external install : (int -> int) -> unit = "glorp_install"
exception Result of int
let input_values = Array.make 2048 0
let full_width = Array.make 33 0
let packed_bytes = Array.make 4096 0
let patches = Array.make 2048 0
let patch_signatures = Array.make 2048 0

let mix digest value =
  try
    raise (Result ((((digest * 31) + value) mod 16777213)));
    0
  with Result n -> n

let benchmark () =
  try
    let digest = ref (17) in
    let page = ref (0) in
    while (!page < 32) do
      let pos = ref (0) in
      while (!pos < 2048) do
        let value = ref (((((!pos * 73) + (!page * 97)) + ((!pos / 31) * 191)) mod (31 + (29 * (((!pos / 128) + !page) mod 13))))) in
        if ((((!pos * 31) + (!page * 13)) mod 97) < 4) then begin
          value := ((!value + 5300) + (((!pos * 131) + (!page * 173)) mod 32768));
        end;
        input_values.(!pos) <- !value;
        pos := (!pos + 1);
      done;
      let block_id = ref (0) in
      let used = ref (0) in
      let total_width = ref (0) in
      let write_index = ref (0) in
      let accumulator = ref (0) in
      let factor = ref (1) in
      while (!block_id < 32) do
        let index = ref ((!block_id * 64)) in
        let width = ref (0) in
        let power = ref (1) in
        let more = ref (1) in
        while (!more > 0) do
          let spikes = ref (0) in
          let sample = ref (0) in
          while (!sample < 64) do
            if (input_values.((!index + !sample)) >= !power) then begin
              spikes := (!spikes + 1);
            end;
            sample := (!sample + 1);
          done;
          if (!spikes <= 8) then begin
            more := 0;
          end else begin
            width := (!width + 1);
            power := (!power * 2);
          end;
        done;
        full_width.(!block_id) <- !power;
        total_width := (!total_width + (64 * !width));
        let sample = ref (0) in
        while (!sample < 64) do
          let value = ref (input_values.((!index + !sample))) in
          accumulator := (!accumulator + ((!value mod !power) * !factor));
          factor := (!factor * !power);
          while (!factor >= 256) do
            packed_bytes.(!write_index) <- (!accumulator mod 256);
            accumulator := (!accumulator / 256);
            factor := (!factor / 256);
            write_index := (!write_index + 1);
          done;
          if (!value >= !power) then begin
            patches.(!used) <- !value;
            patch_signatures.(!used) <- (!index + !sample);
            used := (!used + 1);
          end;
          sample := (!sample + 1);
        done;
        block_id := (!block_id + 1);
      done;
      if (!factor > 1) then begin
        packed_bytes.(!write_index) <- !accumulator;
      end;
      digest := (mix (!digest) (!total_width));
      digest := (mix (!digest) (!used));
      pos := 0;
      let next_patch = ref (0) in
      let read_index = ref (0) in
      accumulator := 0;
      factor := 1;
      while (!pos < 2048) do
        let width_index = ref ((!pos / 64)) in
        let power = ref (full_width.(!width_index)) in
        while (!factor < !power) do
          accumulator := (!accumulator + (packed_bytes.(!read_index) * !factor));
          factor := (!factor * 256);
          read_index := (!read_index + 1);
        done;
        let value = ref ((!accumulator mod !power)) in
        accumulator := (!accumulator / !power);
        factor := (!factor / !power);
        if (!next_patch < !used) then begin
          if (patch_signatures.(!next_patch) = !pos) then begin
            value := patches.(!next_patch);
            next_patch := (!next_patch + 1);
          end;
        end;
        digest := (mix (!digest) (!value));
        pos := (!pos + 1);
      done;
      page := (!page + 1);
    done;
    raise (Result (!digest));
    0
  with Result n -> n

let () = install (fun _ -> benchmark ())
