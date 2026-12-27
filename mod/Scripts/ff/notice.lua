-- Tells the player on the main menu which mods were switched off, and why.
--
-- The window looks like the game's settings menu because it is built from it:
-- frame, button, fonts and scroll bar are read from that menu, which is loaded
-- along with the main menu.
local UEHelpers = require("UEHelpers")
local log = require("ff.log")
local timer = require("ff.timer")

local M = {}

local BUTTON = "Okay, I understand"
local WIDTH, HEIGHT, HEADER, PADDING = 900, 540, 92, 6

--- The menu's own widgets are only reachable by walking down from the root.
local function find(widget, name)
    if widget:GetFName():ToString() == name then return widget end
    local ok, count = pcall(function() return widget:GetChildrenCount() end)
    for i = 0, ok and count - 1 or -1 do
        local found = find(widget:GetChildAt(i), name)
        if found then return found end
    end
    return nil
end

--- anchors and offsets work as in the UMG editor: { left, top, right, bottom }.
local function place(slot, anchors, offsets)
    slot:SetAnchors({ Minimum = { X = anchors[1], Y = anchors[2] }, Maximum = { X = anchors[3], Y = anchors[4] } })
    slot:SetOffsets({ Left = offsets[1], Top = offsets[2], Right = offsets[3], Bottom = offsets[4] })
end

local FILL = { 0, 0, 1, 1 }

local function build(menu, content)
    -- Reading on from a part that is not there ends the game, so ask first.
    if not menu.umg_settings:IsValid() then error("the main menu has no settings page", 0) end
    local settings = menu.umg_settings.WidgetTree.RootWidget
    local function look(name) return find(settings, name) or error("the settings menu has no " .. name, 0) end

    -- The window is put on the screen last. Before that nothing is drawn yet, so
    -- plain properties can be set in any order.
    local function new(kind, parent, anchors, offsets)
        local widget = StaticConstructObject(StaticFindObject("/Script/UMG." .. kind), menu.WidgetTree)
        local slot = parent and parent:AddChild(widget)
        if anchors then place(slot, anchors, offsets) end
        return widget, slot
    end
    local function image(parent, like, anchors, offsets)
        new("Image", parent, anchors, offsets).Brush = look(like).Brush
    end
    local function text(parent, like, value, size)
        local widget, slot = new("TextBlock", parent)
        widget.Font = like.Font
        widget.Font.Size = size
        widget.ColorAndOpacity = like.ColorAndOpacity
        widget:SetText(FText(value))
        return widget, slot
    end

    local white, orange = look("TextBlock_30"), look("TextBlock_2")
    local heading = look("EA_graphics").HeaderContent

    local root = new("CanvasPanel")
    image(root, "Image_302", FILL, { 0, 0, 0, 0 }) -- darkens the menu and catches clicks meant for it
    local window = new("CanvasPanel", root, { 0.5, 0.5, 0.5, 0.5 }, { -WIDTH / 2, -HEIGHT / 2, WIDTH, HEIGHT })
    image(window, "Image_30", FILL, { 0, 0, 0, 0 })

    image(window, "Image_8", { 0, 0, 1, 0 }, { PADDING, PADDING, PADDING, HEADER })
    local header = new("VerticalBox", window, { 0, 0, 1, 0 }, { PADDING, PADDING + 10, PADDING, HEADER })
    local title = text(header, white, content.title, 28)
    title.Justification = 1
    local subtitle = text(header, orange, content.subtitle, 16)
    subtitle.Justification = 1

    local list = new("ScrollBox", window, FILL, { PADDING * 2, HEADER + PADDING * 3, PADDING * 2, PADDING * 2 })
    list.WidgetStyle = look("scrollboxRoot").WidgetStyle
    list.WidgetBarStyle = look("scrollboxRoot").WidgetBarStyle
    for _, entry in ipairs(content.entries) do
        local name, slot = text(list, heading, entry.name, 20)
        slot:SetPadding({ Left = 10, Top = 8, Right = 10, Bottom = 0 })
        name.AutoWrapText = true
        local why, below = text(list, white, entry.why, 14)
        below:SetPadding({ Left = 26, Top = 2, Right = 10, Bottom = 4 })
        why.AutoWrapText = true
    end
    image(window, "image_border", FILL, { 0, 0, 0, 0 })

    -- Scripts cannot be told about the click of a button. A check box drawn as a
    -- button remembers that it was clicked, so looking at it now and then is enough.
    local button = new("CheckBox", root, { 0.5, 0.5, 0.5, 0.5 }, { WIDTH / 2 - 260, HEIGHT / 2 + 2, 260, 40 })
    local drawn, style = look("button_apply").WidgetStyle, button.WidgetStyle
    style.CheckBoxType = 1 -- toggle button
    for _, state in ipairs({ "Unchecked", "Checked", "Undetermined" }) do
        style[state .. "Image"] = drawn.Normal
        style[state .. "HoveredImage"] = drawn.Hovered
        style[state .. "PressedImage"] = drawn.Pressed
    end
    style.CheckedSlateSound = drawn.PressedSlateSound
    style.Padding = { Left = 0, Top = 9, Right = 0, Bottom = 0 }
    button.HorizontalAlignment = 2
    text(button, orange, BUTTON, 16)

    place(menu.screenSwi:GetActiveWidget():AddChild(root), FILL, { 0, 0, 0, 0 })
    return root, button
end

--- The main menu, once it has finished rendering its icons.
local function readyMenu()
    for _, menu in ipairs(FindAllOf("ui_menu_C") or {}) do
        if menu:IsValid() and menu:IsInViewport() and menu.screenSwi:IsValid() then
            local page = menu.screenSwi:GetActiveWidget()
            if page:IsValid() and page:GetFName():ToString() == "screen" then return menu end
        end
    end
    return nil
end

local function onMenu()
    local world = UEHelpers.GetWorld()
    return world:IsValid() and world:GetFullName():find("menu") ~= nil
end

--- Shows the windows once, one after the other, when the player gets to the main
--- menu. Each is { title, subtitle, entries = { { name, why }, ... } }, and one
--- without entries is skipped.
function M.show(windows)
    local content = table.remove(windows, 1)
    if not content then return end
    if #content.entries == 0 then return M.show(windows) end
    timer.every(500, function()
        local menu = onMenu() and readyMenu()
        if not menu then return false end
        local ok, window, button = pcall(build, menu, content)
        if not ok then
            log.warn("the window on the main menu could not be shown: %s", tostring(window))
            return true
        end
        timer.every(100, function()
            if not onMenu() then return true end
            if not button:IsChecked() then return false end
            window:RemoveFromParent()
            M.show(windows)
            return true
        end)
        return true
    end)
end

return M
