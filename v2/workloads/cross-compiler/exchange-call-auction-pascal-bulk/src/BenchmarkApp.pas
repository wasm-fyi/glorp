library BenchmarkApp;

{$mode objfpc}

var
  v_ask_at: array[0..255] of LongInt;
  v_bid_at: array[0..255] of LongInt;
  v_limit_price: array[0..1535] of LongInt;
  v_quantity: array[0..1535] of LongInt;
  v_side: array[0..1535] of LongInt;

function v_mix(v_digest, v_value: LongInt): LongInt;
begin
  Result := (v_digest * 31 + v_value) mod 16777213;
end;

function v_benchmark: LongInt; cdecl; forward;

function v_benchmark: LongInt; cdecl;
var
  v_digest, v_auction, v_price, v_order, v_total_buy, v_direction, v_shares, v_open_sell, v_open_buy, v_best_count, v_imbalance, v_proximity, v_clearing, v_count, v_diff, v_distance, v_remaining_buy, v_remaining_sell, v_filled: LongInt;
begin
  FillChar(v_ask_at, SizeOf(v_ask_at), 0);
  FillChar(v_bid_at, SizeOf(v_bid_at), 0);
  FillChar(v_limit_price, SizeOf(v_limit_price), 0);
  FillChar(v_quantity, SizeOf(v_quantity), 0);
  FillChar(v_side, SizeOf(v_side), 0);
    v_digest := 17;
    v_auction := 0;
    while (v_auction < 32) do begin
      v_price := 0;
      while (v_price < 256) do begin
        v_ask_at[v_price] := 0;
        v_bid_at[v_price] := 0;
        v_price := (v_price + 1);
      end;
      v_order := 0;
      v_total_buy := 0;
      while (v_order < 1536) do begin
        v_direction := ((((v_order * 37) + ((v_order div 17) * 31)) + (v_auction * 41)) mod 2);
        v_price := (60 + ((((v_order * 59) + (((v_order div 37) * v_auction) * 73)) + (v_auction * 19)) mod 137));
        v_shares := (1 + ((((v_order * 71) + (v_auction * 31)) + ((v_order div 13) * 37)) mod 105));
        v_limit_price[v_order] := v_price;
        v_quantity[v_order] := v_shares;
        v_side[v_order] := v_direction;
        if (v_direction = 0) then begin
          v_ask_at[v_price] := (v_ask_at[v_price] + v_shares);
        end else begin
          v_bid_at[v_price] := (v_bid_at[v_price] + v_shares);
          v_total_buy := (v_total_buy + v_shares);
        end;
        v_order := (v_order + 1);
      end;
      v_price := 0;
      v_open_sell := 0;
      v_open_buy := v_total_buy;
      v_best_count := 0;
      v_imbalance := 1000000;
      v_proximity := 1000000;
      v_clearing := 0;
      while (v_price < 256) do begin
        v_open_sell := (v_open_sell + v_ask_at[v_price]);
        v_count := v_open_sell;
        if (v_open_buy < v_count) then begin
          v_count := v_open_buy;
        end;
        v_diff := (v_open_buy - v_open_sell);
        if (v_diff < 0) then begin
          v_diff := (0 - v_diff);
        end;
        v_distance := (v_price - (119 + (v_auction mod 16)));
        if (v_distance < 0) then begin
          v_distance := (0 - v_distance);
        end;
        if ((v_count > v_best_count) or ((v_count = v_best_count) and (v_diff < v_imbalance)) or ((v_count = v_best_count) and (v_diff = v_imbalance) and (v_distance < v_proximity))) then begin
          v_best_count := v_count;
          v_imbalance := v_diff;
          v_proximity := v_distance;
          v_clearing := v_price;
        end;
        v_open_buy := (v_open_buy - v_bid_at[v_price]);
        v_price := (v_price + 1);
      end;
      v_digest := v_mix(v_digest, v_clearing);
      v_digest := v_mix(v_digest, v_best_count);
      v_remaining_buy := v_best_count;
      v_remaining_sell := v_best_count;
      v_order := 0;
      while (v_order < 1536) do begin
        v_filled := 0;
        v_shares := v_quantity[v_order];
        if ((v_side[v_order] = 0) and (v_limit_price[v_order] <= v_clearing)) then begin
          v_filled := v_remaining_sell;
          if (v_shares < v_filled) then begin
            v_filled := v_shares;
          end;
          v_remaining_sell := (v_remaining_sell - v_filled);
        end;
        if ((v_side[v_order] = 1) and (v_limit_price[v_order] >= v_clearing)) then begin
          v_filled := v_remaining_buy;
          if (v_shares < v_filled) then begin
            v_filled := v_shares;
          end;
          v_remaining_buy := (v_remaining_buy - v_filled);
        end;
        if (v_filled > 0) then begin
          v_digest := v_mix(v_digest, v_order);
          v_digest := v_mix(v_digest, v_filled);
        end;
        v_order := (v_order + 1);
      end;
      v_auction := (v_auction + 1);
    end;
    Exit(v_digest);
  end;

exports v_benchmark name 'benchmark';

begin
end.
