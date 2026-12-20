exception StopLoop
exception NextIteration

let v_seen = Array.make 768 0
let v_high = Array.make 16 0

let rec benchmark () =
  (begin
    let v_i = ref (0) in
    while (!v_i < 768) do
      v_seen.(!v_i) <- (~-(1));
      ();
      v_i := (!v_i + 1);
      ();
      ()
    done
  end);
  (begin
    let v_i = ref (0) in
    while (!v_i < 16) do
      v_high.(!v_i) <- (65515 + !v_i);
      ();
      v_i := (!v_i + 1);
      ();
      ()
    done
  end);
  let v_digest = ref (17) in
  (begin
    let v_tick = ref (0) in
    while (!v_tick < 4832) do
      let v_lane = ref ((((!v_tick * 13) + (!v_tick / 21)) mod 16)) in
      let v_absolute = ref (((65500 + (!v_tick / 5)) + !v_lane)) in
      (if ((!v_tick mod 11) < 3) then begin
        v_absolute := (!v_absolute - ((!v_tick * 9) mod 55));
        ()
      end else begin
        ()
      end);
      let v_wire = ref ((!v_absolute mod 65536)) in
      let v_center = ref (v_high.(!v_lane)) in
      let v_offset = ref (((((!v_wire - (!v_center mod 65536)) + 98304) mod 65536) - 32768)) in
      let v_sequence = ref ((!v_center + !v_offset)) in
      let v_status = ref (1) in
      (if (!v_offset <= (~-(48))) then begin
        v_status := 3;
        ()
      end else begin
        let v_slot = ref (((!v_lane * 48) + (!v_sequence mod 48))) in
        (if (v_seen.(!v_slot) = !v_sequence) then begin
          v_status := 2;
          ()
        end else begin
          v_seen.(!v_slot) <- !v_sequence;
          (if (!v_sequence > !v_center) then begin
            v_high.(!v_lane) <- !v_sequence;
            ()
          end else begin
            ()
          end);
          ()
        end);
        ()
      end);
      v_digest := (((((!v_digest * 31) + (!v_lane * 3)) + (!v_status * 113)) + (!v_wire mod 149)) mod 16777213);
      ();
      v_tick := (!v_tick + 1);
      ();
      ()
    done
  end);
  !v_digest

let () = Callback.register "benchmark" benchmark
