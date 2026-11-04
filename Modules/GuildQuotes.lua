-- Modules/GuildQuotes.lua - Guild Member Quotes Module

Dadabase = Dadabase or {}

-- No default quotes - this is entirely user-populated
local defaultQuotes = {}

-- Words used to describe this database in the start-up message (e.g. "923 bad puns").
-- They live here because they belong to the content, not to Core.lua: adding a
-- database should not mean editing a table in another file.
local descriptors = {
    "pearls of wisdom", "words of wisdom", "pearls", "gems", "quotable moments",
    "classic lines", "legendary sayings", "timeless quotes", "memorable lines",
    "hall of fame quotes", "immortal words", "beloved sayings", "profound words",
    "words to live by", "famous last words", "quote vault entries", "quote hall classics",
    "memorable quotes", "the archives", "memorable sayings",
}

-- Register with Database Manager
Dadabase.DatabaseManager:RegisterModule("guildquotes", {
    name = "Guild Quotes",
    defaultContent = defaultQuotes,
    descriptors = descriptors,
    dbVersion = 1,
    defaultSettings = {
        enabled = false,
        groups = {
            raid = false,
            party = false
        }
    }
})

-- Register the config tab. The generic content editor is the default, so a module
-- only names itself here unless it needs a bespoke tab.
Dadabase.Config:RegisterModuleTab("guildquotes", { name = "Guild Quotes" })
