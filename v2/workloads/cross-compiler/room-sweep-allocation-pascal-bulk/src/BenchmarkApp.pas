library BenchmarkApp;

{$mode objfpc}

var
  v_active_heap: array[0..2047] of LongInt;
  v_start_heads: array[0..719] of LongInt;
  v_event_links: array[0..2047] of LongInt;
  v_release_times: array[0..2047] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_day, v_minute, v_event_id, v_start, v_used, v_peak, v_removing, v_replacement, v_slot, v_fixing, v_child, v_release, v_parent: LongInt;
begin
  FillChar(v_active_heap, SizeOf(v_active_heap), 0);
  FillChar(v_start_heads, SizeOf(v_start_heads), 0);
  FillChar(v_event_links, SizeOf(v_event_links), 0);
  FillChar(v_release_times, SizeOf(v_release_times), 0);
    v_digest := 17;
    v_day := 0;
    while (v_day < 24) do begin
      v_minute := 0;
      while (v_minute < 720) do begin
        v_start_heads[v_minute] := 0;
        v_minute := (v_minute + 1);
      end;
      v_event_id := 1;
      while (v_event_id < 2048) do begin
        v_start := (((v_event_id * 101) + (((v_event_id mod 17) * v_day) * 13)) mod 720);
        if ((v_event_id mod 5) < 2) then begin
          v_start := (220 + (v_event_id mod 96));
        end;
        v_event_links[v_event_id] := v_start_heads[v_start];
        v_start_heads[v_start] := v_event_id;
        v_release_times[v_event_id] := ((v_start + 5) + (((v_event_id * 19) + (v_day * 11)) mod 125));
        v_event_id := (v_event_id + 1);
      end;
      v_used := 0;
      v_peak := 0;
      v_minute := 0;
      while (v_minute < 720) do begin
        v_removing := 1;
        while (v_removing > 0) do begin
          if (v_used = 0) then begin
            v_removing := 0;
          end else if (v_active_heap[0] > v_minute) then begin
            v_removing := 0;
          end else begin
            v_used := (v_used - 1);
            v_replacement := v_active_heap[v_used];
            v_slot := 0;
            v_fixing := 1;
            while (v_fixing > 0) do begin
              v_child := ((2 * v_slot) + 1);
              if (v_child >= v_used) then begin
                v_fixing := 0;
              end else begin
                if ((v_child + 1) < v_used) then begin
                  if (v_active_heap[(v_child + 1)] < v_active_heap[v_child]) then begin
                    v_child := (v_child + 1);
                  end;
                end;
                if (v_active_heap[v_child] >= v_replacement) then begin
                  v_fixing := 0;
                end else begin
                  v_active_heap[v_slot] := v_active_heap[v_child];
                  v_slot := v_child;
                end;
              end;
            end;
            v_active_heap[v_slot] := v_replacement;
          end;
        end;
        v_event_id := v_start_heads[v_minute];
        while (v_event_id > 0) do begin
          v_release := v_release_times[v_event_id];
          v_slot := v_used;
          v_fixing := 1;
          while ((v_slot > 0) and (v_fixing > 0)) do begin
            v_parent := ((v_slot - 1) div 2);
            if (v_active_heap[v_parent] <= v_release) then begin
              v_fixing := 0;
            end else begin
              v_active_heap[v_slot] := v_active_heap[v_parent];
              v_slot := v_parent;
            end;
          end;
          v_active_heap[v_slot] := v_release;
          v_used := (v_used + 1);
          if (v_used > v_peak) then begin
            v_peak := v_used;
          end;
          v_event_id := v_event_links[v_event_id];
        end;
        v_digest := v_mix(v_digest, v_used);
        v_minute := (v_minute + 1);
      end;
      v_digest := v_mix(v_digest, v_peak);
      v_day := (v_day + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
