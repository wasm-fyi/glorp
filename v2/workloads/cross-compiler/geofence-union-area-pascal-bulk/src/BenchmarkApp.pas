library BenchmarkApp;

{$mode objfpc}

var
  v_change_head: array[0..256] of LongInt;
  v_event_next: array[0..1024] of LongInt;
  v_event_lower: array[0..1024] of LongInt;
  v_event_upper: array[0..1024] of LongInt;
  v_coverage_units: array[0..191] of LongInt;
  v_previous_mask: array[0..191] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_zone, v_x, v_y, v_item, v_left, v_lower, v_right, v_upper, v_opening, v_closing, v_area, v_perimeter, v_event_id, v_direction, v_below, v_state: LongInt;
begin
  FillChar(v_change_head, SizeOf(v_change_head), 0);
  FillChar(v_event_next, SizeOf(v_event_next), 0);
  FillChar(v_event_lower, SizeOf(v_event_lower), 0);
  FillChar(v_event_upper, SizeOf(v_event_upper), 0);
  FillChar(v_coverage_units, SizeOf(v_coverage_units), 0);
  FillChar(v_previous_mask, SizeOf(v_previous_mask), 0);
    v_digest := 17;
    v_zone := 0;
    while (v_zone < 30) do begin
      v_x := 0;
      while (v_x <= 256) do begin
        v_change_head[v_x] := 0;
        v_x := (v_x + 1);
      end;
      v_y := 0;
      while (v_y < 192) do begin
        v_coverage_units[v_y] := 0;
        v_previous_mask[v_y] := 0;
        v_y := (v_y + 1);
      end;
      v_item := 0;
      while (v_item < 512) do begin
        v_left := ((((v_item * 73) + ((v_item div 17) * 47)) + (v_zone * 37)) mod 256);
        v_lower := ((((v_item * 31) + ((v_item div 19) * 13)) + (v_zone * 71)) mod 192);
        v_right := ((v_left + 1) + (((v_item * 19) + (v_zone * 17)) mod 27));
        v_upper := ((v_lower + 1) + (((v_item * 83) + (v_zone * 41)) mod 19));
        if (v_right > 256) then begin
          v_right := 256;
        end;
        if (v_upper > 192) then begin
          v_upper := 192;
        end;
        v_opening := ((v_item * 2) + 1);
        v_closing := (v_opening + 1);
        v_event_next[v_opening] := v_change_head[v_left];
        v_event_lower[v_opening] := v_lower;
        v_event_upper[v_opening] := v_upper;
        v_change_head[v_left] := v_opening;
        v_event_next[v_closing] := v_change_head[v_right];
        v_event_lower[v_closing] := v_lower;
        v_event_upper[v_closing] := v_upper;
        v_change_head[v_right] := v_closing;
        v_item := (v_item + 1);
      end;
      v_area := 0;
      v_perimeter := 0;
      v_x := 0;
      while (v_x <= 256) do begin
        v_event_id := v_change_head[v_x];
        while (v_event_id > 0) do begin
          v_y := v_event_lower[v_event_id];
          v_upper := v_event_upper[v_event_id];
          v_direction := 1;
          if ((v_event_id mod 2) = 0) then begin
            v_direction := (-1);
          end;
          while (v_y < v_upper) do begin
            v_coverage_units[v_y] := (v_coverage_units[v_y] + v_direction);
            v_y := (v_y + 1);
          end;
          v_event_id := v_event_next[v_event_id];
        end;
        v_y := 0;
        v_below := 0;
        while (v_y < 192) do begin
          v_state := 0;
          if (v_coverage_units[v_y] > 0) then begin
            v_state := 1;
          end;
          if (v_state <> v_below) then begin
            v_perimeter := (v_perimeter + 1);
          end;
          if (v_state <> v_previous_mask[v_y]) then begin
            v_perimeter := (v_perimeter + 1);
          end;
          v_previous_mask[v_y] := v_state;
          v_below := v_state;
          v_area := (v_area + v_state);
          v_y := (v_y + 1);
        end;
        v_perimeter := (v_perimeter + v_below);
        v_x := (v_x + 1);
      end;
      v_digest := v_mix(v_digest, v_area);
      v_digest := v_mix(v_digest, v_perimeter);
      v_zone := (v_zone + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
