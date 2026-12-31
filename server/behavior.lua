local AC = AGC
if not AC then
    return
end

local handleDetection = AC.handleDetection
local isPlayerElement = AC.isPlayerElement
local sanitize = AC.sanitize
local finite = AC.finite

local bulletWeapons = {
    [22] = true, [23] = true, [24] = true,
    [28] = true, [29] = true, [30] = true, [31] = true, [32] = true, [33] = true, [34] = true
}

local aimStats = {}
local moneyTrackers = {}
local recentShots = {}
local recentHotkeys = {}
local adminCache = {}
local speedTimer = nil

local function numberConfig(key, default)
    local value = tonumber(Config[key])
    if not value then
        return default
    end
    return value
end

local function isIgnoredAdmin(player)
    if AGC_TRUSTED and AGC_TRUSTED.has(getPlayerSerial(player)) then
        return true
    end
    if Config.behaviorIgnoreAdmins == false then
        return false
    end
    local serial = getPlayerSerial(player) or ""
    if serial == "" then
        return false
    end
    local now = getTickCount()
    local cached = adminCache[serial]
    if cached and now - cached.time < 5000 then
        return cached.value
    end
    local ok, value = pcall(AC.isAdmin, player)
    value = ok and value == true
    adminCache[serial] = { time = now, value = value }
    return value
end

local function reportBehavior(player, value, detail, source, confidence, alertAdmins)
    if not Config.behaviorEnabled or not isPlayerElement(player) then
        return
    end
    if isIgnoredAdmin(player) then
        return
    end
    if (value == "vehicle_speed" or value == "onfoot_speed") and SAC.hasGrace(player) then
        return
    end
    confidence = confidence or "server-observed"
    local shouldAlert = alertAdmins
    if shouldAlert == nil then
        shouldAlert = Config.behaviorAlertAdmins ~= false
    end
    handleDetection(
        player,
        "behavior",
        value,
        detail,
        source or "Server behavior monitor",
        confidence,
        shouldAlert
    )
    if type(value) == "string"
        and value:sub(1, 8) ~= "hotkey_"
        and value:sub(1, 17) ~= "overlay_followup_"
        and (confidence == "server-observed" or confidence == "server-confirmed") then
        local serial = getPlayerSerial(player) or ""
        local recent = recentHotkeys[serial]
        local windowMs = numberConfig("behaviorHotkeyFollowUpWindowMs", 15000)
        if recent and getTickCount() - recent.time <= windowMs then
            recentHotkeys[serial] = nil
            handleDetection(
                player,
                "behavior",
                "overlay_followup_" .. value,
                string.format(
                    "Suspicious behavior '%s' within %.1fs after overlay key '%s': %s",
                    value,
                    windowMs / 1000,
                    recent.key,
                    detail
                ),
                "Overlay hotkey follow-up",
                "server-observed",
                shouldAlert
            )
        end
    end
end

local function getAimWindow(serial, now)
    local windowMs = numberConfig("behaviorAimWindowMs", 10000)
    local stats = aimStats[serial]
    if not stats or now - stats.start > windowMs then
        stats = {
            start = now,
            shots = 0,
            hits = 0,
            longHits = 0,
            headHits = 0,
            longHeadHits = 0,
            victims = {}
        }
        aimStats[serial] = stats
    end
    return stats
end

local function countRecentVictims(stats, now)
    local windowMs = numberConfig("behaviorAimMultiTargetWindowMs", 2000)
    local count = 0
    for _, hitTime in pairs(stats.victims) do
        if now - hitTime <= windowMs then
            count = count + 1
        end
    end
    return count
end

local function evaluateAim(player, stats, now)
    local minDistance = numberConfig("behaviorAimMinDistance", 35)
    local elapsed = math.max(0.1, (now - stats.start) / 1000)

    if stats.hits >= numberConfig("behaviorAimMinHeadHitCount", 6)
        and stats.headHits >= numberConfig("behaviorAimMinHeadHits", 4)
        and stats.longHeadHits >= numberConfig("behaviorAimMinLongHeadHits", 3)
        and (stats.headHits / stats.hits) >= numberConfig("behaviorAimHeadshotRatio", 0.7) then
        reportBehavior(
            player,
            "aim_headshot_precision",
            string.format(
                "%d/%d hits were headshots; %d long-range headshots (%dm+) in %.1fs",
                stats.headHits,
                stats.hits,
                stats.longHeadHits,
                minDistance,
                elapsed
            ),
            "Server hit analysis",
            "server-observed"
        )
    end

    if stats.shots >= numberConfig("behaviorAimMinShots", 10)
        and stats.hits >= numberConfig("behaviorAimMinHits", 8)
        and (stats.hits / stats.shots) >= numberConfig("behaviorAimAccuracy", 0.8)
        and stats.longHits >= numberConfig("behaviorAimMinLongHits", 5)
        and stats.headHits >= numberConfig("behaviorAimMinHeadHits", 4) then
        reportBehavior(
            player,
            "aim_accuracy",
            string.format(
                "%d/%d shots hit; %d long-range hits and %d headshots in %.1fs",
                stats.hits,
                stats.shots,
                stats.longHits,
                stats.headHits,
                elapsed
            ),
            "Server shot analysis",
            "server-observed"
        )
    end

    local recentVictims = countRecentVictims(stats, now)
    if recentVictims >= numberConfig("behaviorAimMinMultiTargets", 3) then
        reportBehavior(
            player,
            "aim_multitarget",
            string.format(
                "Hit %d different players within %.1fs at %dm+",
                recentVictims,
                numberConfig("behaviorAimMultiTargetWindowMs", 2000) / 1000,
                minDistance
            ),
            "Server target analysis",
            "server-observed"
        )
    end
end

local function recordHit(attacker, victim, weaponID, bodypart)
    if not Config.behaviorEnabled then
        return
    end
    if not isPlayerElement(attacker) or not isPlayerElement(victim) or attacker == victim then
        return
    end
    weaponID = tonumber(weaponID)
    if not bulletWeapons[weaponID] then
        return
    end
    if isIgnoredAdmin(attacker) then
        return
    end
    local serial = getPlayerSerial(attacker)
    local victimSerial = getPlayerSerial(victim)
    if not serial or serial == "" or not victimSerial or victimSerial == "" then
        return
    end
    local ax, ay, az = getElementPosition(attacker)
    local vx, vy, vz = getElementPosition(victim)
    if not ax or not vx then
        return
    end
    local now = getTickCount()
    local stats = getAimWindow(serial, now)
    local distance = getDistanceBetweenPoints3D(ax, ay, az, vx, vy, vz) or 0
    local isLongHit = distance >= numberConfig("behaviorAimMinDistance", 35)
    stats.hits = stats.hits + 1
    if isLongHit then
        stats.longHits = stats.longHits + 1
    end
    if tonumber(bodypart) == 9 then
        stats.headHits = stats.headHits + 1
        if isLongHit then
            stats.longHeadHits = stats.longHeadHits + 1
        end
    end
    stats.victims[victimSerial] = now
    evaluateAim(attacker, stats, now)
end

local function trackMoneyIncrease(serial, key, delta, now)
    local byKey = moneyTrackers[serial]
    if not byKey then
        byKey = {}
        moneyTrackers[serial] = byKey
    end
    local tracker = byKey[key]
    local windowMs = numberConfig("behaviorMoneyWindowMs", 10000)
    if not tracker or now - tracker.start > windowMs then
        tracker = { start = now, count = 0, total = 0 }
        byKey[key] = tracker
    end
    if delta >= numberConfig("behaviorMoneyIncreaseMin", 100000) then
        tracker.count = tracker.count + 1
        tracker.total = tracker.total + delta
    end
    if delta >= numberConfig("behaviorMoneyLargeIncrease", 10000000) then
        return "large", delta
    end
    if tracker.count >= numberConfig("behaviorMoneyIncreaseCount", 5) then
        return "rapid", tracker.total
    end
    return nil, 0
end

local function isFiniteNumber(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function checkSpeeds()
    if not Config.behaviorEnabled then
        return
    end
    local maxVehicleSpeed = numberConfig("behaviorVehicleSpeedKmh", 300)
    local maxFootSpeed = numberConfig("behaviorOnFootSpeedKmh", 80)
    local ignoredTypes = Config.behaviorVehicleIgnoreTypes
    for _, player in ipairs(getElementsByType("player")) do
        if not isIgnoredAdmin(player) then
            local vehicle = getPedOccupiedVehicle(player)
            if vehicle and isElement(vehicle) then
                local driver = getVehicleOccupant(vehicle)
                local vehicleType = getVehicleType(vehicle) or "unknown"
                local ignored = type(ignoredTypes) == "table" and ignoredTypes[vehicleType] == true
                if driver == player and not ignored then
                    local vx, vy = getElementVelocity(vehicle)
                    if vx and vy then
                        local speed = math.sqrt(vx * vx + vy * vy) * 180
                        if speed > maxVehicleSpeed then
                            reportBehavior(
                                player,
                                "vehicle_speed",
                                string.format(
                                    "Horizontal vehicle speed %.0f km/h in %s (limit %.0f km/h)",
                                    speed,
                                    vehicleType,
                                    maxVehicleSpeed
                                ),
                                "Server speed monitor",
                                "server-observed"
                            )
                        end
                    end
                end
            else
                local vx, vy = getElementVelocity(player)
                if vx and vy then
                    local speed = math.sqrt(vx * vx + vy * vy) * 180
                    if speed > maxFootSpeed then
                        reportBehavior(
                            player,
                            "onfoot_speed",
                            string.format(
                                "Horizontal on-foot speed %.0f km/h (limit %.0f km/h)",
                                speed,
                                maxFootSpeed
                            ),
                            "Server speed monitor",
                            "server-observed"
                        )
                    end
                end
            end
        end
    end
end

addEvent("agc:reportBehavior", true)
addEventHandler("agc:reportBehavior", root, function(reportKind, payload)
    local player = client
    if not isPlayerElement(player) or not Config.behaviorEnabled then
        return
    end
    if SAC and not SAC.rateLimit(player, "ac_reportBehavior", 8, 5000) then
        return
    end
    reportKind = sanitize(tostring(reportKind or ""), 24)
    if reportKind == "hotkey" then
        if Config.behaviorReportHotkeys == false then
            return
        end
        local keyName = string.lower(sanitize(tostring(payload or ""), 24))
        local allowed = false
        if type(Config.behaviorHotkeys) == "table" then
            for _, key in ipairs(Config.behaviorHotkeys) do
                if type(key) == "string" and string.lower(key) == keyName then
                    allowed = true
                    break
                end
            end
        end
        if not allowed or keyName == "" then
            return
        end
        local hotkeySerial = getPlayerSerial(player) or ""
        if hotkeySerial ~= "" then
            recentHotkeys[hotkeySerial] = { time = getTickCount(), key = keyName }
        end
        reportBehavior(
            player,
            "hotkey_" .. keyName,
            "Watched key pressed: " .. keyName,
            "Client key monitor (unverified)",
            "unverified",
            false
        )
    elseif reportKind == "wallbang" then
        if Config.behaviorWallbangEnabled == false then
            return
        end
        local obstructionText, txText, tyText, tzText = string.match(
            tostring(payload or ""),
            "^([%-%d%.]+);([%-%d%.]+);([%-%d%.]+);([%-%d%.]+)$"
        )
        local obstruction = tonumber(obstructionText) or 0
        local tx, ty, tz = tonumber(txText), tonumber(tyText), tonumber(tzText)
        if not finite(tx) or not finite(ty) or not finite(tz) then
            return
        end
        local victim, bestDistanceSq = nil, 9
        for _, other in ipairs(getElementsByType("player")) do
            if other ~= player and isPlayerElement(other) then
                local ox, oy, oz = getElementPosition(other)
                if ox then
                    local dx, dy, dz = ox - tx, oy - ty, oz - tz
                    local distanceSq = dx * dx + dy * dy + dz * dz
                    if distanceSq <= bestDistanceSq then
                        victim, bestDistanceSq = other, distanceSq
                    end
                end
            end
        end
        if not victim then
            return
        end
        local px, py, pz = getElementPosition(player)
        local vx, vy, vz = getElementPosition(victim)
        if not px or not vx then
            return
        end
        local targetDistance = getDistanceBetweenPoints3D(px, py, pz, vx, vy, vz) or 0
        local minDistance = math.max(5, numberConfig("behaviorWallbangMinDistance", 35))
        if targetDistance < minDistance then
            return
        end
        if type(isLineOfSightClear) ~= "function" then
            return
        end
        local ok, clear = pcall(
            isLineOfSightClear,
            px, py, pz + 0.6,
            vx, vy, vz + 0.6,
            true, false, false, true, false, true, false
        )
        if not ok or clear then
            return
        end
        local serial = getPlayerSerial(player) or ""
        local shot = recentShots[serial]
        local recentWeapon = "unknown"
        if shot and getTickCount() - shot.time <= 3000 then
            recentWeapon = tostring(shot.weapon)
        end
        reportBehavior(
            player,
            "wallbang",
            string.format(
                "Server-confirmed %.1fm wall before %s at %.0fm (recent weapon %s)",
                obstruction,
                sanitize(getPlayerName(victim) or "player", 32),
                targetDistance,
                recentWeapon
            ),
            "Server wall-occlusion check",
            "server-observed"
        )
    end
end)

addEventHandler("onPlayerWeaponFire", root, function(weaponID, _ammo, _ammoInClip, endX, endY, endZ, hitElement, startX, startY, startZ)
    local player = source
    if not Config.behaviorEnabled or not isPlayerElement(player) then
        return
    end
    weaponID = tonumber(weaponID)
    if not bulletWeapons[weaponID] then
        return
    end
    local serial = getPlayerSerial(player)
    if not serial or serial == "" then
        return
    end
    local hitName = "none"
    if isPlayerElement(hitElement) then
        hitName = sanitize(getPlayerName(hitElement) or "?", 32)
    end
    local distance = 0
    if startX and endX then
        distance = getDistanceBetweenPoints3D(startX, startY, startZ, endX, endY, endZ) or 0
    end
    recentShots[serial] = { time = getTickCount(), weapon = weaponID, hitName = hitName, distance = distance }
    if isIgnoredAdmin(player) then
        return
    end
    local stats = getAimWindow(serial, getTickCount())
    stats.shots = stats.shots + 1
end)

addEventHandler("onPlayerDamage", root, function(attacker, weapon, bodypart)
    if not Config.behaviorEnabled then
        return
    end
    recordHit(attacker, source, weapon, bodypart)
end)

addEventHandler("onElementDataChange", root, function(theKey, oldValue, newValue)
    if not Config.behaviorEnabled or not isPlayerElement(source) then
        return
    end
    local player = source
    local byClient = isPlayerElement(client)
    if byClient then
        player = client
    end
    if type(theKey) ~= "string" or type(Config.behaviorMoneyKeys) ~= "table" or not Config.behaviorMoneyKeys[theKey] then
        return
    end
    if isIgnoredAdmin(player) then
        return
    end
    if byClient then
        reportBehavior(
            player,
            "money_client_change",
            string.format("%s changed by client to %s", theKey, tostring(newValue)),
            "Server element-data monitor",
            "server-observed"
        )
        return
    end
    if newValue == nil then
        return
    end
    if not isFiniteNumber(newValue) or newValue < 0 then
        reportBehavior(
            player,
            "money_invalid_value",
            string.format("%s set to invalid value %s", theKey, tostring(newValue)),
            "Server element-data monitor",
            "server-observed"
        )
        return
    end
    if isFiniteNumber(oldValue) and newValue > oldValue then
        local delta = newValue - oldValue
        local serial = getPlayerSerial(player) or ""
        if serial == "" then
            return
        end
        local reason, total = trackMoneyIncrease(serial, theKey, delta, getTickCount())
        if reason == "large" then
            reportBehavior(
                player,
                "money_large_increase",
                string.format("%s increased by %.0f to %.0f", theKey, delta, newValue),
                "Server economy monitor",
                "server-observed"
            )
        elseif reason == "rapid" then
            reportBehavior(
                player,
                "money_rapid_increase",
                string.format(
                    "%s increased %d times in %.1fs, total +%.0f",
                    theKey,
                    numberConfig("behaviorMoneyIncreaseCount", 5),
                    numberConfig("behaviorMoneyWindowMs", 10000) / 1000,
                    total
                ),
                "Server economy monitor",
                "server-observed"
            )
        end
    end
end)

addEventHandler("onPlayerQuit", root, function()
    local serial = getPlayerSerial(source)
    if serial then
        aimStats[serial] = nil
        moneyTrackers[serial] = nil
        recentShots[serial] = nil
        recentHotkeys[serial] = nil
        adminCache[serial] = nil
    end
end)

addEventHandler("onResourceStart", resourceRoot, function()
    if not Config.behaviorEnabled then
        return
    end
    if speedTimer and isTimer(speedTimer) then
        killTimer(speedTimer)
    end
    local interval = math.max(100, numberConfig("behaviorVehicleSpeedPollMs", 500))
    speedTimer = setTimer(checkSpeeds, interval, 0)
end)

addEventHandler("onResourceStop", resourceRoot, function()
    if speedTimer and isTimer(speedTimer) then
        killTimer(speedTimer)
        speedTimer = nil
    end
end)
