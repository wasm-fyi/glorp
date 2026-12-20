library BenchmarkApp;

{$mode objfpc}

var
  v_columns: array[0..383] of LongInt;
  v_bounds: array[0..3] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_atlas, v_x, v_page, v_sprite, v_natural_w, v_natural_h, v_winner_page, v_winner_x, v_winner_y, v_winner_w, v_winner_h, v_best, v_contact, v_rotate, v_width, v_height, v_base, v_y, v_sum, v_col, v_level, v_top, v_gap: LongInt;
begin
  FillChar(v_columns, SizeOf(v_columns), 0);
  FillChar(v_bounds, SizeOf(v_bounds), 0);
    v_digest := 17;
    v_atlas := 0;
    while (v_atlas < 12) do begin
      v_x := 0;
      while (v_x < 384) do begin
        v_columns[v_x] := 0;
        v_x := (v_x + 1);
      end;
      v_page := 0;
      while (v_page < 4) do begin
        v_bounds[v_page] := 0;
        v_page := (v_page + 1);
      end;
      v_sprite := 0;
      while (v_sprite < 120) do begin
        v_natural_w := (5 + ((((v_sprite * 71) + ((v_sprite div 9) * 19)) + (v_atlas * 31)) mod 29));
        v_natural_h := (4 + ((((v_sprite * 31) + ((v_sprite div 11) * 47)) + (v_atlas * 17)) mod 31));
        v_winner_page := 4;
        v_winner_x := 0;
        v_winner_y := 0;
        v_winner_w := 0;
        v_winner_h := 0;
        v_best := 999999;
        v_contact := 999999;
        v_page := 0;
        while (v_page < 4) do begin
          v_rotate := 0;
          while (v_rotate < 2) do begin
            v_width := v_natural_w;
            v_height := v_natural_h;
            if (v_rotate = 1) then begin
              v_width := v_natural_h;
              v_height := v_natural_w;
            end;
            v_x := 0;
            while ((v_x + v_width) <= 96) do begin
              v_base := ((v_page * 96) + v_x);
              v_y := 0;
              v_sum := 0;
              v_col := 0;
              while (v_col < v_width) do begin
                v_level := v_columns[(v_base + v_col)];
                if (v_level > v_y) then begin
                  v_y := v_level;
                end;
                v_sum := (v_sum + v_level);
                v_col := (v_col + 1);
              end;
              v_top := (v_y + v_height);
              v_gap := ((v_width * v_y) - v_sum);
              if ((v_top <= 384) and ((v_top < v_best) or ((v_top = v_best) and (v_gap < v_contact)))) then begin
                v_best := v_top;
                v_contact := v_gap;
                v_winner_page := v_page;
                v_winner_x := v_x;
                v_winner_y := v_y;
                v_winner_w := v_width;
                v_winner_h := v_height;
              end;
              v_x := (v_x + 4);
            end;
            v_rotate := (v_rotate + 1);
          end;
          v_page := (v_page + 1);
        end;
        v_digest := v_mix(v_digest, v_winner_page);
        if (v_winner_page < 4) then begin
          v_digest := v_mix(v_digest, v_winner_x);
          v_digest := v_mix(v_digest, v_winner_y);
          v_digest := v_mix(v_digest, ((v_winner_w * 64) + v_winner_h));
          v_col := 0;
          while (v_col < v_winner_w) do begin
            v_columns[(((v_winner_page * 96) + v_winner_x) + v_col)] := v_best;
            v_col := (v_col + 1);
          end;
          if (v_best > v_bounds[v_winner_page]) then begin
            v_bounds[v_winner_page] := v_best;
          end;
        end;
        v_sprite := (v_sprite + 1);
      end;
      v_page := 0;
      while (v_page < 4) do begin
        v_digest := v_mix(v_digest, v_bounds[v_page]);
        v_page := (v_page + 1);
      end;
      v_atlas := (v_atlas + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
