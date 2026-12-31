-- Kick / ban / unban used by the owner console

local BANS_FILE = "panel_bans.json"
local bans = {}

AGC_BANS = {}

local function now()
    return getRealTime().timestamp
end

local function plainName(name)
    return string.lower((tostring(name or ""):gsub("#%x%x%x%x%x%x", "")))
end

local function save()
    local file = fileCreate(BANS_FILE)
    if not file then
        return false
    end
    fileWrite(file, toJSON(bans))
    fileClose(file)
    return true
end

if fileExists(BANS_FILE) then
    local file = fileOpen(BANS_FILE, true)
    if file then
        local data = fromJSON(fileRead(file, fileGetSize(file)) or "")
        fileClose(file)
        bans = type(data) == "table" and data or {}
    end
end

local function expired(entry)
    return (entry.expires or 0) > 0 and entry.expires <= now()
end

local function prune()
    local changed = false
    for i = #bans, 1, -1 do
        if expired(bans[i]) then
            table.remove(bans, i)
            changed = true
        end
    end
    if changed then
        save()
    end
end

local function playerBySerial(serial)
    for _, player in ipairs(getElementsByType("player")) do
        if getPlayerSerial(player) == serial then
            return player
        end
    end
end

local function accountOf(player)
    local owl = getElementData(player, "account:username")
    if owl then
        return tostring(owl)
    end
    local account = getPlayerAccount(player)
    if account and not isGuestAccount(account) then
        return getAccountName(account)
    end
    return ""
end

local function isProtected(actor, player, serial)
    if player == actor or serial == getPlayerSerial(actor) then
        return "You cannot do this to yourself."
    end
    if AGC_TRUSTED.has(serial) or (player and AGC.isAdmin(player)) then
        return "This is an admin. Remove the admin role first."
    end
end

function AGC_BANS.online()
    local list = {}
    for _, player in ipairs(getElementsByType("player")) do
        local serial = getPlayerSerial(player)
        list[#list + 1] = {
            name = getPlayerName(player),
            serial = serial,
            ip = getPlayerIP(player) or "",
            account = accountOf(player),
            admin = AGC_TRUSTED.has(serial) or AGC.isAdmin(player)
        }
    end
    return list
end

local function nativeKey(ban)
    return "n:" .. tostring(getBanSerial(ban) or "") .. "|" .. tostring(getBanIP(ban) or "") .. "|" .. tostring(getBanTime(ban) or 0)
end

local function belongsTo(ban, entry)
    return (entry.serialBan and getBanSerial(ban) == entry.serial)
        or (entry.ipBan and getBanIP(ban) == entry.ip)
end

-- Panel bans first, then any other server ban so it can be removed too
function AGC_BANS.list()
    prune()
    local list = {}
    for i = #bans, 1, -1 do
        list[#list + 1] = bans[i]
    end
    for _, ban in ipairs(getBans() or {}) do
        local known = false
        for _, entry in ipairs(bans) do
            if belongsTo(ban, entry) then
                known = true
                break
            end
        end
        if not known then
            local serial, ip = getBanSerial(ban) or "", getBanIP(ban) or ""
            list[#list + 1] = {
                id = nativeKey(ban),
                name = getBanNick(ban) or "Unknown",
                serial = serial or "",
                ip = ip or "",
                account = "",
                reason = getBanReason(ban) or "",
                by = getBanAdmin(ban) or "Server",
                time = getBanTime(ban) or 0,
                expires = getUnbanTime(ban) or 0,
                serialBan = serial ~= "",
                ipBan = ip ~= ""
            }
        end
    end
    return list
end

function AGC_BANS.kick(actor, data)
    local player = playerBySerial(tostring(data.serial or ""))
    if not player then
        return false, "Player is not online."
    end
    local blocked = isProtected(actor, player, data.serial)
    if blocked then
        return false, blocked
    end
    local name = getPlayerName(player)
    local reason = SAC.clean(data.reason ~= "" and data.reason or "Kicked by admin", 100)
    if not kickPlayer(player, actor, reason) then
        return false, "Kick failed. Run: aclrequest allow " .. getResourceName(resource) .. " all"
    end
    return true, "Kicked " .. name
end

function AGC_BANS.ban(actor, data)
    local serial = tostring(data.serial or "")
    local player = playerBySerial(serial)
    local record = SAC.records[serial]
    if not player and not record then
        return false, "Unknown player."
    end
    local blocked = isProtected(actor, player, serial)
    if blocked then
        return false, blocked
    end
    local seconds = math.max(0, math.floor(tonumber(data.seconds) or 0))
    local name = player and getPlayerName(player) or record.name
    local ip = player and getPlayerIP(player) or ""
    local account = player and accountOf(player) or ""
    local entry = {
        id = "a:" .. now() .. ":" .. getTickCount(),
        name = name, serial = serial, ip = ip, account = account,
        reason = SAC.clean(data.reason ~= "" and data.reason or "Banned by admin", 100),
        by = getPlayerName(actor),
        time = now(),
        expires = seconds > 0 and now() + seconds or 0,
        serialBan = data.serialBan == true,
        ipBan = data.ipBan == true and ip ~= "",
        nameBan = data.nameBan == true,
        accountBan = data.accountBan == true and account ~= ""
    }
    if not (entry.serialBan or entry.ipBan or entry.nameBan or entry.accountBan) then
        return false, "Nothing to ban (IP and account are only known while online)."
    end
    if entry.serialBan or entry.ipBan then
        local ban = addBan(entry.ipBan and ip or nil, nil, entry.serialBan and serial or nil, actor, entry.reason, seconds)
        if not ban then
            return false, "Ban failed: already banned, or missing ACL rights."
        end
        setBanNick(ban, name)
    end
    bans[#bans + 1] = entry
    local saved = save()
    local still = playerBySerial(serial)
    if still then
        kickPlayer(still, actor, "Banned: " .. entry.reason)
    end
    return true, "Banned " .. name .. (saved and "" or " (saving the list failed)")
end

function AGC_BANS.unban(actor, data)
    local id = tostring(data.id or "")
    local entry, index
    for i, item in ipairs(bans) do
        if item.id == id then
            entry, index = item, i
        end
    end
    local removed, failed = 0, false
    for _, ban in ipairs(getBans() or {}) do
        if (entry and belongsTo(ban, entry)) or (not entry and nativeKey(ban) == id) then
            if removeBan(ban, actor) then
                removed = removed + 1
            else
                failed = true
            end
        end
    end
    if failed then
        return false, "Unban failed. Check ACL rights."
    end
    if index then
        table.remove(bans, index)
        save()
    elseif removed == 0 then
        return false, "Ban not found."
    end
    return true, "Unbanned " .. (entry and entry.name or "player")
end

local function matching(field, flag, value)
    prune()
    value = plainName(value)
    for _, entry in ipairs(bans) do
        if entry[flag] and value ~= "" and plainName(entry[field]) == value then
            return entry
        end
    end
end

addEventHandler("onPlayerConnect", root, function(nick)
    local entry = matching("name", "nameBan", nick)
    if entry then
        cancelEvent(true, "Banned: " .. entry.reason)
    end
end)

local function enforce(player)
    if not isElement(player) then
        return
    end
    local entry = matching("name", "nameBan", getPlayerName(player)) or matching("account", "accountBan", accountOf(player))
    if entry then
        kickPlayer(player, "AGC", "Banned: " .. entry.reason)
    end
end

-- names and Owl accounts change after joining, so check again shortly after
addEventHandler("onPlayerChangeNick", root, function()
    setTimer(enforce, 100, 1, source)
end)
addEventHandler("onPlayerLogin", root, function()
    setTimer(enforce, 100, 1, source)
end)
addEventHandler("onElementDataChange", root, function(key)
    if key == "account:username" and getElementType(source) == "player" then
        setTimer(enforce, 100, 1, source)
    end
end)
