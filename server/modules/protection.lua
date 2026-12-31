local eventAttempts = {}

local function report(player, cheat, points, detail, options)
    if not SAC.isEnabled() or not SAC.isPlayer(player) then
        return
    end
    SAC.addSuspicion(player, cheat, points, detail, options)
end

local function guardAttempt(player, eventName)
    if not SAC.isPlayer(player) then
        return
    end
    if type(SAC.hasAuthenticatedSession) == "function" and SAC.hasAuthenticatedSession(player) then
        return
    end
    local serial = SAC.serialOf(player)
    if not serial then
        return
    end
    if type(AGC_REPORTERS) == "table" and type(AGC_REPORTERS.has) == "function" and AGC_REPORTERS.has(serial) then
        return
    end
    local now = getTickCount()
    local state = eventAttempts[serial] or {}
    local kept = {}
    for _, stamp in ipairs(state) do
        if now - stamp <= 5000 then
            kept[#kept + 1] = stamp
        end
    end
    kept[#kept + 1] = now
    eventAttempts[serial] = kept
    if #kept >= 2 then
        report(player, "unauthorized_panel_event", 12, string.format(
            "unauthenticated player triggered protected event '%s' %d times in 5s",
            SAC.clean(eventName, 40), #kept
        ), {
            source = "Server event guard",
            confidence = "server-heuristic",
            cooldownMs = 8000,
            evidence = string.format("event=%s attempts=%d", SAC.clean(eventName, 40), #kept)
        })
        eventAttempts[serial] = {}
    end
end

for _, eventName in ipairs({ "agc:requestPanel", "agc:submitBanRequest", "agc:action", "agc:panelRequest", "agc:panelAction" }) do
    local guardedEvent = eventName
    addEventHandler(guardedEvent, root, function()
        guardAttempt(client, guardedEvent)
    end)
end

addEventHandler("onPlayerQuit", root, function()
    local serial = SAC.serialOf(source)
    if serial then
        eventAttempts[serial] = nil
    end
end)
