--!strict
-- Pickup: arco a la mano (TweenService + Bézier + acercamiento suave). R15/R6.

local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local HamburguerPickup = {}

local busyPlayers: { [Player]: boolean } = {}

HamburguerPickup.PICKUP_ANIM_ID_R15 = "rbxassetid://133420134871230"
HamburguerPickup.PICKUP_ANIM_ID_R6 = "rbxassetid://138137737720610"

HamburguerPickup.ARC_DURATION_SEC = 0.82
-- Arco cúbico en el plano parrilla–mano (solo cuerda + Y: no rodea el torso).
HamburguerPickup.ARC_HEIGHT_MIN = 3.1
HamburguerPickup.ARC_HEIGHT_DIST_SCALE = 0.44
HamburguerPickup.ARC_LIFT_MAX_EXTRA = 2.85
-- Puntos de control a lo largo de la cuerda (0..1) y fracción de elevación en cada uno (curva hacia la mano).
HamburguerPickup.CUBIC_CP1_T = 0.24
HamburguerPickup.CUBIC_CP1_LIFT_FRAC = 1.0
HamburguerPickup.CUBIC_CP2_T = 0.76
HamburguerPickup.CUBIC_CP2_LIFT_FRAC = 0.34

-- Fase 1: 0..BEZIER_PHASE_END sigue la cúbica (t 0→1). Fase 2: acercamiento suave a la mano en vivo.
local BEZIER_PHASE_END = 0.9

HamburguerPickup.HAND_STACK_STEP_Y = 0.38
HamburguerPickup.HAND_STACK_RIGHT = 0.2
-- Desplazamiento horizontal a lo largo del frente del personaje (+ = hacia donde mira).
HamburguerPickup.HAND_STACK_FORWARD = -0.08

function HamburguerPickup.getPickupAnimationId(rigType: Enum.HumanoidRigType): string
	if rigType == Enum.HumanoidRigType.R6 then
		return HamburguerPickup.PICKUP_ANIM_ID_R6
	end
	return HamburguerPickup.PICKUP_ANIM_ID_R15
end

function HamburguerPickup.getHand(character: Model): BasePart?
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

function HamburguerPickup.quadraticBezier(p0: Vector3, p1: Vector3, p2: Vector3, t: number): Vector3
	t = math.clamp(t, 0, 1)
	local u = 1 - t
	return (u * u) * p0 + 2 * u * t * p1 + (t * t) * p2
end

local function cubicBezier(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: number): Vector3
	t = math.clamp(t, 0, 1)
	local u = 1 - t
	return (u * u * u) * p0 + 3 * (u * u) * t * p1 + 3 * u * (t * t) * p2 + (t * t * t) * p3
end

local function cubicBezierDerivative(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: number): Vector3
	t = math.clamp(t, 0, 1)
	local u = 1 - t
	return 3 * (u * u) * (p1 - p0) + 6 * u * t * (p2 - p1) + 3 * (t * t) * (p3 - p2)
end

local function smootherstep(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * t * (t * (t * 6 - 15) + 10)
end

local function flightCFrameAt(pos: Vector3, tangent: Vector3): CFrame
	local t = tangent.Unit
	local up = Vector3.yAxis
	if math.abs(t:Dot(up)) > 0.88 then
		up = Vector3.zAxis
		if math.abs(t:Dot(up)) > 0.88 then
			up = Vector3.xAxis
		end
	end
	return CFrame.lookAt(pos, pos + t, up)
end

-- Puntos de control cúbicos coplanares (cuerda + eje Y): subida amplia y caída suave hacia la mano.
function HamburguerPickup.buildCubicArcControls(p0: Vector3, p3: Vector3): (Vector3, Vector3)
	local chord = p3 - p0
	local dist = chord.Magnitude
	if dist < 1e-4 then
		local bump = Vector3.new(0, HamburguerPickup.ARC_HEIGHT_MIN, 0)
		return p0 + bump * 0.35, p3 + bump * 0.12
	end
	local lift = math.max(HamburguerPickup.ARC_HEIGHT_MIN, dist * HamburguerPickup.ARC_HEIGHT_DIST_SCALE)
	lift = math.min(lift, dist * 0.52 + HamburguerPickup.ARC_LIFT_MAX_EXTRA)
	local y1 = lift * HamburguerPickup.CUBIC_CP1_LIFT_FRAC
	local y2 = lift * HamburguerPickup.CUBIC_CP2_LIFT_FRAC
	local p1 = p0 + chord * HamburguerPickup.CUBIC_CP1_T + Vector3.new(0, y1, 0)
	local p2 = p0 + chord * HamburguerPickup.CUBIC_CP2_T + Vector3.new(0, y2, 0)
	return p1, p2
end

local function setFlightMode(model: Model, enabled: boolean)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = enabled
			d.CanCollide = false
			d.CanQuery = false
			if enabled then
				d.AssemblyLinearVelocity = Vector3.zero
				d.AssemblyAngularVelocity = Vector3.zero
			end
		end
	end
end

local function countReadyBurgersOnHand(hand: BasePart): number
	local n = 0
	for _, c in hand:GetChildren() do
		if c:IsA("Model") and c.Name == "ReadyBurger" then
			n += 1
		end
	end
	return n
end

function HamburguerPickup.countBurgersInHand(character: Model): number
	local hand = HamburguerPickup.getHand(character)
	if not hand then
		return 0
	end
	return countReadyBurgersOnHand(hand)
end

-- Base horizontal estable (derecha / frente) desde el HRP; evita torcer la pila cuando la mano se acerca al torso.
local function stackHorizontalBasis(character: Model?, hand: BasePart): (Vector3, Vector3)
	local worldUp = Vector3.yAxis
	local flatLook = Vector3.zero
	local hrp = character and character:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		local lk = hrp.CFrame.LookVector
		flatLook = Vector3.new(lk.X, 0, lk.Z)
	end
	if flatLook.Magnitude < 1e-3 then
		local lk = hand.CFrame.LookVector
		flatLook = Vector3.new(lk.X, 0, lk.Z)
	end
	if flatLook.Magnitude < 1e-3 then
		flatLook = Vector3.new(0, 0, -1)
	else
		flatLook = flatLook.Unit
	end
	local right = flatLook:Cross(worldUp)
	if right.Magnitude < 1e-3 then
		right = Vector3.new(1, 0, 0)
	else
		right = right.Unit
	end
	return right, flatLook
end

local function computeStackWorldCFrame(hand: BasePart): CFrame
	local character = hand:FindFirstAncestorOfClass("Model")
	local worldUp = Vector3.yAxis
	local right, forward = stackHorizontalBasis(character, hand)

	local stackIndex = countReadyBurgersOnHand(hand)
	local lateral = right * HamburguerPickup.HAND_STACK_RIGHT + forward * HamburguerPickup.HAND_STACK_FORWARD
	local height = worldUp * (HamburguerPickup.HAND_STACK_STEP_Y * stackIndex)
	local pos = hand.Position + lateral + height

	return CFrame.lookAt(pos, pos + forward, worldUp)
end

local function finishAttach(hamburguer: Model, hand: BasePart)
	local root = hamburguer.PrimaryPart
	if not root then
		return
	end

	setFlightMode(hamburguer, false)
	root.CanCollide = false

	local targetCF = computeStackWorldCFrame(hand)
	hamburguer.Parent = hand
	hamburguer:PivotTo(targetCF)

	local weld = Instance.new("WeldConstraint")
	weld.Part0 = hand
	weld.Part1 = root
	weld.Parent = root

	hamburguer:SetAttribute("PickedUp", true)
end

function HamburguerPickup.flyBurgerToHand(
	player: Player,
	hamburguer: Model,
	playPickupRemote: RemoteEvent?,
	onComplete: (() -> ())?
): boolean
	if busyPlayers[player] then
		return false
	end
	local character = player.Character
	if not character then
		return false
	end
	local hand = HamburguerPickup.getHand(character)
	if not hand then
		return false
	end
	if not hamburguer.PrimaryPart then
		return false
	end

	busyPlayers[player] = true
	hamburguer:SetAttribute("ClaimedBy", player.UserId)

	setFlightMode(hamburguer, true)
	-- Un frame de simulación: anclaje estable y mano lista (evita fallos en la 1ª burger).
	RunService.Heartbeat:Wait()
	hand = HamburguerPickup.getHand(character) or hand
	local arc = {
		p0 = hamburguer:GetPivot().Position,
		p3 = hand.Position,
	}
	local cp1, cp2 = HamburguerPickup.buildCubicArcControls(arc.p0, arc.p3)
	arc.p1 = cp1
	arc.p2 = cp2

	if playPickupRemote then
		playPickupRemote:FireClient(player)
	end

	local alphaObj = Instance.new("NumberValue")
	alphaObj.Name = "_PickupArcAlpha"
	alphaObj.Value = 0
	alphaObj.Parent = hamburguer

	local startHand = hand
	local conn: RBXScriptConnection? = nil
	local completedConn: RBXScriptConnection? = nil
	local mainTween: Tween? = nil
	local cleaned = false

	local function disconnectAlphaFollow()
		if conn then
			conn:Disconnect()
			conn = nil
		end
	end

	local function disconnectTweenCallbacks()
		if completedConn then
			completedConn:Disconnect()
			completedConn = nil
		end
	end

	local function destroyAlphaDriver()
		if alphaObj.Parent then
			alphaObj:Destroy()
		end
	end

	local function cleanupFlight(success: boolean)
		if cleaned then
			return
		end
		cleaned = true
		disconnectAlphaFollow()
		disconnectTweenCallbacks()
		if mainTween then
			if mainTween.PlaybackState == Enum.PlaybackState.Playing then
				mainTween:Cancel()
			end
			mainTween = nil
		end
		destroyAlphaDriver()
		busyPlayers[player] = nil
		if not success then
			hamburguer:SetAttribute("ClaimedBy", nil)
			setFlightMode(hamburguer, false)
		end
	end

	local function sampleFlight(alphaRaw: number): (Vector3, Vector3)
		local alpha = math.clamp(alphaRaw, 0, 1)
		local h = HamburguerPickup.getHand(character) or startHand
		local handPos = h.Position

		local pos: Vector3
		local tan: Vector3

		if alpha <= BEZIER_PHASE_END then
			local u = if BEZIER_PHASE_END > 1e-4 then alpha / BEZIER_PHASE_END else 1
			u = math.clamp(u, 0, 1)
			pos = cubicBezier(arc.p0, arc.p1, arc.p2, arc.p3, u)
			tan = cubicBezierDerivative(arc.p0, arc.p1, arc.p2, arc.p3, u)
			if tan.Magnitude < 1e-5 then
				tan = arc.p3 - arc.p0
			end
		else
			local endCurve = cubicBezier(arc.p0, arc.p1, arc.p2, arc.p3, 1)
			local w = (alpha - BEZIER_PHASE_END) / math.max(1e-4, 1 - BEZIER_PHASE_END)
			w = smootherstep(w)
			pos = endCurve:Lerp(handPos, w)
			tan = handPos - pos
			if tan.Magnitude < 1e-5 then
				tan = handPos - arc.p0
			end
		end

		if tan.Magnitude < 1e-5 then
			tan = Vector3.new(0, 1, 0)
		end
		return pos, tan.Unit
	end

	-- Primer frame exacto en p0 (evita salto inicial).
	do
		local t0 = cubicBezierDerivative(arc.p0, arc.p1, arc.p2, arc.p3, 0)
		if t0.Magnitude < 1e-5 then
			t0 = arc.p3 - arc.p0
		end
		hamburguer:PivotTo(flightCFrameAt(arc.p0, t0.Unit))
	end

	conn = alphaObj:GetPropertyChangedSignal("Value"):Connect(function()
		if not hamburguer.Parent then
			cleanupFlight(false)
			return
		end
		if not character.Parent then
			cleanupFlight(false)
			return
		end

		local alpha = alphaObj.Value
		local pos, tan = sampleFlight(alpha)
		hamburguer:PivotTo(flightCFrameAt(pos, tan))
	end)

	local tweenInfo = TweenInfo.new(
		HamburguerPickup.ARC_DURATION_SEC,
		Enum.EasingStyle.Sine,
		Enum.EasingDirection.InOut
	)
	mainTween = TweenService:Create(alphaObj, tweenInfo, { Value = 1 })

	completedConn = mainTween.Completed:Connect(function()
		if cleaned then
			return
		end
		if not hamburguer.Parent or not character.Parent then
			cleanupFlight(false)
			return
		end

		cleaned = true
		disconnectAlphaFollow()
		disconnectTweenCallbacks()
		mainTween = nil
		destroyAlphaDriver()

		local hEnd = HamburguerPickup.getHand(character) or startHand
		local posEnd, tanEnd = sampleFlight(1)
		hamburguer:PivotTo(flightCFrameAt(posEnd, tanEnd))
		finishAttach(hamburguer, hEnd)

		busyPlayers[player] = nil
		if onComplete then
			onComplete()
		end
	end)

	mainTween:Play()

	-- El tween a veces omite el primer frame; re-alinea una vez tras Play (si el driver sigue vivo).
	task.defer(function()
		if cleaned or not hamburguer.Parent or not alphaObj.Parent then
			return
		end
		local a = math.clamp(alphaObj.Value, 0, 1)
		local pos, tan = sampleFlight(a)
		hamburguer:PivotTo(flightCFrameAt(pos, tan))
	end)

	return true
end

function HamburguerPickup.isPickupBusy(player: Player): boolean
	return busyPlayers[player] == true
end

return HamburguerPickup
