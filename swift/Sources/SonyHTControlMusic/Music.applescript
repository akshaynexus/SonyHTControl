-- Opt-in local Music support. Never launch Music or change its output.
on run argv
    if application id "com.apple.Music" is not running then return "offline"
    set wanted to item 1 of argv
    set actionName to item 2 of argv
    with timeout of 4 seconds
        tell application id "com.apple.Music"
            set outputs to every AirPlay device whose selected is true
            if (count of outputs) is not 1 then return "offline"
            set receiver to first item of outputs
            if not (active of receiver) then return "offline"
            set actual to network address of receiver as text
            if actual is not wanted then return "offline"
            if player state is stopped then return "offline"
            if actionName is "play" then
                if player state is paused then play
                repeat 15 times
                    if player state is playing then return "ok"
                    delay 0.1
                end repeat
                return "failed"
            end if
            set lengthSeconds to duration of current track
            if lengthSeconds is missing value or lengthSeconds ≤ 0 then return "offline"
            if actionName is "seek" then
                set targetSeconds to (item 3 of argv as integer) / 1000
                if targetSeconds < 0 or targetSeconds ≥ lengthSeconds then return "range"
                set player position to targetSeconds
                repeat 15 times
                    delay 0.1
                    set currentSeconds to player position
                    if currentSeconds ≥ (targetSeconds - 0.6) and currentSeconds ≤ (targetSeconds + 1.6) then return "ok"
                end repeat
                return "failed"
            end if
            return ((round (lengthSeconds * 1000)) as text) & "|" & ((round (player position * 1000)) as text)
        end tell
    end timeout
end run
