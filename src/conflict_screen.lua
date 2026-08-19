--[[
    FusionFix conflict notice screen.

    Deep interface:
      ConflictScreen.install(log, notice) -> controller | nil

    `notice` is { title = string, subtitle = string, hint = string,
                  entries = { string, ... } }

    Draws one page over the VotV main menu listing the mods FusionFix turned
    off, with a Back button in the bottom-right corner that dismisses it and
    restores the native menu.

    Technique notes, all of them load-bearing on this build:
      * The installed UE4SS (3.0.1) has no usable Lua ImGui path, so the page
        is built from cooked UMG widgets.
      * Broad Blueprint RegisterHook has correlated with freezes, so the Back
        button is read by polling UButton:IsPressed() from a bounded
        game-thread tick rather than by binding a delegate.
      * Every native widget is left intact. The native button column is only
        hidden and its previous visibility is restored on dismiss.
      * Anything unexpected is swallowed: a broken notice must never take the
        game down with it. Failure means no page, not a crash.
]]

local ConflictScreen = {}

local MENU_CLASS_PATH = "/Game/umg/interfaces/ui_menu.ui_menu_C"
local MENU_BOX_NAME = "VerticalBox_114"
local START_BUTTON_NAME = "button_start"
local START_TEXT_NAME = "tex_btnStart"

local VISIBLE = 0
local COLLAPSED = 1
local POLL_MS = 50
local PAGE_Z_ORDER = 900
local BACK_Z_ORDER = 1000
local BACK_WIDTH = 96
local BACK_HEIGHT = 40
local MAX_ENTRIES = 12

--------------------------------------------------------------------------------
-- UE4SS availability
--------------------------------------------------------------------------------

-- The module is loaded by the same script that does the filesystem work, which
-- also runs in the offline test harness. Outside UE4SS these globals are absent
-- and the screen simply does not exist.
local function ue4ssAvailable()
    return type(NotifyOnNewObject) == "function"
        and type(StaticFindObject) == "function"
        and type(StaticConstructObject) == "function"
        and type(ExecuteInGameThread) == "function"
        and type(LoopAsync) == "function"
end

--------------------------------------------------------------------------------
-- object helpers
--------------------------------------------------------------------------------

local function objectIsValid(object)
    if object == nil then return false end
    local ok, valid = pcall(function() return object:IsValid() end)
    return ok and valid == true
end

local function objectFullName(object)
    if object == nil then return nil end
    local ok, name = pcall(function() return object:GetFullName() end)
    if ok and type(name) == "string" then return name end
    return nil
end

local function makeName(value)
    local ok, name = pcall(FName, value)
    if ok then return name end
    return value
end

local function makeText(value)
    local ok, text = pcall(FText, value)
    if ok then return text end
    return value
end

local function findClass(path)
    local ok, class = pcall(StaticFindObject, path)
    if ok and objectIsValid(class) then return class end
    return nil
end

local function constructWidget(class, outer, name)
    if not objectIsValid(class) or not objectIsValid(outer) then return nil end
    local ok, widget = pcall(StaticConstructObject, class, outer, makeName(name))
    if ok and objectIsValid(widget) then return widget end
    return nil
end

local function getGenerated(owner, name)
    if not objectIsValid(owner) then return nil end
    local ok, widget = pcall(function() return owner[name] end)
    if ok and objectIsValid(widget) then return widget end
    return nil
end

local function nameMatches(widget, name)
    local full = objectFullName(widget)
    if not full then return false end
    if full == name then return true end
    if #full < #name then return false end
    return full:sub(-#name) == name
end

local function findDescendant(root, name)
    if not objectIsValid(root) then return nil end
    local queue, cursor = { root }, 1
    while cursor <= #queue and cursor <= 512 do
        local widget = queue[cursor]
        cursor = cursor + 1
        if nameMatches(widget, name) then return widget end
        local okCount, count = pcall(function() return widget:GetChildrenCount() end)
        if okCount and type(count) == "number" and count >= 0 and count <= 512 then
            for index = 0, count - 1 do
                local okChild, child = pcall(function() return widget:GetChildAt(index) end)
                if okChild and objectIsValid(child) then
                    queue[#queue + 1] = child
                end
            end
        end
    end
    return nil
end

local function getWidget(menu, name)
    local direct = getGenerated(menu, name)
    if direct then return direct end

    local ok, widget = pcall(function() return menu:GetWidgetFromName(makeName(name)) end)
    if ok and objectIsValid(widget) then return widget end

    local okTree, tree = pcall(function() return menu.WidgetTree end)
    if okTree and objectIsValid(tree) then
        local okFind, found = pcall(function() return tree:FindWidget(makeName(name)) end)
        if okFind and objectIsValid(found) then return found end
    end

    for _, rootName in ipairs({ "CanvasPanel_0", "screenSwi", "canvMenu" }) do
        local found = findDescendant(getGenerated(menu, rootName), name)
        if found then return found end
    end
    return nil
end

local function getWidgetTree(menu, anchor)
    if not objectIsValid(menu) then return nil end
    local ok, tree = pcall(function() return menu.WidgetTree end)
    if ok and objectIsValid(tree) then return tree end
    if objectIsValid(anchor) then
        local okOuter, outer = pcall(function() return anchor:GetOuter() end)
        if okOuter and objectIsValid(outer) then return outer end
    end
    return menu
end

local function getSlot(widget)
    if not objectIsValid(widget) then return nil end
    local ok, slot = pcall(function() return widget.Slot end)
    if ok and objectIsValid(slot) then return slot end
    return nil
end

local function addChild(panel, child)
    if not objectIsValid(panel) or not objectIsValid(child) then return false end
    return pcall(function() panel:AddChild(child) end)
end

local function removeChild(panel, child)
    if not objectIsValid(panel) or not objectIsValid(child) then return false end
    local ok, removed = pcall(function() return panel:RemoveChild(child) end)
    return ok and removed ~= false
end

local function setVisibility(widget, visibility)
    if not objectIsValid(widget) then return false end
    return pcall(function() widget:SetVisibility(visibility) end)
end

local function readVisibility(widget)
    if not objectIsValid(widget) then return nil end
    local ok, value = pcall(function() return widget:GetVisibility() end)
    if ok and type(value) == "number" then return value end
    return nil
end

local function setText(widget, value)
    if not objectIsValid(widget) then return false end
    return pcall(function() widget:SetText(makeText(value)) end)
end

local function copyField(target, source, field)
    if not objectIsValid(target) or not objectIsValid(source) then return false end
    local ok, value = pcall(function() return source[field] end)
    if not ok or value == nil then return false end
    return pcall(function() target[field] = value end)
end

local function copyButtonPresentation(button, reference)
    copyField(button, reference, "WidgetStyle")
    for _, field in ipairs({ "HorizontalAlignment", "VerticalAlignment",
                             "ColorAndOpacity", "BackgroundColor", "IsFocusable" }) do
        copyField(button, reference, field)
    end
end

local function copyTextPresentation(text, reference)
    for _, field in ipairs({ "Font", "ColorAndOpacity", "ShadowOffset",
                             "ShadowColorAndOpacity", "Justification" }) do
        copyField(text, reference, field)
    end
end

--------------------------------------------------------------------------------
-- slot geometry
--------------------------------------------------------------------------------

local function getStructField(value, field)
    if value == nil then return nil end
    local ok, result = pcall(function() return value[field] end)
    if ok then return result end
    return nil
end

local function getNumber(value, field, fallback)
    local raw = getStructField(value, field)
    if type(raw) == "number" then return raw end
    return fallback
end

local function plainVector2D(value)
    if value == nil then return nil end
    return { X = getNumber(value, "X", 0), Y = getNumber(value, "Y", 0) }
end

local function plainMargin(value)
    if value == nil then return nil end
    return {
        Left = getNumber(value, "Left", 0),
        Top = getNumber(value, "Top", 0),
        Right = getNumber(value, "Right", 0),
        Bottom = getNumber(value, "Bottom", 0),
    }
end

local function plainAnchors(value)
    if value == nil then return nil end
    local minimum = plainVector2D(getStructField(value, "Minimum"))
    local maximum = plainVector2D(getStructField(value, "Maximum"))
    if minimum == nil or maximum == nil then return nil end
    return { Minimum = minimum, Maximum = maximum }
end

local function findCanvasHost(widget)
    local child = widget
    for _ = 1, 12 do
        local slot = getSlot(child)
        if not slot then return nil, nil end
        local okParent, parent = pcall(function() return slot.Parent end)
        if not okParent or not objectIsValid(parent) then return nil, nil end
        local slotName = objectFullName(slot) or ""
        if slotName:find("CanvasPanelSlot", 1, true)
            or slotName:find("CanvasSlot_", 1, true) then
            return parent, child
        end
        child = parent
    end
    return nil, nil
end

local function copyCanvasSlotGeometry(targetWidget, sourceWidget, zOrder)
    local target, source = getSlot(targetWidget), getSlot(sourceWidget)
    if not objectIsValid(target) or not objectIsValid(source) then return false end

    local okLayout, layout = pcall(function() return source.LayoutData end)
    if not okLayout or layout == nil then return false end
    local anchors = plainAnchors(getStructField(layout, "Anchors"))
    local offsets = plainMargin(getStructField(layout, "Offsets"))
    local alignment = plainVector2D(getStructField(layout, "Alignment"))
    if anchors == nil or offsets == nil or alignment == nil then return false end

    local applied = pcall(function() target:SetAnchors(anchors) end)
    applied = pcall(function() target:SetOffsets(offsets) end) and applied
    applied = pcall(function() target:SetAlignment(alignment) end) and applied
    local okAuto, autoSize = pcall(function() return source.bAutoSize end)
    if okAuto and type(autoSize) == "boolean" then
        pcall(function() target:SetAutoSize(autoSize) end)
    end
    if type(zOrder) == "number" then
        pcall(function() target:SetZOrder(zOrder) end)
    end
    return applied
end

-- Same trick the online page uses: keep the reference control's vertical
-- placement but pin it to the right edge, and state the on-screen size
-- explicitly because the reference lives under a differently scaled parent.
local function mirrorSlotToBottomRight(widget, referenceWidget)
    local target, source = getSlot(widget), getSlot(referenceWidget)
    if not objectIsValid(target) or not objectIsValid(source) then return false end

    local applied = false
    local okLayout, layout = pcall(function() return source.LayoutData end)
    if okLayout and layout ~= nil then
        local anchors = plainAnchors(getStructField(layout, "Anchors"))
        local offsets = plainMargin(getStructField(layout, "Offsets"))
        local alignment = plainVector2D(getStructField(layout, "Alignment"))
        if anchors then
            anchors.Minimum.X, anchors.Maximum.X = 1, 1
            anchors.Minimum.Y, anchors.Maximum.Y = 1, 1
            applied = pcall(function() target:SetAnchors(anchors) end) or applied
        end
        if offsets then
            offsets.Left = -math.abs(offsets.Left)
            offsets.Top = -math.abs(offsets.Top)
            offsets.Right = BACK_WIDTH
            offsets.Bottom = BACK_HEIGHT
            applied = pcall(function() target:SetOffsets(offsets) end) or applied
        end
        if alignment then
            alignment.X, alignment.Y = 1, 1
            applied = pcall(function() target:SetAlignment(alignment) end) or applied
        end
    end
    pcall(function() target:SetAutoSize(false) end)
    applied = pcall(function() target:SetZOrder(BACK_Z_ORDER) end) or applied
    return applied
end

local function setSlotPadding(widget, left, top, right, bottom)
    local slot = getSlot(widget)
    if not objectIsValid(slot) then return false end
    return pcall(function()
        slot:SetPadding({ Left = left, Top = top, Right = right, Bottom = bottom })
    end)
end

--------------------------------------------------------------------------------
-- controller
--------------------------------------------------------------------------------

local Controller = {}
Controller.__index = Controller

function Controller:_logOnce(key, message)
    if self.logged[key] then return end
    self.logged[key] = true
    self.log(message)
end

function Controller:_buildPage(menu)
    local startButton = getWidget(menu, START_BUTTON_NAME)
    local startText = getWidget(menu, START_TEXT_NAME)
    if not objectIsValid(startButton) or not objectIsValid(startText) then
        self:_logOnce("no_reference",
            "menu reference controls not found; conflict notice not shown")
        return nil
    end

    local canvas, layoutReference = findCanvasHost(startButton)
    if not objectIsValid(canvas) or not objectIsValid(layoutReference) then
        self:_logOnce("no_canvas",
            "menu canvas host not found; conflict notice not shown")
        return nil
    end

    local outer = getWidgetTree(menu, startButton)
    local root = constructWidget(
        findClass("/Script/UMG.VerticalBox"), outer, "FusionFix_ConflictPage")
    if not objectIsValid(root) or not addChild(canvas, root) then
        self:_logOnce("no_root", "could not attach the conflict notice page")
        return nil
    end

    local function fail(reason)
        removeChild(canvas, root)
        self:_logOnce("build_failed", "conflict notice not built: " .. reason)
        return nil
    end

    if not copyCanvasSlotGeometry(root, layoutReference, PAGE_Z_ORDER) then
        return fail("page geometry could not be copied")
    end

    local function addLine(name, value, top, bottom)
        local text = constructWidget(findClass("/Script/UMG.TextBlock"), outer, name)
        if not objectIsValid(text) then return nil end
        copyTextPresentation(text, startText)
        setText(text, value)
        if not addChild(root, text) then return nil end
        setSlotPadding(text, 12, top or 2, 12, bottom or 2)
        return text
    end

    if not addLine("FusionFix_Title", self.notice.title, 10, 6) then
        return fail("title could not be created")
    end
    if self.notice.subtitle ~= "" and
        not addLine("FusionFix_Subtitle", self.notice.subtitle, 0, 8) then
        return fail("subtitle could not be created")
    end

    local shown = 0
    for index, entry in ipairs(self.notice.entries) do
        if index > MAX_ENTRIES then
            addLine("FusionFix_More",
                "... +" .. (#self.notice.entries - MAX_ENTRIES) .. " more", 2, 2)
            break
        end
        if not addLine("FusionFix_Entry_" .. index, "- " .. entry, 1, 1) then
            return fail("mod list could not be created")
        end
        shown = shown + 1
    end
    if shown == 0 then return fail("no entries to show") end

    if self.notice.hint ~= "" then
        addLine("FusionFix_Hint", self.notice.hint, 10, 10)
    end

    -- Back control, styled from the native start button and pinned bottom-right.
    local back = constructWidget(findClass("/Script/UMG.Button"), outer, "FusionFix_Back")
    local backText = constructWidget(
        findClass("/Script/UMG.TextBlock"), outer, "FusionFix_BackText")
    if not objectIsValid(back) or not objectIsValid(backText) then
        return fail("back control could not be constructed")
    end
    copyButtonPresentation(back, startButton)
    copyTextPresentation(backText, startText)
    setText(backText, self.notice.back)
    if not pcall(function() back:SetContent(backText) end) then
        return fail("back label could not be attached")
    end
    if not addChild(canvas, back) then
        return fail("back control could not be attached")
    end
    mirrorSlotToBottomRight(back, layoutReference)

    local column = getWidget(menu, MENU_BOX_NAME)
    return {
        canvas = canvas,
        root = root,
        back = back,
        column = column,
        columnVisibility = readVisibility(column),
        backPressed = false,
    }
end

function Controller:_show()
    local page = self.page
    if not page then return end
    setVisibility(page.root, VISIBLE)
    setVisibility(page.back, VISIBLE)
    -- Hide the native button column so this reads as its own screen. Its
    -- previous value was captured at build time and is put back on dismiss.
    if objectIsValid(page.column) then
        setVisibility(page.column, COLLAPSED)
    end
end

function Controller:_dismiss()
    local page = self.page
    if not page then return end
    setVisibility(page.root, COLLAPSED)
    setVisibility(page.back, COLLAPSED)
    if objectIsValid(page.column) then
        setVisibility(page.column, page.columnVisibility or VISIBLE)
    end
    self.dismissed = true
    self.log("conflict notice dismissed")
end

function Controller:_pollBack()
    local page = self.page
    if not page or self.dismissed then return end
    local ok, pressed = pcall(function() return page.back:IsPressed() end)
    if not ok then return end
    -- Edge detection: act on the release, not on every frame it is held.
    if page.backPressed and not pressed then
        self:_dismiss()
    end
    page.backPressed = pressed == true
end

function Controller:_tick()
    if self.stopped then return end

    local menu = self.pendingMenu
    if objectIsValid(menu) and menu ~= self.current then
        self.current = menu
        self.page = nil
        self.dismissed = false
        local page = self:_buildPage(menu)
        if page then
            self.page = page
            self:_show()
            self.log("conflict notice shown on the main menu")
        end
    end

    if self.page and not objectIsValid(self.page.root) then
        self.page = nil
        self.current = nil
        return
    end
    self:_pollBack()
end

function Controller:_startLoop()
    local ok, err = pcall(LoopAsync, POLL_MS, function()
        if self.stopped then return true end
        if self.inFlight then return false end
        self.inFlight = true
        local okSchedule = pcall(ExecuteInGameThread, function()
            local okTick, tickErr = pcall(function() self:_tick() end)
            self.inFlight = false
            if not okTick then
                self:_logOnce("tick_error", "notice tick failed: " .. tostring(tickErr))
            end
        end)
        if not okSchedule then
            self.inFlight = false
        end
        return false
    end)
    if not ok then
        self:_logOnce("loop_error", "could not start the notice poll: " .. tostring(err))
        return false
    end
    return true
end

function Controller:stop()
    self.stopped = true
end

--------------------------------------------------------------------------------

function ConflictScreen.install(log, notice)
    if type(log) ~= "function" then return nil end
    if type(notice) ~= "table" or type(notice.entries) ~= "table"
        or #notice.entries == 0 then
        return nil
    end
    if not ue4ssAvailable() then
        log("UE4SS widget API unavailable; conflict notice limited to the log")
        return nil
    end

    local self = setmetatable({
        log = log,
        notice = {
            title = tostring(notice.title or ""),
            subtitle = tostring(notice.subtitle or ""),
            hint = tostring(notice.hint or ""),
            back = tostring(notice.back or "BACK"),
            entries = notice.entries,
        },
        current = nil,
        pendingMenu = nil,
        page = nil,
        dismissed = false,
        stopped = false,
        inFlight = false,
        logged = {},
    }, Controller)

    local okNotify, notifyErr = pcall(NotifyOnNewObject, MENU_CLASS_PATH, function(menu)
        if not self.stopped then self.pendingMenu = menu end
    end)
    if not okNotify then
        log("NotifyOnNewObject unavailable; conflict notice not shown: "
            .. tostring(notifyErr))
        return nil
    end

    if not self:_startLoop() then return nil end
    return self
end

return ConflictScreen
