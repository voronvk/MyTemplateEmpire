--!strict
-- Client: animación de pickup al aviso del servidor; se detiene sin burgers en la mano o con CarryingBurgerCount <= 0.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local HamburguerPickup = require(Shared:WaitForChild("HamburguerPickup"))

local REMOTES_NAME = "HamburguerRemotes"
local PLAY_PICKUP_ANIM = "PlayPickupAnim"
local CARRYING_BURGER_COUNT_ATTR = "CarryingBurgerCount"
local ACTUAL_CARRY_ATTR = "ActualCarry"

local player = Players.LocalPlayer

local currentPickupTrack: AnimationTrack? = nil
local handConn: RBXScriptConnection? = nil

local function getRemote(): RemoteEvent
	local folder = ReplicatedStorage:WaitForChild(REMOTES_NAME)
	return folder:WaitForChild(PLAY_PICKUP_ANIM) :: RemoteEvent
end

local function stopPickupTrack(fadeTime: number?)
	local t = currentPickupTrack
	currentPickupTrack = nil
	if not t then
		return
	end
	if t.IsPlaying then
		t:Stop(fadeTime or 0.15)
	end
end

local function unbindHandWatch()
	if handConn then
		handConn:Disconnect()
		handConn = nil
	end
end

local function tryStopIfNothingCarried(character: Model)
	if HamburguerPickup.countBurgersInHand(character) > 0 then
		return
	end
	stopPickupTrack()
end

local function bindHandWatch(character: Model)
	unbindHandWatch()
	local hand = HamburguerPickup.getHand(character)
	if not hand then
		return
	end
	handConn = hand.ChildRemoved:Connect(function(child)
		if child:IsA("Model") and child.Name == "ReadyBurger" then
			tryStopIfNothingCarried(character)
		end
	end)
end

local function ensureHandWatch(character: Model)
	task.spawn(function()
		for _ = 1, 60 do
			if player.Character ~= character or not character.Parent then
				return
			end
			if HamburguerPickup.getHand(character) then
				bindHandWatch(character)
				return
			end
			task.wait(0.05)
		end
	end)
end

local function playPickupAnimation(character: Model)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	stopPickupTrack(0.05)

	local animId = HamburguerPickup.getPickupAnimationId(humanoid.RigType)
	local anim = Instance.new("Animation")
	anim.AnimationId = animId
	local ok, track = pcall(function()
		return animator:LoadAnimation(anim)
	end)
	if not ok or not track then
		warn("[HamburguerPickup] Could not load pickup animation for rig ", humanoid.RigType)
		return
	end
	currentPickupTrack = track
	track.Priority = Enum.AnimationPriority.Action
	track:Play(0.12, 1, 1)
	ensureHandWatch(character)
end

local function onCharacterAdded(character: Model)
	unbindHandWatch()
	stopPickupTrack(0)
	ensureHandWatch(character)

	character.Destroying:Connect(function()
		unbindHandWatch()
		stopPickupTrack(0.08)
	end)
end

local function main()
	if player.Character then
		onCharacterAdded(player.Character)
	end
	player.CharacterAdded:Connect(onCharacterAdded)

	player:GetAttributeChangedSignal(CARRYING_BURGER_COUNT_ATTR):Connect(function()
		local v = player:GetAttribute(CARRYING_BURGER_COUNT_ATTR)
		if typeof(v) == "number" and v <= 0 then
			stopPickupTrack()
		end
	end)
	player:GetAttributeChangedSignal(ACTUAL_CARRY_ATTR):Connect(function()
		local v = player:GetAttribute(ACTUAL_CARRY_ATTR)
		if typeof(v) == "number" and v <= 0 then
			stopPickupTrack()
		end
	end)

	local remote = getRemote()
	remote.OnClientEvent:Connect(function()
		local character = player.Character
		if not character then
			return
		end
		playPickupAnimation(character)
	end)
end

main()
