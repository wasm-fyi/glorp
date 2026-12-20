library BenchmarkApp;

{$mode objfpc}

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_arm_sine(v_angle: LongInt): LongInt; forward;
function v_arm_error(v_first: LongInt; v_second: LongInt; v_last: LongInt; v_x: LongInt; v_y: LongInt): LongInt; forward;
function v_benchmark: LongInt; cdecl; forward;

function v_arm_sine(v_angle: LongInt): LongInt;
var
  v_q, v_sign, v_y: LongInt;
begin
    v_q := ((v_angle + 72) mod 24);
    v_sign := 1;
    if (v_q >= 12) then begin
      v_q := (v_q - 12);
      v_sign := (-1);
    end;
    if (v_q > 6) then begin
      v_q := (12 - v_q);
    end;
    v_y := 0;
    if (v_q = 1) then begin
      v_y := 265;
    end else if (v_q = 2) then begin
      v_y := 512;
    end else if (v_q = 3) then begin
      v_y := 724;
    end else if (v_q = 4) then begin
      v_y := 887;
    end else if (v_q = 5) then begin
      v_y := 989;
    end else if (v_q = 6) then begin
      v_y := 1024;
    end;
    Exit((v_sign * v_y));
  end;

function v_arm_error(v_first: LongInt; v_second: LongInt; v_last: LongInt; v_x: LongInt; v_y: LongInt): LongInt;
var
  v_a1, v_a2, v_a3, v_dx, v_dy: LongInt;
begin
    v_a1 := v_first;
    v_a2 := (v_first + v_second);
    v_a3 := ((v_first + v_second) + v_last);
    v_dx := (((((v_arm_sine((v_a1 + 6)) * 83) + (v_arm_sine((v_a2 + 6)) * 61)) + (v_arm_sine((v_a3 + 6)) * 43)) div 1024) - v_x);
    v_dy := (((((v_arm_sine(v_a1) * 83) + (v_arm_sine(v_a2) * 61)) + (v_arm_sine(v_a3) * 43)) div 1024) - v_y);
    Exit(((v_dx * v_dx) + (v_dy * v_dy)));
  end;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_cell, v_a, v_b, v_c, v_waypoint, v_x, v_y, v_error_value, v_trial, v_candidate, v_winner, v_best, v_direction, v_aa, v_bb, v_cc, v_score, v_adjustment: LongInt;
begin
    v_digest := 17;
    v_cell := 0;
    while (v_cell < 34) do begin
      v_a := 0;
      v_b := 0;
      v_c := 0;
      v_waypoint := 0;
      while (v_waypoint < 160) do begin
        v_x := (((((v_waypoint * 71) + ((v_waypoint div 17) * 19)) + (v_cell * 83)) mod 273) - 136);
        v_y := (((((v_waypoint * 119) + ((v_waypoint div 11) * 31)) + (v_cell * 53)) mod 273) - 136);
        v_error_value := v_arm_error(v_a, v_b, v_c, v_x, v_y);
        v_trial := 0;
        while (v_trial < 9) do begin
          v_candidate := 0;
          v_winner := 0;
          v_best := v_error_value;
          while (v_candidate < 6) do begin
            v_direction := 1;
            if ((v_candidate mod 2) = 0) then begin
              v_direction := (-1);
            end;
            v_aa := v_a;
            v_bb := v_b;
            v_cc := v_c;
            if (v_candidate < 2) then begin
              v_aa := (v_a + v_direction);
            end else if (v_candidate < 4) then begin
              v_bb := (v_b + v_direction);
            end else begin
              v_cc := (v_c + v_direction);
            end;
            v_score := (v_arm_error(v_aa, v_bb, v_cc, v_x, v_y) + 1);
            if (v_score < v_best) then begin
              v_best := v_score;
              v_winner := (v_candidate + 1);
            end;
            v_candidate := (v_candidate + 1);
          end;
          if (v_winner > 0) then begin
            v_adjustment := 1;
            if ((v_winner mod 2) = 1) then begin
              v_adjustment := (-1);
            end;
            if (v_winner <= 2) then begin
              v_a := (((v_a + 24) + v_adjustment) mod 24);
            end else if (v_winner <= 4) then begin
              v_b := (((v_b + 24) + v_adjustment) mod 24);
            end else begin
              v_c := (((v_c + 24) + v_adjustment) mod 24);
            end;
            v_error_value := (v_best - 1);
          end else begin
            v_trial := 9;
          end;
          v_trial := (v_trial + 1);
        end;
        v_digest := v_mix(v_digest, (((v_a * 576) + (v_b * 24)) + v_c));
        v_digest := v_mix(v_digest, v_error_value);
        v_waypoint := (v_waypoint + 1);
      end;
      v_cell := (v_cell + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
