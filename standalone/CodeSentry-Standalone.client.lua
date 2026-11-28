--!strict
-- CodeSentry Standalone v1.2.0
-- Client-side standalone Luau script for Delta and other Luau environments.
-- Paste/run from the executor client. The GUI is parented to the local PlayerGui.
-- Processes only text explicitly pasted by the user. No game-state access,
-- remote calls, external downloads, executor-specific APIs, or automatic redemption.

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

-- In an executor, LocalPlayer may not be populated on the very first tick.
local player = Players.LocalPlayer
while not player do
    task.wait(0.1)
    player = Players.LocalPlayer
end
local playerGui = player:WaitForChild("PlayerGui", 15)
if not playerGui then
    error("CodeSentry could not find the local PlayerGui. Run it from the client after joining an experience.")
end

local APP_NAME = "CodeSentry"
local VERSION = "1.2.0"

--==============================================================
-- CONFIGURATION
--==============================================================

local DEFAULTS = {
    defaultMode = "auto",
    requirePrefix = true,
    prefixes = {
        "new code:", "new codes:", "code:", "codes:",
        "redeem code:", "redeem:", "use code:",
    },
    maxInputLength = 12000,
    maxHistoryEntries = 200,
    theme = "dark",
}

local function copyConfig(source)
    local result = {}
    for key, value in pairs(source) do
        if key == "prefixes" then
            result[key] = table.clone(value)
        else
            result[key] = value
        end
    end
    return result
end

local config = copyConfig(DEFAULTS)

local function validateConfig(candidate)
    if type(candidate) ~= "table" then return false, "Configuration must be a table." end
    if candidate.defaultMode ~= "3" and candidate.defaultMode ~= "4" and candidate.defaultMode ~= "auto" then
        return false, "Default mode must be 3, 4, or auto."
    end
    if type(candidate.requirePrefix) ~= "boolean" then return false, "Require-prefix must be boolean." end
    if type(candidate.prefixes) ~= "table" then return false, "Prefixes must be a list." end
    if #candidate.prefixes == 0 and candidate.requirePrefix then return false, "Add a prefix or disable prefix requirement." end
    for i, prefix in ipairs(candidate.prefixes) do
        if type(prefix) ~= "string" or prefix:match("^%s*$") or prefix:find("[\r\n]") then
            return false, "Prefix " .. i .. " is empty or contains a newline."
        end
    end
    if type(candidate.maxInputLength) ~= "number" or candidate.maxInputLength < 1 then
        return false, "Input limit must be positive."
    end
    if type(candidate.maxHistoryEntries) ~= "number" or candidate.maxHistoryEntries < 1 then
        return false, "History limit must be positive."
    end
    if candidate.theme ~= "dark" and candidate.theme ~= "light" then return false, "Theme must be dark or light." end
    return true
end

--==============================================================
-- DETECTOR
--==============================================================

local REASONS = {
    invalid_input = "Input must be text.",
    empty_input = "Input is empty.",
    input_too_large = "Input exceeds the configured size limit.",
    invalid_config = "Configuration is invalid.",
    invalid_mode = "Mode must be 3, 4, or auto.",
    no_prefix = "No recognized announcement prefix was found.",
    no_code = "No code was found after the prefix.",
    ambiguous_announcement = "Multiple announcements were found. Process one at a time.",
    invalid_word_count = "A Mode 3 code must contain exactly three words.",
    invalid_words = "Words may contain ASCII letters and internal apostrophes or hyphens only.",
    no_digits = "No four-digit code candidate was found.",
    invalid_digit_count = "A numeric code must contain exactly four digits.",
    invalid_digits = "The numeric candidate contains invalid characters.",
}

local function fail(reason, detail)
    local message = REASONS[reason] or reason
    if detail and detail ~= "" then message ..= " (" .. detail .. ")" end
    return { ok = false, reason = reason, message = message }
end

local function normalizeText(value)
    value = value:gsub("\r\n", "\n"):gsub("\r", "\n")
    value = value:gsub("\194\160", " ")
    return value:gsub("[ \t\f\v]+", " ")
end

local function normalizePrefix(value)
    return string.lower(value):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

local function getPrefixMatches(text)
    local lower = string.lower(text)
    local matches = {}
    local seen = {}
    local prefixes = {}
    for _, prefix in ipairs(config.prefixes) do
        table.insert(prefixes, normalizePrefix(prefix))
    end
    table.sort(prefixes, function(a, b) return #a > #b end)

    for _, prefix in ipairs(prefixes) do
        local startAt = 1
        while true do
            local first, last = lower:find(prefix, startAt, true)
            if not first then break end
            local before = first > 1 and lower:sub(first - 1, first - 1) or ""
            local after = lower:sub(last + 1, last + 1)
            local boundary = not before:match("[%w_]") and not (prefix:sub(-1):match("[%w_]") and after:match("[%w_]"))
            local key = tostring(first) .. ":" .. tostring(last)
            local covered = false
            for _, item in ipairs(matches) do
                if item.first <= first and item.last >= last then covered = true break end
            end
            if boundary and not seen[key] and not covered then
                seen[key] = true
                table.insert(matches, { first = first, last = last, prefix = prefix })
            end
            startAt = first + 1
        end
    end
    table.sort(matches, function(a, b) return a.first < b.first end)
    return matches
end

local function isValidWord(word)
    if #word == 0 or not word:sub(1,1):match("^[A-Za-z]$") or not word:sub(-1):match("^[A-Za-z]$") then
        return false
    end
    if #word == 1 then return true end
    if not word:match("^[A-Za-z][A-Za-z'-]*[A-Za-z]$") then
        return false
    end
    if word:find("['%-]['%-]") then return false end
    return true
end

local function parseWords(segment)
    local tokens = {}
    for token in segment:gmatch("%S+") do
        token = token:gsub("^[*_`]+", ""):gsub("[*_`]+$", "")
        table.insert(tokens, token)
    end
    if #tokens ~= 3 then return nil, "invalid_word_count" end
    for _, word in ipairs(tokens) do
        if not isValidWord(word) then return nil, "invalid_words" end
    end
    return table.concat(tokens, " "):upper()
end

local function parseDigits(segment)
    local token = segment:match("^%s*(%S+)")
    if not token then return nil, "no_digits" end
    token = token:gsub("^[*_`]+", ""):gsub("[*_`]+$", "")
    if not token:match("^%d+$") then
        if token:match("%d") then return nil, "invalid_digits" end
        return nil, "no_digits"
    end
    if #token ~= 4 then return nil, "invalid_digit_count" end
    return token
end

local function detect(input, mode)
    if type(input) ~= "string" then return fail("invalid_input") end
    if input:match("^%s*$") then return fail("empty_input") end
    if #input > config.maxInputLength then return fail("input_too_large") end
    if mode ~= "3" and mode ~= "4" and mode ~= "auto" then return fail("invalid_mode") end
    local valid = validateConfig(config)
    if not valid then return fail("invalid_config") end

    local text = normalizeText(input)
    local matches = getPrefixMatches(text)
    local segment = text
    if #matches > 1 then return fail("ambiguous_announcement") end
    if #matches == 1 then
        local match = matches[1]
        local remainder = text:sub(match.last + 1)
        segment = (remainder:match("^[^\n]*") or ""):match("^[^%.!%?;,]*") or ""
    elseif config.requirePrefix then
        return fail("no_prefix")
    end
    if segment:match("^%s*$") then return fail("no_code") end

    if mode == "3" then
        local code, reason = parseWords(segment)
        if code then return { ok = true, code = code, mode = "3", format = "three-word" } end
        return fail(reason)
    elseif mode == "4" then
        local code, reason = parseDigits(segment)
        if code then return { ok = true, code = code, mode = "4", format = "four-digit" } end
        return fail(reason)
    end

    local digits, digitReason = parseDigits(segment)
    if digits then return { ok = true, code = digits, mode = "4", format = "four-digit" } end
    local words, wordReason = parseWords(segment)
    if words then return { ok = true, code = words, mode = "3", format = "three-word" } end
    if digitReason == "invalid_digit_count" or digitReason == "invalid_digits" then return fail(digitReason) end
    return fail(wordReason or digitReason or "no_code")
end

--==============================================================
-- HISTORY / PROCESSOR
--==============================================================

local history = {}
local function addHistory(result)
    for _, entry in ipairs(history) do
        if entry.code == result.code and entry.format == result.format then
            return false
        end
    end
    table.insert(history, 1, {
        code = result.code,
        mode = result.mode,
        format = result.format,
        timestamp = os.date("%Y-%m-%d %H:%M:%S"),
    })
    while #history > config.maxHistoryEntries do table.remove(history) end
    return true
end

local function process(input, mode)
    local result = detect(input, mode)
    if not result.ok then result.status = "IGNORED" return result end
    if addHistory(result) then
        result.status = "NEW"
    else
        result.status = "DUPLICATE"
    end
    return result
end

--==============================================================
-- UI / THEME
--==============================================================

local PALETTES = {
    dark = {
        Background = Color3.fromRGB(12,16,25), Surface = Color3.fromRGB(23,30,43),
        SurfaceAlt = Color3.fromRGB(31,41,58), Input = Color3.fromRGB(15,21,33),
        Border = Color3.fromRGB(53,66,88), Text = Color3.fromRGB(237,243,252),
        Muted = Color3.fromRGB(151,165,187), Accent = Color3.fromRGB(76,132,255),
        AccentText = Color3.fromRGB(255,255,255), Success = Color3.fromRGB(28,115,84),
        Warning = Color3.fromRGB(145,100,31), Danger = Color3.fromRGB(147,57,67),
    },
    light = {
        Background = Color3.fromRGB(239,243,250), Surface = Color3.fromRGB(255,255,255),
        SurfaceAlt = Color3.fromRGB(229,235,245), Input = Color3.fromRGB(246,248,252),
        Border = Color3.fromRGB(203,212,226), Text = Color3.fromRGB(29,39,57),
        Muted = Color3.fromRGB(101,115,138), Accent = Color3.fromRGB(47,104,224),
        AccentText = Color3.fromRGB(255,255,255), Success = Color3.fromRGB(183,231,210),
        Warning = Color3.fromRGB(250,225,174), Danger = Color3.fromRGB(248,205,209),
    },
}

local connections = {}
local destroyed = false
local currentMode = config.defaultMode
local currentPage = "dashboard"
local historyFilter = "all"
local historySearch = ""
local gui
local main
local pageContainer
local pages = {}
local refs = {}
local toastSerial = 0

local function track(connection)
    table.insert(connections, connection)
    return connection
end

local function disconnectAll()
    for _, connection in ipairs(connections) do
        pcall(function() connection:Disconnect() end)
    end
    table.clear(connections)
end

local function create(className, parent, properties)
    local instance = Instance.new(className)
    for key, value in pairs(properties or {}) do
        instance[key] = value
    end
    instance.Parent = parent
    return instance
end

local function corner(parent, radius)
    create("UICorner", parent, { CornerRadius = UDim.new(0, radius or 10) })
end

local function stroke(parent, color)
    create("UIStroke", parent, { Color = color, Thickness = 1, Transparency = 0.15 })
end

local function palette()
    return PALETTES[config.theme] or PALETTES.dark
end

local function styleTree(root)
    local p = palette()
    local function apply(item)
        local role = item:GetAttribute("CSRole")
        if role and p[role] and item:IsA("GuiObject") then item.BackgroundColor3 = p[role] end
        local textRole = item:GetAttribute("CSTextRole")
        if textRole and p[textRole] and (item:IsA("TextLabel") or item:IsA("TextButton") or item:IsA("TextBox")) then
            item.TextColor3 = p[textRole]
        end
    end
    apply(root)
    for _, child in ipairs(root:GetDescendants()) do apply(child) end
end

local function label(parent, text, size, role, props)
    props = props or {}
    props.BackgroundTransparency = 1
    props.Font = props.Font or Enum.Font.Gotham
    props.Text = text
    props.TextSize = size or 12
    props.TextColor3 = palette()[role or "Text"]
    props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
    props.TextWrapped = props.TextWrapped == true
    local item = create("TextLabel", parent, props)
    item:SetAttribute("CSTextRole", role or "Text")
    return item
end

local function button(parent, text, callback, accent)
    local item = create("TextButton", parent, {
        AutoButtonColor = true, BackgroundColor3 = palette()[accent and "Accent" or "SurfaceAlt"],
        BorderSizePixel = 0, Font = Enum.Font.GothamSemibold, Text = text,
        TextColor3 = accent and palette().AccentText or palette().Text, TextSize = 12,
        Size = UDim2.new(0, 110, 0, 36),
    })
    item:SetAttribute("CSRole", accent and "Accent" or "SurfaceAlt")
    item:SetAttribute("CSTextRole", accent and "AccentText" or "Text")
    corner(item, 9)
    track(item.Activated:Connect(callback))
    return item
end

local function panel(parent, height)
    local item = create("Frame", parent, {
        BackgroundColor3 = palette().Surface, BorderSizePixel = 0,
        Size = UDim2.new(1, 0, 0, height),
    })
    item:SetAttribute("CSRole", "Surface")
    corner(item, 12)
    stroke(item, palette().Border)
    return item
end

local function vertical(parent, gap)
    create("UIListLayout", parent, {
        Padding = UDim.new(0, gap or 10), SortOrder = Enum.SortOrder.LayoutOrder,
        FillDirection = Enum.FillDirection.Vertical,
    })
end

local function notify(title, message, severity)
    if destroyed or not gui then return end
    toastSerial += 1
    local thisToast = toastSerial
    local p = palette()
    local toast = create("Frame", gui, {
        Name = "CodeSentryToast", AnchorPoint = Vector2.new(1,0),
        Position = UDim2.new(1, 340, 0, 18), Size = UDim2.new(0, 310, 0, 76),
        BackgroundColor3 = p.Surface, BorderSizePixel = 0, ZIndex = 30,
    })
    corner(toast, 12); stroke(toast, p.Border)
    label(toast, title, 13, "Text", { Position = UDim2.new(0,14,0,8), Size = UDim2.new(1,-28,0,22), Font = Enum.Font.GothamBold, ZIndex = 31 })
    label(toast, message, 11, "Muted", { Position = UDim2.new(0,14,0,31), Size = UDim2.new(1,-28,0,36), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, ZIndex = 31 })
    TweenService:Create(toast, TweenInfo.new(0.2), { Position = UDim2.new(1,-16,0,18) }):Play()
    task.delay(3, function()
        if toast.Parent and thisToast <= toastSerial then
            local tween = TweenService:Create(toast, TweenInfo.new(0.18), { Position = UDim2.new(1,340,0,18), BackgroundTransparency = 1 })
            tween:Play()
            tween.Completed:Connect(function() if toast.Parent then toast:Destroy() end end)
        end
    end)
end

local function clearPageObjects()
    for _, page in pairs(pages) do page:Destroy() end
    table.clear(pages)
end

local function newPage(name)
    local page = create("ScrollingFrame", pageContainer, {
        Name = name, BackgroundTransparency = 1, BorderSizePixel = 0,
        Size = UDim2.fromScale(1,1), CanvasSize = UDim2.new(0,0,0,0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollBarThickness = 4,
        ScrollBarImageColor3 = palette().Muted, Visible = false,
    })
    local padding = create("UIPadding", page, {
        PaddingLeft = UDim.new(0,2), PaddingRight = UDim.new(0,8),
        PaddingTop = UDim.new(0,2), PaddingBottom = UDim.new(0,12),
    })
    vertical(page, 10)
    pages[name] = page
    return page
end

local function refreshHistory()
    local page = pages.history
    if not page then return end
    for _, child in ipairs(page:GetChildren()) do
        if child:GetAttribute("CSHistoryItem") then child:Destroy() end
    end
    local count = 0
    for _, entry in ipairs(history) do
        local matchesFilter = historyFilter == "all" or (historyFilter == "3" and entry.mode == "3") or (historyFilter == "4" and entry.mode == "4")
        local matchesSearch = historySearch == "" or string.find(string.lower(entry.code), string.lower(historySearch), 1, true) ~= nil
        if matchesFilter and matchesSearch then
            count += 1
            local card = panel(page, 62)
            card:SetAttribute("CSHistoryItem", true)
            card.LayoutOrder = count
            label(card, entry.code, 15, "Text", { Position = UDim2.new(0,12,0,8), Size = UDim2.new(1,-24,0,22), Font = Enum.Font.GothamBold })
            label(card, entry.format .. "  •  " .. entry.timestamp, 10, "Muted", { Position = UDim2.new(0,12,0,33), Size = UDim2.new(1,-24,0,18) })
        end
    end
    if count == 0 then
        local empty = label(page, "No matching history entries.", 12, "Muted", { Size = UDim2.new(1,0,0,32) })
        empty:SetAttribute("CSHistoryItem", true)
    end
end

local function showPage(name)
    currentPage = name
    for pageName, page in pairs(pages) do page.Visible = pageName == name end
    if name == "history" then refreshHistory() end
end

local function setResult(result)
    local p = palette()
    refs.resultStatus.Text = result.status or (result.ok and "READY" or "IGNORED")
    refs.resultCode.Text = result.code or result.message or "Waiting for an announcement."
    refs.resultStatus.TextColor3 = result.ok and p.Success or p.Warning
    refs.resultCode.TextColor3 = p.Text
end

local function buildDashboard(page)
    label(page, "Scan an announcement", 18, "Text", { Size = UDim2.new(1,0,0,28), Font = Enum.Font.GothamBold })
    label(page, "Paste the message text below. CodeSentry only reads text you provide.", 11, "Muted", { Size = UDim2.new(1,0,0,22), TextWrapped = true })

    local inputPanel = panel(page, 172)
    inputPanel.LayoutOrder = 3
    label(inputPanel, "ANNOUNCEMENT TEXT", 10, "Muted", { Position = UDim2.new(0,14,0,10), Size = UDim2.new(1,-28,0,18), Font = Enum.Font.GothamBold })
    local input = create("TextBox", inputPanel, {
        Name = "AnnouncementInput", Position = UDim2.new(0,14,0,34),
        Size = UDim2.new(1,-28,0,90), BackgroundColor3 = palette().Input,
        BorderSizePixel = 0, ClearTextOnFocus = false, MultiLine = true,
        Text = "", PlaceholderText = "Example: New code: ALPHA BETA GAMMA",
        PlaceholderColor3 = palette().Muted, TextColor3 = palette().Text,
        TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top, TextWrapped = true,
        Font = Enum.Font.Code,
    })
    input:SetAttribute("CSRole", "Input"); corner(input, 8)
    create("UIPadding", input, { PaddingLeft = UDim.new(0,9), PaddingRight = UDim.new(0,9), PaddingTop = UDim.new(0,8) })
    refs.input = input
    local clear = button(inputPanel, "Clear input", function() input.Text = "" end, false)
    clear.Position = UDim2.new(1,-112,1,-31); clear.Size = UDim2.new(0,98,0,24); clear.TextSize = 10

    local modePanel = panel(page, 68); modePanel.LayoutOrder = 4
    label(modePanel, "DETECTION MODE", 10, "Muted", { Position = UDim2.new(0,14,0,8), Size = UDim2.new(0.32,0,0,18), Font = Enum.Font.GothamBold })
    local modeRow = create("Frame", modePanel, { BackgroundTransparency = 1, Position = UDim2.new(0.34,0,0,8), Size = UDim2.new(0.64,-12,0,42) })
    local layout = create("UIListLayout", modeRow, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0,5), SortOrder = Enum.SortOrder.LayoutOrder })
    refs.modeButtons = {}
    for i, mode in ipairs({"3","4","auto"}) do
        local name = mode == "auto" and "AUTO" or ("MODE "..mode)
        local b = button(modeRow, name, function()
            currentMode = mode
            for m, item in pairs(refs.modeButtons) do item.BackgroundColor3 = m == mode and palette().Accent or palette().SurfaceAlt end
        end, currentMode == mode)
        b.Size = UDim2.new(1/3,-4,1,0); b.TextSize = 10; b.LayoutOrder = i
        refs.modeButtons[mode] = b
    end

    local detectButton = button(page, "DETECT ANNOUNCEMENT", function()
        local result = process(input.Text, currentMode)
        setResult(result)
        if result.status == "NEW" then notify("New code detected", result.code, "success")
        elseif result.status == "DUPLICATE" then notify("Already detected", result.code, "warning")
        else notify("No valid code", result.message, "warning") end
        if pages.history then refreshHistory() end
    end, true)
    detectButton.LayoutOrder = 5; detectButton.Size = UDim2.new(1,0,0,46)

    local resultPanel = panel(page, 112); resultPanel.LayoutOrder = 6
    label(resultPanel, "LATEST RESULT", 10, "Muted", { Position = UDim2.new(0,14,0,10), Size = UDim2.new(1,-28,0,18), Font = Enum.Font.GothamBold })
    refs.resultStatus = label(resultPanel, "WAITING", 10, "Muted", { Position = UDim2.new(0,14,0,34), Size = UDim2.new(1,-28,0,18), Font = Enum.Font.GothamBold })
    refs.resultCode = label(resultPanel, "Waiting for an announcement.", 12, "Text", { Position = UDim2.new(0,14,0,57), Size = UDim2.new(1,-28,0,42), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })
end

local function buildHistory(page)
    label(page, "Session history", 18, "Text", { Size = UDim2.new(1,0,0,28), Font = Enum.Font.GothamBold })
    local search = create("TextBox", page, {
        Size = UDim2.new(1,0,0,38), BackgroundColor3 = palette().Input,
        BorderSizePixel = 0, PlaceholderText = "Search detected codes...",
        Text = "", TextColor3 = palette().Text, PlaceholderColor3 = palette().Muted,
        Font = Enum.Font.Gotham, TextSize = 12, ClearTextOnFocus = false,
    })
    corner(search)
    track(search:GetPropertyChangedSignal("Text"):Connect(function() historySearch = search.Text; refreshHistory() end))
    local filters = create("Frame", page, { Size = UDim2.new(1,0,0,36), BackgroundTransparency = 1 })
    local row = create("UIListLayout", filters, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0,6) })
    for _, filter in ipairs({"all","3","4"}) do
        local text = filter == "all" and "ALL" or ("MODE "..filter)
        local b = button(filters, text, function() historyFilter = filter; refreshHistory() end, false)
        b.Size = UDim2.new(0,92,0,34)
    end
    local clear = button(page, "CLEAR HISTORY", function()
        table.clear(history); refreshHistory(); notify("History cleared", "Session history is empty.", "success")
    end, false)
    clear.Size = UDim2.new(1,0,0,38)
    refreshHistory()
end

local function buildSettings(page)
    label(page, "Settings", 18, "Text", { Size = UDim2.new(1,0,0,28), Font = Enum.Font.GothamBold })
    local prefixPanel = panel(page, 150)
    label(prefixPanel, "PREFIXES (ONE PER LINE)", 10, "Muted", { Position = UDim2.new(0,14,0,10), Size = UDim2.new(1,-28,0,18), Font = Enum.Font.GothamBold })
    local prefixBox = create("TextBox", prefixPanel, {
        Position = UDim2.new(0,14,0,34), Size = UDim2.new(1,-28,0,104),
        BackgroundColor3 = palette().Input, BorderSizePixel = 0, MultiLine = true,
        ClearTextOnFocus = false, Text = table.concat(config.prefixes,"\n"),
        TextColor3 = palette().Text, PlaceholderColor3 = palette().Muted,
        TextSize = 11, Font = Enum.Font.Code, TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
    })
    corner(prefixBox)
    local requireButton
    local requireText = config.requirePrefix and "Prefix required: ON" or "Prefix required: OFF"
    requireButton = button(page, requireText, function()
        config.requirePrefix = not config.requirePrefix
        requireButton.Text = config.requirePrefix and "Prefix required: ON" or "Prefix required: OFF"
    end, false)
    requireButton.Size = UDim2.new(1,0,0,38)

    local themeButton = button(page, "Theme: "..config.theme, function()
        config.theme = config.theme == "dark" and "light" or "dark"
        themeButton.Text = "Theme: "..config.theme
        styleTree(gui)
        notify("Theme changed", "Using "..config.theme.." theme.", "success")
    end, false)
    themeButton.Size = UDim2.new(1,0,0,38)

    local defaultButton = button(page, "Default mode: "..config.defaultMode, function()
        local order = {auto = "3", ["3"] = "4", ["4"] = "auto"}
        config.defaultMode = order[config.defaultMode]
        defaultButton.Text = "Default mode: "..config.defaultMode
    end, false)
    defaultButton.Size = UDim2.new(1,0,0,38)

    local save = button(page, "SAVE SETTINGS", function()
        local prefixes = {}
        for line in (prefixBox.Text.."\n"):gmatch("(.-)\n") do
            line = line:gsub("^%s+",""):gsub("%s+$","")
            if line ~= "" then table.insert(prefixes,line) end
        end
        local candidate = copyConfig(config)
        candidate.prefixes = prefixes
        local ok, message = validateConfig(candidate)
        if not ok then notify("Settings not saved", message, "warning"); return end
        config = candidate
        notify("Settings saved", "Settings are active for this session.", "success")
    end, true)
    save.Size = UDim2.new(1,0,0,40)

    local reset = button(page, "RESET SETTINGS", function()
        config = copyConfig(DEFAULTS)
        currentMode = config.defaultMode
        prefixBox.Text = table.concat(config.prefixes,"\n")
        requireButton.Text = "Prefix required: ON"
        themeButton.Text = "Theme: dark"
        defaultButton.Text = "Default mode: auto"
        styleTree(gui)
        notify("Settings reset", "Default settings restored for this session.", "success")
    end, false)
    reset.Size = UDim2.new(1,0,0,38)
    label(page, "Settings and history are kept in memory only for this client session.", 10, "Muted", { Size = UDim2.new(1,0,0,30), TextWrapped = true })
end

local function runSelfTests()
    local tests = {}
    local function add(name, expected, fn)
        local ok, actual = pcall(fn)
        local passed = ok and actual == expected
        table.insert(tests, { name = name, expected = tostring(expected), actual = ok and tostring(actual) or tostring(actual), status = passed and "PASS" or "FAIL" })
    end
    local oldConfig = config
    config = copyConfig(DEFAULTS)
    add("Mode 3 valid words", "ALPHA BETA GAMMA", function() return detect("New code: alpha beta gamma","3").code end)
    add("Mode 3 rejects extra word", "invalid_word_count", function() return detect("Code: ONE TWO THREE FOUR","3").reason end)
    add("Mode 4 preserves zeroes", "0042", function() return detect("Code: 0042","4").code end)
    add("Mode 4 rejects short number", "invalid_digit_count", function() return detect("Code: 042","4").reason end)
    add("Auto prioritizes four digits", "4", function() return detect("Code: 0042","auto").mode end)
    add("Prefix matching ignores case", "ONE TWO THREE", function() return detect("NEW CODE: one two three","3").code end)
    add("Ambiguous prefixes rejected", "ambiguous_announcement", function() return detect("Code: ONE TWO THREE; Code: FOUR FIVE SIX","3").reason end)
    add("Empty input rejected", "empty_input", function() return detect("   ","auto").reason end)
    add("Missing prefix rejected", "no_prefix", function() return detect("ONE TWO THREE","3").reason end)
    config = oldConfig
    return tests
end

local function destroy()
    if destroyed then return end
    destroyed = true
    disconnectAll()
    if gui then gui:Destroy(); gui = nil end
end

--==============================================================
-- STARTUP
--==============================================================

local existing = playerGui:FindFirstChild(APP_NAME)
if existing then existing:Destroy() end

gui = create("ScreenGui", playerGui, {
    Name = APP_NAME, ResetOnSpawn = false, IgnoreGuiInset = false,
    DisplayOrder = 40, ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})
main = create("Frame", gui, {
    Name = "MainWindow", AnchorPoint = Vector2.new(0.5,0.5),
    Position = UDim2.fromScale(0.5,0.5), Size = UDim2.fromScale(0.94,0.88),
    BackgroundColor3 = palette().Background, BorderSizePixel = 0,
    ClipsDescendants = true,
})
main:SetAttribute("CSRole", "Background"); corner(main, 18); stroke(main, palette().Border)
create("UISizeConstraint", main, { MinSize = Vector2.new(270,350), MaxSize = Vector2.new(1100,780) })

local header = create("Frame", main, { Position = UDim2.new(0,16,0,12), Size = UDim2.new(1,-32,0,58), BackgroundTransparency = 1 })
label(header, "CodeSentry", 20, "Text", { Position = UDim2.new(0,0,0,2), Size = UDim2.new(0.7,0,0,27), Font = Enum.Font.GothamBold })
label(header, "ANNOUNCEMENT CODE DETECTOR  •  v"..VERSION, 9, "Muted", { Position = UDim2.new(0,1,0,31), Size = UDim2.new(0.85,0,0,17), Font = Enum.Font.GothamMedium })
local close = button(header, "CLOSE", destroy, false)
close.AnchorPoint = Vector2.new(1,0); close.Position = UDim2.new(1,0,0,8); close.Size = UDim2.new(0,68,0,30)

local nav = create("Frame", main, { Position = UDim2.new(0,16,0,76), Size = UDim2.new(1,-32,0,38), BackgroundTransparency = 1 })
create("UIListLayout", nav, { FillDirection = Enum.FillDirection.Horizontal, Padding = UDim.new(0,7) })
pageContainer = create("Frame", main, { Position = UDim2.new(0,16,0,124), Size = UDim2.new(1,-32,1,-140), BackgroundTransparency = 1 })
local navButtons = {}
for _, item in ipairs({{"dashboard","DASHBOARD"},{"history","HISTORY"},{"settings","SETTINGS"}}) do
    local b = button(nav, item[2], function() showPage(item[1]) end, item[1] == "dashboard")
    b.Size = UDim2.new(1/3,-5,1,0)
    navButtons[item[1]] = b
end

buildDashboard(newPage("dashboard"))
buildHistory(newPage("history"))
buildSettings(newPage("settings"))
showPage("dashboard")

local tests = runSelfTests()
local passed, failed = 0, 0
for _, result in ipairs(tests) do
    if result.status == "PASS" then passed += 1 else failed += 1 end
end
print(string.format("[CodeSentry] Startup self-test: %d passed, %d failed, %d total", passed, failed, #tests))
for _, result in ipairs(tests) do
    print(string.format("[%s] %s | expected=%s | actual=%s", result.status, result.name, result.expected, result.actual))
end
if failed > 0 then
    warn("[CodeSentry] One or more startup self-tests failed. Review the Output window.")
end

track(gui.Destroying:Connect(function()
    if not destroyed then
        destroyed = true
        disconnectAll()
    end
end))

-- Touch-friendly sizing; no continuous frame loop is used.
local function updateScale()
    if not main or not main.Parent then return end
    local camera = workspace.CurrentCamera
    if not camera then return end
    local viewport = camera.ViewportSize
    local scale = math.clamp(math.min(viewport.X / 420, viewport.Y / 480), 0.72, 1)
    local uiScale = main:FindFirstChildOfClass("UIScale")
    if not uiScale then uiScale = create("UIScale", main, { Scale = scale }) end
    uiScale.Scale = scale
end
updateScale()
local camera = workspace.CurrentCamera
if camera then
    track(camera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale))
end

print("[CodeSentry] Ready. Paste an announcement into the dashboard.")
