local ammoState = {}

local ignored = SAC.isExempt

local function report(player, cheat, points, detail, options)
    if not SAC.isEnabled() or ignored(player) then
        return
    end
    SAC.addSuspicion(player, cheat, points, detail, options)
end

local function ammoForWeapon(player, weaponID)
    for slot = 2, 8 do
        local ok, equipped = pcall(getPedWeapon, player, slot)
        if ok and tonumber(equipped) == weaponID then
            local ammoOk, ammo = pcall(getPedTotalAmmo, player, slot)
            if ammoOk and type(ammo) == "number" then
                return ammo
            end
        end
    end
    return nil
end

addEventHandler("onPlayerWeaponFire", root, function(weaponID)
    if not SAC.isEnabled() then
        return
    end
    local player = source
    if not SAC.isPlayer(player) or ignored(player) then
        return
    end
    weaponID = tonumber(weaponID)
    if not weaponID or weaponID < 22 or weaponID > 43 then
        return
    end
    if weaponID >= 39 and weaponID <= 42 then
        return
    end
    local serial = SAC.serialOf(player)
    if not serial then
        return
    end
    if type(getPedTotalAmmo) ~= "function" or type(getPedWeapon) ~= "function" then
        return
    end
    local ammo = ammoForWeapon(player, weaponID)
    if type(ammo) ~= "number" then
        return
    end
    local state = ammoState[serial]
    if not state or state.weapon ~= weaponID then
        state = { weapon = weaponID, lastAmmo = ammo, shots = 0, stalls = 0 }
        ammoState[serial] = state
        return
    end
    state.shots = state.shots + 1
    if ammo > 0 and ammo == state.lastAmmo then
        state.stalls = state.stalls + 1
        local limit = math.max(3, tonumber(Config.anticheatWeaponAmmoStallShots) or 10)
        if state.stalls >= limit then
            report(player, "ammo_stall", 14, string.format(
                "weapon %d fired %d shots without ammo decreasing (ammo=%d)", weaponID, state.stalls, ammo
            ), {
                source = "Server ammo inventory",
                confidence = "server-heuristic",
                cooldownMs = 12000,
                evidence = string.format("weapon=%d stalls=%d ammo=%d", weaponID, state.stalls, ammo)
            })
            state.stalls = 0
        end
    else
        state.stalls = 0
    end
    state.lastAmmo = ammo
end)

addEventHandler("onPlayerQuit", root, function()
    local serial = SAC.serialOf(source)
    if serial then
        ammoState[serial] = nil
    end
end)
