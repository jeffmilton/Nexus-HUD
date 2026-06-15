---widget--custom2.lua
---AR Damage
---
---WHAT IS THIS FILE?
---  Augmented-reality damage overlay.  Shows live hull hit-point bars for each
--- element on the construct, colour-coded by damage state.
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

--widget--custom2.lua AR Damage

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

local utils = require("cpml/utils")
WidgetsPlusPlusCustom = {}
WidgetsPlusPlusCustom.__index = WidgetsPlusPlusCustom

-- Initialise this widget instance and store hardware references from NEXUS.
-- All linked elements (core, antigrav, warpdrive, etc.) are passed in so each
-- widget can read live game data without going through the master script.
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
    self.title = nil
    self.name = "AR DAMAGE REPORT--" -- name of the widget
    self.SVGSize = {x=self.width,y=self.height} -- size of the window to fit the svg, in pixels
    self.pos = {x=0, y=0}
    self.class = "widgets"  --class = "widgets" (only svg)/ class = "widgetnopadding" (NEXUS widget style)
    self.draggable = false  --allow widget to be dragged
    self.fixed = true  --prevent widget from going over others
    self.scalable = false
    
    self.showFullHp = false
    self.elementsId = {}
    self.elementsLocalPos = {}
    self:loadElements()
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
function WidgetsPlusPlusCustom.getPos(self) --returns the widget pos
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

-- Called every tick; AR damage reads positions from the cached elementsPos table
-- (populated in loadElements at startup). No per-tick updates needed.
function WidgetsPlusPlusCustom.onUpdate(self)
    return nil
end

-- No persistent state to load for this widget.
function WidgetsPlusPlusCustom.loadData(self)
end

-- No persistent state to save for this widget.
function WidgetsPlusPlusCustom.saveData(self)
end

-- AR Damage has no keybind interactions; stub kept for interface compliance.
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

---Cache all element IDs and their local positions from the core.
---Called once in new() and never again; positions are fixed on a construct.
---getElementPositionById returns position in construct-local space (metres).
function WidgetsPlusPlusCustom.loadElements(self)
    self.elementsId = self.core.getElementIdList()  -- array of all element IDs
    for i, v in ipairs(self.elementsId) do
        self.elementsLocalPos[i] = self.core.getElementPositionById(v)  -- {x,y,z} local
    end
end


-- Colour utility functions used to colour-code damage indicators.
local function round(num, numDecimalPlaces) -- http://lua-users.org/wiki/SimpleRound
    local mult = 10^(numDecimalPlaces or 0)
    return math.floor(num * mult + 0.5) / mult
end            
-- Split hex colour '#rrggbb' into separate R,G,B byte values (0-255).
local function hexToRGB(hex)
    hex = hex:gsub("#","")
    return tonumber("0x"..hex:sub(1,2)), tonumber("0x"..hex:sub(3,4)), tonumber("0x"..hex:sub(5,6))
end
-- Convert R,G,B byte values (0-255) back to a '#rrggbb' hex colour string.
local function RGBToHex(r,g,b)
    r,g,b = round(r),round(g),round(b)
    return string.format("#%02x%02x%02x",r,g,b)
end
-- Linear interpolation: value t fraction of the way from a to b.
local function lerp(a,b,t)
    return a + (b - a) * t
end
-- Linearly interpolate between two hex colour strings by factor t (0=a, 1=b).
-- Used to shade damage indicators from red (#FF4400) through yellow (#FFFF44) to white.
local function colorGradient(a,b,t) --Returns gradient at t between hex colours a and b
    local ar, ag, ab = hexToRGB(a)
    local br, bg, bb = hexToRGB(b)
    return RGBToHex(lerp(ar,br,t), lerp(ag,bg,t), lerp(ab,bb,t))
end


--------------------
-- CUSTOM BUTTONS --
--------------------
--[[
local button_function = function() system.print("Hello world!") end
self.buttons = {
                {button_text = "TEXT", button_function = button_function, class = nil, width = 0, height = 0, posX = 0, posY = 0},   -- class = "separator"   (for invisible background button)
                }
]]

----------------
-- WIDGET SVG --
----------------
local sqrt, tan, rad, format, concat = math.sqrt, math.tan, math.rad, string.format, table.concat

---Build and return the AR damage overlay SVG for this tick.
---
---For each element on the construct:
---  1. Transform its local position to world space using the construct orientation matrix.
---  2. Project to screen pixels using the perspective matrix.
---  3. If on-screen: read HP/maxHP, lives remaining, and item name.
---  4. Colour-code: white = full, yellow-orange gradient = damaged, red X = destroyed.
---  5. Draw a circle with an arc HP-bar, a connector line, and a name label.
---  6. Skip elements that are full health unless self.showFullHp is true.
function WidgetsPlusPlusCustom.SVG_Update(self)
    local debug = false --turn on/off debug printing
    if debug then DUSystem.print("section: 0") end
    local sw = self.width
    local sh = self.height
    local vFov = self.vFov
    local near = 0.1
    local far = 100000000.0
    local aspectRatio = sh/sw
    local tanFov = 1.0/tan(rad(vFov)*0.5)
    local field = -far/(far-near)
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

    if debug then DUSystem.print("section: 10") end
    local cWP = DUConstruct.getWorldPosition()
    local cWPx, cWPy, cWPz = cWP[1], cWP[2], cWP[3]
    local cWOU = DUConstruct.getWorldOrientationUp()
    local cWOUx, cWOUy, cWOUz = cWOU[1], cWOU[2], cWOU[3]
    local cWOF = DUConstruct.getWorldOrientationForward()
    local cWOFx, cWOFy, cWOFz = cWOF[1], cWOF[2], cWOF[3]
    local cWOR = DUConstruct.getWorldOrientationRight()
    local cWORx, cWORy, cWORz = cWOR[1], cWOR[2], cWOR[3]
    local mPP = self.player.getPosition()
    local mPPx, mPPy = mPP[1], mPP[2]

    if debug then DUSystem.print("section: 20") end
    local posX, posY, posZ = 0, 0, 0
    local vx, vy, vz = 0, 0, 0
    local sx, sy, sz = 0, 0, 0
    local sPX, sPY = 0,0
    local dist = 0

    if debug then DUSystem.print("section: 30") end
    -- Standard perspective projection.  Sets sPX, sPY (pixel coords) and sz (depth;
    -- sz < 1 = in front of camera) from the current posX/posY/posZ world offset.
    local function projection2D()
        vx = posX * camWRx + posY * camWRy + posZ * camWRz  -- camera-right component
        vy = posX * camWFx + posY * camWFy + posZ * camWFz  -- depth (camera-forward)
        vz = posX * camWUx + posY * camWUy + posZ * camWUz  -- camera-up component
        sx = (af * vx)/vy
        sy = (-tanFov * vz)/vy
        sz = (-field * vy + nq)/vy
        sPX, sPY = (sx+1)*sw*0.5, (sy+1)*sh*0.5
        dist = sqrt(posX*posX + posY*posY + posZ*posZ)
    end

    if debug then DUSystem.print("section: 40") end
    local x = 0
    local y = 0
    local z = 0
    local vxyz = {}
    local vx = 0
    local vy = 0
    local vz = 0
    local textHeight = 0
    local elementsPos = {}

    if debug then DUSystem.print("section: 50") end
    -- Transform each element from construct-local space to world space.
    -- The construct orientation matrix is (cWOR=right, cWOF=forward, cWOU=up)
    -- combined with the construct world position cWP to give world coords.
    for i, v in ipairs(self.elementsLocalPos) do
        vxyz = v
        vx,vy,vz = vxyz[1], vxyz[2], vxyz[3] + textHeight
        x = vx * cWORx + vy * cWOFx + vz * cWOUx + cWPx
        y = vx * cWORy + vy * cWOFy + vz * cWOUy + cWPy
        z = vx * cWORz + vy * cWOFz + vz * cWOUz + cWPz
        elementsPos[i] = {x=x,y=y,z=z}
    end

    if debug then DUSystem.print("section: 60") end
    local SVG = [[<div>
                <svg viewBox="0 0 ]].. sw ..[[ ]].. sh ..[[" style="
                    position:absolute;
                    top:0px;
                    left:0px;
                    filter: drop-shadow(1px 1px 0px black) drop-shadow(0px 0px 3px black);
                ">]]
                

    --Markers
    ----------
    if debug then DUSystem.print("section: 80") end
    local t = ""
    local style = "labelWhite"
    local fs = 50
    local svgT = {}
    local ind = 0
    local n1, n2, n3 = 0, 0, 0

    if debug then DUSystem.print("section: 90") end
    for i, v in ipairs(elementsPos) do
        --if debug then DUSystem.print("section: 91") end
        posX = v.x - camWPx
        posY = v.y - camWPy
        posZ = v.z - camWPz
        projection2D()
        if sz < 1 and sPX > 0 and sPX < sw and sPY > 0  and sPY < sh then
            --if debug then DUSystem.print("section: 92") end

            -- set local variables --
            local id = self.elementsId[i]
            local itemId = self.core.getElementItemIdById(id)
            local maxHP = self.core.getElementMaxHitPointsById(id); maxHP = maxHP > 0 and maxHP or 0
            local HP = self.core.getElementHitPointsById(id); HP = HP > 0 and HP or 0


            -- lives left --
            life = ""
            maxLives = self.core.getElementMaxRestorationsById(id)
            lives = self.core.getElementRestorationsById(id)
            if lives < maxLives then
                life = ' ['..lives..'/'..maxLives..']'
            end
            coreUnit = itemId == 1417952990 or itemId == 1418170469 or itemId == 183890525 or itemId == 183890713 and 1 or 0

            -- Only render elements that are damaged, destroyed, or showFullHp is on.
            -- coreUnit check: skip the core unit itself if it's at 0 HP (it can't be
            -- physically destroyed and its 0-HP state is misleading).
            if HP < maxHP or self.showFullHp == true or (lives == 0 and coreUnit == 0) then
                local item = DUSystem.getItem(itemId)
                local name = item.locDisplayNameWithSize  -- human-readable element name with size suffix

                -- Colour gradient: red (#FF4400) at 0% HP → yellow (#FFFF44) → white at 100%.
                local color = colorGradient("#FF4400","#FFFF44",HP/maxHP)
                if HP >= maxHP - 1 then color = "#FFFFFF"  -- fully repaired
                elseif HP <= 0 then color = "#BB0000" end  -- destroyed

                --local distAdjustment = utils.clamp(maxHP/10000,0,2)
                --local sF = 0.7 + ((1 / (dist-distAdjustment)) * 4)-- * (fs + maxHP / 1000)) --scaleFactor
                local sF = 0.7 + ((1 / dist) * (4 + utils.clamp(maxHP/1000,0,6)))-- * (fs + maxHP / 1000)) --scaleFactor

                -- name and pointer
                ind = ind +1
                svgT[ind] = [[
                    <circle style="opacity:0.8;fill:none;stroke:]]..color..[[;stroke-width:]]..(1*sF)..[[;stroke-miterlimit:]]..(1*sF)..[[;" cx="]]..sPX..[[" cy="]]..sPY..[[" r="]]..(10*sF)..[[" />
                    <polyline style="opacity:0.8;fill:none;stroke:]]..color..[[;stroke-width:]]..(1*sF)..[[;stroke-miterlimit:]]..(1*sF)..[[;" points="]]..sPX-(10*sF)..[[,]]..sPY-(10*sF)..[[ ]]..sPX-(20*sF)..[[,]]..sPY-(20*sF)..[[ ]]..sPX-(50*sF)..[[,]]..sPY-(20*sF)..[["/>
                    <text text-anchor="end" alignment-baseline="bottom" x="]]..sPX-(25*sF)..[[" y="]]..sPY-(22*sF)..[[" style="font-size:]]..11*sF..[[px;fill:]]..color..[[">]]..name..life..[[</text>
                ]]

                -- Draw an SVG arc that sweeps from 0° to (HP/maxHP * 360°).
                -- The arc uses the SVG 'A' command; F=1 means large-arc-flag
                -- (needed when the arc is > 180°).
                if HP > 0 then
                    local E = HP/maxHP*359.99  -- end angle in degrees (avoid full 360 which collapses)
                    local F = 1
                    if E < 180 then F = 0 end  -- use small arc when < half circle
                    ind = ind +1
                    svgT[ind] = [[
                        <path style="opacity:0.8;fill:none;stroke:]]..color..[[;stroke-width:]]..(3*sF)..[[;stroke-miterlimit:1;" d="M ]]..sPX+(7*sF)*math.cos((0-90)*math.pi/180)..[[ ]]..sPY+(7*sF)*math.sin((0-90)*math.pi/180)..[[ A ]]..(7*sF)..[[ ]]..(7*sF)..[[ 0 ]]..F..[[ 1 ]]..sPX+(7*sF)*math.cos((E-90)*math.pi/180)..[[ ]]..sPY+(7*sF)*math.sin((E-90)*math.pi/180)..[["/>
                    ]]
                else
                    ind = ind +1
                    svgT[ind] = [[
                        <polyline style="opacity:0.8;fill:none;stroke:]]..color..[[;stroke-width:]]..(3*sF)..[[;stroke-miterlimit:1;" points="]]..sPX-(6*sF)..[[,]]..sPY-(6*sF)..[[ ]]..sPX+(6*sF)..[[,]]..sPY+(6*sF)..[["/>
                        <polyline style="opacity:0.8;fill:none;stroke:]]..color..[[;stroke-width:]]..(3*sF)..[[;stroke-miterlimit:1;" points="]]..sPX+(6*sF)..[[,]]..sPY-(6*sF)..[[ ]]..sPX-(6*sF)..[[,]]..sPY+(6*sF)..[["/>
                    ]]
                end
            end


        end
    end
    --if debug then DUSystem.print("section: 100") end
    SVG = SVG .. concat(svgT)

    --SVG = SVG..'<rect x="1" y="1" width="'.. sw-1 ..'" height="'.. sh-1 ..'" style="fill:none;stroke:red;stroke-width:2"'
    --DUSystem.print("svg="..SVG)

    if debug then DUSystem.print("section: end") end
    return SVG..'</svg></div>'

end
