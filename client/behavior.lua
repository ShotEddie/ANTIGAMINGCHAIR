local watchedKeys = {
    insert = true,
    delete = true,
    ["end"] = true,
    home = true,
    f5 = true,
    f6 = true,
    f9 = true,
    f10 = true
}

local bulletWeapons = {
    [22] = true, [23] = true, [24] = true,
    [28] = true, [29] = true, [30] = true, [31] = true, [32] = true, [33] = true, [34] = true
}

local wallbangMinDistance = 35

local penetrableMaterials = {
    [28] = true, [29] = true, [31] = true, [32] = true, [33] = true,
    [52] = true, [55] = true, [66] = true,
    [74] = true, [75] = true, [76] = true, [77] = true, [78] = true, [79] = true,
    [96] = true, [97] = true, [98] = true, [99] = true, [100] = true
}

local function isPlayerElement(element)
    return isElement(element) and getElementType(element) == "player"
end

local function isInputBlocked()
    if guiGetInputEnabled and guiGetInputEnabled() then
        return true
    end
    if isChatBoxInputActive and isChatBoxInputActive() then
        return true
    end
    if isConsoleActive and isConsoleActive() then
        return true
    end
    return false
end

addEventHandler("onClientKey", root, function(button, pressOrRelease)
    if not pressOrRelease then
        return
    end
    local key = string.lower(tostring(button or ""))
    if not watchedKeys[key] or isInputBlocked() then
        return
    end
    triggerServerEvent("agc:reportBehavior", resourceRoot, "hotkey", key)
end)

addEventHandler("onClientPlayerWeaponFire", root, function(weaponID, ammo, ammoInClip, hitX, hitY, hitZ, hitElement, startX, startY, startZ)
    if source ~= localPlayer then
        return
    end
    weaponID = tonumber(weaponID)
    if not bulletWeapons[weaponID] then
        return
    end
    if not isPlayerElement(hitElement) or hitElement == localPlayer then
        return
    end
    if not tonumber(hitX) or not tonumber(startX) then
        return
    end
    local targetX, targetY, targetZ = getElementPosition(hitElement)
    if not targetX then
        return
    end
    local shotDistance = getDistanceBetweenPoints3D(startX, startY, startZ, hitX, hitY, hitZ) or 0
    if shotDistance < wallbangMinDistance then
        return
    end
    local targetDistance = getDistanceBetweenPoints3D(startX, startY, startZ, targetX, targetY, targetZ) or 0
    if targetDistance < wallbangMinDistance then
        return
    end
    local hit, blockX, blockY, blockZ, blockElement, normalX, normalY, normalZ, material = processLineOfSight(
        startX, startY, startZ,
        targetX, targetY, targetZ,
        true, false, false, true, false, true, false
    )
    if not hit or blockElement == hitElement then
        return
    end
    if penetrableMaterials[tonumber(material) or -1] then
        return
    end
    local blockDistance = getDistanceBetweenPoints3D(startX, startY, startZ, blockX, blockY, blockZ) or 0
    if blockDistance > 0 and blockDistance < targetDistance - 1.5 then
        triggerServerEvent(
            "agc:reportBehavior",
            resourceRoot,
            "wallbang",
            string.format("%.2f;%.2f;%.2f;%.2f", blockDistance, targetX, targetY, targetZ)
        )
    end
end)
