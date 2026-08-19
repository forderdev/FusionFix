--[[
    Offline harness for conflict_screen.lua.

    Stands up a fake UE4SS surface - object model, widget tree, class registry,
    loop scheduler - and drives the controller through a full cycle: menu
    appears, page is built, Back is pressed, page is dismissed.

    This cannot prove the real UMG calls are correct; only the game can. What it
    does prove is that the control flow, the nil handling, the press edge
    detection and the visibility bookkeeping behave, which is everything that
    would otherwise only be discovered by a player.

    Returns a results table for the Python runner.
]]

local MODULE_PATH = ...

local results = {}
local function record(name, condition, detail)
    results[#results + 1] = {
        name = name,
        ok = condition and true or false,
        detail = tostring(detail or ""),
    }
end

--------------------------------------------------------------------------------
-- fake engine
--------------------------------------------------------------------------------

local constructed = {}
local Widget = {}
Widget.__index = Widget

local function newWidget(name, kind)
    local widget = setmetatable({
        _name = name,
        _kind = kind or "Widget",
        _children = {},
        _visibility = 0,
        _text = nil,
        _content = nil,
        _pressed = false,
        Slot = nil,
        removed = false,
    }, Widget)
    return widget
end

function Widget:IsValid() return not self.removed end
function Widget:GetFullName() return self._kind .. " " .. self._name end
function Widget:GetChildrenCount() return #self._children end
function Widget:GetChildAt(index) return self._children[index + 1] end

local function newSlot(parent, kindName)
    return {
        _kind = kindName,
        Parent = parent,
        bAutoSize = false,
        LayoutData = {
            Anchors = { Minimum = { X = 0, Y = 0 }, Maximum = { X = 0, Y = 1 } },
            Offsets = { Left = 40, Top = 60, Right = 320, Bottom = 48 },
            Alignment = { X = 0, Y = 0 },
        },
        applied = {},
        IsValid = function() return true end,
        GetFullName = function(self) return self._kind end,
        SetAnchors = function(self, value) self.applied.anchors = value end,
        SetOffsets = function(self, value) self.applied.offsets = value end,
        SetAlignment = function(self, value) self.applied.alignment = value end,
        SetAutoSize = function(self, value) self.applied.autoSize = value end,
        SetZOrder = function(self, value) self.applied.zOrder = value end,
        SetPadding = function(self, value) self.applied.padding = value end,
    }
end

function Widget:AddChild(child)
    self._children[#self._children + 1] = child
    -- A canvas hands out canvas slots; everything else hands out box slots.
    local kind = self._kind == "CanvasPanel"
        and "CanvasPanelSlot_gen" or "VerticalBoxSlot_gen"
    child.Slot = newSlot(self, kind)
    return child.Slot
end

function Widget:RemoveChild(child)
    for index, candidate in ipairs(self._children) do
        if candidate == child then
            table.remove(self._children, index)
            child.Slot = nil
            return true
        end
    end
    return false
end

function Widget:SetVisibility(value) self._visibility = value end
function Widget:GetVisibility() return self._visibility end
function Widget:SetText(value) self._text = value end
function Widget:SetContent(value) self._content = value; return true end
function Widget:IsPressed() return self._pressed end
function Widget:GetOuter() return _G.__widgetTree end
function Widget:GetWidgetFromName(name)
    for _, widget in ipairs(constructed) do
        if widget._name == name then return widget end
    end
    return nil
end

-- Cooked menu: a canvas holding the native button column, which holds the
-- start button used as the style and geometry reference.
local canvas = newWidget("CanvasPanel_0", "CanvasPanel")
local column = newWidget("VerticalBox_114", "VerticalBox")
local startButton = newWidget("button_start", "Button")
local startText = newWidget("tex_btnStart", "TextBlock")

canvas:AddChild(column)
column:AddChild(startButton)
startButton._content = startText
startText.Slot = newSlot(startButton, "ButtonSlot_gen")

local widgetTree = newWidget("WidgetTree", "WidgetTree")
widgetTree.RootWidget = canvas
widgetTree.FindWidget = function(self, name)
    if name == "button_start" then return startButton end
    if name == "tex_btnStart" then return startText end
    if name == "VerticalBox_114" then return column end
    return nil
end
_G.__widgetTree = widgetTree

local menu = newWidget("ui_menu_C_0", "ui_menu_C")
menu.WidgetTree = widgetTree
menu.button_start = startButton
menu.tex_btnStart = startText
menu.VerticalBox_114 = column
menu.CanvasPanel_0 = canvas

local KNOWN_CLASSES = {
    ["/Script/UMG.Button"] = "Button",
    ["/Script/UMG.TextBlock"] = "TextBlock",
    ["/Script/UMG.VerticalBox"] = "VerticalBox",
}

_G.FName = function(value) return value end
_G.FText = function(value) return value end

_G.StaticFindObject = function(path)
    local kind = KNOWN_CLASSES[path]
    if not kind then return nil end
    return { _kind = kind, IsValid = function() return true end }
end

_G.StaticConstructObject = function(class, outer, name)
    local widget = newWidget(name, class._kind)
    constructed[#constructed + 1] = widget
    return widget
end

local notifyCallback = nil
_G.NotifyOnNewObject = function(_, callback) notifyCallback = callback end

local loopCallback = nil
_G.LoopAsync = function(_, callback) loopCallback = callback end
_G.ExecuteInGameThread = function(callback) callback() end

--------------------------------------------------------------------------------
-- drive it
--------------------------------------------------------------------------------

local chunk, loadError = loadfile(MODULE_PATH)
if not chunk then
    record("module loads", false, loadError)
    return results
end
local ok, ConflictScreen = pcall(chunk)
record("module loads", ok and type(ConflictScreen) == "table", ConflictScreen)
if not ok or type(ConflictScreen) ~= "table" then return results end

local logged = {}
local function log(message) logged[#logged + 1] = tostring(message) end

local controller = ConflictScreen.install(log, {
    title = "THESE MODS WERE TURNED OFF BECAUSE THEY CONFLICT WITH FUSION",
    subtitle = "They replace a datatable Fusion also writes.",
    hint = "Ask the author for a _list delta.",
    back = "BACK",
    entries = { "Unknown-AAKO", "Someone-OtherProp" },
})
record("install returns a controller", controller ~= nil)
if controller == nil then return results end
record("notify hooked", notifyCallback ~= nil)
record("loop started", loopCallback ~= nil)

-- The menu shows up.
notifyCallback(menu)
loopCallback()

local page = nil
for _, widget in ipairs(constructed) do
    if widget._name == "FusionFix_ConflictPage" then page = widget end
end
record("page built", page ~= nil)
if page == nil then
    record("build log", false, table.concat(logged, " | "))
    return results
end

record("page attached to the canvas", page.Slot ~= nil and page.Slot.Parent == canvas)
record("page z-order set", page.Slot and page.Slot.applied.zOrder == 900,
    page.Slot and tostring(page.Slot.applied.zOrder))

local titleText, entryCount, back, backText = nil, 0, nil, nil
for _, widget in ipairs(constructed) do
    if widget._name == "FusionFix_Title" then titleText = widget end
    if widget._name:find("FusionFix_Entry_", 1, true) then entryCount = entryCount + 1 end
    if widget._name == "FusionFix_Back" then back = widget end
    if widget._name == "FusionFix_BackText" then backText = widget end
end
record("title rendered",
    titleText ~= nil and titleText._text ==
    "THESE MODS WERE TURNED OFF BECAUSE THEY CONFLICT WITH FUSION",
    titleText and titleText._text)
record("one line per mod", entryCount == 2, entryCount)
record("back button built", back ~= nil)
record("back label set", backText ~= nil and backText._text == "BACK",
    backText and backText._text)
record("back is the button's content", back ~= nil and back._content == backText)

-- Bottom-right pinning and layering.
if back and back.Slot then
    local anchors = back.Slot.applied.anchors
    local alignment = back.Slot.applied.alignment
    record("back anchored to the bottom-right corner",
        anchors ~= nil and anchors.Minimum.X == 1 and anchors.Maximum.X == 1
        and anchors.Minimum.Y == 1 and anchors.Maximum.Y == 1)
    record("back aligned to its own bottom-right",
        alignment ~= nil and alignment.X == 1 and alignment.Y == 1)
    record("back above the page", back.Slot.applied.zOrder == 1000,
        back.Slot.applied.zOrder)
else
    record("back slot present", false)
end

record("page visible", page._visibility == 0, page._visibility)
record("native column hidden", column._visibility == 1, column._visibility)
record("back visible", back._visibility == 0, back._visibility)

-- Idle ticks must not rebuild or flicker anything.
local constructedAfterBuild = #constructed
loopCallback()
loopCallback()
record("idle ticks build nothing new", #constructed == constructedAfterBuild,
    #constructed - constructedAfterBuild)
record("still shown while idle", page._visibility == 0 and column._visibility == 1)

-- Press and hold: nothing happens until release.
back._pressed = true
loopCallback()
record("held button does not dismiss", page._visibility == 0, page._visibility)

back._pressed = false
loopCallback()
record("release dismisses the page", page._visibility == 1, page._visibility)
record("release hides the back button", back._visibility == 1, back._visibility)
record("native column restored", column._visibility == 0, column._visibility)

-- Once dismissed it stays dismissed, and a second press changes nothing.
back._pressed = true
loopCallback()
back._pressed = false
loopCallback()
record("stays dismissed", page._visibility == 1 and column._visibility == 0)

controller:stop()
local stopped = loopCallback()
record("stop ends the loop", stopped == true, stopped)

-- Guard rails.
record("no entries means no controller",
    ConflictScreen.install(log, { title = "x", entries = {} }) == nil)
record("bad notice means no controller",
    ConflictScreen.install(log, nil) == nil)

return results
