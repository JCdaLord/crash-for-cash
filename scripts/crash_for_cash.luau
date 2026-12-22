-- Crash for Cash 0.2.0
-- Go on shift, get hit by moving traffic, and bill the driver's insurance.
-- Needs VISE 0.9.5+ and GTA VI 1.0.2.1, story mode. Changes no game files.
-- Everything on screen is drawn with VISE's UI kit. The letters are the game's own
-- font where VISE can read it, and free look-alikes (Albert Sans, Bebas Neue) if not.
-- The way an app is put on the phone's real screen comes from phone-kit
-- (github.com/dazacode/phone-kit), vise-trailer and Palmshift. ViceNet
-- (github.com/trevaun23/ViceNET) found that the game may not report it back.
-- Payouts are real in-game money and stay in your save.

-- SETTINGS -------------------------------------------------------------------
local KEY_SHIFT = "F9" -- start / end a shift. Change it if another mod uses it.
local PAD_SHIFT = { "LS", "RS" } -- the same on a controller: hold these together (LS + RS is L3 + R3). {} turns it off
local PAD_HOLD = 0.5 -- seconds to hold them
local HEAL_AFTER_CLAIM = true -- the clinic patches you up, so you can go again
local MIN_CAR_SPEED = 3.0 -- metres per second; slower bumps do not count
local HIT_RADIUS = 7.0 -- metres from you to the middle of the car
local MAX_PAYOUT = 5000 -- before the combo
local LAUNCH_POWER = 1.0 -- how hard cars throw you: 0 is the game's own physics, 2 is silly
local AIR_STEER = 9.0 -- how well you steer while you fly. 0 turns it off
local MAX_BOUNCES = 3 -- how many bounces you can save up. 0 turns them off
local KEY_BOUNCE = "SPACE"
local PAD_BOUNCE = "A"
local COMBO_WINDOW = 2.5 -- seconds after you stand up to get hit again and keep the combo
local COMBO_STEP = 0.25 -- what each hit after the first adds to the multiplier
local MAX_COMBO = 5.0 -- the highest multiplier. 1 turns the combo off
local SUSPICION_PER_CLAIM = 22
local SUSPICION_SAME_SPOT = 15 -- extra when you claim near a recent claim
local SAME_SPOT_RADIUS = 60.0 -- metres
local SUSPICION_DECAY = 0.17 -- per second, about 10 a minute
local INVESTIGATION_TIME = 120.0 -- seconds without payouts once you are caught
local TEXT_SOUND = true -- a ping when your lawyer texts
local APP_ON_HANDSET = true -- false: show the app in a panel instead of on the phone
local CLAIMS_ON_MISSIONS = false -- true: story missions do not pause your shift
local PROMPTS = "auto" -- or always "playstation", "xbox", "nintendo" or "keyboard"

-- What each thing on the bill is worth.
local RATE_BASE = 150 -- ambulance
local RATE_SPEED = 12 -- per mph the car was doing
local RATE_DISTANCE = 20 -- per metre you were thrown
local RATE_HEIGHT = 50 -- per metre of height
local RATE_INJURY = 6 -- per percent of health lost
local RATE_TIME = 25 -- per second on the floor

-- STATE ----------------------------------------------------------------------
local found_kit, Draw = pcall(require, "ui_kit_draw")
local VERSION = "0.2.0"
local ASSETS = "crash_for_cash_assets/"
local EMPTY_HANDLE = string.rep("\0", 16)
local GET_DRIVER = "0x8F49AC9944BF22DD" -- VEHICLE::GET_PED_IN_VEHICLE_SEAT

local clock = 0.0
local on_shift = false
local on_mission = false
local mission_check = 0.0
local shift_total = 0 -- earned since you clocked in
local was_down = false
local tumble = nil -- the crash being measured, if any
local pending = nil -- a payout waiting for the bank
local recent = {} -- cars that were close a moment ago
local spots = {} -- where the last claims happened
local suspicion = 0.0
local frozen_until = 0.0
local last_health = nil
local receipt = nil
local receipt_until = 0.0
local warned = {}
local line_index = 0
local best = vise.storage.get("best") or 0
local total = vise.storage.get("total") or 0
local claim_count = vise.storage.get("claims") or 0
local history = vise.storage.get("history") or {} -- the last few claims, for the app
local thread = vise.storage.get("thread") or {} -- the chat with your lawyer
local texts = {} -- texts your lawyer is still typing
local app = nil -- the phone app, while it is open
local pictures = {} -- loaded pictures: { key, name }

local LAWYER = "Lou Pole"
local WELCOME_LINE = "Lou Pole, attorney at law. If you get hit, you call me. If you don't get hit, get hit."
local START_LINES = {
    "Good. Find a busy road and look innocent.",
    "Remember, you never saw the car. Even if you did.",
    "Sedans pay. Trucks pay more. Trains are not insured.",
}
local STOP_LINE = "today. Go home, and keep the limp until you're indoors."
local EMPTY_LINE = "Not one scratch? I have a boat to pay for."
local PAID_LINES = {
    "Beautiful. Did you practice that?",
    "I felt that one from my office. Money's on its way.",
    "Remember: your neck hurts. Your neck ALWAYS hurts.",
    "The driver is crying. That's good for us.",
    "Walk it off. No, wait. Do NOT walk it off.",
    "I showed the photos to a judge. He had to sit down.",
    "Whiplash, shiplash, I'm billing for both.",
    "I told them you had a promising ballet career.",
    "Say it with me: I have never felt pain like this.",
    "Your spine called. I'm representing it separately.",
    "The jury will love you. Try to drool a little.",
}
local COMBO_LINES = { -- for a combo of 5 hits or more
    "I lost count of the cars. I'm suing all of them.",
    "They hit you, then the ground hit you. We'll sue the ground.",
    "Physics is a witness now, and it's on our side.",
    "You bounced. I've never billed for bouncing before. I do now.",
    "One client, one street, that many defendants. I'm crying.",
    "I'm naming the new boat after your pelvis.",
    "The doctor asked which bone broke. I said 'pick one'.",
    "Somebody set that to music. We're suing them too.",
}
local WARN_LINE = "They're asking questions. Try a different street."
local CAUGHT_LINE = "They have video. Lie low, and you never met me."
local DENIED_LINE = "What did I JUST say? No claims until this blows over."
local CLEAR_LINE = "Investigation's closed. Somebody lost the tape. Back to work."
local DEAD_LINE = "Too far. I can't bill for a dead client. Well, not easily."

-- HELPERS --------------------------------------------------------------------
local function log(text)
    vise.log("[crash for cash] " .. text)
end

-- Calls a game function. Returns nil if it fails, instead of stopping the mod.
local function call(name, signature, ...)
    local ok, a, b, c = pcall(vise.native.call, name, signature, ...)
    if not ok then
        if not warned[name] then
            warned[name] = true
            log(name .. " failed: " .. tostring(a))
        end
        return nil
    end
    return a, b, c
end

local function valid(handle)
    return handle ~= nil and vise.native.handle_valid(handle)
end

-- Your lawyer's texts live in this mod's own file, never in the game's messages,
-- so nothing is left in your save when you remove the mod.
local function add_message(from, text)
    table.insert(thread, { from = from, text = text })
    while #thread > 30 do
        table.remove(thread, 1)
    end
    vise.storage.set("thread", thread)
    if app ~= nil then
        app.scroll = 0
    end
end

local function lawyer(text, delay)
    table.insert(texts, { text = text, at = clock + (delay or 0) })
end

local function distance(ax, ay, az, bx, by, bz)
    local dx, dy, dz = ax - bx, ay - by, az - bz
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- The game's own list of vehicles or people around you (up to 32).
-- VEHICLE::GET_CLOSEST_VEHICLE is avoided on purpose: other modders report that
-- it crashed their game. The list must be copied in the same tick.
local function read_nearby(name, signature, player, ...)
    local out = buffer.create(64)
    local ok = pcall(vise.native.call, name, signature, player, out, ...)
    if not ok then
        if not warned[name] then
            warned[name] = true
            log(name .. " is not available")
        end
        return {}
    end
    local address = buffer.readu32(out, 4) * 4294967296 + buffer.readu32(out, 0)
    if address < 65536 then
        return {}
    end
    local header = vise.memory.read(address, 0x28)
    if header == nil then
        return {}
    end
    local count = buffer.readu32(header, 0x08)
    if buffer.readu32(header, 0x10) ~= 16 or count == 0 or count > 32 then
        return {}
    end
    local entries = vise.memory.read(address + 0x28, count * 16)
    if entries == nil then
        return {}
    end
    local list = {}
    for i = 0, count - 1 do
        table.insert(list, buffer.readstring(entries, i * 16, 16))
    end
    return list
end

local function nearby_vehicles(player)
    return read_nearby("PED::GET_PED_NEARBY_VEHICLES", "h,buf->", player)
end

-- Remembers how fast each close, driven car was going. A car slows down when it
-- hits you, so the fastest speed of the last moment is the one that counts.
-- Returns every car that is close, moving or not.
local function watch_traffic(player, x, y, z)
    local close = {}
    for _, car in ipairs(nearby_vehicles(player)) do
        if valid(car) then
            local cx, cy, cz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", car, true)
            if cx ~= nil then
                local away = distance(x, y, z, cx, cy, cz)
                if away <= HIT_RADIUS then
                    table.insert(close, car)
                    local speed = call("ENTITY::GET_ENTITY_SPEED", "h->f32", car) or 0
                    local driver = call(GET_DRIVER, "h,i32->h", car, -1)
                    if speed >= MIN_CAR_SPEED and valid(driver) and driver ~= player then
                        local known = recent[car]
                        if known == nil or speed >= known.speed then
                            local vx, vy = call("ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", car, -1)
                            recent[car] = {
                                car = car, speed = speed, away = away, seen = clock,
                                vx = vx or 0, vy = vy or 0, x = cx, y = cy,
                            }
                        else
                            known.away = away
                        end
                    end
                end
            end
        end
    end
    for car, known in pairs(recent) do
        if clock - known.seen > 0.6 then
            recent[car] = nil
        end
    end
    return close
end

-- For the log: why a fall did not count.
local function nearest_car(player, x, y, z)
    local text, nearest = "no cars around", math.huge
    for _, car in ipairs(nearby_vehicles(player)) do
        if valid(car) then
            local cx, cy, cz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", car, true)
            local away = cx ~= nil and distance(x, y, z, cx, cy, cz) or math.huge
            if away < nearest then
                nearest = away
                text = string.format("the nearest is %.1f m away doing %.1f m/s", away,
                    call("ENTITY::GET_ENTITY_SPEED", "h->f32", car) or 0)
            end
        end
    end
    return text
end

local function closest_threat()
    local found = nil
    for _, known in pairs(recent) do
        if found == nil or known.away < found.away then
            found = known
        end
    end
    return found
end

-- COMBO AND PHYSICS ----------------------------------------------------------
-- Every new thing you hit before you are back on your feet raises the multiplier.
local stunt = {
    adrenaline = 0.0, -- 0 to 1. Full: the next car throws you much further
    best = vise.storage.get("best_combo") or 0,
    line = 0,
    last_name = "",
}
stunt.names = {
    car = { "Rear-ended", "Hood ornament", "Speed bump", "Roadkill", "Windshield kiss", "Bumper sticker",
        "Uninsured motorist", "Hit and stay", "Grille marks", "Right of way" },
    parked = { "Parked car", "Dented a parked car", "Car alarm", "Bad parking", "Free bodywork" },
    ped = { "Bowling", "Witness hit", "Group therapy", "Personal space", "Sorry, ma'am", "Shared injury" },
    wall = { "Splat", "Wall inspection", "Architecture", "Hard stop", "Load-bearing face" },
    floor = { "Face plant", "Pavement tasting", "Teeth optional", "Asphalt facial", "Hip replacement" },
    air = { "Frequent flyer", "Hang time", "No parachute", "Cleared for takeoff", "Bird strike" },
    water = { "Splash landing", "Wet settlement", "Free baptism" },
    adrenaline = { "ADRENALINE!", "CAN'T FEEL MY LEGS!", "WORTH IT!" },
}
stunt.LIMITS = { wall = 3, floor = 3, air = 3, water = 1 } -- per claim, so stairs do not make you rich

function stunt.name(kind)
    local list = stunt.names[kind]
    local name = list[math.random(1, #list)]
    if name == stunt.last_name then
        name = list[math.random(1, #list)]
    end
    stunt.last_name = name
    return name
end

function stunt.multiplier()
    return math.max(1, math.min(MAX_COMBO, 1 + (tumble.hits - 1) * COMBO_STEP))
end

function stunt.hit(kind)
    local count = (tumble.kinds[kind] or 0) + 1
    if stunt.LIMITS[kind] ~= nil and count > stunt.LIMITS[kind] then
        return
    end
    tumble.kinds[kind] = count
    tumble.hits = tumble.hits + 1
    tumble.name = stunt.name(kind)
    tumble.name_at = clock
    stunt.adrenaline = math.min(1, stunt.adrenaline + 0.15)
end

function stunt.push(player, vx, vy, vz)
    call("ENTITY::SET_ENTITY_VELOCITY", "h,v3->", player, vx, vy, vz)
    tumble.velocity = nil -- our own push is not a hit
end

-- Throws you the way the car was going, and up. Never slower than the game did.
function stunt.launch(player, threat, x, y, full)
    if LAUNCH_POWER <= 0 then
        return
    end
    local dx, dy = threat.vx, threat.vy
    local length = math.sqrt(dx * dx + dy * dy)
    if length < 1 then
        dx, dy = x - threat.x, y - threat.y
        length = math.sqrt(dx * dx + dy * dy)
    end
    if length < 0.01 then
        return
    end
    dx, dy = dx / length, dy / length
    local power = LAUNCH_POWER
    if full then
        power = power * 1.6
        stunt.adrenaline = 0.0
        tumble.name, tumble.name_at = stunt.name("adrenaline"), clock
    end
    local vx, vy, vz = call("ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", player, -1)
    vx, vy, vz = vx or 0, vy or 0, vz or 0
    local side = math.max(vx * dx + vy * dy, math.min(30, threat.speed * 0.9 * power))
    local up = math.max(vz, math.min(14, (4 + threat.speed * 0.3) * power))
    call("PED::_BLOCK_PED_GETUP_FOR_TIME", "h,i32->", player, 1200)
    stunt.push(player, dx * side, dy * side, up)
    log(string.format("launched: %.1f m/s forward and %.1f up, the game had %.1f %.1f %.1f", side, up, vx, vy, vz))
end

-- Where the left stick (or W A S D) points on the ground, as the camera sees it.
function stunt.stick()
    local function read(axis, more, less)
        local ok, value = pcall(vise.input.pad_axis, axis)
        value = ok and type(value) == "number" and value or 0
        local up, a = pcall(vise.input.is_down, more)
        local down, b = pcall(vise.input.is_down, less)
        return math.max(-1, math.min(1, value + (up and a and 1 or 0) - (down and b and 1 or 0)))
    end
    local right, ahead = read("LX", "D", "A"), read("LY", "W", "S")
    if math.abs(right) + math.abs(ahead) < 0.2 then
        return 0, 0
    end
    local _, _, turn = call("CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2) -- radians
    if turn == nil then
        return 0, 0
    end
    local s, c = math.sin(turn), math.cos(turn)
    return -s * ahead + c * right, c * ahead + s * right
end

function stunt.bounce_pressed()
    local ok, down = pcall(vise.input.pad_just_pressed, PAD_BOUNCE)
    local ok2, key = pcall(vise.input.just_pressed, KEY_BOUNCE)
    return (ok and down == true) or (ok2 and key == true)
end

function stunt.steer(player, dt, vx, vy, vz)
    if tumble.high > 1.2 then
        -- In small steps instead of every frame, so the limbs keep flailing.
        tumble.steer = tumble.steer + dt
        if AIR_STEER <= 0 or tumble.steer < 0.12 then
            return
        end
        local dx, dy = stunt.stick()
        local step = AIR_STEER * math.min(tumble.steer, 0.25)
        tumble.steer = 0
        if dx == 0 and dy == 0 then
            return
        end
        local nx, ny = vx + dx * step, vy + dy * step
        local before, after = math.sqrt(vx * vx + vy * vy), math.sqrt(nx * nx + ny * ny)
        local limit = math.max(16, before)
        if after > limit then
            nx, ny = nx * limit / after, ny * limit / after
        end
        stunt.push(player, nx, ny, vz)
    elseif tumble.pressed and tumble.bounces > 0 and clock - tumble.bounced > 0.4 then
        local dx, dy = stunt.stick()
        tumble.bounces = tumble.bounces - 1
        tumble.bounced = clock
        call("PED::_BLOCK_PED_GETUP_FOR_TIME", "h,i32->", player, 1200)
        stunt.push(player, vx * 0.6 + dx * 6, vy * 0.6 + dy * 6, 7)
    end
end

function stunt.hit_by(player, threat, x, y)
    local full = stunt.adrenaline >= 1 -- filled by an earlier hit, not by this one
    stunt.hit("car")
    tumble.bounces = math.min(MAX_BOUNCES, tumble.bounces + 1)
    tumble.speed = math.max(tumble.speed, threat.speed)
    tumble.touched[threat.car] = clock
    stunt.launch(player, threat, x, y, full)
end

-- One tick on the floor or in the air: what did you just hit?
function stunt.fly(player, x, y, z, dt)
    local vx, vy, vz = call("ENTITY::GET_ENTITY_VELOCITY", "h,i32->v3", player, -1)
    if vx == nil then
        return
    end
    local speed = math.sqrt(vx * vx + vy * vy + vz * vz)
    tumble.high = call("ENTITY::GET_ENTITY_HEIGHT_ABOVE_GROUND", "h,b->f32", player, false) or 0
    if tumble.high > 1.5 then
        tumble.air = tumble.air + dt
        if tumble.air >= tumble.next_air then
            tumble.next_air = tumble.next_air + 1.0
            stunt.hit("air")
        end
    else
        tumble.air, tumble.next_air = 0.0, 1.0
    end

    for _, car in ipairs(watch_traffic(player, x, y, z)) do
        if call("ENTITY::IS_ENTITY_TOUCHING_ENTITY", "h,h->b", player, car) == true then
            local fresh = clock - (tumble.touched[car] or -10) > 1.0
            tumble.touched[car] = clock
            if fresh then
                tumble.contact = clock
            end
            if fresh and recent[car] ~= nil then
                stunt.hit_by(player, recent[car], x, y)
                return
            elseif fresh and speed > 3 then
                stunt.hit("parked")
            end
        end
    end
    if speed > 3 then
        for _, ped in ipairs(read_nearby("PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", player, -1)) do
            if ped ~= player and tumble.touched[ped] == nil and valid(ped)
                and call("ENTITY::IS_ENTITY_TOUCHING_ENTITY", "h,h->b", player, ped) == true then
                tumble.touched[ped] = clock
                tumble.contact = clock
                stunt.hit("ped")
            end
        end
    end
    -- Losing a lot of speed at once, just after no new car or person: ground or wall.
    local before = tumble.velocity
    tumble.velocity = { vx, vy, vz }
    if before ~= nil and clock - tumble.contact > 0.25 and clock - tumble.slammed > 0.8 then
        local flat = math.sqrt((vx - before[1]) ^ 2 + (vy - before[2]) ^ 2)
        if vz - before[3] > 7 then
            tumble.slammed = clock
            stunt.hit("floor")
        elseif flat > 7 then
            tumble.slammed = clock
            stunt.hit("wall")
        end
    end
    if tumble.kinds.water == nil and call("ENTITY::IS_ENTITY_IN_WATER", "h->b", player) == true then
        stunt.hit("water")
    end
    stunt.steer(player, dt, vx, vy, vz)
end

-- CLAIMS ---------------------------------------------------------------------
local function grade(amount)
    if amount >= 18000 then
        return "ACT OF GOD"
    elseif amount >= 10000 then
        return "HUMAN PINBALL"
    elseif amount >= 6000 then
        return "ORGAN SHUFFLE"
    elseif amount >= 4000 then
        return "MEDICAL MIRACLE"
    elseif amount >= 2500 then
        return "FULL BODY CAST"
    elseif amount >= 1500 then
        return "SERIOUS WHIPLASH"
    elseif amount >= 800 then
        return "MILD WHIPLASH"
    end
    return "HURT FEELINGS"
end

local function same_spot(x, y, z)
    for _, spot in ipairs(spots) do
        if distance(x, y, z, spot.x, spot.y, spot.z) <= SAME_SPOT_RADIUS then
            return true
        end
    end
    return false
end

local function money(amount)
    if amount < 0 then
        return "-" .. money(-amount)
    end
    local digits = string.format("%.0f", math.floor(amount))
    local out = ""
    while #digits > 3 do
        out = "," .. string.sub(digits, -3) .. out
        digits = string.sub(digits, 1, -4)
    end
    return "$" .. digits .. out
end

local function file_claim(crash)
    local mph = crash.speed * 2.237
    local rows = {
        { "Ambulance", RATE_BASE },
        { string.format("Impact at %.0f mph", mph), mph * RATE_SPEED },
        { string.format("Thrown %.1f m", crash.thrown), crash.thrown * RATE_DISTANCE },
        { string.format("Height %.1f m", crash.height), crash.height * RATE_HEIGHT },
        { string.format("Injuries %.0f%%", crash.injury), crash.injury * RATE_INJURY },
        { string.format("On the floor %.1f s", crash.time), crash.time * RATE_TIME },
    }
    local sum = 0
    for _, row in ipairs(rows) do
        row[2] = math.floor(row[2])
        sum = sum + row[2]
    end
    if sum > MAX_PAYOUT then
        table.insert(rows, { "Policy limit", MAX_PAYOUT - sum })
        sum = MAX_PAYOUT
    end
    if crash.multiplier > 1 then
        local bonus = math.floor(sum * (crash.multiplier - 1))
        table.insert(rows, { string.format("Combo x%.2f, %.0f hits", crash.multiplier, crash.hits), bonus })
        sum = sum + bonus
    end

    if clock < frozen_until then
        lawyer(DENIED_LINE, 1.0)
        log("claim denied, still under investigation")
        return
    end

    local added = SUSPICION_PER_CLAIM
    if same_spot(crash.x, crash.y, crash.z) then
        added = added + SUSPICION_SAME_SPOT
    end
    suspicion = suspicion + added
    table.insert(spots, { x = crash.x, y = crash.y, z = crash.z })
    if #spots > 3 then
        table.remove(spots, 1)
    end

    if suspicion >= 100 then
        suspicion = 50
        frozen_until = clock + INVESTIGATION_TIME
        lawyer(CAUGHT_LINE, 1.0)
        lawyer(CLEAR_LINE, INVESTIGATION_TIME)
        log("caught, payouts frozen")
        return
    end

    local record = crash.hits > math.max(1, stunt.best)
    if record then
        stunt.best = crash.hits
        vise.storage.set("best_combo", stunt.best)
    end
    claim_count = claim_count + 1
    receipt = {
        total = sum,
        grade = grade(sum),
        status = "Processing",
        summary = record and string.format("%.0f hits, best combo yet", crash.hits)
            or crash.hits > 1 and string.format("%.0f hits, x%.2f combo", crash.hits, crash.multiplier)
            or string.format("Hit at %.0f mph, thrown %.0f m", mph, crash.thrown),
        shown = clock,
    }
    receipt_until = clock + 7.0
    local bill = {}
    for _, row in ipairs(rows) do
        if row[2] ~= 0 then
            table.insert(bill, row)
        end
    end
    if history[1] ~= nil then
        history[1].rows = nil -- only the latest claim keeps its whole bill
    end
    table.insert(history, 1, { grade = receipt.grade, amount = sum, rows = bill })
    while #history > 5 do
        table.remove(history)
    end
    vise.storage.set("claims", claim_count)
    vise.storage.set("history", history)
    local unpaid = 0
    if pending ~= nil then
        unpaid = pending.amount -- the bank still owes you for the last one
    end
    pending = { amount = sum + unpaid, next_try = clock, tries = 0 }
    if suspicion >= 65 then
        lawyer(WARN_LINE, 3.0)
    elseif crash.hits >= 5 then
        stunt.line = stunt.line % #COMBO_LINES + 1
        lawyer(COMBO_LINES[stunt.line], 3.0)
    else
        line_index = line_index % #PAID_LINES + 1
        lawyer(PAID_LINES[line_index], 3.0)
    end
end

-- Pays through the game's own bank transaction. It is only tried again when the
-- bank answers "not now" (-1), so one claim can never be paid twice.
local function pay()
    if pending == nil or clock < pending.next_try then
        return
    end
    pending.tries = pending.tries + 1
    local paid = call("VISE::_BANK_CREDIT", "i64->i64", pending.amount)
    if paid == -1 and pending.tries < 10 then
        pending.next_try = clock + 1.0
        return
    end
    if paid ~= nil and paid > 0 then
        total = total + paid
        shift_total = shift_total + paid
        best = math.max(best, paid)
        vise.storage.set("total", total)
        vise.storage.set("best", best)
        log("paid " .. money(paid))
        if receipt ~= nil then
            receipt.status = "Paid"
        end
    else
        log("payout failed, the bank answered " .. tostring(paid))
        if receipt ~= nil then
            receipt.status = "Payment failed"
        end
    end
    pending = nil
end

-- MAIN LOOP ------------------------------------------------------------------
local start_index = 0
local function set_shift(on)
    on_shift = on
    tumble = nil
    recent = {}
    last_health = nil
    was_down = true -- being on the floor already is not a new crash
    if on then
        shift_total = 0
        start_index = start_index % #START_LINES + 1
        add_message("me", "Clocking in.")
        lawyer(START_LINES[start_index], 0.8)
    else
        add_message("me", "Done for today.")
        lawyer(shift_total > 0 and "You made " .. money(shift_total) .. " " .. STOP_LINE or EMPTY_LINE, 0.8)
    end
end

local function start_tumble(player, threat, x, y, z, health)
    tumble = {
        x = x,
        y = y,
        z = z,
        from_x = x, -- where this part of the fall began
        from_y = y,
        last = { x, y, z },
        speed = threat.speed,
        started = clock,
        last_down = clock,
        floor = 0.0,
        thrown = 0.0,
        thrown_before = 0.0,
        top = z,
        health = last_health or health or 0,
        lost = 0,
        max_health = call("ENTITY::GET_ENTITY_MAX_HEALTH", "h->i32", player) or 0,
        hits = 1,
        kinds = {},
        touched = { [threat.car] = clock },
        bounces = math.min(1, MAX_BOUNCES),
        bounced = clock,
        slammed = clock - 1, -- the last time you hit the ground or a wall
        contact = clock, -- the last time you met someone or something new
        high = 0.0,
        air = 0.0,
        next_air = 1.0,
        steer = 0.0,
        name = stunt.name("car"),
        name_at = clock,
    }
    local full = stunt.adrenaline >= 1
    stunt.adrenaline = math.min(1, stunt.adrenaline + 0.15)
    log(string.format("hit by a car doing %.1f m/s, %.1f m away", threat.speed, threat.away))
    stunt.launch(player, threat, x, y, full)
end

local function finish_tumble(player)
    local max_health = tumble.max_health
    local injury = 0
    if max_health > 0 then
        injury = math.max(0, math.min(100, tumble.lost / max_health * 100))
    end
    local crash = {
        x = tumble.x,
        y = tumble.y,
        z = tumble.z,
        speed = tumble.speed,
        thrown = tumble.thrown,
        height = math.max(0, tumble.top - tumble.z),
        injury = injury,
        time = math.min(20, tumble.floor),
        hits = tumble.hits,
        multiplier = stunt.multiplier(),
    }
    tumble = nil
    recent = {}
    log(string.format("thrown %.1f m, height %.1f m, injury %.0f%%, floor %.1f s, %.0f hits, x%.2f",
        crash.thrown, crash.height, crash.injury, crash.time, crash.hits, crash.multiplier))
    file_claim(crash)
    if HEAL_AFTER_CLAIM and max_health > 0 then
        call("ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", player, max_health, EMPTY_HANDLE, false, false)
    end
end

-- One tick of a crash. Returns true when it is over.
local function measure_tumble(player, x, y, z, health, down, in_car, dt)
    local last = tumble.last
    if distance(x, y, z, last[1], last[2], last[3]) > 40 then
        tumble = nil -- a teleport or a mission moved you
        log("claim dropped, moved too far")
        return true
    end
    tumble.last = { x, y, z }
    if health ~= nil then
        tumble.lost = tumble.lost + math.max(0, tumble.health - health)
        tumble.health = health
        -- Kept alive between hits, or the second car would always be the last.
        if HEAL_AFTER_CLAIM and down and health > 0 and health < tumble.max_health * 0.6 then
            call("ENTITY::SET_ENTITY_HEALTH", "h,i32,h,b,b->", player, tumble.max_health, EMPTY_HANDLE, false, false)
        end
    end
    tumble.pressed = stunt.bounce_pressed()
    if down then
        if not was_down then -- hit again after standing up: the combo goes on
            tumble.from_x, tumble.from_y = x, y
            tumble.thrown_before = tumble.thrown
            watch_traffic(player, x, y, z)
            local threat = closest_threat()
            if threat ~= nil then
                stunt.hit_by(player, threat, x, y)
            end
        end
        tumble.last_down = clock
        tumble.floor = tumble.floor + dt
        tumble.top = math.max(tumble.top, z)
        tumble.thrown = math.max(tumble.thrown,
            tumble.thrown_before + distance(x, y, 0, tumble.from_x, tumble.from_y, 0))
        stunt.fly(player, x, y, z, dt)
    else
        tumble.velocity = nil
        watch_traffic(player, x, y, z)
    end
    local age = clock - tumble.started
    local window = MAX_COMBO > 1 and COMBO_WINDOW or 0.7
    if in_car or clock - tumble.last_down > window or age > 60 then
        finish_tumble(player)
        return true
    end
    return false
end

-- Missions pause the shift, so its healing and payouts never get in their way.
local function check_mission()
    if clock < mission_check then
        return
    end
    mission_check = clock + 0.5
    local ui = vise.gameui
    if CLAIMS_ON_MISSIONS or type(ui) ~= "table" or type(ui.mission_flag) ~= "function" then
        return
    end
    local ok, flag = pcall(ui.mission_flag)
    local now = ok and flag == true
    if now ~= on_mission then
        on_mission = now
        log(now and "a mission started, claims are paused" or "the mission is over, claims are back")
    end
end

local function play(dt)
    check_mission()
    if vise.input.just_pressed(KEY_SHIFT) then
        set_shift(not on_shift)
    end

    suspicion = math.max(0, suspicion - SUSPICION_DECAY * dt)
    if tumble == nil and stunt.adrenaline < 1 then
        stunt.adrenaline = math.max(0, stunt.adrenaline - 0.01 * dt)
    end
    pay()
    if not on_shift then
        return
    end
    if on_mission then
        tumble = nil
        recent = {}
        last_health = nil
        was_down = true
        return
    end

    local player = call("PLAYER::PLAYER_PED_ID", "->h")
    if not valid(player) then
        return
    end

    if call("ENTITY::IS_ENTITY_DEAD", "h->b", player) == true then
        if tumble ~= nil then
            tumble = nil
            lawyer(DEAD_LINE, 2.0)
            log("claim void, the player died")
        end
        recent = {}
        last_health = nil
        was_down = true
        return
    end

    local x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", player, true)
    if x == nil then
        return
    end
    local health = call("ENTITY::GET_ENTITY_HEALTH", "h->i32", player)
    local down = call("PED::IS_PED_RAGDOLL", "h->b", player) == true

    local in_car = call("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", player, false, true, false) == true
    if tumble ~= nil then
        if measure_tumble(player, x, y, z, health, down, in_car, dt) then
            health = nil
        end
    elseif in_car then
        recent = {}
    else
        watch_traffic(player, x, y, z)
        if down and not was_down then
            local threat = closest_threat()
            if threat ~= nil then
                start_tumble(player, threat, x, y, z, health)
            else
                log("fell over, but no moving car was close: " .. nearest_car(player, x, y, z))
            end
        end
    end

    was_down = down
    last_health = health
end

-- LOOK -----------------------------------------------------------------------
-- Colours are red, green, blue (0-255) and opacity (0-1). Kept dark and strong,
-- because the game brightens them a lot on an HDR screen.
local GLASS = { 24, 23, 34, 0.62 }
local GLASS_SIDE = { 24, 23, 34, 0.6 } -- a second layer that fades out to the right
local WHITE = { 249, 249, 249, 1 }
local SOFT = { 176, 172, 192, 1 }
local PINK = { 236, 84, 158, 1 }
local INK = { 21, 20, 28, 1 }
local LINE = { 255, 255, 255, 0.14 }
local TRACK = { 255, 255, 255, 0.2 }

-- sheet.png holds the letters, the buttons, Lou's round portrait and the app's
-- background. Places are x, y, width, height in its pixels.
local SHEET_WIDTH, SHEET_HEIGHT = 2048, 1024
local SHEET = {
    lou = { 0, 0, 192, 192 },
    cross = { 200, 0, 96, 96 },
    circle = { 300, 0, 96, 96 },
    a = { 400, 0, 96, 96 },
    b = { 500, 0, 96, 96 },
    dpad = { 600, 0, 96, 96 },
    triangle = { 700, 0, 96, 96 },
    y = { 900, 0, 96, 96 },
    x = { 1000, 0, 96, 96 },
    background = { 802, 2, 60, 188 },
}

-- The fonts: face, size, line height, capital height, first row in the sheet,
-- and the width of every letter in tenths of a pixel (from the space on, then
-- the three dots). Letters stand side by side, so the widths give their places.
local FONTS = {
    { "plain", 34, 41, 24, 200, "99 95 112 284 200 266 242 70 146 146 166 219 96 182 86 116 219 109 208 207 227 216 209 193 218 209 89 101 174 231 174 190 339 236 229 264 252 211 204 266 244 90 178 215 182 300 244 270 214 270 218 200 212 242 237 338 248 228 207 108 116 108 229 183 85 184 209 192 210 195 114 210 197 93 91 184 83 308 195 204 210 210 127 167 124 195 185 261 174 181 167 133 102 132 193 213" },
    { "plain", 56, 68, 40, 300, "164 156 184 468 329 438 399 115 240 241 274 361 158 299 142 191 361 180 342 342 374 356 344 318 360 344 147 167 286 380 286 314 559 389 378 435 415 347 335 437 403 149 293 353 300 493 403 445 352 445 360 329 350 399 390 557 408 376 341 178 192 178 377 301 139 302 344 317 346 322 188 346 324 154 150 302 137 507 321 337 346 346 209 274 205 321 305 430 286 298 275 218 167 218 319 351" },
    { "bold", 34, 41, 24, 454, "95 98 124 296 201 282 234 70 152 152 161 208 97 178 91 127 219 113 201 202 222 210 208 187 212 208 94 104 173 226 173 186 341 251 231 257 249 207 201 258 243 92 182 229 183 303 243 266 218 266 223 201 216 241 245 348 256 240 205 118 127 118 237 197 85 180 202 187 203 190 112 203 193 97 95 193 85 300 191 199 203 203 129 166 125 191 189 262 186 189 165 132 101 132 209 239" },
    { "bold", 50, 61, 35, 554, "140 144 183 435 296 414 344 103 223 223 238 306 143 263 134 186 323 166 295 297 327 308 305 275 311 305 138 153 255 333 254 274 501 369 339 378 366 304 296 380 358 135 268 336 268 445 358 390 320 390 328 296 318 354 361 511 377 353 301 174 186 174 348 289 125 264 296 274 299 280 165 299 283 143 139 284 125 441 280 292 299 299 190 244 183 281 278 385 274 278 242 194 149 194 307 351" },
    { "condensed", 36, 44, 26, 694, "68 86 132 159 155 223 161 78 110 110 163 155 78 108 78 151 155 155 155 155 155 155 155 155 155 155 78 78 155 155 155 141 261 155 156 149 157 141 135 152 162 80 106 160 135 204 165 155 150 155 156 145 142 156 148 211 157 153 141 110 151 110 155 119 191" },
    { "condensed", 54, 66, 37, 747, "103 130 198 239 232 334 241 118 165 165 244 232 118 162 118 226 232 232 232 232 232 232 232 232 232 232 118 118 232 232 232 212 392 233 234 223 235 212 202 227 243 120 159 240 202 307 247 232 225 232 234 217 213 233 222 317 235 229 212 165 226 165 232 178 286" },
    { "condensed", 72, 88, 50, 822, "137 173 264 318 310 446 322 157 220 220 325 310 157 216 157 302 310 310 310 310 310 310 310 310 310 310 157 157 310 310 310 283 523 310 312 297 314 283 269 303 324 160 212 320 269 409 329 310 300 310 312 289 284 311 297 423 314 305 282 220 302 220 310 238 382" },
}
local FONT_EDGE = 4 -- empty pixels around each letter

local function read_fonts()
    local fonts = {}
    for _, font in ipairs(FONTS) do
        local face, size, line, cap, y, widths = font[1], font[2], font[3], font[4], font[5], font[6]
        local glyphs = {}
        local x, code = 0, 32
        local last = face == "condensed" and 95 or 126
        for tenths in string.gmatch(widths, "%d+") do
            local width = tonumber(tenths) / 10
            local w, h = math.ceil(width) + FONT_EDGE * 2, line + FONT_EDGE * 2
            if x + w > SHEET_WIDTH then
                x, y = 0, y + h + 1
            end
            for _, value in ipairs({ code <= last and code or 0x2026, x, y, w, h, -FONT_EDGE, width }) do
                table.insert(glyphs, value)
            end
            x, code = x + w + 1, code + 1
        end
        table.insert(fonts, {
            face = face, size = size, line = line, ascent = line, descent = 0,
            pad = FONT_EDGE, cap_top = (line - cap) / 2 + FONT_EDGE, cap = cap, glyphs = glyphs,
        })
    end
    return fonts
end

-- The UI kit asks here for its letters. The game's own font is used when VISE
-- can read it. Some runners hide it, and then the look-alikes in sheet.png are.
local function choose_font()
    local ui = vise.gameui
    if type(ui) == "table" and type(ui.game_atlas) == "function" then
        local ok, atlas, why = pcall(ui.game_atlas)
        if ok and (type(atlas) == "table" or why == "building") then
            return atlas, why
        end
    end
    if pictures.sheet == nil then
        return nil, warned.sheet and "sheet.png is missing" or "building"
    end
    return {
        key = pictures.sheet.key,
        name = pictures.sheet.name,
        hash = vise.joaat(pictures.sheet.name),
        width = SHEET_WIDTH,
        height = SHEET_HEIGHT,
        fonts = read_fonts(),
        shapes = {},
        icons = {},
    }
end
if found_kit and type(Draw.hooks) == "table" then
    Draw.hooks.game_atlas = choose_font
end

-- Everything is laid out once and can be moved and scaled as a whole.
local origin_x, origin_y, zoom = 0, 0, 1

local function rect(x, y, w, h, color)
    Draw.rect(origin_x + x * zoom, origin_y + y * zoom, w * zoom, h * zoom, color)
end

local function rounded(x, y, w, h, radius, color)
    Draw.round_rect(origin_x + x * zoom, origin_y + y * zoom, w * zoom, h * zoom, radius * zoom, color)
end

-- Draws a piece of sheet.png. Returns false if the sheet is not loaded.
local function sheet_image(name, x, y, w, h)
    if pictures.sheet == nil then
        return false
    end
    local s = SHEET[name]
    Draw.image(pictures.sheet, origin_x + x * zoom, origin_y + y * zoom, w * zoom, h * zoom, nil, {
        s[1] / SHEET_WIDTH, s[2] / SHEET_HEIGHT, (s[1] + s[3]) / SHEET_WIDTH, (s[2] + s[4]) / SHEET_HEIGHT,
    })
    return true
end

-- Options: face ("plain", "bold", "condensed"), align, wrap, max_width, measure.
local function words(text, x, y, size, color, options)
    local o = options or {}
    local w, h = Draw.text(text, origin_x + x * zoom, origin_y + y * zoom, {
        size = size * zoom,
        color = color,
        face = o.face,
        align = o.align,
        wrap = o.wrap and o.wrap * zoom,
        max_width = o.max_width and o.max_width * zoom,
        measure = o.measure,
    })
    return w / zoom, h / zoom
end

-- The game's own card: see-through glass, square corners, a white line on top.
local function panel(x, y, w, h)
    rect(x, y, w, h, GLASS)
    Draw.shape("fade_right", origin_x + x * zoom, origin_y + y * zoom, w * zoom, h * zoom, GLASS_SIDE)
    rect(x, y, w, 3, WHITE)
    rect(x, y + 3, w, 1, INK)
end

local function suspicion_words()
    if clock < frozen_until then
        local left = math.ceil(frozen_until - clock)
        return "Investigation", string.format("%.0f:%02.0f", math.floor(left / 60), left % 60),
            (frozen_until - clock) / INVESTIGATION_TIME
    end
    local level = math.min(1, suspicion / 100)
    return "Suspicion", string.format("%.0f%%", level * 100), level
end

local function bar(x, y, w, h, level)
    rect(x, y, w, h, TRACK)
    if level > 0 then
        rect(x, y, w * level, h, PINK)
    end
end

-- BUTTONS --------------------------------------------------------------------
local device = nil -- what the player used last: "pad" or "keyboard"
local pressed_at = {}
local PAD_BUTTONS = {
    "A", "B", "X", "Y", "LB", "RB", "LT", "RT", "DPAD_UP", "DPAD_DOWN", "DPAD_LEFT", "DPAD_RIGHT",
}
local KEYS = { "W", "A", "S", "D", "UP", "DOWN", "LEFT", "RIGHT", "ENTER", "BACKSPACE", "SPACE" }
-- What to press for each action, for each kind of controller.
local PROMPT_NAMES = {
    playstation = { bounce = "cross", accept = "cross", back = "circle", tabs = "dpad", switch = "triangle" },
    xbox = { bounce = "a", accept = "a", back = "b", tabs = "dpad", switch = "y" },
    nintendo = { bounce = "b", accept = "b", back = "a", tabs = "dpad", switch = "x" }, -- same places, other letters
    keyboard = { bounce = "Space", accept = "Enter", back = "Backspace", tabs = "< >" },
}

-- Some runners only say "a controller". An unknown one starts as Xbox, and the
-- app has a button to change it.
local NEXT_STYLE = { xbox = "playstation", playstation = "nintendo", nintendo = "xbox" }
local unknown_pad = vise.storage.get("buttons")
if NEXT_STYLE[unknown_pad or ""] == nil then
    unknown_pad = "xbox"
end

local function any_down(read, names)
    for _, name in ipairs(names) do
        local ok, down = pcall(read, name)
        if ok and down == true then
            return true
        end
    end
    return false
end

-- Follows the player from pad to keyboard and back. Some setups turn keys into
-- pad buttons, so a key wins when both are down.
local function watch_device()
    local input = vise.input
    if any_down(input.is_down, KEYS) then
        device = "keyboard"
        return
    end
    if any_down(input.pad_is_down, PAD_BUTTONS) then
        device = "pad"
        return
    end
    for _, axis in ipairs({ "LX", "LY", "RX", "RY" }) do
        local ok, value = pcall(input.pad_axis, axis)
        if ok and type(value) == "number" and math.abs(value) > 0.4 then
            device = "pad"
        end
    end
end

local function prompt_style()
    if PROMPT_NAMES[PROMPTS] ~= nil then
        return PROMPTS
    end
    local found, connected = pcall(vise.input.pad_connected)
    if device == "keyboard" or (device == nil and found and connected == false) then
        return "keyboard"
    end
    local ok, kind = pcall(vise.input.pad_type)
    if ok and (kind == "dualsense" or kind == "dualshock") then
        return "playstation"
    elseif ok and (kind == "xbox" or kind == "nintendo") then
        return kind
    end
    return unknown_pad, true
end

local function switch_buttons()
    local style, unknown = prompt_style()
    if unknown then
        unknown_pad = NEXT_STYLE[style]
        vise.storage.set("buttons", unknown_pad)
    end
end

-- A prompt like the game's: the words first, then the button. Returns the x
-- where the next one starts.
local function prompt(x, y, action, label)
    local w = words(label, x, y + 5, 30, WHITE, { face = "condensed" })
    x = x + w + 10
    local style = prompt_style()
    local name = PROMPT_NAMES[style][action]
    if style ~= "keyboard" and sheet_image(name, x, y, 42, 42) then
        return x + 42 + 16
    end
    name = string.upper(name)
    local wide = words(name, 0, 0, 26, INK, { face = "condensed", measure = true })
    rounded(x, y + 3, wide + 20, 36, 7, WHITE)
    words(name, x + 10, y + 6, 26, INK, { face = "condensed" })
    return x + wide + 20 + 16
end

-- HUD ------------------------------------------------------------------------
-- Top left, because the game's own cards come in on the right.
-- Low enough to leave the health and stamina bars free.
local HUD_X, HUD_Y, HUD_WIDTH = 56, 150, 372
local fallback_text, fallback_until = nil, 0.0 -- only if the game refuses its own card

local function draw_receipt(x, y)
    local shown = clock - receipt.shown
    local w, h, pad = HUD_WIDTH, 134, 20
    Draw.set_alpha(math.max(0, math.min(1, shown / 0.2, (receipt_until - clock) / 0.4)))
    panel(x, y, w, h)
    -- The total climbs to its final value.
    local sum = receipt.total * math.min(1, shown / 1.2)
    words(receipt.grade, x + pad, y + 15, 38, WHITE, { face = "condensed" })
    words(money(sum), x + w - pad, y + 15, 38, PINK, { face = "condensed", align = "right" })
    words(receipt.summary, x + pad, y + 60, 23, WHITE)
    local label, value, level = suspicion_words()
    words(receipt.status, x + pad, y + 92, 23, SOFT)
    words(label .. " " .. value, x + w - pad, y + 92, 23, SOFT, { align = "right" })
    bar(x, y + h - 5, w, 5, level)
    Draw.set_alpha(1)
end

local function draw_shift(x, y)
    local w, h, pad = HUD_WIDTH, 96, 20
    panel(x, y, w, h)
    if on_mission then
        words("SHIFT PAUSED", x + pad, y + 13, 36, SOFT, { face = "condensed" })
        words("No claims during missions", x + pad, y + 54, 23, SOFT)
        return
    end
    local ready = stunt.adrenaline >= 1
    words(ready and "ADRENALINE FULL" or "ON SHIFT", x + pad, y + 13, 36, ready and PINK or WHITE, { face = "condensed" })
    words(money(shift_total), x + w - pad, y + 13, 36, WHITE, { face = "condensed", align = "right" })
    local label, value, level = suspicion_words()
    words(label, x + pad, y + 54, 23, SOFT)
    words(value, x + w - pad, y + 54, 23, WHITE, { align = "right" })
    bar(x, y + h - 5, w, 5, level)
end

-- While you are flying: the multiplier, what you hit last, and what you can do.
local function draw_combo(x, y)
    local w, h, pad = HUD_WIDTH, 134, 20
    panel(x, y, w, h)
    local fresh = clock - tumble.name_at < 0.35
    local hits = string.format("%.0f HIT%s", tumble.hits, tumble.hits == 1 and "" or "S")
    words(hits, x + pad, y + 15, 38, WHITE, { face = "condensed" })
    words(string.format("X%.2f", stunt.multiplier()), x + w - pad, y + 15, 38, PINK, { face = "condensed", align = "right" })
    words(tumble.name, x + pad, y + 60, 23, fresh and PINK or WHITE, { max_width = w - pad * 2 })
    local standing = clock - tumble.last_down
    if standing > 0.1 then
        words("Get hit again to keep it going", x + pad, y + 92, 23, SOFT)
        bar(x, y + h - 5, w, 5, math.max(0, 1 - standing / COMBO_WINDOW))
        return
    end
    if tumble.high > 1.2 and AIR_STEER > 0 then
        words("Steer with " .. (prompt_style() == "keyboard" and "W A S D" or "the left stick"), x + pad, y + 92, 23, SOFT)
    elseif tumble.bounces > 0 then
        prompt(x + pad, y + 83, "bounce", string.format("BOUNCE X%.0f", tumble.bounces))
    else
        words("Hit a car for another bounce", x + pad, y + 92, 23, SOFT)
    end
    bar(x, y + h - 5, w, 5, stunt.adrenaline)
end

local function draw_hud(phone_is_open)
    origin_x, origin_y, zoom = 0, 0, 1
    if phone_is_open or call("CAMERA::IS_SCREEN_FADED_OUT", "->b") == true then
        return
    end
    if tumble ~= nil then
        draw_combo(HUD_X, HUD_Y)
    elseif receipt ~= nil and clock < receipt_until then
        draw_receipt(HUD_X, HUD_Y)
    elseif on_shift then
        draw_shift(HUD_X, HUD_Y)
    end
    if fallback_text ~= nil and clock < fallback_until then
        local x, y = Draw.width() - 56 - 500, 260
        panel(x, y, 500, 132)
        words(string.upper(LAWYER), x + 348, y + 14, 34, WHITE, { face = "condensed", align = "right" })
        words(fallback_text, x + 20, y + 54, 25, WHITE, { wrap = 335 })
        sheet_image("lou", x + 376, y + 14, 104, 104)
    end
end

-- TEXTS ----------------------------------------------------------------------
local function game_ui()
    local ui = vise.gameui
    if type(ui) ~= "table" or type(ui.phone) ~= "table" then
        return nil
    end
    local ok, ready = pcall(ui.available)
    if ok and ready == true then
        return ui
    end
    return nil
end

-- Shows a text as the game's own message card, with Lou's picture.
local function announce(text)
    if TEXT_SOUND then
        pcall(vise.audio.play, ASSETS .. "ping.wav")
    end
    if app ~= nil then
        return -- you are already looking at the chat
    end
    local ui = game_ui()
    if ui ~= nil then
        local ok, id, why = pcall(ui.notice, "card", LAWYER, text, pictures.lou and pictures.lou.key, 6)
        if ok and type(id) == "number" then
            return
        end
        if not warned.card then
            warned.card = true
            log("the game refused its message card: " .. tostring(ok and why or id))
        end
    end
    fallback_text = text
    fallback_until = clock + 6.0
end

local function deliver_texts()
    for i, message in ipairs(texts) do
        if clock >= message.at then
            table.remove(texts, i)
            add_message("lou", message.text)
            announce(message.text)
            return -- one at a time
        end
    end
end

-- PHONE APP ------------------------------------------------------------------
local APP_NAME = "SueMe"
local APP_WIDTH, APP_HEIGHT = 618, 1080 -- the layout of the phone's screen
local SCREEN_WIDTH, SCREEN_HEIGHT = 690, 1206 -- its size in pixels
local tile = nil -- the app's number on the phone's home screen
local setup_at = 0.0
local screen = nil -- our picture on the phone, and what was there before
local block_until = 0.0
local launch_until = 0.0 -- the app was picked while its last screen was still closing

-- Buttons the phone and the player react to. Taken from the game while our app
-- is open, so scrolling the chat does not also move the phone's own menu.
local BLOCKED = {
    0x911CB09E, 0x0DC15ADD, 0x6319DB71, 0x4403F97F, 0xB1DA5574, 0x05CA7C52,
    0xAD7FCC5B, 0x1AF81D9E, 0xA65EBAB4, 0x65F9EC5B, 0x82A9B758, 0xDEB34313,
    0x43DBF61F, 0x37933367, 0xC7B5340A, 0x308588E6, 0x22A3B800, 0x156F7119,
    0xD596CFB0, 0x771D6E13, 0x7C0162C0, 0x4CF871D0,
}

local function pressed(key, button)
    local ok, down = pcall(vise.input.just_pressed, key)
    if not (ok and down) then
        ok, down = pcall(vise.input.pad_just_pressed, button)
    end
    if not (ok and down) then
        return false
    end
    -- Some setups turn a key into a button press as well: count it once.
    if clock - (pressed_at[button] or -1) < 0.15 then
        return false
    end
    pressed_at[button] = clock
    return true
end

-- Loads the pictures and puts the app on the phone. Tried again until it works.
local function set_up()
    if clock < setup_at then
        return
    end
    setup_at = clock + 5.0
    local ui = game_ui()
    if ui == nil then
        return
    end
    for _, name in ipairs({ "lou", "app", "sheet" }) do
        if pictures[name] == nil then
            local texture = "crash_for_cash_" .. name
            local ok, key, why = pcall(ui.picture_load, ASSETS .. name .. ".png", texture)
            if ok and type(key) == "string" then
                pictures[name] = { key = key, name = texture }
            elseif not warned[name] then
                warned[name] = true
                log(name .. ".png not loaded: " .. tostring(ok and why or key))
            end
        end
    end
    if tile == nil and pictures.app ~= nil then
        local ok, id, why = pcall(ui.phone.app_add, "crash_for_cash", APP_NAME, pictures.app.key)
        if ok and type(id) == "number" then
            tile = id
            log("the " .. APP_NAME .. " app is on the phone")
        elseif not warned.tile then
            warned.tile = true
            log("the app is not on the phone yet: " .. tostring(ok and why or id))
        end
    end
end

local function draw_chat()
    -- Newest at the bottom. Drawing stops at the top of the list.
    local bottom = 960
    local letters = 0
    for i = #thread - app.scroll, 1, -1 do
        local message = thread[i]
        letters = letters + #message.text
        if letters > 210 and i < #thread - app.scroll then
            break -- the game only draws so many letters at once
        end
        local w, h = words(message.text, 0, 0, 30, WHITE, { wrap = 400, measure = true })
        local top = bottom - h - 28
        if top < 268 then
            break
        end
        if message.from == "me" then
            local x = APP_WIDTH - 28 - w - 44
            rounded(x, top, w + 44, h + 28, 26, PINK)
            words(message.text, x + 22, top + 14, 30, WHITE, { wrap = 400 })
        else
            rounded(28, top, w + 44, h + 28, 26, { 52, 47, 74, 1 })
            words(message.text, 50, top + 14, 30, WHITE, { wrap = 400 })
        end
        bottom = top - 14
    end
end

local function draw_claims()
    words("Total earned", 32, 266, 24, SOFT)
    words(money(total), 32, 292, 56, PINK, { face = "condensed" })
    words("Best claim", APP_WIDTH - 32, 266, 24, SOFT, { align = "right" })
    words(money(best), APP_WIDTH - 32, 292, 56, WHITE, { face = "condensed", align = "right" })
    local label, value, level = suspicion_words()
    words(label, 32, 374, 24, SOFT)
    words(value, APP_WIDTH - 32, 374, 24, WHITE, { align = "right" })
    bar(32, 410, APP_WIDTH - 64, 8, level)

    if #history == 0 then
        words("Nothing yet. Go find a car.", 32, 456, 28, SOFT)
        return
    end
    -- The last claim with its whole bill, then the ones before it.
    local y, first = 446, 1
    local latest = history[1]
    if type(latest.rows) == "table" then
        words(latest.grade, 32, y, 38, WHITE, { face = "condensed" })
        words(money(latest.amount), APP_WIDTH - 32, y, 38, PINK, { face = "condensed", align = "right" })
        y = y + 54
        for _, row in ipairs(latest.rows) do
            words(row[1], 32, y, 25, SOFT)
            words(money(row[2]), APP_WIDTH - 32, y, 25, WHITE, { align = "right" })
            y = y + 36
        end
        y = y + 16
        first = 2
    end
    for i = first, math.min(#history, first + 2) do
        local claim = history[i]
        if y + 58 > 975 then
            break
        end
        rect(32, y, APP_WIDTH - 64, 2, LINE)
        words(claim.grade, 32, y + 14, 30, WHITE, { face = "condensed" })
        words(money(claim.amount), APP_WIDTH - 32, y + 14, 30, WHITE, { face = "condensed", align = "right" })
        y = y + 60
    end
end

local function draw_app()
    if not sheet_image("background", 0, 0, APP_WIDTH, APP_HEIGHT) then
        rect(0, 0, APP_WIDTH, APP_HEIGHT, { 23, 21, 38, 1 })
    end
    -- The phone's own top line: the time in the game, and the app's name.
    local hour = call("CLOCK::GET_CLOCK_HOURS", "->i32") or 0
    local minute = call("CLOCK::GET_CLOCK_MINUTES", "->i32") or 0
    local twelve = hour % 12 == 0 and 12 or hour % 12
    words(string.format("%.0f:%02.0f %s", twelve, minute, hour < 12 and "am" or "pm"), 32, 24, 28, WHITE)
    words(APP_NAME, APP_WIDTH - 32, 24, 28, WHITE, { face = "bold", align = "right" })

    sheet_image("lou", 32, 78, 92, 92)
    words(LAWYER, 144, 78, 42, WHITE, { face = "bold" })
    words(clock < frozen_until and "Pretending not to know you" or "Attorney at law, mostly", 144, 130, 25, SOFT)

    local half = APP_WIDTH / 2
    words("MESSAGES", half / 2, 196, 34, app.tab == 1 and WHITE or SOFT, { face = "condensed", align = "center" })
    words("CLAIMS", half * 1.5, 196, 34, app.tab == 2 and WHITE or SOFT, { face = "condensed", align = "center" })
    rect(0, 242, APP_WIDTH, 2, LINE)
    rect(app.tab == 1 and 0 or half, 240, half, 4, PINK)

    if app.tab == 1 then
        draw_chat()
    else
        draw_claims()
    end

    rect(0, 986, APP_WIDTH, 94, { 13, 12, 20, 1 })
    local x = prompt(28, 1010, "accept", on_shift and "END SHIFT" or "START SHIFT")
    x = prompt(x, 1010, "back", "CLOSE")
    x = prompt(x, 1010, "tabs", "TABS")
    local _, unknown = prompt_style()
    if unknown then
        prompt(x, 1010, "switch", "ICONS")
    end
end

-- The phone in the player's hand.
local function find_handset()
    local player = call("PLAYER::PLAYER_PED_ID", "->h")
    if not valid(player) then
        return nil
    end
    local model = call("MOBILE::_GET_MOBILE_PHONE_MODEL_FOR_PED", "h->u32", player)
    if model == nil or model == 0 then
        return nil
    end
    for _, hand in ipairs({ "RIGHT", "LEFT" }) do
        local held = call("ENTITY::_GET_ENTITY_ATTACHED_TO_PED_" .. hand .. "_HAND", "h->h", player)
        if valid(held) and call("ENTITY::GET_ENTITY_MODEL", "h->u32", held) == model then
            return held
        end
    end
    return nil
end

local function screen_on(handset)
    return call("HUD::_GET_ENTITY_RENDER_TARGET_ID", "h,i32->i32", handset, 0)
end

local function put_screen(handset, id)
    return call("GRAPHICS::_UPDATE_RENDER_TARGET_ON_ENTITY", "h,i32,i32->i32", handset, 0, id)
end

-- Keeps our screen on the phone. The game does not always report our screen
-- back even while it is showing, so its answer never closes the app: when it
-- names another screen, ours is simply put on again.
local function hold_screen(handset)
    local now = screen_on(handset)
    if now ~= nil and now > 0 and now ~= screen.id then
        screen.original = now
    end
    if screen.handset ~= handset then
        screen.handset = handset
        screen.put_at = clock
        put_screen(handset, screen.id)
        log(string.format("the app is on the phone's screen (ours is %s, the phone had %s)",
            tostring(screen.id), tostring(now)))
    elseif now ~= screen.id then
        put_screen(handset, screen.id)
    end
    if not screen.reported and clock - screen.put_at > 1.0 then
        screen.reported = true
        log("one second later the phone reports screen " .. tostring(now))
    end
end

-- Gives the phone its own screen back, waits for the game to use it, and only
-- then frees ours. Called every tick until it is done.
local function return_screen()
    if screen.original ~= nil and valid(screen.handset) then
        local now = screen_on(screen.handset)
        if screen.asked == nil then
            screen.asked = clock
            if now == nil or now <= 0 or now == screen.id or now == screen.original then
                put_screen(screen.handset, screen.original)
            end
            return
        end
        if now == screen.id then
            if clock - screen.asked > 3.0 then
                log("the phone kept our screen, so it was not freed")
                screen = nil
            end
            return
        end
    end
    if screen.free_at == nil then
        screen.free_at = clock + 0.5 -- the game draws a little behind us
    elseif clock >= screen.free_at then
        call("GRAPHICS::_DEALLOCATE_RENDER_TARGET", "i32->", screen.id)
        screen = nil
    end
end

local function close_app(reason)
    if app == nil then
        return
    end
    app = nil
    block_until = clock + 0.3
    if screen ~= nil then
        screen.returning = true
    end
    local ui = game_ui()
    if ui ~= nil and tile ~= nil then
        pcall(ui.phone.overlay_set, tile, false)
    end
    log("app closed: " .. reason)
end

local function open_app(ui)
    app = { tab = 1, scroll = 0, opened = clock, held = clock, beside = not APP_ON_HANDSET }
    pcall(ui.phone.overlay_set, tile, true, APP_NAME)
    local ok, kind = pcall(vise.input.pad_type)
    log("app opened, controller: " .. tostring(ok and kind or "unknown") .. ", prompts: " .. prompt_style())
end

local function show_beside(reason)
    app.beside = true
    log("showing the app beside the phone: " .. reason)
end

-- Draws the app on the phone itself. Only if the game has no phone or no screen
-- to draw on is it shown at the side, and the next time it tries again.
local function show_app(width, height)
    if app.beside then
        zoom = 0.8
        origin_x, origin_y = Draw.width() - 56 - APP_WIDTH * zoom, 60
        draw_app()
        return
    end

    local handset = find_handset()
    if handset ~= nil then
        app.held = clock
    elseif clock - app.held > 2.0 then
        -- The phone may leave the hand for a moment, so it gets two seconds.
        if screen == nil then
            show_beside("no phone in the player's hand")
        else
            close_app("the phone left the player's hand")
        end
        return
    end
    if screen == nil then
        if handset == nil then
            return
        end
        local id = call("GRAPHICS::_ALLOCATE_RENDER_TARGET", "i32,i32,i32,b->i32", SCREEN_WIDTH, SCREEN_HEIGHT, 28, false)
        if id == nil or id <= 0 then
            show_beside("no screen to draw on")
            return
        end
        screen = { id = id, frames = 0 }
    end
    -- Our screen is drawn a few times first, so the phone never shows it empty.
    if handset ~= nil and screen.frames >= 3 then
        hold_screen(handset)
    end

    local normal = call("HUD::GET_DEFAULT_SCRIPT_RENDERTARGET_RENDER_ID", "->i32")
    if normal == nil then
        close_app("the game's own screen was not found")
        return
    end
    origin_x, origin_y, zoom = 0, 0, 1
    Draw.set_screen(SCREEN_WIDTH, SCREEN_HEIGHT)
    call("HUD::SET_TEXT_RENDER_ID", "i32->", screen.id)
    local ok, why = pcall(draw_app)
    call("HUD::SET_TEXT_RENDER_ID", "i32->", normal) -- always back to the normal screen
    Draw.set_screen(width, height)
    screen.frames = screen.frames + 1
    if not ok then
        error(why, 0)
    end
end

local function run_app()
    local ui = game_ui()
    if ui == nil then
        close_app("the game's phone is not available")
        return
    end
    if tile ~= nil then
        -- Always read, so an old press cannot open the app later.
        local ok, hit, why = pcall(ui.phone.app_poll, tile)
        if ok and type(hit) == "number" and hit > 0 then
            launch_until = clock + 1.5
        elseif ok and why == "not_found" then
            tile = nil -- a save was loaded: put it back
        end
    end
    if app == nil and screen == nil and clock < launch_until and ui.phone.is_open() then
        launch_until = 0
        open_app(ui)
    end
    if app ~= nil and not ui.phone.is_open() then
        close_app("the phone was put away")
    end
    if app ~= nil or clock < block_until then
        for _, control in ipairs(BLOCKED) do
            call("PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, control, false)
        end
    end
    if app == nil then
        return
    end
    -- Buttons are read from the start, but the press that opened the app does
    -- not count as a press inside it.
    local back, accept = pressed("BACKSPACE", "B"), pressed("ENTER", "A")
    if clock - app.opened < 0.3 then
        return
    end
    if back then
        close_app("closed by the player")
    elseif accept then
        app.tab = 1
        set_shift(not on_shift)
    elseif pressed("TAB", "Y") then
        switch_buttons()
    elseif pressed("LEFT", "DPAD_LEFT") then
        app.tab = 1
    elseif pressed("RIGHT", "DPAD_RIGHT") then
        app.tab = 2
    elseif pressed("UP", "DPAD_UP") then
        app.scroll = math.max(0, math.min(app.scroll + 1, #thread - 1))
    elseif pressed("DOWN", "DPAD_DOWN") then
        app.scroll = math.max(0, app.scroll - 1)
    end
end

-- Starts or ends a shift from the controller. It is a hold, because the game uses
-- the same buttons one at a time. Inside the app the buttons keep their own jobs.
local combo_time = 0.0
local combo_used = false -- one hold counts once
local function watch_combo(dt)
    local held = #PAD_SHIFT > 0 and app == nil
    for _, button in ipairs(PAD_SHIFT) do
        held = held and any_down(vise.input.pad_is_down, { button })
    end
    if not held then
        combo_time = 0.0
        combo_used = false
        return
    end
    combo_time = combo_time + dt
    if combo_time >= PAD_HOLD and not combo_used then
        combo_used = true
        set_shift(not on_shift)
    end
end

-- EVERY TICK -----------------------------------------------------------------
local size_at = 0.0
local width, height = 1920, 1080

local function read_screen_size()
    if clock < size_at then
        return
    end
    size_at = clock + 2.0
    local w, h = buffer.create(8), buffer.create(8)
    local ok = pcall(vise.native.call, "GRAPHICS::GET_ACTUAL_SCREEN_RESOLUTION", "buf,buf->", w, h)
    if ok then
        local wide, high = buffer.readu32(w, 0), buffer.readu32(h, 0)
        if wide >= 320 and wide <= 16384 and high >= 200 and high <= 16384 then
            width, height = wide, high
        end
    end
    Draw.set_screen(width, height)
end

-- Runs one part of the mod. A mistake in the visuals must never stop payouts.
local function guarded(name, work, ...)
    local ok, why = pcall(work, ...)
    if not ok and not warned[name] then
        warned[name] = true
        log(name .. " stopped with an error: " .. tostring(why))
    end
    return ok
end

vise.on_tick(function(dt)
    clock = clock + dt
    if not vise.native.available() then
        return
    end
    guarded("the shift", play, dt)
    guarded("setup", set_up)
    guarded("the controller", watch_device)
    guarded("the button combo", watch_combo, dt)
    guarded("texts", deliver_texts)
    if not guarded("the app", run_app) then
        close_app("error")
    end
    if screen ~= nil and screen.returning then
        guarded("the phone screen", return_screen)
    end
    if not found_kit then
        return
    end
    guarded("the screen size", read_screen_size)
    Draw.begin_frame(dt)
    if app ~= nil then
        if not guarded("the app screen", show_app, width, height) then
            close_app("error")
        end
    else
        local ui = game_ui()
        guarded("the display", draw_hud, ui ~= nil and ui.phone.is_open() == true)
    end
    Draw.end_frame()
end)

vise.on_unload(function(reason)
    if screen ~= nil and screen.original ~= nil and valid(screen.handset) then
        put_screen(screen.handset, screen.original)
    end
    if reason ~= "shutdown" and type(vise.gameui) == "table" then
        if tile ~= nil then
            pcall(vise.gameui.phone.app_remove, tile)
        end
        for _, picture in pairs(pictures) do
            pcall(vise.gameui.picture_release, picture.key)
        end
    end
end)

if #thread == 0 then
    add_message("lou", WELCOME_LINE)
end
if not found_kit then
    log("VISE's UI kit was not found in scripts/lib, so nothing is drawn: " .. tostring(Draw))
end
log("version " .. VERSION .. " ready, press " .. KEY_SHIFT .. (#PAD_SHIFT > 0 and " or hold " .. table.concat(PAD_SHIFT, " + ") or "") .. " to start a shift")
