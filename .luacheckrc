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

-- Written by the addon: every file does `Dadabase = Dadabase or {}`, Core.lua seeds the
-- slash-command table the client indexes by name, and TarballsDadabaseDB is the
-- SavedVariables file itself.
globals = {
    "Dadabase",
    "TarballsDadabaseDB",
    "SLASH_TARBALLSDADABASE1",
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
    "SlashCmdList",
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
