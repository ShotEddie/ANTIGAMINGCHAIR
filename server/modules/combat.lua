local weaponInfo = {
    [22] = { interval = 400, range = 130, bullet = true, explosive = false, shotgun = false, auto = false },
    [23] = { interval = 400, range = 130, bullet = true, explosive = false, shotgun = false, auto = false },
    [24] = { interval = 420, range = 140, bullet = true, explosive = false, shotgun = false, auto = false },
    [25] = { interval = 1000, range = 80, bullet = true, explosive = false, shotgun = true, auto = false },
    [26] = { interval = 420, range = 70, bullet = true, explosive = false, shotgun = true, auto = false },
    [27] = { interval = 650, range = 90, bullet = true, explosive = false, shotgun = true, auto = false },
    [28] = { interval = 70, range = 100, bullet = true, explosive = false, shotgun = false, auto = true },
    [29] = { interval = 100, range = 140, bullet = true, explosive = false, shotgun = false, auto = true },
    [30] = { interval = 150, range = 180, bullet = true, explosive = false, shotgun = false, auto = true },
    [31] = { interval = 100, range = 190, bullet = true, explosive = false, shotgun = false, auto = true },
    [32] = { interval = 100, range = 140, bullet = true, explosive = false, shotgun = false, auto = true },
    [33] = { interval = 1500, range = 280, bullet = true, explosive = false, shotgun = false, auto = false },
    [34] = { interval = 1200, range = 420, bullet = true, explosive = false, shotgun = false, auto = false },
    [35] = { interval = 1200, range = 420, bullet = false, explosive = true, shotgun = false, auto = false },
    [36] = { interval = 1200, range = 420, bullet = false, explosive = true, shotgun = false, auto = false },
    [37] = { interval = 30, range = 50, bullet = false, explosive = false, shotgun = false, auto = true },
    [38] = { interval = 20, range = 220, bullet = true, explosive = false, shotgun = false, auto = true }
}

local fireState = {}
local hitState = {}
local killState = {}

local finite = SAC.finite

local ignored = SAC.isExempt

local function report(player, cheat, points, detail, options)
    if not SAC.isEnabled() or ignored(player) then
        return
    end
    SAC.addSuspicion(player, cheat, points, detail, options)
end

local function pushWindow(list, now, windowMs)
    local kept = {}
    for _, item in ipairs(list or {}) do
        if now - item.time <= windowMs then
            kept[#kept + 1] = item
        end
    end
    return kept
end

local function cleanFireState(serial, weaponID)
    local state = fireState[serial]
    if not state or state.weapon ~= weaponID then
        state = {
            weapon = weaponID,
            lastShot = 0,
            fastCount = 0,
            fastStart = 0,
            shots = 0,
            missEstimate = 0
        }
        fireState[serial] = state
    end
    return state
end

addEventHandler("onPlayerWeaponFire", root, function(weaponID, _ammo, _ammoInClip, endX, endY, endZ, hitElement, startX, startY, startZ)
    if not SAC.isEnabled() then
        return
    end
    local player = source
    if not SAC.isPlayer(player) or ignored(player) then
        return
    end
    weaponID = tonumber(weaponID)
    local info = weaponID and weaponInfo[weaponID] or nil
    if not info then
        return
    end
    local serial = SAC.serialOf(player)
    if not serial then
        return
    end
    local now = getTickCount()

    local state = cleanFireState(serial, weaponID)
    state.shots = state.shots + 1
    local minInterval = math.max(35, math.floor((info.interval or 400) * (tonumber(Config.anticheatCombatRapidFireRatio) or 0.58)))
    local canRapid = not info.shotgun and not info.explosive and weaponID ~= 37 and weaponID ~= 38
    if canRapid and state.lastShot > 0 then
        local delta = now - state.lastShot
        if delta >= 0 and delta < minInterval then
            if state.fastCount == 0 then
                state.fastStart = now
            end
            state.fastCount = state.fastCount + 1
        elseif delta >= minInterval then
            state.fastCount = 0
            state.fastStart = 0
        end
        local minShots = math.max(2, tonumber(Config.anticheatCombatRapidFireShots) or 5)
        local windowMs = math.max(300, tonumber(Config.anticheatCombatRapidFireWindowMs) or 1400)
        if state.fastCount >= minShots and now - state.fastStart <= windowMs then
            report(player, "rapid_fire", 14, string.format(
                "weapon %d fired %d fast shots in %dms (expected >= %dms between shots)",
                weaponID, state.fastCount, now - state.fastStart, minInterval
            ), {
                source = "Server weapon-fire timing",
                confidence = "server-observed",
                cooldownMs = 5000,
                evidence = string.format("weapon=%d fastShots=%d windowMs=%d", weaponID, state.fastCount, now - state.fastStart)
            })
            state.fastCount = 0
            state.fastStart = 0
        end
    end
    state.lastShot = now

    if type(hasPedGotWeapon) == "function" then
        local ok, owned = pcall(hasPedGotWeapon, player, weaponID, false)
        if ok and owned == false and info.bullet then
            report(player, "weapon_not_owned", 12, string.format(
                "fired weapon %d without owning it in server inventory", weaponID
            ), {
                source = "Server weapon inventory",
                confidence = "server-heuristic",
                cooldownMs = 8000
            })
        end
    end

    endX, endY, endZ = tonumber(endX), tonumber(endY), tonumber(endZ)
    startX, startY, startZ = tonumber(startX), tonumber(startY), tonumber(startZ)
    if finite(startX) and finite(startY) and finite(startZ) and finite(endX) and finite(endY) and finite(endZ) then
        local dx, dy, dz = endX - startX, endY - startY, endZ - startZ
        local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
        local maxRange = math.min(tonumber(Config.anticheatCombatMaxWeaponRange) or 420, (info.range or 420) + 80)
        if distance > maxRange then
            report(player, "weapon_range", 16, string.format(
                "weapon %d shot traveled %.1fm (limit %.1fm)", weaponID, distance, maxRange
            ), {
                source = "Server weapon-fire vector",
                confidence = "server-observed",
                cooldownMs = 7000
            })
        end
        local px, py, pz = getElementPosition(player)
        if finite(px) and finite(py) and finite(pz) then
            local sx, sy, sz = px - startX, py - startY, pz - startZ
            local originDistance = math.sqrt(sx * sx + sy * sy + sz * sz)
            if originDistance > 18 then
                report(player, "fake_shot_origin", 12, string.format(
                    "weapon %d shot origin is %.1fm from server position", weaponID, originDistance
                ), {
                    source = "Server weapon-fire origin",
                    confidence = "server-heuristic",
                    cooldownMs = 8000
                })
            end
        end
        if info.bullet and not info.shotgun and SAC.isPlayer(hitElement) then
            local hx, hy, hz = getElementPosition(hitElement)
            if finite(hx) and finite(hy) and finite(hz) then
                local ex, ey, ez = endX - hx, endY - hy, endZ - (hz + 0.8)
                local mismatch = math.sqrt(ex * ex + ey * ey + ez * ez)
                local tolerance = tonumber(Config.anticheatCombatHitMismatchDistance) or 8
                if mismatch > tolerance then
                    report(player, "shot_hit_mismatch", 16, string.format(
                        "weapon %d endpoint is %.1fm from claimed hit target %s",
                        weaponID,
                        mismatch,
                        SAC.clean(getPlayerName(hitElement) or "?", 32)
                    ), {
                        source = "Server shot vector vs hitElement",
                        confidence = "server-heuristic",
                        cooldownMs = 7000,
                        evidence = string.format("weapon=%d mismatch=%.2f", weaponID, mismatch)
                    })
                end
            end
        end
    end
end)

addEventHandler("onPlayerDamage", root, function(attacker, weapon, bodypart, loss)
    if not SAC.isEnabled() then
        return
    end
    local victim = source
    if not SAC.isPlayer(victim) or not SAC.isPlayer(attacker) or attacker == victim then
        return
    end
    if ignored(attacker) then
        return
    end
    weapon = tonumber(weapon) or 0
    bodypart = tonumber(bodypart) or 0
    loss = tonumber(loss) or 0
    local info = weaponInfo[weapon]
    local serial = SAC.serialOf(attacker)
    if not serial then
        return
    end
    local now = getTickCount()
    local maxLoss = tonumber(Config.anticheatHealthMaxHealth) or 200
    if not finite(loss) or loss < 0 or loss > maxLoss + 0.5 then
        report(attacker, "damage_invalid", 25, string.format(
            "weapon %d reported invalid health loss %.2f on %s",
            weapon,
            loss,
            SAC.clean(getPlayerName(victim) or "?", 32)
        ), {
            source = "Server damage event",
            confidence = "server-observed",
            cooldownMs = 4000
        })
        return
    end
    if not info or info.explosive then
        return
    end
    if bodypart ~= 9 and info.bullet and not info.shotgun and loss > 65 then
        report(attacker, "excessive_damage", 10, string.format(
            "weapon %d hit bodypart %d for %.1f%% health", weapon, bodypart, loss
        ), {
            source = "Server damage event",
            confidence = "server-heuristic",
            cooldownMs = 8000
        })
    end
    local list = hitState[serial] or {}
    list[#list + 1] = {
        time = now,
        victim = SAC.serialOf(victim) or "?",
        bodypart = bodypart,
        loss = loss,
        weapon = weapon
    }
    list = pushWindow(list, now, 8000)
    hitState[serial] = list
    local headHits, totalHits, victims = 0, 0, {}
    for _, hit in ipairs(list) do
        totalHits = totalHits + 1
        victims[hit.victim] = true
        if hit.bodypart == 9 then
            headHits = headHits + 1
        end
    end
    local uniqueVictims = 0
    for _ in pairs(victims) do
        uniqueVictims = uniqueVictims + 1
    end
    if headHits >= 6 and totalHits >= 6 and uniqueVictims >= 3 and (headHits / totalHits) >= 0.8 then
        report(attacker, "aimbot_headshot_pattern", 18, string.format(
            "%d/%d hits were headshots across %d victims in %.1fs",
            headHits, totalHits, uniqueVictims, 8
        ), {
            source = "Server damage aggregation",
            confidence = "server-heuristic",
            cooldownMs = 15000,
            evidence = string.format("headHits=%d totalHits=%d victims=%d", headHits, totalHits, uniqueVictims)
        })
    end
end)

addEventHandler("onPlayerWasted", root, function(totalAmmo, killer, killerWeapon, bodypart)
    if not SAC.isEnabled() then
        return
    end
    local victim = source
    if not SAC.isPlayer(victim) or not SAC.isPlayer(killer) or killer == victim then
        return
    end
    if ignored(killer) then
        return
    end
    local serial = SAC.serialOf(killer)
    if not serial then
        return
    end
    killerWeapon = tonumber(killerWeapon) or 0
    bodypart = tonumber(bodypart) or 0
    local now = getTickCount()
    local state = killState[serial] or {}
    state[#state + 1] = { time = now, weapon = killerWeapon, bodypart = bodypart, victim = SAC.serialOf(victim) or "?" }
    state = pushWindow(state, now, math.max(2000, tonumber(Config.anticheatCombatKillWindowMs) or 4000))
    killState[serial] = state
    local count = #state
    local headKills = 0
    for _, kill in ipairs(state) do
        if kill.bodypart == 9 then
            headKills = headKills + 1
        end
    end
    local minKills = math.max(3, tonumber(Config.anticheatCombatRapidKills) or 6)
    if count >= minKills then
        report(killer, "rapid_kills", 20, string.format(
            "%d kills in %.1fs (last weapon %d)", count, (now - state[1].time) / 1000, killerWeapon
        ), {
            source = "Server kill timing",
            confidence = "server-heuristic",
            cooldownMs = 12000
        })
        killState[serial] = {}
        return
    end
    if headKills >= 4 then
        report(killer, "headshot_kill_chain", 14, string.format(
            "%d headshot kills in %.1fs", headKills, (now - state[1].time) / 1000
        ), {
            source = "Server kill event",
            confidence = "server-heuristic",
            cooldownMs = 12000
        })
        killState[serial] = {}
    end
end)

addEventHandler("onPlayerQuit", root, function()
    local serial = SAC.serialOf(source)
    if serial then
        fireState[serial] = nil
        hitState[serial] = nil
        killState[serial] = nil
    end
end)
