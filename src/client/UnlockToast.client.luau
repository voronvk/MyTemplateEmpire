--!strict

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local SHOW_TIME = 3
local POP_IN_INFO = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT_INFO = TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local WIGGLE_INFO = TweenInfo.new(0.42, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
local WIGGLE_ANGLE = 4
local ERROR_POP_IN_INFO = TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local ERROR_POP_OUT_INFO = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local ERROR_SHAKE_TIME = 0.28
local ERROR_FLASH_COLOR = Color3.fromRGB(255, 95, 95)

local activeWiggles: { [TextLabel]: Tween } = {}

local function ensureUiScale(guiObject: GuiObject): UIScale
	local uiScale = guiObject:FindFirstChildOfClass("UIScale")
	if uiScale then
		return uiScale
	end
	local created = Instance.new("UIScale")
	created.Scale = 0
	created.Parent = guiObject
	return created
end

local function playUnlockSound()
	local soundsFolder = ReplicatedStorage:FindFirstChild("Sounds")
	if not soundsFolder then
		return
	end
	local unlockSound = soundsFolder:FindFirstChild("Unlock")
	if not unlockSound or not unlockSound:IsA("Sound") then
		return
	end
	local soundClone = unlockSound:Clone()
	soundClone.Parent = playerGui
	soundClone:Play()
	soundClone.Ended:Connect(function()
		soundClone:Destroy()
	end)
end

local function playErrorSound()
	local soundsFolder = ReplicatedStorage:FindFirstChild("Sounds")
	if not soundsFolder then
		return
	end
	local errorSound = soundsFolder:FindFirstChild("Error")
	if not errorSound or not errorSound:IsA("Sound") then
		return
	end
	local soundClone = errorSound:Clone()
	soundClone.Parent = playerGui
	soundClone:Play()
	soundClone.Ended:Connect(function()
		soundClone:Destroy()
	end)
end

local function animateLabel(label: TextLabel)
	local previous = activeWiggles[label]
	if previous then
		previous:Cancel()
		activeWiggles[label] = nil
	end

	label.Visible = true
	label.Rotation = -WIGGLE_ANGLE
	local uiScale = ensureUiScale(label)
	uiScale.Scale = 0
	TweenService:Create(uiScale, POP_IN_INFO, { Scale = 1 }):Play()
	local wiggleTween = TweenService:Create(label, WIGGLE_INFO, { Rotation = WIGGLE_ANGLE })
	activeWiggles[label] = wiggleTween
	wiggleTween:Play()

	task.delay(SHOW_TIME, function()
		local runningWiggle = activeWiggles[label]
		if runningWiggle then
			runningWiggle:Cancel()
			activeWiggles[label] = nil
		end
		label.Rotation = 0

		local tween = TweenService:Create(uiScale, POP_OUT_INFO, { Scale = 0 })
		tween:Play()
		tween.Completed:Wait()
		if label.Parent then
			label.Visible = false
		end
	end)
end

local function animateErrorLabel(label: TextLabel)
	local previous = activeWiggles[label]
	if previous then
		previous:Cancel()
		activeWiggles[label] = nil
	end

	local originalColor = label.TextColor3
	label.Visible = true
	label.Rotation = 0
	label.TextColor3 = ERROR_FLASH_COLOR

	local uiScale = ensureUiScale(label)
	uiScale.Scale = 0
	TweenService:Create(uiScale, ERROR_POP_IN_INFO, { Scale = 1.08 }):Play()

	local shakeTween = TweenService:Create(label, TweenInfo.new(0.045, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, 6, true), { Rotation = 5 })
	shakeTween:Play()
	task.delay(ERROR_SHAKE_TIME, function()
		if label.Parent then
			label.Rotation = 0
		end
	end)

	task.delay(0.18, function()
		if label.Parent then
			label.TextColor3 = originalColor
		end
	end)

	task.delay(SHOW_TIME, function()
		label.Rotation = 0
		local tween = TweenService:Create(uiScale, ERROR_POP_OUT_INFO, { Scale = 0 })
		tween:Play()
		tween.Completed:Wait()
		if label.Parent then
			label.Visible = false
		end
	end)
end

local function getUnlockLabels(): (TextLabel?, TextLabel?)
	local unlockGui = playerGui:FindFirstChild("UnlockGui")
	if not unlockGui or not unlockGui:IsA("LayerCollector") then
		return nil, nil
	end
	local upper = unlockGui:FindFirstChild("UnlockLabel", true)
	local lower = unlockGui:FindFirstChild("DownUnlockLabel", true)
	if not upper or not upper:IsA("TextLabel") then
		upper = nil
	end
	if not lower or not lower:IsA("TextLabel") then
		lower = nil
	end
	return upper, lower
end

local function getErrorLabels(): (TextLabel?, TextLabel?)
	local unlockGui = playerGui:FindFirstChild("UnlockGui")
	if not unlockGui or not unlockGui:IsA("LayerCollector") then
		return nil, nil
	end
	local upper = unlockGui:FindFirstChild("ErrorLabel", true)
	local lower = unlockGui:FindFirstChild("DownErrorLabel", true)
	if not upper or not upper:IsA("TextLabel") then
		upper = nil
	end
	if not lower or not lower:IsA("TextLabel") then
		lower = nil
	end
	return upper, lower
end

local function onUnlockToast(unlockName: string)
	local upper, lower = getUnlockLabels()
	if not upper and not lower then
		return
	end

	local message = (`{unlockName} Unlocked!`)
	if upper then
		upper.Text = message
		animateLabel(upper)
	end
	if lower then
		lower.Text = message
		animateLabel(lower)
	end

	playUnlockSound()
end

local function onErrorToast(missingAmount: number)
	local upper, lower = getErrorLabels()
	if not upper and not lower then
		return
	end

	local amount = math.max(0, math.floor(missingAmount))
	local message = (`You need {amount}$ more`)
	if upper then
		upper.Text = message
		animateErrorLabel(upper)
	end
	if lower then
		lower.Text = message
		animateErrorLabel(lower)
	end

	playErrorSound()
end

local remotesFolder = ReplicatedStorage:WaitForChild("TycoonRemotes")
local showUnlockToast = remotesFolder:WaitForChild("ShowUnlockToast")
local showErrorToast = remotesFolder:WaitForChild("ShowErrorToast")

if showUnlockToast:IsA("RemoteEvent") then
	showUnlockToast.OnClientEvent:Connect(onUnlockToast)
end

if showErrorToast:IsA("RemoteEvent") then
	showErrorToast.OnClientEvent:Connect(onErrorToast)
end
