addEvent("agc:reportTelemetry", true)

local allowed = {
    wall_aim = { points = 6, label = "Client reported aim through world geometry" }
}

addEventHandler("agc:reportTelemetry", root, function(kind, detail)
    if not SAC.isEnabled() or Config.anticheatTelemetryEnabled == false then
        return
    end
    local player = client
    if not SAC.isPlayer(player) then
        return
    end
    local limit = math.max(1, tonumber(Config.anticheatTelemetryLimit) or 10)
    local windowMs = math.max(1000, tonumber(Config.anticheatTelemetryWindowMs) or 10000)
    if not SAC.rateLimit(player, "ac_telemetry", limit, windowMs) then
        return
    end
    local kindText = tostring(kind or "")
    local rule = allowed[kindText]
    if not rule then
        return
    end
    detail = rule.label
    SAC.addSuspicion(player, kindText, rule.points, detail, {
        source = "Client telemetry (unverified)",
        confidence = "client-unverified",
        cooldownMs = 10000,
        evidence = "kind=" .. kindText
    })
end)
