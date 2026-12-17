--[[ Tests/wow_stub.lua

A stub WoW client so the addon can be smoke-tested without the game.

Usage:
    lua Tests/wow_stub.lua            # from the addon folder
    lua Tests/wow_stub.lua /path/to/TarballsDadabase

Exit code 0 = all checks passed, 1 = at least one failed.

It loads the files in TOC order, dispatches ADDON_LOADED, drives the slash
commands and a simulated wipe, builds the config panel, and asserts behaviour
that has previously regressed (see CHECKS below).

It is a harness, not a UI test: widget methods the harness does not model
resolve to a callable no-op proxy. Any key that fell back to the proxy is
recorded in frame._proxied and printed at the end, so a typo'd field name
(e.g. a call to a function that was never written) shows up as a proxied key
instead of passing silently.
--]]

local ADDON_DIR = (arg and arg[1]) or "."

-- ============================================================================
-- FrameXML-ish helpers
-- ============================================================================

function string:trim()
    return (self:gsub("^%s+", ""):gsub("%s+$", ""))
end
table.wipe = function(t)
    for k in pairs(t) do t[k] = nil end
end

-- Callable + indexable no-op, so widget chains (slider.Low:SetText) resolve.
local noop
noop = setmetatable({}, {
    __call = function() return noop end,
    __index = function() return noop end,
    __newindex = function() end,
    __tostring = function() return "noop" end,
})

local frames = {}          -- every frame created, for the proxy audit
local eventFrames = {}     -- event name -> { frame, ... }
local timers = {}
local sentMessages = {}
local printLog = {}

local newFrame
do
    local frame_mt = {
        __index = function(f, key)
            f._proxied[key] = true
            return noop
        end,
    }

    newFrame = function(kind, name, parent, template)
        local f = setmetatable({
            kind = kind, name = name, template = template,
            _scripts = {}, _children = {}, _proxied = {},
            _checked = false, _text = "", _value = 0,
            _enabled = true, _shown = false, _multiLine = false,
        }, frame_mt)

        if parent and parent._children then
            table.insert(parent._children, f)
        end
        table.insert(frames, f)

        f.SetScript = function(_, script, fn) f._scripts[script] = fn end
        f.GetScript = function(_, script) return f._scripts[script] end
        f.RegisterEvent = function(_, event)
            eventFrames[event] = eventFrames[event] or {}
            table.insert(eventFrames[event], f)
        end
        f.UnregisterEvent = function() end

        f.Show = function() f._shown = true end
        f.Hide = function() f._shown = false end
        f.IsShown = function() return f._shown end
        f.IsVisible = function() return f._shown end

        f.SetText = function(_, text) f._text = tostring(text) end
        f.GetText = function() return f._text end
        f.SetChecked = function(_, v) f._checked = v and true or false end
        -- WoW's GetChecked returns true/nil, never false.
        f.GetChecked = function() return f._checked or nil end

        f.Enable = function() f._enabled = true end
        f.Disable = function() f._enabled = false end
        f.IsEnabled = function() return f._enabled end

        f.SetValue = function(_, v) f._value = v end
        f.GetValue = function() return f._value end

        f.CreateFontString = function() return newFrame("FontString", nil, f) end
        f.CreateTexture = function() return newFrame("Texture", nil, f) end
        f.SetMultiLine = function(_, v) f._multiLine = v and true or false end

        return f
    end
end

CreateFrame = newFrame
UIParent = newFrame("Frame", "UIParent")
GameTooltip = newFrame("GameTooltip", UIParent)

C_Timer = { After = function(_, fn) table.insert(timers, fn) end }
local function runTimers()
    local pending = timers
    timers = {}
    for _, fn in ipairs(pending) do fn() end
end

local clock = 1000
GetTime = function() return clock end
time = function() return clock end

-- TOC metadata, so code that reads it (Core.lua resolves Dadabase.VERSION from
-- ## Version) behaves like the client instead of silently getting nil back.
local function readTocText()
    local file = io.open(ADDON_DIR .. "/TarballsDadabase.toc", "r")
    if not file then return "" end
    local text = file:read("*a")
    file:close()
    return text
end
local tocText = readTocText()

GetAddOnMetadata = function(_, field)
    local wanted = tostring(field):gsub("^#+%s*", "")
    for line in (tocText .. "\n"):gmatch("##[^\n]*") do
        local key, value = line:match("^##%s*([%w%-]+):%s*(.-)%s*$")
        if key == wanted then return value end
    end
    return nil
end

PlaySound = function() return true end
SendChatMessage = function(message, channel)
    table.insert(sentMessages, { message = message, channel = channel })
end

SlashCmdList = {}
LE_PARTY_CATEGORY_INSTANCE = "instance"

local instanceType = "raid"
IsInInstance = function() return true, instanceType end
IsInRaid = function() return true end
IsInGroup = function() return true end
IsInGuild = function() return true end

SOUNDKIT = {
    LEVEL_UP = 888, READY_CHECK = 8960, RAID_WARNING = 8959,
    ALARM_CLOCK_WARNING_3 = 12867, UI_WORLDQUEST_COMPLETE = 73182,
    IG_CHAT_EMOTE_BUTTON = 567, UI_QUEST_COMPLETE = 878,
    ACHIEVEMENT_MENU_OPEN = 3337, MAP_PING = 3175, LOOT_MONEY_COINS = 120,
    AUCTION_WINDOW_OPEN = 5274, IG_MAINMENU_OPTION_CHECKBOX_OFF = 857,
    IG_MAINMENU_OPTION = 852, UI_ORDERHALL_TALENT_READY_TOAST = 73743,
    RAID_BOSS_EMOTE_WARNING = 44854,
}

UIDropDownMenu_CreateInfo = function() return {} end
UIDropDownMenu_AddButton = function() end
UIDropDownMenu_SetWidth = function() end
UIDropDownMenu_Initialize = function() end
UIDropDownMenu_SetText = function() end

local interfaceOptionsRegistered = 0
Settings = {
    RegisterCanvasLayoutCategory = function(frame, name)
        return { frame = frame, name = name }
    end,
    RegisterAddOnCategory = function()
        interfaceOptionsRegistered = interfaceOptionsRegistered + 1
    end,
    Close = function() end,
}

-- print goes to the log as well as stdout so tests can assert on it.
local realPrint = print
print = function(...)
    local parts = {}
    for i = 1, select("#", ...) do
        parts[#parts + 1] = tostring(select(i, ...))
    end
    local line = table.concat(parts, " ")
    table.insert(printLog, line)
    realPrint(line)
end

-- ============================================================================
-- Harness utilities
-- ============================================================================

local checks = { passed = 0, failed = 0 }

local function check(name, ok, detail)
    if ok then
        checks.passed = checks.passed + 1
        realPrint("  PASS  " .. name)
    else
        checks.failed = checks.failed + 1
        realPrint("  FAIL  " .. name .. (detail and ("  -- " .. tostring(detail)) or ""))
    end
end

local function dispatch(event, ...)
    local errors = {}
    for _, f in ipairs(eventFrames[event] or {}) do
        local handler = f:GetScript("OnEvent")
        if handler then
            local ok, err = pcall(handler, f, event, ...)
            if not ok then errors[#errors + 1] = tostring(err) end
        end
    end
    return errors
end

local function callSlash(msg)
    return pcall(SlashCmdList["TARBALLSDADABASE"], msg)
end

-- Depth-first search over a frame's descendants.
local function findFrame(root, predicate)
    for _, child in ipairs(root._children or {}) do
        if predicate(child) then return child end
        local found = findFrame(child, predicate)
        if found then return found end
    end
end

local function findButton(root, label)
    return findFrame(root, function(f)
        return f.kind == "Button" and f._text == label
    end)
end

local function findCheckButton(root, label)
    return findFrame(root, function(f)
        return f.kind == "CheckButton" and f.text and f.text._text == label
    end)
end

local function findMultiLineEditBox(root)
    return findFrame(root, function(f)
        return f.kind == "EditBox" and f._multiLine
    end)
end

local function lastPrintContaining(needle)
    for i = #printLog, 1, -1 do
        if printLog[i]:find(needle, 1, true) then return printLog[i] end
    end
end

-- ============================================================================
-- Load the addon in TOC order
-- ============================================================================

local function readTocFiles()
    if tocText == "" then return nil, "cannot open " .. ADDON_DIR .. "/TarballsDadabase.toc" end
    local files = {}
    for rawLine in (tocText .. "\n"):gmatch("[^\n]*") do
        local line = rawLine:gsub("^%s+", ""):gsub("%s+$", ""):gsub("\\", "/")
        if line ~= "" and not line:match("^##") and line:match("%.lua$") then
            table.insert(files, line)
        end
    end
    return files
end

realPrint("== Loading addon from " .. ADDON_DIR .. " ==")
local files, tocErr = readTocFiles()
if not files then
    realPrint("FATAL: " .. tostring(tocErr))
    os.exit(1)
end

local loadErrors = {}
for _, file in ipairs(files) do
    local chunk, err = loadfile(ADDON_DIR .. "/" .. file)
    if not chunk then
        table.insert(loadErrors, file .. ": " .. tostring(err))
    else
        local ok, runErr = pcall(chunk, "TarballsDadabase")
        if not ok then table.insert(loadErrors, file .. ": " .. tostring(runErr)) end
    end
end

realPrint("== Checks ==")

-- CHECKS (each one has caught a real regression at some point):
--  1. every file loads and ADDON_LOADED completes without a Lua error
--  2. the start-up content message and the Interface Options entry both happen
--  3. a wipe sends exactly one message, and the cooldown blocks the next wipe
--  4. duplicate editor lines collapse on save (they used to be stored, counted
--     and picked N times)
--  5. /dadabase status lists modules in registration order (pairs over a
--     string-keyed table has no defined order, so the rows reshuffled)
--  6. Save/Reset are not force-disabled while the editor holds unsaved edits
--  7. the config panel builds one tab per About/Settings + registered content tab

check("all files load", #loadErrors == 0, table.concat(loadErrors, "; "))

local eventErrors = dispatch("ADDON_LOADED", "TarballsDadabase")
runTimers()
check("ADDON_LOADED completes without error", #eventErrors == 0, table.concat(eventErrors, "; "))

check("start-up message printed",
    lastPrintContaining("loaded:") ~= nil,
    "no 'loaded:' line (a Lua error in ADDON_LOADED aborts the rest of the handler)")
check("Interface Options category registered",
    interfaceOptionsRegistered == 1, "got " .. interfaceOptionsRegistered)

-- The TOC's ## Version is the one true version string (it is what release files are
-- named after and what update managers compare), so the runtime string must match it.
check("Dadabase.VERSION comes from the TOC ## Version",
    Dadabase.VERSION == GetAddOnMetadata("TarballsDadabase", "## Version"),
    "runtime=" .. tostring(Dadabase.VERSION) .. " toc=" .. tostring(GetAddOnMetadata("TarballsDadabase", "## Version")))

-- Each module describes itself in the start-up message; a module without its own
-- vocabulary silently falls back to "items"/"entries", which is a wording regression.
local Manager = Dadabase.DatabaseManager
-- One draw per attempt: drawing inside the search loop would compare each pool
-- entry against a different random pick, and the check would fail at random.
local function descriptorInPool(moduleId)
    local module = Manager.modules[moduleId]
    if not module or not module.descriptors then return false end
    local drawn = Manager:GetRandomDescriptor(moduleId)
    for _, name in ipairs(module.descriptors) do
        if name == drawn then return true end
    end
    return false
end
for _, moduleId in ipairs({ "dadjokes", "warcraftjokes", "demotivational", "guildquotes" }) do
    -- Draw several times: one draw could match by luck only if the pools overlapped.
    local matched = true
    for _ = 1, 5 do matched = matched and descriptorInPool(moduleId) end
    check("'" .. moduleId .. "' describes itself with its own vocabulary", matched)
end

-- Per-module settings must not alias the module file's literal defaultSettings,
-- or toggling a checkbox would mutate the shipped defaults for the session.
local dadjokesDB = TarballsDadabaseDB.modules.dadjokes
check("saved groups are not the module's default table",
    dadjokesDB.groups ~= Manager.modules.dadjokes.defaultSettings.groups)

-- Wipe trigger + cooldown
dispatch("ENCOUNTER_START", 1, "Test Boss")
clock = clock + 60
dispatch("ENCOUNTER_END", 1, "Test Boss", 1, 25, 0)
runTimers()
check("wipe sends one chat message", #sentMessages == 1, "got " .. #sentMessages)
check("wipe message goes to instance chat",
    sentMessages[1] and sentMessages[1].channel == "INSTANCE_CHAT",
    sentMessages[1] and sentMessages[1].channel)

dispatch("ENCOUNTER_START", 1, "Test Boss")
dispatch("ENCOUNTER_END", 1, "Test Boss", 1, 25, 0)
runTimers()
check("cooldown suppresses the next wipe", #sentMessages == 1, "got " .. #sentMessages)

-- A wipe the client reports as `false` instead of `0` must still trigger. The
-- encoding has moved between client versions, and getting it wrong is invisible to
-- users (the addon simply never fires) -- so it is asserted, not assumed.
clock = clock + 60
dispatch("ENCOUNTER_START", 1, "Test Boss")
dispatch("ENCOUNTER_END", 1, "Test Boss", 1, 25, false)
runTimers()
check("wipe reported as false still sends", #sentMessages == 2, "got " .. #sentMessages)

-- Manual command
clock = clock + 60
local okManual, errManual = callSlash("say")
check("/dadabase say sends without error", okManual, errManual)

-- Duplicate content collapse
Manager:RegisterModule("harness", {
    name = "Harness",
    defaultContent = { "default line" },
    dbVersion = 1,
    defaultSettings = { enabled = true, groups = { raid = true, party = true } },
})
Manager:Initialize()
Manager:SetEffectiveContent("harness", { "default line", "custom line", "custom line", "custom line" })
local effective = Manager:GetEffectiveContent("harness")
check("duplicate lines collapse on save", #effective == 2, "got " .. #effective)
Manager:SetEffectiveContent("harness", { "default line" })
check("removing every custom line works", #Manager:GetEffectiveContent("harness") == 1)
Manager:SetModuleEnabled("harness", false)

-- Status lists modules in registration order
local function statusModuleNames()
    local start = #printLog
    callSlash("status")
    local names = {}
    for i = start + 1, #printLog do
        local name = printLog[i]:match("^  %[(.-)%]")
        if name then names[#names + 1] = name end
    end
    return names
end
local printedOrder = statusModuleNames()
local expectedOrder = {}
for _, entry in ipairs(Manager:OrderedModules()) do
    expectedOrder[#expectedOrder + 1] = entry.module.name
end
check("/dadabase status lists modules in registration order",
    table.concat(printedOrder, ", ") == table.concat(expectedOrder, ", "),
    table.concat(printedOrder, ", ") .. " vs " .. table.concat(expectedOrder, ", "))

-- Config panel
local okPanel, errPanel = callSlash("")
check("config panel opens without error", okPanel, errPanel)
local panel = Dadabase.Config.frame
check("panel has About + Settings + one tab per registered content tab",
    panel and panel.tabs and #panel.tabs == 2 + #Dadabase.Config.moduleTabs,
    panel and panel.tabs and ("got " .. #panel.tabs))

-- Save/Reset gating: content editing is independent of trigger state, so a
-- refresh (panel reopen, /dadabase on|off) must not gray out Save while the
-- editor still holds unsaved text.
local container = newFrame("Frame", "HarnessModuleTab")
TarballsDadabaseDB.modules.guildquotes.enabled = false
Dadabase.Config:BuildModuleContent(container, "guildquotes")

local saveBtn = findButton(container, "Save Changes")
local resetBtn = findButton(container, "Reset to Defaults")
local editBox = findMultiLineEditBox(container)
local raidCheckbox = findCheckButton(container, "Raids (includes LFR)")

check("module tab builds save/reset/editor",
    saveBtn and resetBtn and editBox and raidCheckbox,
    "widget lookup failed")

if saveBtn and editBox then
    check("save starts disabled (nothing edited)", not saveBtn:IsEnabled())
    check("trigger checkboxes are disabled for a disabled module", not raidCheckbox:IsEnabled())

    editBox:SetText("a brand new quote")
    local onTextChanged = editBox:GetScript("OnTextChanged")
    onTextChanged(editBox, true)
    check("typing enables save", saveBtn:IsEnabled())

    container.SyncFromDB()
    check("refresh keeps save enabled while edits are unsaved", saveBtn:IsEnabled(),
        "SyncFromDB/RefreshControls force-disabled Save even though the editor was dirty")

    -- The Save path end to end: WoW formatting codes stripped, blank lines dropped,
    -- duplicates collapsed, over-length lines skipped -- and all of it committed while
    -- the module is disabled, which has to stay possible (Guild Quotes ships empty).
    TarballsDadabaseDB.modules.guildquotes.enabled = false
    editBox:SetText("plain quote\nquoted |cff00ff00text|r here\n   \n"
        .. string.rep("x", 250) .. "\nplain quote")
    local saveClick = saveBtn:GetScript("OnClick")
    if saveClick then saveClick(saveBtn) end
    local stored = Manager:GetEffectiveContent("guildquotes")
    local storedText = table.concat(stored, " | ")
    check("Save stores sanitized, deduped, length-checked content",
        #stored == 2 and stored[1] == "plain quote" and stored[2] == "quoted text here",
        "got [" .. #stored .. "] " .. storedText)
end

-- Content integrity: modules own their word pools, and the 0.6.3 relocation of
-- WoW-adjacent puns out of Dad Jokes has to preserve content and carry deletions.
local function containsContent(list, value)
    for _, entry in ipairs(list) do
        if entry == value then return true end
        if type(entry) == "table" and entry.text == value then return true end
    end
    return false
end

local function countContent(list, value)
    local count = 0
    for _, entry in ipairs(list) do
        if entry == value then count = count + 1 end
    end
    return count
end

local allHavePools = true
for _, entry in ipairs(Manager:OrderedModules()) do
    -- guildquotes quotes live in the player's guild, and "harness" is this file's fixture.
    if entry.module.id ~= "guildquotes" and entry.module.id ~= "harness" then
        local pool = entry.module.descriptors
        if not pool or #pool == 0 then allHavePools = false end
    end
end
check("every content module registers its own word pools", allHavePools)

local dadjokesDefaults = Manager.modules.dadjokes.defaultContent
local warcraftDefaults = Manager.modules.warcraftjokes.defaultContent
check("the joke move preserved the combined content count (was 923 + 84)",
    #dadjokesDefaults + #warcraftDefaults == 1007,
    "got " .. #dadjokesDefaults .. " + " .. #warcraftDefaults)
local movedJoke = "What do you call a dwarf signaling hello? A microwave"
check("a moved joke left the Dad Jokes defaults", not containsContent(dadjokesDefaults, movedJoke))
check("a moved joke is in the Warcraft Jokes defaults", containsContent(warcraftDefaults, movedJoke))

-- A profile from before the move that had deleted one of the moved lines: the deletion
-- follows the line (userDeletions is a flat array of strings), and re-running must not
-- double it up or resurrect it in the source.
local dadProfile = TarballsDadabaseDB.modules.dadjokes
table.insert(dadProfile.userDeletions, movedJoke)
TarballsDadabaseDB.migrations["dadjokes->warcraftjokes@0.6.3"] = nil
Dadabase.Migrations:Run()
local wcjDeletions = TarballsDadabaseDB.modules.warcraftjokes.userDeletions
check("the joke move carries the user's deletion with it",
    countContent(wcjDeletions, movedJoke) == 1,
    "count " .. countContent(wcjDeletions, movedJoke))
check("the joke move prunes the stale deletion out of the source",
    not containsContent(dadProfile.userDeletions, movedJoke))
check("a moved line the user deleted stays out of its new database",
    not containsContent(Manager:GetEffectiveContent("warcraftjokes"), movedJoke))

local carriedBefore = countContent(wcjDeletions, movedJoke)
Dadabase.Migrations:Run()
check("re-running migrations is idempotent",
    countContent(wcjDeletions, movedJoke) == carriedBefore
        and not containsContent(dadProfile.userDeletions, movedJoke),
    "carried " .. carriedBefore .. ", now " .. countContent(wcjDeletions, movedJoke))
-- Byte truncation must never split a multi-byte character: a mangled tail is what the
-- raid sees, and SetMaxLetters only guards the editor, not defaults or SavedVariables.
local function isWholeUtf8(text)
    local i, n = 1, #text
    while i <= n do
        local b = text:byte(i)
        local len
        if b >= 240 then len = 4 elseif b >= 224 then len = 3 elseif b >= 192 then len = 2 else len = 1 end
        if i + len - 1 > n then return false end
        for j = 1, len - 1 do
            local c = text:byte(i + j)
            if c < 128 or c >= 192 then return false end
        end
        i = i + len
    end
    return true
end

local truncationDetail = {}
for _, case in ipairs({
    { text = "héllo wörld", maxLen = 1 }, { text = "héllo wörld", maxLen = 2 },
    { text = "héllo wörld", maxLen = 3 }, { text = "héllo wörld", maxLen = 7 },
    { text = "a 😀 😀 b", maxLen = 4 }, { text = "a 😀 😀 b", maxLen = 5 },
    { text = "a 😀 😀 b", maxLen = 8 }, { text = "日本語", maxLen = 4 },
    { text = "日本語", maxLen = 7 },
}) do
    local out = Manager:TruncateToBytes(case.text, case.maxLen)
    if #out > case.maxLen or not isWholeUtf8(out) then
        truncationDetail[#truncationDetail + 1] = string.format("maxLen %d -> %d bytes", case.maxLen, #out)
    end
end
check("byte truncation never splits a UTF-8 character", #truncationDetail == 0,
    table.concat(truncationDetail, "; "))

-- A module's prefix plus its own longest line must fit one chat message: the client cuts
-- anything longer, and a joke that stops mid-punchline is the only symptom. Driven through
-- the real trigger path, because prefix templates are private to Config.lua (see O-3).
local longestByModule = {}
for _, entry in ipairs(Manager:OrderedModules()) do
    -- Shipped defaults only: this is about the content we package, and it skips both
    -- guildquotes (nothing to ship) and this file's "harness" fixture.
    if entry.module.id ~= "harness" then
        local longest = ""
        for _, line in ipairs(entry.module.defaultContent) do
            if #line > #longest then longest = line end
        end
        if #longest > 0 then
            longestByModule[#longestByModule + 1] = { id = entry.module.id, line = longest }
        end
    end
end

-- Same thing as an invariant on the reservation the content editor makes: the cap it
-- leaves for a line has to cover the longest prefix any module can actually produce,
-- including a max-length custom prefix (plus the space GetContentPrefix appends).
local longestShipped = 0
for _, case in ipairs(longestByModule) do
    if #case.line > longestShipped then longestShipped = #case.line end
end
check("the reserved prefix leaves room for the longest content line",
    Dadabase.MAX_PREFIX_LENGTH + longestShipped <= Dadabase.MAX_CHAT_MESSAGE_LENGTH,
    Dadabase.MAX_PREFIX_LENGTH .. " + " .. longestShipped)
check("the reserved prefix also covers a max-length custom prefix",
    Dadabase.MAX_PREFIX_LENGTH >= Dadabase.MAX_CUSTOM_PREFIX_LENGTH + 1,
    "reserved " .. Dadabase.MAX_PREFIX_LENGTH .. ", needs " .. (Dadabase.MAX_CUSTOM_PREFIX_LENGTH + 1))

local function restoreDefaults(moduleId)
    local moduleDB = Manager:GetModuleSettings(moduleId)
    moduleDB.userAdditions = {}
    moduleDB.userDeletions = {}
    Manager:InvalidateCache(moduleId)
end

local savedCooldown = TarballsDadabaseDB.cooldown
TarballsDadabaseDB.cooldown = 0
local overflow = {}
for _, case in ipairs(longestByModule) do
    clock = clock + 10   -- /dadabase say is rate limited; step past it before each send
    Manager:SetAllModulesEnabled(false)
    Manager:SetModuleEnabled(case.id, true)
    restoreDefaults(case.id)
    Manager:SetEffectiveContent(case.id, { case.line })
    local before = #sentMessages
    -- /dadabase say goes through the same BuildMessage path as a wipe trigger, but
    -- ignores trigger groups, so each module can be exercised on its own.
    local okSend, sendErr = callSlash("say")
    local sent = sentMessages[#sentMessages]
    if not okSend then
        overflow[#overflow + 1] = case.id .. " errored: " .. tostring(sendErr)
    elseif #sentMessages == before or not sent then
        overflow[#overflow + 1] = case.id .. " sent nothing"
    elseif #sent.message > Dadabase.MAX_CHAT_MESSAGE_LENGTH then
        overflow[#overflow + 1] = case.id .. " sent " .. #sent.message .. " bytes"
    end
    restoreDefaults(case.id)
end
Manager:SetAllModulesEnabled(true)
TarballsDadabaseDB.cooldown = savedCooldown
check("each module's prefix plus its longest line fits one chat message",
    #overflow == 0, table.concat(overflow, "; "))

-- Slash commands. Help is generated from the command registry, so a sub-command
-- that exists must appear in help, and one that does not must say so rather than
-- fall through to a silent no-op. Run last: `on`/`off` touch every module.
callSlash("help")
callSlash("definitely-not-a-command")
check("unknown sub-command is reported as unknown",
    lastPrintContaining("Unknown sub-command: definitely-not-a-command") ~= nil)
for _, name in ipairs({ "help", "version", "on", "off", "debug", "cooldown", "say", "guild", "status" }) do
    check("help lists /dadabase " .. name, lastPrintContaining("/dadabase " .. name) ~= nil)
end

callSlash("cooldown 5")
check("/dadabase cooldown 5 applies", TarballsDadabaseDB.cooldown == 5,
    "got " .. tostring(TarballsDadabaseDB.cooldown))
callSlash("cooldown banana")
check("a non-numeric cooldown is rejected without changing the setting",
    TarballsDadabaseDB.cooldown == 5, "got " .. tostring(TarballsDadabaseDB.cooldown))
callSlash("cooldown 9999")
check("cooldown is capped at 600", TarballsDadabaseDB.cooldown == 600,
    "got " .. tostring(TarballsDadabaseDB.cooldown))

callSlash("off")
local anyEnabled = false
for _, moduleId in ipairs(Manager.moduleOrder) do
    anyEnabled = anyEnabled or TarballsDadabaseDB.modules[moduleId].enabled
end
check("/dadabase off disables every module", not anyEnabled)
callSlash("on")
local allEnabled = true
for _, moduleId in ipairs(Manager.moduleOrder) do
    allEnabled = allEnabled and TarballsDadabaseDB.modules[moduleId].enabled
end
check("/dadabase on enables every module", allEnabled)

-- Saying guild things while not in a guild must degrade, not error.
local okGuild, guildErr = callSlash("guild")
check("a guild say degrades quietly when not in a guild", okGuild, guildErr)

-- Leaving the world mid-fight must clear the encounter flag (observable through
-- /dadabase status, since the flag is a Core-local) but keep the saved profile.
dispatch("ENCOUNTER_START", 2, "Leaving Mid Fight")
callSlash("status")
check("status reports an active encounter",
    lastPrintContaining("In encounter: true") ~= nil)
dispatch("PLAYER_LEAVING_WORLD")
callSlash("status")
check("PLAYER_LEAVING_WORLD clears the encounter flag",
    lastPrintContaining("In encounter: false") ~= nil)
check("PLAYER_LEAVING_WORLD keeps the saved profile",
    TarballsDadabaseDB ~= nil and TarballsDadabaseDB.modules ~= nil
        and TarballsDadabaseDB.modules.dadjokes ~= nil)

-- A client without the Settings API (older builds, some private servers) must not error
-- when ADDON_LOADED registers interface options. RegisterInterfaceOptions guards for
-- this and becomes a silent no-op; the addon still works via /dadabase and its triggers.
local registeredBefore = interfaceOptionsRegistered
local savedSettings = Settings
Settings = nil
local okNoSettings, noSettingsErr = pcall(Dadabase.Config.RegisterInterfaceOptions, Dadabase.Config)
Settings = savedSettings
check("RegisterInterfaceOptions is a no-op without the Settings API",
    okNoSettings and interfaceOptionsRegistered == registeredBefore,
    noSettingsErr)

-- Proxy audit: every key that resolved to the no-op proxy. These should all be
-- real FrameXML methods; anything else is a field the addon never defined.
local proxied = {}
for _, f in ipairs(frames) do
    for key in pairs(f._proxied) do proxied[key] = true end
end
local keys = {}
for key in pairs(proxied) do keys[#keys + 1] = key end
table.sort(keys)
realPrint("== proxied widget keys (" .. #keys .. ") ==")
realPrint("  " .. table.concat(keys, ", "))

realPrint("== passed " .. checks.passed .. ", failed " .. checks.failed .. " ==")
os.exit(checks.failed == 0 and 0 or 1)
