-- Migrations.lua - one-time SavedVariables migrations

Dadabase = Dadabase or {}
Dadabase.Migrations = {}

local M = Dadabase.Migrations

-- Content that has been moved from one module to another. User deletions must
-- follow the content, otherwise a joke a user removed reappears in the destination
-- database after the split.
--
-- `items` is optional: when omitted, the destination module's default content is
-- treated as the moved set (true for the 0.6.0 Dad Jokes -> Warcraft Jokes split,
-- where the whole destination database came from the source).
M.contentMoves = {
    { from = "dadjokes", to = "warcraftjokes" },

    -- The 0.6.3 batch: 24 race/class/profession-flavoured puns that read as game content
    -- first (gnomes, dwarves, elves, ferals, rogues, hunters, miners, engineers, gearing).
    -- The item list is explicit and frozen: it is the record of what moved in this batch,
    -- and it is what carries each line's user deletion across.
    --
    -- NOTE the explicit `key`. Moves are keyed "from->to", and every existing profile
    -- already consumed "dadjokes->warcraftjokes" for the 0.6.0 split -- a second move
    -- between the same pair is a silent no-op unless it brings a fresh key.
    {
        from = "dadjokes",
        to = "warcraftjokes",
        key = "dadjokes->warcraftjokes@0.6.3",
        items = {
        "What do you call an unimpressed robot? Sighborg",
        "What do you call a psychic gnome who escapes from jail? A small medium at large",
        "There once was a gnome king who was only 12 inches tall... He was a terrible king, but an amazing ruler.",
        "What do you call a fashionable lawn statue with an excellent sense of rhythmn? A metro-gnome",
        "What do you call a dwarf signaling hello? A microwave",
        "I got hit with a pickaxe. It's just a miner injury.",
        "Why did the miner get fired from his job? He took it for granite...",
        "I've been pressing tomatoes on my stuff for three days now... But I still can't find any of this ketchup gear everyone's been talking about!",
        "Our wedding was so beautiful, even the cake was in tiers.",
        "How do you make holy water? You boil the hell out of it.",
        "Where do young trees go to learn? Elementree school.",
        "Why was Santa's little helper feeling depressed? Because he has low elf esteem.",
        "I once entered the rogues' world kleptomaniac championships. I took gold, silver, and bronze.",
        "People always ask rouges how they can sneak chocolate into movie theatres. Well lets just say, they have a few Twix up their sleeves.",
        "What do you call a fibbing feral? A lion.",
        "What's a feral's favorite drink? Mice water",
        "Did you hear about the guy who put a feral on a hot air balloon? It caused an uproar.",
        "A hunter killed 11 rabbits. They were very odd, but they were prime",
        "You might be an engineer if... If you've used coat hangers and duct tape for something other than hanging coats and taping ducts",
        "How do you get an engineer to do something you want them to do? Tell them it's impossible",
        "How do you fix a damaged jack-o-lantern? You use a pumpkin patch.",
        "What do you call a monkey in a mine field? A babooooom!",
        "Why did the non-binary prospector head west? There was gold in them/their hills!",
        "I bought a dog from a blacksmith in town. As soon as I got him home he made a bolt for the door",
        },
    },
}

function M:Run()
    if not TarballsDadabaseDB or not TarballsDadabaseDB.modules then
        return
    end

    TarballsDadabaseDB.migrations = TarballsDadabaseDB.migrations or {}

    for _, move in ipairs(self.contentMoves) do
        -- Per-batch key (see contentMoves): without `move.key`, a second move between the
        -- same module pair would look "already done" and silently skip carrying deletions.
        local key = move.key or (move.from .. "->" .. move.to)
        if not TarballsDadabaseDB.migrations[key] then
            self:ApplyContentMove(move, key)
        end
    end
end

function M:ApplyContentMove(move, key)
    local source = TarballsDadabaseDB.modules[move.from]
    local target = TarballsDadabaseDB.modules[move.to]

    if not source or not target then
        return
    end

    local module = Dadabase.DatabaseManager.modules[move.to]
    local items = move.items or (module and module.defaultContent) or {}

    local movedSet = {}
    for _, item in ipairs(items) do
        movedSet[item] = true
    end

    local alreadyDeleted = {}
    for _, item in ipairs(target.userDeletions) do
        alreadyDeleted[item] = true
    end

    local carried = 0
    local remaining = {}

    for _, item in ipairs(source.userDeletions) do
        if movedSet[item] then
            if not alreadyDeleted[item] then
                table.insert(target.userDeletions, item)
                alreadyDeleted[item] = true
            end
            carried = carried + 1
        else
            table.insert(remaining, item)
        end
    end

    -- Deletions that followed content out of the source module are no longer
    -- meaningful there; prune them so the saved profile stays accurate.
    source.userDeletions = remaining

    TarballsDadabaseDB.migrations[key] = true

    if carried > 0 then
        Dadabase.DatabaseManager:InvalidateCache(move.to)
        Dadabase.DatabaseManager:InvalidateCache(move.from)

        if TarballsDadabaseDB.debug then
            print("[MIGRATION] " .. key .. ": carried " .. carried .. " deletion(s) to " .. move.to)
        end
    end
end
