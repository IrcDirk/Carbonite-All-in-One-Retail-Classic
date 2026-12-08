# Carbonite Quests Project Changelog

## 2026-12-07 — Classic Era bank transfer refresh (R2)

- Invalidate the quest catalog and schedule a normal quest-log refresh when a resolved collection item changes in bags or bank.
- Display current inventory totals for verified item IDs even while quest objective text is stale; preserve native completion and tracking state.
- Coalesce inventory events and avoid unnecessary rescans when counts are unchanged.

## 2026-12-07 — Classic Era bank-aware collection display

- Show bank-inclusive collection totals with a banked-item annotation in the Watch and Quest Log when the objective item can be resolved and the carried count matches the live quest objective.
- Retain Blizzard completion, colors and tracking state. Refresh display on relevant inventory changes; skip unresolved items. Supersedes the earlier item-objective source-priority experiment.

## 2026-12-07 — Classic Era watch item cooldown

- Refresh visible quest-use item cooldowns independently of quest-log changes, including bag-backed quest items.
- Preserve secure item-use bindings and only update cooldown graphics when the timing changes. Other client paths and R4 XP behavior remain unchanged.

## 2026-12-07 — Quest Watch XP appearance (R4)

- Hide inline quest XP in the Watch by default to reduce visual clutter. Add a profile preference in Watch Appearance and Quest Watch options to show it again.
- Refresh the Watch when toggled; keep XP visible in existing watch tooltips, Quest Log, Database and World Quest displays where supported.
- Retain R3 per-quest Classic Era XP caching and Forever calculations without changes.

## 2026-12-07 — Classic Era per-quest XP hotfix (R3)

- Capture Era rewards while each verified quest is selected during the existing quest-log scan; reuse quest-ID keyed values in the Watch, Quest Log and active Database rows.
- Refresh the snapshot on normal quest-log updates and level-up; avoid stale level values and selection changes in watch rendering.
- Preserve Forever XP estimates and the R2 event compatibility fix.

## 2026-12-06 — Classic Era XP initialization hotfix (R2)

- Remove the unsupported Classic Era QUEST_DATA_LOAD_RESULT registration that interrupted quest initialization and left watch/map controls uncreated.
- Retain live XP, level-up and normal quest-log refreshes; preserve Forever event registration and estimates.

## 2026-12-06 — Classic Era quest XP display

- Enable live character-specific quest XP for accepted Classic Era quests in the Quest Log, Database and Watch window, including the watch tooltip.
- Refresh on level-up and normal quest-log updates. Preserve Forever XP estimates and leave unavailable Classic Era rewards blank instead of applying the Forever scaling curve.
- Preserve quest data, tracking, existing layouts and bundled libraries.

## 2026-12-03 — Forever quest XP and pickup levels

- Show the character's turn-in XP in the Quest Log, Database and Watch window. The watch icon tooltip also shows the reward.
- Use Forever's quest-ID reward total for accepted quests and inspected database quests when available. Opening the Database computes estimates locally for other entries. Selecting a quest requests its details.
- Mark level-based previews with `~`. Show the required pickup level when browsing below it and display zero XP at the character's effective cap or with XP gain disabled. Omit an unrecorded reward until data is available.
- Refresh on player-level changes, XP gain changes and relevant quest-data notifications. Retain existing quest tags, tracking, sorting and watch buttons.
- Recheck all 5,924 bundled quest IDs on the 1.60.1.70959 baseline. This follow-up updates 58 base rewards and 12 pickup levels. Uldaman Reagent Run (17) now stores 6,050 XP and The Defias Brotherhood (166) stores 6,200 XP.

### Earlier bundled Forever data update

The cumulative release includes the previous update to 4,534 quest records or name lookups, with 3,959 base reward changes, 666 minimum-level changes, localized quest names, corrected quest chains and location corrections. The level-adjusted display reads those shared values at runtime.

Data from [Efficient Games](https://efficient.games), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Selected server-template fields and turn-in observations were compared to the supplied quest records and adapted for Carbonite. The review archive lists the individual sources. Forever entity data and traces come from [QuestieDB v1.1.10](https://github.com/Questie/QuestieDB/releases/tag/v1.1.10). Client tables and game content belong to Blizzard Entertainment.

## 2026-12-01 — Classic Era escort quest item

- Show a usable Horn of Awakening button beside The Sleeper Has Awakened while the escort is active and the horn is in your bags, even when the quest log omits its special-item link.

## 2026-12-01 — Native Quest Watch text menus

- Restored the native click-to-open text menu on the existing Quest Watch icon. Retained the six groups and their option order from the grouped flyout release.
- Kept Show Quest Distance beside the distance filter and marked the active quest-giver mode in the text menu.

## 2026-11-28 — Grouped Quest Watch flyouts

- Open six grouped flyouts from the original Quest Watch icon. Choose a quest-giver mode directly and adjust its level range in the same flyout.
- Group distance display and filtering under Watch Filters. Watch Appearance includes font size, spacing, and access to the full Quest Watch options.
- Reuse Carbonite’s watch actions, saved settings, and client-specific World Quest List availability. Retain the quest-title color fallback.

## 2026-11-26 — Quest Watch menu revision 3

- Fixed a blank Quest Watch on installations missing the per-quest title-color helper. Use the installed level-based color helper when available, with white as the final fallback.

## 2026-11-26 — Quest Watch menu revision 2

- Restored the supplied watch frame layout and title spacing. The header opens the combined menu on demand.

## 2026-11-26 — Quest Watch menu

- Combined the watch toolbar into one Menu button in both watch layouts. It opens Priorities, Show Quests On Map, Auto Track, Quest Givers, Show Party Quests, and Watch Actions and Options.
- Show the current setting for each control when the menu opens. Quest Givers cycles through Off, All, and Dailies and Weeklies.

## 2026-11-24 — Quest difficulty colors

- Use native per-quest difficulty for active quest titles in the quest list and watch on Forever and Retail.
- Apply difficulty color to the watched quest name and level by default. Custom watch title colors still take precedence for the name.

## 2026-10-12 — Map and Quest diagnostic interface

- Added a shared native diagnostic window with Overview, Functions, Compare, Help, and Export views.
- Put recording state, session measurements, quest activity, and suggested next actions ahead of technical detail.
- Added ranked bars with exact timing values, explicit millisecond units, a common zero baseline, and aligned numeric columns.
- Replaced competing Map profiler implementations with scoped views of one measurement source.
- Located diagnostics under Maps and Quest Module, with common tasks on Overview and specialized controls on Compare and Advanced.
- Added adjustable content text size, screen fitting, stable snapshots, and an explicit Select report / Ctrl+C export workflow.
- Kept Map and Quest recording, references, and resets independent; assigned quest-owned objective-area updates to Quest diagnostics.
- Distinguished earlier saved samples from current-session measurements and prevented stale samples from becoming a fresh idle reference.
- Preserved earlier split Map captures within the shared capacity and identified older references that need recapturing.
- Kept unavailable Lua heap readings distinct from measured zero values.
- Kept combined markers visible in both views and preserved the other view's marker when clearing one scope.
- Updated the profiler guide with metric definitions, comparison requirements, interface locations, and chat commands.

### Validation

- 743 simulated behavior, migration, and option-provider checks passed across six client fixtures.
- Reviewed 13 native-layout simulations, including large text, empty data and unavailable Quest states; no simulated text-height or button-label issue remained.
- Parsed the distributed Lua changes with the available Lua 5.4 runtime. New code uses Lua 5.1 language constructs; live Warcraft validation remains required.
- Third-party library contents remain identical to the supplied base.

## 2026-10-12 — Recovered quest catalog display and diagnostics

- Integrated the supplied quest catalog into every existing Quest client TOC.
- Connected quest-window and tracker titles and objectives to the catalog's committed snapshot, with the established quest API as the missing-data fallback.
- Added quest Diagnostics with readable Capture and Commands tabs, catalog scan/refresh counters, and copyable reports.
- Loaded optional profiling through Carbonite so map/travel capture remains available independently of Carbonite.Quests.
- Added separate quest/map capture controls, reports, data resets, and baselines. Monitoring starts disabled after reload; samples remain bounded.
- Added grouped `/carb profiler help` and `/carb help profiler` command guides.
- Corrected numeric progress parsing and guarded restricted booleans and missing structured objective data in the recovered catalog.

### Validation

- Lua syntax checks and 396 simulated API integration checks pass. Actual Warcraft UI layout, item use, quest transitions, and taint validation remain required.

## 2026-09-29 — Experimental 3D map view, area names, client-derived minimap tiles

- Added an opt-in tilted "3D" map view (toolbar `3D` button, Map Options →
  3D View tab): minimap blocks are projected in perspective through
  `SetVertexOffset`, each block split into sub-quads to avoid affine texture
  swimming, with terrain relief from heights baked out of the client ADT files
  (`Data/<flavor>/MapData/MapHeights.lua`, 9x9 corner grid per tile).
- Heights are relative to the ground under the view centre, so the player
  stays centred; sea floor is flattened to the water plane and missing tiles
  draw as flat water so coasts and islands no longer sink.
- Icons, chop-clipped POI/quest pins, goto breadcrumb arrows and LINE pins are
  projected too; pins and labels hidden behind a ridge from the camera can be
  suppressed (`3D Hide Pins Behind Terrain`). Mouse hit-testing and wheel zoom
  use the inverse projection.
- The 3D view switches itself off below the world zoom (`3D Terrain Zoom
  Limit`) and caps zoom-in (`3D Max Zoom`); tile geometry and occlusion are
  cached while the view is unchanged to keep FPS stable.
- Added subzone name labels (Goldshire, Stormwind Harbor…) generated from
  `WorldMapOverlay.db2` with localized names from `C_Map.GetAreaInfo`; shown
  in the 3D view, optional on the flat map (`Show Area Names in 2D too`).
  Modern zones with zero HitRects use the texture placement on the art canvas
  and label every AreaID of a patch.
- Minimap block tables are now generated from the client WDT MAID chunks
  (`Data/<flavor>/MapData/MinimapTiles.lua`) for Classic, TBC, Mists, Retail
  and Forever, replacing hand-maintained tables that leaked retail-only tiles
  (Quel'Danas, Vashj'ir) into classic flavors; the legacy camelot tables were
  removed.
- Tooling in `~/gamedev/maps/heights` (`resolve_maps.py`, `flavor_extract.sh`,
  `flavor_generate.py`, `build_minimap_tiles.py`, `bake_heights.py`) and
  `~/gamedev/maps/labels/build_area_labels.py`.

### Validation

- Verified in game on Forever beta (3D view, relief, labels, occlusion); other
  flavors received the generated data but are not yet checked in game.

## 2026-09-28 — Blizzard-style Quest Watch, Forever watch sync, small map fixes

- Quest Watch got a Blizzard-tracker style layout behind the
  `QuestWatch.ModernLook` option: two-row header ("Quest Watch" title, quest
  counter, Blizzard minimize widget; menu/priority buttons and the four
  toggles on the second row), gold header lines, turn-in "?" and in-progress
  "…" circle icons for quest rows, `+N more` instead of `...`, a dash for
  completed objectives (also in the legacy look). The new look only activates
  when the client has the required atlases (Forever, Retail); Classic Era and
  TBC Anniversary keep the legacy window.
- Fixed Forever quest watch losing every watch but one: `SyncBlizzardWatch`
  chose the API by `Nx.isRetail` (false on camelot), so nothing was mirrored
  and a full `QUEST_WATCH_LIST_CHANGED` resync flipped Carbonite-only watches
  to unwatched. The API is now chosen by availability and the full resync
  only drops watches Carbonite itself mirrored (`Watch.BlizzMirrored`).
- Resizable quest watch restored with a tiny saved height rendered zero rows;
  it now enforces a minimum height and a width that fits the title.
- Added `/cb qwtest [icons|state]` and `/cb map3d` diagnostics.
- Guarded the map world-overlay alpha against equal fade in/out values
  (the 12.0 engine raises "Division by zero") and the quest capture format
  against a nil `GetBestMapForUnit`.
- Window and map fade sliders share one label pair, translated by meaning
  ("Прозрачность в фокусе / вне фокуса").

### Validation

- Verified on Forever beta and TBC Anniversary (legacy fallback).

## 2026-09-01 — Classic quest-watch minimized-layout repair

- Completed missing `MinW` and `MinH` values when the shared quest-watch
  anchor creates its first minimized SavedVariables record.
- Added centralized validation and repair for partial or invalid saved window
  coordinates and dimensions before layout arithmetic or frame setters run.
- Preserved valid saved anchors, positions, dimensions, and scaling while
  retaining Carbonite's existing 125-by-28 minimized presentation.

### Validation

- Reproduced the reported Classic `NxQuestWatch` SavedVariables state and
  verified shared, independent, and partial normal-layout recovery paths.
- Lua parsing and three focused layout regression cases pass.

## 2026-09-01 — Carbonite minimap launcher boundary attachment

- Replaced the launcher's fixed 140x140 minimap geometry with the live Minimap
  width, height, center, scale, and shape used by each Warcraft client.
- Preserved the original visual overlap at Classic's 140x140 size while
  correctly attaching to Retail 12.1's 198x198 minimap boundary.
- Reprojects the launcher after Edit Mode resizing and Carbonite round/square
  mask changes, while preserving the user's chosen angle around the minimap.
- Added secret-value guards to the cursor and frame-coordinate drag path.
- Left Carbonite's collected minimap-button window behavior unchanged.

### Validation

- Boundary tests cover Retail and Classic sizes, round and square masks,
  saved-angle restoration, scaled cursor input, and non-Minimap parents.

## 2026-09-01 — Redundant tracked-quest destination marker removed

- Removed Carbonite's legacy `IconWayTarget` overlay while a quest is the
  active navigation target. Blizzard's live quest POI, or Carbonite's catalog
  fallback, remains the visible objective marker on both Carbonite map sizes.
- Preserved the tracked quest, route calculations, direction/distance state,
  quest blob, Blizzard-style objective pin, and full-map breadcrumb behavior.
- Left non-quest destination markers unchanged for manual waypoints and other
  navigation targets.

### Validation

- Regression coverage verifies the legacy marker is absent on combined,
  standalone, and full-size quest maps, including inside the objective blob.
- Non-quest target markers and routing remain present.

## 2026-09-01 — Blizzard-native quest-map provider compatibility

- Rechecked the implementation against the supplied Blizzard UI sources for
  Retail 12.1.0, Mists Classic 5.5.4, Burning Crusade Classic 2.5.6, and
  Classic Era 1.15.9.
- Made `C_QuestLog.GetQuestsOnMap` the shared authoritative coordinate feed,
  exactly as Blizzard does on all four clients.
- Restricted Retail's `GetNextWaypointForMap` fallback to the focused or
  super-tracked quest; watched non-active quests now use the normal map feed.
- Reproduced Retail's two-layer POIButton presentation (quest ring plus
  waypoint, in-progress, or completion glyph) on both Carbonite map sizes.
- Reproduced the legacy Blizzard numbered-POI texture and texture coordinates
  on Era, TBC, and Mists instead of attempting to use Retail-only atlases.
- Matched Blizzard's `questPOI` / legacy `questHelper` visibility gates and
  Retail map-indicator/bonus-objective filters, with feature detection rather
  than quest IDs or client-version branches.
- Probed the native `QuestPOIFrame` capability safely: Mists/Retail can use the
  native quest blob; clients without the frame retain Carbonite's catalog area
  fallback without a load-time error.
- Kept one accepted Blizzard point authoritative for its quest while retaining
  all Carbonite catalog points only when Blizzard publishes no usable point.

### Validation

- Added compatibility tests for Retail campaign/waypoint/completion POIs,
  legacy numbered POIs, CVars, map filters, and optional atlas fallback.
- Existing combined-minimap, standalone-minimap, full-map, phase projection,
  moving-arrow suppression, native-blob, scale retention, provider/renderer,
  and catalog fallback regressions remain passing.

## 2026-09-01 — Blizzard-style quest blob and single objective marker

- Mirrored Blizzard's `QuestDataProvider` model on both the full Carbonite map
  and the minimized Carbonite map: one live marker per watched quest at the
  coordinate published by `C_QuestLog`, alongside the native quest blob.
- Made a successfully projected live marker authoritative for the quest so
  repeated catalog locations (such as several possible object spawns) no
  longer create a row of duplicate objective pins.
- Kept Carbonite's catalog point and area-center markers as automatic fallbacks
  when Blizzard publishes no usable coordinate or the coordinate is rejected
  by map/instance isolation.
- Applied the behavior by API capability and quest identity; no quest name,
  objective name, or quest ID is hard-coded.

### Validation

- Regression coverage verifies identical behavior on combined, standalone,
  and full-size Carbonite maps; one live marker suppresses all repeated point
  pins while unavailable/rejected live data restores the catalog fallback.
- Parent-zone to child-phase projection, completion grouping, quest blobs,
  moving-arrow suppression, Lua parsing, and archive extraction all pass.

## 2026-08-21 — World Quest icons restricted to their owning zones

- Cross-checked every task-map result against `C_TaskQuest.GetQuestZoneID`
  before creating a Carbonite World Quest pin.
- Rejected watched, nearby, emissary, and map-indicator entries projected onto
  unrelated zone canvases by Blizzard's task feed.
- Preserved valid child-zone pins and the selected quest on its parent
  continent while removing stale cross-zone placements.
- Kept the restored World Quest List, current Ace libraries, Midnight maps,
  Delve handling, and taint-safe tracking calls unchanged.

### Validation

- Lua parsing and map-ownership regression tests passed for exact-zone,
  child-zone, continent, unrelated-zone, and projected-map-indicator cases.

## 2026-08-21 — World Quest List restored after the Ace/Midnight rebase

- Restored the Retail **Open World Quest List** entry to the Quest Watch menu.
- Restored the movable, resizable, sortable World Quest List with zone, reward,
  expiry, filtering, reward-detail tooltip, and current-zone support.
- Restored modern world-quest discovery, manual track/untrack actions, Blizzard
  watch-list synchronization, and one de-duplicated World Quest section in the
  Carbonite Quest Watch window.
- Reinstated taint-safe world-quest and super-track API wrappers required by the
  current Retail client.
- Preserved the newer Ace libraries, Midnight map/task filtering, Delve scenario
  rendering, quest-offer map icons, and packed quest-ID fixes.
- Retained feature guards so unsupported Classic clients do not expose or call
  the Retail-only World Quest List APIs.

### Validation

- Lua parsing passed for every restored source file.
- Retail/Classic availability-guard and taint-safe tracking smoke tests passed.
- Archive-scope checks confirmed the repair is limited to the quest-list code,
  its shared tracking helpers, localization, and this changelog entry.

## 2026-08-11 — Watched quest stability after quest acceptance

- Preserved the existing watched-quest set by stable `questID` while Blizzard
  re-indexes the quest log after `QUEST_ACCEPTED`.
- Rebuilt `CurQ`, `QIds`, and `RealQ` as one candidate snapshot and published
  them together only after the quest-log scan passed validation.
- Coalesced quest-accept event bursts into one delayed rebuild and removed the
  duplicate immediate/follow-up recording passes.
- Used the direct Classic `QUEST_ACCEPTED` quest ID when supplied, with legacy
  quest-log-index resolution retained as a compatibility fallback.
- Forced the completed snapshot through the watch-list refresh throttle and
  consolidated the distance/update timer so an older pass cannot suppress the
  corrected display.
- Retained the Delve scenario renderer and objective-count normalization from
  the 2026-08-10 patch unchanged.

### Validation

- Lua parsing passed for every top-level `Carbonite.Quests` source file.
- Runtime regression tests passed for transient missing watches, multiple
  quest IDs, authoritative removal, malformed/duplicate log snapshots, atomic
  publication, forced final redraw, refresh coalescing, and Retail/Classic
  `QUEST_ACCEPTED` payload selection.
- All Retail and Classic TOCs continue loading the same corrected quest source
  files; no client-specific TOC or saved-variable migration was required.

## 2026-08-10 — Intermittent duplicate objective progress

- Fixed quest objectives alternating between a single progress count and a
  duplicated count, such as `1/1 1/1 Obtain the arcane projector from Rommath`.
- Stopped the party-share serializer from rewriting the live objective text
  used by the watch window.
- Normalized count-first and count-last objective strings at the party
  communication boundary so each objective contains exactly one progress
  value.
- Preferred Blizzard's structured `numFulfilled` and `numRequired` fields,
  with legacy text parsing retained as a fallback.
- Added feature guards for clients without `C_QuestLog.GetQuestObjectives`.

### Validation

- Lua 5.1 parsing passed for all affected quest files.
- Count-first, count-last, duplicated, parenthesized, and bracketed progress
  formats passed normalization tests.
- Party serialization retained the original live objective text in a runtime
  test.
- The prior Retail Delve scenario renderer and its Classic fallback passed
  regression tests.
