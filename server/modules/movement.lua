local moveState = {}

local finite = SAC.finite

local ignored = SAC.isExempt

local function report(player, cheat, points, detail, options)
    if not SAC.isEnabled() or ignored(player) then
        return
    end
    SAC.addSuspicion(player, cheat, points, detail, options)
end

local function groundCheck(player)
    if type(isPedOnGround) ~= "function" then
        return true
    end
    local ok, result = pcall(isPedOnGround, player)
    if not ok then
        return true
    end
    return result == true
end

local function waterCheck(player)
    if type(isElementInWater) ~= "function" then
        return false
    end
    local ok, result = pcall(isElementInWater, player)
    return ok and result == true
end

local function samplePlayers()
    if not SAC.isEnabled() then
        return
    end
    local now = getTickCount()
    local pollMs = math.max(200, tonumber(Config.anticheatMovementPollMs) or 500)
    local players = getElementsByType("player")
    for _, player in ipairs(players) do
        if SAC.isPlayer(player) and not ignored(player) then
            local serial = SAC.serialOf(player)
            local vehicle = getPedOccupiedVehicle(player)
            local health = tonumber(getElementHealth(player)) or 0
            if serial and not vehicle and health > 0 then
                local x, y, z = getElementPosition(player)
                local state = moveState[serial]
                if not state then
                    state = { x = x, y = y, z = z, time = now, speedSamples = 0, airSamples = 0, interior = getElementInterior(player), dimension = getElementDimension(player) }
                    moveState[serial] = state
                else
                    local elapsed = now - state.time
                    if elapsed >= pollMs * 0.6 and elapsed <= pollMs * 3 then
                        local dx, dy, dz = x - state.x, y - state.y, z - state.z
                        local horizontal = math.sqrt(dx * dx + dy * dy)
                        local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
                        local interior = getElementInterior(player)
                        local dimension = getElementDimension(player)
                        local onGround = groundCheck(player)
                        local inWater = waterCheck(player)
                        local movedDimension = interior ~= state.interior or dimension ~= state.dimension
                        if not movedDimension and not inWater then
                            local teleportDistance = tonumber(Config.anticheatMovementTeleportDistance) or 70
                            if distance > teleportDistance and health > 0 and not vehicle then
                                report(player, "teleport", 22, string.format(
                                    "on-foot position jumped %.1fm in %dms", distance, elapsed
                                ), {
                                    source = "Server movement sampling",
                                    confidence = "server-observed",
                                    cooldownMs = 9000,
                                    evidence = string.format("distance=%.2f elapsed=%d", distance, elapsed)
                                })
                                state.x, state.y, state.z, state.time = x, y, z, now
                                state.speedSamples = 0
                                state.airSamples = 0
                            else
                                local kmh = (horizontal / (elapsed / 1000)) * 3.6
                                local limit = tonumber(Config.anticheatMovementOnFootSpeedKmh) or 95
                                if onGround and not inWater and kmh > limit then
                                    state.speedSamples = state.speedSamples + 1
                                    if state.speedSamples >= 3 then
                                        report(player, "speed_hack", 18, string.format(
                                            "on-foot speed %.1f km/h over %d samples (limit %.0f)",
                                            kmh, state.speedSamples, limit
                                        ), {
                                            source = "Server movement sampling",
                                            confidence = "server-observed",
                                            cooldownMs = 9000,
                                            evidence = string.format("kmh=%.2f samples=%d", kmh, state.speedSamples)
                                        })
                                        state.speedSamples = 0
                                    end
                                else
                                    state.speedSamples = 0
                                end
                                local vx, vy, vz = getElementVelocity(player)
                                local validVelocity = finite(vx) and finite(vy) and finite(vz)
                                local airLimit = tonumber(Config.anticheatMovementFlySamples) or 7
                                local airVertical = tonumber(Config.anticheatMovementAirVerticalVelocity) or 0.12
                                if not onGround and not inWater and validVelocity and math.abs(vz) < airVertical and math.abs(vx) < 0.12 and math.abs(vy) < 0.12 then
                                    state.airSamples = state.airSamples + 1
                                    if state.airSamples >= airLimit then
                                        report(player, "fly_hover", 16, string.format(
                                            "hovering off ground for %d samples with near-zero velocity", state.airSamples
                                        ), {
                                            source = "Server movement sampling",
                                            confidence = "server-heuristic",
                                            cooldownMs = 10000,
                                            evidence = string.format("airSamples=%d vz=%.3f", state.airSamples, vz)
                                        })
                                        state.airSamples = 0
                                    end
                                elseif onGround or (validVelocity and vz < -0.05) or inWater then
                                    state.airSamples = 0
                                end
                                state.x, state.y, state.z, state.time = x, y, z, now
                                state.interior = interior
                                state.dimension = dimension
                            end
                        else
                            state.x, state.y, state.z, state.time = x, y, z, now
                            state.interior = interior
                            state.dimension = dimension
                            state.speedSamples = 0
                            state.airSamples = 0
                        end
                    elseif elapsed > pollMs * 3 then
                        state.x, state.y, state.z, state.time = x, y, z, now
                        state.speedSamples = 0
                        state.airSamples = 0
                        state.interior = getElementInterior(player)
                        state.dimension = getElementDimension(player)
                    end
                end
            elseif serial then
                moveState[serial] = nil
            end
        end
    end
end

addEventHandler("onResourceStart", resourceRoot, function()
    local interval = math.max(200, tonumber(Config.anticheatMovementPollMs) or 500)
    moveState.timer = setTimer(samplePlayers, interval, 0)
end)

addEventHandler("onResourceStop", resourceRoot, function()
    if moveState.timer and isTimer(moveState.timer) then
        killTimer(moveState.timer)
    end
    moveState = {}
end)

addEventHandler("onPlayerQuit", root, function()
    local serial = SAC.serialOf(source)
    if serial then
        moveState[serial] = nil
    end
end)
