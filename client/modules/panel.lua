addEvent("agc:sentinelOpen", true)
addEvent("agc:sentinelAuth", true)
addEvent("agc:sentinelData", true)
addEvent("agc:data", true)
addEvent("agc:panelState", true)
addEvent("agc:notice", true)
addEvent("agc:panelNotice", true)
addEvent("agcPanelUI", true)
addEvent("agcPanelReady", true)



local UI = {
    gui = nil,
    browser = nil,
    ready = false,
    queue = {},
    open = false,
    pendingOpen = false,
    mode = nil,
    token = nil,
    authenticated = false,
    snapshot = nil,
    deskState = nil,
    deskData = { items = {}, logs = {} }
}

local function clean(value, maxLen)
    local text = tostring(value == nil and "" or value)
    text = (text:match("^%s*(.-)%s*$")) or ""
    if maxLen and #text > maxLen then
        text = text:sub(1, maxLen)
    end
    return text
end

local function pushUI(payload)
    if type(payload) ~= "table" then
        return
    end
    if not UI.ready or not UI.browser or not isElement(UI.browser) then
        if #UI.queue >= 40 then
            table.remove(UI.queue, 1)
        end
        UI.queue[#UI.queue + 1] = payload
        return
    end
    local encoded = toJSON(payload)
    if not encoded then
        return
    end
    pcall(executeBrowserJavascript, UI.browser, "if (window.AGCUI && window.AGCUI.receive) { window.AGCUI.receive(" .. encoded .. "); }")
end

local function flushQueue()
    if not UI.ready or not UI.browser or not isElement(UI.browser) then
        return
    end
    local pending = UI.queue
    UI.queue = {}
    for _, payload in ipairs(pending) do
        pushUI(payload)
    end
end

local function showNotice(message)
    message = clean(message)
    if message == "" then
        return
    end
    outputChatBox("[AGC] " .. message, 255, 170, 0)
    if UI.open then
        pushUI({ type = "notice", message = message })
    end
end

-- Floating window: size, position and dragging
local WINDOW_W, WINDOW_H = 980, 640
local drag = nil

local MIN_W, MIN_H = 640, 420
local SIZE_FILE = "@panel_window.xml"

local function clampSize(w, h)
    local screenW, screenH = guiGetScreenSize()
    w = math.floor(math.max(math.min(MIN_W, screenW), math.min(screenW, w)))
    h = math.floor(math.max(math.min(MIN_H, screenH), math.min(screenH, h)))
    return w, h
end

local function savedSize()
    local xml = xmlLoadFile(SIZE_FILE)
    if not xml then
        return WINDOW_W, WINDOW_H
    end
    local w = tonumber(xmlNodeGetAttribute(xml, "w")) or WINDOW_W
    local h = tonumber(xmlNodeGetAttribute(xml, "h")) or WINDOW_H
    xmlUnloadFile(xml)
    return w, h
end

local function applySize(w, h)
    if not UI.gui or not isElement(UI.gui) then
        return
    end
    w, h = clampSize(w, h)
    local screenW, screenH = guiGetScreenSize()
    local x, y = guiGetPosition(UI.gui, false)
    guiSetPosition(UI.gui, math.max(0, math.min(x, screenW - w)), math.max(0, math.min(y, screenH - h)), false)
    guiSetSize(UI.gui, w, h, false)
    resizeBrowser(UI.browser, w, h)
    local xml = xmlCreateFile(SIZE_FILE, "window")
    if xml then
        xmlNodeSetAttribute(xml, "w", tostring(w))
        xmlNodeSetAttribute(xml, "h", tostring(h))
        xmlSaveFile(xml)
        xmlUnloadFile(xml)
    end
end

-- Resizing draws an outline and applies the size when the mouse is released (no lag)
local resizing = nil

local function updateResize()
    local valid = resizing and UI.open and UI.gui and isElement(UI.gui) and isCursorShowing()
    if valid and getKeyState("mouse1") then
        local cx, cy = getCursorPosition()
        if cx then
            local screenW, screenH = guiGetScreenSize()
            local x, y = guiGetPosition(UI.gui, false)
            resizing.w, resizing.h = clampSize(cx * screenW - x + resizing.dx, cy * screenH - y + resizing.dy)
            local w, h, color = resizing.w, resizing.h, tocolor(79, 125, 243, 255)
            dxDrawRectangle(x, y, w, 2, color, true)
            dxDrawRectangle(x, y + h - 2, w, 2, color, true)
            dxDrawRectangle(x, y, 2, h, color, true)
            dxDrawRectangle(x + w - 2, y, 2, h, color, true)
        end
        return
    end
    removeEventHandler("onClientRender", root, updateResize)
    if valid and resizing.w then
        applySize(resizing.w, resizing.h)
    end
    resizing = nil
end

local function startResize()
    if resizing or drag or not UI.open or not isCursorShowing() then
        return
    end
    local cx, cy = getCursorPosition()
    if not cx then
        return
    end
    local screenW, screenH = guiGetScreenSize()
    local x, y = guiGetPosition(UI.gui, false)
    local w, h = guiGetSize(UI.gui, false)
    resizing = { dx = x + w - cx * screenW, dy = y + h - cy * screenH }
    addEventHandler("onClientRender", root, updateResize)
end

local function windowRect()
    local screenW, screenH = guiGetScreenSize()
    local w, h = clampSize(savedSize())
    return math.floor((screenW - w) / 2), math.floor((screenH - h) / 2), w, h
end

local function updateDrag()
    if not drag then
        return
    end
    if not getKeyState("mouse1") or not isCursorShowing() or not UI.gui or not isElement(UI.gui) then
        drag = nil
        removeEventHandler("onClientRender", root, updateDrag)
        return
    end
    local cx, cy = getCursorPosition()
    if not cx then
        return
    end
    local screenW, screenH = guiGetScreenSize()
    local w = guiGetSize(UI.gui, false)
    -- keep the title bar reachable
    local x = math.max(120 - w, math.min(screenW - 120, cx * screenW - drag.x))
    local y = math.max(0, math.min(screenH - 40, cy * screenH - drag.y))
    guiSetPosition(UI.gui, x, y, false)
end

local function startDrag()
    if drag or not UI.open or not isCursorShowing() then
        return
    end
    local cx, cy = getCursorPosition()
    if not cx then
        return
    end
    local screenW, screenH = guiGetScreenSize()
    local x, y = guiGetPosition(UI.gui, false)
    drag = { x = cx * screenW - x, y = cy * screenH - y }
    addEventHandler("onClientRender", root, updateDrag)
end

-- Blurred game picture behind the window (the page itself is semi-transparent)
local blur = { active = false }

local function drawBlur()
    if not UI.gui or not isElement(UI.gui) then
        return
    end
    local screenW, screenH = guiGetScreenSize()
    local x, y = guiGetPosition(UI.gui, false)
    local w, h = guiGetSize(UI.gui, false)
    dxUpdateScreenSource(blur.source)
    dxSetShaderValue(blur.shader, "uvPos", x / screenW, y / screenH)
    dxSetShaderValue(blur.shader, "uvSize", w / screenW, h / screenH)
    dxSetShaderValue(blur.shader, "sizePx", w, h)
    dxDrawImage(x, y, w, h, blur.shader)
end

local function setBlur(enabled)
    if enabled == blur.active then
        return
    end
    if enabled then
        if not blur.shader then
            local screenW, screenH = guiGetScreenSize()
            blur.source = dxCreateScreenSource(math.floor(screenW / 4), math.floor(screenH / 4))
            blur.shader = dxCreateShader("client/panel/blur.fx")
            if blur.shader and blur.source then
                dxSetShaderValue(blur.shader, "screenTex", blur.source)
                dxSetShaderValue(blur.shader, "blurStep", 6 / screenW, 6 / screenH)
            end
        end
        if not blur.shader or not blur.source then
            return -- no shader support: the panel still works, just without blur
        end
        addEventHandler("onClientRender", root, drawBlur)
    else
        removeEventHandler("onClientRender", root, drawBlur)
    end
    blur.active = enabled
end

local function openUI()
    if not UI.gui or not isElement(UI.gui) then
        return
    end
    UI.open = true
    if not UI.ready then
        UI.pendingOpen = true
        return
    end
    UI.pendingOpen = false
    guiSetVisible(UI.gui, true)
    guiBringToFront(UI.gui)
    setBrowserRenderingPaused(UI.browser, false)
    setBlur(true)
    guiSetInputEnabled(true)
    showCursor(true)
    if type(focusBrowser) == "function" and UI.browser and isElement(UI.browser) then
        focusBrowser(UI.browser)
    end
end

local function hideUILocal()
    UI.open = false
    UI.pendingOpen = false
    setBlur(false)
    if UI.gui and isElement(UI.gui) then
        guiSetVisible(UI.gui, false)
    end
    if UI.ready and UI.browser and isElement(UI.browser) then
        setBrowserRenderingPaused(UI.browser, true) -- no FPS cost while closed
    end
    if type(focusBrowser) == "function" then
        focusBrowser()
    end
    guiSetInputEnabled(false)
    showCursor(false)
end

local function clearPendingState()
    UI.queue = {}
end

local function resetSentinel()
    UI.mode = nil
    UI.token = nil
    UI.authenticated = false
    UI.snapshot = nil
end

local function resetDesk()
    if UI.mode == "desk" then
        UI.mode = nil
    end
    UI.deskState = nil
    UI.deskData = { items = {}, logs = {} }
end

local function hideSentinel()
    hideUILocal()
    resetSentinel()
end

local function hideDesk()
    hideUILocal()
    resetDesk()
end

local function closeSentinel(revoke)
    if revoke and UI.authenticated and UI.token and UI.token ~= "" then
        triggerServerEvent("agc:panelAction", resourceRoot, UI.token, "close")
    end
    hideSentinel()
end

local function closeCurrent()
    if UI.mode == "desk" then
        hideDesk()
    elseif UI.mode == "console" then
        closeSentinel(true)
    elseif UI.mode == "login" then
        hideSentinel()
    else
        hideUILocal()
    end
end

local function normalizeData(data)
    local items = type(data) == "table" and data.items
    local logs = type(data) == "table" and data.logs
    return {
        items = type(items) == "table" and items or {},
        logs = type(logs) == "table" and logs or {}
    }
end

local function decodePayload(payload)
    if type(payload) == "table" then
        return payload
    end
    if type(payload) == "string" and payload ~= "" then
        local ok, decoded = pcall(fromJSON, payload)
        if ok and type(decoded) == "table" then
            return decoded
        end
    end
    return {}
end

local handleUIAction

local function markReady()
    if UI.ready then
        return
    end
    UI.ready = true
    flushQueue()
    if UI.open or UI.pendingOpen then
        openUI()
    end
end

local function createUI()
    if UI.gui and isElement(UI.gui) then
        return true
    end
    if type(guiCreateBrowser) ~= "function" or type(guiGetBrowser) ~= "function" then
        return false
    end
    local x, y, w, h = windowRect()
    local ok, guiBrowser = pcall(guiCreateBrowser, x, y, w, h, true, true, false)
    if not ok or not guiBrowser then
        return false
    end
    guiSetVisible(guiBrowser, false)
    local browserOk, browser = pcall(guiGetBrowser, guiBrowser)
    if not browserOk or not browser then
        destroyElement(guiBrowser)
        return false
    end
    UI.gui = guiBrowser
    UI.browser = browser
    addEventHandler("onClientBrowserCreated", browser, function()
        loadBrowserURL(browser, "http://mta/local/client/panel/index.html")
    end)
    addEventHandler("onClientBrowserDocumentReady", browser, function()
        markReady()
    end)
    addEventHandler("agcPanelReady", browser, function()
        markReady()
    end)
    addEventHandler("agcPanelUI", browser, function(action, payload)
        handleUIAction(action, payload)
    end)
    addEventHandler("onClientBrowserLoadingFailed", browser, function(url, errorCode, errorDescription)
        outputChatBox("[AGC] Panel page failed to load (" .. tostring(errorDescription or errorCode or "unknown") .. ").", 255, 120, 120)
    end)
    return true
end

handleUIAction = function(action, payload)
    action = clean(action, 40)
    local data = decodePayload(payload)

    if action == "login" then
        if UI.mode ~= "login" or not UI.token then
            return
        end
        triggerServerEvent("agc:sentinelLogin", resourceRoot, UI.token, clean(data.username, 128), clean(data.password, 256))
        return
    end

    if action == "cancelLogin" then
        if UI.mode == "login" then
            hideSentinel()
        end
        return
    end

    if action == "close" then
        closeCurrent()
        return
    end

    if action == "resizeStart" then
        startResize()
        return
    end

    if action == "sizeStep" then
        local step = tonumber(data.dir) == 1 and 1 or -1
        local w, h = guiGetSize(UI.gui, false)
        applySize(w + step * 100, h + step * 65)
        return
    end

    if action == "dragStart" then
        startDrag()
        return
    end

    if action == "refresh" then
        if UI.mode == "console" and UI.authenticated and UI.token then
            triggerServerEvent("agc:panelRequest", resourceRoot, UI.token)
        elseif UI.mode == "desk" then
            triggerServerEvent("agc:requestPanel", resourceRoot)
        end
        return
    end

    if action == "acknowledge" or action == "banRequest" then
        if UI.mode ~= "console" or not UI.authenticated or not UI.token then
            return
        end
        local target = action == "acknowledge" and clean(data.serial, 64) or tostring(data.id or "")
        if target == "" then
            return
        end
        triggerServerEvent("agc:panelAction", resourceRoot, UI.token, action, target)
        return
    end

    if action == "kick" or action == "ban" or action == "unban" then
        if UI.mode ~= "console" or not UI.authenticated or not UI.token then
            return
        end
        triggerServerEvent("agc:panelAction", resourceRoot, UI.token, action, data)
        return
    end

    if action == "addReporter" or action == "removeReporter" or action == "addTrusted" or action == "removeTrusted" then
        if UI.mode ~= "console" or not UI.authenticated or not UI.token then
            return
        end
        local serial = clean(data.serial, 64)
        if serial == "" then
            return
        end
        triggerServerEvent("agc:panelAction", resourceRoot, UI.token, action, serial)
        return
    end

    if action == "deskAction" then
        if UI.mode ~= "desk" then
            return
        end
        local kind = clean(data.kind, 16)
        local itemAction = clean(data.action, 16)
        if itemAction == "" or kind == "" then
            return
        end
        triggerServerEvent("agc:action", resourceRoot, itemAction, kind, data.id)
        return
    end

    if action == "deskSubmit" then
        if UI.mode ~= "desk" then
            return
        end
        triggerServerEvent(
            "agc:submitBanRequest",
            resourceRoot,
            clean(data.target, 64),
            clean(data.reason, 160),
            clean(data.evidence, 200)
        )
        return
    end
end

addEventHandler("agc:sentinelOpen", resourceRoot, function(token)
    token = clean(token, 128)
    if token == "" then
        return
    end
    if not createUI() or not UI.gui or not isElement(UI.gui) then
        outputChatBox("[AGC] The console interface is unavailable on this client (CEF is required).", 255, 170, 0)
        return
    end
    resetDesk()
    UI.mode = "login"
    UI.token = token
    UI.authenticated = false
    UI.snapshot = nil
    openUI()
    pushUI({ type = "login", message = "" })
end)

addEventHandler("agc:sentinelAuth", resourceRoot, function(ok, message)
    local text = clean(message)
    if text == "" then
        text = ok and "Authenticated" or "Access denied."
    end
    if ok then
        if UI.mode ~= "login" and UI.mode ~= "console" then
            return
        end
        UI.authenticated = true
        UI.mode = "console"
        openUI()
        pushUI({ type = "console" })
        if UI.token and UI.token ~= "" then
            triggerServerEvent("agc:panelRequest", resourceRoot, UI.token)
        end
        return
    end
    if UI.mode == "console" then
        hideSentinel()
        outputChatBox("[AGC] " .. text, 255, 170, 0)
        return
    end
    if UI.mode == "login" then
        openUI()
        pushUI({ type = "login", message = text })
    end
end)

addEventHandler("agc:sentinelData", resourceRoot, function(snapshot)
    if type(snapshot) ~= "table" then
        return
    end
    if not UI.token or UI.token == "" then
        return
    end
    UI.authenticated = true
    UI.mode = "console"
    UI.snapshot = snapshot
    openUI()
    pushUI({ type = "snapshot", snapshot = snapshot })
end)

addEventHandler("agc:panelState", resourceRoot, function(state)
    if type(state) ~= "table" then
        if UI.mode == "desk" then
            hideDesk()
        end
        return
    end
    if UI.mode == "login" or UI.mode == "console" then
        return
    end
    UI.mode = "desk"
    UI.deskState = state
    openUI()
    pushUI({ type = "deskState", state = state, data = UI.deskData })
end)

addEventHandler("agc:data", resourceRoot, function(newData)
    UI.deskData = normalizeData(newData)
    if UI.mode == "desk" then
        pushUI({ type = "deskData", data = UI.deskData })
    end
end)

addEventHandler("agc:notice", resourceRoot, function(message)
    showNotice(message)
end)

addEventHandler("agc:panelNotice", resourceRoot, function(message)
    showNotice(message)
end)

local function togglePanel()
    if UI.mode == "desk" then
        hideDesk()
    elseif UI.mode == "console" then
        closeSentinel(true)
    elseif UI.mode == "login" then
        hideSentinel()
    else
        if not createUI() then
            outputChatBox("[AGC] The HTML panel is unavailable on this client (CEF is required).", 255, 170, 0)
            return
        end
        triggerServerEvent("agc:requestPanel", resourceRoot)
    end
end

-- ESC closes the panel instead of opening the game menu
addEventHandler("onClientKey", root, function(button, press)
    if button == "escape" and press and UI.open and UI.ready then
        cancelEvent()
        closeCurrent()
    end
end)

addCommandHandler("antigamingchair", togglePanel)
addCommandHandler("agc", togglePanel)

addEventHandler("onClientResourceStart", resourceRoot, function()
    clearPendingState()
    createUI()
end)

addEventHandler("onClientResourceStop", resourceRoot, function()
    if UI.gui and isElement(UI.gui) then
        destroyElement(UI.gui)
    end
    UI.gui = nil
    UI.browser = nil
    UI.ready = false
    UI.queue = {}
    UI.open = false
    UI.pendingOpen = false
    UI.mode = nil
    UI.token = nil
    UI.authenticated = false
    guiSetInputEnabled(false)
    showCursor(false)
end)
