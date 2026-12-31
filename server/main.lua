local itemOrder = {}
local itemsById = {}
local logs = {}
local nextItemId = 1
local detectionSeen = {}
local detectionWindows = {}
local requestLast = {}
local actionLast = {}

addEvent("agc:submitDetection", true)
addEvent("agc:requestPanel", true)
addEvent("agc:submitBanRequest", true)
addEvent("agc:action", true)
addEvent("agc:panelState", false)
addEvent("agc:data", false)
addEvent("agc:notice", false)
addEvent("agc:panelNotice", false)

local function sanitize(value, maxLength)
    if type(value) ~= "string" then
        return ""
    end
    value = value:gsub("[%c]", " ")
    if maxLength and #value > maxLength then
        value = value:sub(1, maxLength)
    end
    return value
end

local function serialListed(list, serial)
    if type(list) ~= "table" or type(serial) ~= "string" or serial == "" then
        return false
    end
    for _, listed in ipairs(list) do
        if listed == serial then
            return true
        end
    end
    return false
end

local function isPlayerElement(player)
    return isElement(player) and getElementType(player) == "player"
end

local function isAclMember(player)
    local account = getPlayerAccount(player)
    if not account or isGuestAccount(account) then
        return false
    end
    local accountName = getAccountName(account)
    local group = aclGetGroup(Config.adminAclGroup)
    if not accountName or not group then
        return false
    end
    local ok, allowed = pcall(isObjectInACLGroup, "user." .. accountName, group)
    return ok and allowed == true
end

local function isAclAdmin(player)
    return Config.allowAclAdmins and isAclMember(player)
end

local function playerAccountId(player)
    if not isPlayerElement(player) then
        return nil
    end
    local account = getPlayerAccount(player)
    if not account or isGuestAccount(account) then
        return nil
    end
    local ok, accountId = pcall(getAccountID, account)
    if not ok then
        return nil
    end
    return tonumber(accountId) or nil
end

local function isRunning(resourceName)
    local resource = getResourceFromName(resourceName)
    return resource and getResourceState(resource) == "running"
end

local function owlAdminLevel(player)
    if not isPlayerElement(player) then
        return 0
    end
    local level = tonumber(getElementData(player, "admin_level")) or 0
    if level > 0 then
        return level
    end
    if isRunning("global") then
        local ok, globalLevel = pcall(function()
            return exports.global:getPlayerAdminLevel(player)
        end)
        if ok then
            return tonumber(globalLevel) or 0
        end
    end
    return 0
end

local function owlIntegrationAdmin(player)
    if not isRunning("integration") then
        return false
    end
    local ok, result = pcall(function()
        return exports.integration:isPlayerTrialAdmin(player)
    end)
    return ok and result == true
end

local function isOwlAdmin(player)
    if not Config.useOwlAdminLevels then
        return false
    end
    if owlIntegrationAdmin(player) then
        return true
    end
    return owlAdminLevel(player) >= (tonumber(Config.owlAdminMinLevel) or 1)
end

local function notifyOwlAdmins(message)
    if not Config.notifyOwlAdmins or not isRunning("global") then
        return false
    end
    local ok = pcall(function()
        exports.global:sendMessageToAdmins("[AGC] " .. message)
    end)
    return ok
end

local function isAdmin(player)
    if not isPlayerElement(player) then
        return false
    end
    if serialListed(Config.adminSerials, getPlayerSerial(player)) then
        return true
    end
    if isOwlAdmin(player) then
        return true
    end
    return isAclAdmin(player)
end

local function isApprover(player)
    if not isPlayerElement(player) then
        return false
    end
    if serialListed(Config.approverSerials, getPlayerSerial(player)) then
        return true
    end
    if Config.allowAdminApproval then
        return isAdmin(player)
    end
    return false
end

local function canView(player)
    return isAdmin(player) or isApprover(player)
end

local function isReporter(player)
    if not isPlayerElement(player) then
        return false
    end
    if canView(player) then
        return true
    end
    if type(AGC_REPORTERS) ~= "table" or type(AGC_REPORTERS.has) ~= "function" then
        return false
    end
    return AGC_REPORTERS.has(getPlayerSerial(player)) == true
end

local function isRegisteredAdmin(player)
    if not isPlayerElement(player) then
        return false
    end
    if type(AGC_REPORTERS) ~= "table" or type(AGC_REPORTERS.has) ~= "function" then
        return false
    end
    return AGC_REPORTERS.has(getPlayerSerial(player)) == true
end

local function hasFullPanelAccess(player)
    if not isPlayerElement(player) or not canView(player) then
        return false
    end
    if not SAC or type(SAC.hasAuthenticatedSession) ~= "function" then
        return false
    end
    return SAC.hasAuthenticatedSession(player) == true
end

local function hasPanelAccess(player)
    return hasFullPanelAccess(player) or isRegisteredAdmin(player)
end

local function playerLabel(player)
    if not isPlayerElement(player) then
        return "console"
    end
    local name = sanitize(getPlayerName(player) or "?", 64)
    local serial = getPlayerSerial(player) or "?"
    return name .. " (" .. serial .. ")"
end

local function nowText()
    return os.date("%Y-%m-%d %H:%M:%S")
end

local function addLog(category, actor, message)
    local line = string.format("%s | %s | %s | %s", nowText(), category, actor, message)
    logs[#logs + 1] = line
    while #logs > Config.maxLogs do
        table.remove(logs, 1)
    end
    outputServerLog("[AGC] " .. line)
end

local function notify(player, message)
    if isPlayerElement(player) then
        triggerClientEvent(player, "agc:notice", resourceRoot, message)
    end
end

local function addItem(kind, data)
    local item = data
    item.id = nextItemId
    nextItemId = nextItemId + 1
    item.kind = kind
    item.time = item.time or nowText()
    itemsById[item.id] = item
    itemOrder[#itemOrder + 1] = item.id
    while #itemOrder > Config.maxItems do
        local oldId = table.remove(itemOrder, 1)
        itemsById[oldId] = nil
    end
    return item.id
end

local function findPlayerBySerial(serial)
    if type(serial) ~= "string" or serial == "" then
        return nil
    end
    for _, player in ipairs(getElementsByType("player")) do
        if getPlayerSerial(player) == serial then
            return player
        end
    end
    return nil
end

local function resolveTarget(targetName, targetSerial)
    local target = findPlayerBySerial(targetSerial)
    if target then
        return target
    end
    if type(targetName) ~= "string" or targetName == "" then
        return nil
    end
    local byName = getPlayerFromName(targetName)
    if isPlayerElement(byName) then
        return byName
    end
    local lowerName = string.lower(targetName)
    for _, player in ipairs(getElementsByType("player")) do
        if string.lower(getPlayerName(player) or "") == lowerName then
            return player
        end
    end
    local numeric = tonumber(targetName)
    if numeric and type(getPlayerID) == "function" then
        for _, player in ipairs(getElementsByType("player")) do
            local ok, playerId = pcall(getPlayerID, player)
            if ok and tonumber(playerId) == numeric then
                return player
            end
        end
    end
    if type(getPlayerFromPartialName) == "function" then
        local ok, partial = pcall(getPlayerFromPartialName, targetName)
        if ok and isPlayerElement(partial) then
            return partial
        end
    end
    local serialCandidate = string.upper(targetName)
    if #serialCandidate == 32 and serialCandidate:match("^[0-9A-F]+$") then
        return findPlayerBySerial(serialCandidate)
    end
    return nil
end

local function nativeBanTarget(actor, target, targetSerial, banReason)
    if target then
        local ban = banPlayer(target, Config.banByIP, Config.banByUsername, Config.banBySerial, actor, banReason, Config.banSeconds)
        if ban then
            return true, "Target banned."
        end
        return false, "banPlayer failed; check ACL rights and configured ban methods."
    end
    if type(targetSerial) == "string" and targetSerial ~= "" and Config.banBySerial then
        local ban = addBan(nil, nil, targetSerial, actor, banReason, Config.banSeconds)
        if ban then
            return true, "Offline target serial banned."
        end
        return false, "addBan failed; check ACL rights."
    end
    return false, "Target is offline and no serial is available."
end

local function owlAccountId(player)
    if not isPlayerElement(player) then
        return nil
    end
    local id = tonumber(getElementData(player, "account:id"))
    if id then
        return id
    end
    return playerAccountId(player)
end

local function owlBanTarget(actor, target, targetSerial, banReason)
    local accountId = target and owlAccountId(target) or nil
    local targetIP = target and getPlayerIP(target) or ""
    local adminId = owlAccountId(actor)
    local banAccount = Config.banByUsername and accountId or nil
    local banSerial = Config.banBySerial and targetSerial ~= "" and targetSerial or nil
    local banIP = Config.banByIP and targetIP ~= "" and targetIP or nil
    if not banAccount and not banSerial and not banIP then
        return false, "No ban method is available for this target."
    end
    local hours = 0
    if Config.banSeconds and Config.banSeconds > 0 then
        hours = math.max(1, math.ceil(Config.banSeconds / 3600))
    end
    local ok, result = pcall(function()
        return exports.bans:addToBan(banAccount, banSerial, banIP, adminId, banReason, hours)
    end)
    if not ok or not result then
        return false, "OwlGaming bans export failed; check the bans resource and database."
    end
    local kicked = 0
    for _, player in ipairs(getElementsByType("player")) do
        local matches = false
        if banSerial and getPlayerSerial(player) == banSerial then
            matches = true
        elseif banAccount and playerAccountId(player) == banAccount then
            matches = true
        elseif banIP and getPlayerIP(player) == banIP then
            matches = true
        end
        if matches then
            if kickPlayer(player, actor, "AGC: " .. banReason) then
                kicked = kicked + 1
            end
        end
    end
    local message = "Ban recorded in OwlGaming database."
    if kicked > 0 then
        message = message .. " Kicked " .. kicked .. " matching player(s)."
    elseif target then
        message = message .. " The matching player could not be kicked; check ACL rights."
    end
    return true, message
end

local function banTarget(actor, targetName, targetSerial, reason)
    if not Config.banByIP and not Config.banBySerial and not Config.banByUsername then
        return false, "No ban method is enabled in config."
    end
    local target = resolveTarget(targetName, targetSerial)
    local banReason = sanitize(reason, 200)
    if #banReason == 0 then
        banReason = "Anti Gaming Chair"
    end
    local resolvedSerial = target and getPlayerSerial(target) or targetSerial
    local useOwl = Config.banBackend == "owl" or (Config.banBackend == "auto" and isRunning("bans"))
    local ok, message
    if useOwl then
        if not isRunning("bans") then
            return false, "OwlGaming bans resource is not running."
        end
        ok, message = owlBanTarget(actor, target, resolvedSerial, banReason)
    else
        ok, message = nativeBanTarget(actor, target, resolvedSerial, banReason)
    end
    if ok then
        local targetLabel = target and playerLabel(target) or (resolvedSerial ~= "" and resolvedSerial or targetName)
        notifyOwlAdmins("Ban applied by " .. playerLabel(actor) .. " on " .. targetLabel .. ": " .. banReason)
    end
    return ok, message
end

local function buildData(filterSerial)
    local items = {}
    for index = #itemOrder, 1, -1 do
        local item = itemsById[itemOrder[index]]
        if item and (not filterSerial or (item.kind == "request" and item.requesterSerial == filterSerial)) then
            local row = {
                id = item.id,
                kind = item.kind,
                category = item.category or item.kind,
                source = item.source or "",
                confidence = item.confidence or "",
                status = item.status,
                playerName = item.playerName or item.requesterName or "",
                requesterName = item.requesterName or item.playerName or "",
                requesterSerial = item.requesterSerial or "",
                targetName = item.targetName or item.playerName or "",
                targetSerial = item.targetSerial or "",
                reason = item.reason or item.value or "",
                evidence = item.evidence or item.detail or "",
                time = item.time or "",
                value = item.value or "",
                decidedBy = item.decidedBy or "",
                decidedAt = item.decidedAt or ""
            }
            items[#items + 1] = row
        end
    end
    local recentLogs = {}
    if not filterSerial then
        local firstLog = math.max(1, #logs - 19)
        for index = firstLog, #logs do
            recentLogs[#recentLogs + 1] = logs[index]
        end
    end
    return { items = items, logs = recentLogs }
end

local function pushData(player)
    if hasFullPanelAccess(player) then
        triggerClientEvent(player, "agc:data", resourceRoot, buildData())
    elseif isRegisteredAdmin(player) then
        triggerClientEvent(player, "agc:data", resourceRoot, buildData(getPlayerSerial(player)))
    end
end

local function broadcastData()
    local fullData = buildData()
    for _, player in ipairs(getElementsByType("player")) do
        if hasFullPanelAccess(player) then
            triggerClientEvent(player, "agc:data", resourceRoot, fullData)
        elseif isRegisteredAdmin(player) then
            triggerClientEvent(player, "agc:data", resourceRoot, buildData(getPlayerSerial(player)))
        end
    end
end

local function getFreshDetectionWindow(serial, now)
    local window = detectionWindows[serial]
    if not window or now - window.start >= Config.detectionWindowMs then
        window = { start = now, count = 0 }
        detectionWindows[serial] = window
    end
    return window
end

local function handleDetection(player, kind, value, detail, source, confidence, alertAdmins)
    if not isPlayerElement(player) then
        return
    end
    kind = sanitize(kind, 16)
    value = sanitize(value, 160)
    detail = sanitize(detail, 160)
    source = sanitize(source or "Unverified client report", 64)
    confidence = sanitize(confidence or "unverified", 24)
    local allowed = { ac = true, d3d9 = true, process = true, file = true, behavior = true }
    if not allowed[kind] or value == "" then
        return
    end
    if kind == "behavior" and not Config.behaviorEnabled then
        return
    end
    if #detail == 0 then
        if kind == "process" then
            detail = "Known process name"
        elseif kind == "file" then
            detail = "Known file path"
        elseif kind == "ac" then
            detail = "MTA anti-cheat detection code"
        elseif kind == "behavior" then
            detail = "Suspicious behavior"
        else
            detail = "Custom Direct3D 9 library hash"
        end
    end
    local serial = getPlayerSerial(player) or ""
    if serial == "" then
        return
    end
    local key = kind .. ":" .. string.lower(value)
    detectionSeen[serial] = detectionSeen[serial] or {}
    if detectionSeen[serial][key] then
        return
    end
    local now = getTickCount()
    local window = getFreshDetectionWindow(serial, now)
    if window.count >= Config.maxDetectionReportsPerWindow then
        return
    end
    window.count = window.count + 1
    detectionSeen[serial][key] = true
    if SAC and type(SAC.ingestLegacy) == "function" then
        SAC.ingestLegacy(kind, player, value, detail, detail, source, confidence)
    end
    local id = addItem("report", {
        playerName = sanitize(getPlayerName(player) or "?", 64),
        playerSerial = serial,
        category = kind,
        source = source,
        confidence = confidence,
        value = value,
        detail = detail,
        status = "open"
    })
    addLog("DETECT", playerLabel(player), "item #" .. id .. " [" .. source .. "] " .. kind .. "=" .. value .. " (" .. detail .. ")")
    if alertAdmins then
        local alertText = playerLabel(player) .. " | " .. kind .. "=" .. value .. " | " .. detail
        local delivered = notifyOwlAdmins(alertText)
        if not delivered then
            for _, admin in ipairs(getElementsByType("player")) do
                if canView(admin) then
                    outputChatBox("[AGC] " .. alertText, admin, 255, 80, 80)
                end
            end
        end
    end
    broadcastData()
end

local function handleAction(player, actionName, itemKind, itemId)
    actionName = sanitize(actionName, 16)
    itemKind = sanitize(itemKind, 16)
    itemId = tonumber(itemId)
    local item = itemId and itemsById[itemId] or nil
    if not item or item.kind ~= itemKind then
        notify(player, "Item not found.")
        return
    end
    local serial = getPlayerSerial(player) or ""
    local now = getTickCount()
    if actionLast[serial] and now - actionLast[serial] < Config.actionCooldownMs then
        notify(player, "Please wait before trying again.")
        return
    end
    actionLast[serial] = now

    if actionName == "approve" or actionName == "deny" then
        if not isApprover(player) then
            notify(player, "Only an approver can approve or deny requests.")
            return
        end
        if item.kind ~= "request" then
            notify(player, "Only ban requests can be approved or denied.")
            return
        end
        if item.status ~= "pending" then
            notify(player, "This request is already " .. item.status .. ".")
            return
        end
        if actionName == "deny" then
            item.status = "denied"
            item.decidedBy = playerLabel(player)
            item.decidedAt = nowText()
            addLog("REQUEST", playerLabel(player), "denied request #" .. item.id)
            notify(player, "Ban request #" .. item.id .. " denied.")
            broadcastData()
            return
        end
        if not Config.allowSelfApproval and serial ~= "" and serial == item.requesterSerial then
            notify(player, "Self-approval is disabled.")
            return
        end
        local ok, message = banTarget(player, item.targetName, item.targetSerial, "Approved ban request #" .. item.id .. ": " .. (item.reason or ""))
        if not ok then
            notify(player, message)
            return
        end
        item.status = "approved"
        item.decidedBy = playerLabel(player)
        item.decidedAt = nowText()
        addLog("REQUEST", playerLabel(player), "approved request #" .. item.id .. " target=" .. (item.targetName or "?"))
        notify(player, "Ban request #" .. item.id .. " approved. " .. message)
        broadcastData()
        return
    end

    if actionName == "kick" then
        if not isAdmin(player) then
            notify(player, "Only an admin can kick.")
            return
        end
        local target
        local targetName
        local reason
        if item.kind == "request" then
            target = resolveTarget(item.targetName, item.targetSerial)
            targetName = item.targetName or "?"
            reason = "Ban request #" .. item.id .. ": " .. (item.reason or "")
        else
            target = resolveTarget(item.playerName, item.playerSerial)
            targetName = item.playerName or "?"
            reason = "AGC detection #" .. item.id .. ": " .. (item.value or "")
        end
        if not target then
            notify(player, "Target is not online.")
            return
        end
        local kicked = kickPlayer(target, player, "AGC: " .. reason)
        if not kicked then
            notify(player, "kickPlayer failed; check ACL rights.")
            return
        end
        if item.kind == "report" then
            item.status = "kicked"
            item.decidedBy = playerLabel(player)
            item.decidedAt = nowText()
        end
        addLog("KICK", playerLabel(player), "kicked " .. targetName .. " from item #" .. item.id)
        notify(player, "Kicked " .. targetName .. ".")
        broadcastData()
        return
    end

    if actionName == "ban" then
        if not isAdmin(player) then
            notify(player, "Only an admin can ban.")
            return
        end
        if item.kind == "request" then
            notify(player, "Ban requests must be approved or denied by an approver.")
            return
        end
        if item.status == "banned" then
            notify(player, "This report is already banned.")
            return
        end
        local targetName = item.playerName or ""
        local targetSerial = item.playerSerial or ""
        local reason = "AGC detection #" .. item.id .. ": " .. (item.value or "")
        local ok, message = banTarget(player, targetName, targetSerial, reason)
        if not ok then
            notify(player, message)
            return
        end
        item.status = "banned"
        item.decidedBy = playerLabel(player)
        item.decidedAt = nowText()
        addLog("BAN", playerLabel(player), "banned " .. (targetName ~= "" and targetName or targetSerial) .. " from item #" .. item.id)
        notify(player, "Ban applied. " .. message)
        broadcastData()
        return
    end

    notify(player, "Unknown action.")
end

addEventHandler("agc:submitDetection", root, function(kind, value, detail)
    local player = client
    if not isPlayerElement(player) or not Config.allowClientDetectionReports then
        return
    end
    if SAC and not SAC.rateLimit(player, "ac_submitDetection", 3, 5000) then
        return
    end
    handleDetection(player, kind, value, detail, "Unverified client report", "unverified", false)
end)

addEventHandler("agc:requestPanel", root, function()
    local player = client
    if not isPlayerElement(player) then
        return
    end
    if SAC and not SAC.rateLimit(player, "ac_requestPanel", 4, 3000) then
        return
    end
    if not hasPanelAccess(player) then
        notify(player, "You do not have access to the Anti Gaming Chair panel.")
        return
    end
    local restricted = not hasFullPanelAccess(player)
    triggerClientEvent(player, "agc:panelState", resourceRoot, {
        canAdmin = not restricted and isAdmin(player),
        canApprove = not restricted and isApprover(player),
        restricted = restricted,
        level1Enabled = Config.level1Enabled,
        levels2And3Enabled = Config.levels2And3Enabled,
        behaviorEnabled = Config.behaviorEnabled
    })
    pushData(player)
end)

local function createBanRequest(player, targetName, reason, evidence)
    targetName = sanitize(targetName, 64)
    reason = sanitize(reason, 160)
    evidence = sanitize(evidence, 200)
    if targetName == "" then
        notify(player, "Target player ID, name, or serial is required.")
        return
    end
    if Config.requireReason and #reason < Config.minReasonLength then
        notify(player, "A reason of at least " .. Config.minReasonLength .. " characters is required.")
        return
    end
    local serial = getPlayerSerial(player) or ""
    local now = getTickCount()
    if requestLast[serial] and now - requestLast[serial] < Config.banRequestCooldownMs then
        notify(player, "Please wait before submitting another request.")
        return
    end
    requestLast[serial] = now
    local target = resolveTarget(targetName, "")
    local targetSerial = target and (getPlayerSerial(target) or "") or ""
    if target then
        targetName = sanitize(getPlayerName(target) or targetName, 64)
    else
        local candidate = string.upper(targetName)
        if #candidate == 32 and candidate:match("^[0-9A-F]+$") then
            targetSerial = candidate
            targetName = candidate
        end
    end
    if targetName == "" then
        notify(player, "Target not found. Use an online player ID, name, or a 32-character serial.")
        return
    end
    local id = addItem("request", {
        requesterName = sanitize(getPlayerName(player) or "?", 64),
        requesterSerial = serial,
        targetName = targetName,
        targetSerial = targetSerial,
        reason = reason,
        evidence = evidence,
        status = "pending"
    })
    addLog("REQUEST", playerLabel(player), "created #" .. id .. " target=" .. targetName .. " serial=" .. targetSerial .. " reason=" .. reason)
    notify(player, "Ban request #" .. id .. " submitted for approval.")
    broadcastData()
end

addEventHandler("agc:submitBanRequest", root, function(targetName, reason, evidence)
    local player = client
    if not isPlayerElement(player) then
        return
    end
    if SAC and not SAC.rateLimit(player, "ac_submitBanRequest", 2, 5000) then
        return
    end
    if not hasPanelAccess(player) then
        notify(player, "You do not have permission to submit reports. Ask the owner to add your serial as a registered admin.")
        return
    end
    createBanRequest(player, targetName, reason, evidence)
end)

addCommandHandler("agcreport", function(player, commandName, targetName, ...)
    if not isPlayerElement(player) then
        return
    end
    if not isReporter(player) then
        notify(player, "You do not have permission to submit ban requests.")
        return
    end
    if SAC and not SAC.rateLimit(player, "ac_reportCommand", 2, 5000) then
        notify(player, "Please wait before submitting another request.")
        return
    end
    local reasonParts = { ... }
    createBanRequest(player, targetName, table.concat(reasonParts, " "), "")
end)

addEventHandler("agc:action", root, function(actionName, itemKind, itemId)
    local player = client
    if not isPlayerElement(player) then
        return
    end
    if SAC and not SAC.rateLimit(player, "ac_action", 6, 3000) then
        return
    end
    if not hasFullPanelAccess(player) then
        notify(player, "Anti-cheat actions require full admin access and password login.")
        return
    end
    handleAction(player, actionName, itemKind, itemId)
end)

addEventHandler("onPlayerACInfo", root, function(detectedACList, d3d9Size, d3d9MD5, d3d9SHA256)
    local player = source
    if not isPlayerElement(player) or not Config.level1Enabled then
        return
    end
    local seenCodes = {}
    if type(detectedACList) == "table" then
        for _, rawCode in ipairs(detectedACList) do
            local code = tonumber(rawCode)
            if code and not seenCodes[code] then
                seenCodes[code] = true
                handleDetection(
                    player,
                    "ac",
                    tostring(code),
                    "MTA anti-cheat detection code #" .. tostring(code),
                    "MTA anti-cheat",
                    "server-confirmed",
                    true
                )
            end
        end
    end
    local hash = type(d3d9SHA256) == "string" and string.lower(d3d9SHA256:gsub("%s+", "")) or ""
    if #hash == 64 and hash:match("^[0-9a-f]+$") then
        local blacklisted = false
        if type(Config.blacklistedD3d9Sha256) == "table" then
            for _, listed in ipairs(Config.blacklistedD3d9Sha256) do
                if type(listed) == "string" and string.lower(listed) == hash then
                    blacklisted = true
                    break
                end
            end
        end
        if blacklisted then
            handleDetection(
                player,
                "d3d9",
                hash,
                "Blacklisted d3d9.dll (" .. tostring(d3d9Size or "unknown") .. " bytes)",
                "MTA anti-cheat",
                "server-confirmed",
                true
            )
        elseif Config.reportCustomD3d9 then
            handleDetection(
                player,
                "d3d9",
                hash,
                "Custom d3d9.dll (" .. tostring(d3d9Size or "unknown") .. " bytes)",
                "MTA anti-cheat",
                "informational",
                false
            )
        end
    end
end)

addEventHandler("onPlayerQuit", root, function()
    local serial = getPlayerSerial(source)
    if serial then
        detectionWindows[serial] = nil
        detectionSeen[serial] = nil
        requestLast[serial] = nil
        actionLast[serial] = nil
    end
end)

addEventHandler("onResourceStart", resourceRoot, function()
    addLog("INFO", "server", "Anti Gaming Chair started. Level 1, behavior monitoring, and Anti Gaming Chair intelligence active.")
    if Config.level1Enabled then
        for _, player in ipairs(getElementsByType("player")) do
            pcall(resendPlayerACInfo, player)
        end
    end
end)

local function getRequestItems(limit)
    limit = tonumber(limit) or 50
    local requests = {}
    for index = #itemOrder, 1, -1 do
        local item = itemsById[itemOrder[index]]
        if item and item.kind == "request" then
            requests[#requests + 1] = {
                id = item.id,
                targetName = item.targetName or "",
                targetSerial = item.targetSerial or "",
                requesterName = item.requesterName or "",
                requesterSerial = item.requesterSerial or "",
                reason = item.reason or "",
                evidence = item.evidence or "",
                status = item.status or "pending",
                time = item.time or "",
                decidedBy = item.decidedBy or "",
                decidedAt = item.decidedAt or ""
            }
            if #requests >= limit then
                break
            end
        end
    end
    return requests
end

local function banRequestById(actor, itemId)
    if not isPlayerElement(actor) then
        return false, "Invalid operator."
    end
    local sentinelSession = SAC and type(SAC.hasAuthenticatedSession) == "function" and SAC.hasAuthenticatedSession(actor) == true
    if not isAdmin(actor) and not sentinelSession then
        return false, "Only the authenticated owner or an admin can ban a reported target."
    end
    itemId = tonumber(itemId)
    local item = itemId and itemsById[itemId] or nil
    if not item or item.kind ~= "request" then
        return false, "Submitted report not found."
    end
    if item.status ~= "pending" then
        return false, "This report is already " .. tostring(item.status or "processed") .. "."
    end
    local ok, message = banTarget(actor, item.targetName, item.targetSerial, "Report #" .. item.id .. ": " .. (item.reason or ""))
    if not ok then
        return false, tostring(message or "Ban failed.")
    end
    item.status = "banned"
    item.decidedBy = playerLabel(actor)
    item.decidedAt = nowText()
    addLog("BAN", playerLabel(actor), "banned " .. tostring(item.targetName or item.targetSerial or "?") .. " from report #" .. item.id)
    broadcastData()
    return true, "Ban applied for report #" .. item.id .. ". " .. tostring(message or "")
end

AGC = {
    handleDetection = handleDetection,
    isPlayerElement = isPlayerElement,
    isAdmin = isAdmin,
    canView = canView,
    isRegisteredAdmin = isRegisteredAdmin,
    hasPanelAccess = hasPanelAccess,
    notify = notify,
    notifyOwlAdmins = notifyOwlAdmins,
    sanitize = sanitize,
    playerLabel = playerLabel,
    getRequestItems = getRequestItems,
    banRequestById = banRequestById
}
