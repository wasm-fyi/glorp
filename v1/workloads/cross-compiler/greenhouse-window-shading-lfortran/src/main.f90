program workload
  implicit none
  stop benchmark()
contains
  integer function mix(digest, value) result(result_value)
    integer :: digest, value
    result_value = mod(((digest * 31) + value), 16777213)
    return
  end function mix
  ! Integrates moving exterior shadows across a greenhouse bay and resolves competing curtain levels.

  integer function benchmark() result(result_value)
    integer :: zone_light(0:95)
    integer :: lighting_minutes(0:95)
    integer :: curtain(0:95)
    integer :: digest, day, room, hour, shade, solar, desired, diffuse
    digest = 17
    day = 0
    do while (day < 30)
      room = 0
      do while (room < 96)
        lighting_minutes(room) = 0
        curtain(room) = 0
        room = (room + 1)
      end do
      hour = 0
      do while (hour < 112)
        room = 0
        do while (room < 96)
          shade = mod((((room * 37) + (7 * (hour / 5))) + (day * 19)), 77)
          solar = (48 + mod(((hour * 31) + (day * 11)), 137))
          if (shade < 28) then
            solar = ((solar * (23 + shade)) / 63)
          end if
          desired = (mod((room + (3 * day)), 37) + 101)
          if ((solar > (desired + 19)) .and. (curtain(room) < 4)) then
            curtain(room) = (curtain(room) + 1)
          else if ((solar < (desired - 12)) .and. (curtain(room) > 0)) then
            curtain(room) = (curtain(room) - 1)
          end if
          zone_light(room) = ((solar * (8 - curtain(room))) / 8)
          room = (room + 1)
        end do
        room = 0
        do while (room < 96)
          diffuse = ((((zone_light(room) * 6) + zone_light(mod((room + 95), 96))) + zone_light(mod((room + 1), 96))) / 8)
          if (diffuse >= 96) then
            lighting_minutes(room) = (lighting_minutes(room) + 5)
          end if
          room = (room + 1)
        end do
        hour = (hour + 1)
      end do
      room = 0
      do while (room < 96)
        digest = mix(digest, ((lighting_minutes(room) * 3) + curtain(room)))
        room = (room + 1)
      end do
      day = (day + 1)
    end do
    result_value = digest
    return
  end function benchmark
end program workload
