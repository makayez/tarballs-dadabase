# Changelog
All notable changes to Tarball's Dadabase will be documented in this file.

## [0.6.3-alpha.1] - 2026-11-04

Alpha for testing: a Lua cleanup pass plus the relocation of 24 WoW-flavoured puns into the
Warcraft Jokes database. Full review: `CODE_REVIEW-2026-11.md`.

### Added
- Compatibility with WoW 12.1.7 (interface 120107), staged ahead of the patch
- `/dadabase help` lists the commands; an unknown sub-command now says so before printing the list
- Per-module `descriptors` in each module file: the nouns used in the start-up message
  ("bad puns", "goblin-engineered puns") now travel with the database they describe
- `DatabaseManager:SetAllModulesEnabled()` and `:GetRandomDescriptor()`
- The content editor is its own builder (`Config.lua:BuildContentEditor`) and the About tab its
  own (`Config.lua:BuildAboutTab`); `BuildModuleContent` is now layout only
- Sound options are built from `SOUNDKIT` at load; a sound the client does not have is no longer
  offered as a row that cannot play (closes review item I-9)
- **24 WoW-adjacent jokes moved from Dad Jokes to Warcraft Jokes** (gnomes, dwarves, low elf,
  ferals, rogues, hunters, miners, engineers, gearing, holy water). Dad Jokes 923 → 899,
  Warcraft Jokes 84 → 108; combined content is unchanged. **A user who had deleted one of these
  lines keeps it deleted in its new home** — the move carries deletions and prunes the source
- Addon-manager metadata in the TOC: `X-CurseProjectID` (the unhyphenated spelling WowUp/Ajour
  look for, alongside the existing `X-Curse-Project-ID`), `X-GitHub-Repo`, `X-Website`,
  `X-Category`, `X-License`. The client's own "Out of Date" flag comes from `## Interface`;
  these are what let WowUp and friends offer an update at all
- `Dadabase.MAX_CUSTOM_PREFIX_LENGTH` replaces two copies of the number 50 (the settings EditBox
  cap and the byte cap in `SetCustomPrefix`), which were free to drift apart
- **`package-preview.yml`**: a manually-triggered workflow that runs the same packager invocation
  a release uses but with `-d` (skip uploading), then checks the zip — name, single top-level
  folder, every TOC file present, packaged `## Version`, and no `Tests/` / review notes / dotfiles
  inside. Plus TOC ↔ CHANGELOG ↔ file-list agreement, and a guard that the release `-n` template
  can't reproduce the old `…-1.0.zip.zip` file name. No credentials are passed to this workflow
- `luacheck` runs in CI against a `.luacheckrc` pinned to the Lua 5.1 standard; `.luarc.json` gives
  the same globals to the editor's Lua language server
- Harness checks: 18 → 57. New coverage for the TOC/runtime version link, per-module descriptors,
  `groups` table non-aliasing, a wipe reported as `false`, the whole Save path (sanitize / dedupe /
  over-length skip while the module is disabled), slash-command parsing, clamping and help,
  the 0.6.3 joke move (deletions carried, source pruned, re-running is a no-op), UTF-8 byte
  truncation at 1/2/3/4-byte character boundaries, the prefix reservation vs. the longest shipped
  line and a max-length custom prefix, each module's longest line through the real send path,
  and the encounter flag being cleared by `PLAYER_LEAVING_WORLD`

### Changed
- **`Dadabase.VERSION` is read from the TOC's `## Version`** instead of a second hardcoded string,
  so the running version, the packaged file name and what CurseForge/WowUp compare can no longer
  drift apart
- Events dispatch through a handler table (`handlers.EVENT_NAME`) instead of an `if/elseif` chain;
  registration is derived from the table, so an event cannot be handled without being registered
- Slash commands live in one registry and the help text is generated from it, replacing nine
  `elseif` branches and a second hand-maintained list of `print` lines
- Global setting defaults are a table + loop instead of six `if X == nil` blocks
- Each module's tab registration is one line (`buildContent` defaults to the generic editor);
  the four identical boilerplate closures are gone
- `DatabaseManager`'s five settings setters now go through one `GetModuleSettings`/`writeSetting`
  path instead of each repeating the same SavedVariables guard
- `Config.lua`: one control list and one pass in `RefreshControls` (the same three checkboxes were
  being enabled, greyed and tooltip-wired twice per refresh); `CreateTabButton` appends the button
  it positions; the sound-name lookup exists once (`SoundNameFor`)
- Module tabs: `/dadabase on|off` iterate modules in registration order

### Fixed
- **Content moves could not happen twice.** `Migrations.contentMoves` was keyed `from->to`, and
  every existing profile already recorded `dadjokes->warcraftjokes` for the 0.6.0 split — so any
  later move between the same pair was skipped silently and users would have found lines they had
  deleted reappearing. Entries can now carry their own `key` (this batch uses
  `dadjokes->warcraftjokes@0.6.3`) and an explicit `items` list (closes review item O-5)
- **Wipe detection accepted only `success == 0`.** If a client reports the failure as `false`, the
  addon silently stopped triggering on wipes — no error, no clue. Now `0` *or* `false` counts as a
  wipe, with a harness check that drives `false`
- **Latent table aliasing:** a module's saved `groups` table *was* the module file's own
  `defaultSettings.groups`, so toggling a raid/party checkbox mutated the shipped defaults for the
  rest of the session. Defaults are now copied into SavedVariables
- `math.randomseed(time())` removed: the client seeds the Lua RNG and every addon in the session
  shares that one stream, so re-seeding from a 1-second clock at load time makes two players who
  `/reload` in the same second draw the *same* joke order
- Login no longer walks every module's content to build debug lines when debug is off (arguments
  are evaluated before `DebugPrint` can ignore them)
- Editor save path: `SanitizeText` (6 `gsub` passes per line) now runs only on lines that contain
  `|`, i.e. only where there is something to strip — ~6 pattern passes instead of ~5,600 when
  saving the 923-line Dad Jokes list
- `OnTextChanged` (the only per-keystroke handler in the addon) no longer calls `Enable`/`Disable`
  on every keystroke; button state changes only on a clean↔dirty transition

### Removed
- Dead code: the unused `container.LoadContent` export, `if not self.modules` guards on a field
  that is never nil, duplicated SavedVariables nil-checks, and `controlsWithTooltips` (an exact
  copy of `moduleControls`)
- Hardcoded numeric `SOUNDKIT` fallback ids (`888`, `8960`, `73743`, …) that silently pointed at
  the wrong sound when a client key was missing
- Support for WoW 12.0.x and 12.1.0: interface entries `120100` (12.1.0), `120007` (12.0.7) and
  `120005` (12.0.5) dropped from the TOC. The supported list is now **12.1.7** (120107) and
  **12.1.5** (120105) — the incoming patch plus the current live retail build. Players on an older
  build will see the addon flagged out of date; it only stops loading if they have *Load Outdated
  Addons* switched off. No addon code used a version-specific API, so this is a TOC-only change.

## [0.6.1-beta.2] - 2026-10-14

Fixes the login error reported on 12.1.5, plus the correctness items the code review had left
open, and adds a test harness so the class of bug that caused that error cannot ship again.

### Fixed
- **`Core.lua:318: attempt to call a nil value (method 'BuildTabs')` at login.** `Dadabase.Config:BuildTabs()`
  was called but the function was never written — the call landed in the 0.6.0-alpha.1 cleanup
  pass (`62d575c`) and shipped in `0.6.0-alpha.1`, `0.6.0-beta.1`, **`0.6.0` (stable)** and
  `0.6.1-beta.1`. Because it throws inside the `ADDON_LOADED` handler it also aborted the rest of
  that branch, so the start-up content message and the *Settings → AddOns → Tarball's Dadabase*
  entry were silently missing, while wipe triggering still worked (`ENCOUNTER_START`/`ENCOUNTER_END`
  are registered earlier). The call is removed: `Config.moduleTabs` is filled by each module file
  at load time and `CreateConfigPanel` builds the tabs from it on first open. **This is not a 12.1.5
  API change** — the client update and the update to the 0.6 line simply happened together.
- **Duplicate content lines are collapsed on save.** `SetEffectiveContent` stored every line the
  editor held, so a quote typed three times was saved three times, counted three times in the
  editor header and Statistics, and was three times as likely to be picked. Additions are now
  de-duplicated (order preserved).
- **Save Changes / Reset to Defaults are no longer grayed out by a panel refresh.** Both buttons
  were in the module-disabled control set, so reopening the panel or running `/dadabase on|off`
  disabled them while the editor still held unsaved text. Content editing is independent of
  trigger state, so they are now gated only by whether the text has changed — which matters most
  for Guild Quotes, which ships empty and disabled.
- **`/dadabase status` lists modules in registration order.** The `pairs` loop that 0.6.1 fixed for
  the Settings statistics survived in the status command, so its module rows reshuffled between
  invocations. It now uses `Manager:OrderedModules()` and matches the config tab order.
- **A failed send no longer wedges the addon.** `SendChatMessage` in the 0.5s anti-taint timer was
  unprotected; if it raised, `pendingMessage` stayed set until `PLAYER_LEAVING_WORLD` and every
  later wipe was silently dropped. Both the automatic and manual send paths are now `pcall`-guarded.

### Added
- `Tests/wow_stub.lua`: a stub WoW client that loads the addon in TOC order, dispatches
  `ADDON_LOADED`, drives the slash commands and a simulated wipe, builds the config panel, and runs
  18 assertions covering load health, start-up message, Interface Options registration, wipe
  triggering, cooldown suppression, duplicate collapsing, status ordering, panel tab count, and
  Save/Reset gating. Exits non-zero on failure. Run with `lua Tests/wow_stub.lua`.

### Technical
- `.pkgmeta` now ignores `Tests/`, `CODE_REVIEW.md`, `.github`, `.zed` and `.gitignore` so
  development files are never packaged into the addon folder
- `CODE_REVIEW.md` statuses updated: I-6, I-18 and I-20 closed (partially, for I-20), improvements
  A.5 and C.19 applied, and the three new findings recorded as I-21 (the `BuildTabs` regression),
  I-22 (Save/Reset gating) and I-23 (unprotected send)

## [0.6.1-beta.1] - 2026-10-11

First beta of the 0.6.1 line. Ships the one change that was held back from the `0.6.0` tag so it
can be validated in-game before it reaches a stable release. Addon code is otherwise identical
to 0.6.0.

### Fixed
- Settings statistics rows no longer reshuffle between opens: registered modules are iterated in registration order (`Manager.moduleOrder` / `OrderedModules()`) instead of `pairs` over a string-keyed table. Rows now match the config tab order (Dad Jokes, Warcraft Jokes, Demotivational, Guild Quotes)

### Technical
- `Manager:OrderedModules()` added, and `Manager:Initialize()` uses it so debug output is stable between logins
- `GetModuleStats()` returns an ordered array instead of a module-id-keyed table

## [0.6.0] - 2026-10-10

Stable release of the 0.6.0 line (previously shipped as 0.6.0-alpha.1 and 0.6.0-beta.1). Addon
code is unchanged from those prereleases.

### Added
- Separate "Warcraft Jokes" content database (`Modules/WarcraftJokes.lua`) with its own config tab, enable toggle, raid/party settings, prefix, and content editor
- Warcraft Jokes defaults to disabled; the selection persists in SavedVariables like every other module
- `Migrations.lua`: one-time, idempotent migration that carries user deletions across content moved between modules (Dad Jokes -> Warcraft Jokes) and prunes the stale deletions from the source
- Start-up message now reports a per-module content breakdown and skips databases with no content
- Per-module descriptor pools for the start-up message (guild quotes get "pearls of wisdom"-style words instead of joke names)
- Help line on each content tab explaining that enabled modules are pooled into one random pick

### Changed
- 84 Warcraft/Warcraft-character-specific jokes moved out of Dad Jokes into the new database (Dad Jokes 1007 -> 923, total content unchanged at 1007)
- Dad Jokes `dbVersion` bumped 2 -> 3 to reflect the changed default content
- Config tab bar moved to a left gutter so additional content tabs cannot overflow the panel
- About tab and Interface Options text updated to list the Warcraft Jokes tab

### Fixed
- `Modules/DadJokes.lua` contained a stray duplicate `}` from the content split, which would have prevented the file from loading
- `GetChecked()` results are normalised to real booleans before being stored, and group tests use a truthy check, so a module stored as `1` by an older client is no longer enabled-but-never-triggering
- `ShowTab` matches the settings tab by identity instead of by hardcoded index, so adding or reordering tabs cannot break the statistics refresh
- `RegisterModule` prints and skips on duplicate registration instead of raising a load-time error that would abort the addon's remaining files

### Technical
- Prefix templates hoisted to a `PREFIX_TEMPLATES` table; `Dadabase.MAX_PREFIX_LENGTH` is computed from the longest template and the content editor's per-line cap is derived from it instead of hardcoded as 195
- Shared `BuildMessage` / `RecordUsage` / `PlaySelectedSound` helpers in `Core.lua`, and a single instance/raid/party branch shared by the automatic trigger and the manual commands
- `DatabaseManager:InvalidateCache(moduleId)` is now the only place cache clearing happens; read-only `GetContentCount(moduleId)` added for Config stats, status, and the load message
- `GetContentSummary()` sorts by module name so the start-up breakdown is stable between logins
- `Config:BuildModuleContent` split into widget factories (`AddCheckbox`, `AddHelpText`, `AddSectionLabel`, `AddWarningBanner`)
- Random-content pick reuses a scratch table instead of allocating one per trigger
- Default sound centralised as `Dadabase.DefaultSound`; cooldown command captures its number once

See `0.6.0-alpha.1` and `0.6.0-beta.1` below for the full breakdown of the development line.

## [0.6.0-beta.1] - 2026-10-10

Promotes the 0.6.0-alpha.1 build to the beta channel after in-game alpha testing. Addon code is
unchanged from 0.6.0-alpha.1 apart from the version bump.

### Changed
- Promoted to beta after alpha testing passed in-game: left-gutter tab layout, the
  SavedVariables migration for moved jokes, the start-up per-module breakdown, the new content
  tab, and content editor save/reset all behaved as intended
- Version bumped 0.6.0-alpha.1 -> 0.6.0-beta.1

## [0.6.0-alpha.1] - 2026-10-08

### Added
- Separate "Warcraft Jokes" content database (`Modules/WarcraftJokes.lua`) with its own config tab, enable toggle, group settings, prefix, and content editor
- Warcraft Jokes defaults to disabled; the selection is persisted in SavedVariables like every other module
- Default prefix for the Warcraft Jokes module ("And now, for a/an <adjective> Warcraft joke: ")
- The start-up content count, `/dadabase status`, and the Settings statistics now include the Warcraft Jokes database (it already iterates all registered modules)
- Start-up message now reports a per-module breakdown and skips databases with no content
- Per-module descriptor pools for the start-up message (guild quotes get "pearls of wisdom"-style words instead of joke names)
- Tab bar moved to a left gutter so additional content tabs cannot overflow the panel
- Help line on each content tab explaining that enabled modules are pooled into one random pick
- `Migrations.lua`: one-time migration that carries user deletions across content moved between modules (Dad Jokes -> Warcraft Jokes), and prunes the stale deletions from the source module

### Changed
- 84 Warcraft/Warcraft-character-specific jokes moved out of Dad Jokes into the new database (Dad Jokes 1007 -> 923, total content unchanged at 1007)
- Dad Jokes `dbVersion` bumped 2 -> 3 to reflect the changed default content
- `ShowTab` matches the settings tab by identity instead of by hardcoded index
- About tab and Interface Options text updated to list the Warcraft Jokes tab

### Fixed
- `Modules/DadJokes.lua` had a stray duplicate `}` from the content split, which would
  have failed to load the file in-game

### Cleanup
- `GetChecked()` results are normalised to real booleans before being stored, so
  SavedVariables stay clean and legacy `1` values still count as enabled
- `Config:BuildModuleContent` split into widget factories (`AddCheckbox`, `AddHelpText`,
  `AddSectionLabel`, `AddWarningBanner`) and section helpers
- `local DB` renamed to `Manager` in `Config.lua` and `Database.lua` to distinguish the
  manager from the SavedVariables table
- Prefix templates hoisted to a table; the content editor's per-line cap is derived from
  the longest possible prefix instead of hardcoded as 195
- Shared helpers in `Core.lua`: `BuildMessage`, `RecordUsage`, `PlaySelectedSound`, and a
  single instance/raid/party branch used by both the automatic trigger and the manual
  commands
- `DatabaseManager:InvalidateCache(moduleId)` and read-only
  `DatabaseManager:GetContentCount(moduleId)` added
- `RegisterModule` prints and skips on duplicate registration instead of raising a
  load-time error
- Cooldown command captures its number once instead of matching twice; redundant
  `for moduleId, _ in pairs` cleaned up
- Default sound constant centralised in `Database.lua`
- Random-content pick reuses a scratch table instead of allocating one per trigger

## [0.5.4-beta.1] - 2026-10-04

### Added
- Compatibility with WoW 12.1.5

## [0.5.3]

### Added
- Compatibility with WoW 12.1

## [0.5.2] - 2026-06-09

Stable release of the 0.5.2 line (previously shipped as 0.5.2-alpha and 0.5.2-beta.1). Addon code is unchanged from those prereleases.

### Added
- Compatibility with WoW 12.0.7

### Fixed
- Guild Quotes messages near the length limit are no longer silently truncated -- the per-line content cap now accounts for the longest generated prefix (60 bytes), so a max-length entry plus its prefix fits in one chat message
- Content editor now reloads from saved content after Save, so over-length/sanitized lines that were not stored no longer linger on screen behind a "Saved!" message
- Config panel now resyncs its controls from saved settings when reopened and after `/dadabase on`, `off`, and `cooldown`, so the displayed state no longer drifts from the actual settings
- Message and custom-prefix truncation is now UTF-8 aware and will not split a multibyte character mid-sequence

### Changed
- Updated TOC Interface version to 120007, 120005
- `/dadabase say` and `/dadabase guild` now commit their cooldown only when a message is actually sent, so a "no content" result no longer consumes the 3-second window

### Technical
- `GetRandomContent()` uses a weighted two-step pick instead of materializing the full content pool on every trigger (no per-item allocation; identical uniform distribution)
- Default-prefix `adjectives`/`vowels` tables hoisted to file scope (allocated once instead of per message)
- Version-bump migration only computes the effective-content count when debug is enabled
- `GetEffectiveContent()` documented as returning a shared read-only table
- `pendingMessage` is cleared on `PLAYER_LEAVING_WORLD` for symmetry with `encounterActive`
- Removed dead code: vestigial `_` parameter in `GetRandomContent()`, the unread legacy `moduleDB.triggers` field (now pruned from saved profiles), an unused duplicate `MAX_CHAT_MESSAGE_LENGTH` constant in Config, unused `inInstance` locals, and a stale `500 chars` comment
- Release workflow: dropped the doubled `.zip` extension from the CurseForge upload filename and bumped `actions/checkout` to v5 (Node 24)

## [0.5.2-beta.1] - 2026-06-04

Promotes the 0.5.2-alpha build to the beta channel (same addon code) and includes release-workflow fixes made since the alpha.

### Changed
- Promoted to beta after alpha testing; addon code unchanged from 0.5.2-alpha

### Technical
- Release workflow: dropped the doubled `.zip` extension from the CurseForge upload filename
- Release workflow: bumped `actions/checkout` v4 -> v5 (Node 24) to resolve the Node 20 deprecation

## [0.5.2-alpha] - 2026-06-03

### Added
- Compatibility with WoW 12.0.7

### Fixed
- Guild Quotes messages near the length limit are no longer silently truncated -- the per-line content cap now accounts for the longest generated prefix (60 bytes), so a max-length entry plus its prefix fits in one chat message
- Content editor now reloads from saved content after Save, so over-length/sanitized lines that were not stored no longer linger on screen behind a "Saved!" message
- Config panel now resyncs its controls from saved settings when reopened and after `/dadabase on`, `off`, and `cooldown`, so the displayed state no longer drifts from the actual settings
- Message and custom-prefix truncation is now UTF-8 aware and will not split a multibyte character mid-sequence

### Changed
- Updated TOC Interface version to 120007, 120005
- `/dadabase say` and `/dadabase guild` now commit their cooldown only when a message is actually sent, so a "no content" result no longer consumes the 3-second window

### Technical
- `GetRandomContent()` uses a weighted two-step pick instead of materializing the full content pool on every trigger (no per-item allocation; identical uniform distribution)
- Default-prefix `adjectives`/`vowels` tables hoisted to file scope (allocated once instead of per message)
- Version-bump migration only computes the effective-content count when debug is enabled
- `GetEffectiveContent()` documented as returning a shared read-only table
- `pendingMessage` is cleared on `PLAYER_LEAVING_WORLD` for symmetry with `encounterActive`
- Removed dead code: vestigial `_` parameter in `GetRandomContent()`, the unread legacy `moduleDB.triggers` field (now pruned from saved profiles), an unused duplicate `MAX_CHAT_MESSAGE_LENGTH` constant in Config, unused `inInstance` locals, and a stale `500 chars` comment

## [0.5.1] - 2026-04-16

### Added
- Compatibility with WoW 12.0.5
- Support for wipe detection in Ritual Sites and other Scenario-based instances

### Fixed
- Fixed shortstop joke (shortstop is between 2nd and 3rd base)
- Fixed missing apostrophes in two jokes ("Im" -> "I'm")
- Shortened 4 jokes that exceeded the 205-character message limit

### Changed
- Updated TOC Interface version to 120005, 120001 (multi-version support)
- Removed unused `triggerType` parameter from `TriggerContent`

## [0.5.0] - 2026-03-20

### Fixed
- Addon no longer posts "This wipe is now canon" when all content modules are disabled -- it stays silent instead
- LFG dungeons now correctly check the Parties group setting instead of Raids (LFR still checks Raids)
- Reset to Defaults button now properly invalidates content cache so changes take effect immediately
- `/dadabase say` and `/dadabase guild` commands now respect the global enable/disable toggle
- `encounterActive` state no longer becomes stale after disconnect or leaving a group mid-encounter
- Corrupted joke entries repaired (10 entries with garbled/missing text)

### Changed
- `GetCurrentGroup()` returns content group and chat type separately, properly distinguishing LFR (raid) from LFG (party) while both route to INSTANCE_CHAT
- Extracted `SendManualContent()` and `GetManualChatChannel()` helpers, removing duplicated code between `/dadabase say` and `/dadabase guild`
- `/dadabase cooldown` slash command now capped at 600 seconds (matching the config slider)
- Removed ~118 duplicate and near-duplicate dad jokes (1125 down to 1007)
- Dad jokes database version bumped to 2 -- existing users get cleaned defaults while preserving custom additions and deletions

### Technical
- `GetRandomContent()` returns `nil, nil` when content pool is empty instead of a fallback string
- Unused `trigger` parameter in `GetRandomContent()` marked as `_`
- Removed unreachable `return` statements after `error()` calls in `SetEffectiveContent()`
- Simplified dbVersion migration debug output (removed misleading "added X new items" counter)
- Registered `PLAYER_LEAVING_WORLD` event to reset encounter state on zone transitions

## [0.4.3] - 2026-02-22
### Fixed
- Increased SendContent delay from 0.1s to 0.5s to reliably escape protected frame context on raid and party wipes
- Added INSTANCE_CHAT routing for LFR/LFD groups via IsInGroup(LE_PARTY_CATEGORY_INSTANCE)

## [0.4.2] - 2026-02-11
### Fixed
- Bug with icon.tga not adding

## [0.4.1] - 2026-02-06
### Fixed
- Bug with sending messages too quickly after wipe, introduced delay
 
## [0.4.0] - 2026-02-03

### Added
- Custom prefix support per module (enable/disable, custom text input with 50 character limit)
- Visual divider separating auto-save settings from manual-save content editor
- Content Editor section clearly labeled with explicit save instructions
- Save Changes and Reset to Defaults buttons now contained within editor frame with divider line
- Buttons disabled until text changes are detected (clearer UX for what requires saving)
- Helper functions for dynamic tab positioning (CreateTabButton) and control state management (SetControlState)
- Consolidated SanitizeText utility function for input sanitization

### Changed
- Simplified triggers UI by removing "Personal death" option (only wipe triggers remain)
- Combined trigger and group sections into single "Trigger on wipes in:" section
- Reduced randomized adjectives from 110 to 40 most fitting options
- Renamed "Saved Variables (legacy)" section to "Global Settings" for clarity
- Changed "Content" label to "Content Editor" to emphasize editor functionality
- Updated instructions text to explicitly mention "Save Changes" button
- Extracted sound options to SOUND_OPTIONS constant for easier maintenance
- Tab button positioning now uses dynamic helper function instead of hard-coded offsets
- Maximum global cooldown increased from 60 seconds to 600 seconds (10 minutes)
- Settings panel integration redesigned - Options > Addons > Tarball's Dadabase now shows a simple panel with a button to open the full configuration dialog
- Tab button positioning now uses absolute positioning for consistent layout regardless of display method
- Content entry max length reduced to 205 characters (from 255) to accommodate 50 character prefix without exceeding 255 char message limit

### Fixed
- **Critical:** SavedVariables declaration in TOC file (was TarballsDadabase, corrected to TarballsDadabaseDB) - settings and statistics now persist across restarts
- **Critical:** Removed message splitting code that caused taint issues - content now limited to 205 chars to ensure prefix + content always fits in 255 char limit
- **Critical:** Added message length validation before sending to prevent Lua errors if content exceeds 255 characters (handles legacy data or manually edited SavedVariables)
- Removed dead code: 3 unused legacy functions (AddContent, RemoveContent, GetContent) - 43 lines removed
- Removed orphaned death trigger logic from Database.lua after PLAYER_DEAD event was removed
- Config panel toggle bug when switching between `/dadabase` command and Options menu (now uses IsVisible() instead of IsShown())
- Config panel no longer attempts to embed in Settings window, preventing button overflow and display issues
- Custom prefix controls now properly gray out when "Enable prefix" is toggled off
- Manual commands now validate content exists and provide helpful error messages

### Technical
- Simplified SendContent() function - removed all message splitting logic (120+ lines removed)
- All messages now sent directly without timers to avoid taint issues with protected functions
- Content length validation enforced at save time (205 char max per entry)
- Consolidated all sanitization logic into single DB:SanitizeText() function (DRY principle)
- Trigger logic simplified: module enabled + group match = triggers (no longer checks triggers.wipe)
- RefreshControls function reduced from 58 to 38 lines using SetControlState helper
- UpdatePrefixControls() function manages custom prefix control states based on prefix enabled flag
- Removed SetModuleTrigger() function (dead code, never called)
- Removed triggers from module defaultSettings (new installs don't need them)
- Triggers field preserved in existing SavedVariables for backward compatibility but no longer used

## [0.3.0] - 2026-02-01

### Added
- Multiple content types (Dad Jokes, Demotivational, Guild Quotes)
- Global enable/disable toggle in Settings tab to override all module settings
- Red warning banner on module tabs when addon is globally disabled
- Statistics tracking showing content count and times told per module
- Statistics now increment for manual commands (`/dadabase say`, `/dadabase guild`)
- Sound effects with dropdown selection (15 short, punchy sound effects)
- Test button next to sound effect dropdown to preview selected sound
- About tab with usage instructions, GitHub link, and thank you message
- Tooltips on disabled controls explaining addon is globally disabled or module is disabled
- Clarifying help text for cooldown setting explaining its behavior
- Multi-line text editor for content management (one item per line)
- Save Changes button with visual feedback in configuration UI
- Save Changes button now disabled until content is actually edited
- Reset to Defaults button to clear all user customizations
- Dynamic prefixes for all content types with 108 randomized adjectives
  - Dad Jokes: "And now, for a [adjective] dad joke: "
  - Demotivational: "And now, for a [adjective] motivational quote: "
  - Guild Quotes: "And now, for some [adjective] famous words from a friend: "
- Automatic grammar handling (a/an) based on adjective
- Flexible trigger system (wipes, personal death)
- Group targeting (raids, parties)
- 1100+ dad jokes and puns
- 60+ demotivational sayings
- `/dadabase on` and `/dadabase off` commands
- `/dadabase say` command for manual content sharing
- `/dadabase guild` command for guild chat
- `/dadabase status` command with detailed information
- `/dadabase debug` command for troubleshooting
- Migration system for existing SavedVariables data
- Rate limiting on manual commands (3 second cooldown)
- Content caching system for performance with large datasets
- Comprehensive input validation and sanitization
- Error handling for all critical operations
- Command hint in startup message
- Modular architecture for easy expansion

### Changed
- Sound effects now only play when Test button is clicked (not on dropdown selection)
- Replaced long sound effects with shorter ones suitable for raid announcements
- About tab now appears first in the configuration panel (before Settings)
- All tab buttons widened to 120-130px for better text display
- Configuration panel height increased to 650px to prevent content overlap
- Module enable checkbox now always active (allows configuration when globally disabled)
- Module tab controls now gray out dynamically when module is disabled (in addition to global disable)
- `/dadabase say` and `/dadabase guild` commands now ignore trigger and group settings, only respecting module enabled state
- `/dadabase status` command now formatted better with statistics included
- Content storage system now tracks only user changes (additions/deletions) instead of full content arrays
- Default content is now stored in addon code rather than SavedVariables
- Configuration UI replaced scrollable list with individual delete buttons with a text editor
- SavedVariables structure now uses `userAdditions` and `userDeletions` arrays
- DB versioning now preserves user deletions (deleted jokes stay deleted on upgrade)
- Debug output now properly conditional (no spam in chat on load)
- All magic numbers replaced with named constants
- Refactored to modular architecture
- Each content type has its own configuration tab

### Fixed
- Sound effect test button now properly plays sounds using numeric SOUNDKIT IDs
- Corrected sound effect IDs (removed incorrect ones causing voice lines)
- Personal death trigger now works when solo (not just in groups)
- Personal death trigger no longer requires group checkboxes to be enabled
- Guild Quotes text editor now accepts input (click handlers on parent frames)
- Manual commands (`/dadabase say`, `/dadabase guild`) no longer return "dadabase is empty" when modules are enabled but triggers/groups are not configured
- Race condition in SendContent that could bypass cooldown
- Message length validation prevents exceeding WoW's 255 character limit
- Memory leak from recreating tooltip handlers on every refresh
- Empty contentPool now returns valid moduleId instead of nil
- Initialization order errors with comprehensive nil checks
- Content management now handles large datasets (1100+ items) efficiently with caching
- New default content in updates automatically appears without restoring deleted items
- SavedVariables file size reduced significantly for users with default content
- Various typos in dad jokes

### Technical
- `GetEffectiveContent()` function merges defaults with user changes at runtime with caching
- Content cache automatically invalidates on any content modification
- `SetEffectiveContent()` includes comprehensive type validation and error handling
- `GetRandomContent()` now returns both content and moduleId for prefix handling
- `GetRandomContent()` supports optional `ignoreTriggers` parameter for manual commands
- `GetContentPrefix()` function generates dynamic prefixes with 108 randomized adjectives
- Input sanitization strips WoW formatting codes (colors, hyperlinks, textures, encrypted text)
- Race condition prevention in SendContent using pendingMessage flag
- Math.random properly seeded for better randomness (when available in environment)
- All magic numbers replaced with named constants
- Tooltip handlers reused instead of recreated to prevent memory leaks
- Backward compatibility maintained for legacy functions

## [0.2.0] - 2025-01-XX

### Added
- Configuration panel
- Slash commands

## [0.1.0] - 2025-01-XX

### Added
- Initial release
- Basic dad joke functionality on raid wipes
