program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Decodes noisy equipment telemetry using an eight-state hidden Markov model and full Viterbi traceback.

  integer function benchmark() result(result_value)
    integer :: previous_cost(0:7)
    integer :: step_cost(0:7)
    integer :: backtrace(0:12287)
    integer :: digest, session, state, tick, hidden, observed, emission, choice, best, prior, change, cost, best_state
    digest = 17
    session = 0
    do while (session < 16)
      state = 0
      do while (state < 8)
        previous_cost(state) = (mod((state + session), 8) * 17)
        state = (state + 1)
      end do
      tick = 0
      do while (tick < 1536)
        hidden = mod((((tick / 21) + session) + ((tick / 93) * 5)), 8)
        observed = mod((((hidden * 13) + 5) + mod(((tick * 19) + (session * 7)), 11)), 37)
        if (mod(tick, 19) < 3) then
          observed = mod(((tick * 31) + (session * 13)), 37)
        end if
        state = 0
        do while (state < 8)
          emission = (observed - mod(((state * 13) + 10), 37))
          choice = 0
          best = 10000000
          prior = 0
          do while (prior < 8)
            change = mod(((8 + state) - prior), 8)
            cost = ((previous_cost(prior) + (change * change)) + 3)
            if (change == 7) then
              cost = (previous_cost(prior) + 6)
            end if
            if (cost < best) then
              best = cost
              choice = prior
            end if
            prior = (prior + 1)
          end do
          step_cost(state) = (best + (emission * emission))
          backtrace(((tick * 8) + state)) = choice
          state = (state + 1)
        end do
        state = 0
        do while (state < 8)
          previous_cost(state) = step_cost(state)
          state = (state + 1)
        end do
        tick = (tick + 1)
      end do
      best_state = 0
      state = 1
      do while (state < 8)
        if (previous_cost(state) < previous_cost(best_state)) then
          best_state = state
        end if
        state = (state + 1)
      end do
      digest = mix(digest, previous_cost(best_state))
      do while (tick > 0)
        tick = (tick - 1)
        digest = mix(digest, best_state)
        best_state = backtrace(((tick * 8) + best_state))
      end do
      session = (session + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
