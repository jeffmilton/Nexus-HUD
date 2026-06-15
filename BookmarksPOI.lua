---widget--custom6.lua
---Widget slot 6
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

--widget--custom6.lua DB Management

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

WidgetsPlusPlusCustom = {}
WidgetsPlusPlusCustom.__index = WidgetsPlusPlusCustom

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
    self.name = 'DB MANAGEMENT' -- name of the widget
    self.SVGSize = {x=300,y=65} -- size of the window to fit the svg, in pixels
    self.pos = {x=50, y=50}
    self.class = 'widgetnopadding'  --class = "widgets" (only svg)/ class = "widgetnopadding" (NEXUS widget style)
    self.draggable = true  --allow widget to be dragged
    self.fixed = false  --prevent widget from going over others
    self.title = "DB MANAGEMENT"
    self.data = {}
    self.scalable = true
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

---Read all keys from the linked databank into self.data for display.
---Called on startup and every 100 ticks inside SVG_Update.
function WidgetsPlusPlusCustom.loadData(self)
    self.data = {}
    if not self.DB then return end
    local dbKeys = self.DB.getKeyList()
    for i, v in ipairs(dbKeys) do
        self.data[v] = Data:getData(v)
    end
    --DUSystem.print(Data:serialize(self.data))
end

--[[
function WidgetsPlusPlusCustom.flushOverRide(self) --replace the flush thrust
    return 0,0,0,0,0,0
end

-- No per-tick processing needed; DB content refreshed every 100 ticks in SVG_Update.
function WidgetsPlusPlusCustom.onUpdate(self)
    return nil
end

-- No widget state to persist; data is read live from databank.
function WidgetsPlusPlusCustom.saveData(self)
end

-- DB management uses only button clicks; keybind handler is a no-op stub.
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
-- Returns true if the string contains only digit characters.
local function is_number(str)
    return not (str == "" or str:find("%D"))
end

local concat = table.concat
local widget_font = "Play"
local i = 0
---Render the databank management panel.
---Lists every key in the databank with its byte size and an 'X' delete button.
---Refreshes the data snapshot every 100 ticks to reflect external changes.
function WidgetsPlusPlusCustom.SVG_Update(self)
    i = i + 1
    if i > 100 then
        self:loadData()  -- refresh databank snapshot every ~100 ticks
        i = 0
    end
    local WTC = P.MS.WTC.value
    local SVG = {}
    local dbKeys = self.DB.getKeyList()
    local ind = 0
    local SVGind = 0
    local name = ""
    local svgSizeY = 75
    
    SVGind = SVGind + 1
    SVG[SVGind] = '<div><svg viewBox="0 0 '.. self.SVGSize.x ..' '.. self.SVGSize.y ..'">'..[[
    <text x="5" y="10" font-size="20" text-anchor="start" font-family="Play" alignment-baseline="baseline" fill="]]..WTC..[[">Users data found: ]].. #dbKeys ..[[ entries</text>
    <text x="5" y="35" font-size="20" text-anchor="start" font-family="Play" alignment-baseline="baseline" fill="]]..WTC..[[">Total memory: ]].. Data:getLen() ..[[/30000bits</text>
    ]]

    local masterUserID = self.data.masterUserID ~= nil and tostring(self.data.masterUserID) or tostring(0)
    local masterUser = self.data[masterUserID] ~= nil and self.data[masterUserID].name ~= nil and "masterUser="..self.data[masterUserID].name or masterUserID
    for i, v in ipairs(dbKeys) do
        name = type(self.data[v]) == "table" and self.data[v].name ~= nil and self.data[v].name or v == "masterUserID" and masterUser or v
        --DUSystem.print(i.."="..v.."="..type(v).."="..name.."="..type(self.data[v]))
        if name and name ~= "" then
            ind = ind +1
            -- Delete button: clicking 'X' next to an entry calls clearValue() on
            -- that key and refreshes the list.  mouseWheel == 0 guards against
            -- scroll events being misinterpreted as clicks.
            local bf = function() return function()
                if v and mouseWheel == 0 then
                    self.DB.clearValue(tostring(v))
                    DUSystem.print(name.."'s data has been removed from Databank")
                    self:loadData()
                    self.buttons[ind] = nil
                    windowsShow()
            end end end

            self.buttons[ind] = {"X", bf(), {name = "DBM_"..name, class = nil, width = 25, height = 25, posX = 270, posY = 80 + (ind-1) * 30}}

            SVGind = SVGind + 1
            local bits = v ~= "masterUserID" and [[: ]].. #(self.DB.getStringValue(v)) ..[[bits]] or ""
            SVG[SVGind] = [[<text x="5" y="]].. 65 + (ind-1) * 30 ..[[" font-size="20" text-anchor="start" font-family="Play" alignment-baseline="baseline" fill="]]..WTC..[[">-]].. name .. bits..[[</text>]]
            --DUSystem.print(i.."="..v.."="..type(v))
            svgSizeY = svgSizeY + 30
        end
    end
    self.SVGSize.y = svgSizeY + 5

    SVGind = SVGind + 1
    SVG[SVGind] = '</svg></div>'
    return concat(SVG)
end
