program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.

  integer function benchmark() result(result_value)
    integer :: queue_head(0:7)
    integer :: queue_tail(0:7)
    integer :: remaining(0:8192)
    integer :: arrival(0:8192)
    integer :: next_ticket(0:8192)
    integer :: promoted(0:8192)
    integer :: digest, desk, queue_id, next_id, tick, finished, waiting, ticket, tail_pos, faster, scheduled
    digest = 17
    desk = 0
    do while (desk < 34)
      queue_id = 0
      do while (queue_id < 8)
        queue_head(queue_id) = 0
        queue_tail(queue_id) = 0
        queue_id = (queue_id + 1)
      end do
      next_id = 1
      tick = 0
      finished = 0
      waiting = 0
      do while (tick < 4880)
        if (mod(((tick * 19) + (desk * 17)), 13) < 4) then
          ticket = next_id
          next_id = (next_id + 1)
          queue_id = mod((((ticket * 71) + ((ticket / 17) * 53)) + (desk * 31)), 8)
          remaining(ticket) = (1 + mod(((ticket * 43) + (desk * 17)), 13))
          arrival(ticket) = tick
          promoted(ticket) = 0
          next_ticket(ticket) = 0
          if (queue_head(queue_id) == 0) then
            queue_head(queue_id) = ticket
          else
            tail_pos = queue_tail(queue_id)
            next_ticket(tail_pos) = ticket
          end if
          queue_tail(queue_id) = ticket
        end if
        queue_id = 7
        do while (queue_id > 0)
          ticket = queue_head(queue_id)
          if ((ticket > 0) .and. ((tick - arrival(ticket)) > (240 - (17 * queue_id)))) then
            queue_head(queue_id) = next_ticket(ticket)
            if (queue_head(queue_id) == 0) then
              queue_tail(queue_id) = 0
            end if
            next_ticket(ticket) = 0
            promoted(ticket) = (promoted(ticket) + 1)
            faster = (queue_id - 1)
            if (queue_head(faster) == 0) then
              queue_head(faster) = ticket
            else
              tail_pos = queue_tail(faster)
              next_ticket(tail_pos) = ticket
            end if
            queue_tail(faster) = ticket
          end if
          queue_id = (queue_id - 1)
        end do
        queue_id = 0
        scheduled = 0
        do while ((queue_id < 8) .and. (scheduled == 0))
          if (queue_head(queue_id) /= 0) then
            scheduled = (queue_id + 1)
          end if
          queue_id = (queue_id + 1)
        end do
        if (scheduled > 0) then
          queue_id = (scheduled - 1)
          ticket = queue_head(queue_id)
          remaining(ticket) = (remaining(ticket) - 1)
          queue_head(queue_id) = next_ticket(ticket)
          if (queue_head(queue_id) == 0) then
            queue_tail(queue_id) = 0
          end if
          if (remaining(ticket) == 0) then
            finished = (finished + 1)
            waiting = ((waiting + tick) - arrival(ticket))
            digest = mix(digest, ticket)
            digest = mix(digest, promoted(ticket))
          else
            next_ticket(ticket) = 0
            if (queue_head(queue_id) == 0) then
              queue_head(queue_id) = ticket
            else
              tail_pos = queue_tail(queue_id)
              next_ticket(tail_pos) = ticket
            end if
            queue_tail(queue_id) = ticket
          end if
        end if
        tick = (tick + 1)
      end do
      digest = mix(digest, finished)
      digest = mix(digest, waiting)
      desk = (desk + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
