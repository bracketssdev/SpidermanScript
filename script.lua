--[=[
    SPIDERMAN GUI v2  (LocalScript)

    KEYS
      Q (hold)        Auto web swing (keeps shooting + chaining swings, no W needed, steer with camera)
      Q (tap)         Web zip (pull yourself to where you aim)
      Y               Slingshot (fling yourself along your aim)
      U               Hang from a web (U again / Space to drop)
      F               Wall climb on/off          V   rotate climb direction 90 degrees
      T               Super jump on/off (+15 JumpPower)
      Left Shift      Sprint (+50 WalkSpeed) with trail, dust and FOV kick
      H               Spider sense on/off        Middle Mouse (hold)   Distance indicator
      J               Pose (crouch)              K   Spidey idle stance on/off
      P               Upside-down hang (P again / Space to drop)
      Z / X / C       Airtricks 1-3              S + Z / X / C   Airtricks 4-6
      Right Shift     Show / hide menu           [-] hide      [X] unload everything

    WEB IMAGES
      Paste an asset id into WEB_TEXTURE_ID (strand texture) and/or WEB_SPLAT_IMAGE_ID
      (picture shown where the web sticks). If left empty, webs are drawn procedurally:
      three twisted glowing strands + a spiderweb pattern built from parts at the impact point.

    SAFETY
      Every frame runs in pcall, everything changed is restored on toggle-off / death /
      respawn / unload, nothing can yield forever.
]=]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Unload any older copy first
if _G.SpidermanGuiUnload then
	pcall(_G.SpidermanGuiUnload)
end
do
	local og = playerGui:FindFirstChild("SpidermanGui")
	if og then og:Destroy() end
	local ow = workspace:FindFirstChild("SpiderWebs_Local")
	if ow then ow:Destroy() end
end

----------------------------------------------------------------------
-- Config
----------------------------------------------------------------------
local CREATOR_USER_ID = 8990439759

local WEB_TEXTURE_ID = ""        -- e.g. "1234567890"  (texture stretched along the web strands)
local WEB_SPLAT_IMAGE_ID = ""    -- e.g. "1234567890"  (image shown where the web sticks to a surface)

local SUPER_JUMP_BONUS = 15
local SPRINT_BONUS = 50

local TAP_TIME = 0.18            -- Q released faster than this = zip, held longer = auto swing
local WEB_RANGE = 260
local REACH_TIME = 0.1
local SWING_ACCEL = 85           -- automatic forward push while swinging
local SWING_MAX_SPEED = 190
local SWING_MIN_LEN = 18
local SWING_RELEASE_BEHIND = 0.65  -- higher = holds the web longer after passing the anchor (0 to 0.95)
local SWING_MAX_TIME = 3.5
local SWING_RESHOOT_DELAY = 0.1
local WEB_RELEASE_BOOST = 10
local ZIP_SPEED = 130
local SLING_SPEED = 160
local SLING_COOLDOWN = 1.0

local SENSE_RANGE = 70
local SENSE_ALERT_RANGE = 35

local WALL_CHECK_FORWARD = 3.5
local WALL_CHECK_DOWN = 5.5
local LOSE_SURFACE_GRACE = 0.15
local JUMP_COOLDOWN = 0.35
local POSE_SPEED = 12
local MAX_CONSECUTIVE_ERRORS = 3

local THEME = {
	red = Color3.fromRGB(222, 30, 52),
	blue = Color3.fromRGB(30, 82, 222),
	dark = Color3.fromRGB(10, 12, 22),
	text = Color3.fromRGB(246, 248, 255),
	sub = Color3.fromRGB(198, 204, 226),
	off = Color3.fromRGB(70, 74, 94),
}

----------------------------------------------------------------------
-- State
----------------------------------------------------------------------
local FEATURE_ORDER = { "climb", "jump", "sprint", "web", "indicator", "sense", "tricks", "idle" }
local features = {}
for _, n in ipairs(FEATURE_ORDER) do
	features[n] = false
end

local connections = {}
local unloaded = false
local charCleanup = nil

local sprintHeld = false
local qDown = false
local qDownTime = 0
local swingHeld = false
local mmbDown = false

local req = { zip = false, sling = false, hang = false, invert = false, trick = nil, pose = false, rotate = false }

local isOnWall = false
local climbRot = 0
local currentNormal = Vector3.new(0, 1, 0)
local smoothedUp = Vector3.new(0, 1, 0)
local jumpCooldownUntil = 0
local lastSurfaceTime = 0

local fovExtra = 0

local A = CFrame.Angles
local function R(deg) return math.rad(deg) end

local function conn(signal, fn)
	local c = signal:Connect(fn)
	table.insert(connections, c)
	return c
end

local function isTyping()
	return UserInputService:GetFocusedTextBox() ~= nil
end

local function getCamera()
	return workspace.CurrentCamera
end

----------------------------------------------------------------------
-- UI helpers
----------------------------------------------------------------------
-- red | dark seam | blue  (a straight red-to-blue fade turns pink/purple in the middle)
local RED_BLUE = ColorSequence.new({
	ColorSequenceKeypoint.new(0, THEME.red),
	ColorSequenceKeypoint.new(0.38, THEME.red),
	ColorSequenceKeypoint.new(0.5, THEME.dark),
	ColorSequenceKeypoint.new(0.62, THEME.blue),
	ColorSequenceKeypoint.new(1, THEME.blue),
})

local function redBlue(rotation)
	local g = Instance.new("UIGradient")
	g.Color = RED_BLUE
	g.Rotation = rotation or 0
	return g
end

local function round(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
	return c
end

local function makeLabel(parent, props)
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Font = Enum.Font.Gotham
	l.TextColor3 = THEME.text
	l.TextSize = 14
	l.TextXAlignment = Enum.TextXAlignment.Left
	for k, v in pairs(props) do
		l[k] = v
	end
	l.Parent = parent
	return l
end

----------------------------------------------------------------------
-- GUI
----------------------------------------------------------------------
local gui = Instance.new("ScreenGui")
gui.Name = "SpidermanGui"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.DisplayOrder = 50
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling -- keeps buttons/text drawn ON TOP of the gradient panel
gui.Parent = playerGui

local webFolder = Instance.new("Folder")
webFolder.Name = "SpiderWebs_Local"
webFolder.Parent = workspace

-- Spider-sense screen-edge overlay (sits behind the menu)
local senseOverlay = Instance.new("Frame")
senseOverlay.Name = "SenseOverlay"
senseOverlay.Size = UDim2.new(1, 0, 1, 0)
senseOverlay.BackgroundTransparency = 1
senseOverlay.Visible = false
senseOverlay.ZIndex = 0
senseOverlay.Parent = gui

local senseEdges = {}
do
	local defs = {
		{ pos = UDim2.new(0, 0, 0, 0), size = UDim2.new(1, 0, 0.22, 0), rot = 90 },
		{ pos = UDim2.new(0, 0, 0.78, 0), size = UDim2.new(1, 0, 0.22, 0), rot = 270 },
		{ pos = UDim2.new(0, 0, 0, 0), size = UDim2.new(0.14, 0, 1, 0), rot = 0 },
		{ pos = UDim2.new(0.86, 0, 0, 0), size = UDim2.new(0.14, 0, 1, 0), rot = 180 },
	}
	for _, d in ipairs(defs) do
		local f = Instance.new("Frame")
		f.Position = d.pos
		f.Size = d.size
		f.BackgroundColor3 = Color3.fromRGB(255, 40, 40)
		f.BorderSizePixel = 0
		f.Active = false
		f.ZIndex = 0
		f.Parent = senseOverlay
		local g = Instance.new("UIGradient")
		g.Rotation = d.rot
		g.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.15),
			NumberSequenceKeypoint.new(1, 1),
		})
		g.Parent = f
		table.insert(senseEdges, f)
	end
end

local main = Instance.new("Frame")
main.Name = "Main"
main.Size = UDim2.new(0, 460, 0, 336)
main.Position = UDim2.new(0.5, -230, 0.5, -168)
main.BackgroundColor3 = Color3.new(1, 1, 1)
main.BorderSizePixel = 0
main.Active = true
main.ZIndex = 2
main.Parent = gui
round(main, 14)
redBlue(35).Parent = main

local uiScale = Instance.new("UIScale")
uiScale.Parent = main

local mainStroke = Instance.new("UIStroke")
mainStroke.Thickness = 2
mainStroke.Color = Color3.new(1, 1, 1)
mainStroke.Transparency = 0.25
mainStroke.Parent = main
redBlue(-35).Parent = mainStroke

local topBar = Instance.new("Frame")
topBar.Name = "TopBar"
topBar.Size = UDim2.new(1, 0, 0, 40)
topBar.BackgroundColor3 = THEME.dark
topBar.BackgroundTransparency = 0.4
topBar.BorderSizePixel = 0
topBar.Parent = main
round(topBar, 14)

makeLabel(topBar, {
	Name = "Title",
	Text = "SPIDERMAN GUI",
	Font = Enum.Font.GothamBlack,
	TextSize = 18,
	Position = UDim2.new(0, 16, 0, 0),
	Size = UDim2.new(1, -110, 1, 0),
	TextStrokeTransparency = 0.6,
})

local minBtn = Instance.new("TextButton")
minBtn.Name = "MinimizeBtn"
minBtn.Size = UDim2.new(0, 28, 0, 28)
minBtn.Position = UDim2.new(1, -72, 0.5, -14)
minBtn.BackgroundColor3 = THEME.blue
minBtn.Text = "-"
minBtn.TextColor3 = Color3.new(1, 1, 1)
minBtn.Font = Enum.Font.GothamBlack
minBtn.TextSize = 18
minBtn.Parent = topBar
round(minBtn, 8)

local closeBtn = Instance.new("TextButton")
closeBtn.Name = "CloseBtn"
closeBtn.Size = UDim2.new(0, 28, 0, 28)
closeBtn.Position = UDim2.new(1, -38, 0.5, -14)
closeBtn.BackgroundColor3 = THEME.red
closeBtn.Text = "X"
closeBtn.TextColor3 = Color3.new(1, 1, 1)
closeBtn.Font = Enum.Font.GothamBlack
closeBtn.TextSize = 14
closeBtn.Parent = topBar
round(closeBtn, 8)

local sidebar = Instance.new("Frame")
sidebar.Name = "Sidebar"
sidebar.Position = UDim2.new(0, 8, 0, 48)
sidebar.Size = UDim2.new(0, 104, 0, 252)
sidebar.BackgroundColor3 = THEME.dark
sidebar.BackgroundTransparency = 0.45
sidebar.BorderSizePixel = 0
sidebar.Parent = main
round(sidebar, 10)

local sidebarLayout = Instance.new("UIListLayout")
sidebarLayout.Padding = UDim.new(0, 6)
sidebarLayout.SortOrder = Enum.SortOrder.LayoutOrder
sidebarLayout.Parent = sidebar

local sidebarPad = Instance.new("UIPadding")
sidebarPad.PaddingTop = UDim.new(0, 6)
sidebarPad.PaddingLeft = UDim.new(0, 6)
sidebarPad.PaddingRight = UDim.new(0, 6)
sidebarPad.Parent = sidebar

local content = Instance.new("Frame")
content.Name = "Content"
content.Position = UDim2.new(0, 120, 0, 48)
content.Size = UDim2.new(0, 332, 0, 252)
content.BackgroundTransparency = 1
content.Parent = main

local statusLabel = makeLabel(main, {
	Name = "Status",
	Text = "Status: Idle",
	TextSize = 11,
	Position = UDim2.new(0, 14, 0, 306),
	Size = UDim2.new(0.6, -14, 0, 22),
})

makeLabel(main, {
	Name = "Hint",
	Text = "Right Shift: show / hide",
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Right,
	Position = UDim2.new(0.6, 0, 0, 306),
	Size = UDim2.new(0.4, -14, 0, 22),
})

local pages = {}
local catButtons = {}
local CATEGORIES = { "Main", "Movement", "Web", "Abilities", "Credits" }

local function createPage(name)
	local page = Instance.new("ScrollingFrame")
	page.Name = name .. "Page"
	page.Size = UDim2.new(1, 0, 1, 0)
	page.BackgroundTransparency = 1
	page.BorderSizePixel = 0
	page.ScrollBarThickness = 3
	page.ScrollBarImageColor3 = Color3.new(1, 1, 1)
	page.AutomaticCanvasSize = Enum.AutomaticSize.Y
	page.CanvasSize = UDim2.new(0, 0, 0, 0)
	page.ScrollingDirection = Enum.ScrollingDirection.Y
	page.Visible = false
	page.Parent = content

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 8)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = page

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 2)
	pad.PaddingLeft = UDim.new(0, 2)
	pad.Parent = page

	pages[name] = page
	return page
end

local function selectCategory(name)
	for pageName, page in pairs(pages) do
		page.Visible = (pageName == name)
	end
	for btnName, btn in pairs(catButtons) do
		local selected = (btnName == name)
		btn.BackgroundColor3 = selected and Color3.new(1, 1, 1) or THEME.dark
		btn.BackgroundTransparency = selected and 0 or 0.35
		local label = btn:FindFirstChild("TabText")
		if label then label.TextColor3 = selected and Color3.new(1, 1, 1) or THEME.sub end
		local g = btn:FindFirstChildOfClass("UIGradient")
		if g then g.Enabled = selected end
	end
end

for i, name in ipairs(CATEGORIES) do
	createPage(name)

	local btn = Instance.new("TextButton")
	btn.Name = name .. "Tab"
	btn.LayoutOrder = i
	btn.Size = UDim2.new(1, 0, 0, 38)
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.BorderSizePixel = 0
	btn.Parent = sidebar
	round(btn, 9)
	local g = redBlue(0)
	g.Enabled = false
	g.Parent = btn
	-- text is a separate label so the button gradient does not tint it
	makeLabel(btn, {
		Name = "TabText",
		Text = name,
		Font = Enum.Font.GothamBold,
		Size = UDim2.new(1, 0, 1, 0),
		TextXAlignment = Enum.TextXAlignment.Center,
	})
	catButtons[name] = btn

	conn(btn.MouseButton1Click, function()
		selectCategory(name)
	end)
end

local function addCard(parent, height, order)
	local card = Instance.new("Frame")
	card.Size = UDim2.new(1, -8, 0, height)
	card.BackgroundColor3 = THEME.dark
	card.BackgroundTransparency = 0.4
	card.BorderSizePixel = 0
	card.LayoutOrder = order or 0
	card.Parent = parent
	round(card, 10)
	local s = Instance.new("UIStroke")
	s.Color = Color3.new(1, 1, 1)
	s.Transparency = 0.85
	s.Parent = card
	return card
end

local function createToggle(parent, order, titleText, descText, onChanged)
	local row = addCard(parent, 54, order)

	makeLabel(row, {
		Text = titleText,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		Position = UDim2.new(0, 12, 0, 7),
		Size = UDim2.new(1, -80, 0, 18),
	})
	makeLabel(row, {
		Text = descText,
		TextSize = 11,
		TextColor3 = THEME.sub,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.new(0, 12, 0, 27),
		Size = UDim2.new(1, -80, 0, 18),
	})

	local switch = Instance.new("Frame")
	switch.AnchorPoint = Vector2.new(1, 0.5)
	switch.Position = UDim2.new(1, -12, 0.5, 0)
	switch.Size = UDim2.new(0, 46, 0, 24)
	switch.BackgroundColor3 = THEME.off
	switch.BorderSizePixel = 0
	switch.Parent = row
	round(switch, 12)

	local grad = redBlue(0)
	grad.Enabled = false
	grad.Parent = switch

	local knob = Instance.new("Frame")
	knob.Size = UDim2.new(0, 18, 0, 18)
	knob.Position = UDim2.new(0, 3, 0.5, -9)
	knob.BackgroundColor3 = Color3.new(1, 1, 1)
	knob.BorderSizePixel = 0
	knob.Parent = switch
	round(knob, 9)

	local hit = Instance.new("TextButton")
	hit.Size = UDim2.new(1, 0, 1, 0)
	hit.BackgroundTransparency = 1
	hit.Text = ""
	hit.ZIndex = 5
	hit.Parent = row

	local state = false
	local api = {}

	function api.setVisual(s)
		state = s
		grad.Enabled = s
		switch.BackgroundColor3 = s and Color3.new(1, 1, 1) or THEME.off
		TweenService:Create(knob, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = s and UDim2.new(1, -21, 0.5, -9) or UDim2.new(0, 3, 0.5, -9),
		}):Play()
	end

	conn(hit.MouseButton1Click, function()
		onChanged(not state)
	end)

	return api
end

local function addInfo(parent, order, height, text)
	local card = addCard(parent, height, order)
	makeLabel(card, {
		Text = text,
		TextSize = 12,
		TextColor3 = THEME.sub,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.new(0, 12, 0, 8),
		Size = UDim2.new(1, -24, 1, -16),
	})
	return card
end

----------------------------------------------------------------------
-- Feature toggles
----------------------------------------------------------------------
local toggleUI = {}
local masterUI = nil

local function allOn()
	for _, n in ipairs(FEATURE_ORDER) do
		if not features[n] then return false end
	end
	return true
end

local function setFeature(name, state)
	features[name] = state
	if toggleUI[name] then toggleUI[name].setVisual(state) end
	if masterUI then masterUI.setVisual(allOn()) end
end

local function makeFeatureToggle(page, order, name, title, desc)
	toggleUI[name] = createToggle(page, order, title, desc, function(s)
		setFeature(name, s)
	end)
end

-- Main
masterUI = createToggle(pages.Main, 1, "Spidey Mode (All)", "Turns every Spidey feature on or off", function(s)
	for _, n in ipairs(FEATURE_ORDER) do
		setFeature(n, s)
	end
	masterUI.setVisual(s)
end)
addInfo(pages.Main, 2, 254,
	"Controls\n" ..
	"Q hold: auto web swing\n" ..
	"Q tap: web zip\n" ..
	"Y: slingshot      U: hang\n" ..
	"F: wall climb      V: rotate climb\n" ..
	"T: super jump      Left Shift: sprint\n" ..
	"H: spider sense\n" ..
	"Middle Mouse: distance indicator\n" ..
	"J: pose      K: idle stance\n" ..
	"P: upside-down hang\n" ..
	"Z / X / C: airtricks 1-3\n" ..
	"S + Z / X / C: airtricks 4-6\n" ..
	"Right Shift: show / hide menu\n" ..
	"[-] hides the menu, [X] unloads everything")

-- Movement
makeFeatureToggle(pages.Movement, 1, "climb", "Spidey Climb", "Walk on walls & ceilings [F], rotate [V]")
makeFeatureToggle(pages.Movement, 2, "jump", "Super Jump", "+15 JumpPower [T]")
makeFeatureToggle(pages.Movement, 3, "sprint", "Spidey Sprint", "Hold Left Shift for +50 speed")

-- Web
makeFeatureToggle(pages.Web, 1, "web", "Web Swing", "Q swing/zip, Y sling, U/P hang")
makeFeatureToggle(pages.Web, 2, "indicator", "Distance Indicator", "Hold Middle Mouse to see distance")
addInfo(pages.Web, 3, 110,
	"Hold Q and the script auto-aims webs ahead and above you, swings, lets go at the right moment and " ..
	"shoots the next one. Steer with the camera. Tap Q to zip to where you aim, Y to sling yourself " ..
	"forward, U to hang (Space drops you).")

-- Abilities
makeFeatureToggle(pages.Abilities, 1, "sense", "Spider Sense", "Outlines nearby players [H]")
makeFeatureToggle(pages.Abilities, 2, "tricks", "Airtricks & Pose", "Z/X/C flips, S+Z/X/C more, J pose")
makeFeatureToggle(pages.Abilities, 3, "idle", "Spidey Idle", "Custom idle stance [K]")

-- Credits
local creditsCard = addCard(pages.Credits, 120, 1)

local avatarFrame = Instance.new("Frame")
avatarFrame.Size = UDim2.new(0, 84, 0, 84)
avatarFrame.Position = UDim2.new(0, 14, 0.5, -42)
avatarFrame.BackgroundColor3 = Color3.new(1, 1, 1)
avatarFrame.BorderSizePixel = 0
avatarFrame.Parent = creditsCard
round(avatarFrame, 42)
redBlue(45).Parent = avatarFrame

local avatar = Instance.new("ImageLabel")
avatar.Size = UDim2.new(1, -6, 1, -6)
avatar.Position = UDim2.new(0, 3, 0, 3)
avatar.BackgroundColor3 = THEME.dark
avatar.BorderSizePixel = 0
avatar.Image = "rbxthumb://type=AvatarHeadShot&id=" .. CREATOR_USER_ID .. "&w=150&h=150"
avatar.Parent = avatarFrame
round(avatar, 39)

makeLabel(creditsCard, {
	Text = "Spidey Gramps",
	Font = Enum.Font.GothamBlack,
	TextSize = 20,
	Position = UDim2.new(0, 112, 0, 14),
	Size = UDim2.new(1, -124, 0, 24),
})

local usernameLabel = makeLabel(creditsCard, {
	Text = "ID " .. CREATOR_USER_ID,
	TextSize = 12,
	TextColor3 = THEME.sub,
	Position = UDim2.new(0, 112, 0, 38),
	Size = UDim2.new(1, -124, 0, 16),
})

makeLabel(creditsCard, {
	Text = "This player, usually named Spidey Gramps, made this script.",
	TextSize = 12,
	TextWrapped = true,
	TextYAlignment = Enum.TextYAlignment.Top,
	Position = UDim2.new(0, 112, 0, 60),
	Size = UDim2.new(1, -124, 0, 46),
})

task.spawn(function()
	local ok, name = pcall(function()
		return Players:GetNameFromUserIdAsync(CREATOR_USER_ID)
	end)
	if ok and name and usernameLabel.Parent then
		usernameLabel.Text = "@" .. name .. "  \u{2022}  ID " .. CREATOR_USER_ID
	end
end)

selectCategory("Main")

----------------------------------------------------------------------
-- Window: drag / hide / unload
----------------------------------------------------------------------
local dragging = false
local dragStart, startAbs

conn(topBar.InputBegan, function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = true
		dragStart = input.Position
		startAbs = main.AbsolutePosition
	end
end)

conn(UserInputService.InputChanged, function(input)
	if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
		local delta = input.Position - dragStart
		local vp = gui.AbsoluteSize
		local size = main.AbsoluteSize
		local x = math.clamp(startAbs.X + delta.X, -size.X + 80, vp.X - 80)
		local y = math.clamp(startAbs.Y + delta.Y, 0, vp.Y - 40)
		main.Position = UDim2.fromOffset(x, y)
	end
end)

conn(UserInputService.InputEnded, function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
		dragging = false
	end
end)

local function setVisible(v)
	main.Visible = v
	if v then
		uiScale.Scale = 0.92
		TweenService:Create(uiScale, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	end
end

conn(minBtn.MouseButton1Click, function()
	setVisible(false)
end)

-- forward declarations (assigned further down)
local clearSense, clearIndicator, restoreFov

local function unload()
	if unloaded then return end
	unloaded = true

	for _, n in ipairs(FEATURE_ORDER) do
		features[n] = false
	end
	sprintHeld, qDown, swingHeld, mmbDown = false, false, false, false

	if charCleanup then pcall(charCleanup) end
	charCleanup = nil
	if clearSense then pcall(clearSense) end
	if clearIndicator then pcall(clearIndicator) end
	if restoreFov then pcall(restoreFov) end

	for _, c in ipairs(connections) do
		pcall(function() c:Disconnect() end)
	end
	connections = {}

	pcall(function() webFolder:Destroy() end)
	pcall(function() gui:Destroy() end)

	if _G.SpidermanGuiUnload == unload then
		_G.SpidermanGuiUnload = nil
	end
end
_G.SpidermanGuiUnload = unload

conn(closeBtn.MouseButton1Click, unload)

----------------------------------------------------------------------
-- Input
----------------------------------------------------------------------
local TRICK_KEYS = {
	[Enum.KeyCode.Z] = 1,
	[Enum.KeyCode.X] = 2,
	[Enum.KeyCode.C] = 3,
}

conn(UserInputService.InputBegan, function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton3 then
		mmbDown = true
		return
	end
	if isTyping() then return end

	local k = input.KeyCode
	if k == Enum.KeyCode.RightShift then
		setVisible(not main.Visible)
	elseif k == Enum.KeyCode.LeftShift then
		sprintHeld = true
	elseif k == Enum.KeyCode.Q then
		if not qDown then
			qDown = true
			qDownTime = os.clock()
		end
	elseif k == Enum.KeyCode.Y then
		if features.web then req.sling = true end
	elseif k == Enum.KeyCode.U then
		if features.web then req.hang = true end
	elseif k == Enum.KeyCode.F then
		setFeature("climb", not features.climb)
	elseif k == Enum.KeyCode.V then
		req.rotate = true
	elseif k == Enum.KeyCode.T then
		setFeature("jump", not features.jump)
	elseif k == Enum.KeyCode.H then
		setFeature("sense", not features.sense)
	elseif k == Enum.KeyCode.P then
		if not features.web then setFeature("web", true) end
		req.invert = true
	elseif k == Enum.KeyCode.K then
		setFeature("idle", not features.idle)
	elseif k == Enum.KeyCode.J then
		if features.tricks then req.pose = true end
	elseif TRICK_KEYS[k] then
		local idx = TRICK_KEYS[k]
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then idx = idx + 3 end
		req.trick = idx
	end
end)

conn(UserInputService.InputEnded, function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton3 then
		mmbDown = false
		return
	end
	local k = input.KeyCode
	if k == Enum.KeyCode.LeftShift then
		sprintHeld = false
	elseif k == Enum.KeyCode.Q and qDown then
		local held = os.clock() - qDownTime
		qDown = false
		if swingHeld then
			swingHeld = false
		elseif held < TAP_TIME and features.web then
			req.zip = true
		end
	end
end)

conn(UserInputService.WindowFocusReleased, function()
	sprintHeld = false
	qDown = false
	swingHeld = false
	mmbDown = false
end)

----------------------------------------------------------------------
-- Shared helpers
----------------------------------------------------------------------
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude

local webRayParams = RaycastParams.new()
webRayParams.FilterType = Enum.RaycastFilterType.Exclude
webRayParams.RespectCanCollide = true

local function projectOnPlane(v, n)
	return v - n * v:Dot(n)
end

local function safeLerpUnit(a, b, t)
	local v = a:Lerp(b, t)
	if v.Magnitude < 0.05 then
		return b
	end
	return v.Unit
end

local function isSolidSurface(hit)
	if not hit then return false end
	local inst = hit.Instance
	if not inst.CanCollide then return false end
	local model = inst:FindFirstAncestorOfClass("Model")
	if model and model:FindFirstChildOfClass("Humanoid") then return false end
	return true
end

local function makeOrientation(look, up)
	look = projectOnPlane(look, up)
	if look.Magnitude < 0.01 then return nil end
	look = look.Unit
	local right = look:Cross(up).Unit
	return CFrame.fromMatrix(Vector3.new(0, 0, 0), right, up, -look)
end

local function cameraFlatForward()
	local cam = getCamera()
	local look = cam.CFrame.LookVector
	local f = Vector3.new(look.X, 0, look.Z)
	if f.Magnitude < 0.2 then
		local up = cam.CFrame.UpVector
		f = Vector3.new(up.X, 0, up.Z)
	end
	if f.Magnitude < 0.01 then
		return Vector3.new(0, 0, -1)
	end
	return f.Unit
end

local function getMoveInput(hum)
	if isTyping() then return 0, 0 end

	local f = (UserInputService:IsKeyDown(Enum.KeyCode.W) and 1 or 0) - (UserInputService:IsKeyDown(Enum.KeyCode.S) and 1 or 0)
	local r = (UserInputService:IsKeyDown(Enum.KeyCode.D) and 1 or 0) - (UserInputService:IsKeyDown(Enum.KeyCode.A) and 1 or 0)

	if f == 0 and r == 0 then
		local md = hum.MoveDirection
		if md.Magnitude > 0.05 then
			local look = projectOnPlane(getCamera().CFrame.LookVector, Vector3.new(0, 1, 0))
			if look.Magnitude > 0.01 then
				look = look.Unit
				local right = look:Cross(Vector3.new(0, 1, 0))
				f = md:Dot(look)
				r = md:Dot(right)
			end
		end
	end
	return f, r
end

local function aimRay()
	local cam = getCamera()
	local m = UserInputService:GetMouseLocation()
	local ray = cam:ViewportPointToRay(m.X, m.Y)
	return ray.Origin, ray.Direction
end

-- Stat boosts that survive the game changing the base value and always restore cleanly
local function newBoost(prop, compute)
	return { prop = prop, compute = compute, base = nil, applied = nil }
end

local function applyBoost(b, hum, active)
	local ok, cur = pcall(function() return hum[b.prop] end)
	if not ok then return end
	local tol = 0.002 * math.max(1, math.abs(b.applied or cur))
	if active then
		if b.applied == nil or math.abs(cur - b.applied) > tol then
			b.base = cur
			b.applied = b.compute(cur)
			hum[b.prop] = b.applied
		end
	elseif b.applied ~= nil then
		if math.abs(cur - b.applied) <= tol then
			hum[b.prop] = b.base
		end
		b.applied = nil
		b.base = nil
	end
end

----------------------------------------------------------------------
-- Web visuals (Beams for the strands, Parts for the splat, optional images)
----------------------------------------------------------------------
local function makeNeonPart(size, color, transparency)
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Transparency = transparency
	p.Size = size
	p.Parent = webFolder
	return p
end

local function makeBeam(att0, att1, width, transparency, curve0, curve1)
	local b = Instance.new("Beam")
	b.Attachment0 = att0
	b.Attachment1 = att1
	b.Width0 = width
	b.Width1 = width
	b.Color = ColorSequence.new(Color3.new(1, 1, 1))
	b.Transparency = NumberSequence.new(transparency)
	b.LightEmission = 0.6
	b.LightInfluence = 0
	b.FaceCamera = true
	b.Segments = 24
	b.CurveSize0 = curve0
	b.CurveSize1 = curve1
	if WEB_TEXTURE_ID ~= "" then
		b.Texture = "rbxassetid://" .. WEB_TEXTURE_ID
		b.TextureMode = Enum.TextureMode.Wrap
		b.TextureLength = 3
		b.TextureSpeed = 0
	end
	b.Parent = webFolder
	return b
end

local function newWebVisual(handAtt)
	local w = { beams = {}, splat = nil }

	local tip = makeNeonPart(Vector3.new(0.2, 0.2, 0.2), Color3.new(1, 1, 1), 1)
	local tipAtt = Instance.new("Attachment")
	tipAtt.Parent = tip
	w.tip = tip

	-- three slightly twisted strands look like real webbing
	table.insert(w.beams, makeBeam(handAtt, tipAtt, 0.1, 0, 0, 0))
	table.insert(w.beams, makeBeam(handAtt, tipAtt, 0.05, 0.35, 1.2, -1.2))
	table.insert(w.beams, makeBeam(handAtt, tipAtt, 0.05, 0.35, -1.2, 1.2))

	local impact = Instance.new("ParticleEmitter")
	impact.Rate = 0
	impact.Lifetime = NumberRange.new(0.25, 0.45)
	impact.Speed = NumberRange.new(6, 16)
	impact.SpreadAngle = Vector2.new(180, 180)
	impact.LightEmission = 1
	impact.Color = ColorSequence.new(Color3.new(1, 1, 1))
	impact.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) })
	impact.Parent = tipAtt
	w.impact = impact

	return w
end

-- A spiderweb pattern stuck on the surface (spokes + two rings, built from parts)
local function makeSplat(point, normal)
	local list = {}
	if normal.Magnitude < 0.01 then return list end
	normal = normal.Unit
	local planeCF = CFrame.lookAt(point + normal * 0.05, point + normal * 1.05)
	local radius = 1.7
	local white = Color3.new(1, 1, 1)

	if WEB_SPLAT_IMAGE_ID ~= "" then
		local plate = Instance.new("Part")
		plate.Anchored = true
		plate.CanCollide = false
		plate.CanQuery = false
		plate.CanTouch = false
		plate.CastShadow = false
		plate.Transparency = 1
		plate.Size = Vector3.new(radius * 2.2, radius * 2.2, 0.05)
		plate.CFrame = planeCF
		plate.Parent = webFolder
		local d = Instance.new("Decal")
		d.Texture = "rbxassetid://" .. WEB_SPLAT_IMAGE_ID
		d.Face = Enum.NormalId.Front
		d.Parent = plate
		-- decal on the plate's front faces along -Z of planeCF (the surface normal side)
		table.insert(list, plate)
	end

	for i = 0, 5 do
		local ang = math.rad(i * 60)
		local p = makeNeonPart(Vector3.new(radius, 0.05, 0.05), white, 0.1)
		p.CFrame = planeCF * CFrame.Angles(0, 0, ang) * CFrame.new(radius / 2, 0, 0)
		table.insert(list, p)
	end

	for _, rr in ipairs({ 0.6, 1.15 }) do
		local segs = 10
		for k = 0, segs - 1 do
			local a0 = (k / segs) * math.pi * 2
			local a1 = ((k + 1) / segs) * math.pi * 2
			local p0 = planeCF:PointToWorldSpace(Vector3.new(math.cos(a0) * rr, math.sin(a0) * rr, 0))
			local p1 = planeCF:PointToWorldSpace(Vector3.new(math.cos(a1) * rr, math.sin(a1) * rr, 0))
			local len = (p1 - p0).Magnitude
			if len > 0.01 then
				local seg = makeNeonPart(Vector3.new(0.04, 0.04, len + 0.02), white, 0.15)
				seg.CFrame = CFrame.lookAt((p0 + p1) / 2, p1)
				table.insert(list, seg)
			end
		end
	end

	return list
end

local function destroyWebVisual(w, fade)
	if not w then return end
	for _, b in ipairs(w.beams) do
		pcall(function() b:Destroy() end)
	end
	pcall(function() w.tip:Destroy() end)
	if w.splat then
		local list = w.splat
		if fade then
			for _, p in ipairs(list) do
				pcall(function()
					TweenService:Create(p, TweenInfo.new(1.1), { Transparency = 1 }):Play()
				end)
			end
			task.delay(1.25, function()
				for _, p in ipairs(list) do
					pcall(function() p:Destroy() end)
				end
			end)
		else
			for _, p in ipairs(list) do
				pcall(function() p:Destroy() end)
			end
		end
	end
end

----------------------------------------------------------------------
-- Global per-frame stuff: FOV kick, spider sense, distance indicator, status
----------------------------------------------------------------------
local senseHighlights = {}
local indicator = { part = nil, label = nil }
local fovBase = nil
local fovTouched = false
local lastStatusText = ""

clearSense = function()
	for plr, hl in pairs(senseHighlights) do
		pcall(function() hl:Destroy() end)
		senseHighlights[plr] = nil
	end
	senseOverlay.Visible = false
end

clearIndicator = function()
	if indicator.part then
		pcall(function() indicator.part:Destroy() end)
	end
	indicator.part = nil
	indicator.label = nil
end

restoreFov = function()
	if fovTouched and fovBase then
		local cam = getCamera()
		if cam then cam.FieldOfView = fovBase end
	end
	fovTouched = false
	fovExtra = 0
end

local function updateFov(dt)
	local cam = getCamera()
	if not cam then return end
	if fovExtra > 0.1 then
		if not fovTouched then
			fovBase = cam.FieldOfView
			fovTouched = true
		end
		cam.FieldOfView = cam.FieldOfView + ((fovBase + fovExtra) - cam.FieldOfView) * math.clamp(dt * 6, 0, 1)
	elseif fovTouched then
		cam.FieldOfView = cam.FieldOfView + (fovBase - cam.FieldOfView) * math.clamp(dt * 6, 0, 1)
		if math.abs(cam.FieldOfView - fovBase) < 0.2 then
			cam.FieldOfView = fovBase
			fovTouched = false
		end
	end
end

local function updateSense(now)
	local myChar = player.Character
	local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")

	if not features.sense or not myRoot then
		if next(senseHighlights) then clearSense() end
		senseOverlay.Visible = false
		return
	end

	local nearest = math.huge
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= player then
			local c = p.Character
			local r = c and c:FindFirstChild("HumanoidRootPart")
			if r then
				local d = (r.Position - myRoot.Position).Magnitude
				if d < SENSE_RANGE then
					nearest = math.min(nearest, d)
					local hl = senseHighlights[p]
					if not hl or not hl.Parent or hl.Adornee ~= c then
						if hl then pcall(function() hl:Destroy() end) end
						hl = Instance.new("Highlight")
						hl.Name = "SpiderSenseHL"
						hl.FillTransparency = 1
						hl.OutlineColor = Color3.fromRGB(255, 60, 60)
						hl.OutlineTransparency = 0
						hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
						hl.Adornee = c
						hl.Parent = webFolder
						senseHighlights[p] = hl
					end
				else
					local hl = senseHighlights[p]
					if hl then
						pcall(function() hl:Destroy() end)
						senseHighlights[p] = nil
					end
				end
			end
		end
	end

	-- drop highlights of players who left / have no character
	for p, hl in pairs(senseHighlights) do
		if not p.Parent or not p.Character then
			pcall(function() hl:Destroy() end)
			senseHighlights[p] = nil
		end
	end

	local intensity = math.clamp((SENSE_ALERT_RANGE - nearest) / SENSE_ALERT_RANGE, 0, 1)
	if intensity > 0.01 then
		local pulse = 0.65 + 0.35 * math.sin(now * 10)
		local a = intensity * pulse
		senseOverlay.Visible = true
		for _, f in ipairs(senseEdges) do
			f.BackgroundTransparency = 1 - a * 0.85
		end
	else
		senseOverlay.Visible = false
	end
end

local function updateIndicator()
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not (features.indicator and mmbDown and root and not isTyping()) then
		if indicator.part then clearIndicator() end
		return
	end

	local o, d = aimRay()
	webRayParams.FilterDescendantsInstances = { char, webFolder }
	local res = workspace:Raycast(o, d * 1000, webRayParams)
	if not res then
		if indicator.part then clearIndicator() end
		return
	end

	if not indicator.part then
		local p = Instance.new("Part")
		p.Name = "DistanceMarker"
		p.Shape = Enum.PartType.Ball
		p.Size = Vector3.new(0.9, 0.9, 0.9)
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Material = Enum.Material.Neon
		p.Color = Color3.fromRGB(255, 70, 70)
		p.Parent = webFolder

		local bb = Instance.new("BillboardGui")
		bb.Size = UDim2.new(0, 120, 0, 26)
		bb.StudsOffset = Vector3.new(0, 2, 0)
		bb.AlwaysOnTop = true
		bb.Adornee = p
		bb.Parent = p

		local l = Instance.new("TextLabel")
		l.Size = UDim2.new(1, 0, 1, 0)
		l.BackgroundTransparency = 0.35
		l.BackgroundColor3 = THEME.dark
		l.Font = Enum.Font.GothamBold
		l.TextSize = 14
		l.TextColor3 = Color3.new(1, 1, 1)
		l.Parent = bb
		round(l, 6)

		indicator.part = p
		indicator.label = l
	end

	local dist = (res.Position - root.Position).Magnitude
	indicator.part.Position = res.Position
	local reachable = dist <= WEB_RANGE
	indicator.part.Color = reachable and Color3.fromRGB(110, 255, 160) or Color3.fromRGB(255, 70, 70)
	indicator.label.Text = string.format("%d studs", math.floor(dist + 0.5))
	indicator.label.TextColor3 = indicator.part.Color
end

conn(RunService.RenderStepped, function(dt)
	if unloaded then return end
	local ok, err = pcall(function()
		local now = os.clock()
		updateFov(dt)
		updateSense(now)
		updateIndicator()
	end)
	if not ok then
		warn("[SpidermanGui] global error: " .. tostring(err))
	end
end)

----------------------------------------------------------------------
-- Pose library (rotations in the parent part's space; works for R15 and R6)
----------------------------------------------------------------------
local POSE = {}

POSE.swing = function(t)
	local sway = math.sin(t * 5) * 0.05
	return {
		RS = A(R(165), 0, R(-10)), LS = A(R(-40), 0, R(-30)),
		RE = A(R(-8), 0, 0), LE = A(R(25), 0, 0),
		RH = A(R(-28), 0, R(-4)), LH = A(R(14), 0, R(4)),
		RK = A(R(-55), 0, 0), LK = A(R(-70), 0, 0),
		WAIST = A(R(-10) + sway, 0, 0), NECK = A(R(14), 0, 0),
	}
end

POSE.zip = {
	RS = A(R(170), 0, R(-6)), LS = A(R(170), 0, R(6)),
	RH = A(R(-12), 0, 0), LH = A(R(-12), 0, 0),
	RK = A(R(-25), 0, 0), LK = A(R(-25), 0, 0),
	WAIST = A(R(-8), 0, 0), NECK = A(R(18), 0, 0),
}

POSE.sling = {
	RS = A(R(100), 0, R(-8)), LS = A(R(100), 0, R(8)),
	RE = A(R(20), 0, 0), LE = A(R(20), 0, 0),
	RH = A(R(-35), 0, 0), LH = A(R(-20), 0, 0),
	RK = A(R(-60), 0, 0), LK = A(R(-50), 0, 0),
	WAIST = A(R(-20), 0, 0), NECK = A(R(20), 0, 0),
}

POSE.tuck = {
	RS = A(R(70), 0, R(-25)), LS = A(R(70), 0, R(25)),
	RE = A(R(55), 0, 0), LE = A(R(55), 0, 0),
	RH = A(R(85), 0, R(-6)), LH = A(R(85), 0, R(6)),
	RK = A(R(-110), 0, 0), LK = A(R(-110), 0, 0),
	WAIST = A(R(-25), 0, 0),
}

POSE.hang = function(t)
	local s = math.sin(t * 1.8) * 0.06
	return {
		RS = A(R(180), 0, R(-5)), LS = A(R(-10) + s, 0, R(-20)),
		RH = A(R(5) + s, 0, R(-4)), LH = A(R(-5) - s, 0, R(4)),
		RK = A(R(-20), 0, 0), LK = A(R(-30), 0, 0),
		NECK = A(R(10), 0, 0),
	}
end

POSE.sprint = {
	WAIST = A(R(-16), 0, 0), NECK = A(R(12), 0, 0),
}

POSE.crouch = function(t)
	local b = math.sin(t * 2) * 0.02
	return {
		RS = A(R(40), 0, R(12)), LS = A(R(40), 0, R(-12)),
		RE = A(R(35), 0, 0), LE = A(R(35), 0, 0),
		RH = A(R(70), 0, R(12)), LH = A(R(70), 0, R(-12)),
		RK = A(R(-115), 0, 0), LK = A(R(-115), 0, 0),
		WAIST = A(R(-25) + b, 0, 0), NECK = A(R(22), 0, 0),
		drop = 0.9,
	}
end

POSE.idle = function(t)
	local b = math.sin(t * 2.2)
	return {
		RS = A(R(10 + 2 * b), 0, R(10)), LS = A(R(10 + 2 * b), 0, R(-10)),
		RE = A(R(20), 0, 0), LE = A(R(20), 0, 0),
		RH = A(R(10), 0, R(4)), LH = A(R(10), 0, R(-4)),
		RK = A(R(-18), 0, 0), LK = A(R(-18), 0, 0),
		WAIST = A(R(-5 + b), 0, 0), NECK = A(R(5), 0, 0),
		drop = 0.08,
	}
end

-- belly-to-the-wall crawl
POSE.climb = function(t, moving, phase)
	local s = moving and math.sin(phase) or math.sin(t * 2) * 0.1
	return {
		ROOT = A(R(-75), 0, 0), WAIST = A(R(-5), 0, 0), NECK = A(R(65), 0, 0),
		RS = A(R(125 + 30 * s), 0, R(30)), LS = A(R(125 - 30 * s), 0, R(-30)),
		RE = A(R(30), 0, 0), LE = A(R(30), 0, 0),
		RH = A(R(75 - 25 * s), 0, R(55)), LH = A(R(75 + 25 * s), 0, R(-55)),
		RK = A(R(-85), 0, 0), LK = A(R(-85), 0, 0),
		drop = 1.0,
	}
end

-- classic upside-down hang: feet on the web, knees out, arms folded
POSE.invert = function(t)
	local s = math.sin(t * 1.6) * 3
	return {
		RS = A(R(35 + s), 0, R(-20)), LS = A(R(35 - s), 0, R(20)),
		RE = A(R(95), 0, 0), LE = A(R(95), 0, 0),
		RH = A(R(55), 0, R(30)), LH = A(R(8), 0, R(-3)),
		RK = A(R(-110), 0, 0), LK = A(R(-8), 0, 0),
		NECK = A(R(-10), 0, 0),
	}
end

----------------------------------------------------------------------
-- R6 poses (blocky avatars have no elbows/knees/waist, so they need their own)
----------------------------------------------------------------------
local POSE_R6 = {}

-- leans the whole torso forward but keeps the legs and head where you ask
local function r6Pose(lean, p)
	local L = R(lean)
	return {
		ROOT = A(-L, 0, 0),
		NECK = A(L + R(p.neck or 0), 0, 0),
		RS = A(R(p.rs[1]), 0, R(p.rs[2])), LS = A(R(p.ls[1]), 0, R(p.ls[2])),
		RH = A(L + R(p.rh[1]), 0, R(p.rh[2])), LH = A(L + R(p.lh[1]), 0, R(p.lh[2])),
		drop = p.drop,
	}
end

POSE_R6.idle = function(t)
	local b = math.sin(t * 2.2)
	return r6Pose(4 + b, { rs = { 8 + 2 * b, 10 }, ls = { 8 + 2 * b, -10 }, rh = { 0, 5 }, lh = { 0, -5 } })
end

-- Spidey crouch: one leg forward, one out to the side, one hand reaching down
POSE_R6.crouch = function(t)
	local b = math.sin(t * 2)
	return r6Pose(18 + b, { rs = { 40, 8 }, ls = { -30, -50 }, rh = { 68, 6 }, lh = { 0, -80 }, neck = 4, drop = 0.75 })
end

POSE_R6.swing = function(t)
	local sway = math.sin(t * 5) * 3
	return r6Pose(8 + sway, { rs = { 170, 8 }, ls = { -35, -30 }, rh = { -25, 4 }, lh = { 20, -4 }, neck = 8 })
end

POSE_R6.zip = r6Pose(8, { rs = { 172, 4 }, ls = { 172, -4 }, rh = { -15, 2 }, lh = { -15, -2 }, neck = 15 })
POSE_R6.sling = r6Pose(15, { rs = { 105, 4 }, ls = { 105, -4 }, rh = { -35, 4 }, lh = { -15, -4 }, neck = 12 })
POSE_R6.tuck = r6Pose(20, { rs = { 75, 15 }, ls = { 75, -15 }, rh = { 80, 5 }, lh = { 80, -5 } })
POSE_R6.sprint = r6Pose(14, { rs = { 0, 0 }, ls = { 0, 0 }, rh = { 0, 0 }, lh = { 0, 0 } })

POSE_R6.hang = function(t)
	local s = math.sin(t * 1.8) * 4
	return r6Pose(0, { rs = { 180, 4 }, ls = { -10 + s, -18 }, rh = { 8 + s, 3 }, lh = { -8 - s, -3 }, neck = 8 })
end

-- belly-to-the-wall crawl
POSE_R6.climb = function(t, moving, phase)
	local s = moving and math.sin(phase) or math.sin(t * 2) * 0.1
	return r6Pose(80, { rs = { 30 + 30 * s, 28 }, ls = { 30 - 30 * s, -28 },
		rh = { -25 - 20 * s, 62 }, lh = { -25 + 20 * s, -62 }, neck = -15, drop = 1.0 })
end

-- classic upside-down hang: one leg straight up the web, the other kicked out
POSE_R6.invert = function(t)
	local s = math.sin(t * 1.6) * 3
	return r6Pose(0, { rs = { 40 + s, -25 }, ls = { 40 - s, 25 }, rh = { 35, 55 }, lh = { 0, 0 }, neck = -8 })
end

local TRICKS = {
	{ name = "Front Flip", dur = 0.65, f = function(e) return A(-2 * math.pi * e, 0, 0) end },
	{ name = "Back Flip", dur = 0.65, f = function(e) return A(2 * math.pi * e, 0, 0) end },
	{ name = "Spin", dur = 0.5, f = function(e) return A(0, 2 * math.pi * e, 0) end },
	{ name = "Side Flip", dur = 0.7, f = function(e) return A(0, 0, 2 * math.pi * e) end },
	{ name = "Corkscrew", dur = 0.8, f = function(e) return A(-2 * math.pi * e, 3 * math.pi * e, 0) end },
	{ name = "Double Flip", dur = 0.95, f = function(e) return A(4 * math.pi * e, 0, 0) end },
}

local JOINT_NAMES = {
	RS = { "RightShoulder", "Right Shoulder" },
	LS = { "LeftShoulder", "Left Shoulder" },
	RE = { "RightElbow" },
	LE = { "LeftElbow" },
	RH = { "RightHip", "Right Hip" },
	LH = { "LeftHip", "Left Hip" },
	RK = { "RightKnee" },
	LK = { "LeftKnee" },
	WAIST = { "Waist" },
	NECK = { "Neck" },
	ROOT = { "Root", "RootJoint" },
}

----------------------------------------------------------------------
-- Per-character controller
----------------------------------------------------------------------
local function setupCharacter(char)
	local root = char:WaitForChild("HumanoidRootPart", 10)
	local hum = char:WaitForChild("Humanoid", 10)
	if not root or not hum or unloaded then return end

	rayParams.FilterDescendantsInstances = { char, webFolder }

	local alive = true
	local rigType = (hum.RigType == Enum.HumanoidRigType.R6) and "R6" or "R15"

	local boosts = {
		speed = newBoost("WalkSpeed", function(c) return c + SPRINT_BONUS end),
		jumpP = newBoost("JumpPower", function(c) return c + SUPER_JUMP_BONUS end),
		jumpH = newBoost("JumpHeight", function(c)
			local g = workspace.Gravity
			local p = math.sqrt(2 * g * c) + SUPER_JUMP_BONUS
			return (p * p) / (2 * g)
		end),
	}

	----------------------------------------------------------------
	-- Procedural animation layer (offsets on Motor6D.C0)
	----------------------------------------------------------------
	local joints = {}
	for key, names in pairs(JOINT_NAMES) do
		for _, d in ipairs(char:GetDescendants()) do
			if d:IsA("Motor6D") and table.find(names, d.Name) then
				joints[key] = { motor = d, base = d.C0, cur = CFrame.new(), settled = true }
				break
			end
		end
	end

	local IDENT = CFrame.new()
	local rootOffset = Vector3.new(0, 0, 0)

	local function applyPose(target, dt)
		local a = math.clamp(dt * POSE_SPEED, 0, 1)
		local goalDrop = (target and target.drop) or 0
		rootOffset = rootOffset:Lerp(Vector3.new(0, -goalDrop, 0), a)

		for key, j in pairs(joints) do
			if target or not j.settled then
				local goal = (target and target[key]) or IDENT
				j.cur = j.cur:Lerp(goal, a)
				local _, ang = j.cur:ToAxisAngle()
				local off = (key == "ROOT") and rootOffset or Vector3.new(0, 0, 0)
				if not target and ang < 0.003 and off.Magnitude < 0.003 then
					j.motor.C0 = j.base
					j.settled = true
					j.cur = IDENT
					if key == "ROOT" then rootOffset = Vector3.new(0, 0, 0) end
				else
					j.settled = false
					j.motor.C0 = CFrame.new(j.base.Position + off) * j.cur * j.base.Rotation
				end
			end
		end
	end

	local overrideAnim = false
	local stepConn = RunService.Stepped:Connect(function()
		if not overrideAnim then return end
		for _, j in pairs(joints) do
			if j.motor.Parent then j.motor.Transform = IDENT end
		end
	end)
	table.insert(connections, stepConn)

	local function restoreJoints()
		overrideAnim = false
		for _, j in pairs(joints) do
			pcall(function() j.motor.C0 = j.base end)
			j.cur = IDENT
			j.settled = true
		end
		rootOffset = Vector3.new(0, 0, 0)
	end

	----------------------------------------------------------------
	-- Effects: trail, dust, web burst
	----------------------------------------------------------------
	local topAtt = Instance.new("Attachment")
	topAtt.Name = "SpideyTrailTop"
	topAtt.Position = Vector3.new(0, 0.9, 0)
	topAtt.Parent = root
	local botAtt = Instance.new("Attachment")
	botAtt.Name = "SpideyTrailBottom"
	botAtt.Position = Vector3.new(0, -0.9, 0)
	botAtt.Parent = root

	local trail = Instance.new("Trail")
	trail.Attachment0 = topAtt
	trail.Attachment1 = botAtt
	trail.Lifetime = 0.35
	trail.MinLength = 0.05
	trail.FaceCamera = true
	trail.LightEmission = 0.6
	trail.Color = RED_BLUE
	trail.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
	trail.WidthScale = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0) })
	trail.Enabled = false
	trail.Parent = root

	local feetAtt = Instance.new("Attachment")
	feetAtt.Name = "SpideyFeet"
	feetAtt.Position = Vector3.new(0, -2.8, 0)
	feetAtt.Parent = root

	local dust = Instance.new("ParticleEmitter")
	dust.Rate = 0
	dust.Lifetime = NumberRange.new(0.3, 0.55)
	dust.Speed = NumberRange.new(3, 8)
	dust.SpreadAngle = Vector2.new(35, 35)
	dust.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 0) })
	dust.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 1) })
	dust.Color = ColorSequence.new(Color3.fromRGB(230, 230, 240))
	dust.Parent = feetAtt

	local handPart = char:FindFirstChild("RightHand") or char:FindFirstChild("Right Arm") or root
	local handAtt = Instance.new("Attachment")
	handAtt.Name = "SpideyHandAtt"
	if handPart ~= root then
		handAtt.Position = Vector3.new(0, (rigType == "R6") and -0.9 or -0.2, 0)
	end
	handAtt.Parent = handPart

	local burst = Instance.new("ParticleEmitter")
	burst.Rate = 0
	burst.Lifetime = NumberRange.new(0.25, 0.4)
	burst.Speed = NumberRange.new(6, 14)
	burst.SpreadAngle = Vector2.new(180, 180)
	burst.LightEmission = 1
	burst.Color = ColorSequence.new(Color3.new(1, 1, 1))
	burst.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0) })
	burst.Parent = handAtt

	----------------------------------------------------------------
	-- Climb physics objects
	----------------------------------------------------------------
	local attachment = Instance.new("Attachment")
	attachment.Name = "SpideyAttachment"
	attachment.Parent = root

	local vectorForce = Instance.new("VectorForce")
	vectorForce.Name = "SpideyForce"
	vectorForce.Attachment0 = attachment
	vectorForce.RelativeTo = Enum.ActuatorRelativeTo.World
	vectorForce.ApplyAtCenterOfMass = true
	vectorForce.Force = Vector3.new(0, 0, 0)
	vectorForce.Enabled = false
	vectorForce.Parent = root

	local alignOri = Instance.new("AlignOrientation")
	alignOri.Name = "SpideyAlign"
	alignOri.Attachment0 = attachment
	alignOri.Mode = Enum.OrientationAlignmentMode.OneAttachment
	alignOri.MaxTorque = math.huge
	alignOri.Responsiveness = 25
	alignOri.Enabled = false
	alignOri.Parent = root

	local function snapUpright()
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 0.1 then
			flat = cameraFlatForward()
		end
		root.CFrame = CFrame.lookAt(root.Position, root.Position + flat.Unit)
		root.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
	end

	local function groundDistance()
		local hit = workspace:Raycast(root.Position, Vector3.new(0, -8, 0), rayParams)
		return hit and hit.Distance or math.huge
	end

	-- wall release (safe to call any time)
	local wallMoving = false
	local wallPhase = 0

	local function release(snap)
		local wasOnWall = isOnWall
		isOnWall = false
		climbRot = 0
		vectorForce.Enabled = false
		alignOri.Enabled = false
		if hum.Parent then
			hum.PlatformStand = false
			hum.AutoRotate = true
		end
		if wasOnWall and snap and root.Parent and hum.Health > 0 then
			snapUpright()
		end
	end

	----------------------------------------------------------------
	-- Web state
	----------------------------------------------------------------
	local W = {
		mode = "none", -- none | swing | zip | sling | hang | invert
		visual = nil, anchor = nil, normal = nil, hitSurface = false,
		length = 0, alpha = 0, t0 = 0, nextShot = 0, slingReady = 0,
		splatDone = false, slingDir = nil, slingT0 = 0,
	}

	local function getHandPos()
		-- upside down, the web runs from the feet
		return (W.mode == "invert") and feetAtt.WorldPosition or handAtt.WorldPosition
	end

	local function endWeb(boost)
		if W.visual then
			destroyWebVisual(W.visual, true)
			W.visual = nil
		end
		if boost and W.mode == "swing" and W.alpha >= 1 and root.Parent then
			local v = root.AssemblyLinearVelocity
			root.AssemblyLinearVelocity = v + Vector3.new(0, WEB_RELEASE_BOOST, 0)
		end
		W.mode = "none"
		W.anchor = nil
		W.normal = nil
		W.alpha = 0
		W.splatDone = false
		W.slingDir = nil
	end

	local function startWeb(mode, anchor, normal, hitSurface)
		endWeb(false)
		W.mode = mode
		W.anchor = anchor
		W.normal = normal
		W.hitSurface = hitSurface
		W.alpha = 0
		W.t0 = os.clock()
		W.splatDone = false
		W.slingDir = nil

		local dist = (anchor - root.Position).Magnitude
		W.length = (mode == "swing") and math.max(SWING_MIN_LEN, dist) or math.max(6, dist)

		W.visual = newWebVisual((mode == "invert") and feetAtt or handAtt)
		W.visual.tip.Position = getHandPos()
		burst:Emit(10)

		-- pop off the ground when starting from the floor
		if mode ~= "hang" and groundDistance() < 4.5 then
			local v = root.AssemblyLinearVelocity
			root.AssemblyLinearVelocity = Vector3.new(v.X, math.max(v.Y, 38), v.Z)
		end
	end

	local function aimPoint(maxDist)
		local o, d = aimRay()
		webRayParams.FilterDescendantsInstances = { char, webFolder }
		local res = workspace:Raycast(o, d * maxDist, webRayParams)
		if res and isSolidSurface(res) then
			return res.Position, res.Normal, true
		end
		return root.Position + d * 80, nil, false
	end

	-- Automatic swing anchor: a surface up and ahead of you, or a point in the sky if there is none
	local function pickSwingAnchor()
		local fwd = cameraFlatForward()
		local v = root.AssemblyLinearVelocity
		local speed = Vector3.new(v.X, 0, v.Z).Magnitude
		local ahead = math.clamp(30 + speed * 0.35, 30, 75)
		local pos = root.Position
		webRayParams.FilterDescendantsInstances = { char, webFolder }

		for _, deg in ipairs({ 50, 38, 62, 28 }) do
			local rad = math.rad(deg)
			local dir = fwd * math.cos(rad) + Vector3.new(0, math.sin(rad), 0)
			local res = workspace:Raycast(pos + Vector3.new(0, 2, 0), dir * (ahead * 2.2), webRayParams)
			if res and isSolidSurface(res) then
				local d = (res.Position - pos).Magnitude
				if res.Position.Y > pos.Y + 8 and d > 22 then
					return res.Position, res.Normal, true
				end
			end
		end

		local rad = math.rad(45)
		local dir = fwd * math.cos(rad) + Vector3.new(0, math.sin(rad), 0)
		return pos + dir * (ahead * 1.15), nil, false
	end

	local function startHang()
		webRayParams.FilterDescendantsInstances = { char, webFolder }
		local res = workspace:Raycast(root.Position, Vector3.new(0, 45, 0), webRayParams)
		if res and isSolidSurface(res) and res.Distance > 6 then
			startWeb("hang", res.Position, res.Normal, true)
		else
			startWeb("hang", root.Position + Vector3.new(0, 16, 0), nil, false)
		end
	end

	local function startInvert()
		webRayParams.FilterDescendantsInstances = { char, webFolder }
		local res = workspace:Raycast(root.Position, Vector3.new(0, 45, 0), webRayParams)
		local height = groundDistance()
		if res and isSolidSurface(res) and res.Distance > 6 then
			startWeb("invert", res.Position, res.Normal, true)
		else
			startWeb("invert", root.Position + Vector3.new(0, 18, 0), nil, false)
		end
		-- reel up far enough that your head clears the floor
		if height < 7 then
			W.length = math.max(5, W.length - (7 - height))
		end
	end

	local function webStep(dt, now)
		if not features.web then
			swingHeld = false
			req.zip = false
			req.sling = false
			req.hang = false
			req.invert = false
			if W.mode ~= "none" then endWeb(false) end
			return
		end

		if qDown and not swingHeld and (now - qDownTime) >= TAP_TIME then
			swingHeld = true
		end

		if req.zip then
			req.zip = false
			if W.mode == "none" or W.mode == "hang" or W.mode == "invert" then
				local p, n, s = aimPoint(WEB_RANGE)
				if (p - root.Position).Magnitude > 8 then
					startWeb("zip", p, n, s)
				end
			end
		end

		if req.sling then
			req.sling = false
			if now >= W.slingReady and (W.mode == "none" or W.mode == "hang" or W.mode == "invert" or W.mode == "swing") then
				local p, n, s = aimPoint(WEB_RANGE)
				startWeb("sling", p, n, s)
				W.slingReady = now + SLING_COOLDOWN
			end
		end

		if req.hang then
			req.hang = false
			if W.mode == "hang" then
				endWeb(false)
			elseif W.mode == "none" then
				startHang()
			end
		end

		if req.invert then
			req.invert = false
			if W.mode == "invert" then
				endWeb(false)
			else
				startInvert()
			end
		end

		if swingHeld and (W.mode == "none" or W.mode == "hang" or W.mode == "invert") and now >= W.nextShot then
			local p, n, s = pickSwingAnchor()
			startWeb("swing", p, n, s)
		end

		if W.mode == "none" then return end

		-- web shoots out
		local handPos = getHandPos()
		local reachTime = (W.mode == "zip") and 0.07 or REACH_TIME
		W.alpha = math.min(1, W.alpha + dt / reachTime)
		if W.visual and W.visual.tip.Parent then
			W.visual.tip.Position = handPos:Lerp(W.anchor, W.alpha)
		end
		if W.alpha >= 1 and not W.splatDone then
			W.splatDone = true
			if W.visual then
				if W.hitSurface and W.normal then
					W.visual.splat = makeSplat(W.anchor, W.normal)
				end
				W.visual.impact:Emit(10)
			end
		end
		if W.alpha < 1 then return end

		local pos = root.Position
		local to = W.anchor - pos
		local dist = to.Magnitude
		if dist < 2 then
			endWeb(W.mode == "swing")
			return
		end
		local n = to / dist
		local v = root.AssemblyLinearVelocity

		if W.mode == "zip" then
			root.AssemblyLinearVelocity = n * ZIP_SPEED
			if dist < 8 or (now - W.t0) > 1.4 then
				local pop = W.hitSurface and 30 or 8
				root.AssemblyLinearVelocity = n * 30 + Vector3.new(0, pop, 0)
				endWeb(false)
			end
			return
		end

		if W.mode == "sling" then
			if not W.slingDir then
				W.slingDir = n
				W.slingT0 = now
			end
			local p = (now - W.slingT0) / 0.55
			if p >= 1 or dist < 4 then
				root.AssemblyLinearVelocity = W.slingDir * (SLING_SPEED * 0.6) + Vector3.new(0, 6, 0)
				endWeb(false)
			else
				root.AssemblyLinearVelocity = W.slingDir * (SLING_SPEED * (1 - 0.4 * p)) + Vector3.new(0, 10, 0)
			end
			return
		end

		if W.mode == "invert" then
			-- hold steady under the anchor (with gravity cancelled so you don't sag)
			local goal = W.anchor - Vector3.new(0, W.length, 0)
			local pull = (goal - pos) * 5
			if pull.Magnitude > 40 then pull = pull.Unit * 40 end
			root.AssemblyLinearVelocity = pull + Vector3.new(0, workspace.Gravity * dt, 0)
			if not isTyping() and UserInputService:IsKeyDown(Enum.KeyCode.Space) then
				endWeb(false)
				root.AssemblyLinearVelocity = Vector3.new(0, 25, 0)
			end
			return
		end

		-- swing / hang: rope constraint using velocity
		if W.mode == "swing" then
			W.length = math.max(SWING_MIN_LEN * 0.7, math.min(W.length, dist))
		end

		if dist > W.length then
			local outward = -v:Dot(n)
			if outward > 0 then
				v = v + n * outward
			end
			v = v + n * math.clamp((dist - W.length) * 0.6, 0, 25)
		end

		if W.mode == "swing" then
			local fwd = cameraFlatForward()
			v = v + fwd * (SWING_ACCEL * dt)
			if groundDistance() < 6 then
				v = Vector3.new(v.X, math.max(v.Y, 14), v.Z)
			end
			if v.Magnitude > SWING_MAX_SPEED then
				v = v.Unit * SWING_MAX_SPEED
			end
			root.AssemblyLinearVelocity = v

			local toFlat = Vector3.new(to.X, 0, to.Z)
			local behind = -(toFlat:Dot(fwd))
			if not swingHeld then
				endWeb(true)
			elseif behind > dist * SWING_RELEASE_BEHIND or (now - W.t0) > SWING_MAX_TIME then
				endWeb(true)
				W.nextShot = now + SWING_RESHOOT_DELAY
			end
		else -- hang
			v = v * math.max(0, 1 - 1.6 * dt)
			root.AssemblyLinearVelocity = v
			if not isTyping() and UserInputService:IsKeyDown(Enum.KeyCode.Space) then
				endWeb(false)
				root.AssemblyLinearVelocity = v + Vector3.new(0, 35, 0)
			end
		end
	end

	----------------------------------------------------------------
	-- Airtricks
	----------------------------------------------------------------
	local trick = nil
	local airMode = false

	local function startTrick(idx)
		if trick or not features.tricks or W.mode == "invert" then return end
		if not (airMode or hum.FloorMaterial == Enum.Material.Air) then return end
		local def = TRICKS[idx]
		if not def then return end
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 0.1 then flat = cameraFlatForward() end
		trick = {
			def = def,
			t0 = os.clock(),
			base = CFrame.lookAt(Vector3.new(0, 0, 0), flat.Unit),
		}
	end

	local function trickStep(now)
		if not trick then return end
		local t = now - trick.t0
		if t >= trick.def.dur then
			trick = nil
			snapUpright()
			return
		end
		local p = math.clamp(t / trick.def.dur, 0, 1)
		local e = p * 0.6 + (p * p * (3 - 2 * p)) * 0.4
		root.CFrame = CFrame.new(root.Position) * trick.base * trick.def.f(e)
		root.AssemblyAngularVelocity = Vector3.new(0, 0, 0)
	end

	----------------------------------------------------------------
	-- Air control (swing / zip / sling / hang / tricks share this)
	----------------------------------------------------------------
	local function enterAir()
		if airMode then return end
		airMode = true
		if isOnWall then release(false) end
		hum.PlatformStand = true
		hum.AutoRotate = false
	end

	local function leaveAir()
		if not airMode then return end
		airMode = false
		alignOri.Enabled = false
		hum.PlatformStand = false
		hum.AutoRotate = true
		snapUpright()
	end

	local function airControl()
		if trick then
			alignOri.Enabled = false
			return
		end
		local v = root.AssemblyLinearVelocity
		local vflat = Vector3.new(v.X, 0, v.Z)
		local face = (vflat.Magnitude > 6) and vflat or cameraFlatForward()
		local up = Vector3.new(0, 1, 0)

		if W.mode == "swing" and W.anchor then
			local toA = W.anchor - root.Position
			if toA.Magnitude > 1 then
				up = (Vector3.new(0, 0.65, 0) + toA.Unit * 0.35).Unit
			end
		elseif W.mode == "zip" or W.mode == "sling" then
			local dir = (v.Magnitude > 5) and v.Unit or Vector3.new(0, 1, 0)
			up = (Vector3.new(0, 0.7, 0) + dir * 0.3).Unit
		elseif W.mode == "hang" then
			face = cameraFlatForward()
		elseif W.mode == "invert" then
			face = cameraFlatForward()
			up = Vector3.new(0, -1, 0)
		end

		local cf = makeOrientation(face, up)
		if cf then
			alignOri.CFrame = cf
			alignOri.Enabled = true
		end
	end

	----------------------------------------------------------------
	-- Wall climb
	----------------------------------------------------------------
	local function wallStep(dt)
		local now = os.clock()

		if not features.climb or now < jumpCooldownUntil then
			if isOnWall then release(true) end
			smoothedUp = safeLerpUnit(smoothedUp, Vector3.new(0, 1, 0), math.clamp(dt * 10, 0, 1))
			return
		end

		local forwardHit = workspace:Raycast(root.Position, root.CFrame.LookVector * WALL_CHECK_FORWARD, rayParams)
		local downHit = workspace:Raycast(root.Position, -root.CFrame.UpVector * WALL_CHECK_DOWN, rayParams)

		local surface = nil
		if isSolidSurface(forwardHit) and forwardHit.Normal.Y < 0.9 then
			surface = forwardHit
		elseif isSolidSurface(downHit) and downHit.Normal.Y < 0.9 then
			local floorAhead = isOnWall and isSolidSurface(forwardHit) and forwardHit.Normal.Y >= 0.9
			if not floorAhead then
				surface = downHit
			end
		end

		if surface then
			lastSurfaceTime = now
			isOnWall = true
			currentNormal = surface.Normal
		elseif isOnWall and (now - lastSurfaceTime) > LOSE_SURFACE_GRACE then
			release(true)
			currentNormal = Vector3.new(0, 1, 0)
		end

		if not isOnWall then
			smoothedUp = safeLerpUnit(smoothedUp, Vector3.new(0, 1, 0), math.clamp(dt * 10, 0, 1))
			return
		end

		hum.PlatformStand = true
		hum.AutoRotate = false

		local g = workspace.Gravity * root.AssemblyMass
		vectorForce.Force = Vector3.new(0, g, 0)
		vectorForce.Enabled = true

		smoothedUp = safeLerpUnit(smoothedUp, currentNormal, math.clamp(dt * 15, 0, 1))

		-- hover servo: hold the root at standing height from the surface
		local legHeight = (rigType == "R6") and 2 or hum.HipHeight
		local hoverHeight = legHeight + root.Size.Y / 2
		local hoverVel = Vector3.new(0, 0, 0)
		local surfHit = workspace:Raycast(root.Position, -currentNormal * (hoverHeight + 3), rayParams)
		if isSolidSurface(surfHit) then
			currentNormal = surfHit.Normal
			local err = hoverHeight - surfHit.Distance
			hoverVel = currentNormal * math.clamp(err * 12, -25, 25)
		end

		local rawForward, rawRight = getMoveInput(hum)

		local camCF = getCamera().CFrame
		local wallForward = projectOnPlane(camCF.LookVector, smoothedUp)
		if wallForward.Magnitude < 0.25 then
			wallForward = projectOnPlane(camCF.UpVector, smoothedUp)
		end
		if wallForward.Magnitude < 0.01 then
			wallForward = projectOnPlane(root.CFrame.LookVector, smoothedUp)
		end
		if wallForward.Magnitude < 0.01 then
			return
		end
		wallForward = wallForward.Unit
		if climbRot ~= 0 then
			wallForward = CFrame.fromAxisAngle(smoothedUp, climbRot):VectorToWorldSpace(wallForward)
		end
		local wallRight = wallForward:Cross(smoothedUp).Unit

		local wishDir = wallForward * rawForward + wallRight * rawRight
		local isMoving = wishDir.Magnitude > 0.01
		wallMoving = isMoving

		if isMoving then
			wallPhase = wallPhase + dt * hum.WalkSpeed * 0.45
			wishDir = wishDir.Unit
			local targetRight = wishDir:Cross(smoothedUp).Unit
			alignOri.CFrame = CFrame.fromMatrix(Vector3.new(0, 0, 0), targetRight, smoothedUp, -wishDir)
			root.AssemblyLinearVelocity = wishDir * hum.WalkSpeed + hoverVel
		else
			local keepLook = projectOnPlane(root.CFrame.LookVector, smoothedUp)
			if keepLook.Magnitude > 0.01 then
				keepLook = keepLook.Unit
				alignOri.CFrame = CFrame.fromMatrix(Vector3.new(0, 0, 0), keepLook:Cross(smoothedUp).Unit, smoothedUp, -keepLook)
			end
			root.AssemblyLinearVelocity = hoverVel
		end
		alignOri.Enabled = true

		if not isTyping() and UserInputService:IsKeyDown(Enum.KeyCode.Space) then
			local normal = currentNormal
			release(true)
			jumpCooldownUntil = now + JUMP_COOLDOWN
			root.AssemblyLinearVelocity = (normal * 35) + Vector3.new(0, 25, 0)
		end
	end

	----------------------------------------------------------------
	-- Which pose to show right now
	----------------------------------------------------------------
	local poseOn = false

	local poses = (rigType == "R6") and POSE_R6 or POSE

	local function computeTarget(now)
		if trick then return poses.tuck end
		if W.mode == "swing" then return poses.swing(now) end
		if W.mode == "zip" then return poses.zip end
		if W.mode == "sling" then return poses.sling end
		if W.mode == "hang" then return poses.hang(now) end
		if W.mode == "invert" then return poses.invert(now) end
		if airMode and swingHeld then return poses.swing(now) end
		if isOnWall then return poses.climb(now, wallMoving, wallPhase) end
		if airMode then return nil end

		local moving = hum.MoveDirection.Magnitude > 0.1
		local grounded = hum.FloorMaterial ~= Enum.Material.Air
		if grounded then
			if features.sprint and sprintHeld and moving then
				return poses.sprint
			end
			if not moving then
				if poseOn and features.tricks then return poses.crouch(now) end
				if features.idle then return poses.idle(now) end
			else
				poseOn = false
			end
		end
		return nil
	end

	local function updateEffects()
		local v = root.AssemblyLinearVelocity
		local speed = v.Magnitude
		local flat = Vector3.new(v.X, 0, v.Z).Magnitude
		local sprinting = features.sprint and sprintHeld
		local grounded = (not airMode) and hum.FloorMaterial ~= Enum.Material.Air

		trail.Enabled = speed > 42 and (sprinting or airMode)
		dust.Rate = (sprinting and grounded and flat > 20) and 35 or 0

		if (sprinting and flat > 20) or (airMode and speed > 30) then
			fovExtra = math.clamp((speed - 24) * 0.28, 0, 24)
		else
			fovExtra = 0
		end
	end

	local lastStatus = ""
	local function updateStatus()
		local s = "Idle"
		if trick then
			s = trick.def.name
		elseif W.mode == "swing" then
			s = "Web swinging"
		elseif W.mode == "zip" then
			s = "Web zip"
		elseif W.mode == "sling" then
			s = "Slingshot"
		elseif W.mode == "hang" then
			s = "Hanging"
		elseif W.mode == "invert" then
			s = "Upside-down hang"
		elseif airMode and swingHeld then
			s = "Swinging"
		elseif isOnWall then
			s = "Climbing"
		end
		s = "Status: " .. s
		if s ~= lastStatus and statusLabel.Parent then
			lastStatus = s
			statusLabel.Text = s
		end
	end

	----------------------------------------------------------------
	-- Main loop
	----------------------------------------------------------------
	local function step(dt)
		local now = os.clock()

		-- Sprint (+50) and Super Jump (+15)
		applyBoost(boosts.speed, hum, features.sprint and sprintHeld and not isTyping())
		if hum.UseJumpPower then
			applyBoost(boosts.jumpP, hum, features.jump)
			applyBoost(boosts.jumpH, hum, false)
		else
			applyBoost(boosts.jumpH, hum, features.jump)
			applyBoost(boosts.jumpP, hum, false)
		end

		-- one-shot requests from key presses
		if req.pose then
			req.pose = false
			poseOn = features.tricks and not poseOn
		end
		if req.rotate then
			req.rotate = false
			if isOnWall then
				climbRot = (climbRot + math.pi / 2) % (math.pi * 2)
			end
		end
		if req.trick then
			local idx = req.trick
			req.trick = nil
			startTrick(idx)
		end
		if not features.tricks then
			trick = nil
			poseOn = false
		end

		webStep(dt, now)

		local gapAir = swingHeld and features.web and W.mode == "none" and groundDistance() > 4.5
		local wantAir = (W.mode ~= "none") or (trick ~= nil) or gapAir
		if wantAir then
			enterAir()
		elseif airMode then
			leaveAir()
		end

		if airMode then
			airControl()
			trickStep(now)
		else
			wallStep(dt)
		end

		local target = computeTarget(now)
		overrideAnim = target ~= nil and target ~= poses.sprint -- sprint keeps the run animation
		applyPose(target, dt)
		updateEffects()
		updateStatus()
	end

	local function restoreAll(snap)
		pcall(endWeb, false)
		trick = nil
		pcall(function()
			if airMode then
				airMode = false
				alignOri.Enabled = false
				if hum.Parent then
					hum.PlatformStand = false
					hum.AutoRotate = true
				end
				if snap and hum.Health > 0 and root.Parent then snapUpright() end
			end
		end)
		pcall(release, snap)
		pcall(restoreJoints)
		pcall(function()
			applyBoost(boosts.speed, hum, false)
			applyBoost(boosts.jumpP, hum, false)
			applyBoost(boosts.jumpH, hum, false)
		end)
		pcall(function() trail.Enabled = false end)
		pcall(function() dust.Rate = 0 end)
		fovExtra = 0
	end

	charCleanup = function()
		alive = false
		stepConn:Disconnect()
		restoreAll(true)
		for _, inst in ipairs({ trail, dust, burst, handAtt, topAtt, botAtt, feetAtt, vectorForce, alignOri, attachment }) do
			pcall(function() inst:Destroy() end)
		end
	end

	local errorCount = 0
	local renderConn
	renderConn = RunService.RenderStepped:Connect(function(dt)
		if not alive then
			renderConn:Disconnect()
			return
		end

		if not char.Parent or hum.Health <= 0 then
			alive = false
			restoreAll(false)
			renderConn:Disconnect()
			return
		end

		local ok, err = pcall(step, dt)
		if ok then
			errorCount = 0
		else
			errorCount = errorCount + 1
			warn("[SpidermanGui] error: " .. tostring(err))
			restoreAll(true)
			if errorCount >= MAX_CONSECUTIVE_ERRORS then
				for _, n in ipairs(FEATURE_ORDER) do
					setFeature(n, false)
				end
				swingHeld = false
				if statusLabel.Parent then
					lastStatus = ""
					statusLabel.Text = "Status: error - see output (F9)"
				end
			end
		end
	end)
	table.insert(connections, renderConn)
end

if player.Character then
	task.spawn(setupCharacter, player.Character)
end
conn(player.CharacterAdded, setupCharacter)
conn(player.CharacterRemoving, function()
	if charCleanup then pcall(charCleanup) end
	charCleanup = nil
end)

setVisible(true)
