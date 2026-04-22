--!strict
-- Server: CollectPart.Touched -> arc to hand (shared flight).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local HamburguerPickup = require(Shared:WaitForChild("HamburguerPickup"))

local REMOTES_NAME = "HamburguerRemotes"
local PLAY_PICKUP_ANIM = "PlayPickupAnim"

local function ensureRemotes(): RemoteEvent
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

local playPickupRemote = ensureRemotes()

local function playerFromHit(hit: BasePart): Player?
	local char = hit:FindFirstAncestorOfClass("Model")
	if not char then
		return nil
	end
	return Players:GetPlayerFromCharacter(char)
end

local function setup()
	local collectPart = Workspace:WaitForChild("CollectPart", 30)
	if not collectPart or not collectPart:IsA("BasePart") then
		warn("[HamburguerPickup] Workspace.CollectPart missing or not a BasePart.")
		return
	end

	local function onTouched(hit: BasePart)
		local player = playerFromHit(hit)
		if not player then
			return
		end
		local hamburguer = Workspace:FindFirstChild("Hamburguer", true)
		if not hamburguer or not hamburguer:IsA("Model") then
			return
		end
		if hamburguer:GetAttribute("PickedUp") or hamburguer:GetAttribute("ClaimedBy") then
			return
		end
		if not hamburguer.PrimaryPart then
			warn("[HamburguerPickup] Hamburguer needs PrimaryPart.")
			return
		end
		HamburguerPickup.flyBurgerToHand(player, hamburguer, playPickupRemote, nil)
	end

	collectPart.Touched:Connect(onTouched)
end

setup()
