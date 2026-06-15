---widget--custom8.lua
---Widget slot 8
---
---WHAT IS THIS FILE?
---  Additional HUD panel slot.
---  Loaded and managed by the NEXUS WidgetsPlusPlus framework.
---
---NEXUS WIDGET INTERFACE
---  Every widget must expose a table returned by WidgetsPlusPlusCustom.new().
---  Required methods:
---    new(core,unit,DB,antigrav,warpdrive,shield,switch,player,telemeter)
---      Called once at startup.  Receives the same linked-element references
---      as the master script so each widget can read construct/player data.
---    onUpdate()        -- called every game tick
---    SVG_Update()      -- returns an HTML/SVG string for the screen render
---    onActionStart(a)  -- fired when the player presses a mapped key
---    onActionStop(a)   -- fired when the player releases a mapped key
---    saveData()        -- persist widget state to the databank before shutdown
---    onWOpen/Close/Scale() -- called when the widget window is shown/hidden/resized
---
---NEXUS COLOURS
---  Use P.MS.TC.value (TITLE_COLOR), P.MS.BC.value (BACKGROUND_COLOR), etc.
---  for consistent theming across all widgets.  See the NEXUS.conf file for
---  the full colour palette.

--widget--custom8.lua Ultimate Racing++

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

local delay = 0
local widget_font = "Play"
local utils = require("cpml/utils")

WidgetsPlusPlusCustom = {}
WidgetsPlusPlusCustom.__index = WidgetsPlusPlusCustom

-- Construct the Ultimate Racing++ flight-control widget.
-- This widget overrides NEXUS flight output entirely via flushOverRide when active,
-- providing mouse-look control with optional pitch/roll stabilisation.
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

    self.name = 'ULTIMATE RACING++ -- name of the widget
    self.SVGSize = {x=275, y=380} -- size of the window to fit the svg, in pixels
    self.pos = {x=200, y=250}
    self.class = 'widgetnopadding'  --class = "widgets" (only svg)/ class = "widgetnopadding" (NEXUS widget style)
    self.draggable = true  --allow widget to be dragged
    self.fixed = false  --prevent widget from going over others
    self.title = "ULTIMATE RACING++"
    self.scalable = true

    self.active = false
    self.minimized = false

    self.moveX = 0
    self.moveY = 0
    self.moveZ = 0
    self.boost = 0

    -- Flight-assist mode flags (all persist via saveData/loadData to 'MCFlight' key)
    self.rollLock  = false  -- when true: automatically levels roll when no roll input
    self.pitchLock = false  -- when true: automatically levels pitch when no pitch input
    self.sport     = false  -- sport mode: forward key always applies full throttle
    self.autoBrake = false  -- automatically applies brakes when forward key released
    self.altLock   = false  -- hold lockedAlt altitude above ground
    self.lockedAlt = -1     -- target altitude in metres (-1 = not yet set)

    self.rollInput = 0
    self.pitchInput = 0
    self.previousDeltaY = 0
    self.yawInput = 0
    self.previousDeltaX = 0
    self.invertInput = false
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

---Restore persisted widget state from databank key 'MCFlight'.
---Single-letter keys minimise databank storage (DU limit is ~30 kB total):
---  a=active, r=rollLock, p=pitchLock, s=sport, au=autoBrake, i=invertInput, al=altLock.
function WidgetsPlusPlusCustom.loadData(self)
    local load = Data:getData("MCFlight") ~= nil and Data:getData("MCFlight") or nil
    if load then
        self.rollLock = load.r or self.rollLock
        self.pitchLock = load.p or self.pitchLock
        self.sport = load.s or self.sport
        self.autoBrake = load.au or self.autoBrake
        self.active = load.a or self.active
        self.invertInput = load.i or self.invertInput
        self.altLock = load.al or self.altLock
    end
end
--
function WidgetsPlusPlusCustom.saveData(self)
    if Data then
        local save = {a=self.active, r=self.rollLock, p=self.pitchLock, s=self.sport, au=self.autoBrake, i=self.invertInput, al=self.altLock}
        Data:setData("MCFlight",save)
    end
end

-- Route key-press events to the racing flight model when active.
-- W/S=throttle, A/D or Q/E=strafe/roll, Space=boost; mouse delta handled in flushOverRide.
function WidgetsPlusPlusCustom.onActionStart(self, action)
    --DUSystem.print(action)
    if self.active == true then
        if action == 'option1' then
        elseif action == 'option2' then
        elseif action == 'option3' then
        elseif action == 'option4' then
        elseif action == 'option5' then
        elseif action == 'option6' then
        elseif action == 'option7' then
        elseif action == 'option8' then
        elseif action == 'option9' then
        elseif action == 'speedup' then
            
        elseif action == 'speeddown' then
            
        elseif action == 'stopengines' then
            
        elseif action == 'forward' then
            self.moveY = 1
            brakeInput = 0
        elseif action == 'backward' then
            self.moveY = -1
        elseif action == 'yawright' then
            if self.invertInput == false then
                if self.rollLock == false and self.pitchLock == false then
                    self.rollInput = 1
                else
                    self.yawInput = -1
                end
            else
                self.moveX = 1
            end
        elseif action == 'yawleft' then
            if self.invertInput == false then
                if self.rollLock == false and self.pitchLock == false then
                    self.rollInput = -1
                else
                    self.yawInput = 1
                end
            else
                self.moveX = -1
            end
        elseif action == 'right' then
            if self.invertInput == false then
                self.moveX = 1
            else
                if self.rollLock == false and self.pitchLock == false then
                    self.rollInput = 1
                else
                    self.yawInput = -1
                end
            end
        elseif action == 'left' then
            if self.invertInput == false then
                self.moveX = -1
            else
                if self.rollLock == false and self.pitchLock == false then
                    self.rollInput = -1
                else
                    self.yawInput = 1
                end
            end
        elseif action == 'straferight' then
            self.moveX = 1
        elseif action == 'strafeleft' then
            self.moveX = -1
        elseif action == 'up' then
            self.moveZ = 1
        elseif action == 'down' then
            self.moveZ = -1
        elseif action == 'groundaltitudeup' then
            
        elseif action == 'groundaltitudedown' then
            
        elseif action == 'lshift' then
            self.boost = 1
        elseif action == 'lalt' then
            --DUSystem.lockView(0)
        elseif action == 'brake' then
            
        elseif action == 'gear' then
            
        elseif action == 'light' then
            
        elseif action == 'booster' then
            self.moveY = 1
            self.boost = 1
        elseif action == 'antigravity' then
            
        elseif action == 'warp' then
        
        end
    end
end

-- Clear the corresponding input when a key is released.
-- sport mode exception: forward key release keeps moveY=1 so throttle stays on.
function WidgetsPlusPlusCustom.onActionStop(self, action)
     --DUSystem.print(action)
    if self.active == true then
        if action == 'option1' then
        elseif action == 'option2' then
        elseif action == 'option3' then
        elseif action == 'option4' then
        elseif action == 'option5' then
        elseif action == 'option6' then
        elseif action == 'option7' then
        elseif action == 'option8' then
        elseif action == 'option9' then
        elseif action == 'speedup' then
            
        elseif action == 'speeddown' then
            
        elseif action == 'stopengines' then
            
        elseif action == 'forward' then
            if self.sport == false then
                self.moveY = 0
            end
            if self.autoBrake == true then
                brakeInput = 1
            end
        elseif action == 'backward' then
            self.moveY = 0
        elseif action == 'yawright' then
            if self.invertInput == false then
                if self.rollLock == false and self.pitchLock == false then
                    self.rollInput = 0
                else
                    self.yawInput = 0
                end
            else
                self.moveX = 0
            end
        elseif action == 'yawleft' then
            if self.invertInput == false then
                if self.rollLock == false and self.pitchLock == false then
                    self.rollInput = 0
                else
                    self.yawInput = 0
                end
            else
                self.moveX = 0
            end
        elseif action == 'right' then
            if self.invertInput == false then
                self.moveX = 0
            else
                if self.rollLock == false and self.pitchLock == false then
                    self.rollInput = 0
                else
                    self.yawInput = 0
                end
            end
        elseif action == 'left' then
            if self.invertInput == false then
                self.moveX = 0
            else
                if self.rollLock == false and self.pitchLock == false then
                    self.rollInput = 0
                else
                    self.yawInput = 0
                end
            end
        elseif action == 'straferight' then
            self.moveX = 0
        elseif action == 'strafeleft' then
            self.moveX = 0
        elseif action == 'up' then
            self.moveZ = 0
            if self.altLock == true then self.lockedAlt = alt windowsShow() end
        elseif action == 'down' then
            self.moveZ = 0
            if self.altLock == true then self.lockedAlt = alt windowsShow() end
        elseif action == 'groundaltitudeup' then
            
        elseif action == 'groundaltitudedown' then
            
        elseif action == 'lshift' then
            self.boost = 0
        elseif action == 'lalt' then
            --DUSystem.lockView(1)
        elseif action == 'brake' then
            
        elseif action == 'gear' then
            
        elseif action == 'light' then
            
        elseif action == 'booster' then
            self.boost = 0
        elseif action == 'antigravity' then
            
        elseif action == 'warp' then
            
        end
    end
end

-- function WidgetsPlusPlusCustom.onActionLoop(self, action) -- uncomment to receive pressed key
--      --DUSystem.print(action)
-- end

-- Localise frequently-called math functions for performance (Lua global lookups
-- are slower than local variable lookups, which matters in a per-tick widget).
local abs, floor, asin, sqrt, cos, acos, sin, deg, atan, rad, sign, clamp, rad2deg, max, ceil = math.abs, math.floor, math.asin, math.sqrt, math.cos, math.acos, math.sin, math.deg, math.atan, math.rad, utils.sign, utils.clamp, constants.rad2deg, math.max, math.ceil

-- Euclidean length of a 3-D vector.
local function vectorLen(x,y,z)
    return sqrt(x*x+y*y+z*z)
end

-- Return the unit vector in the same direction (normalise).
local function norm(x,y,z)
    local l = sqrt(x*x + y*y + z*z)
    return x/l, y/l, z/l
end

-- Dot product of two 3-D vectors.
local function dotVec(x1,y1,z1,x2,y2,z2)
    return x1*x2 + y1*y2 + z1*z2
end

-- Cross product returning the vector perpendicular to both inputs.
local function cross(x, y, z, vx, vy, vz)
    return y*vz - z*vy, z*vx - x*vz, x*vy - y*vx
end

-- Rodrigues rotation: rotate (vx,vy,vz) by phi radians around axis (ax,ay,az).
local function rotateVec(vx, vy, vz, phi, ax, ay, az)
    local l = sqrt(ax*ax + ay*ay + az*az)
    local ux, uy, uz = ax/l, ay/l, az/l
    local cs, s = cos(phi), sin(phi)
    local m1x, m1y, m1z = (cs + ux * ux * (1-cs)), (ux * uy * (1-cs) - uz * s), (ux * uz * (1-cs) + uy * s)
    local m2x, m2y, m2z = (uy * ux * (1-cs) + uz * s), (cs + uy * uy * (1-cs)), (uy * uz * (1-cs) - ux * s)
    local m3x, m3y, m3z = (uz * ux * (1-cs) - uy * s), (uz * uy * (1-cs) + ux * s), (cs + uz * uz * (1-cs))
    return m1x*vx+m1y*vy+m1z*vz, m2x*vx+m2y*vy+m2z*vz, m3x*vx+m3y*vy+m3z*vz
end

-- Cross product (second definition; Lua scoping means this shadows the first
-- inside functions defined after this point -- same behaviour, separate local).
local function cross(x, y, z, vx, vy, vz)
    return y*vz - z*vy, z*vx - x*vz, x*vy - y*vx
end

-- Measure the construct's yaw angle (degrees) relative to the given world direction.
-- Default direction (-1,0,0) = world X-axis, used for compass heading.
local function getConstructRot(x, y, z)
    if x == nil then x, y, z = -1,0,0 end
    x, y, z = norm(x,y,z)
    local CRx, CRy, CRz = cWORx, cWORy, cWORz
    local CUx, CUy, CUz = cWOUPx, cWOUPy, cWOUPz
    local cx, cy, cz = cross(x, y, z, CUx, CUy, CUz)
    local rAx, rAy, rAz = norm(cx, cy, cz) -- rot axis
    local ConstructRot = acos(clamp(dotVec(rAx, rAy, rAz,CRx, CRy, CRz), -1, 1)) * rad2deg
    cx, cy, cz = cross(rAx, rAy, rAz, CRx, CRy, CRz)
    if dotVec(cx, cy, cz, CUx, CUy, CUz) < 0 then ConstructRot = -ConstructRot end
    return ConstructRot
end

-- Measure the construct pitch angle in degrees relative to the given up direction.
local function getConstructPitch(x, y, z)
    if x == nil then x, y, z = 0,0,1 end
    x, y, z = norm(x,y,z)
    local CRx, CRy, CRz = cWORx, cWORy, cWORz
    local CFx, CFy, CFz = cWOFx, cWOFy, cWOFz
    local cx, cy, cz = cross(x, y, z, CRx, CRy, CRz)
    local pAx, pAy, pAz = norm(cx, cy, cz) --pitch axis
    local ConstructPitch = acos(clamp(dotVec(pAx, pAy, pAz, CFx, CFy, CFz), -1, 1)) * rad2deg
    cx, cy, cz = cross(pAx, pAy, pAz, CFx, CFy, CFz)
    if dotVec(cx, cy, cz, CRx, CRy, CRz) < 0 then ConstructPitch = -ConstructPitch end
    return ConstructPitch
end

-- Measure the construct roll angle in degrees relative to the given up direction.
local function getConstructRoll(x,y,z)
    if x == nil then x, y, z = 0,0,1 end
    x, y, z = norm(x,y,z)
    local CRx, CRy, CRz = cWORx, cWORy, cWORz
    local CFx, CFy, CFz = -cWOFx, -cWOFy, -cWOFz
    local cx, cy, cz = cross(x, y, z, CFx, CFy, CFz)
    local rAx, rAy, rAz = norm(cx, cy, cz) --roll Axis
    local ConstructRoll = acos(clamp(dotVec(rAx, rAy, rAz, CRx, CRy, CRz), -1, 1)) * rad2deg
    cx, cy, cz = cross(rAx, rAy, rAz, CRx, CRy, CRz)
    if dotVec(cx, cy, cz, CFx, CFy, CFz) < 0 then ConstructRoll = -ConstructRoll end
    return ConstructRoll
end

-- Special roll-angle measurement for when pitch is near 90 degrees (straight up/down).
-- At ±90° pitch the normal roll axis becomes degenerate, so this variant uses
-- the world-up axis instead to avoid gimbal lock.
local function getConstructRoll90(x,y,z)
    if x == nil then x, y, z = 0,0,1 end
    x, y, z = norm(x,y,z)
    local CRx, CRy, CRz = cWORx, cWORy, cWORz
    local CUx, CUy, CUz = -cWOUPx, -cWOUPy, -cWOUPz
    local cx, cy, cz = cross(x, y, z, CUx, CUy, CUz)
    local rAx, rAy, rAz = norm(cx, cy, cz) --roll Axis
    local ConstructRoll = acos(clamp(dotVec(rAx, rAy, rAz, CRx, CRy, CRz), -1, 1)) * rad2deg
    cx, cy, cz = cross(rAx, rAy, rAz, CRx, CRy, CRz)
    if dotVec(cx, cy, cz, CUx, CUy, CUz) < 0 then ConstructRoll = -ConstructRoll end
    return ConstructRoll
end

-- Roll correction using a PID (RollPID90) for when pitch ≈ 90°.
-- At near-vertical pitch the normal roll axis degenerates; this uses the world-up
-- axis instead, keeping the construct stable during vertical climbs or dives.
local function rollAngularVelocity90(x,y,z, angle, speed)
    if x == nil then x, y, z = 0,0,1 end
    x, y, z = norm(x,y,z)
    local CUx, CUy, CUz = -cWOUPx, -cWOUPy, -cWOUPz
    if angle ~= 0 then x, y, z = rotateVec(x, y, z, rad(-angle), CUx, CUy, CUz) end
    local RollDeg = getConstructRoll90(x, y, z)
    if (RollPID90 == nil) then 
     RollPID90 = pid.new(0.05, 0, 1)
    end
    RollPID90:inject(0 - RollDeg)
    local PIDget = RollPID90:get()
    return PIDget * CUx * speed, PIDget * CUy * speed, PIDget * CUz * speed
end

-- Compute a roll correction angular velocity to align the construct's up axis
-- with the given world-up direction (default: gravity up = wVx,wVy,wVz).
-- Multiplied by speed factor from P.ES.rSF.value (user-configurable).
local function rollAngularVelocity(x,y,z, angle, speed)
    if x == nil then x, y, z = 0,0,1 end
    x, y, z = norm(x,y,z)
    local CFx, CFy, CFz = -cWOFx, -cWOFy, -cWOFz
    if angle ~= 0 then x, y, z = rotateVec(x, y, z, rad(-angle), CFx, CFy, CFz) end
    local RollDeg = getConstructRoll(x, y, z)
    local PIDget = 0-RollDeg*0.05*speed
    return PIDget * CFx, PIDget * CFy, PIDget * CFz
end

-- Compute a pitch correction angular velocity to align the construct's forward
-- axis with the given reference direction.
local function pitchAngularVelocity(x,y,z, angle, speed)
    if x == nil then x, y, z = 0,0,1 end
    x, y, z = norm(x,y,z)
    local CRx, CRy, CRz = cWORx, cWORy, cWORz
    if angle ~= 0 then x, y, z = rotateVec(x, y, z, rad(-angle), CRx, CRy, CRz) end
    local PitchDeg = getConstructPitch(x, y, z)
    local PIDget = 0-PitchDeg*0.05*speed
    return PIDget * CRx, PIDget * CRy, PIDget * CRz
end

-- Compute a yaw correction angular velocity to point the construct toward
-- the given world direction.  Speed factor from P.ES.ySF.value.
local function yawAngularVelocity(x,y,z, angle, speed)
    if x == nil then x, y, z = -1,0,0 end
    x, y, z = norm(x,y,z)
    local CUx, CUy, CUz = cWOUPx, cWOUPy, cWOUPz
    if angle ~= 0 then x, y, z = rotateVec(x, y, z, rad(angle), CUx, CUy, CUz) end
    local YawDeg = getConstructRot(x, y, z)
    local PIDget = 0-YawDeg*0.5*speed
    return PIDget * CUx, PIDget * CUy, PIDget * CUz
end


---Override NEXUS flight output with Ultimate Racing++ mouse-control flight.
---Only active when self.active == true (toggled via the widget button).
---
---Returns: longitudinalSpeed, lateralSpeed, verticalSpeed, angVelX, angVelY, angVelZ
---   or nil to hand control back to NEXUS.
---
---Control scheme:
---  Mouse Y delta → pitch input  (sensitivity from P.KP.mCS)
---  Mouse X delta → yaw input
---  W/S keys      → longitudinal speed (throttle value or 50k boost)
---  A/D / Q/E     → lateral or roll input (swapped by invertInput flag)
---  Space         → boost multiplier
---  rollLock      → auto-levels roll via rollAngularVelocity PID
---  pitchLock     → auto-levels pitch via pitchAngularVelocity PID
---  altLock       → vertical speed drives altitude hold (lockedAlt - alt)*2
function WidgetsPlusPlusCustom.flushOverRide(self)
    if self.active == true then
        --mouse control
        if P.w_open == false and P.QuickToolBar.w_open == false and P.KP.moC.value == true then
            if DUSystem.getMouseDeltaY() ~= 0 or self.previousDeltaY ~= 0 then 
                self.pitchInput = DUSystem.getMouseDeltaY() * P.KP.mCS.value * -0.25
                self.previousDeltaY = self.pitchInput
            end
            if DUSystem.getMouseDeltaX() ~= 0 or self.previousDeltaX ~= 0 then 
                self.yawInput = DUSystem.getMouseDeltaX() * P.KP.mCS.value * -0.25
                self.previousDeltaX = self.yawInput
            end
        end
        -- Ensure CRUISE mode so Nav speed targets work correctly.
        -- longitudinal factor: normal = current throttle value; boost held = cap at 50,000 km/h.
        if Nav:getMasterMode() ~= "CRUISE" then P.KP.flM.value = "CRUISE" Nav:setMasterMode("CRUISE") updateParams() end
        local longFactor = self.boost == 0 and Nav:getThrottleValue() or 50000
        local LS = self.moveY * longFactor
        local lS = self.moveX * 50 + self.moveX*self.boost*50000
        local vS = self.moveZ * 50 + self.moveZ*self.boost*50000
        -- Build the target angular velocity from raw inputs + gamepad axes.
        -- When a lock is enabled its axis is zeroed out so the PID takes over.
        local finalPitchInput = self.pitchLock == false and (self.pitchInput + DUSystem.getControlDeviceForwardInput())   or 0
        local finalRollInput  = self.rollLock  == false and (self.rollInput  + DUSystem.getControlDeviceYawInput())        or 0
        local finalYawInput   = self.yawInput - DUSystem.getControlDeviceLeftRightInput()
        local tAVx, tAVy, tAVz = 0,0,0
        local pFact = finalPitchInput * P.ES.pSF.value
        local rFact = finalRollInput * P.ES.rSF.value
        local yFact = finalYawInput  * P.ES.ySF.value
        tAVx = pFact * cWORx + rFact * cWOFx + yFact * cWOUPx
        tAVy = pFact * cWORy + rFact * cWOFy + yFact * cWOUPy
        tAVz = pFact * cWORz + rFact * cWOFz + yFact * cWOUPz
        if self.rollLock == true then
            local rAVx, rAVy, rAVz = rollAngularVelocity(wVx, wVy, wVz, 0, P.ES.rSF.value)
            tAVx = tAVx + rAVx
            tAVy = tAVy + rAVy
            tAVz = tAVz + rAVz
        end
        if self.pitchLock == true then
            local pAVx, pAVy, pAVz = pitchAngularVelocity(wVx, wVy, wVz, 0 , P.ES.pSF.value)
            tAVx = tAVx + pAVx
            tAVy = tAVy + pAVy
            tAVz = tAVz + pAVz
        end
        if self.altLock ==  true and self.lockedAlt ~= -1 then
            vS = self.moveZ == 0 and (self.lockedAlt - alt)*2 or vS
        end
        --DUSystem.print(LS.." / "..lS.." / "..vS)
        return LS, lS, vS, tAVx, tAVy, tAVz
    else
        return nil
    end
end

----------------
-- WIDGET SVG --
----------------
local upper = string.upper
local btW, btH = 265, 25
local btX, btY, btS = 5, 50, 5

---Render the Ultimate Racing++ control panel.
---
---Layout: a minimise button (-) in the top-right corner.
---When expanded, a column of toggle buttons, one per flight-assist feature:
---  Mouse-Control Racing Mode, Roll Lock, Pitch Lock, Sport Mode, Auto Brake,
---  Strafe/Roll invert, Inertia Auto Brake, Mouse Lock, Mouse Sensitivity,
---  Alt Lock, and a position reset shortcut.
---Each button shows its current state as ON/OFF and toggles on click.
function WidgetsPlusPlusCustom.SVG_Update(self)
    local WTC = P.MS.WTC.value
    local ind = 0
    self.buttons = {}
    local bf = function() return function()
                            self.minimized =  not self.minimized
                            updateParams()
                            windowsShow()
                    end end
    ind = ind + 1
    self.buttons[ind] = {"-", bf(), {name = "DM_button"..ind, class = nil, width = 20, height = 15, posX = self.SVGSize.x-25, posY = 5}}
    self.SVGSize.y = 115
    --active
    if self.minimized == false then
        self.SVGSize.y = 380
        bf = function() return function()
                            self.active =  not self.active
                            DUSystem.print("Mouse control ultimate racing flight mode has been toggled: "..tostring(self.active))
                            P.KP.moC.value = false
                            P.KP.flM.value = "CRUISE"
                            Nav:setMasterMode("CRUISE")
                            -- if self.active == true then
                                -- DUSystem.lockView(1)
                            -- else
                                -- DUSystem.lockView(0)
                            -- end
                            updateParams()
                            windowsShow()
                    end end
        local btText = "Mouse-Control Racing Mode ON:  ["..upper(tostring(self.active)).."]"
        ind = ind + 1
        self.buttons[ind] = {btText, bf(), {name = "DM_button"..ind, class = nil, width = btW, height = btH, posX = btX, posY = btY + (btS + btH)*ind}}
    
        --rollLock
        bf = function() return function()
                            self.rollLock = not self.rollLock
                            windowsShow()
                    end end
        btText = "Flat Roll Lock:  ["..upper(tostring(self.rollLock)).."]"
        ind = ind + 1
        self.buttons[ind] = {btText, bf(), {name = "DM_button"..ind, class = nil, width = btW, height = btH, posX = btX, posY = btY + (btS + btH)*ind}}
    
        --pitchLock
        bf = function() return function()
                            self.pitchLock = not self.pitchLock
                            windowsShow()
                    end end
        btText = "Flat Pitch Lock:  ["..upper(tostring(self.pitchLock)).."]"
        ind = ind + 1
        self.buttons[ind] = {btText, bf(), {name = "DM_button"..ind, class = nil, width = btW, height = btH, posX = btX, posY = btY + (btS + btH)*ind}}
    
        --sport
        bf = function() return function()
                            self.sport = not self.sport
                            windowsShow()
                    end end
        btText = "Give me ALWAYS FULL POWA yeah:  ["..upper(tostring(self.sport)).."]"
        ind = ind + 1
        self.buttons[ind] = {btText, bf(), {name = "DM_button"..ind, class = nil, width = btW, height = btH, posX = btX, posY = btY + (btS + btH)*ind}}
    
        --autoBrake
        bf = function() return function()
                            self.autoBrake = not self.autoBrake
                            windowsShow()
                    end end
        btText = "Auto Brake uppon W key release:  ["..upper(tostring(self.autoBrake)).."]"
        ind = ind + 1
        self.buttons[ind] = {btText, bf(), {name = "DM_button"..ind, class = nil, width = btW, height = btH, posX = btX, posY = btY + (btS + btH)*ind}}
    
        --QEAD invert
        bf = function() return function()
                            self.invertInput = not self.invertInput
                            windowsShow()
                    end end
        btText = "Strafe(QE) / Roll(AD) invert:  ["..upper(tostring(self.invertInput)).."]"
        ind = ind + 1
        self.buttons[ind] = {btText, bf(), {name = "DM_button"..ind, class = nil, width = btW, height = btH, posX = btX, posY = btY + (btS + btH)*ind}}
    
        --inertia auto brake
        bf = function() return function()
                            P.AS.iAB.value = not P.AS.iAB.value
                            windowsShow()
                    end end
        btText = "Inertia Auto Brake:  ["..upper(tostring(P.AS.iAB.value)).."]"
        ind = ind + 1
        self.buttons[ind] = {btText, bf(), {name = "DM_button"..ind, class = nil, width = btW, height = btH, posX = btX, posY = btY + (btS + btH)*ind}}
    
        --mouse lock
        bf = function() return function()
                            P.KP.moC.value = not P.KP.moC.value
                            windowsShow()
                            if P.KP.moC.value == true then
                                
                            else
                                
                            end
                    end end
        btText = "Mouse control:  ["..upper(tostring(P.KP.moC.value)).."]"
        ind = ind + 1
        self.buttons[ind] = {btText, bf(), {name = "DM_button"..ind, class = nil, width = btW, height = btH, posX = btX, posY = btY + (btS + btH)*ind}}
        
        --altitude lock
        bf = function() return function()
                            self.altLock = not self.altLock
                            self.lockedAlt = alt
                            windowsShow()
                    end end
        btText = "Altitude lock:  "..math.floor(self.lockedAlt).."m ["..upper(tostring(self.altLock)).."]"
        ind = ind + 1
        self.buttons[ind] = {btText, bf(), {name = "DM_button"..ind, class = nil, width = btW, height = btH, posX = btX, posY = btY + (btS + btH)*ind}}
    end

    local SVG = [[
        <text x="5" y="5" font-size="15" text-anchor="start" font-family="]]..widget_font..[[" alignment-baseline="baseline" stroke-width="0" fill="]]..WTC..[[">Mouse-Control Ultimate Racing</text>
        <text x="5" y="32" font-size="18" text-anchor="start" font-family="]]..widget_font..[[" alignment-baseline="baseline" stroke-width="0" fill="]]..WTC..[[">Throttle: ]]..Nav:getThrottleValue()..[[kmph</text>
        <text x="270" y="70" font-size="12" text-anchor="end" font-family="]]..widget_font..[[" alignment-baseline="baseline" stroke-width="0" fill="]]..WTC..[[">By Jeronimo</text>
    ]]
    SVG = '<div><svg viewBox="0 0 '.. self.SVGSize.x ..' '.. self.SVGSize.y ..'">'..SVG..'</svg></div>'
    return SVG
end
