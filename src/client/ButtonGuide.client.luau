--!strict

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local player = Players.LocalPlayer

local TYCOONS_FOLDER_NAME = "Tycoons"
local TYCOON_NAME = "Tycoon1"
local BUTTONS_FOLDER_NAME = "Buttons"
local PURCHASED_ATTRIBUTE = "Purchased"
local COST_ATTRIBUTE = "Cost"
local COLOR_PART_NAME = "Color"
local GUIDE_ENABLED_ATTRIBUTE = "Guide"
local GUIDE_SCREEN_GUI_NAME = "ScreenGui"
local GUIDE_BUTTON_NAME = "GuideButton"
local TUTORIAL_BEAM_WIDTH_ATTRIBUTE = "TutorialBeamWidth"
local TUTORIAL_GUIDE_TARGET_VALUE_NAME = "TutorialGuideTarget"
local TUTORIAL_STEP_ATTRIBUTE = "TutorialStep"
local TUTORIAL_DONE_ATTRIBUTE = "TutorialDone"
local TUTORIAL_TOTAL_STEPS_ATTRIBUTE = "TutorialTotalSteps"

local GUIDE_COLOR_CAN_BUY = Color3.fromRGB(0, 255, 0)
local GUIDE_COLOR_CANT_BUY = Color3.fromRGB(255, 0, 0)
local GUIDE_WIDTH = 0.16
local BEAM_TEXTURE = "rbxassetid://446111271"
local BEAM_TEXTURE_SPEED = 1.75
local BEAM_PULSE_SPEED = 3.2
local GUIDE_BUTTON_ON_COLOR = Color3.fromRGB(255, 255, 255)
local GUIDE_BUTTON_OFF_COLOR = Color3.fromRGB(118, 118, 118)
local GUIDE_BUTTON_HOVER_SCALE = 1.06
local GUIDE_BUTTON_PRESS_SCALE = 0.92
local GUIDE_BUTTON_NORMAL_SCALE = 1
local GUIDE_BUTTON_HOVER_TWEEN = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local GUIDE_BUTTON_PRESS_TWEEN = TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local GUIDE_BUTTON_RELEASE_TWEEN = TweenInfo.new(0.14, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

local currentBeam: Beam? = nil
local currentStartAttachment: Attachment? = nil
local currentEndAttachment: Attachment? = nil
local currentHighlight: Highlight? = nil
local beamHeartbeatConn: RBXScriptConnection? = nil
local currentTargetButton: Instance? = nil
local cashChangedConn: RBXScriptConnection? = nil
local getButtonsFolder: () -> Instance?
local guideButtonConn: RBXScriptConnection? = nil
local currentGuideButton: GuiButton? = nil
local guideButtonHoverEnterConn: RBXScriptConnection? = nil
local guideButtonHoverLeaveConn: RBXScriptConnection? = nil
local guideButtonDownConn: RBXScriptConnection? = nil
local guideButtonUpConn: RBXScriptConnection? = nil
local tutorialGuideValueConn: RBXScriptConnection? = nil
local tutorialUiTweenInfo = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local function isButtonInstance(instance: Instance): boolean
	return instance:IsA("BasePart") or instance:IsA("Model")
end

local function isGuideEnabled(): boolean
	local value = player:GetAttribute(GUIDE_ENABLED_ATTRIBUTE)
	if typeof(value) == "boolean" then
		return value
	end
	return true
end

local function getGuideButton(): GuiButton?
	local playerGui = player:FindFirstChild("PlayerGui")
	if not playerGui then
		return nil
	end
	local screenGui = playerGui:FindFirstChild(GUIDE_SCREEN_GUI_NAME, true)
	if not screenGui then
		return nil
	end
	local button = screenGui:FindFirstChild(GUIDE_BUTTON_NAME, true)
	if button and button:IsA("GuiButton") then
		return button
	end
	return nil
end

local function getTutorialQuestText(step: number, isDone: boolean): string
	if isDone then
		return "Great start! Keep expanding your burger empire."
	end
	if step == 1 then
		return "Buy all free basics available"
	elseif step == 2 then
		return "Pick up a burger at the grill (stand on Active)"
	elseif step == 3 then
		return "Place it on the counter"
	elseif step == 4 then
		return "Activate counter delivery"
	elseif step == 5 then
		return "Buy your first upgrade"
	else
		return "Follow the tutorial"
	end
end

local function updateTutorialGui()
	local playerGui = player:FindFirstChild("PlayerGui")
	if not playerGui then
		return
	end
	local tutorialGui = playerGui:FindFirstChild("TutorialGui", true)
	if not tutorialGui or not tutorialGui:IsA("ScreenGui") then
		return
	end
	local tutorialFrame = tutorialGui:FindFirstChild("TutorialFrame", true)
	if not tutorialFrame then
		return
	end

	local questLabel = tutorialFrame:FindFirstChild("QuestLabel", true)
	local progressLabel = tutorialFrame:FindFirstChild("ProgressLabel", true)
	local fillFrame = tutorialFrame:FindFirstChild("FillFrame", true)
	local filler = fillFrame and fillFrame:FindFirstChild("Filler")

	local stepAttr = player:GetAttribute(TUTORIAL_STEP_ATTRIBUTE)
	local currentStep = typeof(stepAttr) == "number" and math.floor(stepAttr) or 1
	local totalAttr = player:GetAttribute(TUTORIAL_TOTAL_STEPS_ATTRIBUTE)
	local totalSteps = typeof(totalAttr) == "number" and math.max(1, math.floor(totalAttr)) or 6
	local isDone = player:GetAttribute(TUTORIAL_DONE_ATTRIBUTE) == true

	local completed = math.max(0, math.min(currentStep - 1, totalSteps))
	if isDone then
		completed = totalSteps
	end
	local progressAlpha = completed / totalSteps

	if questLabel and questLabel:IsA("TextLabel") then
		questLabel.Text = getTutorialQuestText(currentStep, isDone)
	end

	if progressLabel and progressLabel:IsA("TextLabel") then
		progressLabel.Text = ("Progress: %d/%d"):format(completed, totalSteps)
	end

	if filler and filler:IsA("Frame") then
		local targetSize = UDim2.new(progressAlpha, filler.Size.X.Offset, filler.Size.Y.Scale, filler.Size.Y.Offset)
		TweenService:Create(filler, tutorialUiTweenInfo, { Size = targetSize }):Play()
	end
end

local function updateGuideButtonVisual()
	local guideButton = currentGuideButton or getGuideButton()
	if not guideButton then
		return
	end
	currentGuideButton = guideButton
	if guideButton:IsA("ImageButton") then
		guideButton.ImageColor3 = isGuideEnabled() and GUIDE_BUTTON_ON_COLOR or GUIDE_BUTTON_OFF_COLOR
	end
end

local function bindGuideButton()
	local guideButton = getGuideButton()
	if not guideButton then
		return
	end

	currentGuideButton = guideButton
	updateGuideButtonVisual()

	if guideButtonConn then
		guideButtonConn:Disconnect()
		guideButtonConn = nil
	end
	if guideButtonHoverEnterConn then
		guideButtonHoverEnterConn:Disconnect()
		guideButtonHoverEnterConn = nil
	end
	if guideButtonHoverLeaveConn then
		guideButtonHoverLeaveConn:Disconnect()
		guideButtonHoverLeaveConn = nil
	end
	if guideButtonDownConn then
		guideButtonDownConn:Disconnect()
		guideButtonDownConn = nil
	end
	if guideButtonUpConn then
		guideButtonUpConn:Disconnect()
		guideButtonUpConn = nil
	end

	guideButtonConn = guideButton.Activated:Connect(function()
		player:SetAttribute(GUIDE_ENABLED_ATTRIBUTE, not isGuideEnabled())
	end)

	local function ensureUiScale(guiObject: GuiObject): UIScale
		local existing = guiObject:FindFirstChildOfClass("UIScale")
		if existing then
			return existing
		end
		local created = Instance.new("UIScale")
		created.Scale = GUIDE_BUTTON_NORMAL_SCALE
		created.Parent = guiObject
		return created
	end

	local uiScale = ensureUiScale(guideButton)
	uiScale.Scale = GUIDE_BUTTON_NORMAL_SCALE

	guideButtonHoverEnterConn = guideButton.MouseEnter:Connect(function()
		game:GetService("TweenService"):Create(uiScale, GUIDE_BUTTON_HOVER_TWEEN, { Scale = GUIDE_BUTTON_HOVER_SCALE }):Play()
	end)

	guideButtonHoverLeaveConn = guideButton.MouseLeave:Connect(function()
		game:GetService("TweenService"):Create(uiScale, GUIDE_BUTTON_HOVER_TWEEN, { Scale = GUIDE_BUTTON_NORMAL_SCALE }):Play()
	end)

	guideButtonDownConn = guideButton.MouseButton1Down:Connect(function()
		game:GetService("TweenService"):Create(uiScale, GUIDE_BUTTON_PRESS_TWEEN, { Scale = GUIDE_BUTTON_PRESS_SCALE }):Play()
	end)

	guideButtonUpConn = guideButton.MouseButton1Up:Connect(function()
		local target = GUIDE_BUTTON_HOVER_SCALE
		game:GetService("TweenService"):Create(uiScale, GUIDE_BUTTON_RELEASE_TWEEN, { Scale = target }):Play()
	end)
end

local function getButtonTouchPart(button: Instance): BasePart?
	if button:IsA("BasePart") then
		return button
	end
	if button:IsA("Model") then
		if button.PrimaryPart then
			return button.PrimaryPart
		end
		return button:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function getTutorialGuideTarget(): Instance?
	local valueObj = player:FindFirstChild(TUTORIAL_GUIDE_TARGET_VALUE_NAME)
	if valueObj and valueObj:IsA("ObjectValue") then
		return valueObj.Value
	end
	return nil
end

local function getGuideBeamWidth(): number
	local tutorialWidth = player:GetAttribute(TUTORIAL_BEAM_WIDTH_ATTRIBUTE)
	if typeof(tutorialWidth) == "number" and tutorialWidth > 0 then
		return tutorialWidth
	end
	return GUIDE_WIDTH
end

local function getCharacterRoot(): BasePart?
	local character = player.Character or player.CharacterAdded:Wait()
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return character:WaitForChild("HumanoidRootPart", 5) :: BasePart?
end

local function clearGuide()
	currentTargetButton = nil
	if beamHeartbeatConn then
		beamHeartbeatConn:Disconnect()
		beamHeartbeatConn = nil
	end
	if currentBeam then
		currentBeam:Destroy()
		currentBeam = nil
	end
	if currentStartAttachment then
		currentStartAttachment:Destroy()
		currentStartAttachment = nil
	end
	if currentEndAttachment then
		currentEndAttachment:Destroy()
		currentEndAttachment = nil
	end
	if currentHighlight then
		currentHighlight:Destroy()
		currentHighlight = nil
	end
end

local function getCashValueObject(): NumberValue | IntValue?
	local leaderstats = player:FindFirstChild("leaderstats")
	if not leaderstats then
		return nil
	end
	local cash = leaderstats:FindFirstChild("Cash")
	if cash and (cash:IsA("NumberValue") or cash:IsA("IntValue")) then
		return cash
	end
	return nil
end

local function canAffordButton(button: Instance): boolean
	local costAttr = button:GetAttribute(COST_ATTRIBUTE)
	local cost = typeof(costAttr) == "number" and costAttr or 0
	local cash = getCashValueObject()
	if not cash then
		return false
	end
	return cash.Value >= cost
end

local function setButtonIndicatorColor(button: Instance)
	local canBuy = canAffordButton(button)
	local targetColor = canBuy and GUIDE_COLOR_CAN_BUY or GUIDE_COLOR_CANT_BUY

	local function applyColor(part: BasePart)
		part.Color = targetColor
	end

	if button:IsA("BasePart") and button.Name == COLOR_PART_NAME then
		applyColor(button)
	end

	for _, descendant in button:GetDescendants() do
		if descendant:IsA("BasePart") and descendant.Name == COLOR_PART_NAME then
			applyColor(descendant)
		end
	end
end

local function updateAllButtonIndicatorColors()
	if not isGuideEnabled() then
		return
	end
	local buttonsFolder = getButtonsFolder()
	if not buttonsFolder then
		return
	end
	for _, child in buttonsFolder:GetChildren() do
		if isButtonInstance(child) and child:GetAttribute(PURCHASED_ATTRIBUTE) ~= true then
			setButtonIndicatorColor(child)
		end
	end
end

local function updateGuideColor()
	if not currentBeam or not currentHighlight or not currentTargetButton then
		updateAllButtonIndicatorColors()
		return
	end
	local canBuy = canAffordButton(currentTargetButton)
	local color = canBuy and GUIDE_COLOR_CAN_BUY or GUIDE_COLOR_CANT_BUY
	currentBeam.Color = ColorSequence.new(color)
	currentHighlight.FillColor = color
	currentHighlight.OutlineColor = color
	updateAllButtonIndicatorColors()
end

local function showGuideToButton(button: Instance)
	clearGuide()

	local root = getCharacterRoot()
	local buttonPart = getButtonTouchPart(button)
	if not root or not buttonPart then
		return
	end

	currentStartAttachment = Instance.new("Attachment")
	currentStartAttachment.Name = "GuideStartAttachment"
	currentStartAttachment.Parent = root

	currentEndAttachment = Instance.new("Attachment")
	currentEndAttachment.Name = "GuideEndAttachment"
	currentEndAttachment.Parent = buttonPart

	currentBeam = Instance.new("Beam")
	currentBeam.Name = "ButtonGuideBeam"
	currentBeam.Attachment0 = currentStartAttachment
	currentBeam.Attachment1 = currentEndAttachment
	currentBeam.Color = ColorSequence.new(GUIDE_COLOR_CAN_BUY)
	currentBeam.Transparency = NumberSequence.new(0.2)
	local width = getGuideBeamWidth()
	currentBeam.Width0 = width
	currentBeam.Width1 = width
	currentBeam.Texture = BEAM_TEXTURE
	currentBeam.TextureLength = 1.5
	currentBeam.TextureMode = Enum.TextureMode.Wrap
	currentBeam.TextureSpeed = BEAM_TEXTURE_SPEED
	currentBeam.FaceCamera = true
	currentBeam.LightEmission = 1
	currentBeam.Parent = root

	currentHighlight = Instance.new("Highlight")
	currentHighlight.Name = "ButtonGuideHighlight"
	currentHighlight.FillColor = GUIDE_COLOR_CAN_BUY
	currentHighlight.FillTransparency = 0.7
	currentHighlight.OutlineColor = GUIDE_COLOR_CAN_BUY
	currentHighlight.OutlineTransparency = 0
	currentHighlight.Adornee = button:IsA("Model") and button or buttonPart
	currentHighlight.Parent = Workspace
	currentTargetButton = button
	updateGuideColor()

	local t = 0
	beamHeartbeatConn = RunService.Heartbeat:Connect(function(dt)
		if not currentBeam or not currentBeam.Parent then
			return
		end
		t += dt
		local pulse = 0.88 + (math.sin(t * BEAM_PULSE_SPEED * math.pi * 2) * 0.12)
		currentBeam.Width0 = width * pulse
		currentBeam.Width1 = width * pulse
		currentBeam.Brightness = 1.4 + (math.sin(t * BEAM_PULSE_SPEED * math.pi * 2) * 0.35)
	end)
end

getButtonsFolder = function(): Instance?
	local tycoons = Workspace:FindFirstChild(TYCOONS_FOLDER_NAME)
	if not tycoons then
		return nil
	end
	local tycoon = tycoons:FindFirstChild(TYCOON_NAME)
	if not tycoon then
		return nil
	end
	return tycoon:FindFirstChild(BUTTONS_FOLDER_NAME)
end

local function chooseNextButton(buttonsFolder: Instance): Instance?
	local bestButton: Instance? = nil
	local bestOrder = math.huge

	for _, child in buttonsFolder:GetChildren() do
		if isButtonInstance(child) and child:GetAttribute(PURCHASED_ATTRIBUTE) ~= true then
			local orderAttr = child:GetAttribute("Order")
			local order = typeof(orderAttr) == "number" and orderAttr or 999999
			if order < bestOrder then
				bestOrder = order
				bestButton = child
			end
		end
	end

	return bestButton
end

local function refreshGuide()
	if not isGuideEnabled() then
		clearGuide()
		return
	end

	local tutorialTarget = getTutorialGuideTarget()
	if tutorialTarget and tutorialTarget.Parent then
		showGuideToButton(tutorialTarget)
		return
	end

	local buttonsFolder = getButtonsFolder()
	if not buttonsFolder then
		clearGuide()
		return
	end

	local nextButton = chooseNextButton(buttonsFolder)
	if not nextButton then
		clearGuide()
		updateAllButtonIndicatorColors()
		return
	end

	showGuideToButton(nextButton)
	updateAllButtonIndicatorColors()
end

local function connectButtonsFolder(buttonsFolder: Instance)
	buttonsFolder.ChildAdded:Connect(function(child)
		if isButtonInstance(child) then
			task.defer(refreshGuide)
			child:GetAttributeChangedSignal(PURCHASED_ATTRIBUTE):Connect(refreshGuide)
		end
	end)

	buttonsFolder.ChildRemoved:Connect(function()
		task.defer(refreshGuide)
	end)

	for _, child in buttonsFolder:GetChildren() do
		if isButtonInstance(child) then
			child:GetAttributeChangedSignal(PURCHASED_ATTRIBUTE):Connect(refreshGuide)
		end
	end
end

local function setup()
	local tycoons = Workspace:WaitForChild(TYCOONS_FOLDER_NAME, 30)
	if not tycoons then
		return
	end
	local tycoon = tycoons:WaitForChild(TYCOON_NAME, 30)
	if not tycoon then
		return
	end
	local buttonsFolder = tycoon:WaitForChild(BUTTONS_FOLDER_NAME, 30)
	if not buttonsFolder then
		return
	end

	connectButtonsFolder(buttonsFolder)

	local function bindCashChanges()
		if cashChangedConn then
			cashChangedConn:Disconnect()
			cashChangedConn = nil
		end
		local cash = getCashValueObject()
		if cash then
			cashChangedConn = cash.Changed:Connect(function()
				updateGuideColor()
			end)
		end
	end

	bindCashChanges()
	player:WaitForChild("leaderstats", 10)
	bindCashChanges()

	bindGuideButton()
	refreshGuide()
end

if player:GetAttribute(GUIDE_ENABLED_ATTRIBUTE) == nil then
	player:SetAttribute(GUIDE_ENABLED_ATTRIBUTE, true)
end

if not player:FindFirstChild(TUTORIAL_GUIDE_TARGET_VALUE_NAME) then
	local valueObj = Instance.new("ObjectValue")
	valueObj.Name = TUTORIAL_GUIDE_TARGET_VALUE_NAME
	valueObj.Parent = player
end

local tutorialGuideValue = player:FindFirstChild(TUTORIAL_GUIDE_TARGET_VALUE_NAME)
if tutorialGuideValue and tutorialGuideValue:IsA("ObjectValue") then
	tutorialGuideValueConn = tutorialGuideValue:GetPropertyChangedSignal("Value"):Connect(function()
		refreshGuide()
	end)
end

player:GetAttributeChangedSignal(GUIDE_ENABLED_ATTRIBUTE):Connect(function()
	updateGuideButtonVisual()
	refreshGuide()
end)

player:GetAttributeChangedSignal(TUTORIAL_BEAM_WIDTH_ATTRIBUTE):Connect(function()
	refreshGuide()
end)

player:GetAttributeChangedSignal(TUTORIAL_STEP_ATTRIBUTE):Connect(updateTutorialGui)
player:GetAttributeChangedSignal(TUTORIAL_DONE_ATTRIBUTE):Connect(updateTutorialGui)
player:GetAttributeChangedSignal(TUTORIAL_TOTAL_STEPS_ATTRIBUTE):Connect(updateTutorialGui)

player.CharacterAdded:Connect(function()
	task.wait(0.2)
	bindGuideButton()
	updateGuideButtonVisual()
	refreshGuide()
	updateTutorialGui()
end)

setup()
updateTutorialGui()
