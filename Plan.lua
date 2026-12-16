local _, ns = ...
local Data, Geo, Route = ns.Data, ns.Geo, ns.Route

-- Builds the list the window shows: finished quests to hand in (quickest to
-- reach first; with the bags nearly full, those holding bag items first),
-- those the player set aside, quests in progress that hold items, and quest
-- items tied to nothing in the log.
local Plan = {}
ns.Plan = Plan

-- Is location `a` a better place to hand in than `b`?
local function Better(a, b)
    if not b then return true end
    if a.friendly ~= b.friendly then return a.friendly end
    -- Travel time knows about flights and boats; yards do not.
    if a.eta and b.eta then return a.eta < b.eta end
    if a.eta or b.eta then return a.eta ~= nil end
    if a.dist and b.dist then return a.dist < b.dist end
    if a.dist or b.dist then return a.dist ~= nil end
    return b.far and not a.far
end

-- The trip to a place: seconds and legs, when the travel network reaches it.
-- From where the last pass (Route.Begin) put the player.
local function Trip(place)
    local gx, gy, continent = Geo.World(place.mapId, place.x, place.y)
    if gx then place.eta, place.legs = Route.To(gx, gy, continent, place.mapId) end
end
Plan.Trip = Trip

-- QuestieDB's Forever database still names, for a few quests, the finisher
-- of another version of the game beside the Forever one, and the nearest of
-- the two is then the wrong one. For these quests only the finishers below
-- count (NPC ids), as long as one of them is friendly and has a place: if
-- not, the database's own list is used.
local FOREVER_FINISHERS = {
    -- Elemental Aid: Rau Cliffrunner at Freewind Post, not Bath'rah in the
    -- Alterac Mountains. Seen in game on 2026-11-18.
    [79360] = { [4722] = true },
    -- Storm, Earth, and Fire, the same chain with the same leftover: Prate
    -- Cloudseer. From Polestar's QuestDB, which is generated from Forever
    -- data; not seen in game.
    [79361] = { [5905] = true },
}

-- The best place to hand a quest in among its finishers: all of them, or
-- only the NPCs of `only`.
local function BestFinisher(info, only)
    local best
    for _, finisher in ipairs(info.finishers) do
        if not only or (finisher.kind == "npc" and only[finisher.id]) then
            local name, spawns, friendly = Data.FinisherInfo(finisher)
            if type(spawns) == "table" then
                local place = Geo.NearestSpawn(spawns)
                if place then
                    place.name, place.friendly, place.kind = name, friendly, finisher.kind
                    Trip(place)
                    if Better(place, best) then best = place end
                end
            end
        end
    end
    return best
end

-- A hand-in inside a dungeon, for the window to say so: the dungeon's name
-- and, when the Dungeon Journal knows the place, the floor, whether the
-- player is on it (`here`: true, false, or nil when the game does not put
-- the player on one of its floors) and the point on the floor's map. `near`
-- is for the window: the player is in a dungeon, or the quest has no place
-- for the arrow, so its row says where it is without being the current one.
-- A hand-in with a place of its own outside is left alone, whatever the
-- journal says.
local function Inside(quest)
    local target = quest.target
    if target and not target.dungeon then return nil end
    local pin = Data.DungeonPin(quest.id)
    if not target and not pin then return nil end
    local inside = {
        name = target and Geo.AreaName(Geo.DungeonArea(target.dungeonArea)) or nil,
        near = not target or Geo.InDungeon(),
    }
    if pin then
        inside.floor, inside.floorCount = pin.floor, pin.floorCount
        inside.mapId, inside.x, inside.y = pin.mapId, pin.x, pin.y
        inside.floorName = pin.mapId and Geo.MapName(pin.mapId) or nil
        local map = pin.mapId and Geo.PlayerMap()
        for _, floorMap in pairs(map and pin.floors or {}) do
            if floorMap == map then inside.here = map == pin.mapId end
        end
    end
    return inside
end

local function ResolveTarget(quest)
    local info = Data.Static(quest.id)
    local best
    if info then
        local only = FOREVER_FINISHERS[quest.id]
        if only then
            best = BestFinisher(info, only)
            if best and best.friendly then best.corrected = true else best = nil end
        end
        best = best or BestFinisher(info)
    end
    if not best then
        local mapId, x, y = Data.NativeWaypoint(quest.id)
        if mapId then
            local dist, far = Geo.Distance(mapId, x, y)
            best = { mapId = mapId, x = x, y = y, dist = dist, far = far or false,
                     dungeon = false, friendly = true, native = true }
            Trip(best)
        end
    end
    if best then best.zone = Geo.MapName(best.mapId) end
    return best
end

-- With room in the bags every hand-in counts the same and the quickest
-- comes first. Nearly full (the bag alert's threshold), the hand-ins that
-- free slots come first. Set by Plan.Build before it sorts.
local itemsFirst = false
local NEARLY_FULL = 4   -- when the saved threshold cannot be read

-- Whether nearly full bags put the hand-ins holding items first. Only when
-- that changes the order: some hand-ins hold items, some none.
function Plan.ItemsFirst(ready, free)
    local threshold = type(DropOffDB) == "table" and tonumber(DropOffDB.alertFree) or NEARLY_FULL
    if free > threshold then return false end
    local withItems = 0
    for _, quest in ipairs(ready) do
        if quest.slots > 0 then withItems = withItems + 1 end
    end
    return withItems > 0 and withItems < #ready
end

local function ByRoute(a, b)
    local aItems, bItems = a.slots > 0, b.slots > 0
    if itemsFirst and aItems ~= bItems then return aItems end
    -- By travel time first: every quest with one comes before those without,
    -- which fall back to yards. One rule per pair keeps the order consistent.
    local ae, be = a.target and a.target.eta, b.target and b.target.eta
    if ae and be then
        if ae ~= be then return ae < be end
    elseif ae or be then
        return ae ~= nil
    else
        local ad, bd = a.target and a.target.dist, b.target and b.target.dist
        if ad and bd then
            if ad ~= bd then return ad < bd end
        elseif ad or bd then
            return ad ~= nil
        end
    end
    local aPlace, bPlace = a.target ~= nil, b.target ~= nil
    if aPlace ~= bPlace then return aPlace end
    if a.slots ~= b.slots then return a.slots > b.slots end
    return a.id < b.id
end

local function BySlots(a, b)
    if a.slots ~= b.slots then return a.slots > b.slots end
    return a.id < b.id
end

local function AddItem(quest, bagItem, tied)
    for _, existing in ipairs(quest.items) do
        if existing.id == bagItem.id then return end
    end
    local name, icon = Data.ItemInfo(bagItem.id)
    quest.items[#quest.items + 1] = {
        id = bagItem.id, name = name or ("#" .. bagItem.id), icon = bagItem.icon or icon,
        slots = bagItem.slots, count = bagItem.count,
    }
    quest.slots = quest.slots + bagItem.slots
    tied[bagItem.id] = true
end

function Plan.Build()
    local bags, free = Data.ScanBags()
    local quests, hidden = Data.ReadQuestLog()
    local tied = {}
    Geo.BeginPass()
    local px, py, continent = Geo.PlayerWorld()
    Route.Begin(px, py, continent, Geo.PlayerZone())

    -- 1. Items the database ties to each quest.
    for _, quest in ipairs(quests) do
        quest.items, quest.slots = {}, 0
        local info = Data.Static(quest.id)
        if info then
            for itemID in pairs(info.items) do
                if bags[itemID] then AddItem(quest, bags[itemID], tied) end
            end
        end
    end

    local function Completed(questID)
        local fn = C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted or rawget(_G, "IsQuestFlaggedCompleted")
        return type(fn) == "function" and ns.Try(fn, questID) == true
    end
    local inLog = {}
    for _, quest in ipairs(quests) do inLog[quest.id] = true end
    -- The quest an item starts, while that quest is neither done nor taken.
    -- QuestieDB first, then what the game says about the bag slot.
    local function PendingStart(itemID, bagStarts)
        local questID = Data.ItemStartsQuest(itemID) or bagStarts
        if questID and not Completed(questID) and not inLog[questID] then return questID end
        return nil
    end

    -- 2. Quest-class items the database did not tie: match by objective text
    --    ("Wolf Pelt: 5/5" contains the item name). An item of any other
    --    class joins them only when it starts a quest still to take.
    local loose = {}
    for itemID, bagItem in pairs(bags) do
        if not tied[itemID] then
            local name, icon, classID = Data.ItemInfo(itemID)
            if classID == Data.QUEST_ITEM_CLASS then
                local matched = false
                if name then
                    for _, quest in ipairs(quests) do
                        for _, objective in ipairs(quest.objectives) do
                            if objective.text:find(name, 1, true) then
                                AddItem(quest, bagItem, tied)
                                matched = true
                                break
                            end
                        end
                    end
                end
                if not matched then
                    loose[#loose + 1] = {
                        id = itemID, name = name or ("#" .. itemID), icon = bagItem.icon or icon,
                        slots = bagItem.slots, count = bagItem.count, bagStarts = bagItem.startsQuest,
                    }
                end
            elseif PendingStart(itemID, bagItem.startsQuest) then
                loose[#loose + 1] = {
                    id = itemID, name = name or ("#" .. itemID), icon = bagItem.icon or icon,
                    slots = bagItem.slots, count = bagItem.count, bagStarts = bagItem.startsQuest,
                }
            end
        end
    end

    -- 3. Sort quests into finished / in progress.
    local ready, progress, skipped = {}, {}, {}
    local readyItems, readyWithItems = {}, 0
    -- Hand-ins the player set aside with a right-click (an event NPC who is
    -- not there): out of the route, the summary and the bag hint.
    local aside = type(DropOffCharDB) == "table" and DropOffCharDB.skipped
    if type(aside) ~= "table" then aside = {} end
    for _, quest in ipairs(quests) do
        quest.done, quest.need = 0, #quest.objectives
        for _, objective in ipairs(quest.objectives) do
            if objective.finished then quest.done = quest.done + 1 end
        end
        quest.ready = Data.IsReady(quest)
        if quest.ready and aside[quest.id] then
            quest.skipped = true
            skipped[#skipped + 1] = quest
        elseif quest.ready then
            quest.target = ResolveTarget(quest)
            quest.inside = Inside(quest)
            ready[#ready + 1] = quest
            if quest.slots > 0 then readyWithItems = readyWithItems + 1 end
            for _, item in ipairs(quest.items) do readyItems[item.id] = item.slots end
        elseif quest.slots > 0 and not quest.failed then
            progress[#progress + 1] = quest
        end
    end
    itemsFirst = Plan.ItemsFirst(ready, free)
    table.sort(ready, ByRoute)
    table.sort(progress, BySlots)
    -- A mark for a quest that left the log while the addon was off would set
    -- the quest aside again the day it is taken back. Dropped only when the
    -- whole log was read: not at login, nor under a collapsed header.
    if #quests > 0 and (hidden or 0) == 0 then
        for questID in pairs(aside) do
            if not inLog[questID] then aside[questID] = nil end
        end
    end

    -- 4. Leftovers: quest items no quest in the log wants. Only tell the
    --    player an item can go when the database proves it: every quest that
    --    uses it is handed in. An item for a quest not taken yet, or one a
    --    quest gives as a reward (a membership card), goes to a list of its
    --    own: the items to keep, each with the quest that still wants it.
    local leftovers, kept = {}, {}
    for _, item in ipairs(loose) do
        local quests, reward = Data.ItemQuests(item.id)
        if PendingStart(item.id, item.bagStarts) then
            item.starts, item.status = true, "starts"
        elseif not quests then
            item.status = "unknown"
        elseif not reward and #quests > 0 then
            local all = true
            for _, questID in ipairs(quests) do
                if not Completed(questID) then all = false; break end
            end
            item.status = all and "done" or "keep"
        else
            item.status = "keep"
        end
        item.quests, item.reward = quests, reward
        if item.status ~= "keep" then
            leftovers[#leftovers + 1] = item
        else
            for _, questID in ipairs(quests or {}) do
                if not Completed(questID) then
                    item.pending, item.pendingName = questID, Data.QuestName(questID)
                    break
                end
            end
            kept[#kept + 1] = item
        end
    end
    loose = leftovers
    table.sort(loose, BySlots)
    table.sort(kept, BySlots)

    -- An item shared by two finished quests still frees its slots only once.
    local readySlots = 0
    for _, slots in pairs(readyItems) do readySlots = readySlots + slots end

    return {
        all = quests,
        ready = ready,
        itemsFirst = itemsFirst,
        skipped = skipped,
        progress = progress,
        orphans = loose,
        kept = kept,
        tied = tied,
        free = free,
        readySlots = readySlots,
        readyWithItems = readyWithItems,
        hidden = hidden or 0,
        hasDB = Data.DB() ~= nil,
    }
end
