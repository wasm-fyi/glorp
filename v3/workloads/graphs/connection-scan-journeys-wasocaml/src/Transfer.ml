exception StopLoop
exception NextIteration

let v_destination = Array.make 768 0
let v_origin = Array.make 768 0
let v_departure = Array.make 768 0
let v_arrival = Array.make 768 0
let v_labels = Array.make 48 0
let v_boardings = Array.make 48 0

let rec benchmark () =
  let v_checksum = ref (17) in
  (begin
    let v_timetable = ref (0) in
    while (!v_timetable < 23) do
      (begin
        let v_leg = ref (0) in
        while (!v_leg < 768) do
          let v_from = ref (((((!v_leg * 13) + (!v_timetable * 29)) + ((!v_leg / 17) * 7)) mod 48)) in
          let v_distance = ref ((1 + (((!v_leg * 11) + (!v_timetable * 5)) mod 15))) in
          v_origin.(!v_leg) <- !v_from;
          v_destination.(!v_leg) <- ((!v_from + !v_distance) mod 48);
          v_departure.(!v_leg) <- ((!v_leg * 3) + ((!v_leg + !v_timetable) mod 3));
          v_arrival.(!v_leg) <- (((v_departure.(!v_leg) + 9) + (2 * !v_distance)) + (((!v_leg * 7) + !v_timetable) mod 37));
          ();
          v_leg := (!v_leg + 1);
          ();
          ()
        done
      end);
      (begin
        let v_query = ref (0) in
        while (!v_query < 81) do
          (begin
            let v_stop = ref (0) in
            while (!v_stop < 48) do
              v_labels.(!v_stop) <- 8192;
              v_boardings.(!v_stop) <- 1024;
              ();
              v_stop := (!v_stop + 1);
              ();
              ()
            done
          end);
          let v_source = ref ((((!v_query * 13) + (!v_timetable * 11)) mod 48)) in
          let v_start = ref ((((!v_query * 29) + (!v_timetable * 73)) mod 1320)) in
          v_labels.(!v_source) <- !v_start;
          v_boardings.(!v_source) <- 0;
          (begin
            let v_edge = ref (0) in
            while (!v_edge < 768) do
              let v_from = ref (v_origin.(!v_edge)) in
              let v_to = ref (v_destination.(!v_edge)) in
              let v_walks = ref ((if (v_boardings.(!v_from) > 0) then (4 + (!v_from mod 7)) else 0)) in
              (if ((v_labels.(!v_from) + !v_walks) <= v_departure.(!v_edge)) then begin
                let v_incomingHops = ref ((v_boardings.(!v_from) + 1)) in
                (if ((v_arrival.(!v_edge) < v_labels.(!v_to)) || ((v_arrival.(!v_edge) = v_labels.(!v_to)) && (!v_incomingHops < v_boardings.(!v_to)))) then begin
                  v_labels.(!v_to) <- v_arrival.(!v_edge);
                  v_boardings.(!v_to) <- !v_incomingHops;
                  ()
                end else begin
                  ()
                end);
                ()
              end else begin
                ()
              end);
              ();
              v_edge := (!v_edge + 1);
              ();
              ()
            done
          end);
          (begin
            let v_stop = ref (0) in
            while (!v_stop < 48) do
              let v_result = ref ((if (v_labels.(!v_stop) = 8192) then (41 + !v_stop) else ((v_labels.(!v_stop) - !v_start) + (101 * v_boardings.(!v_stop))))) in
              v_checksum := (((31 * !v_checksum) + !v_result) mod 16777213);
              ();
              v_stop := (!v_stop + 1);
              ();
              ()
            done
          end);
          ();
          v_query := (!v_query + 1);
          ();
          ()
        done
      end);
      ();
      v_timetable := (!v_timetable + 1);
      ();
      ()
    done
  end);
  !v_checksum

let () = Callback.register "benchmark" benchmark
