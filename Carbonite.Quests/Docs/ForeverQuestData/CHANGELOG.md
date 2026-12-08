# Carbonite Forever quest data

## December 3, 2026 · Forever 1.60.1, build 70959, interface 16001

Carbonite’s bundled Forever database contains 5,924 quest records. This update changes quest data or quest-name lookups for 4,534 of them. The supplied `Quest Files.zip` matches `Carbonite.Quests/Data/camelot` in the supplied Carbonite All-in-One master (19) archive after line-ending normalization.

### Installation

Close the game or return to character selection. Extract **one** of the data ZIPs into the Forever client’s `Interface/AddOns` folder and allow file replacement. Both archives contain the installed `Carbonite.Quests/Data/camelot/` path. The changed-only ZIP contains 48 replacement data files. The full data ZIP contains all 54 data files. Both require an existing Carbonite and Carbonite.Quests installation. A copy of this changelog accompanies each archive.

To restore the supplied baseline, extract the 54 files from the original flat `Quest Files.zip` directly into `Interface/AddOns/Carbonite.Quests/Data/camelot/` and reload the interface.

### Changes players can check

| Quest | Correction |
|---|---|
| 1218 · Soothing Spices | Replaces the Marsh Frog Leg farming area with sellers of Soothing Spices. Jarl requires three. Pins identify Helenia Olden for Alliance, Tarban Hearthgrain for Horde and Kelsey Yance as a neutral option. The frog tooltip association was removed. |
| 5321 · The Sleeper Has Awakened | Aligns the Horn of Awakening and escort with their build-70959 objective slots. The chest is at 44.39, 76.31 in Darkshore. Escort Kerlonian to his bag near 42.00, 90.50 in Darkshore, then turn in to Liladris Moonriver at 27.26, 35.58 in Ashenvale. |
| 7790 · River Ends and 8152 · Rapid Escape | Replaces both numeric placeholder names and moves both quests into the 51–60 file. Both are level 57 and require level 53. The next quests are 8152 and 97986 respectively. Rapid Escape turns in to the Argent Medic at Light’s Hope Chapel. |
| 176 · WANTED: "Hogger" and 610 · "Pretty Boy" Duncan | Restores literal quotation marks in the headers. Both records now encode Alliance in the faction field, which previously contained the map ID 1411. |
| 97176 · Exorcising Terrordale | Adds Danitha Morr’s start and turn-in pin in Tirisfal Glades, restores the Horde paladin restriction, and marks Terrordale Spirit locations in Eastern Plaguelands. |

### Database changes

| Field or lookup | Updates |
|---|---:|
| English quest headers | 50 |
| Quest levels / minimum player levels | 77 / 666 |
| Records moved into a different level file | 32 |
| Base XP rewards | 3,959 |
| Explicit next-quest links / category indices | 104 / 817 |
| Faction fields / class masks | 59 / 20 |
| Primary start / turn-in pins | 66 / 105 |
| Quests with added alternate start / turn-in maps | 6 / 2 |
| Objective slots / unit-to-quest tooltip links | 24 / 4 |
| Localized quest, NPC, object and item names across nine locales | 18,603 |

Counts in this table overlap across quests. 4,264 quest IDs have a change outside the name-lookup tables. XP values are base rewards. A character’s level and bonuses can affect the amount awarded.

### What the sources establish

The build-70959 QuestV2 ID list and server responses cover 4,880 of the 5,924 supplied quest records together. Exact-build English quest templates are available for 4,771 supplied records. The template supplies titles, levels, objective IDs, race masks, categories and explicit next-quest IDs. Wide race masks can include both factions even when access depends on the giver. The update retains established faction limits in those cases. Character-dependent relations, conflicting rewards and ambiguous spawn locations appear in the audit for in-game review.

The class and race fields encode different things. Only a supported race mask was projected to Carbonite’s faction field. Added class restrictions require a corresponding class category or an explicit authored correction. Native quest categories were matched by name to Carbonite’s category table. Existing chain links were retained when the server omitted its next-quest field. New connections were checked against the bundled target and for cycles.

The audit identifies 1,044 supplied quest IDs without a positive match in both the build list and server evidence. Their quest rows were retained. It also lists 323 additional IDs returned by the server outside the supplied records. A server description on its own does not prove that a quest can be accepted. The audit also records objective and location gaps where no supported correction could be established.

### Sources and attribution

- Data from [Efficient Games](https://efficient.games), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Server records and gameplay observations for `wowf/1.60.1.70959` were selected, matched by ID and converted to Carbonite’s quest, objective and name formats. Game names and text belong to Blizzard Entertainment. [Pinned dataset](https://github.com/JIVESCORP/eg-link-output-wowf/tree/a76050122d3e8cbec7bf0d24653c14d1fcdc0233/data/wowf/1.60.1.70959)
- Questie and QuestieDB contributors provided the Forever entity data, gameplay traces, locale names, class corrections and XP records. Selected facts and labels were adapted to Carbonite. The stable release is v1.1.10, commit `e1850586952b2968cfe17bc2382eb7ece3cdb5af`. [Release](https://github.com/Questie/QuestieDB/releases/tag/v1.1.10) · [Upstream notices](https://github.com/Questie/QuestieDB/blob/v1.1.10/LICENSE.md)
- Blizzard client tables were matched to the supplied 1.60.1.70959 UI build. QuestV2 identifies records, UiMap identifies map frames, ChrRaces supplies playable race bits, QuestSort names categories, QuestXP supplies base reward rows, and ItemSparse supplies item names. [QuestV2](https://wago.tools/db2/QuestV2?build=1.60.1.70959) · [UiMap](https://wago.tools/db2/UiMap?build=1.60.1.70959) · [QuestXP](https://wago.tools/db2/QuestXP?build=1.60.1.70959)
- Forever quest pages and player reports corroborate the Plaguelands pickup sites, the Argent Medic turn-in, and the Darkshore escort. [River Ends](https://www.wowhead.com/forever/quest=7790/river-ends) · [Rapid Escape](https://everlookdb.com/quest/8152/rapid-escape) · [The Sleeper Has Awakened](https://www.wowhead.com/forever/quest=5321/the-sleeper-has-awakened)

### Validation

The audit includes a repeatable Lua 5.1 test that loads the data in the supplied Camelot TOC/XML order and exercises Carbonite’s existing lookup and map functions. In-game testing remains pending. Record the client build, character faction, locale, quest ID and any Lua error with each result.

| In-game check | Expected result |
|---|---|
| Log in and reload once on Forever | Carbonite.Quests loads. The offline titles and tracker rows remain visible after reload. |
| Inspect quests 7790 and 8152 with the 51–60 database enabled | Both display their names at level 57. On 8152 the destination pin resolves to the Argent Medic at the chapel in Eastern Plaguelands. |
| Track 5321 and advance the escort | The horn is the first objective. The escort credit is in southern Darkshore and the turn-in pin is in Ashenvale. Quest-use buttons are handled by the tracker code. |
| Open quest 1218 on each faction | The objective asks for three Soothing Spices. The labeled vendor locations replace the frog area. |
| Inspect 97176 on a Horde paladin | Danitha Morr appears as the giver and recipient. Spirit objective pins appear in Eastern Plaguelands. |
