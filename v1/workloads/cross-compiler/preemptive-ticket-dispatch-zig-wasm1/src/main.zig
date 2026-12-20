var queue_head: [8]i32 = @splat(0);
var queue_tail: [8]i32 = @splat(0);
var remaining: [8193]i32 = @splat(0);
var arrival: [8193]i32 = @splat(0);
var next_ticket: [8193]i32 = @splat(0);
var promoted: [8193]i32 = @splat(0);

// Fold benchmark outputs in the same order as the independent model.
fn mix(digest: i32, value: i32) i32 {
  return @rem(((digest * 31) + value), 16777213);
}

// Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
export fn benchmark() i32 {
  var digest: i32 = 17;
  var desk: i32 = 0;
  while (desk < 34) {
    var queue_id: i32 = 0;
    while (queue_id < 8) {
      queue_head[@intCast(queue_id)] = 0;
      queue_tail[@intCast(queue_id)] = 0;
      queue_id = queue_id + 1;
    }
    var next_id: i32 = 1;
    var tick: i32 = 0;
    var finished: i32 = 0;
    var waiting: i32 = 0;
    while (tick < 4880) {
      if (@rem(((tick * 19) + (desk * 17)), 13) < 4) {
        const ticket: i32 = next_id;
        next_id = next_id + 1;
        queue_id = @rem((((ticket * 71) + (@divTrunc(ticket, 17) * 53)) + (desk * 31)), 8);
        remaining[@intCast(ticket)] = 1 + @rem(((ticket * 43) + (desk * 17)), 13);
        arrival[@intCast(ticket)] = tick;
        promoted[@intCast(ticket)] = 0;
        next_ticket[@intCast(ticket)] = 0;
        if (queue_head[@intCast(queue_id)] == 0) {
          queue_head[@intCast(queue_id)] = ticket;
        } else {
          const tail_pos: i32 = queue_tail[@intCast(queue_id)];
          next_ticket[@intCast(tail_pos)] = ticket;
        }
        queue_tail[@intCast(queue_id)] = ticket;
      }
      queue_id = 7;
      while (queue_id > 0) {
        const ticket: i32 = queue_head[@intCast(queue_id)];
        if ((ticket > 0 and (tick - arrival[@intCast(ticket)]) > (240 - (17 * queue_id)))) {
          queue_head[@intCast(queue_id)] = next_ticket[@intCast(ticket)];
          if (queue_head[@intCast(queue_id)] == 0) {
            queue_tail[@intCast(queue_id)] = 0;
          }
          next_ticket[@intCast(ticket)] = 0;
          promoted[@intCast(ticket)] = promoted[@intCast(ticket)] + 1;
          const faster: i32 = queue_id - 1;
          if (queue_head[@intCast(faster)] == 0) {
            queue_head[@intCast(faster)] = ticket;
          } else {
            const tail_pos: i32 = queue_tail[@intCast(faster)];
            next_ticket[@intCast(tail_pos)] = ticket;
          }
          queue_tail[@intCast(faster)] = ticket;
        }
        queue_id = queue_id - 1;
      }
      queue_id = 0;
      var scheduled: i32 = 0;
      while ((queue_id < 8 and scheduled == 0)) {
        if (queue_head[@intCast(queue_id)] != 0) {
          scheduled = queue_id + 1;
        }
        queue_id = queue_id + 1;
      }
      if (scheduled > 0) {
        queue_id = scheduled - 1;
        const ticket: i32 = queue_head[@intCast(queue_id)];
        remaining[@intCast(ticket)] = remaining[@intCast(ticket)] - 1;
        queue_head[@intCast(queue_id)] = next_ticket[@intCast(ticket)];
        if (queue_head[@intCast(queue_id)] == 0) {
          queue_tail[@intCast(queue_id)] = 0;
        }
        if (remaining[@intCast(ticket)] == 0) {
          finished = finished + 1;
          waiting = (waiting + tick) - arrival[@intCast(ticket)];
          digest = mix(digest, ticket);
          digest = mix(digest, promoted[@intCast(ticket)]);
        } else {
          next_ticket[@intCast(ticket)] = 0;
          if (queue_head[@intCast(queue_id)] == 0) {
            queue_head[@intCast(queue_id)] = ticket;
          } else {
            const tail_pos: i32 = queue_tail[@intCast(queue_id)];
            next_ticket[@intCast(tail_pos)] = ticket;
          }
          queue_tail[@intCast(queue_id)] = ticket;
        }
      }
      tick = tick + 1;
    }
    digest = mix(digest, finished);
    digest = mix(digest, waiting);
    desk = desk + 1;
  }
  return digest;
}
