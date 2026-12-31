-- Trusted admins and legitimate server teleports (no suspicion points for these)

local TRUSTED_FILE = "trusted_admins.txt"
local trusted = {}
local graceUntil = {}

local function normalize(serial)
    serial = string.upper((tostring(serial or ""):gsub("%s", "")))
    if #serial ~= 32 or not serial:match("^[0-9A-F]+$") then
        return nil
    end
    return serial
end

AGC_TRUSTED = {}

function AGC_TRUSTED.has(serial)
    serial = normalize(serial)
    return serial ~= nil and trusted[serial] == true
end

function AGC_TRUSTED.list()
    local list = {}
    for serial in pairs(trusted) do
        list[#list + 1] = serial
    end
    table.sort(list)
    return list
end

local function save()
    local file = fileCreate(TRUSTED_FILE)
    if not file then
        return false
    end
    fileWrite(file, table.concat(AGC_TRUSTED.list(), "\n"))
    fileClose(file)
    return true
end

function AGC_TRUSTED.add(serial)
    serial = normalize(serial)
    if not serial then
        return false, "Invalid serial (32 characters)."
    end
    trusted[serial] = true
    -- clear the points this admin already collected
    local record = SAC.records[serial]
    if record then
        record.score, record.tier, record.tierName = 0, 0, "Clean"
        record.events, record.evidence = {}, {}
        record.lastCheat, record.lastDetail = nil, ""
    end
    if not save() then
        return false, "Added, but saving failed."
    end
    return true, serial
end

function AGC_TRUSTED.remove(serial)
    serial = normalize(serial)
    if not serial or not trusted[serial] then
        return false, "This serial is not a trusted admin."
    end
    trusted[serial] = nil
    if not save() then
        return false, "Removed, but saving failed."
    end
    return true, serial
end

if fileExists(TRUSTED_FILE) then
    local file = fileOpen(TRUSTED_FILE, true)
    if file then
        for line in (fileRead(file, fileGetSize(file)) or ""):gmatch("[^\r\n]+") do
            local serial = normalize(line)
            if serial then
                trusted[serial] = true
            end
        end
        fileClose(file)
    end
end

----------------------------------------------------------------------
-- Grace period: movement detections are ignored for a few seconds
----------------------------------------------------------------------
function SAC.grace(player, ms)
    if not isElement(player) or getElementType(player) ~= "player" then
        return false
    end
    local untilTick = getTickCount() + (tonumber(ms) or tonumber(Config.teleportGraceMs) or 6000)
    graceUntil[player] = math.max(graceUntil[player] or 0, untilTick)
    return true
end

function SAC.hasGrace(player)
    if (graceUntil[player] or 0) > getTickCount() then
        return true
    end
    -- Owl Gaming: not inside a character yet (login / character selection)
    if Config.useOwlAdminLevels and getElementData(player, "loggedin") == 0 then
        return true
    end
    return false
end

-- For scripts that teleport on the client side:  exports.AGC:allowTeleport(player, 6000)
function allowTeleport(player, ms)
    return SAC.grace(player, ms)
end

local function graceElement(element)
    if not isElement(element) then
        return
    end
    local kind = getElementType(element)
    if kind == "player" then
        SAC.grace(element)
    elseif kind == "vehicle" then
        for _, occupant in pairs(getVehicleOccupants(element) or {}) do
            SAC.grace(occupant)
        end
    end
end

-- Sees teleports made by every server resource (goto, gethere, getveh, interiors, spawns...)
local function onTeleportCall(sourceResource, functionName, allowed, fileName, line, element, second)
    if allowed == false then
        return
    end
    graceElement(element)
    if functionName == "attachElements" or functionName == "warpPedIntoVehicle" then
        graceElement(second)
    end
end

addEventHandler("onResourceStart", resourceRoot, function()
    local ok = addDebugHook("preFunction", onTeleportCall, {
        "setElementPosition", "spawnPlayer", "warpPedIntoVehicle", "removePedFromVehicle",
        "setElementInterior", "setElementDimension", "attachElements", "detachElements"
    })
    if not ok then
        outputServerLog("[AGC] WARNING: teleport hook is OFF. Run in server console: aclrequest allow "
            .. getResourceName(resource) .. " all   then restart the resource.")
    end
end)

addEventHandler("onPlayerJoin", root, function()
    SAC.grace(source, Config.joinGraceMs)
end)
addEventHandler("onPlayerSpawn", root, function()
    SAC.grace(source, Config.joinGraceMs)
end)
addEventHandler("onPlayerLogin", root, function()
    SAC.grace(source, Config.joinGraceMs)
end)

-- Backup: an admin running a teleport command gives everyone a very short grace
addEventHandler("onPlayerCommand", root, function(command)
    if not (Config.teleportCommands or {})[string.lower(command)] then
        return
    end
    if AGC_TRUSTED.has(getPlayerSerial(source)) or (AGC and AGC.isAdmin(source)) then
        for _, player in ipairs(getElementsByType("player")) do
            SAC.grace(player, 3000)
        end
    end
end)

addEventHandler("onPlayerQuit", root, function()
    graceUntil[source] = nil
end)
