--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local TYCOONS_FOLDER_NAME = "Tycoons"
local TYCOON_NAME = "Tycoon1"
local BUTTONS_FOLDER_NAME = "Buttons"
local FLOOR_TILES_FOLDER_NAME = "FloorTiles"
local PLACED_FOLDER_NAME = "Placed"
local INITIAL_BUTTON_NAME = "Button"
local TYCOON_TEMPLATES_FOLDER_NAME = "TycoonTemplates"
local UNLOCK_TEMPLATES_FOLDER_NAME = "UnlockTemplates"

local PURCHASED_ATTRIBUTE = "Purchased"
local COST_ATTRIBUTE = "Cost"
local UNLOCKS_ATTRIBUTE = "Unlocks"
local LABEL_ATTRIBUTE = "Label"
local APPEAR_TWEEN_INFO = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local HIDE_TWEEN_INFO = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FAILED_TOUCH_COOLDOWN_SEC = 0.5
local MARK_NAME = "Mark"
local MARK_VISIBLE_TRANSPARENCY = 0.5
local ACTIVE_NAME = "Active"
local ACTIVE_VISIBLE_TRANSPARENCY = 1
local SEAT_VISIBLE_TRANSPARENCY = 1
local TOUCH_NAME = "Touch"
local TOUCH_VISIBLE_TRANSPARENCY = 1

local buttonBusy: { [Instance]: boolean } = {}
local unlockToastRemote: RemoteEvent? = nil
local errorToastRemote: RemoteEvent? = nil
local connectButton: (tycoon: Instance, button: Instance) -> ()
local lastFailedTouchByPlayerAndButton: { [number]: { [string]: number } } = {}
local seatGuardConnections: { [Seat]: RBXScriptConnection } = {}
local playerSeatBlockConnections: { [Player]: RBXScriptConnection } = {}

local function ensureUnlockToastRemote(): RemoteEvent
	local remotesFolder = ReplicatedStorage:FindFirstChild("TycoonRemotes")
	if not remotesFolder then
		remotesFolder = Instance.new("Folder")
		remotesFolder.Name = "TycoonRemotes"
		remotesFolder.Parent = ReplicatedStorage
	end

	local remote = remotesFolder:FindFirstChild("ShowUnlockToast")
	if remote and remote:IsA("RemoteEvent") then
		return remote
	end

	local created = Instance.new("RemoteEvent")
	created.Name = "ShowUnlockToast"
	created.Parent = remotesFolder
	return created
end

local function ensureErrorToastRemote(): RemoteEvent
	local remotesFolder = ReplicatedStorage:FindFirstChild("TycoonRemotes")
	if not remotesFolder then
		remotesFolder = Instance.new("Folder")
		remotesFolder.Name = "TycoonRemotes"
		remotesFolder.Parent = ReplicatedStorage
	end

	local remote = remotesFolder:FindFirstChild("ShowErrorToast")
	if remote and remote:IsA("RemoteEvent") then
		return remote
	end

	local created = Instance.new("RemoteEvent")
	created.Name = "ShowErrorToast"
	created.Parent = remotesFolder
	return created
end

local function trim(text: string): string
	return text:match("^%s*(.-)%s*$") or text
end

local function splitUnlocks(raw: string): { string }
	local out = {}
	for token in string.gmatch(raw, "([^,]+)") do
		local cleaned = trim(token)
		if cleaned ~= "" then
			table.insert(out, cleaned)
		end
	end
	return out
end

local function getNumericAttributeFromButton(button: Instance, attributeName: string): number?
	local direct = button:GetAttribute(attributeName)
	if typeof(direct) == "number" then
		return direct
	end

	if button:IsA("Model") then
		if button.PrimaryPart then
			local primaryAttr = button.PrimaryPart:GetAttribute(attributeName)
			if typeof(primaryAttr) == "number" then
				return primaryAttr
			end
		end

		for _, descendant in button:GetDescendants() do
			if descendant:IsA("BasePart") then
				local attr = descendant:GetAttribute(attributeName)
				if typeof(attr) == "number" then
					return attr
				end
			end
		end
	end

	return nil
end

local function getPlayerFromHit(hit: BasePart): Player?
	local character = hit:FindFirstAncestorOfClass("Model")
	if not character then
		return nil
	end
	return Players:GetPlayerFromCharacter(character)
end

local function getCashValue(player: Player): NumberValue | IntValue | nil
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

local function connectSeatGuard(seat: Seat)
	if seatGuardConnections[seat] then
		return
	end

	seatGuardConnections[seat] = seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		local occupant = seat.Occupant
		if not occupant then
			return
		end
		local character = occupant.Parent
		if not character then
			return
		end
		local player = Players:GetPlayerFromCharacter(character)
		if player then
			occupant.Sit = false
		end
	end)
end

local function bindPlayerSeatBlock(player: Player, tycoon: Instance)
	if playerSeatBlockConnections[player] then
		playerSeatBlockConnections[player]:Disconnect()
		playerSeatBlockConnections[player] = nil
	end

	local function hookCharacter(character: Model)
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if not humanoid then
			humanoid = character:WaitForChild("Humanoid", 5)
		end
		if not humanoid then
			return
		end

		if playerSeatBlockConnections[player] then
			playerSeatBlockConnections[player]:Disconnect()
			playerSeatBlockConnections[player] = nil
		end

		playerSeatBlockConnections[player] = humanoid.Seated:Connect(function(isSeated, seatPart)
			if not isSeated then
				return
			end
			if not seatPart or not seatPart:IsA("Seat") then
				return
			end
			if not seatPart:IsDescendantOf(tycoon) then
				return
			end

			-- Hard block for players: stand up immediately.
			humanoid.Sit = false
			humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
		end)
	end

	if player.Character then
		hookCharacter(player.Character)
	end
	player.CharacterAdded:Connect(hookCharacter)
end

local function setBasePartActive(part: BasePart, enabled: boolean)
	local isActivePart = part:IsA("Part") and part.Name == ACTIVE_NAME
	local isTouchPart = part:IsA("Part") and part.Name == TOUCH_NAME
	part.CanCollide = enabled and not isActivePart and not isTouchPart
	part.CanTouch = enabled
	part.CanQuery = enabled

	if enabled then
		part.Transparency = 1
		local targetTransparency = 0
		if part:IsA("UnionOperation") and part.Name == MARK_NAME then
			targetTransparency = MARK_VISIBLE_TRANSPARENCY
		elseif part:IsA("Part") and part.Name == ACTIVE_NAME then
			targetTransparency = ACTIVE_VISIBLE_TRANSPARENCY
		elseif part:IsA("Part") and part.Name == TOUCH_NAME then
			targetTransparency = TOUCH_VISIBLE_TRANSPARENCY
		elseif part:IsA("Seat") then
			targetTransparency = SEAT_VISIBLE_TRANSPARENCY
			connectSeatGuard(part)
		end
		local partTween = TweenService:Create(part, APPEAR_TWEEN_INFO, { Transparency = targetTransparency })
		partTween:Play()
	else
		part.Transparency = 1
	end

	for _, child in part:GetChildren() do
		if child:IsA("Texture") or child:IsA("Decal") then
			if enabled then
				child.Transparency = 1
				local textureTween = TweenService:Create(child, APPEAR_TWEEN_INFO, { Transparency = 0.85 })
				textureTween:Play()
			else
				child.Transparency = 1
			end
		end
	end
end

local function spawnModelWithTween(model: Model, targetCFrame: CFrame?)
	if targetCFrame then
		model:PivotTo(targetCFrame)
	end

	for _, descendant in model:GetDescendants() do
		if descendant:IsA("BasePart") then
			descendant.CanCollide = false
			descendant.CanTouch = false
			descendant.CanQuery = false
			descendant.Transparency = 1

			local targetTransparency = 0
			if descendant:IsA("UnionOperation") and descendant.Name == MARK_NAME then
				targetTransparency = MARK_VISIBLE_TRANSPARENCY
			elseif descendant:IsA("Part") and descendant.Name == ACTIVE_NAME then
				targetTransparency = ACTIVE_VISIBLE_TRANSPARENCY
			elseif descendant:IsA("Part") and descendant.Name == TOUCH_NAME then
				targetTransparency = TOUCH_VISIBLE_TRANSPARENCY
			elseif descendant:IsA("Seat") then
				targetTransparency = SEAT_VISIBLE_TRANSPARENCY
				connectSeatGuard(descendant)
			end
			TweenService:Create(descendant, APPEAR_TWEEN_INFO, { Transparency = targetTransparency }):Play()

			for _, child in descendant:GetChildren() do
				if child:IsA("Texture") or child:IsA("Decal") then
					child.Transparency = 1
					TweenService:Create(child, APPEAR_TWEEN_INFO, { Transparency = 0.85 }):Play()
				end
			end
		end
	end

	task.delay(APPEAR_TWEEN_INFO.Time, function()
		if not model.Parent then
			return
		end
		for _, descendant in model:GetDescendants() do
			if descendant:IsA("BasePart") then
				local isActivePart = descendant:IsA("Part") and descendant.Name == ACTIVE_NAME
				local isTouchPart = descendant:IsA("Part") and descendant.Name == TOUCH_NAME
				descendant.CanCollide = not isActivePart and not isTouchPart
				descendant.CanTouch = true
				descendant.CanQuery = true
			end
		end
	end)
end

local function tweenGuiTransparencyToOne(guiRoot: Instance)
	local tweened = false

	local function tweenInstance(instance: Instance)
		if instance:IsA("TextLabel") or instance:IsA("TextButton") or instance:IsA("TextBox") then
			TweenService:Create(instance, HIDE_TWEEN_INFO, {
				BackgroundTransparency = 1,
				TextTransparency = 1,
				TextStrokeTransparency = 1,
			}):Play()
			tweened = true
			return
		end

		if instance:IsA("ImageLabel") or instance:IsA("ImageButton") then
			TweenService:Create(instance, HIDE_TWEEN_INFO, {
				BackgroundTransparency = 1,
				ImageTransparency = 1,
			}):Play()
			tweened = true
			return
		end

		if instance:IsA("Frame") or instance:IsA("ScrollingFrame") or instance:IsA("ViewportFrame") then
			TweenService:Create(instance, HIDE_TWEEN_INFO, {
				BackgroundTransparency = 1,
			}):Play()
			tweened = true
			return
		end

		if instance:IsA("UIStroke") then
			TweenService:Create(instance, HIDE_TWEEN_INFO, {
				Transparency = 1,
			}):Play()
			tweened = true
			return
		end

		if instance:IsA("BillboardGui") then
			TweenService:Create(instance, HIDE_TWEEN_INFO, {
				StudsOffsetWorldSpace = instance.StudsOffsetWorldSpace + Vector3.new(0, 0.2, 0),
			}):Play()
		end
	end

	tweenInstance(guiRoot)
	for _, descendant in guiRoot:GetDescendants() do
		tweenInstance(descendant)
	end

	if guiRoot:IsA("LayerCollector") then
		if tweened then
			task.delay(HIDE_TWEEN_INFO.Time + 0.05, function()
				if guiRoot.Parent then
					guiRoot.Enabled = false
				end
			end)
		else
			guiRoot.Enabled = false
		end
	end
end

local function setInstanceActive(target: Instance, enabled: boolean)
	if target:IsA("BasePart") then
		setBasePartActive(target, enabled)
		return
	end

	if target:IsA("Model") then
		if enabled then
			spawnModelWithTween(target)
			return
		end
		for _, descendant in target:GetDescendants() do
			if descendant:IsA("BasePart") then
				setBasePartActive(descendant, enabled)
			end
		end
		return
	end

	if target:IsA("GuiObject") then
		target.Visible = enabled
		return
	end

	if target:IsA("ScreenGui") or target:IsA("BillboardGui") then
		target.Enabled = enabled
	end
end

local function ensurePlacedFolder(tycoon: Instance): Folder
	local existing = tycoon:FindFirstChild(PLACED_FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		return existing
	end

	local created = Instance.new("Folder")
	created.Name = PLACED_FOLDER_NAME
	created.Parent = tycoon
	return created
end

local function findTemplateInFloorTiles(tycoon: Instance, targetName: string): Instance?
	local floorTiles = tycoon:FindFirstChild(FLOOR_TILES_FOLDER_NAME)
	if not floorTiles then
		return nil
	end

	for _, descendant in floorTiles:GetDescendants() do
		if descendant.Name == targetName and (descendant:IsA("BasePart") or descendant:IsA("Model")) then
			return descendant
		end
	end

	return nil
end

local function spawnClonedUnlock(tycoon: Instance, template: Instance): boolean
	local placed = ensurePlacedFolder(tycoon)
	if placed:FindFirstChild(template.Name) then
		return false
	end

	local clone = template:Clone()
	clone.Parent = placed

	if clone:IsA("Model") then
		spawnModelWithTween(clone)
	elseif clone:IsA("BasePart") then
		setBasePartActive(clone, true)
	end

	return true
end

local function getTycoonTemplateFromServerStorage(): Instance?
	local templatesFolder = ServerStorage:FindFirstChild(TYCOON_TEMPLATES_FOLDER_NAME)
	if templatesFolder and templatesFolder:IsA("Folder") then
		local template = templatesFolder:FindFirstChild(TYCOON_NAME)
		if template then
			return template
		end
	end

	return ServerStorage:FindFirstChild(TYCOON_NAME, true)
end

local function findUnlockTemplateInServerStorage(targetName: string): Instance?
	local tycoonTemplate = getTycoonTemplateFromServerStorage()
	if not tycoonTemplate then
		return nil
	end

	local unlockTemplates = tycoonTemplate:FindFirstChild(UNLOCK_TEMPLATES_FOLDER_NAME)
	if unlockTemplates then
		local exact = unlockTemplates:FindFirstChild(targetName, true)
		if exact and (exact:IsA("BasePart") or exact:IsA("Model")) then
			return exact
		end
	end

	local anywhere = tycoonTemplate:FindFirstChild(targetName, true)
	if anywhere and (anywhere:IsA("BasePart") or anywhere:IsA("Model")) then
		return anywhere
	end

	return nil
end

local function getUnlockDestinationFolder(tycoon: Instance, template: Instance): Instance
	local destinationAttr = template:GetAttribute("DestinationFolder")
	if typeof(destinationAttr) == "string" and destinationAttr ~= "" then
		local existing = tycoon:FindFirstChild(destinationAttr)
		if existing then
			return existing
		end
		local created = Instance.new("Folder")
		created.Name = destinationAttr
		created.Parent = tycoon
		return created
	end

	local lowerName = string.lower(template.Name)
	if string.sub(lowerName, 1, 6) == "button" then
		local buttonsFolder = tycoon:FindFirstChild(BUTTONS_FOLDER_NAME)
		if buttonsFolder then
			return buttonsFolder
		end
	end

	return ensurePlacedFolder(tycoon)
end

local function cloneUnlockFromServerStorage(tycoon: Instance, targetName: string): boolean
	local template = findUnlockTemplateInServerStorage(targetName)
	if not template then
		return false
	end

	local destination = getUnlockDestinationFolder(tycoon, template)
	if destination:FindFirstChild(template.Name) then
		return true
	end

	local clone = template:Clone()
	clone.Parent = destination

	if clone:IsA("Model") then
		spawnModelWithTween(clone, template:GetPivot())
	elseif clone:IsA("BasePart") then
		clone.CFrame = template.CFrame
		setBasePartActive(clone, true)
	end

	if destination.Name == BUTTONS_FOLDER_NAME then
		connectButton(tycoon, clone)
	end

	return true
end

local function forceShowButtonInstance(button: Instance)
	if button:IsA("BasePart") then
		setBasePartActive(button, true)
		return
	end
	if button:IsA("Model") then
		spawnModelWithTween(button)
	end
end

local function findInitialButtonTemplate(tycoon: Instance, buttonsFolder: Instance): Instance?
	local floorTiles = tycoon:FindFirstChild(FLOOR_TILES_FOLDER_NAME)
	if floorTiles then
		local floorTemplate = floorTiles:FindFirstChild(INITIAL_BUTTON_NAME, true)
		if floorTemplate and (floorTemplate:IsA("BasePart") or floorTemplate:IsA("Model")) then
			return floorTemplate
		end

		-- Fallback: first valid object in FloorTiles.
		for _, descendant in floorTiles:GetDescendants() do
			if descendant:IsA("BasePart") or descendant:IsA("Model") then
				return descendant
			end
		end
	end

	for _, descendant in tycoon:GetDescendants() do
		if descendant.Name == INITIAL_BUTTON_NAME and (descendant:IsA("BasePart") or descendant:IsA("Model")) then
			if descendant:IsDescendantOf(buttonsFolder) then
				continue
			end
			local placedFolder = tycoon:FindFirstChild(PLACED_FOLDER_NAME)
			if placedFolder and descendant:IsDescendantOf(placedFolder) then
				continue
			end
			return descendant
		end
	end

	return nil
end

local function ensureInitialButton(tycoon: Instance, buttonsFolder: Instance)
	local existingInButtons = buttonsFolder:FindFirstChild(INITIAL_BUTTON_NAME)
	if existingInButtons then
		forceShowButtonInstance(existingInButtons)
		return
	end

	local template = findInitialButtonTemplate(tycoon, buttonsFolder)
	if not template then
		local floorTiles = tycoon:FindFirstChild(FLOOR_TILES_FOLDER_NAME)
		if not floorTiles then
			warn(("[TycoonButtons] Initial button missing: '%s' not found and folder '%s' does not exist in %s"):format(INITIAL_BUTTON_NAME, FLOOR_TILES_FOLDER_NAME, tycoon:GetFullName()))
		else
			warn(("[TycoonButtons] Initial button missing: no BasePart/Model found in '%s'"):format(floorTiles:GetFullName()))
		end
		return
	end

	if not (template:IsA("BasePart") or template:IsA("Model")) then
		warn(("[TycoonButtons] Initial button template '%s' is not BasePart/Model."):format(template:GetFullName()))
		return
	end

	-- Avoid cloning from inside the Buttons folder itself.
	if template:IsDescendantOf(buttonsFolder) then
		return
	end

	local clone = template:Clone()
	clone.Name = INITIAL_BUTTON_NAME
	clone.Parent = buttonsFolder

	if clone:IsA("Model") then
		spawnModelWithTween(clone)
	elseif clone:IsA("BasePart") then
		setBasePartActive(clone, true)
	end
end

local function hidePurchasedButton(buttonPart: BasePart)
	buttonPart:SetAttribute(PURCHASED_ATTRIBUTE, true)
	buttonPart.Transparency = 1
	buttonPart.CanCollide = false
	buttonPart.CanTouch = false
	buttonPart.CanQuery = false
end

local function hidePurchasedButtonInstance(button: Instance)
	button:SetAttribute(PURCHASED_ATTRIBUTE, true)
	if button:IsA("BasePart") then
		hidePurchasedButton(button)
		local billboard = button:FindFirstChildWhichIsA("BillboardGui")
		if billboard then
			tweenGuiTransparencyToOne(billboard)
		end
		return
	end
	if button:IsA("Model") then
		for _, descendant in button:GetDescendants() do
			if descendant:IsA("BasePart") then
				hidePurchasedButton(descendant)
			end
		end
		for _, descendant in button:GetDescendants() do
			if descendant:IsA("BillboardGui") then
				tweenGuiTransparencyToOne(descendant)
			end
		end
	end
end

local function unlockTargets(tycoon: Instance, rawUnlocks: string)
	for _, targetName in splitUnlocks(rawUnlocks) do
		if cloneUnlockFromServerStorage(tycoon, targetName) then
			continue
		end

		local template = findTemplateInFloorTiles(tycoon, targetName)
		if template then
			spawnClonedUnlock(tycoon, template)
			continue
		end

		local foundAny = false
		for _, descendant in tycoon:GetDescendants() do
			if descendant.Name == targetName then
				setInstanceActive(descendant, true)
				foundAny = true
			end
		end
		if not foundAny then
			warn(("[TycoonButtons] Unlock target '%s' not found in %s"):format(targetName, tycoon:GetFullName()))
		end
	end
end

local function tryPurchaseButton(player: Player, tycoon: Instance, button: Instance)
	if button:GetAttribute(PURCHASED_ATTRIBUTE) == true then
		return
	end

	if buttonBusy[button] then
		return
	end
	buttonBusy[button] = true

	local now = os.clock()
	local perPlayer = lastFailedTouchByPlayerAndButton[player.UserId]
	if not perPlayer then
		perPlayer = {}
		lastFailedTouchByPlayerAndButton[player.UserId] = perPlayer
	end
	local buttonKey = button:GetFullName()
	local previousFailedTouch = perPlayer[buttonKey]
	if previousFailedTouch and (now - previousFailedTouch) < FAILED_TOUCH_COOLDOWN_SEC then
		buttonBusy[button] = nil
		return
	end

	local cost = getNumericAttributeFromButton(button, COST_ATTRIBUTE)
	if not cost then
		warn(("[TycoonButtons] '%s' has no numeric Cost attribute; purchase blocked."):format(button:GetFullName()))
		perPlayer[buttonKey] = now
		buttonBusy[button] = nil
		return
	end

	local cash = getCashValue(player)
	if not cash then
		warn(("[TycoonButtons] %s has no leaderstats.Cash."):format(player.Name))
		perPlayer[buttonKey] = now
		buttonBusy[button] = nil
		return
	end

	if cash.Value < cost then
		local missing = math.max(0, math.ceil(cost - cash.Value))
		if errorToastRemote then
			errorToastRemote:FireClient(player, missing)
		end
		perPlayer[buttonKey] = now
		buttonBusy[button] = nil
		return
	end

	cash.Value -= cost
	hidePurchasedButtonInstance(button)

	local unlocksAttr = button:GetAttribute(UNLOCKS_ATTRIBUTE)
	if typeof(unlocksAttr) == "string" and unlocksAttr ~= "" then
		unlockTargets(tycoon, unlocksAttr)
	end

	local labelAttr = button:GetAttribute(LABEL_ATTRIBUTE)
	local unlockLabel = typeof(labelAttr) == "string" and labelAttr or button.Name
	if unlockToastRemote then
		unlockToastRemote:FireClient(player, unlockLabel)
	end

	perPlayer[buttonKey] = nil
	buttonBusy[button] = nil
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

connectButton = function(tycoon: Instance, button: Instance)
	local touchPart = getButtonTouchPart(button)
	if not touchPart then
		warn(("[TycoonButtons] Button '%s' has no touchable BasePart."):format(button:GetFullName()))
		return
	end
	touchPart.Touched:Connect(function(hit)
		local player = getPlayerFromHit(hit)
		if not player then
			return
		end
		tryPurchaseButton(player, tycoon, button)
	end)
end

local function getOrSpawnTycoonFromServerStorage(tycoonsFolder: Instance): Instance?
	local existing = tycoonsFolder:FindFirstChild(TYCOON_NAME)
	if existing then
		return existing
	end

	local templatesFolder = ServerStorage:FindFirstChild(TYCOON_TEMPLATES_FOLDER_NAME)
	if templatesFolder and templatesFolder:IsA("Folder") then
		local templateFromFolder = templatesFolder:FindFirstChild(TYCOON_NAME)
		if templateFromFolder then
			local clone = templateFromFolder:Clone()
			clone.Parent = tycoonsFolder
			return clone
		end
	end

	local templateAny = ServerStorage:FindFirstChild(TYCOON_NAME, true)
	if templateAny then
		local clone = templateAny:Clone()
		clone.Parent = tycoonsFolder
		return clone
	end

	warn(("[TycoonButtons] '%s' not found in Workspace.%s and no template found in ServerStorage."):format(TYCOON_NAME, TYCOONS_FOLDER_NAME))
	return nil
end

local function prepareTycoonRuntimeState(tycoon: Instance)
	-- Remove runtime copy of unlock templates so players never see them in Workspace.
	local unlockTemplates = tycoon:FindFirstChild(UNLOCK_TEMPLATES_FOLDER_NAME)
	if unlockTemplates then
		unlockTemplates:Destroy()
	end

	-- Keep only the initial button in Buttons; everything else must be unlocked by cloning.
	local buttonsFolder = tycoon:FindFirstChild(BUTTONS_FOLDER_NAME)
	if buttonsFolder and buttonsFolder:IsA("Folder") then
		for _, child in buttonsFolder:GetChildren() do
			if child.Name ~= INITIAL_BUTTON_NAME then
				child:Destroy()
			end
		end
	end

	-- Clear already placed unlocked content on fresh spawn.
	local placedFolder = tycoon:FindFirstChild(PLACED_FOLDER_NAME)
	if placedFolder and placedFolder:IsA("Folder") then
		placedFolder:ClearAllChildren()
	end
end

local function setup()
	unlockToastRemote = ensureUnlockToastRemote()
	errorToastRemote = ensureErrorToastRemote()

	local tycoonsFolder = Workspace:WaitForChild(TYCOONS_FOLDER_NAME, 30)
	if not tycoonsFolder then
		warn("[TycoonButtons] Workspace.Tycoons not found.")
		return
	end

	local tycoon = tycoonsFolder:FindFirstChild(TYCOON_NAME)
	if not tycoon then
		tycoon = getOrSpawnTycoonFromServerStorage(tycoonsFolder)
	end
	if not tycoon then
		warn("[TycoonButtons] Tycoon1 not found.")
		return
	end

	prepareTycoonRuntimeState(tycoon)

	local buttonsFolder = tycoon:WaitForChild(BUTTONS_FOLDER_NAME, 30)
	if not buttonsFolder then
		warn("[TycoonButtons] Tycoon1.Buttons not found.")
		return
	end

	ensureInitialButton(tycoon, buttonsFolder)

	for _, child in buttonsFolder:GetChildren() do
		if child:IsA("BasePart") or child:IsA("Model") then
			connectButton(tycoon, child)
		end
	end

	for _, descendant in tycoon:GetDescendants() do
		if descendant:IsA("Seat") then
			connectSeatGuard(descendant)
		end
	end

	for _, player in Players:GetPlayers() do
		bindPlayerSeatBlock(player, tycoon)
	end
	Players.PlayerAdded:Connect(function(player)
		bindPlayerSeatBlock(player, tycoon)
	end)
end

setup()
