
--[[
    CodeSentry
    Standalone announcement-code detector
    Version: 2.0.0

    Features:
      - Three-word code detection
      - Four-digit code detection
      - Automatic detection
      - Prefix validation
      - Ambiguity rejection
      - Session history
      - Searchable history
      - Settings
      - Built-in self-tests

    This file is a plain Luau module.
    It does not access Roblox gameplay, remotes,
    executor APIs, or external services.
]]

local CodeSentry = {}

CodeSentry.VERSION = "2.0.0"

-- Configuration

local Config = {
    defaultMode = "auto",
    requiredPrefix = "",
    caseSensitive = false,
    maximumHistory = 100,
}

-- Session data

local History = {}
local Statistics = {
    processed = 0,
    detected = 0,
    rejected = 0,
}

-- Utility functions

local function trim(value)
    return tostring(value):match("^%s*(.-)%s*$")
end

local function normalize(value)
    value = trim(value)

    if not Config.caseSensitive then
        value = string.lower(value)
    end

    return value
end

local function splitWords(value)
    local words = {}

    for word in value:gmatch("%S+") do
        words[#words + 1] = word
    end

    return words
end

local function isFourDigits(value)
    return value:match("^%d%d%d%d$") ~= nil
end

local function isThreeWords(value)
    local words = splitWords(value)

    return #words == 3
end

local function hasValidPrefix(value)
    local prefix = Config.requiredPrefix

    if prefix == "" then
        return true
    end

    local candidate = value

    if not Config.caseSensitive then
        candidate = string.lower(candidate)
        prefix = string.lower(prefix)
    end

    return candidate:sub(1, #prefix) == prefix
end

local function addHistory(entry)
    table.insert(History, 1, entry)

    while #History > Config.maximumHistory do
        table.remove(History)
    end
end

-- Detection engine

function CodeSentry.detect(text, mode)
    if type(text) ~= "string" then
        return {
            success = false,
            reason = "Input must be text.",
            codes = {},
        }
    end

    text = trim(text)

    if text == "" then
        return {
            success = false,
            reason = "Input is empty.",
            codes = {},
        }
    end

    mode = mode or Config.defaultMode

    if mode ~= "auto" and mode ~= "3" and mode ~= "4" then
        return {
            success = false,
            reason = "Unknown detection mode.",
            codes = {},
        }
    end

    Statistics.processed = Statistics.processed + 1

    local candidates = {}
    local seen = {}

    local function addCandidate(candidate, candidateType)
        candidate = trim(candidate)

        if candidate == "" then
            return
        end

        if not hasValidPrefix(candidate) then
            return
        end

        local key = normalize(candidate)

        if seen[key] then
            return
        end

        seen[key] = true

        candidates[#candidates + 1] = {
            value = candidate,
            type = candidateType,
        }
    end

    -- Four-digit detection

    if mode == "auto" or mode == "4" then
        for candidate in text:gmatch("%f[%d]%d%d%d%d%f[%D]") do
            addCandidate(candidate, "four-digit")
        end
    end

    -- Three-word detection

    if mode == "auto" or mode == "3" then
        for line in (text .. "\n"):gmatch("(.-)\n") do
            local cleaned = trim(line)

            -- Remove common announcement punctuation.
            cleaned = cleaned:gsub("^[%p]+", "")
            cleaned = cleaned:gsub("[%p]+$", "")
            cleaned = trim(cleaned)

            if isThreeWords(cleaned) then
                addCandidate(cleaned, "three-word")
            end
        end
    end

    -- Reject ambiguous automatic results.

    if mode == "auto" and #candidates > 1 then
        Statistics.rejected = Statistics.rejected + 1

        local result = {
            success = false,
            ambiguous = true,
            reason = "Multiple possible codes found.",
            codes = candidates,
        }

        addHistory({
            timestamp = os.time(),
            input = text,
            success = false,
            reason = result.reason,
            codes = candidates,
        })

        return result
    end

    if #candidates == 0 then
        Statistics.rejected = Statistics.rejected + 1

        local result = {
            success = false,
            reason = "No valid code found.",
            codes = {},
        }

        addHistory({
            timestamp = os.time(),
            input = text,
            success = false,
            reason = result.reason,
            codes = {},
        })

        return result
    end

    Statistics.detected = Statistics.detected + 1

    local result = {
        success = true,
        ambiguous = false,
        reason = "Code detected.",
        codes = candidates,
    }

    addHistory({
        timestamp = os.time(),
        input = text,
        success = true,
        reason = result.reason,
        codes = candidates,
    })

    return result
end

-- History

function CodeSentry.getHistory()
    local copy = {}

    for index, entry in ipairs(History) do
        copy[index] = entry
    end

    return copy
end

function CodeSentry.searchHistory(query)
    query = normalize(query or "")

    if query == "" then
        return CodeSentry.getHistory()
    end

    local results = {}

    for _, entry in ipairs(History) do
        local input = normalize(entry.input or "")
        local reason = normalize(entry.reason or "")

        if input:find(query, 1, true)
            or reason:find(query, 1, true) then
            results[#results + 1] = entry
        else
            for _, code in ipairs(entry.codes or {}) do
                if normalize(code.value):find(query, 1, true) then
                    results[#results + 1] = entry
                    break
                end
            end
        end
    end

    return results
end

function CodeSentry.clearHistory()
    History = {}
    return true
end

-- Settings

function CodeSentry.getSettings()
    local copy = {}

    for key, value in pairs(Config) do
        copy[key] = value
    end

    return copy
end

function CodeSentry.setSetting(key, value)
    if Config[key] == nil then
        return false, "Unknown setting."
    end

    if key == "defaultMode" then
        if value ~= "auto" and value ~= "3" and value ~= "4" then
            return false, "Mode must be auto, 3, or 4."
        end
    elseif key == "requiredPrefix" then
        if type(value) ~= "string" then
            return false, "Prefix must be text."
        end
    elseif key == "caseSensitive" then
        if type(value) ~= "boolean" then
            return false, "Expected true or false."
        end
    elseif key == "maximumHistory" then
        if type(value) ~= "number"
            or value < 1
            or value % 1 ~= 0 then
            return false, "History limit must be a positive integer."
        end
    end

    Config[key] = value

    while #History > Config.maximumHistory do
        table.remove(History)
    end

    return true, "Setting updated."
end

-- Statistics

function CodeSentry.getStatistics()
    return {
        processed = Statistics.processed,
        detected = Statistics.detected,
        rejected = Statistics.rejected,
        historyCount = #History,
    }
end

function CodeSentry.resetStatistics()
    Statistics.processed = 0
    Statistics.detected = 0
    Statistics.rejected = 0

    return true
end

-- Self-tests

function CodeSentry.runTests()
    local tests = {
        {
            name = "Three-word detection",
            input = "Golden Strawberry Elephant",
            mode = "3",
            expected = true,
        },
        {
            name = "Four-digit detection",
            input = "1234",
            mode = "4",
            expected = true,
        },
        {
            name = "Invalid digit length",
            input = "12345",
            mode = "4",
            expected = false,
        },
        {
            name = "Invalid word count",
            input = "Golden Strawberry",
            mode = "3",
            expected = false,
        },
        {
            name = "Empty input",
            input = "",
            mode = "auto",
            expected = false,
        },
        {
            name = "Unknown mode",
            input = "1234",
            mode = "invalid",
            expected = false,
        },
    }

    local results = {
        passed = 0,
        failed = 0,
        details = {},
    }

    for _, test in ipairs(tests) do
        local result = CodeSentry.detect(test.input, test.mode)

        local passed = result.success == test.expected

        if test.name == "Unknown mode" then
            passed = result.success == false
                and result.reason == "Unknown detection mode."
        end

        if passed then
            results.passed = results.passed + 1
        else
            results.failed = results.failed + 1
        end

        results.details[#results.details + 1] = {
            name = test.name,
            passed = passed,
            expected = test.expected,
            actual = result.success,
        }
    end

    return results
end

-- Version information

function CodeSentry.getVersion()
    return CodeSentry.VERSION
end

return CodeSentry
