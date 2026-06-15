---widget--custom2 (platform hud).lua
---Platform HUD variant of AR Damage
---
---WHAT IS THIS FILE?
---  Alternative layout of the AR Damage widget intended for static platforms
--- (space stations, ground bases) rather than flying constructs.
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

--NEXUS windows colors variables:
--------------------------------------
--P.MS.TITLE_COLOR.value
--P.MS.TITLE_COLOR_A.value
--P.MS.TITLE_TEXT_COLOR.value
--P.MS.WN_COLOR.value
--P.MS.WN_COLOR_A.value
--P.MS.WN_TEXT_COLOR.value
--P.MS.BUTTON_COLOR.value
--P.MS.BUTTON_BORDER_COLOR.value
--P.MS.BUTTON_COLOR_A.value
--P.MS.BUTTON_TEXT_COLOR.value
--P.MS.WIDGET_TEXT_COLOR.value
--P.MS.WIDGET_ANIM_COLOR.value
--P.MS.WIDGET_FIXED_COLOR.value

--NEXUS updated variables:
-------------------------------
--currentTime = num
--inSpace = <10% atmosphere, inAtmo = >0.00001
--xSpeedKPH = num kmph
--ySpeedKPH = num kmph
--zSpeedKPH = num kmph
--xyzSpeedKPH = num kmph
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
local widget_font = "Play"
local fuelTextCount = {}
local SVGfuelText = {}
local SVGfuelTextBool = {}
local fuelCounter = 1
local abs, floor, format, sqrt, clamp, sign= math.abs, math.floor, string.format, math.sqrt, utils.clamp, utils.sign

WidgetsPlusPlusCustom = {}
WidgetsPlusPlusCustom.__index = WidgetsPlusPlusCustom

-- Initialise this platform-HUD widget; stores hardware refs from NEXUS.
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
    self.name = "HUD++" -- name of the widget
    self.SVGSize = {x=204,y=104} -- size of the window to fit the svg, in pixels
    self.buttons = {} -- list of buttons to be implemented in widget
    self.width = DUSystem.getScreenWidth()
    self.height = DUSystem.getScreenHeight()
    self.pos = {x=self.width/2 -self.SVGSize.x/2, y=self.height/2 -self.SVGSize.y/2}
    self.class = "widgets"  --class = "widgets" (only svg)/ class = "widgetnopadding" (default++ widget style)
    self.draggable = true  --allow widget to be dragged
    self.fixed = false  --prevent widget from going over others
    self.title = nil --title for title bar of widgetnopadding class
    self.scale = 1.8
    return self
end

-- Return the {x,y} pixel dimensions of this widget's SVG viewport.
function WidgetsPlusPlusCustom.getSize(self) --returns the svg size
    return self.SVGSize
end

-- Return the initial display scale factor for this widget.
function WidgetsPlusPlusCustom.getScale(self) --returns the svg Scale
    return self.scale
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
    return nil
end

--function WidgetsPlusPlusCustom.loadData(self)
--    self.modeOn = Data:getData("DM_droneMode") ~= nil and Data:getData("DM_droneMode") or false
--end
--
--function WidgetsPlusPlusCustom.saveData(self)
--    if Data then
--        Data:setData("DM_droneMode",self.modeOn)
--    end
--end

--function WidgetsPlusPlusCustom.onActionStart(self, action) -- uncomment to receive pressed key
--    --DUSystem.print(action)
--end

-- function WidgetsPlusPlusCustom.onActionStop(self, action) -- uncomment to receive released key
--      --DUSystem.print(action)
-- end

-- function WidgetsPlusPlusCustom.onActionLoop(self, action) -- uncomment to receive pressed key
--      --DUSystem.print(action)
-- end

----------------
-- WIDGET SVG --
----------------
local sqrt, tan, rad, atan, format, clamp, concat = math.sqrt, math.tan, math.rad, math.atan, string.format, utils.clamp, table.concat

local function normalizeVec(x,y,z)
    local l = sqrt(x*x + y*y + z*z)
    return x/l, y/l, z/l
end

-- Euclidean length of a 3-D vector.
local function vectorLen(x,y,z)
    return sqrt(x * x + y * y + z * z)
end

----------------
-- WIDGET SVG --
----------------
function WidgetsPlusPlusCustom.SVG_Update(self)
    DUSystem.print('1')
    local wTC = P.MS.wTC.value --widget text color ]]..wTC..[[
    local wAC = P.MS.wAC.value --widget animated color ]]..wAC..[[
    local WFC = P.MS.WFC.value --widget fixed color ]]..WFC..[[
    local fSW = 1.5 --fixed stroke width ]]..fSW..[[
    local op = 0.95 -- opacity ]]..op..[[ fill-opacity="]]..op..[["

    local SVGfuel = ""
    for i , v in ipairs(fuelTanksData) do
        if i > 4 then break end --no more than 4 fuel tanks displayed

        --if not fuelTextCount[i] then fuelTextCount[i] = 360 SVGfuelTextBool[i] = true SVGfuelText[i] = "LOADING" end
        --fuelTextCount[i] = fuelTextCount[i]-1
        --if fuelTextCount[i] < 0 then
        --    if SVGfuelTextBool[i] == false and tonumber(fuelTanksData[i].timeLeft)~= nil then 
        --        SVGfuelText[i] = format("%.0f", tonumber(fuelTanksData[i].timeLeft)/60) .. "min"
        --        SVGfuelTextBool[i] = true
        --    elseif SVGfuelTextBool[i] == true then 
        --        SVGfuelText[i] = format("%.0f", fuelTanksData[i].percentage) .. "/100"
        --        SVGfuelTextBool[i] = false
        --    end
        --    fuelTextCount[i] = 360
        --end
        local fuelT = tonumber(fuelTanksData[i].timeLeft)
        local fuelTLeft = fuelT==nil and "N/A" or fuelT>1000000 and "inf" or format("%.0f", fuelT/60) .. " min" or "N/A"
        local fuelPLeft = format("%.0f", fuelTanksData[i].percentage) .. "％"
        SVGfuelText[i] =  fuelTLeft .. " ( ".. fuelPLeft .." )"
        SVGfuel = SVGfuel..[[
        <rect x="125" y="]].. 85+(i-1)*-12 ..[[" width="]].. 69*tonumber(fuelTanksData[i].percentage)/100 ..[[" height="9" stroke-width="1" fill="]]..wAC..[[" stroke="none" fill-opacity="]].. 0.25 ..[["/>
        <rect x="125" y="]].. 85+(i-1)*-12 ..[[" width="69" height="9" stroke-width="]]..fSW..[[" stroke="]]..WFC..[[" fill="none" />
        <text x="160" y="]].. 90+(i-1)*-12 ..[[" font-size="6" text-anchor="middle" font-family="]]..widget_font..[[" alignment-baseline="middle" stroke-width="0" fill="]]..wTC..[[" >]]..SVGfuelText[i]..[[</text>
        ]]
    end

    DUSystem.print('2')
    --glass frame brackground
    local SVG_glassframe = [[
        <defs>
            <linearGradient id="grad1" x1="0" y1="0" x2="0.5" y2="0.75">
            <stop offset="0.8" style="stop-color:grey;stop-opacity:0.15" />
            <stop offset="1.2" style="stop-color:white;stop-opacity:0.1" />
            </linearGradient>
            <linearGradient id="grad2" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0.1" style="stop-color:white  ;stop-opacity:0.75" />
            <stop offset="0.9" style="stop-color:grey;stop-opacity:0.5" />
            </linearGradient>
        </defs>
        <rect x="2" y="2" rx="8" ry="8" width="200" height="100" fill="url(#grad1)" stroke="none" fill-opacity="0.15" />
        <rect x="2" y="2" rx="8" ry="8" width="200" height="100" fill="none" stroke="url(#grad2)" stroke-width="2" stroke-opacity="0.5"/>
    ]]
    --this part need some love in term of fill and stroke gradient!

    --vertical velocity bar
    vSMPS = vSMPS and vSMPS < 50 and vSMPS + 0.5 or -50 --fake animation for vertical speed in MPS
    local zVY = clamp(vSMPS*-10,-42,42) --animated y for z velocity ]]..zVY..[[
    local SVG_Zvel_fix = [[
        <rect x="10" y="10" width="15" height="84" style=" fill:none;stroke:]]..WFC..[[;stroke-width:]]..fSW..[[" stroke-opacity="]]..op..[["/>
    ]]
    local SVG_Zvel_anim = [[
        <polyline points="10,52 10,]]..format("%.1f",52+zVY)..[[ 25,]]..format("%.1f",52+zVY)..[[ 25,52" style="fill:]]..wAC..[[";stroke:"none" fill-opacity="0.25"/>
    ]]

    DUSystem.print('3')
    -- XY velocity graphic
    xSMPS = xSMPS and xSMPS < 450 and xSMPS + 1.9 or -450 --fake animation for lateral speed in MPS (to be replaced with real value)
    --local xVx = clamp(xSMPS*-0.1,-38,38) --animated x for z velocity ]]..xVx..[[
    --ySMPS = ySMPS and ySMPS < 450 and ySMPS + 7.5 or -450 --fake animation for longitudinal speed in MPS (to be replaced with real value)
    --local yVy = clamp(ySMPS*-0.1,-38,38) --animated y for z velocity ]]..yVy..[[
    --local SVG_XYvel_anim = [[<g style="stroke-linecap: round; stroke-linejoin: round;" fill="none" stroke="]]..wAC..[[" stroke-width="]]..fSW..[[">
    --    <line x1="75" y1="52" x2="]]..format("%.1f",75+xVx)..[[" y2="]]..format("%.1f",52+yVy)..[["/>
    --    <rect x="]]..format("%.1f",72+xVx)..[[" y="]]..format("%.1f",49+yVy)..[[" width="6" height="6"/>
    --</g>]]
    rotation = rotation and rotation < 360 and rotation + 3 or 0
    local SVG_XYvel_anim = [[<g transform="translate(75 52)">
        <g style="stroke-linecap: round; stroke-linejoin: round; " transform="rotate(]]..rotation..[[) translate(0 0)" fill="none" stroke="blue" stroke-width="1">
        <line x1="0" y1="0" x2="30" y2="0"/>
        <rect x="27" y="-3" width="6" height="6"/>
    </g>
    </g>
    ]]
        
    local SVG_XYvel_fix = [[<g fill="none" style="stroke: ]]..WFC..[[; stroke-linecap: round; stroke-linejoin: round;" stroke-width="]]..fSW..[[">
        <polyline points="33,38 33,10 61,10"/>
        <polyline points="89,10 117,10 117,38"/>
        <polyline points="117,66 117,94 89,94"/>
        <polyline points="61,94 33,94 33,66"/>
        <rect x="70" y="47" width="10" height="10"/>
    </g>]]

    --animated text
    aN = aN and aN < 2999 and aN + 9 or 0 --fake animation for random number ]]..aN..[[
    local SVG_text_anim = [[<g text-anchor="end" font-family="]]..widget_font..[[" alignment-baseline="bottom" stroke-width="0" fill="]]..wAC..[[">
        <text x="170" y="25" font-size="21">]]..aN..[[</text>
        <text x="195" y="17.5" font-size="10">km/h</text>
    </g>
    <g font-size="7" text-anchor="start" font-family="]]..widget_font..[[" alignment-baseline="bottom" stroke-width="0" fill="]]..wAC..[[">
        <text x="125" y="35" >alt:]]..aN..[[</text>
        <text x="164" y="35" >tel:]]..aN..[[m</text>
    </g>]]

    DUSystem.print('4')

    --local SVGfinal = '<div><svg viewBox="0 0 '.. self.SVGSize.x ..' '.. self.SVGSize.y ..'">'..SVG_glassframe..SVGfuel..SVG_Zvel..SVG_XYvel_fix..SVG_XYvel_anim..SVG_text_anim..'</svg></div>'
    local viewBox = 'viewBox="0 0 '.. self.SVGSize.x ..' '.. self.SVGSize.y ..'"'

    -- Glow
    --local svgInner = SVGfuel..SVG_Zvel..SVG_XYvel_fix..SVG_XYvel_anim..SVG_text_anim
    --local SVGfinal = '<div><svg '..viewBox..' style="position:absolute; filter: blur(4px)">'..svgInner..'</svg><svg '..viewBox..' style="position:absolute;">'..SVG_glassframe..svgInner..'</svg></div>'

    -- Drop Shadow
    local svgBottom = SVGfuel..SVG_Zvel_fix..SVG_XYvel_fix..SVG_XYvel_anim..SVG_text_anim --SVGfuel..SVG_Zvel_bot..SVG_XYvel_fix_bot..SVG_XYvel_anim_bot..SVG_text_anim_bot
    local svgTop = SVG_glassframe..SVG_Zvel_anim--..SVGfuel..SVG_Zvel..SVG_XYvel_fix..SVG_XYvel_anim..SVG_text_anim
    local SVGfinal = '<div><svg '..viewBox..' style="position:absolute; filter: drop-shadow(2px 2px 3px black);">'..svgBottom..'</svg><svg '..viewBox..' style="position:absolute;">'..svgTop..'</svg></div>'


    --SVG_glassframe..insideSVG..
    --local SVGfinal = '<div><svg viewBox="0 0 '.. self.SVGSize.x ..' '.. self.SVGSize.y ..'" style="position:absolute;">'..SVG_glassframe..SVGfuel..SVG_Zvel..SVG_XYvel_fix..SVG_XYvel_anim..'</svg>'..HTML_text_anim..'</div>'
    DUSystem.print('5')
    return SVGfinal
end
