--!strict

local Players = game:GetService("Players")

local player = Players.LocalPlayer

local function applyNoSeat(character: Model)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		humanoid = character:WaitForChild("Humanoid", 5)
	end
	if not humanoid then
		return
	end

	humanoid:SetStateEnabled(Enum.HumanoidStateType.Seated, false)
	humanoid.Sit = false
end

if player.Character then
	applyNoSeat(player.Character)
end

player.CharacterAdded:Connect(applyNoSeat)
