# Code Review — Tarball's Dadabase (2026-11, Lua deep pass)

Scope: all Lua in the repo (`Core.lua`, `Database.lua`, `Migrations.lua`, `Config.lua`,
`Modules/*.lua`, `Tests/wow_stub.lua`) plus the TOC, `.pkgmeta` and CI. Goal was cleanup,
dead code, idiomatic Lua, module boundaries, comment quality, and any *real* performance
work — plus an answer to "how do addons know they are out of date?" (§7).

**Status legend:** `[applied]` done in this pass (harness green: **57 checks, 0 failures**),
everything else is catalogued with a suggested fix and deliberately **not** applied.

§1–§8 are the original review. **§9 is the follow-up pass** shipped as `0.6.3-alpha.1`: the
WoW-adjacent joke move, TOC provenance metadata, the package-ahead workflow, and lint.

Line numbers are from the post-cleanup tree.

---

## 1. Verdict

This is a well-built small addon. Before this pass it already had: no `OnUpdate`, a 4-event
footprint, a content cache, a two-step weighted pick that avoids materialising ~1,076 strings
per trigger, SavedVariables stored as *deltas* against shipped defaults, UTF-8-safe
truncation, deterministic ordering where it mattered, and a stub-client test harness. The
previous review (`CODE_REVIEW.md`) was accurate; nothing in it was a false alarm.

What was actually wrong with the code was not perf — it was **shape**:

| Problem | Where | Fixed |
|---|---|---|
| Core.lua held ~130 lines of per-module presentation data (word pools) that belongs to the modules | `Core.lua` | `[applied]` |
| Five near-identical settings setters, each repeating a 3-clause SavedVariables guard | `Database.lua` | `[applied]` |
| A 4-branch `if/elseif` event chain + a 9-branch slash-command chain whose help text was a second, hand-maintained list | `Core.lua` | `[applied]` |
| Version string existed in two places (TOC `## Version` and `Dadabase.VERSION`) and could drift from what the packager publishes | `Core.lua`, TOC | `[applied]` |
| Four module files each carried the same 8-line tab-registration boilerplate | `Modules/*.lua` | `[applied]` |
| A latent table-aliasing bug: SavedVariables stored the module file's *own* `defaultSettings.groups` table | `Database.lua:246` | `[applied]` |
| `Sound` fallbacks were hardcoded numeric SOUNDKIT ids that no longer mean what they claim | `Config.lua`, `Database.lua` | `[applied]` |
| `SOUND_OPTIONS` name lookup duplicated verbatim in two places | `Config.lua` | `[applied]` |
| `RefreshControls` applied enable/disable twice to the same three checkboxes (two lists over one set) | `Config.lua` | `[applied]` |
| `BuildModuleContent` was ~370 lines; `CreateConfigPanel` carried the whole About tab inline | `Config.lua` | `[applied]` |
| Dead code: `container.LoadContent` export, `if not self.modules` guards on a field that is never nil | `Config.lua`, `Database.lua` | `[applied]` |
| `math.randomseed(time())` — actively counter-productive in a shared-state client | `Core.lua` | `[applied]` |

One real robustness bug fixed by inspection: **`ENCOUNTER_END` treated only `success == 0` as a
wipe.** The client has moved between `0/1` and `false/true` encodings over the years; if it ever
sends `false`, the addon silently stops triggering on wipes with no error and no clue for the
user. Now `(success == 0 or success == false)`, with a harness check that drives `false`
explicitly (`Core.lua:269`).

---

## 2. Applied in this pass

### Core.lua (536 → 511 lines)

1. **`[applied]` Version comes from the TOC.** `GetAddOnMetadata(ADDON_NAME, "## Version")`,
   behind `C_AddOns.GetAddOnMetadata or GetAddOnMetadata`. The TOC is what
   `BigWigsMods/packager` names release files after (`-n "{package-name}-{project-version}"`)
   and what CurseForge/WowUp compare against the hosted release, so it should be the only
   place the string is written. Harness asserts runtime == TOC.
2. **`[applied]` Event handler table with by-name dispatch.** Registration is now derived from
   the table (`for event in pairs(handlers) do frame:RegisterEvent(event) end`), so an event
   cannot be handled without being registered or vice versa; handlers are named functions
   (readable stack traces) and `ADDON_LOADED`'s 40 lines came out of the closure.
   ⚠️ Worth keeping in mind: handlers **must** keep the `(self, event, ...)` signature — my
   first version dropped `event` and every later argument shifted by one, which showed up as
   "no message sent on wipe" rather than an error. The harness caught it in seconds; the
   comment at `Core.lua:211` records it.
3. **`[applied]` Settings defaults as data** (`SETTING_DEFAULTS` + loop) instead of six
   `if X == nil then` blocks. Adding a setting is now one line. Comment explains *why* these
   are applied at load and per-module defaults at `ADDON_LOADED` (module files must have run
   first) — that asymmetry was undocumented.
4. **`[applied]` Slash commands as a registry** with help generated from it, plus `/dadabase
   help`. Previously nine `print` lines duplicated nine `elseif` branches and had already
   drifted in wording. Unknown input now says `Unknown sub-command: xyz` before the help
   instead of silently printing help, and `cooldown` reports a usage line for garbage instead
   of falling through to "unknown" (it also no longer accepts `1.5`/`1e2`-style input).
5. **`[applied]` `math.randomseed(time())` removed.** WoW seeds the Lua RNG itself and every
   addon shares that one stream, so re-seeding from a 1-second clock at load time *increases*
   the chance that two raid members who `/reload` in the same second tell the same joke in the
   same order. This closes prior item I-19 rather than documenting it.
6. **`[applied]` `TRIGGER_INSTANCE_TYPES` set** replaces `t ~= "party" and t ~= "raid" and t ~=
   "scenario"`; the skip message now reports the actual instance type.
7. **`[applied]` `Manager:SetAllModulesEnabled(bool)`** — the `/dadabase on|off` twin loops
   deleted.
8. **`[applied]` Word pools moved to the modules** (see §4).
9. **`[applied]` Login debug block wrapped in `if TarballsDadabaseDB.debug then`.** The three
   `DebugPrint(...)` lines were evaluating `Manager:GetTotalContentCount()` and looping the
   summary on every login even with debug off — arguments are evaluated before the call, so
   `DebugPrint`'s early return cannot save you. (Note added at `Core.lua:76`.)

### Database.lua (590 → 662 lines, most of the growth is comments)

10. **`[applied]` Latent aliasing bug fixed.** `Initialize` stored
    `module.defaultSettings.groups` *by reference* into
    `TarballsDadabaseDB.modules[id].groups`, so `SetModuleGroup` mutated the module file's own
    defaults table for the rest of the session. Harmless today only because nothing re-reads
    the defaults after init — which is exactly the kind of thing that breaks six releases
    later. Now `copyTable(...)`; harness asserts non-identity.
11. **`[applied]` Settings writes go through one door.** `GetModuleSettings` (already existed,
    used by exactly one caller) is now the single SavedVariables access point; the five setters
    are 3 lines each via a private `writeSetting`, and `SetCustomPrefix` documents the invariant
    that makes the 50-byte cap safe against the chat budget (`MAX_PREFIX_LENGTH` is derived from
    60-byte *default* templates, so any allowed custom prefix fits too — raise one, raise the
    other).
12. **`[applied]` Deterministic iteration** in `GetRandomContent`, `GetTotalContentCount`,
    `GetContentSummary` (registration order over `moduleOrder` instead of `pairs`). The
    weighted pick was already uniform either way; this removes the last `pairs`-order
    dependencies from user-visible code paths.
13. **`[applied]` Dead defensive guards removed** (`if not self.modules`, duplicated
    `TarballsDadabaseDB.modules` nil checks) where the field is assigned at file scope and
    never nil'd; kept the ones that guard a genuinely-uninitialized profile.
14. **`[applied]` `Dadabase.DefaultSound` no longer falls back to the literal `888`** but to
    the first SOUNDKIT entry the client actually has.
15. **`[applied]` `descriptors`** accepted by `RegisterModule`, stored, and served by
    `Manager:GetRandomDescriptor` with a `Manager.defaultDescriptors` fallback.

### Config.lua (977 → 1,010 lines; `BuildModuleContent` 370 → 119)

16. **`[applied]` `BuildContentEditor(container, moduleId, moduleDB, contentLabel)` extracted**
    (`Config.lua:543`): bordered frame, scroll frame, EditBox, Save/Reset bar, line parsing and
    change tracking. `BuildModuleContent` is now readable as a layout script.
17. **`[applied]` `BuildAboutTab(tab)` extracted** (`Config.lua:132`) — 70 lines of static text
    and its `aboutYOffset` ladder moved out of the panel wiring.
18. **`[applied]` `RegisterModuleTab` defaults `buildContent`** to the generic editor, deleting
    the four identical `buildContent = function(...) BuildModuleContent(...) end` closures in
    the module files. A bespoke tab is still one keyword away.
19. **`[applied]` `CreateTabButton` appends to `tabButtons` itself.** Button position is derived
    from `#tabButtons`, so the old contract ("callers must insert immediately after, in the
    same order") was a layout-corruption hazard one reordered line away.
20. **`[applied]` One control list, one pass.** `moduleControls` and `controlsWithTooltips`
    were the same three checkboxes; `RefreshControls` ran `SetControlState` over both, i.e.
    every refresh enabled/disabled and recoloured each control twice.
21. **`[applied]` `SoundNameFor(id)`** replaces the duplicated 6-line lookup and the two
    hardcoded `"Level Up"` defaults.
22. **`[applied]` Sound options built from `SOUNDKIT` at load**; rows whose key the client lacks
    are dropped. A stale numeric id is worse than a missing row: the row looks selectable and
    `PlaySound` fails. (Closes prior I-9. The count is now "as many as your client has" —
    README updated.)
23. **`[applied]` `SetDirty()` funnel in the editor** (`Config.lua:633`). Both buttons move
    together and only on a clean↔dirty transition; `OnTextChanged` is the addon's only
    per-keystroke handler, so it is now one comparison and usually an early return, and
    `Enable`/`Disable` (which touch widget state and alpha) no longer run per keystroke.
24. **`[applied]` Sanitize fast path on Save** (`Config.lua:697`): every WoW formatting code
    starts with `|`, so one plain `line:find("|", 1, true)` decides whether the 6-gsub sanitizer
    has anything to do — ~6 passes instead of ~5,600 on a 923-line Dad Jokes save.
25. **`[applied]` Dead export removed**: `container.LoadContent = LoadContent` had no external
    caller; the editor now loads itself at the end of `BuildContentEditor` and the caller does
    not reach back in.
26. **`[applied]` Comment fixes**: the "drift from the the database" typo, the Save/Reset
    gating rationale relocated with the code it describes, and the `SetMaxLetters(0)` decision
    documented (no cap on the buffer: truncating a 900-line paste mid-entry would corrupt
    content silently — the per-line cap is enforced on Save instead).

### Modules (four files)

27. **`[applied]` Each module now declares its own `descriptors`** and registers a tab in one
    line. `Modules/GuildQuotes.lua` is 36 lines and reads as data.

### Tests (`Tests/wow_stub.lua`, 408 → 692 lines, 18 → 57 checks)

28. **`[applied]` `GetAddOnMetadata` stub** that reads the real TOC, so the TOC↔runtime version
    link is actually exercised (and `readTocFiles` now shares the same parsed text).
29. **`[applied]` New checks:** version matches TOC; each module's start-up noun comes from its
    own pool; saved `groups` is not the module's default table; a wipe reported as `false`
    still sends; unknown sub-command is reported; help lists all nine commands; `cooldown`
    applies / rejects garbage / clamps at 600; `/dadabase on|off` move every module; and the
    **Save path end-to-end** (formatting codes stripped, blanks dropped, duplicates collapsed,
    over-length line skipped — and committed while the module is disabled, which must stay
    possible).
30. **`[applied]` Stale stub key removed** (`UI_ORDERHALL_TALENT_READY_TOOST` — a typo'd
    duplicate of the real key; harmless in a stub, but it teaches the wrong name).
31. Two bugs in the *new tests* were caught and fixed while writing them: a missing `callSlash`
    (test asserted on a command it never ran) and drawing a fresh random descriptor *inside* the
    search loop, which made the check fail at random. Both are worth remembering as harness
    anti-patterns.

---

## 3. Open findings (not applied)

### P1 — worth doing next

**O-1. SavedVariables is append-only forever.** `TarballsDadabaseDB.modules[x]` and
`.stats[x]` are never pruned. Rename or drop a module and the old entry — with its
`userAdditions`/`userDeletions` — sits in the saved file for the life of the account, and if
the id is ever reused the old deltas silently apply to new content. Do **not** prune in
`Initialize`: a module that is temporarily absent (bundling change, load error) would lose the
user's data. The safe shape is a version-gated pass in `Migrations.lua` that moves unknown
entries to `TarballsDadabaseDB.retired[id]` (recoverable, and the file stops growing) under its
own one-time flag.

**O-2. Two migrations live in the wrong file.** `Initialize` still contains the legacy
`content` array → delta-pair conversion (`Database.lua:259`) and the `moduleDB.triggers = nil`
prune (`:305`). Both are one-time SavedVariables fixups; `Migrations.lua` exists for exactly
this and is already called at the end of `Initialize`. Moving them leaves `Initialize` with a
single job: make the profile match the current schema. Comments at both sites now point here.

**O-3. A module with no prefix template silently gets no prefix.** `GetContentPrefix` looks in
`PREFIX_TEMPLATES` (`Database.lua:78`) and returns `""` when the id is absent — so adding a
fifth database compiles, runs, passes the harness and quietly changes message formatting. Same
class of bug as the old `BuildTabs` crash and the `GetContentPrefix` gap noted for Warcraft
Jokes. Fix (Tier 2, ~30 lines): move the template into `RegisterModule({ prefixTemplate = ... })`
next to `descriptors`, fall back to a generic `"And now, for {article} {adjective} {descriptor}: "`,
and make the longest-prefix measurement lazy (`Manager:GetMaxPrefixLength()`) — it must become
lazy because `Config.lua:29` currently reads `Dadabase.MAX_PREFIX_LENGTH` at *load* time, which
only works while the templates live in `Database.lua` (loaded before `Config.lua`). While you're
in there: the shared adjective pool is generic; `warcraftjokes` deserves its own ("Lag-terning",
"lore-accurate", "tank-tastic") — prior improvement A.2, still open.

**O-4. `RegisterModule` and `RegisterModuleTab` can disagree, silently.** A module with no tab
is unreachable; a tab for an unregistered module builds a blank panel. I deliberately did **not**
fold the tab list into the module registry (§4), so the cheap guarantee is a check at the end of
`Initialize`: for each registered module without a tab, `print` a line (debug) — or, stricter,
make the harness assert the two id sets are equal. The harness currently asserts
`#panel.tabs == 2 + #Config.moduleTabs`, which passes for an empty registry.

**O-5. `Migrations.contentMoves` is keyed by pair, so it can only ever fire once per pair.**
`[applied in 0.6.3-alpha.1]` Done before the move, as recommended: entries may carry their own
`key`, and the 0.6.3 batch uses `"dadjokes->warcraftjokes@0.6.3"` plus an explicit `items` list
(the frozen record of what moved). Harness coverage asserts a deletion follows the line, the
source is pruned, and a second `Run()` changes nothing.

**O-6. `string:trim()` is client-provided, not Lua 5.1.** Used in `Core.lua`, `Config.lua`
(and `SanitizeText`). Verified working in the 0.6.0 alpha, so not a bug — but note the harness
defines its own `string:trim`, so **CI could never catch its absence**: the stub papers over
exactly the risk this dependency carries. If you want the guarantee, add a private
`local function Trim(s)` to one file (or `Dadabase.Trim`) and stop touching a global-ish
method that the client owns. Related: prior item I-2's conclusion stays valid.

**O-7. Custom prefix: 50 *characters* in the widget, 50 *bytes* in storage** (prior I-12).
`SetMaxLetters(50)` lets a player type 50 é = 100 bytes, then `TruncateToBytes(prefix, 50)`
silently keeps 25. Either validate on `OnEnterPressed` and say so in the status line, or raise
the widget cap to 25 characters so the two agree. Small, but it is a promise the UI makes.

### P2 — polish with a real user-facing edge

**O-8. `Config:BuildModuleContent` returns silently if the module DB is missing** (prior I-13):
blank tab, no explanation. A `GameFontHighlightRed` line ("module not initialized — /reload")
costs three lines.

**O-9. `pendingMessage` is a skip, not a queue** (prior I-11) and manual sends do not share the
flag. Two wipes inside 0.5 s → one joke, silently. Behaviour is fine; the README does not say
it. One sentence in README is the fix.

**O-10. Wipe detection is instance-only** (prior I-10): `TRIGGER_INSTANCE_TYPES` excludes
outdoor/world boss wipes, while the UI says "Raids (includes LFR)" / "Parties (includes LFG)".
Documented in `Core.lua:33` now and here; whether to widen it is a product call.

**O-11. Panel has no Esc-to-close** (the template's ✕ works) and is not a `UISpecialFrame`, so
Settings/other panels can end up under it. Low-stakes for a joke addon.

**O-12. `C_Timer.After(STATUS_CLEAR_DELAY, ...)` closures are not tracked.** If Save is clicked
and the panel closed/reopened within 3 s, an old timer clears a status label that a newer action
may have just set. Cosmetic; store the timer and `CancelTimer`, or stamp a generation counter
and compare inside the closure.

**O-13. `GetEffectiveContent` returns a fresh `{}` on the error paths** (unregistered module /
profile not yet seeded). A shared `local EMPTY = {}` would save an allocation and — given the
documented read-only contract — is safe. Take it or leave it; the contract is the real risk here,
not the allocation (prior item C.17 stays open).

**O-14. No lint or type-checking in CI.** `[applied in 0.6.3-alpha.1]` `.luacheckrc` (the global
list extracted from compiled bytecode, not guessed), a `lint` job in `test.yml`, and `.luarc.json`
for the editor. `Tests/wow_stub.lua` is excluded from lint — see the comment in `.luacheckrc`.

The harness is a *behaviour* net; it cannot see an
unused local, a shadowed upvalue, or a typo'd global (which in Lua silently becomes a new global).
Two cheap additions:
- a `.luacheckrc` with `std = "lua51"` plus the WoW globals this addon touches (`Dadabase`,
  `TarballsDadabaseDB`, `SOUNDKIT`, `CreateFrame`, `C_Timer`, `SlashCmdList`, `SLASH_*`,
  `UIDropDownMenu_*`, `Settings`, `GameTooltip`, `IsIn*`, `SendChatMessage`, `PlaySound`,
  `GetTime`, `GetAddOnMetadata`, `C_AddOns`, `table.wipe`, `strtrim`…) and a CI step;
- a `.luarc.json` for `lua-language-server` (Zed's Lua support reads it; `.zed/settings.json` is
  currently empty) so the editor flags the same things while typing.

### P3 — cosmetic / judgement calls

- **O-15.** Magic layout numbers everywhere in `Config.lua` module tabs (`-60, -100, -130, -160,
  -195, -225, -255, -285, -305, -350, -370, -400, -425`). The About tab now uses a single
  downward cursor; module tabs would read the same way with a `y` accumulator (or named
  constants per section). Only worth doing when a section is added — which is likely, since
  pooling/descriptor work suggests more per-module controls are coming.
- **O-16.** `SetControlState` still mixes enable/disable, greying, and tooltip wiring. Left
  alone (prior item C.11): the tooltip-state closure is what stops handlers being rebuilt on
  every refresh, and splitting it is a wash.
- **O-17.** `GetTotalContentCount` and `GetContentSummary` overlap; both now delegate to
  `GetContentCount`, which is the useful part of prior C.13. A comment at `Database.lua:411`
  records why they are not merged (a scalar and a display list should not share a shape).
- **O-18.** Namespace naming: `Dadabase` (namespace) vs `TarballsDadabase` (folder) vs
  `TarballsDadabaseDB` (SavedVariables). Leave it — renaming the SavedVariables global is real
  data loss for every user, for cosmetics.
- **O-19.** `Manager.contentCache`, `Manager.modules`, `Manager.moduleOrder` are public on a
  shared table (`Config.lua` used to reach into `moduleOrder` directly; it no longer does). If
  the accidental-mutation risk ever bites, the Lua answer is a read-only proxy metatable in
  debug builds only — not `readonly` (there is none) and not copies per read.
- **O-20.** `[partly applied in 0.6.3-alpha.1]` Now covered: `TruncateToBytes` UTF-8 boundaries
  (1/2/3/4-byte sequences at several caps), content moves + migration idempotence, the prefix
  reservation against the longest shipped line and a max-length custom prefix, each module's
  longest line through the real send path, and the encounter flag surviving `PLAYER_LEAVING_WORLD`.
  Still open: `/dadabase guild` when *in* a guild (the stub always says no), article `a`/`an`
  selection, and `Migrations:Run()` against a real legacy SavedVariables file rather than a
  hand-seeded profile.

  Original blind-spot list: `TruncateToBytes` UTF-8 boundaries (the trickiest
  15 lines in the addon, and no test), the `prefix + longest content ≤ 255` invariant,
  `Migrations:Run()` idempotence on a second login, `a`/`an` article selection,
  `PLAYER_LEAVING_WORLD` state reset, and `/dadabase guild` when not in a guild. Each is 2–4
  lines. The "proxied widget keys" audit at the end is a genuinely good idea — consider making
  it *fail* on an allowlist violation so a typo'd widget method can't hide in that list.
- **O-21.** `SOUND_LABELS` pairs (`{ "Level Up", "LEVEL_UP" }`) could be a map keyed by the
  SOUNDKIT name with the display name as value; current form preserves ordering, which the
  dropdown wants. Fine as is.

---

## 4. Separation vs consolidation — the calls I made

**Separated: per-module vocabulary (applied).** The 30/20/18/20 word pools in `Core.lua` were
Core describing somebody else's content. They now live in the module files as `descriptors`, and
`Manager:GetRandomDescriptor` owns the "pick one, fall back to generic" rule. Net effect:
Core lost its only content-specific block, and `Modules/*.lua` gained only data. A fifth
database no longer needs a Core edit.

**Separated: the content editor (applied).** `BuildContentEditor` is the only part of a module
tab with real behaviour (parsing, sanitizing, change tracking, cache invalidation). `BuildModuleContent`
is now layout; the Save/Reset-gating rationale moved with the code it describes.

**Consolidated: settings writes (applied).** Five setters → `GetModuleSettings` + `writeSetting`.
One place knows the profile might not be initialized yet.

**Deliberately *not* consolidated: `Config.moduleTabs` into the module registry.** The tempting
move is "a module has exactly one tab, so derive tabs from `Manager:OrderedModules()` and delete
`RegisterModuleTab`". I left the two registries alone on purpose:
`DatabaseManager` currently knows nothing about UI, and folding tabs in would make the persistence
layer carry widget builders for a saving of one line per module. Tab order also follows *module
file load order*, which is a TOC-level decision, not a data one. The cost of keeping two lists is
O-4's consistency check, which is 5 lines; the cost of merging is a layering inversion.

**Deliberately *not* split: `Config.lua` (1,010 lines).** It is the biggest file and looks like
the obvious candidate for `Widgets.lua` + `ContentEditor.lua` + `Panel.lua`, but the widget
helpers (`AddCheckbox`, `AddHelpText`, `AddSectionLabel`, `AddWarningBanner`, `CreateTabButton`,
`CreateTabFrame`) are used only by Config's own builders, and `BuildContentEditor` needs
`MAX_CONTENT_ENTRY_LENGTH`, `Manager`, and the editor constants from the same file scope. For a
5-file addon, splitting now buys file-hopping and upvalue plumbing. Revisit when a third consumer
appears (e.g. a per-module "test this content" panel or a bulk-import dialog) — then
`Widgets.lua` is the first cut and `ContentEditor.lua` the second.

**Not split: `Migrations.lua` (84 lines)** is correctly scoped; it just needs O-2's two
additional residents.

---

## 5. Performance — what is actually hot

**There are no high-frequency scans in this addon.** Inventory of everything that runs on its
own: 0 `OnUpdate` scripts, 4 registered events (`ADDON_LOADED`, `ENCOUNTER_START`,
`ENCOUNTER_END`, `PLAYER_LEAVING_WORLD`), 2 timers (0.5 s send escape, 3 s status clear), and
widgets that only cost on click/keystroke. Nothing needs a scan reduced because nothing scans
per frame. The prior review's "there is very little left" was correct.

Ranked by real cost, with what I did:

1. **Typing in the content editor (per keystroke)** — the only per-keystroke code in the addon.
   `editBox:GetText()` on the 923-line Dad Jokes buffer copies ~40 KB across the Lua/C boundary
   every keystroke, then compares it to `originalText`. Applied: state-change-only
   `Enable`/`Disable` via `SetDirty`, so a keystroke that doesn't change dirty-ness does no
   widget work at all. Honest limit: **the copy itself cannot be avoided** while "text reverted
   to exactly what is stored ⇒ disable Save" is the behaviour — there is no cheap
   content-fingerprint on an EditBox (`GetNumLetters` is not documented to count newlines for
   multiline boxes, and a wrong verdict there silently disables Save). If it ever measurably
   stings, the fix is not a cheaper comparison, it is not putting 923 lines in one EditBox: page
   or filter the editor (and that also fixes item 2).
2. **Editor open / Save / Reset (one-shot, ~10 ms class)** — `table.concat` of 923 entries
   (~40 KB string) plus a scroll child sized to `#lines * 14` ≈ **13,000 px tall**. Once per
   open, not per keystroke. Applied: nothing (it is genuinely one-shot); the paging idea above
   is the only real cure, and it is a UX change, not a perf tweak.
3. **Save-time sanitizing (fixed)** — 6 gsubs + trim per line × 923 lines ≈ 5,600 pattern passes
   per click. Now gated behind `line:find("|", 1, true)` (§2.24).
4. **Login (fixed)** — the debug-only summary/total walk ran unconditionally because `DebugPrint`
   arguments are evaluated by the caller (§2.9). `GetContentSummary` + `GetContentCount` still
   materialise all ~1,076 entries into the cache at login, which is required: the weighted pick
   reads those cached arrays, so they are built once and reused for the session.
5. **Trigger path (nothing to do)** — one table-dispatched handler, `IsInInstance` +
   `IsInGroup`/`IsInRaid`, a loop over 4 modules reading cached `#`, one `math.random(total)` +
   one `math.random(count)`, one prefix pair of `gsub`s, `table.wipe` of a module-level scratch
   table. The weighted two-step pick already avoids the only pool-sized allocation. **Do not**
   add a cached "ready pick list" keyed by group+enabled-signature: it is another invalidation
   point in the file with the most bug-prone logic, bought for work that happens once per wipe.
   Prior perf notes 3 and 4 (count-without-materialising, caching only enabled modules) stay
   correctly rejected for the same reason.
6. **Micro, applied in passing:** array iteration (`ipairs(moduleOrder)`) instead of `pairs` over
   a hash in the three counting/selection loops; the two `SOUND_OPTIONS` scan loops replaced by
   `SoundNameFor` (n≤15, and only on panel open/sync).

Memory: `contentCache` holds ~1,076 string references plus array overhead (~60–70 KB) for the
whole session, including disabled modules. Keeping all of it is correct (enabling a module
mid-pull must not require a rebuild) and cheap.

---

## 6. Idiomatic Lua — patterns to keep using, and one to stop

Already right (worth preserving): `[#+1]` appends, `pairs(t)` without the dead `_` value, sets
(`t[item] = true`) for membership tests instead of linear scans, `table.concat` instead of `..`
in loops, `local` aliases for cross-file tables (`Manager`), module-level scratch reuse, closures
over globals for hot state (`lastContentTime`, `pendingMessage`), `pcall` around client calls
that can raise, and one-banner-per-section file layout.

Adopted in this pass:
- **dispatch tables over `if/elseif` chains** for events and commands — O(1)-ish, order-free, and
  it makes "handler exists but is not registered" structurally impossible;
- **data-driven defaults and option lists** (`SETTING_DEFAULTS`, `SOUND_LABELS`) instead of
  repeated nil-checks and literals;
- **forward declaration instead of reordering** (`local PrintHelp` before the command table) —
  the standard Lua answer to mutual reference; note `local function X` after a `local X` creates a
  *second* local, which is how these go wrong;
- **`writeSetting`-style private helper** for "one object, many mutators";
- **shallow copy at the boundary** (`copyTable`) whenever a shipped default would otherwise be
  stored where a user can edit it.

Stop: relying on client-added string methods (`:trim()`) as if they were Lua (O-6); and treating
`DebugPrint("x" .. expensive())` as free (O-2's login case, now fixed).

---

## 7. "How do other addons know an update is available?"

Short answer: **the addon almost never knows. The launcher knows, and the TOC is the contract.**
There is no supported HTTP API for addon Lua, so anything that looks like a live in-game update
check is either reading a value the client already has, or is an unsupported hack. Four distinct
mechanisms are in play:

### 7.1 The client's own "Out of Date" flag (free, you already control it)

The AddOns list compares the addon's `## Interface:` value against the running build's interface
number (major×10000 + minor×100 + patch; `120107` = 12.1.7). If yours is lower, the client labels
the addon out of date. Since 10.x this no longer blocks loading by default (it only blocks with
"Load out of date AddOns" off), which is why your TOC-only drops of 12.0.x were safe. This is
why the repo's habit of updating the TOC per patch *is* an update-notification mechanism: an
un-updated TOC is a visible yellow flag on someone else's character screen.

`GetBuildInfo()` gives you the same numbers in Lua (`locale, major, minor, patch, revision`), so
an addon can compute the current interface integer itself. `C_AddOns.GetAddOnInfo`'s
loadable/fail-reason output is the other route, but its return list has changed across 10.x/11.x
— if you use it, verify against your target patch's API dump rather than trusting a blog post.

### 7.2 AddOn managers — the mechanism you are actually thinking of (cheap, recommended)

CurseForge app, WowUp, Ajour/Wago, Tukui client: none of them run your Lua. They scan
`Interface/AddOns/*/`, read the **TOC**, and ask a host "is there a newer file for project X
that is compatible with interface Y?". The TOC fields are the handshake:

| Field | Who reads it | You have it |
|---|---|---|
| `## Version` | every manager, and the packager's release naming | ✅ `0.6.1-beta.2` |
| `## Interface` | compatibility filter | ✅ 120107, 120105 |
| `## X-Curse-Project-ID` | CurseForge app (note the hyphens) | ✅ 1445988 |
| `X-CurseProjectID` (no hyphens) | WowUp's canonical spelling — add it *as well*; duplicate metadata keys are inert | ❌ |
| `## X-Website` | managers/fallback link-out, and how some find the project page | ❌ |
| `## X-GitHub-Repo: user/repo` | WowUp's GitHub source | ❌ (you ship from GitHub) |
| `## X-WoWI-ID` / `## X-Tukui-ProjectID` / `## X-Wago-ID` | wowi.io / Tukui / Wago hosts | only if you publish there |
| `## X-Category`, `## X-License`, `## X-Flavor`, `## X-ReleaseBody` | host metadata quality | ❌ (packager can use several) |

For this repo the practical to-do is ~4 lines in the TOC (duplicate Curse id, `X-Website`,
`X-GitHub-Repo`, plus `X-Category: Misc` / `X-License`). Publishing is already correct:
`BigWigsMods/packager@v2` with `-g retail` uploads the GitHub release and the CurseForge file,
stamping compatibility from the TOC — so CurseForge-side "update available" should already work
for your users today. If you want WowUp/Ajour/Tukui to auto-detect too, publish to those hosts
and give the packager the matching token (`GITHUB_OAUTH` and `CF_API_KEY` are already set; check
the packager README for the current token names for wowi.io/Tukui — they have changed before).
One caveat that bites people: **bump `## Version` and `Dadabase.VERSION` together** — after §2.1
there is one place to change (the TOC), which is the point.

### 7.3 In-game "a newer version exists" (what you probably want — and the honest limits)

A released addon cannot learn about a *future* release: nothing it stored can know a version
number that has not been written yet. So a self-update notice has exactly two honest shapes:

1. **Patch-staleness (no network, works today).** Compute the current interface integer from
   `GetBuildInfo()`; parse your own `## Interface` via `GetAddOnMetadata` (it returns the raw
   `"120107, 120105"` string — take the max) and compare. If the client is newer than anything
   your TOC lists, print one line at login: *"not yet marked compatible with WoW 12.2 — check
   for an update."* Rate-limit it to once per (patch, character/account) by storing the patch in
   SavedVariables, and make it suppressible. This is the mechanism that is actually available to
   you, it is fully supported, and it is exactly the signal the client already shows you.
2. **A bundled "known latest" constant** — some addons ship `LATEST_VERSION = "0.6.1"` and print
   "update available" when the running version is lower. That only works for a *deliberately
   withheld* notice (you have to ship the value in the version you want replaced), so it is
   really a manual "nag the laggards" lever, not a check. Only worth it if you also publish to
   an in-game-updatable channel.

### 7.4 What addons do when they appear to phone home (recommendation: don't)

Because there is no `HTTP` API for addons (the old `WebCacheItem` path is long gone, and the
11.x in-game AddOn catalog / `C_AddOnList` is a Blizzard-curated store, not a general fetch), the
addons that *do* show live update info are tunneling through client APIs that were not meant for
it — historically `C_Club` webhook subscription calls, chat/guild-report relays to a server they
run, or a companion data addon (the WeakAuras/ClassData pattern: a separate data-only addon
updated out-of-band). Those are unsupported, break on patches, are (rightly) treated as abuse by
hosts, and buy a joke addon nothing. Do not build a version check that talks to the network.

### 7.5 If/when you implement it — 15-minute plan

```lua
-- Core.lua, at the end of handlers.ADDON_LOADED
local STALE_NOTICE_KEY = "lastStaleNotice"   -- TarballsDadabaseDB[STALE_NOTICE_KEY]

local function MaxTocInterface(raw)          -- "120107, 120105" -> 120107
    local best = 0
    for number in tostring(raw or ""):gmatch("%d+") do
        best = math.max(best, tonumber(number))
    end
    return best
end

local function CheckPatchStaleness()
    if not GetBuildInfo then return end
    local _, major, minor, patch = GetBuildInfo()
    local current = major * 10000 + minor * 100 + patch
    local supported = MaxTocInterface(GetAddOnMetadata and GetAddOnMetadata(ADDON_NAME, "## Interface"))
    if supported == 0 or current <= supported then return end

    local key = tostring(current)
    if TarballsDadabaseDB[STALE_NOTICE_KEY] == key then return end   -- once per patch
    TarballsDadabaseDB[STALE_NOTICE_KEY] = key
    print(("Tarball's Dadabase is not yet marked compatible with WoW %d.%d.%d - "
        .. "check for an update. Type /dadabase for settings."):format(major, minor, patch))
end
```
Add: a `notifyOnPatchMismatch` setting (default on), the two stub globals (`GetBuildInfo`,
`GetAddOnMetadata` already exists) plus a harness check that a higher simulated build prints
exactly once and a matching build prints nothing. Do **not** gate functionality on it; a stale
TOC is not a broken addon (your own release notes make that point: the 12.0.x drop was TOC-only).

---

## 8. Suggested sequencing

1. **In-game smoke test this pass** before anything else: login message (word pools now come from
   modules), `/dadabase help`, `/dadabase cooldown 5` / `cooldown banana`, a real wipe (the
   `success` normalisation and `TRIGGER_INSTANCE_TYPES` set), sound dropdown (options are now
   built from `SOUNDKIT` — confirm all 15 names still appear on 12.1.7), content Save with a
   pasted line containing `|cff00ff00`, and `SetCustomPrefix` with an accented prefix.
2. O-1 (retire unknown SV entries) + O-2 (move the two migrations into `Migrations.lua`) in one
   commit — they touch the same profile-lifecycle concern.
3. O-3 (prefix template + adjective pool per module, lazy `GetMaxPrefixLength`) with O-4 (tab/
   module consistency check, harness assert).
4. O-6 (`Trim`) + O-14 (`.luacheckrc` + `.luarc.json` + CI lint) — one "static hygiene" commit.
5. O-20 harness gaps (`TruncateToBytes` UTF-8 boundaries first; it is the least obvious and most
   load-bearing 15 lines in the repo).
6. Then the version-notice from §7.5 — it is the only item here that changes what players see,
   so land it alone, in a beta.

---

## 9. Follow-up pass — `0.6.3-alpha.1` (2026-11-04)

Everything in §8's list items 1–2 plus the content move. Four commits: cleanup, content move,
tooling, release prep.

### 9.1 The WoW-adjacent joke move (closes prior item A.4 and O-5)

**Selection rule, applied deliberately:** a line moved if a player would read it as *game content
first* — it names a race, class, profession or item, or the punchline only lands with game
vocabulary. A line stayed if the pun works with zero game knowledge and merely contains a noun that
also exists in Azeroth.

Moved (24): Sighborg · psychic gnome · gnome king/"amazing ruler" · metro-gnome · dwarf signalling
hello (microwave) · pickaxe/"miner injury" · miner/"took it for granite" · "ketchup gear" · cake in
tiers · holy water · Elementree school · low elf esteem · rogues' kleptomaniac championships ·
rouges + Twix · fibbing feral/lion · feral's favourite drink (mice water) · feral in a hot air
balloon (uproar) · hunter's 11 rabbits (odd but prime) · engineer + coat hangers and duct tape ·
engineer + "tell them it's impossible" · pumpkin patch · monkey in a mine field · prospector/gold ·
blacksmith's dog (made a bolt for the door).

Gnomes went as a set: "gnome jokes" are a recognised genre *in* WoW, so keeping two of three in Dad
Jokes would have split the genre across databases for no reason.

Deliberately **not** moved, with reasons — say the word and any of them go:
- **The three keyboard jokes** (`…wasn't putting in enough Shifts`, the existential keyboard,
  "a bad workman blames his fools / *stupid keyboard*"). They are IT jokes; a WoW player is not an
  IT worker by definition, and "Guess it's time to buy a new keyboard" would read as filler in a
  raid. They were on the prior A.4 list only because "keyboard" gestures at gamers.
- **Racing snails with their shells removed.** Warcraft Jokes already ships a snail-mount/shell
  joke. Moving it would have put two near-identical jokes in the *same* pool, which is worse than
  the current cross-database cousins — the raid can only hear both if both databases are enabled.
- *Snow White and the Seven Dwarfs* (a password joke), *lion swallowing its pride*, *kleptomania*
  ×2 (the rogue one already moved), *fish in a tank* (aquarium is the joke), *priest guessing sins*.

**Result:** Dad Jokes 923 → 899, Warcraft Jokes 84 → 108, combined 1007 unchanged (asserted in the
harness, so a future move that drops or duplicates a line fails a check). `dbVersion` went
`dadjokes` 3 → 4 and `warcraftjokes` 1 → 2.

**The trap that had to be defused first** (O-5): moves are recorded in SavedVariables by
`from->to`, and every profile that ever ran 0.6.0 already has `dadjokes->warcraftjokes` marked done
— so a second move between the same pair would have silently not carried anyone's deletions, and a
user who had pruned a gnome joke would have watched it reappear under Warcraft Jokes. Entries now
take an explicit `key`; this batch is `dadjokes->warcraftjokes@0.6.3` with a frozen `items` list.
Both `key` and `items` are documented at the table, because the failure mode is invisible.

### 9.2 TOC provenance metadata

`## X-CurseProjectID` (the unhyphenated spelling WowUp/Ajour look for, next to the existing
`X-Curse-Project-ID`), `X-GitHub-Repo`, `X-Website`, `X-Category`, `X-License`. Two notes worth
keeping:

- Duplicate spellings of the project id are *intentional*. Addon managers differ on hyphens, and the
  penalty for the one a manager doesn't read is not an error — it is simply no update detection.
- This changes what **managers** can see. The in-game client's own "Out of Date" flag is derived
  from `## Interface` vs `GetBuildInfo()` and no metadata in this file affects it (§7.1–7.3). The
  optional patch-staleness notice (§7.5) is still unimplemented and still the right next step if we
  want something inside the game.

### 9.3 `package-preview.yml` — the package-ahead check

`workflow_dispatch`, takes a ref, runs the *same* packager arguments the release workflow uses plus
`-d` (packager's "skip uploading"), and receives no credentials, so it cannot publish. Two jobs:

1. **Repo consistency** — TOC has `## Version`/`## Interface`/Title/Notes/Author/SavedVariables and a
   Curse project id; the version appears in `CHANGELOG.md`; every file the TOC names exists; every
   tracked `*.lua` outside `Tests/` is loaded by the TOC (a file nobody loads still gets edited); and
   the release `-n` template neither ends in `.zip` nor lacks a template.
2. **Package inspection** — exactly one zip, named `<package-as>-<version>.zip`, unpacking to exactly
   one top-level folder; every TOC file present inside; packaged `## Version` equals the source's;
   and no `Tests/`, `.github`, `.zed` or `CODE_REVIEW*` inside (the `.pkgmeta` ignore list is the
   only thing standing between the harness and a user's `AddOns` folder). The zip is uploaded as a
   build artefact to look at.

**Caught during authoring:** the TOC is **CRLF** while every other file is LF. Harmless to the
client, but it silently breaks any check derived from its lines (`[ -f "Database.lua\r" ]` fails),
so each read strips `\r`. If the TOC is ever normalised to LF, those `tr -d '\r'` calls become
noise rather than bugs — they are cheap insurance either way.

### 9.4 Lint

`.luacheckrc` (`std = "lua51"`, `max_line_length = false` for one-joke-per-line content tables,
`unused_args = false` so event handlers keep their full signature) and a `lint` job beside the
harness job. The `globals`/`read_globals` lists were **extracted from the compiled bytecode**
(`luac -p -l` → `GETTABUP/SETTABUP _ENV "name"`), not assembled by hand — 22 client names plus the
addon's own `Dadabase`, `TarballsDadabaseDB`, `SLASH_TARBALLSDADABASE1`. `.luarc.json` hands the
same list to the editor's Lua language server. `Tests/wow_stub.lua` is excluded: it *is* the API
surface made concrete, and linting it means declaring the whole list twice; it is executed on every
CI run instead.

### 9.5 Two small things

- `Dadabase.MAX_CUSTOM_PREFIX_LENGTH` replaces the number `50` in two places (the settings EditBox's
  `SetMaxLetters` and the byte cap in `SetCustomPrefix`). They were free to drift, and the editor's
  content cap is derived from `MAX_PREFIX_LENGTH`, so a drift is a joke cut mid-punchline rather than
  an error. Two checks now pin the relationship: `MAX_PREFIX_LENGTH` ≥ a max-length custom prefix +
  the space `GetContentPrefix` appends, and `MAX_PREFIX_LENGTH` + the longest shipped line ≤ 255.
  A third drives each module's longest line through the real send path and measures what came out.
- New finding **O-22: `userAdditions` and `userDeletions` are different shapes.** Deletions are a
  flat array of strings; additions are an array of `{ text = … }` records. Both are read with
  `ipairs`, so nothing is broken, and the shape is baked into shipped SavedVariables — do not
  "unify" it. It is written down because the natural way to write a migration test (seed a deletion
  as `userDeletions[text] = { text = text }`) silently tests nothing: the migration `ipairs` over
  the array and never sees a keyed entry.

### 9.6 Still open after this pass

O-1 (retire unknown SavedVariables entries), O-2 (two one-time migrations still living in
`Database:Initialize`), O-3 + O-4 (prefix templates and tab registration should travel with the
module; today they live in `Database.lua`/`Config.lua` and can disagree silently), O-6 (`Trim`),
§7.5 (patch-staleness notice), and the editor paging/filtering item in §5.
