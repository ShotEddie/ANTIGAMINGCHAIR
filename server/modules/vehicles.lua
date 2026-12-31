local vehicleState = {}

local finite = SAC.finite

local ignored = SAC.isExempt

local function report(player, cheat, points, detail, options)
    if not SAC.isEnabled() or ignored(player) then
        return
    end
    SAC.addSuspicion(player, cheat, points, detail, options)
end

local function vehicleTypeOf(vehicle)
    if type(getVehicleType) == "function" then
        local ok, vtype = pcall(getVehicleType, vehicle)
        if ok and type(vtype) == "string" then
            return vtype
        end
    end
    local ok, etype = pcall(getElementType, vehicle)
    if ok and type(etype) == "string" then
        return etype
    end
    return "vehicle"
end

local function ignoredVehicle(vehicle)
    local ignore = Config.anticheatVehicleIgnoreTypes
    if type(ignore) ~= "table" then
        return false
    end
    return ignore[vehicleTypeOf(vehicle)] == true
end

local function sampleVehicles()
    if not SAC.isEnabled() then
        return
    end
    local now = getTickCount()
    local pollMs = math.max(200, tonumber(Config.anticheatVehiclePollMs) or 500)
    for _, player in ipairs(getElementsByType("player")) do
        if SAC.isPlayer(player) and not ignored(player) then
            local serial = SAC.serialOf(player)
            local vehicle = serial and getPedOccupiedVehicle(player) or nil
            if vehicle and not ignoredVehicle(vehicle) then
                local x, y, z = getElementPosition(vehicle)
                local health = tonumber(getElementHealth(vehicle)) or 0
                local interior = getElementInterior(vehicle)
                local dimension = getElementDimension(vehicle)
                local state = vehicleState[serial]
                if not state or state.vehicle ~= vehicle then
                    state = {
                        vehicle = vehicle,
                        x = x, y = y, z = z,
                        time = now,
                        health = health,
                        interior = interior,
                        dimension = dimension,
                        speedSamples = 0,
                        flySamples = 0
                    }
                    vehicleState[serial] = state
                else
                    local elapsed = now - state.time
                    if elapsed >= pollMs * 0.6 and elapsed <= pollMs * 3 then
                        local dx, dy, dz = x - state.x, y - state.y, z - state.z
                        local horizontal = math.sqrt(dx * dx + dy * dy)
                        local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
                        local movedDimension = interior ~= state.interior or dimension ~= state.dimension
                        if not movedDimension then
                            local teleportDistance = tonumber(Config.anticheatVehicleTeleportDistance) or 140
                            if distance > teleportDistance then
                                report(player, "vehicle_teleport", 20, string.format(
                                    "vehicle %s jumped %.1fm in %dms",
                                    getElementType(vehicle) or "vehicle",
                                    distance,
                                    elapsed
                                ), {
                                    source = "Server vehicle sampling",
                                    confidence = "server-observed",
                                    cooldownMs = 9000,
                                    evidence = string.format("distance=%.2f elapsed=%d", distance, elapsed)
                                })
                                state.speedSamples = 0
                                state.flySamples = 0
                            else
                                local kmh = (horizontal / (elapsed / 1000)) * 3.6
                                local limit = tonumber(Config.anticheatVehicleSpeedKmh) or 330
                                if kmh > limit then
                                    state.speedSamples = state.speedSamples + 1
                                    if state.speedSamples >= 3 then
                                        report(player, "vehicle_speed", 18, string.format(
                                            "vehicle %s at %.1f km/h over %d samples (limit %.0f)",
                                            getElementType(vehicle) or "vehicle",
                                            kmh,
                                            state.speedSamples,
                                            limit
                                        ), {
                                            source = "Server vehicle sampling",
                                            confidence = "server-observed",
                                            cooldownMs = 9000,
                                            evidence = string.format("kmh=%.2f samples=%d", kmh, state.speedSamples)
                                        })
                                        state.speedSamples = 0
                                    end
                                else
                                    state.speedSamples = 0
                                end
                                local vx, vy, vz = getElementVelocity(vehicle)
                                if finite(vx) and finite(vy) and finite(vz) and vz > 0.03 and z > 8 then
                                    state.flySamples = state.flySamples + 1
                                    local flyLimit = tonumber(Config.anticheatVehicleFlySamples) or 8
                                    if state.flySamples >= flyLimit then
                                        report(player, "vehicle_fly", 14, string.format(
                                            "vehicle %s sustained upward velocity %.2f for %d samples",
                                            getElementType(vehicle) or "vehicle",
                                            vz,
                                            state.flySamples
                                        ), {
                                            source = "Server vehicle sampling",
                                            confidence = "server-heuristic",
                                            cooldownMs = 12000,
                                            evidence = string.format("vz=%.3f z=%.1f samples=%d", vz, z, state.flySamples)
                                        })
                                        state.flySamples = 0
                                    end
                                else
                                    state.flySamples = 0
                                end
                            end
                            local healthJump = health - (state.health or 0)
                            if healthJump > (tonumber(Config.anticheatVehicleHealthJump) or 250) and health <= 1000 then
                                report(player, "vehicle_health_jump", 10, string.format(
                                    "vehicle %s health jumped +%.0f to %.0f within %dms",
                                    getElementType(vehicle) or "vehicle",
                                    healthJump,
                                    health,
                                    elapsed
                                ), {
                                    source = "Server vehicle sampling",
                                    confidence = "server-heuristic",
                                    cooldownMs = 10000
                                })
                            end
                        end
                        state.x, state.y, state.z, state.time = x, y, z, now
                        state.health = health
                        state.interior = interior
                        state.dimension = dimension
                    elseif elapsed > pollMs * 3 then
                        state.x, state.y, state.z, state.time = x, y, z, now
                        state.health = health
                        state.interior = interior
                        state.dimension = dimension
                        state.speedSamples = 0
                        state.flySamples = 0
                    end
                end
            elseif serial then
                vehicleState[serial] = nil
            end
        end
    end
end

addEventHandler("onResourceStart", resourceRoot, function()
    local interval = math.max(200, tonumber(Config.anticheatVehiclePollMs) or 500)
    vehicleState.timer = setTimer(sampleVehicles, interval, 0)
end)

addEventHandler("onResourceStop", resourceRoot, function()
    if vehicleState.timer and isTimer(vehicleState.timer) then
        killTimer(vehicleState.timer)
    end
    vehicleState = {}
end)

addEventHandler("onPlayerQuit", root, function()
    local serial = SAC.serialOf(source)
    if serial then
        vehicleState[serial] = nil
    end
end)
