--!strict
-- Coloca hamburguesas desde la mano del jugador al Counter por slots (Slot1..N) con tween.

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local HamburguerPickup = require(Shared:WaitForChild("HamburguerPickup"))

local TYCOONS_FOLDER_NAME = "Tycoons"
local TYCOON_NAME = "Tycoon1"
local COUNTER_NAMES = { "Counter1", "CounterTable" }
local FILLED_SLOTS_ATTR = "FilledSlots"
local MAX_SLOTS_ATTR = "MaxSlots"
local ACTUAL_CARRY_ATTR = "ActualCarry"
local CARRYING_BURGER_COUNT_ATTR = "CarryingBurgerCount"
-- Pausa entre una burger y la siguiente al vaciar en el counter.
local DROP_INTERVAL_SEC = 0.16
local STACK_STEP = 0.32
local SLOT_ARC_DURATION_SEC = 0.44
local SLOT_ARC_EASING = Enum.EasingStyle.Sine
local SLOT_ARC_EASING_DIR = Enum.EasingDirection.InOut
local SLOT_ARC_HEIGHT_MIN = 2.35
local SLOT_ARC_HEIGHT_SCALE = 0.4
local SLOT_ARC_SIDE_STUDS = 1.15
local PICKUP_SETTLE_POLL_SEC = 0.03
local PICKUP_SETTLE_TIMEOUT_SEC = 2.4
local DETACH_RETRY_POLL_SEC = 0.03
local DETACH_RETRY_MAX = 50
local COUNTER_LEVEL_SLOT_LIMITS = {
	{ tag = "Level1", maxSlots = 6 },
}
local COUNTER_STAND_SCALE_ACTIVE = 1.4
local COUNTER_STAND_SCALE_IDLE = 1
local COUNTER_STAND_SCALE_TWEEN = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local COUNTER_TOUCH_KEEP_ALIVE_SEC = 0.22
local COUNTER_SCALE_DRIVER_NAME = "_CounterStandScaleDriver"

type CounterState = {
	filled: { Model },
	slotCFrames: { CFrame },
	maxSlots: number,
}

local stateByCounter: { [Model]: CounterState } = {}
local boundCounters: { [Model]: boolean } = {}
local depositingByCounterAndPlayer: { [Model]: { [Player]: boolean } } = {}
local wiredSlotMarkerParts: { [BasePart]: boolean } = {}
local wiredSlotsFolders: { [Instance]: boolean } = {}
local counterStandScaleBase: { [Model]: number } = {}
local counterStandScaleTween: { [Model]: Tween } = {}
local counterStandScaleConn: { [Model]: RBXScriptConnection } = {}
local counterActiveTouchUntil: { [Model]: number } = {}
local counterLastVisualState: { [Model]: boolean } = {}

local function getPlayerFromHit(hit: BasePart): Player?
	local character = hit:FindFirstAncestorOfClass("Model")
	if not character then
		return nil
	end
	return Players:GetPlayerFromCharacter(character)
end

local function getTycoon(): Instance?
	local tycoons = Workspace:FindFirstChild(TYCOONS_FOLDER_NAME)
	if not tycoons then
		return nil
	end
	return tycoons:FindFirstChild(TYCOON_NAME)
end

local function waitForTycoon(timeoutSec: number): Instance?
	local deadline = os.clock() + timeoutSec
	while os.clock() < deadline do
		local t = getTycoon()
		if t then
			return t
		end
		task.wait(0.1)
	end
	return nil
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

local function slotOrderFromName(name: string): number?
	local slotNum = string.match(name, "^Slot_?(%d+)$")
	if slotNum then
		return tonumber(slotNum)
	end
	local plain = string.match(name, "^(%d+)$")
	if plain then
		return tonumber(plain)
	end
	return nil
end

local function collectSlotCFrames(counter: Model): { CFrame }
	local entries: { { order: number, cf: CFrame } } = {}
	local slots = counter:FindFirstChild("Slots", true)
	if not slots then
		return {}
	end
	for _, child in slots:GetChildren() do
		local order = slotOrderFromName(child.Name)
		if order then
			if child:IsA("Attachment") then
				table.insert(entries, { order = order, cf = child.WorldCFrame })
			elseif child:IsA("BasePart") then
				table.insert(entries, { order = order, cf = child.CFrame })
			end
		end
	end
	table.sort(entries, function(a, b)
		return a.order < b.order
	end)
	local out: { CFrame } = {}
	for _, e in entries do
		table.insert(out, e.cf)
	end
	return out
end

local function applySlotMarkerInvisible(part: BasePart)
	part.Transparency = 1
	part.LocalTransparencyModifier = 0
	part.CanCollide = false
	part.CanQuery = false
	part.CastShadow = false
end

local function wireSlotMarkerPart(part: BasePart)
	if wiredSlotMarkerParts[part] then
		return
	end
	wiredSlotMarkerParts[part] = true
	applySlotMarkerInvisible(part)

	part:GetPropertyChangedSignal("Transparency"):Connect(function()
		if not part.Parent then
			return
		end
		if part.Transparency < 0.999 then
			applySlotMarkerInvisible(part)
		end
	end)

	part.Destroying:Connect(function()
		wiredSlotMarkerParts[part] = nil
	end)
end

local function wireSlotsFolder(folder: Instance)
	if wiredSlotsFolders[folder] then
		return
	end
	wiredSlotsFolders[folder] = true

	for _, d in folder:GetDescendants() do
		if d:IsA("BasePart") then
			wireSlotMarkerPart(d)
		end
	end

	folder.DescendantAdded:Connect(function(inst)
		task.defer(function()
			if inst:IsA("BasePart") then
				wireSlotMarkerPart(inst)
			end
			for _, d in inst:GetDescendants() do
				if d:IsA("BasePart") then
					wireSlotMarkerPart(d)
				end
			end
		end)
	end)

	folder.Destroying:Connect(function()
		wiredSlotsFolders[folder] = nil
	end)
end

local function setCounterStandColor(standModel: Instance, color: Color3)
	for _, descendant in standModel:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Color = color
		end
	end
end

local function getCounterScaleDriver(standModel: Model): NumberValue
	local d = standModel:FindFirstChild(COUNTER_SCALE_DRIVER_NAME)
	if d and d:IsA("NumberValue") then
		return d
	end
	local n = Instance.new("NumberValue")
	n.Name = COUNTER_SCALE_DRIVER_NAME
	n.Value = standModel:GetScale()
	n.Parent = standModel
	return n
end

local function ensureCounterScaleConn(standModel: Model)
	if counterStandScaleConn[standModel] then
		return
	end
	local driver = getCounterScaleDriver(standModel)
	counterStandScaleConn[standModel] = driver:GetPropertyChangedSignal("Value"):Connect(function()
		if standModel.Parent then
			standModel:ScaleTo(driver.Value)
		end
	end)
end

local function cancelCounterScaleTween(standModel: Model)
	local tw = counterStandScaleTween[standModel]
	if tw and tw.PlaybackState == Enum.PlaybackState.Playing then
		tw:Cancel()
	end
	counterStandScaleTween[standModel] = nil
end

local function tweenCounterStandScale(standModel: Model, active: boolean)
	ensureCounterScaleConn(standModel)
	cancelCounterScaleTween(standModel)

	local baseScale = counterStandScaleBase[standModel]
	if not baseScale then
		baseScale = standModel:GetScale()
		counterStandScaleBase[standModel] = baseScale
	end

	local driver = getCounterScaleDriver(standModel)
	driver.Value = standModel:GetScale()

	local targetScale = baseScale * (if active then COUNTER_STAND_SCALE_ACTIVE else COUNTER_STAND_SCALE_IDLE)
	local tween = TweenService:Create(driver, COUNTER_STAND_SCALE_TWEEN, { Value = targetScale })
	counterStandScaleTween[standModel] = tween
	tween.Completed:Connect(function()
		if counterStandScaleTween[standModel] == tween then
			counterStandScaleTween[standModel] = nil
		end
	end)
	tween:Play()
end

local function setCounterStandVisual(counter: Model, standModel: Instance, active: boolean)
	counter:SetAttribute("Active", active)
	setCounterStandColor(standModel, if active then Color3.fromRGB(0, 255, 0) else Color3.fromRGB(255, 255, 255))
	if standModel:IsA("Model") then
		tweenCounterStandScale(standModel, active)
	end
end

local function getCounterBaseCFrame(counter: Model): CFrame
	local stand = counter:FindFirstChild("StandModel")
	local active = stand and stand:FindFirstChild("Active")
	if active and active:IsA("BasePart") then
		return active.CFrame * CFrame.new(0, active.Size.Y * 0.5 + 0.18, 0)
	end
	return counter:GetPivot() * CFrame.new(0, 1.2, 0)
end

local function uprightStackCFrame(base: CFrame, index: number): CFrame
	local p = base.Position
	local lk = base.LookVector
	local flat = Vector3.new(lk.X, 0, lk.Z)
	if flat.Magnitude < 1e-3 then
		flat = Vector3.new(0, 0, -1)
	else
		flat = flat.Unit
	end
	local upright = CFrame.lookAt(p, p + flat, Vector3.yAxis)
	return upright * CFrame.new(0, (index - 1) * STACK_STEP, 0)
end

local function getTargetCFrame(counter: Model, state: CounterState, index: number): CFrame
	local slot = state.slotCFrames[index]
	if slot then
		return slot
	end
	return uprightStackCFrame(getCounterBaseCFrame(counter), index)
end

local function getCharacterRoot(player: Player): BasePart?
	local char = player.Character
	if not char then
		return nil
	end
	local root = char:FindFirstChild("HumanoidRootPart")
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

local function getCarry(player: Player): number
	local v = player:GetAttribute(ACTUAL_CARRY_ATTR)
	if typeof(v) == "number" then
		return math.max(0, math.floor(v))
	end
	local old = player:GetAttribute(CARRYING_BURGER_COUNT_ATTR)
	if typeof(old) == "number" then
		return math.max(0, math.floor(old))
	end
	return 0
end

local function setCarry(player: Player, count: number)
	local clamped = math.max(0, math.floor(count))
	player:SetAttribute(ACTUAL_CARRY_ATTR, clamped)
	player:SetAttribute(CARRYING_BURGER_COUNT_ATTR, clamped)
end

local function getHand(character: Model): BasePart?
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return nil
	end
	if humanoid.RigType == Enum.HumanoidRigType.R15 then
		local hand = character:FindFirstChild("RightHand")
		return if hand and hand:IsA("BasePart") then hand else nil
	end
	local arm = character:FindFirstChild("Right Arm")
	return if arm and arm:IsA("BasePart") then arm else nil
end

local function handHasReadyBurger(player: Player): boolean
	local char = player.Character
	if not char then
		return false
	end
	local hand = getHand(char)
	if not hand then
		return false
	end
	for _, child in hand:GetChildren() do
		if child:IsA("Model") and child.Name == "ReadyBurger" then
			return true
		end
	end
	return false
end

local function waitUntilCanDeposit(player: Player, counter: Model)
	local deadline = os.clock() + PICKUP_SETTLE_TIMEOUT_SEC
	while counter.Parent and player.Parent and os.clock() < deadline do
		if not HamburguerPickup.isPickupBusy(player) and (getCarry(player) > 0 or handHasReadyBurger(player)) then
			return
		end
		task.wait(PICKUP_SETTLE_POLL_SEC)
	end
end

local function detachTopHandBurger(player: Player): Model?
	local char = player.Character
	if not char then
		return nil
	end
	local hand = getHand(char)
	if not hand then
		return nil
	end

	local chosen: Model? = nil
	local bestY = -math.huge
	for _, child in hand:GetChildren() do
		if child:IsA("Model") and child.Name == "ReadyBurger" then
			local part = child.PrimaryPart or child:FindFirstChildWhichIsA("BasePart", true)
			if not part then
				continue
			end
			local y = part.Position.Y
			if y > bestY then
				bestY = y
				chosen = child
			end
		end
	end
	if not chosen then
		return nil
	end
	if not chosen.PrimaryPart then
		local firstPart = chosen:FindFirstChildWhichIsA("BasePart", true)
		if firstPart then
			chosen.PrimaryPart = firstPart
		else
			return nil
		end
	end

	for _, d in chosen:GetDescendants() do
		if d:IsA("WeldConstraint") and (d.Part0 == hand or d.Part1 == hand) then
			d:Destroy()
		end
	end
	for _, d in chosen:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = true
		end
	end
	chosen.Parent = Workspace
	return chosen
end

local function quadraticBezier3(p0: Vector3, p1: Vector3, p2: Vector3, t: number): Vector3
	t = math.clamp(t, 0, 1)
	local u = 1 - t
	return (u * u) * p0 + 2 * u * t * p1 + (t * t) * p2
end

local function quadraticBezierTan3(p0: Vector3, p1: Vector3, p2: Vector3, t: number): Vector3
	t = math.clamp(t, 0, 1)
	return 2 * (1 - t) * (p1 - p0) + 2 * t * (p2 - p1)
end

local function cframeAlongArc(pos: Vector3, tangent: Vector3, rotBlend: CFrame, t: number): CFrame
	local tan = tangent
	if tan.Magnitude < 1e-4 then
		tan = Vector3.new(0, -1, 0)
	else
		tan = tan.Unit
	end
	local up = Vector3.yAxis
	if math.abs(tan:Dot(up)) > 0.92 then
		up = rotBlend.RightVector
	end
	local face = CFrame.lookAt(pos, pos + tan, up)
	return face:Lerp(rotBlend, math.clamp(t * 1.15, 0, 1))
end

local function placeBurgerToCounter(counter: Model, state: CounterState, burger: Model)
	local index = #state.filled + 1
	local targetCF = getTargetCFrame(counter, state, index)
	local startCF = burger:GetPivot()
	table.insert(state.filled, burger)
	counter:SetAttribute(FILLED_SLOTS_ATTR, #state.filled)

	local p0 = startCF.Position
	local p2 = targetCF.Position
	local mid = (p0 + p2) * 0.5
	local chord = p2 - p0
	local horiz = Vector3.new(chord.X, 0, chord.Z)
	local side = if horiz.Magnitude > 0.08 then Vector3.yAxis:Cross(horiz.Unit).Unit else Vector3.new(1, 0, 0)
	local arcLift = math.clamp(chord.Magnitude * SLOT_ARC_HEIGHT_SCALE + SLOT_ARC_HEIGHT_MIN, SLOT_ARC_HEIGHT_MIN, 5.4)
	local p1 = mid + Vector3.yAxis * arcLift + side * SLOT_ARC_SIDE_STUDS

	local alpha = Instance.new("NumberValue")
	alpha.Name = "_CounterSlotArcAlpha"
	alpha.Value = 0
	alpha.Parent = burger

	local conn = alpha:GetPropertyChangedSignal("Value"):Connect(function()
		if not burger.Parent or not burger.PrimaryPart then
			return
		end
		local t = alpha.Value
		local pos = quadraticBezier3(p0, p1, p2, t)
		local tan = quadraticBezierTan3(p0, p1, p2, t)
		burger:PivotTo(cframeAlongArc(pos, tan, targetCF, t))
	end)

	local arcTweenInfo = TweenInfo.new(SLOT_ARC_DURATION_SEC, SLOT_ARC_EASING, SLOT_ARC_EASING_DIR)
	local tween = TweenService:Create(alpha, arcTweenInfo, { Value = 1 })
	tween.Completed:Connect(function()
		conn:Disconnect()
		if alpha.Parent then
			alpha:Destroy()
		end
		if burger.Parent and burger.PrimaryPart then
			burger:PivotTo(targetCF)
		end
	end)
	tween:Play()

	task.defer(function()
		if not burger.Parent or not alpha.Parent then
			return
		end
		local t = math.clamp(alpha.Value, 0, 1)
		local pos = quadraticBezier3(p0, p1, p2, t)
		local tan = quadraticBezierTan3(p0, p1, p2, t)
		burger:PivotTo(cframeAlongArc(pos, tan, targetCF, t))
	end)
end

local function tryDropOne(player: Player, counter: Model, state: CounterState): boolean
	if getCarry(player) <= 0 and not handHasReadyBurger(player) then
		return false
	end
	if #state.filled >= state.maxSlots then
		return false
	end
	local burger = detachTopHandBurger(player)
	if not burger then
		-- Puede pasar justo al tocar el counter mientras la burger aún termina de adjuntarse a la mano.
		-- No forzamos carry=0 para no perder la primera entrega.
		return false
	end
	placeBurgerToCounter(counter, state, burger)
	setCarry(player, getCarry(player) - 1)
	return true
end

local function bindCounter(counter: Model)
	if boundCounters[counter] then
		return
	end

	local stand = counter:FindFirstChild("StandModel")
	local activePart = stand and stand:FindFirstChild("Active")
	if not activePart or not activePart:IsA("BasePart") then
		return
	end
	local touchPart = counter:FindFirstChild("Touch", true)
	if not touchPart or not touchPart:IsA("BasePart") then
		return
	end
	boundCounters[counter] = true

	local slotCFrames = collectSlotCFrames(counter)
	local slotsFolder = counter:FindFirstChild("Slots", true)
	if slotsFolder and (slotsFolder:IsA("Folder") or slotsFolder:IsA("Model")) then
		wireSlotsFolder(slotsFolder)
	end
	local maxSlotsFromAttr = counter:GetAttribute(MAX_SLOTS_ATTR)
	local maxSlots = #slotCFrames > 0 and #slotCFrames or 6
	if typeof(maxSlotsFromAttr) == "number" and maxSlotsFromAttr > 0 then
		maxSlots = math.max(1, math.floor(maxSlotsFromAttr))
	end
	for _, rule in COUNTER_LEVEL_SLOT_LIMITS do
		if CollectionService:HasTag(counter, rule.tag) then
			maxSlots = rule.maxSlots
			break
		end
	end

	local state: CounterState = {
		filled = {},
		slotCFrames = slotCFrames,
		maxSlots = maxSlots,
	}
	stateByCounter[counter] = state
	depositingByCounterAndPlayer[counter] = {}
	counterActiveTouchUntil[counter] = 0
	counterLastVisualState[counter] = false
	counter:SetAttribute(FILLED_SLOTS_ATTR, 0)
	counter:SetAttribute(MAX_SLOTS_ATTR, maxSlots)
	if stand then
		setCounterStandVisual(counter, stand, false)
	end

	counter.Destroying:Connect(function()
		boundCounters[counter] = nil
		stateByCounter[counter] = nil
		depositingByCounterAndPlayer[counter] = nil
		counterActiveTouchUntil[counter] = nil
		counterLastVisualState[counter] = nil
		if stand and stand:IsA("Model") then
			cancelCounterScaleTween(stand)
			local conn = counterStandScaleConn[stand]
			if conn then
				conn:Disconnect()
				counterStandScaleConn[stand] = nil
			end
			local driver = stand:FindFirstChild(COUNTER_SCALE_DRIVER_NAME)
			if driver then
				driver:Destroy()
			end
			counterStandScaleBase[stand] = nil
		end
	end)

	activePart.Touched:Connect(function(hit)
		local player = getPlayerFromHit(hit)
		if not player then
			return
		end
		counterActiveTouchUntil[counter] = os.clock() + COUNTER_TOUCH_KEEP_ALIVE_SEC
	end)

	RunService.Heartbeat:Connect(function()
		if not counter.Parent then
			return
		end
		local touchUntil = counterActiveTouchUntil[counter] or 0
		local activeNow = os.clock() <= touchUntil
		local previous = counterLastVisualState[counter]
		if previous ~= activeNow and stand then
			counterLastVisualState[counter] = activeNow
			setCounterStandVisual(counter, stand, activeNow)
		end
	end)

	touchPart.Touched:Connect(function(hit)
		local player = getPlayerFromHit(hit)
		if not player then
			return
		end
		local s = stateByCounter[counter]
		if not s then
			return
		end
		local counterDepositing = depositingByCounterAndPlayer[counter]
		if not counterDepositing then
			counterDepositing = {}
			depositingByCounterAndPlayer[counter] = counterDepositing
		end
		if counterDepositing[player] then
			return
		end
		counterDepositing[player] = true

		task.spawn(function()
			waitUntilCanDeposit(player, counter)

			while counter.Parent and player.Parent do
				local root = getCharacterRoot(player)
				if not root or distanceRootToPartBox(root, activePart) > (activePart.Size.Magnitude * 0.7 + 3.5) then
					break
				end

				if getCarry(player) <= 0 and not handHasReadyBurger(player) then
					break
				end
				if #s.filled >= s.maxSlots then
					break
				end

				local dropped = false
				for _ = 1, DETACH_RETRY_MAX do
					dropped = tryDropOne(player, counter, s)
					if dropped then
						break
					end
					if getCarry(player) <= 0 and not handHasReadyBurger(player) then
						break
					end
					if HamburguerPickup.isPickupBusy(player) then
						task.wait(PICKUP_SETTLE_POLL_SEC)
						continue
					end
					task.wait(DETACH_RETRY_POLL_SEC)
				end

				if not dropped then
					break
				end
				task.wait(DROP_INTERVAL_SEC)
			end
			local byPlayer = depositingByCounterAndPlayer[counter]
			if byPlayer then
				byPlayer[player] = nil
			end
		end)
	end)
end

local function setup()
	local tycoon = waitForTycoon(25)
	if not tycoon then
		return
	end

	local counter = findFirstModelByNames(tycoon, COUNTER_NAMES)
	if counter then
		bindCounter(counter)
	end

	tycoon.DescendantAdded:Connect(function(inst)
		if (inst.Name == "Counter1" or inst.Name == "CounterTable") and inst:IsA("Model") then
			task.defer(function()
				if inst.Parent then
					bindCounter(inst)
				end
			end)
		end
	end)

end

setup()
