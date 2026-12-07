-------------------------------------------------------------------------------
-- NxQuest - Quest Module
-- Copyright 2007-2012 Carbon Based Creations, LLC
-------------------------------------------------------------------------------
-- Carbonite - Addon for World of Warcraft(tm)
-- Copyright 2007-2012 Carbon Based Creations, LLC
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <http://www.gnu.org/licenses/>.
-------------------------------------------------------------------------------

-------------------------------------------------------------------------------
-- QUEST MODULE INITIALIZATION
-------------------------------------------------------------------------------

local _G = getfenv(0)
local SharedAPI = Nx.Compat and Nx.Compat.Api
local QuestAPI = SharedAPI and SharedAPI.Quest

-------------------------------------------------------------------------------
-- LOCAL FUNCTION REFERENCES (Performance optimization)
-- Caching global functions as locals for faster access in hot paths
-------------------------------------------------------------------------------

-- Bit operations (bit library is always available in WoW)
local bit_band = bit.band
local bit_lshift = bit.lshift
local bit_rshift = bit.rshift

-- Math functions
local floor = math.floor
local max = math.max
local min = math.min
local abs = math.abs

-- String functions
local strfind = strfind or string.find
local strsub = strsub or string.sub
local strlower = strlower or string.lower
local strbyte = strbyte or string.byte
local strmatch = strmatch or string.match
local format = format or string.format
local gsub = gsub or string.gsub

-- Table functions
local tinsert = tinsert or table.insert
local tremove = tremove or table.remove
local sort = sort or table.sort
local wipe = wipe or table.wipe

-- WoW API functions used frequently
local GetTime = GetTime
local UnitLevel = UnitLevel
-- Quest-log access is centralized through Carbonite.Compat.Api.Quest.
-- GetQuestTagInfo is normalized below because its return shape differs by client.
local GetQuestLogSpecialItemInfo = GetQuestLogSpecialItemInfo
local GetQuestDifficultyColor = GetQuestDifficultyColor
local GetQuestObjectiveInfo = GetQuestObjectiveInfo
local UnitName = UnitName
local UnitGUID = UnitGUID
local InCombatLockdown = InCombatLockdown
local GetDailyQuestsCompleted = GetDailyQuestsCompleted
local GetQuestResetTime = GetQuestResetTime
local GetAbandonQuestItems = (C_QuestLog and C_QuestLog.GetAbandonQuestItems) or GetAbandonQuestItems

-------------------------------------------------------------------------------
-- QUEST COMPATIBILITY HELPERS
-- Quest-log reads use Carbonite.Compat.Api.Quest. Only the remaining watch /
-- unit shims below are published for legacy Carbonite interaction paths.
-------------------------------------------------------------------------------

-- Return Carbonite's legacy tri-state completion value:
--   1    complete / ready to turn in
--  -1    failed
--   nil  active and incomplete
--
-- Retail can briefly report IsFailed while the final objective and the quest
-- completion state are being committed. Blizzard's own quest utility treats
-- ReadyForTurnIn as a completed active quest, so it must have the same
-- precedence here. Checking IsFailed first (or ignoring ReadyForTurnIn) makes
-- the watch and quest-list rows flash red "Failed" immediately before they
-- become complete.
local QUEST_FAILURE_CONFIRM_DELAY = 0.75
local questFailureFirstSeen = {}
local questFailureRefreshPending = {}

local function ScheduleQuestFailureRefresh(questID)
    if questFailureRefreshPending[questID]
            or not C_Timer or not C_Timer.After then
        return false
    end

    questFailureRefreshPending[questID] = true
    C_Timer.After(QUEST_FAILURE_CONFIRM_DELAY, function()
        questFailureRefreshPending[questID] = nil

        -- The quest may have been turned in or removed during the confirmation
        -- window. Do not rebuild or retain debounce state for a dead log entry.
        if C_QuestLog and C_QuestLog.GetLogIndexForQuestID
                and not C_QuestLog.GetLogIndexForQuestID(questID) then
            questFailureFirstSeen[questID] = nil
            return
        end

        local quest = Nx and Nx.Quest
        if quest and quest.RecordQuests then
            quest:RecordQuests(1)
        end
        if quest and quest.Watch and quest.Watch.Update then
            quest.Watch:Update()
        end
        if quest and quest.List and quest.List.Opened and quest.List.Update then
            quest.List:Update()
        end
    end)
    return true
end

local function GetQuestCompletionState(questID)
    if not questID or questID <= 0 or not C_QuestLog then
        return nil
    end

    if C_QuestLog.IsComplete and C_QuestLog.IsComplete(questID) then
        questFailureFirstSeen[questID] = nil
        return 1
    end

    if C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(questID) then
        questFailureFirstSeen[questID] = nil
        return 1
    end

    if C_QuestLog.IsFailed and C_QuestLog.IsFailed(questID) then
        local now = GetTime()
        local firstSeen = questFailureFirstSeen[questID]
        if not firstSeen then
            questFailureFirstSeen[questID] = now
            if ScheduleQuestFailureRefresh(questID) then
                return nil
            end
        elseif now - firstSeen < QUEST_FAILURE_CONFIRM_DELAY then
            return nil
        end

        return -1
    end

    questFailureFirstSeen[questID] = nil
    return nil
end

-- Carbonite no longer recreates removed quest-log globals on modern clients.
-- Extracted quest modules consume Carbonite.Compat.Api.Quest directly.

-- GetQuestTagInfo compatibility wrapper.
-- Retail uses C_QuestLog.GetQuestTagInfo(questID); Classic uses
-- GetQuestTagInfo(questID). Published on Nx.Quest so extracted
-- modules can call it; file-local alias below keeps existing
-- NxQuest sites unchanged.
Nx.Quest = Nx.Quest or {}
Nx.Quest.GetQuestCompletionState = GetQuestCompletionState

-- Return one normalized quest-log row plus the live quest ID and Carbonite's
-- debounced completion state. Extracted quest modules use this instead of
-- Carbonite-created legacy globals such as GetQuestLogTitle.
function Nx.Quest.GetLiveLogInfo(logIndex)
    if not QuestAPI or not logIndex or logIndex <= 0 then
        return nil
    end

    local info = QuestAPI:GetInfo(logIndex)
    if not info then
        return nil
    end

    local questID = QuestAPI:GetQuestIDForLogIndex(logIndex)
    if not questID or questID <= 0 then
        questID = info.questID
    end

    local completionState
    if questID and questID > 0 then
        completionState = GetQuestCompletionState(questID)
    end
    if completionState == nil and info.isComplete ~= nil then
        completionState = info.isComplete
    end

    return info, questID, completionState
end

-- Quest-list rows store the quest ID above their low 16 objective/index bits.
-- WoW's bit library truncates its input to 32 bits, so bit.rshift(row, 16)
-- corrupts every modern quest ID above 65535. Lua numbers retain these packed
-- values exactly; arithmetic division preserves the complete quest ID.
function Nx.Quest.GetPackedQuestID(packedData)
    if type(packedData) ~= "number" or packedData <= 0 then
        return 0
    end

    return floor(packedData / 0x10000)
end

-- Add quest-time text only to the tooltip explicitly supplied by the caller.
-- The old Retail compatibility shim always targeted Blizzard's GameTooltip,
-- even when Carbonite was scanning into Nx.TooltipText. That invisible write
-- left GameTooltip tainted and later broke AreaPOI widget-set layout when its
-- height/width values were secret. Older clients without the two-argument API
-- simply omit this cosmetic scan line instead of touching the global tooltip.
function Nx.Quest.AddQuestTimeToTooltipCompat(tooltip, questID)
    if not tooltip then
        return
    end

    if GameTooltip_CheckAddQuestTimeToTooltip then
        GameTooltip_CheckAddQuestTimeToTooltip(tooltip, questID)
    elseif GameTooltip_AddQuestTimeToTooltip then
        GameTooltip_AddQuestTimeToTooltip(tooltip, questID)
    end
end

function Nx.Quest.GetQuestTagInfoCompat(questID)
    if not questID then return nil end
    if C_QuestLog and C_QuestLog.GetQuestTagInfo then
        return C_QuestLog.GetQuestTagInfo(questID)
    elseif GetQuestTagInfo then
        -- Classic: GetQuestTagInfo returns tagID, tagName directly, not a table
        local tagID, tagName = GetQuestTagInfo(questID)
        if tagID then
            return {
                tagID = tagID,
                tagName = tagName,
                worldQuestType = nil,
                quality = nil,
                tradeskillLineID = nil,
                isElite = nil,
                displayExpiration = nil,
            }
        end
    end
    return nil
end
local GetQuestTagInfoCompat = Nx.Quest.GetQuestTagInfoCompat

-- IsUnitOnQuest shim for retail (uses C_QuestLog.IsUnitOnQuest)
if C_QuestLog and C_QuestLog.IsUnitOnQuest then
    function IsUnitOnQuest(questIndex, unit)
        -- Retail uses questID, not questIndex, so we need to convert
        -- Also retail parameter order is (unit, questID), not (questIndex, unit)
        local questID = C_QuestLog.GetQuestIDForLogIndex(questIndex)
        if questID then
            return C_QuestLog.IsUnitOnQuest(unit, questID)
        end
        return false
    end
end

-- IsQuestWatched shim for retail (uses C_QuestLog.GetQuestWatchType)
if C_QuestLog and C_QuestLog.GetQuestWatchType and not IsQuestWatched then
    function IsQuestWatched(questIndex)
        -- Retail uses questID, not questIndex
        local questID = C_QuestLog.GetQuestIDForLogIndex(questIndex)
        if questID then
            -- GetQuestWatchType returns nil if not watched, or a watch type if watched
            return C_QuestLog.GetQuestWatchType(questID) ~= nil
        end
        return false
    end
end

-- AddQuestWatch shim for retail
if C_QuestLog and C_QuestLog.AddQuestWatch and not AddQuestWatch then
    function AddQuestWatch(questIndex)
        if not questIndex or questIndex <= 0 then return end
        local questID = C_QuestLog.GetQuestIDForLogIndex(questIndex)
        if questID then
            -- Combat-defer: insecure watch mutations run Blizzard's
            -- QuestDataProvider refresh in our taint and trip the
            -- combat-protected SetPassThroughButtons (same family as
            -- the C_SuperTrack sites). Synchronous out of combat.
            Nx.SuperTrackSafe(function()
                if C_QuestLog.GetQuestWatchType
                   and C_QuestLog.GetQuestWatchType(questID) ~= nil then
                    return
                end
                C_QuestLog.AddQuestWatch(questID)
            end)
        end
    end
end

-- RemoveQuestWatch shim for retail
if C_QuestLog and C_QuestLog.RemoveQuestWatch and not RemoveQuestWatch then
    function RemoveQuestWatch(questIndex)
        -- nil / 0 = "not a Blizzard log entry" (e.g. Carbonite's
        -- Goto cur entries have QI = 0). The native API errors on
        -- non-integer args, so bail before the C call.
        if not questIndex or questIndex <= 0 then return end
        local questID = C_QuestLog.GetQuestIDForLogIndex(questIndex)
        if questID then
            -- Combat-defer (see AddQuestWatch shim above).
            Nx.SuperTrackSafe(function()
                if C_QuestLog.GetQuestWatchType
                   and C_QuestLog.GetQuestWatchType(questID) == nil then
                    return
                end
                C_QuestLog.RemoveQuestWatch(questID)
            end)
        end
    end
end

-------------------------------------------------------------------------------
-- COLOR UTILITY FUNCTIONS (Performance optimization)
-- Cache frequently used color format strings
-------------------------------------------------------------------------------

-- Cache for difficulty color strings (avoids repeated format calls).
-- Lives on Nx.Quest so the extracted Watch/Quest window modules can
-- reach it. File-local aliases below keep existing NxQuest sites
-- unchanged.
Nx.Quest = Nx.Quest or {}
Nx.Quest.difficultyColorCache = Nx.Quest.difficultyColorCache or {}
local difficultyColorCache = Nx.Quest.difficultyColorCache
local difficultyColorPlayerLevel

-- Get cached difficulty color string for a level.
-- @param level: Quest level
-- @return: Color escape sequence string like "|cffRRGGBB"
function Nx.Quest.GetCachedDifficultyColorStr(level)
    local playerLevel = UnitLevel("player")
    if playerLevel ~= difficultyColorPlayerLevel then
        wipe(difficultyColorCache)
        difficultyColorPlayerLevel = playerLevel
    end

    local cached = difficultyColorCache[level]
    if cached then
        return cached
    end
    local color = GetQuestDifficultyColor(level)
    cached = format("|cff%02x%02x%02x", math.floor(color.r * 255), math.floor(color.g * 255), math.floor(color.b * 255))
    difficultyColorCache[level] = cached
    return cached
end
-- Forever and Retail classify individual quests, including scaled quests.
function Nx.Quest.GetQuestTitleColorStr(level, questID)
    if (Nx.isCamelot or Nx.isRetail) and questID and questID > 0
        and C_PlayerInfo and C_PlayerInfo.GetContentDifficultyQuestForPlayer and GetDifficultyColor then
        local difficulty = C_PlayerInfo.GetContentDifficultyQuestForPlayer(questID)
        if difficulty then
            local color = GetDifficultyColor(difficulty)
            return format("|cff%02x%02x%02x", math.floor(color.r * 255), math.floor(color.g * 255), math.floor(color.b * 255))
        end
    end
    return Nx.Quest.GetCachedDifficultyColorStr(level)
end

-- Create the AceAddon for the Quest module
CarboniteQuest = LibStub("AceAddon-3.0"):NewAddon("Carbonite.Quest", "AceEvent-3.0", "AceComm-3.0")
local L = LibStub("AceLocale-3.0"):GetLocale("Carbonite.Quest", true)

-------------------------------------------------------------------------------
-- VERSION AND MODULE NAMESPACES
-------------------------------------------------------------------------------

Nx.VERSIONQOPTS = .21                   -- Quest options data version
Nx.VERSIONCAP = .80                     -- Capture data version

-- Quest module namespaces
Nx.Quest = Nx.Quest or {}               -- Main quest module (idempotent: extracted Locals.lua sets up the namespace earlier)
Nx.Quest.List = {}                      -- Quest list window
Nx.Quest.AcceptPool = {}                -- Quest acceptance pool
Nx.Quest.Watch = {}                     -- Quest watch window
Nx.Quest.WQList = {}                    -- World quest list
Nx.Quest.Cols = {}                      -- Color settings
Nx.Quests = {}                          -- Quest database
Nx.qdb = {}                             -- Quest profile database
Nx.Quest.Tick = 0                       -- Update tick counter
Nx.QInit = false                        -- Initialization flag
Nx.Quest.Custom = {}                    -- Custom quest data
Nx.Quest.OldMap = 0                     -- Previous map ID

-------------------------------------------------------------------------------
-- KEYBINDING DEFINITIONS
-------------------------------------------------------------------------------

BINDING_HEADER_CarboniteQuests = "|cffc0c0ff" .. L["Carbonite Quests"] .. "|r"
BINDING_NAME_NxTOGGLEWATCHMINI = L["NxTOGGLEWATCHMINI"]
BINDING_NAME_NxWATCHUSEITEM = L["NxWATCHUSEITEM"]

-------------------------------------------------------------------------------
-- CLASSIC COMPATIBILITY
-- Stub functions for Classic WoW where retail APIs don't exist
-------------------------------------------------------------------------------

local IsClassic = select(4, GetBuildInfo()) < 60000

if IsClassic then
    function GetQuestLogCriteriaSpell()
        return
    end

    function ProcessQuestLogRewardFactions()
        return
    end

    function GetQuestLogPortraitGiver()
        return
    end

    function GetQuestLogRewardSkillPoints()
        return 0
    end

    function GetQuestLogRewardArtifactXP()
        return 0
    end
end

-------------------------------------------------------------------------------
-- QUEST LOG TEMPLATE
-- Template for displaying quest details in the quest log
-------------------------------------------------------------------------------

CQUEST_TEMPLATE_LOG = {
    questLog = true,
    chooseItems = nil,
    contentWidth = 285,
    canHaveSealMaterial = false,
    sealXOffset = 160,
    sealYOffset = -6,
    elements = {
        QuestInfo_ShowTitle, 5, -10,
        QuestInfo_ShowDescriptionText, 0, -5,
        QuestInfo_ShowSeal, 0, 0,
        QuestInfo_ShowObjectives, 0, -10,
        QuestInfo_ShowObjectivesHeader, 0, -15,
        QuestInfo_ShowObjectivesText, 0, -5,
        QuestInfo_ShowSpecialObjectives, 0, -10,
        QuestInfo_ShowGroupSize, 0, -10,
        QuestInfo_ShowRewards, 0, -15,
        QuestInfo_ShowSpacer, 0, -15,
    }
}

CBQUEST_TEMPLATE = CQUEST_TEMPLATE_LOG
CBQUEST_TEMPLATE.canHaveSealMaterial = nil

-------------------------------------------------------------------------------
-- DEFAULT OPTIONS
-- Default profile settings for quest module
-------------------------------------------------------------------------------

Nx.Quest.defaults = {
    profile = {
        -- Quest window options
        Quest = {
            QuestFont = "Friz",                         -- Quest list font
            QuestFontSize = 10,                         -- Font size
            QuestFontSpacing = 1,                       -- Line spacing
            QuestFontOutline = "",                      -- Quest font outline
            QuestFontShadow = false,                    -- Quest font drop shadow
            Enable = true,                              -- Enable quest module
            AddTooltip = true,                          -- Add quest info to tooltips
            HideLockedQuests = false,                   -- Hide (vs dim) quest givers whose quests are locked behind an unfinished prerequisite
            AutoAccept = false,                         -- Auto-accept quests
            AutoTurnIn = false,                         -- Auto-turn-in quests
            AutoTurnInAC = false,                       -- Auto-turn-in self-completion
            BroadcastQChanges = true,                   -- Broadcast quest progress
            BroadcastQChangesNum = 999,                 -- Broadcast threshold
            DetailBC = ".75|.75|.44|1",                 -- Detail background color
            DetailTC = ".125|.06|.03|1",                -- Detail text color
            DetailScale = .95,                          -- Detail window scale
            HCheckCompleted = false,                    -- Check completed on login
            maxLoadLevel = false,                       -- Load by level threshold
            LevelsToLoad = 10,                          -- Level threshold
            MapQuestGiversHighLevel = Nx.MaxPlayerLevel, -- Max quest giver level
            MapQuestGiversLowLevel = 1,                 -- Min quest giver level
            MapShowWatchAreas = true,                   -- Show watched areas on map
            MapWatchAreaAlpha = "1|1|1|.4",             -- Watch area alpha
            MapWatchAreaGfx = "Solid",                  -- Watch area graphic
            MapWatchAreaTrackColor = ".7|.7|.7|.5",    -- Tracked area color
            MapWatchAreaHoverColor = "1|1|1|.6",       -- Hover area color
            MapWatchColorPerQ = true,                   -- Unique color per quest
            MapWatchColorCnt = 12,                      -- Number of watch colors
            -- Watch area colors (12 distinct colors)
            MapWatchC1 = "1|0|0|1",                    -- Red
            MapWatchC2 = "0|1|0|1",                    -- Green
            MapWatchC3 = ".2|.2|1|1",                  -- Blue
            MapWatchC4 = "1|1|0|1",                    -- Yellow
            MapWatchC5 = "0|1|1|1",                    -- Cyan
            MapWatchC6 = "1|0|1|1",                    -- Magenta
            MapWatchC7 = "1|.5|0|1",                   -- Orange
            MapWatchC8 = "0|1|.5|1",                   -- Spring green
            MapWatchC9 = ".5|.066|1|1",                -- Purple
            MapWatchC10 = ".5|1|0|1",                  -- Lime
            MapWatchC11 = "0|.5|1|1",                  -- Sky blue
            MapWatchC12 = "1|0|.5|1",                  -- Pink
            PartyShare = true,                          -- Share quest progress
            ShowDailyCount = true,                      -- Show daily quest count
            ShowDailyReset = true,                      -- Show daily reset time
            ShowId = false,                             -- Show quest ID
            ShowQuestOffers = true,                     -- Show quest offers on map
            ShowAllMapPOIs = (C_QuestLog and C_QuestLog.GetQuestsOnMap) and true or false, -- Show every in-log quest on the map (Blizzard parity). On any flavor where C_QuestLog.GetQuestsOnMap exists (retail + Wrath/Cata/MoP Classic) the patcher fills in missing data; on Era/TBC this stays off so we don't show stale bundled-DB entries.
            ShowLinkExtra = true,                       -- Show extra link info
            SideBySide = true,                          -- Side by side layout
            UseAltLKey = false,                         -- Use Alt-L keybind
            SndPlayCompleted = true,                    -- Play completion sound
            -- Sound options
            Snd1 = true,                                -- Sound 1 enabled
            Snd2 = false,
            Snd3 = false,
            Snd4 = false,
            Snd5 = false,
            Snd6 = false,
            Snd7 = false,
            Snd8 = false,
            -- Quest database loading by level range
            Load0 = true,                               -- Dailies/special
            Load1 = true,                               -- Levels 1-10
            Load2 = true,                               -- Levels 11-20
            Load3 = true,                               -- Levels 21-30
            Load4 = true,                               -- Levels 31-40
            Load5 = true,                               -- Levels 41-50
            Load6 = true,                               -- Levels 51-60
            Load7 = (Nx.MaxPlayerLevel > 60),           -- Levels 61-70
            Load8 = (Nx.MaxPlayerLevel > 70),           -- Levels 71-80
            Load9 = (Nx.MaxPlayerLevel > 80),           -- Levels 81-85
            Load10 = (Nx.MaxPlayerLevel > 85),          -- Levels 86-90
            Load11 = (Nx.MaxPlayerLevel > 90),          -- Levels 91-100
            Load12 = (Nx.MaxPlayerLevel > 100),         -- Levels 101-110
            ScrollIMG = true,                           -- Use scroll image
        },

        -- Quest watch window options
        QuestWatch = {
            AchTrack = true,                            -- Track achievements
            AchZoneShow = true,                         -- Show zone achievements
            AddNew = true,                              -- Auto-watch new quests
            AddChanged = true,                          -- Auto-watch changed quests
            BGColor = "0|0|0|.4",                       -- Background color
            BlizzModify = true,                         -- Modify Blizzard watch
            BonusBar = false,                           -- Show progress bars (bonus tasks)
            BonusTask = true,                           -- Show bonus tasks
            ChalTrack = true,                           -- Track challenge modes
            FadeAll = false,                            -- Fade entire window
            FixedSize = true,                           -- Fixed window size
            GrowUp = false,                             -- Grow upward
            HideBlizz = true,                           -- Hide Blizzard watch
            HideDoneObj = false,                        -- Hide done objectives
            HideRaid = false,                           -- Hide in raids
            ItemAlpha = "1|1|1|.6",                     -- Item button alpha
            ItemScale = 10,                             -- Item button scale
            KeyUseItem = "",                            -- Use item keybind
            OCntFirst = false,                          -- Count first
            OMaxLen = 60,                               -- Max objective length
            RefreshTimer = 500,                         -- Refresh delay (ms)
            RemoveComplete = false,                     -- Remove completed
            ScenTrack = true,                           -- Track scenarios
            ShareMinimizePosition = true,               -- Share full/minimized position
            ShowClose = false,                          -- Show close button
            ModernLook = true,                          -- Blizzard-tracker style header/icons
            ShowXP = false,                             -- Show XP in watch titles
            ShowDist = true,                            -- Show distance
            ShowPerColor = false,                       -- Color by progress
            CompleteColor = "1|.82|0|1",                -- Complete quest color
            IncompleteColor = ".75|.6|0|1",             -- Incomplete quest color
            OCompleteColor = "1|1|1|1",                 -- Complete objective color
            OIncompleteColor = ".8|.8|.8|1",            -- Incomplete objective color
            Sync = true,                                -- Sync with Blizzard
            WatchFont = "Arial",                        -- Watch font
            WatchFontSize = 11,                         -- Watch font size
            WatchFontSpacing = 2,                       -- Watch line spacing
            WatchFontOutline = "",                      -- Watch font outline ("", "OUTLINE", "THICKOUTLINE")
            WatchFontShadow = false,                    -- Watch font drop shadow
        },

        -- World quest list options
        WQList = {
            showgear = true,                            -- Show gear rewards
            showap = true,                              -- Show power rewards
            showorder = true,                           -- Show currency/material/reputation rewards
            showgold = true,                            -- Show gold rewards
            showother = true,                           -- Show other rewards
            showpvp = true,                             -- Show PVP rewards
            showbounty = false,                         -- Bounty only
            sortmode = 3,                               -- Sort by zone initially
            zoneonly = false,                           -- Current zone only
            reactivated = false,                        -- One-time hidden migration
            layoutVersion = 0,                          -- Movable/resizable layout migration
            -- Faction filters
            showfaronis = true,
            showdreamweaver = true,
            showhighmountain = true,
            showlegionfall = true,
            showargussian = true,
            shownightfallen = true,
            showwardens = true,
            showkirintor = true,
            showarmyoflight = true,
            showvalarjar = true,
            bountycolor = true,                         -- Color bounty quests
        },
    },
}

-------------------------------------------------------------------------------
-- LOCAL VARIABLES
-------------------------------------------------------------------------------

local GlobalAddonName = ...

-- Tooltip for inspecting world quest items
local inspectScantip = CreateFrame("GameTooltip", GlobalAddonName.."WQInspectScanningTooltip", nil, "GameTooltipTemplate")
inspectScantip:SetOwner(UIParent, "ANCHOR_NONE")

-- World quest data. worldquestdb / worldquesttip / ITEM_LEVEL are
-- promoted to Nx.Quest so the extracted WorldQuestWindow.lua can
-- read them. File-local aliases keep existing NxQuest sites
-- unchanged.
local WQTable = {}
Nx.Quest.ITEM_LEVEL = (ITEM_LEVEL or "NO DATA FOR ITEM_LEVEL"):gsub("%%d", "(%%d+%+*)")
local ITEM_LEVEL = Nx.Quest.ITEM_LEVEL

-- Options and world quest state
Nx.Quest.worldquestdb = Nx.Quest.worldquestdb or {}
local worldquestdb = Nx.Quest.worldquestdb
Nx.Quest.emmBfA = Nx.Quest.emmBfA or {}
Nx.Quest.emmLegion = Nx.Quest.emmLegion or {}

-- Tooltip for world quest list
Nx.Quest.worldquesttip = Nx.Quest.worldquesttip
    or CreateFrame("GameTooltip", "WQListTip", nil, "GameTooltipTemplate")
Nx.Quest.worldquesttip:SetOwner(UIParent, "ANCHOR_NONE")
local worldquesttip = Nx.Quest.worldquesttip



-------------------------------------------------------------------------------
-- DEBUG
-------------------------------------------------------------------------------

--function Nx.Quest.SelectQuestLogEntry (qn)
--    Nx.prt ("QSel %s", qn)
--    Nx.Quest.OldSelectQuestLogEntry (qn)
--end

-------------------------------------------------------------------------------
-- QUEST SYSTEM INITIALIZATION
-- Initialize quest and watch data structures and windows
-------------------------------------------------------------------------------

---
-- Initialize the quest system
-- Sets up tracking tables, hooks, and windows
--
-------------------------------------------------------------------------------

-------------------------------------------------------------------------------
-- END OF FILE
-------------------------------------------------------------------------------
