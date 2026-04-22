--!strict

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local TUTORIAL_STEP_ATTRIBUTE = "TutorialStep"
local TUTORIAL_DONE_ATTRIBUTE = "TutorialDone"
local TUTORIAL_TOTAL_STEPS_ATTRIBUTE = "TutorialTotalSteps"

local FILL_TWEEN = TweenInfo.new(0.28, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local QUEST_TEXT_BY_STEP: { [number]: string } = {
	[1] = "Buy all free basics available",
	[2] = "Pick up a burger at the grill (stand on Active)",
	[3] = "Place it on the counter",
	[4] = "Activate counter delivery",
	[5] = "Buy your first upgrade",
	[6] = "Great start! Keep expanding your burger empire.",
}

local function clamp(value: number, minValue: number, maxValue: number): number
	return math.max(minValue, math.min(value, maxValue))
end

local function updateUi()
	local tutorialGui = playerGui:FindFirstChild("TutorialGui")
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

	local completed = clamp(currentStep - 1, 0, totalSteps)
	if isDone then
		completed = totalSteps
	end
	local progressAlpha = totalSteps > 0 and (completed / totalSteps) or 0

	local questText = QUEST_TEXT_BY_STEP[currentStep] or "Follow the tutorial"
	if isDone then
		questText = QUEST_TEXT_BY_STEP[6]
	end

	if questLabel and questLabel:IsA("TextLabel") then
		questLabel.Text = questText
	end

	if progressLabel and progressLabel:IsA("TextLabel") then
		progressLabel.Text = ("Progress: %d/%d"):format(completed, totalSteps)
	end

	if filler and filler:IsA("Frame") then
		local currentYScale = filler.Size.Y.Scale
		local currentYOffset = filler.Size.Y.Offset
		local currentXOffset = filler.Size.X.Offset
		TweenService:Create(
			filler,
			FILL_TWEEN,
			{ Size = UDim2.new(progressAlpha, currentXOffset, currentYScale, currentYOffset) }
		):Play()
	end
end

player:GetAttributeChangedSignal(TUTORIAL_STEP_ATTRIBUTE):Connect(updateUi)
player:GetAttributeChangedSignal(TUTORIAL_DONE_ATTRIBUTE):Connect(updateUi)
player:GetAttributeChangedSignal(TUTORIAL_TOTAL_STEPS_ATTRIBUTE):Connect(updateUi)

playerGui.ChildAdded:Connect(function(child)
	if child.Name == "TutorialGui" then
		task.defer(updateUi)
	end
end)

updateUi()
