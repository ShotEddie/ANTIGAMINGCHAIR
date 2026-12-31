local healthState = {}
local immunityState = {}

local finite = SAC.finite

local ignored = SAC.isExempt

local function report(player, cheat, points, detail, options)
    if not SAC.isEnabled() or ignored(player) then
        return
    end
    SAC.addSuspicion(player, cheat, points, detail, options)
end

local function sampleHealth()
    if not SAC.isEnabled() then
        return
    end
    local maxHealthLimit = tonumber(Config.anticheatHealthMaxHealth) or 200
    local maxArmorLimit = tonumber(Config.anticheatHealthMaxArmor) or 100
    for _, player in ipairs(getElementsByType("player")) do
        if SAC.isPlayer(player) and not ignored(player) then
            local serial = SAC.serialOf(player)
            if serial then
                local state = healthState[serial] or { healthHigh = 0, armorHigh = 0 }
                healthState[serial] = state
                local health = tonumber(getElementHealth(player)) or 0
                local armor = tonumber(getPedArmor(player)) or 0
                if finite(health) and health > maxHealthLimit + 0.5 then
                    state.healthHigh = state.healthHigh + 1
                    if state.healthHigh >= 2 then
                        report(player, "max_health_override", 22, string.format(
                            "health %.1f exceeds normal limit %d", health, maxHealthLimit
                        ), {
                            source = "Server health sampling",
                            confidence = "server-observed",
                            cooldownMs = 10000,
                            evidence = string.format("health=%.1f limit=%d", health, maxHealthLimit)
                        })
                        state.healthHigh = 0
                    end
                else
                    state.healthHigh = 0
                end
                if finite(armor) and armor > maxArmorLimit + 0.5 then
                    state.armorHigh = state.armorHigh + 1
                    if state.armorHigh >= 2 then
                        report(player, "max_armor_override", 18, string.format(
                            "armor %.1f exceeds normal limit %d", armor, maxArmorLimit
                        ), {
                            source = "Server health sampling",
                            confidence = "server-observed",
                            cooldownMs = 10000,
                            evidence = string.format("armor=%.1f", armor)
                        })
                        state.armorHigh = 0
                    end
                else
                    state.armorHigh = 0
                end
            end
        end
    end
end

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
    loss = tonumber(loss) or 0
    if not finite(loss) or loss < 15 then
        return
    end
    local attackerSerial = SAC.serialOf(attacker)
    local victimSerial = SAC.serialOf(victim)
    if not attackerSerial or not victimSerial then
        return
    end
    local now = getTickCount()
    local state = immunityState[attackerSerial] or {}
    local kept = {}
    for _, hit in ipairs(state) do
        if now - hit.time <= (tonumber(Config.anticheatHealthImmunityWindowMs) or 5000) then
            kept[#kept + 1] = hit
        end
    end
    kept[#kept + 1] = { time = now, victim = victimSerial, loss = loss }
    immunityState[attackerSerial] = kept
    local victimHits = 0
    for _, hit in ipairs(kept) do
        if hit.victim == victimSerial then
            victimHits = victimHits + 1
        end
    end
    local victimHealth = tonumber(getElementHealth(victim)) or 0
    local maxHealthLimit = tonumber(Config.anticheatHealthMaxHealth) or 200
    local immunityThreshold = math.max(40, maxHealthLimit * 0.75)
    if victimHits >= (tonumber(Config.anticheatHealthImmunityHits) or 5) and victimHealth > immunityThreshold then
        report(attacker, "damage_immunity", 14, string.format(
            "%d heavy hits on %s within window but victim still has %.0f health",
            victimHits,
            SAC.clean(getPlayerName(victim) or "?", 32),
            victimHealth
        ), {
            source = "Server damage aggregation",
            confidence = "server-heuristic",
            cooldownMs = 12000,
            evidence = string.format("hits=%d victimHealth=%.1f", victimHits, victimHealth)
        })
        immunityState[attackerSerial] = {}
    end
end)

addEventHandler("onElementDataChange", root, function(theKey, oldValue, newValue)
    if not SAC.isEnabled() or not SAC.isPlayer(client) then
        return
    end
    local player = client
    if not SAC.isPlayer(player) or ignored(player) then
        return
    end
    if theKey ~= "health" and theKey ~= "armor" then
        return
    end
    local value = tonumber(newValue)
    if not finite(value) then
        return
    end
    if theKey == "health" and value > (tonumber(Config.anticheatHealthMaxHealth) or 200) then
        report(player, "client_health_data", 20, string.format(
            "client changed element data health to %.1f", value
        ), {
            source = "Client element data",
            confidence = "server-observed",
            cooldownMs = 8000
        })
    elseif theKey == "armor" and value > (tonumber(Config.anticheatHealthMaxArmor) or 100) + 0.5 then
        report(player, "client_armor_data", 16, string.format(
            "client changed element data armor to %.1f", value
        ), {
            source = "Client element data",
            confidence = "server-observed",
            cooldownMs = 8000
        })
    end
end)

addEventHandler("onResourceStart", resourceRoot, function()
    local interval = math.max(400, tonumber(Config.anticheatMovementPollMs) or 500)
    healthState.timer = setTimer(sampleHealth, interval, 0)
end)

addEventHandler("onResourceStop", resourceRoot, function()
    if healthState.timer and isTimer(healthState.timer) then
        killTimer(healthState.timer)
    end
    healthState = {}
end)

addEventHandler("onPlayerQuit", root, function()
    local serial = SAC.serialOf(source)
    if serial then
        healthState[serial] = nil
        immunityState[serial] = nil
    end
end)
