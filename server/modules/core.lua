SAC = SAC or {}

SAC.version = "1.2.2"
SAC.records = {}
SAC.sessions = {}
SAC.buckets = {}
SAC.auditLog = {}
SAC.tokenCounter = 0

local tierThresholds = {
    { score = 145, id = 4, name = "Critical" },
    { score = 95, id = 3, name = "High" },
    { score = 55, id = 2, name = "Suspicious" },
    { score = 25, id = 1, name = "Watch" }
}

local confidenceWeight = {
    ["server-confirmed"] = 1.0,
    ["server-observed"] = 0.9,
    ["server-heuristic"] = 0.65,
    ["client-unverified"] = 0.28,
    ["unverified"] = 0.28,
    ["informational"] = 0.1
}

local function finite(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end
SAC.finite = finite

local function clean(value, limit)
    local text = tostring(value == nil and "" or value)
    text = text:gsub("[%c]", " ")
    limit = limit or 160
    if #text > limit then
        if limit > 3 then
            text = text:sub(1, limit - 3) .. "..."
        else
            text = text:sub(1, limit)
        end
    end
    return text
end

local function isPlayerElement(element)
    if not element or not isElement(element) then
        return false
    end
    return getElementType(element) == "player"
end

local function isIgnoredAdmin(player)
    if AGC_TRUSTED and AGC_TRUSTED.has(SAC.serialOf(player)) then
        return true
    end
    if Config.anticheatIgnoreAdmins == false then
        return false
    end
    if AGC and type(AGC.isAdmin) == "function" then
        local ok, result = pcall(AGC.isAdmin, player)
        return ok and result == true
    end
    return false
end
SAC.isExempt = isIgnoredAdmin

function SAC.tierFor(score)
    score = finite(score) and score or 0
    for _, threshold in ipairs(tierThresholds) do
        if score >= threshold.score then
            return threshold.id, threshold.name
        end
    end
    return 0, "Clean"
end

function SAC.isEnabled()
    return Config.anticheatEnabled ~= false
end

function SAC.isPlayer(player)
    return isPlayerElement(player)
end

function SAC.serialOf(player)
    if not isPlayerElement(player) then
        return nil
    end
    local serial = getPlayerSerial(player)
    if type(serial) ~= "string" or serial == "" then
        return nil
    end
    return serial
end

function SAC.clean(value, limit)
    return clean(value, limit)
end

function SAC.rateLimit(player, key, limit, windowMs)
    local serial = SAC.serialOf(player)
    if not serial then
        return false
    end
    key = clean(key, 40)
    limit = math.max(1, tonumber(limit) or 5)
    windowMs = math.max(100, tonumber(windowMs) or 1000)
    local now = getTickCount()
    local buckets = SAC.buckets[serial]
    if not buckets then
        buckets = {}
        SAC.buckets[serial] = buckets
    end
    local entries = buckets[key]
    if not entries then
        entries = {}
        buckets[key] = entries
    end
    local kept = {}
    for _, stamp in ipairs(entries) do
        if now - stamp < windowMs then
            kept[#kept + 1] = stamp
        end
    end
    if #kept >= limit then
        buckets[key] = kept
        return false
    end
    kept[#kept + 1] = now
    buckets[key] = kept
    return true
end

function SAC.notifyAdmins(message)
    if Config.anticheatAlertAdmins == false then
        return false
    end
    local line = "[AGC] " .. tostring(message)
    if AGC and type(AGC.notifyOwlAdmins) == "function" then
        local ok, sent = pcall(AGC.notifyOwlAdmins, line)
        if ok and sent then
            return true
        end
    end
    local players = getElementsByType("player")
    local delivered = false
    for _, player in ipairs(players) do
        if isPlayerElement(player) then
            local admin = false
            if AGC and type(AGC.isAdmin) == "function" then
                local ok, result = pcall(AGC.isAdmin, player)
                admin = ok and result == true
            end
            if admin then
                outputChatBox(line, player, 255, 170, 0)
                delivered = true
            end
        end
    end
    return delivered
end

function SAC.audit(action, player, detail)
    local entry = {
        time = getTickCount(),
        action = clean(action, 40),
        player = isPlayerElement(player) and clean(getPlayerName(player), 32) or "?",
        serial = isPlayerElement(player) and (SAC.serialOf(player) or "") or "",
        detail = clean(detail, 220)
    }
    table.insert(SAC.auditLog, 1, entry)
    while #SAC.auditLog > 150 do
        table.remove(SAC.auditLog)
    end
    outputServerLog("[AGC][Audit] " .. entry.action .. " | " .. entry.player .. " | " .. entry.detail)
end

function SAC.pruneRecords()
    local maxRecords = math.max(50, tonumber(Config.anticheatMaxRecords) or 400)
    local count = 0
    for _ in pairs(SAC.records) do
        count = count + 1
    end
    if count <= maxRecords then
        return
    end
    local now = getTickCount()
    local maxAge = tonumber(Config.anticheatRecordMaxAgeMs) or 86400000
    local removable = {}
    for serial, record in pairs(SAC.records) do
        if not record.online then
            removable[#removable + 1] = { serial = serial, lastSeen = record.lastSeen or 0, expired = (now - (record.lastSeen or 0)) > maxAge }
        end
    end
    table.sort(removable, function(a, b)
        if a.expired ~= b.expired then
            return a.expired
        end
        return a.lastSeen < b.lastSeen
    end)
    local overflow = count - maxRecords
    for _, item in ipairs(removable) do
        if overflow <= 0 then
            break
        end
        SAC.records[item.serial] = nil
        overflow = overflow - 1
    end
end

function SAC.ensureRecord(player)
    local serial = SAC.serialOf(player)
    if not serial then
        return nil
    end
    local now = getTickCount()
    local record = SAC.records[serial]
    if not record then
        record = {
            serial = serial,
            name = clean(getPlayerName(player) or "?", 32),
            firstSeen = now,
            score = 0,
            tier = 0,
            tierName = "Clean",
            events = {},
            evidence = {},
            lastByCheat = {},
            flags = {},
            acknowledged = false,
            acknowledgedBy = "",
            acknowledgedAt = 0
        }
        SAC.records[serial] = record
        SAC.pruneRecords()
    end
    record.player = player
    record.online = true
    record.name = clean(getPlayerName(player) or record.name or "?", 32)
    record.lastSeen = now
    return record, serial
end

function SAC.addEvidence(record, cheat, detail, source, confidence, points, payload)
    local now = getTickCount()
    local item = {
        time = now,
        cheat = clean(cheat, 48),
        detail = clean(detail, 240),
        source = clean(source, 60),
        confidence = clean(confidence, 24),
        points = points,
        payload = type(payload) == "string" and clean(payload, 300) or clean(detail, 240)
    }
    table.insert(record.evidence, 1, item)
    local maxEvidence = math.max(10, tonumber(Config.anticheatMaxEvidence) or 60)
    while #record.evidence > maxEvidence do
        table.remove(record.evidence)
    end
    item.name = record.name
    item.serial = record.serial
end

local movementSignals = {
    teleport = true, speed_hack = true, fly_hover = true,
    vehicle_teleport = true, vehicle_speed = true, vehicle_fly = true,
    behavior_vehicle_speed = true, behavior_onfoot_speed = true
}

function SAC.addSuspicion(player, cheat, points, detail, options)
    if not SAC.isEnabled() or not isPlayerElement(player) then
        return false
    end
    options = type(options) == "table" and options or {}
    if isIgnoredAdmin(player) and options.ignoreAdmin ~= true then
        return false
    end
    if movementSignals[cheat] and SAC.hasGrace and SAC.hasGrace(player) then
        return false
    end
    points = tonumber(points) or 0
    if not finite(points) or points <= 0 then
        return false
    end
    local record = SAC.ensureRecord(player)
    if not record then
        return false
    end
    local now = getTickCount()
    cheat = clean(cheat, 48)
    local cooldown = tonumber(options.cooldownMs) or 4000
    local last = record.lastByCheat[cheat]
    if last and now - last < cooldown and options.skipCooldown ~= true then
        return false
    end
    record.lastByCheat[cheat] = now

    local confidence = clean(options.confidence or "server-observed", 24)
    local weight = confidenceWeight[confidence] or confidenceWeight["client-unverified"]
    local effective = math.floor((points * weight) + 0.5)
    if effective < 1 then
        effective = 1
    end
    local oldTier = record.tier or 0
    record.score = math.min(1000, (record.score or 0) + effective)
    local tier, tierName = SAC.tierFor(record.score)
    record.tier = tier
    record.tierName = tierName
    record.lastCheat = cheat
    record.lastCheatTime = now
    record.lastDetail = clean(detail, 220)
    record.lastSource = clean(options.source or "", 60)
    record.lastConfidence = confidence

    local source = clean(options.source or "", 60)
    local event = {
        time = now,
        cheat = cheat,
        points = effective,
        rawPoints = points,
        detail = clean(detail, 240),
        source = source,
        confidence = confidence,
        tier = tier,
        tierName = tierName
    }
    table.insert(record.events, 1, event)
    local maxEvents = math.max(20, tonumber(Config.anticheatMaxEvents) or 80)
    while #record.events > maxEvents do
        table.remove(record.events)
    end

    SAC.addEvidence(record, cheat, detail, source, confidence, effective, options.evidence)
    record.acknowledged = false
    record.acknowledgedBy = ""
    record.acknowledgedAt = 0

    local alertTier = tonumber(Config.anticheatAlertTier) or 2
    local alertCooldown = tonumber(Config.anticheatAlertCooldownMs) or 15000
    local shouldAlert = options.forceAlert == true or (tier > oldTier and tier >= alertTier)
    if shouldAlert and (not record.lastAlert or now - record.lastAlert >= alertCooldown) then
        record.lastAlert = now
        local message = string.format(
            "%s | %s | score %d (%s) | %s | %s | %s",
            record.name,
            tostring(event.cheat),
            record.score,
            tierName,
            event.detail,
            source ~= "" and source or "server",
            confidence
        )
        SAC.notifyAdmins(message)
        outputServerLog("[AGC][Alert] " .. message)
    end
    return true
end

function SAC.ingestLegacy(kind, player, value, reason, evidence, source, confidence)
    if not SAC.isEnabled() or not isPlayerElement(player) then
        return
    end
    kind = clean(kind, 40)
    if kind == "ac" then
        SAC.addSuspicion(player, "mta_anticheat", 60, evidence or reason or ("MTA AC info: " .. tostring(value)), {
            source = source or "MTA anti-cheat",
            confidence = "server-confirmed",
            cooldownMs = 5000,
            forceAlert = true
        })
    elseif kind == "d3d9" then
        SAC.addSuspicion(player, "custom_d3d9", 2, evidence or ("Custom d3d9 hash observed: " .. tostring(value)), {
            source = source or "MTA anti-cheat info",
            confidence = confidence or "informational",
            cooldownMs = 60000,
            skipCooldown = true
        })
    elseif kind == "behavior" then
        local behavior = clean(value, 40)
        local points = 9
        if behavior:sub(1, 17) == "overlay_followup_" then
            points = math.max(1, tonumber(Config.behaviorHotkeyFollowUpPoints) or 120)
        elseif behavior == "wallbang" then
            points = 5
        elseif behavior:sub(1, 7) == "hotkey_" then
            points = math.max(1, tonumber(Config.behaviorHotkeyPoints) or 2)
        elseif behavior:find("money", 1, true) or behavior:find("speed", 1, true) then
            points = 10
        end
        SAC.addSuspicion(player, "behavior_" .. behavior, points, evidence or reason or behavior, {
            source = source or "Behavior monitor",
            confidence = confidence or "server-observed",
            cooldownMs = 6000
        })
    end
end

function SAC.hashHex(text)
    local raw = tostring(text == nil and "" or text)
    local ok, digest = pcall(sha256, raw)
    if ok and type(digest) == "string" and digest ~= "" then
        return string.upper(digest)
    end
    return nil
end

function SAC.safeEquals(a, b)
    if type(a) ~= "string" or type(b) ~= "string" then
        return false
    end
    if #a ~= #b then
        return false
    end
    local diff = 0
    for index = 1, #a do
        if string.byte(a, index) ~= string.byte(b, index) then
            diff = diff + 1
        end
    end
    return diff == 0
end

function SAC.newToken(player)
    local serial = SAC.serialOf(player) or "unknown"
    SAC.tokenCounter = SAC.tokenCounter + 1
    local seed = table.concat({
        tostring(getTickCount()),
        tostring(serial),
        tostring(SAC.tokenCounter),
        tostring(math.random(100000, 999999)),
        tostring({})
    }, ":")
    local token = SAC.hashHex(seed)
    if not token then
        token = string.upper(string.gsub(seed, "[^%w]", ""))
    end
    return token
end

function SAC.pruneSessions()
    local now = getTickCount()
    for token, session in pairs(SAC.sessions) do
        if session.expires <= now or not isPlayerElement(session.player) then
            SAC.sessions[token] = nil
        end
    end
end

function SAC.createSession(player, ttlMs)
    if not isPlayerElement(player) then
        return nil
    end
    SAC.pruneSessions()
    local serial = SAC.serialOf(player) or ""
    local oldToken = SAC.sessionsBySerial and SAC.sessionsBySerial[serial]
    if oldToken then
        SAC.sessions[oldToken] = nil
    end
    local token = SAC.newToken(player)
    local ttl = math.max(30000, tonumber(ttlMs) or tonumber(Config.panelSessionMs) or 300000)
    local session = {
        token = token,
        player = player,
        serial = serial,
        created = getTickCount(),
        expires = getTickCount() + ttl,
        authenticated = false
    }
    SAC.sessions[token] = session
    SAC.sessionsBySerial = SAC.sessionsBySerial or {}
    SAC.sessionsBySerial[serial] = token
    return token
end

function SAC.validateSession(player, token, requireAuthenticated)
    if not isPlayerElement(player) or type(token) ~= "string" or #token < 16 or #token > 160 then
        return false, nil
    end
    local session = SAC.sessions[token]
    if not session then
        return false, nil
    end
    if session.player ~= player or session.serial ~= (SAC.serialOf(player) or "") then
        return false, nil
    end
    if getTickCount() > session.expires then
        SAC.sessions[token] = nil
        return false, nil
    end
    if requireAuthenticated and session.authenticated ~= true then
        return false, session
    end
    return true, session
end

function SAC.hasAuthenticatedSession(player)
    if not isPlayerElement(player) then
        return false
    end
    local now = getTickCount()
    for _, session in pairs(SAC.sessions) do
        if session.player == player and session.authenticated == true and now <= session.expires then
            return true
        end
    end
    return false
end

function SAC.authenticateSession(player, token)
    local ok, session = SAC.validateSession(player, token)
    if not ok or not session then
        return false
    end
    session.authenticated = true
    return true
end

function SAC.extendSession(token)
    local session = SAC.sessions[token]
    if session then
        local ttl = math.max(30000, tonumber(Config.panelSessionMs) or 300000)
        session.expires = getTickCount() + ttl
    end
end

function SAC.revokeSession(player)
    local serial = SAC.serialOf(player)
    if not serial then
        return
    end
    local token = SAC.sessionsBySerial and SAC.sessionsBySerial[serial]
    if token then
        SAC.sessions[token] = nil
        SAC.sessionsBySerial[serial] = nil
    end
end

function SAC.getSnapshot(maxPlayers)
    local playersList = {}
    local seen = {}
    local onlinePlayers = getElementsByType("player")
    for _, player in ipairs(onlinePlayers) do
        if isPlayerElement(player) then
            local record = SAC.ensureRecord(player)
            if record then
                seen[record.serial] = true
                playersList[#playersList + 1] = record
            end
        end
    end
    for serial, record in pairs(SAC.records) do
        if not seen[serial] then
            record.online = false
            playersList[#playersList + 1] = record
        end
    end
    table.sort(playersList, function(a, b)
        if (a.score or 0) ~= (b.score or 0) then
            return (a.score or 0) > (b.score or 0)
        end
        if (a.online and 1 or 0) ~= (b.online and 1 or 0) then
            return a.online == true
        end
        return (a.lastSeen or 0) > (b.lastSeen or 0)
    end)
    local limit = math.max(1, math.min(200, tonumber(maxPlayers) or tonumber(Config.panelMaxPlayers) or 80))
    local rows = {}
    for index, record in ipairs(playersList) do
        if index > limit then
            break
        end
        local events = {}
        for eventIndex, event in ipairs(record.events or {}) do
            if eventIndex > 12 then
                break
            end
            events[#events + 1] = event
        end
        local evidence = {}
        for evidenceIndex, item in ipairs(record.evidence or {}) do
            if evidenceIndex > 12 then
                break
            end
            evidence[#evidence + 1] = item
        end
        rows[#rows + 1] = {
            name = record.name,
            serial = record.serial,
            score = record.score or 0,
            tier = record.tier or 0,
            tierName = record.tierName or "Clean",
            online = record.online == true,
            lastCheat = record.lastCheat or "",
            lastDetail = record.lastDetail or "",
            lastSource = record.lastSource or "",
            lastConfidence = record.lastConfidence or "",
            lastCheatTime = record.lastCheatTime or 0,
            lastSeen = record.lastSeen or 0,
            firstSeen = record.firstSeen or 0,
            acknowledged = record.acknowledged == true,
            acknowledgedBy = record.acknowledgedBy or "",
            acknowledgedAt = record.acknowledgedAt or 0,
            events = events,
            evidence = evidence
        }
    end
    return {
        generated = getTickCount(),
        version = SAC.version,
        players = rows,
        audit = SAC.auditLog,
        auditCount = #SAC.auditLog
    }
end

addEventHandler("onPlayerJoin", root, function()
    if SAC.isEnabled() then
        SAC.ensureRecord(source)
    end
end)

addEventHandler("onPlayerQuit", root, function()
    local serial = SAC.serialOf(source)
    if not serial then
        return
    end
    local record = SAC.records[serial]
    if record then
        record.online = false
        record.player = nil
        record.lastSeen = getTickCount()
    end
    SAC.buckets[serial] = nil
    local token = SAC.sessionsBySerial and SAC.sessionsBySerial[serial]
    if token then
        SAC.sessions[token] = nil
        SAC.sessionsBySerial[serial] = nil
    end
end)

addEventHandler("onResourceStop", resourceRoot, function()
    SAC.sessions = {}
    SAC.sessionsBySerial = {}
end)
