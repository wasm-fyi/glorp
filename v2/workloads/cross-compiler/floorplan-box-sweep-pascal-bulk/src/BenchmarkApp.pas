library BenchmarkApp;

{$mode objfpc}

var
  v_head_at: array[0..255] of LongInt;
  v_next_box: array[0..1024] of LongInt;
  v_right_edge: array[0..1024] of LongInt;
  v_top_edge: array[0..1024] of LongInt;
  v_bottom_edge: array[0..1024] of LongInt;
  v_active_box: array[0..1024] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_floor_id, v_x, v_box, v_y, v_active_count, v_old, v_kept, v_overlaps, v_covered, v_i, v_other, v_y_lo, v_y_hi, v_right: LongInt;
begin
  FillChar(v_head_at, SizeOf(v_head_at), 0);
  FillChar(v_next_box, SizeOf(v_next_box), 0);
  FillChar(v_right_edge, SizeOf(v_right_edge), 0);
  FillChar(v_top_edge, SizeOf(v_top_edge), 0);
  FillChar(v_bottom_edge, SizeOf(v_bottom_edge), 0);
  FillChar(v_active_box, SizeOf(v_active_box), 0);
    v_digest := 17;
    v_floor_id := 0;
    while (v_floor_id < 24) do begin
      v_x := 0;
      while (v_x < 256) do begin
        v_head_at[v_x] := 0;
        v_x := (v_x + 1);
      end;
      v_box := 1;
      while (v_box <= 1024) do begin
        v_x := ((((v_box * 37) + (v_floor_id * 43)) + ((v_box div 13) * 17)) mod 256);
        v_y := ((((v_box * 79) + (v_floor_id * 11)) + ((v_box mod 17) * 7)) mod 512);
        v_right_edge[v_box] := ((v_x + 2) + (((v_box * 13) + v_floor_id) mod 35));
        v_bottom_edge[v_box] := v_y;
        v_top_edge[v_box] := ((v_y + 2) + (((v_box * 11) + (v_floor_id * 17)) mod 50));
        v_next_box[v_box] := v_head_at[v_x];
        v_head_at[v_x] := v_box;
        v_box := (v_box + 1);
      end;
      v_active_count := 0;
      v_x := 0;
      while (v_x < 256) do begin
        v_old := 0;
        v_kept := 0;
        while (v_old < v_active_count) do begin
          v_box := v_active_box[v_old];
          if (v_right_edge[v_box] > v_x) then begin
            v_active_box[v_kept] := v_box;
            v_kept := (v_kept + 1);
          end;
          v_old := (v_old + 1);
        end;
        v_active_count := v_kept;
        v_box := v_head_at[v_x];
        while (v_box > 0) do begin
          v_overlaps := 0;
          v_covered := 0;
          v_i := 0;
          while (v_i < v_active_count) do begin
            v_other := v_active_box[v_i];
            v_y_lo := v_bottom_edge[v_box];
            v_y_hi := v_top_edge[v_box];
            if (v_bottom_edge[v_other] > v_y_lo) then begin
              v_y_lo := v_bottom_edge[v_other];
            end;
            if (v_top_edge[v_other] < v_y_hi) then begin
              v_y_hi := v_top_edge[v_other];
            end;
            if (v_y_lo < v_y_hi) then begin
              v_overlaps := (v_overlaps + 1);
              v_right := v_right_edge[v_box];
              if (v_right_edge[v_other] < v_right) then begin
                v_right := v_right_edge[v_other];
              end;
              v_covered := (v_covered + ((v_right - v_x) * (v_y_hi - v_y_lo)));
            end;
            v_i := (v_i + 1);
          end;
          v_digest := v_mix(v_digest, v_overlaps);
          v_digest := v_mix(v_digest, v_covered);
          v_active_box[v_active_count] := v_box;
          v_active_count := (v_active_count + 1);
          v_box := v_next_box[v_box];
        end;
        v_x := (v_x + 1);
      end;
      v_floor_id := (v_floor_id + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
