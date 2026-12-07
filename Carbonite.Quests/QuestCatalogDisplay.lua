-- Carbonite.Quests | QuestCatalogDisplay
-- Read-only presentation bridge for the recovered catalog. Tracking, item
-- actions, party state, and map coordinates remain owned by their existing
-- Carbonite components. Consumers borrow a committed snapshot by quest ID.

local Nx = _G.Nx
local Quest = Nx and Nx.Quest
local Catalog = Quest and Quest.Catalog
if not Catalog then return end

local QuestAPI = Nx.Compat and Nx.Compat.Api and Nx.Compat.Api.Quest
local GetQuestObjectiveInfo = _G.GetQuestObjectiveInfo
local Display = { preparing = false }
Quest.CatalogDisplay = Display

local function FormatObjective(objective)
    local text = objective.text
    local required, fulfilled = objective.numRequired, objective.numFulfilled
    if type(text) == "string" and type(required) == "number"
        and type(fulfilled) == "number" and required > 1
        and objective.type ~= "progressbar"
        and not text:find("%d+%s*/%s*%d+") then
        return string.format("%d/%d %s", fulfilled, required, text)
    end
    return text
end

-- Display-only Era collection totals. The quest API remains authoritative
-- for completion, objective colors, tracking, and turn-in readiness.
local eraItemIDs = { [2178] = { [1] = 5469 } }
local bankDisplays = {}
local L = LibStub("AceLocale-3.0"):GetLocale("Carbonite.Quest", true)

function Quest:FormatBankAwareObjective(questID, objectiveIndex, text, kind)
    if not Nx.isClassicEra or Nx.isCamelot or kind ~= "item"
        or type(text) ~= "string" or not C_Item or not C_Item.GetItemCount then
        return text
    end

    local name, carried, required = text:match("^(.-):%s*(%d+)%s*/%s*(%d+)%s*$")
    carried, required = tonumber(carried), tonumber(required)
    if not name or name == "" or not required or required <= 0 then return text end

    local ids = eraItemIDs[questID]
    local itemID = ids and ids[objectiveIndex]
    local rows = bankDisplays[questID]
    local previous = rows and rows[objectiveIndex]
    local verified = itemID ~= nil
    if not itemID and previous and previous.name == name
        and previous.required == required then
        itemID, verified = previous.id, true
    end
    if not itemID then
        -- The client has no objective item-ID field in Era. Accept only an
        -- exact localized cache match, never a fuzzy search or a guessed ID.
        local getInfo = C_Item.GetItemInfo or GetItemInfo
        if getInfo then
            local resolvedName, link = getInfo(name)
            if resolvedName == name and type(link) == "string" then
                itemID = tonumber(link:match("item:(%d+)"))
            end
        end
    end
    if not itemID then return text end

    local bags = C_Item.GetItemCount(itemID, false)
    local total = C_Item.GetItemCount(itemID, true)
    if type(bags) ~= "number" or type(total) ~= "number"
        or bags < 0 or total < bags or (not verified and bags ~= carried) then
        return text
    end

    -- After an ID is verified, inventory changes are authoritative for the
    -- display count even if the quest API still carries the pre-transfer text.
    -- Completion and tracking continue to use native quest state.
    rows = rows or {}
    bankDisplays[questID] = rows
    rows[objectiveIndex] = {
        id = itemID, name = name, required = required, bags = bags, total = total,
    }
    local banked = total - bags
    if banked <= 0 then
        if bags == carried then return text end
        return string.format("%s: %d/%d", name, math.min(bags, required), required)
    end
    return string.format("%s: %d/%d (%s)", name, math.min(total, required),
        required, string.format(L["%d banked"], banked))
end

-- Bank moves can change the display without changing the quest log.
-- Coalesce events and refresh the quest snapshot plus visible displays when
-- a resolved item's carried or combined count actually changes.
if Nx.isClassicEra and not Nx.isCamelot and CreateFrame then
    local frame = CreateFrame("Frame")
    local pending = false
    frame:SetScript("OnEvent", function()
        if pending then return end
        pending = true
        C_Timer.After(0.1, function()
            pending = false
            local changed = false
            for questID, rows in pairs(bankDisplays) do
                local cur = Quest.QIds and Quest.QIds[questID]
                if not cur or not cur.QI or cur.QI <= 0 then
                    bankDisplays[questID] = nil
                else
                    for _, row in pairs(rows) do
                        local bags = C_Item.GetItemCount(row.id, false)
                        local total = C_Item.GetItemCount(row.id, true)
                        if type(bags) == "number" and type(total) == "number"
                            and bags >= 0 and total >= bags
                            and (row.bags ~= bags or row.total ~= total) then
                            row.bags, row.total = bags, total
                            changed = true
                        end
                    end
                end
            end
            if changed then
                -- Mark the catalog dirty before the normal quest refresh.
                -- Merely repainting previously reused a stale objective count.
                Catalog:ScheduleRefresh("classic-era-item-inventory", true)
                local watch, list = Quest.Watch, Quest.List
                if watch and watch.List then watch.ForceListRefresh = true end
                if list and list.List and list.Refresh then
                    list:Refresh("CLASSIC_ERA_ITEM_INVENTORY")
                elseif watch and watch.List then
                    watch:Update()
                end
            end
        end)
    end)
    -- Optional events differ by client build; an absent event cannot abort init.
    for _, event in ipairs({"BAG_UPDATE", "BAG_UPDATE_DELAYED", "PLAYERBANKSLOTS_CHANGED",
        "BANKFRAME_OPENED", "BANKFRAME_CLOSED"}) do
        pcall(frame.RegisterEvent, frame, event)
    end
end

function Display:Prepare(reason)
    if self.preparing then return end
    self.preparing = true
    Catalog:EnsureFresh(reason or "quest-display")
    self.preparing = false
end

function Display:GetRecord(currentQuest)
    if not Catalog.hasStateSnapshot or Catalog.stateDirty or Catalog.refreshing then
        return nil
    end
    local questID = currentQuest
    if type(currentQuest) == "table" then
        -- Party-only and history rows have their own data source.
        if currentQuest.Party or not currentQuest.QI or currentQuest.QI <= 0 then
            return nil
        end
        questID = currentQuest.QId
    end
    return Catalog:GetQuestRecord(questID)
end

function Display:GetRecordByLogIndex(logIndex)
    if not QuestAPI or not logIndex or logIndex <= 0 then return nil end
    -- Re-resolve transient indices for every indexed read. A collapsed header
    -- or an accepted/removed quest can move indices without changing identity.
    return self:GetRecord(QuestAPI:GetQuestIDForLogIndex(logIndex))
end

function Display:GetObjective(record, objectiveIndex)
    if record and record.objectiveDataReliable ~= false then
        local objective = record.objectives and record.objectives[objectiveIndex]
        if objective then
            return FormatObjective(objective), objective.type, objective.finished,
                objective.numFulfilled, objective.numRequired
        end
    end
end

function Quest:GetCatalogDisplayRecord(currentQuest)
    return Display:GetRecord(currentQuest)
end

function Quest:PrepareCatalogDisplay(reason)
    Display:Prepare(reason)
end

function Quest:GetDisplayObjectiveCount(logIndex)
    local record = Display:GetRecordByLogIndex(logIndex)
    if record and record.objectiveDataReliable ~= false then
        return record.objectiveCount
    end
    return QuestAPI and QuestAPI:GetNumObjectivesForLogIndex(logIndex) or 0
end

function Quest:GetDisplayObjectiveByLogIndex(objectiveIndex, logIndex)
    local record = Display:GetRecordByLogIndex(logIndex)
    local text, objectiveType, finished, fulfilled, required =
        Display:GetObjective(record, objectiveIndex)
    if text then return text, objectiveType, finished, fulfilled, required end
    if QuestAPI then
        return QuestAPI:GetObjectiveForLogIndex(objectiveIndex, logIndex)
    end
end

function Quest:GetDisplayObjectiveInfo(questID, objectiveIndex)
    local text, objectiveType, finished, fulfilled, required =
        Display:GetObjective(Display:GetRecord(questID), objectiveIndex)
    if text then return text, objectiveType, finished, fulfilled, required end
    if GetQuestObjectiveInfo then
        return GetQuestObjectiveInfo(questID, objectiveIndex, false)
    end
    local logIndex = QuestAPI and QuestAPI:GetLogIndexForQuestID(questID) or 0
    return self:GetDisplayObjectiveByLogIndex(objectiveIndex, logIndex)
end

function Quest:GetCatalogDisplayObjective(record, objectiveIndex)
    return Display:GetObjective(record, objectiveIndex)
end

local function OnCatalogChanged(self, catalog, reason, revision, delta)
    local watch = Quest.Watch
    if catalog:DeltaAffects("watch", delta) and watch then
        watch.ForceListRefresh = true
        if not self.preparing and watch.Win and watch.Update then
            watch:Update()
        end
    end
    local list = Quest.List
    if not self.preparing and catalog:DeltaAffects("list", delta)
        and list and list.Win and list.Win:IsShown() and list.Update then
        list:Update()
    end
end

Catalog:RegisterCallback(Display, OnCatalogChanged, { "watch", "list" })
