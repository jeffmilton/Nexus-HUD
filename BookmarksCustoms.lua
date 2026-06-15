---widget--custom15.lua
---SAGA Autopilot v1.3.5  --  NEXUS WidgetsPlusPlus custom widget
---
---WHAT IS THIS FILE?
---  The main flight-computer and HUD for the NEXUS suite.  This single file
---  contains the complete SAGA autopilot (route planning, flight modes, PID
---  controllers), the heads-up display renderer, and all supporting utilities.
---  It is the largest and most complex file in the package (~11 600 lines).
---
---HIGH-LEVEL ARCHITECTURE
---  WidgetsPlusPlusCustom  -- outer shell; NEXUS calls new(), onUpdate(),
---                            SVG_Update(), onActionStart/Stop(), saveData().
---  onSystemUpdate()       -- master per-tick dispatcher (constructs data
---                            snapshot, calls HUD, NAV, then onTimerAPU).
---  onTimerAPU()           -- full AP state machine: braking, mode transitions,
---                            AGG/shield/warp management, arrival detection.
---  AutoPilot (IIFE)       -- object holding AP state; planRoute(), setTarget(),
---                            toggleState(), onPointReached().
---  Config (IIFE)          -- load/save user settings to/from databank.
---  RouteDatabase (IIFE)   -- load/save named routes from/to databank.
---  HUD (IIFE)             -- SVG screen renderer; menu system; widget layout.
---  Navigator (NAV)        -- DU built-in global; owns axisCommandManager which
---                            translates flight commands to engine output.
---
---CHANGES IN THIS BUILD (vs upstream SAGA 1.3.5)
---  1. AGG altitude hands-off: the autopilot no longer calls
---       links.antigrav.setTargetAltitude() during flight.  The pilot's
---       manually set AGG altitude (/aggAlt or HUD slider) is preserved.
---  2. Space /goto stop distance: spacePointOffset raised from 2 000 m to
---       5 000 m so the craft stops 5 km from any space coordinate target.
---  3. Surface level-before-takeoff: when initTurn is active the telemeter
---       raycast is used to confirm the craft is physically on the ground
---       (distance <= 50 m).  Only then are engines held at zero throttle
---       until pitch AND roll are within ±5 degrees of level.
---       If no telemeter is linked the level-wait is skipped entirely so an
---       airborne craft always flies immediately on AP engage.
---       IMPORTANT: altitude thresholds are NOT used as a fallback -- planets
---       like Thades have surfaceMaxAltitude ~13,690 m which would falsely
---       trap an airborne craft in the level-wait on a mid-air AP restart.
---  4. Telemeter auto-discovery: scanLinks() now detects TelemeterUnit slots
---       and stores them in links.telemeter for use by fix 3.
---  5. Comprehensive comments added throughout for new contributors.
---
---EXPORT PARAMETERS (user-tunable at the top of the file)
---  maxPitch, maxRoll, wingStallAngle, pitchSpeedFactor, yawSpeedFactor,
---  rollSpeedFactor, torqueFactor, brakeSpeedFactor, brakeFlatFactor,
---  autoRollFactor, turnAssistFactor, spacePointOffset (now 5000),
---  hoverHeight, maxSpaceSpeed, throttleBurnProtection, shieldManage,
---  autoAGGAdjust (now effectively ignored -- see change 1), spaceCapableOverride.
---
---DEPENDENCIES
---  Linked elements: CoreUnit (required), Databank x1-2 (required for
---    config/routes), AntiGravityGenerator, WarpDrive, ShieldGenerator,
---    Telemeter (optional but recommended for safe takeoff).
---  DU globals: construct, unit, system, player, Navigator, axisCommandId,
---    axisCommandType, utils, vec3, vector, pid, Kinematic.
---
---RELATED FILES IN THIS PACKAGE
---  AutopilotRoutes.lua    -- saved multi-waypoint routes
---  BookmarksPOI.lua       -- community points of interest
---  BookmarksCustoms.lua   -- player personal bookmarks
---  widget--custom1.lua    -- Solar System map widget
---  widget--custom2.lua    -- AR Damage overlay widget
---  widget--custom3.lua    -- Traveler+ bookmark/route browser
---  widget--custom4-11,14  -- additional HUD panel slots
---  NEXUS.conf             -- NEXUS framework configuration & colour palette
---  script for FuelTanks on Programming Boards.json
---                         -- standalone fuel-tank monitor for programming boards

--widget--custom15.lua SAGA Autopilot v1.3.5

--NEXUS windows colors variables:
--------------------------------------
--P.MS.TC.value  = TITLE_COLOR
--P.MS.TCA.value = TITLE_COLOR_A
--P.MS.TTC.value = TITLE_TEXT_COLOR
--P.MS.WC.value  = WN_COLOR
--P.MS.WCA.value = WN_COLOR_A
--P.MS.WTC.value = WN_TEXT_COLOR
--P.MS.BC.value  = BUTTON_COLOR
--P.MS.BBC.value = BUTTON_BORDER_COLOR
--P.MS.BCA.value = BUTTON_COLOR_A
--P.MS.BTC.value = BUTTON_TEXT_COLOR
--P.MS.wTC.value = WIDGET_TEXT_COLOR
--P.MS.wAC.value = WIDGET_ANIM_COLOR
--P.MS.WFC.value = WIDGET_FIXED_COLOR

--NEXUS updated variables:
-------------------------------
--currentTime = num
--inSpace = <10% atmosphere, inAtmo = >0.00001
--xSpeedKPH = num km/h
--ySpeedKPH = num km/h
--zSpeedKPH = num km/h
--xyzSpeedKPH = num km/h
--velMag = num m/s
--Az = drift rot angle in deg
--Ax = drift pitch angle in deg
--Ax0 = pitch angle in deg
--Ay0 = roll angle in deg
--ThrottlePos = num
--MM = string ("CRUISE" / "TRAVEL" / "PARKING" / "DRONE")
--closestPlanetIndex = num (planet index for Helios library)
--atmofueltank = JSON
--spacefueltank = JSON
--rocketfueltank = JSON
--fueltanks = table (all fueltanks JSON data)
--fueltanks_size = num (total number of fuel tanks)

--NEXUS keybind variables:
-------------------------------
--CLICK = bool
--CTRL = bool
--ALT = bool
--SHIFT = bool
--mwCLICK = bool
--GEAR = bool
--pitchInput = num (-1 / 0 / 1)
--rollInput = num (-1 / 0 / 1)
--yawInput = num (-1 / 0 / 1)
--brakeInput = num (-1 / 0 / 1)
--strafeInput = num (-1 / 0 / 1)
--upInput = num (-1 / 0 / 1)
--forwardInput = num (-1 / 0 / 1)
--boosterInput = num (-1 / 0 / 1)

---@diagnostic disable: undefined-global
---@diagnostic disable: unnecessary-if
---@diagnostic disable: need-check-nil, undefined-field, inject-field, assign-type-mismatch, param-type-not-match, missing-parameter, redundant-parameter, await-in-sync, global-in-non-module

local widget_font = "Play"
local utils = require("cpml/utils")

local LocalRoutesRaw = {}
do
    local function tp(message)
        --if type(message) == 'string' and string.find(message, "no file '" .. widgetsFolder .. ".widget--custom", 1, true) then return end
        pd(message)
    end

    local function pRequire(libName)
        return xpcall(require, tp, libName)
    end

    local fileName = widgetsFolder .. ".AutopilotRoutes"
    local ok, result = pRequire(fileName)
    if ok and type(result) == 'table' then
        LocalRoutesRaw = result
    end
end
WidgetsPlusPlusCustom = {}
WidgetsPlusPlusCustom.__index = WidgetsPlusPlusCustom

-- Construct the SAGA Autopilot widget instance.
-- Called once by NEXUS at startup. Stores all linked hardware references, initialises
-- the HUD layout, loads config and saved routes from the databank, and starts the NAV system.
function WidgetsPlusPlusCustom.new(core, unit, DB, antigrav, warpdrive, shield, switch, player, telemeter)
    local self = setmetatable({}, WidgetsPlusPlusCustom)
    self.core = core
    self.unit = unit
    self.DB = DB
    self.antigrav = antigrav
    self.warpdrive = warpdrive
    self.shield = shield
    self.switch = switch
    self.player = player
    self.telemeter = telemeter

    self.buttons = {} -- list of buttons to be implemented in widget
    
    self.width = DUSystem.getScreenWidth()
    self.height = DUSystem.getScreenHeight()
    self.vFov = DUSystem.getCameraVerticalFov()
    self.hFov = DUSystem.getCameraHorizontalFov()
    self.name = 'Saga AUTOPILOT--' -- name of the widget
    self.SVGSize = {x=400,y=300} --{x=self.width,y=self.height} -- size of the window to fit the svg, in pixels
    self.pos = {x=0, y=0}
    self.class = 'widgets'  --class = "widgets" (only svg)/ class = "widgetnopadding" (NEXUS widget style)
    self.draggable = true  --allow widget to be dragged
    self.fixed = true  --prevent widget from going over others
    self.scalable = true
    self.scale = 1.5
    self.title = nil
    self.enabled = false

    --HUD:init()
    onUnitStart(DUSystem, unit, DUConstruct, DULibrary, player)

    return self
end

-- Return the {x,y} pixel dimensions of this widget's SVG viewport.
function WidgetsPlusPlusCustom.getSize(self) --returns the svg size
    return self.SVGSize
end

-- Return the internal widget name used by NEXUS for identification.
function WidgetsPlusPlusCustom.getName(self) --returns the widget name
    return self.name
end

-- Return the title bar text (nil = no title bar).
function WidgetsPlusPlusCustom.getTitle(self) --returns the widget name
    return self.title
end

-- Return the {x,y} default screen position in pixels.
function WidgetsPlusPlusCustom.getPos(self) --returns the widget name
    return self.pos
end

-- Return the current buttons table so NEXUS can register click regions.
function WidgetsPlusPlusCustom.getButtons(self) --returns buttons list
    return self.buttons
end

function WidgetsPlusPlusCustom.flushOverRide(self) --replace the flush thrust
    --if AutoPilot.enabled or gCache.followMode or gCache.orbitalHold then
    --    AutoPilotFlight = true
    --    applyShipInputs()
    --else
    --    AutoPilotFlight = false
    --end
    return nil
end

function WidgetsPlusPlusCustom.onUpdate(self) --triggered onUpdate
    onSystemUpdate()
    return nil
end

-- function WidgetsPlusPlusCustom.loadData(self)
-- end

function WidgetsPlusPlusCustom.saveData(self)
    Config:save()
    return nil
end

-- Force a rebuild of the static CSS/SVG layer (window chrome, colour palette).
-- Called when the pilot changes a colour or scale setting in the config menu.
function WidgetsPlusPlusCustom.refreshStatic(self)
    HUD.refreshStaticCss()
    return nil
end

-- Called by NEXUS when the pilot opens the AP widget window (W key).
-- Used to rebuild menu state and ensure the display is up to date.
function WidgetsPlusPlusCustom.onWOpen(self)
    -- called from main script when w_open==true
    self.enabled = true
    blockArrows = HUD.Config.mainMenuVisible and MenuSystem.config.otherArrows==false
    --DUSystem.print("SAGA Autopilot Enabled")
    return nil
end

function WidgetsPlusPlusCustom.onWClose(self)
    -- called from main script when w_open==false
    self.enabled = false
    --DUSystem.print("SAGA Autopilot Disabled")
    blockArrows = false
    return nil
end

function WidgetsPlusPlusCustom.onWScale(self,scale)
    -- called from main script when 
    --DUSystem.print("SAGA Autopilot Scale: "..scale)
    self.scale = utils.clamp(utils.round(scale,0.1),0.3,3)
    Config:setValue(configDatabankMap.hudScale, self.scale, true)
    return self.scale
end

-- Route key-press events: pitch/roll/yaw, brakes, option keys, mouse clicks.
-- All inputs are forwarded to the global axis table which applyShipInputs() reads.
function WidgetsPlusPlusCustom.onActionStart(self, action)
    --DUSystem.print(action.." pressed")
    local otherArrows = MenuSystem.config.otherArrows
    blockArrows = HUD.Config.mainMenuVisible and not otherArrows and self.enabled

    if action == 'straferight' then
        inputs.right = true
        if not otherArrows then inputs.arrowRight = true end
    elseif action == 'strafeleft' then
        inputs.left = true
        if not otherArrows then inputs.arrowLeft = true end
    elseif action == 'up' then
        inputs.up = true
        if not otherArrows then inputs.arrowUp = true end
    elseif action == 'down' then
        inputs.down = true
        if not otherArrows then inputs.arrowDown = true end
    elseif action == 'lshift' then
        inputs.shift = true
    elseif action == 'lalt' then
        inputs.alt = true
    elseif action == 'brake' then
        local autoPilot = AutoPilot
        inputs.brake = 1
        inputs.manualBrake = true
        if AutoPilot.enabled then AutoPilot:toggleState(false) end
    elseif action == 'gear' then
        if AutoPilot.enabled then AutoPilot:toggleState(false) end
        --AutoPilot:toggleLandingMode()
        --if AutoPilot.landingMode ~= autoLand then AutoPilot:toggleLandingMode(autoLand) end
    elseif action == 'forward' then
        inputs.pitch = inputs.pitch - 1
    elseif action == 'backward' then
        inputs.pitch = inputs.pitch + 1
    elseif action == 'left' then
        inputs.roll = inputs.roll - 1
    elseif action == 'right' then
        inputs.roll = inputs.roll + 1
    elseif action == 'yawleft' then
        inputs.yaw = inputs.yaw + 1
    elseif action == 'yawright' then
        inputs.yaw = inputs.yaw - 1
    elseif action == 'groundaltitudeup' then
    elseif action == 'groundaltitudedown' then
    elseif action == 'speedup' then
    elseif action == 'speeddown' then
    elseif action == 'option2' then
        if inputs.shift then
            HUD.toggleMainMenu()
        else
            AutoPilot:toggleState()
        end    
    elseif action == 'option9' then
        if inputs.shift then
            HUD.Config.instructionsMenuVisible = not HUD.Config.instructionsMenuVisible
        end
    elseif action == 'option16' then
        inputs.arrowLeft = true
        if not otherArrows then inputs.left = true end
    elseif action == 'option17' then
        inputs.arrowRight = true
        if not otherArrows then inputs.right = true end
    elseif action == 'option18' then
        inputs.arrowUp = true
        if not otherArrows then inputs.up = true end
    elseif action == 'option19' then
        inputs.arrowDown = true
        if not otherArrows then inputs.down = true end
    end 
end
-- Clear the corresponding axis entry when the key is released.
function WidgetsPlusPlusCustom.onActionStop(self, action)
    --DUSystem.print(action.." released")
    local otherArrows = MenuSystem.config.otherArrows
    if action == 'straferight' then
        inputs.right = false
        if not otherArrows then inputs.arrowRight = false end
    elseif action == 'strafeleft' then
        inputs.left = false
        if not otherArrows then inputs.arrowLeft = false end
    elseif action == 'up' then
        inputs.up = false
        if not otherArrows then inputs.arrowUp = false end
    elseif action == 'down' then
        inputs.down = false
        if not otherArrows then inputs.arrowDown = false end
    elseif action == 'lshift' then
        inputs.shift = false
    elseif action == 'lalt' then
        inputs.alt = false
    elseif action == 'brake' then
        inputs.brake = 0
        inputs.manualBrake = false
    elseif action == 'forward' then
        inputs.pitch = 0
    elseif action == 'backward' then
        inputs.pitch = 0
    elseif action == 'left' then
        inputs.roll = 0
    elseif action == 'right' then
        inputs.roll = 0
    elseif action == 'yawleft' then
        inputs.yaw = 0
    elseif action == 'yawright' then
        inputs.yaw = 0
    elseif action == 'groundaltitudeup' then
    elseif action == 'groundaltitudedown' then
    elseif action == 'speedup' then
    elseif action == 'speeddown' then
    elseif action == 'option16' then
        inputs.arrowLeft = false
        if not otherArrows then inputs.left = false end
    elseif action == 'option17' then
        inputs.arrowRight = false
        if not otherArrows then inputs.right = false end
    elseif action == 'option18' then
        inputs.arrowUp = false
        if not otherArrows then inputs.up = false end
    elseif action == 'option19' then
        inputs.arrowDown = false
        if not otherArrows then inputs.down = false end
    end 
end
--function WidgetsPlusPlusCustom.onActionLoop(self, action) -- uncomment to receive held key
--     --DUSystem.print(action)
--end

function WidgetsPlusPlusCustom.onInputText(self, text) -- uncomment to process lua chat
    --DUSystem.print("typed: "..text)
    onInput(text)
end

-----------------------------
-- Custom Helper Functions --
-----------------------------


function bodyHasAtmo(body)
    return body ~= nil and (body.hasAtmosphere == true or body.hasAtmosphere == 1)
end

function getCruiseAltitude(body)
    if body == nil then return 0 end
    if bodyHasAtmo(body) then
        local radius = body.radius or 0
        local atmoAlt = body.atmoAltitude or ((body.atmoRadius or radius) - radius)
        return math.max((body.surfaceMaxAltitude or 0) + 1500, (atmoAlt or 0) * 0.5)
    end
    return (body.surfaceMaxAltitude or 0) + 3000
end

---Compute the gravitational acceleration magnitude at a given altitude.
---@param body table|nil Body data sourced from util/Atlas.lua.
---@param altitude number|nil Altitude above the body's radius in metres.
---@return number g Acceleration in m/s² (0 when unavailable).
function getGravityAtAltitude(body, altitude)
    if body == nil then return 0 end
    local mu = body.GM
    if mu == nil or mu <= 0 then
        local surfaceGravity = body.gravity
        local bodyRadius = body.radius
        if surfaceGravity and surfaceGravity > 0 and bodyRadius and bodyRadius > 0 then
            mu = surfaceGravity * bodyRadius * bodyRadius
        else
            return 0
        end
    end

    altitude = math.max(altitude or 0, 0)
    local radius = (body.radius or 0) + altitude
    if radius <= 0 then return 0 end

    return mu / (radius * radius)
end

---Select the nearer body-relative waypoint between altitude and horizon targets.
---@param body table Planet data containing `center`, `radius`, and optional atmosphere fields.
---@param altitude number|nil Desired altitude above the body's radius in metres.
---@param originPos vec3|table|nil Position the construct currently occupies.
---@param targetPos vec3|table|nil Target position we want to reach above the body.
---@return vec3|nil waypoint Best candidate point on the body, or nil when neither can be determined.
---@return boolean|nil isHorizon True if the horizon point was selected, false if altitude point, nil if neither.
function overHorizon(body, altitude, originPos, targetPos)
    originPos = originPos or (constructData and constructData.constructPosition) or nil
    if not body or not originPos then return nil,nil end

    local altitudePoint = nil
    local horizonPoint = nil

    altitudePoint = pointAtAltitude(body, altitude, targetPos)
    horizonPoint = pointAtHorizon(body, altitude, originPos, targetPos)

    if altitudePoint == nil then
        return horizonPoint, true
    end
    if horizonPoint == nil then
        return altitudePoint, false
    end

    local distAltitude = vector.dist(originPos, altitudePoint) or math.huge
    local distHorizon = vector.dist(originPos, horizonPoint) or math.huge
    --p("Dist Altitude: "..tostring(distAltitude)..", Dist Horizon: "..tostring(distHorizon))

    if distHorizon < distAltitude then
        return horizonPoint, true
    end
    return altitudePoint, false
end

-- Return a world-space point on body's surface at the given altitude,
-- in the direction of 'reference' from the body centre.
-- Used by planRoute to place transition/reentry waypoints.
function pointAtAltitude(body, altitude, reference)
    if body == nil or body.center == nil then return nil end
    local ref = reference and vec3(reference) or (constructData and constructData.constructPosition) or nil
    if ref == nil then return nil end
    local center = vec3(body.center)
    local dir = vec3(ref - center)
    if dir:len() < 1 then
        dir = vec3(0, 1, 0)
    else
        dir = dir:normalize()
    end
    local finalAlt = math.max(altitude or 0, 0)
    return center + dir * ((body.radius or 0) + finalAlt)
end

-- Return the point on body's horizon (at 'altitude') that lies between
-- originPos and targetPos.  Used for far-side avoidance: when the direct route
-- passes through a planet, the AP flies to the horizon point first.
function pointAtHorizon(body, altitude, originPos, targetPos)
    if body == nil or body.center == nil or originPos == nil then return nil end
    local center = vec3(body.center)
    local origin = vec3(originPos)
    local radius = (body.radius or 0) + math.max(altitude or 0, 0)

    local toOrigin = origin - center
    local distance = toOrigin:len()
    if distance < 1e-3 then return nil end
    local radialDir = toOrigin:normalize()

    local tangentAxis = nil
    if targetPos ~= nil then
        local targetDir = vec3(targetPos - center)
        if targetDir:len() >= 1e-3 then
            targetDir = targetDir:normalize()
            local projected = targetDir - radialDir * targetDir:dot(radialDir)
            if projected:len() >= 1e-3 then
                tangentAxis = projected:normalize()
            end
        end
    end

    if tangentAxis == nil then
        local referenceAxis = math.abs(radialDir:dot(vec3(0, 1, 0))) < 0.95 and vec3(0, 1, 0) or vec3(1, 0, 0)
        local projected = referenceAxis - radialDir * referenceAxis:dot(radialDir)
        if projected:len() < 1e-3 then
            projected = radialDir:cross(vec3(0, 0, 1))
        end
        if projected:len() < 1e-3 then return nil end
        tangentAxis = projected:normalize()
    end

    if distance <= radius then
        return center + tangentAxis * radius
    end

    local cosTheta = radius / distance
    cosTheta = utils.clamp(cosTheta, -1, 1)
    local sinTheta = math.sqrt(math.max(0, 1 - cosTheta * cosTheta))
    local horizonDir = cosTheta * radialDir + sinTheta * tangentAxis

    return center + horizonDir * radius
end

---Aim above the horizon to compensate for gravity while braking.
---@param body table Planet data containing at least `center`, `radius`, and `GM`.
---@param altitude number? Base altitude offset in meters.
---@param originPos vec3|table? Present construct position; defaults to current telemetry.
---@param targetPos vec3|table? Optional target used to align the tangent axis.
---@param startVelocity number? Initial speed along the braking path in m/s; defaults to current speed.
---@param endVelocity number? Target residual speed in m/s; defaults to 0.
---@param brakeAcceleration number? Maximum braking acceleration magnitude in m/s².
---@return vec3? compensatedPoint Horizon aim point raised for gravity losses.
---@return number extraAltitude Additional altitude added in meters.
function pointAtBrakingHorizon(body, altitude, originPos, targetPos, startVelocity, endVelocity, brakeAcceleration)
    if body == nil or body.center == nil then return nil, 0 end
    local origin = originPos and vec3(originPos) or (constructData and constructData.constructPosition)
    if origin == nil then return nil, 0 end
    altitude = altitude or 0
    endVelocity = endVelocity or 0
    local velVec = constructData.worldVelocity
    local velVecLen = velVec and velVec:len() or 0

    -- helper Functions
    local r = function(x) return utils.round(x==x and x or 0,1) end
    local debug = false
    local dp = function(msg) if debug then p(msg) end end
    dp("-----------------------------------------------------")

    local basePoint, aimAltitude = nil, altitude or 0
    local function recomputeBasePoint()
        basePoint = pointAtHorizon(body, aimAltitude, origin, targetPos)
        if basePoint == nil then return false end
        return true
    end
    if not recomputeBasePoint() then return nil, 0 end

    local dir = (basePoint - origin):normalize()
    local projectedSpeed = velVec and velVec:dot(dir) or velVecLen or 0
    local startVel = tonumber(startVelocity) or projectedSpeed or 0
    if startVel < 0 then startVel = -startVel end
    if startVel <= 0 then return basePoint, 0 end

    local targetEndVel = tonumber(endVelocity) or 0
    if targetEndVel < 0 then targetEndVel = 0 end
    if targetEndVel > startVel then targetEndVel = startVel end

    local maxBrake = tonumber(brakeAcceleration)
    if not maxBrake or maxBrake <= 0 then
        local mass = constructData and constructData.constructMass or 0
        local maxBrakeForce = constructData and constructData.maxBrake or 0
        if mass and mass > 0 and maxBrakeForce and maxBrakeForce ~= 0 then
            maxBrake = math.abs(maxBrakeForce) / mass
        end
    end
    if not maxBrake or maxBrake <= 0 then return basePoint, 0 end

    local deltaV = startVel - targetEndVel
    if deltaV <= 0 then return basePoint, 0 end

    local baseBrakeTime = deltaV / maxBrake
    if baseBrakeTime <= 0 then return basePoint, 0 end

    local brakeDistance = (startVel + targetEndVel) * 0.5 * baseBrakeTime
    local totalSampleTime = baseBrakeTime

    local startDistance = brakeDistance
    local distanceToTarget, toTarget, startPos
    local function refreshGeometry()
        toTarget = basePoint - origin
        distanceToTarget = toTarget:len()
        if distanceToTarget < 1 then distanceToTarget = 1 end
        dir = toTarget / distanceToTarget

        if startDistance > distanceToTarget then
            dp("Thinks: brake dist "..r(startDistance).." > dist to target "..r(distanceToTarget))
            startDistance = distanceToTarget
        elseif startDistance < 0 then
            dp("Thinks: brake dist < 0")
            startDistance = 0
        end
        --startDistance = utils.clamp(startDistance, 0, distanceToTarget)
        startPos = basePoint - dir * startDistance

        local toStartVec = startPos - origin
        if toStartVec:dot(dir) < 0 then
            dp("Adjusting startPos to origin because behind")
            startPos = origin
            startDistance = distanceToTarget
        end

        local toTargetVec = basePoint - startPos
        if toTargetVec:dot(dir) <= 0 then
            dp("Adjusting startPos to just before target because beyond")
            startDistance = math.min(distanceToTarget, 1)
            startPos = basePoint - dir * startDistance
        end
    end
    refreshGeometry()

    local center = vec3(body.center)
    local mu = body.GM
    if mu == nil or mu <= 0 then return basePoint, 0 end
    -- local gReference = gravity or (constructData and constructData.gravity) or body.gravity or 0
    -- local bodyRadius = body.radius or radius0
    -- if (mu == nil or mu <= 0) and gReference and gReference > 0 and bodyRadius and bodyRadius > 0 then
    --     mu = gReference * bodyRadius * bodyRadius
    -- end

    local usingSuppliedStartVel = startVelocity ~= nil
    local radialVelocityFallback = 0
    if velVecLen >= 1e-3 then
        local originRadial = origin - center
        local originRadius = originRadial:len()
        if originRadius >= 1 then
            radialVelocityFallback = velVec:dot(originRadial / originRadius)
        end
    else
        radialVelocityFallback = (constructData and constructData.vertSpeed) or 0
    end

    -- Print debug information for the variables
    -- local iteration = apIteration % 100
    -- if iteration == 0 then 
    --     p("PoiAtBrk: startVel: "..tostring(round(startVel,2))..
    --     ", targetEndVel: "..tostring(round(targetEndVel,2))..
    --     ", maxBrake: "..tostring(round(maxBrake,2))..
    --     ", brakeDistance: "..tostring(round(brakeDistance,2))..
    --     ", baseBrakeTime: "..tostring(round(baseBrakeTime,2))..
    --     ", mu: "..tostring(round(mu,2))..
    --     ", velVecLen: "..tostring(round(velVecLen,2))..
    --     ", radialVelocityFallback: "..tostring(round(radialVelocityFallback,2))..
    --     ", distanceToTarget: "..tostring(round(distanceToTarget,2)))
    -- elseif iteration == 1 then 
    --     local hx, hy, hz = startPos:unpack()
    --     system.setWaypoint(string.format('::pos{0,0,%.2f,%.2f,%.2f}', hx, hy, hz))
    -- elseif iteration == 50 then 
    --     local hx, hy, hz = basePoint:unpack()
    --     system.setWaypoint(string.format('::pos{0,0,%.2f,%.2f,%.2f}', hx, hy, hz))
    -- end


    local function simulateFrom(startVec)
        local segVec = basePoint - startVec
        local segDist = segVec:len()
        if segDist < 1 then return 0, startVel - targetEndVel end
        local dirVec = segDist > 0 and (segVec / segDist) or dir

        local startRadial = startVec - center
        local startRadius = startRadial:len()
        if startRadius < 1 then startRadius = 1 end
        local startRadialHat = startRadial / startRadius

        local radialVel
        if usingSuppliedStartVel then
            radialVel = 0
        elseif velVecLen >= 1e-3 then
            radialVel = velVec:dot(startRadialHat)
        else
            radialVel = radialVelocityFallback
        end

        local steps = utils.clamp(math.ceil(math.max(totalSampleTime, 1e-3) * 6), 15, 120)
        local dt = baseBrakeTime / steps
        if dt <= 0 then return 0, startVel - targetEndVel end

        local alongVel = startVel
        local alongPos = 0
        local radialOffset = 0

        for _ = 1, steps do
            local sampleDist = alongPos + alongVel * dt * 0.5
            if sampleDist > segDist then sampleDist = segDist end

            local samplePos = startVec + dirVec * sampleDist + startRadialHat * radialOffset
            local rVec = samplePos - center
            local r = rVec:len()
            if r < 1 then r = 1 end
            local gravDir = (center - samplePos):normalize()

            local gMag = mu / (r * r)
            local cosTheta = utils.clamp(dirVec:dot(gravDir), -1, 1)
            local sinTheta = math.sqrt(math.max(0, 1 - cosTheta * cosTheta))

            local effectiveDecel = maxBrake - gMag * cosTheta
            if effectiveDecel < 0 then effectiveDecel = 0 end
            local nextAlongVel = alongVel - effectiveDecel * dt
            if nextAlongVel < targetEndVel then nextAlongVel = targetEndVel end
            local avgAlongVel = (alongVel + nextAlongVel) * 0.5
            alongPos = math.min(segDist, alongPos + avgAlongVel * dt)

            local radialAcc = -gMag * sinTheta
            local nextRadialVel = radialVel + radialAcc * dt
            local avgRadialVel = (radialVel + nextRadialVel) * 0.5
            radialOffset = radialOffset + avgRadialVel * dt

            alongVel = nextAlongVel
            radialVel = nextRadialVel
        end

        return radialOffset, alongVel - targetEndVel, segDist
    end

    local function runSimulation()
        return simulateFrom(startPos)
    end

    -- Initial simulation
    local gravAltDrop, remainSpd, totBrkDist = runSimulation()

    -- Distance I fell, Speed left after braking, Length of brake segment
    dp("aiming at baseAlt, Diff: "..r(gravAltDrop)..", remainingSpd: "..r(remainSpd))
    -- if totBrkDist < 1 then
    --     -- Only if my entire braking segment is < 1 m
    --     baseAltitude = math.max(altitude - radialOffset, 0)
    --     if recomputeBasePoint() then
    --         refreshGeometry()
    --         gravAltDrop, remainSpd, totBrkDist = runSimulation()
    --     end
    -- end
    local difference = gravAltDrop --like -21k
    local ratio = 1
    local altAdjust = difference * ratio --like -21k

    local remainBrakeTime = math.max(remainSpd,0) / maxBrake
    local remainBrakeDist = (remainSpd + targetEndVel) * 0.5 * remainBrakeTime

    -- local speedRatio = 0
    -- if maxBrake and maxBrake > 0 and math.abs(remainSpd) > 0.1 then
    --     local baseDistance = (remainSpd * remainSpd) / (2 * maxBrake)
    --     if baseDistance > 0 then
    --         speedRatio = baseDistance / math.max(math.abs(remainSpd), 1e-3)
    --     end
    -- end
    -- local maxSpeedRatio = 60

    for _ = 1, 3 do
        local madeAdjustment = false

        if math.abs(gravAltDrop) > 0.1 then
            aimAltitude = math.max(aimAltitude - altAdjust, 0)
            if not recomputeBasePoint() then break end
            refreshGeometry()
            gravAltDrop, remainSpd, totBrkDist = runSimulation()
            madeAdjustment = true
            -- I aimed 21,0000 higher
            -- I only fell 18,500
            local newDiff = aimAltitude - altitude + gravAltDrop --now shows 2,500
            ratio = altAdjust / (difference - newDiff) -- 21000 / 23500 = 0.89
            dp(_.." aimedLower: "..r(altAdjust)..", newDiff: "..r(newDiff))
            difference = newDiff -- 2500
            altAdjust = difference * ratio -- 2500 * 0.88 = 2200
        end

        -- -- Adjust for remaining speed
        -- if math.abs(remainSpd) > 0.1 then
        --     remainBrakeTime = math.max(remainSpd,0) / maxBrake
        --     remainBrakeDist = (startVel + targetEndVel) * 0.5 * remainBrakeTime
        --     p("brakeDist: "..r(remainBrakeDist)..", brakeTime: "..r(remainBrakeTime))
        --     if remainBrakeDist > 0 then
        --         if remainSpd > 0 then
        --             remainBrakeDist = 300000
        --             dp("1startDistance before: "..r(startDistance))
        --             startDistance = startDistance + remainBrakeDist
        --             dp("1startDistance after: "..r(startDistance))
        --         else
        --             startDistance = startDistance - remainBrakeDist
        --         end
        --         refreshGeometry()
        --         gravAltDrop, remainSpd, totBrkDist = runSimulation()
        --         dp(_.." aimedShorter: "..r(remainBrakeDist)..", newRemain: "..r(remainSpd).." startDist: "..r(startDistance))
        --         madeAdjustment = true
        --     end
        -- end
        -- if math.abs(remainSpd) > 0.1 and maxBrake and maxBrake > 0 then
        --     -- remainBrakeTime = math.max(remainSpd,0) / maxBrake
        --     -- remainBrakeDist = (remainSpd + targetEndVel) * 0.5 * remainBrakeTime
        --     p("brakeDist: "..r(remainBrakeDist)..", brakeTime: "..r(remainBrakeTime))
        --     local baseDistance = (remainSpd * remainSpd) / (2 * maxBrake)
        --     if baseDistance > 0 then
        --         if speedRatio == 0 then
        --             speedRatio = baseDistance / math.max(math.abs(remainSpd), 1e-3)
        --         end

        --         local previousRemain = remainSpd
        --         local originalStart = startDistance
        --         local distanceDelta = remainSpd * speedRatio

        --         startDistance = startDistance + distanceDelta
        --         refreshGeometry()
        --         local actualDelta = startDistance - originalStart

        --         if math.abs(actualDelta) > 1e-3 then
        --             gravAltDrop, remainSpd, totBrkDist = runSimulation()
        --             madeAdjustment = true

        --             local improvement = previousRemain - remainSpd
        --             if math.abs(improvement) > 1e-3 then
        --                 speedRatio = actualDelta / improvement
        --                 if speedRatio ~= speedRatio then
        --                     speedRatio = 0
        --                 else
        --                     speedRatio = utils.clamp(speedRatio, -maxSpeedRatio, maxSpeedRatio)
        --                 end
        --                 local newRemain = remainSpd
        --                 dp(_.." aimedShorter: "..r(actualDelta)..", newRemain: "..r(newRemain))
        --             end
        --         end
        --     end
        -- end

        if not madeAdjustment then break end
        if totBrkDist < 1 then break end
    end

    if math.abs(gravAltDrop) > 0.1 then
        aimAltitude = math.max(altitude - gravAltDrop, 0)
        recomputeBasePoint()
        refreshGeometry()
    end

    local extraAltitude = aimAltitude - (altitude or 0)
    if math.abs(extraAltitude) <= 1e-3 then
        return basePoint, 0
    end

    return basePoint, extraAltitude
end

---Compute remaining coasting distance before braking to meet a speed target at a body's boundary.
---@param body table Planet data containing at least `center`, `radius`, and `GM` or `gravity`.
---@param targetAltitude number? Altitude above the body's radius for the constraint sphere (e.g. atmosphere top)(Defaults to atmosphere top or surface max + 1000m).
---@param originPos vec3|table? Current construct position; defaults to `constructData.constructPosition`.
---@param velocityDir vec3|table? Direction to test along; defaults to current velocity direction.
---@param startVelocity number? Current speed along `velocityDir` in m/s; defaults to projected construct speed.
---@param endVelocity number? Desired speed when the constraint sphere is reached in m/s.
---@param brakeAcceleration number? Maximum braking acceleration magnitude in m/s².
---@param startRadialVelocity number? Optional initial radial velocity in m/s relative to the body.
---@param fromStart boolean? When true, simulate braking immediately from `originPos` instead of solving for a coasting margin.
---@return number? margin Distance in metres that can be travelled before braking (negative means overdue).
---@return table? details Diagnostic information about the integration and braking segment.
function brakeDist2Body(body, targetAltitude, originPos, velocityDir, startVelocity, endVelocity, brakeAcceleration, startRadialVelocity, fromStart)
    local origin = originPos and vec3(originPos) or (constructData and constructData.constructPosition)
    if origin == nil then return nil, nil end
    local lockToOrigin = fromStart == true

    local resolvedBody = body
    if resolvedBody == nil and constructData and constructData.body then
        resolvedBody = constructData.body
    end
    if resolvedBody == nil then
        resolvedBody = findClosestBody(origin)
    end
    if resolvedBody == nil or resolvedBody.center == nil or (resolvedBody.radius == nil and resolvedBody.atmoRadius == nil) then
        return nil, nil
    end
    body = resolvedBody

    local worldVel = constructData and constructData.worldVelocity and vec3(constructData.worldVelocity)
    local dir = velocityDir and vec3(velocityDir) or worldVel
    if dir == nil then return nil, nil end
    local dirLen = dir:len()
    if dirLen < 1e-3 then return nil, nil end
    dir = dir / dirLen

    local center = vec3(body.center)
    local radius = body.radius or 0
    local defaultAltitude = 0
    if targetAltitude == nil then
        if body.hasAtmosphere and body.atmoAltitude then
            defaultAltitude = body.atmoAltitude
        elseif body.hasAtmosphere and body.atmoRadius and body.radius then
            defaultAltitude = math.max(body.atmoRadius - body.radius, 0)
        elseif body.surfaceMaxAltitude then
            defaultAltitude = body.surfaceMaxAltitude + 1000
        else
            defaultAltitude = 0
        end
    end
    local sphereAltitude = math.max(targetAltitude ~= nil and targetAltitude or defaultAltitude, 0)
    local targetRadius = radius + sphereAltitude
    if targetRadius <= 0 then return nil, nil end

    local totalDistance = select(1, vectorToSphere(dir, center, radius, sphereAltitude))
    if totalDistance == nil then return nil, nil end
    if totalDistance <= 0 then return 0, {totalDistance = 0, brakeDistance = 0, startDistance = 0, finalResidual = 0} end

    local basePoint = origin + dir * totalDistance

    local velVecLen = worldVel and worldVel:len() or 0
    local projectedSpeed = worldVel and worldVel:dot(dir) or (constructData and constructData.constructSpeed) or 0

    local suppliedStartVel = tonumber(startVelocity)
    local startVel = suppliedStartVel or projectedSpeed or 0
    if startVel < 0 then startVel = -startVel end

    local defaultEndVelocity = 0
    if endVelocity == nil then
        local burnSpeed = constructData and constructData.burnSpeed
        if burnSpeed ~= nil then
            defaultEndVelocity = burnSpeed
        end
    end
    local targetEndVel = tonumber(endVelocity) or defaultEndVelocity or 0
    if targetEndVel < 0 then targetEndVel = 0 end
    if targetEndVel > startVel then targetEndVel = startVel end

    if startVel <= 0 or startVel <= targetEndVel then
        if lockToOrigin then
            return 0, {
                totalDistance = totalDistance,
                brakeDistance = totalDistance,
                startDistance = 0,
                finalResidual = targetEndVel - startVel,
                iterations = 0,
                hitSphereEarly = false,
                traveledWhileBraking = 0,
                impactDistance = 0
            }
        end
        -- Starting at rest or already below target speed
        return nil, {
            totalDistance = totalDistance,
            brakeDistance = 0,
            startDistance = totalDistance,
            finalResidual = targetEndVel - startVel,
            iterations = 0,
            hitSphereEarly = false
        }
    end

    local maxBrake = tonumber(brakeAcceleration)
    if not maxBrake or maxBrake <= 0 then
        local mass = constructData and constructData.constructMass or 0
        local maxBrakeForce = constructData and constructData.maxBrake or 0
        if mass and mass > 0 and maxBrakeForce and maxBrakeForce ~= 0 then
            maxBrake = math.abs(maxBrakeForce) / mass
        end
    end
    if not maxBrake or maxBrake <= 0 then return nil, nil end

    local deltaV = startVel - targetEndVel
    if deltaV <= 0 then
        return totalDistance, {
            totalDistance = totalDistance,
            brakeDistance = 0,
            startDistance = totalDistance,
            finalResidual = 0,
            iterations = 0,
            hitSphereEarly = false
        }
    end

    local mu = body.GM
    if (not mu or mu <= 0) and body.gravity and body.radius then
        mu = body.gravity * (body.radius * body.radius)
    end
    if not mu or mu <= 0 then return nil, nil end

    local radialVelocityFallback = 0
    if velVecLen >= 1e-3 then
        local startRadial = origin - center
        local startRadius = startRadial:len()
        if startRadius >= 1 then
            radialVelocityFallback = worldVel:dot(startRadial / startRadius)
        end
    else
        radialVelocityFallback = (constructData and constructData.vertSpeed) or 0
    end

    local baseBrakeTime = deltaV / maxBrake
    if baseBrakeTime <= 0 then
        return totalDistance, {
            totalDistance = totalDistance,
            brakeDistance = 0,
            startDistance = totalDistance,
            finalResidual = 0,
            iterations = 0,
            hitSphereEarly = false
        }
    end

    local naiveBrakeDist = (startVel + targetEndVel) * 0.5 * baseBrakeTime
    local startPos = basePoint - dir * naiveBrakeDist
    if lockToOrigin then
        startPos = origin
    end

    local usingSuppliedStartVel = suppliedStartVel ~= nil
    local function simulateFrom(startVec)
        local segVec = basePoint - startVec
        local segDist = segVec:len()
        if segDist < 1e-3 then
            return 0, startVel - targetEndVel, segDist, 0, false, 0
        end
        local dirVec = segDist > 0 and (segVec / segDist) or dir

        local startRadial = startVec - center
        local startRadius = startRadial:len()
        if startRadius < 1 then startRadius = 1 end
        local startRadialHat = startRadial / startRadius

        local radialVel
        if startRadialVelocity ~= nil then
            radialVel = startRadialVelocity
        elseif usingSuppliedStartVel then
            radialVel = 0
        elseif velVecLen >= 1e-3 then
            radialVel = worldVel:dot(startRadialHat)
        else
            radialVel = radialVelocityFallback
        end

        local steps = utils.clamp(math.ceil(math.max(baseBrakeTime, 1e-3) * 6), 15, 160)
        local dt = baseBrakeTime / steps
        if dt <= 0 then return 0, startVel - targetEndVel, segDist, 0, false, 0 end

        local alongVel = startVel
        local alongPos = 0
        local radialOffset = 0
        local hitSphere = false
        local impactDistance = segDist

        for _ = 1, steps do
            local sampleDist = alongPos + alongVel * dt * 0.5
            if sampleDist > segDist then sampleDist = segDist end

            local samplePos = startVec + dirVec * sampleDist + startRadialHat * radialOffset
            local rVec = samplePos - center
            local r = rVec:len()
            if r < 1 then r = 1 end
            local gravDir = (center - samplePos):normalize()

            local gMag = mu / (r * r)
            local cosTheta = utils.clamp(dirVec:dot(gravDir), -1, 1)
            local sinTheta = math.sqrt(math.max(0, 1 - cosTheta * cosTheta))

            local effectiveDecel = maxBrake - gMag * cosTheta
            if effectiveDecel < 0 then effectiveDecel = 0 end
            local nextAlongVel = alongVel - effectiveDecel * dt
            if nextAlongVel < targetEndVel then nextAlongVel = targetEndVel end
            local avgAlongVel = (alongVel + nextAlongVel) * 0.5
            alongPos = math.min(segDist, alongPos + avgAlongVel * dt)

            local radialAcc = -gMag * sinTheta
            local nextRadialVel = radialVel + radialAcc * dt
            local avgRadialVel = (radialVel + nextRadialVel) * 0.5
            radialOffset = radialOffset + avgRadialVel * dt

            alongVel = nextAlongVel
            radialVel = nextRadialVel

            if not hitSphere then
                local currentRadius = (samplePos - center):len()
                if currentRadius <= targetRadius then
                    hitSphere = true
                    impactDistance = alongPos
                    break
                end
            end
        end

        local finalResidual = alongVel - targetEndVel
        return radialOffset, finalResidual, segDist, alongPos, hitSphere, impactDistance
    end

    local radialOffset, finalResidual, segDist, traveledDist, hitSphereEarly, impactDistance = simulateFrom(startPos)
    local iterations = 0

    if not lockToOrigin then
        for _ = 1, 4 do
            iterations = iterations + 1
            if math.abs(finalResidual) <= 0.1 then break end
            local correctionDistance = (finalResidual * finalResidual) / (2 * maxBrake)
            if correctionDistance <= 0 then break end

            if finalResidual > 0 then
                startPos = startPos - dir * correctionDistance
            else
                startPos = startPos + dir * correctionDistance
            end

            local toBase = basePoint - startPos
            if toBase:dot(dir) < 0 then
                startPos = basePoint - dir * 0.5
            end

            radialOffset, finalResidual, segDist, traveledDist, hitSphereEarly, impactDistance = simulateFrom(startPos)
            if segDist < 1e-3 then break end
        end
    end

    local startVector = startPos - origin
    local startDistance = startVector:dot(dir)
    if startDistance > totalDistance then
        startDistance = totalDistance
    end
    if lockToOrigin then
        startDistance = 0
    end

    local brakeDistance = math.max(totalDistance - startDistance, 0)

    local margin = startDistance
    local details = {
        totalDistance = totalDistance,
        brakeDistance = brakeDistance,
        startDistance = startDistance,
        finalResidual = finalResidual,
        iterations = iterations,
        radialOffset = radialOffset,
        hitSphereEarly = hitSphereEarly,
        traveledWhileBraking = traveledDist,
        impactDistance = impactDistance
    }

    return margin, details
end

-- Return true if targetPos is on the far side of body relative to referencePos
-- (i.e., the direct straight-line route would pass through the planet).
-- Used by planRoute to decide whether a horizon waypoint is needed.
function isFarSide(body, referencePos, targetPos)
    if body == nil or body.center == nil or referencePos == nil or targetPos == nil then return false end
    local center = vec3(body.center)
    local refDir = vec3(referencePos - center)
    local targetDir = vec3(targetPos - center)
    if refDir:len() < 1 or targetDir:len() < 1 then return false end
    refDir = refDir:normalize()
    targetDir = targetDir:normalize()
    return refDir:dot(targetDir) < 0
end

---Compute a gravity-compensated orbital insertion burn direction.
---@param body table Planet data containing `center`, `radius`, and either `GM` or `gravity`.
---@param originPos vec3|table|nil Current construct position; defaults to `constructData.constructPosition`.
---@param velocity vec3|table|nil Current construct world velocity; defaults to `constructData.worldVelocity`.
---@param targetOrbitAltitude number Desired circular orbit altitude above the surface in metres.
---@param maxProgradeAccel number|nil Maximum sustained acceleration along burn direction in m/s^2.
---@param options table|nil Optional tuning values `radialBias`, `estimatedAccel`, `minAccel`, `maxRadialDelta`, `raiseBuffer`, `captureDecel`, `maxBrakingAccel`.
---@return vec3|nil burnDirection Normalised world-space vector to point the ship for the insertion burn.
---@return table|nil details Diagnostic values describing the burn and resulting transfer parameters.
function computeOrbitalInsertionVector(body, originPos, velocity, targetOrbitAltitude, maxProgradeAccel, options)
    options = options or {}
    if body == nil or body.center == nil or body.radius == nil then return nil, nil end

    local center = vec3(body.center)
    local positionSource = originPos and vec3(originPos) or (constructData and constructData.constructPosition and vec3(constructData.constructPosition)) or nil
    if positionSource == nil then return nil, nil end

    local velocitySource = velocity and vec3(velocity) or (constructData and constructData.worldVelocity and vec3(constructData.worldVelocity)) or nil
    if velocitySource == nil then return nil, nil end

    local radiusVec = positionSource - center
    local currentRadius = radiusVec:len()
    if currentRadius < 1 then return nil, nil end
    local radialDir = radiusVec:normalize()

    local mu = body.GM
    if mu == nil or mu <= 0 then
        local gSurface = body.gravity or (constructData and constructData.gravity) or 0
        if gSurface > 0 then mu = gSurface * (body.radius * body.radius) end
    end
    if mu == nil or mu <= 0 then return nil, nil end

    local requestedAltitude = math.max(targetOrbitAltitude or 0, 0)
    local targetRadius = (body.radius or 0) + requestedAltitude
    if targetRadius <= currentRadius then
        targetRadius = currentRadius + math.max(options.raiseBuffer or 1000, 100)
    end
    local semiMajorAxis = 0.5 * (currentRadius + targetRadius)

    local radialSpeed = velocitySource:dot(radialDir)
    local tangentialVec = velocitySource - radialDir * radialSpeed
    local tangentialSpeed = tangentialVec:len()
    local progradeDir
    if tangentialSpeed > 1e-3 then
        progradeDir = tangentialVec / tangentialSpeed
    else
        local fallback = radialDir:cross(vec3(0, 1, 0))
        if fallback:len() < 1e-3 then fallback = radialDir:cross(vec3(1, 0, 0)) end
        if fallback:len() < 1e-3 then return nil, nil end
        progradeDir = fallback:normalize()
        tangentialSpeed = 0
    end

    local planeNormal = radialDir:cross(progradeDir)
    if planeNormal:len() > 1e-3 then
        planeNormal = planeNormal:normalize()
    else
        planeNormal = vec3(0, 0, 0)
    end

    local periapsisSpeed = math.sqrt(math.max(mu * (2 / currentRadius - 1 / semiMajorAxis), 0))
    local circularSpeed = math.sqrt(mu / targetRadius)
    local tangentialDeltaV = periapsisSpeed - tangentialSpeed
    local radialDeltaV = -radialSpeed + (options.radialBias or 0)

    local constructMass = constructData and constructData.constructMass or 0
    local inferredAccel = options.estimatedAccel or 0
    if not maxProgradeAccel or maxProgradeAccel <= 0 then
        if inferredAccel <= 0 and constructData and constructData.maxBrake and constructData.maxBrake > 0 and constructMass > 0 then
            inferredAccel = math.abs(constructData.maxBrake) / constructMass
        end
        if inferredAccel <= 0 and constructData and constructData.gravity and constructData.gravity > 0 then
            inferredAccel = constructData.gravity * 2
        end
        if inferredAccel <= 0 then inferredAccel = 5 end
        maxProgradeAccel = inferredAccel
    end

    local burnAccel = math.max(options.minAccel or 0.5, maxProgradeAccel)
    local baseDeltaV = math.sqrt(tangentialDeltaV * tangentialDeltaV + radialDeltaV * radialDeltaV)
    if baseDeltaV < 1e-6 then baseDeltaV = 1e-6 end
    local approxBurnTime = baseDeltaV / burnAccel

    local gCurrent = mu / (currentRadius * currentRadius)
    local gTarget = mu / (targetRadius * targetRadius)
    local gAverage = 0.5 * (gCurrent + gTarget)
    local gravityCompensation = gAverage * approxBurnTime
    radialDeltaV = radialDeltaV + gravityCompensation

    if options.maxRadialDelta and math.abs(radialDeltaV) > options.maxRadialDelta then
        radialDeltaV = utils.clamp(radialDeltaV, -options.maxRadialDelta, options.maxRadialDelta)
    end

    local burnVector = progradeDir * tangentialDeltaV + radialDir * radialDeltaV
    local burnMagnitude = burnVector:len()
    if burnMagnitude < 1e-6 then return nil, nil end
    local burnDirection = burnVector:normalize()
    local burnTime = burnMagnitude / burnAccel

    local transferTime = 0.5 * math.pi * math.sqrt((semiMajorAxis * semiMajorAxis * semiMajorAxis) / mu)
    local apoapsisSpeed = math.sqrt(math.max(mu * (2 / targetRadius - 1 / semiMajorAxis), 0))
    local captureDeltaV = math.abs(circularSpeed - apoapsisSpeed)
    local captureDecel = options.captureDecel or options.maxBrakingAccel or 0
    local captureTime = nil
    if captureDecel > 0 and captureDeltaV > 0 then captureTime = captureDeltaV / captureDecel end

    local details = {
        deltaV = burnMagnitude,
        burnTime = burnTime,
        availableAcceleration = burnAccel,
        tangentialDeltaV = tangentialDeltaV,
        radialDeltaV = radialDeltaV,
        gravityCompensation = gravityCompensation,
        currentRadius = currentRadius,
        targetRadius = targetRadius,
        semiMajorAxis = semiMajorAxis,
        transferTimeToApogee = transferTime,
        circularSpeed = circularSpeed,
        periapsisSpeed = periapsisSpeed,
        apoapsisSpeed = apoapsisSpeed,
        planeNormal = planeNormal,
        progradeVector = progradeDir,
        radialVector = radialDir,
        captureDeltaV = captureDeltaV,
        captureTime = captureTime
    }

    return burnDirection, details
end

---Calculates the burn profile needed to cover a distance with optional cruise.
---@param distance number            -- metres
---@param startSpeed number          -- m/s
---@param maxSpeed number            -- m/s cap
---@param endSpeed number            -- m/s
---@param acceleration number        -- m/s² (positive)
---@param deceleration number        -- m/s² (positive)
---@return table timeBreakdown        -- durations in seconds keyed by `accel`, `cruise`, and `brake`
---@return table speedProfile         -- speeds in m/s keyed by `start`, `peak`, and `final`
---@return table distanceBreakdown    -- distances in metres keyed by `accel`, `cruise`, and `brake`
function computeBurnProfile(distance, startSpeed, maxSpeed, endSpeed, acceleration, deceleration)
    local time = {accel = 0, cruise = 0, brake = 0}
    local speed = {}
    local dist = {accel = 0, cruise = 0, brake = 0}

    if acceleration <= 0 or deceleration <= 0 or distance <= 0 then
        local clampedStart = math.max(startSpeed or 0, 0)
        speed.start = clampedStart
        speed.peak = clampedStart
        speed.final = clampedStart
        return time, speed, dist
    end

    distance = math.max(distance or 0, 0)
    startSpeed = math.max(startSpeed or 0, 0)
    local speedCap = math.max(maxSpeed or 0, 0)
    local desiredEnd = math.max(endSpeed or 0, 0)

    -- Determine reachable final speed bounds
    local minFinal = math.sqrt(math.max(startSpeed * startSpeed - 2 * deceleration * distance, 0))
    local accelReachable = math.sqrt(math.max(startSpeed * startSpeed + 2 * acceleration * distance, 0))
    local maxFinal
    if speedCap > 0 then
        maxFinal = math.min(accelReachable, speedCap)
    else
        maxFinal = startSpeed
    end

    if minFinal > maxFinal then
        minFinal = maxFinal
    end

    local finalSpeed = desiredEnd
    if speedCap > 0 then
        finalSpeed = math.min(finalSpeed, speedCap)
    end
    finalSpeed = math.min(finalSpeed, maxFinal)
    finalSpeed = math.max(finalSpeed, minFinal)

    local peakTarget = math.max(speedCap, startSpeed, finalSpeed)

    local timeToMax = (peakTarget - startSpeed) / acceleration
    if timeToMax < 0 then timeToMax = 0 end
    local accelDist = startSpeed * timeToMax + 0.5 * acceleration * timeToMax * timeToMax

    local timeFromMax = (peakTarget - finalSpeed) / deceleration
    if timeFromMax < 0 then timeFromMax = 0 end
    local decelDist = peakTarget * timeFromMax - 0.5 * deceleration * timeFromMax * timeFromMax

    local cruiseDist = distance - accelDist - decelDist
    if cruiseDist >= -1e-6 then
        cruiseDist = math.max(cruiseDist, 0)
        local cruiseTime = 0
        if peakTarget > 0 then
            cruiseTime = cruiseDist / peakTarget
        end

        time.accel = timeToMax
        time.cruise = cruiseTime
        time.brake = timeFromMax
        speed.start = startSpeed
        speed.peak = peakTarget
        speed.final = finalSpeed
        dist.accel = accelDist
        dist.cruise = cruiseDist
        dist.brake = decelDist

        return time, speed, dist
    end

    local invTwoA = 1.0 / (2.0 * acceleration)
    local invTwoD = 1.0 / (2.0 * deceleration)
    local numer = distance + (startSpeed * startSpeed) * invTwoA + (finalSpeed * finalSpeed) * invTwoD
    local denom = invTwoA + invTwoD
    local peakSpeed = math.sqrt(math.max(numer / denom, 0.0))
    peakSpeed = math.min(peakSpeed, peakTarget)

    local accelTime = math.max((peakSpeed - startSpeed) / acceleration, 0.0)
    local decelTime = math.max((peakSpeed - finalSpeed) / deceleration, 0.0)

    local accelDistance = startSpeed * accelTime + 0.5 * acceleration * accelTime * accelTime
    local decelDistance = peakSpeed * decelTime - 0.5 * deceleration * decelTime * decelTime
    local remaining = math.max(distance - (accelDistance + decelDistance), 0)

    time.accel = accelTime
    time.cruise = 0
    time.brake = decelTime
    speed.start = startSpeed
    speed.peak = peakSpeed
    speed.final = finalSpeed
    dist.accel = accelDistance
    dist.cruise = remaining
    dist.brake = decelDistance

    return time, speed, dist
end

-- Estimate seconds remaining to reach the current autopilot destination.
-- Uses current speed and remaining distance; returns nil when AP is off.
function timeToApDest()
    -- localize globals
    local gCache = globals
    local autoPilot = AutoPilot

    if not autoPilot.target then return nil end --"No Target" end
    if next(gCache.apRouteType) == nil then return "No Route" end
    if gCache.apRouteType[#gCache.apRouteType].type ~= 'end' then return "computing..." end
    
    -- math calculations (sanitized)
    local mass = tonumber(coreMass) or 1
    local ud_accel = tonumber(unitData.acceleration) or 0
    local atmoAccel = (tonumber(gCache.maxDefaultKP[1]) or 0) / math.max(mass, 1)
    local spaceAccel = (tonumber(gCache.maxDefaultKP[3]) or 0) / math.max(mass, 1)
    --local accel = math.max(ud_accel, thrustAccel)  -- m/s
    --p("measured accel: "..tostring(ud_accel))

    -- Note: Not possible to get brake force using maxThrustAlongAxis
    --local maxBrakeKP = construct.getMaxThrustAlongAxis("brake", {vec3(construct.getForward()):unpack()})
    --p("atmo+: "..tostring(maxBrakeKP[1]).." atmo-: "..tostring(maxBrakeKP[2]).." space+: "..tostring(maxBrakeKP[3]).." space-: "..tostring(maxBrakeKP[4]))

    -- local brake = constructData.maxBrake
    --p("brake: "..tostring(brake).."spaceBrake: "..tostring(LastMaxBrakeInSpace))
    local atmoDecel = (LastMaxBrakeInAtmo or 0) / mass -- m/s²
    local spaceDecel = (LastMaxBrakeInSpace or 0) / mass -- m/s²
    local maxSpeed = (tonumber(unitData.maxSpeedkph) or 0) / 3.6  -- m/s
    local atmoMaxSpeed = construct.getFrictionBurnSpeed()*0.9 -- m/s
    
    -- Iterate over each segment in apRouteType and calculate travel time
    local totalTime = 0
    local currentSpeed = tonumber(constructData.constructSpeed) or 0  -- m/s
    local currentPos = constructData.constructPosition
    local previousSegmentPos = currentPos
    local estimate = false

    local routeSummary = ""

    ---Resolve kinematic properties for a route segment type.
    ---@param segmentIndex integer|nil # index of the segment inside `gCache.apRouteType`
    ---@param segment table|nil # segment entry carrying type/target/altitude
    ---@param debug boolean|nil # when truthy, pretty-print diagnostics
    ---@return number|nil accel # m/s² acceleration capability for the segment type
    ---@return number|nil decel # m/s² deceleration/brake capability for the segment type
    ---@return number|nil speedCap # m/s speed cap associated with the segment type
    local function getSegmentParams(segmentIndex, segment, debug)
        local pd = debug and function(msg) p('[getSegmentParams] '..msg) end or function() end
        local segmentType = segment and segment.type or nil
        if segmentType == nil and type(segmentIndex) == 'string' then
            segmentType = segmentIndex
            segmentIndex = nil
        end

        if segmentType == 'atmo' or segmentType == 'transition' or segmentType == 'reentry' then
            pd("Seg#"..tostring(segmentIndex).." type:"..tostring(segmentType)..": accel:"..tostring(atmoAccel).." decel:"..tostring(atmoDecel).." cap:"..tostring(atmoMaxSpeed))
            return atmoAccel, atmoDecel, atmoMaxSpeed
        elseif segmentType == 'space' then
            pd("Seg#"..tostring(segmentIndex).." type:space: accel:"..tostring(spaceAccel).." decel:"..tostring(spaceDecel).." cap:"..tostring(maxSpeed))
            return spaceAccel, spaceDecel, maxSpeed
        elseif segmentType == 'orbit' then
            local orbitCap = nil
            local body = segment and segment.target and findClosestBody(segment.target) or nil
            if body and body.radius then
                local altitude = segment and segment.altitude
                if altitude == nil and segment and segment.target then
                    local radiusVec = vec3(segment.target) - vec3(body.center)
                    altitude = math.max(radiusVec:len() - (body.radius or 0), 0)
                end
                if altitude and body.GM then
                    orbitCap = getOrbitalSpeed(altitude, body)
                end
            end
            if orbitCap and orbitCap > 0 then
                local cappedOrbit = (maxSpeed and maxSpeed > 0) and math.min(orbitCap, maxSpeed) or orbitCap
                pd("Seg#"..tostring(segmentIndex).." type:orbit: accel:"..tostring(spaceAccel).." decel:"..tostring(spaceDecel).." cap:"..tostring(cappedOrbit).." (alt:"..tostring(segment and segment.altitude)..")")
                return spaceAccel, spaceDecel, cappedOrbit
            end
            pd("Seg#"..tostring(segmentIndex).." type:orbit fallback: accel:"..tostring(spaceAccel).." decel:"..tostring(spaceDecel).." cap:"..tostring(maxSpeed))
            return spaceAccel, spaceDecel, maxSpeed
        end
        return nil, nil, nil
    end

    ---Derive the desired end speed for a segment based on the next stage.
    ---@param segmentIndex integer # index of the current segment in `gCache.apRouteType`
    ---@param segment table|nil # current segment entry
    ---@param segmentMaxSpeed number|nil # cap for the current segment
    ---@param debug boolean|nil # when truthy, pretty-print diagnostics
    ---@return number targetEndSpeed # m/s speed to aim for at segment completion
    local function determineEndSpeed(segmentIndex, segment, segmentMaxSpeed, debug)
        local dp = debug and function(msg) p('[determineEndSpeed] '..msg) end or function() end
        segmentMaxSpeed = segmentMaxSpeed or 0
        if segmentMaxSpeed <= 0 then return 0 end

        local nextSegment = gCache.apRouteType[segmentIndex + 1]
        if not nextSegment then
            return 0
        end

        local nextType = nextSegment.type
        if nextType == 'end' or nextType == 'agg' then
            return 0
        end

        local _, _, nextMaxSpeed = getSegmentParams(segmentIndex + 1, nextSegment)
        --dp("i: "..segmentIndex.." segMax: "..segmentMaxSpeed.." nextType: "..tostring(nextType).." nextMax: "..tostring(nextMaxSpeed))
        if nextMaxSpeed and nextMaxSpeed > 0 then
            return math.min(segmentMaxSpeed, nextMaxSpeed)
        end

        return segmentMaxSpeed
    end

    ---Calculate the travel time and exit speed for a segment.
    ---@param segmentIndex integer # index of the segment inside `gCache.apRouteType`
    ---@param segment table|nil # segment entry containing type/metadata
    ---@param distance number # metres to cover this segment
    ---@param startSpeed number|nil # current speed at the start of the segment (m/s)
    ---@param debug boolean|nil # when truthy, pretty-print diagnostics
    ---@return number segmentTime # seconds required to traverse the segment
    ---@return number achievedEndSpeed # m/s speed reached at the end of the segment
    local function computeSegmentDuration(segmentIndex, segment, distance, startSpeed, debug)
        local dp = debug and function(msg) p('[computeSegmentDuration] '..msg) end or function() end
        startSpeed = math.max(startSpeed or 0, 0)
        if distance <= 0 then
            return 0, startSpeed
        end

        local accel, decel, speedCap = getSegmentParams(segmentIndex, segment)
        local targetEndSpeed = determineEndSpeed(segmentIndex, segment, speedCap)

        if speedCap and speedCap > 0 then
            targetEndSpeed = math.min(targetEndSpeed, speedCap)
        end

        if not decel or decel <= 0 then decel = accel end
        if not accel or accel <= 0 or not decel or decel <= 0 or not speedCap or speedCap <= 0 then
            --the best non-zero candidate we have: it honors known velocities when they’re available, otherwise it falls back to half the cap, and if everything else is missing it still defaults to 1 m/s to keep the math safe.
            local effectiveSpeed = math.max(startSpeed, targetEndSpeed, (speedCap or 0) * 0.5, 1)
            local estimatedTime = distance / effectiveSpeed
            --p("est: "..estimatedTime)
            local fallbackEndSpeed = math.max(math.min(effectiveSpeed, speedCap or effectiveSpeed), 0)
            return estimatedTime, fallbackEndSpeed
        end

        local segLabel = segment and segment.type or 'unknown'
        dp(string.format(
            "seg: %s: dist: %.2f startSpeed: %.2f endSpeed: %.2f speedCap: %.2f accel: %.2f decel: %.2f",
            tostring(segLabel),
            distance or 0,
            startSpeed or 0,
            targetEndSpeed or 0,
            speedCap or 0,
            accel or 0,
            decel or 0
        ))
        local timeBreakdown, speedProfile, distBreakdown = computeBurnProfile(distance, startSpeed, speedCap, targetEndSpeed, accel, decel)
        dp(string.format(
            "segment -> accel: %.2f, cruise: %.2f, brake: %.2f, peakSpeed: %.2f, endSpeed: %.2f",
            timeBreakdown.accel or 0,
            timeBreakdown.cruise or 0,
            timeBreakdown.brake or 0,
            speedProfile.peak or 0,
            speedProfile.final or 0
        ))
        local segmentTime = (timeBreakdown.accel or 0) + (timeBreakdown.cruise or 0) + (timeBreakdown.brake or 0)
        local achievedEndSpeed = speedProfile.final or 0

        if segmentTime == 0 and distance > 0 then
            --the best non-zero candidate we have: it honors known velocities when they’re available, otherwise it falls back to half the cap, and if everything else is missing it still defaults to 1 m/s to keep the math safe.
            local effectiveSpeed = math.max(startSpeed, targetEndSpeed, (speedCap or 0) * 0.5, 1)
            segmentTime = distance / effectiveSpeed
            local capForClamp = speedCap or effectiveSpeed
            achievedEndSpeed = math.max(math.min(effectiveSpeed, capForClamp), 0)
            timeBreakdown.accel = segmentTime
            timeBreakdown.cruise = 0
            timeBreakdown.brake = 0
            speedProfile.start = startSpeed
            speedProfile.peak = effectiveSpeed
            speedProfile.final = achievedEndSpeed
            distBreakdown.accel = distance
            distBreakdown.cruise = 0
            distBreakdown.brake = 0
        end

        --p("seg: "..segmentTime)
        return segmentTime, achievedEndSpeed
    end

    local nextSegmentTime = nil
    local nextSegmentName = nil

    local function recordNextSegment(seg, segTime)
        if nextSegmentTime ~= nil then return end
        if not segTime or segTime <= 1 then return end
        if not seg or seg.type == nil or seg.type == 'start' then return end

        local label = seg.name or seg.type or 'Segment'
        if type(label) ~= 'string' then
            label = tostring(label)
        end
        if type(label) == 'string' and type(capitalise) == 'function' then
            label = capitalise(label)
        end

        nextSegmentTime = segTime
        nextSegmentName = label
    end
    for i, segment in ipairs(gCache.apRouteType) do
        local segmentDistance, segmentTime = 0, 0
        local targetPos = nil
        if not segment.target then 
            estimate = true
            break
        end
        
        -- elseif i == #gCache.apRouteType and autoPilot.target then
        -- Special Processing for segment types
        if segment.type and segment.type == 'start' then
            --use defaults (starting position, no travel)
            previousSegmentPos = segment.target
        elseif segment.type and segment.type == 'atmo' then
            -- Atmospheric flight: use arc distance along planet surface at cruise altitude
            targetPos = segment.target
            local body = findClosestBody(previousSegmentPos)
            local cruiseAlt = 3000 --default
            if body.hasAtmosphere then
                cruiseAlt = math.max(body.surfaceMaxAltitude+1500, body.atmoAltitude*0.5)
            else
                cruiseAlt = body.surfaceMaxAltitude+3000
            end
            segmentDistance = getArcDistance(previousSegmentPos, targetPos, body, cruiseAlt)
            --p("arkDist: "..tostring(segmentDistance).." from "..serialize(previousSegmentPos).." to "..serialize(targetPos).." at alt: "..tostring(cruiseAlt))
            segmentTime, currentSpeed = computeSegmentDuration(i, segment, segmentDistance, currentSpeed)
            totalTime = totalTime + segmentTime
            previousSegmentPos = targetPos
        elseif segment.type and segment.type == 'transition' then
            -- Transition: straight line from atmo to space
            targetPos = segment.target
            segmentDistance = tonumber(vector.dist(targetPos, previousSegmentPos)) or 0
            segmentTime, currentSpeed = computeSegmentDuration(i, segment, segmentDistance, currentSpeed)
            totalTime = totalTime + segmentTime
            previousSegmentPos = targetPos
        elseif segment.type and segment.type == 'reentry' then
            -- Re-entry: straight line (controlled descent)
            targetPos = segment.target
            segmentDistance = tonumber(vector.dist(targetPos, previousSegmentPos)) or 0
            segmentTime, currentSpeed = computeSegmentDuration(i, segment, segmentDistance, currentSpeed)
            totalTime = totalTime + segmentTime
            previousSegmentPos = targetPos
        elseif segment.type and segment.type == 'orbit' then
            -- Orbital segment: arc distance at orbital altitude
            targetPos = segment.target
            local body = findClosestBody(previousSegmentPos)
            local orbitAlt = segment.altitude or (body.radius * 0.1) -- default ~10% above surface
            segmentDistance = getArcDistance(previousSegmentPos, targetPos, body, orbitAlt)
            segmentTime, currentSpeed = computeSegmentDuration(i, segment, segmentDistance, currentSpeed)
            totalTime = totalTime + segmentTime
            previousSegmentPos = targetPos
        elseif segment.type and segment.type == 'space' then
            -- Space travel: straight line distance
            targetPos = segment.target
            segmentDistance = tonumber(vector.dist(targetPos, previousSegmentPos)) or 0
            segmentTime, currentSpeed = computeSegmentDuration(i, segment, segmentDistance, currentSpeed)
            totalTime = totalTime + segmentTime
            previousSegmentPos = targetPos
        elseif segment.type and segment.type == 'agg' then
            -- AGG hover/descent: vertical or near-vertical
            targetPos = segment.target
            -- segmentDistance = tonumber(vector.dist(targetPos, previousSegmentPos)) or 0
            -- local aggAccel = math.min(2.0) -- AGG typically ~2 m/s²
            -- totalTime = totalTime + segmentTime
            previousSegmentPos = targetPos
            currentSpeed = 0 -- reset speed for landing
        elseif segment.type and segment.type == 'end' then
            -- Final destination marker
            previousSegmentPos = segment.target
        end

        recordNextSegment(segment, segmentTime)
        routeSummary = routeSummary .. tostring(segment.type).."("..tostring(round(segmentDistance,1)).."m,"..tostring(round(segmentTime,1)).."s)"
        if i ~= #gCache.apRouteType then routeSummary = routeSummary .. " > " end
        --p("Segment "..i..": "..tostring(segment.type)..", Distance: "..tostring(round(segmentDistance,2)).." m, Time: "..tostring(round(segmentTime,2)).." s")
    end
    --p("TotalTime: "..tostring(round(totalTime,1)).."s, Summary: "..routeSummary)

    local totalFormatted = clock(totalTime)
    local nextFormatted = nil
    if nextSegmentTime ~= nil and nextSegmentName ~= nil and nextSegmentName ~= '' then
        nextFormatted = tostring(nextSegmentName).." "..clock(nextSegmentTime)
    end

    return totalFormatted, nextFormatted
end

-- Estimate seconds until the construct enters or exits the nearest atmosphere.
-- Used to trigger the reentry/transition phase change in onTimerAPU.
function timeToAtmosphere()
    if constructData == nil then return nil end
    local body = constructData.body or findClosestBody(constructData.constructPosition)
    if body == nil or not bodyHasAtmo(body) then return "N/A" end

    local bodyRadius = body.radius or 0
    local atmoAltitude = body.atmoAltitude or ((body.atmoRadius or bodyRadius) - bodyRadius)
    if atmoAltitude == nil or atmoAltitude <= 0 then return nil end

    if constructData.altitude ~= nil and constructData.altitude <= atmoAltitude then
        return "inAtmo"
    end

    local atmoRadius = body.atmoRadius or (bodyRadius + atmoAltitude)
    if atmoRadius <= 0 then return nil end

    local epsilon = (constants and constants.epsilon) or 1e-6
    local directionVec = constructData.worldVelocity
    local distance = select(1, vectorToSphere(directionVec:normalize(), nil, atmoRadius, nil))
    if distance == nil then return nil end

    local speedAlong = directionVec:len() or 0
    local minSpeed = 1
    if speedAlong <= minSpeed then return clock(0) end

    local timeSeconds = distance / speedAlong
    if timeSeconds ~= timeSeconds or timeSeconds < 0 then return nil end

    return clock(timeSeconds)
end

----------------
-- WIDGET SVG --
----------------
local sqrt, rad, atan, format, clamp, concat = math.sqrt, math.rad, math.atan, string.format, utils.clamp, table.concat

--local function dotVec(x1,y1,z1,x2,y2,z2)
--    return x1*x2 + y1*y2 + z1*z2
--end
--
local function normalizeVec(x,y,z)
    local l = sqrt(x*x + y*y + z*z)
    return x/l, y/l, z/l
end

-- Euclidean length of a 3-D vector (scalar components).
local function vectorLen(x,y,z)
    return sqrt(x * x + y * y + z * z)
end

-- Scale a 3-D vector by a scalar factor.
local function multiplyVec(x,y,z,factor)
    return x*factor, y*factor, z*factor
end

-- Transform a world-space vector into construct-local space by solving the
-- orientation matrix. Used for SVG overlay projections.
local function world2local(x,y,z)
    local v = DULibrary.systemResolution3({cWORx, cWORy, cWORz},{cWOFx, cWOFy, cWOFz},{cWOUPx, cWOUPy, cWOUPz},{x,y,z})
    return v[1],v[2],v[3]
end

---Build and return the full HUD SVG string for this tick.
---Delegates to HUD.update() which assembles all panels (AP status, route info,
---speed/altitude bars, menu overlays) into a single SVG document.
---Returns "" when the HUD is hidden or the core is not linked.
function WidgetsPlusPlusCustom.SVG_Update(self)
    --[[
    --DUSystem.print("1")
    local deg2px = self.height / self.vFov
    local near = 0.1
    local far = 100000000.0
    local aspectRatio = self.height / self.width
    local tanFov = 1.0 / math.tan(rad(self.vFov) * 0.5)
    local field = -far / (far - near)
    local af = aspectRatio*tanFov
    local nq = near*field
    local camWP = DUSystem.getCameraWorldPos()
    local camWPx, camWPy, camWPz = camWP[1], camWP[2], camWP[3]
    local camWF = DUSystem.getCameraWorldForward()
    local camWFx, camWFy, camWFz = camWF[1], camWF[2], camWF[3]
    local camWR = DUSystem.getCameraWorldRight()
    local camWRx, camWRy, camWRz = camWR[1], camWR[2], camWR[3]
    local camWU = DUSystem.getCameraWorldUp()
    local camWUx, camWUy, camWUz = camWU[1], camWU[2], camWU[3]
    --DUSystem.print("2")
    local cWP = DUConstruct.getWorldPosition()
    local cWPx, cWPy, cWPz = cWP[1], cWP[2], cWP[3]
    local cWOUP = DUConstruct.getWorldOrientationUp()
    local cWOF = DUConstruct.getWorldOrientationForward()
    local cWOR = DUConstruct.getWorldOrientationRight()
    local cWOUPx, cWOUPy, cWOUPz = cWOUP[1], cWOUP[2], cWOUP[3] --getConstructWorldOrientationUp
    local cWOFx, cWOFy, cWOFz = cWOF[1], cWOF[2], cWOF[3] --getConstructWorldOrientationForward
    local cWORx, cWORy, cWORz = cWOR[1], cWOR[2], cWOR[3] --getConstructWorldOrientationRight
    --DUSystem.print("3")
    local function l2W(ox,oy,oz)
        local x = ox * cWORx + oy * cWOFx + oz * cWOUPx + cWPx
        local y = ox * cWORy + oy * cWOFy + oz * cWOUPy + cWPy
        local z = ox * cWORz + oy * cWOFz + oz * cWOUPz + cWPz
        return x,y,z
    end
    
    local vx, vy, vz = 0, 0, 0
    local sx, sy, sz = 0, 0, 0
    local sPX, sPY = 0, 0
    local dist = 0
    
    local SVGind = 0
    --DUSystem.print("4")
    local function projection2D(posX, posY, posZ)
        posX = posX - camWPx
        posY = posY - camWPy
        posZ = posZ - camWPz
        vx = posX * camWRx + posY * camWRy + posZ * camWRz
        vy = posX * camWFx + posY * camWFy + posZ * camWFz
        vz = posX * camWUx + posY * camWUy + posZ * camWUz
        sx = (af * vx)/vy
        sy = ( -tanFov * vz)/vy
        sz = ( -field * vy + nq)/vy
        sPX, sPY = (sx+1)*self.width*0.5, (sy+1)*self.height*0.5 -- screen pos X Y
        dist = sqrt(posX*posX + posY*posY + posZ*posZ) -- distance from camera to pos
        return sPX, sPY
    end
    --DUSystem.print("5")
    local function buildLine(x,y,z,color,startPosX,startPosY)
        local spd = vectorLen(x,y,z)
        local maxSafeVel = 1000
        local scale1 = 3 / math.log(maxSafeVel)
        local len = clamp(math.log(math.abs(spd)+1)*scale1,0,42)
        --DUSystem.print("spd="..spd)

        local tsx, tsy, tsz = normalizeVec(x,y,z)
        local tsx, tsy, tsz = multiplyVec(tsx, tsy, tsz,len)
        tsx, tsy, tsz = l2W(tsx, tsy, tsz)
        local endPosX, endPosY = projection2D(tsx, tsy, tsz)
        endPosX = tostring(endPosX) ~= "-nan(ind)" and endPosX or startPosX
        endPosY = tostring(endPosY) ~= "-nan(ind)" and endPosY or startPosY
        --DUSystem.print(endPosX.." / "..endPosY)
        return format('<line x1="%.2f" y1="%.2f" x2="%.2f" y2= "%.2f" stroke="%s" stroke-width="3"/>', startPosX, startPosY, endPosX, endPosY, color)
    end

    local SVG = {}
    SVGind = SVGind + 1
    SVG[SVGind] = format('<svg style="position: absolute; left:0px; top:0px" viewBox="0 0 %.1f %.1f" >', self.width, self.height)
    --DUSystem.print("6")
    local startPosX, startPosY = projection2D(cWPx, cWPy, cWPz)
    SVGind = SVGind + 1
    SVG[SVGind] = format('<text x="%.2f" y="%.2f" font-size="50" text-anchor="middle" font-family="Play" alignment-baseline="middle" stroke-width="0" fill="red">O</text> ', startPosX, startPosY)
    
    SVGind = SVGind + 1
    SVG[SVGind] = buildLine(TargetSpeed[1], TargetSpeed[2], TargetSpeed[3],"blue",startPosX,startPosY)
    SVGind = SVGind + 1
    local x,y,z = world2local(-ThrustAcc[1], -ThrustAcc[2], -ThrustAcc[3])
    SVG[SVGind] = buildLine(x,y,z,"red",startPosX,startPosY)
    SVGind = SVGind + 1
    x,y,z = world2local(-BrakeAcc[1], -BrakeAcc[2], -BrakeAcc[3])
    SVG[SVGind] = buildLine(x,y,z,"green",startPosX,startPosY)


    SVGind = SVGind + 1
    SVG[SVGind] = '</svg>'
    return concat(SVG)
    --return ''
    ]]
    -- For Testing purposes, return early with some wrapper
    --local SVG = format('<svg style="position: absolute; left:0px; top:0px" viewBox="0 0 %.1f %.1f" >', self.width, self.height) .. HUD:update() .. '</svg>'
    --return SVG

    --return '<svg style="position: absolute; left:0px; top:0px" viewBox="0 0 1920.0 1080.0" ><text x="409.49" y="261.79" font-size="50" text-anchor="middle" font-family="Play" alignment-baseline="middle" stroke-width="0" fill="red">O</text> <line x1="409.49" y1="261.79" x2="409.49" y2= "261.79" stroke="red" stroke-width="3"/></svg>'
    --[[
    return [[<svg style="position: absolute; left:0px; top:0px" viewBox="0 0 1920.0 1080.0" >
    <text x="409.49" y="261.79" font-size="50" text-anchor="middle" font-family="Play" alignment-baseline="middle" stroke-width="0" fill="red">O</text> <line x1="409.49" y1="261.79" x2="409.49" y2= "261.79" stroke="red" stroke-width="3"/>
    </svg]]
    --[[
    return [[<div style="position: absolute; left:30px; top:70px" viewBox="0 0 1920.0 1080.0" >
            Hello1<br>
            Status:<span style="color: orangered;">Not Seated</span><br>
            Hello2
    </div]]
    return HUD:update()
end


--##################################################
--src\\globals.lua
--##################################################
---Central shared-state table for the autopilot and HUD.
---All autopilot functions read/write this table instead of using module-level
---variables so the state is easy to inspect in the debug overlay.
---
---Key fields (see inline comments below for the full list):
---  apRouteType       -- array of route-stage tables built by planRoute()
---  apMode            -- current AP sub-mode string ('standby','Orbit','Space Braking',...)
---  altitudeHold      -- true when the craft is holding a fixed altitude (manual mode)
---  orbitalHold       -- true while maintaining a circular orbit
---  followMode        -- true while following the seated player on foot
---  brakeTrigger      -- true once the descent brake sequence has started
---  spaceBrakeTrigger -- true once the space-approach brake sequence has started
---  initTurn          -- true during the initial turn/level phase after AP engage
---  spaceCapable      -- true if rear space engines were detected at init
---  safetyThrottle    -- true when throttle-burn-protection has taken over
---  aggAP             -- true when AGG is active AND target is a surface (used for
---                       approach/landing logic; AP never changes AGG altitude itself)
globals = {
    unitShown = false,
    --radarBox = true,
    manualOrbitAlt = 0,
    targetOrbitAlt = 100000,
    --userMaxSpaceSpeed = userMaxSpaceSpeed,
    --maxSpaceSpeed = 20000,
    --maxPitch = maxPitch,
    --maxRoll = maxRoll,
    --wingStallAngle =  wingStallAngle,
    --shieldManage = shieldManage,
    spaceCapable = spaceCapable,
    --hoverHeight = hoverHeight,
    --autoThrottleProtection = autoThrottleProtection,
    safetyThrottle = false,
    collisionBrake = false,
    verticalState = false,
    brakeState = false,
    aggAP = false,
    --slowFlat = true,
    waterAlt = -10000000,
    waterMode = false,
    waterState = false,
    --autoAGG = autoAGGAdjust,
    followMode = false,
    followReposition = false,
    inAtmo = false,
    altitudeHold = false,
    orbitalHold = false,
    inOrbit = false,
    radialOut = false,
    radialIn = false,
    targetPitch = 0,
    orbitPitch = 0,
    holdAltitude = 2500,
    aimTarget = 'none',
    boostMode = 'all',
    orbitLock = false,
    brakeTrigger = false,
    spaceBrakeTrigger = false,
    stallProtect = false,
    smoothClimb = false,
    targetThrottleOne = 0,
    targetThrottleTwo = 0,
    targetThrottleThree = 0,
    waitForBubble = false,
    lastProjectedDistance = 10000000,
    missedTarget = false,
    horizontalStopped = false,
    apMode = 'standby',
    rotationDampening = true,
    arMode = 'none',
    radialMode = 'none',
    cameraAim = false,
    debug = false,
    collision = nil,
    initTurn = nil,
    farSide = nil,
    nearSide = nil,
    collisionAlert = false,
    lenTest = 0,
    advAtmoEngines = false,
    advSpaceEngines = false,
    showAltitude = true,

    tankData = tankData,

    maxPrimaryKP = {0,0,0,0},
    maxSecondaryKP = {0,0,0,0},
    maxTertiaryKP = {0,0,0,0},
    maxDefaultKP = {0,0,0,0},
    radarA = false,
    radarSt = false,
    radarD = false,
    radarF = false,
    radarAl = false,
    radarSp = false,

    target = vec3(),

    -- Custom added globals
    autoStartTime = 0,
    apRouteType = {},
}

--##################################################
--src\\exports.lua
--##################################################

defaultPOS = 1 --export: Your Default Target Location or Home Base. '::pos{0,2,24.1067,88.1581,-0.0886}'. make sure the POS has '' around it.
--if defaultPOS == 1 then
--    defaultPOS =   vec3(_construct.getWorldPosition())       --'::pos{0,2,24.4452,87.9785,-0.0010}'
--end
spaceCapableOverride = false --export: (Space Capable Ship Override) true/false -- (average ships do not need this) is your ship space capable with a gyro? Space capability is auto detected from rear facing engines. if you use a gyro to get to space, the auto detection may not work, so set this to true if the ship says your not space capable when using AP, when you really are.
hoverHeight = 10 --export: (Hover Height) 0-50 default hover height to goto when unlocking parking mode (G key)
throttleBurnProtection = true --export: (Auto Throttle Burn Protection) true/false -- takes over the throttle/braking when you are going to exceed your ships burn speed in atmo. (only when already in atmo, it does not prevent you from coming in to atmo too fast if manually transitioning from space to atmo)
maxPitch = 35 --export: (Max Pitch) set between 5-80, 35 is default.
maxRoll = 45 --export: (Max Roll) set between 5-80, 45 is default.
wingStallAngle = 35 --export: (Wing Stall Angle) 25-60. what angle do a majority of your wings stall? 25-60. Ailerons 30, Wings 55, Stabilizers 70. Set slightly below the stall angle of your main lift source. or split the difference if a mix. if you notice your ship "skids" in atmo, your wings are stalling, reduce this number.
shieldManage = true --export: (Auto Shield Management) true/false , let the ship handle shield control on off/resistance management/venting.
maxSpaceSpeed = 0 --export: (Max Space Speed) in km/h (max speed you want to go in space, not ships capable max speed) 0 for ships max capable speed, or if your selected speed exceeds ships capability, ships max speed will be used.
radarOn = false --export: (Radar Widget) true/false -- if radar attached, start with radar widget open (open close widget with /radar command)	
autoAGGAdjust = true --export: when AGG is active, have the AP automatically control it or not. either way it will try to land in the bubble and catch you.
pitchSpeedFactor = 0.8 --export: This factor will increase/decrease the player input along the pitch axis<br>(higher value may be unstable)<br>Valid values: Superior or equal to 0.01
yawSpeedFactor =  1 --export: This factor will increase/decrease the player input along the yaw axis<br>(higher value may be unstable)<br>Valid values: Superior or equal to 0.01
rollSpeedFactor = 1.5 --export: This factor will increase/decrease the player input along the roll axis<br>(higher value may be unstable)<br>Valid values: Superior or equal to 0.01

brakeSpeedFactor = 3 --export: When braking, this factor will increase the brake force by brakeSpeedFactor * velocity<br>Valid values: Superior or equal to 0.01
brakeFlatFactor = 1 --export: When braking, this factor will increase the brake force by a flat brakeFlatFactor * velocity direction><br>(higher value may be unstable)<br>Valid values: Superior or equal to 0.01

autoRoll = false --export: [Only in atmosphere]<br>When the pilot stops rolling,  flight model will try to get back to horizontal (no roll)
autoRollFactor = 2 --export: [Only in atmosphere]<br>When autoRoll is engaged, this factor will increase to strength of the roll back to 0<br>Valid values: Superior or equal to 0.01

turnAssist = true --export: [Only in atmosphere]<br>When the pilot is rolling, the flight model will try to add yaw and pitch to make the construct turn better<br>The flight model will start by adding more yaw the more horizontal the construct is and more pitch the more vertical it is
turnAssistFactor = 2 --export: [Only in atmosphere]<br>This factor will increase/decrease the turnAssist effect<br>(higher value may be unstable)<br>Valid values: Superior or equal to 0.01

torqueFactor = 2 --export: Force factor applied to reach rotationSpeed<br>(higher value may be unstable)<br>Valid values: Superior or equal to 0.01

-- FIX: Space /goto stop distance increased to 5000 m.
-- When the pilot uses /goto with a space coordinate the craft must stop before
-- reaching the exact point so it doesn't overshoot into an obstacle or a station.
-- 5000 m (5 km) gives a safe buffer while still being close enough to be useful.
-- Pilots can change this value here; it applies to all space-target arrivals.
spacePointOffset = 5000 --export: (Autopilot Space Point Offset) in meters, how far from the target point to stop

--##################################################
--src\\events\\keyboard.lua
--##################################################
inputs = {
    pitch = 0,
    roll = 0,
    yaw = 0,
    brake = 0,
    manualBrake = false,
    brakeLock = false,
    up = false,
    down = false,
    left = false,
    right = false,
    alt = false,
    shift = false,
    mouseLeft = false,
    arrowLeft = false,
    arrowRight = false,
    arrowUp = false,
    arrowDown = false,
}
--[[
-- function onShiftUp()
--     inputs.shift = false
-- end

-- function onShiftDown()
--     inputs.shift = true
-- end

-- function onAltUp()
--     inputs.alt = false
-- end

-- function onAltDown()
--     inputs.alt = true
-- end

-- function onMouseUp()
--     inputs.mouseLeft = false
-- end

-- function onMouseDown()
--     inputs.mouseLeft = true
-- end

-- function onAlt1()
--     if inputs.shift then
--         HUD.toggleMainMenu()
--     else
--         print("2")
--         AutoPilot:toggleState()
--     end
-- end

-- function onAlt2()
--     local gCache = globals
--     local _inputs = inputs
--     gCache.manualOrbitAlt = 0

--     if not gCache.altitudeHold and not gCache.followMode then
--         if not _inputs.shift then
--             gCache.holdAltitude = constructData.altitude
--             gCache.altitudeHold = true
--         else
--             if player.isSeated() == false then
--                 gCache.followMode = true
--             else
--                 print('not on Remote, follow disabled')
--             end
--         end
--     else
--         if not gCache.altitudeHold and gCache.followMode then
--             gCache.followMode = false
--         elseif gCache.altitudeHold and not gCache.followMode then
--             gCache.altitudeHold = false
--         end
--     end
-- end

-- function onAlt3()
--     local gCache = globals
--     gCache.manualOrbitAlt = 0
--     if not gCache.orbitalHold then
--         if gCache.spaceCapable then
--             resetModes()
--             gCache.orbitalHold = true
--             setTargetOrbitAlt()
--         else
--             print('Space thrust not detected: Orbital Hold Disabled')
--             gCache.orbitalHold = false
--         end
--     else
--         gCache.orbitalHold = false
--     end
-- end

-- function onAlt4()
--     local gCache = globals
--     if not gCache.radialOut and not gCache.radialIn and not gCache.cameraAim then
--         gCache.radialMode = 'radial out'
--         gCache.radialOut = not gCache.radialOut
--     elseif gCache.radialOut then
--         gCache.radialMode = 'radial in'
--         gCache.radialOut = not gCache.radialOut
--         gCache.radialIn = not gCache.radialIn
--     elseif gCache.radialIn then
--         gCache.radialMode = 'camera aim'
--         gCache.cameraAim = not gCache.cameraAim
--         gCache.radialIn = not gCache.radialIn
--     else
--         gCache.radialMode = 'off'
--         gCache.cameraAim = not gCache.cameraAim
--     end
-- end

-- function onAlt5()
--     local gCache = globals
--     if gCache.boostMode == 'all' then
--         gCache.boostMode = 'primary'
--     elseif gCache.boostMode == 'primary' then
--         gCache.boostMode = 'hybrid'
--     elseif gCache.boostMode == 'hybrid' then
--         gCache.boostMode = 'locked'
--     else gCache.boostMode = 'all'          
--     end
-- end

-- function onAlt6()
--     globals.slowFlat = not globals.slowFlat
-- end

-- function onAlt7()
--     local gCache = globals
--     if gCache.arMode == 'none' then
--         gCache.arMode = 'planets'
--     elseif gCache.arMode == 'planets' then
--         gCache.arMode = 'moons'
--     elseif gCache.arMode == 'moons' then
--         gCache.arMode = 'both'
--     else 
--         gCache.arMode = 'none'
--     end

-- end

-- function onAlt8()
--     globals.rotationDampening = not globals.rotationDampening --useful for PvP, probably wont keep on this key?
-- end

-- function onAlt9()
--     HUD.Config.instructionsMenuVisible = not HUD.Config.instructionsMenuVisible
-- end

-- function onWarpDown() -- Warp drive v
--     if warpdrive ~= nil then warpdrive.activateWarp() end
-- end

-- function onAntigravDown() -- Antigrav v
--     if links.antigrav ~= nil then links.antigrav.toggle() end
-- end

-- function onLandingGearDown() -- Landing gear v
--     if AutoPilot.enabled then print("3"); AutoPilot:toggleState(false) end
--     AutoPilot:toggleLandingMode()
-- end

-- function onBoosterDown() -- Booster v
--     NAV:toggleBoosters()
-- end

-- function onLightDown() -- Light v
--     if unit.isAnyHeadlightSwitchedOn() == 1 then
--         unit.switchOffHeadlights()
--     else
--         unit.switchOnHeadlights()
--     end
-- end 

-- function onMmbDown() -- Stop engines v
--     NAV.axisCommandManager:resetCommand(axisCommandId.longitudinal)
-- end

-- function onMmbUp() -- Stop engines ^

-- end

-- function onUpArrowDown() -- Up Arrow v
--     inputs.up = true
--     if not HUD.Config.mainMenuVisible then
--         NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
--         NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
--         NAV.axisCommandManager:updateCommandFromActionStart(axisCommandId.vertical, 1.0)
--         globals.verticalState = true
--     end
-- end

-- function onUpArrowUp() -- Up Arrow ^
--     inputs.up = false
--     if not HUD.Config.mainMenuVisible then
--         NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
--         --NAV.axisCommandManager:updateCommandFromActionStop(axisCommandId.vertical, -1.0)
--         NAV.axisCommandManager:activateGroundEngineAltitudeStabilization(currentGroundAltitudeStabilization)
--     end
--     globals.verticalState = false
-- end

-- function onDownArrowDown() -- Down Arrow v
--     inputs.down = true
--     if not HUD.Config.mainMenuVisible then
--         NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
--         NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
--         NAV.axisCommandManager:updateCommandFromActionStart(axisCommandId.vertical, -1.0)
--         globals.verticalState = true
--     end
-- end

-- function onDownArrowUp() -- Down Arrow ^
--     inputs.down = false
--     if not HUD.Config.mainMenuVisible then
--         NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
--         --NAV.axisCommandManager:updateCommandFromActionStop(axisCommandId.vertical, 1.0)
--         NAV.axisCommandManager:activateGroundEngineAltitudeStabilization(currentGroundAltitudeStabilization)
--     end
--     globals.verticalState = false
-- end

-- function onLeftArrowDown() -- Left Arrow v
--     inputs.left = true
--     if not HUD.Config.mainMenuVisible then
--         NAV.axisCommandManager:updateCommandFromActionStart(axisCommandId.lateral, -1.0)
--     end
--     globals.lateralState = true
-- end

-- function onLeftArrowUp() -- Left Arrow ^
--     inputs.left = false
--     if not HUD.Config.mainMenuVisible then
--         NAV.axisCommandManager:updateCommandFromActionStop(axisCommandId.lateral, 1.0)
--     end
--     globals.lateralState = false
-- end

-- function onRightArrowDown() -- Right Arrow v
--     inputs.right = true
--     if not HUD.Config.mainMenuVisible then
--         NAV.axisCommandManager:updateCommandFromActionStart(axisCommandId.lateral, 1.0)
--     end
--     globals.lateralState = true
-- end

-- function onRightArrowUp() -- Right Arrow ^
--     inputs.right = false
--     if not HUD.Config.mainMenuVisible then
--     else
--         NAV.axisCommandManager:updateCommandFromActionStop(axisCommandId.lateral, -1.0)
--     end
--     globals.lateralState = false
-- end

-- function onForwardDown() -- Forward v
--     inputs.pitch = inputs.pitch - 1
-- end

-- function onForwardUp() -- Forward ^
--     inputs.pitch = 0
-- end

-- function onBackwardDown() -- Backward v
--     inputs.pitch = inputs.pitch + 1
-- end

-- function onBackwardUp() -- Backward ^
--     inputs.pitch = 0
-- end

-- function onLeftDown() -- Left v
--     inputs.roll = inputs.roll - 1
-- end

-- function onLeftUp() -- Left ^
--     inputs.roll = 0
-- end

-- function onRightDown() -- Right v
--     inputs.roll = inputs.roll + 1
-- end

-- function onRightUp() -- Right ^
--     inputs.roll = 0
-- end

-- function onYawLeftDown() -- Yaw Left v
--     inputs.yaw = inputs.yaw + 1
-- end

-- function onYawLeftUp() -- Yaw Left ^
--     inputs.yaw = 0
-- end

-- function onYawRightDown() -- Yaw Right v
--     inputs.yaw = inputs.yaw - 1
-- end

-- function onYawRightUp() -- Yaw Right ^
--     inputs.yaw = 0
-- end

-- function onGroundAltitudeDownDown() -- Altitude Down v
--     NAV.axisCommandManager:updateTargetGroundAltitudeFromActionStart(-1.0)
-- end

-- function onGroundAltitudeDownLoop() -- Altitude Down >
--     NAV.axisCommandManager:updateTargetGroundAltitudeFromActionLoop(-1.0)
-- end

-- function onGroundAltitudeUpDown() -- Altitude Up v
--     NAV.axisCommandManager:updateTargetGroundAltitudeFromActionStart(1.0)
-- end

-- function onGroundAltitudeUpLoop() -- Altitude Up >
--     NAV.axisCommandManager:updateTargetGroundAltitudeFromActionLoop(1.0)
-- end

-- function onSpeedUpDown() -- Speed Up v
--     NAV.axisCommandManager:updateCommandFromActionStart(axisCommandId.longitudinal, 5.0)
--     globals.safetyThrottle = false
-- end

-- function onSpeedUpLoop() -- Speed Up >
--     NAV.axisCommandManager:updateCommandFromActionLoop(axisCommandId.longitudinal, 1.0)
--     globals.safetyThrottle = false
-- end

-- function onSpeedDownDown() -- Speed Down v
--     NAV.axisCommandManager:updateCommandFromActionStart(axisCommandId.longitudinal, -5.0)
--     globals.safetyThrottle = false
-- end

-- function onSpeedDownLoop() -- Speed Down >
--     NAV.axisCommandManager:updateCommandFromActionLoop(axisCommandId.longitudinal, -1.0)
--     globals.safetyThrottle = false
-- end

-- function onBrakeDown() -- Brake v
--     local autoPilot = AutoPilot
--     inputs.brake = 1
--     inputs.manualBrake = true
--     autoPilot.enabled = false
--     resetAP()
--     if inputs.alt then
--         inputs.brakeLock = true
--     else
--         inputs.brakeLock = false
--     end
-- end

-- function onBrakeLoop() -- Brake >
--     local longitudinalCommandType = NAV.axisCommandManager:getAxisCommandType(axisCommandId.longitudinal)
--     if (longitudinalCommandType == axisCommandType.byTargetSpeed) then
--         local targetSpeed = NAV.axisCommandManager:getTargetSpeed(axisCommandId.longitudinal)
--         if (math.abs(targetSpeed) > constants.epsilon) then
--             NAV.axisCommandManager:updateCommandFromActionLoop(axisCommandId.longitudinal, - utils.sign(targetSpeed))
--         end
--     end
-- end

-- function onBrakeUp() -- Brake ^
--     if not inputs.alt then
--     inputs.brake = 0
--     inputs.manualBrake = false
--     end
-- end
]]

--##################################################
--src\\events\\system_flush.lua
--##################################################
function onSystemFlush()
    if (links.core ~= nil and construct ~= nil) then
        constructData = getConstructData(construct, links.core)
        applyShipInputs()
    end
end

--##################################################
--src\\events\\system_input.lua
--##################################################
--[[
    Command List                   Description                                   Usage Sample (commands not case sensitive)          
    /mainMenu                   -- toggle the main menu on and off              /mainMenu
    /scale                      -- set the hud scale                            /scale 100
    /addpos                     -- add a pos to the route                       /goto ::pos{0,2,8.6408,80.3893,22354.4102}
    /goto                       -- set target to temp point                     /goto ::pos{0,2,8.6408,80.3893,22354.4102}
    /convert                    -- converts a POS to world coords               /convert ::pos{0,2,8.6408,80.3893,22354.4102}
    /debug                      -- toggles debug on and off                     /debug
    /setMaxSpaceSpeed /setMSP   -- set Max Space Speed in km/h                  /setMSP 20000
    /setMaxPitch /setMP         -- set Max Pitch Degree                         /setMP 45
    /setMaxRoll /setMR          --  set Max Roll Degree                         /setMR 35
    /shield                     --enable or disable auto shield management      /shield
    /space                      --toggle if ship is space capable               /space
    /setHover                   --set hover height when out of parking mode     /setHover 20
    /atp                        -- enable or disable atmo Auto throttle         /atp
                                    protection. prevents accelerating
                                    past atmo burn speed
    /alt /altitude              --set specific altitude hold level. pressing    /alt 3000
                                    any movement keys after entering this will
                                    override this to your current altitude.
    /orbitAlt                   --set TargetOrbitAlt                            /orbitAlt 10000
    /radar                      --Toggle Radar Widget                           /radar
    /radarbox                   --Toggle radar hud boxes                        /radarbox
    /freeze                     --freeze player for remote use                  /freeze
    /unit
    /aggAlt                     --set Agg Altitude                              /aggAlt 5000
    /agg                        --Toggle agg on/off                             /agg

]]


-- Handle text typed into a HUD input field (route rename, config value, /goto).
-- Dispatches to the callback registered by the active menu item.
function onInput(text)
    local gCache = globals
    local autoPilot = AutoPilot
    local _hud = HUD
	local inputParts = split(text, ' ')
	local action = inputParts[1]:lower()

    if action:sub(1, 1) ~= '/' then
        if _hud.Config.mainMenuVisible then
            local menuHoveredEntity = Widgets.mainMenu.optionMenu:getHoveredEntry()
            if menuHoveredEntity ~= nil and menuHoveredEntity.actions ~= nil and menuHoveredEntity.actions.input ~= nil then
                if menuHoveredEntity.actions.input.filter ~= nil then text = menuHoveredEntity.actions.input.filter(text) end
                menuHoveredEntity.actions.input.func(text, menuHoveredEntity.actions.input.arg)
            end
        end
    else

        if action == '/togglemenu' or action == '/mainmenu' then
            _hud.toggleMainMenu()
        end

        if action == '/scale' or action == '/setscale' then
            Config:setValue(configDatabankMap.hudScale, tonumber(inputParts[2]) / 100, true)
        end
        
        if action == '/addpos' then
            if #inputParts < 2 then
                print('No target supplied')
            elseif RouteDatabase.currentEditId == nil then
                print('You must have a route open in the Main Menu before using this command')
            else
                addCustomPos(inputParts[2])
            end
        end

        if action == '/goto' then
            if #inputParts < 2 then
                print('No target supplied')
                return
            end
            if inputParts[2]:lower() == 'destination' and P.AP_destination.value ~= nil and type(P.AP_destination.value) == "table" then
                autoPilot:setTarget(vec3(P.AP_destination.value))
                resetAP() --/goto destination
                if autoPilot.targetAltitude == 0 or autoPilot.target == autoPilot.targetBody.center then
                    curTargAlt = autoPilot.targetBody.surfaceMaxAltitude
                end
                AutoPilot:toggleState(true)
                system.print([[Target Set to custom destination]])
            else
                local target = convertToWorldCoordinates2(inputParts[2])
                if target == nil then
                    print('Invalid ::pos{...} string')
                else
                    autoPilot:setTarget(target)
                    resetAP() --/goto ::pos{...}
                    if autoPilot.targetAltitude == 0 or autoPilot.target == autoPilot.targetBody.center then
                        curTargAlt = autoPilot.targetBody.surfaceMaxAltitude
                    end
                    system.print([[Target Set to ]]..inputParts[2]..[[ near ]]..autoPilot.targetBody.name..[[ ]]..autoPilot.targetLoc..[[ at ]]..autoPilot.targetAltitude..[[ m ]])
                end
            end
        end

        if action == '/convert' then
            if tostring(inputParts[2]) == nil then
            else
            system.print(tostring(convertToWorldCoordinates2(inputParts[2])))
            end
        end

        if action == '/debug' then
            gCache.debug = not gCache.debug
        end

        if action == '/setmaxspacespeed' or action == '/setmsp' then
            if tonumber(inputParts[2]) == nil then
            else
                Config:setValue(configDatabankMap.maxSpaceSpeed, tonumber(inputParts[2]), true)
                autoPilot:applyConfig()
                system.print([[Max Space Speed set to ]]..autoPilot.maxSpaceSpeed)
            end
        end

        if action == '/setmaxpitch' or action == '/setmp' then
            if tonumber(inputParts[2]) == nil then
            else
                autoPilot.userConfig.maxPitch = tonumber(inputParts[2])
                system.print([[Max Pitch set to ]]..autoPilot.userConfig.maxPitch)
                Config:setValue(configDatabankMap.maxPitch, autoPilot.userConfig.maxPitch, true)
            end
        end

        if action == '/setmaxroll' or action == '/setmr' then
            if tonumber(inputParts[2]) == nil then
            else
                autoPilot.userConfig.maxRoll = tonumber(inputParts[2])
                system.print([[Max Roll set to ]]..autoPilot.userConfig.maxRoll)
                Config:setValue(configDatabankMap.maxRoll, autoPilot.userConfig.maxRoll, true)
            end
        end

        if action == '/shield' then
            autoPilot.userConfig.shieldManage = not autoPilot.userConfig.shieldManage
            if autoPilot.userConfig.shieldManage then
                print('Shield management enabled')
            else
                print('Shield management disabled')
            end
            Config:setValue(configDatabankMap.shieldManage, autoPilot.userConfig.shieldManage, true)
        end

        if action == '/space' then
            autoPilot.userConfig.spaceCapableOverride = not autoPilot.userConfig.spaceCapableOverride   -- might just auto detect if space engines?
            if not autoPilot.userConfig.spaceCapableOverride then
                print('Space function disabled')
            else
                print('Space function enabled')
            end
            Config:setValue(configDatabankMap.spaceCapableOverride, autoPilot.userConfig.spaceCapableOverride, true)
        end
        
        if action == '/sethover' then
            if tonumber(inputParts[2]) == nil then
            else
                -- Disabling because I want to control hover height from NEXUS
                --autoPilot:setHoverHeight(tonumber(inputParts[2]))
                --system.print([[Hover height set to ]]..autoPilot.userConfig.hoverHeight)
            end
        end

        if action == '/atp' then
            autoPilot:toggleThrottleBurnProtection()
            if autoPilot.userConfig.throttleBurnProtection then
                print('Auto throttle burn protection enabled')
            else
                print('Auto throttle burn protection disabled')
            end
        end

        if action == '/alt' or action == '/altitude' then
            if tonumber(inputParts[2]) == nil then
            else  
            gCache.holdAltitude = tonumber(inputParts[2])
            system.print([[Altitude hold set to ]]..gCache.holdAltitude)
            end
        end

        if action == '/orbitalt' then
            if gCache.oribtalHold then
                if tonumber(inputParts[2]) == nil then
                    print('Error: did not enter a number')
                else  
                gCache.manualOrbitAlt = tonumber(inputParts[2])
                system.print([[Orbit Alt set to ]]..gCache.manualOrbitAlt)
                setTargetOrbitAlt()
                end
            else
            print('Error: Engage orbital hold mode first.')
            end
        end

        if action == '/radar' then -- toggle Radar Panel
            Radar:toggleWidget()
        end

        if action == '/radarbox' then
            Radar:toggleBoxes()
        end

        if action == '/unit' then
            _hud.toggleUnitWidget()
        end

        if action == '/freeze' then
            if getPlayerData().playerFrozen == true then
                player.freeze(false)
            else
                player.freeze(true)
            end
            print([[Frozen = ]] ..tostring(getPlayerData().playerFrozen))
        end

        if action == '/aggalt' then
            if links.antigrav ~= nil then
                if tonumber(inputParts[2]) == nil then
                    print('Error: did not enter a number')
                else  
                    links.antigrav.setTargetAltitude( tonumber(inputParts[2]) )
                    system.print([[AGG Alt set to ]]..tonumber(inputParts[2]))
                end
            end
        end

        if action == '/agg' then
            if links.antigrav ~= nil then
                links.antigrav.toggle()
            end
        end

        if action == '/inatmo' then
            print(gCache.inAtmo)
            print(links.shield.isActive())
        end

    end

end

--##################################################
--src\\events\\system_update.lua
--##################################################
apIteration = 0

---Master game-tick callback.  Fired every frame by NEXUS via WidgetsPlusPlusCustom.onUpdate().
---
---Execution order each tick:
---  1. Increment apIteration counter (used for periodic tasks like planRoute every 100 ticks).
---  2. If core is linked: refresh constructData, playerData, AggData, WarpData snapshots.
---  3. Call HUD:update() to render the screen overlay.
---  4. If AP is enabled: NAV:update(), Radar:update().
---  5. Sync AutoPilot.landingMode with the autoLand export variable.
---  6. Every 100 ticks while AP is on: re-run planRoute() to handle position changes.
---  7. Call onTimerAPU() for the full AP state machine.
---  8. Update the `axis` table: zero all axes when AP/follow/orbit is active (AP owns
---     the engines), otherwise read raw joystick/gamepad values from system.getAxisValue().
function onSystemUpdate()
    apIteration = apIteration + 1
    --[[
        onSystemUpdate
        triggered on-update
    ]]
    --print("telemeter: "..tostring(telemeter~=nil).." vbooster: "..tostring(vBooster~=nil).." hover: "..tostring(hover~=nil).." hasGndDet: "..tostring(hasGndDetect).."iSeeGround: "..tostring(withinParkingRange()))
    --NAV.axisCommandManager:activateGroundEngineAltitudeStabilization()
    --NAV.axisCommandManager:setTargetGroundAltitude(0)
    --print("targetGroundAlt: "..tostring(NAV.axisCommandManager.targetGroundAltitude).." Gnd.ground: "..tostring(Gnd.ground))
    --local lastState = Config:getDynamicValue(configDatabankMap.apState)
    --print("lastState: "..tostring(lastState))

    if (links.core ~= nil and construct ~= nil) then
        constructData = getConstructData(construct, links.core)
        playerData = getPlayerData()
        AggData = getAggData()

        WarpData = getWarpData()
        local gCache = globals

        HUD:update()
        if AutoPilot.enabled then
            NAV:update()
            Radar:update()
        end
        --Electronics:update() TODO re-Enable?

        --Custom Modifications to sync to -- hud
        --TODO I don't understand this line? why did I add this?
        if AutoPilot.landingMode ~= autoLand then AutoPilot.landingMode = autoLand end

        if AutoPilot.enabled then
            local iteration = apIteration % 100
            if iteration == 0 then AutoPilot.planRoute() end
        else
            inputs.brake = 0
        end

        onTimerAPU()

        -- FIX: Sync verticalState and lateralState from key inputs every tick.
        --
        -- ROOT CAUSE of manual space flight not working:
        --   applyEngineCommands gates vertical strafe engines behind gCache.verticalState
        --   and lateral strafe engines behind gCache.lateralState.  Both flags are
        --   initialised to false in the globals table and were NEVER set to true anywhere
        --   in the live code path (the blocks that set them were commented out).
        --   Result: pressing up/down/left/right sets inputs.up etc. but the engine
        --   commands always receive vec3() (zero), so the engines never fire.
        --
        -- FIX:
        --   Drive verticalState and lateralState from inputs AND the joystick axes
        --   (axis.updownAxis, axis.leftrightAxis) every tick.  This covers keyboard,
        --   gamepad, and HOTAS inputs simultaneously.
        --
        --   When the AP is active we leave them false so the AP retains full authority
        --   over vertical/lateral engines (it drives them via axisCommandManager directly).
        --   followMode and orbitalHold also suppress manual strafe for the same reason.
        --
        --   Also drive the NAV axisCommandManager vertical/lateral commands from keyboard
        --   presses so cruise-mode constructs respond correctly.
        local gCache = globals
        if not AutoPilot.enabled and not gCache.followMode and not gCache.orbitalHold then
            -- Vertical: up arrow / joystick axis 6
            local vertInput = (inputs.up and 1 or 0) - (inputs.down and 1 or 0)
                            + (axis.updownAxis or 0)
            gCache.verticalState = (vertInput ~= 0)
            if vertInput ~= 0 then
                -- Tell the NAV system the pilot wants vertical motion.
                -- Reset to throttle mode (not cruise) so composeAxisAccelerationFromThrottle
                -- produces the correct acceleration for the vertical strafe engines.
                NAV.axisCommandManager:updateCommandFromActionStart(
                    axisCommandId.vertical, utils.clamp(vertInput, -1, 1))
            else
                NAV.axisCommandManager:updateCommandFromActionStop(axisCommandId.vertical, 0)
            end

            -- Lateral: strafe left/right / joystick axis 5
            local latInput = (inputs.right and 1 or 0) - (inputs.left and 1 or 0)
                           + (axis.leftrightAxis or 0)
            gCache.lateralState = (latInput ~= 0)
            if latInput ~= 0 then
                NAV.axisCommandManager:updateCommandFromActionStart(
                    axisCommandId.lateral, utils.clamp(latInput, -1, 1))
            else
                NAV.axisCommandManager:updateCommandFromActionStop(axisCommandId.lateral, 0)
            end
        else
            -- AP / follow / orbit active: clear manual strafe so the AP keeps authority.
            gCache.verticalState = false
            gCache.lateralState  = false
        end
        -- End vertical/lateral state sync


        --[[
        Axis	Description	        Dir
        Axis0	Roll	            +
        Axis1	Pitch	            +
        Axis2	Yaw	                +
        Axis3	Throttle	        -
        Axis4	Brake	            -
        Axis5	Strafe Left/Right	?1
        Axis6	Vertical Up/Down	?1
        Axis7	Custom2	?1
        Axis8	Custom2	?1
        Axis9	Custom2	?1
        ]]

        if AutoPilot.enabled or gCache.followMode or gCache.orbitalHold then
            axis = {
                rollAxis = 0,
                pitchAxis = 0,
                yawAxis = 0,
                updownAxis = 0,
                leftrightAxis = 0,
                forwardbackAxis = 0,
                brakeAxis = 0,
                throttle1Axis = 0,
                throttle2Axis = 0,
                throttle3Axis = 0
            }
        else
            axis = {
                rollAxis = -system.getAxisValue(0),
                pitchAxis = -system.getAxisValue(1),
                yawAxis = system.getAxisValue(2),
                throttle1Axis = system.getAxisValue(3),
                brakeAxis = -system.getAxisValue(4),
                leftrightAxis = system.getAxisValue(5),
                updownAxis = system.getAxisValue(6),
                forwardbackAxis = system.getAxisValue(7),
                throttle2Axis = system.getAxisValue(8),
                throttle3Axis = system.getAxisValue(9)
            }
        end
    end
end


--##################################################
--src\\events\\timer_apu.lua
--##################################################
---Main autopilot processing loop.
---Called every game tick from onSystemUpdate() when the core is linked.
---
---Responsibilities (in order):
---  1. Cast collision-detection rays and flag gCache.collision / farSide / nearSide.
---  2. Build the dynamic SVG overlay (dynamicSVG).
---  3. Run follow-mode logic (keep craft near the seated player on foot).
---  4. Apply throttle-burn-protection in atmosphere.
---  5. Manage shield resistances and auto-venting (if shieldManage is on).
---  6. Run altitude-hold PID (altHold) and orbit-hold logic.
---  7. Run the main AP state machine: determine brakeCtrl, set throttle, handle
---     transitions between atmo / reentry / space / orbit / landing phases.
---  8. Check arrival conditions and call autoPilot:onPointReached() when done.
---  9. Run initTurn: level the craft and face the target before engine engagement.
---
---Key globals read/written here:
---  gCache (globals table), autoPilot (AutoPilot object), constructData, AggData,
---  inputs.brake, brakeCtrl, SpdControl, NAV.axisCommandManager.
function onTimerAPU()
    --[[
        onSystemUpdate > onTimerAPU
        triggered on-update
    ]]

    local gCache = globals
    local aCache = axis
    local autoPilot = AutoPilot
    local AggData = AggData
    local constructData = constructData
    gCache.collision, gCache.farSide, gCache.nearSide = castIntersections(nil,nil,1.1)
    gCache.collisionAlert = false
    dynamicSVG()
    gCache.apOverridePoint = nil

    local curAltitude = constructData.altitude
    local curTargAlt = autoPilot.targetAltitude

    local distToPassPlanet = autoPilot.targetLoc == 'surface' and distanceAlongVelocityToPoint(constructData.constructPosition, constructData.worldVelocityDirection, autoPilot.targetBody.center) or nil
    local distToPass = distanceAlongVelocityToPoint(constructData.constructPosition, constructData.worldVelocityDirection, autoPilot.target)
    local distToAPTarget = vector.dist(constructData.constructPosition, autoPilot.target)

    --Return if not in Autopilot (For NEXUS integration) FIXME
    if not autoPilot.enabled then return end
    --p("apRouteType: "..serialize(gCache.apRouteType).."type: "..type(gCache.apRouteType))
    -- if next(gCache.apRouteType) == nil then
    --     gCache.apRouteType = {
    --         { type = 'start', target = constructData.constructPosition }
    --     }
    --     --p("apRouteType2: "..serialize(gCache.apRouteType))
    -- end

    -- Autopilot Started remove the "start" piece of the route 
    local r1 = next(gCache.apRouteType)
    --p("aproutetype: "..serialize(r1))
    if r1 ~= nil and gCache.apRouteType[r1].type == 'start' then
        table.remove(gCache.apRouteType, r1)
    end
   
    if gCache.followMode then
        local shipDist = vector.dist(constructData.constructPosition,playerData.playerPosition)
        local playerSpeed = playerData.playerVelocity:len()*3.6
        local shipSpd = 20 + playerSpeed - (20 - math.min(shipDist-50,20))
        if playerSpeed == 0 then
            shipSpd = 20
        end
        if shipDist > 200 then
            gCache.followReposition = true
            NAV.axisCommandManager:setTargetGroundAltitude(40)
            if autoPilot.landingMode then
                autoPilot:toggleLandingMode(false)
            end
        end

        if gCache.followReposition then
            NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(shipSpd))
            if constructData.constructSpeed*3.6 > shipSpd+10 then
                inputs.brake = 1
            else
                inputs.brake = 0
            end
        end

        if gCache.followReposition == true and shipDist < 50 and playerSpeed < 30 then
            NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(0))
            if not autoPilot.landingMode then
                autoPilot:toggleLandingMode(true)
            end
            gCache.followReposition = false
        end
    end

    if gCache.safetyThrottle and (system.getMouseWheel() ~= 0 or gCache.orbitalHold) then
        if not inputs.manualBrake then
            inputs.brake = 0
        end
        gCache.safetyThrottle = false
    end

    if autoPilot.enabled then
        inputs.brake = 0
        --NAV.axisCommandManager:setTargetGroundAltitude(40)
        if gCache.brakeTrigger then
            if constructData.vertSpeed*3.6 < -20 then
                --debugPrint("Ground Engines Engaged")
                --NAV.axisCommandManager:setTargetGroundAltitude(Gnd.max and Gnd.max*0.41 or 30)
                NAV.axisCommandManager:setTargetGroundAltitude(curAltitude)
                NAV.axisCommandManager:activateGroundEngineAltitudeStabilization()
                --NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
                --NAV.axisCommandManager:updateCommandFromActionStart(axisCommandId.vertical, 1.0)
            else
                --debugPrint("Ground Engines Disengaged")
                --NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
                NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
                NAV.axisCommandManager:setTargetGroundAltitude(-1)
            end
        end
    end
   
    if constructData.atmoDensity > 0 then
        gCache.inAtmo = true else
        gCache.inAtmo = false
    end

    if autoPilot.userConfig.throttleBurnProtection then --Atmo throttle overspeed protection
        if not autoPilot.enabled and not autoPilot.landingMode and not gCache.orbitalHold and not inputs.manualBrake then
            local cPitch = utils.round(constructData.rpy.pitch)
            if constructData.atmoDensity >= 0.05 or (gCache.inAtmo and constructData.vertSpeed*3.6 < -100) then
                if constructData.constructSpeed*3.6 > (constructData.burnSpeed*3.6) or gCache.safetyThrottle then
                    gCache.safetyThrottle = true
                    if controlMode() == 'cruise' then
                        swapControl()
                    end
                    if constructData.atmoDensity < 0.05 and cPitch > 5 then
                    else
                        NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle((constructData.burnSpeed*3.6)-100))
                    end
                end
                if gCache.safetyThrottle then
                    if constructData.constructSpeed*3.6 > (constructData.burnSpeed*3.6)-50 then
                        brakeCtrl = 32 -- not AP
                        inputs.brake = 1
                    else
                        brakeCtrl = 33 -- not AP
                        inputs.brake = 0
                    end
                end
            end
        else
            gCache.safetyThrottle = false
        end
    end
    
    if links.shield ~= nil and autoPilot.userConfig.shieldManage == true then
		--system.print(shield.getResistancesCooldown())
		local srp = links.shield.getResistancesPool()
		local csr = links.shield.getResistances() --CurrentShieldResistances
		local rcd = links.shield.getResistancesCooldown() --ResistanceCooldown
		local shp = links.shield.getShieldHitpoints() --shield hitpoints
        local mshp = links.shield.getMaxShieldHitpoints()
        local sHealth = ((shp/mshp)*100)

		if links.shield.getStressHitpointsRaw() == 0 then
    		srp = srp / 4
    		-- Set shield resistances evenly.
    		-- Returns 0 on fail and 1 on success
			if (csr[1] == srp and csr[2] == srp and csr[3] == srp and csr[4] == srp) or rcd ~= 0 then --if resistances are already balanced, dont waste the resistance timer.
			--do nothing
			else
    		links.shield.setResistances(srp,srp,srp,srp) --if they need to be balanced and timer is up, do so.
			end
		else
    		-- Get damage type ratios out of 100%
    		local srr = links.shield.getStressRatioRaw()
    		-- Set shield resistances based on damage type percentages
			if (csr[1] == (srp*srr[1]) and csr[2] == (srp*srr[2]) and csr[3] == (srp*srr[3]) and csr[4] == (srp*srr[4])) or rcd ~= 0 then -- If ratio hasent change, or timer is not up, dont waste the resistance change timer.
		     --do nothing
			else --If stress ratio has changed, and the reset timer is up, update resistances.
    			links.shield.setResistances(srp*srr[1],srp*srr[2],srp*srr[3],srp*srr[4])
			end
		end

		if shp == 0 and links.shield.getVentingCooldown() == 0 then --vent if shield goes down and venting is available
			links.shield.startVenting()
		end
		
		if constructData.pvpZone == true and links.shield.isActive() == false then
			links.shield.activate()
		elseif constructData.pvpZone == false and links.shield.isActive() == true then
			links.shield.deactivate()
		end		
	end             

    if not autoPilot.enabled then
        gCache.apMode = 'Off'
    end
 

    if inputs.pitch ~= 0 and not autoPilot.enabled then 
        gCache.holdAltitude = curAltitude
    end
    
    if links.antigrav ~= nil then
        if AggData.aggState == true and autoPilot.userConfig.autoAGG == true and autoPilot.targetLoc == 'surface' then
            gCache.aggAP = true
        else
            gCache.aggAP = false
        end
    else 
        gCache.aggAP = false
    end

    -- FIX 4: Detect AGG being turned off mid-flight and release ground engines.
    -- When aggAP was true last tick and is now false the ground altitude stabilisation
    -- that was active for the AGG approach must be deactivated.  Without this the
    -- hover/vertical-booster engines keep trying to hold the last AGG target altitude
    -- and prevent the craft from descending to land normally.
    if gCache.aggAPPrev == true and gCache.aggAP == false then
        NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
        NAV.axisCommandManager:setTargetGroundAltitude(-1)
        debugPrint("AGG deactivated mid-flight: releasing ground engine altitude stabilisation")
    end
    gCache.aggAPPrev = gCache.aggAP  -- cache for transition detection next tick

    if autoPilot.enabled or gCache.altitudeHold then --TODO customizable max speed / or burnSpeed
        altHold()
    end

    if not gCache.orbitalHold or gCache.apMode ~= 'Orbit' then
        gCache.inOrbit = false
    end

    if gCache.orbitalHold or gCache.apMode == 'Orbit' then
        local atmoAlt = constructData.body.atmoRadius - constructData.body.radius
        local surfaceAlt = constructData.body.surfaceMaxAltitude
        local orbitAltT = constructData.orbitFocus.orbitAltTarget -- altitude of apo / peri, whichever comes first
        local orbitSpd = constructData.orbitFocus.orbitSpeed * 3.6 --km/h orbit spd of apo/peri, whichever comes first
        local apo = constructData.orbitalParameters.apoapsis.altitude
        local peri = constructData.orbitalParameters.periapsis.altitude
        local tApo = constructData.orbitalParameters.timeToApoapsis
        local tPer = constructData.orbitalParameters.timeToPeriapsis
        brakeCtrl = 0 -- Orbiting
        inputs.brake = 0

        if gCache.apMode == 'Orbit' then
            if math.abs(getVelocityTargetAngle()) > 2 then
                brakeCtrl = 0.1 -- orbit path > 2 degrees off from target point.
                inputs.brake = 1
            end
        end

        if apo > surfaceAlt and peri > surfaceAlt then
            gCache.inOrbit = true
        else
            gCache.inOrbit = false
        end

        if controlMode() == 'cruise' then
            swapControl()
        end


        if gCache.inOrbit then
            if apo < gCache.targetOrbitAlt-100 then
                if tPer < 5 then
                    apoUp = true
                end
            end

            if (apo < gCache.targetOrbitAlt-100 and apoUp == true) or (peri < gCache.targetOrbitAlt-100 and periUp == true) then
                SpdControl = '2'-- apo/peri low
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0.1)
            else
                periUp = false
                apoUp = false
                SpdControl = '3'-- normal orbit??
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
            end
            if apo > gCache.targetOrbitAlt+100 then
                if tPer < 5 then
                    lastPeri = peri
                    apoDown = true
                end
            end
            if apoDown then
                if lastPeri > peri + 50 then
                    apoDown = false
                end
            end
            if apo > gCache.targetOrbitAlt+100 and apoDown == true then
                brakeCtrl = 'apoDwn'
                inputs.brake = 1
            else
                lastPeri = peri+1000
                apoDown = false
            end

            if peri < gCache.targetOrbitAlt-100 then
                if tApo < 5 then
                    periUp = true
                end
            end
            if peri > gCache.targetOrbitAlt+100 then
                if tApo < 5 then
                   lastApo = apo
                    periDown = true
                end
            end

            if periDown then
                if lastApo > apo + 50 then
                    periDown = false
                end
            end

            if peri > gCache.targetOrbitAlt+100 and periDown == true then
                brakeCtrl = 3 -- periDwn
                inputs.brake = 1
            else
                lastApo = apo+1000
                periDown = false
            end

        else -- not in orbit
            if not gCache.inAtmo and curAltitude >= gCache.targetOrbitAlt then
                if constructData.constructSpeed*3.6 >= orbitSpd then
                    brakeCtrl = 1 -- faster than orbit, higher than orbit.
                    inputs.brake = 1
                end
            end
            if constructData.vertSpeed*3.6 < -400 then
                brakeCtrl = 2 -- not orbit falling fast
                inputs.brake = 1
            end


            if constructData.constructSpeed > 10 and orbitSpd ~= orbitSpd then -- not in orbit
                -- when orbitSpd is NaN determine if braking is needed
                local targetOrbitSpeed = getOrbitalSpeed(gCache.targetOrbitAlt, autoPilot.targetBody) or 300
                local spaceDecel = (LastMaxBrakeInSpace or 0) / (coreMass or 1) -- m/s²
                local brkTime2OrbitSpd = fn((Kinematic.accelTime(constructData.constructSpeed, -spaceDecel, targetOrbitSpeed)))
                local brkDist2OrbitSpd = fn((Kinematic.accelDist(constructData.constructSpeed, -spaceDecel, brkTime2OrbitSpd)))
                --p("brakeDist: "..tostring(brkDist2OrbitSpd).." time: "..tostring(brkTime2OrbitSpd))
                if distToPassPlanet and distToPassPlanet > 0 then
                    -- about to pass target body
                    if constructData.constructSpeed > targetOrbitSpeed and brkDist2OrbitSpd*1.1 >= distToPassPlanet then
                        brakeCtrl = 2.1 -- approaching: slow down to drop into orbit speed
                        inputs.brake = 1
                    end
                elseif distToPassPlanet and distToPassPlanet < 0 then
                    -- already passed target body (or velocity pointing in random direction)
                    if constructData.constructSpeed > targetOrbitSpeed then
                        brakeCtrl = 2.2 -- passed: slow down to orbit speed
                        inputs.brake = 1
                    end
                end
            end

            local tavCheck = {x = math.abs(targetAngularVelocity.x), y = math.abs(targetAngularVelocity.y), z = math.abs(targetAngularVelocity.z)}
            local aligned = (tavCheck.x < 0.008 and  tavCheck.y < 0.008 and tavCheck.z < 0.008)

            if unit.getAtmosphereDensity() > 0.05 then
                SpdControl = '4'--orbit: still atmo
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle())
            else -- in space
                if orbitAltT > gCache.targetOrbitAlt-100 and curAltitude < gCache.targetOrbitAlt-5 then
                    SpdControl = '5'--apo/peri high
                    NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                elseif orbitAltT < (gCache.targetOrbitAlt-100)  then
                    SpdControl = '6'--apo/peri low
                    if aligned or constructData.vertSpeed*3.6 < 0 then
                        NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(orbitSpd))
                    else
                        NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0.3)
                    end
                else
                   SpdControl = '7'-- normal orbit
                   NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(orbitSpd))
                end
            end
        end
    end

    if (autoPilot.enabled or gCache.altitudeHold or gCache.orbitalHold) and gCache.inAtmo and getVelocityAngle() > autoPilot.userConfig.wingStallAngle then
        gCache.stallProtect = true
    else
        gCache.stallProtect = false
    end
    
    if autoPilot.enabled then
        if inputs.brakeLock then
            inputs.brakeLock = false
        end
        local body = constructData.body
        local targetBody = autoPilot.targetBody
        sameBody = body.bodyId == targetBody.bodyId

        local projDist = projectedDistance(autoPilot.target)
        local altDiff = (constructData.altitude - getAltitude(autoPilot.target))
        if gCache.safetyThrottle == true then
            gCache.safetyThrottle = false
        end
        setTargetOrbitAlt()

        if not autoPilot.targetIsLastPoint then
            -- Still more points left in autopilot route
            if autoPilot.targetLoc == 'space' then
                if vector.dist(autoPilot.target,constructData.constructPosition) < 10000 then
                    debugPrint('Reached space waypoint, moving to next')
                    autoPilot.onPointReached()
                end
            end
            if autoPilot.targetLoc == 'surface' then
                if sameBody and projDist < 1000 then
                    debugPrint('Reached atmo waypoint, moving to next')
                    autoPilot.onPointReached()
                end
            end
        end
        
        if gCache.apMode ~= 'Orbit' then
            brakeCtrl = 4 -- autopilot
            inputs.brake = 0
        end

        if gCache.aggAP then
            gCache.holdAltitude = AggData.aggAltitude
        else
            -- Pitch up to and maintain this altitude to prevent from colliding with static constructs
            local surfMax = body.surfaceMaxAltitude or 100000
            local buildMax = body.maxStaticAltitude or 100000
            buildMax = math.min(surfMax+1300, buildMax+300)
            gCache.holdAltitude = math.max(buildMax,curTargAlt+1000)
            -- if body.hasAtmosphere then
            --     --gCache.holdAltitude = math.max(math.max(body.surfaceMaxAltitude+1500,curTargAlt+1000), body.atmoAltitude*0.5)
            -- else
            --     gCache.holdAltitude = math.max(body.surfaceMaxAltitude+3000,curTargAlt+1000)
            -- end
        end

        if targetBody.bodyId ~= body.bodyId and not gCache.spaceCapable then
            print('Ship not space capable, shutting down AP')
            autoPilot:toggleState(false) --not space capable
        end

        --if gCache.aggAP then
        --    links.antigrav.setTargetAltitude((targetBody.atmoRadius - targetBody.radius)+1000)
        --end

        if not gCache.spaceCapable then
            if not sameBody or curTargAlt > (targetBody.atmoRadius - targetBody.radius) then
            print('point on other planet, ship currently set to not space capable.')
            autoPilot:toggleState(false) --not space capable
            end
        end
        
        local reEntryTrigger = false
        if gCache.apMode == 'reEntry' then
            reEntryTrigger = true
        end

        if (math.abs(constructData.forwardSpeed) + math.abs(constructData.lateralSpeed)) < 3 then
            gCache.horizontalStopped = true 
        else
            gCache.horizontalStopped = false
        end

        gCache.apFarSide = false -- body inbetween us and target
        -- Body in the path to AP Target?
        local behindPlanet = false
        local toAPTarget = vectorToPoint2(autoPilot.target)
        local blockingBody, bodyFar, bodyNear, toPassCenter = castIntersections(nil, toAPTarget, 1.1, false)
        -- p("blockingBody: "..tostring(blockingBody ~= nil).." bodyFar: "..tostring((bodyFar and round(bodyFar) or nil)).." bodyNear: "..tostring((bodyNear and round(bodyNear) or nil)).." toPassCenter: "..tostring(round(toPassCenter))..(blockingBody and (blockingBody.name and " blockingBody: "..tostring(blockingBody.name)) or (blockingBody.id and " blockingBody: "..tostring(blockingBody.id)) or ""))
        if blockingBody and bodyFar and not bodyNear and toPassCenter > 0 then
            -- Inside the body already and not past center, re-cast smaller sphere
            -- p("smaller sphere: "..tostring(blockingBody ~= nil).." bodyFar: "..tostring((bodyFar and round(bodyFar) or nil)).." bodyNear: "..tostring((bodyNear and round(bodyNear) or nil)).." toPassCenter: "..tostring(round(toPassCenter))..(blockingBody and (blockingBody.name and " blockingBody: "..tostring(blockingBody.name)) or (blockingBody.id and " blockingBody: "..tostring(blockingBody.id)) or ""))
            -- p("Re-casting intersections with smaller sphere")
            blockingBody, bodyFar, bodyNear = castIntersections(nil, toAPTarget, 1)
        end
        if (bodyNear or (bodyFar and toPassCenter > 0)) and distToAPTarget > toPassCenter then
            behindPlanet = true
            gCache.apBlockingBody = blockingBody
            gCache.apFarSide = true
        else
            -- p("Not behind planet anymore")
        end

        local otherSide = false -- degree rotation around planet
        if autoPilot.targetLoc == 'space' then
        elseif sameBody and autoPilot.targetLoc == 'surface' then
            -- same planet on surface
            local angleBehind = 18--degrees behind horizon
            if getTargetWorldAngle() > angleBehind then
                otherSide = true
            end
        else
            if getTargetWorldAngle() > 80 and vector.dist(body.center,constructData.constructPosition) < body.radius*2 then
                otherSide = true
            end
        end

        -- AP Math / constants
        local orbitOffset = 2000
        local orbitSpeed = constructData.orbitFocus.orbitSpeed
        local tooFast2Orbit = constructData.constructSpeed > orbitSpeed*1.1
        local belowOrbitMax = curAltitude < gCache.targetOrbitAlt + orbitOffset

        local burnSpeedKmh = (constructData.burnSpeed or 0) * 3.6
        local constructSpeedKmh = (constructData.constructSpeed or 0) * 3.6
        local vertSpeedRawKmh = (constructData.vertSpeed or 0) * 3.6
        local vertSpeedKmh = math.abs(vertSpeedRawKmh)
        local brakeDist = constructData.brakes.distance or 0
        local paddedBDist = brakeDist * 1.5
        local orbAlt = (gCache.targetOrbitAlt + orbitOffset)
        local targetPoint = gCache.apOverridePoint or autoPilot.target
        local velocityAngle = getSpaceVelocityAngleTo(targetPoint)
        local wrongWay = velocityAngle > 90

        -- Re-entry logic
        local allowReentry = not gCache.aggAP and body.hasAtmosphere and autoPilot.targetLoc == 'surface'
        local rightDistance = (math.max(paddedBDist, curAltitude * 4) >= projDist) and (projDist > (curAltitude * 2)) -- if very thick atmosphere, head into atmo earlier, also don't aim straight down
        local reEntryWindow = not wrongWay and rightDistance and ((sameBody and curAltitude < gCache.targetOrbitAlt + orbitOffset) or reEntryTrigger or (sameBody and gCache.inOrbit))
        local reEntryStable = gCache.inAtmo and constructData.atmoDensity > 0.02 and constructSpeedKmh <= burnSpeedKmh and vertSpeedKmh <= 50

        --[[
        Atmo
            Normal
        Space
            straight
        Planetary
            up Into orbit
            Orbit
            re-entry
            horizon orbital insertion
            avoidance
            Low Alt Station
        ]]

        -- AP Logic decisions
        local reEntryLock = allowReentry and ((not gCache.inAtmo and reEntryWindow) or (gCache.apMode == 'reEntry' and not reEntryStable))
        local atmoOnly = not reEntryLock and (not gCache.spaceCapable or (sameBody and gCache.inAtmo and not otherSide and autoPilot.targetLoc == 'surface'))
        local intoSpace = not atmoOnly and (not sameBody or autoPilot.targetLoc == 'space')
        local upIntoOrbit = not atmoOnly and belowOrbitMax and ((sameBody and not intoSpace and (otherSide or not body.hasAtmosphere)) or (intoSpace and behindPlanet))
        local stayInOrbit = gCache.orbitLock and ((sameBody and curAltitude < gCache.targetOrbitAlt + (orbitOffset*10)) or (intoSpace and behindPlanet))
        local approachOrbitHorizon = not upIntoOrbit and sameBody and behindPlanet and autoPilot.targetLoc == 'surface' and not belowOrbitMax
        local routeAround = behindPlanet and not atmoOnly and not upIntoOrbit and not approachOrbitHorizon
        local goStraight = not behindPlanet and not atmoOnly and not upIntoOrbit and not approachOrbitHorizon and not routeAround

        gCache.apLogic = {
            reEntryLock = {state = reEntryLock, desc = "Forced Re-entry", short = "ReEntry"},
            atmoOnly = {state = atmoOnly, desc = "Stay in Atmosphere", short = "Atmo"},
            intoSpace = {state = intoSpace, desc = "Go into Space", short = "Space"},
            upIntoOrbit = {state = upIntoOrbit, desc = "Climb into Orbit", short = "Orbit"},
            stayInOrbit = {state = stayInOrbit, desc = "Stay in Orbit", short = "StayOrb"},
            approachOrbitHorizon = {state = approachOrbitHorizon, desc = "Approach Orbit via Horizon", short = "Horizon"},
            routeAround = {state = routeAround, desc = "Route Around Planet", short = "Around"},
            goStraight = {state = goStraight, desc = "Go Straight to Target", short = "Straight"},
            string = function()
                local str = ""
                if gCache.apLogic then
                    for k, v in pairs(gCache.apLogic) do
                        if k ~= "string" and type(v) == "table" and v.state then
                            str = str .. " " .. v.short .. ":" .. tostring(v.state)
                        end
                    end
                end
                return str
            end
        }
        -- p("routeAround: "..tostring(routeAround).." atmoOnly: "..tostring(atmoOnly).." intoSpace: "..tostring(intoSpace).." upIntoOrbit: "..tostring(upIntoOrbit).." stayInOrbit: "..tostring(stayInOrbit).." approachOrbitHorizon: "..tostring(approachOrbitHorizon))


        if not gCache.brakeTrigger then
            -- set apMode
            --p("samebody: "..tostring(sameBody).." behindPlanet: "..tostring(behindPlanet).." apMode: "..tostring(gCache.apMode).." targetLoc: "..tostring(autoPilot.targetLoc))
            if reEntryLock then
                gCache.orbitLock = false
                gCache.apMode = 'reEntry'
            elseif (atmoOnly and not gCache.aggAP) or not gCache.spaceCapable then
                -- don't go into space
                gCache.apMode = 'Atmo Travel'
                -- gCache.apFarSide = false
                gCache.apHorizonAlt = nil
            elseif intoSpace and gCache.inAtmo and gCache.smoothClimb then
                -- Not really used currently because smoothClimb is never set
                gCache.apMode = 'Transition'
            elseif not stayInOrbit and ((approachOrbitHorizon and (not belowOrbitMax or tooFast2Orbit)) or routeAround) then
                gCache.apMode = 'Horizon'
                gCache.orbitLock = false
                -- gCache.apFarSide = true
                local targetPos = autoPilot.target
                local originPos = constructData.constructPosition
                if approachOrbitHorizon then
                    --local dist = vector.dist(autoPilot.target, originPos)--??targetBody.center
                    --local bodyGravity = targetBody.gravity or 9.81
                    --local AltOffsetForGravity = bodyGravity * 200 * math.min(4, dist / 200000)
                    local arrivalAlt = getSafeOrbitAltitude(targetBody)
                    gCache.apHorizonSpd = getOrbitalSpeed(arrivalAlt, targetBody)
                    gCache.apHorizonAlt = arrivalAlt
                    local apAimPoint, isHorizon = overHorizon(targetBody, arrivalAlt, originPos, targetPos)
                    --p("apAimPoint: "..tostring(apAimPoint).." FarSide: "..tostring(isHorizon))
                    if apAimPoint and isHorizon then
                        local distance = vector.dist(apAimPoint, originPos)
                        local mass = coreMass or 1
                        local spaceAccel = (tonumber(gCache.maxDefaultKP[3]) or 0) / math.max(mass, 1)
                        local spaceDecel = ((LastMaxBrakeInSpace or 1) / mass)*0.8 -- m/s² reduced by 20% for safety margin
                        local gravityDoubleAlt = getGravityAtAltitude(targetBody, (arrivalAlt or 0) * 2)
                        local effectiveSpaceDecel = math.max(spaceDecel - gravityDoubleAlt, 0) -- net m/s² after accounting for gravity at 2x arrival altitude
                        local maxSpeed = (tonumber(unitData.maxSpeedkph) or 0) / 3.6  -- m/s
                        local endSpeed = gCache.apHorizonSpd
                        
                        local startSpeed = constructData and constructData.constructSpeed or 0
                        if startSpeed < maxSpeed -4 then
                            local timeBreakdown, speedProfile, distanceBreakdown = computeBurnProfile(distance, startSpeed, maxSpeed, endSpeed, spaceAccel, effectiveSpaceDecel)
                            -- local iteration = apIteration % 100
                            -- if iteration == 0 then 
                            --     --p("BurnProfile: Time: "..tostring(round(timeBreakdown.accel or 0,1)).." , "..tostring(round(timeBreakdown.cruise or 0,1)).." , "..tostring(round(timeBreakdown.brake or 0,1)).." Speed: "..tostring(round(speedProfile.start or 0,1)).." , "..tostring(round(speedProfile.peak or 0,1)).." , "..tostring(round(speedProfile.final or 0,1)).." Distance: "..tostring(round(distanceBreakdown.accel or 0,1)).." , "..tostring(round(distanceBreakdown.cruise or 0,1)).." , "..tostring(round(distanceBreakdown.brake or 0,1)).." totalDist: "..tostring(round(distance,1)))
                            -- end
                            startSpeed = speedProfile.peak or startSpeed
                        end
                        local apAimLifted, drop = pointAtBrakingHorizon(targetBody, arrivalAlt, originPos, targetPos, startSpeed, endSpeed, spaceDecel)
                        if apAimLifted then
                            -- local iteration = apIteration % 100
                            -- if iteration == 0 then 
                            -- elseif iteration == 1 then 
                            --     local hx, hy, hz = apAimPoint:unpack()
                            --     system.setWaypoint(string.format('::pos{0,0,%.2f,%.2f,%.2f}', hx, hy, hz))
                            -- elseif iteration == 50 then 
                            --     local hx, hy, hz = apAimLifted:unpack()
                            --     system.setWaypoint(string.format('::pos{0,0,%.2f,%.2f,%.2f}', hx, hy, hz))
                            -- end

                            apAimPoint = apAimLifted
                            --local apAimLifted = pointAtHorizon(body, (altitude or 0) + extra, origin, targetPos)
                            gCache.apHorizonAltLifted = drop
                        end
                        --p("Aim extra high: "..tostring(drop).." m")
                    end
                    gCache.apOverridePoint = apAimPoint
                    -- gCache.apFarSide = isHorizon
                    -- SetWaypoint
                    -- if gCache.apOverridePoint then
                    --     local hx, hy, hz = gCache.apOverridePoint:unpack()
                    --     system.setWaypoint(string.format('::pos{0,0,%.2f,%.2f,%.2f}', hx, hy, hz))
                    --     --p("SetHorizonPoint"..tostring(gCache.apHorizonAlt))
                    -- end
                elseif routeAround and blockingBody then
                    local horizonPoint = nil
                    local horizonAlt = getSafeOrbitAltitude(blockingBody)+20000
                    horizonPoint = pointAtHorizon(blockingBody, horizonAlt, originPos, targetPos)

                    if horizonPoint then
                        gCache.apOverridePoint = horizonPoint
                        gCache.apHorizonAlt = horizonAlt
                        gCache.apHorizonAltLifted = 20000
                        gCache.apHorizonSpd = nil
                    else
                        gCache.apOverridePoint = nil
                    end
                end
            elseif gCache.apMode == 'standby' or 
            (not gCache.spaceBrakeTrigger and intoSpace and goStraight) then
                -- p("previous apMode: "..tostring(gCache.apMode))
                gCache.apMode = 'Transfer'
                gCache.orbitLock = false
            elseif gCache.aggAP and AggData.aggBubble then
                gCache.spaceBrakeTrigger = false
                gCache.apMode = 'agg'
            -- elseif (not gCache.inAtmo and (math.max(constructData.brakes.distance*1.5,(gCache.targetOrbitAlt+orbitOffset)*4) >= projDist) and ((curAltitude < gCache.targetOrbitAlt+orbitOffset and sameBody) or reEntryTrigger or (sameBody and gCache.inOrbit))) and not gCache.aggAP and body.hasAtmosphere and autoPilot.targetLoc == 'surface' then
            --     --TODO (SAGA) do a check for if moon/asteroid or space points later and have different reaction since you cant reenter.
            --     gCache.orbitLock = false
            --     gCache.apMode = 'reEntry'
            elseif not gCache.aggAP and gCache.spaceCapable and (
                stayInOrbit or upIntoOrbit
                -- (sameBody and belowOrbitMax and
                --     (otherSide or not targetBody.hasAtmosphere)
                -- ) or
                -- (not sameBody and otherSide)
            ) then
                --elseif ((behindPlanet and sameBody and curAltitude < gCache.targetOrbitAlt+2000) or (behindPlanet and not sameBody) or gCache.orbitLock) or (sameBody and curAltitude < gCache.targetOrbitAlt+2000 and not targetBody.hasAtmosphere)and not gCache.aggAP and gCache.spaceCapable then
                gCache.orbitLock = true
                gCache.apMode = 'Orbit'
            elseif gCache.spaceBrakeTrigger and not gCache.inAtmo then
                -- AI module to try and determine if orbit has been achieved while braking
                local capturedOrbit = false
                if sameBody and autoPilot.targetLoc == 'surface' then
                    local orbitalParams = constructData.orbitalParameters
                    local orbitFocus = constructData.orbitFocus
                    if orbitalParams and orbitFocus then
                        local orbitSpd = orbitFocus.orbitSpeed or 0
                        local peri = orbitalParams.periapsis and orbitalParams.periapsis.altitude or nil
                        local apo = orbitalParams.apoapsis and orbitalParams.apoapsis.altitude or nil
                        local targetAlt = gCache.targetOrbitAlt or 0
                        local minAlt = body.hasAtmosphere and body.atmoRadius - body.radius or body.surfaceMaxAltitude
                        if orbitSpd > 0 and peri and apo and peri > minAlt and apo > minAlt then
                            -- in some form of orbit
                            --local verticalDrift = math.abs(constructData.vertSpeed or 0)
                            --local verticalTolerance = 10
                            local distWindow = distToPassPlanet ~= nil and math.abs(distToPassPlanet) <= math.max(2500, (constructData.constructSpeed or 0) * 12) or false-- within 12 seconds worth of travel distance

                            local speedError = math.abs((constructData.constructSpeed or 0) - orbitSpd)
                            local speedTolerance = math.max(15, orbitSpd * 0.05)

                            --local aboveDesired = curAltitude >= targetAlt + orbitOffset
                            local orbitAltTarget = orbitFocus.orbitAltTarget
                            --local inTargetBand = orbitAltTarget and math.abs(orbitAltTarget - targetAlt) <= math.max(500, targetAlt * 0.1) or peri >= targetAlt - 250 -- within 10% or 500m of target alt or peri is higher than target alt minus 250m
                            local isNearCircularOrbit = apo < peri * 10 -- prevent highly elliptical orbits
                            local isSmallOrbit = apo < body.radius -- outside of elipse less than planet radius
                            --if distWindow and aboveDesired and speedError <= speedTolerance and verticalDrift <= verticalTolerance and inTargetBand then
                            if distWindow and speedError <= speedTolerance and isNearCircularOrbit and isSmallOrbit then
                                capturedOrbit = true
                            end
                        end
                    end
                end

                if capturedOrbit then
                    --gCache.spaceBrakeTrigger = false
                    gCache.orbitLock = true
                    gCache.apMode = 'Orbit'
                else
                    gCache.apMode = 'Space Braking'
                end
                -- if gCache.apOverridePoint then
                --     local hx, hy, hz = gCache.apOverridePoint:unpack()
                --     system.setWaypoint(string.format('::pos{0,0,%.2f,%.2f,%.2f}', hx, hy, hz))
                --     --p("SetHorizonPoint"..tostring(gCache.apHorizonAlt))
                -- end
            end
        end
        -- p("apMode: "..gCache.apMode)
        
        -- FIX: AGG ALTITUDE CONTROL -- Hands-off: respect the pilot's manual setting.
        --
        -- The old code here called links.antigrav.setTargetAltitude() repeatedly during
        -- every autopilot tick, overriding whatever altitude the pilot had set via /aggAlt
        -- or the HUD widget.  That caused a tug-of-war: the pilot changes the AGG altitude,
        -- the autopilot immediately changes it back.
        --
        -- The fix is simple: do nothing here.  The pilot's setting persists on the AGG
        -- hardware between ticks, so we just leave it alone.
        --
        -- gCache.aggAP (set a few lines above) is still computed and used by the rest of
        -- the flight logic to know whether an active AGG bubble is available for approach
        -- and landing decisions.  Only the altitude *writes* are removed.
        --
        -- To re-enable AGG management in a future feature, add your logic here behind
        -- the autoAGGAdjust config flag so pilots can opt out.


        if gCache.apMode == 'agg' then
            local tavCheck = {x = math.abs(targetAngularVelocity.x), y = math.abs(targetAngularVelocity.y), z = math.abs(targetAngularVelocity.z)}
            local aligned = false
            if (tavCheck.x < 0.005 and  tavCheck.y < 0.005 and tavCheck.z < 0.005) or constructData.constructSpeed*3.6 < 4000 or (constructData.gravity > 0.5 and not sameBody) then
                aligned = true
            end 
            local wTargetAngle = getTargetWorldAngle()
            local orbitSpd = constructData.orbitFocus.orbitSpeed*3.6
            local aggDist = ((vector.dist(targetBody.center,constructData.constructPosition) - targetBody.radius) - AggData.aggAltitude)
            if wTargetAngle >= 0.5 and wTargetAngle < 5 and aligned then
                SpdControl = 'agg 1'
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(300))
            end  
            
            if wTargetAngle >= 5 and aligned then
                SpdControl = 'agg 2'
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(orbitSpd))
            end         
        end

        local planetDist = vector.dist(constructData.constructPosition, targetBody.center)
        if targetBody.hasAtmosphere then
            planetDist = utils.round(planetDist - (targetBody.atmoRadius*1.05))
        else
            planetDist = planetDist - (targetBody.radius*1.5)
        end

        local bdist = constructData.brakes.distance*1.3
        local dist2SurfaceMax = vectorToSphere(nil, nil, nil, body.surfaceMaxAltitude+1000)
        local dist2Atmo = body.hasAtmosphere and vectorToSphere(nil, nil, nil, body.atmoAltitude)
        if gCache.apMode == 'Transfer' or gCache.apMode == 'Horizon' or gCache.apMode == 'Space Braking' then 
            local tavCheck = {x = math.abs(targetAngularVelocity.x), y = math.abs(targetAngularVelocity.y), z = math.abs(targetAngularVelocity.z)}
            local aligned = false
            if autoPilot.targetLoc == 'surface' then
                if (tavCheck.x < 0.008 and  tavCheck.y < 0.008 and tavCheck.z < 0.008) or constructData.constructSpeed*3.6 < 4000 or (constructData.gravity > 0.5 and not sameBody and constructData.constructSpeed*3.6 < autoPilot.maxSpaceSpeed) then
                    aligned = true
                end
            end
            if autoPilot.targetLoc == 'space' then
                if (tavCheck.x < 0.008 and  tavCheck.y < 0.008 and tavCheck.z < 0.008) or constructData.constructSpeed*3.6 < 500 or (constructData.gravity > 0.5 and not sameBody and constructData.constructSpeed*3.6 < autoPilot.maxSpaceSpeed) then
                    aligned = true
                end
            end
            local velocityAngToTarg = getSpaceVelocityAngleTo()

            if gCache.aggAP and autoPilot.targetLoc ~= 'space' then
                local aggDist = ((vector.dist(targetBody.center,constructData.constructPosition) - targetBody.radius) - AggData.aggTarget)
                if gCache.aggAP and constructData.brakes.distance*1.5 >= aggDist then
                    gCache.spaceBrakeTrigger = true
                    --p("brake Triggered:9")
                    brakeCtrl = 9
                    inputs.brake = 1
                end
                if gCache.aggAP and sameBody and curAltitude <= AggData.aggTarget+100 and not AggData.aggBubble then
                    gCache.waitForBubble = true
                    SpdControl = 'agg 5'
                    NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                    brakeCtrl = 10
                    inputs.brake = 1
                else
                    gCache.waitForBubble = false
                end
            end

            if autoPilot.targetLoc == 'surface' then
                if sameBody then
                    local targetOrbitSpeed = gCache.apHorizonSpd or getOrbitalSpeed(gCache.targetOrbitAlt, targetBody) or 300
                    local spaceDecel = ((LastMaxBrakeInSpace or 0) / (coreMass or 1))*0.8 -- m/s² reduced by 20% for safety margin
                    local brkTime2OrbitSpd = fn((Kinematic.accelTime(constructData.constructSpeed, -spaceDecel, targetOrbitSpeed)))
                    --p("brakeDist: "..tostring(brkDist2OrbitSpd).." time: "..tostring(brkTime2OrbitSpd))
                    local brkDist2OrbitSpd = fn((Kinematic.accelDist(constructData.constructSpeed, -spaceDecel, brkTime2OrbitSpd)))
                    if distToPassPlanet and distToPassPlanet > 0 or distToPass and distToPass > 0 then
                        -- and distToAPTarget < body.radius * 2
                        -- about to pass target body and I'm not "way off in space"
                        if constructData.constructSpeed > targetOrbitSpeed and brkDist2OrbitSpd >= distToPassPlanet then
                            gCache.spaceBrakeTrigger = true
                            brakeCtrl = 11.11 -- approaching: slow down to drop into orbit speed
                            inputs.brake = 1
                        end
                        if bdist*1.5 >= distToPass then--and bdist*1.5 >= projDist 
                            gCache.spaceBrakeTrigger = true
                            brakeCtrl = 11.12 -- going to miss target
                            inputs.brake = 1
                        end
                    elseif distToPassPlanet and distToPassPlanet < 0 then
                        -- heading toward apoapsis or just missed the planet
                    elseif distToPass and distToPass < 0 then
                        -- missed point (or velocity pointing in random direction)
                    end

                    if body.hasAtmosphere and dist2Atmo and bdist >= dist2Atmo and constructData.constructSpeed*3.6 > constructData.burnSpeed then
                        gCache.spaceBrakeTrigger = true
                        --p("brake Triggered:11.1")
                        brakeCtrl = 11.21 -- brake for impact to atmosphere
                        inputs.brake = 1
                    end
                    if dist2SurfaceMax and bdist >= dist2SurfaceMax then
                        gCache.spaceBrakeTrigger = true
                        --p("brake Triggered:11.2")
                        brakeCtrl = 11.22 -- brake for impact to surface
                        inputs.brake = 1
                    end
                else --going somewhere else
                    if dist2SurfaceMax and bdist >= dist2SurfaceMax then
                        brakeCtrl = 11.3
                        inputs.brake = 1
                    end
                end
            elseif autoPilot.targetLoc == 'space' then
                local paddedBrkDst = constructData.brakes.distance*1.4
                local brake4Pass = distToPass and distToPass-spacePointOffset < paddedBrkDst
                --p("brake4Pass: "..tostring(brake4Pass).." distToPass: "..tostring(distToPass).." paddedBrkDst: "..tostring(paddedBrkDst))
                local sphereNear, sphereFar = vectorToSphere(nil, autoPilot.target, spacePointOffset, nil)
                local brake4Sphere = sphereNear and sphereNear > 0 and sphereNear < paddedBrkDst

                if brake4Sphere then
                    if not gCache.spaceBrakeTrigger then 
                        local reason = " approaching sphere"
                        debugPrint("brake Triggered: 11.4"..reason)
                        gCache.spaceBrakeTrigger = true
                    end
                    brakeCtrl = 11.4 -- sphere approach
                    inputs.brake = 1
                elseif brake4Pass and velocityAngToTarg < 45 and distToPass > 0 then
                    if not gCache.spaceBrakeTrigger then 
                        local reason = " Prevent passing target"
                        debugPrint("brake Triggered: 11.41"..reason)
                        gCache.spaceBrakeTrigger = true
                    end
                    brakeCtrl = 11.41 --don't pass
                    inputs.brake = 1
                end
                -- local brake4Arrive = distToAPTarget-spacePointOffset < paddedBrkDst
                -- if brake4Pass then
                --     if not gCache.spaceBrakeTrigger then 
                --         local reason = " Prevent passing target"
                --         debugPrint("brake Triggered: 11.41"..reason)
                --         gCache.spaceBrakeTrigger = true
                --     end
                --     brakeCtrl = 11.41 --don't pass
                -- elseif brake4Arrive then
                --     if not gCache.spaceBrakeTrigger then 
                --         local reason = " arriving at target"
                --         debugPrint("brake Triggered: 11.42"..reason)
                --         gCache.spaceBrakeTrigger = true
                --     end
                --     brakeCtrl = 11.42 --slow to arrive
                --     inputs.brake = 1
                -- end
            end
            local velocityAngToTarg = getSpaceVelocityAngleTo() -- angle between velocity vector and horizon or target
            if velocityAngToTarg > 50 and gCache.apMode ~= 'Space Braking' and not gCache.inAtmo then
                brakeCtrl = 12 -- wrong direction
                inputs.brake = 1
            end
           
            if not gCache.spaceBrakeTrigger then
                if constructData.constructSpeed*3.6 < autoPilot.maxSpaceSpeed and aligned or constructData.constructSpeed*3.6 < 3000 then
                    SpdControl = '8'--not SBT: accel, aligned
                    NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(autoPilot.maxSpaceSpeed))
                elseif constructData.constructSpeed*3.6 < autoPilot.maxSpaceSpeed then
                    SpdControl = '8.1'--not SBT: accel, not aligned
                    NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0.3)
                else
                    SpdControl = '8.1.1'--not SBT: at speed
                    NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                end

                if velocityAngToTarg > 0.05 and aligned and constructData.constructSpeed*3.6 >= autoPilot.maxSpaceSpeed then
                    SpdControl = '8.2'--not SBT: re-aligning maxSpd
                    NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, utils.clamp((velocityAngToTarg*0.1)-0.01,0,1))
                end

                if constructData.atmoDensity > 0.05 then
                    SpdControl = '8.3'--not SBT: in atmo
                    NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle())
                end
            else
                -- Need to behave different when brake is triggered
                if autoPilot.targetLoc == 'surface' then
                    if not gCache.aggAP then
                        if getTargetWorldAngle() > 0.5 and constructData.forwardSpeed*3.6 < 500 and aligned then
                            SpdControl = '9'
                            NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(500,constructData.forwardSpeed))
                        else
                            SpdControl = '9.1'
                            NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                        end
                    else
                        if getTargetWorldAngle() > 0.5 and constructData.forwardSpeed*3.6 < 500 and aligned and curAltitude > AggData.aggTarget+200 then
                            SpdControl = '9.2'
                            NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(500,constructData.forwardSpeed))
                        else
                            SpdControl = '9.3'
                            NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                        end
                    end
                else
                    -- Flying through space, BrakeTriggered, 
                    -- targetLoc = space
                    if velocityAngToTarg > 10 then
                        -- Flying through space, BrakeTriggered, 
                        -- targetLoc = space
                        -- velocity angle is > 10 degrees from target direction
                        NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(autoPilot.maxSpaceSpeed))
                        SpdControl = '9.51'--SBT: re-aligning
                        brakeCtrl = 12.1
                        inputs.brake = 1
                    else
                        -- Flying through space, BrakeTriggered, 
                        -- targetLoc = space
                        -- Flying toward target
                        p("here1")
                        local distance = (velocityAngToTarg < 45 and distToPass-spacePointOffset) or vector.dist(autoPilot.target,constructData.constructPosition)-spacePointOffset
                        p("here2")
                        local effectiveSpaceDecel = ((LastMaxBrakeInSpace or 1) / coreMass or 1)*0.5 -- m/s² reduced by 50% for safety margin
                        p("here3")
                        local spaceAccel = (tonumber(gCache.maxDefaultKP[3]) or 0) / math.max(coreMass or 20000000, 1)
                        p("here4")
                        local maxSpeed = (tonumber(unitData.maxSpeedkph) or 0) / 3.6  -- m/s
                        p("here5")
                        local timeBreakdown, speedProfile, distanceBreakdown = computeBurnProfile(distance, constructData.constructSpeed, maxSpeed, 0, spaceAccel, effectiveSpaceDecel)
                        local targetSpeed = speedProfile and speedProfile.peak and speedProfile.peak > 100 and speedProfile.peak or 100

                        NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(targetSpeed,constructData.forwardSpeed))
                        SpdControl = '9.52'--SBT: coast
                    end
                end
            end
        end

        -- commenting out TGS because does nothing?? its always falsy
        -- if (autoPilot.targetLoc == 'surface' and constructData.brakes.distance*1.4 >= planetDist and not sameBody) and constructData.constructSpeed*3.6 * 1000 then
        --     gCache.spaceBrakeTrigger = true
        --     brakeCtrl = 11.5
        --     inputs.brake = 1
        -- end

        if (sameBody and gCache.inAtmo and gCache.apMode ~= 'Orbit' and gCache.apMode ~= 'Landing' and autoPilot.targetLoc ~= 'space' ) or gCache.apMode == 'reEntry' then  
            if (projDist < 5000 and not gCache.brakeTrigger) then
                SpdControl = '10'--Atmo/ReEntry: approach
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(math.min(utils.round(projDist/2),500),constructData.forwardSpeed))
                if constructData.forwardSpeed*3.6 > math.min(utils.round(projDist/2),500)+100 and gCache.apMode == 'reEntry' then
                    brakeCtrl = 13
                    inputs.brake = 1 
                end
            end        
            if gCache.apMode == 'reEntry' then
                if projDist < 300 then
                    debugPrint("Brake Triggered due to low projDist on reEntry")
                    gCache.brakeTrigger = true
                end
            end
            if gCache.inAtmo and not autoPilot.waitForBubble then
                SpdControl = '11'--Atmo: burnSpeed
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle((constructData.burnSpeed*3.6)-150))
                if math.abs(getVelocityTargetAngle()) > 5 then
                    brakeCtrl = 13.1
                    inputs.brake = 1
                end

                if constructData.constructSpeed*3.6 > (constructData.burnSpeed*3.6)-100 then
                    brakeCtrl = 14
                    inputs.brake = 1
                end
                
                local braketodist = constructData.brakes.distance*1.5 >= projDist
                local closeEnough = projDist < 300 and projDist < altDiff*0.5 or (projDist<30)
                -- FIX 5: brake grace period after AP engage.
                -- When the AP is turned on while already airborne the craft may already be
                -- within braking distance of the target at the moment of engage.  Without a
                -- grace period brakeTrigger fires on the very first tick, stopping the craft
                -- before it has even started flying toward the destination.
                -- BRAKE_GRACE seconds of free flight are allowed after engage so the AP can
                -- orient and accelerate before braking logic is permitted to fire.
                local BRAKE_GRACE = 8  -- seconds (covers initTurn + initial acceleration)
                local withinGrace = gCache.apEngageTime
                    and (ArkTime - gCache.apEngageTime) < BRAKE_GRACE
                if (braketodist or closeEnough) and not withinGrace then
                    --debugPrint("Brake Triggered, slow down to target")
                    if closeEnough then
                        debugPrint("Brake Triggered due to closeEnough: "..projDist.." < "..(altDiff*0.5).." or < 30")
                    else
                        debugPrint("Brake Triggered due to brakeToDist: "..projDist.." < bDist "..(constructData.brakes.distance*1.5))
                    end
                    gCache.brakeTrigger = true
                end
            end
        end

        if gCache.apMode == 'reEntry' then
            if getTargetWorldAngle() > 1 and constructData.brakes.distance*1.5 < projDist then
                local brakeMargin, brakeDetails = brakeDist2Body(targetBody, targetBody.atmoAltitude, constructData.constructPosition, constructData.worldVelocityDirection, constructData.constructSpeed, constructData.burnSpeed, (LastMaxBrakeInSpace or 0) / math.max(coreMass or 1, 1))
                -- if brakeMargin ~= nil then
                --     --gCache.reentryBrakeMargin = brakeMargin
                --     --gCache.reentryBrakeDetails = brakeDetails
                -- else
                --     --gCache.reentryBrakeMargin = nil
                --     --gCache.reentryBrakeDetails = nil
                -- end

                --FIXME Why is this set to arbitrary 1500 value?
                local belowMargin = brakeMargin ~= nil and brakeMargin <= 1500
                -- if brakeMargin ~= nil and brakeMargin <= marginThreshold then
                --     debugPrint("Re-entry brake margin low ("..tostring(utils.round(brakeMargin)).."m)")
                -- end

                local atmoAltitude = (targetBody.hasAtmosphere and targetBody.atmoAltitude) or targetBody.surfaceMaxAltitude or 0
                local atmoThickness = targetBody.atmosphereThickness or math.max((targetBody.atmoRadius or 0) - (targetBody.radius or 0), atmoAltitude)
                local reEntryPercent = 8 -- fully pitched up by this alt.
                local targetEntryAltitude = getAltitudeForAtmospherePercent(reEntryPercent, atmoThickness, targetBody.bodyId)
                targetEntryAltitude = math.min(math.max(targetEntryAltitude, 0), atmoAltitude)
                if targetEntryAltitude == 0 then
                    targetEntryAltitude = atmoAltitude * 0.1
                end
                local reEntryAltDiff = math.max(curAltitude - targetEntryAltitude, 0)
                local blendWindow = math.max(brakeDist*4, 1) -- how close to target alt to begin pitching up
                local reEntryPitchBlend = utils.clamp(1 - (reEntryAltDiff / blendWindow), 0, 1)
                
                local reEntryTargetSpeed = math.max(((constructData.burnSpeed or 0) * 3.6) - 600, 0)
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(reEntryTargetSpeed, constructData.forwardSpeed))
                gCache.reEntryTargetSpeed = reEntryTargetSpeed
                local maxReEntryPitch = AutoPilot.userConfig.maxPitch or 45
                local blendPitch = maxReEntryPitch * reEntryPitchBlend

                SpdControl = '12' --ReEntry: falling fast
                gCache.targetPitch = blendPitch

                -- local allowedSink = -100
                -- local fallingTooFast = vertSpeedRawKmh < allowedSink
                -- if fallingTooFast then
                --     gCache.targetPitch = maxReEntryPitch
                --     SpdControl = '12' --ReEntry: falling fast
                --     --NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle(1000,constructData.forwardSpeed))
                -- else
                --     gCache.targetPitch = blendPitch
                --     SpdControl = '12.9' -- ReEntry: normal
                --     --NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, getThrottle())
                -- end
                local nearBurnSpeed = constructData.constructSpeed*3.6 >= ((constructData.burnSpeed or 0)*3.6) - 400
                if nearBurnSpeed then
                    brakeCtrl = 15
                    inputs.brake = 1
                elseif belowMargin then
                    -- Brake trajectory will collide with atmosphere before slowing enough if we don't slow soon.
                    brakeCtrl = 15.1 -- prevent atmo collision
                    inputs.brake = 1
                end
            else
                local reason = (getTargetWorldAngle() <= 1) and "low angle" or ("low projDist: "..utils.round(projDist).."< bDist "..utils.round(constructData.brakes.distance*1.5))
                debugPrint("Brake Triggered due to "..reason)--..utils.round(getTargetWorldAngle()).." bDist: "..utils.round(constructData.brakes.distance*1.5).." angle>1 "..tostring(getTargetWorldAngle() > 1).." and bDist>=projDist "..tostring(constructData.brakes.distance*1.5 >= projDist).." projDist: "..utils.round(projDist))
                gCache.brakeTrigger = true
            end
        end

        if gCache.apMode == 'Orbit' and (sameBody and not targetBody.hasAtmosphere or gCache.aggAP) then

            if math.abs(getVelocityTargetAngle()) > 5 then
                brakeCtrl = 15.1
                inputs.brake = 1
            end

            if (constructData.brakes.distance*1.4 >= (projDist)) then
                debugPrint("Brake Triggered on noAtmo body due to low projDist")
                gCache.brakeTrigger = true
            end
        end
 
        if (gCache.apMode == 'reEntry' or (sameBody and curAltitude < gCache.targetOrbitAlt + 2000)) and autoPilot.targetLoc ~= 'space' then
            if gCache.brakeTrigger then
                gCache.orbitLock = false
                local braketodist = constructData.brakes.distance*1.7 >= projDist
                local closeEnough = projDist < 300 and projDist < altDiff*0.5 or (projDist<30)
                if projDist > 1000 and not braketodist and not closeEnough then
                    debugPrint("brake Trigger Disabled > 1000m")
                    gCache.brakeTrigger = false
                end
                gCache.apMode = 'Landing'
                if gCache.lastProjectedDistance > projDist then
                    gCache.lastProjectedDistance = projDist
                end
                SpdControl = '14'
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                -- FIX 3: AGG landing altitude hold.
                -- When the AGG is active the craft should stop at aggAltitude (the pilot's
                -- set height) rather than continuing down to the surface.  Activate ground
                -- altitude stabilisation once within 500 m of the AGG target so hover and
                -- vertical-booster engines hold the craft at the correct height.
                if gCache.aggAP and AggData and AggData.aggAltitude and AggData.aggAltitude > 0 then
                    local altAboveAGG = curAltitude - AggData.aggAltitude
                    if altAboveAGG <= 500 and altAboveAGG > 0 then
                        NAV.axisCommandManager:activateGroundEngineAltitudeStabilization()
                        NAV.axisCommandManager:setTargetGroundAltitude(AggData.aggAltitude)
                        brakeCtrl = 20.1  -- diagnostic: AGG altitude hold approach
                        inputs.brake = 1
                    elseif altAboveAGG <= 0 then
                        NAV.axisCommandManager:activateGroundEngineAltitudeStabilization()
                        NAV.axisCommandManager:setTargetGroundAltitude(AggData.aggAltitude)
                        brakeCtrl = 20.2  -- diagnostic: AGG altitude hold arrived
                        inputs.brake = 1
                        NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                    end
                end
                
                if  ((not gCache.horizontalStopped) and (constructData.brakes.distance*1.4 >= (gCache.lastProjectedDistance - 150))) or (constructData.vertSpeed*3.6 < -1000) then
                    brakeCtrl = 16
                    inputs.brake = 1
                end
                if curTargAlt == 0 or autoPilot.target == targetBody.center then
                    curTargAlt = targetBody.surfaceMaxAltitude
                end
                if links.antigrav ~= nil then
                    if AggData.aggState == true and autoPilot.targetLoc == 'surface' then
                        curTargAlt = AggData.aggAltitude
                    end
                end
                if gCache.horizontalStopped then
                    if (constructData.brakes.distance*3 >= (curAltitude - curTargAlt)+300) or (constructData.vertSpeed*3.6 < -100 and (curAltitude - curTargAlt) < 400) or constructData.constructSpeed*3.6 > 1000 then
                        brakeCtrl = 17
                        inputs.brake = 1 
                    end
                    if curAltitude < curTargAlt+500 and constructData.vertSpeed*3.6 < -75 then
                        brakeCtrl = 18
                        inputs.brake = 1 
                    end
                end
                if curAltitude <= curTargAlt and constructData.vertSpeed >= 0 then
                    debugPrint("Point Reached: ???")
                    autoPilot:onPointReached()
                end

                if gCache.horizontalStopped and projDist > 300 then --TODO system to make sure you dont over pitch to return to target while braking.
                    gCache.missedTarget = true
                end
            end
        end

        -- FIX: Space target arrival check.
        -- When the pilot sets a /goto coordinate that resolves to 'space' (above the
        -- atmosphere of every body), the craft flies toward it and brakes so it stops
        -- within spacePointOffset metres of the coordinate.  spacePointOffset is set to
        -- 5000 m (5 km) -- see the export variable near the top of the file.
        -- This gives a safe stopping margin around stations, asteroids, or player targets
        -- without overshooting.  onPointReached() advances to the next waypoint in a
        -- multi-point route, or fires the arrival sound and disables the autopilot if this
        -- was the final destination.
        if autoPilot.targetLoc == 'space' then
            if vector.dist(autoPilot.target,constructData.constructPosition) <= spacePointOffset then
                debugPrint("Point Reached: Close to space target")
                autoPilot:onPointReached()
            end
        end

        if gCache.initTurn then
            -- Turn and lift off ground to prepare for flight
            SpdControl = '15 init turn'
            -- set limits
            local angleLimit = 20
            local speedLimit = 28 -- m/s (~100 km/h)
            local timeLimit = 12 -- seconds
            local releaseThrust = 0.30

            -- get current data
            local currentAngle = getTargetAngle() --TODO this should calculate being in space properly
            local thrustRatio = utils.clamp(getForwardThrustRatio(), 0, 1)
            if gCache.lastThrustRatioTick ~= ArkTime then
                gCache.thrustRatioTracker = updateThrustRatioTracker(gCache.thrustRatioTracker, thrustRatio)
                gCache.thrustRatioStable = thrustRatioChangeIsStable(gCache.thrustRatioTracker)
                gCache.lastThrustRatioTick = ArkTime
            end
            local speed = constructData.constructSpeed or 0

            -- boolean logic
            local orbit = gCache.apMode == 'Orbit'
            local nearBodySurface = curAltitude < (body.surfaceMaxAltitude + 1000)
            local need2turn = math.abs(currentAngle) > angleLimit
            local slow = speed < speedLimit
            local waitForThrust = thrustRatio < releaseThrust
            local withinTimeLimit = (ArkTime - gCache.autoStartTime) < timeLimit
            local thrustMoving = not gCache.thrustRatioStable or withinTimeLimit

            local keepActive = (not orbit or (orbit and nearBodySurface)) and slow and thrustMoving
            -- slow and (need2turn or orbit) and gCache.apMode ~= 'Orbit'
            --p("need2turn: "..tostring(need2turn).. " angle: "..tostring(utils.round(currentAngle)).. " slow: "..tostring(slow).. " speed: "..tostring(utils.round(speed)).. " waitForThrust: "..tostring(waitForThrust).. " thrustRatio: "..tostring(utils.round(thrustRatio,2)).. " keepActive: "..tostring(keepActive))

            -- FIX: Surface level-check before engine engagement.
            --
            -- PROBLEM: when sitting on the ground the AP turns to face the target before
            -- firing engines.  If adjustors are unbalanced the turn can leave the nose
            -- pitched down; engines then push the craft into the terrain.
            --
            -- FIX: Only apply the level-wait when the craft is PHYSICALLY ON THE GROUND,
            -- detected exclusively by the telemeter raycast (distance <= SURFACE_DIST).
            -- If there is no telemeter we skip the level-wait entirely -- it is safer to
            -- attempt takeoff immediately than to falsely treat an airborne craft as landed.
            --
            -- CRITICAL: Never use altitude thresholds as the ground-detection fallback.
            -- Planets like Thades have surfaceMaxAltitude ~13,690 m -- a craft at normal
            -- cruise altitude would be falsely flagged as 'on the ground', causing the AP
            -- to hold brakes and refuse to fly after a mid-air restart.
            local LEVEL_TOLERANCE = 5   -- degrees: max |pitch| or |roll| before engines engage
            local SURFACE_DIST    = 50  -- metres: telemeter hit distance that means 'on ground'

            -- Ground detection: telemeter raycast only.  No altitude-based fallback.
            -- If no telemeter is linked, onSurface remains false and level-wait is skipped,
            -- so an airborne craft always proceeds to fly immediately on AP engage.
            local onSurface = false
            if links.telemeter ~= nil then
                -- raycast() fires straight down; returns {hit=bool, distance=number, point=vec3}
                local hit = links.telemeter.raycast()
                onSurface = hit and hit.hit and hit.distance <= SURFACE_DIST
            end

            -- Read pitch and roll from constructData (updated every tick in getConstructData).
            -- pitch > 0 = nose-up, pitch < 0 = nose-down.  roll > 0 = right-wing-down.
            local currentPitch = constructData.rpy and constructData.rpy.pitch or 0
            local currentRoll  = constructData.rpy and constructData.rpy.roll  or 0
            local isLevel = math.abs(currentPitch) <= LEVEL_TOLERANCE
                         and math.abs(currentRoll)  <= LEVEL_TOLERANCE

            -- Level-wait gate: only active when on the surface AND not yet level.
            -- An airborne craft (onSurface=false) always falls through immediately to flight.
            if onSurface and not isLevel then
                keepActive = true  -- stay in initTurn; do not release to flight yet
                -- Zero throttle: prevent engines from pushing the nose into the terrain
                NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                -- Apply brakes so the craft stays put while the adjustors level it
                brakeCtrl = 19.1  -- diagnostic state code: surface level-wait
                inputs.brake = 1
                -- Hold ground altitude stabilisation so hovers/vertical-boosters keep
                -- the craft steady on uneven terrain while we wait for level
                NAV.axisCommandManager:activateGroundEngineAltitudeStabilization()
                local hoverTarget = (Gnd and Gnd.max and Gnd.max*0.41) or AutoPilot.userConfig.hoverHeight or 30
                NAV.axisCommandManager:setTargetGroundAltitude(hoverTarget)
                --debugPrint("Surface level-wait: pitch="..utils.round(currentPitch,1).." roll="..utils.round(currentRoll,1))
            end
            -- End surface level-check

            if keepActive then
                NAV.axisCommandManager:activateGroundEngineAltitudeStabilization()
                local hoverTarget = (Gnd and Gnd.max and Gnd.max*0.41) or AutoPilot.userConfig.hoverHeight or 30
                NAV.axisCommandManager:setTargetGroundAltitude(hoverTarget)

                if need2turn then
                    NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                end

                if waitForThrust then
                    brakeCtrl = 19
                    inputs.brake = 1
                end

                -- if thrustRatio > pitchStart then
                --     local pitchRange = math.max(pitchFull - pitchStart, 0.01)
                --     local ramp = utils.clamp((thrustRatio - pitchStart) / pitchRange, 0, 1)
                --     local maxPitch = AutoPilot.userConfig.maxPitch or 0
                --     gCache.targetPitch = ramp * maxPitch
                -- else
                --     gCache.targetPitch = 0
                -- end
            else
                inputs.brake = 0
                -- NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
                -- NAV.axisCommandManager:setTargetGroundAltitude(-1)
                gCache.initTurn = false
            end
        end

    end


    
    if gCache.waterMode and curAltitude < 0 and gCache.inAtmo then
        p("Water Mode Active")
        if inputs.pitch ~= 0 or gCache.verticalState then
            p("Resetting Water Altitude "..tostring(utils.round(curAltitude)))
            gCache.waterAlt = curAltitude
        end
        if not gCache.verticalState and not autoPilot.landingMode then
            p("Water Altitude Set to: "..tostring(utils.round(gCache.waterAlt)))
            if (curAltitude < gCache.waterAlt and constructData.vertSpeed*3.6 < 5) or (constructData.vertSpeed*3.6 < -5) then
                p("Ascending/decending in Water")
                gCache.waterState = true
                NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
                NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
                NAV.axisCommandManager:updateCommandFromActionStart(axisCommandId.vertical, 1.0)
            else
                p("Stable in Water")
                gCache.waterState = false
                NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
                NAV.axisCommandManager:activateGroundEngineAltitudeStabilization(currentGroundAltitudeStabilization)
                NAV.axisCommandManager:setTargetGroundAltitude(-1)
            end
        else
            NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
        end
    end

    if autoPilot.landingMode then
        -- Disabled TGS because we don't use landingMode from autopilot
        debugPrint("Landing Mode Active")
        -- NAV.axisCommandManager:setTargetSpeedCommand(axisCommandId.longitudinal, 0)
        -- NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
        -- if constructData.vertSpeed*3.6 < -20 then
        --     NAV.axisCommandManager:setTargetGroundAltitude(curAltitude)
        --     NAV.axisCommandManager:activateGroundEngineAltitudeStabilization()
        --     NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
        --     NAV.axisCommandManager:updateCommandFromActionStart(axisCommandId.vertical, 1.0)
        -- else
        --     NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
        --     NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
        --     NAV.axisCommandManager:setTargetGroundAltitude(-1)
        -- end
        -- inputs.brake = 1
    end
     
    if inputs.brakeLock then
        inputs.brake = 1
    end
end

--##################################################
--src\\events\\timer_fuel.lua
--##################################################
function onTimerFuelUpdate()
    --if not onStartCoroutineFinished then return end
    local curTime = system.getArkTime()
    for key, list in pairs(fuels) do
        for i, tank in ipairs(list) do
            tank.lastMass = tank.mass;
            tank.mass = links.core.getElementMassById(tank.uid) - globals.tankSizes[key][tank.size][1];
            if(tank.mass ~= tank.lastMass) then
                tank.percent = (tank.mass / tank.maxMass)*100;
                tank.lastTimeLeft = tank.timeLeft;
                tank.timeLeft = math.floor(tank.mass / ((tank.lastMass - tank.mass) / (curTime - tank.lastTime)))
                tank.lastTime = curTime;
            end 
        end
    end
end

--##################################################
--src\\events\\timer_debug.lua
--##################################################

function onTimerDebug()
end
function onTimerDebug_DISABLED() -- currently disabled
    local gCache = globals
    if gCache.debug then
        debugStr = [[<div class="debugInfo" style="font-size: 0.9vh; color: ivory; text-shadow: 0.2vh 0.2vh 1vh black;">
        SAGA's BASIC DEBUG CRAP DONT JUDGE ME =) <br>
        
        Last Dist  = ]]..tostring(autoPilot.lastProjectedDistance)..[[<br>
        Proj Distance = ]]..tostring(projectedDistance(autoPilot.target)).. [[<br>
        T Distance = ]]..tostring(vector.dist(autoPilot.target,constructData.constructPosition))..[[<br><br>

        targetLocation = ]]..tostring(autoPilot.targetLoc)..[[<br>
        targetAlt = ]]..tostring(getAltitude(autoPilot.target))..[[<br>
        atmo? = ]]..tostring((autoPilot.targetBody.atmoRadius - autoPilot.targetBody.radius))..[[<br>
        Target Angle = ]]..getTargetAngle()..[[<br>
        Aim Target   = ]]..gCache.aimTarget..[[<br>
        SpcVector   = ]]..tostring(spcVector)..[[<br>
        AP Mode      = ]]..tostring(gCache.apMode)..[[<br>
        BrakeCtrl = ]]..tostring(brakeCtrl)..[[<br>
        Spd Control =]]..tostring(SpdControl)..[[<br>
        Brake Trig   = ]]..tostring(gCache.brakeTrigger)..[[<br><br>

        Samebody   = ]]..tostring(sameBody)..[[<br>
        Vel World Angle = ]]..getVelocityWorldAngle()..[[<br>
        Vel to T Angle = ]]..getVelocityTargetAngle()..[[<br>
        Spc to T Angle = ]]..getSpaceVelocityAngleTo()..[[<br>
        world T Angle = ]]..getTargetWorldAngle()..[[<br>
        Target Altitude = ]]..tostring(gCache.holdAltitude)..[[<br><br>
        
        atmo = ]]..constructData.atmoDensity..[[<br>

        Target Pitch = ]]..tostring(utils.round(gCache.targetPitch))..[[<br>
        Speed = ]]..tostring(utils.round(constructData.constructSpeed),0.01)..[[<br>
        Max S = ]]..tostring(utils.round(constructData.maxSpeed*3.6),0.01)..[[<br>
        Vert Speed = ]]..tostring(utils.round(constructData.vertSpeed),0.01)..[[<br>
        Forward Speed = ]]..tostring(utils.round(constructData.forwardSpeed),0.01)..[[<br>
        Lateral Speed = ]]..tostring(utils.round(constructData.lateralSpeed),0.01)..[[<br><br>

        Burn Spd = ]]..tostring(utils.round(constructData.burnSpeed*3.6))..[[<br><br>

        gravity = ]]..tostring(constructData.gravity)..[[<br>
        Altitude = ]]..tostring(utils.round(constructData.altitude))..[[<br>
        ClosestBody = ]]..tostring(findClosestBody(constructData.constructPosition).name)..[[<br>
        TargetBody = ]]..tostring(autoPilot.targetBody.name)..[[<br>
        atmoAlt = ]]..tostring(findClosestBody(constructData.constructPosition).atmoRadius-findClosestBody(constructData.constructPosition).radius)..[[<br><br>
        timeToAtmosphere = ]]..tostring(timeToAtmosphere())..[[<br><br>

        OrbitSpd = ]]..tostring((orbitFocus().orbitSpeed*3.6))..[[<br>
        targetOrbit = ]]..tostring(gCache.targetOrbitAlt)..[[<br>
        Orbit Status = ]]..tostring(gCache.inOrbit)..[[<br>
        Apoapsis = ]]..tostring(orbitalParameters().apoapsis.altitude)..[[<br>
        Periapsis = ]]..tostring(orbitalParameters().periapsis.altitude)..[[<br>
        T to Periapsis = ]]..tostring(orbitalParameters().timeToPeriapsis)..[[<br>
        T to Apoapsis = ]]..tostring(orbitalParameters().timeToApoapsis)..[[<br>
        hold = ]]..tonumber(orbitHold())..[[<br><br>

        aggAlt = ]]..tostring(AggData.aggAltitude)..[[<br>
        aggTarget = ]]..tostring(AggData.aggTarget)..[[<br>
        aggStr = ]]..tostring(AggData.aggStrength)..[[<br><br>
        </div>]]

    end
end

--##################################################
--src\\events\\remap.lua
--##################################################
function remapBeforeInit()
    tonumber = _G['tonumber']
    tostring = _G['tostring']
    type = _G['type']

    table = _G['table']
    table.concat = table['concat']
    table.insert = table['insert']
    table.remove = table['remove']
    table.sort = table['sort']

    math = _G['math']
    math.max = math['max']
    math.min = math['min']
    math.abs = math['abs']
    math.sin = math['sin']
    math.cos = math['cos']
    math.tan = math['tan']
    math.asin = math['asin']
    math.acos = math['acos']
    math.atan = math['atan']
    math.atan2 = math['atan2']
    math.ceil = math['ceil']
    math.floor = math['floor']
    math.exp = math['exp']
    math.fmod = math['fmod']
    math.deg = math['deg']
    math.rad = math['rad']
    math.huge = math['huge']
    math.log = math['log']
    math.pi = math['pi']
    math.pow = math['pow']
    math.random = math['random']
    math.sqrt = math['sqrt']

    utils = _G['utils']
    utils.round = utils['round']
    utils.sign = utils['sign']
    utils.clamp = utils['clamp']
    utils.smoothstep = utils['smoothstep']
    utils.map = utils['map']

    if constants == nil then
        constants = {}
        constants.epsilon = _G['constants']['epsilon']
        constants.rad2deg = _G['constants']['rad2deg']
        constants.deg2rad = _G['constants']['deg2rad']
    end

    axisCommandId = _G['axisCommandId']
    axisCommandId.longitudinal = axisCommandId['longitudinal']
    axisCommandId.lateral = axisCommandId['lateral']
    axisCommandId.vertical = axisCommandId['vertical']

    axisCommands = 'axisCommands'

    axisCommandType = _G['axisCommandType']
    axisCommandType.byTargetSpeed = axisCommandType['byTargetSpeed']
    axisCommandType.byThrottle = axisCommandType['byThrottle']

    player.getWorldPosition = player['getWorldPosition']
    player.isSeated = player['isSeated']
    player.isFrozen = player['isFrozen']
    player.freeze = player['freeze']
    player.getWorldVelocity = player['getWorldVelocity']

    system.print = system['print']
    system.playSound = system['playSound']
    system.stopSound = system['stopSound']
    system.isPlayingSound = system['isPlayingSound']
    system.showHelper = system['showHelper']
    system.createWidget = system['createWidget']
    system.createWidgetPanel = system['createWidgetPanel']
    system.createData = system['createData']
    system.updateData = system['updateData']
    system.addDataToWidget = system['addDataToWidget']
    system.removeDataFromWidget = system['removeDataFromWidget']
    system.destroyWidget = system['destroyWidget']
    system.destroyWidgetPanel = system['destroyWidgetPanel']
    system.getControlDeviceForwardInput = system['getControlDeviceForwardInput']
    system.getControlDeviceYawInput = system['getControlDeviceYawInput']
    system.getControlDeviceLeftRightInput = system['getControlDeviceLeftRightInput']
    system.getArkTime = system['getArkTime']
    system.getActionKeyName = system['getActionKeyName']
    system.getMouseWheel = system['getMouseWheel']
    system.getMouseDeltaX = system['getMouseDeltaX']
    system.getMouseDeltaY = system['getMouseDeltaY']
    system.getMousePosX = system['getMousePosX']
    system.getMousePosY = system['getMousePosY']
    system.getScreenWidth = system['getScreenWidth']
    system.getScreenHeight = system['getScreenHeight']
    system.getThrottleInputFromMouseWheel = system['getThrottleInputFromMouseWheel']
    system.showScreen = system['showScreen']
    system.setScreen = system['setScreen']
    system.lockView = system['lockView']
    system.freeze = system['freeze']
    system.setWaypoint = system['setWaypoint']
    system.getCameraWorldForward = system['getCameraWorldForward']

    library.getPointOnScreen = library['getPointOnScreen']

    Navigator = _G['Navigator']
    Navigator.toggleBoosters = Navigator['toggleBoosters']
    Navigator.update = Navigator['update']
    Navigator.setEngineTorqueCommand = Navigator['setEngineTorqueCommand']
    Navigator.setEngineForceCommand = Navigator['setEngineForceCommand']
    Navigator.setBoosterCommand = Navigator['setBoosterCommand']
    Navigator.control = unit
    unit.isRemoteControlled = unit['isRemoteControlled']
    unit.isAnyLandingGearExtended = unit['isAnyLandingGearExtended']
    unit.deployLandingGears = unit['deployLandingGears']
    unit.retractLandingGears = unit['retractLandingGears']
    unit.isAnyHeadlightSwitchedOn = unit['isAnyHeadlightSwitchedOn']
    unit.switchOnHeadlights = unit['switchOnHeadlights']
    unit.switchOffHeadlights = unit['switchOffHeadlights']
    unit.getControlMode = unit['getControlMode']
    unit.cancelCurrentControlMasterMode = unit['cancelCurrentControlMasterMode']
    unit.getAtmosphereDensity = unit['getAtmosphereDensity']
    unit.getWidgetData = unit['getWidgetData']
    unit.setEngineThrust = unit['setEngineThrust']
    unit.getThrottle = unit['getThrottle']
    unit.setTimer = unit['setTimer']
    unit.hideWidget = unit['hideWidget']
    unit.showWidget = unit['showWidget']
    unit.setAxisCommandValue = unit['setAxisCommandValue']

    AxisCommandManager = _G['AxisCommandManager']
    AxisCommandManager.activateGroundEngineAltitudeStabilization = AxisCommandManager['activateGroundEngineAltitudeStabilization']
    AxisCommandManager.deactivateGroundEngineAltitudeStabilization = AxisCommandManager['deactivateGroundEngineAltitudeStabilization']
    AxisCommandManager.updateTargetGroundAltitudeFromActionStart = AxisCommandManager['updateTargetGroundAltitudeFromActionStart']
    AxisCommandManager.updateTargetGroundAltitudeFromActionLoop = AxisCommandManager['updateTargetGroundAltitudeFromActionLoop']
    AxisCommandManager.setupCustomTargetSpeedRanges = AxisCommandManager['setupCustomTargetSpeedRanges']
    AxisCommandManager.getTargetSpeed = AxisCommandManager['getTargetSpeed']
    AxisCommandManager.setTargetGroundAltitude = AxisCommandManager['setTargetGroundAltitude']
    AxisCommandManager.getTargetGroundAltitude = AxisCommandManager['getTargetGroundAltitude']
    AxisCommandManager.getAxisCommandType = AxisCommandManager['getAxisCommandType']
    AxisCommandManager.composeAxisAccelerationFromTargetSpeed = AxisCommandManager['composeAxisAccelerationFromTargetSpeed']
    AxisCommandManager.composeAxisAccelerationFromThrottle = AxisCommandManager['composeAxisAccelerationFromThrottle']
    AxisCommandManager.getCurrentToTargetDeltaSpeed = AxisCommandManager['getCurrentToTargetDeltaSpeed']
    AxisCommandManager.getTargetSpeedCurrentStep = AxisCommandManager['getTargetSpeedCurrentStep']
    AxisCommandManager.updateCommandFromActionStart = AxisCommandManager['updateCommandFromActionStart']
    AxisCommandManager.updateCommandFromActionLoop = AxisCommandManager['updateCommandFromActionLoop']
    AxisCommandManager.updateCommandFromActionStop = AxisCommandManager['updateCommandFromActionStop']
    AxisCommandManager.setTargetSpeedCommand = AxisCommandManager['setTargetSpeedCommand']
    AxisCommandManager.setThrottleCommand = AxisCommandManager['setThrottleCommand']
    AxisCommandManager.getThrottleCommand = AxisCommandManager['getThrottleCommand']
    AxisCommandManager.resetCommand = AxisCommandManager['resetCommand']

end

-- Re-apply DU API method bindings after init() in case the game refreshed
-- the construct/unit proxy objects. Keeps construct.getName etc. callable.
function remapAfterInit()
	construct.getName = construct['getName']
	construct.getWorldPosition = construct['getWorldPosition']
    
    construct.getForward = construct['getForward']
    construct.getUp = construct['getUp']
    construct.getRight = construct['getRight']

    construct.getWorldForward = construct['getWorldForward']
    construct.getWorldUp = construct['getWorldUp']
    construct.getWorldRight = construct['getWorldRight']

    construct.getMaxThrustAlongAxis = construct['getMaxThrustAlongAxis']

	construct.getWorldAngularVelocity = construct['getWorldAngularVelocity']
	construct.getWorldVelocity = construct['getWorldVelocity']
	construct.getWorldAirFrictionAngularAcceleration = construct['getWorldAirFrictionAngularAcceleration']
	construct.getFrictionBurnSpeed = construct['getFrictionBurnSpeed']
	construct.getWorldAcceleration = construct['getWorldAcceleration']
	construct.getVelocity = construct['getVelocity']
	construct.getMaxBrake = construct['getMaxBrake']
	construct.getCurrentBrake = construct['getCurrentBrake']
	construct.getMaxSpeed = construct['getMaxSpeed']
	construct.getMass = construct['getMass']
    construct.getTotalMass = construct['getTotalMass']
	construct.getPvPTimer = construct['getPvPTimer']
	construct.isInPvPZone = construct['isInPvPZone']

	links.core.getWorldVertical = links.core['getWorldVertical']
	links.core.getAltitude = links.core['getAltitude']
	links.core.getElementNameById = links.core['getElementNameById']
    links.core.getElementDisplayNameById = links.core['getElementDisplayNameById']
	links.core.getElementTypeById = links.core['getElementTypeById']
	links.core.getElementMassById = links.core['getElementMassById']
	links.core.getElementMaxHitPointsById = links.core['getElementMaxHitPointsById']
	links.core.getElementIdList = links.core['getElementIdList']
    links.core.getGravityIntensity = links.core['getGravityIntensity']
    links.core.getCoreStress = links.core['getCoreStress']
    links.core.getCoreStressRatio = links.core['getCoreStressRatio']
    links.core.getMaxCoreStress = links.core['getMaxCoreStress']
	links.core.g = links.core['g']


    if links.shield ~= nil then
        links.shield.isActive = links.shield['isActive']
        links.shield.getShieldHitpoints = links.shield['getShieldHitpoints']
        links.shield.getMaxShieldHitpoints = links.shield['getMaxShieldHitpoints']
        links.shield.startVenting = links.shield['startVenting']
        links.shield.stopVenting = links.shield['stopVenting']
        links.shield.isVenting = links.shield['isVenting']
        links.shield.getVentingCooldown = links.shield['getVentingCooldown']
        links.shield.getVentingMaxCooldown = links.shield['getVentingMaxCooldown']
        links.shield.getResistances = links.shield['getResistances']
        links.shield.setResistances = links.shield['setResistances']
        links.shield.getResistancesCooldown = links.shield['getResistancesCooldown']
        links.shield.getResistancesMaxCooldown = links.shield['getResistancesMaxCooldown']
        links.shield.getResistancesPool = links.shield['getResistancesPool']
        links.shield.getResistancesRemaining = links.shield['getResistancesRemaining']
        links.shield.getStressRatio = links.shield['getStressRatio']
        links.shield.getStressRatioRaw = links.shield['getStressRatioRaw']
        links.shield.getStressHitpoints = links.shield['getStressHitpoints']
        links.shield.getStressHitpointsRaw = links.shield['getStressHitpointsRaw']
    end

    if links.antigrav ~= nil then
        links.antigrav.activate = links.antigrav['activate']
        links.antigrav.deactivate = links.antigrav['deactivate']
        links.antigrav.toggle = links.antigrav['toggle']
        links.antigrav.getBaseAltitude = links.antigrav['getBaseAltitude']
        links.antigrav.getTargetAltitude = links.antigrav['getTargetAltitude']
        links.antigrav.setTargetAltitude = links.antigrav['setTargetAltitude']
        links.antigrav.getFieldStrength = links.antigrav['getFieldStrength']
        links.antigrav.getFieldPower = links.antigrav['getFieldPower']
        links.antigrav.getPulsorCount = links.antigrav['getPulsorCount']
        links.antigrav.getCompensationRate = links.antigrav['getCompensationRate']
        links.antigrav.isActive = links.antigrav['isActive']
    end

    if links.warpdrive ~= nil then
        links.warpdrive.activateWarp = links.warpdrive['activateWarp']
        links.warpdrive.getStatus = links.warpdrive['getStatus']
        links.warpdrive.getDistance = links.warpdrive['getDistance']
        links.warpdrive.getDestinationName = links.warpdrive['getDestinationName']
        links.warpdrive.getAvailableWarpCells = links.warpdrive['getAvailableWarpCells']
        links.warpdrive.getRequiredWarpCells = links.warpdrive['getRequiredWarpCells']
    end

    if links.databanks ~= nil then
        for i,databank in ipairs(links.databanks) do
            databank.clear = databank['clear']
            databank.clearValue = databank['clearValue']
            databank.getNbKeys = databank['getNbKeys']
            databank.hasKey = databank['hasKey']
            databank.getKeyList = databank['getKeyList']
            databank.setStringValue = databank['setStringValue']
            databank.getStringValue = databank['getStringValue']
            databank.setIntValue = databank['setIntValue']
            databank.getIntValue = databank['getIntValue']
            databank.setFloatValue = databank['setFloatValue']
            databank.getFloatValue = databank['getFloatValue']
        end
    end

    if links.radars ~= nil then
        for i,radar in ipairs(links.radars) do
            radar.getOperationalState = radar['getOperationalState']
            radar.getWidgetDataId = radar['getWidgetDataId']
            radar.getRange = radar['getRange']
            radar.getIdentifyRanges = radar['getIdentifyRanges']
            radar.getConstructIds = radar['getConstructIds']
            radar.getIdentifiedConstructIds = radar['getIdentifiedConstructIds']
            radar.getSortMethod = radar['getSortMethod']
            radar.setSortMethod = radar['setSortMethod']
            radar.getTargetId = radar['getTargetId']
            radar.getConstructCoreSize = radar['getConstructCoreSize']
            radar.getConstructDistance = radar['getConstructDistance']
            radar.isConstructAbandoned = radar['isConstructAbandoned']
            radar.getThreatRateFrom = radar['getThreatRateFrom']
            radar.hasMatchingTransponder = radar['hasMatchingTransponder']
            radar.getConstructName = radar['getConstructName']
            radar.getConstructSize = radar['getConstructSize']
            radar.getConstructKind = radar['getConstructKind']
            radar.getConstructs = radar['getConstructs']
        end
    end

    --links.engine.getThrust = links.engine['getThrust']

    NAV.axisCommandManager = NAV['axisCommandManager']
end

--##################################################
--src\\events\\unit_start.lua
--##################################################
function onUnitStart(_system, _unit, _construct, _library, _player)
    --[[
        onUnitStart
        Initiates on script load
    ]]
    system = _system
    unit = _unit
    construct = _construct
	library = _library
	player = _player

    --remapBeforeInit()

	--system.showHelper(false)

	scanLinks() --scans linked elements and links them
	if links.core == nil then
		print("Core not found, did you link it to this control unit?")
	else
		init()
		
		remapAfterInit() -- links, construct and NAV remappings
		finaliseLinks()
	
		constructData = getConstructData(construct, links.core)
		playerData = getPlayerData()
		AggData = getAggData()
		WarpData = getWarpData()
    
		Config:init(links.databanks, 'SagaConf', 'SagaActiveConf')
		RouteDatabase:init(links.databanks, 'SagaRoutes', 'SagaActiveRoutes')
		Radar:init(links.radars)
		AutoPilot:init()
		SoundSystem:init()

        --[[
		initializeTanks()
        ]]
		initEngines()
		resetAP() --init
	
		printHello() -- and play startup
		HUD:init()
        --[[
		links.electronics:SwitchesOn()
	
		NAV.axisCommandManager.axisCommands[axisCommandId.longitudinal].throttleMouseStepScale = 1
		NAV.targetSpeedRanges = {1000, 5000, 10000, 20000, 30000}
		NAV.axisCommandManager:setupCustomTargetSpeedRanges(axisCommandId.longitudinal, NAV.targetSpeedRanges)
		NAV.axisCommandManager:setTargetGroundAltitude(0)
        --TODO Add these back?
        ]]
		unit.setTimer('DEBUGHUD',0.1)
	end
    -- Deactivate ground altitude stabilization on start
    NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()

end

function init()
    --[[
        onUnitStart > init
        Primary Init script that instantiates the NAV, atlas and SVG
    ]]

    constructData = {}
	AggData = {}
	WarpData = {}
	playerData = {}

	NAV = Navigator.new(system, links.core, unit)

	--SZ Center (13771471,7435803,-128971) --dropping here for use later.

	vector = vec3()
	targetAngularVelocity = vec3()
    cAtlas = table.deepcopy(Atlas)
    --TODO make it where this doesn't require a deep copy
	initialiseAtlas()
	systemId = 0

	dynamicSVG()
end

-- Print the autopilot version credit string to the Lua chat channel.
-- Called once at startup so pilots can confirm the script loaded correctly.
function printHello()
    system.print('Autopilot Addon by Sagacious, Mayumi and CodeInfused')
    --system.print('v' .. getVersionString())
	--system.print('Discord: https://discord.gg/jTu8W8tXph')
	SoundSystem:playSound(SoundFiles.startup)
end

function initEngines()
	local gCache = globals
	local primaryTags = 'primary'
	local secondaryTags = 'secondary'
	local tertiaryTags = 'tertiary'
	local defaultTags = 'thrust analog longitudinal'
	local boostModeOverride = 'off' --export: (Engine Throttle Mode Override) -- 'off' , 'all' , 'hybrid' , 'primary' -- if using Engine tags(see instructions), default engine control mode when activating control unit. 
	
	
	gCache.maxPrimaryKP = construct.getMaxThrustAlongAxis(primaryTags, {vec3(construct.getForward()):unpack()})
	gCache.maxSecondaryKP = construct.getMaxThrustAlongAxis(secondaryTags, {vec3(construct.getForward()):unpack()})
	gCache.maxTertiaryKP = construct.getMaxThrustAlongAxis(secondaryTags, {vec3(construct.getForward()):unpack()})
	gCache.maxDefaultKP = construct.getMaxThrustAlongAxis(defaultTags, {vec3(construct.getForward()):unpack()})
    --[1] = atmo+ [2] = atmo- [3] = space+ [4] = space-
	
	if AutoPilot.userConfig.spaceCapableOverride == false then
		if gCache.maxDefaultKP[3] > 0 then
			gCache.spaceCapable = true
		else
			gCache.spaceCapable = false
			print('longitudinal Space Thrust not detected - space transfers/orbit disabled')
		end
	else
		gCache.spaceCapable = AutoPilot.userConfig.spaceCapableOverride
	end
	
	if boostModeOverride == 'off' then
		if (gCache.maxPrimaryKP[1] > 0 and gCache.maxSecondaryKP[1] > 0) then
			gCache.advAtmoEngines = true
			gCache.boostMode = 'hybrid'
			print('Atmo Engine tags detected, advanced Atmo engine control enabled for Autopilot')
		else
			gCache.advAtmoEngines = false
			print('Atmo Engine tags not detected, advanced Atmo engine control disabled for Autopilot')
		end

		if (gCache.maxPrimaryKP[3] > 0 and gCache.maxSecondaryKP[3] > 0) then
			gCache.advSpaceEngines = true
			gCache.boostMode = 'hybrid'
			print('Space Engine tags detected, advanced Space engine control enabled for Autopilot')
		else
			gCache.advSpaceEngines = false
			print('Space Engine tags not detected, advanced Space engine control disabled for Autopilot')
		end
	else
		gCache.boostMode = boostModeOverride
	end
	
	--[[
	print(maxPrimaryKP[1]) --Atmo Forward
	print(maxPrimaryKP[2]) --Atmo Backward
	print(maxPrimaryKP[3]) --SpaceForward
	print(maxPrimaryKP[4]) --SpaceBackward
	print(maxSecondaryKP[1]) --Atmo Forward
	print(maxSecondaryKP[2]) --Atmo Backward
	print(maxSecondaryKP[3]) --SpaceForward
	print(maxSecondaryKP[4]) --SpaceBackward
	]]
end

--WIP-----------------
function getEnemyPos(system,radar)
    local id = radar.getTargetId()
    local dist = radar.getConstructDistance(id)
    local forwardVector = vec3(system.getCameraWorldForward())
    local worldpos = vec3(system.getCameraWorldPos())
    local pos = (dist * forwvector + worldpos)
    local x,y,z = pos:unpack()
    local waypoint = '::pos{0,0,'..x..','..y..','..z..'}'
    system.setWaypoint(waypoint)
	return waypoint
end
----------------

--##################################################
--src\\events\\unit_stop.lua
--##################################################
function onUnitStop()
    if links.electronics~= nil then links.electronics:SwitchesOff() end
end

--##################################################
--src\\behaviour\\autopilot.lua
--##################################################
AutoPilot = (
function()
    local this = {}

    this.enabled = false
    this.currentRouteSource = nil
    this.userConfig = {
        maxSpaceSpeed = maxSpaceSpeed,
        maxPitch = maxPitch,
        maxRoll = maxRoll,
        wingStallAngle = wingStallAngle,
        hoverHeight = hoverHeight,
        spaceCapableOverride = spaceCapableOverride,
        shieldManage = shieldManage,
        throttleBurnProtection = throttleBurnProtection,
        autoAGGAdjust = autoAGGAdjust,
        slowFlat = true,
        landingMode = autoLand
    }

    function this:init()
        this:setTargetData(construct.getWorldPosition())
        this.isLastPoint = true

        Config.defaultValues[configDatabankMap.maxSpaceSpeed] = this.userConfig.maxSpaceSpeed
        Config.defaultValues[configDatabankMap.maxPitch] = this.userConfig.maxPitch
        Config.defaultValues[configDatabankMap.maxRoll] = this.userConfig.maxRoll
        Config.defaultValues[configDatabankMap.wingStallAngle] = this.userConfig.wingStallAngle
        Config.defaultValues[configDatabankMap.hoverHeight] = this.userConfig.hoverHeight
        Config.defaultValues[configDatabankMap.spaceCapableOverride] = this.userConfig.spaceCapableOverride
        Config.defaultValues[configDatabankMap.shieldManage] = this.userConfig.shieldManage
        Config.defaultValues[configDatabankMap.throttleBurnProtection] = this.userConfig.throttleBurnProtection
        Config.defaultValues[configDatabankMap.slowFlat] = this.userConfig.slowFlat
        Config.defaultValues[configDatabankMap.autoAGGAdjust] = this.userConfig.autoAGGAdjust
        Config.defaultValues[configDatabankMap.landingMode] = this.userConfig.landingMode
        Config.defaultValues[configDatabankMap.apState] = this.enabled

        EventSystem:register('ConfigDBChanged', this.applyConfig, this)
        this:applyConfig()

        this:resumeFromDatabank()
        this:toggleLandingMode(this.userConfig.landingMode)
    end

    function this:applyConfig()
        this.userConfig.maxSpaceSpeed = Config:getValue(configDatabankMap.maxSpaceSpeed)
        this.userConfig.maxPitch = Config:getValue(configDatabankMap.maxPitch)
        this.userConfig.maxRoll = Config:getValue(configDatabankMap.maxRoll)
        this.userConfig.wingStallAngle = Config:getValue(configDatabankMap.wingStallAngle)
        this.userConfig.hoverHeight = Config:getValue(configDatabankMap.hoverHeight)
        this.userConfig.spaceCapableOverride = Config:getValue(configDatabankMap.spaceCapableOverride)
        this.userConfig.shieldManage = Config:getValue(configDatabankMap.shieldManage)
        this.userConfig.throttleBurnProtection = Config:getValue(configDatabankMap.throttleBurnProtection)
        this.userConfig.slowFlat = Config:getValue(configDatabankMap.slowFlat)
        this.userConfig.autoAGGAdjust = Config:getValue(configDatabankMap.autoAGGAdjust)
        this.userConfig.landingMode = autoLand --Config:getValue(configDatabankMap.landingMode)
        this:setHoverHeight(this.userConfig.hoverHeight)
        this:updateMaxSpaceSpeed()
    end

    function this:resumeFromDatabank()
        local lastState = Config:getDynamicValue(configDatabankMap.apState)
        if lastState then 
            --p("11: Resuming Autopilot state from databank: Enabled")
            this:toggleState(lastState)
        end

        local currentTarget = Config:getDynamicValue(configDatabankMap.currentTarget)
        if type(currentTarget) == 'table' then
            if currentTarget.x ~= nil then
                this:setTarget(currentTarget)
            elseif currentTarget.source == 'local' then
                this:setActiveRoute(currentTarget.routeIndex, currentTarget.pointIndex, 'local')
            elseif RouteDatabase:getDatabankName() == currentTarget[3] then
                this:setActiveRoute(currentTarget[1], currentTarget[2], 'db')
            end
        end
    end

    ---Toggle the autopilot on or off.
    ---@param state boolean|nil  Pass true to enable, false to disable, nil to flip.
    ---  When enabling:  resets throttle, primes the NAV system, starts planRoute(),
    ---                  sets globals.initTurn = true so the craft levels before flying.
    ---  When disabling: deactivates ground stabilisation, resets all flight modes,
    ---                  plays the 'AP off' sound, and saves state to the databank.
    function this:toggleState(state)
        local sameState = state == this.enabled
        if state == nil then state = not this.enabled end
        this.enabled = state
        --p("sameState="..tostring(sameState)..", enabled="..tostring(this.enabled))
        if this.enabled then
            Nav:resetThrottleValue() --set throttle to 0
            Nav:prepareForFlight() --refresh main hud values
            this:toggleLandingMode(false)
            this:updateMaxSpaceSpeed()
            -- Added TGS to enable any time entering AP
            globals.autoStartTime = system.getArkTime()
            globals.initTurn = true
            globals.apEngageTime = system.getArkTime()  -- FIX 5: record when AP was engaged
            -- Added TGS to always default to having ground altitiude stabilization on when enabling AP
            --NAV.axisCommandManager:activateGroundEngineAltitudeStabilization()
            --NAV.axisCommandManager:setTargetGroundAltitude(Gnd.max and Gnd.max*0.41 or 30)
            if not sameState then 
                SoundSystem:playSound(SoundFiles.autopilotEnabled)
                this.planRoute()
            end
        else
            -- Added TGS to disable any time leaving AP
            NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
            -- p("attemped to disable Ground Alt Stabil")
            if not sameState then 
                Nav:resetThrottleValue() --set throttle to 0
                resetModes() --ap.toggle State(false)
                SoundSystem:playSound(SoundFiles.autopilotDisabled)
                NAV.axisCommandManager:deactivateGroundEngineAltitudeStabilization()
            end
        end
        --print("1 Autopilot saving to DB "..(this.enabled and "Enabled" or "Disabled"))
        Config:setDynamicValue(configDatabankMap.apState, this.enabled)
    end
    
    function this:toggleShieldManage(state)
        if state == nil then state = not this.userConfig.shieldManage end
        this.userConfig.shieldManage = state
        Config:setValue(configDatabankMap.shieldManage, state, true)
    end

    function this:toggleThrottleBurnProtection(state)
        if state == nil then state = not this.userConfig.throttleBurnProtection end
        this.userConfig.throttleBurnProtection = state
        Config:setValue(configDatabankMap.throttleBurnProtection, state, true)
    end

    function this:toggleSpaceCapableOverride(state)
        if state == nil then state = not this.userConfig.spaceCapableOverride end
        this.userConfig.spaceCapableOverride = state
        Config:setValue(configDatabankMap.spaceCapableOverride, state, true)
        initEngines()
    end

    function this:toggleSlowFlat(state)
        if state == nil then state = not this.userConfig.slowFlat end
        this.userConfig.slowFlat = state
        Config:setValue(configDatabankMap.slowFlat, state, true)
    end

    ---Assign the active route and point for the autopilot.
    ---@param routeIndex number
    ---@param pointIndex number|nil
    ---@param source string|nil @"db" or "local"
    function this:setActiveRoute(routeIndex, pointIndex, source)
        if pointIndex == nil then pointIndex = 1 end
        source = source or this.currentRouteSource or 'db'

        this.currentRouteSource = source
        this.currentRouteIndex = routeIndex
        this.currentPointIndex = pointIndex

        local targetPos = nil
        local pointCount = 0
        if source == 'local' then
            targetPos = LocalRouteStore:getPointCoordinates(routeIndex, pointIndex)
            pointCount = LocalRouteStore:getRoutePointCount(routeIndex)
        else
            targetPos = RouteDatabase:getPointCoordinates(routeIndex, pointIndex)
            pointCount = RouteDatabase:getRoutePointCount(routeIndex)
        end

        if targetPos ~= nil then
            this:setTargetData(targetPos)
            if source == 'local' then
                Config:setDynamicValue(configDatabankMap.currentTarget, {
                    source = 'local',
                    routeIndex = this.currentRouteIndex,
                    pointIndex = this.currentPointIndex,
                })
            else
                local dbName = nil
                if RouteDatabase.databank ~= nil then
                    dbName = RouteDatabase.databank.name
                end
                Config:setDynamicValue(configDatabankMap.currentTarget, {this.currentRouteIndex, this.currentPointIndex, dbName})
            end
            this.targetIsLastPoint = pointCount == 0 or this.currentPointIndex == pointCount
        end
    end

    function this:setTarget(pos)
        this.currentRouteIndex = nil
        this.currentPointIndex = nil
        this.currentRouteSource = nil
        this:setTargetData(pos)
        this.targetIsLastPoint = true
        Config:setDynamicValue(configDatabankMap.currentTarget, pos)
    end
    
    function this:updateMaxSpaceSpeed()
        local maxUserSpeed = this.userConfig.maxSpaceSpeed
        local maxConstructSpeed = constructData.maxSpeed
        if maxUserSpeed == 0 then
            this.maxSpaceSpeed = (maxConstructSpeed * 3.6) - 1
        else
            this.maxSpaceSpeed = maxUserSpeed
        end
    end

    function this:onPointReached()
        if not this.targetIsLastPoint then
            if this.currentPointIndex ~= nil then
                this.currentPointIndex = this.currentPointIndex + 1
                this:setActiveRoute(this.currentRouteIndex, this.currentPointIndex)
            end
            debugPrint("onPointReached(), next waypoint, reset AP")
            SoundSystem:playSound(SoundFiles.waypointReached)
            resetAP() --next point
        else -- Next point doesn't exist
            print("Autopilot Destination Reached")
            if this.targetLoc == 'space' then 
                brakeInput = 1 --always lock brakes when leaving autopilot in space.
            else
                this:toggleLandingMode(true)
            end
            this:toggleState(false)
            SoundSystem:playSound(SoundFiles.destinationReached)
        end
    end

    -- Triggered if a route is deleted while it's the target
    function this:onRouteUnloaded()
        this.currentRouteIndex = nil
        this.currentPointIndex = nil
        this.currentRouteSource = nil
        print("Active route deleted, autopilot disabled")
        this:toggleState(false) --route deleted
    end

    function this:setTargetData(pos)
        this.target = vec3(pos)
        this.targetBody = findClosestBody(this.target)
        this.targetAltitude = getAltitude(this.target)
        this.targetLoc = getLoc(this.targetBody, this.targetAltitude)
        this.planRoute()
        this.targetIsLastPoint = false
        --system.setWaypoint('::pos{'..systemId..',0,'..(route.coordinates.x)..','..(route.coordinates.y)..','..(route.coordinates.z)..'}')
    end

    ---Build the multi-stage route from current position to autoPilot.target.
    ---Stores the result in gCache.apRouteType (array of stage tables) which is
    ---consumed tick-by-tick by onTimerAPU.
    ---
    ---Stage types in order of a typical interplanetary flight:
    ---  'start'      -- origin position (removed after AP engages)
    ---  'transition' -- climb to safe orbit altitude through atmosphere
    ---  'orbit'      -- arc around horizon to clear the planet (far-side avoidance)
    ---  'space'      -- interplanetary burn to target body
    ---  'reentry'    -- descend from space to atmosphere entry altitude
    ---  'atmo'       -- cruise at atmosphere altitude toward surface target
    ---  'end'        -- final destination
    ---
    ---Called automatically from setTargetData(), setActiveRoute(), toggleState(),
    ---and periodically (every 100 ticks) while the AP is running.
    function this:planRoute()
        local gCache = globals
        local currentPos = constructData and constructData.constructPosition or vec3()
        local currentBody = constructData and constructData.body or nil
        local currentAlt = constructData and constructData.altitude or 0
        local inAtmo = constructData and constructData.atmoDensity and constructData.atmoDensity > 0
        local targetPos = this.target
        local targetBody = this.targetBody
        local targetAlt = this.targetAltitude or 0
        local targetLoc = this.targetLoc
        local sameBody = currentBody and targetBody and currentBody.bodyId == targetBody.bodyId or false

        if not targetPos then
            this.routePlan = {}
            p("Autopilot route planning failed: no target position")
            gCache.apRouteType = {}
            return
        end

        local route = {}

        local function safeVec3(val)
            if val == nil then return nil end
            if type(val) == 'table' and val.x and val.y and val.z then
                return vec3(val)
            end
            return nil
        end

        local function addStage(stageType, stageTarget, extra)
            local vTarget = safeVec3(stageTarget)
            if vTarget == nil then return end

            local entry = { type = stageType, target = vTarget }
            if extra ~= nil then
                for k, v in pairs(extra) do
                    entry[k] = v
                end
            end

            local last = route[#route]
            if last ~= nil and last.type == entry.type then
                local ok, dist = pcall(vector.dist, vec3(last.target), vTarget)
                if ok and (dist or 0) < 1 then
                    return
                end
            end

            table.insert(route, entry)
        end

        addStage('start', currentPos)

        if sameBody then
            if targetLoc == 'space' then
                if bodyHasAtmo(currentBody) and (currentAlt < getSafeOrbitAltitude(currentBody) or inAtmo) then
                    addStage('transition', pointAtAltitude(currentBody, getSafeOrbitAltitude(currentBody)))
                elseif not bodyHasAtmo(currentBody) and currentAlt < getSafeOrbitAltitude(currentBody) then
                    addStage('orbit', pointAtAltitude(currentBody, getSafeOrbitAltitude(currentBody)))
                end
                addStage('space', targetPos)
            else
                if not inAtmo and bodyHasAtmo(targetBody) then
                    local reentryAlt = math.max(getSafeOrbitAltitude(targetBody), targetAlt + 1000)
                    addStage('reentry', pointAtAltitude(targetBody, reentryAlt, targetPos), { altitude = reentryAlt })
                end
                if bodyHasAtmo(targetBody) then
                    addStage('atmo', targetPos, { altitude = getCruiseAltitude(targetBody) })
                else
                    -- I'm not sure if this is right? maybe should go straight to orbit mode.
                    addStage('space', targetPos)
                end
            end
        else
            local targetHasAtmo = bodyHasAtmo(targetBody)
            local arrivalAlt = getSafeOrbitAltitude(targetBody)
            local arrivalPoint = pointAtAltitude(targetBody, arrivalAlt, targetPos)
            local approachPoint = pointAtAltitude(targetBody, arrivalAlt, currentPos)
            local horizonPoint = pointAtHorizon(targetBody, arrivalAlt, currentPos, targetPos)
            local approachingFarSide = isFarSide(targetBody, currentPos, targetPos)

            local departureAlt = nil
            if currentBody ~= nil then
                departureAlt = getSafeOrbitAltitude(currentBody)
                local leavingFarSide = isFarSide(currentBody, currentPos, targetPos)
                local departureAnchor = currentPos

                if bodyHasAtmo(currentBody) then
                    if inAtmo or currentAlt < departureAlt then
                        departureAnchor = pointAtAltitude(currentBody, departureAlt)
                        addStage('transition', departureAnchor, { altitude = departureAlt })
                    else
                        departureAnchor = pointAtAltitude(currentBody, departureAlt, currentPos)
                    end
                else
                    if leavingFarSide and currentAlt < departureAlt then
                        departureAnchor = pointAtAltitude(currentBody, departureAlt)
                        addStage('space', departureAnchor, { altitude = departureAlt })
                    else
                        departureAnchor = currentPos
                    end
                end

                if leavingFarSide then
                    if departureAnchor == currentPos then
                        departureAnchor = pointAtAltitude(currentBody, departureAlt, currentPos)
                    end
                    local departureHorizon = pointAtHorizon(currentBody, departureAlt, departureAnchor, targetPos)
                    -- if departureHorizon and system and system.setWaypoint then
                    --     local hx, hy, hz = departureHorizon:unpack()
                    --     system.setWaypoint(string.format('::pos{0,0,%.2f,%.2f,%.2f}', hx, hy, hz))
                    -- end
                    if departureHorizon == nil and departureAnchor ~= nil then
                        -- Fall back to a manual tangent if the projection-based horizon point failed.
                        local center = vec3(currentBody.center)
                        -- `radial` points from the planet center through our departure anchor.
                        local radial = vec3(departureAnchor) - center
                        -- `targetDir` points from the center toward the final destination.
                        local targetDir = vec3(targetPos) - center
                        if radial:len() >= 1 and targetDir:len() >= 1 then
                            radial = radial:normalize()
                            targetDir = targetDir:normalize()
                            -- Cross product gives a vector perpendicular to both, i.e. tangent to the horizon.
                            local tangent = radial:cross(targetDir)
                            if tangent:len() >= 1e-3 then
                                tangent = tangent:normalize()
                                -- Project that tangent back onto the safe-orbit radius to get a valid waypoint.
                                departureHorizon = center + tangent * (currentBody.radius + departureAlt)
                            end
                        end
                    end
                    if departureHorizon then
                        addStage('orbit', departureHorizon, { altitude = departureAlt })
                    end
                end
            end

            if approachingFarSide then
                local tangentTarget = horizonPoint or approachPoint
                if tangentTarget then
                    addStage('space', tangentTarget, { altitude = arrivalAlt })
                    -- if horizonPoint and system and system.setWaypoint then
                    --     local hx, hy, hz = horizonPoint:unpack()
                    --     system.setWaypoint(string.format('::pos{0,0,%.2f,%.2f,%.2f}', hx, hy, hz))
                    -- end
                end
                if arrivalPoint then
                    addStage('orbit', arrivalPoint, { altitude = arrivalAlt })
                end
            else
                local primarySpaceTarget = arrivalPoint or approachPoint
                if primarySpaceTarget then
                    addStage('space', primarySpaceTarget, { altitude = arrivalAlt })
                end
            end

            if targetLoc ~= 'space' then
                if targetHasAtmo then
                    local reentryAlt = math.max((targetBody.atmoRadius or (targetBody.radius or 0)) - (targetBody.radius or 0) + 500, targetAlt + 1000)
                    addStage('reentry', pointAtAltitude(targetBody, reentryAlt, targetPos), { altitude = reentryAlt })
                    addStage('atmo', targetPos, { altitude = getCruiseAltitude(targetBody) })
                else
                    addStage('space', targetPos)
                end
            else
                addStage('space', targetPos)
            end
        end

        addStage('end', targetPos)

        this.routePlan = route
        gCache.apRouteType = table.deepcopy(route)
    end

    function this:setHoverHeight(height)
        --print("I'm here1") --FIXME
        this.userConfig.hoverHeight = height
        if not this.landingMode then
            NAV.axisCommandManager:setTargetGroundAltitude(this.userConfig.hoverHeight)
        end
    end
    
    function this:toggleLandingMode(state)
        if state == nil then state = not this.landingMode end
        this.landingMode = state
        autoLand = state
        local gCache = globals
        -- TGS Disabled saving (3rd value)
        Config:setValue(configDatabankMap.landingMode, state, false)
        if this.landingMode then
            gCache.altitudeHold = false
            gCache.orbitalHold = false
            gCache.rotationDampening = true
            inputs.brakeLock = false
            --[[
            inputs.brake = 1
            unit.deployLandingGears()
            if controlMode() == 'cruise' then
                swapControl()
            end
            NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
            NAV.axisCommandManager:setTargetSpeedCommand(axisCommandId.longitudinal,0)
            NAV.axisCommandManager:setTargetGroundAltitude(-1)
            ]]
            --links.electronics:OpenDoors()
            --TODO make doors open again?
            enableAutoLand()
        else
            --[[
            NAV.axisCommandManager:resetCommand(axisCommandId.vertical)
            NAV.axisCommandManager:setTargetGroundAltitude(AutoPilot.userConfig.hoverHeight)
            NAV.axisCommandManager:activateGroundEngineAltitudeStabilization()
            unit.retractLandingGears()
            ]]
            inputs.brake = 0
            --links.electronics:CloseDoors()
            if Engines then Nav:prepareForFlight() end
        end
    end

    return this
end
)()


-- Return 'surface' if altitude is within the body's atmosphere, else 'space'.
-- Used by setTargetData to classify /goto destinations so planRoute knows
-- which flight profile to build.
function getLoc(body, altitude)
    if body.hasAtmosphere and altitude < body.atmoRadius - body.radius then
        return 'surface'
    elseif not body.hasAtmosphere and altitude < body.surfaceMaxAltitude + 5000 then
        return 'surface'
    else
        return 'space'
    end
end


-- Maintain a circular orbit at the current altitude.
-- Calls setTargetOrbitAlt() to compute the required tangential speed,
-- then feeds it into NAV.axisCommandManager as a longitudinal target.
-- Runs every tick while globals.orbitalHold == true.
function orbitHold()
    setTargetOrbitAlt()
    local gCache = globals
    local apoDiff = (gCache.targetOrbitAlt - constructData.orbitFocus.orbitAltTarget)
    local minmax = 20000 + constructData.constructSpeed
    local orbPitch = (utils.smoothstep(apoDiff, -minmax, minmax) - 0.5) * 2 * AutoPilot.userConfig.maxPitch
    if gCache.inAtmo then
        orbPitch = AutoPilot.userConfig.maxPitch
    end
    return orbPitch
end

-- Hold the current altitude using a PID controller.
-- Reads globals.altitudeHold target, computes vertical error,
-- and commands the NAV vertical axis to correct it.
-- Runs every tick while globals.altitudeHold == true.
function altHold()
    local gCache = globals
    local autoPilot = AutoPilot
    local constructData = constructData
    if autoPilot.enabled or gCache.altitudeHold or gCache.orbitalHold or gCache.apMode == 'Orbit' then
        local altitude = constructData.altitude
        local altDiff = (gCache.holdAltitude - altitude)
        local minmax = 500 + constructData.constructSpeed
        gCache.targetPitch = (utils.smoothstep(altDiff, -minmax, minmax) - 0.5) * 2 * AutoPilot.userConfig.maxPitch
        if altDiff < 0 and gCache.inAtmo then
            gCache.targetPitch = gCache.targetPitch/6
        end
        local pitch = constructData.rpy.pitch
        local autoPitchThreshold = 0.1
            if math.abs(gCache.targetPitch - pitch) > autoPitchThreshold then
                if (pitchPID3 == nil) then
                    pitchPID3 = pid.new(0.02, 0, 0.1)
                end
                pitchPID3:inject(gCache.targetPitch - pitch)
                local autoPitchInput2 = pitchPID3:get()
                pitchInput2 = autoPitchInput2
            end
    end
end

-- Return the current control mode as a human-readable string.
-- Maps unit.getControlMode() values: 0 → 'travel', 1 → 'cruise'.
function controlMode()
	if unit.getControlMode() == 0 then  --travel = 0 cruise = 1, so make them opposite
		return 'travel'
	else
		return 'cruise'
	end
end

-- Toggle between travel and cruise master modes.
-- Calls unit.cancelCurrentControlMasterMode() which the DU engine uses
-- to cycle through available modes.
function swapControl()
    unit.cancelCurrentControlMasterMode()
end

-- Reset all autopilot state to standby without disabling the AP.
-- Clears the current route, target, orbit/altitude hold flags,
-- and resets throttle and braking state.
function resetAP()
    local gCache = globals
    --debugPrint("Reset Autopilot")
    gCache.aimTarget = 'none'
    gCache.orbitLock = false
    gCache.brakeTrigger = false
    gCache.spaceBrakeTrigger = false
    gCache.stallProtect = false
    gCache.lastProjectedDistance = 10000000
    gCache.missedTarget = false
    gCache.horizontalStopped = false
    gCache.apMode = 'standby'
    gCache.initTurn = true
    gCache.autoStartTime = system.getArkTime()
    gCache.apEngageTime = system.getArkTime()  -- FIX 5: record engage time for brake grace period
    inputs.brakeLock = false
end

-- Disable all flight-assist modes (altitude hold, orbit hold, follow mode)
-- and release NAV ground stabilisation. Called when the AP is turned off
-- or the pilot takes manual control.
function resetModes()
    local gCache = globals
    local autoPilot = AutoPilot
    autoPilot.enabled = false
    resetAP() --reset Modes
    gCache.altitudeHold = false
    gCache.orbitalHold = false
    gCache.followMode = false
    gCache.radialIn = false
    gCache.radialOut = false
    gCache.cameraAim = false
    radialMode = 'none'
end

-- Compute and cache the target tangential speed for a circular orbit at
-- the current altitude: v = sqrt(GM / r).  Stored in globals for orbitHold().
function setTargetOrbitAlt()
    local gCache = globals
    local body = constructData.body
    local targetBody = AutoPilot.targetBody
    local altBuff = constructData.constructMass/2500
    if gCache.apMode == 'Orbit' then
        local atmoRad
        if sameBody then
            atmoRad = targetBody.hasAtmosphere and (targetBody.atmoRadius - targetBody.radius)+1500 or body.surfaceMaxAltitude + 3000
        else
            atmoRad = body.hasAtmosphere and (body.atmoRadius - body.radius)+5000 or body.surfaceMaxAltitude + 3000
        end
        gCache.targetOrbitAlt = (atmoRad)+altBuff
    elseif gCache.manualOrbitAlt ~= 0 then
        gCache.targetOrbitAlt = gCache.manualOrbitAlt
    else
        if body.hasAtmosphere and gCache.manualOrbitAlt == 0 then
            gCache.targetOrbitAlt = (body.atmoRadius - body.radius)+3000+altBuff --- Setup these to be manually adjustable like altHold.
        else
            gCache.targetOrbitAlt = body.surfaceMaxAltitude + 3000+altBuff
        end
    end

end

-- AI Generated, does same as setTargetOrbitAlt
function getSafeOrbitAltitude(body)
    if body == nil then return 0 end
    local altBuff = 0
    if constructData ~= nil and constructData.constructMass ~= nil then
        altBuff = constructData.constructMass / 2500
    end
    if bodyHasAtmo(body) then
        local radius = body.radius or 0
        local atmoRadius = body.atmoRadius or (radius + (body.atmoAltitude or 0))
        local atmoEdge = atmoRadius - radius
        return (atmoEdge or 0) + 3000 + altBuff
    end
    return (body.surfaceMaxAltitude or 0) + 3000 + altBuff
end

-- Remaining atmosphere fraction follows a power-law falloff: density = (1 - h/thickness)^power
-- Power values are per-body, determined empirically from measured 10% density altitudes.
-- Default power of 2.0 used for bodies not in the lookup table.
ATMOSPHERE_DENSITY_CURVE_POWER_DEFAULT = 2.0
ATMOSPHERE_DENSITY_CURVE_POWER = {
    [1]   = 3.0,  -- Madis
    [2]   = 3.0,  -- Alioth
    [3]   = 2.0,  -- Thades
    [4]   = 3.5,  -- Talemai
    [6]   = 2.5,  -- Sicari
    [7]   = 2.0,  -- Sinnen
    [8]   = 2.0,  -- Teoma
    [9]   = 3.0,  -- Jago
    [26]  = 2.0,  -- Sanctuary
    [27]  = 2.5,  -- Haven
    [100] = 2.5,  -- Lacobus (estimated, no measurement)
}

---@param bodyId number|nil @The body ID to get the atmosphere power for.
---@return number @The atmosphere density curve power for the body.
function getAtmosphereDensityCurvePower(bodyId)
    if bodyId and ATMOSPHERE_DENSITY_CURVE_POWER[bodyId] then
        return ATMOSPHERE_DENSITY_CURVE_POWER[bodyId]
    end
    return ATMOSPHERE_DENSITY_CURVE_POWER_DEFAULT
end

---@param altitude number @Altitude in meters above the surface where the density should be sampled.
---@param atmoThickness number @Total atmosphere thickness for the current body.
---@param bodyId number|nil @Optional body ID for per-body power lookup.
---@return number @Remaining atmospheric density in percent (0-100).
function getAtmosphereDensityPercentAtAltitude(altitude, atmoThickness, bodyId)
    atmoThickness = tonumber(atmoThickness) or 0
    if atmoThickness <= 0 then
        return 0
    end

    altitude = math.max(altitude or 0, 0)
    local normalized = utils.clamp(1 - (altitude / atmoThickness), 0, 1)
    if normalized == 0 then
        return 0
    end

    local power = getAtmosphereDensityCurvePower(bodyId)
    local densityFraction = normalized ^ power
    return utils.clamp(densityFraction * 100, 0, 100)
end

---@param percent number @Desired atmospheric density percentage (0-100).
---@param atmoThickness number @Total atmosphere thickness for the current body.
---@param bodyId number|nil @Optional body ID for per-body power lookup.
---@return number @Altitude in meters where the atmosphere drops to the requested percentage.
function getAltitudeForAtmospherePercent(percent, atmoThickness, bodyId)
    atmoThickness = tonumber(atmoThickness) or 0
    if atmoThickness <= 0 then
        return 0
    end

    percent = utils.clamp(percent or 0, 0, 100)
    if percent == 0 then
        return atmoThickness
    end
    if percent == 100 then
        return 0
    end

    local power = getAtmosphereDensityCurvePower(bodyId)
    local densityFraction = percent / 100
    local normalizedRemaining = math.max(densityFraction, 0.0000001) ^ (1 / power)
    local normalizedAltitude = utils.clamp(1 - normalizedRemaining, 0, 1)
    return normalizedAltitude * atmoThickness
end

--##################################################
--src\\behaviour\\electronics.lua
--##################################################
Electronics = (
function()
    local this = {}

    this.doors = {}
    this.forcefields = {}
    this.switches = {}
    this.queue = {}

    function this:update(state, elements)
        while #this.queue > 0 do
            table.remove(this.queue)()
        end
    end

    function this:SetElement(state, elements)
        if state == nil then state = true end
        for _,element in pairs(elements) do
            if state then
                element.deactivate()
                table.insert(this.queue, element.activate)
            else
                element.activate()
                table.insert(this.queue, element.deactivate)
            end
        end
    end

    function this:OpenDoors() this:SetElement(true, this.doors) end
    function this:CloseDoors() this:SetElement(false, this.doors) end

    function this:ForcefieldsOn() this:SetElement(true, this.forcefields) end
    function this:ForcefieldsOff() this:SetElement(false, this.forcefields) end

    function this:SwitchesOn() this:SetElement(true, this.switches) end
    function this:SwitchesOff() this:SetElement(false, this.switches) end

    return this
end
)()

--##################################################
--src\\behaviour\\engines.lua
--##################################################
function getTargetAngularVelocity(finalPitchInput, finalRollInput, finalYawInput)
    local gCache = globals
    local autoPilot = AutoPilot
    local constructData = constructData
    local aimStrength = 0.3 --export: Aim Strength -- 0.05 to ~3 (no real limit but beyond these values has less/no effect or may cause problems) if your ship often swings past where it's trying to aim and wobbles back and forth, reduce this. if you want it to snap at a point faster/stronger(smaller nimble ships) increase it.
    local finalInput = 
    finalPitchInput * pitchSpeedFactor * constructData.worldRight
    + finalRollInput * rollSpeedFactor * constructData.worldForward
    + finalYawInput * yawSpeedFactor * constructData.worldUp
    targetRoll = 0
    local horizontalRight = constructData.worldVertical:cross(constructData.worldForward):normalize()
    local horizontalForward = constructData.worldVertical:cross(-constructData.worldRight):normalize()
    if (pitchPID2 == nil) then
        pitchPID2 = pid.new(0.02, 0, 0.2)
        rollPID2 = pid.new(0.1, 0, 0.1)
        yawPID2 = pid.new(0.1, 0, 0.1)
    end

    if  constructData.constructSpeed*3.6 < 100 and (gCache.inAtmo or (not constructData.body.hasAtmosphere and constructData.altitude < constructData.body.surfaceMaxAltitude+1000)) and not autoPilot.enabled and autoPilot.userConfig.slowFlat then
        gCache.aimTarget = 'Flat'
        targetAngularVelocity = constructData.worldVertical:cross(constructData.worldUp) + finalInput
    else
        targetAngularVelocity = finalInput
    end

    -- In atmosphere?
    if constructData.worldVertical:len() > 0.01 and unit.getAtmosphereDensity() > 0.0 then
        local autoRollRollThreshold = 1.0
        -- autoRoll on AND constructData.cRD is big enough AND player is not rolling
        if autoRoll == true and constructData.currentRollDegAbs > autoRollRollThreshold and finalRollInput == 0 then
            local targetRollDeg = utils.clamp(0,constructData.currentRollDegAbs-30, constructData.currentRollDegAbs+30);  -- we go back to 0 within a certain limit
            if (rollPID == nil) then
                rollPID = pid.new(autoRollFactor * 0.01, 0, autoRollFactor * 0.1) -- magic number tweaked to have a default factor in the 1-10 range
            end
            rollPID:inject(targetRollDeg - constructData.currentRollDeg)
            local autoRollInput = rollPID:get()

            targetAngularVelocity = targetAngularVelocity + autoRollInput * constructData.worldForward
        end
        local turnAssistRollThreshold = 20.0
        -- turnAssist AND constructData.cRD is big enough AND player is not pitching or yawing
        if turnAssist == true and constructData.currentRollDegAbs > turnAssistRollThreshold and finalPitchInput == 0 and finalYawInput == 0 then
            local rollToPitchFactor = turnAssistFactor * 0.1 -- magic number tweaked to have a default factor in the 1-10 range
            local rollToYawFactor = turnAssistFactor * 0.025 -- magic number tweaked to have a default factor in the 1-10 range

            -- rescale (turnAssistRollThreshold -> 180) to (0 -> 180)
            local rescaleRollDegAbs = ((constructData.currentRollDegAbs - turnAssistRollThreshold) / (180 - turnAssistRollThreshold)) * 180
            local rollVerticalRatio = 0
            if rescaleRollDegAbs < 90 then
                rollVerticalRatio = rescaleRollDegAbs / 90
            elseif rescaleRollDegAbs < 180 then
                rollVerticalRatio = (180 - rescaleRollDegAbs) / 90
            end

            rollVerticalRatio = rollVerticalRatio * rollVerticalRatio

            local turnAssistYawInput = - constructData.currentRollDegSign * rollToYawFactor * (1.0 - rollVerticalRatio)
            local turnAssistPitchInput = rollToPitchFactor * rollVerticalRatio

            targetAngularVelocity = targetAngularVelocity
                                + turnAssistPitchInput * constructData.worldRight
                                + turnAssistYawInput * constructData.worldUp
        end
    end

    if autoPilot.enabled or gCache.altitudeHold or gCache.orbitalHold then

            local speedCheck = utils.map(utils.clamp(constructData.constructSpeed,80,150), 80, 150, 0, 1)
        if autoPilot.enabled and constructData.constructSpeed > 80 then
            if not gCache.inAtmo or gCache.altitudeHold then
                targetRoll = 0
            --targetRoll = utils.clamp(utils.round(-math.deg(signedRotationAngle(constructData.worldUp, -constructData.worldForward, vectorToPoint(autoPilot.target):project_on_plane(constructData.worldVertical))),0.01)*2,-45,45)*speedCheck
            elseif math.abs(getVelocityTargetAngle()) < 2 or math.abs(getVelocityTargetAngle()) > 170 then
                targetRoll = 0 
            else
                targetRoll = utils.clamp(getVelocityTargetAngle()*2,-AutoPilot.userConfig.maxRoll,AutoPilot.userConfig.maxRoll)*speedCheck
            end
        end
            --rollPID2:inject(targetRoll-constructData.rpy.roll)
            --rollInput2 = rollPID2:get()ee
    end


    if gCache.orbitalHold or gCache.apMode == 'Orbit' then
        aimStrength = utils.clamp(aimStrength-0.1, 0.2,0.4)
        gCache.aimTarget = 'Orbit Hold'

        if not gCache.inOrbit then
            --local orbitfwd = circleNormal(vec3(getReticle(vec3(getXYZ(constructData.worldForward)))))
            --local orbitright = circleNormal(vec3(getReticle(vec3(getXYZ(-constructData.worldRight)))))
            if constructData.altitude < gCache.holdAltitude and constructData.vertSpeed < 0 and gCache.inAtmo then
                gCache.aimTarget = 'Orbit Atmo Pitch'
                --targetAngularVelocity = orbitfwd:rotate((orbitHold())*constants.deg2rad, orbitright):cross(constructData.worldForward)
                targetAngularVelocity = -horizontalForward:rotate((gCache.targetPitch)*constants.deg2rad, horizontalRight):cross(constructData.worldForward)
                if gCache.apMode == 'Orbit' then
                    targetAngularVelocity = ((circleNormal(autoPilot.target)):rotate((gCache.targetPitch)*constants.deg2rad, horizontalRight)):cross(constructData.worldForward)
                end
            elseif constructData.orbitFocus.orbitAltTarget < (gCache.targetOrbitAlt-100) or constructData.orbitFocus.orbitAltTarget > (gCache.targetOrbitAlt+100) then
                gCache.aimTarget = 'Orbit Pitch'
                targetAngularVelocity = -horizontalForward:rotate((orbitHold())*constants.deg2rad, horizontalRight):cross(constructData.worldForward)
                --targetAngularVelocity = orbitfwd:rotate((orbitHold())*constants.deg2rad, orbitright):cross(constructData.worldForward)
                if gCache.apMode == 'Orbit' then
                    targetAngularVelocity = (circleNormal(autoPilot.target)):rotate((orbitHold())*constants.deg2rad, horizontalRight):cross(constructData.worldForward)
                    if  math.abs(getVelocityTargetAngle()) < 30 and math.abs(getVelocityTargetAngle()) > 1 and constructData.constructSpeed > 50 then --TODO also Distance Projected maybe?
                        gCache.aimTarget = 'Orbit T2'
                        targetAngularVelocity = ((variousVectors((circleNormal(autoPilot.target))).vecMain)):rotate(((orbitHold())*constants.deg2rad)*1.5, horizontalRight):cross(constructData.worldForward)
                    end
                end
            else
                gCache.aimTarget = 'Orbit Flat'
                targetAngularVelocity = constructData.worldVertical:cross(constructData.worldUp)
                targetAngluarVelocity = targetAngularVelocity + constructData.worldVelocityDirection:cross(-constructData.worldForward)
                if gCache.apMode == 'Orbit' then
                    targetAngularVelocity = (circleNormal(autoPilot.target)):cross(constructData.worldForward)
                    if  math.abs(getVelocityTargetAngle()) < 30 and math.abs(getVelocityTargetAngle()) > 1 then
                    targetAngularVelocity = ((variousVectors((circleNormal(autoPilot.target))).vecMain)):cross(constructData.worldForward) + pitchInput2 * constructData.worldRight
                    end
                end
            end
            if (math.abs(getVelocityTargetAngle()) > 80 or constructData.constructSpeed < 10) and gCache.apMode == 'Orbit' then
                targetAngularVelocity = ((circleNormal(autoPilot.target)):project_on_plane(constructData.worldForward)):cross(constructData.worldForward) + finalInput
                targetAngularVelocity = targetAngularVelocity + constructData.worldVertical:cross(constructData.worldUp)      
            end
        else
            targetAngularVelocity =  constructData.worldVelocityDirection:cross(-constructData.worldForward) + finalInput
            if gCache.apMode == 'Orbit' then
                targetAngularVelocity = (circleNormal(autoPilot.target)):cross(constructData.worldForward)
            end
        end
        targetAngularVelocity = targetAngularVelocity + -horizontalRight:rotate(targetRoll*constants.deg2rad, constructData.worldForward):cross(constructData.worldRight) + finalInput
        targetAngularVelocity = vec3{utils.clamp(targetAngularVelocity.x,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.y,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.z,-aimStrength,aimStrength)}
    end

    if gCache.altitudeHold then
        gCache.aimTarget = 'Alt Hold'
        targetAngularVelocity = -horizontalForward:rotate((gCache.targetPitch)*constants.deg2rad, horizontalRight):cross(constructData.worldForward) + finalInput
        targetAngularVelocity = targetAngularVelocity + -horizontalRight:rotate(targetRoll*constants.deg2rad, constructData.worldForward):cross(constructData.worldRight)
    end

    if autoPilot.enabled then
        if gCache.apMode == 'agg' then
            targetAngularVelocity = (circleNormal(autoPilot.target)):cross(constructData.worldForward)
            targetAngularVelocity = targetAngularVelocity + constructData.worldVertical:cross(constructData.worldUp)
        end

        if gCache.apMode == 'Space Braking' then
            -- p("setting aim target: Space Braking")
            gCache.aimTarget = 'Space Brk'
            targetAngularVelocity = ((circleNormal(autoPilot.target))):cross(constructData.worldForward)
            targetAngularVelocity = targetAngularVelocity + constructData.worldVertical:cross(constructData.worldUp)
        end

        if gCache.apMode == 'reEntry' then
            -- p("setting aim target: ReEntry)
            gCache.aimTarget = 'reEntry'
            local reEntryAim = circleNormal(autoPilot.target) or constructData.worldForward
            local reEntryPitch = (gCache.targetPitch or AutoPilot.userConfig.maxPitch or 45) * constants.deg2rad
            local pitchAxis = reEntryAim:cross(constructData.worldVertical)
            if pitchAxis:len() > 1e-6 and math.abs(reEntryPitch) > 0 then
                reEntryAim = reEntryAim:rotate(reEntryPitch, pitchAxis:normalize())
            elseif horizontalRight and math.abs(reEntryPitch) > 0 then
                reEntryAim = -horizontalForward:rotate(reEntryPitch, horizontalRight)
            end
            targetAngularVelocity = reEntryAim:cross(constructData.worldForward)
            targetAngularVelocity = targetAngularVelocity + constructData.worldVertical:cross(constructData.worldUp)
        end

        if gCache.apMode == 'Atmo Travel' then
            if math.abs(getTargetAngle()) > 30 then
                pitchRotate = 0 
            else
                pitchRotate = (gCache.targetPitch)*constants.deg2rad
            end
            
            local speedLimit = 28 -- m/s (~100 km/h)
            local wrongDirection = math.abs(getVelocityTargetAngle()) > 90 and constructData.constructSpeed > speedLimit
            local tooSlow = constructData.constructSpeed < speedLimit
            local tooClose = projectedDistance(autoPilot.target) < 300 and constructData.constructSpeed < speedLimit*4
            local reason = wrongDirection and " over 90deg" or tooSlow and " under "..speedLimit.." m/s" or tooClose and " too close"
            if reason then
                gCache.aimTarget = 'TargetFlat'..reason
                targetAngularVelocity = ((circleNormal(autoPilot.target)):project_on_plane(constructData.worldForward)):cross(constructData.worldForward)
                targetAngularVelocity = targetAngularVelocity + constructData.worldVertical:cross(constructData.worldUp)
            elseif  math.abs(getVelocityTargetAngle()) < 30 and math.abs(getVelocityTargetAngle()) > 1 and constructData.constructSpeed > 50 then --TODO also Distance Projected maybe?
                gCache.aimTarget = 'T2'
                targetAngularVelocity = ((variousVectors((circleNormal(autoPilot.target))).vecMain)):rotate(math.min(pitchRotate*1.5,90), horizontalRight):cross(constructData.worldForward) + pitchInput2 * constructData.worldRight
            else
                gCache.aimTarget = 'Pitch Target'
                targetAngularVelocity = ((circleNormal(autoPilot.target)):rotate(pitchRotate, horizontalRight)):cross(constructData.worldForward)
            end

            targetAngularVelocity = targetAngularVelocity + -horizontalRight:rotate(targetRoll*constants.deg2rad, constructData.worldForward):cross(constructData.worldRight)
        end 

        if sameBody and autoPilot.targetLoc == 'surface' then -- Brake Landing
            local parachuteLandHorizontalDist = 600
            local altDiff = (constructData.altitude - getAltitude(autoPilot.target))
            local flattenAlt = 200 -- height above target point to flatten out at
            local exitAPLandingAlt = 80 -- height above target point to exit AP and "autoland"

            if gCache.brakeTrigger and gCache.lastProjectedDistance < parachuteLandHorizontalDist then
                -- if within 600m HORIZONTAL of target point
                -- FIXME this should account for height also? and calculate angle
                --print(tostring(NAV.axisCommandManager.targetGroundAltitude))
                --print("I see ground: "..tostring(withinParkingRange()))
                gCache.aimTarget = 'Brake Landing'
                -- Aim bottom of ship toward target point (and rotate facing it)
                --targetAngularVelocity = (circleNormal(autoPilot.target)):cross(constructData.worldForward)
                --targetAngularVelocity = (targetAngularVelocity/3) + vectorToPoint(autoPilot.target):cross(-constructData.worldUp)-- LandingVec Test
                --debugPrint("inSpace: "..inSpace.." not inSpace: "..tostring(not inSpace))
                if altDiff > flattenAlt and not inSpace then -- and math.abs(getTargetAngle()) < 90
                    local md = 500 --metersPerTenthDegree
                    local ad = utils.clamp(altDiff,md,md*5)-- 500-2500
                    local angleAltDiff = 0.6-(utils.clamp(ad / md, 1, 5) * 0.1) -- 2500m = 0.1 rad (5.7deg), 500m = 0.5 rad (28.6deg)
                    local maxAngleDeg = AutoPilot.userConfig.maxPitch--45 -- cap the aim angle
                    local brakeOverDeg = maxAngleDeg*0.8 -- lock brakes when over this angle
                    --local maxFallSpeed = (3+(altDiff/20))*3.6 -- at 100m = 15kph, 1000m = 60kph, 2000m = 110kph -- better to calc vel angle than xyzSpeedKPH >= maxFallSpeed
                    --debugPrint("ad: "..ad.." angleAltDiff: "..angleAltDiff.." maxFallSpeed: "..maxFallSpeed)

                    local v = vectorToPoint(AutoPilot.target):normalize() -- Blue
                    local angleVelVsTarget = math.acos(utils.clamp(v:dot(-constructData.worldVelocityDirection), -1, 1))
                    local worldV = -constructData.worldVertical:normalize() -- Red
                    local horizontalDist = projectedDistance(AutoPilot.target)

                    local horizontalRight = worldV:cross(v):normalize() -- Purple
                    local adjustedAim
                    if horizontalRight:len() < 1e-6 then
                        -- axis undefined when vectors are parallel/anti-parallel, fallback to original vector
                        adjustedAim = v
                    else
                        local clampedAimAngle = utils.clamp((horizontalDist*angleAltDiff*constants.deg2rad), 0, math.rad(maxAngleDeg)) -- 
                        --if gCache.debug then print("Brake Aiming at target angle: "..(math.deg(clampedAimAngle))) end
                        gCache.aimTarget = 'Brake Aiming'
                        if horizontalDist > 0.5 then -- Not sure if this is needed, trying to prevent from rotating when not needed
                            adjustedAim = worldV:rotate(clampedAimAngle, horizontalRight)
                        else
                            adjustedAim = worldV
                        end
                        --print("brakeOverSpd: "..(altDiff/20))
                        if clampedAimAngle >= (brakeOverDeg*constants.deg2rad) and angleVelVsTarget > 30 then
                            brakeCtrl = 101
                            inputs.brake = 1
                        end
                    end

                    -- local rotateTowardPoint = (circleNormal(autoPilot.target)):cross(constructData.worldForward)
                    -- targetAngularVelocity = (rotateTowardPoint/20) + (adjustedAim:cross(-constructData.worldUp))-- LandingVec Test
                    targetAngularVelocity = adjustedAim:cross(-constructData.worldUp)-- LandingVec Test
                    --if adjustedAim:cross(-constructData.worldUp):len() < 1e-6 then print("Adjusted Aim Vector too small!") end

                    -- local z_comp_up = targetAngularVelocity:dot(constructData.worldUp)              -- positive = +Z (up), negative = -Z (down)
                    -- local tav_len = targetAngularVelocity:len()
                    -- local pct_up = tav_len > 1e-9 and (z_comp_up / tav_len * 100) or 0
                    -- DUSystem.print(string.format("TAV Z component (up): %+0.4f  |  magnitude: %.4f  |  pct along Z: %.1f%%", z_comp_up, tav_len, pct_up))

                else
                    -- flatten and keep going down
                    gCache.aimTarget = 'Flat'
                    if altDiff > flattenAlt then
                        targetAngularVelocity = (circleNormal(autoPilot.target)):cross(constructData.worldForward)
                        targetAngularVelocity = targetAngularVelocity + constructData.worldVertical:cross(constructData.worldUp)
                    else
                        targetAngularVelocity = constructData.worldVertical:cross(constructData.worldUp)
                    end
                end

                --local fallingSlow = (math.abs(constructData.vertSpeed*3.6) < 3 and gCache.lastProjectedDistance < 30)
                if withinParkingRange() then --vDistLeft < exitAPLandingAlt then
                    debugPrint("Autopilot: Reached landing target, exiting autopilot and engaging autoland")
                    autoPilot.onPointReached()
                end

            end
        end

        --override if in initTurn mode
        if gCache.initTurn then
            gCache.aimTarget = 'Init Turn'
            local body = constructData.body or AutoPilot.targetBody or { surfaceMaxAltitude = 0 }
            local curAltitude = constructData.altitude or 0
            local currentAngle = getTargetAngle() --TODO this should calculate being in space properly
            local startPitchRatio = 0.2 -- 0-1 where 0 starts at 0 pitch and 1 starts at full pitch
            local endPitchRatio = 0.6 -- 0-1 ratio of thrust where pitch reaches max angle
            -- so 0.5 means start at 50% of max angle, and 0.7 means at 70% thrust we reach max angle
            local detectGround = withinParkingRange()
            local nearBodySurface = curAltitude < (body.surfaceMaxAltitude + 1000)
            local angleUp = nearBodySurface and detectGround

            local thrustRatio = getForwardThrustRatio()
            local subThrustRatio
            if endPitchRatio <= constants.epsilon then
                subThrustRatio = utils.clamp(thrustRatio, 0, 1)
            else
                subThrustRatio = utils.clamp(thrustRatio / endPitchRatio, 0, 1)
            end

            -- Determine the aim point (override or autopilot target)
            local aimPoint = gCache.apOverridePoint or autoPilot.target
            -- Base aim: point the construct at the target location (flat, on the gravity plane)
            local baseAim = circleNormal(aimPoint) or constructData.worldForward
            targetAngularVelocity = baseAim:cross(constructData.worldForward)
            -- Keep level with horizontal
            targetAngularVelocity = targetAngularVelocity + constructData.worldVertical:cross(constructData.worldUp)
            -- If angleUp is true and we're roughly facing the target (< 20 degrees off), apply pitch-up
            if angleUp and math.abs(currentAngle) < 20 then
                local targetPitch = gCache.targetPitch
                    or AutoPilot.userConfig.maxPitch
                    or 45
                local pitchRatio = utils.clamp(startPitchRatio + (1 - startPitchRatio) * subThrustRatio, 0, 1)
                local pitchDeg = targetPitch * pitchRatio
                local pitchedAim = baseAim:rotate(pitchDeg * constants.deg2rad, horizontalRight)
                targetAngularVelocity = pitchedAim:cross(constructData.worldForward)
                targetAngularVelocity = targetAngularVelocity + constructData.worldVertical:cross(constructData.worldUp)
                gCache.aimTarget = 'Init Turn (Pitch Up)'
            end

            targetAngularVelocity = targetAngularVelocity + -horizontalRight:rotate(targetRoll*constants.deg2rad, constructData.worldForward):cross(constructData.worldRight)

        end
        
        local dist2PlanetCenter = vector.dist(constructData.constructPosition,autoPilot.targetBody.center)
        local overRideTargetAngle = false or
            (gCache.apMode == 'Transfer' and " :Trf") or 
            (gCache.apMode == 'Horizon' and " :Hrz") or 
            (gCache.apMode == 'Space Braking' and (sameBody or dist2PlanetCenter > 200000 ) and " :Spb") or 
            (not gCache.apFarSide and autoPilot.targetLoc == 'space' and not gCache.inAtmo and " :Ext") or
            nil
        if overRideTargetAngle then
            -- p("setting aim target: Override "..overRideTargetAngle)
            local aimPoint = gCache.apOverridePoint or autoPilot.target
            local tagReason = overRideTargetAngle or ""
            local tagOverride = gCache.apOverridePoint and tagReason..' (Override)' or tagReason
            local angleTo = getSpaceVelocityAngleTo() or 0
            -- local farSideActive = gCache.apFarSide and not gCache.inAtmo and (gCache.apMode == 'Transfer' or gCache.apMode == 'Horizon' )
            -- p("Aim Target: "..tostring(gCache.aimTarget))
            if math.abs(angleTo) > 60 then
                gCache.aimTarget = 'T:Backwards' .. tagOverride
                targetAngularVelocity = vectorToPoint(aimPoint):cross(constructData.worldForward) 
            elseif (constructData.constructSpeed*3.6 <= 3000 and autoPilot.targetLoc == 'surface') then
                gCache.aimTarget = 'T:Surface' .. tagOverride
                targetAngularVelocity = vectorToPoint(aimPoint):cross(constructData.worldForward) 
            elseif (constructData.constructSpeed*3.6 < 500 and autoPilot.targetLoc == 'space') then
                gCache.aimTarget = 'T:Space' .. tagOverride
                targetAngularVelocity = vectorToPoint(aimPoint):cross(constructData.worldForward) 
            else
                gCache.aimTarget = 'T:Cross' .. tagOverride
                targetAngularVelocity = variousVectors(vectorToPoint(aimPoint)).vecMain:cross(constructData.worldForward)
            end
            if gCache.inAtmo then
                targetAngularVelocity = targetAngularVelocity + -horizontalRight:rotate(targetRoll*constants.deg2rad, constructData.worldForward):cross(constructData.worldRight)
            end
        end
      if spcVector ~= 'ninety' then
        targetAngularVelocity = vec3{utils.clamp(targetAngularVelocity.x,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.y,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.z,-aimStrength,aimStrength)} + finalInput
      else
        targetAngularVelocity = targetAngularVelocity + finalInput
      end
    end

    if gCache.stallProtect and constructData.constructSpeed > 55 and not gCache.brakeTrigger then --Stall Protection
        gCache.aimTarget = 'Stall Protect'
        targetAngularVelocity = -constructData.worldVelocityDirection:cross(constructData.worldForward) + finalInput
        targetAngularVelocity = targetAngularVelocity + -horizontalRight:rotate(targetRoll*constants.deg2rad, constructData.worldForward):cross(constructData.worldRight)
    end

    if gCache.radialOut then
        targetAngularVelocity = constructData.worldVertical:cross(constructData.worldForward)
        targetAngularVelocity = vec3{utils.clamp(targetAngularVelocity.x,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.y,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.z,-aimStrength,aimStrength)} + finalInput
    end

    if gCache.radialIn then
        targetAngularVelocity = constructData.worldVertical:cross(-constructData.worldForward)
        targetAngularVelocity = vec3{utils.clamp(targetAngularVelocity.x,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.y,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.z,-aimStrength,aimStrength)} + finalInput
    end

    if gCache.cameraAim then
        if gCache.inAtmo then
            targetAngularVelocity = vec3(system.getCameraWorldForward()):cross(-constructData.worldForward)
            targetAngularVelocity = targetAngularVelocity + -horizontalRight:rotate(targetRoll*constants.deg2rad, constructData.worldForward):cross(constructData.worldRight)
            targetAngularVelocity = vec3{utils.clamp(targetAngularVelocity.x,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.y,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.z,-aimStrength,aimStrength)}
        else
            targetAngularVelocity = vec3(system.getCameraWorldForward()):cross(-constructData.worldForward)
            targetAngularVelocity = vec3{utils.clamp(targetAngularVelocity.x,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.y,-aimStrength,aimStrength),utils.clamp(targetAngularVelocity.z,-aimStrength,aimStrength)}
        end
    end

    if gCache.followMode then
        targetAngularVelocity = (circleNormal(playerData.playerPosition)):cross(constructData.worldForward)
        targetAngularVelocity = targetAngularVelocity + -horizontalRight:rotate(targetRoll*constants.deg2rad, constructData.worldForward):cross(constructData.worldRight)   
    end

    return targetAngularVelocity
end

-- Engine commands
function applyEngineCommands(targetAngularVelocity, angularAcceleration, brakeAcceleration)
    local gCache = globals
    local aCache = axis
    local autoPilot = AutoPilot
    local keepCollinearity = 1 -- for easier reading
    local dontKeepCollinearity = 0 -- for easier reading
    local tolerancePercentToSkipOtherPriorities = 1 -- if we are within this tolerance (in%), we don't go to the next priorities

    NAV:setEngineTorqueCommand('torque', angularAcceleration, keepCollinearity, 'airfoil', '', '', tolerancePercentToSkipOtherPriorities)
    NAV:setEngineForceCommand('brake', brakeAcceleration)

    -- Autonavigation aka Cruise Control
    local autoNavigationEngineTags = ''
    local autoNavigationAcceleration = vec3()
    local autoNavigationUseBrake = false
    
    local longitudinalPrimaryTags = 'primary'
    local longitudinalSecondaryTags = 'secondary'
    local longitudinalTertiaryTags = 'tertiary'
    local longitudinalEngineTags = 'thrust analog longitudinal'
    local lateralStrafeEngineTags = 'thrust analog lateral'
    local verticalStrafeEngineTags = 'thrust analog vertical'
    local verticalAirfoilTags = 'vertical airfoil'
    local lateralAirfoilTags = 'lateral airfoil'
    local longitudinalCruiseIsOn = NAV.axisCommandManager:getAxisCommandType(axisCommandId.longitudinal) == axisCommandType.byTargetSpeed
    local lateralCruiseIsOn = NAV.axisCommandManager:getAxisCommandType(axisCommandId.lateral) == axisCommandType.byTargetSpeed
    local verticalCruiseIsOn = NAV.axisCommandManager:getAxisCommandType(axisCommandId.vertical) == axisCommandType.byTargetSpeed

    if (longitudinalCruiseIsOn) then
        --print('cruisestuff')
        autoNavigationEngineTags = autoNavigationEngineTags .. ' , ' .. longitudinalEngineTags
        autoNavigationAcceleration = autoNavigationAcceleration + NAV.axisCommandManager:composeAxisAccelerationFromTargetSpeed(axisCommandId.longitudinal) 
    else
        if aCache.throttle1Axis ~= 0 then
            NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, aCache.throttle1Axis)
        end
        if AutoPilot.enabled then 
            -- TGS turn on throttle so it displays in the UI
            ThrottlePos = NAV.axisCommandManager:getThrottleCommand(axisCommandId.longitudinal)
        end
        local acceleration = NAV.axisCommandManager:composeAxisAccelerationFromThrottle(longitudinalEngineTags,axisCommandId.longitudinal)
        if ((constructData.atmoDensity >= 0.1 and gCache.advAtmoEngines) or (not gCache.inAtmo and gCache.advSpaceEngines) or (gCache.advSpaceEngines and gCache.advAtmoEngines)) and constructData.curThrottle > 0 then
            if gCache.boostMode == 'primary' then
                NAV:setEngineForceCommand(longitudinalSecondaryTags.. ' , ' .. longitudinalTertiaryTags, vec3(), keepCollinearity)
                if gCache.inAtmo then
                    unit.setEngineThrust('primary', gCache.maxPrimaryKP[1]*constructData.curThrottle)
                else
                    unit.setEngineThrust('primary', gCache.maxPrimaryKP[3]*constructData.curThrottle)
                end
            elseif gCache.boostMode == 'all' then
                NAV:setEngineForceCommand(longitudinalEngineTags, acceleration, keepCollinearity)
            elseif gCache.boostMode == 'locked' then
                NAV:setEngineForceCommand(longitudinalSecondaryTags.. ' , ' .. longitudinalTertiaryTags, acceleration, keepCollinearity)
                if gCache.inAtmo then
                unit.setEngineThrust('primary', gCache.maxPrimaryKP[1])
                else
                unit.setEngineThrust('primary', gCache.maxPrimaryKP[3])
                end
            elseif gCache.boostMode == 'hybrid' then
                local primThrottle = 0
                local secThrottle = 0
                local tertThrottle = 0
                --print('hybridstuff')
                local targetThrottle2 = 0
                local modifierThrottleOne = 0
                local modifierThrottleTwo = 0
                local modifierThrottleThree = 0
                   
                if gCache.inAtmo and gCache.maxTertiaryKP[1] > 0 or not gCache.inAtmo and gCache.maxTertiaryKP[3] > 0 then
                    targetThrottle2 = constructData.curThrottle*3.9
                    modifierThrottleOne = (utils.map(utils.clamp(targetThrottle2,300,330),300,330,0,30))/100
                    modifierThrottleTwo = (utils.map(utils.clamp(targetThrottle2,330,360),330,360,0,30))/100
                    modifierThrottleThree = (utils.map(utils.clamp(targetThrottle2,360,390),360,390,0,30))/100
                    primThrottle = ((utils.map(utils.clamp(targetThrottle2,0,100),0,100,0,70))/100)+modifierThrottleOne
                    secThrottle = ((utils.map(utils.clamp(targetThrottle2,100,200),100,200,0,70))/100)+modifierThrottleTwo
                    tertThrottle = ((utils.map(utils.clamp(targetThrottle2,200,300),200,300,0,100))/100)+modifierThrottleThree
                    else
                    targetThrottle2 = constructData.curThrottle*2.6
                    modifierThrottleOne = (utils.map(utils.clamp(targetThrottle2,200,230),200,230,0,30))/100
                    modifierThrottleTwo = (utils.map(utils.clamp(targetThrottle2,230,260),230,260,0,30))/100
                    primThrottle = ((utils.map(utils.clamp(targetThrottle2,0,100),0,100,0,70))/100)+modifierThrottleOne
                    secThrottle = ((utils.map(utils.clamp(targetThrottle2,100,200),100,200,0,70))/100)+modifierThrottleTwo
                    end
                    if gCache.inAtmo then
                        unit.setEngineThrust('primary', gCache.maxPrimaryKP[1]*primThrottle)
                        unit.setEngineThrust('secondary', gCache.maxSecondaryKP[1]*secThrottle)
                        unit.setEngineThrust('tertiary', gCache.maxTertiaryKP[1]*tertThrottle)
                    else
                        unit.setEngineThrust('primary', gCache.maxPrimaryKP[3]*primThrottle)
                        unit.setEngineThrust('secondary', gCache.maxSecondaryKP[3]*secThrottle)
                        unit.setEngineThrust('tertiary', gCache.maxTertiaryKP[3]*tertThrottle)
                    end


                --[[if gCache.inAtmo and gCache.maxTertiaryKP[1] > 0 or not gCache.inAtmo and gCache.maxTertiaryKP[3] > 0 then
                primThrottle = (utils.map(utils.clamp(constructData.curThrottle,0,60),0,60,0,100))/100
                secThrottle = (utils.map(utils.clamp(constructData.curThrottle,40,100),40,100,0,100))/100
                tertThrottle = (utils.map(utils.clamp(constructData.curThrottle,70,100),70,100,0,100))/100
                else
                primThrottle = (utils.map(utils.clamp(constructData.curThrottle,0,50),0,50,0,100))/100
                secThrottle = (utils.map(utils.clamp(constructData.curThrottle,50,100),50,100,0,100))/100
                end
                if gCache.inAtmo then
                    unit.setEngineThrust('primary', gCache.maxPrimaryKP[1]*primThrottle)
                    unit.setEngineThrust('secondary', gCache.maxSecondaryKP[1]*secThrottle)
                    unit.setEngineThrust('tertiary', gCache.maxTertiaryKP[1]*tertThrottle)
                else
                    unit.setEngineThrust('primary', gCache.maxPrimaryKP[3]*primThrottle)
                    unit.setEngineThrust('secondary', gCache.maxSecondaryKP[3]*secThrottle)
                    unit.setEngineThrust('tertiary', gCache.maxTertiaryKP[3]*tertThrottle)
                end]]
            end
        else
            NAV:setEngineForceCommand(longitudinalEngineTags, acceleration, keepCollinearity)
        end

    end
    --NAV.axisCommandManager:updateCommandFromActionLoop(axisCommandId.longitudinal, 0)

    --NAV:setEngineForceCommand(longitudinalPrimaryTags, constructData.worldForward:normalize()*gCache.lenTest, keepCollinearity)
    --unit.setEngineThrust('primary', maxPrimaryKP[1]*gCache.lenTest)
    
    if (lateralCruiseIsOn) then
        if gCache.lateralState then
        autoNavigationEngineTags = autoNavigationEngineTags .. ' , ' .. lateralStrafeEngineTags
        else
        NAV:setEngineForceCommand(lateralStrafeEngineTags, vec3(), dontKeepCollinearity, '', '', '', tolerancePercentToSkipOtherPriorities)
        autoNavigationAcceleration = autoNavigationAcceleration + NAV.axisCommandManager:composeAxisAccelerationFromTargetSpeed(axisCommandId.lateral)
        end
    else
        local acceleration = NAV.axisCommandManager:composeAxisAccelerationFromThrottle(lateralStrafeEngineTags,axisCommandId.lateral)
        if not gCache.lateralState then
            acceleration = vec3()
        end
        NAV:setEngineForceCommand(lateralStrafeEngineTags, acceleration, keepCollinearity)
        if autoPilot.enabled and gCache.inAtmo then
            local horizontalRight = constructData.worldVertical:cross(constructData.worldForward):normalize()
            local horizontalAcceleration = vec3()
            if getVelocityTargetAngle() < 0 then
                horizontalAcceleration = -horizontalRight*20
            end
            if getVelocityTargetAngle() > 0 then
                horizontalAcceleration = horizontalRight*20
            end   
            NAV:setEngineForceCommand(lateralAirfoilTags, horizontalAcceleration, keepCollinearity, '', '', '', tolerancePercentToSkipOtherPriorities)
        end
    end

    if (verticalCruiseIsOn) then
        if gCache.verticalState or gCache.waterState then
        autoNavigationEngineTags = autoNavigationEngineTags .. ' , ' .. verticalStrafeEngineTags
        else
        autoNavigationEngineTags = autoNavigationEngineTags
        NAV:setEngineForceCommand(verticalStrafeEngineTags, vec3(), dontKeepCollinearity, '', '', '', tolerancePercentToSkipOtherPriorities)
        end
        autoNavigationAcceleration = autoNavigationAcceleration + NAV.axisCommandManager:composeAxisAccelerationFromTargetSpeed(axisCommandId.vertical)
        
    else
        local acceleration = NAV.axisCommandManager:composeAxisAccelerationFromThrottle(verticalStrafeEngineTags,axisCommandId.vertical)
        if not gCache.verticalState and not gCache.waterState then
        acceleration = vec3()
        end
        NAV:setEngineForceCommand(verticalStrafeEngineTags, acceleration, keepCollinearity, 'airfoil', 'ground', '', tolerancePercentToSkipOtherPriorities)
        if (autoPilot.enabled and gCache.inAtmo) or (gCache.altitudeHold) or (gCache.orbitalHold and gCache.inAtmo) then
            if gCache.apMode == 'Landing' then
            NAV:setEngineForceCommand(verticalAirfoilTags, constructData.worldVertical*20, keepCollinearity, 'airfoil', '', '', tolerancePercentToSkipOtherPriorities)
            elseif (constructData.altitude < gCache.holdAltitude or constructData.vertSpeed < -10) then
            NAV:setEngineForceCommand(verticalAirfoilTags, -constructData.worldVertical*20, keepCollinearity, 'airfoil', '', '', tolerancePercentToSkipOtherPriorities)
            elseif (gCache.orbitalHold and gCache.inAtmo) then
            NAV:setEngineForceCommand(verticalAirfoilTags, -constructData.worldVertical*20  , keepCollinearity, 'airfoil', '', '', tolerancePercentToSkipOtherPriorities)
            else
            NAV:setEngineForceCommand(verticalAirfoilTags, -constructData.worldVertical*5, keepCollinearity, 'airfoil', '', '', tolerancePercentToSkipOtherPriorities)
            end
        end
    end

    -- Cruise control braking
    if (NAV.axisCommandManager:getTargetSpeed(axisCommandId.longitudinal) == 0 or -- we want to stop
        --NAV.axisCommandManager:getCurrentToTargetDeltaSpeed(axisCommandId.longitudinal) < - NAV.axisCommandManager:getTargetSpeedCurrentStep(axisCommandId.longitudinal) * 0.5) -- if the longitudinal velocity would need some braking
        NAV.axisCommandManager:getTargetSpeed(axisCommandId.longitudinal) < (constructData.constructSpeed*3.6)-10)
    then
        autoNavigationUseBrake = true
    end

    -- Cruise control engine commands
    if (autoNavigationAcceleration:len() > constants.epsilon) then
        if (inputs.brake ~= 0 or autoNavigationUseBrake or math.abs(constructData.worldVelocityDirection:dot(constructData.worldForward)) < 0.95)  -- if the velocity is not properly aligned with the forward
        then
            autoNavigationEngineTags = autoNavigationEngineTags .. ', brake'
        end
        NAV.axisCommandManager:updateCommandFromActionLoop(axisCommandId.longitudinal, 0)
        NAV:setEngineForceCommand(autoNavigationEngineTags, autoNavigationAcceleration, dontKeepCollinearity, '', '', '', tolerancePercentToSkipOtherPriorities)
    end
    
    -- Rockets
    NAV:setBoosterCommand('rocket_engine')

end

--##################################################
--src\\behaviour\\ship.lua
--##################################################
function applyShipInputs()
    local gCache = globals
    local aCache = axis
    local autoPilot = AutoPilot
    if not gCache or not aCache or not constructData then return end
    -- validate params
    pitchSpeedFactor = math.max(pitchSpeedFactor, 0.01)
    yawSpeedFactor = math.max(yawSpeedFactor, 0.01)
    rollSpeedFactor = math.max(rollSpeedFactor, 0.01)
    torqueFactor = math.max(torqueFactor, 0.01)
    brakeSpeedFactor = math.max(brakeSpeedFactor, 0.01)
    brakeFlatFactor = math.max(brakeFlatFactor, 0.01)
    autoRollFactor = math.max(autoRollFactor, 0.01)
    turnAssistFactor = math.max(turnAssistFactor, 0.01)

    -- final inputs

    local finalPitchInput = inputs.pitch + aCache.pitchAxis + system.getControlDeviceForwardInput()
    local finalRollInput = inputs.roll + aCache.rollAxis + system.getControlDeviceYawInput()
    local finalYawInput = inputs.yaw + aCache.yawAxis - system.getControlDeviceLeftRightInput()
    local finalBrakeInput = inputs.brake + aCache.brakeAxis
    
    local targetAngularVelocity = getTargetAngularVelocity(finalPitchInput, finalRollInput, finalYawInput)
    
    local angularAcceleration = torqueFactor * (targetAngularVelocity - constructData.worldAngularVelocity)
    angularAcceleration = angularAcceleration - constructData.worldAirFrictionAngularAcceleration -- Try to compensate air friction
    local brakeAcceleration = -finalBrakeInput * (brakeSpeedFactor * constructData.worldVelocity + brakeFlatFactor * constructData.worldVelocityDirection)
        if not gCache.rotationDampening then
            if inputs.pitch == 0 and inputs.yaw == 0 and inputs.roll == 0 then
                angularAcceleration = vec3()
            end
        end
    if gCache.inOrbit and gCache.orbitalHold and not gCache.brakeTrigger then
        local brakeSensitivity = utils.clamp(((orbitFocus().orbitAltTarget-gCache.targetOrbitAlt)*0.0001)*4,0.01,5)
        brakeAcceleration = vec3(utils.clamp(brakeAcceleration.x,-brakeSensitivity,brakeSensitivity), utils.clamp(brakeAcceleration.y,-brakeSensitivity,brakeSensitivity), utils.clamp(brakeAcceleration.z,-brakeSensitivity,brakeSensitivity))
    end
    if autoPilot.enabled and (brakeCtrl == 12.1 or brakeCtrl == 13.1 or ((brakeCtrl == 0.1) and constructData.vertSpeed*3.6 > -100)) and constructData.constructSpeed*3.6 < constructData.burnSpeed*3.6-50 then
            local brakeSensitivity2 = 2
            brakeAcceleration = vec3(utils.clamp(brakeAcceleration.x,-brakeSensitivity2,brakeSensitivity2), utils.clamp(brakeAcceleration.y,-brakeSensitivity2,brakeSensitivity2), utils.clamp(brakeAcceleration.z,-brakeSensitivity2,brakeSensitivity2))
    end
    -- FIX 2: Brake behaviour by environment.
    --
    -- ROOT CAUSE of the space station landing problem:
    --   brakeAcceleration = -finalBrakeInput * (brakeSpeedFactor * worldVelocity + ...)
    --   NAV:setEngineForceCommand('brake', brakeAcceleration) tells the DU engine to fire
    --   retro-brake elements against ANY velocity vector, even a tiny one created by the
    --   pilot firing upward-facing engines to descend in space.  This is true in BOTH
    --   manual flight AND autopilot.  The craft resists moving downward because the moment
    --   it acquires any downward velocity the retro-brakes fire to cancel it.
    --
    -- RULE:
    --   In space or on any body with no atmosphere (moons, asteroids, space stations):
    --   retro-brakes must NEVER fire unless the pilot explicitly holds the brake key.
    --   This applies equally to manual flight and autopilot.
    --   In atmosphere: braking behaviour is unchanged (air drag makes brakes safe to use).
    --
    -- HOW WE DETECT 'NO-BRAKE ENVIRONMENT':
    --   gCache.inAtmo is set true each tick when constructData.atmoDensity > 0.
    --   When atmoDensity == 0 we are either in space or on/near an airless body.
    --   In both cases retro-brakes fighting engine thrust is harmful.
    --
    -- MANUAL BRAKE EXEMPTION:
    --   inputs.manualBrake is set true by onActionStart('brake') and cleared by
    --   onActionStop('brake').  When the pilot consciously holds brake, we always
    --   honour it regardless of environment -- they want drag or emergency stop.

    -- Classify environment: true = we are in an atmosphere with air drag.
    local inAtmoEnv = gCache.inAtmo == true

    if not inAtmoEnv and not inputs.manualBrake then
        -- SPACE / NO-ATMOSPHERE: zero all retro-brake force.
        -- Applies to manual flight AND autopilot.
        -- The pilot can fire upward engines, strafe, or use any engine to manoeuvre
        -- without the retro-brake element fighting them.
        -- Deceleration in space is handled entirely by engine thrust commands.
        brakeAcceleration = vec3()
    elseif inAtmoEnv and autoPilot.landingMode == true then
        -- ATMOSPHERE + LANDING MODE:
        -- Amplify brakes x5 to kill horizontal drift on approach to a surface pad.
        -- Suppress the vertical (upward) brake component while descending so that
        -- upward-facing space engines can push the craft down without retro-brake
        -- opposition.  Horizontal retro-braking is preserved at full 5x strength.
        brakeAcceleration = brakeAcceleration * 5
        if constructData.vertSpeed < 0 then
            -- worldVertical is the gravity-up unit vector; project and subtract it
            -- from brakeAcceleration to remove the upward-opposing component.
            local wv = constructData.worldVertical
            if wv and wv:len() > 0.1 then
                local vertComponent = brakeAcceleration:dot(wv)
                if vertComponent > 0 then  -- positive = upward = opposing descent
                    brakeAcceleration = brakeAcceleration - wv * vertComponent
                end
            end
        end
    end
    -- ATMOSPHERE, NOT LANDING MODE: brakeAcceleration used as-is.
    -- The AP braking state machine (brakeCtrl codes, inputs.brake) governs this case.
    if gCache.altitudeHold then
        brakeAcceleration = -inputs.brake * constructData.worldForward * ((constructData.forwardSpeed + constructData.lateralSpeed)*3.6)
    end
    --printBrake = brakeAcceleration
    applyEngineCommands(targetAngularVelocity, angularAcceleration, brakeAcceleration)
end

--##################################################
--src\\data\\AggData.lua
--##################################################
function getAggData()
    if links.antigrav ~= nil then
        local agg = links.antigrav
        local inBubble = false
        local curAltitude = constructData.altitude
        local aggAlt = agg.getBaseAltitude()
        if curAltitude > aggAlt - 100 and curAltitude < aggAlt + 100 and agg.isActive() then
            inBubble = true
        end
        return {
            aggState = agg.isActive(),
            aggStrength = agg.getFieldStrength(),
            aggRate = agg.getCompensationRate(),
            aggPower = agg.getFieldPower(),
            aggPulsor = agg.getPulsorCount(),
            aggTarget = agg.getTargetAltitude(),
            aggAltitude = aggAlt,
            aggBubble = inBubble
        }
    else --Temporarily forcing values as im not testing with an AGG ship FIXME
        return {
            aggState = false,
            aggStrength = 0,
            aggRate = 0,
            aggPower = 5,
            aggPulsor = 5,
            aggTarget = 9001,
            aggAltitude = 9001,
            aggBubble = false
        }
    end
end

--##################################################
--src\\data\\config.lua
--##################################################
Config = (
function()
    local this = {}

    this.config = {}
    this.dynamicIndicator = '_' -- this marks a dynamic databank key
    this.defaultValues = {}
    this.dbDataKey = nil
    this.databank = nil
    this.databanks = nil

    function this:init(databanks, dbDataKey, dbActiveKey)
        this.dbDataKey = dbDataKey
        this.dbActiveKey = dbActiveKey
        this.databanks = databanks
        local selectedDbPriority = 0
        for i, databank in ipairs(databanks) do
            -- Select first by default
            if this.databank == nil then this.databank = databank end
            
            -- Overwrite selection if the db contains relevant data
            local keysOnDb = databank.getKeyList()
            if table.contains(this.dbActiveKey, keysOnDb) then
                this.databank = databank
                selectedDbPriority = 2
            elseif table.contains(this.dbDataKey, keysOnDb) and selectedDbPriority < 2 then
                this.databank = databank
                selectedDbPriority = 1
            end
        end

        this:cleanNonActives()
        this:load()
    end

    function this:selectDb(databank)
        this:prepareForMigration() -- Cache dynamics from the old config
        if this.databank ~= nil then
            this.databank.clearValue(this.dbActiveKey)
            this:save(false) -- Purge dynamic keys from the old db
        end
        this.databank = databank
        this.databank.setIntValue(this.dbActiveKey, 1)
        this:load()
        this:migrate() -- Restore dynamics to the new db
        this:save() -- Purge dynamic keys from the old db
        EventSystem:trigger('ConfigDBChanged')
    end

    function this:getValue(key, defaultValue)
        if key == nil then print('Config:getValue(nil) error') return end
        if this.config[key] ~= nil then
            return this.config[key]
        end
        if this.defaultValues[key] ~= nil then
            return this.defaultValues[key]
        end
        return defaultValue
    end

    function this:getDynamicValue(key, defaultValue)
        return this:getValue(this.dynamicIndicator .. key, defaultValue)
    end
    
    --- Sets a value in the config and optionally saves to databank
    ---@param key string
    ---@param value any
    ---@param save boolean whether to save the databank immediately
    function this:setValue(key, value, save)
        this:set(key, value, save)
    end
    
    function this:setDynamicValue(key, value, save)
        this:set(this.dynamicIndicator .. key, value, save)
    end

    function this:set(key, value, save)
        if save == nil then save = true end -- Save by default
        this.config[key] = value
        --print("2: Set Values "..key.." "..tostring(value).." "..tostring(save))
        if save then this:save() end
        EventSystem:trigger('ConfigChange')
        EventSystem:trigger('ConfigChange' .. key)
        --SoundSystem.applyConfig()
    end

    function this:save(includeDynamic)
        if this.databank == nil then return end
        if includeDynamic == nil then includeDynamic = true end

        local configToSave = {}
        for key,value in pairs(this.config) do
            local isDynamic = key:find(this.dynamicIndicator) ~= nil
            if not isDynamic or includeDynamic then
                configToSave[key] = value
            end
        end
        local serialized = serialize(configToSave)
        --print(serialized)
        this.databank.setStringValue(this.dbDataKey, serialized)
        local verify = this.databank.getStringValue(this.dbDataKey)
        if verify ~= serialized then
            debugPrint('Error saving config to databank!')
        end
        --print("3: db value "..verify)
    end

    function this:load()
        if this.databank == nil then return end
        local dbStringValue = this.databank.getStringValue(this.dbDataKey)
        if dbStringValue == '' then return end
        local dbLoad, err = load('return ' .. dbStringValue)
        if dbLoad == nil then
            print('Error loading config from databank, resetting to default!')
            print(dbStringValue)
            print(err)
            this.databank.clearValue(this.dbDataKey)
        else
            this.config = dbLoad()
            --print('Config loaded')
            --print(this.config)
        end
    end

    function this:prepareForMigration()
        local migrationArk = {}
        for key,value in pairs(this.config) do
            local isDynamic = key:find(this.dynamicIndicator) ~= nil
            if isDynamic then
                migrationArk[key] = value
            end
        end
        this.migrationArk = migrationArk
    end

    function this:migrate()
        for key,value in pairs(this.migrationArk) do
            this.config[key] = value
        end
    end

    function this:cleanNonActives()
        for i, databank in pairs(this.databanks) do
            if databank ~= this.databank then
                databank.clearValue(this.dbActiveKey)
            end
        end
    end

    -- doesn't care about other types of databanks atm
    function this:cleanDb(databank)
        local keysOnDb = databank.getKeyList()
        for i, keyOnDb in ipairs(keysOnDb) do
            if keyOnDb ~= this.dbDataKey and keyOnDb ~= this.dbActiveKey then
                databank.clearValue(keyOnDb)
            end
        end
    end

    return this
end
)()

--##################################################
--src\\data\\configDatabankMap.lua
--##################################################
-- Databank key map
-- Config.dynamicIndicator, _ atm
-- is a reserver character for dynamic values and should not be used otherwise

configDatabankMap = {
    maxSpaceSpeed = 'ms',
    maxPitch = 'mp',
    maxRoll = 'mr',
    wingStallAngle = 'ws',
    hoverHeight = 'hh',
    spaceCapableOverride = 'sc',
    shieldManage = 'sm',
    throttleBurnProtection = 'bp',
    slowFlat = 'sf',
    landingMode = 'lm',
    autoAGGAdjust = 'ag',

    soundEnabled = 'se',
    mutedSoundGroups = 'mu',

    radarBoxes = 'rb',
    radarWidget = 'rw',

    mainMenuVisible = 'mv',
    unitWidgetVisible = 'uv',
    hudScale = 'hs',
    menuKeyLegend = 'mk',
    controlsMenu = 'mc',
    menuOtherArrows = 'ma',
    arRecticles = 'ar',
    arSafeBorder = 'as',

    routeDatabankName = 'rd',
    usbDatabankName = 'ud',

    apState = 'ap',
    currentTarget = 'cd',
}

--##################################################
--src\\data\\coroutine.lua
--##################################################
Coroutine = {
    func = nil,
    coroutine = nil
}

-- Wrap a Lua function in a restartable coroutine object.
-- Used for the tank-update coroutine (updateTanksCo) which spreads
-- expensive tank queries across multiple ticks to avoid frame spikes.
function Coroutine:new(func)
    local o = {}
    setmetatable(o, self)
    self.__index = self
    o.func = func
    return o
end

-- Resume the wrapped coroutine if it is alive; restart it if it has finished.
function Coroutine:resume()
    local status = 'dead'
    if self.coroutine ~= nil then status = coroutine.status(self.coroutine) end
    if status == 'suspended' then
        coroutine.resume(self.coroutine)
    elseif status == 'dead' then
        self.coroutine = coroutine.create(self.func)
        coroutine.resume(self.coroutine)
    end
end

--##################################################
--src\\data\\constructData.lua
--##################################################
---Snapshot all construct state into a flat table for this tick.
---Called every tick from onSystemUpdate so all autopilot code works from a
---consistent, immutable snapshot rather than calling the C++ API repeatedly.
---
---Key fields returned:
---  worldVertical      -- gravity 'up' unit vector (zero in space)
---  worldForward/Up/Right -- orientation axes in world space
---  worldVelocity      -- velocity vector m/s in world space
---  constructSpeed     -- scalar speed m/s
---  forwardSpeed       -- speed component along forward axis (positive = moving forward)
---  vertSpeed          -- speed component along gravity (negative = falling)
---  rpy                -- {pitch, roll, yaw} in degrees relative to gravity/velocity
---  altitude           -- metres above nearest body surface (from core.getAltitude)
---  atmoDensity        -- 0..1 atmospheric density (0 = space)
---  burnSpeed          -- m/s at which friction causes hull damage
---  body               -- atlas entry for the closest planet/moon
---  brakes             -- {distance, force} braking capability this tick
---  orbitalParameters  -- {apoapsis, periapsis, ...} Keplerian elements
---@param construct table  The global `construct` API object.
---@param core table       The linked CoreUnit element.
---@return table           Snapshot of all construct state for this tick.
function getConstructData(construct, core)
    local currentRollDeg = getRoll(vec3(core.getWorldVertical()), vec3(construct.getWorldForward()), vec3(construct.getWorldRight()))
    local worldVelocity = vec3(construct.getWorldVelocity())
    local worldForward = vec3(construct.getWorldForward())
    local worldUp = vec3(construct.getWorldUp())
    local worldRight = vec3(construct.getWorldRight())
    local worldVertical = vec3(core.getWorldVertical())
    local constructPosition = vec3(construct.getWorldPosition())
    local _constructData = {
        worldVertical = worldVertical, -- World Vertical, current up vector in world space while on a planet, 0 in space
        worldUp = worldUp, -- World Up
        worldForward = worldForward,
        worldRight = worldRight, -- World Right
        worldVelocity = worldVelocity, -- Velocity
        worldVelocityDirection = worldVelocity:normalize(), -- Velocity Vector against our direction
        worldAngularVelocity = vec3(construct.getWorldAngularVelocity()), -- World Angular Velocity
        worldAirFrictionAngularAcceleration = vec3(construct.getWorldAirFrictionAngularAcceleration()), -- World Angular Velocity
        constructSpeed = worldVelocity:len(), -- Speed in m/s
        currentRollDeg = currentRollDeg, -- Current Roll Deg
        currentRollDegAbs = math.abs(currentRollDeg), -- Current roll Deg Absolute
        currentRollDegSign = utils.sign(currentRollDeg), -- Current Roll Deg Sign
        forwardSpeed = worldVelocity:dot(worldForward),
        lateralSpeed = worldVelocity:dot(-worldRight),
        vertSpeed = worldVelocity:dot(-worldVertical),
        constructMass = construct.getTotalMass(),
        constructPosition = constructPosition,
        atmoDensity = unit.getAtmosphereDensity(),
        burnSpeed = construct.getFrictionBurnSpeed(),
        maxSpeed = construct.getMaxSpeed(),
        gravity = core.getGravityIntensity(),
        maxBrake = construct.getMaxBrake(),
        currentBrake = construct.getCurrentBrake(),
        curThrottle = unit.getThrottle(),
        pvpTimer = construct.getPvPTimer(),
        pvpZone = construct.isInPvPZone(),
        body = findClosestBody(constructPosition),
        altitude = getAltitude(constructPosition),
        rpy = getRPY(worldForward, worldUp, worldRight, worldVertical, worldVelocity)
    }
    _constructData.brakes = getBrakes(_constructData)
    _constructData.orbitalParameters = getOrbitalParameters(_constructData)
    _constructData.orbitFocus = getOrbitFocus(_constructData)
    return _constructData
end

-- Compute available braking deceleration (m/s²) and stopping distance (m)
-- for the current tick using construct mass, velocity, and max brake force.
-- Also accounts for gravitational assist/opposition along the velocity vector.
function getBrakes(constructData)
    local dockedMass = 0
    --for _,id in pairs(construct.getDockedConstructs()) do 
    --    dockedMass = dockedMass + construct.getDockedConstructMass(id)
    --end
    --for _,id in pairs(construct.getPlayersOnBoard()) do 
     --   dockedMass = dockedMass + construct.getBoardedPlayerMass(id)
    --end
    local gCache = globals
    local brakeforce = constructData.maxBrake;
    if(brakeforce == nil) then brakeforce = 5000000 end
    
    if gCache.inAtmo then 
    brakeforce = brakeforce / utils.clamp(constructData.constructSpeed/100, 0.1, 1)
    --brakeforce = brakeforce / constructData.atmoDensity
    end

    local c  = 50000 * 2000 / 3600
    local c2 = c * c
    local forwardV = constructData.constructSpeed
    if forwardV > 0 then
        local bt = (brakeforce*-1)/(constructData.constructMass + dockedMass)
        local distance = 0
        local time = 0
        local k1 = c * math.asin(forwardV / c)
        local k2 = c2 * math.cos(k1 / c) / bt
        local t = (c * math.asin(0 / c) - k1) / bt
        local d = k2 - c2 * math.cos((bt * t + k1) / c) / bt
        distance = distance + d
        time = time + t
    
        local su = math.floor(distance / 200000)
        local distKM = math.floor(distance) / 1000 -- distance in KM
        local distSU = math.floor(distKM) / 200  -- distance in SU
        return {distance = utils.round(distance), distKM = distKM, distSU = distSU, time = time}
    else
        return {distance = 0, distKM = 0, distSU = 0, time = 0}
    end
end

-- Compute pitch, roll, and yaw angles (degrees) from construct orientation vectors.
-- At low speed (< 20 m/s) velocity-relative yaw is not computed (degenerate).
-- Returns a table {pitch, roll, yaw} stored in constructData.rpy each tick.
function getRPY(forward, up, right, vertical, velocity)
	if velocity:len() < 20 then --TODO will adjust this to include forward speed to limit large yaw jumps when falling straight or lifting off.
        yaw = 0 else
        yaw = -math.deg(signedRotationAngle(up, velocity, forward))
    end
    return {roll = getRoll(vertical, forward, right), pitch = getPitch(vertical, forward, right), yaw = yaw,}
end 

-- Return pitch angle in degrees: positive = nose up, negative = nose down.
-- Computed from the angle between construct forward and the gravity-level plane.
function getPitch(gravityDirection, forward, right)
	local horizontalForward = gravityDirection:cross(right):normalize_inplace()
	local pitch = math.acos(utils.clamp(horizontalForward:dot(-forward), -1, 1))
	if horizontalForward:cross(-forward):dot(right) < 0 then pitch = -pitch end
	return pitch * constants.rad2deg
end

-- Return roll angle in degrees: positive = right wing down.
-- Computed from the angle between construct right-axis and the gravity-level plane.
function getRoll(gravityDirection, forward, right)
    local horizontalRight = gravityDirection:cross(forward):normalize_inplace()
    local roll = math.acos(utils.clamp(horizontalRight:dot(right), -1, 1))
    if horizontalRight:cross(right):dot(forward) < 0 then roll = -roll end
    return roll * constants.rad2deg
end

---Calculate a throttle target that eases toward a desired speed.
---@param targetSpeed number|nil @Target speed in km/h; defaults to burn speed minus a safety margin when nil.
---@param direction number|nil @Optional override for the measured speed (m/s) used when evaluating speed difference.
---@return number @Throttle percentage clamped between 0 and 100.
function getThrottle(targetSpeed, direction)
    local gCache = globals
    local speed = (constructData.constructSpeed*3.6)-20
    if targetSpeed == nil then
        targetSpeed = (constructData.burnSpeed*3.6)-100
    end
    if direction ~= nil then 
        speed = direction*3.6-20
    end
    local speedDiff = (targetSpeed - speed)
    local minmax = 200
    local targetThrottle = utils.clamp((utils.smoothstep(speedDiff, -minmax, minmax) - 0.5) * 2,0,100)

    return targetThrottle
end

---Estimate the ratio between current forward thrust output and the maximum available.
---@return number ratio Value between 0 and 1 representing current thrust usage.
function getForwardThrustRatio()
    -- local gCache = globals
    -- if not unit or not unit.getEngineThrust then return 0 end

    -- local primaryMax = gCache.maxPrimaryKP or {0, 0, 0, 0}
    -- local defaultMax = gCache.maxDefaultKP or {0, 0, 0, 0}
    -- local thrustInfo = unit.getEngineThrust('primary')
    -- if type(thrustInfo) ~= 'table' then
    --     thrustInfo = unit.getEngineThrust('thrust analog longitudinal')
    -- end
    -- if type(thrustInfo) ~= 'table' then
    --     local throttle = constructData and constructData.curThrottle or unit.getThrottle()
    --     if throttle == nil then return 0 end
    --     return utils.clamp(math.abs(throttle) / 100, 0, 1)
    -- end

    -- local atmoIndex, spaceIndex = 1, 3
    -- local isAtmo = gCache.inAtmo
    -- local current = math.abs(thrustInfo[isAtmo and atmoIndex or spaceIndex] or 0)
    -- local max = (isAtmo and primaryMax[atmoIndex] or primaryMax[spaceIndex]) or 0

    -- if max <= constants.epsilon then
    --     local fallbackMax = (isAtmo and defaultMax[atmoIndex] or defaultMax[spaceIndex]) or 0
    --     if fallbackMax <= constants.epsilon then
    --         local altIndex = isAtmo and spaceIndex or atmoIndex
    --         fallbackMax = primaryMax[altIndex] or defaultMax[altIndex] or 0
    --         current = math.abs(thrustInfo[altIndex] or current)
    --     end
    --     max = fallbackMax
    -- end

    -- if max <= constants.epsilon then
    --     local throttle = constructData and constructData.curThrottle or unit.getThrottle()
    --     if throttle == nil then return 0 end
    --     return utils.clamp(math.abs(throttle) / 100, 0, 1)
    -- end
    local current=Nav:forwardThrust() or 0
    local max=Nav:maxForceForward() or 0

    return utils.clamp(current / max, 0, 1)
end

---Maintain a rolling window of thrust ratio samples and track variance.
---@param tracker table|nil @Existing tracker state stored on globals (optional).
---@param ratio number @Current thrust ratio sample.
---@param tolerance number|nil @Optional stability tolerance override.
---@param maxSamples integer|nil @Optional sample window size (defaults to 10).
---@return table tracker @Updated tracker that contains history and stability flags.
function updateThrustRatioTracker(tracker, ratio, tolerance, maxSamples)
    tracker = tracker or {}
    tracker.maxSamples = maxSamples or tracker.maxSamples or 10
    tracker.tolerance = tolerance or tracker.tolerance or 0.01
    tracker.history = tracker.history or {}

    local history = tracker.history
    local historyCount = #history
    local oldestSample = (historyCount >= tracker.maxSamples) and history[1] or nil

    history[historyCount + 1] = ratio
    if #history > tracker.maxSamples then
        table.remove(history, 1)
    end

    tracker.latest = ratio
    tracker.hasFullWindow = historyCount >= tracker.maxSamples
    if oldestSample ~= nil then
        tracker.delta = math.abs(ratio - oldestSample)
    else
        tracker.delta = nil
    end
    tracker.isStable = tracker.delta ~= nil and tracker.delta <= tracker.tolerance or false

    return tracker
end

---Check whether the thrust ratio tracker reports a stable window.
---@param tracker table|nil @Tracker returned by updateThrustRatioTracker.
---@param tolerance number|nil @Optional override for the stability threshold.
---@return boolean @True when a full window exists and delta is below tolerance.
function thrustRatioChangeIsStable(tracker, tolerance)
    if not tracker then return false end
    local limit = tolerance or tracker.tolerance or 0.01
    if not tracker.delta then return false end
    return tracker.delta <= limit
end

--##################################################
--src\\data\\eventSystem.lua
--##################################################
EventSystem = (
function()
    local this = {}

    this.events = {}

    function this:register(eventName, func, arg)
        if this.events[eventName] == nil then this.events[eventName] = {} end
        table.insert(this.events[eventName], { func = func, arg = arg })
    end
    
    function this:trigger(eventName)
        if this.events[eventName] ~= nil then
            for i,event in ipairs(this.events[eventName]) do
                event.func(event.arg)
            end
        end
    end

    return this
end
)()

--##################################################
--src\\data\\links.lua
--##################################################
---Scan all slots linked to the control unit and populate the `links` table.
---Called once from onUnitStart before init().
---
---How it works: the DU engine exposes every linked element as a named key on the
---`unit` table.  We iterate over all keys, check whether the value looks like an
---element (has an `export` table and a `getClass` function), then route it to the
---correct `links.*` slot based on the lowercase class name.
---
---New element types should be added as additional `elseif elementClass:find(...)` 
---branches.  The telemeter is handled here after the fix for surface detection.
function scanLinks()
    --[[
        onUnitStart > scanLinks
        First call from onUnit Start
        Scans for all linked elements and stores them in the links table
    ]]

	-- links table: one entry per hardware element type linked to the control unit.
	-- Populated below by iterating over all unit slots and checking getClass().
	links = {
	    core = nil,        -- CoreUnit (required: the heart of the construct)
	    warpdrive = nil,   -- WarpDriveUnit (optional)
	    shield = nil,      -- ShieldGeneratorUnit (optional)
	    antigrav = nil,    -- AntiGravityGeneratorUnit (optional; AGG altitude is pilot-owned)
	    gyro = nil,        -- GyroUnit (optional; overrides orientation reference)
		transponder = nil,  -- TransponderUnit / CombatDefense (optional)
	    telemeter = nil,   -- TelemeterUnit (optional; used for surface detection on takeoff)
        databanks = {},    -- DatabankUnit list (config & route persistence)
	    weapons = {},      -- WeaponUnit list
		switches = {},      -- ManualSwitchUnit list (doors, forcefields, misc)
		electronics = nil,  -- Electronics helper object (populated in finaliseLinks)
		radars = {},        -- RadarUnit list
		engine = nil        -- Single engine slot (temp/testing only)
    }
	
	for slotName, slot in pairs(unit) do
		if
			type(slot) == "table"
			and type(slot.export) == "table"
			and slot.getClass
		then
			local elementClass = slot.getClass():lower()
            slot.slotName = slotName
            slot.elementClass = elementClass
			if elementClass:find("coreunit") then
				links.core = slot
			elseif elementClass:find("radar") then
				table.insert(links.radars, slot)
			elseif elementClass:find("warpdriveunit") then
				links.warpdrive = slot
			elseif elementClass:find("databankunit") then
				table.insert(links.databanks, slot)
			elseif elementClass:find("shieldgenerator") then
				links.shield = slot
			elseif elementClass:find("weapon") then
				table.insert(links.weapons, slot)
			elseif elementClass:find("gyrounit") then
				links.gyro = slot
			elseif elementClass:find("antigravitygeneratorunit") then
				links.antigrav = slot
			elseif elementClass:find("combatdefense") then
				links.transponder = slot
			elseif elementClass:find('manualswitchunit') then
				table.insert(links.switches, slot)
			-- FIX: detect TelemeterUnit so surface takeoff levelling can use it.
			-- The telemeter fires a downward raycast and returns the distance to the
			-- nearest surface.  We use this in initTurn to know when we are still on
			-- the ground and must stay level before engaging main engines.
			elseif elementClass:find('telemeterunit') then
				links.telemeter = slot
			--elseif elementClass:find("atmosphericengine") then
			--	links.engine = slot
			else
				--print(elementClass)
			end
		end
	end
end

-- Remaps have been done
function finaliseLinks()
    links.electronics = Electronics

    -- Databank names
    for i,databank in ipairs(links.databanks) do
        databank.id = databank.getLocalId()
        databank.name = links.core.getElementNameById(databank.id)
    end
    -- Databank sorting
    table.sort(links.databanks, function(a,b) return a.id < b.id end)

    -- Switch categorization
    for _,switch in ipairs(links.switches) do
        local switchName = links.core.getElementNameById(switch.getLocalId())
        if switchName:lower():find('door') then
            table.insert(links.electronics.doors, switch)
        elseif switchName:lower():find('forcefield') then
            table.insert(links.electronics.forcefields, switch)
        else
            table.insert(links.electronics.switches, switch)
        end
    end

    -- Radar typing
    for i,radar in ipairs(links.radars) do
        radar.pvp = (radar.slotName == 'slot21' or radar.slotName == 'slot14')
    end
end

--##################################################
--src\\data\\playerData.lua
--##################################################
function getPlayerData()
    return {
        playerPosition = vec3(player.getWorldPosition()),
        playerFrozen = player.isFrozen(),
        playerSeated = player.isSeated(),
        playerVelocity = vec3(player.getWorldVelocity())
    }
end

--##################################################
--src\\data\\radar.lua
--##################################################
Radar = (
function()
	local this = {}

	this.contacts = {}
	this.contactsById = {}
	this.coroutines = {}
    this.radar = nil
    this.radars = {}
    this.panelId = nil
    this.widgetId = nil
    this.dataId = nil

    function this:init(radars)
        this.radars = radars
        this:updateActiveRadar()

        Config.defaultValues[configDatabankMap.radarBoxes] = true
        Config.defaultValues[configDatabankMap.radarWidget] = radarOn

        this.contactCounts = {
            [ContactTypeENUM.abandoned] = 0,
            [ContactTypeENUM.dynamic] = 0,
            [ContactTypeENUM.static] = 0,
        }

        this.nearestContacts = {
            [ContactTypeENUM.abandoned] = {},
            [ContactTypeENUM.dynamic] = {},
            [ContactTypeENUM.static] = {},
        }

        this.radarTestList = {}
        this.radarDynamic = {}
        this.radarSpace = {}
        this.radarStatic = {}
        this.radarAbandoned = {}
        this.radarFriend = {}
        this.radarAlien = {}

        EventSystem:register('ConfigDBChanged', this.applyConfig, this)
        this:applyConfig()
    end

    function this:applyConfig()
        this:toggleBoxes(Config:getValue(configDatabankMap.radarBoxes))
        this:toggleWidget(Config:getValue(configDatabankMap.radarWidget))
    end

    function this:update()
        if this.boxesVisible then
            for i,radarCoroutine in ipairs(this.coroutines) do
                radarCoroutine:resume()
            end
        end
        this:radarConstructsTest()
        this:updateActiveRadar()
    end

    function this:updateActiveRadar()
        if this.radar ~= nil then
            if this.radar.getOperationalState() == 1 then return
            else this.radar = nil end
        end
        for i,radar in pairs(this.radars) do
            if radar.getOperationalState() == 1 and radar ~= this.radar then
                this.radar = radar
                --print('Active radar switched to ' .. radar.slotName)
                if this.widgetId ~= nil then
                    system.removeDataFromWidget(this.dataId, this.widgetId)
                    this.dataId = this.radar.getWidgetDataId()
                    system.addDataToWidget(this.dataId, this.widgetId)
                end
            end
        end
    end

    function this:toggleBoxes(state)
        if state == nil then state = not this.boxesVisible end
        this.boxesVisible = state
        Config:setValue(configDatabankMap.radarBoxes, this.boxesVisible, true)
    end

    function this:toggleWidget(state)
        if this.radar == nil then return end
        if state == nil then state = this.widgetId == nil end
        -- Destroy existing widget
        if this.widgetId ~= nil then
            system.destroyWidget(this.widgetId)
            system.destroyWidgetPanel(this.panelId)
            this.widgetId = nil
        end
        -- Create a new one
        if state then
            this.panelId = system.createWidgetPanel("RADAR")
            this.widgetId = system.createWidget(this.panelId, "radar")
            this.dataId = this.radar.getWidgetDataId()
            system.addDataToWidget(this.dataId, this.widgetId)
        end
        Config:setValue(configDatabankMap.radarWidget, state, true)
    end

    ---Refresh all radar contact lists each tick.
    ---
    ---FIX: Previously used size=0 which means 'return ALL contacts' per the API codex
    ---  (radar.getConstructs(offset, size, filter) -- size=0 = no limit).
    ---  On servers with many constructs this returned thousands of entries across 7
    ---  calls per tick, causing the Lua script CPU budget to be exceeded and the
    ---  script to shut down.  The fix caps every call at maxRadarContacts (default 100).
    ---
    ---  API signature (from codex):
    ---    getConstructs(offset, size, filter)
    ---    filter = {constructKind=int, isMatching=bool, isAbandoned=bool, coreSize=str}
    ---    constructKind: Static=4, Dynamic=5, Space=6, Alien=7
    function this:radarConstructsTest()
        if this.radar == nil then return end
        -- Cap the number of results per category.  Adjust maxRadarContacts in the
        -- export parameters if you need more contacts (at the cost of more CPU).
        local maxContacts = this.maxRadarContacts or 100
        -- Sanity check: confirm the radar can return results before querying categories
        this.radarTestList = this.radar.getConstructs(0, 1, nil)
        -- Per-category queries -- each capped at maxContacts entries
        this.radarDynamic  = this.radar.getConstructs(0, maxContacts, {['constructKind'] = 5})
        this.radarSpace    = this.radar.getConstructs(0, maxContacts, {['constructKind'] = 6})
        this.radarStatic   = this.radar.getConstructs(0, maxContacts, {['constructKind'] = 4})
        this.radarAbandoned= this.radar.getConstructs(0, maxContacts, {['isAbandoned']   = true})
        this.radarFriend   = this.radar.getConstructs(0, maxContacts, {['isMatching']    = true})
        this.radarAlien    = this.radar.getConstructs(0, maxContacts, {['constructKind'] = 7})
    end

    -- Ran as a coroutine
    function this:scanForNewContacts()
        if this.radar == nil then return end

        -- Scan for new contacts
        local contactIds = this.radar.getConstructIds()
        local newContacts = 0
        if #contactIds > 2500 then return end
        for i,contactId in ipairs(contactIds) do
            if this.contactsById[contactId] == nil then
                local contact = {}
                contact.id = contactId
                contact.name = this.radar.getConstructName(contactId)
                contact.size = this.radar.getConstructSize(contactId)
                contact.kind = this.radar.getConstructKind(contactId)
                contact.distance = this.radar.getConstructDistance(contactId)
                contact.coreSize = this.radar.getConstructCoreSize(contactId)
                contact.isAbandoned = this.radar.isConstructAbandoned(contactId) == 1
                contact.getThreatRateFrom = this.radar.getThreatRateFrom(contactId)
                this.contacts[#this.contacts+1] = contact
                this.contactsById[contact.id] = contact
                newContacts = newContacts + 1
                if newContacts % 10 == 0 then coroutine.yield() end
            end
            if i % 50 == 0 then coroutine.yield() end
        end
    end
    --[[
    function this:updateContacts()
        -- Update existing contacts
        for i,contact in ipairs(this.contacts) do
            if i % 25 == 0 then coroutine.yield() end
            local distanceToContact = this.radar.getConstructDistance(contact.id)
            if distanceToContact > 0 then
                contact.distance = distanceToContact
                contact.getThreatRateFrom = this.radar.getThreatRateFrom(contact.id)
            else
                this.contactsById[contact.id] = nil
                table.remove(this.contacts, i)
            end
        end
        coroutine.yield()
        table.sort(this.contacts, function(a,b) return a.distance < b.distance end)
    end
    ]]
--[[
    function this:updateNearestContacts(contactType, limit)
        if contactType == nil then return 'No contact type supplied' end
        if limit == nil then limit = 10 end
        local selectedContacts = {}
        for i,contact in ipairs(this.contacts) do
            if i % 25 == 0 then coroutine.yield() end
            local filterPassed = false
            if contactType == ContactTypeENUM.abandoned and contact.isAbandoned then filterPassed = true
            elseif contactType == ContactTypeENUM.dynamic and (contact.kind == 5) then filterPassed = true
            elseif contactType == ContactTypeENUM.static and (contact.kind == 4 or contact.kind == 6 or contact.kind == 7) then filterPassed = true
            end

            if filterPassed then
                table.insert(selectedContacts, contact)
                if #selectedContacts >= limit then break end
            end
        end
        
        
        this.nearestContacts[contactType] = selectedContacts
    end
    ]]
--[[
    function this:updateContactCounts()
        local contactCounts = {
            [ContactTypeENUM.abandoned] = 0,
            [ContactTypeENUM.dynamic] = 0,
            [ContactTypeENUM.static] = 0,
        }
        for i,contact in ipairs(this.contacts) do
            if i % 50 == 0 then coroutine.yield() end

            local contactType = nil
            if contact.isAbandoned then contactType = ContactTypeENUM.abandoned
            elseif contact.kind == 5 then contactType = ContactTypeENUM.dynamic
            elseif contact.kind == 4 or contact.kind == 6 or contact.kind == 7 then contactType = ContactTypeENUM.static
            end

            if contactType ~= nil then
                contactCounts[contactType] = contactCounts[contactType] + 1
            end
        end
        this.contactCounts = contactCounts
    end
    ]]

	return this
end
)()

-- Ended up being kind of unnecessary, only used for getContactsOfType
ContactTypeENUM = {
    static = 'static',
    dynamic = 'dynamic',
    abandoned = 'abandoned'
}

--##################################################
--src\\data\\soundSystem.lua
--##################################################
SoundSystem = (
function()
    local this = {}

    this.enabled = false
    this.lastSound = nil
    this.disabledGroups = {}

    function this:init()
        Config.defaultValues[configDatabankMap.soundEnabled] = this.enabled
        Config.defaultValues[configDatabankMap.mutedSoundGroups] = {}
        EventSystem:register('ConfigChange' .. configDatabankMap.soundEnabled, this.applyConfig, this)
        --EventSystem:register('ConfigDBChanged', this.applyConfig, this)
        this:applyConfig()
    end

    function this:applyConfig()
        this.enabled = Config:getValue(configDatabankMap.soundEnabled)
        --print("Debug: Applying SoundSystem Config "..tostring(this.enabled))
        -- Load muted from db
        this.disabledGroups = {}
        local muted = Config:getValue(configDatabankMap.mutedSoundGroups)
        for i,mutedGroup in pairs(muted) do
            this.disabledGroups[mutedGroup] = true
        end
    end

    function this:playSound(soundFile, override)
        if not this.enabled then return end
        if soundFile.group ~= nil and this.disabledGroups[soundFile.group] then return end
        if soundFile.file == nil then print('Invalid sound file') return end
        --print("has file: "..soundFile.file.." system isPlayingSound: "..tostring(system.isPlayingSound()).." override: "..tostring(override))
        if system.isPlayingSound() == false then
            system.playSound(soundFile.file)
            this.lastSound = soundFile
        elseif override or (this.lastSound ~= nil and this.lastSound.priority <= soundFile.priority) then
            system.playSound(soundFile.file)
            this.lastSound = soundFile
        end
    end

    function this:toggleGroup(group, state)
        if state == nil then state = this.disabledGroups[group] == true end
        this.disabledGroups[group] = ternary(state, nil, true)
        Config:setValue(configDatabankMap.mutedSoundGroups, table.keys(this.disabledGroups), true)
    end

    return this
end
)()

SoundGroup = {
    menuSelect = 'ms',
    menuBack = 'mb',
    menuUpdown = 'ud',
    autopilotEnabled = 'ae',
    autopilotDisabled = 'ad',
    startup = 'st',
    destinationReached = 'dr',
    waypointReached = 'wr',
}

SoundFiles = {
    menuSelect = { file = 'SagaHUD/UI_Select.mp3', priority = 0, group = SoundGroup.menuSelect },
    menuBack = { file = 'SagaHUD/UI_Back.mp3', priority = 0, group = SoundGroup.menuBack },
    menuUpdown = { file = 'SagaHUD/UI_Switch.mp3', priority = 0, group = SoundGroup.menuUpdown },
    autopilotEnabled = { file = 'SagaHUD/AutopilotEnabled.mp3', priority = 1 },
    autopilotDisabled = { file = 'SagaHUD/AutopilotDisabled.mp3', priority = 1 },
    startup = { file = 'SagaHUD/Startup.mp3', priority = 1 },
    destinationReached = { file = 'SagaHUD/DestinationReached.mp3', priority = 2 },
    waypointReached = { file = 'SagaHUD/WaypointReached.mp3', priority = 1 },
    brakeLanding = { file = 'SagaHUD/BrakeLanding.mp3', priority = 1 },
}

--##################################################
--src\\data\\tankData.lua
--##################################################
tankData = {
    fuelStr = 'Loading',
	sizes = {
		['atmo'] = {
			['xs'] = {35.03,100},
			['s'] = {182.67,400},
			['m'] = {988.67,1600},
			['l'] = {5480,12800}
		},
		['space'] = {
			['xs'] = {35.03,100},
			['s'] = {182.67,400},
			['m'] = {988.67,1600},
			['l'] = {5480,12800}
		},
		['rocket'] = {
			['xs'] = {173.42,400},
			['s'] = {886.72,800},
			['m'] = {4720,6400},
			['l'] = {25740,50000}
		}
	},

	maxHps = {
		['atmo'] = {
			['xs'] = 50,
			['s'] = 163,
			['m'] = 1315,
			['l'] = 10461,
		},
		['space'] = {
			['xs'] = 50, -- must check this
			['s'] = 187,
			['m'] = 1496,
			['l'] = 15933,
		},
		['rocket'] = {
			['xs'] = 366,
			['s'] = 736,
			['m'] = 6231,
			['l'] = 68824,
		},
	},

	types = { -- Helps map the element class to the correct tank data above
		['atmospheric fuel tank'] = 'atmo',
		['space fuel tank'] = 'space',
		['rocket fuel tank'] = 'rocket',
	}
}

-- Discover all linked fuel tanks by iterating unit slots and checking getClass.
-- Populates the tankData table with {element, fuelType, capacity} entries.
-- Called once at startup; tank list is assumed static for the session.
function initializeTanks()
	local tankData = tankData
	local atmoTankHandling = 0 --export: (Atmospheric Fuel Tank Handling) 0-5-- Skill level of person who deployed tanks, or highest talents applied to construct with reapply Talents.
	local spaceTankHandling = 0 --export: (Space Fuel Tank Handling) 0-5-- Skill level of person who deployed tanks, or highest talents applied to construct with reapply Talents.
	local rocketTankHandling = 0 --export: (Rocket Fuel Tank Handling) 0-5-- Skill level of person who deployed tanks, or highest talents applied to construct with reapply Talents.
	local fuelTankOptimization = 0 --export: Mining and Inventory > Stock Control >(Fuel Tank Optimization) 0-5-- Skill level of person who deployed tanks, or highest talents applied to construct with reapply Talents.
	local containerOptimization = 0 --export: Mining and Inventory > Stock Control >(Container Optimization) 0-5-- Skill level of person who deployed tanks, or highest talents applied to construct with reapply Talents.
	local fuelWeightMod = (((100-(5*fuelTankOptimization))/100))-1
	local contWeightMod = (((100-(5*containerOptimization))/100))-1
	fuelWeights = {
		['atmo'] = (4 - (4 * (math.abs(fuelWeightMod) + math.abs(contWeightMod)))),
		['space'] = (6 - (6 * (math.abs(fuelWeightMod) + math.abs(contWeightMod)))),
		['rocket'] = (0.8 - (0.8 * (math.abs(fuelWeightMod) + math.abs(contWeightMod))))
	}
	
	local curTime = system.getArkTime()
	
	fuels = {
		['atmo'] = {},
		['space'] = {},
		['rocket'] = {}
	}

	elemIDs = links.core.getElementIdList()
	--yieldCoroutine('lmt', 25, 'itz')
	for i=1,#elemIDs,1 do
		--yieldCoroutine('lmt', 50, 'itz')
		elem = {
			uid = elemIDs[i],
			name = links.core.getElementNameById(elemIDs[i]),
			kind = links.core.getElementDisplayNameById(elemIDs[i]),
			mass = links.core.getElementMassById(elemIDs[i]),
			maxHp = links.core.getElementMaxHitPointsById(elemIDs[i]),
		}
		--system.print(tostring(elem.kind))
		
		elem.tankType = tankData.types[elem.kind:lower()]
		if elem.tankType ~= nil then
		
			if elem.maxHp >= tankData.maxHps[elem.tankType]['l'] then elem.size = 'l'
			elseif elem.maxHp >= tankData.maxHps[elem.tankType]['m'] then elem.size = 'm'
			elseif elem.maxHp >= tankData.maxHps[elem.tankType]['s'] then elem.size = 's'
			elseif elem.maxHp >= tankData.maxHps[elem.tankType]['xs'] then elem.size = 'xs'
			end
			
			if elem.size then
				if elem.tankType == 'atmo' then
					elem.lastTime = curTime;
					elem.percent = 0
					elem.lastMass = 1
					elem.timeLeft = 0
					elem.lastTimeLeft = 0
					elem.maxMass = tankData.sizes['atmo'][elem.size][2] * (1 + (0.2 * atmoTankHandling)) * fuelWeights['atmo']
					table.insert(fuels['atmo'], elem)
				elseif(elem.tankType == 'space') then
					elem.lastTime = curTime
					elem.percent = 0
					elem.lastMass = 1
					elem.timeLeft = 0
					elem.lastTimeLeft = 0
					elem.maxMass = tankData.sizes['space'][elem.size][2] * (1 + (0.2 * spaceTankHandling)) * fuelWeights['space']
					table.insert(fuels['space'], elem)
					--system.print( elem.size:upper()..": max mass: "..elem.maxMass ) 
				elseif(elem.tankType == 'rocket') then
					elem.lastTime = curTime;
					elem.percent = 0
					elem.lastMass = 1
					elem.timeLeft = 0
					elem.lastTimeLeft = 0
					elem.maxMass = tankData.sizes['rocket'][elem.size][2] * (1 + (0.2 * rocketTankHandling)) * fuelWeights['rocket']
					table.insert(fuels['rocket'], elem)
				end
			else
				print("Could not determine tank size for ["..(elem.kind).."] ["..(elem.maxHp).."]")
			end
		end
	end
	--system.print(tostring(elem.kind))
end

function updateTanks()
	local tankData = tankData
	local curTime = system.getArkTime()
	local ii = 0
    for key, list in pairs(fuels) do
        for i, tank in ipairs(list) do
			tank.name = tank.name
           	tank.lastMass = tank.mass
           	tank.mass = links.core.getElementMassById(tank.uid) - tankData.sizes[key][tank.size][1]
           	if(tank.mass ~= tank.lastMass) then
              	tank.percent = utils.round((tank.mass / tank.maxMass)*100,0.1)
               	tank.lastTimeLeft = tank.timeLeft
             	tank.timeLeft = math.floor(tank.mass / ((tank.lastMass - tank.mass) / (curTime - tank.lastTime)))
               	tank.lastTime = curTime
           	end
			ii = ii + 1
			if ii > 5 then
			    coroutine.yield()
			end
        end
    end
end

-- Coroutine body: query each tank's current fuel level and time-remaining
-- estimate.  Yields after each tank so the work is spread across ticks
-- (avoids a single-frame spike when many tanks are linked).
function updateTanksCo()
    local cont = coroutine.status(updTankCo)
    if cont ~= "dead" then 
        local value, done = coroutine.resume(updTankCo)
    elseif cont == "dead" then
        updTankCo = coroutine.create(updateTanks)
        local value, done = coroutine.resume(updTankCo)
    end
end
updTankCo = coroutine.create(updateTanks)

--##################################################
--src\\data\\WarpData.lua
--##################################################
function getWarpData()
    if links.warpdrive ~= nil then
        local warpStatus = links.warpdrive.getStatus()
        if warpStatus == 1 then
            warpStatus = 'No Warpdrive'
        elseif warpStatus == 2 then
            warpStatus = 'Broken'
        elseif warpStatus == 3 then
            warpStatus = 'Warping'
        elseif warpStatus == 4 then
            warpStatus = 'Parent Warping'
        elseif warpStatus == 5 then
            warpStatus = 'Not Seated'
        elseif warpStatus == 6 then
            warpStatus = 'Warp Cooldown'
        elseif warpStatus == 7 then
            warpStatus = 'PvP Cooldown'
        elseif warpStatus == 8 then
            warpStatus = 'Moving Docked Ship'
        elseif warpStatus == 9 then
            warpStatus = 'No Container Linked'
        elseif warpStatus == 10 then
            warpStatus = 'Planet Too Close'
        elseif warpStatus == 11 then
            warpStatus = 'Destination Not Set'
        elseif warpStatus == 12 then
            warpStatus = 'Destination Too Close'
        elseif warpStatus == 13 then
            warpStatus = 'Destination Too Far'
        elseif warpStatus == 14 then
            warpStatus = 'Not Enough Cells'
        elseif warpStatus == 15 then
            warpStatus = 'Ready'
        end
        local warpDistance = links.warpdrive.getDistance()
        local warpDestination = links.warpdrive.getDestinationName()
        if warpStatus == 'Destination Not Set' then
            warpDestination = 'No Destination'
        end
        local warpCells = links.warpdrive.getAvailableWarpCells()
        local warpCellsNeeded = links.warpdrive.getRequiredWarpCells()
        return {
            warpStatus = warpStatus,
            warpDistance = warpDistance,
            warpDestination = warpDestination,
            warpCells = warpCells,
            warpCellsNeeded = warpCellsNeeded
        }
    else
        return {
            warpStatus = 'Ready',
            warpDistance = 42000,
            warpDestination = 'No Destination',
            warpCells = 42,
            warpCellsNeeded = 42
        }
    end
end

--##################################################
--src\\helpers\\common.lua
--##################################################
function ternary(cond, T, F)
	if cond then return T else return F end
end

function debugPrint(msg)
    if globals.debug then
        system.print('[DEBUG] '..tostring(msg))
    end
end

-- Recursive pretty-printer for Lua values (tables, numbers, strings).
-- Overrides the global print to add depth-limited table expansion.
-- depth=nil means unlimited; l is the current recursion level (internal).
function print(a, depth, k, l)
	if depth ~= nil and l ~= nil and l > depth then return end
	if k == 'unit' or k == 'export' or k == '__index' then return end
	if l == nil then l = 0 end
	ls = string.rep(' - ', l)
	l = l + 1
	if type(a) == "table" then
		if k == nil then
			system.print(ls..'[table]')
		else
			system.print(ls..'['..k..'] [table]')
		end
		for key,val in pairs(a) do
			print(val, depth, key, l)
		end
	else
		local v = ''
		--print(type(a))
		if type(a) == "function" then
			v = "[function]"
		elseif type(a) == "thread" then
			v = "[thread]"
		elseif type(a) == "boolean" then
			v = ternary(a, "TRUE", "FALSE")
		elseif type(a) == "nil" then
			v = "[nil]"
		else
			v = a
		end
		if k == nil then
			--system.print(ls..'['..type(v)..'] '..v)
			system.print(ls..v)
		else
			system.print(ls..'['..k..'] '..tostring(v))
		end
	end
end
			
-- Format a metre value as a human-readable distance string.
-- larger=true switches to SU at > 10 km; default switches at > 1 km.
function printDistance(meters, larger)
	if meters == nil then return 'NaN' end
	if larger == nil then larger = false end
	local absMeters = math.abs(meters)
	if absMeters < ternary(larger, 1000, 10000) then
		return utils.round(meters)..' m'
	elseif absMeters < 200000 then
		local km = meters / 1000
		if km > 10 then
			return utils.round(km, 1)..' km'
		else
			return utils.round(km, 0.1)..' km'
		end
	else
		local su = meters / 200000
		if su > 10 then
			return utils.round(su, 1)..' su'
		else
			return utils.round(su, 0.1)..' su'
		end
	end
end

-- Add thousand separators
function thousands(a)
	local formatted = tostring(a)
	if a == nil then return a end
	while true do  
		formatted, k = string.gsub(formatted, "^(-?%d+)(%d%d%d)", '%1 %2')
		if (k==0) then
			break
		end
	end
	return formatted
end

-- Split string 'str' on delimiter pattern 'pat'; return array of parts.
function split(str, pat)
	if str == nil then return str end
	local t = {}  -- NOTE: use {n = 0} in Lua-5.0
	local fpat = "(.-)" .. pat
	local last_end = 1
	local s, e, cap = str:find(fpat, 1)
	while s do
		if s ~= 1 or cap ~= "" then
			table.insert(t, cap)
		end
		last_end = e+1
		s, e, cap = str:find(fpat, last_end)
	end
	if last_end <= #str then
		cap = str:sub(last_end)
		table.insert(t, cap)
	end
	return t
end

-- Return str with its first character uppercased.
function capitalise(str)
	return (str:gsub("^%l", string.upper))
end

-- Format a seconds value as 'Xd Xh Xm Xs' for ETA/fuel displays.
function formatTimeString(seconds)
	if type(seconds) ~= 'number' then return seconds end
	local days = math.floor(seconds / 86400)
	local hours = math.floor(seconds / 60 / 60 % 24)
	local minutes = math.floor(seconds / 60 % 60)
	local seconds = math.floor(seconds % 60)
	if seconds < 0 or hours < 0 or minutes < 0 then
		return "0s"
	end
	if days > 0 then 
		return days .. "d " .. hours .."h"
	elseif hours > 0 then
		return hours .. "h " .. minutes .. "m"
	elseif minutes > 0 then
		return minutes .. "m " .. seconds .. "s"
	else
		return seconds .. "s"
	end
end

--##################################################
--src\\helpers\\solar_system.lua
--##################################################
function findClosestBodyId(coordinates)
	local closestBody = findClosestBody(coordinates)
	return closestBody.bodyId
end

-- Return the atlas body entry (from the Helios table) closest to the given
-- world-space coordinates.  Used throughout to determine which planet/moon
-- the construct is near and to read its radius, atmo thickness, GM, etc.
function findClosestBody(coordinates)
	local minDistance = math.huge
	local closestBody = nil
	for _,Planet in pairs(cAtlas[systemId]) do
		local distance = vector.dist(coordinates, Planet.center)
		if distance < minDistance then
			minDistance = distance
			closestBody = Planet
		end
	end
	return closestBody, minDistance
end

-- Parse a DU ::pos{systemId,bodyId,lat,lon,alt} string into a structured table.
-- Returns {systemId, bodyId, latitude, longitude, altitude} or nil on failure.
function parsePosString(posString)
	local num = ' *([+-]?%d+%.?%d*e?[+-]?%d*)'
	local systemId, bodyId, latitude, longitude, altitude = string.match(posString, '::pos{' .. num .. ',' .. num .. ',' ..  num .. ',' .. num ..  ',' .. num .. '}')
	
	systemId  = tonumber(systemId)
	bodyId    = tonumber(bodyId)
	latitude  = tonumber(latitude)
	longitude = tonumber(longitude)
	altitude  = tonumber(altitude)

    return {
		latitude  = latitude,
		longitude = longitude,
		altitude  = altitude,
		bodyId    = bodyId,
		systemId  = systemId
	}
end

-- Convert a ::pos string to world coordinates
function convertToWorldCoordinates2(posString)
	local mapPosition = parsePosString(posString)
	return mapPosToWorldPos(mapPosition)
end

-- Convert a parsed position table (from parsePosString) to world-space {x,y,z}.
-- bodyId=0 means coords are already world-space; otherwise projects from
-- lat/lon/alt using the body's radius and center from the atlas.
function mapPosToWorldPos(mapPosition)
	if mapPosition.altitude == nil then 
		return nil 
	end
	if mapPosition.bodyId == nil or mapPosition.bodyId == 0 then -- support deep space map position
		return vec3(mapPosition.latitude,
					mapPosition.longitude,
					mapPosition.altitude)
	end
	local lat = constants.deg2rad*utils.clamp(mapPosition.latitude, -90, 90)
	local lon = constants.deg2rad*(mapPosition.longitude % 360)
	local xproj = math.cos(lat)
	local Planet = cAtlas[mapPosition.systemId][mapPosition.bodyId]
	return vec3(Planet.center) + (Planet.radius + mapPosition.altitude) *
		   vec3(xproj*math.cos(lon),
				xproj*math.sin(lon),
				math.sin(lat))
end

-- Post-process the raw atlas table loaded from the Helios data:
-- compute atmoRadius, atmoAltitude, center as vec3, and add convenience
-- fields like body.name (first language string) and body.atmoAltitude.
-- Called once in init() before any route planning.
function initialiseAtlas()
	for system,systemData in pairs(cAtlas) do
		for bodyId,Planet in pairs(systemData) do
			Planet.bodyId = bodyId
			Planet.center = vec3(Planet['center'])
			Planet.gravity = Planet['gravity']
			Planet.GM = Planet['GM']
			Planet.name = Planet['name'][1]
			Planet.type = Planet['type'][1]
			Planet.radius = Planet['radius']
			Planet.atmoRadius = Planet['atmosphereRadius']
			Planet.satellites = Planet['satellites']
			Planet.hasAtmosphere = Planet['hasAtmosphere']
			Planet.surfaceMaxAltitude = Planet["surfaceMaxAltitude"]
			Planet.surfaceMinAltitude = Planet["surfaceMinAltitude"]
			Planet.maxStaticAltitude = Planet["maxStaticAltitude"]
			local planetOreList = {}
			for i,ore in ipairs(Planet['ores']) do
				table.insert(planetOreList, ore)
			end
			Planet.ore = planetOreList
			
			if Planet['hasAtmosphere'] then Planet.atmoAltitude = Planet['atmosphereRadius'] - Planet.radius end
			
		end
	end
	for system,systemData in pairs(cAtlas) do
		for bodyId,Planet in pairs(systemData) do
			if Planet.satellites ~= nil then
				for i,satelliteId in pairs(Planet.satellites) do
					cAtlas[system][satelliteId].parentBodyId = bodyId
				end
			end
		end
	end
end

---Cast a ray from the construct and report intersections with planetary bodies.
---@param originPos vec3|table|nil Starting point of the ray. Defaults to `constructData.constructPosition`.
---@param vector vec3|table|nil Direction to trace; normalized internally. Defaults to `constructData.worldVelocityDirection`.
---@param mult number|nil Optional multiplier applied to the body's atmo/surface radius when testing intersections.
---@return table|nil body Planet or moon entry from `cAtlas` that the ray intersects first.
---@return number|nil farSide Distance (meters) along the ray to the exit point (second root). Always >= nearSide when both exist.
---@return number|nil nearSide Distance (meters) along the ray to the entry point (first root); nil when the ray starts inside the body.
---@return number|nil centerDistance Signed distance (meters) from origin to the body's center projected onto the ray direction.
function castIntersections(originPos, vector, mult,debug)
    local dp = function (s) if debug then p(s) end end
    originPos = originPos or constructData.constructPosition
	vector = vector and vector:normalize() or constructData.worldVelocityDirection
    mult = mult or 1

    local closestBody = nil
    local minNearSide = math.huge
    local bestFarSide = nil
    local bestCenterDist = nil

	for _,body in pairs(cAtlas[systemId]) do
        if type(body)=="table" and body.center then
            local r = body.radius
            local hasA = body.hasAtmosphere
            local surfMax = body.surfaceMaxAltitude or 100000
            local buildMax = body.maxStaticAltitude or 100000
            buildMax = math.min(surfMax+1300, buildMax+300)
            local safeRad=r and r+buildMax or nil
            local size=(hasA and body.atmosphereRadius or safeRad or 1)*mult
            local c_oV3 = body.center - originPos
            local dot = c_oV3:dot(vector)
            local desc = dot ^ 2 - (c_oV3:len2() - size ^ 2)
            -- if debug and body.id and body.id == 2 then
            --     p("atmoRad:"..tostring(body.atmosphereRadius).." size:"..tostring(size).." dot:"..tostring(dot).." desc:"..tostring(desc))
            --     local point = pointAtHorizon(body, size-body.radius, originPos, AutoPilot.target)

            --     local hx, hy, hz = point:unpack()
            --     system.setWaypoint(string.format('::pos{0,0,%.2f,%.2f,%.2f}', hx, hy, hz))

            -- end
            if desc >= 0 then
                local root = math.sqrt(desc)
                local farSide = dot + root
                local nearSide = dot - root
                
                if farSide > 0 and nearSide < minNearSide then
                    minNearSide = nearSide
                    closestBody = body
                    bestFarSide = farSide
                    bestCenterDist = distanceAlongVelocityToPoint(originPos, vector, body.center)
                end
            end
        end
	end

    if closestBody then
        local retNear = minNearSide
        if retNear <= 0 then retNear = nil end
        return closestBody, bestFarSide, retNear, bestCenterDist
    end
	return nil, nil, nil, nil
end

-- Check line-of-sight: return true if the ray from construct position in
-- direction 'vector' is unobstructed by the nearest planet.
-- Used by onTimerAPU to detect terrain ahead and flag gCache.collision.
function checkLOS(vector)
	local worldPos = constructData.constructPosition
	local body = findClosestBody(worldPos)
	-- local size = 200000
	-- if body.hasAtmosphere == 1 then
	-- 	size = body.atmoRadius*1.05
	-- else
	-- 	size = body.radius*1.2
	-- end
    local mult = 1.1
	local intersectBody, farSide, nearSide = castIntersections(worldPos, vector, mult) --worldPos, vector, size
	local atmoDistance = farSide
	if nearSide ~= nil and farSide ~= nil then
		atmoDistance = math.min(nearSide,farSide)
	end
	if atmoDistance ~= nil then return intersectBody, atmoDistance else 
		return nil, nil 
	end
end

-- Return altitude in metres above the nearest body surface.
-- coordinates=nil uses the construct's current position (from core.getAltitude).
-- coordinates={x,y,z} computes altitude for any arbitrary world-space point.
function getAltitude(coordinates)
    local dist = 0
	if coordinates == nil then
		if links.core.getAltitude() == 0 then
			coordinates = constructData.constructPosition
			local body = findClosestBody(coordinates)
			dist = vector.dist(vec3(body.center), coordinates) - body.radius
		else
			dist = links.core.getAltitude()
		end
	else
		coordinates = vec3(coordinates)
		local body = findClosestBody(coordinates)
		dist = vector.dist(vec3(body.center), coordinates) - body.radius
	end
	return utils.round(dist)
end


-- Compute Keplerian orbital elements for the current position and velocity.
-- Returns {apoapsis, periapsis, eccentricity, semiMajorAxis, period, inclination}.
-- Used by the HUD to display orbit info and by orbitHold() to assess stability.
function getOrbitalParameters(constructData)
    local body = findClosestBody(constructData.constructPosition)
    local pos = constructData.constructPosition
    local v = constructData.worldVelocity
    local r = pos - body.center
    local v2 = v:len2()
    local d = r:len()
    local mu = body.GM
    local e = ((v2 - mu / d) * r - r:dot(v) * v) / mu
    local a = mu / (2 * mu / d - v2)
    local ecc = e:len()
    local dir = e:normalize()
    local pd = a * (1 - ecc)
    local ad = a * (1 + ecc)
    local per = pd * dir + body.center
    local apo = ecc <= 1 and -ad * dir + body.center or nil
    local trm = math.sqrt(a * mu * (1 - ecc * ecc))
    local Period = apo and 2 * math.pi * math.sqrt(a ^ 3 / mu)
    -- These are great and all, but, I need more.
    local trueAnomaly = math.acos((e:dot(r)) / (ecc * d))
    if r:dot(v) < 0 then
        trueAnomaly = -(trueAnomaly - 2 * math.pi)
    end
    -- Apparently... cos(EccentricAnomaly) = (cos(trueAnomaly) + eccentricity)/(1 + eccentricity * cos(trueAnomaly))
    local EccentricAnomaly = math.acos((math.cos(trueAnomaly) + ecc) / (1 + ecc * math.cos(trueAnomaly)))
    -- Then.... apparently if this is below 0, we should add 2pi to it
    -- I think also if it's below 0, we're past the apoapsis?
    local timeTau = EccentricAnomaly
    if timeTau < 0 then
        timeTau = timeTau + 2 * math.pi
    end
    -- So... time since periapsis...
    -- Is apparently easy if you get mean anomly.  t = M/n where n is mean motion, = 2*pi/Period
    local MeanAnomaly = timeTau - ecc * math.sin(timeTau)
    local TimeSincePeriapsis = 0
    local TimeToPeriapsis = 0
    local TimeToApoapsis = 0
    if Period ~= nil then
        TimeSincePeriapsis = MeanAnomaly / (2 * math.pi / Period)
        -- Mean anom is 0 at periapsis, positive before it... and positive after it.
        -- I guess this is why I needed to use timeTau and not EccentricAnomaly here

        TimeToPeriapsis = Period - TimeSincePeriapsis
        TimeToApoapsis = TimeToPeriapsis + Period / 2
        if trueAnomaly - math.pi > 0 then -- TBH I think something's wrong in my formulas because I needed this.
            TimeToPeriapsis = TimeSincePeriapsis
            TimeToApoapsis = TimeToPeriapsis + Period / 2
        end
        if TimeToApoapsis > Period then
            TimeToApoapsis = TimeToApoapsis - Period
        end
    end
    return {
        periapsis = {
            position = per,
            speed = trm / pd,
            circularOrbitSpeed = utils.round(math.sqrt(mu / pd)),
            altitude = utils.round(pd - body.radius)
        },
        apoapsis = {
            position = apo,
            speed = trm / ad,
            circularOrbitSpeed = utils.round(math.sqrt(mu / ad)),
            altitude = utils.round(ad - body.radius)
        },
        currentVelocity = v,
        currentPosition = pos,
        eccentricity = ecc,
        period = Period,
        eccentricAnomaly = EccentricAnomaly,
        meanAnomaly = MeanAnomaly,
        timeToPeriapsis = utils.round(TimeToPeriapsis),
        timeToApoapsis = utils.round(TimeToApoapsis),
        trueAnomaly = trueAnomaly
    }
end

---Calculate the circular orbital speed for a body at the specified altitude.
---@param altitude number Altitude above the body's reference radius in meters.
---@param Planet table Planet data providing `GM` (gravitational parameter) and `radius`.
---@return number|nil orbitalSpeed Speed in m/s, or nil when the radius is non-positive.
function getOrbitalSpeed(altitude, Planet)
    -- P = -GMm/r and KE = mv^2/2 (no lorentz factor used)
    -- mv^2/2 = GMm/r
    -- v^2 = 2GM/r
    -- v = sqrt(2GM/r1)
    local radius = altitude + Planet.radius
    return radius > 0 and math.sqrt(Planet.GM/radius) or nil
end

function getOrbitFocus(constructData)
    local apo = constructData.orbitalParameters.apoapsis.altitude
    local peri = constructData.orbitalParameters.periapsis.altitude
    local timeApo = constructData.orbitalParameters.timeToApoapsis
    local timePer = constructData.orbitalParameters.timeToPeriapsis
    local orbitSpeed = 0
    local orbitAltTarget
    if timeApo <= timePer then
        orbitAltTarget = apo
        orbitSpeed = constructData.orbitalParameters.apoapsis.circularOrbitSpeed
    else
        orbitAltTarget = peri
        orbitSpeed = constructData.orbitalParameters.periapsis.circularOrbitSpeed
    end
 
    return {orbitAltTarget = orbitAltTarget, orbitSpeed = orbitSpeed}
end

---Calculate the speed (and supporting data) required to remain on an elliptical orbit around the nearest body.
---@param constructData table -- output of getConstructData
---@param velocityDirection vec3|table|nil -- desired heading; defaults to current world velocity
---@param orbitalParams table|nil -- optional cached orbital parameters
---@param targetBody table|nil -- optional body table to override findClosestBody
---@param overrideAlt table|nil -- optional altitudes {periapsis=number, apoapsis=number}
---@return number|nil targetSpeed -- magnitude in m/s, nil if an ellipse cannot be formed
---@return table|nil details -- diagnostic info (components, vectors, alignmentError)
function getEllipticalOrbitTargetSpeed(constructData, velocityDirection, orbitalParams, targetBody, overrideAlt)
    if constructData == nil or constructData.constructPosition == nil then
        return nil
    end

    local body = targetBody or findClosestBody(constructData.constructPosition)
    if body == nil or body.GM == nil then
        return nil
    end

    orbitalParams = orbitalParams or constructData.orbitalParameters
    if orbitalParams == nil then
        orbitalParams = getOrbitalParameters(constructData)
    end
    if orbitalParams == nil then
        return nil
    end

    local ecc = orbitalParams.eccentricity
    if ecc == nil or ecc >= 1 then
        return nil -- hyperbolic or parabolic trajectory
    end

    local periAltitude = overrideAlt and overrideAlt.periapsis or orbitalParams.periapsis and orbitalParams.periapsis.altitude
    local apoAltitude = overrideAlt and overrideAlt.apoapsis or orbitalParams.apoapsis and orbitalParams.apoapsis.altitude
    if periAltitude == nil or apoAltitude == nil then
        return nil
    end

    local pos = vec3(constructData.constructPosition)
    local rVec = pos - vec3(body.center)
    local r = rVec:len()
    if r <= 0 then
        return nil
    end

    local periRadius = body.radius + periAltitude
    local apoRadius = body.radius + apoAltitude
    local a = 0.5 * (periRadius + apoRadius)
    if a <= 0 then
        return nil
    end

    local mu = body.GM
    local visViva = (2 / r) - (1 / a)
    if visViva <= 0 then
        return nil
    end
    local targetSpeed = math.sqrt(mu * visViva)

    local dir = velocityDirection ~= nil and vec3(velocityDirection) or nil
    local epsilon = (constants and constants.epsilon) or 1e-6
    local rHat = rVec:normalize()
    if dir == nil or dir:len() <= epsilon then
        if constructData.worldVelocity ~= nil and constructData.worldVelocity:len() > epsilon then
            dir = constructData.worldVelocity:normalize()
        elseif constructData.worldForward ~= nil then
            dir = vec3(constructData.worldForward)
        end
    end

    local tangentialDir = nil
    if dir ~= nil and dir:len() > epsilon then
        dir = dir:normalize()
        local tangentialComponent = dir - rHat * dir:dot(rHat)
        if tangentialComponent:len() > epsilon then
            tangentialDir = tangentialComponent:normalize()
        end
    end

    if tangentialDir == nil then
        local fallback = constructData.worldVelocity
        if fallback ~= nil and fallback:len() > epsilon then
            local tangent = fallback - rHat * fallback:dot(rHat)
            if tangent:len() > epsilon then
                tangentialDir = tangent:normalize()
            end
        end
    end

    if tangentialDir == nil then
        return targetSpeed
    end

    local sqrtMuOverA = math.sqrt(mu / a)
    local denom = math.sqrt(math.max(1 - ecc * ecc, epsilon))
    local trueAnomaly = orbitalParams.trueAnomaly or 0

    local radialVelocity = sqrtMuOverA * ecc * math.sin(trueAnomaly) / denom
    local tangentialVelocity = sqrtMuOverA * (1 + ecc * math.cos(trueAnomaly)) / denom

    if dir ~= nil and dir:len() > epsilon then
        if dir:dot(tangentialDir) < 0 then
            tangentialDir = -tangentialDir
            tangentialVelocity = -tangentialVelocity
        end
    elseif constructData.worldVelocity ~= nil and constructData.worldVelocity:len() > epsilon then
        if constructData.worldVelocity:dot(tangentialDir) < 0 then
            tangentialDir = -tangentialDir
            tangentialVelocity = -tangentialVelocity
        end
    end

    local velocityVector = radialVelocity * rHat + tangentialVelocity * tangentialDir
    local vectorMagnitude = velocityVector:len()
    if vectorMagnitude > epsilon then
        targetSpeed = vectorMagnitude
    end

    local alignmentError = nil
    if dir ~= nil and dir:len() > epsilon and vectorMagnitude > epsilon then
        local dot = utils.clamp(velocityVector:normalize():dot(dir), -1, 1)
        alignmentError = math.deg(math.acos(dot))
    end

    return targetSpeed, {
        vector = velocityVector,
        radialComponent = radialVelocity,
        tangentialComponent = tangentialVelocity,
        radialDirection = rHat,
        tangentialDirection = tangentialDir,
        semiMajorAxis = a,
        alignmentError = alignmentError
    }
end

--##################################################
--src\\helpers\\table.lua
--##################################################
-- Table extensions
table = _G['table']

function table.copy(t)
	local u = { }
	if t == nil then
		print("table.copy received NIL")
		return u
	end
	for k,v in pairs(t) do
		if type(v) == 'table' then
			u[k] = table.copy(v)
		else
			u[k] = v
		end
	end
	return setmetatable(u, getmetatable(t))
end

-- Return a full recursive deep copy of orig (handles nested tables).
-- Used when saving route data to avoid mutating the live route table.
function table.deepcopy(orig)
    local orig_type = type(orig)
    local copy
    if orig_type == 'table' then
        copy = {}
        for orig_key, orig_value in pairs(orig) do
			if orig_key ~= '__index' then
				copy[table.deepcopy(orig_key)] = table.deepcopy(orig_value)
			end
        end
		--if getmetatable(orig) ~= nil then print(getmetatable(orig), 2) end
		--setmetatable(copy, table.deepcopy(getmetatable(orig)))
    else -- number, string, boolean, etc
        copy = orig
    end
    return copy
end

-- Add to a table
function table.add(target, source)
	if source == nil then return target end
	for k,v in pairs(source) do
		table.insert(target, v)
	end
	return target
end

-- Search for a needle in a haystack
function table.contains(needle, haystack, asKey)
	if asKey == nil then asKey = false end
	local found = false
	local foundValue = nil
	local foundKey = nil
	for _,h in pairs(haystack) do
		if type(h) == "table" then
			found = table.contains(needle, h)
			if found then break end
		elseif h == needle then
			found = true
			foundValue = h
			foundKey = _
			break
		end
	end
	return ternary(asKey, foundKey, found)
end

-- Return the key of needle in haystack, or nil if not found.
function table.find(needle, haystack)
	return table.contains(needle, haystack, true)
end

-- Return an array of all keys in table t.
function table.keys(t)
	local keys = {}
	for k,v in pairs(t) do
		table.insert(keys, k)
	end
	return keys
end

-- Return the number of key-value pairs in t (works for non-array tables too).
function table.count(t)
	local c = 0
	for k,v in pairs(t) do
		c = c + 1
	end
	return c
end

-- Return the sum of all numeric values in array t.
function table.sum(t)
	local sum = 0
	for i,v in ipairs(t) do
		sum = sum + v
	end
	return sum
end

-- Return the arithmetic mean of all values in array t.
function table.avg(t)
	return table.sum(t) / #t
end

-- Merge table right into left (shallow; overwrites existing keys).
function table.join(left, right)
	if type(left) == 'table' then
		for key,val in pairs(right) do
			if left[key] == nil then
				if type(val) == 'table' then
					if type(right[key]) == 'table' then left[key] = {} end
					left[key] = table.join(left[key], right[key])
				elseif right[key] ~= nil then
					left[key] = right[key]
				end
			end
		end
	else
		print('Error: table.join received ['..type(left)..'] instead of a table')
		print(left)
	end
	return left
end

-- Return the maximum numeric value in table t.
function table.max(t)
	local max = -math.huge
	for _,v in pairs(t) do
		if v > max then max = v end
	end
	return max
end

-- Return the minimum numeric value in table t.
function table.min(t)
	local min = math.huge
	for _,v in pairs(t) do
		if v < min then min = v end
	end
	return min
end

-- Return true if t is a sequence (consecutive integer keys from 1).
function table.isArray(t)
  local i = 0
  for _ in pairs(t) do
      i = i + 1
      if t[i] == nil then return false end
  end
  return true
end

--##################################################
--src\\helpers\\vector_math.lua
--##################################################

function signedRotationAngle(normal, vecA, vecB)
    vecA = vecA:project_on_plane(normal)
    vecB = vecB:project_on_plane(normal)
    return math.atan(vecA:cross(vecB):dot(normal), vecA:dot(vecB))
end

-- Return the cross product of vector and direction as a vec3.
-- Used in the SVG reticle calculation to find the perpendicular axis.
function vectorRotated(vector, direction)
    return vec3(vector):cross(vec3(direction))
end

-- Return the distance from position to the nearest point on the line
-- passing through the construct position in the direction of 'point'.
-- Used to compute how far off-axis a waypoint is for the HUD display.
function projectedDistance(point, position)
    if position == nil then
        position = constructData.constructPosition
    end
    local position = position:project_on_plane(constructData.worldVertical)
    return utils.round(vec3(position - (point:project_on_plane(constructData.worldVertical))):len())
end

---Return a unit vector that points from `point` toward `position`.
---@param point vec3|table|nil Source location (vector starts here, e.g., a waypoint).
---@param position vec3|table|nil Destination location; defaults to the construct position when nil.
---@return vec3|nil direction Normalized direction pointing from the first argument to the second.
function vectorToPoint(point, position)
    point = point or nil
    position = position or constructData.constructPosition or nil
    if not point or not position then return nil end
    return vec3(position - point):normalize()
end

---Return a unit vector that points from `position` toward `point` (ship-to-target helper).
---@param point vec3|table|nil Destination location (vector ends here, e.g., a waypoint).
---@param position vec3|table|nil Source location; defaults to the construct position when nil.
---@return vec3|nil direction Normalized direction pointing from the second argument to the first.
function vectorToPoint2(point, position)
    point = point or nil
    position = position or constructData.constructPosition or nil
    if not position then return nil end
    return vectorToPoint(position, point)
end

---Calculate distances along a vector from the construct to intersect a sphere.
---@param direction vec3|table|nil -- Direction vector; defaults to construct velocity vector.
---@param center vec3|table|nil -- Sphere center; defaults to nearest body center.
---@param radius number|nil Sphere radius before altitude offset; defaults to nearest body radius.
---@param altitude number|nil -- Additional altitude offset added to the radius.
---@return number|nil distanceNear -- Smallest non-negative intersection distance in meters, or nil if no hit.
---@return number|nil distanceFar -- Second intersection distance if available.
function vectorToSphere(direction, center, radius, altitude)
    if constructData == nil or constructData.constructPosition == nil then
        return nil, nil
    end
    local origin = vec3(constructData.constructPosition)
    -- Default the direction to the ship's motion vectors when not provided explicitly
    if direction == nil and constructData.worldVelocity ~= nil then
        direction = constructData.worldVelocity
    end
    if direction == nil and constructData.worldVelocityDirection ~= nil then
        direction = constructData.worldVelocityDirection
    end
    if direction == nil then
        return nil, nil
    end
    direction = vec3(direction)
    local dirLen = direction:len()
    local epsilon = (constants and constants.epsilon) or 1e-6
    -- Bail out if the direction is essentially zero-length to avoid divide-by-zero
    if dirLen < epsilon then
        return nil, nil
    end
    direction = direction:normalize()

    local body
    local sphereCenter
    -- Determine the sphere center, falling back to the nearest body center
    if center ~= nil then
        sphereCenter = vec3(center)
    else
        body = findClosestBody(origin)
        if body == nil or body.center == nil then
            return nil, nil
        end
        sphereCenter = vec3(body.center)
    end

    if radius == nil then
        -- Determine base radius from the same body used for the center when omitted
        body = body or findClosestBody(origin)
        if body == nil or body.radius == nil then
            return nil, nil
        end
        radius = body.radius
    end
    altitude = altitude or 0
    local sphereRadius = radius + altitude
    -- Reject degenerate spheres (negative or zero effective radius)
    if sphereRadius <= 0 then
        return nil, nil
    end

    -- Solve the quadratic equation for ray-sphere intersection in parametric form
    local oc = origin - sphereCenter
    local b = 2 * direction:dot(oc)
    local c = oc:len2() - (sphereRadius * sphereRadius)
    local discriminant = b * b - 4 * c
    if discriminant < 0 then
        return nil, nil
    end
    local sqrtDisc = math.sqrt(discriminant)
    local nearDistance = (-b - sqrtDisc) * 0.5
    local farDistance = (-b + sqrtDisc) * 0.5

    -- Ignore intersections behind the origin, preferring the nearest forward solution
    local hasNear = nearDistance >= epsilon
    local hasFar = farDistance >= epsilon
    if not hasNear and hasFar then
        nearDistance = farDistance
        hasNear = true
    end

    if not hasNear then
        return nil, nil
    end
    -- Ensure the near/far ordering when both intersections are valid
    if hasFar and farDistance < nearDistance then
        nearDistance, farDistance = farDistance, nearDistance
    end
    return nearDistance, (hasFar and farDistance or nil)
end

--Return signed distance from currentPosition to the projection of referencePoint along velocity.
---@param currentPosition vec3|table|nil -- point along direction vector
---@param velocity vec3|table|nil -- Direction vector
---@param referencePoint vec3|table|nil -- Reference point to evaluate
---@return number|nil -- Positive if tangent still ahead, negative once passed, nil when undefined.
function distanceAlongVelocityToPoint(currentPosition, velocity, referencePoint)
	if currentPosition == nil or velocity == nil or referencePoint == nil then
		return nil
	end

	local posVec = currentPosition
	local velVec = velocity

	local velLenSq = velVec:len2()
	local epsilon = (constants and constants.epsilon) or 1e-6
	if velLenSq < (epsilon * epsilon) then
		return nil
	end

	local pointVec = referencePoint

	local diff = pointVec - posVec
	local dotDiffVel = diff:dot(velVec)
	local velLen = math.sqrt(velLenSq)
	local t = dotDiffVel / velLenSq

	return t * velLen
end


--[[
circleNormal(point)
Return a surface-level normal vector for aiming relative to a planetary body.

This computes a unit vector that represents the "circle normal" for a target point
relative to the planet surface that the construct is currently near. It is used to
produce an aiming/leveling direction that keeps the nose of the construct tangent
to the circle that passes through the construct and the target point around the
planet center.

Parameters:
  point (vec3 | table) - world coordinates of the target point (vec3 or {x,y,z}).

Uses (global):
  constructData - current construct state (position, orientation, etc.)
  findClosestBody(constructPosition) - to determine the planet center for the current world position
  vectorToPoint() - helper that returns a normalized vector from a point to another

Returns:
  vec3 - unit vector: the normalized direction tangent to the circle through the
         construct and the target point, projected to be level with the planet.
         Suitable for cross/dot operations in aiming calculations.

Notes:
  - Assumes `point` and `constructData.constructPosition` are on/near the same body.
  - The implementation computes cross products between vectors from the planet
    center to the construct and target, then derives a tangent normal and
    returns a normalized direction. May need special casing for collinear inputs.
]]
-- Return the world-space 'up' vector at 'point' relative to the nearest body centre.
-- Used for orbit-hold to keep the orbit plane horizontal.
function circleNormal(point) --Vector to target level with the Planet surface at any altitude. TODO ==inAtmo + sameBody ONLY=============
    local body = findClosestBody(constructData.constructPosition)
    local vecToP = vectorToPoint(point, constructData.constructPosition)
    local pointPlanetCenter = body.center --placeholder until at las/point system is in, will be the Planet center the point is on. or construct if not samebody?
    local vecToA = constructData.constructPosition - pointPlanetCenter
    local vecToB = point - pointPlanetCenter
    local circleNormal = vecToB:cross(vecToA):normalize()

    return (circleNormal:cross(vecToA)):normalize()--:cross(constructData.worldForward)
end

-- Compute a set of reference vectors (target direction, cross-track error,
-- along-track distance) from the construct to 'vector' (world-space waypoint).
-- Used by applyShipInputs to steer toward the active waypoint.
function variousVectors(vector)
    local gCache = globals
    local autoPilot = AutoPilot
    local angleToPoint = -constructData.worldVelocityDirection:angle_between(vector) * constants.rad2deg
    local ninety = (vector - (-constructData.worldVelocityDirection))
    local vecHalf = (ninety + vector):normalize()
    local vecMain = ninety + vector + ninety 
    if gCache.apMode == 'Transfer' or gCache.apMode == 'Horizon' or gCache.apMode == 'standby' then
        if constructData.constructSpeed*3.6 >= autoPilot.maxSpaceSpeed then
            spcVector = 'ninety'
            vecMain = (vector:normalize() - (-constructData.worldVelocityDirection:normalize()))
        elseif constructData.constructSpeed*3.6 > (autoPilot.maxSpaceSpeed/3) and constructData.constructSpeed*3.6 < autoPilot.maxSpaceSpeed then
            spcVector = 'main'
            vecMain = ninety + (vector + (ninety * (20 * (1 - utils.clamp(getSpaceVelocityAngleTo()/45,0,1)))))
        else
            spcVector = 'main2'
            --vecMain = ninety + (vector + (ninety * (20 * (1 - utils.clamp(getSpaceVelocityAngleTo()/45,0,1)))))
            vecMain = ninety + vector + ninety + ninety
        end
    else
        spcVector = 'none'
        vecMain = ninety + vector + ninety
    end
    return {angleToPoint = angleToPoint, ninety = ninety,vecHalf = vecHalf, vecMain = vecMain} 
end

-- Return the angle in degrees between the construct forward axis and the
-- velocity vector, projected onto the construct's local plane.
-- Used for nose-tracking and slip-angle display on the HUD.
function getVelocityAngle()
    if constructData.constructSpeed < 1 then
        return 0
    else
        return utils.round(((constructData.worldForward):angle_between(constructData.worldVelocityDirection))*constants.rad2deg)
    end
end

-- Return the angle in degrees between construct forward and velocity vector
-- in world space (not local).  Used for the velocity reticle on the HUD.
function getVelocityWorldAngle()
    if constructData.constructSpeed < 1 then
        return 0   
    else
        return utils.round(((constructData.worldVelocityDirection:project_on_plane(constructData.worldVertical)):angle_between(constructData.worldVelocityDirection))*constants.rad2deg)
    end
end

-- Return the angle in degrees between the construct forward axis and the
-- current targetAngularVelocity direction.  Used for the AP target reticle.
function targetAngularVelocityAngle()
    if (globals.apMode == 'Transfer' or gCache.apMode == 'Horizon') and constructData.constructSpeed > 1 then
        --return utils.round(-variousVectors(target).vecMain:angle_between(constructData.worldForward)*constants.rad2deg,0.01)
        return utils.round(vectorToPoint(variousVectors(AutoPilot.target).vecMain):angle_between(vectorToPoint(constructData.worldForward))*constants.rad2deg,0.01)
    else
        return 0
    end
end

---Compute the angular difference between the construct and autopilot target.
---@return number angleDeg degrees rotation around body from current pos to target pos
function getTargetWorldAngle()
    local gCache = globals
    local autoPilot = AutoPilot
    local constructData = constructData
    if sameBody then
        return utils.round(vectorToPoint(autoPilot.targetBody.center,autoPilot.target):angle_between(vectorToPoint(autoPilot.targetBody.center,constructData.constructPosition))*constants.rad2deg,0.01)
    else
        return utils.round(vectorToPoint(autoPilot.target,constructData.body.center):angle_between(vectorToPoint(constructData.constructPosition,constructData.body.center))*constants.rad2deg,0.01)
    end
end

--- Calculate arc distance between two points along planet surface at given altitude
---@param pos1 vec3 --first position (world coordinates)
---@param pos2 vec3 --second position (world coordinates)
---@param body table --planet body data from atlas
---@param cruiseAlt number --altitude above sea level to calculate arc (meters)
---@return number --arc distance in meters
function getArcDistance(pos1, pos2, body, cruiseAlt)
    if not pos1 or not pos2 or not body or not body.radius then
        return 0
    end
    cruiseAlt = cruiseAlt or 0
    --p((vec3(constructData.constructPosition)-vec3(body.center)):len().." vs radius "..tostring(body.radius + cruiseAlt))
    
    -- Vectors from planet center to each position
    local center = vec3(body.center)
    local vecToPos1 = vec3(pos1) - center
    local vecToPos2 = vec3(pos2) - center

    local len1 = vecToPos1:len()
    local len2 = vecToPos2:len()
    if len1 <= 1e-6 or len2 <= 1e-6 then
        return 0
    end

    -- Angular separation in radians (clamp to avoid NaN from rounding errors)
    local dot = utils.clamp(vecToPos1:dot(vecToPos2) / (len1 * len2), -1, 1)
    local angleRad = math.acos(dot)
    if angleRad ~= angleRad then
        return 0
    end
    
    -- Arc length = angle (radians) * radius
    local arcRadius = body.radius + cruiseAlt
    if not arcRadius or arcRadius <= 0 or arcRadius ~= arcRadius then
        return 0
    end
    local arcDistance = angleRad * arcRadius
    if arcDistance ~= arcDistance then
        return 0
    end
    
    return arcDistance
end

---Compute the signed yaw difference between the ship's nose and a target on the gravity plane.
---@param point vec3|table|nil -- world coordinates (vec3 or {x,y,z}); defaults to `AutoPilot.target`
---@return number angleDeg -- signed degrees (left negative, right positive)
---***Limitations:*** Relies on `constructData.worldVertical` to define the horizontal plane.
---Only accurate when the construct is under appreciable planetary gravity; results degrade in space.
---When in space, reverts to angle between.
function getTargetAngle(point)
    if point == nil then point = AutoPilot.target end
    local forward = -constructData.worldForward
    local vec2Point = vectorToPoint(point)
    if not inAtmo then
        return utils.round(forward:angle_between(vec2Point)*constants.rad2deg,0.01)
    end
    return utils.round(-math.deg(signedRotationAngle(constructData.worldUp, -constructData.worldForward, vectorToPoint(point):project_on_plane(constructData.worldVertical))),0.01)
end

---Compute the signed yaw difference between the ship's velocity vector and the autopilot target on the local gravity plane.
---@return number angleDeg Signed degrees (right positive, left negative) between velocity and the target's circle-normal direction.
function getVelocityTargetAngle()
    local s = constructData.constructSpeed
    local wv = constructData.worldVertical
    local wu = constructData.worldUp
    local v = constructData.worldVelocityDirection
    local t = AutoPilot.target
    if not s or not wv or not wu or not v or not t or math.abs(s) < 0.1 then
        return 0
    end
    local angle = -(signedRotationAngle(wu, -v:project_on_plane(wv), circleNormal(t):project_on_plane(wv))*constants.rad2deg)
    if angle ~= angle or type(angle) ~= 'number' or angle == math.huge then
        return 0
    end
    return utils.round(angle,0.01)
end

---Compute the angle between the ship's velocity vector and a target point while in space.
---@param point vec3|table|nil Optional world-position target; defaults to AP override or current autopilot target.
---@return number angleDeg Rounded degrees between velocity direction and target direction; 0 when undefined.
function getSpaceVelocityAngleTo(point)
    local s = constructData.constructSpeed
    local v = constructData.worldVelocityDirection
    local t = point or globals.apOverridePoint or AutoPilot.target
    local vt = -vectorToPoint(t)
    if not s or not v or not t or not vt or math.abs(s) < 0.1 then
        return 0
    end
    local angle = v:angle_between(vt)*constants.rad2deg
    if angle ~= angle or type(angle) ~= 'number' or angle == math.huge then
        return 0
    end
    return utils.round(angle, 0.01)
end

-- Return the world-space point at construct position + vector.
-- Used to build reticle waypoints for the HUD overlay projection.
function getReticle(vector)
    return {constructData.constructPosition.x + vector.x, constructData.constructPosition.y + vector.y, constructData.constructPosition.z + vector.z}
end

-- Unpack a vec3 object into a plain {x,y,z} table for JSON serialisation.
function getXYZ(vector)
    return {vector.x, vector.y, vector.z}
end

-- Find the nearest point on the edge of the Alioth safe zone from the
-- construct's current position.  Returns a world-space vec3.
-- Used by the HUD to draw the safe-zone border indicator.
function getSafeZoneBorder()
    local body = (findClosestBody(constructData.constructPosition).center)
    local mainSafe = vec3(13771471,7435803,-128971)
    local safeTarget = mainSafe
    local safeSize = 18000000
    local planetDist = 400000
    local mainDist = vector.dist(mainSafe,constructData.constructPosition) - safeSize
    local secDist = vector.dist(body,constructData.constructPosition) - planetDist
    local insideSafe = false
    local border = vec3()
    local bodySize = 0
    local borderDist = 0
    local borderVec = vec3()

    if mainDist < secDist then
        safeTarget = mainSafe
        bodySize = safeSize
        borderDist = math.abs(mainDist)
    else
        safeTarget = body
        bodySize = planetDist
        borderDist = math.abs(secDist)
    end

    if mainDist < 0 or secDist < 0 then
        insideSafe = true
    end

    if insideSafe then
        borderVec = (vectorToPoint(safeTarget,constructData.constructPosition):normalize())*borderDist
    else
        borderVec = -(vectorToPoint(safeTarget,constructData.constructPosition):normalize())*borderDist
    end

    return getReticle(borderVec), borderDist

end

--##################################################
--src\\data\\routeDatabase.lua
--##################################################
RouteDatabase = (
function()
    local this = {}

    this.dbDataKey = nil
    this.databank = nil
    this.databanks = nil
    this.usbDatabank = nil
    this.routes = {}
    this.currentEditId = nil
    
    function this:init(databanks, dbDataKey)
        this.dbDataKey = dbDataKey
        this.databanks = databanks
        
        EventSystem:register('ConfigDBChanged', this.applyConfig, this)
        this:applyConfig()
    end

    function this:applyConfig()
        -- Update databank names
        for i, databank in pairs(this.databanks) do
            databank.name = links.core.getElementNameById(databank.id)
        end

        -- Figure out the route databank
        this.databank = nil
        local selectedDbPriority = 0
        local routeDbName = Config:getValue(configDatabankMap.routeDatabankName)

        if routeDbName ~= nil then -- Config had a route databank selected
            for i, databank in pairs(this.databanks) do
                if databank.name == routeDbName then
                    this.databank = databank
                    selectedDbPriority = 3
                    break
                end
            end
        end

        if this.databank == nil then
            for i, databank in pairs(this.databanks) do
                -- Select first by default
                if this.databank == nil then this.databank = databank end
                
                -- Overwrite selection if the db contains relevant data
                local keysOnDb = databank.getKeyList()
                if table.contains(this.dbDataKey, keysOnDb) and selectedDbPriority <= 1 then
                    this.databank = databank
                    selectedDbPriority = 1
                end
            end
        end

        -- Figure out the usb databank
        local usbDbName = Config:getValue(configDatabankMap.usbDatabankName)

        if usbDbName ~= nil then -- Config had a usb databank selected
            for i, databank in pairs(this.databanks) do
                if databank.name == usbDbName then
                    this.usbDatabank = databank
                    break
                end
            end
        end

        this:load()
    end

    function this:selectDb(databank)
        this.databank = databank
        local dbName = links.core.getElementNameById(this.databank.id)
        Config:setValue(configDatabankMap.routeDatabankName, dbName, true)
        this:load()
    end

    function this:selectUsbDb(databank)
        this.usbDatabank = databank
        local dbName = links.core.getElementNameById(this.usbDatabank.id)
        Config:setValue(configDatabankMap.usbDatabankName, dbName, true)
    end

    function this:save()
        EventSystem:trigger('RoutesUpdated')
        if this.databank == nil then return end
        this.databank.setStringValue(this.dbDataKey, serialize(this.routes))
    end

    function this:load()
        if this.databank == nil then return end
        this.routes = {}
        local dbStringValue = this.databank.getStringValue(this.dbDataKey)
        if dbStringValue ~= '' then
            local dbLoad, err = load('return ' .. dbStringValue)
            if dbLoad == nil then
                print('Error loading routes from databank')
                print(dbStringValue)
                print(err)
            else
                local routesOnDatabank = dbLoad()
                if routesOnDatabank ~= nil then
                    this.routes = routesOnDatabank
                    table.sort(this.routes, function(a,b) return a.name < b.name end)
                end
            end
        end
        EventSystem:trigger('RoutesUpdated')
    end

    function this:beforeRoutesChanged()
        if this.currentEditId ~= nil then
            this.shouldFindEdit = true
            this.routes[this.currentEditId].edit = true
        end
        if AutoPilot.currentRouteIndex ~= nil and AutoPilot.currentRouteSource == 'db' and this.routes[AutoPilot.currentRouteIndex] ~= nil then
            this.shouldFindActive = true
            this.routes[AutoPilot.currentRouteIndex].active = true
        end
    end

    function this:routesChanged()
        local foundEdit = false
        local foundActive = false

        table.sort(this.routes, function(a,b) return a.name < b.name end)

        for i,route in ipairs(this.routes) do
            -- Automatically "open" fresh routes
            if route.fresh == true then
                route.fresh = nil
                this.currentEditId = i
            end
            -- Fix the current edit
            if route.edit == true then
                route.edit = nil
                this.currentEditId = i
                foundEdit = true
            end
            -- Fix the AP route index
            if route.active == true then
                route.active = nil
                AutoPilot.currentRouteIndex = i
                AutoPilot.currentRouteSource = 'db'
                foundActive = true
                Config:setDynamicValue(configDatabankMap.currentTarget, {AutoPilot.currentRouteIndex,AutoPilot.currentPointIndex,this.databank.name})
            end
        end

        -- The edit route wasn't found
        if this.shouldFindEdit and not foundEdit then
            this.currentEditId = nil
        end
        -- The active route wasn't found
        if this.shouldFindActive and not foundActive then
            AutoPilot:onRouteUnloaded()
        end

        this.shouldFindEdit = false
        this.shouldFindActive = false

        this:save()
    end

    function this:newRoute()
        local route = {
            name = 'Route ' .. (#this.routes + 1),
            points = {},
            fresh = true
        }
        this:beforeRoutesChanged()
        table.insert(this.routes, route)
        this:routesChanged()
        return route
    end

    function this:addPoint(index, point)
        table.insert(this.routes[index].points, point)
        this:save()
    end

    function this:deleteRoute(index)
        this:beforeRoutesChanged()
        table.remove(this.routes, index)
        this:routesChanged()
    end

    function this:deletePoint(routeIndex, pointIndex)
        if this.routes[routeIndex] == nil then return end
        if this.routes[routeIndex].points == nil then return end
        if this.routes[routeIndex].points[pointIndex] == nil then return end
        if AutoPilot.currentRouteSource ~= 'db' then return end -- Can't delete points from non-db routes
        if AutoPilot.currentRouteIndex == routeIndex and AutoPilot.currentPointIndex >= pointIndex then
            AutoPilot.currentPointIndex = AutoPilot.currentPointIndex - 1
        end
        table.remove(this.routes[routeIndex].points, pointIndex)
        this:save()
    end

    function this:renameRoute(index, name)
        if this.routes[index] == nil then return end
        this:beforeRoutesChanged()
        this.routes[index].name = name
        this:routesChanged()
    end

    function this:renamePoint(routeIndex, pointIndex, name)
        if this.routes[routeIndex] == nil then return end
        if this.routes[routeIndex].points == nil then return end
        if this.routes[routeIndex].points[pointIndex] == nil then return end
        this.routes[routeIndex].points[pointIndex].name = name
        this:save()
    end

    function this:movePoint(routeIndex, oldPointIndex, newPointIndex)
        if AutoPilot.currentRouteSource ~= 'db' then return end -- Can't move points from non-db routes
        if this.routes[routeIndex] == nil then return end
        if this.routes[routeIndex].points == nil then return end
        local pointCount = #this.routes[routeIndex].points
        local point = table.remove(this.routes[routeIndex].points, oldPointIndex)
        if newPointIndex > pointCount then newPointIndex = pointCount end
        if newPointIndex < 1 then newPointIndex = 1 end
        table.insert(this.routes[routeIndex].points, newPointIndex, point)
        if AutoPilot.currentRouteIndex == routeIndex then
            if AutoPilot.currentPointIndex == oldPointIndex then
                AutoPilot.currentPointIndex = newPointIndex
            elseif AutoPilot.currentPointIndex == newPointIndex then
                AutoPilot.currentPointIndex = oldPointIndex
            end
        end
        this:save()
        return newPointIndex
    end

    function this:getRoutePointCount(routeIndex)
        if this.routes[routeIndex] == nil then return 0 end
        if this.routes[routeIndex].points == nil then return 0 end
        return #this.routes[routeIndex].points
    end

    function this:getPointCoordinates(routeIndex, pointIndex)
        if this.routes[routeIndex] == nil then return end
        if this.routes[routeIndex].points == nil then return end
        if this.routes[routeIndex].points[pointIndex] == nil then return end

        local point = this.routes[routeIndex].points[pointIndex]
        local systemId = 0
        local bodyId = 0
        if point.systemId ~= nil and point.systemId ~= 0 then -- It has a body id
            systemId = point.systemId
        end
        if point.bodyId ~= nil and point.bodyId ~= 0 then -- It has a body id
            bodyId = point.bodyId
        end
        local worldPos = mapPosToWorldPos({
            latitude  = point.coordinates.x,
            longitude = point.coordinates.y,
            altitude  = point.coordinates.z,
            bodyId    = bodyId,
            systemId  = systemId
        })
        return worldPos
    end

    function this:getPointPosString(routeIndex, pointIndex)
        if this.routes[routeIndex] == nil then return end
        if this.routes[routeIndex].points == nil then return end
        if this.routes[routeIndex].points[pointIndex] == nil then return end

        local point = this.routes[routeIndex].points[pointIndex]
        local systemId = 0
        local bodyId = 0
        if point.systemId ~= nil then systemId = point.systemId end
        if point.bodyId ~= nil then bodyId = point.bodyId end

        local pointConcat = table.concat({systemId,bodyId,point.coordinates.x,point.coordinates.y,point.coordinates.z}, ',')
        local pointPosString = '::pos{' .. pointConcat .. '}'
        return pointPosString
    end

    function this:getDatabankName()
        if this.databank == nil then return end
        return this.databank.name
    end

    return this
end
)()

--##################################################
--src\\data\\localRouteStore.lua
--##################################################
LocalRouteStore = {
    routes = {}
}

---Initialise the LocalRouteStore from raw route entries.
---@param rawRoutes table|nil
function LocalRouteStore:init(rawRoutes)
    self.routes = {}
    if type(rawRoutes) ~= 'table' then return end

    for index, route in ipairs(rawRoutes) do
        local normalisedRoute = self:normaliseRoute(route, index)
        if normalisedRoute ~= nil then
            table.insert(self.routes, normalisedRoute)
        end
    end
end

---Return a printable string from mixed name formats.
---@param value string|table|nil
---@param fallback string
---@return string
function LocalRouteStore:getText(value, fallback)
    if type(value) == 'string' then
        return value
    elseif type(value) == 'table' then
        local tmp = {}
        for _, segment in ipairs(value) do
            if type(segment) == 'string' then
                tmp[#tmp+1] = segment
            end
        end
        if #tmp > 0 then
            return table.concat(tmp, ' ')
        end
    end
    return fallback
end

---Transform a route entry into the internal structure.
---@param route table
---@param index number
---@return table|nil
function LocalRouteStore:normaliseRoute(route, index)
    if type(route) ~= 'table' then return nil end

    local normalisedRoute = {
        name = self:getText(route.name, 'Local Route ' .. index),
        points = {}
    }

    if type(route.points) ~= 'table' then return nil end

    for pointIndex, point in ipairs(route.points) do
        local normalisedPoint = self:normalisePoint(point, pointIndex)
        if normalisedPoint ~= nil then
            table.insert(normalisedRoute.points, normalisedPoint)
        end
    end

    if #normalisedRoute.points == 0 then return nil end

    return normalisedRoute
end

---Normalise a raw point definition into the autopilot format.
---@param point table
---@param index number
---@return table|nil
function LocalRouteStore:normalisePoint(point, index)
    if type(point) ~= 'table' then return nil end

    local mapPosition = nil
    if type(point.pos) == 'string' then
        mapPosition = parsePosString(point.pos)
    elseif type(point.coordinates) == 'table' then
        mapPosition = {
            latitude = point.coordinates.x or point.coordinates.latitude,
            longitude = point.coordinates.y or point.coordinates.longitude,
            altitude = point.coordinates.z or point.coordinates.altitude,
            bodyId = point.coordinates.bodyId,
            systemId = point.coordinates.systemId,
        }
    end

    if mapPosition == nil or mapPosition.latitude == nil or mapPosition.longitude == nil or mapPosition.altitude == nil then
        return nil
    end

    local systemId = point.systemId or mapPosition.systemId or 0
    local bodyId = point.bodyId or mapPosition.bodyId or 0
    if systemId == 0 then systemId = nil end
    if bodyId == 0 then bodyId = nil end

    return {
        name = self:getText(point.name, 'Point ' .. index),
        coordinates = {
            x = mapPosition.latitude,
            y = mapPosition.longitude,
            z = mapPosition.altitude,
        },
        systemId = systemId,
        bodyId = bodyId,
    }
end

---Get the number of points in a local route.
---@param routeIndex number
---@return integer
function LocalRouteStore:getRoutePointCount(routeIndex)
    local route = self.routes[routeIndex]
    if route == nil or type(route.points) ~= 'table' then return 0 end
    return #route.points
end

---Convert a stored local point to world coordinates.
---@param routeIndex number
---@param pointIndex number
---@return vec3|nil
function LocalRouteStore:getPointCoordinates(routeIndex, pointIndex)
    local route = self.routes[routeIndex]
    if route == nil then return nil end
    local point = route.points[pointIndex]
    if point == nil then return nil end

    local systemId = point.systemId or 0
    local bodyId = point.bodyId or 0
    local worldPos = mapPosToWorldPos({
        latitude  = point.coordinates.x,
        longitude = point.coordinates.y,
        altitude  = point.coordinates.z,
        bodyId    = bodyId,
        systemId  = systemId,
    })
    return worldPos
end

---Return a ::pos string for a stored local route point.
---@param routeIndex number
---@param pointIndex number
---@return string|nil
function LocalRouteStore:getPointPosString(routeIndex, pointIndex)
    local route = self.routes[routeIndex]
    if route == nil then return nil end
    local point = route.points[pointIndex]
    if point == nil or point.coordinates == nil then return nil end

    local systemId = point.systemId or 0
    local bodyId = point.bodyId or 0
    local coordinates = point.coordinates
    local pointConcat = table.concat({systemId, bodyId, coordinates.x, coordinates.y, coordinates.z}, ',')
    return '::pos{' .. pointConcat .. '}'
end

LocalRouteStore:init(LocalRoutesRaw)

--##################################################
--src\\hud.lua
--##################################################
HUD = {
}
HUD.Config = {
    unitWidgetVisible = false,
    mainMenuVisible = true,
    instructionsMenuVisible = false,
    mainHue = 240,
    mainHueShiftRight = 245,
    mainHueShiftLeft = 235,
    saturation = 1,
    scaleMultiplier = nil,
    nativeScaleMultiplier = nil
}

---Initialise the HUD object: apply config defaults, build all menu widgets,
---register all buttons, set font sizes and colour palette from NEXUS theme.
---Called once from WidgetsPlusPlusCustom.new().
function HUD:init()
    Config.defaultValues[configDatabankMap.hudScale] = 1
    Config.defaultValues[configDatabankMap.unitWidgetVisible] = self.Config.unitWidgetVisible
    Config.defaultValues[configDatabankMap.mainMenuVisible] = self.Config.mainMenuVisible

    EventSystem:register('ConfigDBChanged', self.applyConfig, self)
    
	DUSystem.showScreen(1)
    self.updateScale()
    self:applyConfig()

    Widgets = {}
    --##################################################
    --include('src\\hud\\widgets\\aggInfo.lua')
    --##################################################
    Widgets.aggInfo = Widget:new{
        class = 'aggInfo',
        AggData = AggData
    }
    function Widgets.aggInfo:build()
        self.AggData = AggData
        local agColor = 'orangered'
        local agStat = 'Offline'
        local bubColor = 'orangered'
        if self.AggData.aggState then
            agColor = 'springgreen'
            agStat = 'Online'
        end
        if self.AggData.aggBubble then
            bubColor = 'springgreen'
        end
    
        local strings = {}
        strings[#strings+1] = 'AGG INFO'
        strings[#strings+1] = 'Status : <span style="color: ' .. agColor .. ';">' .. agStat .. '</span>'
        strings[#strings+1] = 'Target Alt : ' .. tostring(self.AggData.aggTarget)
        strings[#strings+1] = 'Current Alt : ' .. tostring(self.AggData.aggAltitude)
        strings[#strings+1] = 'Pulsors : ' .. tostring(self.AggData.aggPulsor)
        if self.AggData.aggStrength ~= nil then 
            strings[#strings+1] = 'Strength : ' .. tostring(utils.round(self.AggData.aggStrength, 0.01)) .. ' %' 
        end
        if self.AggData.aggRate ~= nil then 
            strings[#strings+1] = 'Rate : ' .. tostring(utils.round(self.AggData.aggRate * 100, 0.01)) .. ' %'
        end
        if self.AggData.aggPower ~= nil then 
            strings[#strings+1] = 'Power : ' .. tostring(utils.round(self.AggData.aggPower * 100, 0.01)) .. ' %'
        end
        strings[#strings+1] = 'In Bubble : <span style="color: ' .. bubColor .. ';">' .. tostring(self.AggData.aggBubble) .. '</span>'
        self.rowCount = #strings
        return table.concat(strings, '<br>')
    end
    --##################################################
    --include('src\\hud\\widgets\\controls.lua')
    --##################################################
    Widgets.controls = Widget:new{
        class = 'controlsBox',
        autoPilot = AutoPilot,
        globals = globals
    }
    function Widgets.controls:build()
        local strings = {}
        --[[
        strings[#strings+1] = 'Alt-1| Toggle AP - ' .. tostring(self.autoPilot.enabled)
        strings[#strings+1] = 'Alt-2| Altitude Hold - ' .. tostring(self.globals.altitudeHold)
        strings[#strings+1] = 'Alt-3| Orbital Hold - ' .. tostring(self.globals.orbitalHold)
        strings[#strings+1] = 'Alt-4| Radial Hold - ' .. tostring(self.globals.radialMode)
        strings[#strings+1] = 'Alt-5| Engine Mode - ' .. tostring(self.globals.boostMode)
        strings[#strings+1] = 'Alt-6| Slow Flat - ' .. tostring(self.autoPilot.userConfig.slowFlat)
        strings[#strings+1] = 'Alt-7| AR Mode - ' .. tostring(self.globals.arMode)
        strings[#strings+1] = 'Alt-8| Rotation Damp. - ' .. tostring(self.globals.rotationDampening)
        strings[#strings+1] = 'Alt-9| Instructions'
        strings[#strings+1] = ''
        strings[#strings+1] = 'Alt-Shift-1| Toggle Main Menu'
        strings[#strings+1] = 'Alt-Shift-2| Follow Mode - ' .. tostring(self.globals.followMode)
        ]]
        strings[#strings+1] = 'Change Arrow Keys to:'
        strings[#strings+1] = 'Left = Lua Option 16'
        strings[#strings+1] = 'Right = Lua Option 17'
        strings[#strings+1] = 'Up = Lua Option 18'
        strings[#strings+1] = 'Down = Lua Option 19'
        strings[#strings+1] = ''
        strings[#strings+1] = 'Alt-2| Toggle AutoPilot - ' .. tostring(self.autoPilot.enabled)
        strings[#strings+1] = 'Alt-Shift-2| Toggle Main Menu'
        strings[#strings+1] = 'Alt-Shift-9| Instructions'
        strings[#strings+1] = ''
        strings[#strings+1] = 'G| Parking - ' .. tostring(self.autoPilot.landingMode)
        strings[#strings+1] = 'Alt + Ctrl| Brake Lock - ' .. tostring(inputs.manualBrake)
        self.rowCount = #strings
        return table.concat(strings, '<br>')
    end

    --include('src\\hud\\widgets\\core.lua')
    --##################################################
    --include('src\\hud\\widgets\\debugInfo.lua')
    --##################################################
    Widgets.debugInfo = Widget:new{
        class = 'debugInfo',
        globals = globals,
        constructData = constructData,
        autoPilot = constructData,
        AggData = AutoPilot
    }
    function Widgets.debugInfo:build()
        local strings = {}
        self.constructData = constructData
        self.AggData = AggData
        self.autoPilot = AutoPilot
        self.globals = globals
        
        strings[#strings+1] = 'DEBUG'
        strings[#strings+1] = 'Last Dist = ' .. tostring(self.globals.lastProjectedDistance)
        strings[#strings+1] = 'Proj Dist = ' .. tostring(projectedDistance(self.autoPilot.target))
        strings[#strings+1] = 'T Dist = ' .. tostring(vector.dist(self.autoPilot.target,constructData.constructPosition))
        strings[#strings+1] = ''
        strings[#strings+1] = 'Aim Target = ' .. globals.aimTarget
        strings[#strings+1] = 'AP Mode = ' .. tostring(globals.apMode)
        strings[#strings+1] = 'BrakeCtrl = ' .. tostring(brakeCtrl)
        strings[#strings+1] = 'SpeedCtrl =' ..tostring(SpdControl)
        strings[#strings+1] = 'Brake Trig = ' .. tostring(globals.brakeTrigger)
        strings[#strings+1] = 'Sp Brake Trig = ' .. tostring(globals.spaceBrakeTrigger)
        strings[#strings+1] = ''
        strings[#strings+1] = 'AP Logic = ' .. (globals.apLogic and globals.apLogic.string() or 'N/A')
        strings[#strings+1] = ''
        -- strings[#strings+1] = 'Far Side = ' .. tostring(globals.apFarSide)
        strings[#strings+1] = 'Target Angle = ' .. getTargetAngle()
        strings[#strings+1] = 'SpcVector = ' .. tostring(spcVector)
        strings[#strings+1] = 'targetLocation = ' .. tostring(self.autoPilot.targetLoc)
        strings[#strings+1] = 'targetAlt = ' .. tostring(self.autoPilot.targetAltitude)
        strings[#strings+1] = 'HorizonAlt = ' .. tostring(self.globals.apHorizonAlt and utils.round(self.globals.apHorizonAlt) or 'N/A')
        strings[#strings+1] = 'HorizonAltLift = ' .. tostring(self.globals.apHorizonAltLifted and utils.round(self.globals.apHorizonAltLifted) or 'N/A')
        strings[#strings+1] = 'atmo = ' .. tostring((self.autoPilot.targetBody.atmoRadius - self.autoPilot.targetBody.radius))
        strings[#strings+1] = ''
        -- strings[#strings+1] = 'TAV.x = ' ..tostring(targetAngularVelocity.x)
        -- strings[#strings+1] = 'TAV.y = ' ..tostring(targetAngularVelocity.y)
        -- strings[#strings+1] = 'TAV.z = ' ..tostring(targetAngularVelocity.z)
        -- strings[#strings+1] = ''
        strings[#strings+1] = 'Samebody = ' .. tostring(sameBody)
        strings[#strings+1] = 'Vel World Angle = ' .. getVelocityWorldAngle()
        strings[#strings+1] = 'Vel to T Angle = ' .. getVelocityTargetAngle()
        strings[#strings+1] = 'Spc to T Angle = ' .. getSpaceVelocityAngleTo()
        strings[#strings+1] = 'world T Angle = ' .. getTargetWorldAngle()
        strings[#strings+1] = 'Target Altitude = ' .. tostring(globals.holdAltitude)
        strings[#strings+1] = ''
        strings[#strings+1] = 'atmo = ' .. constructData.atmoDensity
        strings[#strings+1] = 'Target Pitch = ' .. tostring(utils.round(globals.targetPitch))
        strings[#strings+1] = 'Speed = ' .. tostring(utils.round(constructData.constructSpeed, 0.01))
        strings[#strings+1] = 'Max S = ' .. tostring(utils.round(constructData.maxSpeed * 3.6, 0.01))
        strings[#strings+1] = 'Vert Speed = ' .. tostring(utils.round(constructData.vertSpeed, 0.01))
        strings[#strings+1] = 'Forward Speed = ' .. tostring(utils.round(constructData.forwardSpeed, 0.01))
        strings[#strings+1] = 'Lateral Speed = ' .. tostring(utils.round(constructData.lateralSpeed, 0.01))
        strings[#strings+1] = ''
        strings[#strings+1] = 'Burn Spd = ' .. tostring(utils.round(constructData.burnSpeed * 3.6))
        strings[#strings+1] = ''
        strings[#strings+1] = 'gravity = ' .. tostring(constructData.gravity)
        strings[#strings+1] = 'Altitude = ' .. tostring(utils.round(constructData.altitude))
        strings[#strings+1] = 'ClosestBody = ' .. tostring(constructData.body.name)
        strings[#strings+1] = 'TargetBody = ' .. tostring(self.autoPilot.targetBody.name)
        strings[#strings+1] = 'atmoAlt = ' .. tostring(constructData.body.atmoRadius-constructData.body.radius)
        strings[#strings+1] = 'timeToAtmo = ' .. tostring(timeToAtmosphere())
        strings[#strings+1] = ''
        strings[#strings+1] = 'OrbitSpd = ' .. tostring(constructData.orbitFocus.orbitSpeed * 3.6)
        strings[#strings+1] = 'targetOrbit = ' .. tostring(globals.targetOrbitAlt)
        strings[#strings+1] = 'Orbit Status = ' .. tostring(globals.inOrbit)
        strings[#strings+1] = 'Apoapsis = ' .. tostring(constructData.orbitalParameters.apoapsis.altitude)
        strings[#strings+1] = 'Periapsis = ' .. tostring(constructData.orbitalParameters.periapsis.altitude)
        strings[#strings+1] = 'T to Periapsis = ' .. tostring(constructData.orbitalParameters.timeToPeriapsis)
        strings[#strings+1] = 'T to Apoapsis = ' .. tostring(constructData.orbitalParameters.timeToApoapsis)
        strings[#strings+1] = 'hold = ' .. tonumber(orbitHold())
        strings[#strings+1] = ''
        strings[#strings+1] = 'aggAlt = ' .. tostring(AggData.aggAltitude)
        strings[#strings+1] = 'aggTarget = ' .. tostring(AggData.aggTarget)
        strings[#strings+1] = 'aggStr = ' .. tostring(AggData.aggStrength)
    
        self.rowCount = #strings
        return table.concat(strings, '<br>')
    end
    
    --include('src\\hud\\widgets\\fuelInfo.lua')
    --include('src\\hud\\widgets\\infos.lua')
    --##################################################
    --include('src\\hud\\widgets\\mainMenu.lua')
    --##################################################
    Widgets.mainMenu = Widget:new{
        class = 'mainMenu',
        anchor = anchorENUM.topLeft,
        padding = 4,
        rowHeight = 16,
        rowMargin = 4,
        headerHeight = 20
    }
    
    -- This is used to trigger the minifier, to reduce code footprint
    categoryENUM = {
        RouteList = 'RouteList',
        RouteListAll = 'RouteListAll',
        RouteListDb = 'RouteListDb',
        RouteListLocal = 'RouteListLocal',
        RouteListByPlanet = 'RouteListByPlanet',
        EditRoute = 'EditRoute',
        ViewRoute = 'ViewRoute',
        Autopilot = 'Autopilot',
        Settings = 'Settings',
        AutopilotConfig = 'AutopilotConfig',
        Databanks = 'Databanks',
        DatabanksConfig = 'DatabanksConfig',
        DatabanksRoute = 'DatabanksRoute',
        DatabanksUSB = 'DatabanksUSB',
        Scale = 'Scale',
        HUD = 'HUD',
        Sounds = 'Sounds',
    }
        
    function Widgets.mainMenu:init()
        local categoryENUM = categoryENUM
        self.optionMenu = MenuSystem
        self.viewLocalRouteIndex = nil
    
        self.tooltips = {
            maxSpaceSpeed = {'Maximum space travel speed', 'Set to 0 for automatic detection', maxSpaceSpeed .. ' Default'},
            maxPitch = {'How steep to pitch in atmo in degrees', maxPitch .. ' Default'},
            maxRoll = {'How steep to roll in atmo in degrees', maxRoll .. ' Default'},
            wingStallAngle = {'Degrees from your trajectory your ship', 'stalls at, based on majority of airfoil', 'type used for lift (Ailerons 35,', 'Wings 50, Stabilizers 70)', wingStallAngle .. ' Default'},
            hoverHeight = {'Hover height in meters', hoverHeight .. ' Default'},
            throttleBurnProtection = {'Will take over throttle/brakes to prevent', 'burning in atmosphere. Use brakes or', 'change throttle to take manual control again.'},
            shieldManage = {'Automatic shield state and resistance control'},
            radarBoxes = {'Show radar contacts in the HUD'},
            radarWidget = {'Show the default radar widget'},
            slowFlat = {'levels the ship when','below 100km / hr and in atmo'},
            spaceCapableOverride = {'rarely used, only if engines are angled', 'in a way where space capability isnt', 'detected automatically correctly.'}
        }
        
        Config.defaultValues[configDatabankMap.menuKeyLegend] = self.optionMenu.config.legendVisible
        Config.defaultValues[configDatabankMap.controlsMenu] = self.optionMenu.config.controlsMenu
        Config.defaultValues[configDatabankMap.menuOtherArrows] = self.optionMenu.config.otherArrows
        Config.defaultValues[configDatabankMap.arRecticles] = self.optionMenu.config.arRecticles
        Config.defaultValues[configDatabankMap.arSafeBorder] = self.optionMenu.config.arSafeBorder
        EventSystem:register('ConfigDBChanged', self.applyConfig, self)
        self:applyConfig()
    
        --self.optionMenu.config.activeCategory = categoryENUM.Scale
        self.optionMenu.config.optionWidth = self.width - self.padding * 2
        self.optionMenu.config.optionHeight =  self.rowHeight
        self.optionMenu.config.optionMargin =  self.rowMargin
        self.optionMenu.config.headerHeight =  self.headerHeight
    
        -- Routes menu
        self.optionMenu:addCategory('Routes', categoryENUM.RouteList)
        self.optionMenu:addCategory('All Routes', categoryENUM.RouteListAll, categoryENUM.RouteList)
        self.optionMenu:addCategory('DB Routes', categoryENUM.RouteListDb, categoryENUM.RouteList)
        self.optionMenu:addCategory('Local Routes', categoryENUM.RouteListLocal, categoryENUM.RouteList)
        --self.optionMenu:addCategory('By Planet', categoryENUM.RouteListByPlanet, categoryENUM.RouteList)
    
        -- Autopilot Menu
        self.optionMenu:addCategory('Autopilot Controls', categoryENUM.Autopilot)
    
        -- Settings Menu
        self.optionMenu:addCategory('Settings', categoryENUM.Settings)
        self.optionMenu:addCategory('Autopilot Configuration', categoryENUM.AutopilotConfig, categoryENUM.Settings)
        self.optionMenu:addCategory('Databanks', categoryENUM.Databanks, categoryENUM.Settings)
        self.optionMenu:addCategory('Visual', categoryENUM.HUD, categoryENUM.Settings)
        self.optionMenu:addCategory('Scale', categoryENUM.Scale, categoryENUM.HUD, { getValue = { func = function() return (Config:getValue(configDatabankMap.hudScale) * 100) .. '%' end }, input = { func = setConfigInput, arg = configDatabankMap.hudScale, filter = function(input) return utils.clamp(tonumber(input), 30, 300) / 100 end } } )
    
        self.optionMenu:addCategory('Config DB', categoryENUM.DatabanksConfig, categoryENUM.Databanks, { getValue = { func = getActiveDbName, arg = 'config' } })
        self.optionMenu:addCategory('Route DB', categoryENUM.DatabanksRoute, categoryENUM.Databanks, { getValue = { func = getActiveDbName, arg = 'routes' } })
        --self.optionMenu:addCategory('USB DB', categoryENUM.DatabanksUSB, categoryENUM.Databanks)
    
        self.optionMenu:addOption('Toggle on/off', categoryENUM.Autopilot, { main = { func = AutoPilot.toggleState }, getValue = { func = function() return AutoPilot.enabled end } })
        self.optionMenu:addOption('New Route', categoryENUM.RouteList, { main = { func = newRoute } })
    
        self.optionMenu:addCategory('Route', categoryENUM.EditRoute, categoryENUM.EditRoute, { back = { func = unEditRoute, arg = i } }, true)
        self.optionMenu:addOption('Name', categoryENUM.EditRoute, { input = { func = editRouteName }, getValue = { func = getEditRouteName } }, true)
        self.optionMenu:addOption('Add Current Position', categoryENUM.EditRoute, { main = { func = addCurrentPos } }, true)
        self.optionMenu:addOption('Add ::Pos Location', categoryENUM.EditRoute, { input = { func = addCustomPos } }, true)
        self.optionMenu:addCategory('Local Route', categoryENUM.ViewRoute, categoryENUM.ViewRoute, { back = { func = closeViewRoute } }, true)

        for i = 0, 27 do
            local multiplier = i + 3
            local scaleStr = (multiplier * 10) .. '%'
            self.optionMenu:addOption(scaleStr, categoryENUM.Scale, {
                getActive = { func = function(option, multiplier) return Config:getValue(configDatabankMap.hudScale) == multiplier end, arg = multiplier / 10 },
                main = { func = setConfig, arg = { key = configDatabankMap.hudScale, value = multiplier / 10 } }
            })
        end
        EventSystem:register('ConfigChange' .. configDatabankMap.hudScale, HUD.updateScale)
        EventSystem:register('RoutesUpdated', self.updateRoutes, self)

        self.optionMenu:addOption('Unit Widget', categoryENUM.HUD, { main = { func = function() HUD.toggleUnitWidget() end }, getValue = { func = function() return HUD.Config.unitWidgetVisible end } })
        if #links.radars > 0 then
            self.optionMenu:addOption('Radar Boxes', categoryENUM.HUD, { main = { func = function() Radar.toggleBoxes() end }, getValue = { func = function() return Radar.boxesVisible == true end }, tooltip = self.tooltips.radarBoxes })
            self.optionMenu:addOption('Radar Widget', categoryENUM.HUD, { main = { func = function() Radar.toggleWidget() end }, getValue = { func = function() return Radar.widgetId ~= nil end }, tooltip = self.tooltips.radarWidget })
        end
        self.optionMenu:addOption('Menu Action Legend', categoryENUM.HUD, { main = { func = function() self.optionMenu:toggleLegend() end }, getValue = { func = function() return self.optionMenu.config.legendVisible end } })
        self.optionMenu:addOption('Controls Help Menu', categoryENUM.HUD, { main = { func = function() self.optionMenu:toggleControlsMenu() end }, getValue = { func = function() return self.optionMenu.config.controlsMenu end } })
        self.optionMenu:addOption('Alternate Arrow Keys', categoryENUM.HUD, { main = { func = function() self.optionMenu:toggleArrows() end }, getValue = { func = function() return self.optionMenu.config.otherArrows end } })
        self.optionMenu:addOption('Augmented Recticles', categoryENUM.HUD, { main = { func = function() self.optionMenu:toggleRecticles() end }, getValue = { func = function() return self.optionMenu.config.arRecticles end } })
        self.optionMenu:addOption('Safe Zone Border', categoryENUM.HUD, { main = { func = function() self.optionMenu:toggleSZBorder() end }, getValue = { func = function() return self.optionMenu.config.arSafeBorder end } })
    
        local audioPath = 'MyDocuments/NQ/DualUniverse/audio/'
        self.optionMenu:addCategory('Sounds', categoryENUM.Sounds, categoryENUM.Settings)
        self.optionMenu:addOption('Enabled', categoryENUM.Sounds, { main = { func = function() SoundSystem.enabled = not SoundSystem.enabled Config:setValue(configDatabankMap.soundEnabled, SoundSystem.enabled, true) end }, getValue = { func = function() return SoundSystem.enabled end } })
        self.optionMenu:addOption('Startup', categoryENUM.Sounds, { main = { func = function() SoundSystem:toggleGroup(SoundGroup.startup) end }, getValue = { func = function() return SoundSystem.disabledGroups[SoundGroup.startup] == nil end }, alt = { func = function() SoundSystem:playSound(SoundFiles.startup, true) end, text = 'Preview' }, tooltip = audioPath .. SoundFiles.startup.file })
        self.optionMenu:addOption('Autopilot on', categoryENUM.Sounds, { main = { func = function() SoundSystem:toggleGroup(SoundGroup.autopilotEnabled) end }, getValue = { func = function() return SoundSystem.disabledGroups[SoundGroup.autopilotEnabled] == nil end }, alt = { func = function() SoundSystem:playSound(SoundFiles.autopilotEnabled, true) end, text = 'Preview' }, tooltip = audioPath .. SoundFiles.autopilotEnabled.file })
        self.optionMenu:addOption('Autopilot off', categoryENUM.Sounds, { main = { func = function() SoundSystem:toggleGroup(SoundGroup.autopilotDisabled) end }, getValue = { func = function() return SoundSystem.disabledGroups[SoundGroup.autopilotDisabled] == nil end }, alt = { func = function() SoundSystem:playSound(SoundFiles.autopilotDisabled, true) end, text = 'Preview' }, tooltip = audioPath .. SoundFiles.autopilotDisabled.file })
        self.optionMenu:addOption('Destination reached', categoryENUM.Sounds, { main = { func = function() SoundSystem:toggleGroup(SoundGroup.destinationReached) end }, getValue = { func = function() return SoundSystem.disabledGroups[SoundGroup.destinationReached] == nil end }, alt = { func = function() SoundSystem:playSound(SoundFiles.destinationReached, true) end, text = 'Preview' }, tooltip = audioPath .. SoundFiles.destinationReached.file })
        self.optionMenu:addOption('Waypoint reached', categoryENUM.Sounds, { main = { func = function() SoundSystem:toggleGroup(SoundGroup.waypointReached) end }, getValue = { func = function() return SoundSystem.disabledGroups[SoundGroup.waypointReached] == nil end }, alt = { func = function() SoundSystem:playSound(SoundFiles.waypointReached, true) end, text = 'Preview' }, tooltip = audioPath .. SoundFiles.waypointReached.file })
        self.optionMenu:addOption('Menu select', categoryENUM.Sounds, { main = { func = function() SoundSystem:toggleGroup(SoundGroup.menuSelect) end }, getValue = { func = function() return SoundSystem.disabledGroups[SoundGroup.menuSelect] == nil end }, alt = { func = function() SoundSystem:playSound(SoundFiles.menuSelect, true) end, text = 'Preview' }, tooltip = audioPath .. SoundFiles.menuSelect.file })
        self.optionMenu:addOption('Menu back', categoryENUM.Sounds, { main = { func = function() SoundSystem:toggleGroup(SoundGroup.menuBack) end }, getValue = { func = function() return SoundSystem.disabledGroups[SoundGroup.menuBack] == nil end }, alt = { func = function() SoundSystem:playSound(SoundFiles.menuBack, true) end, text = 'Preview' }, tooltip = audioPath .. SoundFiles.menuBack.file })
        self.optionMenu:addOption('Menu up/down', categoryENUM.Sounds, { main = { func = function() SoundSystem:toggleGroup(SoundGroup.menuUpdown) end }, getValue = { func = function() return SoundSystem.disabledGroups[SoundGroup.menuUpdown] == nil end }, alt = { func = function() SoundSystem:playSound(SoundFiles.menuUpdown, true) end, text = 'Preview' }, tooltip = audioPath .. SoundFiles.menuUpdown.file })
        
        self.optionMenu:addOption('Max Space Speed', categoryENUM.AutopilotConfig, { input = { func = function(text) Config:setValue(configDatabankMap.maxSpaceSpeed, tonumber(text), true) AutoPilot:applyConfig() end }, getValue = { func = function() return AutoPilot.userConfig.maxSpaceSpeed end }, tooltip = self.tooltips.maxSpaceSpeed })
        self.optionMenu:addOption('Max Pitch', categoryENUM.AutopilotConfig, { input = { func = function(text) Config:setValue(configDatabankMap.maxPitch, tonumber(text), true) AutoPilot:applyConfig() end }, getValue = { func = function() return AutoPilot.userConfig.maxPitch end }, tooltip = self.tooltips.maxPitch })
        self.optionMenu:addOption('Max Roll', categoryENUM.AutopilotConfig, { input = { func = function(text) Config:setValue(configDatabankMap.maxRoll, tonumber(text), true) AutoPilot:applyConfig() end }, getValue = { func = function() return AutoPilot.userConfig.maxRoll end }, tooltip = self.tooltips.maxRoll })
        self.optionMenu:addOption('Wing Stall Angle', categoryENUM.AutopilotConfig, { input = { func = function(text) Config:setValue(configDatabankMap.wingStallAngle, tonumber(text), true) AutoPilot:applyConfig() end }, getValue = { func = function() return AutoPilot.userConfig.wingStallAngle end }, tooltip = self.tooltips.wingStallAngle })
        self.optionMenu:addOption('Hover Height', categoryENUM.AutopilotConfig, { input = { func = function(text) Config:setValue(configDatabankMap.hoverHeight, tonumber(text), true) AutoPilot:applyConfig() end }, getValue = { func = function() return AutoPilot.userConfig.hoverHeight end }, tooltip = self.tooltips.hoverHeight })
        self.optionMenu:addOption('Shield Management', categoryENUM.AutopilotConfig, { main = { func = AutoPilot.toggleShieldManage }, getValue = { func = function() return AutoPilot.userConfig.shieldManage end }, tooltip = self.tooltips.shieldManage })
        self.optionMenu:addOption('Burn Protection', categoryENUM.AutopilotConfig, { main = { func = AutoPilot.toggleThrottleBurnProtection }, getValue = { func = function() return AutoPilot.userConfig.throttleBurnProtection end }, tooltip = self.tooltips.throttleBurnProtection })
        self.optionMenu:addOption('Slow Flat', categoryENUM.AutopilotConfig, { main = { func = AutoPilot.toggleSlowFlat }, getValue = { func = function() return AutoPilot.userConfig.slowFlat end }, tooltip = self.tooltips.slowFlat })
        self.optionMenu:addOption('Space Capable Override', categoryENUM.AutopilotConfig, { main = { func = AutoPilot.toggleSpaceCapableOverride }, getValue = { func = function() return AutoPilot.userConfig.spaceCapableOverride end },tooltip = self.tooltips.spaceCapableOverride })
        
        -- Overriding menuSystem onClose
        self.optionMenu.onClose = function(self)
            HUD.Config.mainMenuVisible = false
        end
    
        self:updateDatabanks()
        self:updateRoutes()
    end
    
    function Widgets.mainMenu:applyConfig()
        self.optionMenu.config.legendVisible = Config:getValue(configDatabankMap.menuKeyLegend)
        self.optionMenu.config.controlsMenu = Config:getValue(configDatabankMap.controlsMenu)
        self.optionMenu.config.otherArrows = Config:getValue(configDatabankMap.menuOtherArrows)
        self.optionMenu.config.arRecticles = Config:getValue(configDatabankMap.arRecticles)
        self.optionMenu.config.arSafeBorder = Config:getValue(configDatabankMap.arSafeBorder)
    end
    
    function Widgets.mainMenu:update()
        self.optionMenu:updateInputs()
    end
    
    function Widgets.mainMenu:build()
        local rendered = ''
    
        local screenWidth = HUD.screenWidth
        local screenHeight = HUD.screenHeight
        local padding = self.padding * HUD.Config.scaleMultiplier
        -- Head
        rendered = rendered .. '<style>' .. HUD.staticCSS.menuCss .. '></style>'
    
        -- Choose one to determine scaling type
        rendered = rendered .. '<svg style="position:absolute;top:' .. padding .. ';left:' .. padding .. ';" height="100vh" viewBox="0 0 '..screenWidth..' '..screenHeight..'" preserveAspectRatio="xMidYMid" overflow="visible" xmlns="http://www.w3.org/2000/svg">\n'
        
        rendered = rendered .. '<defs>' .. HUD.staticCSS.gradientDefs .. '</defs>'
        rendered = rendered .. '<g class="mainMenu">' .. self.optionMenu:render() .. '</g>'
        rendered = rendered .. '</svg>'
        
        -- Update the widget row count to match the menu row count
        self.rowCount = self.optionMenu.rowCount
        return rendered
    end
    
    function Widgets.mainMenu:updateDatabanks()
        self.optionMenu:clearCategory(categoryENUM.DatabanksConfig)
        self.optionMenu:clearCategory(categoryENUM.DatabanksRoute)
        self.optionMenu:clearCategory(categoryENUM.DatabanksUSB)
        for i, databank in ipairs(links.databanks) do
            self.optionMenu:addOption(databank.name, categoryENUM.DatabanksConfig, {
                main = { func = selectDatabank, arg = { type = 'config', databank = databank } },
                getActive = { func = function(option, databank) return Config.databank == databank end, arg = databank },
            })
            self.optionMenu:addOption(databank.name, categoryENUM.DatabanksRoute, {
                main = { func = selectDatabank, arg = { type = 'route', databank = databank } },
                getActive = { func = function(option, databank) return RouteDatabase.databank == databank end, arg = databank },
            })
            self.optionMenu:addOption(databank.name, categoryENUM.DatabanksUSB, {
                main = { func = selectDatabank, arg = { type = 'usb', databank = databank } }
            })
        end
    end
    
    function Widgets.mainMenu:onEditedRouteChanged()
        -- Clear the current point menu options
        self.optionMenu:clearCategory(categoryENUM.EditRoute)

        -- Guard clauses
        local invalidRoute = RouteDatabase.routes[RouteDatabase.currentEditId] == nil
        local routeIsEmpty = #RouteDatabase.routes[RouteDatabase.currentEditId].points == 0
        if invalidRoute or routeIsEmpty then return end

        local editRouteId = RouteDatabase.currentEditId
        
        -- Add points from edited route to the option menu
        for i, point in pairs(RouteDatabase.routes[editRouteId].points) do
            local actions = {
                main = { func = setPointDestination, arg = i, text = 'Set Destination' },
                shift = { func = deletePoint, arg = i, text = 'Delete', hold = 2 },
                alt = { func = printPoint, arg = i, text = 'Print Coordinates' },
                altUpDown = { func = movePoint, arg = i, text = 'Change point order' },
                input = { func = editPointName, arg = i },
                getActive = { func = function(option, arg)
                    return AutoPilot.currentRouteSource == 'db'
                        and AutoPilot.currentRouteIndex == arg.routeIndex
                        and AutoPilot.currentPointIndex == arg.pointIndex
                end, arg = { routeIndex = editRouteId, pointIndex = i } },
            }
            self.optionMenu:addOption(point.name, categoryENUM.EditRoute, actions)
        end
    end

    function Widgets.mainMenu:onViewedLocalRouteChanged()
        self.optionMenu:clearCategory(categoryENUM.ViewRoute)

        local routeIndex = self.viewLocalRouteIndex
        if routeIndex == nil then return end

        local route = LocalRouteStore.routes[routeIndex]
        if route == nil or type(route.points) ~= 'table' then return end

        for pointIndex, point in ipairs(route.points) do
            local actions = {
                main = { func = setLocalRoutePointDestination, arg = { routeIndex = routeIndex, pointIndex = pointIndex }, text = 'Set Destination' },
                alt = { func = printLocalPoint, arg = { routeIndex = routeIndex, pointIndex = pointIndex }, text = 'Print Coordinates' },
                getActive = { func = function(option, arg)
                    return AutoPilot.currentRouteSource == 'local'
                        and AutoPilot.currentRouteIndex == arg.routeIndex
                        and AutoPilot.currentPointIndex == arg.pointIndex
                end, arg = { routeIndex = routeIndex, pointIndex = pointIndex } },
            }
            self.optionMenu:addOption(point.name, categoryENUM.ViewRoute, actions)
        end
    end
    
    function Widgets.mainMenu:updateRoutes()
        local categories = categoryENUM
        self.optionMenu:clearCategory(categories.RouteListAll)
        self.optionMenu:clearCategory(categories.RouteListDb)
        self.optionMenu:clearCategory(categories.RouteListLocal)

        local function formatPointCount(count)
            if count == 0 then return '-' end
            return count
        end

        local function buildRouteActions(source, index, pointCount)
            local actions = {
                main = { func = source == 'local' and setLocalRouteDestination or setRouteDestination, arg = index, text = 'Set Destination' },
                getValue = '( ' .. formatPointCount(pointCount) .. ' )',
                getActive = { func = function(option, arg) return AutoPilot.currentRouteSource == arg.source and AutoPilot.currentRouteIndex == arg.index end, arg = { source = source, index = index } },
            }
            if source == 'db' then
                actions.shift = { func = deleteRoute, arg = index, text = 'Delete', hold = 2 }
                actions.alt = { func = editRoute, arg = index, text = 'Open' }
            elseif source == 'local' then
                actions.alt = { func = viewRoute, arg = index, text = 'View' }
            end
            return actions
        end

        local function addRouteOption(name, source, index, pointCount)
            local actions = buildRouteActions(source, index, pointCount)
            if source == 'db' then
                self.optionMenu:addOption(name, categories.RouteListDb, actions)
            else
                self.optionMenu:addOption(name, categories.RouteListLocal, actions)
            end

            local labelPrefix = source == 'local' and '[Local] ' or '[DB] '
            local combinedActions = buildRouteActions(source, index, pointCount)
            self.optionMenu:addOption(labelPrefix .. name, categories.RouteListAll, combinedActions)
        end

        for i, route in ipairs(RouteDatabase.routes) do
            local pointCount = RouteDatabase:getRoutePointCount(i)
            addRouteOption(route.name, 'db', i, pointCount)
        end

        for i, route in ipairs(LocalRouteStore.routes) do
            local pointCount = LocalRouteStore:getRoutePointCount(i)
            addRouteOption(route.name, 'local', i, pointCount)
        end
    end

    --include('src\\hud\\widgets\\radarContacts.lua')

    --##################################################
    --include('src\\hud\\widgets\\warpInfo.lua')
    --##################################################
    Widgets.warpInfo = Widget:new {
        class = 'warpInfo',
        WarpData = WarpData
    }
    function Widgets.warpInfo:build()
        self.WarpData = WarpData
        local tColor = 'ivory'
        if self.WarpData.warpStatus ~= 'Ready' then
            tColor = 'orangered'
        else
            tColor = 'springgreen'
        end
    
        local strings = {}
        strings[#strings+1] = 'WARP DRIVE INFO'
        strings[#strings+1] = 'Status : <span style="color: ' .. tColor .. ';">' .. self.WarpData.warpStatus .. '</span>'
        strings[#strings+1] = 'Distance : ' .. printDistance(self.WarpData.warpDistance, true)
        strings[#strings+1] = 'Destination : ' .. self.WarpData.warpDestination
        strings[#strings+1] = 'Cells Available : ' .. self.WarpData.warpCells
        strings[#strings+1] = 'Cells Needed : ' .. self.WarpData.warpCellsNeeded
        strings[#strings+1] = '<span style="color: ' .. tColor .. ';">ENGAGE WARP - ALT-J</span>'
        self.rowCount = #strings
        return table.concat(strings, '<br>')
    end
    --##################################################

    for i,widget in pairs(Widgets) do
        widget:init()
    end
end

-- Read config values from Config (databank-backed) and apply them to HUD state:
-- unitWidgetVisible, hudScale, colour palette values.
function HUD:applyConfig()
    self.Config.unitWidgetVisible = Config:getValue(configDatabankMap.unitWidgetVisible)
    self.Config.mainMenuVisible = Config:getValue(configDatabankMap.mainMenuVisible)
    --TODO Should this be used?
    --self.applyUnitWidget()
end

local hudIncrement = 0
function HUD.updateScale()
    hudIncrement = hudIncrement + 1
    HUD.screenWidth = DUSystem.getScreenWidth()
    HUD.screenHeight = DUSystem.getScreenHeight()
    local newScaleMultiplier = HUD.screenHeight / 1080 * Config:getValue(configDatabankMap.hudScale)
    local newNativeScaleMultiplier = HUD.screenHeight / 1080
    if newScaleMultiplier ~= nil and HUD.Config.scaleMultiplier ~= newScaleMultiplier then
        HUD.Config.scaleMultiplier = newScaleMultiplier
        HUD.Config.nativeScaleMultiplier = newNativeScaleMultiplier
        HUD.refreshStaticCss()
    elseif hudIncrement > 333 then
        -- Just in case the screen size changes and the scale multiplier is the same, refresh every once in a while
        hudIncrement = 0
        HUD.refreshStaticCss()
    end
end
---Assemble the full HUD SVG for this tick.
---Calls updateScale(), then renders each visible panel (AP status bar,
---speed/altitude indicators, route panel, menu overlays) into a string.
function HUD.update()
    HUD.updateScale()
    local rendered = '';
    local globals = globals;
    if AutoPilot.enabled then 
        NotifWarn,NotifInfo=nil,nil
    end

    if HUD.Config.instructionsMenuVisible then
        rendered = rendered .. HUD.instructionsMenu()
    else
        rendered = rendered .. HUD.constructDebug()
        --TODO Add this?
    
        local widgets = {}
    
        if globals.debug then
            table.insert(widgets, Widgets.debugInfo)
            Widgets.debugInfo.anchor = anchorENUM.topLeft
        end

        if  MenuSystem.config.controlsMenu then
            table.insert(widgets, Widgets.controls)
            Widgets.controls.anchor = anchorENUM.topLeft
            Widgets.controls.width = 180
        end

        if HUD.Config.mainMenuVisible then
            table.insert(widgets, Widgets.mainMenu)
        end
        --[[
        table.insert(widgets, Widgets.fuelInfo)
        Widgets.fuelInfo.anchor = anchorENUM.topLeft
        Widgets.fuelInfo.width = 220
        table.insert(widgets, Widgets.infos)
        Widgets.infos.width = 150
        Widgets.infos.anchor = anchorENUM.topLeft
        table.insert(widgets, Widgets.core)
        Widgets.core.anchor = anchorENUM.top
        Widgets.core.width = 800
        ]]
        -- TGS Commented out because moved to main script
        -- if links.antigrav then
        --     table.insert(widgets, Widgets.aggInfo)
        --     Widgets.aggInfo.anchor = anchorENUM.topLeft
        --     Widgets.aggInfo.width = 150
        -- end
        -- if links.warpdrive ~= nil then
        --     table.insert(widgets, Widgets.warpInfo)
        --     Widgets.warpInfo.anchor = anchorENUM.topLeft
        --     Widgets.warpInfo.width = 180
        -- end
        --[[ FIXME add radar?
        if #Radar.radarDynamic > 0 then
            globals.radarD = true
        else
            globals.radarD = false
        end
        if #Radar.radarStatic > 0 then
            globals.radarSt = true
        else
            globals.radarSt = false
        end
        if #Radar.radarAbandoned > 0 then
            globals.radarA = true
        else
            globals.radarA = false
        end
        if #Radar.radarAlien > 0 then
            globals.radarAl = true
        else
            globals.radarAl = false
        end
        if #Radar.radarSpace > 0 then
            globals.radarSp = true
        else
            globals.radarSp = false
        end
        if #Radar.radarFriend > 0 then
            globals.radarF = true
        else
            globals.radarF = false
        end
        if Radar.radar ~= nil and Radar.boxesVisible then
            if globals.radarA then
            table.insert(widgets, Widgets.radarAbandoned)
            end
            if globals.radarSt then
            table.insert(widgets, Widgets.radarStatic)
            end
            if globals.radarD == true then
            table.insert(widgets, Widgets.radarDynamic)
            end
            if globals.radarF then
            table.insert(widgets, Widgets.radarFriend)
            end
            if globals.radarAl then
            table.insert(widgets, Widgets.radarAlien)
            end
            if globals.radarSp then
            table.insert(widgets, Widgets.radarSpace)
            end
            table.insert(widgets, Widgets.radarThreat)
        end
        ]]
        -- Widget rendering, should probably be somewhere else but eh
        local sizeString = 'width:' .. HUD.screenWidth .. 'px; height:' .. HUD.screenHeight .. 'px;'
         
        -- This is the box that contains the menu widgets
        rendered = rendered .. '<div style="position:absolute; top:0; left:0; ' .. sizeString .. '">'
        local anchorUsedWidth = {}
        local anchorMaxWidth = {}
        for i, widget in ipairs(widgets) do
            if anchorMaxWidth[widget.anchor] == nil then anchorMaxWidth[widget.anchor] = 0 end
            if anchorMaxWidth[widget.anchor] > 0 then anchorMaxWidth[widget.anchor] = anchorMaxWidth[widget.anchor] + widget.margin end
            anchorMaxWidth[widget.anchor] = anchorMaxWidth[widget.anchor] + widget.width
        end
        for i, widget in ipairs(widgets) do
            if widget.update ~= nil then widget:update() end
            if anchorUsedWidth[widget.anchor] == nil then anchorUsedWidth[widget.anchor] = 0 end
            rendered = rendered .. widget:render(anchorUsedWidth[widget.anchor], anchorMaxWidth[widget.anchor])
            anchorUsedWidth[widget.anchor] = anchorUsedWidth[widget.anchor] + widget.width + widget.margin
        end
    
        rendered = rendered .. '</div>'

    end

    --system.setScreen(rendered)
    --return ''
    --if screen then screen.setHTML(rendered) end
    --print(rendered)
    return rendered
end

function HUD.toggleMainMenu(state)
    if state == nil then state = not HUD.Config.mainMenuVisible end
    HUD.Config.mainMenuVisible = state
    Config:setValue(configDatabankMap.mainMenuVisible, HUD.Config.mainMenuVisible, true)
end

-- Show or hide the NEXUS unit widget (the small always-visible status bar).
-- state=nil toggles current value; state=true/false forces.
function HUD.toggleUnitWidget(state)
    if state == nil then state = not HUD.Config.unitWidgetVisible end
    HUD.Config.unitWidgetVisible = state
    Config:setValue(configDatabankMap.unitWidgetVisible, HUD.Config.unitWidgetVisible, true)
    HUD.applyUnitWidget()
end

-- Push the unit widget visibility state to the DU engine by calling
-- unit.show() or unit.hide() as appropriate.
function HUD.applyUnitWidget()
    if HUD.Config.unitWidgetVisible then
        unit.showWidget()
    else
        unit.hideWidget()
    end
end

--include('src\\hud\\debug.lua')
--include('src\\hud\\widget.lua')
--include('src\\hud\\menuSystem.lua')
--include('src\\hud\\mainMenuActions.lua')
--include('src\\hud\\instructions_menu.lua')
--include('src\\hud\\static_svg.lua')
--include('src\\hud\\static_css.lua')
--include('src\\hud\\dynamic_svg.lua')

--##################################################
--src\\hud\\debug.lua
--##################################################
function HUD.constructDebug()
    local gCache = globals
    local autoPilot = AutoPilot
    local tankData = tankData
    local constructData = constructData
    local WarpData = WarpData
    local bDist = constructData.brakes.distance
    local cPitch = utils.round(constructData.rpy.pitch)
    local textSize = 1
    --updateTanksCo()
    if constructData.altitude > 100000 then
        gCache.showAltitude = false
    else
        gCache.showAltitude = true
    end

    local conSpd = 0
    local maxSpd = 0
    local maxThrottle = 100
    local curThrottle = utils.round(unit.getThrottle())
    local maxAlt = 0
    local curAlt = 0

    local html = {}
    --html[#html+1] = [[<div class="speedBar" style="transform:translate(50vw,50vh)">]]..HUD.dynamicSVG.speedBar..[[</div>]]
    --html[#html+1] = [[<div class="throttleBar" style="transform:translate(50vw,50vh)">]]..HUD.dynamicSVG.throttleBar..[[</div>]]
 
    if gCache.showAltitude then
        local planetStr = ''
        local bDist = utils.round(constructData.brakes.distance*1.1)
        local bColor = 'ivory'
        if constructData.body.hasAtmosphere then
            local atmoColDist = utils.round(vector.dist(constructData.body.center,constructData.constructPosition)-(constructData.body.atmoRadius))
            planetStr = [[Atmo Dist = ]]..printDistance(atmoColDist, true)..[[<br>]]
            if bDist > atmoColDist and atmoColDist > 0 then
                bColor = 'orangered'
            end
        else
            local moonColDist = utils.round(vector.dist(constructData.body.center,constructData.constructPosition)-(constructData.body.radius*1.05))
            planetStr = [[Surf Dist ~ ]]..printDistance(moonColDist, true)..[[<br>]]
            if bDist > moonColDist and moonColDist > 0 then
                bColor = 'orangered'
            end
        end
        --html[#html+1] = [[<div class="altBar" style="transform:translate(50vw,50vh)">]]..HUD.dynamicSVG.altitudeBar..[[</div>]]
        html[#html+1] = [[<div class="atmoAlert" style="font-size: ]]..textSize..[[vh; color: ivory; text-shadow: 0.2vh 0.2vh 1vh black;">Brake Dist = <span style="color: ]]..bColor..[[;">]]..printDistance(bDist, true)..[[<br></span>]]..planetStr..[[</div>]]
        --Est Time = ]]..estimatedTime..[[<br>
    end
    --html[#html+1] = [[<div class="atmoAlert" style="transform:translate(27vw,1vh); font-size: ]]..textSize..[[vh; color: ivory; text-align: right; text-shadow: 0.2vh 0.2vh 1vh black;">Vertical Speed: ]]..(utils.round(constructData.vertSpeed*3.6))..[[</div>]]
    
    -- Calculate estimated time
    local estimatedTime, nextTime = timeToApDest()
    if estimatedTime then
        local nextText = ''
        if nextTime then
            nextText = [[<br>]]..nextTime
        end
        html[#html+1] = [[<div class="apInfo"">Travel Time ]]..estimatedTime..nextText..[[</div>]]
    end

    local hudOpen = P.Widget_HUD.w_open
    if autoPilot.enabled then
        -- Autopilot Notification
        if hudOpen then 
            NotifInfo = 'Autopilot'
        else
            html[#html+1] = [[<div class="apAlert" style="font-size: 2vh; color: ivory; text-align: center; text-shadow: 0.2vh 0.2vh 1vh black;">AUTOPILOT</div>]]
        end

        -- Brake Notification
        if inputs.brake > 0 then
            if hudOpen then 
                brakeInput = 1
            else
                html[#html+1] = [[<div class="brakeAlert" style="font-size: 2vh; color: orangered; text-align: center; text-shadow: 0.2vh 0.2vh 1vh black;">BRAKE</div>]]
            end
        else
            brakeInput = 0
        end


        local collisionStatus = false
        if gCache.collision ~= nil then    
            --local bDist2 = utils.round(bDist*1.2)
            --local vSpeed = constructData.vertSpeed*3.6
            --local vRatio = (math.abs(vSpeed))/(constructData.constructSpeed*3.6)
        
            local brakePowReduced = (LastMaxBrakeInSpace or 0) / math.max(coreMass or 1, 1)*0.8
            local brakeMargin, brakeDetails = brakeDist2Body(gCache.collision, nil, constructData.constructPosition, constructData.worldVelocityDirection, constructData.constructSpeed, constructData.burnSpeed, brakePowReduced)
            brakeMargin = brakeMargin==brakeMargin and brakeMargin
            -- p("brakeMargin: "..tostring(brakeMargin).." "..
            -- (brakeDetails.totalDistance and brakeDetails.totalDistance~=0 and " totalDist: "..tostring(brakeDetails.totalDistance) or " ")..
            -- (brakeDetails.brakeDistance and brakeDetails.brakeDistance~=0 and " brakeDist: "..tostring(brakeDetails.brakeDistance) or " ")..
            -- (brakeDetails.iterations and brakeDetails.iterations~=0 and " iterations: "..tostring(brakeDetails.iterations) or " ")..
            -- (brakeDetails.hitSphereEarly and " hitSphereEarly: "..tostring(brakeDetails.hitSphereEarly) or " ")
            -- )

            if gCache.collision.hasAtmosphere then
                -- local atmoColDist2 = utils.round(vector.dist(constructData.body.center,constructData.constructPosition)-(gCache.collision.atmoRadius))
                local fasterThanBurnSpd = constructData.constructSpeed > constructData.burnSpeed
                if not inAtmo and brakeMargin and brakeMargin <= 0 and fasterThanBurnSpd then
                    collisionStatus = true
                end
            else
                -- local moonColDist = utils.round(vector.dist(constructData.body.center,constructData.constructPosition)-(gCache.collision.radius*1.1))
                if brakeMargin and brakeMargin <= 0 then
                    collisionStatus = true
                end
            end
            if collisionStatus then
                if hudOpen then 
                    NotifWarn = 'AP Collision!!'
                else
                    html[#html+1] = [[<div class="collision" style="font-size: 1.5vh; color: ivory; text-align: center; text-shadow: 0.2vh 0.2vh 1vh black;">
                    AP Collision!! : ]]..tostring(gCache.collision.name)..[[
                    </div>]]
                end
            end
            if autoPilot.userConfig.throttleBurnProtection then --Atmo throttle overspeed protection
                if not autoPilot.enabled and not autoPilot.landingMode and not gCache.orbitalHold then
                    if collisionStatus then
                        gCache.safetyThrottle = true
                        if controlMode() == 'cruise' then
                            swapControl()
                        end
                        if cPitch < 5 then
                            NAV.axisCommandManager:setThrottleCommand(axisCommandId.longitudinal, 0)
                        end
                    end
                    if gCache.safetyThrottle == true then
                        if collisionStatus then
                            gCache.collisionBrake = true
                            brakeCtrl = 30
                            inputs.brake = 1
                        end
                    end
                end
            end
        end
        if not collisionStatus and gCache.collisionBrake then
            brakeCtrl = 31
            gCache.collisionBrake = false
            if not gCache.brakeState then
                inputs.brake = 0
            end
        end
    end

    if autoPilot.landingMode then
        if hudOpen then 
            --Already managed from main script
        else
            html[#html+1] = [[<div class="apAlert" style="font-size: 2vh; color: ivory; text-align: center; text-shadow: 0.2vh 0.2vh 1vh black;">LANDING MODE</div>]]
        end
    end
    if gCache.safetyThrottle then
        if hudOpen then 
            --no need to notify about burn protection
        else
            --html[#html+1] = [[<div class="apAlert" style="font-size: 2vh; color: ivory; text-align: center; text-shadow: 0.2vh 0.2vh 1vh black;">BURN PROTECTION</div>]]
        end
    end
    
    html[#html+1] = '<style>' .. HUD.staticCSS.css .. '></style>'

    ---Project a world position to screen coordinates.
    ---@param pos vec3|table World position to project.
    ---@param asPixels boolean|nil If true, returns pixel coordinates (0-width, 0-height). If false/nil, returns ratio (0-1).
    ---@return table {x, y, depth} Projected point. x,y are screen coords/ratio. depth is distance to camera plane.
    local function getPointOnScreen(pos, asPixels)
        local function zero()
            return {0, 0, 0}
        end
        if pos == nil then
            return zero()
        end

        local width = DUSystem.getScreenWidth()
        local height = DUSystem.getScreenHeight()
        if not width or not height or width == 0 or height == 0 then
            return zero()
        end

        local vFov = DUSystem.getCameraVerticalFov()
        local aspectRatio = height / width
        local tanFov = 1.0 / math.tan(math.rad(vFov) * 0.5)
        local af = aspectRatio * tanFov

        local near = 0.1
        local far = 100000000.0
        local field = -far / (far - near)
        local nq = near * field

        local camWP = DUSystem.getCameraWorldPos()
        local camWF = DUSystem.getCameraWorldForward()
        local camWR = DUSystem.getCameraWorldRight()
        local camWU = DUSystem.getCameraWorldUp()
        if not (camWP and camWF and camWR and camWU) then
            return zero()
        end
        local camWPx, camWPy, camWPz = camWP[1], camWP[2], camWP[3]
        local camWFx, camWFy, camWFz = camWF[1], camWF[2], camWF[3]
        local camWRx, camWRy, camWRz = camWR[1], camWR[2], camWR[3]
        local camWUx, camWUy, camWUz = camWU[1], camWU[2], camWU[3]

        local posX, posY, posZ
        if type(pos) == 'table' then
            if type(pos.unpack) == 'function' then
                local ok, x, y, z = pcall(pos.unpack, pos)
                if ok then
                    posX, posY, posZ = x, y, z
                end
            end
            posX = posX or pos.x or pos[1]
            posY = posY or pos.y or pos[2]
            posZ = posZ or pos.z or pos[3]
        end
        if not (posX and posY and posZ) then
            return zero()
        end

        local function projection2D(pointX, pointY, pointZ)
            pointX = pointX - camWPx
            pointY = pointY - camWPy
            pointZ = pointZ - camWPz
            local vx = pointX * camWRx + pointY * camWRy + pointZ * camWRz
            local vy = pointX * camWFx + pointY * camWFy + pointZ * camWFz
            local vz = pointX * camWUx + pointY * camWUy + pointZ * camWUz
            if not vy or math.abs(vy) < 1e-6 then
                return nil
            end
            local sx = (af * vx) / vy
            local sy = (-tanFov * vz) / vy

            -- Handle points behind the camera
            if vy < 0 then
                sx = -sx
                sy = -sy
                local mag = math.sqrt(sx*sx + sy*sy)
                if mag < 1e-6 then
                    -- Directly behind: force to bottom edge
                    sy = 10 
                    sx = 0
                else
                    -- Push to outside of screen (NDC > 1)
                    local scale = 10 / mag
                    sx = sx * scale
                    sy = sy * scale
                end
            end

            local sz = (-field * vy + nq) / vy
            local sPX = (sx + 1) * width * 0.5
            local sPY = (sy + 1) * height * 0.5
            local dist = sqrt(pointX * pointX + pointY * pointY + pointZ * pointZ)
            return sPX, sPY, sz, dist
        end

        local px, py, depth = projection2D(posX, posY, posZ)
        if not px or not py then
            return zero()
        end

        local ratioX = px / width
        local ratioY = py / height
        local resultX = asPixels and px or ratioX
        local resultY = asPixels and py or ratioY
        return {resultX or 0, resultY or 0, depth or 0}
    end
    
    ---Clamp a projected point onto the visible portion of the screen.
    ---@param point table|nil Result from getPointOnScreen (ratio preferred).
    ---@param inset number|nil Optional inset ratio (0-0.5) that shrinks the usable viewport.
    ---@param roundedCorners boolean|nil Optional flag to enable rounded corners (radius ~20% view height).
    ---@return table snappedPoint X/Y constrained between inset and 1-inset, depth passed through.
    local function snapOnScreen(point, inset, roundedCorners)
        local function zero()
            return {0, 0, 0}
        end
        if type(point) ~= 'table' then
            return zero()
        end

        inset = tonumber(inset) or 0
        if inset < 0 then inset = 0 end
        if inset > 0.5 then inset = 0.5 end

        local width = DUSystem.getScreenWidth()
        local height = DUSystem.getScreenHeight()
        
        -- Default to 1 if dimensions invalid
        local aspectRatio = 1
        if width and height and width > 0 and height > 0 then
            aspectRatio = width / height
        end

        -- Calculate half-dimensions of the safe area in Uniform Space (Height=1)
        -- The safe area is centered at (0,0) in this space.
        -- In ratio space, X is [0,1], Y is [0,1].
        -- In U-space, X is [-0.5*aspect, 0.5*aspect], Y is [-0.5, 0.5].
        -- We subtract 'inset' from all sides in U-space.
        local halfH = 0.5 - inset
        local halfW = (0.5 * aspectRatio) - inset
        
        -- Ensure positive dimensions
        if halfH < 0 then halfH = 0 end
        if halfW < 0 then halfW = 0 end

        local x = point[1] or point.x
        local y = point[2] or point.y
        local depth = point[3] or point.z or 0
        if x == nil or y == nil then
            return zero()
        end

        -- Vector from center in U-space
        local dx = (x - 0.5) * aspectRatio
        local dy = (y - 0.5)

        -- Corner Radius in U-space
        local R = 0
        if roundedCorners then
            R = 0.2 -- 20% of screen height
            -- Clamp radius to fit
            if R > halfW then R = halfW end
            if R > halfH then R = halfH end
        end

        -- Work in first quadrant
        local vx = math.abs(dx)
        local vy = math.abs(dy)

        -- Check if inside
        local isInside = false
        if vx <= halfW and vy <= halfH then
            if R > 0 then
                -- Check corner region
                local cx = halfW - R
                local cy = halfH - R
                if vx > cx and vy > cy then
                    if (vx - cx)^2 + (vy - cy)^2 <= R^2 then
                        isInside = true
                    end
                else
                    isInside = true
                end
            else
                isInside = true
            end
        end

        if isInside then
            return {x, y, depth}
        end

        -- Raycast to boundary
        local ix, iy
        
        if vx < 1e-6 then
            -- Vertical line
            ix = 0
            iy = halfH -- Always hits top/bottom since we are outside
        else
            local m = vy / vx
            
            -- Slopes to the start/end of the corner arc
            -- Corner center (cx, cy)
            local cx = halfW - R
            local cy = halfH - R
            
            -- Slope to (halfW, cy) -> The point where right edge meets corner start
            local m1 = cy / halfW
            -- Slope to (cx, halfH) -> The point where top edge meets corner start
            local m2 = halfH / cx
            
            if m <= m1 then
                -- Hits right edge
                ix = halfW
                iy = m * halfW
            elseif m >= m2 then
                -- Hits top edge
                iy = halfH
                ix = iy / m
            else
                -- Hits corner arc
                -- Ray: P = t * V. Circle: |P - C|^2 = R^2
                -- (t*vx - cx)^2 + (t*vy - cy)^2 = R^2
                -- A*t^2 + B*t + C = 0
                local A = vx*vx + vy*vy
                local B = -2 * (vx*cx + vy*cy)
                local C = cx*cx + cy*cy - R*R
                
                -- Solve quadratic
                local det = B*B - 4*A*C
                if det < 0 then det = 0 end -- Should not happen if we are aiming at corner
                local t = (-B + math.sqrt(det)) / (2*A)
                
                ix = t * vx
                iy = t * vy
            end
        end
        
        -- Restore signs and convert back to ratio space
        local finalX = (ix * (dx < 0 and -1 or 1)) / aspectRatio + 0.5
        local finalY = (iy * (dy < 0 and -1 or 1)) + 0.5
        
        return {finalX, finalY, depth}
    end


    local targetPoint = snapOnScreen(getPointOnScreen(autoPilot.target),0.010, true) -- Target
    --p("Target Point Screen Pos: "..tostring(round(targetPoint[1]))..", "..tostring(round(targetPoint[2]))..", "..tostring(round(targetPoint[3])))

    local reticle1 = getReticle(constructData.worldForward*constructData.constructSpeed)
    local point1 = library.getPointOnScreen(reticle1) -- Forward Vector
    local vector2 = vectorRotated(targetAngularVelocity,constructData.worldForward)
    local reticle2 = getReticle(vector2*10)
    local point2 = library.getPointOnScreen(reticle2) --ManeuverNode(AP/player Input... where its attempting to point the nose.) --Currently just the current TAV
    local reticle3 = getReticle(constructData.worldVelocityDirection*constructData.constructSpeed)
    local point3 = library.getPointOnScreen(reticle3) --Prograde
    local reticle4 = getReticle(-(constructData.worldVelocityDirection)*constructData.constructSpeed)
    local point4 = library.getPointOnScreen(reticle4) --ManeuverNode - predicted motion
    local vector5 = vectorRotated((circleNormal(autoPilot.target)),constructData.worldForward)
    local reticle5 = getReticle(vector5*10)
    local point5 = library.getPointOnScreen(reticle5) --Retrograde
    
    for _,Planet in pairs(cAtlas[systemId]) do
        local planetTrgt = library.getPointOnScreen(getXYZ(Planet.center))
        local scale = utils.clamp(utils.round((vector.dist(Planet.center,constructData.constructPosition))/200000),10,500)
        local scaleMap = (math.abs(utils.map(scale, 10, 500, 0.3, 2) - 2.4))
        local planetType = HUD.staticSVG.planetsIcon
        if constructData.body.name ~= Planet.name or (constructData.body.name ~= Planet.name and vector.dist(constructData.body.center, constructData.constructPosition) > 100000)  then
            if Planet.type == 'Planet' and (gCache.arMode == 'planets' or gCache.arMode == 'both') then
                planetType = HUD.staticSVG.planetsIcon
                html[#html+1] = [[<div class="planets" style="transform:translate(]]..(planetTrgt[1]*100)..[[vw,]]..(planetTrgt[2]*100)..[[vh) scale(]]..scaleMap..[[)">]]..planetType..[[</div>]]
                html[#html+1] = [[<div class="ptext" style="transform:translate(]]..(planetTrgt[1]*100)..[[vw,]]..(planetTrgt[2]*100)..[[vh); font-size: 1vhx; text-shadow: 4px 4px 5px maroon;">]]..tostring(Planet.name)..[[</div>]]
            elseif Planet.type == 'Moon' and (gCache.arMode == 'moons' or gCache.arMode == 'both') then
                planetType = HUD.staticSVG.moonsIcon
                html[#html+1] = [[<div class="planets" style="transform:translate(]]..(planetTrgt[1]*100)..[[vw,]]..(planetTrgt[2]*100)..[[vh) scale(]]..scaleMap..[[)">]]..planetType..[[</div>]]
                html[#html+1] = [[<div class="mtext" style="transform:translate(]]..(planetTrgt[1]*100)..[[vw,]]..(planetTrgt[2]*100)..[[vh); font-size: 1vh; text-shadow: 4px 4px 5px midnightblue;">]]..tostring(Planet.name)..[[</div>]]
            end
        end  
        --system.print(tostring(scale)..' scale')
        --system.print(tostring(scaleMap)..' Map')
    end

    -- Autopilot Target Point
    if autoPilot.enabled then 
        local targetRect = HUD.dynamicSVG.targetReticleActive
        html[#html+1] = [[<div class="retacleLarge" style="transform:translate(]]..(targetPoint[1]*100)..[[vw,]]..(targetPoint[2]*100)..[[vh)">]]..targetRect..[[</div>]]
    else
        local targetRect = HUD.dynamicSVG.targetReticle
        html[#html+1] = [[<div class="dot" style="transform:translate(]]..(targetPoint[1]*100)..[[vw,]]..(targetPoint[2]*100)..[[vh)">]]..targetRect..[[</div>]]
    end
    html[#html+1] = [[<div class="dottext" style="transform:translate(]]..(targetPoint[1]*100)..[[vw,]]..(targetPoint[2]*100)..[[vh)">]]..HUD.dynamicSVG.targetReticle2..[[</div>]]
    
    if MenuSystem.config.arRecticles then 
        html[#html+1] = [[<div class="dot" style="transform:translate(]]..(point1[1]*100)..[[vw,]]..(point1[2]*100)..[[vh)">]]..HUD.staticSVG.crosshair..[[</div>]]
        html[#html+1] = [[<div class="dot" style="transform:translate(]]..(point2[1]*100)..[[vw,]]..(point2[2]*100)..[[vh)">]]..HUD.staticSVG.maneuverNode..[[</div>]]
        html[#html+1] = [[<div class="dot" style="transform:translate(]]..(point3[1]*100)..[[vw,]]..(point3[2]*100)..[[vh)">]]..HUD.staticSVG.progradeReticle..[[</div>]]
        html[#html+1] = [[<div class="dot" style="transform:translate(]]..(point4[1]*100)..[[vw,]]..(point4[2]*100)..[[vh)">]]..HUD.staticSVG.retrogradeReticle..[[</div>]]
    end

    if MenuSystem.config.arSafeBorder then 
        local arBorder, borderDist = getSafeZoneBorder()
        local szBorder = snapOnScreen(getPointOnScreen(arBorder),0.010, true)
        html[#html+1] = [[<div class="dot" style="transform:translate(]]..(szBorder[1]*100)..[[vw,]]..(szBorder[2]*100)..[[vh); font-size: 1vh">]]..HUD.staticSVG.skull..printDistance(borderDist, true)..[[</div>]]
    end
    
    return table.concat(html)
end

--##################################################
--src\\hud\\widget.lua
--##################################################
anchorENUM = {
    top = 'top',
    topLeft = 'topLeft',
    topRight = 'topRight',
    bottom = 'bottom',
    bottomLeft = 'bottomLeft',
    bottomRight = 'bottomRight',
}
Widget = {
    anchor = nil,
    width = 200, -- Widget width
    edgeMargin = 35, -- Widget margin to screen edges
    margin = 10, -- Margin to other widgets
    headerHeight = 0, -- Widget margin to screen edges
    padding = 0, -- Padding inside the widget
    rowCount = 0, -- Row count and measurements are useful for svg widgets
    rowHeight = 0,
    rowMargin = 0, -- Margin between rows ()
    visible = true
}

-- Base class constructor for HUD panel widgets.
-- All menu panels (route editor, config, databank selector) inherit from Widget.
function Widget:new(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    return o
end

-- Override in subclasses to initialise panel-specific state after construction.
function Widget:init()
    -- Override this per widget
end

function Widget:build()
    -- Override this per widget
end

function Widget:render(anchorUsedWidth, anchorMaxWidth)
    if self.build ~= nil and type(self.build) == 'function' then
        if anchorUsedWidth == nil then anchorUsedWidth = 0 end

        local scaleMultiplier = HUD.Config.scaleMultiplier
        local nativeScaleMultiplier = HUD.Config.nativeScaleMultiplier
        local content = self:build()
        
        if not self.visible then return '' end

        -- Build the class string
        local classes = {}
        if self.class ~= nil then classes = { self.class } end
        table.insert(classes, 'widget')
        local classStr = ' class="' .. table.concat(classes, ' ') .. '"'
        
        -- Figure out positioning
        local anchorWidth = anchorMaxWidth * scaleMultiplier
        local widgetWidth = self.width * scaleMultiplier
        local widgetContentHeight = self.rowCount * (self.rowHeight + self.rowMargin) - self.rowMargin + self.headerHeight
        local widgetHeight = (widgetContentHeight + self.padding * 2) * scaleMultiplier
        local edgeMargin = self.edgeMargin * scaleMultiplier
        local xOffset = anchorUsedWidth * scaleMultiplier
        local yOffset = edgeMargin
        local anchorStr = ''
        if self.anchor == anchorENUM.top then
            yOffset = 4 * scaleMultiplier
            xOffset = xOffset + HUD.screenWidth / 2 - widgetWidth / 2
            anchorStr = 'top: ' .. yOffset .. 'px; left: ' .. xOffset .. 'px;'
        elseif self.anchor == anchorENUM.topLeft then
            xOffset = xOffset + edgeMargin
            anchorStr = 'top: ' .. yOffset .. 'px; left: ' .. xOffset .. 'px;'
        elseif self.anchor == anchorENUM.topRight then
            xOffset = xOffset + edgeMargin
            xOffset = xOffset + 420 * nativeScaleMultiplier
            anchorStr = 'top: ' .. yOffset .. 'px; right: ' .. xOffset .. 'px;'
        elseif self.anchor == anchorENUM.bottom then
            xOffset = xOffset + HUD.screenWidth / 2 - anchorWidth / 2
            anchorStr = 'bottom: ' .. yOffset .. 'px; left: ' .. xOffset .. 'px;'
        elseif self.anchor == anchorENUM.bottomLeft then
            xOffset = xOffset + edgeMargin
            anchorStr = 'bottom: ' .. yOffset .. 'px; left: ' .. xOffset .. 'px;'
        elseif self.anchor == anchorENUM.bottomRight then
            xOffset = xOffset + edgeMargin
            anchorStr = 'bottom: ' .. yOffset .. 'px; right: ' .. xOffset .. 'px;'
        else
            anchorStr = 'top: 50%; left: ' .. xOffset .. 'px;'
        end
        --FIXME Fix this

        local borderWidth = 2 -- 1px on both sides
        local sizeString = 'width:' .. (widgetWidth + borderWidth) .. 'px;'
        if widgetHeight > 0 then
            sizeString = 'width:' .. (widgetWidth + borderWidth) .. 'px; height:' .. (widgetHeight + borderWidth) .. 'px;'
        end
        
        --print('<div' .. classStr .. ' style="' .. anchorStr .. sizeString .. '">' .. content .. '</div>')
        return '<div' .. classStr .. ' style="' .. anchorStr .. sizeString .. '">' .. content .. '</div>'
    end
end

--##################################################
--src\\hud\\menuSystem.lua
--##################################################
MenuSystem = {
    config = {
        optionWidth = 50,
        headerHeight = 20,
        optionHeight = 20,
        optionMargin = 0,
        visibleOptionCount = 12,
        activeOption = 0,
        activeCategory = nil,
        legendVisible = true,
        controlsMenu = true,
        otherArrows = true,
        arRecticles = false,
        arSafeBorder = false,
    },
    rowCount = 0,
    options = {},
    optionCategories = {},
    confirmCount = 0,
    lastOptionChangeTime = 0,
    lastInputs = {},
    lastInputTimes = {},
    
    addCategory = function(this, categoryText, categoryKey, parentCategoryKey, actions, permanent)
        local category = {
            text = categoryText,
            key = categoryKey,
            parentKey = parentCategoryKey,
            actions = actions,
            state = {
                hovering = false,
                active = false
            },
            permanent = permanent
        }
        table.insert(this.optionCategories, category)
        return category
    end,
    
    addOption = function(this, optionText, categoryKey, actions, permanent)
        local option = {
            text = optionText,
            category = categoryKey,
            actions = actions,
            state = {
                hovering = false,
                active = false
            },
            permanent = permanent
        }
        table.insert(this.options, option)
        return option
    end,
    
    clearCategory = function(this, categoryKey)
        for i = #this.options,1,-1 do
            local option = this.options[i]
            if option.category == categoryKey and option.permanent ~= true then
                table.remove(this.options, i)
            end
        end
        for i = #this.optionCategories,1,-1 do
            local category = this.optionCategories[i]
            if category.parentKey == categoryKey and category.permanent ~= true then
                table.remove(this.optionCategories, i)
            end
        end
    end,

    -- Override this as wanted
    onClose = function(this)

    end,

    toggleLegend = function(this)
        this.config.legendVisible = not this.config.legendVisible
        Config:setValue(configDatabankMap.menuKeyLegend, this.config.legendVisible, true)
    end,

    toggleControlsMenu = function(this)
        this.config.controlsMenu = not this.config.controlsMenu
        Config:setValue(configDatabankMap.controlsMenu, this.config.controlsMenu, true)
    end,

    toggleArrows = function(this)
        this.config.otherArrows = not this.config.otherArrows
        Config:setValue(configDatabankMap.menuOtherArrows, this.config.otherArrows, true)
    end,

    toggleRecticles = function(this)
        this.config.arRecticles = not this.config.arRecticles
        Config:setValue(configDatabankMap.arRecticles, this.config.arRecticles, true)
    end,

    toggleSZBorder = function(this)
        this.config.arSafeBorder = not this.config.arSafeBorder
        Config:setValue(configDatabankMap.arSafeBorder, this.config.arSafeBorder, true)
    end,

    updateState = function(this, option, hovering)
        if option.actions ~= nil and option.actions.getActive ~= nil then
            option.state.active = option.actions.getActive.func(option, option.actions.getActive.arg)
        end
        option.state.hovering = hovering
    end,

    openCategory = function(this, categoryKey, currentCategory)
        this.config.activeOption = 0
        this.config.activeCategory = categoryKey
        local i = 0
        for j, category in ipairs(this.optionCategories) do
            if category.parentKey == categoryKey then
                if currentCategory ~= nil and category.key == currentCategory.key then
                    this.config.activeOption = i
                    break
                end
                i = i + 1
            end
        end
    end,

    render = function(this)
        local html = {}
        this.rowCount = 0
        this.hoveredEntry = nil

        local entryCount = 0
        for j, category in ipairs(this.optionCategories) do
            if category.parentKey == this.config.activeCategory and category.key ~= this.config.activeCategory then
                entryCount = entryCount + 1
            end
        end
        for j, option in ipairs(this.options) do
            if option.category == this.config.activeCategory then
                entryCount = entryCount + 1
            end
        end

        -- Clamp activeOption
        if entryCount - 1 < this.config.activeOption then
            this.config.activeOption = entryCount - 1
        elseif this.config.activeOption < 0 then
            this.config.activeOption = 0
        end
        
        html[#html+1] = this:renderCategory(this:getCategory(this.config.activeCategory))

        return table.concat(html)
    end,

    setActiveOption = function(this, entry)
        local categoryCount = 0
        local optionCount = 0
        local isCategory = type(entry) == 'table' and entry.key ~= nil
        local isOption = type(entry) == 'table' and entry.category ~= nil
        for j, category in ipairs(this.optionCategories) do
            if category.parentKey == this.config.activeCategory and category.key ~= this.config.activeCategory then
                categoryCount = categoryCount + 1
                if isCategory and category.key == entry.key then
                    this.config.activeOption = categoryCount
                    return
                end
            end
        end
        if type(entry) == 'number' then
            this.config.activeOption = categoryCount + entry
        end
    end,

    renderCategory = function(this, renderCategory)
        local html = {}

        -- Find parents recursively until there are none
        local parents = {}
        if renderCategory ~= nil and renderCategory.key ~= nil then
            local parentCategory = this:getCategory(renderCategory.key)
            table.insert(parents, 1, parentCategory)
            while parentCategory.parentKey ~= nil and parentCategory.parentKey ~= parentCategory.key do
                parentCategory = this:getCategory(parentCategory.parentKey)
                table.insert(parents, 1, parentCategory)
            end
        end

        -- Make a string from the parents
        local parentNames = {}
        for j, parentCategory in ipairs(parents) do
            table.insert(parentNames, parentCategory.text)
        end
        if #parentNames == 0 then table.insert(parentNames, 'Main Menu') end
        local parentString = table.concat(parentNames, ' > ')

        -- Show the parent string
        local HUDScale = HUD.Config.scaleMultiplier
        local optionHeight = this.config.optionHeight * HUDScale
        local optionMargin = this.config.optionMargin * HUDScale
        local optionOuterHeight = optionHeight + optionMargin
        local headerHeight = this.config.headerHeight * HUDScale
        local headerPadding = 4 * HUDScale
        local headerXStart = math.floor(headerPadding)
        local headerYMidFirst = math.floor(optionHeight / 2)
        local headerYMidSecond = math.floor(optionHeight / 2 + optionHeight)
        local headerYEnd = math.floor(headerHeight - headerPadding)
        html[#html+1] = '<text class="outlined" x="' .. headerPadding .. '" y="' .. (headerYMidFirst) .. '">' .. parentString .. '</text>'
        html[#html+1] = '<rect class="separator" x=' .. headerPadding .. '" y="' .. (headerYEnd) .. '" width="' .. (this.config.optionWidth * HUDScale) .. '" height="1" />'

        -- Define the 'window' into the option list,
        -- The 'window' can be 'scrolled' by modifying the indexes appropriately
        local visibleIndexMin = 0
        local visibleIndexMax = this.config.visibleOptionCount
        if this.config.activeOption > this.config.visibleOptionCount then
            visibleIndexMin = this.config.activeOption - this.config.visibleOptionCount
            visibleIndexMax = this.config.activeOption
        end

        local categoryCount = 0
        local visibleCategoryCount = 0
        -- Render visible member categories
        for j, category in ipairs(this.optionCategories) do
            if category.parentKey == renderCategory.key and category.key ~= renderCategory.key then
                if categoryCount <= visibleIndexMax and categoryCount >= visibleIndexMin then
                    local hovering = categoryCount == this.config.activeOption
                    if hovering then this.hoveredEntry = category end
                    this:updateState(category, hovering)
                    html[#html+1] = this:renderEntry(category, visibleCategoryCount)
                    visibleCategoryCount = visibleCategoryCount + 1
                end
                categoryCount = categoryCount + 1
            end
        end

        local optionCount = 0
        local visibleOptionCount = 0
        -- Render visible member options
        for j, option in ipairs(this.options) do
            if option.category == renderCategory.key then
                local effectiveIndex = optionCount + categoryCount
                if effectiveIndex <= visibleIndexMax and effectiveIndex >= visibleIndexMin then
                    local hovering = effectiveIndex == this.config.activeOption
                    if hovering then this.hoveredEntry = option end
                    this:updateState(option, hovering)
                    html[#html+1] = this:renderEntry(option, visibleOptionCount + visibleCategoryCount)
                    visibleOptionCount = visibleOptionCount + 1
                end
                optionCount = optionCount + 1
            end
        end

        local totalEntryCount = optionCount + categoryCount
        local visibleEntryCount = visibleCategoryCount + visibleOptionCount
        this.rowCount = this.rowCount + visibleEntryCount

        if this.config.visibleOptionCount < totalEntryCount then
            html[#html+1] = this:renderScrollBar(headerYEnd, totalEntryCount, visibleEntryCount, visibleIndexMin, visibleIndexMax)
        end

        local tooltipY = 0
        if this.config.legendVisible then
            local legendY = headerYEnd + optionOuterHeight * this.rowCount + optionOuterHeight
            local legendHtml, legendHeight = this:renderActionLegend(legendY)
            tooltipY = legendY + legendHeight
            html[#html+1] = legendHtml
        else
            tooltipY = headerYEnd + optionOuterHeight * this.rowCount + 10 * HUDScale
        end

        if this.hoveredEntry ~= nil then
            html[#html+1] = this:renderTooltip(tooltipY, this.config.legendVisible)
        end

        return table.concat(html)
    end,

    renderScrollBar = function(this, yPos, totalEntryCount, visibleEntryCount, visibleIndexMin, visibleIndexMax)
        local html = {}

        local HUDScale = HUD.Config.scaleMultiplier
        local optionHeight = this.config.optionHeight * HUDScale
        local optionMargin = this.config.optionMargin * HUDScale
        local optionOuterHeight = optionHeight + optionMargin
        local barYMargin = 10 * HUDScale
        local barY = yPos + optionMargin / 2 + barYMargin / 2
        local barX = -12 * HUDScale
        local barFullHeight = visibleEntryCount * optionOuterHeight - barYMargin
        local barWidth = 5 * HUDScale
        local barWidthTrack = 2 * HUDScale
        local barVisibleYStart = barY + visibleIndexMin / totalEntryCount * barFullHeight
        local barVisibleYEnd = barY + (visibleIndexMax + 1) / totalEntryCount * barFullHeight
        local barHeight = barVisibleYEnd - barVisibleYStart

        local arrowMargin = 5 * HUDScale
        local arrowSize = 10 * HUDScale

        html[#html+1] = '<svg viewBox="0 0 100 100" x="' .. (barX - arrowSize / 2) .. '" y="' .. (barY - arrowSize - arrowMargin) .. '" width="' .. arrowSize .. '" height="' .. arrowSize .. '">'
        html[#html+1] = HUD.staticSVG.upKey
        html[#html+1] = '</svg>'

        html[#html+1] = '<svg viewBox="0 0 100 100" x="' .. (barX - arrowSize / 2) .. '" y="' .. (barY + barFullHeight + arrowMargin ) .. '" width="' .. arrowSize .. '" height="' .. arrowSize .. '">'
        html[#html+1] = HUD.staticSVG.downKey
        html[#html+1] = '</svg>'

        html[#html+1] = '<rect class="separator" x="' .. (barX - barWidthTrack / 2) .. '" y="' .. barY .. '" width="' .. barWidthTrack .. '" height="' .. barFullHeight .. '"/>'
        html[#html+1] = '<rect class="separator" x="' .. (barX - barWidth / 2) .. '" y="' .. barVisibleYStart .. '" width="' .. barWidth .. '" height="' .. barHeight .. '"/>'

        return table.concat(html)
    end,

    renderActionLegend = function(this, yPos)
        local hoveredEntry = this.hoveredEntry
        local html = {}

        actions = {}
        if hoveredEntry ~= nil then
            actions.back = {}
            if hoveredEntry.key ~= nil then -- force 'main' for categories
                actions.main = {}
            end
            if hoveredEntry.actions ~= nil then
                if hoveredEntry.actions.back ~= nil then
                    actions.back = hoveredEntry.actions.back
                end
                if hoveredEntry.actions.main ~= nil then
                    actions.main = hoveredEntry.actions.main
                end
                if hoveredEntry.actions.alt ~= nil then
                    actions.alt = hoveredEntry.actions.alt
                end
                if hoveredEntry.actions.shift ~= nil then
                    actions.shift = hoveredEntry.actions.shift
                end
                if hoveredEntry.actions.altUpDown ~= nil then
                    actions.altUpDown = hoveredEntry.actions.altUpDown
                end
                if hoveredEntry.actions.input ~= nil then
                    actions.input = hoveredEntry.actions.input
                end
            end
        end

        local actionsArr = {
            {action = actions.back},
            {action = actions.main},
            {action = actions.alt},
            {action = actions.shift},
        }
        if actions.altUpDown ~= nil then actionsArr[#actionsArr+1] = {action = actions.altUpDown} end
        if actions.input ~= nil then actionsArr[#actionsArr+1] = {action = actions.input} end

        local HUDScale = HUD.Config.scaleMultiplier
        local optionHeight = this.config.optionHeight * HUDScale
        local optionWidth = this.config.optionWidth * HUDScale
        local optionMargin = this.config.optionMargin * HUDScale
        local rowHeight = 10 * HUDScale
        local keyX = 50 * HUDScale
        local textX = keyX + 12 * HUDScale
        for i,actionArr in ipairs(actionsArr) do
            local active = false
            if i == 3 and inputs.alt then active = true
            elseif i == 5 and inputs.alt then active = true
            elseif i == 4 and inputs.shift and not inputs.alt then active = true
            end
            html[#html+1] = '<g class="menuLegend" data-active="' .. tostring(active) .. '">'
            local action = actionArr.action
            local keyY = yPos + rowHeight * (i - 1)
            local keySize = rowHeight * 0.55
            if i <= 5 then
                html[#html+1] = '<svg class="menuLegendGlyph" viewBox="0 0 100 100" x="' .. keyX .. '" y="' .. (keyY - (rowHeight - keySize)) .. '" width="' .. keySize .. '" height="' .. keySize .. '">'
                local keyGlyph = HUD.staticSVG.leftKey
                if i > 1 then keyGlyph = HUD.staticSVG.rightKey end
                if i == 5 and actions.altUpDown ~= nil then keyGlyph = HUD.staticSVG.upDownKey end
                html[#html+1] = keyGlyph
                html[#html+1] = '</svg>'
            end
            if i == 3 then
                html[#html+1] = '<text class="menuLegendKey" x="' .. (keyX - optionMargin) .. '" y=' .. keyY .. '>alt +</text>'
            elseif i == 4 then
                html[#html+1] = '<text class="menuLegendKey" x="' .. (keyX - optionMargin) .. '" y=' .. keyY .. '>shift +</text>'
            elseif i == 5 and actions.altUpDown ~= nil then
                html[#html+1] = '<text class="menuLegendKey" x="' .. (keyX - optionMargin) .. '" y=' .. keyY .. '>alt +</text>'
            end
            if action ~= nil then
                local actionText = 'Open'
                if hoveredEntry.key == nil then actionText = 'Select' end
                if i == 1 then actionText = 'Back' end
                if i == #actionsArr then actionText = 'Lua chat input is active' end
                if action.text ~= nil then actionText = action.text end
                html[#html+1] = '<text class="menuLegendText" x="' .. textX .. '" y=' .. keyY .. '>' .. actionText .. '</text>'  
            end
            html[#html+1] = '</g>'
        end

        return table.concat(html), #actionsArr * rowHeight
    end,

    renderEntry = function(this, option, index)
        local html = {}

        local HUDScale = HUD.Config.scaleMultiplier
        local hovering = option.state.hovering
        local active = option.state.active

        local dataParams = {}
        if hovering then
            table.insert(dataParams, 'data-hover="true"')
        end
        if active then
            table.insert(dataParams, 'data-active="true"')
        end
        local dataString = ' ' .. table.concat(dataParams, ' ')
        local classString = class('menuOption')
        
        -- todo: These should be recalculated and cached when the scale changes
        local optionWidth = this.config.optionWidth * HUDScale
        local optionHeight = this.config.optionHeight * HUDScale
        local optionMargin = this.config.optionMargin * HUDScale
        local optionOuterHeight = optionHeight + optionMargin
        local headerHeight = this.config.headerHeight * HUDScale
        local cornerLength = math.floor(5 * HUDScale)
        local lineWidth = 1 * HUDScale

        local optionYStart = math.floor(optionOuterHeight * index + headerHeight)
        local optionYMid = math.floor(optionYStart + optionHeight / 2)
        local optionYEnd = math.floor(optionYStart + optionHeight)
        local optionXStart = 0
        local optionXStartPad = math.floor(optionMargin)
        local optionXMid = math.floor(optionXStart + optionWidth / 2)
        local optionXEnd = math.floor(optionWidth)
        local optionXEndPad = math.floor(optionWidth - optionMargin)

        html[#html+1] = '<g' .. classString .. dataString .. '>'

        local valueXPad = 0
        local cornerPadding = 0

        -- It's a category 'folder'
        if option.category == null then
            valueXPad = math.floor(optionHeight)
            local indicatorSize = math.floor(optionHeight * 0.75)
            local indicatorY = math.floor((optionHeight - indicatorSize) / 2)
            html[#html+1] = '<svg viewBox="0 0 100 100" x="' .. (optionXEnd - indicatorSize) .. '" y="' .. (optionYStart + indicatorY) .. '" width="' .. indicatorSize .. '" height="' .. indicatorSize .. '">' .. HUD.staticSVG.categoryIndicator .. '</svg>'
        end

        -- The option is being hovered
        if hovering then

            local tweenTime = 0.2
            local optionChangeT = (system.getArkTime() - this.lastOptionChangeTime) / tweenTime -- Results in 0...1 during tweenTime
            optionChangeT = utils.clamp(optionChangeT, 0, 1)

            -- Pad the corners
            cornerPadding = 2 * (1 - optionChangeT)

            -- Background box when hovering
            local heightNow = optionChangeT * optionHeight
            local heightMid = optionYMid - heightNow / 2
            html[#html+1] = '<rect x="0" y="' .. heightMid .. '" width="' .. (optionWidth - valueXPad) .. '" height="' .. heightNow .. '" />'
            
            if inputs.arrowRight and this.holdAction ~= nil and not this.holdActionTriggered then
                local timeSinceHoldStart = (system.getArkTime() - this.lastInputTimes.right) / this.holdAction.hold
                html[#html+1] = '<rect class="inputHold" x="0" y="' .. heightMid .. '" width="' .. ((optionWidth - valueXPad) * timeSinceHoldStart) .. '" height="' .. heightNow .. '" />'
            end
        end

        -- The option is active
        if active then
            cornerLength = cornerLength * 2
            --lineWidth = lineWidth * 2
        end

        --local boxCornerLines = generateRectCorners(optionXStart, optionYStart, optionXEnd, optionYEnd, cornerLength, lineWidth)
        local boxCornerLinesInner = generateRectCorners(
            optionXStart + cornerPadding, -- x1
            optionYStart + cornerPadding, -- y1
            optionXEnd - cornerPadding - valueXPad, -- x2
            optionYEnd - cornerPadding, -- y2
            cornerLength, -- length
            lineWidth -- width
        )

        if active or hovering then
            html[#html+1] = boxCornerLinesInner
        end

        -- Display option.text
        html[#html+1] = '<text x="' .. optionXStartPad .. '" y="' .. optionYMid .. '">' .. option.text .. '</text>'
        

        if option.actions ~= nil and option.actions.input ~= nil and hovering then
            local indicatorSize = math.floor(optionHeight * 0.6)
            local indicatorMargin = math.floor((optionHeight - indicatorSize) / 2)
            html[#html+1] = '<svg viewBox="0 0 100 100" x="' .. (optionXEnd - valueXPad - indicatorSize - indicatorMargin) .. '" y="' .. (optionYStart + indicatorMargin) .. '" width="' .. indicatorSize .. '" height="' .. indicatorSize .. '">'
            html[#html+1] = HUD.staticSVG.editableBg
            if system.getArkTime() / 0.75 % 1 > 0.5 then html[#html+1] = HUD.staticSVG.editableGlyph end
            html[#html+1] = '</svg>'
            valueXPad = valueXPad + indicatorSize + indicatorMargin
        end

        -- Show the results of 'actions.getValue.func()'
        if option.actions ~= nil and option.actions.getValue ~= nil then
            local valueResult = nil
            if type(option.actions.getValue) == 'table' then
                valueResult = option.actions.getValue.func(option, option.actions.getValue.arg)
            elseif type(option.actions.getValue) == 'boolean' then
                valueResult = option.actions.getValue
            elseif type(option.actions.getValue) == 'string' or type(option.actions.getValue) == 'number' then
                valueResult = option.actions.getValue
            end

            if type(valueResult) == 'boolean' then
                local indicatorSize = math.floor(optionHeight * 0.6)
                local indicatorMargin = math.floor((optionHeight - indicatorSize) / 2)
                html[#html+1] = '<svg viewBox="0 0 100 100" x="' .. (optionXEnd - valueXPad - indicatorSize - indicatorMargin) .. '" y="' .. (optionYStart + indicatorMargin) .. '" width="' .. indicatorSize .. '" height="' .. indicatorSize .. '">'
                html[#html+1] = ternary(valueResult, HUD.staticSVG.checkBoxChecked, HUD.staticSVG.checkBoxUnchecked)
                html[#html+1] = '</svg>'
            elseif valueResult ~= nil then
                html[#html+1] = '<text class="valueText" x="' .. (optionXEndPad - valueXPad) .. '" y="' .. optionYMid .. '">' .. valueResult .. '</text>'
            end
        end

        html[#html+1] = '</g>'

        return table.concat(html)
    end,

    renderTooltip = function(this, yPos, showSeparator)
        if this.hoveredEntry.actions == nil or this.hoveredEntry.actions.tooltip == nil then return end

        local hoveredEntry = this.hoveredEntry
        local html = {}

        local HUDScale = HUD.Config.scaleMultiplier
        local optionHeight = this.config.optionHeight * HUDScale
        local optionWidth = this.config.optionWidth * HUDScale
        local optionMargin = this.config.optionMargin * HUDScale
        local rowHeight = 11 * HUDScale
        local startY = 10 * HUDScale + yPos
        local textX = 10 * HUDScale
        local separatorMargin = 5 * HUDScale

        html[#html+1] = '<g class="menuTooltip">'
        if showSeparator then
            html[#html+1] = '<rect class="separator" x="' .. separatorMargin .. '" y="' .. yPos .. '" width="' .. (optionWidth - separatorMargin * 2) .. '" height="1"/>'  
        end

        local tooltipRows = this.hoveredEntry.actions.tooltip
        if type(this.hoveredEntry.actions.tooltip) == 'string' then tooltipRows = {this.hoveredEntry.actions.tooltip} end
        
        for i,tooltip in ipairs(tooltipRows) do
            local rowY = startY + rowHeight * (i - 1)
            html[#html+1] = '<text class="menuTooltipText" x="' .. textX .. '" y="' .. rowY .. '">' .. tooltip .. '</text>'  
        end
        
        html[#html+1] = '</g>'

        return table.concat(html)
    end,

    updateInputs = function(this)
        local inputs = inputs
        local now = system.getArkTime()
        local inputRepeatDelay = 0.07

        local upTriggered = (inputs.arrowUp and not this.lastInputs.up) or (this.holdAction == nil and inputs.arrowUp and now - this.lastInputTimes.up > inputRepeatDelay)
        local downTriggered = (inputs.arrowDown and not this.lastInputs.down) or (this.holdAction == nil and inputs.arrowDown and now - this.lastInputTimes.down > inputRepeatDelay)
        local rightTriggered = (inputs.arrowRight and not this.lastInputs.right) or (this.holdAction == nil and inputs.arrowRight and now - this.lastInputTimes.right > inputRepeatDelay)
        local leftTriggered = (inputs.arrowLeft and not this.lastInputs.left) or (this.holdAction == nil and inputs.arrowLeft and now - this.lastInputTimes.left > inputRepeatDelay)

        local hoveredEntry = this.hoveredEntry
        if upTriggered then
            if inputs.alt and hoveredEntry ~= nil and hoveredEntry.actions ~= nil and hoveredEntry.actions.altUpDown ~= nil then
                hoveredEntry.actions.altUpDown.func(true, hoveredEntry.actions.altUpDown.arg)
            else
                this.config.activeOption = this.config.activeOption - 1
            end
            this.lastOptionChangeTime = system.getArkTime()
            this.lastInputTimes.up = system.getArkTime() + (not this.lastInputs.up and 0.2 or 0)
            SoundSystem:playSound(SoundFiles.menuUpdown)
        end
        if downTriggered then
            if inputs.alt and hoveredEntry ~= nil and hoveredEntry.actions ~= nil and hoveredEntry.actions.altUpDown ~= nil then
                hoveredEntry.actions.altUpDown.func(false, hoveredEntry.actions.altUpDown.arg)
            else
                this.config.activeOption = this.config.activeOption + 1
            end
            this.lastOptionChangeTime = system.getArkTime()
            this.lastInputTimes.down = system.getArkTime() + (not this.lastInputs.down and 0.3 or 0)
            SoundSystem:playSound(SoundFiles.menuUpdown)
        end
        if leftTriggered then
            this.lastInputTimes.left = system.getArkTime() + (not this.lastInputs.left and 0.2 or 0)
            SoundSystem:playSound(SoundFiles.menuBack)
            -- Back out of the menu category
            local currentCategory = this:getCategory(this.config.activeCategory)
            if currentCategory.previousCategoryKey ~= nil then
                this:openCategory(currentCategory.previousCategoryKey, currentCategory)
            elseif currentCategory.parentKey ~= nil then
                this:openCategory(currentCategory.parentKey, currentCategory)
            else
                this:openCategory(nil, currentCategory)
                -- if this.config.activeCategory == nil then this:onClose() end
            end
            
            -- Apply custom actions
            if hoveredEntry ~= nil and hoveredEntry.actions ~= nil and hoveredEntry.actions.back ~= nil then                currentCategory.actions.back.func(currentCategory, currentCategory.actions.back.arg)
                hoveredEntry.actions.back.func(hoveredEntry, hoveredEntry.actions.back.arg)
            elseif currentCategory.actions ~= nil and currentCategory.actions.back ~= nil then
                currentCategory.actions.back.func(currentCategory, currentCategory.actions.back.arg)
            end
        end
        if rightTriggered then
            this.lastInputTimes.right = system.getArkTime() + (not this.lastInputs.right and 0.2 or 0)
            SoundSystem:playSound(SoundFiles.menuSelect)
            -- Find the currently active menu option and trigger it
            -- This is ugly, should probably find a better way
            local hoveredEntry = this.hoveredEntry
            if hoveredEntry ~= nil then
                if hoveredEntry.actions == nil and hoveredEntry.key ~= nil then
                    this:openCategory(hoveredEntry.key)
                else
                    if inputs.alt and hoveredEntry.actions.alt ~= nil then
                        if hoveredEntry.actions.alt.hold ~= nil then this.holdAction = hoveredEntry.actions.alt this.holdActionTriggered = false
                        else hoveredEntry.actions.alt.func(hoveredEntry, hoveredEntry.actions.alt.arg) end
                    elseif inputs.shift and hoveredEntry.actions.shift ~= nil then
                        if hoveredEntry.actions.shift.hold ~= nil then this.holdAction = hoveredEntry.actions.shift this.holdActionTriggered = false
                        else hoveredEntry.actions.shift.func(hoveredEntry, hoveredEntry.actions.shift.arg) end
                    elseif hoveredEntry.actions.main ~= nil then
                        if hoveredEntry.actions.main.hold ~= nil then this.holdAction = hoveredEntry.actions.main this.holdActionTriggered = false
                        else hoveredEntry.actions.main.func(hoveredEntry, hoveredEntry.actions.main.arg) end
                    elseif hoveredEntry.key ~= nil then
                        this:openCategory(hoveredEntry.key)
                    elseif hoveredEntry.actions.input ~= nil then
                        print('Enter any text here in chat to input a new value')
                    end
                end
            end
        elseif inputs.arrowRight and this.holdAction ~= nil then
            local timeSinceHoldStart = system.getArkTime() - this.lastInputTimes.right
            if this.holdAction.hold < timeSinceHoldStart and not this.holdActionTriggered then
                this.holdActionTriggered = true
                this.holdAction.func(this.hoveredEntry, this.holdAction.arg)
            end
        elseif this.holdAction ~= nil then
            this.holdAction = nil
        end
        this.lastInputs = {
            up = inputs.arrowUp,
            down = inputs.arrowDown,
            left = inputs.arrowLeft,
            right = inputs.arrowRight
        }
        
    end,

    setPreviousCategoryKey = function(this, categoryKey, previousCategoryKey)
        local category = this:getCategory(categoryKey)
        if category ~= nil then
            category.previousCategoryKey = previousCategoryKey
        end
    end,

    getCategory = function(this, categoryKey)
        if categoryKey == nil then return { key = nil, parentKey = nil } end
        for i, category in ipairs(this.optionCategories) do
            if category.key == categoryKey then
                return category
            end
        end
    end,

    getHoveredEntry = function(this)
        local i = 0
        for j, category in ipairs(this.optionCategories) do
            if category.parentKey == this.config.activeCategory and category.parentKey ~= category.key then
                if this.config.activeOption == i then
                    return category
                end
                i = i + 1
            end
        end
    
        for j, option in ipairs(this.options) do
            if option.category == this.config.activeCategory then
                if this.config.activeOption == i then
                    return option
                end
                i = i + 1
            end
        end
    end
}


-- Generate SVG path data for a rectangle with cut corners (like a targeting reticle).
-- Used for the AP destination box and menu window chrome.
function generateRectCorners(x1, y1, x2, y2, cornerLength, lineWidth)
    if lineWidth == nil then lineWidth = 1 end
    local html = {}
    html[#html+1] = '<rect class="separator" x="' .. x1 .. '" y="' .. y1 .. '" width="' .. cornerLength .. '" height="' .. lineWidth .. '" />'
    html[#html+1] = '<rect class="separator" x="' .. x1 .. '" y="' .. y1 .. '" width="' .. lineWidth .. '" height="' .. cornerLength .. '" />'
    html[#html+1] = '<rect class="separator" x="' .. x1 .. '" y="' .. (y2 - lineWidth) .. '" width="' .. cornerLength .. '" height="' .. lineWidth .. '" />'
    html[#html+1] = '<rect class="separator" x="' .. x1 .. '" y="' .. (y2 - cornerLength) .. '" width="' .. lineWidth .. '" height="' .. cornerLength .. '" />'
    html[#html+1] = '<rect class="separator" x="' .. (x2 - cornerLength) .. '" y="' .. y1 .. '" width="' .. cornerLength .. '" height="' .. lineWidth .. '" />'
    html[#html+1] = '<rect class="separator" x="' .. (x2 - lineWidth) .. '" y="' .. y1 .. '" width="' .. lineWidth .. '" height="' .. cornerLength .. '" />'
    html[#html+1] = '<rect class="separator" x="' .. (x2 - cornerLength) .. '" y="' .. (y2 - lineWidth) .. '" width="' .. cornerLength .. '" height="' .. lineWidth .. '" />'
    html[#html+1] = '<rect class="separator" x="' .. (x2 - lineWidth) .. '" y="' .. (y2 - cornerLength) .. '" width="' .. lineWidth .. '" height="' .. cornerLength .. '" />'
    return table.concat(html)
end

--##################################################
--src\\hud\\mainMenuActions.lua
--##################################################
function addCustomPos(input)
    local pos = parsePosString(input)
    if pos.altitude == nil then
        print('Invalid ::pos{...} string')
    else
        addPos(pos)
    end
end

-- Add the construct's current position as a new waypoint in the route being edited.
function addCurrentPos()
    local pos = {
        latitude = utils.round(constructData.constructPosition.x, 0.01),
        longitude = utils.round(constructData.constructPosition.y, 0.01),
        altitude = utils.round(constructData.constructPosition.z, 0.01),
    }
    addPos(pos)
end

-- Parse and add 'pos' (a ::pos{} string) as a waypoint in the route being edited.
function addPos(pos)
    local worldCoordinates = mapPosToWorldPos(pos)
    local systemId = pos.systemId
    local bodyId = pos.bodyId
    local coordinates = { x = pos.latitude, y = pos.longitude, z = pos.altitude }
    local coordinateBody = findClosestBody(worldCoordinates)
    local coordinateAltitude = getAltitude(worldCoordinates)
    local coordinateLoc = getLoc(coordinateBody, coordinateAltitude)
    --local coordinateString = table.concat({math.floor(pos.latitude), math.floor(pos.longitude), math.floor(pos.altitude)}, ',')
    --local name = coordinateBody.name .. ' ' .. coordinateLoc .. ' [' .. coordinateString .. ']'
    local name = coordinateBody.name .. ' ' .. coordinateLoc .. ' [' .. math.ceil(coordinateAltitude) .. 'm]'

    -- Only store body and system if non-zero
    if systemId == 0 then systemId = nil end
    if bodyId == 0 then bodyId = nil end
    local point = {
        name = name,
        coordinates = coordinates,
        systemId = systemId,
        bodyId = bodyId
    }
    RouteDatabase:addPoint(RouteDatabase.currentEditId, point)
    Widgets.mainMenu:onEditedRouteChanged()
end

-- Print waypoint details (name, coords) for point index 'arg' to Lua chat.
function printPoint(option, arg)
    local pointIndex = arg
    local routeIndex = RouteDatabase.currentEditId
    local posString = RouteDatabase:getPointPosString(routeIndex, pointIndex)
    print(posString)
end

---Print the ::pos string for a local route point.
---@param option table|nil
---@param arg table
function printLocalPoint(option, arg)
    if arg == nil then return end
    local posString = LocalRouteStore:getPointPosString(arg.routeIndex, arg.pointIndex)
    if posString ~= nil then
        print(posString)
    end
end

-- Set the full route at index 'arg' as the active autopilot route.
-- Calls AutoPilot:setActiveRoute() which rebuilds the route plan.
function setRouteDestination(option, arg)
    local routeIndex = arg
    AutoPilot:setActiveRoute(routeIndex, nil, 'db')
end

---Engage a local route from the static AutopilotRoutes file.
---@param option table|nil
---@param arg number @Local route index to activate.
function setLocalRouteDestination(option, arg)
    AutoPilot:setActiveRoute(arg, nil, 'local')
end

---Set the autopilot destination to a specific point in a local route.
---@param option table|nil
---@param arg table
function setLocalRoutePointDestination(option, arg)
    if arg == nil then return end
    AutoPilot:setActiveRoute(arg.routeIndex, arg.pointIndex, 'local')
end

-- Set a single waypoint (by index) as the autopilot target.
-- Used when the pilot taps an individual point in the route list.
function setPointDestination(option, arg)
    local pointIndex = arg
    local routeIndex = RouteDatabase.currentEditId
    AutoPilot:setActiveRoute(routeIndex, pointIndex, 'db')
end

-- Create a blank new route in RouteDatabase and open the route editor.
function newRoute(option, arg)
    RouteDatabase:newRoute()
    Widgets.mainMenu:onEditedRouteChanged()
    Widgets.mainMenu.optionMenu:setPreviousCategoryKey(categoryENUM.EditRoute, categoryENUM.RouteListDb)
    Widgets.mainMenu.optionMenu:openCategory(categoryENUM.EditRoute)
end

-- Rename route index 'arg' to the string typed in the HUD input field.
function editRouteName(input, arg)
    --print('Rename route to ' .. input)
    RouteDatabase:renameRoute(RouteDatabase.currentEditId, input)
end

function editPointName(input, arg)
    --print('Rename [' .. RouteDatabase.currentEditId .. '] point [' .. arg .. '] to ' .. input)
    RouteDatabase:renamePoint(RouteDatabase.currentEditId, arg, input)
    Widgets.mainMenu:onEditedRouteChanged()
end

function getEditRouteName(option, arg)
    if RouteDatabase.currentEditId ~= nil and RouteDatabase.routes[RouteDatabase.currentEditId] ~= nil then
        return RouteDatabase.routes[RouteDatabase.currentEditId].name
    end
    return 'Invalid route id'
end

-- Open the waypoint editor for route at index 'arg'.
function editRoute(option, arg)
    --print('Editing route [' .. arg .. ']')
    RouteDatabase.currentEditId = arg
    Widgets.mainMenu:onEditedRouteChanged()
    Widgets.mainMenu.optionMenu:setPreviousCategoryKey(categoryENUM.EditRoute, categoryENUM.RouteListDb)
    Widgets.mainMenu.optionMenu:openCategory(categoryENUM.EditRoute)
end

---Display the points within a local route without editing.
---@param option table|nil
---@param arg number
function viewRoute(option, arg)
    Widgets.mainMenu.viewLocalRouteIndex = arg
    Widgets.mainMenu:onViewedLocalRouteChanged()
    Widgets.mainMenu.optionMenu:setPreviousCategoryKey(categoryENUM.ViewRoute, categoryENUM.RouteListLocal)
    Widgets.mainMenu.optionMenu:openCategory(categoryENUM.ViewRoute)
end

-- Close the route editor and return to the route list view.
function unEditRoute(option, arg)
    Widgets.mainMenu.optionMenu:setActiveOption(RouteDatabase.currentEditId - 1)
    RouteDatabase.currentEditId = nil
end

---Close the local route viewer and reset selection.
---@param option table|nil
---@param arg any
function closeViewRoute(option, arg)
    Widgets.mainMenu.viewLocalRouteIndex = nil
    Widgets.mainMenu:onViewedLocalRouteChanged()
end

-- Delete route at index 'arg' from RouteDatabase and refresh the menu.
function deleteRoute(option, arg)
    RouteDatabase:deleteRoute(arg)
end

-- Delete waypoint at index 'arg' from the route currently being edited.
function deletePoint(option, arg)
    RouteDatabase:deletePoint(RouteDatabase.currentEditId, arg)
    Widgets.mainMenu:onEditedRouteChanged()
end

-- Move waypoint 'arg' up (up=true) or down (up=false) in the route order.
function movePoint(up, arg)
    local newPointIndex = RouteDatabase:movePoint(RouteDatabase.currentEditId, arg, ternary(up, arg - 1, arg + 1))
    Widgets.mainMenu.optionMenu:setActiveOption(newPointIndex + 2)
    Widgets.mainMenu:onEditedRouteChanged()
end

-- Switch which linked databank stores config vs routes.
-- arg.type = 'config' or 'routes' determines the target slot.
function selectDatabank(option, arg)
    if arg.type == 'config' then
        Config:selectDb(arg.databank)
    elseif arg.type == 'route' then
        RouteDatabase:selectDb(arg.databank)
    elseif arg.type == 'usb' then
        RouteDatabase:selectUsbDb(arg.databank)
    end
end

-- Write a config value immediately: Config:setValue(arg.key, arg.value).
function setConfig(option, arg)
    Config:setValue(arg.key, arg.value, true)
end

-- Write a config value from the HUD text input field.
function setConfigInput(input, arg)
    Config:setValue(arg, input, true)
end

-- Return the display name of the currently active databank slot for config or routes.
function getActiveDbName(option, arg)
    if arg == 'config' and Config.databank ~= nil then
        return Config.databank.name
    elseif arg == 'routes' and RouteDatabase.databank ~= nil then
        return RouteDatabase.databank.name
    end
    return '-'
end

-- Empty menu action stub.  Copy and fill in for new menu items.
function menuActionTemplate(option, arg)
    
end


--##################################################
--src\\hud\\instructions_menu.lua
--##################################################
function HUD.instructionsMenu()
    local gCache = globals
    local svg = svg
    local html = {} 
    html[#html+1] = '<style>' .. HUD.staticCSS.insCss .. '></style>'
    html[#html+1] = [[<div class="infoPanel" style="transform:translate(2vw,2vh)">]]..HUD.staticSVG.instructionsSvg..[[
        </div>]]

    return table.concat(html)
end

--##################################################
--src\\hud\\static_svg.lua
--##################################################

HUD.staticSVG = {
    categoryIndicator = '<path d="M0,0 L0,100 L100,50 Z"/>',
    upKey = '<path class="menuLegendKey" d="M50,0 L0,100 L100,100 Z"/>',
    downKey = '<path class="menuLegendKey" d="M0,0 L100,0 L50,100 Z"/>',
    rightKey = '<path class="menuLegendKey" d="M0,0 L0,100 L100,50 Z"/>',
    leftKey = '<path class="menuLegendKey" d="M0,50 L100,100 L100,0 Z"/>',
    upDownKey = '<path class="menuLegendKey" d="M0,0 L50,100 L-50,100 Z"/><path class="menuLegendKey" d="M50,0 L150,0 L100,100 Z"/>',
    checkBoxChecked = '<rect class="checkBox checked" width="100" height="100" y="0"/>',
    checkBoxUnchecked = '<rect class="checkBox" width="100" height="100" y="0"/>',
    editableBg = '<rect class="editableBg" width="100" height="100"/>',
    editableGlyph = '<rect class="editableGlyph" width="80" height="15" x="10" y="75"/>',
    progradeReticle = [[
        <svg viewBox="0 0 100 100">
        <circle style="stroke-width: 4px; stroke: rgb(20, 220, 40); fill: none;" cx="75" cy="75" r="33.333" transform="matrix(1, 0, 0, 0.999999, -24.999976, -24.999961)" bx:origin="0.331 0.224"/>
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 83.333 50 L 100 50" bx:origin="-2.677 0"/>
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 60.767 50 L 77.433 50" transform="matrix(-1, 0, 0, -1, 77.435763, 100.000003)" bx:origin="-1.323 0"/>
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 101.733 31.6 L 118.4 31.6" transform="matrix(0, 1, -1, 0, 81.598635, -18.398635)" bx:origin="-3.104 0"/>
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 64.933 31.6 L 81.6 31.6" transform="matrix(0, -1, 1, 0, 18.399367, 81.599368)" bx:origin="-0.896 0"/>
        <circle style="fill: rgb(46, 139, 87); fill-opacity: 0; stroke: rgb(20, 220, 40); stroke-width: 2px;" cx="50" cy="50" r="2.5" bx:origin="0.5 0.5"/>
        </svg>
    ]],
    retrogradeReticle = [[
        <svg viewBox="125 125 150 150">
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 150 150 L 250 250" bx:origin="0.5 0.5"/>
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 150 150 L 250 250" transform="matrix(0, 1, -1, 0, 400.000012, 0)" bx:origin="0.5 0.5"/>
        <circle style="stroke-width: 4px; stroke: rgb(20, 220, 40); fill: none;" cx="200" cy="200" r="50"/>
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 250 200 L 275 200"/>
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 125 200 L 150 200" transform="matrix(-1, 0, 0, -1, 275.000008, 400.000012)"/>
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 249.725 200.275 L 274.725 200.275" transform="matrix(0, 1, -1, 0, 400.275006, 0.274988)" bx:origin="-1.989 0"/>
        <path style="fill: rgb(46, 139, 87); stroke-width: 4px; stroke: rgb(20, 220, 40);" d="M 250.275 200.275 L 275.275 200.275" transform="matrix(0, -1, 1, 0, -0.275, 400.275006)" bx:origin="-2.011 0"/>
        </svg>
    ]],
    crosshair = [[
        <svg viewBox="-0 0 100 100">
        <path style="fill: rgb(216, 216, 216); stroke-width: 4px; stroke: rgb(255, 255, 255);" d="M 61.25 56.25 L 106.25 56.25" transform="matrix(0, -1, 1, 0, -6.25036, 106.249645)" bx:origin="-0.111119 0"/>
        <path style="fill: rgb(216, 216, 216); stroke-width: 4px; stroke: rgb(255, 255, 255);" d="M 55 50 L 100 50" bx:origin="-0.111119 0"/>
        <path style="fill: rgb(216, 216, 216); stroke-width: 4px; stroke: rgb(255, 255, 255);" d="M 55 50 L 100 50" transform="matrix(0, 1, -1, 0, 99.999644, 0.000355)" bx:origin="-0.111119 0"/>
        <path style="fill: rgb(216, 216, 216); stroke-width: 4px; stroke: rgb(255, 255, 255);" d="M 55 50 L 100 50" transform="matrix(-1, 0, 0, -1, 99.999293, 100.000003)" bx:origin="-0.111119 0"/>
        </svg>
    ]],
    targetReticle = [[
        <svg viewBox="-75 -75 150 150">
        <path d="M 62.5 0 A 62.5 62.5 0 0 1 0 62.5 A 62.5 62.5 0 0 1 -62.5 0 A 62.5 62.5 0 0 1 0 -62.5 A 62.5 62.5 0 0 1 62.5 0 Z" style="fill: none; stroke-dasharray: 65; stroke-width: 20px; stroke-linecap: round;" stroke="#ffffff"/>
        <path d="M 62.5 0 A 62.5 62.5 0 0 1 0 62.5 A 62.5 62.5 0 0 1 -62.5 0 A 62.5 62.5 0 0 1 0 -62.5 A 62.5 62.5 0 0 1 62.5 0 Z" style="fill: none; stroke-dasharray: 65; stroke-width: 10px; stroke-linecap: round;" stroke="#ff6600"/>
        <circle r="5" stroke-width="2" stroke="#ffffff" fill="#ff6600" />
        </svg>
    ]],
    maneuverNode = [[
        <svg viewBox="-3.175 0 106.391 103.181">
        <path style="fill: rgb(216, 216, 216); stroke-width: 5px; stroke: rgb(21, 0, 255);" d="M 22.767 1.724 L 76.628 1.715" transform="matrix(-1, 0, 0, -1, 99.718166, 3.439)" bx:origin="0.5 -5363.962451"/>
        <path style="fill: rgb(216, 216, 216); stroke: rgb(21, 0, 255); stroke-width: 3px;" d="M 34.86 15.167 L 65.007 15.161" transform="matrix(0, 1, -1, 0, 65.187944, -34.859944)" bx:origin="1.658538 1.046562"/>
        <path d="M 52.5 50 C 52.5 51.381 51.38 52.5 50 52.5 C 48.619 52.5 47.5 51.381 47.5 50 C 47.5 48.619 48.619 47.5 50 47.5 C 51.38 47.5 52.5 48.619 52.5 50 Z" style="stroke: rgb(21, 0, 255); fill: rgb(21, 0, 255);" bx:origin="0 0"/>
        <path style="fill: rgb(216, 216, 216); stroke-width: 5px; stroke: rgb(21, 0, 255);" d="M 23.09 98.285 L 76.951 98.276" transform="matrix(0.707107, -0.707107, 0.707107, 0.707107, -20.694729, 50.010377)" bx:origin="0.5 -5363.962451"/>
        <path style="fill: rgb(216, 216, 216); stroke: rgb(21, 0, 255); stroke-width: 3px;" d="M 0.021 50 L 30.168 49.994" transform="matrix(-0.707107, -0.707107, 0.707107, -0.707107, 50.035558, 120.725971)" bx:origin="1.658538 1.046562"/>
        <path style="fill: rgb(216, 216, 216); stroke-width: 5px; stroke: rgb(21, 0, 255);" d="M 23.09 98.285 L 76.951 98.276" transform="matrix(0.707107, 0.707107, -0.707107, 0.707107, 49.996057, -20.729293)" bx:origin="0.5 -5363.962451"/>
        <path style="fill: rgb(216, 216, 216); stroke: rgb(21, 0, 255); stroke-width: 3px;" d="M 0.021 50 L 30.168 49.994" transform="matrix(0.707107, -0.707107, 0.707107, 0.707107, -20.704741, 50.014894)" bx:origin="1.658538 1.046562"/>
        </svg>
    ]],
    maneuverNode2 = [[
        <svg viewBox="-74.652 -64 148.511 131.373" >
        <path style="fill: rgb(216, 216, 216); stroke-width: 5px; stroke: rgb(255, 60, 0);" d="M -42.75 -62.99 L 42.25 -63" transform="matrix(-1, 0, 0, -1, 0.01, -125.990009)" bx:origin="0.503 0.5"/>
        <path style="fill: rgb(216, 216, 216); stroke: rgb(255, 60, 0); stroke-width: 3px;" d="M -17.6 -46.39 L 17.4 -46.4" transform="matrix(0, 1, -1, 0, -46.390001, -46.400003)" bx:origin="0.503 0.5"/>
        <path style="fill: rgb(216, 216, 216); stroke-width: 5px; stroke: rgb(255, 60, 0);" d="M 9.977 30.349 L 94.977 30.339" transform="matrix(0.5, -0.866025, 0.866025, 0.5, 0.08732, 60.839247)" bx:origin="0.503 0.5"/>
        <path style="fill: rgb(216, 216, 216); stroke: rgb(255, 60, 0); stroke-width: 3px;" d="M 20.751 22.051 L 55.751 22.041" transform="matrix(-0.866025, -0.5, 0.5, -0.866025, 60.550264, 60.316404)" bx:origin="0.503 0.5"/>
        <path style="fill: rgb(216, 216, 216); stroke-width: 5px; stroke: rgb(255, 60, 0);" d="M -96.025 30.583 L -11.025 30.573" transform="matrix(0.5, 0.866025, -0.866025, 0.5, -0.153671, 61.422167)" bx:origin="0.503 0.5"/>
        <path style="fill: rgb(216, 216, 216); stroke: rgb(255, 60, 0); stroke-width: 3px;" d="M -56.499 22.283 L -21.499 22.273" transform="matrix(0.866025, -0.5, 0.5, 0.866025, -16.349816, -16.462319)" bx:origin="0.503 0.5"/>
        <path d="M 5 0 A 5 5 0 0 1 0 5 A 5 5 0 0 1 -5 0 A 5 5 0 0 1 0 -5 A 5 5 0 0 1 5 0 Z" style="stroke: rgb(255, 60, 0); fill: rgb(255, 60, 0);"/>
        </svg>
    ]],
    planetsIcon = [[
        <svg viewBox="0 0 100 100" >
        <circle style="fill: none; stroke: rgb(204, 204, 204); stroke-width: 10px;" cx="50" cy="50" r="45"/>
        </svg>
    ]],
    moonsIcon = [[
        <svg viewBox="15.439 0.929 83.246 97.528">
        <path style="stroke: rgb(0, 0, 0); stroke-opacity: 0; fill: rgb(204, 204, 204);" d="M 15.439 15.212 A 48.764 48.764 0 1 1 15.439 84.174 A 38.005 38.005 0 1 0 15.439 15.212 Z" bx:shape="crescent 49.92 49.693 48.764 270 0.7 1@2724855a"/>
        </svg>
    ]],
    skull = [[
        <svg viewBox="5 5 493 475">
        <path fill="#FFF" stroke="#000" stroke-width="12.5" d="M335.4 412.27l63.28 32.9c14.98 13.03 11.24 21.9 21.65 29.96 10.26 9.43 16.8 10.96 22.9 2.08 4.85-10.1 3.88-20.2 5.4-31.2 7.08-6.8 12.9-10.2 18.74-17 6.38-7.1 6.1-14.1-3.75-19.1-8.2-3.3-15.96-5-25.8-2.1-6.26 2-12.92 3.1-21.24-.4l-68.28-31.7-194-67.3c-26.1-12.7-47.78-22.2-73.6-36.5-14.02-11.1-9.5-23.8-26.48-34.1-7.47-3.7-12.87-5.4-18.85 4.8-3.82 9-3.52 18.6-4.1 27.9-6.68 7.2-14.24 11.4-19.73 20.3-7.95 12.8 4.1 17 10.6 18.6 18.44 4.6 25.1-3.7 42.1-.3 33.05 15.4 66.4 31.4 98.3 47.1z" stroke-linejoin="round"/>
        <path fill="#FFF" stroke="#000" stroke-width="12.5" d="M349.56 354.82l94.5-44.54c17.9-7.08 20.4 2.9 36.2 0 12.08-.14 22.07-4.86 21.24-16.23-6.1-9.03-11.8-14.7-22.48-24.57.56-10.54-1.4-20.67-5.4-30.8-4.17-5.97-11.67-8.6-22.9 2.08-11.38 8.6-7.78 20.12-22.07 32.05-23.3 11.6-44.54 21.8-70.35 34.6l-196.5 67.9c-22.75 12.1-43.42 23.3-69.5 33.3-21.24 5.3-20.4-7.7-46.2.9-7.37 5.8-7.23 14.2-1.26 20.4 6.93 6.8 11.8 11.1 17.9 17.1 1.94 8.6 2.22 16 3.33 26.3 4.16 12.6 13.33 11.9 21.23 5.8 3.47-4.3 7.77-8.2 10.4-12.9 3.6-6.2 7.64-13.3 12.5-19.1l62.85-33.3z" stroke-linejoin="round"/>
        <path fill="#FFF" stroke="#000" stroke-width="12.5" d="M128.5 221.56c-19.14-18.6-32.5-50.9-34.37-85.75-2-38.4 18.22-76.5 48.54-98.3C176.64 13.6 233.43 7 268.75 8.8c23.92.02 77.2 12.42 96.02 26.43 33 24 50.68 58.04 51.9 96.85 1.82 38.98-14.6 68.68-34.7 87.2"/>
        <path fill="#FFF" d="M130.4 215s-23.13 70.03 21.44 81.97l16.25 93.66c17.1 73.72 154.4 73.77 174.6 0l16.2-93.66c45.7-12.2 22.5-82 22.5-82z"/>
        <path fill="none" stroke="#000" stroke-width="12.5" d="M129.66 112.27c-7.75 6.78-6.77 16.97-5.38 32.2 1.1 11.55 8.48 22.93 8.87 33.5 2.7 22.27-3.88 44.56-6.98 62.78-2.13 20.92 3.88 38.95 11.63 45.92 7.75 6.88 17.76 9.73 28.27 12.94 9.55 2.5 14.5 6.9 21.73 12.3 8.6 9.2 10.66 16.7 10.46 26m183.8-226.1c7.75 6.8 6.77 17 5.38 32.2-1.1 11.6-8.48 23-8.87 33.5-2.7 22.3 3.88 44.6 6.98 62.8 2.13 21-3.88 39-11.63 46-7.75 6.9-21.94 10.6-28.27 12.9-7.37 2.6-14.92 7.3-21.72 12.7-8.2 7.9-10.66 16.3-10.47 25.6"/>
        <path fill="none" stroke="#000" stroke-width="12.5" d="M151.82 296.96c6.94 16.8 14.3 33.16 15 50.37-3.2 13.88-2.23 30.25 1.24 43.3 4.44 17.9 21.78 39.12 39.13 46.2 17.7 6.45 28.8 8.12 48.7 8.12"/>
        <path fill="none" stroke="#000" stroke-width="12.5" d="M358.92 296.96c-6.94 16.8-14.3 33.16-14.98 50.37 3.2 13.87 2.22 30.25-1.25 43.3-4.5 17.9-22 38.5-39.4 45.58-17.4 7.1-28.5 8.8-48.3 8.8"/>
        <path stroke="#000" stroke-width="1pt" d="M251.9 245.7c-9.7 7.38-11.86 9.86-17.22 18.02-1.94 3.15-5.56 10.5-6.55 15.44-1 4.94-1.73 12.1-1.72 15.9.1 12.85 4.1 20.9 8.6 20.63 4-.5 9.1-4.7 16.8-14.1m7.1-55.7c9.7 7.3 11.9 9.8 17.2 18 2 3.1 5.6 10.5 6.6 15.4s1.8 12.1 1.7 15.9c0 12.8-4.1 20.9-8.5 20.6-4-.5-9.1-4.7-16.8-14.1m-89.5-112.3c13.5-2.4 26.5-3.9 40-5.4 17.6-4.5 26.5 15.6 21.7 30.8-6.1 13.4-14.7 25.2-24.5 36.6-7.6 8.6-16.7 9.9-25.4 7-7-2-13.4-6.3-20.4-16.3-3-8.6-5.6-13.1-9.5-23.7-3.02-9.9 1.7-24.6 18.3-29.2zm172.1 0c-13.4-2.4-26.5-3.9-39.9-5.4-17.6-4.5-26.5 15.6-21.6 30.8 6.1 13.4 14.7 25.2 24.6 36.6 7.7 8.6 16.8 9.9 25.4 7 7-2 13.5-6.3 20.4-16.3 3.1-8.6 5.7-13.1 9.6-23.7 3.1-9.9-1.7-24.6-18.3-29.2z"/>
        <path fill="none" stroke="#000" stroke-width="6.25" d="M169.23 304.53c5.7 13.34 7.45 18.4 11.55 31.72 3.5 12.3 4.8 19.8 6.95 37.26m153.37-69.7c-5.7 13.4-7.46 18.4-11.57 31.7-3.5 12.3-4.78 19.8-6.94 37.3"/>
        <path fill="none" stroke="#000" stroke-width="5" d="M193.52 335.73c14.7 9.03 40.16 10.42 62.95 10 25.4-.12 47.13-1.95 61.4-10.6m-119.2 24.15c16.23 10.2 35.33 13.7 57.32 12.88 22.8-.56 40.3-2.48 56-13.17"/>
        <path fill="none" stroke="#000" stroke-width="6.25" d="M186.9 371.64c17.36 20.95 41.6 24.6 69.17 25.32 29.5 1.08 59.16-10.65 66.8-25.3"/>
        <path stroke="#000" stroke-width="5" d="M198.44 340.26l-.4 41.2m13.93-36.83l-.2 44.12m15.2-42.25l-.43 46.2m13.96-45.16l-.22 46.83m15.4-46.4v46.82m14.57-47.1l.2 46.8m12.92-48.1l.4 46m14.8-48.5l.2 44.1m13.53-49.6l.4 41.6"/>
      </svg>
    ]],
    instructionsSvg = [[
        <svg viewBox="0 0 500 300">
        <rect width="500" height="300" style="stroke: rgb(0, 0, 0); fill: rgb(171, 171, 171);"/>
        <text style="fill: rgb(51, 51, 51); font-family: Arial, sans-serif; font-size: 14px; white-space: pre;" x="195.012" y="12.711" bx:origin="-2.298804 0.000011">INSTRUCTIONS</text>
        <text style="white-space: pre; fill: rgb(51, 51, 51); font-family: Arial, sans-serif; font-size: 11.6px;" x="58.856" y="60.698" transform="matrix(0.42815, 0, 0, 0.42815, -21.666808, -5.858888)">Command List          <tspan x="58.85599899291992" dy="1em">​</tspan>   <tspan x="58.85599899291992" dy="1em">​</tspan>/goto<tspan x="58.85599899291992" dy="1em">​</tspan>/convert<tspan x="58.85599899291992" dy="1em">​</tspan>/debug<tspan x="58.85599899291992" dy="1em">​</tspan>/setMaxSpaceSpeed /setMSP<tspan x="58.85599899291992" dy="1em">​</tspan>/setMaxPitch /setMP<tspan x="58.85599899291992" dy="1em">​</tspan>/setMaxRoll /setMR<tspan x="58.85599899291992" dy="1em">​</tspan>/shield <tspan x="58.85599899291992" dy="1em">​</tspan>/space <tspan x="58.85599899291992" dy="1em">​</tspan>/setHover<tspan x="58.85599899291992" dy="1em">​</tspan>/atp<tspan x="58.85599899291992" dy="1em">​</tspan><tspan x="58.85599899291992" dy="1em">​</tspan><tspan x="58.85599899291992" dy="1em">​</tspan>/alt /altitude<tspan x="58.85599899291992" dy="1em">​</tspan><tspan x="58.85599899291992" dy="1em">​</tspan><tspan x="58.85599899291992" dy="1em">​</tspan>/orbitAlt<tspan x="58.85599899291992" dy="1em">​</tspan>/radar<tspan x="58.85599899291992" dy="1em">​</tspan>/unit<tspan x="58.85599899291992" dy="1em">​</tspan>/agg<tspan x="58.85599899291992" dy="1em">​</tspan>/aggAlt<tspan x="58.85599899291992" dy="1em">​</tspan><tspan x="58.85599899291992" dy="1em">​</tspan></text>
        <text style="white-space: pre; fill: rgb(51, 51, 51); font-family: Arial, sans-serif; font-size: 11.6px;" x="23.487" y="213.779" transform="matrix(0.549728, 0, 0, 0.549728, -9.379023, 53.990087)">Alt-1 Toggle AP -- Toggle Autopilot<tspan x="23.48699951171875" dy="1em">​</tspan>Alt-2 Altitude Hold -- Toggles Alt hold. /alt to set altitude or pressing w/s will set to surrent altitude. <tspan x="23.48699951171875" dy="1em">​</tspan>Alt-3 Orbital Hold -- Toggle Orbital hold: Orbits in your current direction. /orbitAlt to set Altitude<tspan x="23.48699951171875" dy="1em">​</tspan>Alt-4 Radial Hold -- Radial Out: Up, Radial In: Down, Camera Aim: aims where you look<tspan x="23.48699951171875" dy="1em">​</tspan>Alt-5 Engine Mode -- All,Primary,Hybrid, Locked: See Advanced Engine control <tspan x="23.48699951171875" dy="1em">​</tspan>Alt-6 Slow Flat -- Toggles auto leveling below 200km/h<tspan x="23.48699951171875" dy="1em">​</tspan>Alt-7 AR Mode -- Planets,Moons,Vectors <tspan x="23.48699951171875" dy="1em">​</tspan>Alt-8 Rotation Damp. -- Toggle rotation dampening (adjusters stop you from spinning or not) <tspan x="23.48699951171875" dy="1em">​</tspan>Alt-9 Instructions -- toggle this Menu<tspan x="23.48699951171875" dy="1em">​</tspan> <tspan x="23.48699951171875" dy="1em">​</tspan>Alt-Shift-2 Follow Mode -- Remote use only. Ship will follow you when you are more then 200m away <tspan x="23.48699951171875" dy="1em">​</tspan>    <tspan x="23.48699951171875" dy="1em">​</tspan>G - Parking -- land/lock brakes. No throttle control when parked.<tspan x="23.48699951171875" dy="1em">​</tspan></text>
        <text style="white-space: pre; fill: rgb(51, 51, 51); font-family: Arial, sans-serif; font-size: 11.6px;" x="339.597" y="26.326">Advanced Engine Setup</text>
        <text style="fill: rgb(51, 51, 51); font-family: Arial, sans-serif; font-size: 10px; white-space: pre;" x="343.189" y="39.422" transform="matrix(0.755404, 0, 0, 0.755404, 41.099927, 11.001836)">You can have 3 groups of rear facing engines and the ship<tspan x="343.1889953613281" dy="1em">​</tspan>will control the throttles to them independently.<tspan x="343.1889953613281" dy="1em">​</tspan>You can do this with same engine rarity or different.<tspan x="343.1889953613281" dy="1em">​</tspan>Significant fuel savings when using Freight/Military combo.<tspan x="343.1889953613281" dy="1em">​</tspan><tspan x="343.1889953613281" dy="1em">​</tspan>Also its separate from space and Atmo<tspan x="343.1889953613281" dy="1em">​</tspan>so 3 Atmo groups, 3 space Groups<tspan x="343.1889953613281" dy="1em">​</tspan><tspan x="343.1889953613281" dy="1em">​</tspan>You must tag the engine groups(lowercase):<tspan x="343.1889953613281" dy="1em">​</tspan>'primary' -- Main engine, largest or most fuel efficient.<tspan x="343.1889953613281" dy="1em">​</tspan>'secondary' -- middle engines, next size down<tspan x="343.1889953613281" dy="1em">​</tspan>'tertiary' -- least fuel efficient or smallest engines<tspan x="343.1889953613281" dy="1em">​</tspan><tspan x="343.1889953613281" dy="1em">​</tspan>If you have 6 L atmo engines you can just do 3 groups of 2<tspan x="343.1889953613281" dy="1em">​</tspan>even if they are all same rarity/type. the fuel savings will be<tspan x="343.1889953613281" dy="1em">​</tspan>minimal in this case but the performance will be the same.<tspan x="343.1889953613281" dy="1em">​</tspan><tspan x="343.1889953613281" dy="1em">​</tspan>If you only want 2 engine groups, just use:<tspan x="343.1889953613281" dy="1em">​</tspan>'primary'<tspan x="343.1889953613281" dy="1em">​</tspan>'secondary'<tspan x="343.1889953613281" dy="1em">​</tspan><tspan x="343.1889953613281" dy="1em">​</tspan>The ship will use your primary thrust to achieve the desired<tspan x="343.1889953613281" dy="1em">​</tspan>speed first before kicking in the secondaries, and lastly the<tspan x="343.1889953613281" dy="1em">​</tspan>tertiary engine group.<tspan x="343.1889953613281" dy="1em">​</tspan><tspan x="343.1889953613281" dy="1em">​</tspan>                               Engine Modes (Alt-5)<tspan x="343.1889953613281" dy="1em">​</tspan>'All' - Use all engines equally, none of the above control.<tspan x="343.1889953613281" dy="1em">​</tspan>'Primary' - use primary engines only, disables other groups<tspan x="343.1889953613281" dy="1em">​</tspan>'Hybrid' - The above mentioned advanced control<tspan x="343.1889953613281" dy="1em">​</tspan>'Locked' - Locks primaries to 100%, throttle controls others.<tspan x="343.1889953613281" dy="1em">​</tspan><tspan x="343.1889953613281" dy="1em">​</tspan></text>
        <rect x="294" y="28" width="3" height="250" style="stroke: rgb(0, 0, 0);"/>
        <text style="white-space: pre; fill: rgb(51, 51, 51); font-family: Arial, sans-serif; font-size: 11.6px;" x="58.856" y="60.698" transform="matrix(0.42815, 0, 0, 0.42815, 50.255502, -5.858888)">Description           <tspan x="58.85599899291992" dy="1em">​</tspan>   <tspan x="58.85599899291992" dy="1em">​</tspan>-- set target to temp point<tspan x="58.85599899291992" dy="1em">​</tspan>-- converts a POS to world coords<tspan x="58.85599899291992" dy="1em">​</tspan>-- toggles debug on and off <tspan x="58.85599899291992" dy="1em">​</tspan>-- set Max Space Speed in km/h <tspan x="58.85599899291992" dy="1em">​</tspan>-- set Max Pitch Degree <tspan x="58.85599899291992" dy="1em">​</tspan>--  set Max Roll Degree <tspan x="58.85599899291992" dy="1em">​</tspan>--enable or disable auto shield management<tspan x="58.85599899291992" dy="1em">​</tspan>--toggle if ship is space capable<tspan x="58.85599899291992" dy="1em">​</tspan>--set hover height when out of parking mode<tspan x="58.85599899291992" dy="1em">​</tspan>-- enable or disable atmo Auto throttle <tspan x="58.85599899291992" dy="1em">​</tspan>protection. prevents accelerating<tspan x="58.85599899291992" dy="1em">​</tspan>past atmo burn speed<tspan x="58.85599899291992" dy="1em">​</tspan>--set specific altitude hold level. pressing <tspan x="58.85599899291992" dy="1em">​</tspan>any movement keys after entering this will<tspan x="58.85599899291992" dy="1em">​</tspan>override this to your current altitude.<tspan x="58.85599899291992" dy="1em">​</tspan>--set TargetOrbitAlt    <tspan x="58.85599899291992" dy="1em">​</tspan>--Toggle Radar Widget  <tspan x="58.85599899291992" dy="1em">​</tspan>--Toggle Control Unit Widget<tspan x="58.85599899291992" dy="1em">​</tspan>--Toggle AGG on/off<tspan x="58.85599899291992" dy="1em">​</tspan>--set Agg Altitude </text>
        <text style="white-space: pre; fill: rgb(51, 51, 51); font-family: Arial, sans-serif; font-size: 11.6px;" x="58.856" y="60.698" transform="matrix(0.42815, 0, 0, 0.42815, 155.591634, -5.858888)">Usage Sample (commands not case sensitive)          <tspan x="58.85599899291992" dy="1em">​</tspan>   <tspan x="58.85599899291992" dy="1em">​</tspan>/goto ::pos{0,2,8.6408,80.3893,22354.4102}<tspan x="58.85599899291992" dy="1em">​</tspan>/convert ::pos{0,2,8.6408,80.3893,22354.4102}<tspan x="58.85599899291992" dy="1em">​</tspan>/debug<tspan x="58.85599899291992" dy="1em">​</tspan>/setMSP 20000<tspan x="58.85599899291992" dy="1em">​</tspan>/setMP 45<tspan x="58.85599899291992" dy="1em">​</tspan>/setMR 35<tspan x="58.85599899291992" dy="1em">​</tspan>/shield<tspan x="58.85599899291992" dy="1em">​</tspan>/space<tspan x="58.85599899291992" dy="1em">​</tspan>/setHover 20<tspan x="58.85599899291992" dy="1em">​</tspan>/atp<tspan x="58.85599899291992" dy="1em">​</tspan><tspan x="58.85599899291992" dy="1em">​</tspan><tspan x="58.85599899291992" dy="1em">​</tspan>/alt 3000<tspan x="58.85599899291992" dy="1em">​</tspan><tspan x="58.85599899291992" dy="1em">​</tspan><tspan x="58.85599899291992" dy="1em">​</tspan>/orbitAlt 10000<tspan x="58.85599899291992" dy="1em">​</tspan>/radar<tspan x="58.85599899291992" dy="1em">​</tspan>/unit<tspan x="58.85599899291992" dy="1em">​</tspan>/aggalt 5000<tspan x="58.85599899291992" dy="1em">​</tspan>/agg</text>
      </svg>
    ]]
}

--##################################################
--src\\hud\\static_css.lua
--##################################################

function rgbToHsl(r, g, b)
    -- Converts RGB (0-255) to HSL (h in 0-360, s/l in 0-1, rounded to nearest hundredth)
    r, g, b = r/255, g/255, b/255
    local max, min = math.max(r, g, b), math.min(r, g, b)
    local h, s, l = 0, 0, (max + min) / 2

    if max == min then
        h = 0
        s = 0
    else
        local d = max - min
        s = l > 0.5 and d / (2 - max - min) or d / (max + min)
        if max == r then
            h = (g - b) / d + (g < b and 6 or 0)
        elseif max == g then
            h = (b - r) / d + 2
        else
            h = (r - g) / d + 4
        end
        h = h / 6
    end
    -- Round s and l to nearest hundredth
    s = math.floor(s * 100 + 0.5) / 100
    l = math.floor(l * 100 + 0.5) / 100
    return math.floor(h * 360 + 0.5), s, l
end

-- Rebuild the static CSS block (colours, font sizes) from current NEXUS theme
-- and config values.  Stored in HUD.staticCss for inclusion in each SVG frame.
function HUD.refreshStaticCss()
    --print("Refreshing Static CSS")
    local WC = P.MS.WC.value
    local WCA = P.MS.WCA.value
    local WTC = P.MS.WTC.value
    local TCA = P.MS.TCA.value
    local TTC = P.MS.TTC.value
    local BTC = P.MS.BTC.value
    local wTC = P.MS.wTC.value
    local wAC = P.MS.wAC.value
    local titleR, titleG, titleB = webColors.namedColor2RGB(P.MS.TC.value)
    local titleRGB = tostring(titleR)..","..tostring(titleG)..","..tostring(titleB)
    local titleH, titleS, titleL = rgbToHsl(titleR, titleG, titleB)
    local windowR, windowG, windowB = webColors.namedColor2RGB(WC)
    local windowRGB = tostring(windowR)..","..tostring(windowG)..","..tostring(windowB)
    local windowH, windowS, windowL = rgbToHsl(windowR, windowG, windowB)
    local windowHSL = windowH..[[,]]..(windowS * 100)..[[%,]]..(windowL * 100)..[[%]]
    --print("Window HSL: "..windowH..","..windowS..","..windowL)

    local windowTextR, windowTextG, windowTextB = webColors.namedColor2RGB(WTC)
    local windowTextH, windowTextS, windowTextL = rgbToHsl(windowTextR, windowTextG, windowTextB)
    local windowTextHSL = windowTextH..[[,]]..(windowTextS * 100)..[[%,]]..(windowTextL * 100)..[[%]]
    -- ]]..windowTextH..[[,]]..(windowTextS * 100)..[[%,]]..(windowTextL * 100)..[[

    -- Button Alpha
    local BCA = P.MS.BCA.value
    -- Button colors
    local buttonR, buttonG, buttonB = webColors.namedColor2RGB(P.MS.BC.value)
    local buttonH, buttonS, buttonL = rgbToHsl(buttonR, buttonG, buttonB)
    local buttonHSL = buttonH..[[,]]..(buttonS * 100)..[[%,]]..(buttonL * 100)..[[%]]
    -- Button border color
    local buttonborderR, buttonborderG, buttonborderB = webColors.namedColor2RGB(P.MS.BBC.value)
    local buttonborderH, buttonborderS, buttonborderL = rgbToHsl(buttonborderR, buttonborderG, buttonborderB)
    local buttonborderHSL = buttonborderH..[[,]]..(buttonborderS * 100)..[[%,]]..(buttonborderL * 100)..[[%]]
    -- Button text color
    local buttonTextR, buttonTextG, buttonTextB = webColors.namedColor2RGB(P.MS.BTC.value)
    local buttonTextH, buttonTextS, buttonTextL = rgbToHsl(buttonTextR, buttonTextG, buttonTextB)
    local buttonTextHSL = buttonTextH..[[,]]..(buttonTextS * 100)..[[%,]]..(buttonTextL * 100)..[[%]]

    local HUDConfig = HUD.Config
    HUD.staticCSS = {
        gradientDefs = [[
            ]]..gradient('mainBg', {
                [0] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 40)..'%,10%)',
                [100] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 40)..'%,5%)',
            }, true)..[[
            ]]..gradient('bg', {
                [0] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 30)..'%,15%)',
                [100] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 30)..'%,10%)',
            }, true)..[[
            ]]..gradient('bgTransparent', {
                [0] = {'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 40)..'%,15%)', 0.5},
                [100] = {'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 40)..'%,10%)', 0.5},
            }, true)..[[
            ]]..gradient('bgStroke', {
                [10] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 50)..'%,50%)',
                [90] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 40)..'%,40%)',
            }, true)..[[
            ]]..gradient('fadeToBg', {
                [60] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 40)..'%,20%)',
                [90] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 40)..'%,15%)',
            }, true)..[[
            ]]..gradient('fadeToBgStroke', {
                [60] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 50)..'%,50%)',
                [90] = 'hsl('..HUDConfig.mainHue..','..(HUDConfig.saturation * 40)..'%,15%)',
            }, true)..[[
        ]],
        menuCss = [[
            .mainMenu {
                font-size: ]]..(HUDConfig.scaleMultiplier * 11)..[[px;
                font-family: Arial;
            }
            .mainMenu text {
                alignment-baseline: middle;
                text-shadow: none;
                stroke-width: 0;
                white-space: pre;
                fill: hsl(]]..windowTextHSL..[[);
                text-anchor: start;
            }
            .menuOption text {
                alignment-baseline: central;
            }
            text.valueText {
                text-anchor: end;
            }
            
            /* Arrows and shapes */
            .mainMenu path {
                fill: hsla(]]..buttonborderHSL..[[,0.5);
            }

            /* hover */
            [data-hover=true] text {
                fill: hsl(]]..buttonTextHSL..[[);
            }
            [data-hover=true] rect {
                fill: hsla(]]..buttonHSL..[[,]]..BCA..[[);
            }
            [data-hover=true] path {
                fill: hsla(]]..buttonborderH..[[,]]..(buttonborderS * 100)..[[%,]]..[[50]]..[[%,0.7);
            }
            [data-hover=true] rect.separator {
                fill: hsl(]].."300,50,50"..[[);
            }

            /* active selected option */
            [data-active=true] rect.separator {
                fill: hsl(]]..buttonTextHSL..[[);
            }
                
            /* active hover */
            [data-active=true][data-hover=true] rect {
            }

            rect.inputHold {
                fill: hsl(0,0%,75%)
            }

            text.outlined {
                /* text-shadow: 0 0 1vh white; */
            }
            
            /* line to separate sections */
            rect.separator {
                fill: hsl(]]..buttonborderHSL..[[);
            }
            
            /* unchecked checkbox */
            rect.checkBox {
                fill: hsla(]]..buttonTextH..[[,]]..(buttonTextS * 100)..[[%,]]..[[40]]..[[%,0.1);
            }
            /* checked checkbox */
            rect.checkBox.checked {
                fill: hsla(]]..buttonTextHSL..[[,1);
            }
            rect.editableBg {
                fill: hsla(0,0%,0%,0.3);
            }
            rect.editableGlyph {
                fill: hsl(0,0%,95%);
            }

            .menuLegendGlyph {
                overflow: visible;
            }
            text.menuLegendText {
            }
            text.menuLegendKey {
                fill: hsla(]]..buttonborderH..[[,]]..(buttonborderS * 100)..[[%,]]..[[50]]..[[%,0.6);
                text-anchor: end;
            }
            path.menuLegendKey {
                fill: hsla(]]..buttonborderH..[[,]]..(buttonborderS * 100)..[[%,]]..[[50]]..[[%,0.6);
            }
            .menuLegend[data-active=true] text, .menuLegend[data-active=true] path {
                fill: hsla(]]..buttonborderH..[[,]]..(buttonborderS * 100)..[[%,]]..[[90]]..[[%,1);
            }
        ]],
        css = [[
            .widget {
                position: absolute;
                white-space: pre;
                font-size: ]]..(HUDConfig.scaleMultiplier * 11)..[[px;
                font-family: Arial;
                color: hsl(]]..windowTextHSL..[[);
                background-color: hsla(]]..windowHSL..[[,]]..WCA..[[);
                border:0.1vh;
                border-style: solid;
                border-color: hsl(]]..buttonborderHSL..[[);
                /* text-shadow: 0.2vh 0.2vh 1vh black; */
                padding: ]]..(HUDConfig.scaleMultiplier * 5)..[[px;
            }
            .widget.alert {
                border-color: hsl(16,100%,50%);
            }
            .radarRow {
                display: relative;
                height: 1.2vh;
            }
            .radarText {
                position: absolute;
                overflow: hidden;
            }

            .coreInfo {
                text-align: center;
            }

            .dottext {
                position:fixed; width:6vh; height:6vh; left:-6vh; top:-6vh; border-radius:1vh;
            }
            .dot {
                position:fixed; width:3vh; height:3vh; left:-1.5vh; top:-1.5vh; border-radius:1vh;
            }
            .retacleLarge {
                position:fixed; width:9vh; height:9vh; left:-4.5vh; top:-4.5vh; border-radius:1vh;
            }
            .planets {
                position:absolute; width:2vh; height:2vh; left:-1vh; top:-1vh; border-radius:1vh;
            }
            .ptext {
                position:absolute; width:3vh; height:3vh; left:-1.5vh; top:-3vh; border-radius:1vh;
            }
            .mtext {
                position:absolute; width:3vh; height:3vh; left:-1.5vh; top:3vh; border-radius:1vh;
            }
            .debugInfo {
                position:absolute; top:17vh; right:76vw; width:10vw; padding-left: 0.5vh; padding-top: 0.5vh; padding-bottom: 0.5vh; padding-right: 0.5vh; border:0.1vh; border-style: solid; border-color: orangered; background-color: hsla(]]..windowHSL..[[,]]..WCA..[[);
            }
            .collision {
                position:fixed; top:94vh; right:80vw; width:18vw; padding-left: 1vh; padding-top: 1vh; padding-right: 1vh; padding-bottom: 1vh; border:0.1vh; border-style: solid; border-color: orangered; 
            }
            .radar1 {
                position:absolute; top:83vh; right:25vw; width:12vw; padding-left: 1vh; padding-right: 1vh; padding-top: 1vh; padding-bottom: 1vh; border:0.1vh; border-style: solid; border-color: ivory;
            }
            .radar2 {
                position:absolute; top:83vh; right:38vw; width:12vw; padding-left: 1vh; padding-right: 1vh; padding-top: 1vh; padding-bottom: 1vh; border:0.1vh; border-style: solid; border-color: ivory;
            }
            .radar3 {
                position:absolute; top:83vh; right:51vw; width:12vw; padding-left: 1vh; padding-right: 1vh; padding-top: 1vh; padding-bottom: 1vh; border:0.1vh; border-style: solid; border-color: ivory;
            }
            .speedBar {
                position:absolute; width:11.5vh; height:11.5vh; left:30vh; top:-12vh; border-radius:1vh;
            }
            .throttleBar {
                position:absolute; width:11.5vh; height:11.5vh; left:35vh; top:-8vh; border-radius:1vh;
            }
            .altBar {
                position:absolute; width:11.5vh; height:11.5vh; left:-40vh; top:-12vh; border-radius:1vh;
            }
            .apAlert {
                position:fixed; top:80vh; right:45vw; width:10vw; padding-left: 1vh; padding-top: 1vh; padding-right: 1vh; padding-bottom: 1vh; border:0.2vh; border-style: solid; border-color: orangered;
            }
            .apInfo {
                position:fixed;
                top:82vh; left:30vw; width:]]..(HUDConfig.scaleMultiplier * 10)..[[vh;
                padding-left: 0.2vh; padding-top: 0.2vh; padding-right: 0.2vh; padding-bottom: 0.2vh;
                white-space: pre;
                font-size: ]]..(HUDConfig.scaleMultiplier * 1)..[[vh;
                font-family: Arial;
                color: hsl(]]..windowTextHSL..[[);
                background-color: hsla(]]..windowHSL..[[,]]..WCA..[[);
                border:0.1vh;
                border-style: solid;
                border-color: hsl(]]..buttonborderHSL..[[);
            }
            .atmoAlert {
                position:fixed;
                top:78vh; left:30vw; width:10vw;
                padding-left: 0.2vh; padding-top: 0.2vh; padding-right: 0.2vh; padding-bottom: 0.2vh;
                border:0.1vh;
            }
            .brakeAlert {
                position:fixed; top:85vh; right:45vw; width:10vw; padding-left: 1vh; padding-top: 1vh; padding-right: 1vh; padding-bottom: 1vh;
            }
            
        ]],
        insCss = [[
            .infoPanel{
                position:absolute; width:140vh; height:140; left:0vh; top:0vh; border-radius:1vh;
            }
        ]],
    }
end

--##################################################
--src\\hud\\dynamic_svg.lua
--##################################################

--function dynamicCSS()
 --   local distance = vector.dist(Planet.center)
 --   dynamicCSS = [[
 --       .planets {position:absolute; width:6vh; height:6vh; left:-3vh; top:-3vh; border-radius:1vh;
 --       }
 --   ]]
--end

function dynamicSVG()
    local gCache = globals
    local constructData = constructData
    local autoPilot = AutoPilot
    local conSpd = 0
    local maxSpd = 0
    local speedFill = 0
    local rColor = 150
    local gColor = 150
    local bColor = 150
    local maxThrottle = 100
    local curThrottle = utils.round(unit.getThrottle())
    local throttleFill = 0
    local maxAlt = 0
    local altFill = 0
    local curAlt = 0
    local tMode = 'Travel'
    local trgtDistance = 0
    
    if constructData.constructPosition ~= nil and autoPilot.target ~= nil then
        trgtDistance = printDistance((utils.round(vector.dist(autoPilot.target,constructData.constructPosition))), true)
    end
    
    if constructData.constructSpeed ~= nil then
        conSpd = utils.round(constructData.constructSpeed*3.6)
        if gCache.inAtmo then
            maxSpd = utils.round(constructData.burnSpeed*3.6)
        else
            maxSpd = utils.round(constructData.maxSpeed*3.6)
        end
        if conSpd ~= 0 and maxSpd ~= 0 then
            speedFill = utils.clamp(conSpd/maxSpd*200,0,200)
            rColor = utils.round(utils.map(utils.clamp(speedFill,170,200),170,200,150,255))
            gColor = utils.round(utils.map(utils.clamp(speedFill,170,200),170,200,150,40))
            bColor = utils.round(utils.map(utils.clamp(speedFill,170,200),170,200,150,0))
        end
            if controlMode() == 'travel' then
                throttleFill = 200*(math.abs(curThrottle)/100)
            else
                if conSpd*3.6 <= 1000 then
                    maxThrottle = 1000
                elseif conSpd*3.6 <= 5000 then
                    maxThrottle = 5000
                elseif conSpd*3.6 <= 10000 then
                    maxThrottle = 10000
                elseif conSpd*3.6 <= 20000 then
                    maxThrottle = 20000
                else
                    maxThrottle = 30000
                end
                curThrottle = utils.round(math.abs(curThrottle/100))
                throttleFill = utils.clamp(curThrottle/maxThrottle*200,0,200)
            end

            if gCache.showAltitude then
                curAlt = getAltitude()
                if gCache.inAtmo then
                    maxAlt = utils.round(constructData.body.atmoAltitude)
                    altFill = utils.clamp(curAlt/maxAlt*200,0,200)
                elseif constructData.body.hasAtmosphere and gCache.collision ~= nil and curAlt <= 100000 then
                    maxAlt = 100000
                    altFill = utils.clamp(((curAlt-constructData.body.atmoAltitude)/maxAlt)*200,0,200)
                elseif curAlt <= 100000 then
                    maxAlt = 100000
                    altFill = utils.clamp((curAlt/maxAlt)*200,0,200)
                end
            end

            tMode = controlMode()


    end
    local slow360 = (apIteration % 360)
    local fast360 = (apIteration % 60)*6

    local ripplePeriod = 90 -- how many game ticks for total animation cycle
    local ripplePadding = 0 -- padding duration where ripple stays invisible at max radius
    local rippleEasePower = 10.0 -- higher values slow more near the edge
    local ripplefadePower = 6.0 -- higher values fade more near the edge
    local ripplePhase = apIteration % ripplePeriod
    local rippleActiveDuration = math.max(1, ripplePeriod - ripplePadding)
    local rippleProgress
    if ripplePhase < rippleActiveDuration then
        rippleProgress = ripplePhase / rippleActiveDuration
    else
        rippleProgress = 1
    end
    local rippleEase = 1 - (1 - rippleProgress)^rippleEasePower
    local rippleRadius = rippleEase * 250
    local rippleOpacity
    if ripplePhase < rippleActiveDuration then
        rippleOpacity = math.max(0, 0.8 * (1 - rippleProgress)^ripplefadePower)
    else
        rippleOpacity = 0
    end

    -- <circle r="]]..string.format("%.2f", rippleRadius)..[[" fill="url(#targetRippleGradient)" opacity="]]..string.format("%.2f", rippleOpacity)..[[" />
    HUD.dynamicSVG = {
        targetReticleActive = [[
            <svg viewBox="-250 -250 500 500">
            <defs>
                <radialGradient id="targetRippleGradient" cx="50%" cy="50%" r="50%">
                    <stop offset="0%" stop-color="#000000" stop-opacity="0"/>
                    <stop offset="80%" stop-color="#000000" stop-opacity="]]..string.format("%.2f", rippleOpacity*0.5)..[["/>
                    <stop offset="100%" stop-color="#000000" stop-opacity="]]..string.format("%.2f", rippleOpacity)..[["/>
                </radialGradient>
            </defs>
            <circle r="]]..string.format("%.2f", rippleRadius)..[[" fill="url(#targetRippleGradient)"/>
            <path d="M 62.5 0 A 62.5 62.5 0 0 1 0 62.5 A 62.5 62.5 0 0 1 -62.5 0 A 62.5 62.5 0 0 1 0 -62.5 A 62.5 62.5 0 0 1 62.5 0 Z" style="fill: none; stroke-dasharray: 65; stroke-width: 15px; stroke-linecap: round;" stroke="#ffffff" transform="rotate(]]..fast360..[[)"/>
            <path d="M 62.5 0 A 62.5 62.5 0 0 1 0 62.5 A 62.5 62.5 0 0 1 -62.5 0 A 62.5 62.5 0 0 1 0 -62.5 A 62.5 62.5 0 0 1 62.5 0 Z" style="fill: none; stroke-dasharray: 65; stroke-width: 10px; stroke-linecap: round;" stroke="#ff6600" transform="rotate(]]..fast360..[[)"/>
            <circle r="12" stroke-width="3" stroke="#ffffff" fill="#ff6600" />
            </svg>
        ]],
        targetReticle2 = [[
            <svg viewBox="-77.91 -57.847 135.41 86.458" style="filter: drop-shadow(1px 1px 0px black)drop-shadow(0px 0px 2px black);">
            <text style="font-family: Arial, sans-serif; font-size: 30px; paint-order: fill; font-weight: 500; white-space: pre;" transform="matrix(0.95, 0, 0, 1.04, -3.45, 2.252)"  fill="#FFFFFF" x="-77.91" y="-30.551">]]..trgtDistance..[[</text>
            <path style="fill: none; stroke: rgb(204, 204, 204);" d="M -77.91 -22.808 L 0.342 -22.808 L 57.5 28.611"/>
            </svg>
        ]],
        targetReticle = [[
            <svg viewBox="-75 -75 150 150">
            <path d="M 62.5 0 A 62.5 62.5 0 0 1 0 62.5 A 62.5 62.5 0 0 1 -62.5 0 A 62.5 62.5 0 0 1 0 -62.5 A 62.5 62.5 0 0 1 62.5 0 Z" style="fill: none; stroke-dasharray: 65; stroke-width: 15px; stroke-linecap: round;" stroke="#ffffff" transform="rotate(]]..slow360..[[)"/>
            <path d="M 62.5 0 A 62.5 62.5 0 0 1 0 62.5 A 62.5 62.5 0 0 1 -62.5 0 A 62.5 62.5 0 0 1 0 -62.5 A 62.5 62.5 0 0 1 62.5 0 Z" style="fill: none; stroke-dasharray: 65; stroke-width: 10px; stroke-linecap: round;" stroke="#ff6600" transform="rotate(]]..slow360..[[)"/>
            <circle r="12" stroke-width="3" stroke="#ffffff" fill="#ff6600" />
            </svg>
        ]],
        speedBar = [[
            <svg viewBox="-29 -24 72 240" >
            <rect width="5" height="200" style="fill: rgb(255, 255, 255); fill-opacity: 0; paint-order: stroke; stroke: rgb(94, 94, 94);" transform="matrix(-1, 0, 0, -1, 0, 0)" x="-5" y="-200" bx:origin="0 0"/>
            <rect width="5" height="]]..speedFill..[[" style="stroke: rgb(255, 0, 0); stroke-opacity: 0; fill: rgb(]]..tonumber(rColor)..[[, ]]..tonumber(gColor)..[[, ]]..tonumber(bColor)..[[);" transform="matrix(-1, 0, 0, -1, 0, 0)" x="-5" y="-200" bx:origin="0 0"/>
            <text style="white-space: pre; fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 12px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 2px; text-anchor: middle;" x="1.4" y="-2.6" transform="matrix(1.1, 0, 0, 1, 1, 0)">]]..conSpd..[[</text>
            <text style="fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 14px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 2px; white-space: pre;" transform="matrix(0, -1, 1, 0, -102, 9.5)" x="-100" y="100">Speed</text>
            <text style="fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 10px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 1px; white-space: pre;" x="6" y="5.5">]]..maxSpd..[[</text>
            </svg>
        ]],
        throttleBar = [[
            <svg viewBox="-29 -24 72 240">
            <rect width="5" height="200" style="fill: rgb(255, 255, 255); fill-opacity: 0; paint-order: stroke; stroke: rgb(94, 94, 94);" transform="matrix(-1, 0, 0, -1, 0, 0)" x="-5" y="-200" bx:origin="0 0"/>
            <rect width="5" height="]]..throttleFill..[[" style="stroke: rgb(255, 0, 0); stroke-opacity: 0; fill: rgb(150, 150, 150);" transform="matrix(-1, 0, 0, -1, 0, 0)" x="-5" y="-200" bx:origin="0 0"/>
            <text style="white-space: pre; fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 12px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 2px; text-anchor: middle;" x="1.4" y="-2.6" transform="matrix(1.1, 0, 0, 1, 1, 0)">]]..curThrottle..[[</text>
            <text style="fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 14px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 2px; white-space: pre;" transform="matrix(0, -1, 1, 0, -102, 9.5)" x="-100" y="100">Throttle</text>
            <text style="fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 10px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 1px; white-space: pre;" x="6" y="5.5">]]..maxThrottle..[[</text>
            <text style="fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 10px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 1px; white-space: pre;" x="6" y="200">]]..tMode..[[</text>
            </svg>
        ]],
        altitudeBar = [[
            <svg viewBox="-29 -24 72 240">
            <rect width="5" height="200" style="fill: rgb(255, 255, 255); fill-opacity: 0; paint-order: stroke; stroke: rgb(94, 94, 94);" transform="matrix(-1, 0, 0, -1, 0, 0)" x="-5" y="-200" bx:origin="0 0"/>
            <rect width="5" height="]]..altFill..[[" style="stroke: rgb(255, 0, 0); stroke-opacity: 0; fill: rgb(150, 150, 150);" transform="matrix(-1, 0, 0, -1, 0, 0)" x="-5" y="-200" bx:origin="0 0"/>
            <text style="white-space: pre; fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 12px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 2px; text-anchor: middle;" x="1.4" y="-2.6" transform="matrix(1.1, 0, 0, 1, 1, 0)">]]..curAlt..[[</text>
            <text style="fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 14px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 2px; white-space: pre;" transform="matrix(0, -1, 1, 0, -102, 9.5)" x="-100" y="100">Altitude</text>
            <text style="fill: rgb(200, 200, 200); font-family: Bank, sans-serif; font-size: 10px; paint-order: fill; stroke: rgb(0, 0, 0); stroke-width: 1px; white-space: pre;" x="6" y="5.5">]]..maxAlt..[[</text>
            </svg>
        ]]
    }
end


--##################################################
--src\\lib\\serialize.lua
--##################################################
function serialize(v)
	if type(v) == 'table' then -- it's a table
		local tableString = '{'
		if table.isArray(v) then -- it's an array
			for k,v in ipairs(v) do
				tableString = tableString .. serializeValue(v) .. ','
			end
		else -- hashtable
			local tbl = {}
			for k,v in pairs(v) do
				--if type(k) == 'string' then k = '"' .. k .. '"' end
				table.insert(tbl, k .. '=' .. serializeValue(v))
			end
			tableString = tableString .. table.concat(tbl, ',')
		end
		tableString = tableString .. '}'
		return tableString
	else
		return serializeValue(v)
	end
end

-- Convert a Lua value to a display string for the config/debug panels.
function serializeValue(v)
	if v == nil then
		return 'nil'
	elseif type(v) == 'table' then
		return serialize(v)
	elseif type(v) == 'string' then
		return '"' .. v:format("%q") .. '"'
	elseif type(v) == 'number' then
		return v
	elseif type(v) == 'boolean' then
		return ternary(v, 'true', 'false')
	end
end

--##################################################
--src\\lib\\SVG.lua
--##################################################
svg = { }

AlignEnum = { }
AlignEnum.Middle = 'middle'

-- Input parameters
-- bool         data.visible        Button visibility
-- number       data.x              Button x coordinate
-- number       data.y              Button y coordinate
-- string       data.text           Button text content
-- number       data.height         Button height
-- number       data.width          Button width
-- number       data.padding        Inner padding to offset contents by -- Why isn't this a vec2?
-- AlignEnum    data.align          Text alignment - Only AlignEnum.Middle supported atm
-- number       data.fontSize       Font size in %
-- number       data.activeUpdate   Function to call every update which returns button active bool
-- number       data.rounding       The background rectangle rounding
-- bool         data.active         Button active state
-- bool         data.hover          Button hover state
-- [str,bool]   data.dataAttributes Array of additional data attributes with bool states
-- string       data.svg            Custom svg

-- Output parameters (written to)
-- number       data.screenX        Screen x position
-- number       data.screenY        Screen y position
function svg.BuildButton(data)
	local svgTag = ''
    -- Back out if not visible
	if data.visible == false then return svgTag end

    -- Set some defaults in case nils
	if data.height == nil then data.height = 3 end
	if data.width == nil then data.width = 3 end
	if data.padding == nil then data.padding = 1 end
	if data.x == nil then data.x = 0 end
	if data.y == nil then data.y = 0 end

    -- Update screen position
	data.screenX = data.x
	data.screenY = data.y

    -- Content position
	local btx = data.screenX + data.padding
	local bty = data.screenY + data.padding

    -- Call .activeUpdate if it exists
	if data.activeUpdate ~= nil then
		data.active = data.activeUpdate(data)
	end

    -- Classes
	local class = 'uiButton'
	if data.disabled then class = class .. ' disabled' end
	if data.class then class = class .. ' ' .. data.class end

    -- Text anchor
	local textAnchor = 'text-anchor: start;'
	if data.align == AlignEnum.Middle then
		btx = data.screenX + data.width / 2
		textAnchor = 'text-anchor: middle;'
	end

    -- Font size
	local fontSize = ''
	if data.fontSize ~= nil then fontSize = 'font-size: '..data.fontSize..'%; ' end

    -- Rounding
	local r = ternary(data.rounding == nil, '', rx(data.r))

    -- Data-attributes
	local active = 'data-active="'.. ternary(data.active, 'true', 'false') .. '"'
	local hover = 'data-hover="'.. ternary(data.hover, 'true', 'false') .. '"'
    
    -- Additional data-attributes
	local dataStrings = {}
	if data.dataAttributes ~= nil then
		for dataName,state in pairs(data.dataAttributes) do
			table.insert(dataStrings, 'data-'..dataName..'="'..ternary(state, 'true', 'false')..'"')
		end
	end
	local dataString = table.concat(dataStrings, ' ')

    -- Build the SVG
    -- Group for easier targeting
	svgTag = svgTag .. '<g class="'..class..'" '..active..' '..hover..' '..dataString..'>'
    -- Background rectangle
	svgTag = svgTag .. '<rect'..r..' x="'..(data.screenX)..'vh" y="'..(data.screenY)..'vh" width="'..(data.width)..'vh" height="'..(data.height)..'vh" />'
	-- Text
    if data.text ~= nil then
		svgTag = svgTag .. '<text style="'..fontSize..textAnchor..'" x="'..(btx*0.54)..'%" y="'..(bty)..'%">'..(data.text)..'</text>'
	end
    -- Custom SVG
	if data.svg ~= nil then
		svgTag = svgTag .. '<svg x="'..(data.screenX)..'vh" y="'..(data.screenY)..'vh">'..(data.svg)..'</svg>'
	end
	svgTag = svgTag .. '</g>\n'
	return svgTag
end

-- Build an SVG <text> element from a data table.
-- Supported fields: x, y, fontSize, fill, textAnchor, dominantBaseline, content.
function text(data)
	if data == nil then data = {} end
	if data.x == nil then data.x = 0 end
	if data.y == nil then data.y = 0 end
	local dataString = dataString(data.dataParameters)
	local class = class(data.class)
    local svgTag = '<text'..class..''..dataString..' x="'..(data.x)..'%" y="'..(data.y)..'%">'..(data.text)..'</text>'
    if data.outlined then
        class = class('outlined')
        svgTag = svgTag .. '<text'..class..''..dataString..' x="'..(data.x)..'%" y="'..(data.y)..'%">'..(data.text)..'</text>'
    end
	return svgTag
end

-- Create a <rect> svg element
function rect(data)
	if data.x == nil then data.x = 0 end
	if data.y == nil then data.y = 0 end
	if data.width == nil then data.width = 3 end
	if data.height == nil then data.height = 3 end
	local dataString = dataString(data.dataParameters)
	local class = class(data.class)
	return '<rect'..class..''..dataString..' x="'..(data.x)..'vh" y="'..(data.y)..'vh" width="'..(data.width)..'vh" height="'..(data.height)..'vh" />'
end

-- Return the CSS class attribute string for a list of class names.
-- Handles both string and table inputs.
function class(class)
	local classes = {}
	if class ~= nil then
		if type(class) == 'table' then
			table.add(classes, class)
		elseif type(class) == 'string' then
			table.insert(classes, class)
		end
	end
	local class = ''
	if #classes > 0 then
		class = ' class="'..(table.concat(classes, ' '))..'"'
	end
	return class
end

-- Serialise a Lua table of SVG data attributes into a 'data-*' attribute string.
-- Used to embed click-handler context into SVG button elements.
function dataString(dataParameters)
	local data = {}
	if dataParameters ~= nil then
		for dataName,dataValue in pairs(dataParameters) do
			local dataVal = dataValue
			if type(dataValue) == 'boolean' then
				dataVal = ternary(dataValue, 'true', 'false')
			end
			table.insert(data, ' data-'..dataName..'="'..dataVal..'"')
		end
		return table.concat(data, ' ')
	else
		return ''
	end
end


-- Build an SVG <linearGradient> definition element.
-- data is an array of {offset, color, opacity} stop tables.
function gradient(id, data, vertical)
	if vertical == nil then vertical = false end
	local coords = ternary(vertical,
		'x1="0%" y1="0%" x2="0%" y2="100%"',
		'x1="0%" y1="0%" x2="100%" y2="0%"'
	)
	local def = '<linearGradient id="'..id..'"'..coords..'>'
	local stopKeys = table.keys(data)
	table.sort(stopKeys)
	for i,k in ipairs(stopKeys) do
		local stop = k
		local val = data[k]
		if type(val) == 'table' then
			val = data[k][1]
			local opacity = data[k][2]
			def = def .. '<stop offset="'..stop..'%" stop-color="'..val..'" stop-opacity="'..opacity..'" />'
		else
			def = def .. '<stop offset="'..stop..'%" stop-color="'..val..'" />'
		end
	end
	def = def .. '</linearGradient>'
	return def
end

-- Return an SVG rx/ry attribute string for rounded rectangle corners, or '' if v is nil.
function rx(v) if v == nil then return '' else return ' rx="'..v..'" ry="'..v..'"' end end

--##################################################
--src\\version.lua
--##################################################
branch = {
    alpha = 'Alpha',
    beta = 'Beta',
    release = 'Release'
}

version = {
    major = 4,
    minor = 0,
    branch = branch.alpha
}

-- Return the autopilot version as a human-readable string (e.g. '1.3.5 beta').
function getVersionString()
    return version.major .. '.' .. version.minor .. ' ' .. version.branch
end

-- Return the autopilot version as a comparable integer (major*1000 + minor).
function getVersionNumber()
    return version.major * 1000 + version.minor
end
