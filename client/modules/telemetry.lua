local lastReport = 0

addEventHandler("onClientPlayerWeaponFire", root, function(weapon, ammo, ammoInClip, hitX, hitY, hitZ, hitElement, startX, startY, startZ)
    if source ~= localPlayer or not localPlayer or not isElement(localPlayer) then
        return
    end
    weapon = tonumber(weapon)
    if not weapon or weapon < 22 or weapon > 38 or weapon == 37 or weapon == 38 then
        return
    end
    if not hitElement or not isElement(hitElement) or getElementType(hitElement) ~= "player" or hitElement == localPlayer then
        return
    end
    local now = getTickCount()
    if now - lastReport < 10000 then
        return
    end
    local px, py, pz = startX, startY, startZ
    if not px then
        px, py, pz = getElementPosition(localPlayer)
        if px then
            pz = pz + 0.6
        end
    end
    local tx, ty, tz = getElementPosition(hitElement)
    if not px or not tx then
        return
    end
    local distance = getDistanceBetweenPoints3D(px, py, pz, tx, ty, tz) or 0
    if distance < 35 then
        return
    end
    local blocked, _, _, _, blockingElement = processLineOfSight(px, py, pz, tx, ty, tz + 0.6, true, false, false, true, false, true, false, false, false, false)
    if blocked and blockingElement ~= hitElement then
        lastReport = now
        triggerServerEvent("agc:reportTelemetry", resourceRoot, "wall_aim", "Aim/fire event at a player had no clear line of sight")
    end
end)
