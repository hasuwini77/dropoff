local _, ns = ...

-- A trip another addon asks for: DropOff's flights, boats, walking paths,
-- arrow and line, to a place that is not a hand-in. It runs with the window
-- closed; the addon that asked shows the steps. The public API is at the
-- bottom: DropOffAPI.
--
-- One trip leads at a time. While a guest's does, the hand-ins keep their
-- list without arrow or line; a click on one of them takes the arrow back
-- and ends the guest's trip.
local Guest = {}
ns.Guest = Guest

local guest     -- { owner, title, target = { mapId, x, y, name, eta, legs }, onUpdate, carried, told }

-- Tells the addon that asked, once DropOff is done with what it is doing:
-- never in the middle of a click on a hand-in, nor before Guide returned.
local function Tell(asked)
    if type(asked.onUpdate) ~= "function" or asked.telling then return end
    asked.telling = true
    C_Timer.After(0, function()
        asked.telling = nil
        if asked.dropped then return end
        -- Another addon's code: its error is its own, and stays out of ours.
        local ok, err = pcall(asked.onUpdate)
        if not ok then ns.Log("guest %s: %s", tostring(asked.owner), tostring(err)) end
    end)
end

function Guest.Active()
    return guest ~= nil
end

-- Where the guest's trip leads, for the window.
function Guest.Name()
    return guest and (guest.target.name or guest.title) or nil
end

-- The legs of the guest's trip, for what acts on the trip under way.
function Guest.Legs()
    return guest and guest.target.legs or nil
end

-- The steps left, as texts, and which one is now.
local function Steps(asked)
    local legs = asked.target.legs
    local first = ns.Route.FirstLeg(legs, asked.carried) or 1
    local steps = {}
    for index = first, #legs do
        steps[#steps + 1] = ns.Route.StepText(legs, index, asked.target.name, false, true)
    end
    return steps
end

-- Plans the trip from where the player stands. False when there is no way,
-- or the game does not say where the player is (inside a dungeon).
local function PlanTrip(asked)
    ns.Geo.BeginPass()
    local px, py, continent = ns.Geo.PlayerWorld()
    if not px then return false end
    ns.Route.Begin(px, py, continent, ns.Geo.PlayerZone())
    local old = asked.target
    local target = { mapId = old.mapId, x = old.x, y = old.y, name = old.name }
    ns.Plan.Trip(target)
    if not target.legs then return false end
    asked.target = target
    return true
end

-- Plans again, moves the arrow and the line. Called at every tick. The trip
-- holds at its end and where there is no way to plan: inside the dungeon it
-- leads to, the way back to the door is wanted again after a wipe.
function Guest.Update()
    local asked = guest
    if not asked then return end
    asked.carried = ns.Carried(asked.target.legs)
    -- In the air or at sea the trip is the one made before boarding. Without
    -- a position the last trip stands.
    if not asked.carried and PlanTrip(asked) and ns.Walk then ns.Walk.Use(asked.target) end
    ns.Nav.Set(ns.NextStop(asked, asked.title, asked.carried))
    ns.Trail.Show(asked.target.legs)
    local told = table.concat(Steps(asked), "\n")
    if told ~= asked.told then
        asked.told = told
        Tell(asked)
    end
end

-- Ends the guest's trip, with its arrow and its line. `quiet`: the addon
-- that asked is the one ending it.
function Guest.End(quiet)
    local asked = guest
    if not asked then return end
    guest = nil
    asked.dropped = quiet
    if ns.Walk then ns.Walk.Stop() end
    ns.Nav.Clear()
    ns.Trail.Clear()
    ns.Ticking()
    if not quiet then Tell(asked) end
end

---------------------------------------------------------------------------
-- The public API
---------------------------------------------------------------------------

-- DropOffAPI.major changes when a call changes in a way that breaks its
-- users; minor when something is added.
local API = { major = 1, minor = 0 }

local function Share(value)
    return type(value) == "number" and value >= 0 and value <= 1
end

-- Leads the player to a place: { owner = "YourAddon", mapId = uiMapId,
-- x, y = 0..1 on that map, name = "Scholomance", title = the arrow's text
-- at the end of the trip, onUpdate = function called just after the steps
-- changed or DropOff let go of the trip }. The trip holds on arrival, until
-- its owner calls Stop. Returns true when the trip is under way; false when
-- DropOff has no way there, so that the caller shows the place its own way.
-- Another call takes the place of the trip before it.
function API.Guide(place)
    if type(place) ~= "table" or type(place.owner) ~= "string" or type(place.mapId) ~= "number"
        or not Share(place.x) or not Share(place.y) then
        return false
    end
    local name = type(place.name) == "string" and place.name or nil
    local asked = {
        owner = place.owner,
        title = type(place.title) == "string" and place.title or name or place.owner,
        target = { mapId = place.mapId, x = place.x, y = place.y, name = name },
        onUpdate = place.onUpdate,
        isPlace = true,
    }
    local ok, found = pcall(PlanTrip, asked)
    if not ok then ns.Log("guest %s: %s", place.owner, tostring(found)) end
    if not ok or not found then return false end
    local before = guest
    guest = asked
    if before and before.owner == asked.owner then
        before.dropped = true
    elseif before then
        Tell(before)
    end
    ns.Ticking()
    ns.Tick()
    return guest == asked
end

-- Ends the trip `owner` asked for; the hand-ins get the arrow back when the
-- window is open.
function API.Stop(owner)
    if not guest or guest.owner ~= owner then return false end
    Guest.End(true)
    if ns.IsOpen() then ns.Refresh() end
    return true
end

-- The trip `owner` asked for: { steps = { "Fly to ...", ... }, current = the
-- step to do now, seconds, time = "about 8 min" }. The time is the one of the
-- last plan: it stands still on a flight or a boat. Nil when it is over.
function API.State(owner)
    if not guest or guest.owner ~= owner or not guest.target.legs then return nil end
    local seconds = guest.target.eta
    return {
        steps = Steps(guest),
        current = 1,
        seconds = seconds,
        time = seconds and ns.Route.TimeText(seconds) or nil,
    }
end

DropOffAPI = API
