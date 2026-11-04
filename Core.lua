-- Core.lua - Addon entry point.
--
-- Owns: account-wide saved-variable defaults, event handling, the trigger
-- pipeline (event -> content -> chat), and slash commands. Content data lives in
-- Modules/*, persistence and content selection in Database.lua, one-time
-- SavedVariables migrations in Migrations.lua, and all UI in Config.lua.

local ADDON_NAME = ...
Dadabase = Dadabase or {}

local Manager = Dadabase.DatabaseManager  -- Database.lua loads first (see the TOC)

-- The TOC's ## Version is the single source of truth: it is what the packaging
-- pipeline names release files after, and what CurseForge/WowUp compare against
-- the hosted release when they decide an update is available. Reading it at load
-- keeps the runtime string from drifting away from the published one.
-- C_AddOns is the 11.x+ namespace; the bare global covers older clients.
local GetAddOnMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
Dadabase.VERSION = (GetAddOnMetadata and GetAddOnMetadata(ADDON_NAME, "## Version")) or "unknown"

-- The chat limit lives in Database.lua so the content editor's per-line cap can be
-- derived from the longest generated prefix instead of being hardcoded twice.
local MAX_CHAT_MESSAGE_LENGTH = Dadabase.MAX_CHAT_MESSAGE_LENGTH

local DEFAULT_COOLDOWN = 10   -- seconds between automatic triggers
local MANUAL_COOLDOWN = 3     -- seconds between manual /dadabase say|guild
-- Long enough to reliably leave the protected frame that fired the event; 0.1s was
-- not enough for party and raid wipes (ADDON_ACTION_FORBIDDEN).
local SEND_TIMER_DELAY = 0.5

-- ENCOUNTER_END also fires for outdoor and world encounters, so only wipes in
-- these instance types trigger content. Deliberate scope, documented in the README;
-- widening it is a product decision, not a bug (CODE_REVIEW-2026-07.md, O-10).
local TRIGGER_INSTANCE_TYPES = { party = true, raid = true, scenario = true }

-- ============================================================================
-- Frame / State
-- ============================================================================

local frame = CreateFrame("Frame")
local encounterActive = false
local lastContentTime = 0
local pendingMessage = false
local lastManualCommandTime = 0

-- ============================================================================
-- Saved Variables (account-wide settings)
-- ============================================================================

-- Defaults are applied at load rather than in ADDON_LOADED: SavedVariables are
-- restored before the addon's files run, so every file can rely on these fields
-- existing as soon as it loads. Per-module defaults are seeded separately by
-- DatabaseManager:Initialize(), which has to wait for every module file to have
-- registered itself.
TarballsDadabaseDB = TarballsDadabaseDB or {}

local SETTING_DEFAULTS = {
    cooldown = DEFAULT_COOLDOWN,
    debug = false,
    globalEnabled = true,
    soundEnabled = false,
    soundEffect = Dadabase.DefaultSound,  -- resolved from SOUNDKIT in Database.lua
    stats = {},                           -- moduleId -> times told
}

for key, default in pairs(SETTING_DEFAULTS) do
    if TarballsDadabaseDB[key] == nil then
        TarballsDadabaseDB[key] = default
    end
end

-- ============================================================================
-- Utilities
-- ============================================================================

-- Note on cost: Lua evaluates a call's arguments before the call, so a DebugPrint
-- argument is built even when debug is off. Plain concatenation is fine here (the
-- only callers are login and wipe paths); never put a table-building call in one.
local function DebugPrint(...)
    if TarballsDadabaseDB.debug then
        print(...)
    end
end

-- Returns the content group (used for module filtering) and the chat type to send
-- to. Shared by the automatic trigger and the manual commands so the
-- instance/raid/party branch exists once. chatType is nil when not in a group.
local function GetCurrentGroup()
    -- Check if in instance group first (LFR, LFD, Ritual Sites, etc.)
    if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
        -- Distinguish LFR (raid) from LFG (party/scenario) by checking raid status
        if IsInRaid() then
            return "raid", "INSTANCE_CHAT"
        end
        return "party", "INSTANCE_CHAT"
    elseif IsInRaid() then
        return "raid", "RAID"
    elseif IsInGroup() then
        return "party", "PARTY"
    end
    return nil, nil
end

-- Prefix + content, validated against the single-message chat limit.
-- Returns the message and whether it had to be truncated.
local function BuildMessage(moduleId, content)
    local message = Manager:GetContentPrefix(moduleId) .. content
    if #message > MAX_CHAT_MESSAGE_LENGTH then
        -- UTF-8 safe, so we never split a multibyte glyph
        return Manager:TruncateToBytes(message, MAX_CHAT_MESSAGE_LENGTH), true
    end
    return message, false
end

local function RecordUsage(moduleId)
    TarballsDadabaseDB.stats[moduleId] = (TarballsDadabaseDB.stats[moduleId] or 0) + 1
end

local function PlaySelectedSound()
    if not TarballsDadabaseDB.soundEnabled or not TarballsDadabaseDB.soundEffect then
        return
    end
    local success, err = pcall(PlaySound, TarballsDadabaseDB.soundEffect)
    if not success then
        DebugPrint("Failed to play sound: " .. tostring(err))
    end
end

local function SendContent(message, chatType)
    if pendingMessage then
        DebugPrint("Message already pending, skipping")
        return
    end

    pendingMessage = true
    DebugPrint("Sending content to " .. (chatType or "local") .. " (" .. #message .. " bytes)")

    -- Delay message to avoid protected context (ADDON_ACTION_FORBIDDEN)
    C_Timer.After(SEND_TIMER_DELAY, function()
        -- pcall so a failed send still clears the flag: an unprotected error here
        -- would leave pendingMessage set until PLAYER_LEAVING_WORLD and silently
        -- swallow every later trigger.
        local success, err = pcall(function()
            if chatType then
                SendChatMessage(message, chatType)
            else
                -- Defensive fallback: the automatic path always has a group, so chatType
                -- is set. Kept so a nil chat type can never silently drop the message.
                print(message)
            end
        end)
        if not success then
            DebugPrint("Send failed: " .. tostring(err))
        end
        pendingMessage = false
    end)
end

local function TriggerContent()
    DebugPrint("TriggerContent called")

    -- Check if globally enabled
    if not TarballsDadabaseDB.globalEnabled then
        DebugPrint("  BLOCKED: Addon globally disabled")
        return
    end

    -- Check cooldown
    local now = GetTime()
    local timeSinceLastContent = now - lastContentTime
    DebugPrint("  Time since last: " .. timeSinceLastContent .. " (cooldown: " .. TarballsDadabaseDB.cooldown .. ")")

    if timeSinceLastContent < TarballsDadabaseDB.cooldown then
        DebugPrint("  BLOCKED: Still on cooldown")
        return
    end

    -- Get current group
    local group, chatType = GetCurrentGroup()

    -- Require a group for all automatic triggers
    if not group then
        DebugPrint("  BLOCKED: Not in a group")
        return
    end

    -- Get random content from database matching trigger and group
    local content, moduleId = Manager:GetRandomContent(group)

    if content then
        lastContentTime = now

        local message, truncated = BuildMessage(moduleId, content)
        if truncated then
            DebugPrint("Message truncated to " .. MAX_CHAT_MESSAGE_LENGTH .. " bytes")
        end

        SendContent(message, chatType)
        RecordUsage(moduleId)
        PlaySelectedSound()
    else
        DebugPrint("  BLOCKED: No matching content found")
    end
end

-- ============================================================================
-- Event Handling
-- ============================================================================

-- One handler per event, dispatched by name. Registration is derived from the
-- table, so an event cannot be handled without being registered (or the other way
-- round), and named handlers produce readable stack traces.
-- Handlers keep the FrameXML (self, event, ...) signature; dropping `event` from a
-- signature shifts every later argument by one, which reads as a silent no-op
-- rather than an error.
local handlers = {}

function handlers.ADDON_LOADED(_, event, addonName)
    if addonName ~= ADDON_NAME then
        return
    end

    -- No math.randomseed here on purpose. The client already seeds the Lua RNG, and
    -- every addon in the session shares that one stream: reseeding from time() at
    -- load time makes two players who load in the same second draw the same joke
    -- sequence, which is the opposite of what it looks like it does.

    -- Initialize database
    Manager:Initialize()

    -- Register with interface options. Module tabs need no explicit build:
    -- Config.moduleTabs is populated by each module file at load time, and
    -- CreateConfigPanel turns them into widgets on first Show(), which always
    -- happens after Initialize() has seeded the per-module defaults.
    if Dadabase.Config then
        Dadabase.Config:RegisterInterfaceOptions()
    end

    -- Print load message. Empty databases are omitted so a fresh install
    -- (Guild Quotes unpopulated) does not advertise "0 pearls of wisdom".
    local summary = Manager:GetContentSummary()
    if #summary == 0 then
        print("Tarball's Dadabase v" .. Dadabase.VERSION .. " loaded: no content yet. Type /dadabase to configure.")
    else
        local parts = {}
        for _, entry in ipairs(summary) do
            parts[#parts + 1] = entry.count .. " " .. Manager:GetRandomDescriptor(entry.moduleId)
        end
        print("Tarball's Dadabase v" .. Dadabase.VERSION .. " loaded: " .. table.concat(parts, ", ") .. ". Type /dadabase to configure.")
    end

    if TarballsDadabaseDB.debug then
        DebugPrint("Dadabase ADDON_LOADED")
        for _, entry in ipairs(summary) do
            DebugPrint("  " .. entry.name .. ": " .. entry.count)
        end
        DebugPrint("  Total content: " .. Manager:GetTotalContentCount())
        DebugPrint("  Cooldown: " .. TarballsDadabaseDB.cooldown)
    end
end

function handlers.ENCOUNTER_START(_, event, encounterID, encounterName)
    encounterActive = true
    DebugPrint("=== ENCOUNTER_START ===")
    DebugPrint("  ID: " .. tostring(encounterID))
    DebugPrint("  Name: " .. tostring(encounterName))
end

function handlers.ENCOUNTER_END(_, event, encounterID, encounterName, difficultyID, groupSize, success)
    DebugPrint("=== ENCOUNTER_END ===")
    DebugPrint("  Success: " .. tostring(success) .. " (0/false=wipe, 1/true=kill)")

    local _, instanceType = IsInInstance()
    if not TRIGGER_INSTANCE_TYPES[instanceType] then
        DebugPrint("  SKIPPED: Not in party, raid, or scenario instance (" .. tostring(instanceType) .. ")")
        encounterActive = false
        return
    end

    -- Accept both encodings of "we lost": the client has historically passed 0/1,
    -- but a false here must not silently mean "never trigger again".
    local wiped = (success == 0 or success == false)

    if encounterActive and wiped then
        DebugPrint("  WIPE DETECTED: Triggering content")
        TriggerContent()
    end

    encounterActive = false
end

function handlers.PLAYER_LEAVING_WORLD()
    -- Reset encounter state on zone transitions (handles disconnect/leave mid-fight).
    -- Also clear pendingMessage for symmetry: a pending send timer that has not yet
    -- fired would otherwise leave the flag set across the zone boundary until it does.
    encounterActive = false
    pendingMessage = false
end

for event in pairs(handlers) do
    frame:RegisterEvent(event)
end

frame:SetScript("OnEvent", function(self, event, ...)
    local handler = handlers[event]
    if handler then
        handler(self, event, ...)
    end
end)

-- ============================================================================
-- Manual Content Commands
-- ============================================================================

-- Manual commands (/dadabase say|guild) intentionally use a send path independent
-- of the automatic wipe trigger: they send synchronously (to avoid taint from a
-- timer) and gate only on their own MANUAL_COOLDOWN, deliberately NOT sharing the
-- automatic path's lastContentTime cooldown or pendingMessage flag. A user
-- explicitly invoking a command should not be blocked by automatic state.
local function SendManualContent(chatChannel)
    -- Check if globally enabled
    if not TarballsDadabaseDB.globalEnabled then
        print("Tarball's Dadabase is globally disabled. Enable it in /dadabase config.")
        return
    end

    -- Rate limiting for manual commands
    local now = GetTime()
    if now - lastManualCommandTime < MANUAL_COOLDOWN then
        print("Please wait " .. math.ceil(MANUAL_COOLDOWN - (now - lastManualCommandTime)) .. " second(s) before using this command again.")
        return
    end

    local content, moduleId = Manager:GetRandomContent(nil, true)
    if not content or not moduleId then
        print("No content available. Enable at least one module in /dadabase config.")
        return
    end

    local message, truncated = BuildMessage(moduleId, content)
    if truncated then
        print("Warning: Message too long, truncated to " .. MAX_CHAT_MESSAGE_LENGTH .. " bytes")
    end

    -- Commit the cooldown only once we are about to send, so a "no content"
    -- early return does not consume the window.
    lastManualCommandTime = now

    -- Send directly without timers to avoid taint
    local success, err = pcall(SendChatMessage, message, chatChannel)
    if not success then
        print("Tarball's Dadabase: sending failed - " .. tostring(err))
        return
    end

    RecordUsage(moduleId)
end

-- ============================================================================
-- Slash Commands
-- ============================================================================

SLASH_TARBALLSDADABASE1 = "/dadabase"

-- Command registry: the help text is generated from these entries, so it cannot
-- drift from the commands that actually exist (it used to be a second, hand-listed
-- block of prints). `name` is the sub-command matched; `usage` is what help shows;
-- `run(args)` receives the rest of the line. Forward-declared so the `help` entry
-- below can name the printer that is defined after the table.
local PrintHelp

local commands = {
    {
        name = "help",
        help = "Show this list",
        run = function() PrintHelp() end,
    },
    {
        name = "version",
        help = "Display the version in use",
        run = function()
            print("Tarball's Dadabase version " .. Dadabase.VERSION)
        end,
    },
    {
        name = "on",
        help = "Enable all modules",
        run = function()
            Manager:SetAllModulesEnabled(true)
            print("Tarball's Dadabase enabled (all modules).")
            if Dadabase.Config then Dadabase.Config:Refresh() end
        end,
    },
    {
        name = "off",
        help = "Disable all modules",
        run = function()
            Manager:SetAllModulesEnabled(false)
            print("Tarball's Dadabase disabled (all modules).")
            if Dadabase.Config then Dadabase.Config:Refresh() end
        end,
    },
    {
        name = "debug",
        help = "Toggle debug output",
        run = function()
            TarballsDadabaseDB.debug = not TarballsDadabaseDB.debug
            print("Tarball's Dadabase debug mode " .. (TarballsDadabaseDB.debug and "enabled" or "disabled") .. ".")
        end,
    },
    {
        name = "cooldown",
        usage = "cooldown <seconds>",
        help = "Set the global cooldown between automatic messages (0-600)",
        run = function(args)
            local digits = args:match("^%s*(%d+)%s*$")
            if not digits then
                print("Usage: /dadabase cooldown <seconds> (0-600)")
                return
            end
            TarballsDadabaseDB.cooldown = math.min(tonumber(digits), 600)
            print("Tarball's Dadabase cooldown set to " .. TarballsDadabaseDB.cooldown .. " seconds.")
            if Dadabase.Config then Dadabase.Config:Refresh() end
        end,
    },
    {
        name = "say",
        help = "Send content to party/raid/instance/say",
        run = function()
            local _, chatType = GetCurrentGroup()
            SendManualContent(chatType or "SAY")
        end,
    },
    {
        name = "guild",
        help = "Send content to guild chat",
        run = function()
            if not IsInGuild() then
                print("You are not in a guild!")
                return
            end
            SendManualContent("GUILD")
        end,
    },
    {
        name = "status",
        help = "Show current settings and per-module counts",
        run = function()
            local _, instanceType = IsInInstance()
            local statusLines = {
                "Tarball's Dadabase Status:",
                "  Global Enabled: " .. (TarballsDadabaseDB.globalEnabled and "ON" or "OFF"),
                "  Version: " .. Dadabase.VERSION,
                "  Debug: " .. tostring(TarballsDadabaseDB.debug),
                "  Cooldown: " .. TarballsDadabaseDB.cooldown .. " seconds",
                "  Total content: " .. Manager:GetTotalContentCount(),
                "  In encounter: " .. tostring(encounterActive),
                "  Instance type: " .. tostring(instanceType),
                ""
            }

            -- Module status (registration order, so the rows match the config tabs and
            -- do not reshuffle between invocations)
            for _, entry in ipairs(Manager:OrderedModules()) do
                local moduleId, module = entry.moduleId, entry.module
                local moduleDB = Manager:GetModuleSettings(moduleId)
                if moduleDB then
                    local count = Manager:GetContentCount(moduleId)
                    local told = TarballsDadabaseDB.stats[moduleId] or 0
                    statusLines[#statusLines + 1] = "  [" .. module.name .. "] " .. (moduleDB.enabled and "ON" or "OFF") .. " - " .. count .. " items, " .. told .. " told"
                end
            end

            for _, line in ipairs(statusLines) do
                print(line)
            end
        end,
    },
}

PrintHelp = function()
    print("Tarball's Dadabase commands:")
    print("  /dadabase - Open config panel")
    for _, command in ipairs(commands) do
        print("  /dadabase " .. (command.usage or command.name) .. " - " .. command.help)
    end
end

SlashCmdList["TARBALLSDADABASE"] = function(msg)
    msg = (msg or ""):lower():trim()

    if msg == "" then
        if Dadabase.Config then
            Dadabase.Config:Toggle()
        end
        return
    end

    local name, args = msg:match("^(%S+)%s*(.*)$")
    name = name or msg

    for _, command in ipairs(commands) do
        if command.name == name then
            command.run(args or "")
            return
        end
    end

    print("Unknown sub-command: " .. name)
    PrintHelp()
end
