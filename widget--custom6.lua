---widget--custom11.lua
---Widget slot 11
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

--widget--custom_fuel.lua Fuel Tank Data Widget

--DEFAULT-- windows colors variables:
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

--DEFAULT-- updated variables:
-------------------------------
--atmofueltank = JSON
--spacefueltank = JSON
--rocketfueltank = JSON
--fueltanks = table (all fueltanks JSON data)
--fueltanks_size = num (total number of fuel tanks)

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
    self.buttons = {}
    self.width = DUSystem.getScreenWidth()
    self.height = DUSystem.getScreenHeight()
    self.vFov = DUSystem.getCameraVerticalFov()
    self.hFov = DUSystem.getCameraHorizontalFov()
    self.name = 'FUEL INFO' -- name of the widget
    self.SVGSize = {x=307,y=500} -- size of the window to fit the svg, in pixels
    self.pos = {x=10, y=10}
    self.class = "widgets"  --class = "widgets" (only svg)/ class = "widgetnopadding" (default++ widget style)
    self.draggable = true  --allow widget to be dragged
    self.fixed = false  --prevent widget from going over others
    self.title = nil --title for title bar of widgetnopadding class
    self.scale = 1
    self.scalable = true
    return self
end

-- Return the {x,y} pixel dimensions of this widget's SVG viewport.
function WidgetsPlusPlusCustom.getSize(self)
    return self.SVGSize
end

-- Return the internal widget name used by NEXUS for identification.
function WidgetsPlusPlusCustom.getName(self)
    return self.name
end

-- Return the title bar text (nil = no title bar).
function WidgetsPlusPlusCustom.getTitle(self)
    return self.title
end

-- Return the {x,y} default screen position in pixels.
function WidgetsPlusPlusCustom.getPos(self)
    return self.pos
end

-- Return the current buttons table so NEXUS can register click regions.
function WidgetsPlusPlusCustom.getButtons(self)
    return self.buttons
end

-- Return nil: display-only widget; never overrides flight thrust.
function WidgetsPlusPlusCustom.flushOverRide(self)
    return nil
end

----------------
-- WIDGET SVG --
----------------
function WidgetsPlusPlusCustom.SVG_Update(self)
    local widget_font = "Play"
    local WFC = P.MS.WFC.value
    local WTC = P.MS.wTC.value
    local WAC = P.MS.wAC.value
    local WCA = P.MS.WCA.value
    local format = string.format
    -- Guard against NaN/inf values from division by zero when tanks are empty.
    local fn = function(v) return (not v or v~=v or v==math.huge or v==-math.huge) and 0 or v end
    local clock = function(seconds)
        local h = math.floor(seconds/3600)
        local m = math.floor((seconds%3600)/60)
        local sec = math.floor(seconds%60)
        return format("%02d:%02d:%02d", h, m, sec)
    end
    local tanks_size = type(fuelTanksData) == "table" and #fuelTanksData or 0
    local SVGfuelText = {}
    local left,right=0,0
    local SVG9={}
    local fi=0
    local txtSt = ' font-family="'..widget_font..'" alignment-baseline="middle" stroke-width="0" fill="'..WFC..'" '
    local viewBox = 'viewBox="0 0 1500 900"'
    if tanks_size > 0 then
        for i,v in ipairs(fuelTanksData) do
            -- DUSystem.print("Fuel Tank "..i..": "..utils.serialize(v))
            local fuelT=tonumber(v.timeLeft)
            local fuelTLeft=fn(fuelT)>1 and clock(fuelT) or "N/A"
            local fuelPLeft=format("%.0f %%",v.percentage)
            SVGfuelText[i]=fuelTLeft.." ( "..fuelPLeft.." )"
            -- Tanks whose name ends in 'L' are on the left side of the ship;
            -- others are on the right.  This splits them into two columns.
            local L = string.sub(v.name, -1, -1) == "L"
            local n = string.sub(L and string.sub(v.name,1,-2) or v.name, 1, 7):upper()
            local p6='" font-family="'..widget_font..'" alignment-baseline="middle" stroke-width="0" fill="'..WFC..'" >'..n..'</text>'
            local p7=format(' width="%0.1f" height="15" stroke-width="1" fill="%s" stroke="none" fill-opacity="%0.2f"/>',
            150*(tonumber(v.percentage) or 0)/100,WAC,WCA)
            local p8='" width="150" height="15" stroke-width="1" stroke="'..WFC..'" fill="none"/>'
            local p9='" font-size="12" text-anchor="middle"'..txtSt..'>'..SVGfuelText[i]..'</text>'
            if L then
                fi=fi+1
                SVG9[fi]=format([[<text x="1350" y="%.0f" font-size="12" text-anchor="end"%s<rect x="1360" y="%.0f"%s<rect x="1360" y="%.0f"%s<text x="1445" y="%.0f"%s]],
                740+(i-1-left)*20,p6,
                732+(i-1-left)*20,p7,
                732+(i-1-left)*20,p8,
                740+(i-1-left)*20,p9)
                right=right+1
            else
                fi=fi+1
                SVG9[fi]=format([[<text x="245" y="%.0f" font-size="12" text-anchor="start"%s<rect x="90" y="%.0f"%s<rect x="90" y="%.0f"%s<text x="175" y="%.0f"%s]],
                740+(i-1-right)*20,
                p6,732+(i-1-right)*20,
                p7,732+(i-1-right)*20,
                p8,740+(i-1-right)*20,
                p9)
                left=left+1
            end
        end
    else
        SVG9[1] = '<text x="750" y="450" font-size="22" text-anchor="middle" font-family="'..widget_font..'" fill="'..WFC..'">No fuel tank data</text>'
    end
    local svgBottom = table.concat(SVG9)
    local svgTop = ''
    local SVG = '<div><svg '..viewBox..' style="position:absolute;left:0px;top:0px;filter: drop-shadow(2px 2px 3px black);">'..svgBottom..'</svg><svg '..viewBox..' style="position:absolute;left:0px;top:0px;">'..svgTop..'</svg></div>'
    self.SVGSize.y = 900
    return SVG
end
