--!strict

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local TYCOONS_FOLDER_NAME = "Tycoons"
local TYCOON_NAME = "Tycoon1"
local BUTTONS_FOLDER_NAME = "Buttons"
local PURCHASED_ATTRIBUTE = "Purchased"
local COST_ATTRIBUTE = "Cost"
local REQUIRED_FREE_BUTTONS = { "Button", "Button1", "Button2", "Button3", "Button4" }
local REQUIRED_FREE_BUTTONS_COUNT = 4

local STEP_FREE_BASICS = 1
local STEP_COOK_FIRST = 2
local STEP_PLACE_COUNTER = 3
local STEP_COUNTER_ACTIVE = 4
local STEP_BUY_FIRST_UPGRADE = 5
local STEP_DONE_PLACEHOLDER = 6

local TUTORIAL_STEP_ATTRIBUTE = "TutorialStep"
local TUTORIAL_DONE_ATTRIBUTE = "TutorialDone"
local TUTORIAL_BEAM_WIDTH_ATTRIBUTE = "TutorialBeamWidth"
local TUTORIAL_GUIDE_TARGET_VALUE_NAME = "TutorialGuideTarget"
local TUTORIAL_TOTAL_STEPS_ATTRIBUTE = "TutorialTotalSteps"

local TUTORIAL_BEAM_WIDTH_BIG = 0.45
local READY_BURGER_COUNT_ATTR = "ReadyBurgerCount"
local CARRYING_BURGER_COUNT_ATTR = "CarryingBurgerCount"
local pickupTutorialBound: { [Player]: boolean } = {}
local counterBoundByPlayer: { [Player]: boolean } = {}
local standScaleBase: { [Model]: number } = {}
local standScaleTweens: { [Model]: Tween } = {}
local STAND_SCALE_ACTIVE = 1.4
local STAND_SCALE_IDLE = 1
local STAND_SCALE_TWEEN = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
-- Distancia máxima del HRP al borde del volumen de Active (studs); evita que "estar encima" no cuente.
local ACTIVE_ZONE_MAX_DISTANCE = 3.2

local function isPlayerCharacterPart(player: Player, hit: BasePart): boolean
	local character = hit:FindFirstAncestorOfClass("Model")
	return character ~= nil and player.Character == character
end

local function setStandColor(standModel: Instance, color: Color3)
	for _, descendant in standModel:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Color = color
		end
	end
end

local function tweenStandScale(standModel: Model, active: boolean)
	local baseScale = standScaleBase[standModel]
	if not baseScale then
		baseScale = standModel:GetScale()
		standScaleBase[standModel] = baseScale
	end

	local previousTween = standScaleTweens[standModel]
	if previousTween then
		previousTween:Cancel()
		standScaleTweens[standModel] = nil
	end

	local targetScale = baseScale * (active and STAND_SCALE_ACTIVE or STAND_SCALE_IDLE)
	local scaleDriver = Instance.new("NumberValue")
	scaleDriver.Value = standModel:GetScale()
	local tween = TweenService:Create(scaleDriver, STAND_SCALE_TWEEN, { Value = targetScale })
	standScaleTweens[standModel] = tween

	scaleDriver:GetPropertyChangedSignal("Value"):Connect(function()
		if standModel.Parent then
			standModel:ScaleTo(scaleDriver.Value)
		end
	end)

	tween.Completed:Connect(function()
		standScaleTweens[standModel] = nil
		scaleDriver:Destroy()
	end)

	tween:Play()
end

local function setStandVisual(standModelInstance: Instance, active: boolean)
	setStandColor(standModelInstance, active and Color3.fromRGB(0, 255, 0) or Color3.fromRGB(255, 255, 255))
	if standModelInstance:IsA("Model") then
		tweenStandScale(standModelInstance, active)
	end
end

local function getTycoon(): Instance?
	local tycoons = Workspace:FindFirstChild(TYCOONS_FOLDER_NAME)
	if not tycoons then
		return nil
	end
	return tycoons:FindFirstChild(TYCOON_NAME)
end

local function findFirstModelByNames(root: Instance, names: { string }): Model?
	for _, name in names do
		local found = root:FindFirstChild(name, true)
		if found and found:IsA("Model") then
			return found
		end
	end
	return nil
end

local function getCharacterRoot(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function distanceRootToPartBox(root: BasePart, part: BasePart): number
	local localPos = part.CFrame:PointToObjectSpace(root.Position)
	local half = part.Size * 0.5
	local dx = math.max(0, math.abs(localPos.X) - half.X)
	local dy = math.max(0, math.abs(localPos.Y) - half.Y)
	local dz = math.max(0, math.abs(localPos.Z) - half.Z)
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

-- HRP suele estar por encima de un "Active" fino: cuenta como "encima" si está cerca del volumen.
local function isPlayerInActiveZone(root: BasePart, part: BasePart, maxDistance: number): boolean
	return distanceRootToPartBox(root, part) <= maxDistance
end

local function waitForTycoon(timeoutSec: number): Instance?
	local deadline = os.clock() + timeoutSec
	while os.clock() < deadline do
		local tycoon = getTycoon()
		if tycoon then
			return tycoon
		end
		task.wait(0.1)
	end
	return nil
end

local function getTutorialGuideValue(player: Player): ObjectValue
	local existing = player:FindFirstChild(TUTORIAL_GUIDE_TARGET_VALUE_NAME)
	if existing and existing:IsA("ObjectValue") then
		return existing
	end
	local created = Instance.new("ObjectValue")
	created.Name = TUTORIAL_GUIDE_TARGET_VALUE_NAME
	created.Parent = player
	return created
end

local function getNumericCost(button: Instance): number?
	local direct = button:GetAttribute(COST_ATTRIBUTE)
	if typeof(direct) == "number" then
		return direct
	end
	if button:IsA("Model") then
		local primary = button.PrimaryPart
		if primary then
			local fromPrimary = primary:GetAttribute(COST_ATTRIBUTE)
			if typeof(fromPrimary) == "number" then
				return fromPrimary
			end
		end
		for _, descendant in button:GetDescendants() do
			if descendant:IsA("BasePart") then
				local c = descendant:GetAttribute(COST_ATTRIBUTE)
				if typeof(c) == "number" then
					return c
				end
			end
		end
	end
	return nil
end

local function areFreeBasicsCompleted(tycoon: Instance): boolean
	local buttons = tycoon:FindFirstChild(BUTTONS_FOLDER_NAME)
	if not buttons then
		return false
	end

	local purchasedCount = 0
	for _, buttonName in REQUIRED_FREE_BUTTONS do
		local button = buttons:FindFirstChild(buttonName)
		if button and button:GetAttribute(PURCHASED_ATTRIBUTE) == true then
			purchasedCount += 1
		end
	end
	return purchasedCount >= REQUIRED_FREE_BUTTONS_COUNT
end

local function setStep(player: Player, step: number, guideTarget: Instance?)
	player:SetAttribute(TUTORIAL_STEP_ATTRIBUTE, step)
	local guideValue = getTutorialGuideValue(player)
	guideValue.Value = guideTarget
	player:SetAttribute(TUTORIAL_BEAM_WIDTH_ATTRIBUTE, guideTarget and TUTORIAL_BEAM_WIDTH_BIG or nil)
	if step >= STEP_DONE_PLACEHOLDER then
		player:SetAttribute(TUTORIAL_DONE_ATTRIBUTE, true)
		player:SetAttribute(TUTORIAL_BEAM_WIDTH_ATTRIBUTE, nil)
		guideValue.Value = nil
	end
end

local function setupPlayerTutorial(player: Player, tycoon: Instance)
	player:SetAttribute(TUTORIAL_DONE_ATTRIBUTE, false)
	player:SetAttribute(CARRYING_BURGER_COUNT_ATTR, 0)
	player:SetAttribute(TUTORIAL_STEP_ATTRIBUTE, STEP_FREE_BASICS)
	player:SetAttribute(TUTORIAL_TOTAL_STEPS_ATTRIBUTE, STEP_DONE_PLACEHOLDER)
	getTutorialGuideValue(player).Value = nil
	player:SetAttribute(TUTORIAL_BEAM_WIDTH_ATTRIBUTE, nil)

	local buttons = tycoon:FindFirstChild(BUTTONS_FOLDER_NAME)
	if not buttons then
		return
	end

	local function tryAdvanceFromFreeBasics()
		if player:GetAttribute(TUTORIAL_STEP_ATTRIBUTE) ~= STEP_FREE_BASICS then
			return
		end
		if not areFreeBasicsCompleted(tycoon) then
			return
		end

		local cookingTable = findFirstModelByNames(tycoon, { "CookingTable1" })
		if cookingTable and cookingTable:IsA("Model") then
			local standModel = cookingTable:FindFirstChild("StandModel")
			local activePart = standModel and standModel:FindFirstChild("Active")
			setStep(player, STEP_COOK_FIRST, activePart)
		end
	end

	local function bindButton(button: Instance)
		if not (button:IsA("BasePart") or button:IsA("Model")) then
			return
		end

		button:GetAttributeChangedSignal(PURCHASED_ATTRIBUTE):Connect(function()
			tryAdvanceFromFreeBasics()

			if player:GetAttribute(TUTORIAL_STEP_ATTRIBUTE) == STEP_BUY_FIRST_UPGRADE then
				local cost = getNumericCost(button)
				if cost and cost > 0 and button:GetAttribute(PURCHASED_ATTRIBUTE) == true then
					setStep(player, STEP_DONE_PLACEHOLDER, nil)
				end
			end
		end)
	end

	for _, child in buttons:GetChildren() do
		bindButton(child)
	end

	buttons.ChildAdded:Connect(function(child)
		bindButton(child)
		-- Re-evaluate because free buttons can appear later by unlock chains.
		tryAdvanceFromFreeBasics()
	end)

	-- Important: if player already bought all free buttons before listeners fire.
	tryAdvanceFromFreeBasics()
end

local function clearCarriedBurgerVisual(player: Player)
	player:SetAttribute(CARRYING_BURGER_COUNT_ATTR, 0)
	local char = player.Character
	if not char then
		return
	end
	for _, inst in char:GetDescendants() do
		if inst:IsA("Model") and inst.Name == "ReadyBurger" then
			inst:Destroy()
		end
	end
end

local function setupPickupAtCookingTable(player: Player, tycoon: Instance)
	if pickupTutorialBound[player] then
		return
	end

	local cookingTable = findFirstModelByNames(tycoon, { "CookingTable1" })
	if not cookingTable or not cookingTable:IsA("Model") then
		return
	end
	pickupTutorialBound[player] = true

	local pickupStepDone = false

	local function advanceIfCarrying()
		if pickupStepDone then
			return
		end
		if player:GetAttribute(TUTORIAL_STEP_ATTRIBUTE) ~= STEP_COOK_FIRST then
			return
		end
		local carry = player:GetAttribute(CARRYING_BURGER_COUNT_ATTR)
		if typeof(carry) ~= "number" or carry < 1 then
			return
		end
		pickupStepDone = true
		local counter = findFirstModelByNames(tycoon, { "Counter1", "CounterTable" })
		local touch = counter and counter:FindFirstChild("Touch")
		setStep(player, STEP_PLACE_COUNTER, touch)
	end

	player:GetAttributeChangedSignal(CARRYING_BURGER_COUNT_ATTR):Connect(advanceIfCarrying)
end

local function setupCounterSteps(player: Player, tycoon: Instance)
	if counterBoundByPlayer[player] then
		return
	end

	local counter = findFirstModelByNames(tycoon, { "Counter1", "CounterTable" })
	if not counter or not counter:IsA("Model") then
		return
	end
	local touchPart = counter:FindFirstChild("Touch")
	local standModel = counter:FindFirstChild("StandModel")
	local activePart = standModel and standModel:FindFirstChild("Active")
	if not touchPart or not touchPart:IsA("BasePart") or not standModel or not activePart or not activePart:IsA("BasePart") then
		return
	end
	counterBoundByPlayer[player] = true

	touchPart.Touched:Connect(function(hit)
		if player:GetAttribute(TUTORIAL_STEP_ATTRIBUTE) ~= STEP_PLACE_COUNTER then
			return
		end
		if not isPlayerCharacterPart(player, hit) then
			return
		end
		clearCarriedBurgerVisual(player)
		setStep(player, STEP_COUNTER_ACTIVE, activePart)
	end)

	local deliverProgress = 0
	local deliverCompleted = false
	local function updateVisual(isActive: boolean)
		counter:SetAttribute("Active", isActive)
		setStandVisual(standModel, isActive)
	end

	RunService.Heartbeat:Connect(function(dt)
		if deliverCompleted then
			return
		end
		local root = getCharacterRoot(player)
		if not root then
			updateVisual(false)
			return
		end

		local inZone = isPlayerInActiveZone(root, activePart, ACTIVE_ZONE_MAX_DISTANCE)
		local stepAttr = player:GetAttribute(TUTORIAL_STEP_ATTRIBUTE)

		if inZone then
			updateVisual(true)
			if stepAttr == STEP_COUNTER_ACTIVE then
				deliverProgress += dt
				if deliverProgress >= 3 then
					deliverCompleted = true
					deliverProgress = 0
					setStep(player, STEP_BUY_FIRST_UPGRADE, nil)
					updateVisual(false)
				end
			end
		else
			updateVisual(false)
		end
	end)
end

local function setup()
	local tycoon = waitForTycoon(20)
	if not tycoon then
		return
	end

	for _, player in Players:GetPlayers() do
		setupPlayerTutorial(player, tycoon)
		setupPickupAtCookingTable(player, tycoon)
		setupCounterSteps(player, tycoon)
	end

	Players.PlayerAdded:Connect(function(player)
		setupPlayerTutorial(player, tycoon)
		setupPickupAtCookingTable(player, tycoon)
		setupCounterSteps(player, tycoon)
	end)

	tycoon.DescendantAdded:Connect(function(descendant)
		if descendant.Name == "CookingTable1" or descendant.Name == "Counter1" or descendant.Name == "CounterTable" then
			for _, player in Players:GetPlayers() do
				setupPickupAtCookingTable(player, tycoon)
				setupCounterSteps(player, tycoon)
			end
		end
	end)
end

setup()
