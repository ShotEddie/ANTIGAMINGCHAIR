local REPORTERS_FILE = "reporters.txt"
local reporterList = {}
local reporterSet = {}

local function trim(value)
    if type(value) ~= "string" then
        return ""
    end
    return (value:match("^%s*(.-)%s*$")) or ""
end

local function normalizeSerial(value)
    local serial = string.upper(trim(value))
    if #serial ~= 32 or not serial:match("^[0-9A-F]+$") then
        return nil
    end
    return serial
end

local function save()
    local lines = {}
    for _, serial in ipairs(reporterList) do
        lines[#lines + 1] = serial
    end
    local ok, err = pcall(function()
        local file = fileCreate(REPORTERS_FILE)
        if not file then
            return false
        end
        fileWrite(file, table.concat(lines, "\n"))
        fileClose(file)
        return true
    end)
    if not ok or err == false then
        outputServerLog("[AGC][Reporters] Unable to save " .. REPORTERS_FILE)
        return false
    end
    return true
end

local function rebuild()
    table.sort(reporterList)
    reporterSet = {}
    for _, serial in ipairs(reporterList) do
        reporterSet[serial] = true
    end
end

local function load()
    reporterList = {}
    reporterSet = {}
    local ok = pcall(function()
        local handle = fileOpen(REPORTERS_FILE)
        if not handle then
            return
        end
        local content = fileRead(handle, 262144) or ""
        fileClose(handle)
        for line in tostring(content):gmatch("[^\r\n]+") do
            local serial = normalizeSerial(line)
            if serial and not reporterSet[serial] then
                reporterList[#reporterList + 1] = serial
                reporterSet[serial] = true
            end
        end
    end)
    if not ok then
        outputServerLog("[AGC][Reporters] Unable to read " .. REPORTERS_FILE)
    end
    rebuild()
end

AGC_REPORTERS = {}

function AGC_REPORTERS.has(serial)
    serial = normalizeSerial(serial)
    if not serial then
        return false
    end
    return reporterSet[serial] == true
end

function AGC_REPORTERS.list()
    local copy = {}
    for index, serial in ipairs(reporterList) do
        copy[index] = serial
    end
    return copy
end

function AGC_REPORTERS.add(serial)
    serial = normalizeSerial(serial)
    if not serial then
        return false, "Invalid serial. Use the 32-character player serial."
    end
    if reporterSet[serial] then
        return false, "This serial is already a reporter."
    end
    reporterList[#reporterList + 1] = serial
    reporterSet[serial] = true
    rebuild()
    if not save() then
        return false, "Reporter added, but saving failed."
    end
    return true, serial
end

function AGC_REPORTERS.remove(serial)
    serial = normalizeSerial(serial)
    if not serial then
        return false, "Invalid serial."
    end
    if not reporterSet[serial] then
        return false, "This serial is not in the reporter list."
    end
    for index, listed in ipairs(reporterList) do
        if listed == serial then
            table.remove(reporterList, index)
            break
        end
    end
    reporterSet[serial] = nil
    rebuild()
    if not save() then
        return false, "Reporter removed, but saving failed."
    end
    return true, serial
end

load()

addEventHandler("onResourceStop", resourceRoot, function()
    if resource == resourceRoot then
        save()
    end
end)
