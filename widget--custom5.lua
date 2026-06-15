---widget--custom14.lua
---Widget slot 14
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

--widget--custom14.lua Target Vector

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

local widget_font = "Play"
local utils = require("cpml/utils")
WidgetsPlusPlusCustom = {}
WidgetsPlusPlusCustom.__index = WidgetsPlusPlusCustom

-- Initialise this widget; all hardware references from NEXUS stored for later use.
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
    self.player = player
    self.telemeter = telemeter

    self.buttons = {} -- list of buttons to be implemented in widget
    
    self.width = DUSystem.getScreenWidth()
    self.height = DUSystem.getScreenHeight()
    self.vFov = DUSystem.getCameraVerticalFov()
    self.hFov = DUSystem.getCameraHorizontalFov()
    self.name = 'TARGET VECTOR--' -- name of the widget
    self.SVGSize = {x=self.width,y=self.height} -- size of the window to fit the svg, in pixels
    self.pos = {x=0, y=0}
    self.class = 'widgets'  --class = "widgets" (only svg)/ class = "widgetnopadding" (NEXUS widget style)
    self.draggable = false  --allow widget to be dragged
    self.fixed = true  --prevent widget from going over others
    self.title = nil
    self.scalable = false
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

--[[
function WidgetsPlusPlusCustom.flushOverRide(self) --replace the flush thrust
    return 0,0,0,0,0,0
end

-- No per-tick logic needed; this widget reads global vectors each SVG_Update call.
function WidgetsPlusPlusCustom.onUpdate(self)
    return nil
end

-- No persistent state to restore for this debug overlay.
function WidgetsPlusPlusCustom.loadData(self)
end

-- No persistent state to save for this debug overlay.
function WidgetsPlusPlusCustom.saveData(self)
end

-- No keybind handling needed; this is a read-only debug overlay.
function WidgetsPlusPlusCustom.onActionStart(self, action)
     --DUSystem.print(action)
end

function WidgetsPlusPlusCustom.onActionStop(self, action) -- uncomment to receive released key
     --DUSystem.print(action)
end

function WidgetsPlusPlusCustom.onActionLoop(self, action) -- uncomment to receive held key
     --DUSystem.print(action)
end

function WidgetsPlusPlusCustom.onInputText(self, text) -- uncomment to process lua chat
    --DUSystem.print("typed: "..text)
end
]]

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

-- Euclidean length of a 3-D vector.
local function vectorLen(x,y,z)
    return sqrt(x * x + y * y + z * z)
end

-- Scale a 3-D vector by a scalar factor.
local function multiplyVec(x,y,z,factor)
    return x*factor, y*factor, z*factor
end

-- Transform a world-space vector into construct-local space by solving
-- the orientation matrix system.  Used to feed world vectors into buildLine
-- which expects local coords.
local function world2local(x,y,z)
    local v = DULibrary.systemResolution3(
        {cWORx, cWORy, cWORz},
        {cWOFx, cWOFy, cWOFz},
        {cWOUPx, cWOUPy, cWOUPz},
        {x,y,z})
    return v[1],v[2],v[3]
end

---Render the Target Vector debug overlay.
---Draws four coloured arrows (blue=target, red=thrust, orange=brakes, green=velocity)
---from the construct centre, log-scaled so all magnitudes are visible.
function WidgetsPlusPlusCustom.SVG_Update(self)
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
    ---Draw a coloured arrow from (startPosX,startPosY) in the direction of vector (x,y,z).
    ---Length is log-scaled from the vector magnitude so both slow and fast vectors
    ---are visible.  maxSafeVel sets the reference speed that maps to maximum arrow length.
    local function buildLine(x,y,z,color,startPosX,startPosY)
        local spd = vectorLen(x,y,z)
        local maxSafeVel = 1000        -- m/s reference for log scale
        local scale1 = 10 / math.log(maxSafeVel)
        local len = clamp(math.log(math.abs(spd)+1)*scale1, 0, 42)  -- arrow length in pixels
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
    SVG[SVGind] = format('<div><svg style="position: absolute; left:0px; top:0px" viewBox="0 0 %.1f %.1f" >', self.width, self.height)
    --DUSystem.print("6")
    local startPosX, startPosY = projection2D(cWPx, cWPy, cWPz)
    SVGind = SVGind + 1
    SVG[SVGind] = format('<text x="%.2f" y="%.2f" font-size="50" text-anchor="middle" font-family="Play" alignment-baseline="middle" stroke-width="0" fill="red">O</text> ', startPosX, startPosY)
    
    
    --World Vertical = Red
    --[[
    SVGind = SVGind + 1
    local testVector = constructData.worldVertical
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"red",startPosX,startPosY)

    SVGind = SVGind + 1
    local testVector = vectorToPoint(AutoPilot.target):normalize()
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"blue",startPosX,startPosY)
    ]]

    -- SVGind = SVGind + 1
    -- local aimOverFactor = 2.0 -- 2.0 => aim 2x the required angle (set to your preference)
    -- local horizontalRight = constructData.worldVertical:cross(vectorToPoint(AutoPilot.target)):normalize()
    -- local delta = 
    -- local adjustedAim = vectorToPoint(AutoPilot.target):rotate(delta * aimOverFactor, horizontalRight)


    --system.playSound("SagaHUD/UI_Switch.mp3")

    --[[
    local forward = -constructData.worldForward:normalize()
    local vec2Point = vectorToPoint(AutoPilot.target):normalize()
    --DUSystem.print("Angle to target: "..format("%.2f", math.deg(forward:angle_between(vec2Point))).." deg")

    SVGind = SVGind + 1
    local testVector = forward
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"lightblue",startPosX,startPosY)

    SVGind = SVGind + 1
    local testVector = vec2Point
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"red",startPosX,startPosY)
    ]]

    --[[
    -- This works and is what we're using in saga for landing.
    local aimOverFactor = 0.3 -- 2.0 => aim 2x the required angle
    local maxAngleDeg = 60

    local v = vectorToPoint(AutoPilot.target):normalize() -- Blue
    local worldV = -constructData.worldVertical:normalize() -- Red
    local horizontalDist = projectedDistance(AutoPilot.target)

    local horizontalRight = worldV:cross(v):normalize() -- Purple
    local adjustedAim
    if horizontalRight:len() < 1e-6 then
        -- axis undefined when vectors are parallel/anti-parallel, fallback to original vector
        adjustedAim = v
    else
        local clampedAimAngle = utils.clamp(math.rad(horizontalDist*aimOverFactor), 0, math.rad(maxAngleDeg)) -- 
        --DUSystem.print("clampedAimAngle deg: "..(math.deg(clampedAimAngle)))
        adjustedAim = worldV:rotate(clampedAimAngle, horizontalRight)
    end

    SVGind = SVGind + 1
    local testVector = adjustedAim:normalize()
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"lightblue",startPosX,startPosY)

    SVGind = SVGind + 1
    local testVector = v
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"blue",startPosX,startPosY)

    SVGind = SVGind + 1
    local testVector = worldV
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"red",startPosX,startPosY)

    SVGind = SVGind + 1
    local testVector = horizontalRight:normalize()
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"Purple",startPosX,startPosY)


    SVGind = SVGind + 1
    local testVector = adjustedAim:cross(-constructData.worldUp)
    local x,y,z = world2local(testVector.x*5, testVector.y*5, testVector.z*5)
    SVG[SVGind] = buildLine(-x,-y,-z,"Green",startPosX,startPosY)
    ]]





    --[[
    -- This version works sort of but aims at the angle relative to construct pointing at target, so once the construct is angled at the target point, it no longer does anything.
    local aimOverFactor = 10.1 -- 2.0 => aim 2x the required angle
    local maxAngleDeg = 60
    local aimRatioOffset = 0.8 -- 0.5 => aim halfway to target altitude (set to 

    local aimHigher = (constructData.altitude - getAltitude(AutoPilot.target))*aimRatioOffset
    local targetPoint = AutoPilot.target + (constructData.worldUp * aimHigher) -- 

    local v = vectorToPoint(targetPoint):normalize() -- Blue
    local worldV = -constructData.worldVertical:normalize() -- Red
    local horizontalRight = worldV:cross(v) -- Purple
    local delta = math.acos(utils.clamp(v:dot(worldV), -1, 1)) -- angle (radians) between v and worldV
    local adjustedAim
    if horizontalRight:len() < 1e-6 then
        -- axis undefined when vectors are parallel/anti-parallel, fallback to original vector
        adjustedAim = v
    else
        local axis = horizontalRight:normalize()
        local clampedAimAngle = utils.clamp(delta * aimOverFactor, 0, math.rad(maxAngleDeg)) -- 
        DUSystem.print("clampedAimAngle deg: "..(math.deg(clampedAimAngle)))
        adjustedAim = worldV:rotate(clampedAimAngle, axis)
    end
    SVGind = SVGind + 1
    local testVector = adjustedAim:normalize()
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"lightblue",startPosX,startPosY)

    SVGind = SVGind + 1
    local testVector = v
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"blue",startPosX,startPosY)

    SVGind = SVGind + 1
    local testVector = worldV
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"red",startPosX,startPosY)

    SVGind = SVGind + 1
    local testVector = horizontalRight:normalize()
    local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    SVG[SVGind] = buildLine(-x,-y,-z,"Purple",startPosX,startPosY)
    ]]

    -- SVGind = SVGind + 1
    -- local testVector = (-constructData.worldUp)
    -- local x,y,z = world2local(testVector.x*15, testVector.y*15, testVector.z*15)
    -- SVG[SVGind] = buildLine(-x,-y,-z,"Orange",startPosX,startPosY)



    -- Active vectors drawn as coloured arrows originating from the construct centre:
    --   Blue   = TargetSpeed  (where the autopilot wants the velocity vector to point)
    --   Red    = ThrustAcc    (engine thrust acceleration vector sent this tick)
    --   Orange = BrakeAcc     (brake force vector sent this tick)
    --   Green  = Velocity     (actual current velocity vector)
    -- These are the same vectors the AP uses internally, making this a live debug view.
    SVGind = SVGind + 1
    SVG[SVGind] = buildLine(TargetSpeed[1], TargetSpeed[2], TargetSpeed[3], "blue", startPosX, startPosY)

    SVGind = SVGind + 1
    local x,y,z = world2local(ThrustAcc[1], ThrustAcc[2], ThrustAcc[3])
    SVG[SVGind] = buildLine(x, y, z, "red", startPosX-1, startPosY)

    SVGind = SVGind + 1
    x,y,z = world2local(BrakeAcc[1], BrakeAcc[2], BrakeAcc[3])
    SVG[SVGind] = buildLine(x, y, z, "orange", startPosX+1, startPosY)

    SVGind = SVGind + 1
    x,y,z = world2local(cWAVx, cWAVy, cWAVz)
    SVG[SVGind] = buildLine(x, y, z, "green", startPosX+1, startPosY)

    SVGind = SVGind + 1
    SVG[SVGind] = '</svg></div>'
    return concat(SVG)
    --return ''
end
