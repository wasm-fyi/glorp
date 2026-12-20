library BenchmarkApp;

{$mode objfpc}

var
  v_floor_at: array[0..11] of LongInt;
  v_ready_at: array[0..11] of LongInt;
  v_trip_up: array[0..11] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_shift, v_car, v_request, v_time_slot, v_from_floor, v_to_floor, v_upward, v_best, v_minimum, v_best_board, v_board, v_travel, v_cost, v_ride: LongInt;
begin
  FillChar(v_floor_at, SizeOf(v_floor_at), 0);
  FillChar(v_ready_at, SizeOf(v_ready_at), 0);
  FillChar(v_trip_up, SizeOf(v_trip_up), 0);
    v_digest := 17;
    v_shift := 0;
    while (v_shift < 37) do begin
      v_car := 0;
      while (v_car < 12) do begin
        v_ready_at[v_car] := 0;
        v_trip_up[v_car] := 0;
        v_car := (v_car + 1);
      end;
      v_car := 0;
      while (v_car < 12) do begin
        v_floor_at[v_car] := (((v_car * 19) + v_shift) mod 46);
        v_car := (v_car + 1);
      end;
      v_request := 0;
      while (v_request < 950) do begin
        v_time_slot := (v_request div 8);
        v_from_floor := ((((v_request * 29) + (v_request div 11)) + (13 * v_shift)) mod 46);
        v_to_floor := ((((v_request * 11) + (5 * (v_request div 7))) + v_shift) mod 46);
        v_upward := 0;
        if (v_to_floor > v_from_floor) then begin
          v_upward := 1;
        end;
        v_best := 0;
        v_minimum := 1000000;
        v_best_board := 0;
        v_car := 0;
        while (v_car < 12) do begin
          v_board := v_time_slot;
          if (v_ready_at[v_car] > v_board) then begin
            v_board := v_ready_at[v_car];
          end;
          v_travel := (v_floor_at[v_car] - v_from_floor);
          if (v_travel < 0) then begin
            v_travel := (-v_travel);
          end;
          v_board := (v_board + v_travel);
          v_cost := ((v_board * 5) + (v_travel * 2));
          if (v_trip_up[v_car] <> v_upward) then begin
            v_cost := (v_cost + 11);
          end;
          if (v_cost < v_minimum) then begin
            v_minimum := v_cost;
            v_best := v_car;
            v_best_board := v_board;
          end;
          v_car := (v_car + 1);
        end;
        v_ride := (v_to_floor - v_from_floor);
        if (v_ride < 0) then begin
          v_ride := (-v_ride);
        end;
        v_ready_at[v_best] := ((v_best_board + v_ride) + 3);
        v_floor_at[v_best] := v_to_floor;
        v_trip_up[v_best] := v_upward;
        v_digest := v_mix(v_digest, ((v_best_board - v_time_slot) + (73 * v_best)));
        v_request := (v_request + 1);
      end;
      v_shift := (v_shift + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
