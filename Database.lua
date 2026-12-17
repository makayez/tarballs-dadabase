-- Database.lua - Generic content database manager
--
-- Owns: module registration, per-module SavedVariables (stored as deltas against
-- the shipped defaults), the effective-content cache, content selection, and the
-- message prefix. Knows nothing about UI or events.

Dadabase = Dadabase or {}
Dadabase.DatabaseManager = {}

local Manager = Dadabase.DatabaseManager

-- Registered modules
Manager.modules = {}

-- Content cache for performance (especially with 1100+ jokes)
Manager.contentCache = {}

-- Registration order, kept separately from the keyed table so the UI can iterate in
-- a stable order (pairs over a string-keyed table has no defined order).
Manager.moduleOrder = {}

-- Immutable constants for default prefix generation. Hoisted to file scope so
-- they are allocated once at load instead of rebuilt on every GetContentPrefix call.
-- One shared pool for every module today; a Warcraft-flavoured pool per module would
-- read better (CODE_REVIEW-2026-07.md, O-3).
local PREFIX_ADJECTIVES = {
    "uplifting",
    "inspiring",
    "heartwarming",
    "enlightening",
    "encouraging",
    "delightful",
    "magnificent",
    "spectacular",
    "brilliant",
    "empowering",
    "extraordinary",
    "legendary",
    "outstanding",
    "phenomenal",
    "remarkable",
    "triumphant",
    "awe-inspiring",
    "life-changing",
    "mind-blowing",
    "game-changing",
    "electrifying",
    "exhilarating",
    "mesmerizing",
    "enchanting",
    "spellbinding",
    "fascinating",
    "gripping",
    "compelling",
    "unforgettable",
    "timeless",
    "priceless",
    "unparalleled",
    "supreme",
    "transcendent",
    "majestic",
    "epic",
    "heroic",
    "bold",
    "daring",
    "intrepid"
}

local PREFIX_VOWELS = {a = true, e = true, i = true, o = true, u = true}

-- Prefix templates as data rather than a branch per module in GetContentPrefix:
-- a new module only needs an entry here, and the longest possible prefix can be
-- measured so the content editor's per-line cap is derived instead of hardcoded.
-- A module with no entry here gets NO prefix, silently: adding a database means
-- adding a line here (better: move these into RegisterModule and give new modules a
-- generic fallback -- CODE_REVIEW-2026-07.md, O-3).
local PREFIX_TEMPLATES = {
    dadjokes = "And now, for {article} {adjective} dad joke: ",
    warcraftjokes = "And now, for {article} {adjective} Warcraft joke: ",
    demotivational = "And now, for {article} {adjective} motivational quote: ",
    guildquotes = "And now, for some {adjective} famous words from a friend: "
}

Dadabase.MAX_CHAT_MESSAGE_LENGTH = 255

-- Longest custom prefix, in bytes. Enforced twice (the settings EditBox caps characters,
-- SetCustomPrefix caps bytes) and reserved for by the content editor's MaxLetters, so it
-- is a constant rather than two copies of the number 50.
Dadabase.MAX_CUSTOM_PREFIX_LENGTH = 50

-- Fallback vocabulary for modules registered without their own `descriptors`
-- (the words used in the start-up message, e.g. "923 bad puns").
Manager.defaultDescriptors = { "items", "entries", "lines", "sayings" }

-- Longest prefix any module can generate (longest adjective, longest article).
local longestAdjective = 0
for _, adjective in ipairs(PREFIX_ADJECTIVES) do
    longestAdjective = math.max(longestAdjective, #adjective)
end

Dadabase.MAX_PREFIX_LENGTH = 0
for _, template in pairs(PREFIX_TEMPLATES) do
    local sample = template:gsub("{article}", "an"):gsub("{adjective}", string.rep("x", longestAdjective))
    Dadabase.MAX_PREFIX_LENGTH = math.max(Dadabase.MAX_PREFIX_LENGTH, #sample)
end

-- Default sound. Deliberately not a hardcoded id: SOUNDKIT values move between
-- patches, so a literal fallback is as likely to be wrong as the field itself.
-- Prefer LEVEL_UP, else the first SOUNDKIT entry the client actually has.
local availableSounds = SOUNDKIT or {}   -- defensive: the table is client-provided
local _, firstAvailableSoundId = next(availableSounds)
Dadabase.DefaultSound = availableSounds.LEVEL_UP or firstAvailableSoundId

-- ============================================================================
-- Utility Functions
-- ============================================================================

-- Shallow copy of an array/hash table. Used where a shipped default must not stay
-- aliased by the value the user then edits.
local function copyTable(source)
    if type(source) ~= "table" then
        return nil
    end
    local copy = {}
    for key, value in pairs(source) do
        copy[key] = value
    end
    return copy
end

-- Truncate a string to at most maxBytes bytes without splitting a multibyte
-- UTF-8 codepoint. Lua's # and string.sub operate on bytes; cutting mid-sequence
-- would leave an invalid trailing byte that renders as a garbled glyph in chat.
function Manager:TruncateToBytes(text, maxBytes)
    if not text then
        return ""
    end
    if #text <= maxBytes then
        return text
    end

    -- Back up while the first byte we would drop (at i+1) is a UTF-8 continuation
    -- byte (0x80-0xBF), so we never cut a codepoint in half.
    local i = maxBytes
    while i > 0 do
        local b = text:byte(i + 1)
        if not b or b < 0x80 or b >= 0xC0 then
            break
        end
        i = i - 1
    end

    return text:sub(1, i)
end

-- Sanitize WoW formatting codes from user input
function Manager:SanitizeText(text)
    if not text or text == "" then
        return ""
    end

    text = tostring(text)

    -- Remove WoW formatting codes
    text = text:gsub("|c%x%x%x%x%x%x%x%x", "")  -- Remove color codes (8 hex digits)
    text = text:gsub("|H.-|h.-|h", "")  -- Remove hyperlinks
    text = text:gsub("|r", "")  -- Remove color resets
    text = text:gsub("|T.-|t", "")  -- Remove textures
    text = text:gsub("|K.-|k", "")  -- Remove encrypted text
    text = text:gsub("|n", "")  -- Remove line breaks

    return text:trim()
end

-- ============================================================================
-- Module Registration
-- ============================================================================

-- config = { name, defaultContent, dbVersion, defaultSettings, descriptors }
-- `descriptors` is optional: the nouns used to describe this module's content in
-- player-facing text ("923 bad puns"). Keeping it with the module means a new
-- database does not need a Core.lua edit to sound right.
function Manager:RegisterModule(moduleId, config)
    if self.modules[moduleId] then
        -- A load-time error aborts the remaining addon files, so report and skip
        -- instead of raising.
        print("Tarball's Dadabase: module '" .. moduleId .. "' is already registered, skipping duplicate registration.")
        return
    end

    self.modules[moduleId] = {
        id = moduleId,
        name = config.name,
        defaultContent = config.defaultContent or {},
        dbVersion = config.dbVersion or 1,
        defaultSettings = config.defaultSettings or {},
        descriptors = config.descriptors
    }

    table.insert(self.moduleOrder, moduleId)
end

-- Random noun for a module, for the start-up message. Falls back to the generic
-- pool so a module registered without descriptors still reads as a sentence.
function Manager:GetRandomDescriptor(moduleId)
    local module = self.modules[moduleId]
    local names = (module and module.descriptors) or self.defaultDescriptors
    return names[math.random(#names)]
end

-- Registered modules in registration order. `self.modules` is keyed by module id,
-- so `pairs` has no defined order; anything user-visible (statistics rows, debug
-- output) needs this instead.
function Manager:OrderedModules()
    local ordered = {}
    for _, moduleId in ipairs(self.moduleOrder) do
        local module = self.modules[moduleId]
        if module then
            table.insert(ordered, { moduleId = moduleId, module = module })
        end
    end
    return ordered
end

-- ============================================================================
-- Database Initialization
-- ============================================================================

function Manager:Initialize()
    TarballsDadabaseDB = TarballsDadabaseDB or {}
    TarballsDadabaseDB.modules = TarballsDadabaseDB.modules or {}

    -- Initialize each registered module (registration order keeps debug output stable)
    for _, entry in ipairs(self:OrderedModules()) do
        local moduleId, module = entry.moduleId, entry.module
        local moduleDB = TarballsDadabaseDB.modules[moduleId]

        if TarballsDadabaseDB.debug then
            print("[DEBUG] " .. module.name .. ": Module dbVersion=" .. module.dbVersion .. ", defaultContent=" .. #module.defaultContent)

            if not moduleDB then
                print("[DEBUG] " .. module.name .. ": First install")
            else
                print("[DEBUG] " .. module.name .. ": Existing install, saved dbVersion=" .. (moduleDB.dbVersion or 0) .. ", has content=" .. tostring(moduleDB.content ~= nil))
            end
        end

        if not moduleDB then
            -- First install - create the module's saved-variable entry with defaults.
            -- `groups` is COPIED, not aliased: storing the module file's literal table
            -- would make the user's checkbox state and the module's shipped defaults
            -- the same table, so SetModuleGroup would mutate the definition of record.
            TarballsDadabaseDB.modules[moduleId] = {
                enabled = module.defaultSettings.enabled or false,
                groups = copyTable(module.defaultSettings.groups) or {},
                userAdditions = {},
                userDeletions = {},
                dbVersion = module.dbVersion,
                prefixEnabled = true,  -- Enable prefix by default
                useCustomPrefix = false,  -- Use default prefix by default
                customPrefix = ""  -- Empty custom prefix by default
            }
            moduleDB = TarballsDadabaseDB.modules[moduleId]
        else
            -- Legacy format migration: a single 'content' array becomes the
            -- additions/deletions delta pair. This is a one-time SavedVariables
            -- migration living in the wrong file -- Migrations.lua is its natural
            -- home (CODE_REVIEW-2026-07.md, O-2).
            if moduleDB.content then
                -- Build set of default content for comparison
                local defaultSet = {}
                for _, item in ipairs(module.defaultContent) do
                    defaultSet[item] = true
                end

                -- Anything in content that's NOT in defaults = user addition
                moduleDB.userAdditions = {}
                for _, item in ipairs(moduleDB.content) do
                    if not defaultSet[item] then
                        table.insert(moduleDB.userAdditions, item)
                    end
                end

                -- Anything in defaults that's NOT in content = user deletion
                -- Build set of existing content for fast lookup
                local contentSet = {}
                for _, item in ipairs(moduleDB.content) do
                    contentSet[item] = true
                end

                moduleDB.userDeletions = {}
                for _, item in ipairs(module.defaultContent) do
                    if not contentSet[item] then
                        table.insert(moduleDB.userDeletions, item)
                    end
                end

                -- Remove old content field
                moduleDB.content = nil

                if TarballsDadabaseDB.debug then
                    print(module.name .. ": Migrated to new content tracking system")
                end
            end
        end

        -- Prune the legacy 'triggers' field if an old SavedVariables profile still
        -- carries it. It is never read anymore (group matching uses moduleDB.groups
        -- and the wipe trigger is implicit when a module is enabled).
        moduleDB.triggers = nil

        -- Ensure all settings exist. This is the schema: a new field needs a line
        -- here or old profiles will read it as nil forever.
        if moduleDB.groups == nil then moduleDB.groups = {} end
        if moduleDB.userAdditions == nil then moduleDB.userAdditions = {} end
        if moduleDB.userDeletions == nil then moduleDB.userDeletions = {} end
        if moduleDB.dbVersion == nil then moduleDB.dbVersion = 0 end
        if moduleDB.prefixEnabled == nil then moduleDB.prefixEnabled = true end
        if moduleDB.useCustomPrefix == nil then moduleDB.useCustomPrefix = false end
        if moduleDB.customPrefix == nil then moduleDB.customPrefix = "" end

        -- Update version (new defaults will be automatically included via GetEffectiveContent)
        if moduleDB.dbVersion < module.dbVersion then
            moduleDB.dbVersion = module.dbVersion

            -- Invalidate cache so the next read rebuilds effective content lazily.
            self:InvalidateCache(moduleId)

            if TarballsDadabaseDB.debug then
                -- Materialize the count only when debug is on (avoids building and
                -- discarding the full content table on every version bump).
                local newCount = #self:GetEffectiveContent(moduleId)
                print(module.name .. ": Updated to version " .. module.dbVersion)
                print("  - Preserved " .. #moduleDB.userDeletions .. " user deletions")
                print("  - Preserved " .. #moduleDB.userAdditions .. " user additions")
                print("  - Total content now: " .. newCount)
            end
        end
    end

    -- Carry user deletions across content that has moved between modules.
    if Dadabase.Migrations then
        Dadabase.Migrations:Run()
    end
end

-- ============================================================================
-- Content Retrieval
-- ============================================================================

-- Returns the module's effective content list (defaults minus user deletions,
-- plus user additions). The returned table is the SHARED cached instance and
-- MUST be treated as read-only -- mutating it would corrupt the cache for all
-- subsequent reads until the next invalidation.
function Manager:GetEffectiveContent(moduleId)
    -- Return cached content if available
    if self.contentCache[moduleId] then
        return self.contentCache[moduleId]
    end

    local module = self.modules[moduleId]
    -- GetModuleSettings is nil until Initialize has seeded the profile, so calling
    -- this too early yields empty content instead of an error.
    local moduleDB = self:GetModuleSettings(moduleId)

    if not module or not moduleDB then
        return {}
    end

    local effective = {}
    local deletionSet = {}

    -- userDeletions is a flat array of the deleted lines themselves (userAdditions
    -- holds {text=} records). Build a set so the scan below stays O(n).
    for _, item in ipairs(moduleDB.userDeletions) do
        deletionSet[item] = true
    end

    -- Add default content (excluding deleted ones)
    for _, item in ipairs(module.defaultContent) do
        if not deletionSet[item] then
            table.insert(effective, item)
        end
    end

    -- Add user's custom additions
    for _, item in ipairs(moduleDB.userAdditions) do
        table.insert(effective, item)
    end

    -- Cache the result for future calls
    self.contentCache[moduleId] = effective

    return effective
end

-- Invalidate the cached effective content for a module. Centralised so cache
-- clearing lives in one place.
function Manager:InvalidateCache(moduleId)
    self.contentCache[moduleId] = nil
end

-- Read-only count for callers that only need a number (stats, status, load
-- message). Keeps callers from holding the shared cached table.
function Manager:GetContentCount(moduleId)
    return #self:GetEffectiveContent(moduleId)
end

function Manager:GetTotalContentCount()
    local total = 0
    for _, moduleId in ipairs(self.moduleOrder) do
        total = total + self:GetContentCount(moduleId)
    end
    return total
end

-- Per-module content counts, sorted by module name so the output is stable between
-- logins. Modules with no content are omitted (empty databases are not advertised).
-- Overlaps with GetTotalContentCount on purpose: the summary is for display, the
-- total is a scalar, and neither should have to build the other's shape.
function Manager:GetContentSummary()
    local summary = {}
    for _, entry in ipairs(self:OrderedModules()) do
        local count = self:GetContentCount(entry.moduleId)
        if count > 0 then
            summary[#summary + 1] = { moduleId = entry.moduleId, name = entry.module.name, count = count }
        end
    end
    table.sort(summary, function(a, b) return a.name < b.name end)
    return summary
end

function Manager:GetContentPrefix(moduleId)
    -- Check if prefix is enabled for this module
    local moduleDB = self:GetModuleSettings(moduleId)

    if not moduleDB or not moduleDB.prefixEnabled then
        return ""
    end

    -- Use custom prefix if enabled
    if moduleDB.useCustomPrefix and moduleDB.customPrefix and moduleDB.customPrefix ~= "" then
        -- Sanitize custom prefix
        local prefix = self:SanitizeText(moduleDB.customPrefix)

        -- Ensure prefix ends with a space
        if prefix ~= "" and not prefix:match("%s$") then
            prefix = prefix .. " "
        end

        return prefix
    end

    -- Bounds checking - fallback if adjectives table is empty or corrupted
    if #PREFIX_ADJECTIVES == 0 then
        return ""
    end

    local template = PREFIX_TEMPLATES[moduleId]
    if not template then
        return ""
    end

    local randomAdjective = PREFIX_ADJECTIVES[math.random(#PREFIX_ADJECTIVES)]

    -- Determine a/an based on first letter
    local firstLetter = randomAdjective:sub(1, 1):lower()
    local article = PREFIX_VOWELS[firstLetter] and "an" or "a"

    return template:gsub("{article}", article):gsub("{adjective}", randomAdjective)
end

-- Reused across calls so the pick allocates nothing per trigger.
local matchingScratch = {}

function Manager:GetRandomContent(group, ignoreTriggers)
    -- Two-step weighted pick to avoid materializing the entire content pool
    -- (1100+ jokes) on every trigger: first choose a module weighted by its item
    -- count, then pick a uniform-random item within that module. This is
    -- distribution-equivalent to a flat uniform pick over all items
    -- (P(item) = (weight_m / total) * (1 / weight_m) = 1 / total) but allocates
    -- nothing per item and reuses the cached content arrays directly. (One small
    -- entry table per enabled module is still allocated per call; at one call per
    -- wipe that is not worth pooling.)
    local matching = matchingScratch
    -- table.wipe is a Wow client API (clears the table in place, keeping the shared
    -- scratch table's identity); it is not part of the Lua 5.1 standard library.
    table.wipe(matching) -- luacheck: ignore 143
    local total = 0

    -- Registration order rather than pairs(): the weighted pick is uniform either
    -- way, but a stable order makes the scratch layout (and any future tie-break)
    -- reproducible.
    for _, moduleId in ipairs(self.moduleOrder) do
        local moduleDB = self:GetModuleSettings(moduleId)

        if moduleDB and moduleDB.enabled then
            -- Manual commands ignore group settings; automatic triggers require a
            -- group match (the wipe trigger is implicit when the module is enabled).
            -- Truthy test rather than `== true` so a stored 1 from an older client
            -- still counts as enabled.
            local shouldInclude = ignoreTriggers or moduleDB.groups[group]

            if shouldInclude then
                local content = self:GetEffectiveContent(moduleId)
                local count = #content
                if count > 0 then
                    table.insert(matching, {content = content, moduleId = moduleId, weight = count})
                    total = total + count
                end
            end
        end
    end

    if total == 0 then
        return nil, nil
    end

    -- Cumulative-weight walk: r in [1, total] lands in exactly one module's band
    local r = math.random(total)
    for _, entry in ipairs(matching) do
        if r <= entry.weight then
            return entry.content[math.random(entry.weight)], entry.moduleId
        end
        r = r - entry.weight
    end

    -- Unreachable: weights sum to total and r <= total
    return nil, nil
end

-- The one place that reaches into SavedVariables for a module's settings. Every
-- reader and writer below goes through it, so the "is the profile initialized?"
-- guard exists once instead of five times.
function Manager:GetModuleSettings(moduleId)
    if not TarballsDadabaseDB or not TarballsDadabaseDB.modules then
        return nil
    end
    return TarballsDadabaseDB.modules[moduleId]
end

-- Settings are written through here so an uninitialized profile is a silent no-op
-- rather than an index-into-nil error (the UI can be built before Initialize on
-- purpose-free paths like the harness, and a click is never worth an error toast).
local function writeSetting(moduleId, key, value)
    local moduleDB = Manager:GetModuleSettings(moduleId)
    if moduleDB then
        moduleDB[key] = value
    end
end

function Manager:SetModuleEnabled(moduleId, enabled)
    writeSetting(moduleId, "enabled", enabled)
end

-- Enable or disable every registered module (/dadabase on|off). Registration
-- order, so a debug session logs the same sequence every time.
function Manager:SetAllModulesEnabled(enabled)
    for _, moduleId in ipairs(self.moduleOrder) do
        writeSetting(moduleId, "enabled", enabled)
    end
end

function Manager:SetModuleGroup(moduleId, group, enabled)
    local moduleDB = Manager:GetModuleSettings(moduleId)
    if moduleDB then
        moduleDB.groups[group] = enabled
    end
end

function Manager:SetPrefixEnabled(moduleId, enabled)
    writeSetting(moduleId, "prefixEnabled", enabled)
end

function Manager:SetUseCustomPrefix(moduleId, enabled)
    writeSetting(moduleId, "useCustomPrefix", enabled)
end

function Manager:SetCustomPrefix(moduleId, prefix)
    local moduleDB = Manager:GetModuleSettings(moduleId)
    if not moduleDB then
        return
    end

    -- Sanitize and validate prefix
    prefix = self:SanitizeText(prefix or "")

    -- Limit prefix length to 50 bytes to leave room for content. UTF-8 safe so
    -- a multibyte prefix is not cut mid-codepoint (the edit box limits to 50
    -- characters, which can exceed 50 bytes for non-ASCII input).
    --
    -- The 50-byte cap is also what keeps a CUSTOM prefix inside the chat budget:
    -- MAX_PREFIX_LENGTH is measured from the DEFAULT templates only (60 bytes
    -- today), so Config's per-line content cap stays valid for any allowed custom
    -- prefix. Raising this cap means widening that derivation too.
    prefix = self:TruncateToBytes(prefix, Dadabase.MAX_CUSTOM_PREFIX_LENGTH)

    moduleDB.customPrefix = prefix
end

function Manager:SetEffectiveContent(moduleId, newContent)
    -- Validate inputs
    if type(moduleId) ~= "string" then
        error("SetEffectiveContent: moduleId must be a string, got " .. type(moduleId))
    end

    if type(newContent) ~= "table" then
        error("SetEffectiveContent: newContent must be a table, got " .. type(newContent))
    end

    local module = self.modules[moduleId]
    local moduleDB = TarballsDadabaseDB.modules[moduleId]

    if not module then
        error("SetEffectiveContent: module not found: " .. tostring(moduleId))
    end

    if not moduleDB then
        error("SetEffectiveContent: moduleDB not initialized for: " .. tostring(moduleId))
    end

    -- Build set of new content for fast lookup, collapsing duplicates on the way
    -- in. Without this a line typed twice is stored twice, counted twice, and is
    -- twice as likely to be picked.
    local newContentSet = {}
    local uniqueContent = {}
    for _, item in ipairs(newContent) do
        if type(item) ~= "string" then
            error("SetEffectiveContent: all content items must be strings, found " .. type(item))
        end
        if not newContentSet[item] then
            newContentSet[item] = true
            table.insert(uniqueContent, item)
        end
    end

    -- Build set of default content for fast lookup
    local defaultSet = {}
    for _, item in ipairs(module.defaultContent) do
        defaultSet[item] = true
    end

    -- Clear existing changes
    moduleDB.userAdditions = {}
    moduleDB.userDeletions = {}

    -- Find additions: items in newContent that are NOT in defaults
    for _, item in ipairs(uniqueContent) do
        if not defaultSet[item] then
            table.insert(moduleDB.userAdditions, item)
        end
    end

    -- Find deletions: items in defaults that are NOT in newContent
    for _, item in ipairs(module.defaultContent) do
        if not newContentSet[item] then
            table.insert(moduleDB.userDeletions, item)
        end
    end

    -- Invalidate cache since content changed
    self:InvalidateCache(moduleId)
end
