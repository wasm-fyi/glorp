library BenchmarkApp;

{$mode objfpc}

var
  v_floor_tree: array[0..4095] of LongInt;
  v_ceil_tree: array[0..4095] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_station, v_pos, v_value, v_lo, v_hi, v_operation, v_left, v_right, v_low, v_high: LongInt;
begin
  FillChar(v_floor_tree, SizeOf(v_floor_tree), 0);
  FillChar(v_ceil_tree, SizeOf(v_ceil_tree), 0);
    v_digest := 17;
    v_station := 0;
    while (v_station < 28) do begin
      v_pos := 0;
      while (v_pos < 2048) do begin
        v_value := ((((v_pos * 113) + ((v_pos div 31) * 73)) + (v_station * 19)) mod 2048);
        v_floor_tree[(v_pos + 2048)] := v_value;
        v_ceil_tree[(v_pos + 2048)] := v_value;
        v_pos := (v_pos + 1);
      end;
      v_pos := 2047;
      while (v_pos > 0) do begin
        v_lo := v_floor_tree[(2 * v_pos)];
        v_hi := v_ceil_tree[(2 * v_pos)];
        if (v_floor_tree[((2 * v_pos) + 1)] < v_lo) then begin
          v_lo := v_floor_tree[((2 * v_pos) + 1)];
        end;
        if (v_ceil_tree[((2 * v_pos) + 1)] > v_hi) then begin
          v_hi := v_ceil_tree[((2 * v_pos) + 1)];
        end;
        v_floor_tree[v_pos] := v_lo;
        v_ceil_tree[v_pos] := v_hi;
        v_pos := (v_pos - 1);
      end;
      v_operation := 0;
      while (v_operation < 4096) do begin
        if ((v_operation mod 3) = 0) then begin
          v_pos := (2048 + (((v_operation * 73) + (v_station * 19)) mod 2048));
          v_value := ((((v_operation * 29) + (v_station * 131)) + ((v_operation div 13) * 337)) mod 2048);
          v_floor_tree[v_pos] := v_value;
          v_ceil_tree[v_pos] := v_value;
          v_pos := (v_pos div 2);
          while (v_pos > 0) do begin
            v_lo := v_floor_tree[(2 * v_pos)];
            v_hi := v_ceil_tree[(2 * v_pos)];
            if (v_floor_tree[((2 * v_pos) + 1)] < v_lo) then begin
              v_lo := v_floor_tree[((2 * v_pos) + 1)];
            end;
            if (v_ceil_tree[((2 * v_pos) + 1)] > v_hi) then begin
              v_hi := v_ceil_tree[((2 * v_pos) + 1)];
            end;
            v_floor_tree[v_pos] := v_lo;
            v_ceil_tree[v_pos] := v_hi;
            v_pos := (v_pos div 2);
          end;
        end else begin
          v_left := ((((v_operation * 79) + (v_station * 89)) + ((v_operation div 17) * 189)) mod 1976);
          v_right := ((v_left + 2) + (((v_operation * 13) + (v_station * 17)) mod 71));
          v_left := (v_left + 2048);
          v_right := (v_right + 2048);
          v_low := 2048;
          v_high := 0;
          while (v_left < v_right) do begin
            if ((v_left mod 2) = 1) then begin
              if (v_floor_tree[v_left] < v_low) then begin
                v_low := v_floor_tree[v_left];
              end;
              if (v_ceil_tree[v_left] > v_high) then begin
                v_high := v_ceil_tree[v_left];
              end;
              v_left := (v_left + 1);
            end;
            if ((v_right mod 2) = 1) then begin
              v_right := (v_right - 1);
              if (v_floor_tree[v_right] < v_low) then begin
                v_low := v_floor_tree[v_right];
              end;
              if (v_ceil_tree[v_right] > v_high) then begin
                v_high := v_ceil_tree[v_right];
              end;
            end;
            v_left := (v_left div 2);
            v_right := (v_right div 2);
          end;
          v_digest := v_mix(v_digest, v_high);
          v_digest := v_mix(v_digest, v_low);
        end;
        v_operation := (v_operation + 1);
      end;
      v_station := (v_station + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
