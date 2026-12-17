-- luacheck configuration. Locally: `luacheck .`
--
-- An addon reaches the game through free-floating globals, and in Lua a typo in one of
-- those names is not an error until the code path runs — "attempt to index a nil value"
-- when someone opens the config panel mid-pull. This is the exact client surface this
-- addon touches, extracted from the compiled bytecode rather than guessed, so a new API
-- call has to be declared before it can be used.

std = "lua51"

-- One joke per line, deliberately long.
max_line_length = false

-- `function handlers.ENCOUNTER_END(self, event, ...)` keeps its full signature for
-- readability even when a handler ignores the early arguments.
unused_args = false

-- 432 = "shadowing upvalue argument". WoW frame scripts are written `widget:SetScript(
-- "OnClick", function(self) ... end)`, where the handler's `self` is the firing frame.
-- Nested inside a method (Config:BuildModuleContent), that `self` shadows the method's
-- implicit self. It is the established idiom here, not a bug, and 432 is specific to
-- argument shadowing -- genuine "redefined local" bugs (411/412/413) stay reported.
ignore = { "432" }

-- Written by the addon: every file does `Dadabase = Dadabase or {}`, Core.lua registers
-- the slash command by assigning into SlashCmdList (so it is writable, not read-only),
-- and TarballsDadabaseDB is the SavedVariables file itself.
globals = {
    "Dadabase",
    "TarballsDadabaseDB",
    "SLASH_TARBALLSDADABASE1",
    "SlashCmdList",
}

-- Read from the client.
read_globals = {
    "C_AddOns",
    "C_Timer",
    "CreateFrame",
    "GameTooltip",
    "GetAddOnMetadata",
    "GetTime",
    "IsInGroup",
    "IsInGuild",
    "IsInInstance",
    "IsInRaid",
    "LE_PARTY_CATEGORY_INSTANCE",
    "PlaySound",
    "SOUNDKIT",
    "SendChatMessage",
    "Settings",
    "UIParent",
    "UIDropDownMenu_AddButton",
    "UIDropDownMenu_CreateInfo",
    "UIDropDownMenu_Initialize",
    "UIDropDownMenu_SetText",
    "UIDropDownMenu_SetWidth",
}

-- The stub client is the API surface made concrete: its job is to define every global
-- above as a no-op and to proxy whatever else the addon reaches for. Linting it would
-- mean declaring that list a second time, and it is executed on every CI run anyway.
exclude_files = {
    "Tests/wow_stub.lua",
}
