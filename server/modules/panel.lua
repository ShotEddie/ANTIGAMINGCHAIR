addEvent("agc:sentinelOpen", false)
addEvent("agc:sentinelAuth", false)
addEvent("agc:sentinelData", false)
addEvent("agc:sentinelLogin", true)
addEvent("agc:panelRequest", true)
addEvent("agc:panelAction", true)

local panelState = {}
local lastOpen = {}
local lastRefresh = {}
local lastAction = {}
local pendingSecret = {}
local pendingLogin = {}

local PUBLIC_DEFAULT_HASHES = {
    ["D3B2015B9622738DC9EBB450F334AAB3620BEAF5DC456AE327521F5FE25B2C92"] = true,
    ["ACDAA13D3FC3C3EEF98BB46597699DBAD825869A03CFB40FF4423031A3457E91"] = true,
    ["C32581119F192B5754C0D34D3244D9A217FD675699B8D04B31B9ED1D2217C588"] = true
}

local function now()
    return getTickCount()
end

local function trim(value)
    if type(value) ~= "string" then
        return ""
    end
    return (value:match("^%s*(.-)%s*$")) or ""
end

local function isBcryptHash(hash)
    return type(hash) == "string"
        and #hash == 60
        and hash:match("^%$2y%$%d%d%$[%./%w]+$") ~= nil
end

local function isSha256Hash(hash)
    return type(hash) == "string"
        and #hash == 64
        and hash:match("^[0-9A-Fa-f]+$") ~= nil
end

local function configuredHash(value)
    local hash = trim(value)
    if hash == "" or PUBLIC_DEFAULT_HASHES[string.upper(hash)] then
        return nil
    end
    return hash
end

local function hashesReady()
    local hashes = {
        configuredHash(Config.panelSecretHash),
        configuredHash(Config.panelOwnerHash),
        configuredHash(Config.panelPasswordHash)
    }
    for _, hash in ipairs(hashes) do
        if not hash then
            return false
        end
        if isBcryptHash(hash) then
            if type(passwordVerify) ~= "function" then
                return false
            end
        elseif not (Config.panelAllowLegacySha256 == true and isSha256Hash(hash)) then
            return false
        end
    end
    return true
end

local function verifyHash(input, hash, callback)
    local raw = tostring(input == nil and "" or input)
    hash = configuredHash(hash)
    if raw == "" or #raw > 256 or not hash then
        callback(false)
        return
    end
    if isBcryptHash(hash) then
        if type(passwordVerify) ~= "function" then
            callback(false)
            return
        end
        local settled = false
        local function settle(result)
            if settled then
                return
            end
            settled = true
            callback(result == true)
        end
        local ok, accepted = pcall(passwordVerify, raw, hash, {}, function(result)
            settle(result)
        end)
        if not ok or accepted == false then
            settle(false)
        end
        return
    end
    if Config.panelAllowLegacySha256 ~= true or not isSha256Hash(hash) then
        callback(false)
        return
    end
    local digest = SAC.hashHex(raw)
    callback(digest ~= nil and SAC.safeEquals(digest, string.upper(hash)))
end

local function stateFor(player)
    local serial = SAC.serialOf(player)
    if not serial then
        return nil
    end
    local state = panelState[serial]
    if not state then
        state = { failures = 0, lockUntil = 0 }
        panelState[serial] = state
    end
    return state, serial
end

local function locked(state)
    return state and state.lockUntil and state.lockUntil > now()
end

local function lockMessage(state)
    local remaining = (state and state.lockUntil and state.lockUntil - now()) or 0
    if remaining > 0 then
        local seconds = math.max(1, math.ceil(remaining / 1000))
        return "Too many attempts. Try again in " .. seconds .. "s."
    end
    return "Too many attempts. Try again later."
end

local function acquirePending(map, serial)
    local current = now()
    if map[serial] and current - map[serial] < 10000 then
        return false
    end
    map[serial] = current
    return true
end

local function sendDeny(player, generic)
    triggerClientEvent(player, "agc:sentinelAuth", resourceRoot, false, generic or "Access denied.")
end

local function recordFailure(player, state, kind)
    state.failures = state.failures + 1
    local maxAttempts = math.max(1, tonumber(Config.panelMaxAttempts) or 5)
    if state.failures >= maxAttempts then
        state.lockUntil = now() + math.max(1000, tonumber(Config.panelLockoutMs) or 600000)
        state.failures = 0
        if kind == "secret" then
            SAC.audit("PANEL_LOCK", player, "Secret attempts exceeded; temporary lockout")
        else
            SAC.audit("PANEL_LOCK", player, "Owner login attempts exceeded; temporary lockout")
        end
        return
    end
    if kind == "secret" then
        SAC.audit("PANEL_DENY", player, "Invalid Anti Gaming Chair secret")
    else
        SAC.audit("PANEL_LOGIN_FAIL", player, "Owner login rejected")
    end
end

local function panelNotice(player, message)
    if SAC.isPlayer(player) then
        triggerClientEvent(player, "agc:panelNotice", resourceRoot, message)
    end
end

addCommandHandler("agclog", function(player, commandName, secret)
    if not SAC.isPlayer(player) then
        return
    end
    if not hashesReady() then
        panelNotice(player, "Panel login is unavailable right now.")
        return
    end
    if not SAC.isEnabled() then
        panelNotice(player, "Anti Gaming Chair is disabled.")
        return
    end
    local state, serial = stateFor(player)
    if not state then
        return
    end
    if locked(state) then
        panelNotice(player, lockMessage(state))
        return
    end
    local current = now()
    local openCooldown = math.max(250, tonumber(Config.panelOpenCooldownMs) or 2000)
    if lastOpen[serial] and current - lastOpen[serial] < openCooldown then
        panelNotice(player, "Please wait a moment and try again.")
        return
    end
    lastOpen[serial] = current
    local submitted = trim(tostring(secret or ""))
    if submitted == "" then
        local token = SAC.createSession(player)
        if not token then
            panelNotice(player, "Session could not be created. Try again.")
            return
        end
        SAC.audit("PANEL_OPEN", player, "Anti Gaming Chair login dialog opened")
        triggerClientEvent(player, "agc:sentinelOpen", resourceRoot, token)
        return
    end
    if not acquirePending(pendingSecret, serial) then
        panelNotice(player, "Please wait a moment and try again.")
        return
    end
    verifyHash(submitted, Config.panelSecretHash, function(matched)
        pendingSecret[serial] = nil
        if not SAC.isPlayer(player) or SAC.serialOf(player) ~= serial then
            return
        end
        if not hashesReady() then
            panelNotice(player, "Panel login is unavailable right now.")
            return
        end
        local currentState = stateFor(player)
        if not currentState then
            return
        end
        if locked(currentState) then
            panelNotice(player, lockMessage(currentState))
            return
        end
        if not matched then
            recordFailure(player, currentState, "secret")
            SAC.addSuspicion(player, "panel_secret_probe", 8, "Invalid hidden panel secret attempt", {
                source = "Server command guard",
                confidence = "server-heuristic",
                cooldownMs = 10000
            })
            if locked(currentState) then
                panelNotice(player, lockMessage(currentState))
            else
                panelNotice(player, "Access denied.")
            end
            return
        end
        currentState.failures = 0
        currentState.lockUntil = 0
        local token = SAC.createSession(player)
        if not token then
            panelNotice(player, "Session could not be created. Try again.")
            return
        end
        SAC.audit("PANEL_OPEN", player, "Anti Gaming Chair secret accepted")
        triggerClientEvent(player, "agc:sentinelOpen", resourceRoot, token)
    end)
end)

addEventHandler("agc:sentinelLogin", root, function(token, username, password)
    local player = client
    if not SAC.isPlayer(player) then
        return
    end
    if not hashesReady() then
        sendDeny(player, "Panel login is unavailable right now.")
        return
    end
    if not SAC.validateSession(player, token) then
        sendDeny(player, "Session expired. Reopen the panel.")
        return
    end
    local state, serial = stateFor(player)
    if not state then
        sendDeny(player, "Access denied.")
        return
    end
    if locked(state) then
        sendDeny(player, lockMessage(state))
        return
    end
    if not SAC.rateLimit(player, "panel_login", 3, 1500) then
        sendDeny(player, "Please wait a moment and try again.")
        return
    end
    if not acquirePending(pendingLogin, serial) then
        sendDeny(player, "A login attempt is already in progress.")
        return
    end
    local userOk = false
    local passOk = false
    local remaining = 2
    local function finish()
        remaining = remaining - 1
        if remaining > 0 then
            return
        end
        pendingLogin[serial] = nil
        if not SAC.isPlayer(player) or SAC.serialOf(player) ~= serial then
            return
        end
        if not hashesReady() then
            sendDeny(player, "Panel login is unavailable right now.")
            return
        end
        local currentState = stateFor(player)
        if not currentState then
            sendDeny(player, "Access denied.")
            return
        end
        if locked(currentState) then
            sendDeny(player, lockMessage(currentState))
            return
        end
        if not SAC.validateSession(player, token) then
            sendDeny(player, "Session expired. Reopen the panel.")
            return
        end
        if userOk and passOk then
            currentState.failures = 0
            currentState.lockUntil = 0
            if not SAC.authenticateSession(player, token) then
                sendDeny(player, "Session expired. Reopen the panel.")
                return
            end
            SAC.extendSession(token)
            SAC.audit("PANEL_LOGIN", player, "Owner console authenticated")
            triggerClientEvent(player, "agc:sentinelAuth", resourceRoot, true, "Authenticated")
            return
        end
        recordFailure(player, currentState, "login")
        SAC.addSuspicion(player, "panel_login_probe", 10, "Failed hidden panel login attempt", {
            source = "Server session guard",
            confidence = "server-heuristic",
            cooldownMs = 10000
        })
        if locked(currentState) then
            sendDeny(player, lockMessage(currentState))
        else
            sendDeny(player, "Access denied.")
        end
    end
    verifyHash(username, Config.panelOwnerHash, function(matched)
        userOk = matched
        finish()
    end)
    verifyHash(password, Config.panelPasswordHash, function(matched)
        passOk = matched
        finish()
    end)
end)

local function snapshotFor(player, token)
    SAC.extendSession(token)
    local snapshot = SAC.getSnapshot(Config.panelMaxPlayers)
    snapshot.expires = (SAC.sessions[token] and SAC.sessions[token].expires) or 0
    snapshot.now = now()
    if type(AGC_REPORTERS) == "table" and type(AGC_REPORTERS.list) == "function" then
        snapshot.reporters = AGC_REPORTERS.list()
    else
        snapshot.reporters = {}
    end
    snapshot.trusted = AGC_TRUSTED.list()
    snapshot.online = AGC_BANS.online()
    snapshot.bans = AGC_BANS.list()
    snapshot.unix = getRealTime().timestamp
    if type(AGC) == "table" and type(AGC.getRequestItems) == "function" then
        snapshot.requests = AGC.getRequestItems(50)
    else
        snapshot.requests = {}
    end
    return snapshot
end

addEventHandler("agc:panelRequest", root, function(token)
    local player = client
    if not SAC.isPlayer(player) then
        return
    end
    if not hashesReady() then
        sendDeny(player, "Panel login is unavailable right now.")
        return
    end
    local valid = SAC.validateSession(player, token, true)
    if not valid then
        sendDeny(player, "Session expired. Reopen the panel.")
        return
    end
    local serial = SAC.serialOf(player)
    local current = now()
    local cooldown = math.max(200, tonumber(Config.panelRefreshCooldownMs) or 800)
    if serial and lastRefresh[serial] and current - lastRefresh[serial] < cooldown then
        return
    end
    if serial then
        lastRefresh[serial] = current
    end
    triggerClientEvent(player, "agc:sentinelData", resourceRoot, snapshotFor(player, token))
end)

addEventHandler("agc:panelAction", root, function(token, actionName, targetSerial)
    local player = client
    if not SAC.isPlayer(player) then
        return
    end
    if not hashesReady() then
        sendDeny(player, "Panel login is unavailable right now.")
        return
    end
    local valid = SAC.validateSession(player, token, true)
    if not valid then
        sendDeny(player, "Session expired. Reopen the panel.")
        return
    end
    actionName = tostring(actionName or "")
    if actionName == "close" then
        SAC.revokeSession(player)
        triggerClientEvent(player, "agc:sentinelAuth", resourceRoot, false, "Console closed.")
        SAC.audit("PANEL_CLOSE", player, "Owner console closed")
        return
    end
    local serial = SAC.serialOf(player)
    local current = now()
    local cooldown = math.max(150, tonumber(Config.panelRefreshCooldownMs) or 800)
    if serial and lastAction[serial] and current - lastAction[serial] < cooldown then
        return
    end
    if serial then
        lastAction[serial] = current
    end
    if actionName == "refresh" then
        triggerClientEvent(player, "agc:sentinelData", resourceRoot, snapshotFor(player, token))
        return
    end
    if actionName == "acknowledge" then
        targetSerial = tostring(targetSerial or "")
        if targetSerial ~= "" then
            local record = SAC.records[targetSerial]
            if record then
                record.acknowledged = true
                record.acknowledgedBy = SAC.clean(getPlayerName(player) or "?", 32)
                record.acknowledgedAt = current
                SAC.audit("PANEL_ACK", player, "Acknowledged player " .. tostring(record.name) .. " (" .. targetSerial .. ")")
            end
        end
        triggerClientEvent(player, "agc:sentinelData", resourceRoot, snapshotFor(player, token))
        return
    end
    if actionName == "banRequest" then
        if type(AGC) ~= "table" or type(AGC.banRequestById) ~= "function" then
            return
        end
        local ok, message = AGC.banRequestById(player, targetSerial)
        message = tostring(message or (ok and "Ban applied." or "Ban failed."))
        SAC.audit(ok and "PANEL_BAN_REQUEST" or "PANEL_BAN_REQUEST_FAIL", player, message)
        local snapshot = snapshotFor(player, token)
        snapshot.notice = message
        triggerClientEvent(player, "agc:sentinelData", resourceRoot, snapshot)
        return
    end
    if actionName == "kick" or actionName == "ban" or actionName == "unban" then
        if type(targetSerial) ~= "table" then
            return
        end
        targetSerial.reason = tostring(targetSerial.reason or "")
        local ok, result = AGC_BANS[actionName](player, targetSerial)
        SAC.audit("PANEL_" .. string.upper(actionName) .. (ok and "" or "_FAIL"), player, tostring(result))
        local snapshot = snapshotFor(player, token)
        snapshot.notice = result
        triggerClientEvent(player, "agc:sentinelData", resourceRoot, snapshot)
        return
    end
    if actionName == "addTrusted" or actionName == "removeTrusted" then
        local adding = actionName == "addTrusted"
        local ok, result = (adding and AGC_TRUSTED.add or AGC_TRUSTED.remove)(targetSerial)
        SAC.audit(adding and "PANEL_TRUST_ADD" or "PANEL_TRUST_REMOVE", player, tostring(result))
        local snapshot = snapshotFor(player, token)
        snapshot.notice = ok and ((adding and "Trusted admin added: " or "Trusted admin removed: ") .. tostring(result)) or tostring(result)
        triggerClientEvent(player, "agc:sentinelData", resourceRoot, snapshot)
        return
    end
    if actionName == "addReporter" or actionName == "removeReporter" or actionName == "addAdmin" or actionName == "removeAdmin" then
        if type(AGC_REPORTERS) ~= "table" then
            return
        end
        local adding = actionName == "addReporter" or actionName == "addAdmin"
        local ok, result
        if adding then
            ok, result = AGC_REPORTERS.add(targetSerial)
            if ok then
                SAC.audit("PANEL_REPORTER_ADD", player, "Added registered admin " .. tostring(result))
            else
                SAC.audit("PANEL_REPORTER_ADD_FAIL", player, tostring(result))
            end
        else
            ok, result = AGC_REPORTERS.remove(targetSerial)
            if ok then
                SAC.audit("PANEL_REPORTER_REMOVE", player, "Removed registered admin " .. tostring(result))
            else
                SAC.audit("PANEL_REPORTER_REMOVE_FAIL", player, tostring(result))
            end
        end
        local snapshot = snapshotFor(player, token)
        snapshot.notice = ok and ((adding and "Registered admin added: " or "Registered admin removed: ") .. tostring(result)) or tostring(result)
        triggerClientEvent(player, "agc:sentinelData", resourceRoot, snapshot)
        return
    end
    SAC.audit("PANEL_UNKNOWN_ACTION", player, "Rejected action " .. SAC.clean(actionName, 40))
end)

addEventHandler("onPlayerQuit", root, function()
    local serial = SAC.serialOf(source)
    if serial then
        panelState[serial] = nil
        lastOpen[serial] = nil
        lastRefresh[serial] = nil
        lastAction[serial] = nil
        pendingSecret[serial] = nil
        pendingLogin[serial] = nil
    end
end)

addEventHandler("onResourceStart", resourceRoot, function()
    if not hashesReady() then
        outputServerLog("[AGC][Anti Gaming Chair] Panel hashes are missing, insecure, or bcrypt is unavailable; hidden console disabled.")
    elseif Config.panelAllowLegacySha256 == true then
        outputServerLog("[AGC][Anti Gaming Chair] Legacy SHA-256 panel verification is enabled; migrate to bcrypt.")
    end
end)
