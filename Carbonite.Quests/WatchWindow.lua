-- Carbonite.Quests | WatchWindow
-- The Carbonite Quest Watch panel: init, layout, font, show/hide,
-- sort modes, list-control update, watch-list builder, the static
-- emissary/bounty helpers, ClearCompleted, AddQuestToWatch, plus
-- the per-frame Watch:Update entry point called from MapEngine and
-- the main update tick.

local L = LibStub('AceLocale-3.0'):GetLocale('Carbonite.Quest', true)

local Nx = _G.Nx
if not Nx then return end
Nx.Quest = Nx.Quest or {}

local SharedAPI = Nx.Compat and Nx.Compat.Api
local QuestAPI = SharedAPI and SharedAPI.Quest
local GetLiveLogInfo = Nx.Quest.GetLiveLogInfo

-- WoW globals aliased as locals for hot-path speed. Mirrors the
-- block at the top of NxQuest.lua; the watch UI does a lot of
-- formatted strings + bit ops so the aliases are worth keeping.
local bit_band   = bit.band
local bit_lshift = bit.lshift
local bit_rshift = bit.rshift
local floor      = math.floor
local max        = math.max
local strfind    = strfind  or string.find
local strsub     = strsub   or string.sub
local strbyte    = strbyte  or string.byte
local strmatch   = strmatch or string.match
local format     = format   or string.format
local gsub       = gsub     or string.gsub
local tinsert    = tinsert  or table.insert
local sort       = sort     or table.sort
local wipe       = wipe     or table.wipe
local GetTime              = GetTime
local InCombatLockdown     = InCombatLockdown
local ITEM_GRACE           = 3
local function GetQuestObjectiveInfo(questID, objectiveIndex)
    return Nx.Quest:GetDisplayObjectiveInfo(questID, objectiveIndex)
end

-- Font strings in the compact watch can show a standalone profession atlas
-- escape as raw text after wrapping. Keep the quality tier visible as text.
local function FormatWatchObjectiveText(desc)
    if type(desc) ~= "string"
        or not strfind(desc, "|A:professions-icon-quality", 1, true) then
        return desc
    end

    local quality = _G.QUALITY or "Quality"
    return gsub(desc,
        "|A:professions%-icon%-quality[^:|]-tier(%d+)%-questobjective:[^|]*|a",
        function(tier)
            return "(" .. quality .. " " .. tier .. ")"
        end)
end

-- Return one fixed-width watch line without splitting WoW text markup.
-- Atlas/texture escapes are treated as a single visible glyph; color escapes
-- are zero-width. This keeps Blizzard objective strings such as profession
-- quality atlases intact when the fixed-size tracker wraps them.
local function SplitWatchMarkupLine(text, maxVisible)
    if type(text) ~= "string" or text == "" or not maxVisible or maxVisible < 1 then
        return text, nil
    end

    local len = #text
    local i = 1
    local visible = 0
    local lastSpace

    while i <= len do
        local b = strbyte(text, i)

        if b == 124 and i < len then -- "|"
            local tag = strsub(text, i + 1, i + 1)

            if tag == "c" and i + 9 <= len then
                i = i + 10
            elseif tag == "r" then
                i = i + 2
            elseif tag == "A" then
                local close = strfind(text, "|a", i + 2, true)
                if close then
                    visible = visible + 1
                    i = close + 2
                else
                    visible = visible + 1
                    i = i + 1
                end
            elseif tag == "T" then
                local close = strfind(text, "|t", i + 2, true)
                if close then
                    visible = visible + 1
                    i = close + 2
                else
                    visible = visible + 1
                    i = i + 1
                end
            elseif tag == "H" then
                local labelStart = strfind(text, "|h", i + 2, true)
                local labelEnd = labelStart and strfind(text, "|h", labelStart + 2, true)
                if labelEnd then
                    visible = visible + 1
                    i = labelEnd + 2
                else
                    visible = visible + 1
                    i = i + 1
                end
            else
                visible = visible + 1
                i = i + 1
            end
        else
            if b == 32 then
                lastSpace = i
            end

            visible = visible + 1

            -- Avoid cutting inside a UTF-8 character on clients/locales that
            -- return non-ASCII objective text.
            if b and b >= 240 then
                i = i + 4
            elseif b and b >= 224 then
                i = i + 3
            elseif b and b >= 192 then
                i = i + 2
            else
                i = i + 1
            end
        end

        if visible >= maxVisible and i <= len then
            local cut = lastSpace
            if cut and cut > 1 then
                local restStart = cut + 1
                while restStart <= len and strbyte(text, restStart) == 32 do
                    restStart = restStart + 1
                end
                return strsub(text, 1, cut - 1), strsub(text, restStart)
            end

            return strsub(text, 1, i - 1), strsub(text, i)
        end
    end

    return text, nil
end

-- Promoted from NxQuest.lua's file-local cache helper.

-- Promoted from NxQuest.lua's file-local compat shim.
local GetQuestTagInfoCompat = Nx.Quest.GetQuestTagInfoCompat

-- Packed rows can contain quest IDs larger than WoW's 32-bit bit operations.
local GetPackedQuestID = Nx.Quest.GetPackedQuestID

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
-- Quest watch
-------------------------------------------------------------------------------

-------------------------------------------------------------------------------
-- Blizzard-tracker style chrome (title strip, tool row, state icons).
-- Only used when the client ships the atlases; otherwise the legacy
-- layout below stays untouched.
-------------------------------------------------------------------------------

local MODERN_ATLASES = {
    "Quest-In-Progress-Icon-yellow",
    "Quest-In-Progress-Icon-Brown",
    "UI-QuestIcon-TurnIn-Normal",
    "ui-questtrackerbutton-collapse-all",
    "ui-questtrackerbutton-expand-all",
}

local MODERN_LINE_H = 18        -- tool row (14px buttons + 2px above/below)
local MODERN_TITLE_H = 17       -- title row (a bit taller for the header bar)

function Nx.Quest.Watch:ModernAvailable()
    if self.ModernOK ~= nil then
        return self.ModernOK
    end
    local ok = false
    if C_Texture and C_Texture.GetAtlasInfo then
        ok = true
        for _, atlas in ipairs (MODERN_ATLASES) do
            local okCall, info = pcall (C_Texture.GetAtlasInfo, atlas)
            if not okCall or not info then
                ok = false
                self.ModernMissing = atlas
                break
            end
        end
    end
    self.ModernOK = ok
    return ok
end

local MODERN_EDGE = 2           -- inset from the frame edge for bar/lines
local WATCH_LOCK_W = 12
local WATCH_CONTROL_GAP = 4
local MODERN_CONTROL_W = WATCH_LOCK_W + WATCH_CONTROL_GAP + 16

-- The close control becomes the unlock control when the watch is locked,
-- even with ShowClose disabled. Always reserve its own header slot.
local function PositionWatchHeaderControls (win, top, height)
    local close = win.ButClose and win.ButClose.Frm
    if close then
        close:ClearAllPoints()
        close:SetPoint ("TOPRIGHT", win.Frm, "TOPRIGHT", -win.BorderW,
            top - floor ((height - close:GetHeight()) / 2))
    end

    local miner = win.ButMiner and win.ButMiner.Frm
    if miner then
        miner:ClearAllPoints()
        miner:SetPoint ("TOPRIGHT", win.Frm, "TOPRIGHT",
            -win.BorderW - WATCH_LOCK_W - WATCH_CONTROL_GAP,
            top - floor ((height - miner:GetHeight()) / 2))
    end
end

local function MakeHeaderLine (f, bw, y)
    local t = f:CreateTexture (nil, "OVERLAY", nil, -7)
    t:SetHeight (1)
    t:SetPoint ("TOPLEFT", f, "TOPLEFT", MODERN_EDGE, y)
    t:SetPoint ("TOPRIGHT", f, "TOPRIGHT", -MODERN_EDGE, y)
    t:SetColorTexture (1, 1, 1, 1)
    local grad = false
    if t.SetGradient and CreateColor then
        grad = pcall (t.SetGradient, t, "HORIZONTAL",
            CreateColor (1, .82, 0, .8), CreateColor (1, .82, 0, .05))
    end
    if not grad then
        t:SetColorTexture (1, .82, 0, .45)
    end
    return t
end

function Nx.Quest.Watch:SetupModernChrome (win)
    local f = win.Frm
    local lineH = MODERN_LINE_H
    local titleH = MODERN_TITLE_H

    win:SetTitleLineH (lineH)
    win:SetTitleXOff (2, 0)

    local bw, bh = win.BorderW, win.BorderH

    -- Rows have different heights: SetTitleLineH sizes both uniformly, so
    -- fix up the title row and the derived window metrics by hand.
    win.TitleH = titleH + lineH + 2
    win.TopH = win.TitleH + bh
    -- The title row runs from just inside the top border down to the
    -- tool row, so the text is centred in that band instead of sitting
    -- below an empty border strip.
    local barTop = -2
    local barH = bh + titleH - 2
    local fs1, fs2 = win.TitleFStr[1], win.TitleFStr[2]
    fs1:ClearAllPoints()
    fs1:SetPoint ("TOPLEFT", f, "TOPLEFT", MODERN_EDGE + 12, barTop)
    fs1:SetHeight (barH)
    fs1:SetDrawLayer ("OVERLAY", 0)
    fs2:ClearAllPoints()
    fs2:SetPoint ("TOPLEFT", f, "TOPLEFT", bw + 2, -bh - titleH - .4)
    fs2:SetPoint ("TOPRIGHT", f, "TOPRIGHT", -bw, -bh - titleH - .4)

    win:SetTitle ("|cffffd100" .. L["Quest Watch"])

    local cnt = f:CreateFontString (nil, "OVERLAY")
    cnt:SetFontObject ("NxFontS")
    cnt:SetJustifyH ("RIGHT")
    cnt:SetHeight (barH)
    cnt:SetPoint ("TOPRIGHT", f, "TOPRIGHT", -bw - MODERN_CONTROL_W - WATCH_CONTROL_GAP, barTop)
    self.CountFStr = cnt
    fs1:SetPoint ("TOPRIGHT", cnt, "TOPLEFT", -8, 0)

    local miner = win.ButMiner
    if miner then
        miner:SetType ("QuestWatchMinBlizz")
        miner:Update()
    end
    PositionWatchHeaderControls (win, barTop, barH)

    self.HdrLine1 = MakeHeaderLine (f, bw, -bh - titleH)
    self.HdrLine2 = MakeHeaderLine (f, bw, -bh - titleH - lineH)

    win.TitleFStr[2]:SetText ("")

    -- Menu and priorities stay on the left; the four toggles are
    -- re-anchored to the window's right edge (they remain children of
    -- ButMenu so fade and minimize handling is unchanged).
    local y2 = -bh - titleH - floor ((lineH - 14) / 2)
    self.ButMenu.Frm:ClearAllPoints()
    self.ButMenu.Frm:SetPoint ("TOPLEFT", f, "TOPLEFT", bw + 2, y2)
    self.ButPri.Frm:ClearAllPoints()
    self.ButPri.Frm:SetPoint ("TOPLEFT", f, "TOPLEFT", bw + 17, y2)

    local cy = -bh - titleH - lineH / 2
    local toggles = { self.ButShowOnMap, self.ButATarget, self.ButQGivers, self.ButShowParty }
    for i, but in ipairs (toggles) do
        but.Frm:ClearAllPoints()
        but.Frm:SetPoint ("CENTER", f, "TOPRIGHT", -bw - 8 - (#toggles - i) * 12, cy)
    end

end

-- Frame width that fits the title, the quest counter and the buttons.
-- Measured on the live title string (width 0 = natural width, same trick
-- as Window:GetTitleTextWidth); a hidden measuring string reports 0.
function Nx.Quest.Watch:GetModernMinWidth()
    local win = self.Win
    if not win then
        return 0
    end
    local fstr = win.TitleFStr[1]
    local prevW = fstr:GetWidth()
    fstr:SetWidth (0)
    local titleW = fstr:GetStringWidth()
    fstr:SetWidth (prevW)
    if not titleW or titleW <= 0 then
        return 0
    end
    local countW = 30
    if self.CountFStr then
        countW = max (countW, self.CountFStr:GetStringWidth() or 0)
    end
    return floor (MODERN_EDGE + 12 + titleW + 8 + countW
        + WATCH_CONTROL_GAP + MODERN_CONTROL_W + win.BorderW + .5)
end

function Nx.Quest.Watch:ApplyModernMinWidth()
    local win = self.Win
    local need = self:GetModernMinWidth()
    if not win or need <= 0 then
        return
    end
    local f = win.Frm
    local fixed = self.List and self.List.ShowAll
    local lineH = self.List and self.List:GetLineH() or 13
    -- A resizable watch restored with a tiny saved height renders zero rows.
    -- Keep room for a handful of lines below the two title rows.
    local minH = fixed and 0 or floor (win.TopH + win.BorderH + lineH * 6 + .5)

    if need ~= self.ModernMinW or minH ~= self.ModernMinH then
        self.ModernMinW = need
        self.ModernMinH = minH
        if fixed then
            self.List:SetMinSize (max (124, need - win.BorderW * 2), 1)
        elseif f.SetResizeBounds then
            f:SetResizeBounds (need, max (40, minH))
        end
    end

    if win:GetLayoutMode() == "Min" or InCombatLockdown() then
        return
    end

    local resized = false
    if f:GetWidth() < need then
        f:SetWidth (need)
        resized = true
    end
    if not fixed and f:GetHeight() < minH then
        f:SetHeight (minH)
        resized = true
    end
    if resized then
        win:Adjust()
        if type (win.LayoutMode) == "string" then
            win:RecordLayoutData()
        end
    end
end

function Nx.Quest.Watch:UpdateModernTitle (cur, maxQ)
    local win = self.Win
    if not win then
        return
    end
    win:SetTitle ("|cffffd100" .. L["Quest Watch"])
    if self.CountFStr then
        if cur then
            self.CountFStr:SetText (format ("|cff40af40%d/%d", cur, maxQ))
        else
            self.CountFStr:SetText ("")
        end
    end
    self:ApplyModernMinWidth()
end

function Nx.Quest.Watch:FitMinimizedWidth()
    local win = self.Win
    if not win or win:GetLayoutMode() ~= "Min" then
        return
    end
    win.Frm:SetWidth (max (125, self:GetModernMinWidth(), self.ModernMinW or 0))
    win:Adjust()
end

-------------------------------------------------------------------------------
-- Init and open
-------------------------------------------------------------------------------

-- Use the original watch menus as the source of option bindings and callbacks.
function Nx.Quest.Watch:CreateControlMenu()
    local watch = self
    local anchor = self.ButMenu.Frm
    local function popup(parent, width)
        local frame = CreateFrame("Frame", nil, parent, "BackdropTemplate")
        frame:SetFrameStrata("DIALOG")
        frame:SetFrameLevel(parent:GetFrameLevel() + 5)
        frame:SetClampedToScreen(true)
        frame:SetWidth(width)
        frame:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 14})
        frame:SetBackdropColor(.045, .065, .085, 1)
        frame:EnableMouse(true)
        frame:Hide()
        return frame
    end
    local root = popup(anchor, 296)
    root:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    local child = popup(root, 286)
    local pages, refresh = {}, {}
    local syncing = false
    local function sync()
        syncing = true
        for _, read in ipairs(refresh) do read() end
        syncing = false
    end
    local function button(parent, y, width, label, click)
        local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
        b:SetPoint("TOPLEFT", 8, -y)
        b:SetSize(width, 26)
        b:SetText(label)
        b:SetScript("OnClick", click)
        return b
    end
    local function group(label, height)
        local page = CreateFrame("Frame", nil, child)
        page:SetAllPoints()
        local row = button(root, 7 + #pages * 30, 280, label .. "  >", nil)
        pages[#pages + 1] = page
        local function open()
            sync()
            for _, p in ipairs(pages) do p:SetShown(p == page) end
            child:SetHeight(height)
            child:ClearAllPoints()
            local right = root:GetRight()
            local fits = not right or (right + child:GetWidth()) * root:GetEffectiveScale()
                <= UIParent:GetWidth() * UIParent:GetEffectiveScale()
            child:SetPoint(fits and "TOPLEFT" or "TOPRIGHT", row, fits and "TOPRIGHT" or "TOPLEFT", fits and 3 or -3, 2)
            child:Show()
        end
        row:SetScript("OnEnter", open)
        row:SetScript("OnClick", open)
        return page, row
    end
    local bindings, commands = {}, {}
    for _, menu in ipairs({self.Menu, self.MenuPri}) do
        for _, item in ipairs(menu.Items) do
            if item.VarName then bindings[item.VarName] = item
            elseif item.Func then commands[item.Text] = item end
        end
    end
    local function dispatch(item)
        item.Func(item.User, item, item.User)
    end
    local function command(page, y, label)
        local item = commands[label]
        if item then
            button(page, y, 270, label, function()
                root:Hide()
                dispatch(item)
            end)
        end
    end
    local function check(page, y, label, read, change)
        local b = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
        b:SetPoint("TOPLEFT", 8, -y)
        b:SetSize(26, 26)
        b:SetHitRectInsets(0, -238, 0, 0)
        local caption = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        caption:SetPoint("LEFT", b, "RIGHT", 4, 0)
        caption:SetText(label)
        b:SetScript("OnClick", function()
            change()
            sync()
        end)
        refresh[#refresh + 1] = function() b:SetChecked(read()) end
    end
    local function nativeToggle(page, y, control)
        check(page, y, control.Type.Tip, function() return control:GetPressed() end,
            function() Nx.Button.OnMouseDown(control.Frm, "LeftButton") end)
    end
    local function slider(page, y, key)
        local item = bindings[key]
        local caption = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        caption:SetPoint("TOPLEFT", 11, -y)
        local bar = CreateFrame("Slider", nil, page)
        bar:SetPoint("TOPLEFT", 12, -y-15)
        bar:SetSize(260, 18)
        bar:SetOrientation("HORIZONTAL")
        local track = bar:CreateTexture(nil, "BACKGROUND")
        track:SetPoint("LEFT")
        track:SetPoint("RIGHT")
        track:SetHeight(4)
        track:SetColorTexture(.43, .47, .52, 1)
        bar:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
        bar:GetThumbTexture():SetSize(14, 18)
        bar:SetMinMaxValues(item.SliderMin, item.SliderMax)
        if item.Step then
            bar:SetValueStep(item.Step)
            bar:SetObeyStepOnDrag(true)
        end
        local function describe(value)
            caption:SetText(format("%s  %s", item.Text, format(item.Step and "%.0f" or "%.2f", value)))
        end
        bar:SetScript("OnValueChanged", function(_, value)
            if syncing then return end
            item:SetSlider(value)
            describe(item.SliderPos)
            dispatch(item)
        end)
        refresh[#refresh + 1] = function()
            local value = item.Table[key]
            bar:SetValue(value)
            describe(value)
        end
    end
    local hasWorld = commands[L["Open World Quest List"]]
    local list = group(L["Quest List"], hasWorld and 148 or 111)
    command(list, 7, L["Watch All Quests"])
    command(list, 37, L["Remove All Watches"])
    slider(list, 69, "NXWVisMax")
    command(list, 109, L["Open World Quest List"])

    local tracking = group(L["Tracking"], 71)
    nativeToggle(tracking, 5, self.ButATarget)
    command(tracking, 36, L["Track None"])

    local filters = group(L["Watch Filters"], 189)
    nativeToggle(filters, 4, self.ButShowParty)
    for i, key in ipairs({"NXWHideUnfinished", "NXWHideGroup", "NXWHideNotInZone"}) do
        local item = bindings[key]
        local function read() return item.Table[item.VarName] end
        check(filters, 4 + i * 27, item.Text, read, function()
            item:SetChecked(not read())
            dispatch(item)
        end)
    end
    check(filters, 112, L["Show Quest Distance"], function() return Nx.qdb.profile.QuestWatch.ShowDist end, function()
        Nx.qdb.profile.QuestWatch.ShowDist = not Nx.qdb.profile.QuestWatch.ShowDist
        watch:Update()
    end)
    slider(filters, 145, "NXWHideDist")
    local sorting = group(L["Sort Order"], 124)
    slider(sorting, 7, "NXWPriDist")
    slider(sorting, 46, "NXWPriComplete")
    slider(sorting, 85, "NXWPriLevel")

    local maps, mapRow = group(L["Map and Quest Givers"], 218)
    nativeToggle(maps, 4, self.ButShowOnMap)
    local modes = {OFF or "Off", ALL or "All", L["Dailies and Weeklies"]}
    for i, label in ipairs(modes) do
        local mode = i
        check(maps, 9 + 29*i, label, function() return Nx.db.char.Map.ShowQuestGivers == mode end, function()
            if Nx.db.char.Map.ShowQuestGivers ~= mode then
                local control = watch.ButQGivers
                control:SetState(mode)
                control.UserFunc(control.User, control)
            end
        end)
    end
    refresh[#refresh + 1] = function()
        mapRow:SetText(format("%s: %s  >", L["Map and Quest Givers"], modes[Nx.db.char.Map.ShowQuestGivers] or modes[1]))
    end
    slider(maps, 130, "MapQuestGiversLowLevel")
    slider(maps, 172, "MapQuestGiversHighLevel")
    local appearance = group(L["Watch Appearance"], 119)
    slider(appearance, 7, "WatchFontSize")
    slider(appearance, 48, "WatchFontSpacing")
    command(appearance, 85, L["Options..."])
    button(root, 187, 280, DONE or "Done", function() root:Hide() end)
    root:SetHeight(220)
    root:SetScript("OnHide", function() child:Hide() end)
    root:SetScript("OnShow", sync)
    anchor:HookScript("OnHide", function() root:Hide() end)
    self.ControlMenu = root
end

function Nx.Quest.Watch:OpenControlMenu()
    if not self.ControlMenu then self:CreateControlMenu() end
    self.ControlMenu:SetShown(not self.ControlMenu:IsShown())
end

function Nx.Quest.Watch:Open()
    self.GOpts = opts
    local qopts = Nx.Quest:GetQuestOpts()

    self.Watched = {}

    self.Opened = true

    local CombatLockdown = Carbonite and Carbonite.Modules and Carbonite.Modules.CombatLockdown
    if CombatLockdown and not self.CombatExitHooked then
        self.CombatExitHooked = true
        CombatLockdown:OnExit (function()
            if self.Opened then
                self.ForceListRefresh = true
                self:Update()
            end
        end)
    end

    local fixedSize = Nx.qdb.profile.QuestWatch.FixedSize

    self.Modern = Nx.qdb.profile.QuestWatch.ModernLook and self:ModernAvailable() or false

    -- Create window

--    Nx.Window:ClrSaveData ("NxQuestWatch")

    Nx.Window:SetCreateFade (1, .15)

    local border = fixedSize and false or 0

    local win = Nx.Window:Create ("NxQuestWatch", nil, nil, nil, self.Modern and 2 or 1, border)
    self.Win = win

    -- Shared layouts retain the screen-side edge instead of always retaining
    -- the left edge. Other Carbonite windows keep their existing behavior.
    win.MinimizeToEdge = true

    win:InitLayoutData (nil, -.80, -.35, -.2, -.1)

    -- The user can treat the two layouts as one movable window or retain the
    -- legacy independent full/minimized positions. Apply this after the normal
    -- default is initialized so a first-time user's independent backup is valid.
    win:SetShareMinimizePosition (Nx.qdb.profile.QuestWatch.ShareMinimizePosition)

    win:CreateButtons (Nx.qdb.profile.QuestWatch.ShowClose, nil, true)

    win:SetUser (self, self.OnWin)
    win:SetBGAlpha (0, 1)
    win.Frm:SetClampedToScreen (true)

    local xo = 0
    local yo = 0

    if fixedSize then
        xo = 7
        yo = 3
        win:SetBorderSize (0, 7)
        win.Sizeable = false
    end

    win:SetTitleXOff (84 + xo, -1 - yo)

--    win:SetTitle ("[  ]")
    win.UserUpdateFade = self.WinUpdateFade

    -- Update helper. Can't call directly due to validation changing function

    local function update (self)
        self:Update()
    end

    -- Buttons

    local function func (self)
        self:OpenControlMenu()
    end
    self.ButMenu = Nx.Button:Create (win.Frm, "QuestWatchMenu", nil, nil, 4, -5 + yo, "TOPLEFT", 1, 1, func, self)

    local function func (self)
        self.MenuPri:Open()
    end
    self.ButPri = Nx.Button:Create (win.Frm, "QuestWatchPri", nil, nil, 19, -5 + yo, "TOPLEFT", 1, 1, func, self)

    local function func (self, but)
        local qopts = Nx.Quest:GetQuestOpts()
        qopts.NXWShowOnMap = but:GetPressed()
    end
    self.ButShowOnMap = Nx.Button:Create (self.ButMenu.Frm, "QuestWatchShowOnMap", nil, nil, 44, 0, "CENTER", 1, 1, func, self)
    self.ButShowOnMap:SetPressed (qopts.NXWShowOnMap)

    local function func (self, but)
        local qopts = Nx.Quest:GetQuestOpts()
        qopts.NXWATrack = but:GetPressed()
        self.AutoSuspended = nil
        if not but:GetPressed() and not IsShiftKeyDown() then
            Nx.Quest.Tracking = {}    -- Kill all
        end
        self:Update()
    end
    self.ButATarget = Nx.Button:Create (self.ButMenu.Frm, "QuestWatchATrack", nil, nil, 56, 0, "CENTER", 1, 1, func, self)
    self.ButATarget:SetPressed (qopts.NXWATrack)

    local function func (self, but)
        Nx.db.char.Map.ShowQuestGivers = but:GetState()
        local map = Nx.Map:GetMap (1)
        map.Guide:UpdateGatherFolders()
    end
    self.ButQGivers = Nx.Button:Create (self.ButMenu.Frm, "QuestWatchGivers", nil, nil, 68, 0, "CENTER", 1, 1, func, self)
    self.ButQGivers:SetState (Nx.db.char.Map.ShowQuestGivers)

    local function func (self, but)
        qopts.NXWWatchParty = but:GetPressed()
        Nx.Quest:PartyUpdateTimer()
    end
    self.ButShowParty = Nx.Button:Create (self.ButMenu.Frm, "QuestWatchParty", nil, nil, 80, 0, "CENTER", 1, 1, func, self)
    self.ButShowParty:SetPressed (qopts.NXWWatchParty == nil or qopts.NXWWatchParty)

    if self.Modern then
        self:SetupModernChrome (win)
    else
        PositionWatchHeaderControls (win, fixedSize and -3 or -win.BorderH, 12)
    end

    -- List

    Nx.List:SetCreateFont ("QuestWatch.WatchFont", 12)

    local list = Nx.List:Create (false, 2, -2, 100, 12 * 3, win.Frm, fixedSize, true)
    self.List = list

    list:SetUser (self, self.OnListEvent)
--    self:SetFont()

    if fixedSize then
        list:SetMinSize (124, 1)        -- Sets the window minimum
        list.Frm:EnableMouse (false)
    end

    if self.Modern then
        self:ApplyModernMinWidth()
    end

    list:ColumnAdd ("", 1, self.Modern and 18 or 14)
    list:ColumnAdd ("Name", 2, not fixedSize and 900 or 20)
--    list:ColumnAdd ("", 3, 0)
--    list:ColumnAdd ("Type", 4, 60)
--    list:ColumnAdd ("Status", 5, 500)

    win:Attach (list.Frm, 0, 1, 0, 1)

    -- Create menu button menu

    local qlist = Nx.Quest.List

    local menu = Nx.Menu:Create (list.Frm)
    self.Menu = menu

    menu:AddItem (0, L["Watch All Quests"], qlist.Menu_OnWatchAll, qlist)
    menu:AddItem (0, L["Remove All Watches"], self.Menu_OnRemoveAllWatches, self)

    menu:AddItem (0, L["Track None"], qlist.Menu_OnTrackNone, qlist)

--    local item = menu:AddItem (0, L["Max Auto Track"], update, self)
--    item:SetSlider (qopts, 1, 25, 1, "NXWAutoMax")

    local i = 25

    local item = menu:AddItem (0, L["Max Visible In List"], update, self)
    item:SetSlider (qopts, 1, i, 1, "NXWVisMax")

    if Nx.Quest.WQList:IsAvailable() then
        menu:AddItem (0, "")
        local function func()
            Nx.Quest.WQList:Show()
        end
        menu:AddItem (0, L["Open World Quest List"], func)
    end

    local function func()
        Nx.Opts:Open ("Quest Watch")
    end

    menu:AddItem (0, L["Options..."], func)

    --local item = menu:AddItem (0, L["Hide BfA Emmissaries"], update, self)
    --item:SetChecked (qopts, "NXWHideBfAEmmissaries")

    --local item = menu:AddItem (0, L["Hide Legion Emmissaries"], update, self)
    --item:SetChecked (qopts, "NXWHideLegionEmmissaries")

    -- Create priority button menu

    local menu = Nx.Menu:Create (list.Frm, 300)
    self.MenuPri = menu

    local item = menu:AddItem (0, L["Hide Unfinished Quests"], update, self)
    item:SetChecked (qopts, "NXWHideUnfinished")

    local item = menu:AddItem (0, L["Hide 5+ Group Quests"], update, self)
    item:SetChecked (qopts, "NXWHideGroup")

    local item = menu:AddItem (0, L["Hide Quests Not In Zone"], update, self)
    item:SetChecked (qopts, "NXWHideNotInZone")

--    local item = menu:AddItem (0, L["Hide Quests Not On Continent"], update, self)
--    item:SetChecked (qopts, "NXWHideNotInCont")

    local item = menu:AddItem (0, L["Hide Quests Farther Than"], update, self)
    item:SetSlider (qopts, 200, 20000, 1, "NXWHideDist")

    local item = menu:AddItem (0, L["Sort, Distance"], update, self)
    item:SetSlider (qopts, 0, 1, nil, "NXWPriDist")

    local item = menu:AddItem (0, L["Sort, Complete"], update, self)
    item:SetSlider (qopts, -200, 200, 1, "NXWPriComplete")

    local item = menu:AddItem (0, L["Sort, Low Level"], update, self)
    item:SetSlider (qopts, -200, 200, 1, "NXWPriLevel")

    local function func()
        Nx.Map:GetMap (1).Guide:UpdateGatherFolders()
    end

    local item = menu:AddItem (0, L["Quest Giver Lower Levels To Show"], func, self)
    item:SetSlider (Nx.qdb.profile.Quest, 0, 90, 1, "MapQuestGiversLowLevel")

    local item = menu:AddItem (0, L["Quest Giver Higher Levels To Show"], func, self)
    item:SetSlider (Nx.qdb.profile.Quest, 0, 90, 1, "MapQuestGiversHighLevel")

    local function func()
        Nx.Opts:NXCmdFontChange()
    end

    local item = menu:AddItem (0, L["Watch Font Size"], func, self)
    item:SetSlider (Nx.qdb.profile.QuestWatch, 6, 20, 1, "WatchFontSize")

    local item = menu:AddItem (0, L["Watch Font Spacing"], func, self)
    item:SetSlider (Nx.qdb.profile.QuestWatch, -10, 20, 1, "WatchFontSpacing")

--    local item = menu:AddItem (0, L["Group"], update, self)
--    item:SetSlider (qopts, -200, 200, 1, "NXWPriGroup")

    -- Create watch button menu

    local menu = Nx.Menu:Create (list.Frm)
    self.WatchMenu = menu

    menu:AddItem (0, L["Set as Active Quest"], self.Menu_OnSetActive, self)
    menu:AddItem (0, L["Remove Watch"], self.Menu_OnRemoveWatch, self)
    menu:AddItem (0, L["Link Quest (shift right click)"], self.Menu_OnLinkQuest, self)
    menu:AddItem (0, L["Wowhead Link"], self.Menu_OnWowhead, self)
    menu:AddItem (0, L["Show Quest Log (alt right click)"], self.Menu_OnShowQuest, self)
    menu:AddItem (0, L["Show On Map (shift left click)"], self.Menu_OnShowMap, self)
    menu:AddItem (0, L["Share"], self.Menu_OnShare, self)

    menu:AddItem (0, "")
    menu:AddItem (0, L["Abandon"], self.Menu_OnAbandon, self)

    -- A minimized watch is only its title strip and minimize/restore switch.
    -- Preserve each control's prior shown state so restore also respects the
    -- optional close button and any controls hidden before minimization.
    local minimizedHideFrames = {
        list.Frm,
        self.ButMenu.Frm,
        self.ButPri.Frm,
        self.ButShowOnMap.Frm,
        self.ButATarget.Frm,
        self.ButQGivers.Frm,
        self.ButShowParty.Frm,
    }

    if win.ButClose then
        tinsert (minimizedHideFrames, win.ButClose.Frm)
    end
    if win.ButMaxer then
        tinsert (minimizedHideFrames, win.ButMaxer.Frm)
    end
    if self.Modern then
        tinsert (minimizedHideFrames, win.TitleFStr[2])
        tinsert (minimizedHideFrames, self.HdrLine2)
    end

    -- Only the menu launcher is visible. Tracking still reads the native controls.
    self.ControlMenu = nil
    self.ButPri.Frm:Hide()
    self.ButShowOnMap.Frm:Hide()
    self.ButATarget.Frm:Hide()
    self.ButQGivers.Frm:Hide()
    self.ButShowParty.Frm:Hide()

    win:SetMinimizedHideFrames (minimizedHideFrames)

    self.FirstUpdate = true
    self.FlashColor = 0

    --

    self:SetSortMode (1)

    win:SetMinimize (win.SaveData["Minimized"])
    if Nx.Quest and Nx.Quest.TrackerHider_Apply then
        Nx.Quest:TrackerHider_Apply()
    end
end

-------------------------------------------------------------------------------
-- Setup list font
-------------------------------------------------------------------------------

function Nx.Quest.Watch:FixedChange()

    Nx.Window:ClrSaveData ("NxQuestWatch")
end

-------------------------------------------------------------------------------

function Nx.Quest.Watch:OnWin (typ)
    if self.Win:GetLayoutMode() == "Min" then
        self.FirstUpdate = true
        if self.Modern then
            self:UpdateModernTitle()
            self:FitMinimizedWidth()
        else
            self.Win:SetTitle ("")
        end
    end
    self:Update()
end

-------------------------------------------------------------------------------

function Nx.Quest.Watch:Menu_OnRemoveWatch (item)

    self:RemoveWatch (self.MenuQId, self.MenuQIndex)
    self:Update()
    Nx.Quest.List:Update()
end

function Nx.Quest.Watch:Menu_OnShowQuest()

    Nx.Quest:ToggleQuestWindow()
    --ShowUIPanel (QuestMapFrame)

    Nx.Quest.List.Bar:Select (1)
    Nx.Quest.List:Select (self.MenuQId, self.MenuQIndex)
end

function Nx.Quest.Watch:Menu_OnShowMap (item)

    self:Set (self.MenuItemData, true)
end

function Nx.Quest.Watch:Menu_OnLinkQuest()

    Nx.Quest:LinkChat (self.MenuQId)
end

-- Build the Wowhead URL for a quest, with the per-flavor subdomain.
-- Retail uses the bare domain; Classic flavors use their slug
-- (classic / tbc / wotlk / cata / mop-classic).
function Nx.Quest:WowheadURL (qId)
    local sub = ""
    if Nx.isClassicEra then sub = "classic/"
    elseif Nx.isTBCClassic then sub = "tbc/"
    elseif Nx.isWotlkClassic then sub = "wotlk/"
    elseif Nx.isCataClassic then sub = "cata/"
    elseif Nx.isMoPClassic then sub = "mop-classic/"
    end
    return format ("https://www.wowhead.com/%squest=%d", sub, qId)
end

-- Show a small popup with the quest's Wowhead URL, pre-selected and
-- locked to the URL so it can be copied (Ctrl+C) but not edited.
-- Carbonite's packed/stored qId can drift from Blizzard's live questID
-- (saved-vars from a previous session, story/display IDs, etc.), so when
-- a quest-log index is available resolve the live ID off it -- the same
-- guard the left-click super-track path uses.
function Nx.Quest:ShowWowheadLink (qId, qIndex)
    qId = Nx.Quest:ResolveLiveQuestId (qId, qIndex) or qId
    if not qId or qId == 0 then return end
    local url = self:WowheadURL (qId)
    if not StaticPopupDialogs["NxWowheadLink"] then
        StaticPopupDialogs["NxWowheadLink"] = {
            text = "Wowhead (Ctrl+C):",
            button1 = OKAY or "Okay",
            hasEditBox = 1,
            editBoxWidth = 280,
            whileDead = 1,
            hideOnEscape = 1,
            timeout = 0,
            preferredIndex = 3,        -- avoid taint of the default index
            OnShow = function (self)
                local eb = self.editBox or (self.GetName and _G[self:GetName() .. "EditBox"])
                if eb then
                    eb:SetText (self.data or "")
                    eb:HighlightText()
                    eb:SetFocus()
                end
            end,
            EditBoxOnTextChanged = function (eb)
                local parent = eb:GetParent()
                if eb:GetText() ~= parent.data then
                    eb:SetText (parent.data or "")
                    eb:HighlightText()
                end
            end,
            EditBoxOnEnterPressed  = function (eb) eb:GetParent():Hide() end,
            EditBoxOnEscapePressed = function (eb) eb:GetParent():Hide() end,
        }
    end
    StaticPopup_Show ("NxWowheadLink", nil, nil, url)
end

function Nx.Quest.Watch:Menu_OnWowhead()
    Nx.Quest:ShowWowheadLink (self.MenuQId, self.MenuQIndex)
end

function Nx.Quest.Watch:Menu_OnShare (item)

    local qi = self.MenuQIndex
    if qi > 0 then

        if GetNumSubgroupMembers() > 0 then
            Nx.Quest:ExpandQuests()
            local qId = self.MenuQId
            if QuestAPI and type (qId) == "number" and qId > 0 then
                local live = QuestAPI:GetLogIndexForQuestID (qId) or 0
                if live > 0 then
                    qi = live
                end
            end
            QuestLogPushQuest (qi)
            Nx.Quest:RestoreExpandQuests()
        else
            Nx.prt (L["Must be in party to share"])
        end
    end
end

function Nx.Quest.Watch:Menu_OnAbandon (item)
    -- The watch row's log index is only a snapshot. Selecting the quest-list
    -- row here can refresh that list before Abandon resolves the live quest.
    Nx.Quest:Abandon (self.MenuQIndex, self.MenuQId)
end

function Nx.Quest.Watch:Menu_OnSetActive (item)
    -- "Set as Active Quest" — Blizzard's super-track on retail / Wrath+
    -- Classic; on older flavors fall back to mirroring it as the only
    -- Carbonite-tracked quest, which drives the same map blob/arrow.
    local qId = self.MenuQId
    if not qId or qId <= 0 then
        return
    end
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
        -- Combat-defer: insecure super-track mutations fire
        -- SUPER_TRACKING_CHANGED in our taint and trip the protected
        -- SetPassThroughButtons in Blizzard's QuestDataProvider.
        Nx.SuperTrackSafe(function()
            Nx.SetSuperTrackedQuestIDSafe(qId)
        end)
        return
    end
    local cur = Nx.Quest.CurQ and self.MenuQIndex and Nx.Quest:FindCurByIndex(self.MenuQIndex)
    local mask = cur and cur.TrackMask
    if not mask or mask == 0 then mask = 0xffffffff end
    Nx.Quest.Tracking = {}
    Nx.Quest.Tracking[qId] = mask
    if not InCombatLockdown() then
        Nx.Quest:TrackOnMap(qId, 0, true, true)
    end
    self:Update()
end

function Nx.Quest.Watch:Menu_OnRemoveAllWatches (item)

    local curq = Nx.Quest.CurQ

    for n = 1, curq and #curq or 0 do

        local cur = curq[n]
        self:RemoveWatch (cur.QId, cur.QI)
    end

    self:Update()
    Nx.Quest.List:Update()
end

local function GetBlizzardQuestWatchState (questId, questIndex)
    if not questId or questId <= 0 then
        return nil
    end

    if C_QuestLog and C_QuestLog.GetQuestWatchType then
        return C_QuestLog.GetQuestWatchType (questId) ~= nil
    end

    if questIndex and questIndex > 0 and IsQuestWatched then
        return IsQuestWatched (questIndex) and true or false
    end

    return nil
end

-- Burning Crusade Classic has five native quest-watch slots and fills them
-- on its own: objective progress auto-watches a quest on a countdown, and a
-- full tracker evicts the oldest countdown entry. Carbonite's list is not
-- limited, so on that client the native tracker is never allowed to remove a
-- Carbonite watch, and its countdown auto-watches are not imported either.
local BCC_NATIVE_WATCH_LIMIT_FALLBACK = 5

local function IsBCCLimitedQuestWatchClient()
    return type (_G.QUEST_WATCH_LIST) == "table"
        and type (_G.AutoQuestWatch_Insert) == "function"
end

local function GetNativeQuestWatchCount()
    if not GetNumQuestWatches then
        return nil
    end

    local count = GetNumQuestWatches()
    if type (count) == "number" and count >= 0 then
        return count
    end

    return nil
end

local function GetBCCNativeQuestWatchLimit()
    local limit = _G.MAX_WATCHABLE_QUESTS
    if type (limit) ~= "number" or limit <= 0 then
        limit = BCC_NATIVE_WATCH_LIMIT_FALLBACK
    end
    return limit
end

local function GetBCCNativeWatchTimer (questId)
    local watchList = _G.QUEST_WATCH_LIST
    if type (watchList) ~= "table" then
        return nil, false
    end

    for _, watch in ipairs (watchList) do
        if type (watch) == "table" and watch.id == questId then
            return watch.timer, true
        end
    end

    return nil, false
end

local function IsBCCNativeAutomaticWatch (questId)
    local timer, found = GetBCCNativeWatchTimer (questId)
    local noExpire = _G.QUEST_WATCH_NO_EXPIRE
    return found and type (timer) == "number" and type (noExpire) == "number"
        and timer ~= noExpire
end

local function GetLiveQuestIndex (questId, fallbackIndex)
    local questIndex

    if QuestAPI then
        questIndex = QuestAPI:GetLogIndexForQuestID (questId)
    end

    if questIndex and questIndex > 0 then
        return questIndex
    end

    -- During quest-log rebuilds Carbonite can still hold the prior index.
    -- Reuse it only when the client can confirm that it still names this ID.
    if fallbackIndex and fallbackIndex > 0 then
        if QuestAPI then
            if QuestAPI:GetQuestIDForLogIndex (fallbackIndex) == questId then
                return fallbackIndex
            end
        elseif GetQuestIDFromLogIndex then
            if GetQuestIDFromLogIndex (fallbackIndex) == questId then
                return fallbackIndex
            end
        else
            return fallbackIndex
        end
    end

    return 0
end

function Nx.Quest.Watch:SyncBlizzardWatch (questId, questIndex, watched)
    local profile = Nx.qdb and Nx.qdb.profile
    if not profile or not profile.QuestWatch or not profile.QuestWatch.Sync
            or not questId or questId <= 0 then
        return false
    end

    if QuestAPI then
        questIndex = QuestAPI:GetLogIndexForQuestID (questId)
    end

    if not questIndex or questIndex <= 0 then
        return false
    end

    local currentlyWatched = GetBlizzardQuestWatchState (questId, questIndex)
    if currentlyWatched == watched then
        return false
    end

    -- Never push a sixth Carbonite watch into BCC's five-slot native tracker.
    -- The quest remains watched in Carbonite and can be mirrored later after
    -- a native slot becomes available; no Blizzard entry is evicted.
    if IsBCCLimitedQuestWatchClient() and watched then
        local nativeCount = GetNativeQuestWatchCount()
        if nativeCount and nativeCount >= GetBCCNativeQuestWatchLimit() then
            return false
        end
    end

    local Quest = Nx.Quest
    Nx.SuperTrackSafe (function()
        local liveIndex = QuestAPI and QuestAPI:GetLogIndexForQuestID (questId)
            or questIndex

        if not liveIndex or liveIndex <= 0
                or GetBlizzardQuestWatchState (questId, liveIndex) == watched then
            return
        end

        local mirrored = self.BlizzMirrored
        if not mirrored then
            mirrored = {}
            self.BlizzMirrored = mirrored
        end

        -- Pick the API by availability, not by flavor: Forever runs the
        -- mainline code base (C_QuestLog.AddQuestWatch by quest ID) while
        -- Nx.isRetail is false there, and Classic clients only have the
        -- index-based globals.
        if C_QuestLog and C_QuestLog.AddQuestWatch and C_QuestLog.RemoveQuestWatch then
            local isWorldQuest = QuestUtils_IsQuestWorldQuest
                and QuestUtils_IsQuestWorldQuest (questId)
            local changeWatch
            if isWorldQuest then
                changeWatch = watched and C_QuestLog.AddWorldQuestWatch
                    or C_QuestLog.RemoveWorldQuestWatch
            else
                changeWatch = watched and C_QuestLog.AddQuestWatch
                    or C_QuestLog.RemoveQuestWatch
            end
            if changeWatch then
                changeWatch (questId)
            end
        else
            local changeWatch = watched and AddQuestWatch or RemoveQuestWatch
            if not changeWatch then
                return
            end

            -- Classic hooks AddQuestWatch to infer map-pin clicks. Mirroring a
            -- watch-list change is not a click and must not toggle the active quest.
            local previousSuppress = Quest._addWatchSuppress
            Quest._addWatchSuppress = true
            changeWatch (liveIndex)
            Quest._addWatchSuppress = previousSuppress
        end

        -- Remember only the watches Blizzard actually accepted. A full
        -- (no quest ID) QUEST_WATCH_LIST_CHANGED resync may drop those when
        -- Blizzard no longer lists them, but never a Carbonite-only watch
        -- that could not be mirrored (tracker full, API missing).
        if watched and GetBlizzardQuestWatchState (questId, liveIndex) then
            mirrored[questId] = true
        else
            mirrored[questId] = nil
        end
    end)

    return true
end

function Nx.Quest.Watch:OnBlizzardWatchChanged (questId, added)
    local Quest = Nx.Quest
    local profile = Nx.qdb and Nx.qdb.profile
    if not profile or not profile.QuestWatch or not profile.QuestWatch.Sync
            or not Quest.CurCharacter or not Quest.CurCharacter.Q then
        return
    end

    local limitedBCCWatch = IsBCCLimitedQuestWatchClient()

    local function RefreshWatchWindows()
        self.ForceListRefresh = true
        self:Update()

        local questList = Quest.List
        if questList and questList.Win and questList.Win.IsShown
                and questList.Win:IsShown() then
            questList:Update()
        end
    end

    local function ApplyWatchState (changedQuestId, questIndex, watched)
        if type (changedQuestId) ~= "number" or changedQuestId <= 0
                or watched == nil then
            return false
        end

        local currentStatus, currentTime = Quest:GetQuest (changedQuestId)
        local changed = false
        if watched then
            if currentStatus ~= "W" then
                self.ApplyingBlizzardWatch = true
                Quest:SetQuest (changedQuestId, "W", currentTime)
                self.ApplyingBlizzardWatch = nil
                changed = true
            end
        else
            local liveIndex = GetLiveQuestIndex (changedQuestId, questIndex)
            local shouldSetUnwatched = currentStatus == "W"
                or (liveIndex > 0 and currentStatus == nil)

            -- A historical "C" normally belongs to a quest already turned
            -- in and must survive Blizzard's automatic watch removal. Only
            -- repair it when Blizzard confirms the still-active quest has not
            -- actually been completed by this character.
            if currentStatus == "C" and liveIndex > 0
                    and C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted
                    and not C_QuestLog.IsQuestFlaggedCompleted (changedQuestId) then
                shouldSetUnwatched = true
            end

            -- Preserve completed history after turn-in, when the quest has
            -- already left the log. If it is still an active log entry, an
            -- unwatch is authoritative even when stale data marked it "C".
            if shouldSetUnwatched then
                self.ApplyingBlizzardWatch = true
                Quest:SetQuest (changedQuestId, "c", currentTime)
                self.ApplyingBlizzardWatch = nil
                changed = true
            end

            if Quest.Tracking then
                Quest.Tracking[changedQuestId] = nil
            end

            if Quest.AcceptRefreshGuard and Quest.AcceptRefreshGuard.WatchedQuestIds then
                Quest.AcceptRefreshGuard.WatchedQuestIds[changedQuestId] = nil
            end

            if Quest.IsTargeted and Quest:IsTargeted (changedQuestId)
                    and Quest.Map and Quest.Map.ClearTargets then
                Quest.Map:ClearTargets()
            end
        end

        return changed
    end

    local changed = false
    local refresh = false
    if type (questId) == "number" and questId > 0 then
        local cur = Quest.QIds and Quest.QIds[questId]
        if not cur and Quest.CurQ then
            for _, candidate in ipairs (Quest.CurQ) do
                if candidate.QId == questId and candidate.QI and candidate.QI > 0 then
                    cur = candidate
                    break
                end
            end
        end

        local questIndex = GetLiveQuestIndex (questId, cur and cur.QI)
        if added == nil then
            added = GetBlizzardQuestWatchState (questId, questIndex)
        end

        if limitedBCCWatch and (added == false
                or IsBCCNativeAutomaticWatch (questId)) then
            return
        end

        if added == false and self.BlizzMirrored then
            self.BlizzMirrored[questId] = nil
        end

        changed = ApplyWatchState (questId, questIndex, added)

        -- The event itself is authoritative. Rebuild even when Carbonite's
        -- saved status already matched it so a stale rendered row is removed.
        refresh = added ~= nil
    else
        local seenQuestIds = {}
        for _, cur in ipairs (Quest.CurQ or {}) do
            local currentQuestId = cur.QId
            if cur.QI and cur.QI > 0 and currentQuestId and currentQuestId > 0
                    and not seenQuestIds[currentQuestId] then
                seenQuestIds[currentQuestId] = true
                local questIndex = GetLiveQuestIndex (currentQuestId, cur.QI)
                local watched = GetBlizzardQuestWatchState (currentQuestId, questIndex)
                if watched == false
                        and not (self.BlizzMirrored and self.BlizzMirrored[currentQuestId]) then
                    watched = nil
                end
                if not limitedBCCWatch
                        or (watched and not IsBCCNativeAutomaticWatch (currentQuestId)) then
                    changed = ApplyWatchState (currentQuestId, questIndex, watched) or changed
                end
            end
        end
    end

    if not changed and not refresh then
        return
    end

    RefreshWatchWindows()
end

function Nx.Quest.Watch:RemoveWatch (qId, qI)

    local i, cur, id = Nx.Quest:FindCur (qId, qI)

    if i then

        local qStatus, qTime = Nx.Quest:GetQuest (id)
        if qStatus ~= "c" and qStatus ~= "C" then

            Nx.Quest:SetQuest (id, "c", qTime)
            Nx.Quest:PartyStartSend()
        end

        if qId > 0 then
            Nx.Quest.Tracking[qId] = nil

            if Nx.Quest:IsTargeted (qId) then
                Nx.Quest.Map:ClearTargets()
            end

            self:SyncBlizzardWatch (qId, qI, false)
        end

        self.ForceListRefresh = true
    end
end

-------------------------------------------------------------------------------
-- Show or hide
-------------------------------------------------------------------------------

function Nx.NXWatchKeyToggleMini()

    local self = Nx.Quest.Watch
--    self.ButMini:SetPressed (not self.ButMini:GetPressed())

    self.Win:ToggleMinimize()
    self:Update()
end

function Nx.NXWatchKeyUseItem()

    if NxListFrms1 then
        NxListFrms1:Click()
    end
end

-- An explicit target (a watch-list click, a map click, a TomTom waypoint, a
-- gather route) suspends auto-targeting, otherwise it would steal the target
-- straight back. The button un-presses for the session only: the saved
-- NXWATrack preference is untouched and ResumeAutoTarget presses the button
-- again once that explicit target is gone.
function Nx.Quest.Watch:ClearAutoTarget (keepTracking)

    if Nx.Quest.Enabled then

        if not keepTracking then
            Nx.Quest.Tracking = {}    -- Kill all
        end

        self:SuspendAutoTarget()
        self:Update()
    end
end

function Nx.Quest.Watch:SuspendAutoTarget()
    if self.ButATarget and self.ButATarget:GetPressed() then
        self.ButATarget:SetPressed (false)
        self.AutoSuspended = true
    end
end

function Nx.Quest.Watch:ResumeAutoTarget()
    if not self.AutoSuspended or not self.ButATarget then return end
    if self.ButATarget:GetPressed() then
        self.AutoSuspended = nil
        return
    end
    if Nx.Map:GetTargetInfo() then return end

    self.AutoSuspended = nil
    local qopts = Nx.Quest:GetQuestOpts()
    if qopts.NXWATrack then
        self.ButATarget:SetPressed (true)
    end
end

-------------------------------------------------------------------------------
-- Set sort mode
-------------------------------------------------------------------------------

local QuestWatchDistUp

function Nx.Quest.Watch:SetSortMode (mode)
    QuestWatchUpdate = Nx:ScheduleTimer(self.OnUpdateTimer,.01,self)
end

function Nx.Quest.Watch:OnUpdateTimer (item)

    if Nx:TimeLeft(QuestWatchDistUp) == 0 then
        self:Update()
        self.CalcDistCnt = 3
    end
    return 1.5
end

-------------------------------------------------------------------------------
-- Update list security stub
-------------------------------------------------------------------------------

local qw_elapsed = 0
local qw_lasttime
local qw_ttl = 9999

local function checkWatchTimer()
    if qw_lasttime then
        local curtime = debugprofilestop()
        qw_elapsed = curtime - qw_lasttime
        qw_lasttime = curtime
    else
        qw_lasttime = debugprofilestop()
    end
    qw_ttl = qw_ttl + qw_elapsed
    if qw_ttl < Nx.qdb.profile.QuestWatch.RefreshTimer then
        return false
    end
    qw_ttl = 0
    return true
end

function Nx.Quest.Watch:Update()
    self.CalcDistI = 1
    self.CalcDistCnt = 25

    if QuestWatchDistUp then
        Nx:CancelTimer(QuestWatchDistUp)
        QuestWatchDistUp = nil
    end

    -- Explicit membership changes must rebuild on the next timer tick instead
    -- of waiting behind the ordinary distance/objective refresh delay.
    local delay = self.ForceListRefresh and 0.01 or 0.5
    QuestWatchDistUp = Nx:ScheduleTimer(self.OnTimer, delay, self)
end

function Nx.Quest.Watch:ClearCustom ()
    Nx.Quest.Custom = {}
end

function Nx.Quest.Watch:AddCustom(newstring, newstring2, newstring3)
    local num = #Nx.Quest.Custom
    num = num + 1
    Nx.Quest.Custom[num] = {}
    Nx.Quest.Custom[num].str = newstring
    if newstring2 then
        Nx.Quest.Custom[num].buttontxt = newstring2
    end
    if newstring3 then
        Nx.Quest.Custom[num].buttonfunc = newstring3
    end
end

function Nx.Quest.Watch:OnTimer (item)

    local curq = Nx.Quest.CurQ
    if not curq then
        QuestWatchDistUp = nil
        return
    end

    local i = self.CalcDistI
    local cnt = self.CalcDistCnt

    Nx.Quest:CalcDistances (i, i + cnt - 1)

    i = i + cnt

    if i <= #curq then
        self.CalcDistI = i
        QuestWatchDistUp = Nx:ScheduleTimer(self.OnTimer,.2,self)
        return
    end

    local watched = self:UpdateList()
    QuestWatchDistUp = nil

--    Nx.Quest:Route (watched)
end

-------------------------------------------------------------------------------
-- Update watch list helper functions (moved outside for performance)
-------------------------------------------------------------------------------

-- Emissary click handler (static function to avoid recreation)
local function WatchList_EmmFunc(id)
    local qId = GetPackedQuestID(id)
    local bId = bit_band(id, 0xff)
    --WorldMapFrame.overlayFrames[3].SetSelectedBountyIndex(bId)
end

-- Add objectives to tooltip (static function)
local function WatchList_AddObjectives(tip, questID, numObjectives)
    for objectiveIndex = 1, numObjectives do
        local objectiveText, objectiveType, finished = GetQuestObjectiveInfo(questID, objectiveIndex, false)
        if objectiveText and #objectiveText > 0 then
            local color = finished and GRAY_FONT_COLOR or HIGHLIGHT_FONT_COLOR
            tip:AddLine(QUEST_DASH .. objectiveText, color.r, color.g, color.b, true)
        end
    end
end

-- Scan tooltip for bounty info (static function)
local function WatchList_ScanTip(bounty)
    local tipVisible = GameTooltip:IsShown()
    local tipText = ""
    local questIndex = QuestAPI and QuestAPI:GetLogIndexForQuestID(bounty.questID) or 0
    local info = GetLiveLogInfo and GetLiveLogInfo(questIndex)
    local title = info and info.title

    if title and not tipVisible then
        -- Use Nx.TooltipText as scratchpad to avoid tainting GameTooltip
        local scanTip = Nx.TooltipText
        scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
        if scanTip.ItemTooltip then scanTip.ItemTooltip:Hide() end

        scanTip:SetText(title, HIGHLIGHT_FONT_COLOR:GetRGB())
        if Nx.Quest.AddQuestTimeToTooltipCompat then
            Nx.Quest.AddQuestTimeToTooltipCompat(scanTip, bounty.questID)
        end

        local questDescription
        if QuestAPI then
            _, questDescription = QuestAPI:GetQuestText(questIndex)
        end
        if questDescription then
            scanTip:AddLine(questDescription, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
        end

        WatchList_AddObjectives(scanTip, bounty.questID, bounty.numObjectives)

        if bounty.turninRequirementText then
            scanTip:AddLine(bounty.turninRequirementText, RED_FONT_COLOR.r, RED_FONT_COLOR.g, RED_FONT_COLOR.b, true)
        end

        if GameTooltip_AddQuestRewardsToTooltip then
            GameTooltip_AddQuestRewardsToTooltip(scanTip, bounty.questID, TOOLTIP_QUEST_REWARDS_STYLE_EMISSARY_REWARD)
        end

        local numLines = scanTip:NumLines()
        for i = 1, numLines do
            local lineText = scanTip["TextLeft"..i] and scanTip["TextLeft"..i]:GetText() or ""
            if lineText then
                if i == 2 or i == 3 or strfind(lineText, "Rewards") then
                    tipText = tipText .. format("|cff%02x%02x%02x%s", NORMAL_FONT_COLOR.r * 255, NORMAL_FONT_COLOR.g * 255, NORMAL_FONT_COLOR.b * 255, lineText) .. "|r\n"
                else
                    if i == numLines then
                        local money = GetQuestLogRewardMoney(bounty.questID)
                        if money > 0 then
                            tipText = tipText .. GetCoinTextureString(money)
                        end
                    end
                    tipText = tipText .. lineText .. "\n"
                end
            end
        end
        local itemTip = scanTip.ItemTooltip
        if itemTip and itemTip.NumLines then
            for i = 1, itemTip:NumLines() do
                local tipTexture = itemTip.Icon and itemTip.Icon:GetTexture()
                local textFrame = itemTip["TextLeft"..i]
                if textFrame then
                    local r, g, b = textFrame:GetTextColor()
                    tipText = tipText .. ((i == 1 and tipTexture) and "|T"..tipTexture..":33|t " or "\n") .. format("|cff%02x%02x%02x%s", r * 255, g * 255, b * 255, textFrame:GetText()) .. "|r\n"
                end
            end
        end
        scanTip:Hide()
    end

    return tipText
end

-------------------------------------------------------------------------------
-- Scenario compatibility and rendering
-------------------------------------------------------------------------------

-- C_ScenarioInfo is the current structured API. Keep the tuple-returning
-- C_Scenario path as a fallback for supported Classic clients and older
-- branches that have not exposed the structured functions yet.
local function WatchList_GetScenarioInfo()
    if C_ScenarioInfo and C_ScenarioInfo.GetScenarioInfo then
        local info = C_ScenarioInfo.GetScenarioInfo()
        if info then
            return info
        end
    end

    if C_Scenario and C_Scenario.GetInfo then
        local name, currentStage, numStages, flags, isComplete = C_Scenario.GetInfo()
        if name then
            return {
                name = name,
                currentStage = currentStage or 0,
                numStages = numStages or 0,
                flags = flags or 0,
                isComplete = isComplete or false,
            }
        end
    end
end

local function WatchList_GetScenarioStepInfo(stepID)
    if C_ScenarioInfo and C_ScenarioInfo.GetScenarioStepInfo then
        local info = C_ScenarioInfo.GetScenarioStepInfo(stepID)
        if info then
            return info
        end
    end

    if C_Scenario and C_Scenario.GetStepInfo then
        local title, description, numCriteria, stepFailed, isBonusStep,
            isForCurrentStepOnly, shouldShowBonusObjective, _, _,
            weightedProgress, rewardQuestID, widgetSetID, returnedStepID =
            C_Scenario.GetStepInfo(stepID)
        if title then
            return {
                title = title,
                description = description or "",
                numCriteria = numCriteria or 0,
                stepFailed = stepFailed or false,
                isBonusStep = isBonusStep or false,
                isForCurrentStepOnly = isForCurrentStepOnly or false,
                shouldShowBonusObjective = shouldShowBonusObjective or false,
                weightedProgress = weightedProgress,
                rewardQuestID = rewardQuestID or 0,
                widgetSetID = widgetSetID,
                stepID = returnedStepID or stepID,
            }
        end
    end
end

local function WatchList_GetScenarioCriteriaInfo(criteriaIndex, stepID)
    if C_ScenarioInfo then
        local info
        if stepID and C_ScenarioInfo.GetCriteriaInfoByStep then
            info = C_ScenarioInfo.GetCriteriaInfoByStep(stepID, criteriaIndex)
        elseif C_ScenarioInfo.GetCriteriaInfo then
            info = C_ScenarioInfo.GetCriteriaInfo(criteriaIndex)
        end
        if info then
            return info
        end
    end

    if C_Scenario then
        local getter
        if stepID and C_Scenario.GetCriteriaInfoByStep then
            getter = function()
                return C_Scenario.GetCriteriaInfoByStep(stepID, criteriaIndex)
            end
        elseif C_Scenario.GetCriteriaInfo then
            getter = function()
                return C_Scenario.GetCriteriaInfo(criteriaIndex)
            end
        end

        if getter then
            local description, criteriaType, completed, quantity, totalQuantity,
                flags, assetID, quantityString, criteriaID, duration, elapsed,
                failed, isWeightedProgress, isFormatted = getter()
            if description then
                return {
                    description = description,
                    criteriaType = criteriaType or 0,
                    completed = completed or false,
                    quantity = quantity or 0,
                    totalQuantity = totalQuantity or 0,
                    flags = flags or 0,
                    assetID = assetID or 0,
                    quantityString = quantityString or "",
                    criteriaID = criteriaID or 0,
                    duration = duration or 0,
                    elapsed = elapsed or 0,
                    failed = failed or false,
                    isWeightedProgress = isWeightedProgress or false,
                    isFormatted = isFormatted or false,
                }
            end
        end
    end
end

local function WatchList_FormatScenarioCriteria(info)
    local description = info.description or ""

    if info.isFormatted then
        return description
    end

    if info.isWeightedProgress then
        local quantityString = info.quantityString
        if quantityString and quantityString ~= "" then
            return format("%s %s", quantityString, description)
        end
    end

    local quantity = info.quantity or 0
    local totalQuantity = info.totalQuantity or 0
    if totalQuantity > 0 then
        return format("%d/%d %s", quantity, totalQuantity, description)
    end

    return description
end

local function WatchList_AddScenarioCriteria(list, info)
    local text = WatchList_FormatScenarioCriteria(info)
    local status
    if info.completed then
        status = L["Complete"] or "Complete"
    elseif info.failed then
        status = FAILED or "Failed"
    end

    if status then
        text = format("%s |cffff0000[|cffffffff%s|cffff0000]", text, status)
    end

    list:ItemAdd(0)
    list:ItemSetOffset(16, -1)
    list:ItemSet(2, "|cffffffff" .. text)
    list:ItemSetButton("QuestWatch", false)

    local duration = info.duration or 0
    local elapsed = info.elapsed or 0
    if duration > 0 and elapsed <= duration and not info.completed and not info.failed then
        list:ItemAdd(0)
        list:ItemSetOffset(16, -1)
        list:ItemSet(2, format("|cffffffff%s: %s",
            L["Time Left"] or "Time Left",
            Nx.Util_GetTimeElapsedMinSecStr(duration - elapsed)))
    end
end

local function WatchList_AddScenario(list)
    local scenarioInfo = WatchList_GetScenarioInfo()
    if not scenarioInfo or not scenarioInfo.name or (scenarioInfo.numStages or 0) <= 0 then
        return false
    end

    local currentStage = scenarioInfo.currentStage or 0
    local numStages = scenarioInfo.numStages or 0
    local scenarioComplete = scenarioInfo.isComplete or currentStage > numStages
    local stepInfo = WatchList_GetScenarioStepInfo()

    list:ItemAdd(0)
    list:ItemSet(2, format("|cffff8888%s%s", L["Scenario: "] or "Scenario: ", scenarioInfo.name))
    if stepInfo and stepInfo.description and stepInfo.description ~= "" then
        list:ItemSetButtonTip(stepInfo.description)
    end
    list:ItemSetButton("QuestWatch", false)

    local stageText
    if scenarioComplete then
        stageText = format(" |cffff0000[|cffffffff%s|cffff0000]", L["Complete"] or "Complete")
    elseif currentStage > 0 then
        stageText = format(" |cffff0000%s[|cffffffff%d|cffff0000/|cffffffff%d|cffff0000]",
            L["Stage "] or "Stage ", currentStage, numStages)
        if stepInfo and stepInfo.title and stepInfo.title ~= "" then
            stageText = stageText .. ": |cff00ff00" .. stepInfo.title
        end
    end

    if stageText then
        list:ItemAdd(0)
        list:ItemSet(2, stageText)
    end

    local shouldShowCriteria = true
    if C_Scenario and C_Scenario.ShouldShowCriteria then
        shouldShowCriteria = C_Scenario.ShouldShowCriteria()
    end

    if shouldShowCriteria and not scenarioComplete and stepInfo then
        for criteriaIndex = 1, stepInfo.numCriteria or 0 do
            local criteriaInfo = WatchList_GetScenarioCriteriaInfo(criteriaIndex)
            if criteriaInfo then
                WatchList_AddScenarioCriteria(list, criteriaInfo)
            end
        end
    end

    -- Bonus step enumeration remains on C_Scenario in current clients. Render
    -- each visible step independently so a Delve with more than one bonus
    -- objective does not collapse them into a single mismatched row.
    if C_Scenario and C_Scenario.GetBonusSteps then
        local bonusSteps = C_Scenario.GetBonusSteps() or {}
        for _, stepID in ipairs(bonusSteps) do
            local bonusInfo = WatchList_GetScenarioStepInfo(stepID)
            if bonusInfo then
                local bonusTitle = bonusInfo.title
                if not bonusTitle or bonusTitle == "" then
                    bonusTitle = BONUS_OBJECTIVE or "Bonus Objective"
                end

                list:ItemAdd(0)
                list:ItemSet(2, format(" |cffff0000%s: |cff00ff00%s",
                    BONUS_OBJECTIVE or "Bonus Objective", bonusTitle))

                for criteriaIndex = 1, bonusInfo.numCriteria or 0 do
                    local criteriaInfo = WatchList_GetScenarioCriteriaInfo(criteriaIndex, stepID)
                    if criteriaInfo then
                        WatchList_AddScenarioCriteria(list, criteriaInfo)
                    end
                end
            end
        end
    end

    return true
end

-- GetQuestsOnMap is not exclusively a bonus-objective feed on modern retail:
-- Midnight also includes ordinary campaign/story quests. Blizzard routes those
-- through CampaignQuestObjectiveTracker, which enumerates the actual quest
-- watches, rather than through its task tracker. Keep the same separation here
-- so a map entry cannot resurrect a quest that the player explicitly unwatched.
local function WatchList_ShouldShowTask (Quest, questId, questIndex)
    if type (questId) ~= "number" or questId <= 0
            or Quest:GetQuest (questId) == "c" then
        return false
    end

    local questInfo
    if C_QuestLog then
        if (not questIndex or questIndex <= 0)
                and C_QuestLog.GetLogIndexForQuestID then
            questIndex = C_QuestLog.GetLogIndexForQuestID (questId)
        end

        if questIndex and questIndex > 0 and C_QuestLog.GetInfo then
            questInfo = C_QuestLog.GetInfo (questIndex)
        end
    end

    local classifications = Enum and Enum.QuestClassification
    local classification = questInfo and questInfo.questClassification
    if classification == nil and C_QuestInfoSystem
            and C_QuestInfoSystem.GetQuestClassification then
        classification = C_QuestInfoSystem.GetQuestClassification (questId)
    end

    local campaignClassification = classifications and classifications.Campaign
    if campaignClassification ~= nil
            and classification == campaignClassification then
        return false
    end

    if questInfo and (questInfo.campaignID ~= nil or questInfo.isStory) then
        return false
    end

    local isWorldQuest = false
    if C_QuestLog and C_QuestLog.IsWorldQuest then
        isWorldQuest = C_QuestLog.IsWorldQuest (questId)
    elseif QuestUtils_IsQuestWorldQuest then
        isWorldQuest = QuestUtils_IsQuestWorldQuest (questId)
    end

    -- A normal accepted quest can also appear in the map feed. Only genuine
    -- bonus/task objectives and world quests belong in the separate section.
    if questInfo and questInfo.isTask == false and not isWorldQuest then
        return false
    end

    if C_QuestLog and C_QuestLog.IsQuestTask
            and not C_QuestLog.IsQuestTask (questId)
            and not isWorldQuest then
        return false
    end

    return true
end

-- Blizzard distinguishes a world quest the player deliberately pinned from
-- the Automatic watch created while the player is inside the quest's area.
-- Only the former is persistent: an Automatic watch must not keep a task in
-- Carbonite's tracker after GetTaskInfo reports that the player left it.
--
-- Older clients do not expose GetQuestWatchType. On those clients an entry in
-- the world-quest watch list is treated as persistent, preserving the legacy
-- behaviour instead of guessing at a watch type that the API cannot report.
local function WatchList_IsPersistentWorldQuestWatch (
    isWatched,
    watchType,
    watchTypesKnown
)
    if not isWatched then
        return false
    end

    if not watchTypesKnown then
        return true
    end

    local questWatchTypes = Enum and Enum.QuestWatchType
    if not questWatchTypes or questWatchTypes.Manual == nil then
        return true
    end

    return watchType == questWatchTypes.Manual
end

-- GetTaskInfo is still Blizzard's authoritative in-area predicate on Retail
-- (and is what Blizzard_WorldQuestObjectiveTracker uses). IsOnQuest only says
-- that a quest is in the log; using it as an area test caused Automatic world
-- quest watches to survive after QUEST_REMOVED. Keep IsOnQuest solely as a
-- compatibility fallback for clients that do not provide GetTaskInfo.
local function WatchList_IsTaskInArea (questId)
    if GetTaskInfo then
        local isInArea = GetTaskInfo (questId)
        return isInArea == true
    end

    return C_QuestLog and C_QuestLog.IsOnQuest
        and C_QuestLog.IsOnQuest (questId) == true or false
end

-- Queue every world-quest feed into one ordered section. Current-map tasks,
-- quest-log task fallbacks, and manually watched off-map quests can report the
-- same quest, so use the quest ID as the stable de-duplication key.
local function WatchList_QueueWorldQuest(
    worldQuests,
    queuedQuestIDs,
    questId,
    title,
    numObjectives
)
    if type(questId) ~= "number" or questId <= 0 then
        return false
    end

    if queuedQuestIDs[questId] then
        return false
    end

    queuedQuestIDs[questId] = true
    worldQuests[#worldQuests + 1] = {
        questId = questId,
        title = title,
        numObjectives = numObjectives,
    }
    return true
end

local function WatchList_AddTaskQuestRows(
    list,
    questId,
    title,
    numObjectives,
    titleRowID
)
    if type(questId) ~= "number" or questId <= 0 then
        return false
    end

    if (not title or title == "")
        and C_TaskQuest and C_TaskQuest.GetQuestInfoByQuestID then
        title = C_TaskQuest.GetQuestInfoByQuestID(questId)
    end
    if (not title or title == "")
        and C_QuestLog and C_QuestLog.GetTitleForQuestID then
        title = C_QuestLog.GetTitleForQuestID(questId)
    end

    if type(titleRowID) ~= "number" then
        titleRowID = questId * 0x10000
    end
    list:ItemAdd(titleRowID)
    list:ItemSet(
        2,
        Nx.Util_str2colstr(Nx.qdb.profile.QuestWatch.OIncompleteColor)
            .. (title or L["Retrieving data"] or "")
    )

    if type(numObjectives) ~= "number" then
        numObjectives = C_QuestLog and C_QuestLog.GetNumQuestObjectives
            and C_QuestLog.GetNumQuestObjectives(questId)
    end
    if type(numObjectives) == "number" and numObjectives > 0 then
        for objectiveIndex = 1, numObjectives do
            local text, objectiveType =
                GetQuestObjectiveInfo(questId, objectiveIndex, false)
            if objectiveType == "progressbar" then
                list:ItemAdd(0)
                list:ItemSetOffset(16, -1)
                local percent = C_TaskQuest
                    and C_TaskQuest.GetQuestProgressBarInfo
                    and C_TaskQuest.GetQuestProgressBarInfo(questId) or 0
                if Nx.qdb.profile.QuestWatch.BonusBar then
                    local filled = floor(percent)
                    local empty = 100 - filled
                    local bar = filled > 0
                        and format(
                            " |TInterface\\Addons\\Carbonite\\Gfx\\Skin\\InfoBarB:12:%d:|t",
                            filled
                        )
                        or " "
                    if empty > 0 then
                        bar = bar .. format(
                            "|TInterface\\Addons\\Carbonite\\Gfx\\Skin\\InfoBarBG:12:%d:|t",
                            empty
                        )
                    end
                    list:ItemSet(2, format("%s %.2f%%", bar, percent))
                else
                    list:ItemSet(
                        2,
                        format("|cff00ff00%s %.2f%%", L["Progress: "], percent)
                    )
                end
            elseif text and text ~= "" then
                list:ItemAdd(0)
                list:ItemSetOffset(16, -1)
                list:ItemSet(2, "|cff00ff00" .. text)
            end
        end
    end

    return true
end

local function WatchList_AddWorldQuestSection(list, worldQuests)
    if #worldQuests == 0 then
        return false
    end

    list:ItemAdd(0)
    list:ItemSet(
        2,
        "|cffff00ff----[ |cffffff00"
            .. L["WORLD QUEST"]
            .. " |cffff00ff]----"
    )

    for _, worldQuest in ipairs(worldQuests) do
        WatchList_AddTaskQuestRows(
            list,
            worldQuest.questId,
            worldQuest.title,
            worldQuest.numObjectives
        )
    end

    list:ItemAdd(0)
    list:ItemSet(2, "|cffff00ff------------------------------")
    return true
end

-------------------------------------------------------------------------------
-- Update watch list
-------------------------------------------------------------------------------

function Nx.Quest.Watch:UpdateList()
--    Nx.prt ("QWatchUpdate")
    self.UpdateListCount = (self.UpdateListCount or 0) + 1
    Nx.Quest:PrepareCatalogDisplay("watch-list-display")

    local Nx = Nx
    local Quest = Nx.Quest
    local Map = Nx.Map
    local map = Map:GetMap(1)
    local qopts = Nx.Quest:GetQuestOpts()

    -- Cache quest options (accessed once at start)
    local hideBfAEmmissaries = qopts["NXWHideBfAEmmissaries"]
    local hideLegionEmmissaries = qopts["NXWHideLegionEmmissaries"]
    local hideUnfinished = qopts["NXWHideUnfinished"]
    local hideGroup = qopts["NXWHideGroup"]
    local hideNotInZone = qopts["NXWHideNotInZone"]
    local hideNotInCont = qopts["NXWHideNotInCont"]
    local rawHideDist = qopts["NXWHideDist"]
    local hideDist = (rawHideDist >= 19900 and 99999 or rawHideDist) / 4.575  -- Convert to world units
    local priDist = qopts.NXWPriDist

    local gopts = self.GOpts

    -- Cache profile settings (avoid repeated deep lookups)
    local qwProfile = Nx.qdb.profile.QuestWatch
    local fixedSize = qwProfile.FixedSize
    local showDist = qwProfile.ShowDist
    local showPerColor = qwProfile.ShowPerColor
    local hideDoneObj = qwProfile.HideDoneObj
    local itemScale = qwProfile.ItemScale
    local itemAlpha = qwProfile.ItemAlpha
    local oMaxLen = qwProfile.OMaxLen
    local hideBlizz = qwProfile.HideBlizz

    -- Cache color settings
    local Cols = Quest.Cols
    local defaults = Quest.defaults.profile.QuestWatch
    local customComplete = qwProfile.CompleteColor ~= defaults.CompleteColor and Cols["compColor"]
    local customIncomplete = qwProfile.IncompleteColor ~= defaults.IncompleteColor and Cols["incompColor"]
    local oCompColor = Cols["oCompColor"]
    local oIncompColor = Cols["oIncompColor"]

    -- Cache the super-tracked quest so each row can flag the active one.
    -- Matches what the rest of the modern WoW UI considers "the quest the
    -- arrow is pointing at" — POI on map, objective tracker row, etc.
    -- Same source as UpdateIcons: super-track on retail / Wrath+,
    -- Carbonite ActiveQID on older flavors.
    local superTrackedQID = (C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID()) or 0
    if superTrackedQID == 0 then
        superTrackedQID = Nx.Quest.ActiveQID or 0
    end

    -- List

    local list = self.List

    local oldw, oldh = list:GetSize()

    local clearlist = checkWatchTimer()
    if self.ForceListRefresh then
        clearlist = true
        self.ForceListRefresh = nil
    end

    if clearlist then
        list:SetBGColor (Nx.Quest.Cols["BGColorR"], Nx.Quest.Cols["BGColorG"], Nx.Quest.Cols["BGColorB"], Nx.Quest.Cols["BGColorA"])
        list:Empty()
    end
    local watched = wipe (self.Watched)
    local curq = Quest.CurQ

    if curq then

        for n, cur in ipairs (curq) do
            local qId = cur.QId
            local id = qId > 0 and qId or cur.Title
            local qStatus = Nx.Quest:GetQuest (id)
            -- Party progress annotates our own watched quests; it must not
            -- override an explicit unwatch. Keep showing party-only quests
            -- until the user explicitly removes their watch as well.
            local qWatched = qStatus == "W"
                or (cur.Party and cur.PartyDesc and qStatus ~= "c")

--            Nx.prt ("qid %s %s dist %s", qId, qStatus, cur.Distance)

            if qWatched and (cur.Distance < hideDist or cur.Distance > 999999) then

                if (not hideUnfinished or cur.CompleteMerge) and
                    (not hideGroup or cur.PartySize < 5) and
                    (not hideNotInZone or cur.InZone) and
                    (not hideNotInCont or cur.InCont) then

                    local d = max (cur.Distance * priDist * cur.Priority * 10 + cur.Priority * 100, 0)
                    d = cur.HighPri and 0 or d
                    d = floor (d) * 256 + n
                    tinsert (watched, d)
                end
            end
        end

        sort (watched)
        local disti = watched[1]

        -- Auto target objective of closest quest

        self:ResumeAutoTarget()

        if self.ButATarget:GetPressed() then
            if disti then
                local cur = curq[bit_band (disti, 0xff)]
                Quest:CalcAutoTrack (cur)
            end
        end

        -- Remember closest quest for com

        self.ClosestCur = disti and curq[bit_band(disti, 0xff)]

        --

        -- Emmissaries (using static helper functions defined above UpdateList)
        local emmBfA_Sel = nil --WorldMapFrame.overlayFrames[3].selectedBountyIndex
        local emmLegion_Sel = nil --WorldMapFrame.overlayFrames[3].selectedBountyIndex

        -- BfA
        if not hideBfAEmmissaries and #Nx.Quest.emmBfA > 0 then
            list:ItemAdd(0)
            list:ItemSet(2,"|cff00ff00----[ |cffffff00" .. "BfA Emissaries" .. " |cff00ff00]----")

            for bountyIndex, bounty in ipairs(Nx.Quest.emmBfA) do
                local objectiveText, objectiveType, finished, numFulfilled, numRequired = GetQuestObjectiveInfo(bounty.questID, 1, false)
                if objectiveText then
                    list:ItemAdd(bounty.questID * 0x10000 + bountyIndex)
                    list:ItemSetOffset (16, -1)
                    list:ItemSet(2,"|cffcccccc" .. objectiveText)
                    list:ItemSetButtonTip(WatchList_ScanTip(bounty))
                    list:ItemSetButton("QuestWatchEmissaryTip", emmBfA_Sel == bountyIndex)
                    list:ItemSetFunc(WatchList_EmmFunc, bounty.questID * 0x10000 + bountyIndex)
                end
            end

            if #Nx.Quest.emmLegion == 0 or hideLegionEmmissaries then
                list:ItemAdd(0)
                list:ItemSet(2,"|cff00ff00--------------------------------")
            end
        end

        -- Legion
        if not hideLegionEmmissaries and #Nx.Quest.emmLegion > 0 then
            list:ItemAdd(0)
            list:ItemSet(2,"|cff00ff00----[ |cffffff00" .. "Legion Emissaries" .. " |cff00ff00]----")

            for bountyIndex, bounty in ipairs(Nx.Quest.emmLegion) do
                local objectiveText, objectiveType, finished, numFulfilled, numRequired = GetQuestObjectiveInfo(bounty.questID, 1, false)

                if objectiveText then
                    list:ItemAdd(bounty.questID * 0x10000 + bountyIndex)
                    list:ItemSetOffset (16, -1)
                    list:ItemSet(2,"|cffcccccc" .. objectiveText)
                    list:ItemSetButtonTip(WatchList_ScanTip(bounty))
                    list:ItemSetButton("QuestWatchEmissaryTip", emmLegion_Sel == bountyIndex)
                    list:ItemSetFunc(WatchList_EmmFunc, bounty.questID * 0x10000 + bountyIndex)
                end
            end

            list:ItemAdd(0)
            list:ItemSet(2,"|cff00ff00-------------------------------------")
        end

        if not self.Win:IsSizeMin() and self.Win:IsVisible() then
            self.FlashColor = (self.FlashColor + 1) % 2
            list:SetItemFrameScaleAlpha (itemScale, Nx.Util_str2a (itemAlpha))
            if hideBlizz and not InCombatLockdown() then
                --ObjectiveTrackerFrame:Hide()        -- Hide Blizzard's
            end
            if Nx.Quest.AltView then
                local curnum = 1
                for a,b in pairs (Nx.Quest.Custom) do
                    list:ItemAdd(curnum)
                    list:ItemSet(2,Nx.Quest.Custom[a].str)
                    if Nx.Quest.Custom[a].buttontxt then
                        list:ItemSetButtonTip(Nx.Quest.Custom[a].buttontxt)
                        list:ItemSetButton("QuestWatchCustomTip",false)
                    end
                    if Nx.Quest.Custom[a].buttonfunc then
                        list:ItemSetFunc(Nx.Quest.Custom[a].buttonfunc)
                    end
                    curnum = curnum + 1
                end
            else
                if clearlist then
                if Nx.qdb.profile.QuestWatch.ChalTrack then
                  local cTimer = {} --{GetWorldElapsedTimers()}
                    for a,id in ipairs(cTimer) do
                      local ProvingGroundsType, _, _, _ = C_Scenario.GetProvingGroundsInfo()
                      if ProvingGroundsType ~= 0 then
                        id = 2
                      end
                      local description, elapsedTime, isChallengeModeTimer = GetWorldElapsedTime(id)
                      if isChallengeModeTimer == 2 then
                        list:ItemAdd(0)
                        list:ItemSet(2,format("|cffff8888%s",description))
                        list:ItemSetButton("QuestWatch",false)
                        local s = "  |cffffffff" .. SecondsToTime(elapsedTime)
                        list:ItemAdd(0)
                        list:ItemSet(2,s)
                      end
                      if isChallengeModeTimer == 3 then
                        local difficulty, curWave, maxWave, duration = C_Scenario.GetProvingGroundsInfo()
                        local diff = ""
                        list:ItemAdd(0)
                        if difficulty == 1 then
                            diff = "|cffffffff" ..L["Difficulty: "] .."|cff8C7853" ..L["Bronze"]
                        end
                        if difficulty == 2 then
                            diff = "|cffffffff" ..L["Difficulty: "] .."|cffC0C0C0" ..L["Silver"]
                        end
                        if difficulty == 3 then
                            diff = "|cffffffff" ..L["Difficulty: "] .."|cffC77826" ..L["Gold"]
                        end
                        list:ItemSet(2,format("|cffff8888%s",diff))
                        list:ItemSetButton("QuestWatch",false)
                        local s = "  |cffff0000 " ..L["Wave: "] .."[|cffffffff" .. curWave .. "|cffff0000/|cffffffff" .. maxWave .. "|cffff0000]|cff00ff00 " .. SecondsToTime(duration-elapsedTime)
                        list:ItemAdd(0)
                        list:ItemSet(2,s)
                      end
                    end
                end
                if qwProfile.ScenTrack then
                    WatchList_AddScenario(list)
                end
                local tasks = {}
                local worldQuests = {}
                local queuedWorldQuestIDs = {}
                local watchedWorldQuestIDs = {}
                local watchedWorldQuests = {}
                local watchedWorldQuestTypes = {}
                local worldQuestWatchTypesKnown = C_QuestLog
                    and C_QuestLog.GetQuestWatchType ~= nil

                -- Blizzard's world-quest watch list is independent of the
                -- current map and quest-log task lists. Preserve its order and
                -- use a set for the two existing feed paths to avoid duplicates.
                if C_QuestLog
                    and C_QuestLog.GetNumWorldQuestWatches
                    and C_QuestLog.GetQuestIDForWorldQuestWatchIndex then
                    local watchCount = C_QuestLog.GetNumWorldQuestWatches()
                    for watchIndex = 1, watchCount do
                        local questId =
                            C_QuestLog.GetQuestIDForWorldQuestWatchIndex(watchIndex)
                        if questId and questId > 0 and not watchedWorldQuests[questId] then
                            watchedWorldQuests[questId] = true
                            if worldQuestWatchTypesKnown then
                                watchedWorldQuestTypes[questId] =
                                    C_QuestLog.GetQuestWatchType(questId)
                            end
                            watchedWorldQuestIDs[#watchedWorldQuestIDs + 1] = questId
                        end
                    end
                end
                -- World quests / bonus tasks feed. The 12.0 engine is unified
                -- across flavors, but some C_TaskQuest functions are disabled
                -- on individual Classic clients. Discover candidates through
                -- GetQuestsOnMap, then use GetTaskInfo (when available) only
                -- for its authoritative in-area flag. Gate the feed so a
                -- client missing the discovery API skips it without erroring.
                local taskApiOK = C_TaskQuest and C_TaskQuest.GetQuestsOnMap
                    and C_TaskQuest.GetQuestInfoByQuestID
                if Nx.qdb.profile.QuestWatch.BonusTask and taskApiOK then
                    local taskInfo = C_TaskQuest.GetQuestsOnMap(Nx.Map.UpdateMapID)
                    if taskInfo then
                        for i=1,#taskInfo do
                            local questId = taskInfo[i].questID
                            local numObjectives = taskInfo[i].numObjectives
                            tasks[questId] = true
                            local persistentWatch =
                                WatchList_IsPersistentWorldQuestWatch(
                                    watchedWorldQuests[questId],
                                    watchedWorldQuestTypes[questId],
                                    worldQuestWatchTypesKnown
                                )
                            -- Manual watches remain visible outside the area.
                            -- Automatic/unwatched tasks require Blizzard's
                            -- live in-area flag and the ordinary task filter.
                            if persistentWatch
                                or WatchList_IsTaskInArea(questId)
                                    and WatchList_ShouldShowTask (Quest, questId) then
                                local title, factionID = C_TaskQuest.GetQuestInfoByQuestID(questId)
                                local questTagInfo = GetQuestTagInfoCompat(questId)
                                local tagID = questTagInfo and questTagInfo.tagID
                                local tagName = questTagInfo and questTagInfo.tagName
                                local worldQuestType = questTagInfo and questTagInfo.worldQuestType
                                local rarity = questTagInfo and questTagInfo.quality
                                local isElite = questTagInfo and questTagInfo.isElite
                                local tradeskillLineIndex = questTagInfo and questTagInfo.tradeskillLineID
                                if worldQuestType ~= nil then
                                    WatchList_QueueWorldQuest(
                                        worldQuests,
                                        queuedWorldQuestIDs,
                                        questId,
                                        title,
                                        numObjectives
                                    )
                                else
                                    list:ItemAdd(0)
                                    list:ItemSet(2,"|cffff00ff----[ |cffffff00" .. L["BONUS TASK"] .. " |cffff00ff]----")
                                    WatchList_AddTaskQuestRows(
                                        list,
                                        questId,
                                        title,
                                        numObjectives,
                                        questId * 0x10000
                                    )
                                    list:ItemAdd(0)
                                    list:ItemSet(2,"|cffff00ff----------------------------")
                                end
                            end
                        end
                    end
                    local taskInfo = QuestAPI and QuestAPI:GetNumEntries() or 0
                    if taskInfo > 0 then
                        for i=1,taskInfo do
                            local info, questId
                            if GetLiveLogInfo then
                                info, questId = GetLiveLogInfo(i)
                            end
                            local title = info and info.title
                            local isTask = info and info.isTask
                            if isTask and questId and tasks[questId] ~= true
                                    and WatchList_ShouldShowTask (Quest, questId, i) then
                                tasks[questId] = true
                                local title, factionID = C_TaskQuest.GetQuestInfoByQuestID(questId)
                                local questTagInfo = GetQuestTagInfoCompat(questId)
                                local tagID = questTagInfo and questTagInfo.tagID
                                local tagName = questTagInfo and questTagInfo.tagName
                                local worldQuestType = questTagInfo and questTagInfo.worldQuestType
                                local rarity = questTagInfo and questTagInfo.quality
                                local isElite = questTagInfo and questTagInfo.isElite
                                local tradeskillLineIndex = questTagInfo and questTagInfo.tradeskillLineID
                                local numObjectives = C_QuestLog and C_QuestLog.GetNumQuestObjectives
                                    and C_QuestLog.GetNumQuestObjectives(questId)
                                if worldQuestType ~= nil then
                                    WatchList_QueueWorldQuest(
                                        worldQuests,
                                        queuedWorldQuestIDs,
                                        questId,
                                        title,
                                        numObjectives
                                    )
                                else
                                    list:ItemAdd(0)
                                    list:ItemSet(2,"|cffff00ff----[ |cffffff00" .. L["BONUS TASK"] .. " |cffff00ff]----")
                                    WatchList_AddTaskQuestRows(
                                        list,
                                        questId,
                                        title,
                                        numObjectives,
                                        0
                                    )
                                    list:ItemAdd(0)
                                    list:ItemSet(2,"|cffff00ff-------------------------------")
                                end
                            end
                        end
                    end

                    -- A manually watched WQ can be outside the current map and
                    -- absent from the regular quest log. Add only persistent
                    -- (Manual, or legacy untyped) watches here. Automatic
                    -- watches are area-scoped and must not leak into this feed.
                    for _, questId in ipairs(watchedWorldQuestIDs) do
                        local persistentWatch =
                            WatchList_IsPersistentWorldQuestWatch(
                                true,
                                watchedWorldQuestTypes[questId],
                                worldQuestWatchTypesKnown
                            )
                        if persistentWatch and tasks[questId] ~= true then
                            tasks[questId] = true
                            WatchList_QueueWorldQuest(
                                worldQuests,
                                queuedWorldQuestIDs,
                                questId
                            )
                        end
                    end

                    -- Emit one shared section after all three feeds have been
                    -- merged. Individual world quests keep their own title and
                    -- objectives, but no longer repeat the section header.
                    WatchList_AddWorldQuestSection(list, worldQuests)
                end
                if Nx.qdb.profile.QuestWatch.AchTrack then
                    local achs = Nx.Quest.TrackedAchievements
                    for id, ach in pairs (achs) do
                        local aId, aName, aPoints, aComplete, aMonth, aDay, aYear, aDesc, numC, aCriteria = unpack(ach)
                        if aName then        -- Person had nil name happen
                            list:ItemAdd (0)
                            list:ItemSet (2, format ("|cffdf9fff" ..L["Achievement:"] .. " %s", aName))
                            local progressCnt = 0
                            local tip = aDesc
                            for n = 1, numC do
                                local cName, cType, cComplete, cQuantity, cReqQuantity, _, _, _, cQuantityString = unpack(aCriteria[n])
                                local color = cComplete and "|cff80ff80" or "|cffa0a0a0"
                                if not cComplete and cReqQuantity > 1 and cQuantity > 0 then
                                    progressCnt = progressCnt + 1
                                    tip = tip .. (cQuantityString and format ("\n%s%s: %s", color, cName, cQuantityString) or format ("\n%s%s: %s / %s", color, cName, cQuantity, cReqQuantity))
                                else
                                    tip = tip .. format ("\n%s%s", color, cName)
                                end
                            end
                            list:ItemSetButton ("QuestWatchTip", false)
                            list:ItemSetButtonTip (tip)
                            local showCnt = 0
                            for n = 1, numC do
                                local cName, cType, cComplete, cQuantity, cReqQuantity, _, _, _, cQuantityString = unpack(aCriteria[n])
                                if not cComplete and (progressCnt <= 3 or cQuantity > 0) then
                                    list:ItemAdd (0)
                                    local s = "  |cffcfafcf"
                                    if numC == 1 then
                                        if cReqQuantity > 1 then
                                            s = s .. (cQuantityString or format ("%s/%s", cQuantity, cReqQuantity))
                                        else
                                            s = s .. cName
                                        end
                                    else
                                        s = s .. cName
                                        if cReqQuantity > 1 then
                                            s = s .. format (": %s/%s", cQuantity, cReqQuantity)
                                        end
                                    end
                                    showCnt = showCnt + 1
                                    if showCnt >= 3 then
                                        s = s .. "..."
                                    end
                                    list:ItemSet (2, s)
                                    if showCnt >= 3 then
                                        break
                                    end
                                end
                            end
                        end
                    end
                end

                local s = Nx.qdb.profile.QuestWatch.AchZoneShow and Nx.Map:GetZoneAchievement()
                if s then
                    list:ItemAdd (0)
                    list:ItemSet (2, s)
                end

    --            Nx.prtVar ("Watched", watched)

                local watchNum = 1

                for _, distn in ipairs (watched) do

                    local n = bit_band (distn, 0xff)

                    local cur = curq[n]
                    local qId = cur.QId
                    --if not IsQuestTask(qId) then
                    if true then
                        if 1 then
                            local catalogRecord = Quest:GetCatalogDisplayRecord(cur)
                            local title = catalogRecord and catalogRecord.title or cur.Title
                            local level = catalogRecord and catalogRecord.level or cur.Level
                            local isComplete = cur.CompleteMerge
                            local isAC = cur.IsAutoComplete
                            -- Cached flags can drift from server truth between
                            -- RecordQuestsLog passes. In particular, once
                            -- Blizzard's AutoQuestPopup processes a
                            -- ShowQuestComplete call the popup is removed,
                            -- and a follow-up RecordQuestsLog can drop
                            -- cur.IsAutoComplete even when the quest is still
                            -- pending server-side (e.g. user closed the
                            -- completion dialog because bags were full).
                            -- Re-check live completion and auto-complete state
                            -- so stale transition flags cannot drive the row.
                            if qId and qId > 0 and C_QuestLog then
                                local liveCompletion = Quest.GetQuestCompletionState
                                    and Quest.GetQuestCompletionState(qId)

                                -- Never let a stale/transient failure replace
                                -- an already confirmed completion. If the live
                                -- state is now merely active, clear a cached
                                -- failure so the row cannot flash red while
                                -- Blizzard finishes the completion transition.
                                if liveCompletion == 1 then
                                    isComplete = 1
                                elseif isComplete ~= 1 then
                                    isComplete = liveCompletion
                                end
                                if not isAC and QuestAPI then
                                    local logIdx = QuestAPI:GetLogIndexForQuestID(qId)
                                    if logIdx and logIdx > 0
                                            and QuestAPI:IsAutoCompleteForLogIndex(logIdx) then
                                        isAC = true
                                    end
                                end
                            end
                            local quest = cur.Q
                            local qi = cur.QI
                            local lbNum = catalogRecord and catalogRecord.objectiveDataReliable ~= false
                                and catalogRecord.objectiveCount or cur.LBCnt
--                            local link, item, charges = GetQuestLogSpecialItemInfo (questIndex)
                            list:ItemAdd (qId * 0x10000 + qi)
                            local trackMode = Quest.Tracking[qId] or 0
                            local obj = quest and (quest["End"] or quest["Start"])
                            local isSuperTracked = superTrackedQID > 0 and qId == superTrackedQID
                            if self.Modern then
                                local isTarget = isSuperTracked or Quest:IsTargeted (qId, 0)
                                local noZone = false
                                if obj then
                                    local _, zone = Quest:GetSEPos (obj)
                                    noZone = not zone
                                end
                                if qId == 0 then
                                    list:ItemSetButton ("QuestWatchProgErr", false)
                                elseif isComplete or lbNum == 0 then
                                    local pressed = bit_band (trackMode, 1) > 0
                                    local butType
                                    if isComplete then
                                        if isAC then
                                            butType, pressed = "QuestWatchDoneAC", false
                                        elseif noZone then
                                            butType, pressed = "QuestWatchDoneErr", false
                                        else
                                            butType = isTarget and "QuestWatchDoneTarget" or "QuestWatchDone"
                                        end
                                    elseif noZone then
                                        butType, pressed = "QuestWatchProgErr", false
                                    else
                                        butType = isTarget and "QuestWatchProgTogTarget" or "QuestWatchProgTog"
                                    end
                                    list:ItemSetButton (butType, pressed)
                                elseif not obj then
                                    list:ItemSetButton ("QuestWatchProgErr", false)
                                else
                                    list:ItemSetButton (isTarget and "QuestWatchProgTipTarget" or "QuestWatchProgTip", false)
                                end
                            elseif qId == 0 then
                                list:ItemSetButton ("QuestWatchErr", false)
                            elseif isComplete or lbNum == 0 then
                                local butType = "QuestWatch"
                                local pressed = false
                                if bit_band (trackMode, 1) > 0 then
                                    pressed = true
                                end
                                if Quest:IsTargeted (qId, 0) then
                                    butType = "QuestWatchTarget"
                                end
                                if obj then
                                    local name, zone = Quest:GetSEPos (obj)
                                    if not zone or not zone then
                                        butType = "QuestWatchErr"
                                    end
                                end
                                if isComplete and isAC then
                                    butType = "QuestWatchAC"
                                    pressed = false
                                end
                                list:ItemSetButton (butType, pressed)
                            elseif not obj then
                                list:ItemSetButton ("QuestWatchErr", false)
                            else
                                list:ItemSetButton ("QuestWatchTip", false)        -- QuestWatchTip  >  QuestWatch?
                            end
                            -- Skip the WatchItem icon when the quest is
                            -- finished, unless Blizzard's API explicitly
                            -- says to keep it visible after completion
                            -- (some hand-in items must stay clickable).
                            local itemImg, itemCharges = cur.ItemImg, cur.ItemCharges
                            local seen = qId > 0 and self.ItemSeen and self.ItemSeen[qId]
                            if cur.ItemLink and qId > 0 then
                                self.ItemSeen = self.ItemSeen or {}
                                self.ItemSeen[qId] = { Img = itemImg, Charges = itemCharges, T = GetTime() }
                            elseif seen and not isComplete and GetTime() - seen.T < ITEM_GRACE then
                                itemImg, itemCharges = seen.Img, seen.Charges
                            else
                                seen = nil
                            end
                            local showItem = (cur.ItemLink or seen)
                                and Nx.qdb.profile.QuestWatch.ItemScale >= 1
                                and (not isComplete or cur.ItemShowOnComplete)
                            if showItem then
                                list:ItemSetFrame ("WatchItem~" .. cur.QI .. "~" .. itemImg .. "~" .. itemCharges
                                    .. (self.Modern and "~R" or ""))
                            end
                            list:ItemSetButtonTip ((cur.ObjText or "?") .. (cur.PartyDesc or ""))
                            -- Older quest modules expose only the level-based color helper.
                            local getTitleColor = Quest.GetQuestTitleColorStr or Quest.GetCachedDifficultyColorStr
                            local difficultyColor = getTitleColor and getTitleColor(level, qId) or "|cffffffff"
                            local color = difficultyColor
                            if isComplete then
                                color = customComplete or difficultyColor
                            else
                                color = customIncomplete or difficultyColor
                            end
                            local lvlStr = ""
                            if level > 0 then
                                lvlStr = format ("%s%2d%s ", difficultyColor, level, cur.TagShort)
                            end
                            local nameStr = format ("%s%s%s", lvlStr, color, title)
                            if isSuperTracked and not self.Modern then
                                -- Yellow chevron marks the super-tracked quest.
                                nameStr = "|cffffd200>|r " .. nameStr
                            end
                            if cur.NewTime and time() < cur.NewTime + 60 then
                                nameStr = format ("|cff00%2x00" ..L["New: "] .."%s", self.FlashColor * 200 + 55, nameStr)
                            end
                            if isComplete then
                                local obj = quest and (quest["End"] or quest["Start"])
                                if lbNum > 0 or not obj then
                                    nameStr = nameStr .. (isComplete == 1 and "|cff80ff80 " ..L["(Complete)"] or "|cfff04040 - " .. FAILED)
                                else
                                    local desc = Quest:UnpackSE (obj)
                                    nameStr = format ("%s |cffffffff(%s)", nameStr, desc)
                                end
                            end
                            if showDist then
                                local d = cur.Distance * 4.575
                                if d < 1000 then
                                    nameStr = format ("%s |cff808080%d " .. L["yds"], nameStr, d)
                                elseif cur.Distance < 99999 then
                                    nameStr = format ("%s |cff808080%.1fK " .. L["yds"], nameStr, d / 1000)
                                end
                            end
                            if cur.PartyCnt then
                                nameStr = format ("%s |cffb0b0f0(+%s)", nameStr, cur.PartyCnt)
                            end
                            if cur.Party then
                                nameStr = nameStr .. " |cffb0b0f0" .. cur.Party
                            end
                            list:ItemSet (2, nameStr)
                            if cur.TimeExpire then    -- Have a timer?
                                list:ItemAdd (0)
                                list:ItemSet (2, format ("  |cfff06060%s %s", TIME_REMAINING, SecondsToTime (cur.TimeExpire - time())))
                            end
                            if isComplete and isAC then
                                list:ItemAdd (0)
                                list:ItemSet (2, format ("|cff%2x0000--- " ..L["Click ? to complete"] .." ---", self.FlashColor * 200 + 55))
                            end
                            if qi > 0 or cur.Party then
                                local desc, done
                                local zone, loc
                                local lnOffset = -1
                                for ln = 1, 31 do
                                    local obj = quest and quest["Objectives"]
                                    if obj then
                                        obj = quest and quest["Objectives"][ln]
                                    end
                                    if not obj and ln > lbNum then
                                        break
                                    end
                                    zone = nil
                                    done = isComplete
                                    if obj then
                                        desc, zone = Nx.Quest:UnpackObjectiveNew (obj[1])
                                    end
                                    if ln <= lbNum then
                                        local cachedText, _, cachedDone =
                                            Quest:GetCatalogDisplayObjective(catalogRecord, ln)
                                        desc = cachedText or cur[ln]
                                        if cachedText then
                                            done = cachedDone
                                        else
                                            done = cur[ln + 300]
                                        end
                                    end
                                    -- Skip rows where the only desc we have
                                    -- is the "nil" placeholder (POI desc not
                                    -- filled in our DB) AND Blizzard's API
                                    -- didn't supply objective text either —
                                    -- otherwise the watch list would render
                                    -- a literal "nil" line.
                                    local skipRow = (not desc) or desc == ""
                                                    or desc == "nil"
                                                    or desc == "?"
                                    if not skipRow and not (hideDoneObj and done) then
                                        if showPerColor then
                                            if done then
                                                color = Quest.PerColors[9]
                                            else
                                                local s1, _, i, total = strfind (desc, "(%d+)/(%d+)")
                                                if s1 then
--                                                    Nx.prt ("%s %s", i, total)
                                                    i = floor (tonumber (i) / tonumber (total) * 8.99) + 1
                                                else
                                                    i = 1
                                                end
                                                color = Quest.PerColors[i]
                                            end
                                        else
                                            color = done and oCompColor or oIncompColor
                                        end
                                        if Nx.qdb.profile.QuestWatch.OCntFirst then
                                            local s1, s2 = strmatch (desc, "(.+): (.+)")
                                            if s2 then
                                                desc = format ("%s: %s", s2, s1)
                                            end
                                        end
                                        desc = FormatWatchObjectiveText(desc)
                                        local str = color .. (desc or "?")    --V4
                                        if not done then
                                            local d = cur["OD"..ln]
                                            if d and d < .5 then            -- Not in yards
                                                str = "*" .. str
                                            end
                                        end
                                        list:ItemAdd (qId * 0x10000 + ln * 0x100 + qi)
                                        list:ItemSetOffset (16, lnOffset)
                                        local butType = "QuestWatchErr"
                                        -- Zone 0 is the "no coords" sentinel
                                        -- (Tooltips.lua), so such a row keeps
                                        -- the error style instead of looking
                                        -- clickable and then failing.
                                        if zone and zone ~= 0 then
                                            if zone then
                                                butType = "QuestWatch"
                                                if Quest:IsTargeted (qId, ln) then
                                                    butType = "QuestWatchTarget"
                                                end
                                            end
                                        end
    --                                    Nx.prt ("watch %s %s %s", qId, zone or "nil", butType or "nil")
                                        if not done and butType then
                                            if bit_band (trackMode, bit_lshift (1, ln)) > 0 then
                                                list:ItemSetButton (butType, true)
                                            else
                                                list:ItemSetButton (butType, nil)
                                            end
                                        elseif done then
                                            list:ItemSetButton ("QuestWatchObjDone", false)
                                        end
                                        if fixedSize then
                                            local maxVisible = Nx.qdb.profile.QuestWatch.OMaxLen + 10
                                            local line, rest = SplitWatchMarkupLine(str, maxVisible)
                                            while rest and rest ~= "" do
                                                list:ItemSet (2, line)
                                                str = color .. rest
                                                list:ItemAdd (qId * 0x10000 + ln * 0x100 + qi)
                                                list:ItemSetOffset (16, lnOffset)
                                                line, rest = SplitWatchMarkupLine(str, maxVisible)
                                            end
                                            str = line or str
                                        end
                                        list:ItemSet (2, str)
                                        lnOffset = lnOffset - 1
                                    end
                                end
                            end
                            if fixedSize and watchNum >= qopts.NXWVisMax then
                                if self.Modern then
                                    local remaining = #watched - watchNum
                                    if remaining > 0 then
                                        list:ItemAdd (0)
                                        list:ItemSetOffset (16, 0)
                                        list:ItemSet (2, "|cff9d9d9d" .. format (L["+%d more"], remaining))
                                    end
                                else
                                    list:ItemAdd (0)
                                    list:ItemSet (2, " ...")
                                end
                                break
                            end
                            watchNum = watchNum + 1
                        end
                    end
                end
            end
            end
        end
    end
    if not fixedSize then
        list:FullUpdate()
    else
        if clearlist then
            list:Update()
        end
    end

    -- Grow upwards

    if self.Win:IsSizeMin() then
        self.FirstUpdate = true
        if self.Modern then
            self:UpdateModernTitle()
        else
            self.Win:SetTitle ("")
        end

    else

        local w, h = list:GetSize()

        if Nx.qdb.profile.QuestWatch.GrowUp and not self.FirstUpdate then

            h = h - oldh
--            Nx.prt ("h dif %s", h)
            self.Win:OffsetPos (0, h)
        end

        if w < 127 and not self.Modern then
            self.Win:SetTitle ("")
        else
            -- The shared compatibility layer preserves the native two-value
            -- shape: shown entries first, accepted quests second.
            local i = 0
            if QuestAPI then
                local _, numQuests = QuestAPI:GetNumEntries()
                i = numQuests or 0
            end
            -- Show the player-facing accepted-quest cap, not Retail's larger
            -- internal quest-log capacity. Fall back to MAX_QUESTS/25 where
            -- the API is missing on older clients.
            local maxQ = (C_QuestLog and C_QuestLog.GetMaxNumQuestsCanAccept and C_QuestLog.GetMaxNumQuestsCanAccept()) or MAX_QUESTS or 25
            if self.Modern then
                self:UpdateModernTitle (i, maxQ)
            else
                self.Win:SetTitle (format ("          |cff40af40%d/%d", i, maxQ))
            end
        end

        self.FirstUpdate = nil
    end

    return watched
end

-------------------------------------------------------------------------------

function Nx.Quest.Watch:ShowUpdate()
    local wasHid = self.Win.RaidHid
    self.Win.RaidHid = nil
    if Nx.qdb.profile.QuestWatch.HideRaid then
        if IsInRaid() then
            self.Win.Frm:Hide()
            self.Win.RaidHid = true
        else
            self.Win.Frm:Show()
        end
    elseif wasHid then
        self.Win.Frm:Show()
    end
end

-------------------------------------------------------------------------------
-- Called by Window update
-- Self = win
-------------------------------------------------------------------------------

function Nx.Quest.Watch:WinUpdateFade (fade, force)

    if Nx.qdb.profile.QuestWatch.FadeAll or force then

        self.Win:SetTitleColors (1, 1, 1, fade)
        self.List.Frm:SetAlpha (fade)

        self.ButMenu.Frm:SetAlpha (fade)
        self.ButPri.Frm:SetAlpha (fade)
        self.ButShowOnMap.Frm:SetAlpha (fade)
        self.ButATarget.Frm:SetAlpha (fade)
        if self.Modern then
            self.ButQGivers.Frm:SetAlpha (fade)
            self.ButShowParty.Frm:SetAlpha (fade)
            self.CountFStr:SetAlpha (fade)
            self.HdrLine1:SetAlpha (fade)
            self.HdrLine2:SetAlpha (fade)
            if self.Win.ButMiner then
                self.Win.ButMiner.Frm:SetAlpha (fade)
            end
        end
    end
end

-------------------------------------------------------------------------------
-- On list control updates
-------------------------------------------------------------------------------

function Nx.Quest.Watch:OpenQuestContextMenu (data)
    if not data or not self.WatchMenu or not self.WatchMenu.Open then
        return false
    end

    local qId = GetPackedQuestID (data)
    if not qId or qId <= 0 then
        return false
    end

    self.MenuItemData = data
    self.MenuQIndex = bit_band (data, 0xff)
    self.MenuQId = qId
    self.WatchMenu:Open()
    return true
end

function Nx.Quest.Watch:OnListEvent (eventName, val1, val2, click, but)

--    Nx.prt ("QuestListUpdate "..eventName)

    if eventName == "menu" then
        self:OpenQuestContextMenu (self.List:ItemGetData (val1))
        return
    end

    if eventName == "button" then

        local Quest = Nx.Quest
        -- val1 = id
        -- val2 = pressed

        local data = self.List:ItemGetData (val1)
        if data then
            local qIndex = bit_band (data, 0xff)
            local qId = GetPackedQuestID(data)
            local typ = but:GetType()
            if typ.Inert then
                return
            end
            if (typ.CustomTip or typ.EmissaryTip) and click ~= "RightButton" then
                local func = self.List:ItemGetFunc(data)
                func(data)
                return
            end
            if click == "LeftButton" then

                -- Drive Blizzard super-track for any left-click on a
                -- quest row button (title OR objective row). Carbonite's
                -- cur.QId can drift away from Blizzard's actual questID
                -- (saved-vars from a previous session, etc.) so look up
                -- the *live* questID via the quest log index before
                -- calling Blizzard's API — passing a stale ID means the
                -- call is silently dropped and the arrow doesn't move.
                -- Also clear any user-waypoint / map-pin super-track
                -- since those out-prioritize quest super-track.
                --
                -- Skip when the button's `AutoComplete` flag is set
                -- (the "?" QuestWatchAC button): that button has its
                -- own action (ShowQuestComplete) handled further down,
                -- and super-tracking on its click swallows the input
                -- into the waypoint-arrow toggle instead of completing
                -- the quest.
                local _wasToggledOff = false
                if qId and qId > 0 and not typ.WatchError and not typ.AutoComplete
                   and C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
                    local liveQID = qId
                    liveQID = Nx.Quest:ResolveLiveQuestId (liveQID, qIndex) or liveQID
                    if liveQID == qId
                       and C_QuestLog and C_QuestLog.IsOnQuest
                       and not C_QuestLog.IsOnQuest(liveQID)
                       and QuestAPI and qIndex and qIndex > 0 then
                        local resolvedID = QuestAPI:GetQuestIDForLogIndex(qIndex)
                        if resolvedID and resolvedID > 0 then
                            liveQID = resolvedID
                        end
                    end

                    Quest:PatchQuestFromBlizzard(liveQID)

                    -- Combat-defer the secure trio: the tainted
                    -- SUPER_TRACKING_CHANGED chain trips the protected
                    -- SetPassThroughButtons in combat. Out of combat the
                    -- closure runs synchronously, preserving the
                    -- toggle-off detection just below.
                    Nx.SuperTrackSafe(function()
                        Nx.SetSuperTrackedUserWaypointSafe(false)
                        Nx.ClearNonQuestSuperTrackSafe()
                        -- Will trigger our SetSuperTrackedQuestID hook. If that
                        -- hook toggles off (clicking the active quest again), it
                        -- clears ActiveQID + the goto arrow + the blob. We have
                        -- to remember the toggle happened so the rest of this
                        -- handler doesn't immediately re-add tracking via
                        -- Watch:Set (which would put the arrow right back).
                        Nx.SetSuperTrackedQuestIDSafe(liveQID)
                    end)
                    if Quest._stLockoutUntil and GetTime
                       and GetTime() < Quest._stLockoutUntil then
                        _wasToggledOff = true
                    end
                end

                if typ.WatchError then
                    -- WatchError means we couldn't resolve a zone for this
                    -- objective. Try one more synthesis from Blizzard; if
                    -- it patches we re-render and skip the message. If
                    -- the live API isn't available on this flavor (Era /
                    -- TBC) we show the legacy "not in database" toast.
                    if Quest:PatchQuestFromBlizzard(qId) then
                        self:Update()
                    elseif not (C_QuestLog and C_QuestLog.GetQuestObjectives) then
                        Quest:MsgNotInDB ("O")
                    end
                elseif _wasToggledOff then
                    -- The SetSuperTrackedQuestID hook just toggled off this
                    -- quest in response to the click. Don't run the rest of
                    -- the handler — Watch:Set / SetActiveCarboniteQuest
                    -- below would immediately re-add the tracking + goto
                    -- arrow that we just cleared.
                    self:Update()
                else

                    if IsAltKeyDown() then
                        Quest.List:SendQuestInfo (qIndex)

                    else

                        if typ.WatchTip then
                            -- Title-row click. Super-track is driven by
                            -- the top-of-handler block above (with the
                            -- live questID); on Classic without
                            -- C_SuperTrack we drive the active quest via
                            -- Carbonite's own state instead.
                            if not (C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID) then
                                Quest:SetActiveCarboniteQuest(qId, qIndex)
                            else
                                self:Update()
                            end
--[[
                            local i, cur = Quest:FindCur (qId, qIndex)
                            if i then

                                for n = cur.LBCnt, 1, -1 do

                                    data = bit_band (data, 0xffff00ff) + n * 0x100

--                                    Nx.prtVar ("", data)
                                    self:Set (data, val2, not IsShiftKeyDown())
                                end
                            end
--]]
                        else

                            -- Shortcut for the "?" autocomplete button: the
                            -- button type itself is the contract. The render
                            -- pass only stamps QuestWatchAC (with its
                            -- AutoComplete = true marker) when the quest is
                            -- both complete and auto-completable, so trust
                            -- that signal directly instead of re-checking
                            -- cur.CompleteMerge / cur.IsAutoComplete here
                            -- (both of which can be stale or nil-ed out by
                            -- a RecordQuestsLog pass between render and click).
                            if typ.AutoComplete then
                                -- API signature differs between Classic and Retail:
                                --   Classic (MoP / Wrath / etc.): ShowQuestComplete(questLogIndex)
                                --   Retail (11.x):                ShowQuestComplete(questID)
                                -- Carbonite has historically passed the log index
                                -- everywhere, which silently no-ops on retail.
                                --
                                -- Defer the call to next tick via C_Timer.After.
                                -- Calling ShowQuestComplete from this click
                                -- handler runs in a Carbonite-tainted stack;
                                -- the popup processing chain that follows
                                -- (AutoQuestPopupTracker + map data refresh)
                                -- inherits our taint and the popup silently
                                -- no-ops — auto-turnin via RecordQuestsLog
                                -- works because that path fires from a clean
                                -- event-handler context.
                                if ShowQuestComplete then
                                    -- Resolve the LIVE questID via the log
                                    -- index. cur.QId is matched out of
                                    -- Carbonite's bundled DB by title and
                                    -- can pin to a legacy/story ID that no
                                    -- longer matches the player's actual
                                    -- live questID (the debug example was
                                    -- qId=28827 "The Eye of the Storm" /
                                    -- cata "In die Tiefe" — IsOnQuest=false
                                    -- and AddAutoQuestPopUp -> false because
                                    -- 28827 isn't anywhere in the live log).
                                    -- C_QuestLog.GetQuestIDForLogIndex on the
                                    -- log index Carbonite has stored as cur.QI
                                    -- gives Blizzard's real questID; that's
                                    -- what ShowQuestComplete /
                                    -- AddAutoQuestPopUp expect.
                                    local _liveID = qId
                                    _liveID = Nx.Quest:ResolveLiveQuestId (qId, qIndex) or qId
                                    local _qIndex = qIndex
                                    if Nx.isRetail then
                                        C_Timer.After(0, function()
                                            -- Force the quest into Blizzard's
                                            -- AutoQuestPopUp queue first. The
                                            -- queue is populated on the
                                            -- QUEST_AUTOCOMPLETE event (rising
                                            -- edge of completion) and emptied
                                            -- when the popup is dismissed or
                                            -- the user finishes via a NPC, so
                                            -- a "?" click after that point
                                            -- hits ShowQuestComplete with an
                                            -- empty queue and the call
                                            -- silently no-ops. Re-queueing
                                            -- replicates what the QUEST_-
                                            -- AUTOCOMPLETE handler does in
                                            -- blizzard_questobjectivetracker.
                                            if AddAutoQuestPopUp then
                                                AddAutoQuestPopUp(_liveID, "COMPLETE")
                                            end
                                            ShowQuestComplete(_liveID)
                                        end)
                                    else
                                        local qi = QuestAPI and QuestAPI:GetLogIndexForQuestID(_liveID) or _qIndex
                                        if qi and qi > 0 then
                                            C_Timer.After(0, function()
                                                ShowQuestComplete(qi)
                                            end)
                                        end
                                    end
                                end
                                return
                            end

                            local i, cur = Quest:FindCur (qId, qIndex)
                            local isComplete = cur and cur.CompleteMerge
                            local isAC = cur and cur.IsAutoComplete
                            -- Both flags can be stale between render and click:
                            --   * IsAutoComplete is nil-ed out if RecordQuestsLog
                            --     ran in the gap.
                            --   * CompleteMerge can lag the server when the
                            --     player just turned the last objective and the
                            --     QuestLog hasn't redrawn yet.
                            -- Fall back to live C_QuestLog state for both so the
                            -- "?" autocomplete button always autocompletes when
                            -- the API agrees, instead of toggling tracking
                            -- (user-reported bug: ? click switches tracking).
                            if cur and C_QuestLog then
                                local apiComplete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(qId)
                                local logIdx = QuestAPI and QuestAPI:GetLogIndexForQuestID(qId) or 0
                                local apiAC = logIdx > 0 and QuestAPI
                                    and QuestAPI:IsAutoCompleteForLogIndex(logIdx)
                                if apiComplete then isComplete = true end
                                if apiAC       then isAC       = true end
                            end
                            if isComplete and isAC then
                                -- Use fresh log index in case quest log was reshuffled
                                local qi = QuestAPI and QuestAPI:GetLogIndexForQuestID(qId) or 0
                                ShowQuestComplete (qi > 0 and qi or qIndex)

                            else
                                self:Set (data, val2, not IsShiftKeyDown())

                            end

                        end
                    end
                end

            elseif click == "RightButton" then

                if IsAltKeyDown() then
                    Quest.IgnoreAlt = true
                    Nx.Quest:ToggleQuestWindow()
                    Quest.IgnoreAlt = nil
                    Quest.List.Bar:Select (1)
                    Quest.List:Select (qId, qIndex)

                elseif IsShiftKeyDown() then

                    Quest:LinkChat (qId)

                else
                    self:OpenQuestContextMenu (data)
                end
            end
        end
    end
end

-------------------------------------------------------------------------------
--
-------------------------------------------------------------------------------

function Nx.Quest.Watch:Set (data, on, track)

    local Quest = Nx.Quest

    local qIndex = bit_band (data, 0xff)
    local qId = GetPackedQuestID(data)

    if qId > 0 then

        local i, cur = Quest:FindCur (qId, qIndex)

        -- Synthesize quest data from Blizzard's API before giving up.
        -- RecordQuestsLog already runs the patcher, but the player can
        -- race it (click watch the same frame the quest accepted).
        -- PatchQuestFromBlizzard self-checks for API availability.
        if not (cur and cur.Q) then
            Quest:PatchQuestFromBlizzard(qId)
            i, cur = Quest:FindCur (qId, qIndex)
        end

        if not (cur and cur.Q) then
            if not (C_QuestLog and C_QuestLog.GetQuestObjectives) then
                Quest:MsgNotInDB()
            end
            return
        end

--        Nx.prt ("Q Set %s %s", i, cur and cur.Name or "nil")

        local q = cur.Q
        if not q["Start"] and not q["End"] then
            -- One more shot at a live patch; End coords often come in
            -- on a later QUEST_POI_UPDATE.
            Quest:PatchQuestFromBlizzard(qId)
            q = cur.Q
        end
        -- Some quests (e.g. MoP 32505) only ship Objectives data, no
        -- Start/End. The legacy check bailed on those, so clicking a
        -- specific objective row silently no-op'd. Accept the click
        -- as long as either Start/End OR any Objectives entry is
        -- present — TrackOnMap dispatches on qObj and only needs
        -- Start/End for the title-row (qObj == 0) path.
        if not q["Start"] and not q["End"]
           and not (q["Objectives"] and next(q["Objectives"])) then
            if not (C_QuestLog and C_QuestLog.GetQuestObjectives) then
                Quest:MsgNotInDB()
            end
            return
        end

        self:ClearAutoTarget (true)

        -- 0 is quest name line
        local qObj = bit_band (bit_rshift (data, 8), 0xff)

        local tbits = Quest.Tracking[qId] or 0

        if track then

            Quest.Tracking = {}    -- Kill all
            tbits = 0

            if not Quest:IsTargeted (qId, qObj) then
                on = true    -- Force on if on but not tracked
            end
        end

        if IsControlKeyDown() then
            on = false        -- Force off
        end

        if qObj == 0 then

            if on == false then
                Quest.Tracking[qId] = nil
            else
                Quest.Tracking[qId] = cur.TrackMask        -- Track all
            end
        else

            if on == false then
                Quest.Tracking[qId] = bit_band (tbits, bit.bnot (bit_lshift (1, qObj)))
            else
                Quest.Tracking[qId] = bit.bor (tbits, bit_lshift (1, qObj))
            end
        end

        if track then
            self:ClearCompleted (qId)
        end

        if qObj > 0 and Quest.Tracking[qId] and Quest.Tracking[qId] ~= 0 then
            local liveQId = qId
            liveQId = Nx.Quest:ResolveLiveQuestId (qId, qIndex) or qId
            Quest.UserObjPick = {
                qId     = qId,
                liveQId = liveQId,
                qObj    = qObj,
                mask    = Quest.Tracking[qId],
                t       = GetTime and GetTime() or 0,
            }
        else
            Quest.UserObjPick = nil
        end

        Quest:TrackOnMap (qId, qObj, qIndex > 0, track)

        self:Update()
        Quest.List:Update()

    else
        if not (C_QuestLog and C_QuestLog.GetQuestObjectives) then
            Quest:MsgNotInDB()
        end
    end

end

-------------------------------------------------------------------------------
-- Add quest to watch
-- (CurQ number)
-------------------------------------------------------------------------------

function Nx.Quest.Watch:Add (curi,addnew)

    local Quest = Nx.Quest
    local cur = Quest.CurQ[curi]
    if not cur then
        return
    end

    local qId = cur.QId > 0 and cur.QId or cur.Title

    local qStatus = Nx.Quest:GetQuest (qId)
    if qStatus ~= "W" then
        Nx.Quest:SetQuest (qId, "W")
        Quest:PartyStartSend()
    end

    if type (qId) == "number" and qId > 0 then
        self:SyncBlizzardWatch (qId, cur.QI, true)
    end
end

-- Objective progress may auto-watch an unwatched quest when AddChanged is
-- enabled. A lowercase "c" records an explicit user unwatch and must win over
-- that automation until the user deliberately watches the quest again.
function Nx.Quest.Watch:AddFromObjectiveChange (curi)
    local Quest = Nx.Quest
    local cur = Quest.CurQ and Quest.CurQ[curi]
    if not cur then
        return false
    end

    local qId = cur.QId > 0 and cur.QId or cur.Title
    if Quest:GetQuest (qId) == "c" then
        self.ForceListRefresh = true
        return false
    end

    self:Add (curi)
    return true
end

-------------------------------------------------------------------------------
-- Clear completed quests
-------------------------------------------------------------------------------

function Nx.Quest.Watch:ClearCompleted (qIdMatch)

    local Quest = Nx.Quest

    self:Update()    -- Get list in sync with quests if added or removed

    local list = self.List

    for ln = 1, list:ItemGetNum() do

        local i = list:ItemGetData (ln)
        if i then

            local qIndex = bit_band (i, 0xff)
            local qId = GetPackedQuestID(i)

            if qId > 0 and (not qIdMatch or qIdMatch == qId) then

                local _, cur = Quest:FindCur (qId)
                if cur then

                    local qComplete = cur.CompleteMerge    -- Remember for objectives
                    local qObj = bit_band (bit_rshift (i, 8), 0xff)

--                    Nx.prt ("Data #%d Id %d Obj %d C=%s", qIndex, qId, qObj, tostring (cur.CompleteMerge))

                    local tbits = Quest.Tracking[qId] or 0

                    if tbits > 0 then
                        local objmask = bit_lshift (1, qObj)

                        if qObj == 0 then
                            if qComplete then

                                local qStatus, qTime = Nx.Quest:GetQuest (qId)

                                if qStatus ~= "C" then
--                                    Nx.prt ("track on")
                                    -- Turn on

                                    if Nx.Quest:IsTargeted (qId) then
                                        Quest.Tracking[qId] = bit.bor (tbits, objmask)
                                        Quest:TrackOnMap (qId, 0, qIndex > 0, true)
                                    end
                                end
                            end

                        else
                            local desc
                            local done = qComplete
                            local num = cur.LBCnt

                            if qObj <= num then
                                desc = cur[qObj]
                                done = cur[qObj + 300]
                            end

                            if done then

                                local on = bit_band (tbits, objmask)

                                if on > 0 then
                                    -- Turn off
                                    Quest.Tracking[qId] = bit_band (tbits, bit.bnot (objmask))
                                    Quest:TrackOnMap (qId, qObj, qIndex > 0)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

-------------------------------------------------------------------------------
-------------------------------------------------------------------------------

function Nx.Quest:CreateGiverIconMenu (mainMenu, frm)
    local completedMenu = Nx.Menu:Create (frm)
    self.GiverIconMenuCompleted = completedMenu
    self.GiverIconMenuICompleted = mainMenu:AddSubMenu (completedMenu, L["Quest Completion..."])

    self.GiverIconMenuICompletedT = {}

    for n = 1, 29 do

        local function func (self, item)

            local s = item:GetChecked() and "C" or "c"
            Nx.Quest:SetQuest (item.UData, s, time())

            if item:GetChecked() then
                self:CalcPreviousDone (item.UData)
            end

            self:UpdateGiverIconMenu()
            self.GiverIconMenuCompleted:Update()

            local map = Nx.Map:GetMap (1)
            map.Guide:UpdateMapIcons()
        end

        self.GiverIconMenuICompletedT[n] = completedMenu:AddItem (0, "?", func, self)
        self.GiverIconMenuICompletedT[n]:SetChecked()
    end

    --

    local infoMenu = Nx.Menu:Create (frm)
    self.GiverIconMenuInfo = infoMenu
    self.GiverIconMenuIInfo = mainMenu:AddSubMenu (infoMenu, L["Quest Info (shift click - goto)..."])

    self.GiverIconMenuIInfoT = {}

    for n = 1, 29 do

        local function func (self, item)
--            Nx.prt ("%s", item.Text)

            if not IsShiftKeyDown() then
                local link = self:CreateLink (item.UData, -1, "x")
                SetItemRef (link)
            else

                self:Goto (item.UData)
            end
        end

        self.GiverIconMenuIInfoT[n] = infoMenu:AddItem (0, "?", func, self)
    end
end

function Nx.Quest:OpenGiverIconMenu (icon, typ)
    self.GiverIconMenuICompleted:Show (false)
    self.GiverIconMenuIInfo:Show (false)

    if typ ~= 3000 then
        return
    end

    self.GiverIconMenuCompleted:Show (false)
    self.GiverIconMenuInfo:Show (false)

    if icon.UDataQuestGiverD then
        self.GiverIconMenuICompleted:Show()
        self.GiverIconMenuIInfo:Show()

        self.GiverIconMenuCompletedD = icon.UDataQuestGiverD

        self:UpdateGiverIconMenu()
    end
end

function Nx.Quest:UpdateGiverIconMenu()

    local qdata = self.GiverIconMenuCompletedD

    local qIds = self.QIds
    local curI = 1

    for n = 1, #qdata, 4 do
        local qId = tonumber (strsub (qdata, n, n + 3), 16)

        local quest = Nx.Quests[qId]
        local qname, _, lvl, minlvl = self:Unpack (quest["Quest"])

        local col = ""

        local status, qTime = Nx.Quest:GetQuest (qId)
        if status == "C" then
            col = "|cff808080"
        else
            if qIds[qId] then
                col = "|cffa0f0a0"
            end
        end

        local s = format ("%s%d %s", col, lvl, qname)

--        Nx.prt ("Menu %s", s)

        local menuI = self.GiverIconMenuICompletedT[curI]
        if not menuI then
            break
        end

        menuI:Show()
        menuI:SetText (s)
        menuI.UData = qId
        menuI:SetChecked (status == "C")

        local menuI = self.GiverIconMenuIInfoT[curI]

        menuI:Show()
        menuI:SetText (s)
        menuI.UData = qId

        curI = curI + 1
    end
end

-------------------------------------------------------------------------------
-- /cb qwtest [icons|state]
--   icons : report the Blizzard atlases the modern look needs and draw a
--           sample frame with every new title-row icon type
--   state : dump why each quest is or is not in the watch list
-------------------------------------------------------------------------------

do
    local Carbonite = _G.Carbonite
    if Carbonite and Carbonite.Core and Carbonite.Core.EventBus then
        Carbonite.Core.EventBus:Subscribe("CARBONITE_ENABLE", function()
            if not Carbonite.Core.SlashCommands then return end

            local function prt (fmt, ...)
                DEFAULT_CHAT_FRAME:AddMessage ("|cff40c0ff[qwtest]|r " .. format (fmt, ...))
            end

            local function ShowIconTest()
                local Watch = Nx.Quest.Watch
                Watch.ModernOK = nil
                prt ("atlas API: %s", (C_Texture and C_Texture.GetAtlasInfo) and "yes" or "NO")
                for _, atlas in ipairs (MODERN_ATLASES) do
                    local okCall, info = pcall (C_Texture and C_Texture.GetAtlasInfo or function() end, atlas)
                    prt ("  %s = %s", atlas, (okCall and info) and format ("%dx%d", info.width or 0, info.height or 0) or "|cffff4040missing|r")
                end
                prt ("modern look available: %s (option %s, window %s)",
                    tostring (Watch:ModernAvailable()),
                    tostring (Nx.qdb.profile.QuestWatch.ModernLook),
                    tostring (Watch.Modern))

                local f = Watch.TestFrm
                if not f then
                    f = CreateFrame ("Frame", "NxQuestWatchIconTest", UIParent, "BackdropTemplate")
                    Watch.TestFrm = f
                    f:SetSize (260, 190)
                    f:SetPoint ("CENTER", 0, 120)
                    f:SetBackdrop ({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = true,
                        tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
                    f:SetBackdropColor (0, 0, 0, .85)
                    f:EnableMouse (true)
                    f:SetMovable (true)
                    f:RegisterForDrag ("LeftButton")
                    f:SetScript ("OnDragStart", f.StartMoving)
                    f:SetScript ("OnDragStop", f.StopMovingOrSizing)
                    f:SetFrameStrata ("DIALOG")

                    local title = f:CreateFontString (nil, "OVERLAY", "GameFontNormal")
                    title:SetPoint ("TOPLEFT", 10, -8)
                    title:SetText ("|cffffd100" .. L["Quest Watch"] .. "|r  icon test (/cb qwtest icons to close)")
                    MakeHeaderLine (f, 8, -24)

                    local rows = {
                        { "QuestWatchDone", false, "complete, untracked" },
                        { "QuestWatchDone", true, "complete, tracked" },
                        { "QuestWatchDoneTarget", false, "complete, super-tracked" },
                        { "QuestWatchDoneAC", false, "complete, auto-complete" },
                        { "QuestWatchDoneErr", false, "complete, no turn-in coords" },
                        { "QuestWatchProgTip", false, "in progress" },
                        { "QuestWatchProgTipTarget", false, "in progress, super-tracked" },
                        { "QuestWatchProgTog", true, "no objectives, tracked" },
                        { "QuestWatchProgErr", false, "in progress, no data" },
                        { "QuestWatchMinBlizz", false, "minimize" },
                        { "QuestWatchMinBlizz", true, "restore" },
                    }
                    for i, row in ipairs (rows) do
                        local y = -30 - (i - 1) * 14
                        local but = Nx.Button:Create (f, row[1], nil, nil, 12, y, "TOPLEFT", 15, 15, function() end, Watch)
                        but:SetPressed (row[2])
                        local fs = f:CreateFontString (nil, "OVERLAY", "GameFontHighlightSmall")
                        fs:SetPoint ("TOPLEFT", 34, y - 1)
                        fs:SetText (row[3])
                    end
                    f:Show()
                    return
                end
                f:SetShown (not f:IsShown())
            end

            local function ShowStateDump()
                local Quest = Nx.Quest
                local Watch = Quest.Watch
                local qopts = Quest:GetQuestOpts()
                local rawHideDist = qopts["NXWHideDist"]
                local hideDist = (rawHideDist >= 19900 and 99999 or rawHideDist) / 4.575
                prt ("Sync=%s HideUnfinished=%s HideGroup=%s HideNotInZone=%s HideDist=%s VisMax=%s Fixed=%s",
                    tostring (Nx.qdb.profile.QuestWatch.Sync), tostring (qopts.NXWHideUnfinished),
                    tostring (qopts.NXWHideGroup), tostring (qopts.NXWHideNotInZone),
                    tostring (rawHideDist), tostring (qopts.NXWVisMax),
                    tostring (Nx.qdb.profile.QuestWatch.FixedSize))
                prt ("AddQuestWatch global=%s C_QuestLog.AddQuestWatch=%s GetQuestWatchType=%s isRetail=%s isCamelot=%s",
                    tostring (AddQuestWatch ~= nil),
                    tostring (C_QuestLog and C_QuestLog.AddQuestWatch ~= nil),
                    tostring (C_QuestLog and C_QuestLog.GetQuestWatchType ~= nil),
                    tostring (Nx.isRetail), tostring (Nx.isCamelot))
                local win, list = Watch.Win, Watch.List
                if win and list then
                    local f, lf = win.Frm, list.Frm
                    prt ("win mode=%s size=%.0fx%.0f shown=%s alpha=%.2f titleH=%s topH=%s modern=%s minW=%s updates=%s",
                        tostring (win:GetLayoutMode()), f:GetWidth(), f:GetHeight(), tostring (f:IsShown()),
                        f:GetAlpha(), tostring (win.TitleH), tostring (win.TopH), tostring (Watch.Modern),
                        tostring (Watch.ModernMinW), tostring (Watch.UpdateListCount))
                    prt ("list size=%.0fx%.0f shown=%s visible=%s alpha=%.2f num=%s vis=%s top=%s strs=%s showAll=%s lineH=%s minW=%s",
                        lf:GetWidth(), lf:GetHeight(), tostring (lf:IsShown()), tostring (lf:IsVisible()),
                        lf:GetAlpha(), tostring (list.Num), tostring (list.Vis), tostring (list.Top),
                        tostring (#list.Strs), tostring (list.ShowAll), tostring (list:GetLineH()), tostring (list.MinW))
                    local l, t = lf:GetLeft(), lf:GetTop()
                    local wl, wt = f:GetLeft(), f:GetTop()
                    prt ("list offset in win: x=%s y=%s", tostring (l and wl and floor (l - wl)), tostring (t and wt and floor (wt - t)))
                    local col = list.Columns[2]
                    for i = 1, 3 do
                        local fs = list.Strs[list.Vis + i]
                        prt ("row %d data=%s str=%s shown=%s", i, tostring (col and col.Data and col.Data[i]),
                            fs and tostring (fs:GetText()) or "-", fs and tostring (fs:IsShown()) or "-")
                    end
                end
                local curq = Quest.CurQ
                if not curq then
                    prt ("no CurQ")
                    return
                end
                for n, cur in ipairs (curq) do
                    local qId = cur.QId
                    local id = qId > 0 and qId or cur.Title
                    local status = Quest:GetQuest (id)
                    local bliz
                    if C_QuestLog and C_QuestLog.GetQuestWatchType then
                        bliz = C_QuestLog.GetQuestWatchType (qId)
                    elseif IsQuestWatched and cur.QI and cur.QI > 0 then
                        bliz = IsQuestWatched (cur.QI)
                    end
                    local pass = status == "W"
                        and (cur.Distance < hideDist or cur.Distance > 999999)
                        and (not qopts.NXWHideUnfinished or cur.CompleteMerge)
                        and (not qopts.NXWHideGroup or cur.PartySize < 5)
                        and (not qopts.NXWHideNotInZone or cur.InZone)
                    prt ("%s#%d qid=%s qi=%s st=%s bliz=%s dist=%.0f zone=%s mirrored=%s %s",
                        pass and "|cff40ff40" or "|cffb0b0b0", n, tostring (qId), tostring (cur.QI),
                        tostring (status), tostring (bliz), cur.Distance or -1,
                        tostring (cur.InZone), tostring (Watch.BlizzMirrored and Watch.BlizzMirrored[qId]),
                        cur.Title or "?")
                end
            end

            Carbonite.Core.SlashCommands:Register("qwtest", function(rest)
                local cmd = tostring(rest or ""):lower():match("^%s*(%S*)")
                if cmd == "state" then
                    ShowStateDump()
                else
                    ShowIconTest()
                end
            end, "quest watch look test: /cb qwtest [icons|state]")
        end)
    end
end
