--!strict
-- Auto-spawn on CookingTable1 every 5s. Slots opcionales; nueva burger cae con Tween (CFrame). Pickup en StandModel.Active.

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local HamburguerPickup = require(Shared:WaitForChild("HamburguerPickup"))

local TYCOONS_FOLDER_NAME = "Tycoons"
local TYCOON_NAME = "Tycoon1"
local COOKING_TABLE_NAMES = { "CookingTable1" }
local READY_STACK_FOLDER = "ReadyStack"
local READY_COUNT_ATTR = "ReadyBurgerCount"
local AVAILABLE_ATTR = "Available"
local MAX_AVAILABLE_ATTR = "MaxAvailable"
local COOK_INTERVAL_SEC = 5
local MAX_READY_FALLBACK = 8
local STACK_STEP = 0.32
local GRILL_TO_HAND_INTERVAL = 0.28
local MAX_BURGERS_IN_HAND = 4
local CARRYING_BURGER_COUNT_ATTR = "CarryingBurgerCount"
local ACTUAL_CARRY_ATTR = "ActualCarry"
local CARRY_MAX_ATTR = "CarryMax"
local FOOD_TEMPLATES_FOLDER = "FoodTemplates"
local BURGER_TEMPLATE_NAME = "BurgerReady"
-- Caída desde encima del slot (eje Y local del CFrame objetivo).
local DROP_ABOVE_STUDS = 6.5
-- Caída más viva: acelera al principio y amortigua al llegar (sin depender de Lerp lineal de CFrame del tween).
local BURGER_FALL_DURATION_SEC = 0.74
local BURGER_FALL_EASING = Enum.EasingStyle.Bounce
local BURGER_FALL_EASING_DIR = Enum.EasingDirection.Out
local COOKING_LEVEL_AVAILABLE_LIMITS = {
	{ tag = "Level1", maxAvailable = 8 },
}

local REMOTES_NAME = "HamburguerRemotes"
local PLAY_PICKUP_ANIM = "PlayPickupAnim"

local function ensurePlayPickupRemote(): RemoteEvent
	local folder = ReplicatedStorage:FindFirstChild(REMOTES_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = REMOTES_NAME
		folder.Parent = ReplicatedStorage
	end
	local ev = folder:FindFirstChild(PLAY_PICKUP_ANIM)
	if not ev then
		ev = Instance.new("RemoteEvent")
		ev.Name = PLAY_PICKUP_ANIM
		ev.Parent = folder
	end
	return ev :: RemoteEvent
end

local playPickupRemote = ensurePlayPickupRemote()

local function playerFromHit(hit: BasePart): Player?
	local char = hit:FindFirstAncestorOfClass("Model")
	if not char then
		return nil
	end
	return Players:GetPlayerFromCharacter(char)
end

type StationState = {
	lastSpawnClock: number,
	burgers: { Model },
	slotCFrames: { CFrame },
	maxReady: number,
}

local stationByTable: { [Model]: StationState } = {}
local boundTables: { [Model]: boolean } = {}
local lastPickupClockByPlayer: { [Player]: number } = {}

type GrillFallPack = {
	tween: Tween,
	conn: RBXScriptConnection,
	driver: NumberValue,
}
local grillFallByBurger: { [Model]: GrillFallPack } = {}

local function stopGrillFallAnim(burger: Model)
	local pack = grillFallByBurger[burger]
	if pack then
		grillFallByBurger[burger] = nil
		pack.conn:Disconnect()
		if pack.tween.PlaybackState == Enum.PlaybackState.Playing then
			pack.tween:Cancel()
		end
		if pack.driver.Parent then
			pack.driver:Destroy()
		end
	else
		local stray = burger:FindFirstChild("BurgerFallDriver")
		if stray then
			stray:Destroy()
		end
	end
end

-- StandModel del grill: mismo feedback que el tutorial (color + escala).
local cookingGrillStandScaleBase: { [Model]: number } = {}
local cookingGrillStandScaleTween: { [Model]: Tween } = {}
local cookingGrillStandScaleConn: { [Model]: RBXScriptConnection } = {}
local COOKING_STAND_SCALE_ACTIVE = 1.4
local COOKING_STAND_SCALE_IDLE = 1
local COOKING_STAND_SCALE_TWEEN = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local COOKING_SCALE_DRIVER_NAME = "_CookGrillScaleDriver"
local COOKING_TOUCH_KEEP_ALIVE_SEC = 0.38
-- Pickup usa distancia más estricta; el visual del StandModel usa margen mayor para evitar parpadeos.
local GRILL_PICKUP_MAX_DISTANCE = 3.2
local GRILL_VISUAL_ZONE_DISTANCE = 4.05
local GRILL_VISUAL_OFF_DEBOUNCE_SEC = 0.22

local function setCookingGrillStandColor(standModel: Instance, color: Color3)
	for _, descendant in standModel:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.Color = color
		end
	end
end

local function getCookingGrillScaleDriver(standModel: Model): NumberValue
	local d = standModel:FindFirstChild(COOKING_SCALE_DRIVER_NAME)
	if d and d:IsA("NumberValue") then
		return d
	end
	local n = Instance.new("NumberValue")
	n.Name = COOKING_SCALE_DRIVER_NAME
	n.Value = standModel:GetScale()
	n.Parent = standModel
	return n
end

local function ensureCookingGrillScaleConn(standModel: Model)
	if cookingGrillStandScaleConn[standModel] then
		return
	end
	local driver = getCookingGrillScaleDriver(standModel)
	cookingGrillStandScaleConn[standModel] = driver:GetPropertyChangedSignal("Value"):Connect(function()
		if standModel.Parent then
			standModel:ScaleTo(driver.Value)
		end
	end)
end

local function cancelCookingGrillScaleTween(standModel: Model)
	local tw = cookingGrillStandScaleTween[standModel]
	if tw and tw.PlaybackState == Enum.PlaybackState.Playing then
		tw:Cancel()
	end
	cookingGrillStandScaleTween[standModel] = nil
end

local function teardownCookingGrillStand(standModel: Model)
	cancelCookingGrillScaleTween(standModel)
	local c = cookingGrillStandScaleConn[standModel]
	if c then
		c:Disconnect()
		cookingGrillStandScaleConn[standModel] = nil
	end
	local d = standModel:FindFirstChild(COOKING_SCALE_DRIVER_NAME)
	if d then
		d:Destroy()
	end
	cookingGrillStandScaleBase[standModel] = nil
end

local function tweenCookingGrillStandScale(standModel: Model, active: boolean)
	ensureCookingGrillScaleConn(standModel)
	cancelCookingGrillScaleTween(standModel)

	local baseScale = cookingGrillStandScaleBase[standModel]
	if not baseScale then
		baseScale = standModel:GetScale()
		cookingGrillStandScaleBase[standModel] = baseScale
	end

	local driver = getCookingGrillScaleDriver(standModel)
	driver.Value = standModel:GetScale()

	local targetScale = baseScale * (if active then COOKING_STAND_SCALE_ACTIVE else COOKING_STAND_SCALE_IDLE)
	local tween = TweenService:Create(driver, COOKING_STAND_SCALE_TWEEN, { Value = targetScale })
	cookingGrillStandScaleTween[standModel] = tween

	tween.Completed:Connect(function()
		if cookingGrillStandScaleTween[standModel] == tween then
			cookingGrillStandScaleTween[standModel] = nil
		end
	end)

	tween:Play()
end

local function setCookingGrillStandVisual(standModel: Instance, active: boolean)
	setCookingGrillStandColor(standModel, if active then Color3.fromRGB(0, 255, 0) else Color3.fromRGB(255, 255, 255))
	if standModel:IsA("Model") then
		tweenCookingGrillStandScale(standModel, active)
	end
end

local function getStandAndActive(cookingTable: Model): (Instance?, BasePart?)
	local stand = cookingTable:FindFirstChild("StandModel") or cookingTable:FindFirstChild("StandModel", true)
	if not stand then
		return nil, nil
	end
	local active = stand:FindFirstChild("Active") or stand:FindFirstChild("Active", true)
	if active and active:IsA("BasePart") then
		return stand, active
	end
	return stand, nil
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

local function findCookingTable(root: Instance): Model?
	for _, name in COOKING_TABLE_NAMES do
		local m = root:FindFirstChild(name, true)
		if m and m:IsA("Model") then
			return m
		end
	end
	return nil
end

local function ensureReadyStackFolder(cookingTable: Model): Folder
	local existing = cookingTable:FindFirstChild(READY_STACK_FOLDER)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = READY_STACK_FOLDER
	f.Parent = cookingTable
	return f
end

local function findFoodTemplatesFolder(): Instance?
	local direct = ServerStorage:FindFirstChild(FOOD_TEMPLATES_FOLDER)
	if direct then
		return direct
	end
	for _, d in ServerStorage:GetDescendants() do
		if d.Name == FOOD_TEMPLATES_FOLDER then
			return d
		end
	end
	return nil
end

-- Plantilla: Model, o una sola Part / MeshPart / Union (todo BasePart). Las Part se clonan y se envuelven en un Model.
local function getBurgerTemplateSource(): Instance?
	local folder = findFoodTemplatesFolder()
	if not folder then
		return nil
	end
	local t = folder:FindFirstChild(BURGER_TEMPLATE_NAME)
		or folder:FindFirstChild(BURGER_TEMPLATE_NAME, true)
	if not t then
		return nil
	end
	if t:IsA("Model") or t:IsA("BasePart") then
		return t
	end
	return nil
end

local function waitForBurgerTemplateSource(timeoutSec: number): Instance?
	local deadline = os.clock() + timeoutSec
	while os.clock() < deadline do
		local src = getBurgerTemplateSource()
		if src then
			return src
		end
		task.wait(0.25)
	end
	return nil
end

local function cloneBurgerForStack(source: Instance): Model?
	if source:IsA("Model") then
		local clone = source:Clone()
		clone.Name = "ReadyBurger"
		return clone
	end
	-- Part, MeshPart, WedgePart, UnionOperation…
	if source:IsA("BasePart") then
		local partClone = source:Clone()
		partClone.Name = "Patty"
		local wrapper = Instance.new("Model")
		wrapper.Name = "ReadyBurger"
		partClone.Parent = wrapper
		wrapper.PrimaryPart = partClone
		wrapper:PivotTo(partClone.CFrame)
		return wrapper
	end
	return nil
end

-- Jerarquía: CookingTable1/Slots/Slot1, Slot2, … (Attachment o Part). Nombres alternativos: "1","2" dentro de Slots.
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

local function collectSlotCFrames(cookingTable: Model): { CFrame }
	local entries: { { order: number, cf: CFrame } } = {}
	local folder = cookingTable:FindFirstChild("Slots", true)
	if not folder or not (folder:IsA("Folder") or folder:IsA("Model")) then
		return {}
	end
	for _, child in folder:GetChildren() do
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

-- Partes bajo Slots: mantener invisibles (plantillas/tycoon suelen resetear Transparency tras el primer frame).
local wiredSlotMarkerParts: { [BasePart]: boolean } = {}
local wiredSlotsFolders: { [Instance]: boolean } = {}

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

local function bindCookingTableSlotMarkers(cookingTable: Model)
	local function tryWireSlotsFolder(inst: Instance?)
		if not inst or not (inst:IsA("Folder") or inst:IsA("Model")) then
			return
		end
		if inst.Name ~= "Slots" then
			return
		end
		if not inst:IsDescendantOf(cookingTable) then
			return
		end
		wireSlotsFolder(inst)
	end

	tryWireSlotsFolder(cookingTable:FindFirstChild("Slots", true))

	cookingTable.DescendantAdded:Connect(function(inst)
		if inst.Name == "Slots" then
			tryWireSlotsFolder(inst)
		end
	end)
end

local function getStackBaseCFrame(cookingTable: Model): CFrame
	local origin = cookingTable:FindFirstChild("StackOrigin", true)
	if origin and origin:IsA("Attachment") then
		return origin.WorldCFrame
	end
	local surface = cookingTable:FindFirstChild("CookSurface", true)
	if surface and surface:IsA("BasePart") then
		return surface.CFrame * CFrame.new(0, surface.Size.Y * 0.5 + 0.15, 0)
	end
	local stand = cookingTable:FindFirstChild("StandModel")
	local active = stand and stand:FindFirstChild("Active")
	if active and active:IsA("BasePart") then
		return active.CFrame * CFrame.new(0, active.Size.Y * 0.5 + 0.35, 0)
	end
	return cookingTable:GetPivot() * CFrame.new(0, 1.25, 0)
end

-- Pila vertical en mundo (Look horizontal del soporte); evita torcer si CookSurface está algo inclinada.
local function uprightGrillStackCFrame(base: CFrame, stackIndex: number): CFrame
	local pos0 = base.Position
	local lk = base.LookVector
	local flat = Vector3.new(lk.X, 0, lk.Z)
	if flat.Magnitude < 1e-3 then
		flat = Vector3.new(0, 0, -1)
	else
		flat = flat.Unit
	end
	local upright = CFrame.lookAt(pos0, pos0 + flat, Vector3.yAxis)
	return upright * CFrame.new(0, (stackIndex - 1) * STACK_STEP, 0)
end

local function getBurgerTargetCFrame(cookingTable: Model, state: StationState, index: number): CFrame?
	if #state.slotCFrames > 0 then
		return state.slotCFrames[index]
	end
	local base = getStackBaseCFrame(cookingTable)
	return uprightGrillStackCFrame(base, index)
end

local function repositionStack(cookingTable: Model, state: StationState)
	if #state.slotCFrames > 0 then
		for i, burger in state.burgers do
			local cf = state.slotCFrames[i]
			if cf and burger.PrimaryPart then
				burger:PivotTo(cf)
			end
		end
	else
		local base = getStackBaseCFrame(cookingTable)
		for i, burger in state.burgers do
			if burger.PrimaryPart then
				burger:PivotTo(uprightGrillStackCFrame(base, i))
			end
		end
	end
	cookingTable:SetAttribute(READY_COUNT_ATTR, #state.burgers)
	cookingTable:SetAttribute(AVAILABLE_ATTR, #state.burgers)
end

local function pushBurger(cookingTable: Model, state: StationState, templateSource: Instance)
	local clone = cloneBurgerForStack(templateSource)
	if not clone then
		return
	end
	clone.Parent = ensureReadyStackFolder(cookingTable)
	for _, d in clone:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = true
		end
	end
	if not clone.PrimaryPart then
		local first = clone:FindFirstChildWhichIsA("BasePart", true)
		if first then
			clone.PrimaryPart = first
		end
	end

	local index = #state.burgers + 1
	local targetCF = getBurgerTargetCFrame(cookingTable, state, index)
	if not targetCF then
		clone:Destroy()
		return
	end

	local startCF = targetCF * CFrame.new(0, DROP_ABOVE_STUDS, 0)
	clone:PivotTo(startCF)

	table.insert(state.burgers, clone)
	cookingTable:SetAttribute(READY_COUNT_ATTR, #state.burgers)
	cookingTable:SetAttribute(AVAILABLE_ATTR, #state.burgers)

	local fallAlpha = Instance.new("NumberValue")
	fallAlpha.Name = "BurgerFallDriver"
	fallAlpha.Value = 0
	fallAlpha.Parent = clone

	local conn = fallAlpha:GetPropertyChangedSignal("Value"):Connect(function()
		if not clone.Parent or not clone.PrimaryPart then
			return
		end
		if clone:GetAttribute("ClaimedBy") then
			return
		end
		local t = fallAlpha.Value
		clone:PivotTo(startCF:Lerp(targetCF, t))
	end)

	local fallTweenInfo = TweenInfo.new(BURGER_FALL_DURATION_SEC, BURGER_FALL_EASING, BURGER_FALL_EASING_DIR)
	local tween = TweenService:Create(fallAlpha, fallTweenInfo, { Value = 1 })
	grillFallByBurger[clone] = { tween = tween, conn = conn, driver = fallAlpha }

	clone.Destroying:Connect(function()
		stopGrillFallAnim(clone)
	end)

	tween.Completed:Connect(function()
		local pack = grillFallByBurger[clone]
		if pack and pack.tween == tween then
			grillFallByBurger[clone] = nil
			pack.conn:Disconnect()
			if pack.driver.Parent then
				pack.driver:Destroy()
			end
			if clone.Parent and clone.PrimaryPart and not clone:GetAttribute("ClaimedBy") then
				clone:PivotTo(targetCF)
			end
		end
	end)
	tween:Play()
end

local function popTopBurger(state: StationState): Model?
	local n = #state.burgers
	if n == 0 then
		return nil
	end
	local top = state.burgers[n]
	table.remove(state.burgers, n)
	return top
end

local function distanceRootToPartBox(root: BasePart, part: BasePart): number
	local localPos = part.CFrame:PointToObjectSpace(root.Position)
	local half = part.Size * 0.5
	local dx = math.max(0, math.abs(localPos.X) - half.X)
	local dy = math.max(0, math.abs(localPos.Y) - half.Y)
	local dz = math.max(0, math.abs(localPos.Z) - half.Z)
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function ensurePlayerCarryAttributes(player: Player)
	if typeof(player:GetAttribute(ACTUAL_CARRY_ATTR)) ~= "number" then
		player:SetAttribute(ACTUAL_CARRY_ATTR, 0)
	end
	if typeof(player:GetAttribute(CARRY_MAX_ATTR)) ~= "number" then
		player:SetAttribute(CARRY_MAX_ATTR, MAX_BURGERS_IN_HAND)
	end
	if typeof(player:GetAttribute(CARRYING_BURGER_COUNT_ATTR)) ~= "number" then
		player:SetAttribute(CARRYING_BURGER_COUNT_ATTR, player:GetAttribute(ACTUAL_CARRY_ATTR) or 0)
	end
end

local function getCarryingBurgerCount(player: Player): number
	local newCarry = player:GetAttribute(ACTUAL_CARRY_ATTR)
	if typeof(newCarry) == "number" then
		return math.max(0, math.floor(newCarry))
	end
	local v = player:GetAttribute(CARRYING_BURGER_COUNT_ATTR)
	if typeof(v) == "number" then
		return math.max(0, math.floor(v))
	end
	return 0
end

local function setCarryingBurgerCount(player: Player, count: number)
	local clamped = math.max(0, math.floor(count))
	player:SetAttribute(ACTUAL_CARRY_ATTR, clamped)
	-- Compatibilidad con scripts/UI existentes.
	player:SetAttribute(CARRYING_BURGER_COUNT_ATTR, clamped)
end

local function getCarryMax(player: Player): number
	local v = player:GetAttribute(CARRY_MAX_ATTR)
	if typeof(v) == "number" then
		return math.max(0, math.floor(v))
	end
	return MAX_BURGERS_IN_HAND
end

local function getCharacterRoot(player: Player): BasePart?
	local char = player.Character
	if not char then
		return nil
	end
	local r = char:FindFirstChild("HumanoidRootPart")
	if r and r:IsA("BasePart") then
		return r
	end
	return nil
end

local function tryPickupFromStation(player: Player, cookingTable: Model, state: StationState, activePart: BasePart): boolean
	local now = os.clock()
	local last = lastPickupClockByPlayer[player] or 0
	if now - last < GRILL_TO_HAND_INTERVAL then
		return false
	end

	local root = getCharacterRoot(player)
	if not root then
		return false
	end
	if distanceRootToPartBox(root, activePart) > GRILL_PICKUP_MAX_DISTANCE then
		return false
	end

	if getCarryingBurgerCount(player) >= getCarryMax(player) then
		return false
	end

	if HamburguerPickup.isPickupBusy(player) then
		return false
	end

	local top = popTopBurger(state)
	if not top then
		repositionStack(cookingTable, state)
		return false
	end

	-- Si aún cae del spawn, su tween/driver puede hacer PivotTo al slot y "teletransportar" al coger.
	stopGrillFallAnim(top)

	repositionStack(cookingTable, state)

	local started = HamburguerPickup.flyBurgerToHand(player, top, playPickupRemote, function()
		if player.Parent then
			setCarryingBurgerCount(player, getCarryingBurgerCount(player) + 1)
		end
		lastPickupClockByPlayer[player] = os.clock()
	end)

	if not started then
		table.insert(state.burgers, top)
		repositionStack(cookingTable, state)
		return false
	end

	return true
end

local function bindCookingTable(cookingTable: Model)
	if boundTables[cookingTable] then
		return
	end
	if not cookingTable:IsA("Model") then
		return
	end

	local standInitial, activePartInitial = getStandAndActive(cookingTable)
	if not activePartInitial or not activePartInitial:IsA("BasePart") then
		warn(
			("[CookingTableAuto] %s needs StandModel.Active (BasePart) to spawn/pickup burgers."):format(
				cookingTable:GetFullName()
			)
		)
		return
	end

	local templateSource = waitForBurgerTemplateSource(45)
	if not templateSource then
		warn(
			("[CookingTableAuto] No template tras esperar: %s.%s (Model o Part recomendada)."):format(
				FOOD_TEMPLATES_FOLDER,
				BURGER_TEMPLATE_NAME
			)
		)
		return
	end

	boundTables[cookingTable] = true
	ensureReadyStackFolder(cookingTable)
	bindCookingTableSlotMarkers(cookingTable)

	local slotCFrames = collectSlotCFrames(cookingTable)
	local maxReady = if #slotCFrames > 0 then #slotCFrames else MAX_READY_FALLBACK
	local maxFromAttr = cookingTable:GetAttribute(MAX_AVAILABLE_ATTR)
	if typeof(maxFromAttr) == "number" and maxFromAttr > 0 then
		maxReady = math.max(1, math.floor(maxFromAttr))
	end
	for _, rule in COOKING_LEVEL_AVAILABLE_LIMITS do
		if CollectionService:HasTag(cookingTable, rule.tag) then
			maxReady = math.max(1, math.floor(rule.maxAvailable))
			break
		end
	end

	local state: StationState = {
		-- Primer spawn 5s después de que exista la mesa (compra / unlock).
		lastSpawnClock = os.clock(),
		burgers = {},
		slotCFrames = slotCFrames,
		maxReady = maxReady,
	}
	stationByTable[cookingTable] = state
	cookingTable:SetAttribute(READY_COUNT_ATTR, 0)
	cookingTable:SetAttribute(AVAILABLE_ATTR, 0)
	cookingTable:SetAttribute(MAX_AVAILABLE_ATTR, state.maxReady)

	cookingTable.Destroying:Connect(function()
		local standModel = cookingTable:FindFirstChild("StandModel") or cookingTable:FindFirstChild("StandModel", true)
		if standModel and standModel:IsA("Model") then
			teardownCookingGrillStand(standModel)
		end
		boundTables[cookingTable] = nil
		stationByTable[cookingTable] = nil
	end)

	local lastGrillActiveVisual = false
	local touchActiveUntil = 0
	local grillVisualOffAccum = 0.0

	activePartInitial.Touched:Connect(function(hit)
		local plr = playerFromHit(hit)
		if not plr then
			return
		end
		touchActiveUntil = os.clock() + COOKING_TOUCH_KEEP_ALIVE_SEC
	end)

	RunService.Heartbeat:Connect(function(dt)
		if not cookingTable.Parent then
			return
		end

		local s = stationByTable[cookingTable]
		if not s then
			return
		end

		local standNow, activePart = getStandAndActive(cookingTable)
		if not activePart or not activePart:IsA("BasePart") then
			return
		end

		local clock = os.clock()
		if #s.burgers < s.maxReady and (clock - s.lastSpawnClock) >= COOK_INTERVAL_SEC then
			s.lastSpawnClock = clock
			pushBurger(cookingTable, s, templateSource)
		end

		local anyInVisualZone = false
		for _, plr in Players:GetPlayers() do
			local r = getCharacterRoot(plr)
			if r and distanceRootToPartBox(r, activePart) <= GRILL_VISUAL_ZONE_DISTANCE then
				anyInVisualZone = true
			end
			tryPickupFromStation(plr, cookingTable, s, activePart)
		end
		local touchedRecently = os.clock() <= touchActiveUntil
		local wantGrillActiveRaw = touchedRecently or (anyInVisualZone and #s.burgers > 0)
		if wantGrillActiveRaw then
			grillVisualOffAccum = 0
		else
			grillVisualOffAccum += dt
		end
		local showGrillActive = wantGrillActiveRaw or grillVisualOffAccum < GRILL_VISUAL_OFF_DEBOUNCE_SEC
		if lastGrillActiveVisual ~= showGrillActive then
			lastGrillActiveVisual = showGrillActive
			cookingTable:SetAttribute("Active", showGrillActive)
			if standNow then
				setCookingGrillStandVisual(standNow, showGrillActive)
			end
		end
	end)
end

local function scanAndBind(tycoon: Instance)
	local tableModel = findCookingTable(tycoon)
	if tableModel then
		bindCookingTable(tableModel)
	end
end

local function setup()
	local tycoon = waitForTycoon(25)
	if not tycoon then
		return
	end

	scanAndBind(tycoon)

	tycoon.DescendantAdded:Connect(function(inst)
		if inst.Name == "CookingTable1" and inst:IsA("Model") then
			task.defer(function()
				if inst.Parent then
					bindCookingTable(inst)
				end
			end)
		end
	end)
end

Players.PlayerRemoving:Connect(function(player)
	lastPickupClockByPlayer[player] = nil
end)

Players.PlayerAdded:Connect(function(player)
	ensurePlayerCarryAttributes(player)
end)

for _, player in Players:GetPlayers() do
	ensurePlayerCarryAttributes(player)
end

setup()
