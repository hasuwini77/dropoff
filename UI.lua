local _, ns = ...
local L = ns.L

-- The turn-in window: a short list, nearest first. Showing it starts the
-- guidance, hiding it stops it. It has two sizes: the whole list, or only
-- the next hand-in and what to do now. The guidance runs the same in both.
local UI = {}
ns.UI = UI

local WIDTH, PAD = 330, 12
local ROW_HEIGHT, HEADER_HEIGHT, NOTE_HEIGHT = 36, 20, 16
local INNER = WIDTH - 2 * PAD            -- usable width inside the padding
local MAP_BUTTON, MAP_GAP = 20, 6        -- "show on the map" button at the right of a row
local RIGHT_INSET = MAP_BUTTON + MAP_GAP
-- Row text: minus icon, gap, the right column and the map button.
local TEXT_WIDTH = INNER - 28 - 8 - 62 - RIGHT_INSET
local ICON_QUEST = "Interface\\Icons\\INV_Misc_Note_01"
local ICON_UNKNOWN = "Interface\\Icons\\INV_Misc_QuestionMark"
local ICON_MAP = "Interface\\Icons\\INV_Misc_Map_01"

-- How many rows a section keeps once the player folds it with "Show less".
local LIMIT = { ready = 8, progress = 4, orphans = 4, kept = 4 }
-- A section folds only when that hides at least this many rows: a line
-- saying "+2 more" would save one line of room.
local FOLD_MIN = 3

local GOLD = { 1, 0.82, 0 }
local WHITE = { 1, 1, 1 }
local GREY = { 0.6, 0.6, 0.6 }
local GREEN = { 0.35, 0.9, 0.45 }
local SOFT = { 0.82, 0.82, 0.82 }
local DISABLED = { 0.5, 0.5, 0.5 }
local WARN = { 1, 0.55, 0.2 }
local MAX_STEPS = 8                      -- route steps listed under the current quest
local TOP_FULL, TOP_COMPACT = 36, 20     -- from the title down to the first line
local SHRINK = "Interface\\Buttons\\UI-MinusButton-"    -- the size button: minus shrinks,
local EXPAND = "Interface\\Buttons\\UI-PlusButton-"     -- plus brings the list back
local SIZE_BUTTON = 22
-- A long list stops above the chat box (or the screen edge) and scrolls.
local CHAT_GAP, SCREEN_GAP, MIN_CAP = 28, 8, 160
local WHEEL_STEP = 2                     -- lines per wheel tick
local BAR_WIDTH, BAR_INSET, MIN_THUMB = 3, 5, 14   -- the scroll bar along the right edge
-- The thumb stays faint and neutral at rest, and turns gold for a moment
-- while the wheel turns.
local THUMB_IDLE = { 1, 1, 1, 0.18 }
local THUMB_LIT = { 1, 0.82, 0, 0.75 }
local THUMB_FADE = 1.2                   -- seconds the thumb stays lit after a tick

local frame
local rows, labels, toggles = {}, {}, {}

-- Sections show whole until the player folds one. The choice is kept per
-- character, in DropOffCharDB.folded[section].
local function IsFolded(section)
    local saved = type(DropOffCharDB) == "table" and DropOffCharDB.folded
    local choice
    if type(saved) == "table" then choice = saved[section] end
    -- The hand-ins set aside start folded: the player put them out of the way.
    if type(choice) ~= "boolean" then return section == "skipped" end
    return choice
end

local function SetFolded(section, folded)
    if type(DropOffCharDB) ~= "table" then return end
    if type(DropOffCharDB.folded) ~= "table" then DropOffCharDB.folded = {} end
    DropOffCharDB.folded[section] = folded and true or false
end
-- Quests in progress the player clicked: what is left to do is listed
-- under their row. Kept for the session only, by quest ID.
local detail = {}
-- Lines scrolled past at the top, and what they were counted for.
local offset, seenCurrent, seenCompact = 0, nil, nil

---------------------------------------------------------------------------
-- Construction
---------------------------------------------------------------------------

-- Above the widgets: their scripts colour their own text.
local function Colour(fontString, colour)
    fontString:SetTextColor(colour[1], colour[2], colour[3])
end

local function SavePosition()
    local point, _, relativePoint, x, y = frame:GetPoint(1)
    if point and type(DropOffDB) == "table" then
        DropOffDB.pos = { point, relativePoint, x, y }
    end
end

-- Holds the window by its top-left corner, so it grows and shrinks downwards
-- and the buttons of its title stay under the pointer.
local function AnchorTop()
    local left, top = frame:GetLeft(), frame:GetTop()
    if type(left) ~= "number" or type(top) ~= "number" then return end
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
end

local function RestorePosition()
    frame:ClearAllPoints()
    local pos = type(DropOffDB) == "table" and DropOffDB.pos
    if type(pos) == "table" and pos[1] then
        frame:SetPoint(pos[1], UIParent, pos[2] or pos[1], pos[3] or 0, pos[4] or 0)
    else
        frame:SetPoint("RIGHT", UIParent, "RIGHT", -140, 60)
    end
end

local function ShowTooltip(row)
    local data = row.data
    if not data or not GameTooltip then return end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:AddLine(data.title, 1, 0.82, 0)
    if data.where then GameTooltip:AddLine(data.where, 1, 1, 1, true) end
    if data.extra then GameTooltip:AddLine(data.extra, 1, 1, 1, true) end
    -- Every objective of the quest, whole: the finished ones in green.
    local headed = false
    for _, objective in ipairs(data.objectives or {}) do
        if objective.text ~= "" then
            if not headed then
                headed = true
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(L.TIP_OBJECTIVES, 0.6, 0.6, 0.6)
            end
            if objective.finished then
                GameTooltip:AddLine(objective.text, 0.35, 0.9, 0.45, true)
            else
                GameTooltip:AddLine(objective.text, 1, 1, 1, true)
            end
        end
    end
    if data.items and #data.items > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.TIP_ITEMS, 0.6, 0.6, 0.6)
        for _, item in ipairs(data.items) do
            GameTooltip:AddLine(L.TIP_ITEM_LINE:format(item.name, item.count, item.slots), 1, 1, 1)
        end
    end
    if data.hints and #data.hints > 0 then
        GameTooltip:AddLine(" ")
        for _, hint in ipairs(data.hints) do GameTooltip:AddLine(hint, 0.35, 0.9, 0.45) end
    end
    GameTooltip:Show()
end

local function NewRow()
    local row = CreateFrame("Button", nil, frame)
    row:SetSize(INNER, ROW_HEIGHT)

    row.marker = row:CreateTexture(nil, "BACKGROUND")
    row.marker:SetPoint("TOPLEFT", row, "TOPLEFT", -4, 0)
    row.marker:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 4, 0)
    row.marker:SetColorTexture(1, 0.82, 0, 0.12)

    row.hover = row:CreateTexture(nil, "HIGHLIGHT")
    row.hover:SetAllPoints(row.marker)
    row.hover:SetColorTexture(1, 1, 1, 0.06)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(28, 28)
    row.icon:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    row.right = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.right:SetPoint("TOPRIGHT", row, "TOPRIGHT", -RIGHT_INSET, -5)
    row.right:SetJustifyH("RIGHT")

    row.badge = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.badge:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -RIGHT_INSET, 5)
    row.badge:SetJustifyH("RIGHT")

    row.title = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.title:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 8, -1)
    row.title:SetWidth(TEXT_WIDTH)
    row.title:SetJustifyH("LEFT")
    row.title:SetWordWrap(false)

    row.sub = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.sub:SetPoint("BOTTOMLEFT", row.icon, "BOTTOMRIGHT", 8, 1)
    row.sub:SetWidth(TEXT_WIDTH)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)

    -- Map button: makes this quest the target and opens the world map on it.
    local map = CreateFrame("Button", nil, row)
    row.map = map
    map:SetSize(MAP_BUTTON, MAP_BUTTON)
    map:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    map.icon = map:CreateTexture(nil, "ARTWORK")
    map.icon:SetAllPoints(map)
    map.icon:SetTexture(ICON_MAP)
    map.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    map.glow = map:CreateTexture(nil, "HIGHLIGHT")
    map.glow:SetAllPoints(map)
    map.glow:SetColorTexture(1, 1, 1, 0.25)
    map:SetScript("OnClick", function()
        -- The rows are redrawn by the click: do not leave the tooltip behind.
        if GameTooltip then GameTooltip:Hide() end
        if row.data and row.data.questID and row.data.canPin then ns.ShowOnMap(row.data.questID) end
    end)
    map:SetScript("OnEnter", function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L.TIP_SHOW, 1, 1, 1)
        GameTooltip:Show()
    end)
    map:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    row:SetScript("OnEnter", ShowTooltip)
    row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    -- Left: head there first, or open the detail. Right: set the hand-in aside.
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", function(self, button)
        local data = self.data
        if not data or not data.questID then return end
        if button == "RightButton" then
            if not data.canSkip then return end
            ns.Skip(data.questID)
        elseif data.canPin then
            ns.Pin(data.questID)
        elseif data.detail then
            detail[data.questID] = not detail[data.questID] or nil
            if ns.state.plan then UI.Render(ns.state.plan) end
        else
            return
        end
        -- The row was redrawn under the pointer: its tooltip says the new state.
        if GameTooltip then GameTooltip:Hide() end
        if self:IsShown() and self:IsMouseOver() then ShowTooltip(self) end
    end)
    return row
end

local function NewLabel()
    local label = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    label:SetJustifyH("LEFT")
    label:SetWordWrap(false)
    label:SetWidth(INNER)
    return label
end

-- A "Show less" / "+N more" line: a label the player can click.
local function NewToggle()
    local button = CreateFrame("Button", nil, frame)
    button:SetSize(INNER, NOTE_HEIGHT)
    button.label = button:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    button.label:SetPoint("LEFT", button, "LEFT", 0, 0)
    button.label:SetJustifyH("LEFT")
    button:SetScript("OnClick", function(self)
        -- In the small window: the whole list, with the hand-ins set aside
        -- in sight, where a right-click puts one back.
        if self.action == "full" then
            SetFolded("skipped", false)
            UI.SetCompact(false)
            return
        end
        if not self.section then return end
        SetFolded(self.section, not IsFolded(self.section))
        if ns.state.plan then UI.Render(ns.state.plan) end
    end)
    button:SetScript("OnEnter", function(self) Colour(self.label, GOLD) end)
    button:SetScript("OnLeave", function(self) Colour(self.label, DISABLED) end)
    return button
end

local function Build()
    frame = CreateFrame("Frame", "DropOffFrame", UIParent, "BackdropTemplate")
    frame:SetSize(WIDTH, 100)
    -- Below the world map and the other panels, like the quest tracker: a pin
    -- at the edge of the map must not end up hidden behind this window.
    frame:SetFrameStrata("LOW")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        AnchorTop()
        SavePosition()
        -- Moved nearer the chat or the screen edge: the room left has changed.
        if ns.state.plan then UI.Render(ns.state.plan) end
    end)
    -- The wheel scrolls a list too long for the room. Setting the script turns
    -- the wheel on, so it is turned off until a list overflows: over a short
    -- list the wheel keeps zooming the camera.
    local wheelTurns = 0
    frame:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * WHEEL_STEP
        if ns.state.plan then UI.Render(ns.state.plan) end
        wheelTurns = wheelTurns + 1
        local turn = wheelTurns
        frame.thumb:SetColorTexture(unpack(THUMB_LIT))
        frame.thumb.lit = true
        C_Timer.After(THUMB_FADE, function()
            if turn ~= wheelTurns then return end
            frame.thumb:SetColorTexture(unpack(THUMB_IDLE))
            frame.thumb.lit = false
        end)
    end)
    frame:EnableMouseWheel(false)
    if frame.SetBackdrop then
        frame:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
        })
        frame:SetBackdropColor(0.04, 0.04, 0.05, 0.92)
        frame:SetBackdropBorderColor(0.4, 0.4, 0.42, 1)
    end

    frame.title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    frame.title:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -PAD)
    frame.title:SetText(L.TITLE)

    frame.summary = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    frame.summary:SetPoint("TOPLEFT", frame.title, "BOTTOMLEFT", 0, -4)
    frame.summary:SetWidth(INNER - 20)
    frame.summary:SetJustifyH("LEFT")
    frame.summary:SetWordWrap(false)

    -- Says how much of the list is out of sight, at the bottom of the window.
    frame.more = NewLabel()
    frame.more:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", PAD, PAD + 4)
    frame.more:Hide()

    -- A thin scroll bar in the right padding: where the visible part sits in
    -- the whole list. Only while the list overflows.
    frame.track = frame:CreateTexture(nil, "ARTWORK")
    frame.track:SetWidth(BAR_WIDTH)
    frame.track:SetColorTexture(1, 1, 1, 0.05)
    frame.track:Hide()
    frame.thumb = frame:CreateTexture(nil, "OVERLAY")
    frame.thumb:SetWidth(BAR_WIDTH)
    frame.thumb:SetColorTexture(unpack(THUMB_IDLE))
    frame.thumb:Hide()

    frame.close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    frame.close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2)
    frame.close:SetScript("OnClick", function() frame:Hide() end)

    -- Size button, left of the cross: the small window, or the whole list.
    local size = CreateFrame("Button", nil, frame)
    frame.size = size
    size:SetSize(SIZE_BUTTON, SIZE_BUTTON)
    size:SetPoint("RIGHT", frame.close, "LEFT", 0, 0)
    size:SetHighlightTexture("Interface\\Buttons\\UI-PlusButton-Hilight", "ADD")
    local function sizeTip(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(UI.IsCompact() and L.TIP_EXPAND or L.TIP_COMPACT, 1, 1, 1)
        GameTooltip:Show()
    end
    size:SetScript("OnClick", function(self)
        if GameTooltip then GameTooltip:Hide() end
        UI.SetCompact(not UI.IsCompact())
        -- The pointer is still on the button: it now says what the next click does.
        if self:IsMouseOver() then sizeTip(self) end
    end)
    size:SetScript("OnEnter", sizeTip)
    size:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)

    -- Hide before wiring the scripts: frames are born shown, and this first
    -- Hide must not count as the player leaving turn-in mode.
    frame:Hide()
    RestorePosition()
    frame:SetScript("OnShow", function() ns.OnShown() end)
    frame:SetScript("OnHide", function(self)
        -- OnHide also fires when the whole UI hides (Alt+Z, cinematics) while
        -- the window itself stays shown: that is not leaving turn-in mode.
        if self:IsShown() then return end
        ns.OnHidden()
    end)
end

---------------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------------

local function Where(quest, plan)
    local target = quest.target
    if not target then return plan.hasDB and L.UNKNOWN_PLACE or L.NEED_QUESTIE end
    local zone = target.zone or L.UNKNOWN_PLACE
    if target.dungeon then zone = zone .. ", " .. L.DUNGEON end
    if target.name then return L.NPC_AT:format(target.name, zone) end
    return zone
end

local function DistanceLabel(target)
    if not target then return "" end
    -- A trip with a flight or a crossing is told in minutes, like the order
    -- of the list; a plain walk in yards.
    local trip = target.eta and target.legs and #target.legs > 1
    -- One walk along a real path (Walk.lua): its yards, not the straight line's.
    if target.walk and not trip then return L.DIST_YARDS:format(math.floor(target.walk + 0.5)) end
    if target.dist and not trip then return L.DIST_YARDS:format(math.floor(target.dist + 0.5)) end
    if target.eta then return L.ETA:format(math.max(1, math.floor(target.eta / 60 + 0.5))) end
    return target.far and L.DIST_FAR or ""
end

local function QuestIcon(quest)
    local first = quest.items[1]
    return first and first.icon or ICON_QUEST
end

-- Flattens the plan into the lines the window draws, top to bottom.
-- `compact`: only the hand-in the arrow points at and what to do now.
function UI.Lines(plan, compact)
    local lines = {}
    local function header(text) lines[#lines + 1] = { kind = "label", text = text, height = HEADER_HEIGHT } end
    local function note(text, colour)
        lines[#lines + 1] = { kind = "label", text = text, height = NOTE_HEIGHT, colour = colour }
    end
    -- How many of a section's rows are drawn: all of them, or its limit
    -- once folded. Then the line under it that folds it or opens it again.
    local function shownOf(section, total)
        if total - LIMIT[section] < FOLD_MIN then return total end
        return IsFolded(section) and LIMIT[section] or total
    end
    local function more(section, total)
        if total - LIMIT[section] < FOLD_MIN then return end
        local hidden = total - shownOf(section, total)
        lines[#lines + 1] = {
            kind = "toggle", section = section, height = NOTE_HEIGHT,
            text = hidden > 0 and L.MORE:format(hidden) or L.LESS,
        }
    end

    -- The trip to the current quest, one line per leg. A plain walk is one
    -- line: how far. Under them, a line of its own says when a walk is
    -- counted along a straight line, or takes a lift (a step that long would
    -- be cut off).
    local function route(quest)
        local target = quest.target
        local legs = target and target.legs
        if not legs or #legs == 0 then return end
        if #legs == 1 then
            if legs[1].yards then
                note("  " .. ns.Route.StepText(legs, 1, target.name), GOLD)
                if ns.Route.Straight(legs[1]) then note("  " .. L.WALK_STRAIGHT) end
                if legs[1].lift then note("  " .. L.WALK_LIFT) end
            end
            return
        end
        note(L.ROUTE:format(ns.Route.TimeText(target.eta)), WHITE)
        -- On a flight or a crossing, the legs before it are behind the player.
        local first = ns.Route.FirstLeg(legs, plan.carried) or 1
        local assumed, straight, lift = false, false, false
        for index = first, math.min(#legs, first + MAX_STEPS - 1) do
            local text = ns.Route.StepText(legs, index, target.name)
            note("  " .. L.STEP:format(index - first + 1, text), index == first and GOLD or SOFT)
            assumed = assumed or legs[index].assumed
            straight = straight or ns.Route.Straight(legs[index])
            lift = lift or legs[index].lift
        end
        if assumed then note("  " .. L.ROUTE_ASSUMED) end
        if straight then note("  " .. L.WALK_STRAIGHT) end
        if lift then note("  " .. L.WALK_LIFT) end
    end

    -- A hand-in inside a dungeon: the dungeon, the floor and whether the
    -- player is on it, where on the floor's map (a third of the map: one
    -- pin of the journal serves the NPCs around it), and what waits there.
    local function inside(quest)
        local place = quest.inside
        if not place then return end
        note("  " .. (place.name and L.INSIDE_NAMED:format(place.name) or L.INSIDE), WHITE)
        local floor = place.floorName
        if not floor and (place.floorCount or 0) > 1 and place.floor <= place.floorCount then
            floor = L.INSIDE_FLOOR_NUMBER:format(place.floor, place.floorCount)
        elseif floor then
            floor = L.INSIDE_FLOOR:format(floor)
        end
        if floor then
            if place.here == true then floor = L.INSIDE_HERE:format(floor) end
            if place.here == false then floor = L.INSIDE_NOT_HERE:format(floor) end
            note("  " .. floor, place.here == false and WARN or SOFT)
        end
        if place.mapId and place.x and place.y then
            local across = place.x < 1 / 3 and "w" or place.x > 2 / 3 and "e" or ""
            local down = place.y < 1 / 3 and "n" or place.y > 2 / 3 and "s" or ""
            local spot = L.SPOT[down .. across] or L.SPOT.c
            note("  " .. L.INSIDE_SPOT:format(spot), SOFT)
        end
        note("  " .. L.INSIDE_ENEMIES, WARN)
    end

    -- The quest items of a quest, one line each, under its row.
    local function held(quest)
        for _, item in ipairs(quest.items) do
            note("  " .. L.DETAIL_ITEM:format(item.name, item.count), SOFT)
        end
    end

    local function readyRow(quest)
        local pinned = ns.state.pinned == quest.id
        lines[#lines + 1] = {
            kind = "row", height = ROW_HEIGHT,
            questID = quest.id, canPin = quest.target ~= nil, canSkip = true,
            current = plan.current == quest.id,
            icon = QuestIcon(quest), title = quest.title, titleColour = GOLD,
            sub = Where(quest, plan), where = Where(quest, plan),
            right = DistanceLabel(quest.target),
            badge = quest.slots > 0 and L.SLOTS:format(quest.slots) or "", badgeColour = GREEN,
            items = quest.items, objectives = quest.objectives,
            hints = {},
        }
        local hints = lines[#lines].hints
        if quest.target then hints[#hints + 1] = pinned and L.TIP_PINNED or L.TIP_CLICK end
        hints[#hints + 1] = L.TIP_SKIP
    end

    -- Another addon's trip has the arrow: say where to, and how to take it back.
    local guest = ns.Guest and ns.Guest.Name()
    if guest then note(L.GUEST_LEADS:format(guest), GOLD) end

    if compact then
        -- Quests the log hides are said in both sizes: without it the small
        -- window would claim there is nothing to turn in.
        if (plan.hidden or 0) > 0 then note(L.HIDDEN_QUESTS:format(plan.hidden)) end
        local shown = plan.ready[1]
        for _, quest in ipairs(plan.ready) do
            if quest.id == plan.current then shown = quest end
        end
        -- The hand-ins set aside have their rows in the whole list only:
        -- a line to click takes the player there.
        local function aside()
            local count = #(plan.skipped or {})
            if count == 0 then return end
            lines[#lines + 1] = {
                kind = "toggle", action = "full", height = NOTE_HEIGHT, text = L.SKIPPED_NOTE:format(count),
            }
        end
        if not shown then
            note(L.SUMMARY_NONE:format(plan.free), SOFT)
            aside()
            return lines
        end
        readyRow(shown)
        local target = shown.target
        local legs = target and target.legs
        if legs and (#legs > 1 or (legs[1] and legs[1].yards)) then
            local first = ns.Route.FirstLeg(legs, plan.carried) or 1
            note(L.COMPACT_STEP:format(ns.Route.StepText(legs, first, target.name)), GOLD)
            if ns.Route.Straight(legs[first]) then note(L.WALK_STRAIGHT) end
            if legs[first].lift then note(L.WALK_LIFT) end
            -- A flight taken on trust is said so here too, whichever step it is.
            for index = first, #legs do
                if legs[index].assumed then
                    note(L.ROUTE_ASSUMED)
                    break
                end
            end
        end
        inside(shown)
        if not plan.hasDB then note(L.NEED_QUESTIE) end
        if #plan.ready > 1 then note(L.OTHERS:format(#plan.ready - 1)) end
        aside()
        return lines
    end

    if (plan.hidden or 0) > 0 then note(L.HIDDEN_QUESTS:format(plan.hidden)) end

    -- Every finished quest in one list, in the order of the plan: its
    -- count is the summary's "N to turn in".
    if #plan.ready > 0 then
        header(L.SECTION_READY:format(#plan.ready))
        -- The order is not the quickest first: say why.
        if plan.itemsFirst then note(L.READY_ITEMS_FIRST) end
        for index = 1, shownOf("ready", #plan.ready) do
            local quest = plan.ready[index]
            readyRow(quest)
            -- The hand-in the arrow points at: how to get there, and what
            -- it takes out of the bags.
            if plan.current == quest.id then
                route(quest)
                inside(quest)
                held(quest)
            elseif quest.inside and (quest.inside.here ~= nil or quest.inside.near) then
                -- Standing in a dungeon, or a hand-in the arrow cannot lead
                -- to: said under each row, current or not.
                inside(quest)
            end
        end
        more("ready", #plan.ready)
    end

    if #plan.progress > 0 then
        header(L.SECTION_PROGRESS:format(#plan.progress))
        for index = 1, shownOf("progress", #plan.progress) do
            local quest = plan.progress[index]
            local open = detail[quest.id]
            lines[#lines + 1] = {
                kind = "row", height = ROW_HEIGHT, dim = true,
                questID = quest.id, detail = true,
                icon = QuestIcon(quest), title = quest.title, titleColour = WHITE,
                sub = L.PROGRESS:format(quest.done, quest.need),
                right = "", badge = tostring(quest.slots), badgeColour = GREY,
                items = quest.items, objectives = quest.objectives,
                hints = { open and L.TIP_DETAIL_HIDE or L.TIP_DETAIL },
            }
            -- Clicked: what is left to do, then what it already holds.
            if open then
                for _, objective in ipairs(quest.objectives) do
                    if not objective.finished and objective.text ~= "" then
                        note("  " .. objective.text, WHITE)
                    end
                end
                held(quest)
            end
        end
        more("progress", #plan.progress)
    end

    if #plan.orphans > 0 then
        header(L.SECTION_ORPHANS:format(#plan.orphans))
        for index = 1, shownOf("orphans", #plan.orphans) do
            local item = plan.orphans[index]
            local sub = item.starts and L.ORPHAN_STARTS or item.status == "done" and L.ORPHAN_DONE or L.ORPHAN_LEFTOVER
            lines[#lines + 1] = {
                kind = "row", height = ROW_HEIGHT, dim = true,
                icon = item.icon or ICON_UNKNOWN, title = item.name, titleColour = WHITE,
                -- The row cuts a long line: the tooltip has it whole.
                sub = sub, where = sub,
                right = "", badge = "x" .. item.count, badgeColour = GREY,
            }
        end
        more("orphans", #plan.orphans)
    end

    -- Quest items with no quest in the log that must not go: said, so the
    -- player knows every quest item of the bags is accounted for.
    local kept = plan.kept or {}
    if #kept > 0 then
        header(L.SECTION_KEPT:format(#kept))
        for index = 1, shownOf("kept", #kept) do
            local item = kept[index]
            local sub = item.reward and L.KEPT_REWARD or L.KEPT_QUEST
            lines[#lines + 1] = {
                kind = "row", height = ROW_HEIGHT, dim = true,
                icon = item.icon or ICON_UNKNOWN, title = item.name, titleColour = WHITE,
                sub = sub, where = sub,
                extra = item.pendingName and L.TIP_KEPT_QUEST:format(item.pendingName) or nil,
                right = "", badge = "x" .. item.count, badgeColour = GREY,
            }
        end
        more("kept", #kept)
    end

    -- Hand-ins set aside with a right-click: one line until the player
    -- opens them, then a row each, to right-click again.
    local skipped = plan.skipped or {}
    if #skipped > 0 and IsFolded("skipped") then
        lines[#lines + 1] = {
            kind = "toggle", section = "skipped", height = HEADER_HEIGHT,
            text = L.SKIPPED_SHOW:format(#skipped),
        }
    elseif #skipped > 0 then
        header(L.SECTION_SKIPPED:format(#skipped))
        for _, quest in ipairs(skipped) do
            lines[#lines + 1] = {
                kind = "row", height = ROW_HEIGHT, dim = true,
                questID = quest.id, canSkip = true,
                icon = QuestIcon(quest), title = quest.title, titleColour = WHITE,
                sub = L.SKIPPED_SUB, where = L.SKIPPED_SUB,
                right = "", badge = quest.slots > 0 and L.SLOTS:format(quest.slots) or "", badgeColour = GREY,
                items = quest.items, objectives = quest.objectives,
                hints = { L.TIP_RESTORE },
            }
        end
        lines[#lines + 1] = { kind = "toggle", section = "skipped", text = L.LESS, height = NOTE_HEIGHT }
    end

    -- Footer: how the way is shown, or what is missing to show it.
    local mode = ns.Nav.Mode()
    if not plan.hasDB then
        note(L.NEED_QUESTIE)
    elseif #plan.ready > 0 then
        note(mode == "tomtom" and L.NAV_TOMTOM or mode == "native" and L.NAV_NATIVE or L.NAV_NONE)
    end
    return lines
end

local function Numbers(...)
    for index = 1, select("#", ...) do
        if type(select(index, ...)) ~= "number" then return false end
    end
    return true
end

-- What the chat box is made of: any chat window (with the Combat Log tab
-- picked, ChatFrame1 is hidden and ChatFrame2 shows in its place), and the
-- Combat Log's filter bar, which sits above ChatFrame2, under the tabs.
local function ChatParts()
    local parts = {}
    for index = 1, tonumber(NUM_CHAT_WINDOWS) or 10 do
        parts[#parts + 1] = rawget(_G, "ChatFrame" .. index)
    end
    parts[#parts + 1] = rawget(_G, "CombatLogQuickButtonFrame_Custom")
    return parts
end

-- The top of the chat box under the window, in the window's scale, or nil.
local function ChatTop(top, left, right)
    local highest
    for _, chat in ipairs(ChatParts()) do
        if type(chat) == "table" and chat.IsShown and chat:IsShown() then
            local chatTop, chatLeft, chatRight = chat:GetTop(), chat:GetLeft(), chat:GetRight()
            if Numbers(chatTop, chatLeft, chatRight) then
                -- The chat may have a scale of its own: count it in the window's.
                local mine, its = frame:GetEffectiveScale(), chat:GetEffectiveScale()
                local ratio = Numbers(mine, its) and mine > 0 and its / mine or 1
                chatTop, chatLeft, chatRight = chatTop * ratio, chatLeft * ratio, chatRight * ratio
                -- Only a chat right under the window: one beside it or above
                -- its top leaves the room down to the screen edge.
                if chatLeft < right and chatRight > left and top > chatTop + CHAT_GAP
                    and (not highest or chatTop > highest) then
                    highest = chatTop
                end
            end
        end
    end
    return highest
end

-- The tallest the window may be: from its top down to the chat box under
-- it, else to the screen edge. nil when the game cannot place it yet.
local function Cap()
    local top, left, right = frame:GetTop(), frame:GetLeft(), frame:GetRight()
    if not Numbers(top, left, right) then return nil end
    local chatTop = ChatTop(top, left, right)
    local floor = chatTop and chatTop + CHAT_GAP or SCREEN_GAP
    return math.max(MIN_CAP, top - floor)
end

-- The last line that fits in `room`, drawing from the line after `skip`.
local function Fit(lines, skip, room)
    local used, last = 0, skip
    for index = skip + 1, #lines do
        used = used + lines[index].height
        if used > room then break end
        last = index
    end
    return last
end

function UI.Render(plan)
    if not frame then return end

    if #plan.ready > 0 then
        frame.summary:SetText(L.SUMMARY:format(#plan.ready, plan.readySlots, plan.free))
    else
        frame.summary:SetText(L.SUMMARY_NONE:format(plan.free))
    end
    local compact = UI.IsCompact()
    frame.summary:SetShown(not compact)
    -- The button shows what a click gives: the other size.
    local art = compact and EXPAND or SHRINK
    frame.size:SetNormalTexture(art .. "Up")
    frame.size:SetPushedTexture(art .. "Down")
    frame.size.compact = compact

    local lines = UI.Lines(plan, compact)
    local top = PAD + (compact and TOP_COMPACT or TOP_FULL)
    local total = 0
    for _, line in ipairs(lines) do total = total + line.height end

    -- The small window is never long enough to need it.
    local cap
    if not compact then
        -- Held by its top, so the room measured does not move with the height.
        AnchorTop()
        cap = Cap()
    end
    local overflow = cap ~= nil and top + total + PAD > cap
    local room = overflow and cap - top - PAD - NOTE_HEIGHT or total

    -- Another hand-in to head for, or the other size: back to the top,
    -- unless the new current row is in sight already (the player clicked it).
    if plan.current ~= seenCurrent or compact ~= seenCompact then
        seenCurrent, seenCompact = plan.current, compact
        local inSight = false
        if overflow then
            local last = Fit(lines, offset, room)
            for index = offset + 1, last do
                if lines[index].current then inSight = true end
            end
        end
        if not inSight then offset = 0 end
    end

    -- Scrolled no further than a full last page.
    local maxOffset = 0
    if overflow then
        local used = 0
        maxOffset = #lines
        for index = #lines, 1, -1 do
            used = used + lines[index].height
            if used > room then break end
            maxOffset = index - 1
        end
    end
    offset = math.max(0, math.min(offset, maxOffset))
    local last = overflow and Fit(lines, offset, room) or #lines

    local usedRows, usedLabels, usedToggles = 0, 0, 0
    local y = -top

    for index = offset + 1, last do
        local line = lines[index]
        if line.kind == "row" then
            usedRows = usedRows + 1
            local row = rows[usedRows]
            if not row then
                row = NewRow()
                rows[usedRows] = row
            end
            row.data = line
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y)
            row.icon:SetTexture(line.icon)
            row.icon:SetAlpha(line.dim and 0.6 or 1)
            row.title:SetText(line.title)
            Colour(row.title, line.titleColour)
            row.sub:SetText(line.sub)
            Colour(row.sub, line.dim and GREY or WHITE)
            row.right:SetText(line.right)
            row.badge:SetText(line.badge)
            Colour(row.badge, line.badgeColour)
            row.marker:SetShown(line.current and true or false)
            row.map:SetShown(line.canPin and true or false)
            row:Show()
        elseif line.kind == "toggle" then
            usedToggles = usedToggles + 1
            local toggle = toggles[usedToggles]
            if not toggle then
                toggle = NewToggle()
                toggles[usedToggles] = toggle
            end
            toggle.section, toggle.action = line.section, line.action
            toggle:ClearAllPoints()
            -- At the bottom of its line: one that stands for a header is taller.
            toggle:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, y - (line.height - NOTE_HEIGHT))
            toggle.label:SetText(line.text)
            Colour(toggle.label, DISABLED)
            toggle:Show()
        else
            usedLabels = usedLabels + 1
            local label = labels[usedLabels]
            if not label then
                label = NewLabel()
                labels[usedLabels] = label
            end
            label:ClearAllPoints()
            label:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", PAD, y - line.height + 4)
            label:SetText(line.text)
            Colour(label, line.colour or DISABLED)
            label:Show()
        end
        y = y - line.height
    end

    for index = usedRows + 1, #rows do rows[index]:Hide() end
    for index = usedLabels + 1, #labels do labels[index]:Hide() end
    for index = usedToggles + 1, #toggles do toggles[index]:Hide() end

    if overflow then
        local below = #lines - last
        frame.more:SetText(below > 0 and L.SCROLL_BELOW:format(below) or L.SCROLL_ABOVE:format(offset))
        Colour(frame.more, DISABLED)
        frame.more:Show()
        frame:SetHeight(cap)

        -- The thumb: a short marker, half the share of the list in sight,
        -- as far down its track as the list is scrolled.
        local above, inSight = 0, 0
        for index = 1, offset do above = above + lines[index].height end
        for index = offset + 1, last do inSight = inSight + lines[index].height end
        local thumb = math.max(MIN_THUMB, room * inSight / total / 2)
        local scrollable = total - inSight
        local down = scrollable > 0 and (room - thumb) * math.min(1, above / scrollable) or 0
        if last == #lines then down = room - thumb end
        frame.track:ClearAllPoints()
        frame.track:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -BAR_INSET, -top)
        frame.track:SetHeight(room)
        frame.track:Show()
        frame.thumb:ClearAllPoints()
        frame.thumb:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -BAR_INSET, -(top + down))
        frame.thumb:SetHeight(thumb)
        frame.thumb.down = down
        frame.thumb:Show()
    else
        frame.more:Hide()
        frame.track:Hide()
        frame.thumb:Hide()
        frame:SetHeight(-y + PAD)
    end
    frame:EnableMouseWheel(overflow)
end

---------------------------------------------------------------------------
-- Visibility
---------------------------------------------------------------------------

-- For the tests: the row widgets currently drawn, top to bottom.
-- The "+N more" / "Show less" lines in sight, for the tests.
function UI.Toggles()
    local drawn = {}
    for _, toggle in ipairs(toggles) do
        if toggle:IsShown() then drawn[#drawn + 1] = toggle end
    end
    return drawn
end

function UI.Rows()
    local drawn = {}
    for _, row in ipairs(rows) do
        if row:IsShown() then drawn[#drawn + 1] = row end
    end
    return drawn
end

function UI.IsShown()
    return frame ~= nil and frame:IsShown() and true or false
end

function UI.Show()
    if not frame then Build() end
    frame:Show()
end

-- The small window: only the next hand-in. Kept per character.
function UI.IsCompact()
    return type(DropOffCharDB) == "table" and DropOffCharDB.compact == true
end

function UI.SetCompact(compact)
    if type(DropOffCharDB) ~= "table" then return end
    DropOffCharDB.compact = compact and true or false
    if frame and frame:IsShown() and ns.state.plan then
        AnchorTop()
        SavePosition()
        UI.Render(ns.state.plan)
    end
end

function UI.Hide()
    if frame then frame:Hide() end
end
