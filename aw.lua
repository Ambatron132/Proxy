task.spawn(function()

-- Forge main script
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer or Players.PlayerAdded:Wait()
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Knit = require(Shared:WaitForChild("Packages").Knit)
local Utils = require(Shared:WaitForChild("Utils"))
local Ore = require(Shared:WaitForChild("Data"):WaitForChild("Ore"))

local function getCharacter()
	return LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
end

local function getHumanoidRootPart()
	local char = getCharacter()
	return char:WaitForChild("HumanoidRootPart")
end

local function getHumanoid()
	local char = getCharacter()
	return char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid")
end

-- Unload support: long-running loops check unloadState.unloaded, and every feature that holds state
-- registers its own cleanup with onUnload. Running the script again unloads the previous copy first.
local unloadState = { unloaded = false }
local unloadHooks = {}

-- true while Auto Potions has a potion in hand and is drinking it; the farms wait so they can't swap tools mid-drink
local potionState = { drinking = false }
local function onUnload(fn)
	table.insert(unloadHooks, fn)
end

local forgeEnv = (type(getgenv) == "function" and getgenv()) or _G
if type(forgeEnv.ForgeFarmUnload) == "function" then
	pcall(forgeEnv.ForgeFarmUnload)
	task.wait(0.6)
end

local Rayfield = loadstring(game:HttpGet("https://sirius.menu/rayfield"))()

local Window = Rayfield:CreateWindow({
	Name = "The Forge Farm Menu",
	LoadingTitle = "The Forge BOT Farm",
	LoadingSubtitle = "By Feylim",
	ShowText = "The Forge",
	ToggleUIKeybind = "K",
    Discord = {
      Enabled = true,
      Invite = "wN85KUq6nD",
      RememberJoins = true 
    },
	ConfigurationSaving = {
		Enabled = true,
		FolderName = "TheForgeBotFarm",
		FileName = "TheForgeConfig_V2"
	}
})

local MainFarmTab = Window:CreateTab("Main Farm", 4483362458)

local oreFarm = {
	enabled = false,
	tweenSpeed = 40,
	selectedRockTypes = {},
	selectedOreTypes = {},
	rocksESPEnabled = false,
	pickaxeName = "?",
	pickaxeDamage = 0,
	maxRockTime = 4,
	mineInterval = 0.1,
	scanDistance = 300,
	showPath = true,
	skipOccupied = true,
	skipUnselectedOre = true, -- skip a rock whose showing ores include none of the selected ones
	occupiedWindow = 3, -- seconds a rock stays "taken" after another player last damaged it
}

local killAura = {
	enabled = false,
	running = false,
	engaged = false, -- true while the aura has the weapon out and is hitting something
	lastEngaged = 0, -- tick() of the last aura swing
	ignore = {},     -- [model] = tick() until which a stuck/unkillable target is skipped
	range = 15,
}

local MovementSection = MainFarmTab:CreateSection("Movement Settings")

MainFarmTab:CreateSlider({
	Name = "Scan Distance",
	Range = { 100, 500 },
	Increment = 100,
	CurrentValue = oreFarm.scanDistance,
	Flag = "Forge_ScanDistance",
	Callback = function(value)
		oreFarm.scanDistance = value
	end,
})

--[[MainFarmTab:CreateSlider({
	Name = "Tween Speed",
	Range = { 30, 100 },
	Increment = 10,
	CurrentValue = oreFarm.tweenSpeed,
	Flag = "Forge_TweenSpeed",
	Callback = function(value)
		oreFarm.tweenSpeed = value
	end,
})]]---

MainFarmTab:CreateToggle({
	Name = "Show Path Line",
	CurrentValue = true,
	Flag = "Forge_ShowPath",
	Callback = function(v)
		oreFarm.showPath = v and true or false
	end,
})

MainFarmTab:CreateToggle({
	Name = "Skip Rocks Others Are Mining",
	CurrentValue = true,
	Flag = "Forge_SkipOccupied",
	Callback = function(v)
		oreFarm.skipOccupied = v and true or false
	end,
})

MainFarmTab:CreateSlider({
	Name = "Mined-By-Others Memory (s)",
	Range = { 1, 10 },
	Increment = 1,
	Suffix = "s",
	CurrentValue = oreFarm.occupiedWindow,
	Flag = "Forge_OccupiedWindow",
	Callback = function(value)
		oreFarm.occupiedWindow = value
	end,
})

local AutoFarmSection = MainFarmTab:CreateSection("Auto Farm Ores")

local PickaxeDebugParagraph 

-- Build dropdown options from ReplicatedStorage.Assets.Rocks (master list)
local function buildRockOptions()
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local rocksFolder = assets and assets:FindFirstChild("Rocks")
	local options = {}
	if rocksFolder then
		for _, rock in ipairs(rocksFolder:GetChildren()) do
			if rock.Name and rock.Name ~= "" then
				table.insert(options, rock.Name)
			end
		end
	end
	table.sort(options)
	if #options == 0 then
		warn("[Forge] No rock templates found in ReplicatedStorage.Assets.Rocks")
	end
	return options
end

local function buildOreOptions()
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local oresFolder = assets and assets:FindFirstChild("Ores")
	local options = {}
	if oresFolder then
		for _, ore in ipairs(oresFolder:GetChildren()) do
			if ore.Name and ore.Name ~= "" then
				table.insert(options, ore.Name)
			end
		end
	end
	table.sort(options)
	return options
end

local rockOptions = buildRockOptions()
local oreOptions = buildOreOptions()

if #rockOptions == 0 then
	table.insert(rockOptions, "Boulder")
end

if #oreOptions == 0 then
	table.insert(oreOptions, "Any")
end

oreFarm.selectedRockTypes = { rockOptions[1] }
oreFarm.selectedOreTypes = { oreOptions[1] }

local function listToSet(list)
	local set = {}
	for _, v in ipairs(list) do
		set[tostring(v)] = true
	end
	return set
end

local RockTypeDropdown

local function RefreshRockOptions()
	rockOptions = buildRockOptions()
	if #rockOptions == 0 then
		rockOptions = { "Boulder" }
	end
	if not oreFarm.selectedRockTypes or #oreFarm.selectedRockTypes == 0 then
		oreFarm.selectedRockTypes = { rockOptions[1] }
	end
	if RockTypeDropdown then
		RockTypeDropdown:Set({
			Options = rockOptions,
			CurrentOption = oreFarm.selectedRockTypes,
		})
	end
end

RockTypeDropdown = MainFarmTab:CreateDropdown({
	Name = "Rock Types to Farm",
	Options = rockOptions,
	MultipleOptions = true,
	CurrentOption = oreFarm.selectedRockTypes,
	Flag = "Forge_RockTypes",
	Callback = function(opts)
		if type(opts) == "table" and #opts > 0 then
			oreFarm.selectedRockTypes = opts
		end
	end,
})

MainFarmTab:CreateButton({
	Name = "Refresh Rock Types",
	Callback = function()
		RefreshRockOptions()
	end,
})

MainFarmTab:CreateDropdown({
	Name = "Ore Types to Farm",
	Options = oreOptions,
	MultipleOptions = true,
	CurrentOption = oreFarm.selectedOreTypes,
	Flag = "Forge_OreTypes",
	Callback = function(opts)
		if type(opts) == "table" and #opts > 0 then
			oreFarm.selectedOreTypes = opts
		end
	end,
})

MainFarmTab:CreateToggle({
	Name = "Skip Rocks Showing Unselected Ore",
	CurrentValue = true,
	Flag = "Forge_SkipUnselectedOre",
	Callback = function(v)
		oreFarm.skipUnselectedOre = v and true or false
	end,
})

MainFarmTab:CreateSlider({
	Name = "Max Time Per Rock (s)",
	Range = { 1, 20 },
	Increment = 1,
	CurrentValue = oreFarm.maxRockTime,
	Flag = "Forge_MaxRockTime",
	Callback = function(value)
		oreFarm.maxRockTime = value
	end,
})

MainFarmTab:CreateSlider({
	Name = "Mine Interval (s)",
	Range = { 0.02, 0.5 },
	Increment = 0.02,
	CurrentValue = oreFarm.mineInterval,
	Flag = "Forge_MineInterval",
	Callback = function(value)
		oreFarm.mineInterval = value
	end,
})

-- Pickaxe detection based on ReplicatedStorage assets
local pickaxeTemplateNames

local function buildPickaxeTemplateNames()
	local result = {}
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local equipFolder = assets and assets:FindFirstChild("Equipments")
	local pickaxesFolder = equipFolder and equipFolder:FindFirstChild("Pickaxes")
	if pickaxesFolder then
		for _, tool in ipairs(pickaxesFolder:GetChildren()) do
			local name = tool.Name
			if name and name ~= "" then
				result[string.lower(name)] = true
			end
		end
	end
	return result
end

local function initPickaxeTemplates()
	if not pickaxeTemplateNames then
		pickaxeTemplateNames = buildPickaxeTemplateNames()
	end
end

local function isPickaxe(tool)
	if not (tool and tool:IsA("Tool")) then return false end
	initPickaxeTemplates()
	local name = string.lower(tool.Name or "")
	local itemNameAttr = tool:GetAttribute("ItemName")
	local itemNameLower = itemNameAttr and string.lower(tostring(itemNameAttr)) or ""
	-- Exact template match first
	if pickaxeTemplateNames[name] or (itemNameLower ~= "" and pickaxeTemplateNames[itemNameLower]) then
		return true
	end
	-- Fallback: substring match on "pickaxe" in name or ItemName so we don't miss valid tools
	if name:find("pickaxe", 1, true) or itemNameLower:find("pickaxe", 1, true) then
		return true
	end
	return false
end

local function ensurePickaxeEquipped()
	while potionState.drinking and not unloadState.unloaded do
		task.wait(0.05)
	end
	local char = getCharacter()

	local hum = getHumanoid()
	-- Already equipped
	for _, t in ipairs(char:GetChildren()) do
		if isPickaxe(t) then
			return t
		end
	end
	-- Find in Backpack
	local backpack = LocalPlayer:FindFirstChild("Backpack")
	if not backpack then return nil end

	for _, t in ipairs(backpack:GetChildren()) do
		if isPickaxe(t) then
			pcall(function()
				if hum then
					hum:EquipTool(t)
				else
					t.Parent = char
				end
			end)
			task.wait(0.1)
			return t
		end
	end
	warn("[Forge] No pickaxe found in character or backpack")
	return nil
end

-- Helpers to read equipped pickaxe name & damage from UI
local function updatePickaxeInfoFromGui()
	local char = getCharacter()
	local pickaxeTool = nil
	
	-- Check character for equipped tool with ItemJSON
	for _, tool in ipairs(char:GetChildren()) do
		if tool:IsA("Tool") and tool:GetAttribute("ItemJSON") then
			pickaxeTool = tool
			break
		end
	end
	
	-- Fallback to backpack
	if not pickaxeTool then
		local backpack = LocalPlayer:FindFirstChild("Backpack")
		if backpack then
			for _, tool in ipairs(backpack:GetChildren()) do
				if tool:IsA("Tool") and tool:GetAttribute("ItemJSON") then
					pickaxeTool = tool
					break
				end
			end
		end
	end
	
	if not pickaxeTool then 
		return 
	end

	local itemJson = pickaxeTool:GetAttribute("ItemJSON")
	if type(itemJson) ~= "string" or itemJson == "" then 
		return 
	end

	local decoded
	local ok = pcall(function()
		decoded = HttpService:JSONDecode(itemJson)
	end)
	
	if not ok or type(decoded) ~= "table" then
		return
	end

	local pickName = tostring(decoded.Name or "?")
	oreFarm.pickaxeName = pickName

	-- Try to get damage from GUI
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then return end
	
	local menu = pg:FindFirstChild("Menu")
	if not menu then return end
	
	local frame1 = menu:FindFirstChild("Frame")
	if not frame1 then return end
	
	local frame2 = frame1:FindFirstChild("Frame")
	if not frame2 then return end
	
	local menus = frame2:FindFirstChild("Menus")
	if not menus then return end
	
	local toolsFolder = menus:FindFirstChild("Tools")
	if not toolsFolder then return end
	
	local toolsFrame = toolsFolder:FindFirstChild("Frame")
	if not toolsFrame then return end
	
	local toolGui = toolsFrame:FindFirstChild(pickName)
	if not toolGui then return end
	
	local statsFrame = toolGui:FindFirstChild("Stats")
	if not statsFrame then return end
	
	local dmgLabel = statsFrame:FindFirstChild("DMG")
	if not dmgLabel then return end
	
	if dmgLabel:IsA("TextLabel") then
		local text = tostring(dmgLabel.Text or "")
		local dmg = tonumber(text:match("^(%d+)%s*DMG")) or tonumber(text:match("^(%d+)%D")) or 0
		oreFarm.pickaxeDamage = dmg or 0
	end

	if PickaxeDebugParagraph then
		PickaxeDebugParagraph:Set({
			Title = "Pickaxe Info",
			Content = string.format("Name: %s\nDamage: %s", oreFarm.pickaxeName or "?", tostring(oreFarm.pickaxeDamage or 0)),
		})
	end
end

-- Rock discovery helpers (workspace.Rocks, ignore folder names)
local function getRocksRoot()
	return workspace:FindFirstChild("Rocks")
end

local function getRockHealthValue(rockModel)
	if not rockModel then
		return nil
	end
	local healthAttr = rockModel:GetAttribute("Health")
	if healthAttr == nil then
		local rockChild = rockModel:FindFirstChild("Rock") or rockModel:FindFirstChild("Boulder")
		if rockChild then
			healthAttr = rockChild:GetAttribute("Health")
		end
	end
	if healthAttr == nil then
		for _, child in ipairs(rockModel:GetChildren()) do
			local attr = child:GetAttribute("Health")
			if attr ~= nil then
				healthAttr = attr
				break
			end
		end
	end
	local numeric = tonumber(healthAttr)
	return numeric
end

local function isRockDestroyed(rockModel)
	if not rockModel or not rockModel.Parent then
		return true
	end
	local numeric = getRockHealthValue(rockModel)
	if numeric ~= nil then
		return numeric <= 0
	end
	return false
end

local function collectAllRocks(maxDist, origin)
	local rocksRoot = getRocksRoot()
	local result = {}
	if not rocksRoot then return result end
	
	-- Pre-calculate scan constraints
	local scanDistSq = maxDist and (maxDist * maxDist)
	
	for _, folder in ipairs(rocksRoot:GetChildren()) do
		for _, container in ipairs(folder:GetChildren()) do
			-- 1. Fast existence check
			if not container or not container.Parent then continue end

			-- 2. Find Core Part (Position) - Attempt fastest methods first
			local core = container:IsA("BasePart") and container 
				or container.PrimaryPart 
				or container:FindFirstChild("HumanoidRootPart")
				or container:FindFirstChildWhichIsA("BasePart")
			
			if not core then continue end

			-- 3. DISTANCE CHECK (Early Exit)
			-- Using Squared Distance to avoid square root calculation for slightly better performance
			if scanDistSq and origin then
				local pos = core.Position
				local distSq = (pos.X - origin.X)^2 + (pos.Y - origin.Y)^2 + (pos.Z - origin.Z)^2
				if distSq > scanDistSq then
					continue
				end
			end

			-- 4. Health/Destroyed Check (Potentially expensive attribute lookups)
			if isRockDestroyed(container) then
				continue
			end

			-- 5. Visual/Attribute gathering
			local visual = container:FindFirstChild("Boulder")
			if not visual then
				visual = container:FindFirstChild("Rock")
			end
			if not visual then
				for _, child in ipairs(container:GetChildren()) do
					if child:IsA("Model") or child:IsA("BasePart") then
						visual = child
						break
					end
				end
			end

			if visual then
				local rockTypeName = container:GetAttribute("RockType") or visual:GetAttribute("RockType") or visual.Name or container.Name
				local requiredDamage = tonumber(container:GetAttribute("RequiredDamage"))
				if not requiredDamage then
					requiredDamage = tonumber(visual:GetAttribute("RequiredDamage"))
				end
				table.insert(result, {
					model = container,
					core = core,
					rockType = rockTypeName,
					requiredDamage = requiredDamage,
					visual = visual,
				})
			end
		end
	end
	return result
end

-- A rock counts as taken only when another player is actually mining it - standing close is not enough.
-- Two signals:
--   1. its Health dropped recently and the drop wasn't ours (our own swings are marked in ourHitAt)
--   2. a player holding a tool is swinging at it right now (swing animation, facing it, within reach)
local OCCUPIED_REACH = 12   -- studs beyond the rock's edge a miner can stand
local OUR_HIT_GRACE = 0.8   -- seconds after our own swing in which a health drop is treated as ours
local SWING_MEMORY = 1.5    -- seconds a player counts as "swinging" after their last swing animation

local ourHitAt = setmetatable({}, { __mode = "k" })         -- [rockModel] = clock of our last pickaxe swing
local rockHealthTrack = setmetatable({}, { __mode = "k" })  -- [rockModel] = { value, otherDropAt }
local swingAt = setmetatable({}, { __mode = "k" })          -- [player] = clock of their last swing animation
local playingPrev = setmetatable({}, { __mode = "k" })      -- [player] = { [track] = true }

local SWING_SKIP = { "idle", "walk", "run", "jump", "fall", "climb", "swim", "sit", "emote", "dance", "wave", "land", "sprint" }
local SWING_WORDS = { "mine", "mining", "pick", "swing", "hit", "attack", "slash", "tool", "strike", "chop" }
local SWING_PRIORITY = {
	[Enum.AnimationPriority.Action] = true,
	[Enum.AnimationPriority.Action2] = true,
	[Enum.AnimationPriority.Action3] = true,
	[Enum.AnimationPriority.Action4] = true,
}

local function nameHasAny(name, words)
	for _, w in ipairs(words) do
		if name:find(w, 1, true) then return true end
	end
	return false
end

local function isSwingTrack(track)
	local anim = track.Animation
	local name = string.lower(track.Name .. " " .. (anim and anim.Name or ""))
	if nameHasAny(name, SWING_SKIP) then return false end
	if nameHasAny(name, SWING_WORDS) then return true end
	return not track.Looped and SWING_PRIORITY[track.Priority] == true
end

-- horizontal radius of the rock's footprint
local function rockRadius(rockInfo)
	local v = rockInfo.visual or rockInfo.model
	local ok, size = pcall(function()
		return v:IsA("Model") and v:GetExtentsSize() or v.Size
	end)
	if not ok or not size then return 6 end
	return math.max(size.X, size.Z) / 2
end

-- Called a few times a second: records rock health drops and other players' swing animations
local function sampleOccupancy()
	local now = os.clock()
	local hrp = getHumanoidRootPart()

	if hrp then
		for _, info in ipairs(collectAllRocks(200, hrp.Position)) do
			local h = getRockHealthValue(info.model)
			if h then
				local t = rockHealthTrack[info.model]
				if not t then
					rockHealthTrack[info.model] = { value = h }
				else
					if h < t.value then
						local ours = ourHitAt[info.model]
						if not (ours and now - ours < OUR_HIT_GRACE) then
							t.otherDropAt = now
						end
					end
					t.value = h
				end
			end
		end
	end

	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and plr.Character then
			local animator = plr.Character:FindFirstChildWhichIsA("Animator", true)
			if animator then
				local previous = playingPrev[plr] or {}
				local current = {}
				for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
					current[track] = true
					if not previous[track] and isSwingTrack(track) then
						swingAt[plr] = now
					end
				end
				playingPrev[plr] = current
			end
		end
	end
end

task.spawn(function()
	while not unloadState.unloaded do
		task.wait(0.25)
		if oreFarm.skipOccupied and oreFarm.enabled then
			pcall(sampleOccupancy)
		end
	end
end)

local function isRockOccupied(rockInfo)
	if not oreFarm.skipOccupied then return false end
	local core = rockInfo.core
	if not (core and core.Parent) then return false end
	local now = os.clock()

	-- 1. someone else damaged it recently
	local t = rockHealthTrack[rockInfo.model]
	local window = tonumber(oreFarm.occupiedWindow) or 3
	if t and t.otherDropAt and now - t.otherDropAt <= window then
		return true
	end

	-- 2. someone is swinging at it right now
	local radius
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and swingAt[plr] and now - swingAt[plr] <= SWING_MEMORY then
			local char = plr.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			if hrp and char:FindFirstChildOfClass("Tool") then
				radius = radius or rockRadius(rockInfo)
				local dx = core.Position.X - hrp.Position.X
				local dz = core.Position.Z - hrp.Position.Z
				local flat = math.sqrt(dx * dx + dz * dz)
				local dy = math.abs(hrp.Position.Y - core.Position.Y)
				if flat <= radius + OCCUPIED_REACH and dy <= 15 then
					local look = Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
					local to = Vector3.new(dx, 0, dz)
					-- standing on top of the rock counts as facing it
					if flat < 3 or (look.Magnitude > 0.01 and to.Magnitude > 0.01 and look.Unit:Dot(to.Unit) >= 0.7) then
						return true
					end
				end
			end
		end
	end
	return false
end

-- Set further down, once the ore helpers exist: true when a rock already shows ore and none of it is selected
local rockShowsOnlyUnselectedOre

-- Get nearest rock, excluding blacklisted ones
local function getNearestRock(filteredRockTypes, blacklist)
	local hrp = getHumanoidRootPart()
	if not hrp then return nil end
	
	local scanDist = tonumber(oreFarm.scanDistance) or 500
	local allRocks = collectAllRocks(scanDist, hrp.Position)
	
	if #allRocks == 0 then return nil end

	local best
	local bestDist = math.huge
	local currentDmg = tonumber(oreFarm.pickaxeDamage) or 0
	blacklist = blacklist or {}
	
	for _, info in ipairs(allRocks) do
		-- Skip blacklisted rocks
		if not blacklist[info.model] then
			if filteredRockTypes[info.rockType] then
				local req = tonumber(info.requiredDamage)
				if (not req or currentDmg >= req) and not isRockOccupied(info)
					and not (rockShowsOnlyUnselectedOre and rockShowsOnlyUnselectedOre(info.model)) then
					local dist = (info.core.Position - hrp.Position).Magnitude
					if dist < bestDist then
						bestDist = dist
						best = info
					end
				end
			end
		end
	end
	return best
end

local movementBusy = false

local function tweenToPosition(targetPos, speed)
	local hrp = getHumanoidRootPart()
	if not hrp then return end
	-- Prevent ores and mobs farms from fighting over movement
	while movementBusy do
		RunService.Heartbeat:Wait()
	end
	movementBusy = true
	speed = speed or oreFarm.tweenSpeed
	local distance = (targetPos - hrp.Position).Magnitude
	local time = math.max(0.1, distance / math.max(10, speed))
	local tween = TweenService:Create(hrp, TweenInfo.new(time, Enum.EasingStyle.Linear, Enum.EasingDirection.Out), {
		CFrame = CFrame.new(targetPos + Vector3.new(0, 3, 0)),
	})
	tween.Completed:Connect(function()
		movementBusy = false
	end)
	tween:Play()
	tween.Completed:Wait()
	movementBusy = false
end

-- Walk-to-rock movement: PathfindingService + Humanoid:MoveTo with game sprint (shift+w feel)
local PathfindingService = game:GetService("PathfindingService")

-- Real input: hold LeftShift and press WASD relative to the camera's current facing so the
-- character heads for the current waypoint. The camera itself is never touched.
local VirtualInputManager = game:GetService("VirtualInputManager")
local steerTarget = nil
local lastSector = nil
local heldKeys = {}
local MOVE_KEYS = { Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D }
local SECTOR_KEYS = {
	[0] = { Enum.KeyCode.W },
	[1] = { Enum.KeyCode.W, Enum.KeyCode.D },
	[2] = { Enum.KeyCode.D },
	[3] = { Enum.KeyCode.S, Enum.KeyCode.D },
	[4] = { Enum.KeyCode.S },
	[5] = { Enum.KeyCode.S, Enum.KeyCode.A },
	[6] = { Enum.KeyCode.A },
	[7] = { Enum.KeyCode.W, Enum.KeyCode.A },
}

local function setKey(key, down)
	if (heldKeys[key] or false) == down then return end
	heldKeys[key] = down or nil
	pcall(function()
		VirtualInputManager:SendKeyEvent(down, key, false, game)
	end)
end

local function steerStep()
	if killAura.engaged then
		-- fighting: stand still (no WASD, no sprint) until the aura hands back
		for _, k in ipairs(MOVE_KEYS) do
			setKey(k, false)
		end
		setKey(Enum.KeyCode.LeftShift, false)
		return
	end
	setKey(Enum.KeyCode.LeftShift, true)
	local cam = workspace.CurrentCamera
	local char = LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not (cam and hrp and steerTarget) then return end
	local flat = Vector3.new(steerTarget.X - hrp.Position.X, 0, steerTarget.Z - hrp.Position.Z)
	local look = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
	local right = Vector3.new(cam.CFrame.RightVector.X, 0, cam.CFrame.RightVector.Z)
	if flat.Magnitude < 0.1 or look.Magnitude < 0.05 or right.Magnitude < 0.05 then return end
	flat, look, right = flat.Unit, look.Unit, right.Unit
	local angle = math.deg(math.atan2(flat:Dot(right), flat:Dot(look)))
	local sector = lastSector
	if sector then
		-- keep the current key combo until the heading drifts well past its edge (no key chatter)
		local diff = ((angle - sector * 45 + 180) % 360) - 180
		if math.abs(diff) > 30 then sector = nil end
	end
	if not sector then
		sector = math.floor(angle / 45 + 0.5) % 8
		lastSector = sector
	end
	local want = {}
	for _, k in ipairs(SECTOR_KEYS[sector]) do
		want[k] = true
	end
	for _, k in ipairs(MOVE_KEYS) do
		setKey(k, want[k] == true)
	end
end

local function sprintOn()
	pcall(function() RunService:UnbindFromRenderStep("ForgeSteer") end)
	RunService:BindToRenderStep("ForgeSteer", Enum.RenderPriority.Input.Value, steerStep)
	setKey(Enum.KeyCode.LeftShift, true)
end

local function sprintOff()
	steerTarget = nil
	lastSector = nil
	pcall(function() RunService:UnbindFromRenderStep("ForgeSteer") end)
	local down = {}
	for k in pairs(heldKeys) do
		table.insert(down, k)
	end
	for _, k in ipairs(down) do
		setKey(k, false)
	end
end

-- Ground points on a ring around the rock (the rock itself is solid, so path to its edge)
local function getApproachPoints(rockInfo, fromPos)
	local core = rockInfo.core
	local size = rockInfo.model:IsA("Model") and rockInfo.model:GetExtentsSize() or core.Size
	local radius = math.max(size.X, size.Z) / 2 + 4
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { getCharacter(), getRocksRoot() }
	local points = {}
	for i = 0, 7 do
		local a = math.rad(i * 45)
		local probe = core.Position + Vector3.new(math.cos(a) * radius, 4, math.sin(a) * radius)
		local hit = workspace:Raycast(probe, Vector3.new(0, -30, 0), params)
		if hit then
			table.insert(points, hit.Position)
		end
	end
	table.sort(points, function(a, b)
		return (a - fromPos).Magnitude < (b - fromPos).Magnitude
	end)
	return points
end

local function computePath(fromPos, toPos)
	local path = PathfindingService:CreatePath({
		AgentRadius = 2,
		AgentHeight = 5,
		AgentCanJump = true,
		WaypointSpacing = math.huge, -- corners and jumps only, so the run is one smooth line
	})
	local ok = pcall(function()
		path:ComputeAsync(fromPos, toPos)
	end)
	if ok and path.Status == Enum.PathStatus.Success then
		return path
	end
	return nil
end

-- Path line: client-only neon segments (parented to the camera) from the player along the
-- remaining waypoints, drawn on top of the world so it's visible through terrain
local pathFolder = nil
local PATH_COLOR = Color3.fromRGB(255, 255, 0)

local function clearPathLine()
	if pathFolder then
		pcall(function() pathFolder:Destroy() end)
		pathFolder = nil
	end
end

local function addPathSegment(a, b)
	local len = (b - a).Magnitude
	if len < 0.05 then return end
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.new(0.35, 0.35, len)
	part.CFrame = CFrame.lookAt((a + b) / 2, b)
	part.Parent = pathFolder
	local adorn = Instance.new("BoxHandleAdornment")
	adorn.Adornee = part
	adorn.Size = part.Size
	adorn.AlwaysOnTop = true
	adorn.ZIndex = 5
	adorn.Transparency = 0.15
	adorn.Color3 = PATH_COLOR
	adorn.Parent = part
end

local function drawPathLine(wps, fromIndex, startPos)
	clearPathLine()
	if not oreFarm.showPath then return end
	local cam = workspace.CurrentCamera
	if not cam then return end
	pathFolder = Instance.new("Folder")
	pathFolder.Name = "ForgePathLine"
	pathFolder.Parent = cam
	local lift = Vector3.new(0, 0.5, 0)
	local prev = startPos - Vector3.new(0, 2, 0) -- root part is ~3 studs above the ground
	for i = fromIndex, #wps do
		local cur = wps[i].Position + lift
		addPathSegment(prev, cur)
		prev = cur
	end
	-- end marker
	local marker = Instance.new("Part")
	marker.Anchored = true
	marker.CanCollide = false
	marker.CanQuery = false
	marker.CanTouch = false
	marker.Transparency = 1
	marker.Size = Vector3.new(1, 1, 1)
	marker.CFrame = CFrame.new(prev)
	marker.Parent = pathFolder
	local ball = Instance.new("SphereHandleAdornment")
	ball.Adornee = marker
	ball.Radius = 1.2
	ball.AlwaysOnTop = true
	ball.ZIndex = 5
	ball.Transparency = 0.1
	ball.Color3 = PATH_COLOR
	ball.Parent = marker
end

-- Runs the whole path without stopping between waypoints.
-- true = reached the end of the path, false = stuck / interrupted
-- opts (optional) lets the mob farm reuse this: isActive() keeps the walk going, shouldAbort() ends it early
-- (the ore farm's default is "someone else is mining the rock"), pauseOnAura = false means a Kill Aura fight
-- doesn't freeze the walk.
local function followPath(path, deadline, rockInfo, opts)
	opts = opts or {}
	local isActive = opts.isActive or function() return oreFarm.enabled end
	local shouldAbort = opts.shouldAbort or function() return isRockOccupied(rockInfo) end
	local pauseOnAura = opts.pauseOnAura ~= false
	local hum = getHumanoid()
	local wps = path:GetWaypoints()
	local lastPos = getHumanoidRootPart().Position
	local lastCheck = tick()
	local lastDraw = 0
	local lastOccCheck = 0
	for i = 2, #wps do
		local wp = wps[i]
		if wp.Action == Enum.PathWaypointAction.Jump then
			hum.Jump = true
		end
		steerTarget = wp.Position
		-- turn early on corners, only tighten up at the final point
		local arriveRadius = (i == #wps) and 3 or 5
		while isActive() do
			if pauseOnAura and killAura.engaged then
				-- fight in progress: pause the walk, keep the stuck/timeout timers from running
				deadline = deadline + RunService.Heartbeat:Wait()
				lastCheck = tick()
				lastPos = getHumanoidRootPart().Position
				continue
			end
			local hrp = getHumanoidRootPart()
			local flat = Vector3.new(wp.Position.X - hrp.Position.X, 0, wp.Position.Z - hrp.Position.Z).Magnitude
			if flat < arriveRadius then break end
			local now = tick()
			if now - lastOccCheck > 0.3 then
				lastOccCheck = now
				if shouldAbort() then return false end
			end
			if now - lastDraw > 0.1 then
				lastDraw = now
				drawPathLine(wps, i, hrp.Position)
			end
			if now > deadline then return false end
			if now - lastCheck > 0.75 then
				if (hrp.Position - lastPos).Magnitude < 1.5 then return false end -- not making progress
				lastPos = hrp.Position
				lastCheck = now
			end
			RunService.Heartbeat:Wait()
		end
		if not isActive() then return false end
	end
	return true
end

local function walkToRock(rockInfo)
	-- Same lock tweenToPosition uses, so ore/mob farms don't fight over movement
	while movementBusy do
		RunService.Heartbeat:Wait()
	end
	movementBusy = true
	local reached = false
	local ok = pcall(function()
		local deadline = tick() + 30
		sprintOn()
		for _ = 1, 4 do
			if not oreFarm.enabled or not rockInfo.model.Parent or tick() > deadline then break end
			local fromPos = getHumanoidRootPart().Position
			local path
			for _, point in ipairs(getApproachPoints(rockInfo, fromPos)) do
				path = computePath(fromPos, point)
				if path then break end
			end
			if not path then
				path = computePath(fromPos, rockInfo.core.Position)
			end
			if not path then break end
			if followPath(path, deadline, rockInfo) then
				reached = true
				break
			end
			if isRockOccupied(rockInfo) then break end -- someone got there first, don't retry this rock
		end
	end)
	sprintOff()
	clearPathLine()
	movementBusy = false
	return ok and reached
end

-- Ore detection inside a rock model
-- An ore counts as showing when its part (or any part inside it) isn't hidden. Ore that exists in the rock but
-- hasn't been revealed yet (fully transparent or zero-sized) doesn't count, so it can't make the farm keep
-- mining a rock whose visible ore is the wrong one.
local function isOreShowing(inst)
	local function partShows(part)
		return part.Transparency < 0.95 and part.Size.Magnitude > 0.05
	end
	if inst:IsA("BasePart") then
		return partShows(inst)
	end
	local sawPart = false
	for _, d in ipairs(inst:GetDescendants()) do
		if d:IsA("BasePart") then
			sawPart = true
			if partShows(d) then return true end
		end
	end
	return not sawPart -- not a visual object at all (a plain tagged instance): take it at its word
end

local function getOreNamesForRock(rockModel, onlyShowing)
	local names = {}
	local rockFolder = rockModel:FindFirstChild("Rock")
	if not rockFolder then return names end
	for _, inst in ipairs(rockFolder:GetDescendants()) do
		local oreNameAttr = inst:GetAttribute("Ore")
		if oreNameAttr then
			local oreName = tostring(oreNameAttr)
			if oreName ~= "" and (not onlyShowing or isOreShowing(inst)) then
				names[oreName] = true
			end
		end
	end
	return names
end

local function hasDesiredOre(oreNames, desiredSet)
	if desiredSet["Any"] then return true end
	for name, _ in pairs(oreNames) do
		if desiredSet[name] then
			return true
		end
	end
	return false
end

local function rockHasAnyOre(oreNames)
	for _, _ in pairs(oreNames) do
		return true
	end
	return false
end

-- Used by getNearestRock: a rock already showing ore that isn't selected isn't worth walking to
rockShowsOnlyUnselectedOre = function(rockModel)
	if not oreFarm.skipUnselectedOre then return false end
	local shown = getOreNamesForRock(rockModel, true)
	if not rockHasAnyOre(shown) then return false end
	return not hasDesiredOre(shown, listToSet(oreFarm.selectedOreTypes))
end

-- Weak point (Critical Mining): a glowing spot that shows up on a rock while it's being mined.
-- FILL: if auto-aim never triggers, put the real instance name of the weak point in this list
-- (check with Dex while one is showing). Matching is a case-insensitive substring of the name.
local WEAK_POINT_NAMES = { "weak", "crit", "hitpoint", "hit_point", "hitspot", "bullseye" }

local function instancePosition(inst)
	if inst:IsA("BasePart") then return inst.Position end
	if inst:IsA("Attachment") then return inst.WorldPosition end
	if inst:IsA("BillboardGui") then
		local adornee = inst.Adornee or inst.Parent
		if adornee then return instancePosition(adornee) end
	end
	local par = inst.Parent
	if par then
		if par:IsA("BasePart") then return par.Position end
		if par:IsA("Attachment") then return par.WorldPosition end
	end
	return nil
end

local function isInstanceActive(inst)
	local ok, enabled = pcall(function() return inst.Enabled end)
	if ok and enabled == false then return false end
	local okv, visible = pcall(function() return inst.Visible end)
	if okv and visible == false then return false end
	return true
end

-- World position of the weak point currently showing on this rock, or nil
local function getWeakPointPosition(rockModel)
	for _, inst in ipairs(rockModel:GetDescendants()) do
		local lname = string.lower(inst.Name)
		for _, key in ipairs(WEAK_POINT_NAMES) do
			if lname:find(key, 1, true) then
				if isInstanceActive(inst) then
					local pos = instancePosition(inst)
					if pos then return pos end
				end
				break
			end
		end
	end
	return nil
end

-- Turn the character to look at the weak point (if one is showing) or the rock center.
-- Only turns when noticeably off, so it doesn't jitter.
local function faceRock(rockInfo, aimPos)
	local hrp = getHumanoidRootPart()
	local core = rockInfo.core
	if not (hrp and core and core.Parent) then return end
	local aim = aimPos or core.Position
	local to = Vector3.new(aim.X - hrp.Position.X, 0, aim.Z - hrp.Position.Z)
	if to.Magnitude < 0.1 then return end
	local look = Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
	local limit = aimPos and 0.998 or 0.985 -- ~4 degrees for the weak point, ~10 for the rock
	if look.Magnitude > 0.01 and look.Unit:Dot(to.Unit) > limit then return end
	hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + to)
end

-- Mining logic - returns status: "switch" (wrong ore), "destroyed" (rock gone), "timeout"
local function mineRock(rockInfo, desiredOres)
	local rockModel = rockInfo.model
	local startTick = tick()

	local toolServiceRF = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Packages"):WaitForChild("Knit"):WaitForChild("Services"):WaitForChild("ToolService"):WaitForChild("RF")
	local toolActivated = toolServiceRF:WaitForChild("ToolActivated")
	local args = { "Pickaxe" }
	local desiredSet = listToSet(desiredOres)
	local maxTime = tonumber(oreFarm.maxRockTime) or 4
	local pausedByAura = false
	
	while oreFarm.enabled and rockModel.Parent and tick() - startTick < maxTime do
		if potionState.drinking then
			-- a potion is being drunk: hold still, and don't let the wait count against the rock's time
			startTick = startTick + 0.05
			task.wait(0.05)
			continue
		end
		if killAura.engaged then
			pausedByAura = true
			startTick = startTick + 0.1
			task.wait(0.1)
			continue
		end
		if pausedByAura then
			-- A fight happened: don't keep swinging wherever we ended up, go back to the ore first
			return "resume"
		end
		if isRockOccupied(rockInfo) then
			return "occupied" -- another player is on this rock, go find a different one
		end
		if isRockDestroyed(rockModel) then
			return "destroyed"
		end
		local core = rockInfo.core
		local hrp = getHumanoidRootPart()
		if core and hrp then
			local dist = (core.Position - hrp.Position).Magnitude
			if dist > 18 then
				if tick() - killAura.lastEngaged < 5 then
					return "far" -- knocked/pulled away by a fight: walk back, don't blacklist
				end
				return "switch" -- Too far, find another
			end
		end

		faceRock(rockInfo, getWeakPointPosition(rockModel))

		local oreNames = getOreNamesForRock(rockModel, true)
		if rockHasAnyOre(oreNames) then
			if hasDesiredOre(oreNames, desiredSet) or not oreFarm.skipUnselectedOre then
				-- Good ore (or skipping is switched off), keep mining
				ourHitAt[rockModel] = os.clock()
				pcall(function()
					toolActivated:InvokeServer(unpack(args))
				end)
				if not rockModel.Parent or isRockDestroyed(rockModel) then
					return "destroyed"
				end
			else
				-- Ore is showing and none of it is selected: stop mining this rock
				local shown = {}
				for name in pairs(oreNames) do table.insert(shown, name) end
				print("[Forge] Skipping rock, showing: " .. table.concat(shown, ", "))
				return "switch"
			end
		else
			-- No ores visible yet, keep mining
			ourHitAt[rockModel] = os.clock()
			pcall(function()
				toolActivated:InvokeServer(unpack(args))
			end)
		end
		
		local interval = tonumber(oreFarm.mineInterval) or 0.1
		if interval < 0.02 then interval = 0.02 end
		task.wait(interval)
	end
	
	return "timeout"
end

-- Rocks ESP
local espObjects = {}

local function clearRocksESP()
	for _, data in pairs(espObjects) do
		if data.highlight then pcall(function() data.highlight:Destroy() end) end
		if data.billboard then pcall(function() data.billboard:Destroy() end) end
		if data.beam then pcall(function() data.beam:Destroy() end) end
		if data.attachment then pcall(function() data.attachment:Destroy() end) end
	end
	table.clear(espObjects)
end

local function ensureESPForRock(rockInfo)
	local model = rockInfo.model
	if not model or not model.Parent then return end
	if espObjects[model] then return end
	local core = rockInfo.core
	if not (core and core:IsA("BasePart")) then return end
	
	-- Colorful highlight with glow effect
	local highlight = Instance.new("Highlight")
	highlight.FillColor = Color3.fromRGB(0, 255, 200)
	highlight.OutlineColor = Color3.fromRGB(255, 255, 0)
	highlight.FillTransparency = 0.2
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Enabled = true
	
	-- Parent to the actual visible parts, not just the container
	local visual = rockInfo.visual
	if not visual or not visual.Parent then
		visual = model:FindFirstChild("Boulder") or model:FindFirstChild("Rock") or model
	end
	highlight.Adornee = visual
	
	highlight.Parent = workspace 
    
    
	-- Animated beam from rock to sky
	local attachment0 = Instance.new("Attachment")
	attachment0.Parent = core
	attachment0.Position = Vector3.new(0, 2, 0)
	
	local attachment1 = Instance.new("Attachment")
	attachment1.Parent = core
	attachment1.Position = Vector3.new(0, 20, 0)
	
	local beam = Instance.new("Beam")
	beam.Attachment0 = attachment0
	beam.Attachment1 = attachment1
	beam.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(0, 255, 200)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(100, 200, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 100, 255))
	})
	beam.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(0.5, 0.1),
		NumberSequenceKeypoint.new(1, 0.8)
	})
	beam.Width0 = 0.5
	beam.Width1 = 2
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	beam.TextureMode = Enum.TextureMode.Wrap
	beam.TextureSpeed = 1
	beam.Parent = core
	
	-- Enhanced billboard with gradient background
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.new(0, 150, 0, 50)
	billboard.Adornee = core
	billboard.AlwaysOnTop = true
	billboard.MaxDistance = 1000
	billboard.StudsOffset = Vector3.new(0, 5, 0)
	billboard.Parent = model
	
	-- Background frame with rounded corners
	local bg = Instance.new("Frame")
	bg.Size = UDim2.new(1, 0, 1, 0)
	bg.BackgroundColor3 = Color3.fromRGB(20, 20, 30)
	bg.BackgroundTransparency = 0.3
	bg.BorderSizePixel = 0
	bg.Parent = billboard
	
	local bgCorner = Instance.new("UICorner")
	bgCorner.CornerRadius = UDim.new(0, 8)
	bgCorner.Parent = bg
	
	local bgGradient = Instance.new("UIGradient")
	bgGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(50, 50, 80)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(20, 20, 40))
	})
	bgGradient.Rotation = 90
	bgGradient.Parent = bg
	
	-- Glowing border
	local border = Instance.new("UIStroke")
	border.Color = Color3.fromRGB(0, 255, 200)
	border.Thickness = 2
	border.Transparency = 0
	border.Parent = bg
	
	-- Rock type label with better styling
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -10, 0.6, 0)
	label.Position = UDim2.new(0, 5, 0.1, 0)
	label.BackgroundTransparency = 1
	label.Text = "⛏️ " .. tostring(rockInfo.rockType)
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.TextStrokeTransparency = 0.5
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.Parent = bg
	
	-- Distance label
	local distLabel = Instance.new("TextLabel")
	distLabel.Size = UDim2.new(1, -10, 0.3, 0)
	distLabel.Position = UDim2.new(0, 5, 0.65, 0)
	distLabel.BackgroundTransparency = 1
	distLabel.Text = "..."
	distLabel.TextColor3 = Color3.fromRGB(100, 255, 200)
	distLabel.TextStrokeTransparency = 0.5
	distLabel.TextScaled = true
	distLabel.Font = Enum.Font.Gotham
	distLabel.Parent = bg
	
	espObjects[model] = {
		highlight = highlight,
		billboard = billboard,
		beam = beam,
		attachment = attachment0,
		distLabel = distLabel,
		core = core,
	}
end

local function updateRocksESP()
	if not oreFarm.rocksESPEnabled then
		clearRocksESP()
		return
	end
	
	local hrp = getHumanoidRootPart()
	local origin = hrp and hrp.Position
	local scanDist = tonumber(oreFarm.scanDistance) or 500
	
	-- Pass scanDist and origin to filter rocks during collection
	local rocks = collectAllRocks(scanDist, origin)
	
	-- SORT rocks by distance to prioritize closest ones
	if origin then
		table.sort(rocks, function(a, b)
			local da = (a.core.Position - origin).Magnitude
			local db = (b.core.Position - origin).Magnitude
			return da < db
		end)
	end

	-- LIMIT to closest 40 rocks to prevent crash/freeze and respect Highlight limit (31)
	-- We use 40 as a buffer, but typically only 31 highlights render at once
	local limit = 40
	local activeModels = {}
	
	for i = 1, math.min(#rocks, limit) do
		local info = rocks[i]
		ensureESPForRock(info)
		activeModels[info.model] = true
	end
	
	-- Update distances for existing ESP objects AND remove excess
	if hrp then
		for model, data in pairs(espObjects) do
			if not activeModels[model] then
				-- Remove ESP if not in the closest list
				if data.highlight then pcall(function() data.highlight:Destroy() end) end
				if data.billboard then pcall(function() data.billboard:Destroy() end) end
				if data.beam then pcall(function() data.beam:Destroy() end) end
				if data.attachment then pcall(function() data.attachment:Destroy() end) end
				espObjects[model] = nil
			elseif data.distLabel and data.core and data.core.Parent then
				local dist = (data.core.Position - hrp.Position).Magnitude
				data.distLabel.Text = string.format("%.0f studs", dist)
			end
		end
	end
end

MainFarmTab:CreateToggle({
	Name = "Rocks ESP",
	CurrentValue = false,
	Flag = "Forge_RocksESP",
	Callback = function(v)
		oreFarm.rocksESPEnabled = v and true or false
		if not oreFarm.rocksESPEnabled then
			clearRocksESP()
		else
			updateRocksESP()
		end
	end,
})

PickaxeDebugParagraph = MainFarmTab:CreateParagraph({
	Title = "Pickaxe Info",
	Content = "Name: ?\nDamage: ?",
})

-- Main auto farm loop
MainFarmTab:CreateToggle({
	Name = "Auto Farm Ores",
	CurrentValue = false,
	Flag = "Forge_AutoFarmOres",
	Callback = function(v)
		oreFarm.enabled = v and true or false
		if not oreFarm.enabled then return end
		task.spawn(function()
			local rockBlacklist = {} -- Tracks rocks we don't want to mine again
			local blacklistCleanupTimer = 0
			
			while oreFarm.enabled do
				-- Clean blacklist every 30 seconds (in case rocks respawn)
				if tick() - blacklistCleanupTimer > 30 then
					table.clear(rockBlacklist)
					blacklistCleanupTimer = tick()
				end
				
				-- Ensure pickaxe is equipped
				local pick = ensurePickaxeEquipped()
				if not pick then
					task.wait(0.1)
					updatePickaxeInfoFromGui()
					continue
				end
				
				-- Update pickaxe info
				updatePickaxeInfoFromGui()
				
				-- Get target rock (excluding blacklisted ones)
				local rockSet = listToSet(oreFarm.selectedRockTypes)
				local targetRock = getNearestRock(rockSet, rockBlacklist)
				if not targetRock then
					-- No valid rocks found, clear blacklist and try again
					table.clear(rockBlacklist)
					task.wait(0.5)
					continue
				end
				
				-- Walk to rock (pathfind + sprint); unreachable rocks get skipped
				if not walkToRock(targetRock) then
					rockBlacklist[targetRock.model] = true
					task.wait(0.1)
					continue
				end
				
				-- Check if still enabled and rock still exists
				if not oreFarm.enabled then break end
				if not targetRock.model or not targetRock.model.Parent then
					continue
				end
				
				-- Mine the rock
				local result = mineRock(targetRock, oreFarm.selectedOreTypes)
				
				-- If we switched because of wrong ore, blacklist this rock
				if result == "switch" then
					rockBlacklist[targetRock.model] = true
					print("[Forge] Blacklisted rock with unwanted ore, finding new target...")
				elseif result == "occupied" then
					rockBlacklist[targetRock.model] = true
				end
				
				-- Immediately loop to find next rock (no wait)
			end
		end)
	end,
})

-- Auto Farm Mobs state
local mobFarm = {
	enabled = false,
	selectedMobs = {},
	attackInterval = 0.1,
	safeHealthPercent = 30,
	mobsESPEnabled = false,
	attackFrom = "Same Level", -- "Same Level", "Above" or "Below" the mob
	attackDistance = 6,        -- studs above/below the mob
}

-- Build mob dropdown options from ReplicatedStorage.Assets.Mobs
local function buildMobOptions()
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local mobsFolder = assets and assets:FindFirstChild("Mobs")
	local options = {}
	if mobsFolder then
		for _, mob in ipairs(mobsFolder:GetChildren()) do
			if mob.Name and mob.Name ~= "" then
				table.insert(options, mob.Name)
			end
		end
	end
	table.sort(options)
	return options
end

local function normalizeMobName(name)
	-- Strip trailing digits: "Brute Zombie16" -> "Brute Zombie"
	return (tostring(name):gsub("%d+$", ""))
end

local mobOptions = buildMobOptions()
if #mobOptions == 0 then
	table.insert(mobOptions, "Zombie")
end
if not mobFarm.selectedMobs or #mobFarm.selectedMobs == 0 then
	mobFarm.selectedMobs = { mobOptions[1] }
end

local MobFarmSection = MainFarmTab:CreateSection("Auto Farm Mobs")

MainFarmTab:CreateDropdown({
	Name = "Mobs to Farm",
	Options = mobOptions,
	MultipleOptions = true,
	CurrentOption = mobFarm.selectedMobs,
	Flag = "Forge_MobTypes",
	Callback = function(opts)
		if type(opts) == "table" and #opts > 0 then
			mobFarm.selectedMobs = opts
		end
	end,
})

MainFarmTab:CreateSlider({
	Name = "Safe HP % (Mobs)",
	Range = { 0, 100 },
	Increment = 5,
	CurrentValue = mobFarm.safeHealthPercent,
	Flag = "Forge_MobSafeHP",
	Callback = function(value)
		mobFarm.safeHealthPercent = value
	end,
})



-- Ensure Weapon is equipped (uses Backpack.Weapon as specified)
local function ensureWeaponEquipped()
	while potionState.drinking and not unloadState.unloaded do
		task.wait(0.05)
	end
	local char = getCharacter()
	local hum = getHumanoid()

	for _, t in ipairs(char:GetChildren()) do
		if t:IsA("Tool") and t.Name == "Weapon" then
			return t
		end
	end

	local backpack = LocalPlayer:FindFirstChild("Backpack")
	if not backpack then return nil end
	local weapon = backpack:FindFirstChild("Weapon")
	if not (weapon and weapon:IsA("Tool")) then return nil end
	pcall(function()
		if hum then
			hum:EquipTool(weapon)
		else
			weapon.Parent = char
		end
	end)
	task.wait(0.1)
	return weapon
end

-- Helper function to check if a mob is dead
local function isMobDead(model)
	if not model then return false end
	local deadFlag = model:FindFirstChild("Dead", true)
	if deadFlag and deadFlag:IsA("BoolValue") then
		return deadFlag.Value == true
	end
	return false
end

-- Collect mobs in workspace.Living matching selected types (ignoring numeric suffix)
local function collectMobs(selectedSet)
	local living = workspace:FindFirstChild("Living")
	local result = {}
	if not living then return result end
	for _, inst in ipairs(living:GetChildren()) do
		local model = inst
		if model:IsA("Model") then
			-- Skip already-dead mobs
			if isMobDead(model) then
				continue
			end
			local baseName = normalizeMobName(model.Name)
			if selectedSet[baseName] then
				local hrp = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("HRP")
				if hrp and hrp:IsA("BasePart") then
					table.insert(result, {
						model = model,
						hrp = hrp,
						mobType = baseName,
					})
				end
			end
		end
	end
	return result
end

local function getNearestMob(selectedSet, blacklist, maxDist)
	local mobs = collectMobs(selectedSet)
	if #mobs == 0 then return nil end
	local hrp = getHumanoidRootPart()
	if not hrp then return nil end
	local best
	local bestDist = math.huge
	for _, info in ipairs(mobs) do
		local dist = (info.hrp.Position - hrp.Position).Magnitude
		if blacklist and blacklist[info.model] then
			continue
		end
		if maxDist and dist > maxDist then
			continue
		end
		if dist < bestDist then
			bestDist = dist
			best = info
		end
	end
	return best
end

local function attackMob(mobInfo)
	local mobModel = mobInfo.model
	local hrp = getHumanoidRootPart()
	if not (mobModel and mobModel.Parent and hrp) then return end

	local toolServiceRF = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Packages"):WaitForChild("Knit"):WaitForChild("Services"):WaitForChild("ToolService"):WaitForChild("RF")
	local toolActivated = toolServiceRF:WaitForChild("ToolActivated")
	local args = { "Weapon" }

	pcall(function()
		toolActivated:InvokeServer(unpack(args))
	end)
end

local function isLowHealthForMobs()
	local hum = getHumanoid()
	if not hum or hum.MaxHealth <= 0 then return false end
	local hpPercent = (hum.Health / hum.MaxHealth) * 100
	local threshold = tonumber(mobFarm.safeHealthPercent) or 0
	return hpPercent <= threshold
end

local function retreatToSafety()
	local hum = getHumanoid()
	local hrp = getHumanoidRootPart()
	if not hum or not hrp then return end

	local startPos = hrp.Position
	local safeHeight = 60
	local safePos = startPos + Vector3.new(0, safeHeight, 0)

	local previousAnchored = hrp.Anchored
	local previousPlatformStand = hum.PlatformStand

	pcall(function()
		tweenToPosition(safePos, oreFarm.tweenSpeed)
		hrp.Anchored = true
		hum.PlatformStand = true
		hrp.CFrame = CFrame.new(safePos)
	end)

	local targetPercent = (tonumber(mobFarm.safeHealthPercent) or 0) + 10
	if targetPercent > 100 then targetPercent = 100 end

	while mobFarm.enabled and hum.Health > 0 and hum.MaxHealth > 0 do
		local hpPercent = (hum.Health / hum.MaxHealth) * 100
		if hpPercent >= targetPercent then
			break
		end
		-- Keep player hovering at the safe position
		if (hrp.Position - safePos).Magnitude > 3 then
			hrp.CFrame = CFrame.new(safePos)
			hrp.AssemblyLinearVelocity = Vector3.new()
		end
		wait(0.1)
	end

	if not mobFarm.enabled or hum.Health <= 0 or hum.MaxHealth <= 0 then
		hrp.Anchored = previousAnchored
		hum.PlatformStand = previousPlatformStand
		return
	end

	hrp.Anchored = previousAnchored
	hum.PlatformStand = previousPlatformStand

	local returnPos = startPos + Vector3.new(0, 5, 0)
	pcall(function()
		tweenToPosition(returnPos, oreFarm.tweenSpeed)
	end)
end

-- Weapon skills, used by both Kill Aura and Auto Farm Mobs: Z has a 6s cooldown, X has 7.5s. Swinging blocks
-- a skill from coming out, so when one is ready the farm stops swinging, lets the current swing finish, presses the key, confirms the skill's
-- animation actually started (re-pressing if it didn't), holds still until the skill is done, then goes
-- back to swinging. Each skill is timed from its own last use, with a small margin so a press never lands early.
local SKILL_MARGIN = 0.15
local auraSkills = {
	{ name = "Z", key = Enum.KeyCode.Z, cooldown = 6, enabled = false, last = 0 },
	{ name = "X", key = Enum.KeyCode.X, cooldown = 7.5, enabled = false, last = 0 },
}

local function tapSkillKey(key)
	pcall(function() VirtualInputManager:SendKeyEvent(true, key, false, game) end)
	task.wait(0.05)
	pcall(function() VirtualInputManager:SendKeyEvent(false, key, false, game) end)
end

local ACTION_SKIP_WORDS = { "idle", "walk", "run", "jump", "fall", "climb", "swim", "sit", "land" }

-- a one-shot animation on our own character that isn't plain movement: a swing, a skill, a dash
local function isActionTrack(track)
	if track.Looped then return false end
	local priority = track.Priority
	if priority == Enum.AnimationPriority.Idle or priority == Enum.AnimationPriority.Movement then return false end
	local name = string.lower(track.Name)
	for _, word in ipairs(ACTION_SKIP_WORDS) do
		if name:find(word, 1, true) then return false end
	end
	return true
end

local function playingActionTracks()
	local list = {}
	local char = LocalPlayer.Character
	local animator = char and char:FindFirstChildWhichIsA("Animator", true)
	if animator then
		for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
			if isActionTrack(track) then list[track] = true end
		end
	end
	return list
end

-- true once no action animation has played for `quiet` seconds, false if `maxTime` runs out first
local function waitActionIdle(maxTime, quiet, isActive)
	isActive = isActive or function() return killAura.enabled end
	local started, idleSince = tick(), nil
	while isActive() and tick() - started < maxTime do
		if next(playingActionTracks()) then
			idleSince = nil
		else
			idleSince = idleSince or tick()
			if tick() - idleSince >= quiet then return true end
		end
		task.wait(0.03)
	end
	return false
end

local function nextReadySkill()
	local now = tick()
	for _, skill in ipairs(auraSkills) do
		if skill.enabled and now - skill.last >= skill.cooldown + SKILL_MARGIN then
			return skill
		end
	end
	return nil
end

local function faceTarget(target)
	pcall(function()
		local hrp = getHumanoidRootPart()
		local tp = target.hrp.Position
		hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(tp.X, hrp.Position.Y, tp.Z))
	end)
end

-- Runs in place of a swing: no attackMob calls happen while this is going
local function castAuraSkill(skill, target, isActive)
	isActive = isActive or function() return killAura.enabled end
	-- 1. no new swings; let the one in flight finish so it can't swallow the key press
	waitActionIdle(0.6, 0.05, isActive)
	skill.last = tick()

	-- 2. press, and check that a new action animation really started
	for _ = 1, 3 do
		if not isActive() then return end
		faceTarget(target)
		local before = playingActionTracks()
		tapSkillKey(skill.key)

		local started = false
		local deadline = tick() + 0.35
		while not started and tick() < deadline do
			for track in pairs(playingActionTracks()) do
				if not before[track] then started = true end
			end
			if not started then task.wait(0.03) end
		end

		if started then
			-- 3. stay still until the skill has played out, so a swing can't cancel it
			task.wait(0.1)
			waitActionIdle(2.5, 0.2, isActive)
			return
		end
		task.wait(0.1)
	end
end

-- Where to attack from: on the mob (the original), above it, or below it. Above/Below hold the character at
-- an offset from the mob every frame (so gravity can't drop it and it follows a moving mob), face it, and turn
-- collisions off so the character can sit inside the ground below a mob. Everything is put back afterwards.
local mobHold = { target = nil, conn = nil, collided = {}, lastPos = nil }

local function stopMobHold()
	mobHold.target = nil
	if mobHold.conn then
		mobHold.conn:Disconnect()
		mobHold.conn = nil
	end
	for part in pairs(mobHold.collided) do
		if part.Parent then part.CanCollide = true end
	end
	table.clear(mobHold.collided)

	-- never leave the character under the ground with collisions back on: put it on top of where the mob was
	local last = mobHold.lastPos
	mobHold.lastPos = nil
	if last then
		pcall(function()
			local char = LocalPlayer.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			if hrp then
				hrp.CFrame = CFrame.new(last + Vector3.new(0, 4, 0))
				hrp.AssemblyLinearVelocity = Vector3.zero
			end
		end)
	end
end
onUnload(stopMobHold)

local function startMobHold(mobInfo)
	mobHold.target = mobInfo
	if mobHold.conn then return end
	mobHold.conn = RunService.Heartbeat:Connect(function()
		local info = mobHold.target
		local char = LocalPlayer.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not (info and hrp and info.hrp and info.hrp.Parent) then return end

		local mobPos = info.hrp.Position
		local distance = tonumber(mobFarm.attackDistance) or 6
		local offset = mobFarm.attackFrom == "Below" and Vector3.new(0, -distance, 0) or Vector3.new(0, distance, 0)
		local pos = mobPos + offset
		mobHold.lastPos = mobPos

		-- look straight at the mob, so a swing aimed forward points at it
		hrp.CFrame = CFrame.lookAt(pos, mobPos)
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero

		for _, part in ipairs(char:GetDescendants()) do
			if part:IsA("BasePart") and part.CanCollide then
				mobHold.collided[part] = true
				part.CanCollide = false
			end
		end
	end)
end

MainFarmTab:CreateDropdown({
	Name = "Mob Attack Position",
	Options = { "Same Level", "Above", "Below" },
	CurrentOption = { "Same Level" },
	MultipleOptions = false,
	Flag = "Forge_MobAttackFrom",
	Callback = function(opts)
		local choice = type(opts) == "table" and opts[1] or opts
		if choice == "Above" or choice == "Below" or choice == "Same Level" then
			mobFarm.attackFrom = choice
		end
	end,
})

MainFarmTab:CreateSlider({
	Name = "Attack Distance Above/Below",
	Range = { 2, 20 },
	Increment = 1,
	Suffix = " studs",
	CurrentValue = mobFarm.attackDistance,
	Flag = "Forge_MobAttackDistance",
	Callback = function(value)
		mobFarm.attackDistance = value
	end,
})

MainFarmTab:CreateToggle({
	Name = "Auto Farm Mobs",
	CurrentValue = false,
	Flag = "Forge_AutoFarmMobs",
	Callback = function(v)
		mobFarm.enabled = v and true or false
		if not mobFarm.enabled then return end
		task.spawn(function()
			while mobFarm.enabled do
				if isLowHealthForMobs() then
					stopMobHold()
					retreatToSafety()
					continue
				end
				local weapon = ensureWeaponEquipped()
				if not weapon then
					wait(0.1)
					continue
				end

				local selectedSet = listToSet(mobFarm.selectedMobs)
				local target = getNearestMob(selectedSet)
				if not target then
					stopMobHold()
					wait(0.2)
					continue
				end
				
				local holding = mobFarm.attackFrom == "Above" or mobFarm.attackFrom == "Below"
				if holding and mobHold.target and mobHold.target.model == target.model then
					-- already in position above/below this mob: the hold keeps following it
					mobHold.target = target
				else
					stopMobHold()
					local mobHrp = target.hrp
					if mobHrp and mobHrp:IsA("BasePart") then
						pcall(function()
							tweenToPosition(mobHrp.Position, oreFarm.tweenSpeed)
						end)
					end
					if holding and mobFarm.enabled and not isMobDead(target.model) then
						startMobHold(target)
					end
				end
				
				-- Mob might have died while moving; if so, skip attacking and retarget
				if isMobDead(target.model) then
					continue
				end
				
				if not mobFarm.enabled then break end
				if not target.model or not target.model.Parent then
					continue
				end

				-- A ready skill (Z / X toggles) takes the place of this swing: swinging blocks a skill from coming
				-- out, so castAuraSkill stops swinging, presses the key, and waits for the skill to play out.
				local skill = nextReadySkill()
				if skill then
					castAuraSkill(skill, target, function() return mobFarm.enabled end)
				else
					attackMob(target)
					local interval = tonumber(mobFarm.attackInterval) or 0.1
					if interval < 0.02 then interval = 0.02 end
					wait(interval)
				end
			end
			stopMobHold()
		end)
	end,
})

-- Kill Aura: hits any living mob inside the range around the player (no pathing, no teleport)
MainFarmTab:CreateSection("Kill Aura")

-- Broader than isMobDead: Dead flag, humanoid health, health/dead attributes, or model removed
local function isAuraTargetDead(model)
	if not model or not model.Parent then return true end
	if isMobDead(model) then return true end
	if model:GetAttribute("Dead") == true then return true end
	local attrHealth = tonumber(model:GetAttribute("Health"))
	if attrHealth and attrHealth <= 0 then return true end
	local hum = model:FindFirstChildOfClass("Humanoid")
	if hum and (hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead) then return true end
	return false
end

local function getAuraTarget()
	local living = workspace:FindFirstChild("Living")
	local hrp = getHumanoidRootPart()
	if not (living and hrp) then return nil end
	local myChar = LocalPlayer.Character
	local best
	local bestDist = tonumber(killAura.range) or 15
	for _, model in ipairs(living:GetChildren()) do
		local ignoredUntil = killAura.ignore[model]
		if ignoredUntil and tick() >= ignoredUntil then
			killAura.ignore[model] = nil
			ignoredUntil = nil
		end
		if not ignoredUntil and model:IsA("Model") and model ~= myChar and not Players:GetPlayerFromCharacter(model) and not isAuraTargetDead(model) then
			local mhrp = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("HRP")
			local mhum = model:FindFirstChildOfClass("Humanoid")
			if mhrp and mhrp:IsA("BasePart") and not (mhum and mhum.Health <= 0) then
				local d = (mhrp.Position - hrp.Position).Magnitude
				if d <= bestDist then
					bestDist = d
					best = { model = model, hrp = mhrp }
				end
			end
		end
	end
	return best
end

local function runKillAura()
	if killAura.running then return end
	killAura.running = true
	local switched = false
	local lastSeen = 0
	local focus, focusSince = nil, 0
	while killAura.enabled do
		if mobFarm.enabled then
			-- Auto Farm Mobs already attacks; don't double up
			killAura.engaged = false
			task.wait(0.2)
			continue
		end
		local target = getAuraTarget()
		if target then
			-- Same target for too long = corpse / unhittable thing: ignore it so mining can resume
			if target.model ~= focus then
				focus = target.model
				focusSince = tick()
--			elseif tick() - focusSince >  then
--				killAura.ignore[target.model] = tick() + 20
--				focus = nil
--				target = nil
			end
		end
		if target then
			local weapon = ensureWeaponEquipped()
			if weapon then
				lastSeen = tick()
				killAura.lastEngaged = lastSeen
				killAura.engaged = true
				switched = true
				local hrp = getHumanoidRootPart()
				local tp = target.hrp.Position
				pcall(function()
					hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(tp.X, hrp.Position.Y, tp.Z))
				end)
				local skill = nextReadySkill()
				if skill then
					castAuraSkill(skill, target)
				else
					attackMob(target)
				end
				if isAuraTargetDead(target.model) then
					-- Kill confirmed: stop right away and hand back to mining
					killAura.ignore[target.model] = tick() + 3
					killAura.engaged = false
					focus = nil
					switched = false
					if oreFarm.enabled then
						ensurePickaxeEquipped()
					end
				end
			end
		elseif killAura.engaged and tick() - lastSeen > 0.15 then
			killAura.engaged = false
			focus = nil
			if switched and oreFarm.enabled then
				ensurePickaxeEquipped()
			end
			switched = false
		end
		local interval = tonumber(mobFarm.attackInterval) or 0.1
		if interval < 0.02 then interval = 0.02 end
		task.wait(interval)
	end
	killAura.engaged = false
	killAura.running = false
end

MainFarmTab:CreateToggle({
	Name = "Kill Aura",
	CurrentValue = false,
	Flag = "Forge_KillAura",
	Callback = function(v)
		killAura.enabled = v and true or false
		if killAura.enabled then
			task.spawn(runKillAura)
		end
	end,
})

MainFarmTab:CreateSlider({
	Name = "Kill Aura Range",
	Range = { 5, 50 },
	Increment = 1,
	CurrentValue = killAura.range,
	Flag = "Forge_KillAuraRange",
	Callback = function(value)
		killAura.range = value
	end,
})

MainFarmTab:CreateSection("Skills (Kill Aura + Auto Farm Mobs)")

MainFarmTab:CreateToggle({
	Name = "Skill Z (6s cooldown)",
	CurrentValue = false,
	Flag = "Forge_KillAuraSkillZ",
	Callback = function(v)
		auraSkills[1].enabled = v and true or false
	end,
})

MainFarmTab:CreateToggle({
	Name = "Skill X (7.5s cooldown)",
	CurrentValue = false,
	Flag = "Forge_KillAuraSkillX",
	Callback = function(v)
		auraSkills[2].enabled = v and true or false
	end,
})

-- Mobs ESP
local mobEspObjects = {}

local function clearMobsESP()
	for _, data in pairs(mobEspObjects) do
		if data.highlight then pcall(function() data.highlight:Destroy() end) end
		if data.billboard then pcall(function() data.billboard:Destroy() end) end
		if data.beam then pcall(function() data.beam:Destroy() end) end
		if data.attachment then pcall(function() data.attachment:Destroy() end) end
	end
	table.clear(mobEspObjects)
end

local function ensureESPForMob(mobInfo)
	local model = mobInfo.model
	if not model or not model.Parent then return end
	if mobEspObjects[model] then return end
	local hrp = mobInfo.hrp
	if not (hrp and hrp:IsA("BasePart")) then return end
	
	-- Colorful highlight with glow effect
	local highlight = Instance.new("Highlight")
	highlight.FillColor = Color3.fromRGB(255, 0, 0)
	highlight.OutlineColor = Color3.fromRGB(255, 255, 0)
	highlight.FillTransparency = 0.2
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Enabled = true
	
	-- Parent to the actual visible parts, not just the container
	highlight.Adornee = model
	
	highlight.Parent = workspace 
    
	-- Animated beam from mob to sky
	local attachment0 = Instance.new("Attachment")
	attachment0.Parent = hrp
	attachment0.Position = Vector3.new(0, 2, 0)
	
	local attachment1 = Instance.new("Attachment")
	attachment1.Parent = hrp
	attachment1.Position = Vector3.new(0, 20, 0)
	
	local beam = Instance.new("Beam")
	beam.Attachment0 = attachment0
	beam.Attachment1 = attachment1
	beam.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 0, 0)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(200, 100, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 100, 255))
	})
	beam.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(0.5, 0.1),
		NumberSequenceKeypoint.new(1, 0.8)
	})
	beam.Width0 = 0.5
	beam.Width1 = 2
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	beam.TextureMode = Enum.TextureMode.Wrap
	beam.TextureSpeed = 1
	beam.Parent = hrp
	
	-- Enhanced billboard with gradient background
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.new(0, 150, 0, 50)
	billboard.Adornee = hrp
	billboard.AlwaysOnTop = true
	billboard.MaxDistance = 1000
	billboard.StudsOffset = Vector3.new(0, 5, 0)
	billboard.Parent = model
	
	-- Background frame with rounded corners
	local bg = Instance.new("Frame")
	bg.Size = UDim2.new(1, 0, 1, 0)
	bg.BackgroundColor3 = Color3.fromRGB(20, 20, 30)
	bg.BackgroundTransparency = 0.3
	bg.BorderSizePixel = 0
	bg.Parent = billboard
	
	local bgCorner = Instance.new("UICorner")
	bgCorner.CornerRadius = UDim.new(0, 8)
	bgCorner.Parent = bg
	
	local bgGradient = Instance.new("UIGradient")
	bgGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(50, 50, 80)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(20, 20, 40))
	})
	bgGradient.Rotation = 90
	bgGradient.Parent = bg
	
	-- Glowing border
	local border = Instance.new("UIStroke")
	border.Color = Color3.fromRGB(255, 0, 0)
	border.Thickness = 2
	border.Transparency = 0
	border.Parent = bg
	
	-- Mob type label with better styling
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -10, 0.6, 0)
	label.Position = UDim2.new(0, 5, 0.1, 0)
	label.BackgroundTransparency = 1
	label.Text = tostring(mobInfo.mobType)
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.TextStrokeTransparency = 0.5
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.Parent = bg
	
	-- Distance label
	local distLabel = Instance.new("TextLabel")
	distLabel.Size = UDim2.new(1, -10, 0.3, 0)
	distLabel.Position = UDim2.new(0, 5, 0.65, 0)
	distLabel.BackgroundTransparency = 1
	distLabel.Text = "..."
	distLabel.TextColor3 = Color3.fromRGB(100, 255, 200)
	distLabel.TextStrokeTransparency = 0.5
	distLabel.TextScaled = true
	distLabel.Font = Enum.Font.Gotham
	distLabel.Parent = bg
	
	mobEspObjects[model] = {
		highlight = highlight,
		billboard = billboard,
		beam = beam,
		attachment = attachment0,
		distLabel = distLabel,
		hrp = hrp,
	}
end

local function updateMobsESP()
	if not mobFarm.mobsESPEnabled then
		clearMobsESP()
		return
	end
	local mobs = collectMobs(listToSet(mobFarm.selectedMobs))
	for _, info in ipairs(mobs) do
		ensureESPForMob(info)
	end
	
	-- Update distances
	local hrp = getHumanoidRootPart()
	if hrp then
		for model, data in pairs(mobEspObjects) do
			if data.distLabel and data.hrp and data.hrp.Parent then
				local dist = (data.hrp.Position - hrp.Position).Magnitude
				data.distLabel.Text = string.format("%.0f studs", dist)
			end
		end
	end
end

MainFarmTab:CreateToggle({
	Name = "Mobs ESP",
	CurrentValue = false,
	Flag = "Forge_MobsESP",
	Callback = function(v)
		mobFarm.mobsESPEnabled = v and true or false
		if not mobFarm.mobsESPEnabled then
			clearMobsESP()
		else
			updateMobsESP()
		end
	end,
})

-- Periodic ESP refresh
task.spawn(function()
	while not unloadState.unloaded do
		if oreFarm.rocksESPEnabled then
			updateRocksESP()
		end
		if mobFarm.mobsESPEnabled then
			updateMobsESP()
		end
		updatePickaxeInfoFromGui()
		wait(0.5)
	end
end)

local ForgeTab = Window:CreateTab("Auto Forge", 4483362458)


-- Minigames only: start a forge yourself, this plays Melt, Pour, mould breaking and Hammer.
-- Uses real mouse input, so hide the Rayfield window (K) while forging.
do
	local VirtualInputManager = game:GetService("VirtualInputManager")
	local GuiService = game:GetService("GuiService")

	local forge = {
		enabled = false,
		running = false,
		noteLead = 0.03, -- seconds to click ahead of the ring meeting the border
		pumpRate = 9,    -- full bellows pumps per second while melting (capped by frame rate, see playMelt)
	}

	local PUMP_MIN_FRAMES = 6 -- every pump is drawn over at least this many frames, so it stays smooth

	ForgeTab:CreateSection("Minigames")

	local StatusParagraph = ForgeTab:CreateParagraph({
		Title = "Status",
		Content = "Idle",
	})

	local lastStatus
	local function setStatus(text)
		if text == lastStatus then return end
		lastStatus = text
		pcall(function()
			StatusParagraph:Set({ Title = "Status", Content = text })
		end)
	end

	-- Real mouse input; tracks the button so it is pressed/released exactly once
	local mouse = { x = 0, y = 0, down = false }

	function mouse.move(x, y)
		mouse.x, mouse.y = x, y
		VirtualInputManager:SendMouseMoveEvent(x, y, game)
	end

	function mouse.press()
		if mouse.down then return end
		mouse.down = true
		VirtualInputManager:SendMouseButtonEvent(mouse.x, mouse.y, 0, true, game, 0)
	end

	function mouse.release()
		if not mouse.down then return end
		mouse.down = false
		VirtualInputManager:SendMouseButtonEvent(mouse.x, mouse.y, 0, false, game, 0)
	end

	function mouse.click(x, y)
		mouse.release()
		mouse.move(x, y)
		mouse.press()
		RunService.RenderStepped:Wait()
		mouse.release()
	end

	-- Screen position of a GUI element's center (input coordinates include the top bar inset)
	local function centerOf(gui)
		local inset = GuiService:GetGuiInset()
		local pos, size = gui.AbsolutePosition, gui.AbsoluteSize
		return pos.X + size.X / 2 + inset.X, pos.Y + size.Y / 2 + inset.Y
	end

	local function isShown(gui)
		local node = gui
		while node and not node:IsA("PlayerGui") do
			if node:IsA("GuiObject") and not node.Visible then return false end
			if node:IsA("LayerCollector") and not node.Enabled then return false end
			node = node.Parent
		end
		return node ~= nil
	end

	local function findMinigame(name)
		local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local forgeGui = playerGui and playerGui:FindFirstChild("Forge")
		local gui = forgeGui and forgeGui:FindFirstChild(name, true)
		if gui and gui:IsA("GuiObject") and isShown(gui) then
			return gui
		end
		return nil
	end

	local function active(gui, started, limit)
		return forge.enabled and isShown(gui) and tick() - started < limit
	end

	-- MELT: grab the bellows and pump up and down until the minigame closes
	local function playMelt(gui)
		local heater = gui:FindFirstChild("Heater")
		local top = heater and heater:FindFirstChild("Top")
		local bar = gui:FindFirstChild("Bar")
		local area = bar and bar:FindFirstChild("Area")
		if not (top and area) then
			setStatus("Melt: Heater.Top or Bar.Area not found")
			return
		end

		local x, y
		local function grab()
			mouse.release()
			x, y = centerOf(top)
			mouse.move(x, y)
			RunService.RenderStepped:Wait()
			mouse.press()
		end
		grab()

		-- Same smooth, full top-to-bottom stroke as before, just quicker. The pump rate follows the slider
		-- but is capped so each pump still spans PUMP_MIN_FRAMES frames; pumping faster than the frame rate
		-- can draw turns into jitter and does not read as a pump. The phase is accumulated, so the handle
		-- never jumps when the rate changes, and the stroke ends are held flat for a moment so every pump
		-- reaches the very top and the very bottom.
		local travel = math.max(heater.AbsoluteSize.Y * 0.6, 120)
		local started = tick()
		local lastFrame = started
		local frameTime = 1 / 60
		local phase = 0
		local rate = forge.pumpRate
		local best, bestAt = area.Size.Y.Scale, tick()
		while active(gui, started, 90) do
			local now = tick()
			local dt = math.clamp(now - lastFrame, 0.001, 0.1)
			lastFrame = now
			frameTime = frameTime * 0.9 + dt * 0.1
			rate = math.min(forge.pumpRate, 1 / (frameTime * PUMP_MIN_FRAMES))
			phase = (phase + dt * rate) % 1
			local wave = phase < 0.5 and phase * 2 or 2 - phase * 2
			local offset = math.clamp(wave * 1.2 - 0.1, 0, 1)
			mouse.move(x, y + travel * offset)

			local progress = area.Size.Y.Scale
			setStatus(string.format("Melting... %d%% (%.1f pumps/s)", math.floor(progress * 100), rate))
			if progress > best + 0.002 then
				best, bestAt = progress, tick()
			elseif progress < 0.99 and tick() - bestAt > 3 then
				grab() -- bar stalled: the grab was lost, take hold again
				best, bestAt = progress, tick()
			end
			RunService.RenderStepped:Wait()
		end
		mouse.release()
	end

	-- POUR: hold = marker rises, release = marker drops. Steer it to the middle of the zone,
	-- looking slightly ahead so momentum doesn't carry it past
	local function playPour(gui)
		local frame = gui:FindFirstChild("Frame")
		local line = frame and frame:FindFirstChild("Line")
		local area = frame and frame:FindFirstChild("Area")
		if not (line and area) then
			setStatus("Pour: Frame.Line or Frame.Area not found")
			return
		end

		local function middle(o)
			return o.AbsolutePosition.Y + o.AbsoluteSize.Y / 2
		end

		setStatus("Pouring...")
		local started = tick()
		local lastY, lastTime = middle(line), tick()
		local velocity = 0
		while active(gui, started, 90) do
			RunService.RenderStepped:Wait()
			local now, lineY = tick(), middle(line)
			local dt = math.max(now - lastTime, 1 / 240)
			velocity = velocity * 0.6 + ((lineY - lastY) / dt) * 0.4
			lastY, lastTime = lineY, now

			-- screen Y grows downward: positive error = marker is below the target
			local err = (lineY + velocity * 0.12) - middle(area)
			local margin = area.AbsoluteSize.Y * 0.05

			mouse.move(centerOf(area)) -- cursor stays inside the zone
			if err > margin then
				mouse.press()
			elseif err < -margin then
				mouse.release()
			end
		end
		mouse.release()
	end

	-- MOULD: lives in workspace.Debris as something with a ClickDetector
	local function findMold()
		local debris = workspace:FindFirstChild("Debris")
		if not debris then return nil end
		for _, obj in ipairs(debris:GetChildren()) do
			if not obj:GetAttribute("IsDestroyed") then
				local detector = obj:FindFirstChildWhichIsA("ClickDetector", true)
				if detector and detector.Parent then
					return detector
				end
			end
		end
		return nil
	end

	local function hitMold(detector)
		if typeof(fireclickdetector) == "function" then
			pcall(fireclickdetector, detector)
			return
		end
		-- no fireclickdetector in this executor: click it on screen
		local part = detector.Parent
		local position
		if part:IsA("BasePart") then
			position = part.Position
		elseif part:IsA("Model") then
			position = part:GetPivot().Position
		end
		if not position then return end
		local point, onScreen = workspace.CurrentCamera:WorldToViewportPoint(position)
		if onScreen then
			mouse.click(point.X, point.Y)
		end
	end

	local function breakMold()
		local started = tick()
		local hits = 0
		local detector = findMold()
		while forge.enabled and detector and tick() - started < 20 do
			hitMold(detector)
			hits = hits + 1
			setStatus("Breaking mould... " .. hits .. " hits")
			task.wait(0.1)
			detector = findMold()
		end
	end

	-- HAMMER: click each note as its ring meets the border
	local function playHammer(gui)
		setStatus("Hammering...")
		local notes = {} -- [circle] = { gap, time, clicked }
		local hits = 0
		local lastMoldHit = 0
		local started = tick()
		while active(gui, started, 90) do
			local sawNote = false
			for _, circle in ipairs(gui:GetDescendants()) do
				if circle.Name == "Circle" and circle:IsA("GuiObject") then
					local border = circle.Parent:FindFirstChild("Border")
					if border and border:IsA("GuiObject") and border.AbsoluteSize.Y > 0 and isShown(circle) then
						sawNote = true
						local now = tick()
						-- 0 = ring and border are the same size
						local gap = (circle.AbsoluteSize.Y - border.AbsoluteSize.Y) / border.AbsoluteSize.Y
						local note = notes[circle]
						if not note then
							notes[circle] = { gap = gap, time = now, clicked = false }
						elseif now > note.time then
							local rate = (gap - note.gap) / (now - note.time)
							local predicted = gap + rate * forge.noteLead
							local closing = math.abs(gap) < math.abs(note.gap)
							local due = closing and (math.abs(predicted) <= 0.04 or predicted * note.gap < 0)
							-- a reused note shows up wide open again
							if note.clicked and math.abs(gap) > math.abs(note.gap) + 0.3 then
								note.clicked = false
							end
							note.gap, note.time = gap, now
							if due and not note.clicked then
								note.clicked = true
								hits = hits + 1
								mouse.click(centerOf(border))
								setStatus("Hammering... " .. hits .. " notes")
							end
						end
					elseif notes[circle] then
						notes[circle] = nil
					end
				end
			end
			-- minigame is up but the mould is still intact
			if not sawNote and hits == 0 and tick() - lastMoldHit > 0.1 then
				local detector = findMold()
				if detector then
					lastMoldHit = tick()
					setStatus("Breaking mould...")
					hitMold(detector)
				end
			end
			RunService.RenderStepped:Wait()
		end
		mouse.release()
	end

	local function runMinigames()
		if forge.running then return end
		forge.running = true
		local moldUntil = 0 -- the mould shows up for a short while after pouring
		while forge.enabled do
			local ok, err = pcall(function()
				local melt = findMinigame("MeltMinigame")
				local pour = findMinigame("PourMinigame")
				local hammer = findMinigame("HammerMinigame")
				if melt then
					playMelt(melt)
				elseif pour then
					playPour(pour)
					moldUntil = tick() + 30
				elseif hammer then
					moldUntil = 0
					playHammer(hammer)
				elseif tick() < moldUntil and findMold() then
					breakMold()
					moldUntil = 0
				else
					setStatus("Waiting for a minigame...")
				end
			end)
			if not ok then
				mouse.release()
				setStatus("Error: " .. tostring(err))
				warn("[Auto Forge] " .. tostring(err))
				task.wait(1)
			end
			task.wait(0.1)
		end
		mouse.release()
		forge.running = false
		setStatus("Stopped")
	end

	ForgeTab:CreateSlider({
		Name = "Hammer Click Lead (ms)",
		Range = { 0, 150 },
		Increment = 5,
		CurrentValue = forge.noteLead * 1000,
		Flag = "AutoForge_NoteLead",
		Callback = function(value)
			forge.noteLead = value / 1000
		end,
	})

	onUnload(function() forge.enabled = false end)

	ForgeTab:CreateToggle({
		Name = "Auto Complete Minigames",
		CurrentValue = false,
		Flag = "AutoForge_Minigames",
		Callback = function(v)
			forge.enabled = v and true or false
			if forge.enabled then
				task.spawn(runMinigames)
			end
		end,
	})

	ForgeTab:CreateSlider({
		Name = "Melt Pump Speed (pumps/s)",
		Range = { 4, 20 },
		Increment = 1,
		CurrentValue = forge.pumpRate,
		Flag = "AutoForge_PumpRate",
		Callback = function(v)
			forge.pumpRate = v
		end,
	})
end


-- Auto Forge 100%: skips Melt/Pour, zeroes hammer note lifetime, sends the Pour/Hammer sequence.
do
	local Players = game:GetService("Players")
	local RS = game:GetService("ReplicatedStorage")
	local SG = game:GetService("StarterGui")

	local lp = Players.LocalPlayer
	local enabled = false
	local loopRunning = false
	local hooked = {} -- [moduleName] = true once its function is wrapped
	local restorers = {}
	onUnload(function()
		enabled = false
		for _, restore in ipairs(restorers) do pcall(restore) end
	end)

	local function n(msg)
		pcall(function()
			SG:SetCore("SendNotification", {
				Title = "Masterwork Forge",
				Text = msg,
				Duration = 3
			})
		end)
		print("[Auto Forge] " .. msg)
	end

	local function forgeGui()
		local s, k = pcall(function()
			return require(RS.Shared.Packages.Knit)
		end)
		if s and k then
			local s2, ui = pcall(function()
				return k.GetController("UIController")
			end)
			if s2 and ui and ui.PlayerGui then
				local g = ui.PlayerGui:FindFirstChild("Forge")
				if g then return g end
			end
		end
		return lp.PlayerGui:FindFirstChild("Forge")
	end

	local function miniUi(name)
		local fg = forgeGui()
		return fg and fg:FindFirstChild(name, true)
	end

	local function hideUi(name)
		local ui = miniUi(name)
		if ui and ui:IsA("GuiObject") then
			pcall(function()
				ui.Visible = false
			end)
		end
	end

	local function controllerRoot()
		local ctrl = RS:FindFirstChild("Controllers")
		local fc = ctrl and ctrl:FindFirstChild("ForgeController")
		return fc or RS:FindFirstChild("ForgeController", true)
	end

	-- Wrap Start on every module; Melt/Pour resolve instantly while enabled
	local function hookStart()
		local fc = controllerRoot()
		if not fc then return end
		for _, mod in ipairs(fc:GetDescendants()) do
			if mod:IsA("ModuleScript") and not mod:GetAttribute("HS") then
				local s, t = pcall(require, mod)
				if s and type(t) == "table" and type(t.Start) == "function" then
					local o = t.Start
					t.Start = function(self, ...)
						if enabled and (mod.Name == "MeltMinigame" or mod.Name == "PourMinigame") then
							hideUi(mod.Name)
							return 0
						end
						return o(self, ...)
					end
					mod:SetAttribute("HS", true)
					hooked[mod.Name] = true
					table.insert(restorers, function()
						t.Start = o
						mod:SetAttribute("HS", nil)
					end)
				end
			end
		end
	end

	-- Separate attribute from hookStart: HammerMinigame has a Start too, and sharing one flag
	-- would make this hook bail out before CreateNote was ever wrapped
	local function hookNotes()
		local fc = controllerRoot()
		local hmod = fc and fc:FindFirstChild("HammerMinigame", true)
		if not hmod or hmod:GetAttribute("HC") then return end
		local s, t = pcall(require, hmod)
		if s and type(t) == "table" and type(t.CreateNote) == "function" then
			local o = t.CreateNote
			t.CreateNote = function(...)
				local a = {...}
				if enabled and type(a[2]) == "table" and a[2].Lifetime then
					a[2].Lifetime = 0
				end
				return o(table.unpack(a))
			end
			hmod:SetAttribute("HC", true)
			hooked["CreateNote"] = true
			table.insert(restorers, function()
				t.CreateNote = o
				hmod:SetAttribute("HC", nil)
			end)
		end
	end

	local function sendSequence()
		local hg = miniUi("HammerMinigame")
		if not (hg and hg:IsA("GuiObject") and hg.Visible) then return end

		local debris = workspace:FindFirstChild("Debris")
		local mold = debris and debris:FindFirstChild("Mold")
		local click = mold and mold:FindFirstChildOfClass("ClickDetector")
		if click and typeof(fireclickdetector) == "function" then
			for _ = 1, 3 do
				pcall(function()
					fireclickdetector(click)
				end)
				task.wait(0.08)
			end
		end

		local ok, rf = pcall(function()
			return RS.Shared.Packages.Knit.Services.ForgeService.RF.ChangeSequence
		end)
		if not ok or not rf then
			n("ChangeSequence remote not found")
			task.wait(2)
			return
		end

		local now = workspace:GetServerTimeNow()
		pcall(function()
			rf:InvokeServer("Pour", {
				ClientTime = now,
				InContact = true
			})
		end)
		task.wait(0.15)
		pcall(function()
			rf:InvokeServer("Hammer", {
				ClientTime = now + 4.02
			})
		end)
	end

	-- hooks keep installing in the background from load, so they exist before a forge begins
	task.spawn(function()
		while not unloadState.unloaded do
			pcall(hookStart)
			pcall(hookNotes)
			task.wait(1.5)
		end
	end)

	local function startLoop()
		if loopRunning then return end
		loopRunning = true
		task.spawn(function()
			while enabled do
				task.wait(0.35)
				pcall(sendSequence)
			end
			loopRunning = false
		end)
	end

	ForgeTab:CreateSection("Instant Forge")

	ForgeTab:CreateToggle({
		Name = "Auto Forge 100%",
		CurrentValue = false,
		Flag = "AutoForge_Instant",
		Callback = function(v)
			enabled = v and true or false
			if not enabled then return end

			pcall(hookStart)
			pcall(hookNotes)
			startLoop()

			if not controllerRoot() then
				n("ForgeController not found - hooks off, remote loop only")
			else
				n(string.format(
					"Auto Forge 100%% ON | Melt:%s Pour:%s Notes:%s",
					hooked["MeltMinigame"] and "ok" or "no",
					hooked["PourMinigame"] and "ok" or "no",
					hooked["CreateNote"] and "ok" or "no"
				))
			end
		end,
	})
end

-- AUTO POTIONS

-- OPEN FORGE MENU (button)
-- Researched flow (bloxinformer / nerdschalk guides): you stand at the Forge (centre of Stonewake's Cross) and
-- interact with the crucible. That opens the forging menu, where you pick ores (and Weapon or Armor), press
-- Forge, and the Melt, Pour and Hammer minigames follow.
-- The button opens that menu from wherever you are, without moving you:
--   1. it finds the crucible's ProximityPrompt (by name, or the one you used last time) and fires it with its
--      range limits lifted on your side only, then puts the prompt's settings back;
--   2. if that doesn't open it, it tries the game's own Open...Forge style functions on its Knit controllers.
-- Picking ores and pressing Forge is still up to you.
do
	local ProximityPromptService = game:GetService("ProximityPromptService")

	local SAVE_FOLDER = "TheForgeBotFarm"
	local SAVE_PATH = SAVE_FOLDER .. "/crucible.json"

	local forgeOpen = {
		busy = false,
		prompt = nil, -- the crucible's ProximityPrompt (found by name, or learned)
		pos = nil,    -- where the crucible is, remembered so it can be streamed in from far away
	}

	-- the crucible's position is remembered between sessions
	pcall(function()
		if type(isfile) == "function" and type(readfile) == "function" and isfile(SAVE_PATH) then
			local data = HttpService:JSONDecode(readfile(SAVE_PATH))
			if type(data) == "table" and tonumber(data.x) and tonumber(data.y) and tonumber(data.z) then
				forgeOpen.pos = Vector3.new(data.x, data.y, data.z)
			end
		end
	end)

	local function rememberPosition(pos)
		if not pos then return end
		forgeOpen.pos = pos
		pcall(function()
			if type(writefile) ~= "function" then return end
			if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder(SAVE_FOLDER) then
				makefolder(SAVE_FOLDER)
			end
			writefile(SAVE_PATH, HttpService:JSONEncode({ x = pos.X, y = pos.Y, z = pos.Z }))
		end)
	end

	local function notify(text)
		pcall(function()
			Rayfield:Notify({ Title = "Forge Menu", Content = text, Duration = 5 })
		end)
	end

	-- a gui element only counts if it and everything above it is actually showing
	local function guiShown(inst)
		local node = inst
		while node and node ~= game do
			if node:IsA("GuiObject") and not node.Visible then return false end
			if node:IsA("ScreenGui") and not node.Enabled then return false end
			node = node.Parent
		end
		return true
	end

	-- the "Select Ores" screen of the forging menu is up
	local function isForgeMenuOpen()
		local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		if not pg then return false end
		for _, d in ipairs(pg:GetDescendants()) do
			if d:IsA("TextLabel") or d:IsA("TextButton") then
				local t = d.Text
				if t ~= "" and string.lower(t):find("select ore", 1, true) and guiShown(d) then
					return true
				end
			end
		end
		return false
	end

	local function promptPosition(prompt)
		local parent = prompt.Parent
		if not parent then return nil end
		if parent:IsA("BasePart") then return parent.Position end
		if parent:IsA("Attachment") then return parent.WorldPosition end
		if parent:IsA("Model") then return parent:GetPivot().Position end
		local part = parent:FindFirstAncestorWhichIsA("BasePart")
		return part and part.Position or nil
	end

	local GOOD_WORDS = { { "crucible", 6 }, { "forge", 3 }, { "smelt", 3 }, { "furnace", 3 } }
	local BAD_WORDS = { "anvil", "potion", "rune", "sell", "shop", "merchant", "quest", "enhance", "upgrade" }

	-- lower-case text describing a prompt: its own texts plus the names of what it sits on
	local function describePrompt(prompt)
		local parts = { prompt.ObjectText, prompt.ActionText, prompt.Name }
		local node = prompt.Parent
		for _ = 1, 4 do
			if not node or node == workspace then break end
			table.insert(parts, node.Name)
			node = node.Parent
		end
		return string.lower(table.concat(parts, " "))
	end

	local function findCruciblePrompt()
		local hrp = getHumanoidRootPart()
		local best, bestScore, bestDist
		for _, d in ipairs(workspace:GetDescendants()) do
			if d:IsA("ProximityPrompt") then
				local text = describePrompt(d)
				local score = 0
				for _, word in ipairs(GOOD_WORDS) do
					if text:find(word[1], 1, true) then score = score + word[2] end
				end
				for _, word in ipairs(BAD_WORDS) do
					if text:find(word, 1, true) then score = score - 10 end
				end
				if score > 0 then
					local pos = promptPosition(d)
					local dist = (hrp and pos) and (hrp.Position - pos).Magnitude or math.huge
					if not best or score > bestScore or (score == bestScore and dist < bestDist) then
						best, bestScore, bestDist = d, score, dist
					end
				end
			end
		end
		return best
	end

	local function triggerPrompt(prompt)
		if type(fireproximityprompt) == "function" then
			if pcall(fireproximityprompt, prompt) then return true end
		end
		-- no executor helper: hold the prompt the way a player would
		return pcall(function()
			prompt:InputHoldBegin()
			task.wait((prompt.HoldDuration or 0) + 0.1)
			prompt:InputHoldEnd()
		end)
	end

	-- fire the prompt from where you stand: lift its range / line-of-sight / hold limits on this client only,
	-- fire it, then put every setting back
	local function fireFromHere(prompt)
		local lifted = { MaxActivationDistance = 100000, RequiresLineOfSight = false, HoldDuration = 0, Enabled = true }
		local original = {}
		for name, value in pairs(lifted) do
			pcall(function()
				original[name] = prompt[name]
				prompt[name] = value
			end)
		end
		local fired = triggerPrompt(prompt)
		task.wait(1.2)
		for name, value in pairs(original) do
			pcall(function() prompt[name] = value end)
		end
		return fired
	end

	-- the game's own way in, if its Knit controllers expose one (something like OpenForge / OpenCrucibleMenu)
	local function tryControllerOpen()
		local ok, knit = pcall(function()
			return require(ReplicatedStorage.Shared.Packages.Knit)
		end)
		if not (ok and type(knit) == "table" and type(knit.GetController) == "function") then return false end
		for _, controllerName in ipairs({ "ForgeController", "UIController" }) do
			local okc, controller = pcall(knit.GetController, controllerName)
			if okc and type(controller) == "table" then
				for key, value in pairs(controller) do
					if type(key) == "string" and type(value) == "function" then
						local lower = string.lower(key)
						if lower:find("open", 1, true) and (lower:find("forge", 1, true)
							or lower:find("crucible", 1, true) or lower:find("smelt", 1, true)) then
							pcall(value, controller)
							task.wait(0.8)
							if isForgeMenuOpen() then return true end
						end
					end
				end
			end
		end
		return false
	end

	-- the crucible's prompt, streamed in first if the world around it isn't loaded where you are
	local function locatePrompt()
		local prompt = forgeOpen.prompt
		if prompt and prompt.Parent then return prompt end
		prompt = findCruciblePrompt()
		if not prompt and forgeOpen.pos then
			pcall(function() LocalPlayer:RequestStreamAroundAsync(forgeOpen.pos, 5) end)
			prompt = findCruciblePrompt()
		end
		forgeOpen.prompt = prompt
		if prompt then rememberPosition(promptPosition(prompt)) end
		return prompt
	end

	local function openForgeMenu()
		if forgeOpen.busy then return end
		forgeOpen.busy = true
		pcall(function()
			if isForgeMenuOpen() then
				notify("The forge menu is already open")
				return
			end

			local prompt = locatePrompt()
			if not prompt then
				notify("Can't find the crucible from here. Open the forge menu yourself once, near it, and it will be remembered.")
				return
			end

			-- 1. from where you stand
			fireFromHere(prompt)
			if isForgeMenuOpen() then return end

			-- 2. the game's own open function
			if tryControllerOpen() then return end

			notify("Couldn't open the forge menu from here. The game may need you next to the crucible.")
		end)
		forgeOpen.busy = false
	end

	-- learn from the player: if they use a prompt and the menu opens, that prompt is the crucible
	local learnConn = ProximityPromptService.PromptTriggered:Connect(function(prompt, player)
		if player ~= LocalPlayer or prompt == forgeOpen.prompt then return end
		local wasOpen = isForgeMenuOpen()
		task.delay(1.2, function()
			if not wasOpen and isForgeMenuOpen() then
				forgeOpen.prompt = prompt
				rememberPosition(promptPosition(prompt))
			end
		end)
	end)
	onUnload(function()
		learnConn:Disconnect()
	end)

	ForgeTab:CreateSection("Forge Menu")

	ForgeTab:CreateButton({
		Name = "Open Forge Menu",
		Callback = function()
			task.spawn(openForgeMenu)
		end,
	})
end

local AutoTab = Window:CreateTab("Auto", 4483362458)
local AutoPotSection = AutoTab:CreateSection("auto use poitions")

local autoPotions = {
	enabled = false,
	running = false,
	selected = {},
	defaultDuration = 300, -- seconds a potion is assumed to last when the game doesn't say
	drinkWait = 1.5,       -- seconds to wait for the drink when no drink animation can be detected
	usedAt = {},           -- [potionName] = clock of the last successful drink
	retryAt = {},          -- [potionName] = clock before which a failed drink isn't retried
}

local AutoPotStatus = AutoTab:CreateParagraph({
	Title = "Potions Status",
	Content = "Idle",
})

local lastPotionStatus
local function setPotionStatus(text)
	if text == lastPotionStatus then return end
	lastPotionStatus = text
	if AutoPotStatus then
		pcall(function()
			AutoPotStatus:Set({
				Title = "Potions Status",
				Content = text,
			})
		end)
	end
end

local function potionFolder()
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local extras = assets and assets:FindFirstChild("Extras")
	return extras and extras:FindFirstChild("Potion")
end

local function buildPotionOptions()
	local names = {}
	local folder = potionFolder()
	if folder then
		for _, inst in ipairs(folder:GetChildren()) do
			if inst.Name and typeof(inst.Name) == "string" then
				table.insert(names, inst.Name)
			end
		end
	end
	table.sort(names)
	return names
end

local potionOptions = buildPotionOptions()

AutoTab:CreateDropdown({
	Name = "Potions to Auto-Use",
	Options = potionOptions,
	MultipleOptions = true,
	CurrentOption = autoPotions.selected,
	Flag = "Auto_Potions_List",
	Callback = function(opts)
		if type(opts) == "table" and #opts > 0 then
			autoPotions.selected = opts
		else
			autoPotions.selected = {}
		end
	end,
})

AutoTab:CreateSlider({
	Name = "Default Potion Duration (s)",
	Range = { 30, 3600 },
	Increment = 30,
	Suffix = "s",
	CurrentValue = autoPotions.defaultDuration,
	Flag = "Auto_Potions_Duration",
	Callback = function(v)
		autoPotions.defaultDuration = v
	end,
})

AutoTab:CreateSlider({
	Name = "Drink Wait if No Animation (s)",
	Range = { 0, 5 },
	Increment = 0.5,
	Suffix = "s",
	CurrentValue = autoPotions.drinkWait,
	Flag = "Auto_Potions_DrinkWait",
	Callback = function(v)
		autoPotions.drinkWait = v
	end,
})

-- How long a drink lasts: read from the potion's own data when it has any, otherwise the slider value
local POTION_DURATION_KEYS = { "Duration", "BuffDuration", "Time", "Length", "Lifetime" }
local function potionDuration(name)
	local folder = potionFolder()
	local template = folder and folder:FindFirstChild(name)
	if template then
		for _, key in ipairs(POTION_DURATION_KEYS) do
			local v = tonumber(template:GetAttribute(key))
			if not v then
				local child = template:FindFirstChild(key, true)
				if child and child:IsA("ValueBase") then
					v = tonumber(child.Value)
				end
			end
			if v and v > 0 and v < 86400 then return v end
		end
	end
	return autoPotions.defaultDuration
end

-- Text of any "Active Boosts" style label on screen, lower-cased, refreshed every few seconds. If a potion's
-- full name shows up in it, that potion is already running and gets left alone.
local boostCache = { text = "", at = 0 }
local function boostsText()
	local now = tick()
	if now - boostCache.at < 3 then return boostCache.text end
	boostCache.at = now
	local found = {}
	local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if pg then
		for _, d in ipairs(pg:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible then
				local t = d.Text
				if t ~= "" and (t:find("Boost", 1, true) or t:find("Buff", 1, true)) then
					table.insert(found, string.lower(t))
				end
			end
		end
	end
	boostCache.text = table.concat(found, " | ")
	return boostCache.text
end

local function potionTimeLeft(name)
	local usedAt = autoPotions.usedAt[name]
	if not usedAt then return nil end
	local left = potionDuration(name) - (tick() - usedAt)
	return left > 0 and left or nil
end

local function isPotionActive(name)
	if potionTimeLeft(name) then return true end
	return boostsText():find(string.lower(name), 1, true) ~= nil
end

local function formatSeconds(seconds)
	seconds = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- Equips the potion, uses it and waits for the drink animation to play out before touching anything else,
-- then puts back whatever was in hand. The farms hold still meanwhile (potionState.drinking), so nothing
-- swaps the tool and cuts the drink short. Returns true on success, false plus a reason otherwise
-- ("missing" means it isn't in the backpack, which is not an error).
local function drinkPotion(name)
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local backpack = LocalPlayer:FindFirstChild("Backpack")
	local tool = (backpack and backpack:FindFirstChild(name)) or (char and char:FindFirstChild(name))
	if not (hum and tool and tool:IsA("Tool")) then return false, "missing" end

	local rfOk, rf = pcall(function()
		return ReplicatedStorage.Shared.Packages.Knit.Services.ToolService.RF.ToolActivated
	end)
	if not (rfOk and rf) then return false, "remote" end

	local stillOn = function() return autoPotions.enabled and not unloadState.unloaded end
	local success, reason = false, "failed"

	potionState.drinking = true
	local ran = pcall(function()
		local previous = char:FindFirstChildOfClass("Tool")

		-- 1. get the potion into your hand
		if previous ~= tool then
			pcall(function() hum:EquipTool(tool) end)
			local t0 = tick()
			while tool.Parent ~= char and tick() - t0 < 1 do
				task.wait(0.03)
			end
		end

		-- 2. let the equip animation finish, so it isn't mistaken for the drink
		waitActionIdle(1, 0.08, stillOn)

		-- 3. drink
		local before = playingActionTracks()
		local invoked, result = pcall(function()
			return rf:InvokeServer(name)
		end)

		if invoked and result ~= false then
			success = true

			-- 4. wait for the drink animation to start, then for it to end
			local started = false
			local deadline = tick() + 0.8
			while not started and tick() < deadline and stillOn() do
				for track in pairs(playingActionTracks()) do
					if not before[track] then started = true end
				end
				if not started then task.wait(0.03) end
			end
			if started then
				waitActionIdle(8, 0.2, stillOn)
			elseif (tonumber(autoPotions.drinkWait) or 0) > 0 then
				-- no animation detected: wait out a fixed time instead
				local t0 = tick()
				while tick() - t0 < autoPotions.drinkWait and stillOn() do
					task.wait(0.05)
				end
			end
		end

		-- 5. back to what you were holding (the weapon / pickaxe), or empty-handed if nothing was
		if previous and previous ~= tool and previous.Parent then
			pcall(function() hum:EquipTool(previous) end)
		elseif not previous and tool.Parent == char then
			pcall(function() hum:UnequipTools() end)
		end
	end)
	potionState.drinking = false

	if ran and success then return true end
	return false, reason
end

local function autoPotionLoop()
	if autoPotions.running then return end
	autoPotions.running = true
	setPotionStatus("Auto potions running...")

	while autoPotions.enabled do
		if #autoPotions.selected == 0 then
			setPotionStatus("No potions selected")
		else
			local lines = {}
			for _, potionName in ipairs(autoPotions.selected) do
				if not autoPotions.enabled then break end
				local now = tick()
				if isPotionActive(potionName) then
					local left = potionTimeLeft(potionName)
					table.insert(lines, potionName .. ": active" .. (left and (" (" .. formatSeconds(left) .. " left)") or ""))
				elseif (autoPotions.retryAt[potionName] or 0) > now then
					table.insert(lines, potionName .. ": failed, retrying soon")
				else
					setPotionStatus("Drinking " .. potionName .. "...")
					local used, reason = drinkPotion(potionName)
					if used then
						autoPotions.usedAt[potionName] = tick()
						autoPotions.retryAt[potionName] = nil
						table.insert(lines, potionName .. ": used")
						task.wait(0.3)
					elseif reason == "missing" then
						table.insert(lines, potionName .. ": none in backpack")
					else
						autoPotions.retryAt[potionName] = tick() + 10
						table.insert(lines, potionName .. ": failed (" .. tostring(reason) .. ")")
					end
				end
			end
			setPotionStatus(#lines > 0 and table.concat(lines, "\n") or "Idle")
		end
		task.wait(1)
	end

	autoPotions.running = false
	setPotionStatus("Auto potions stopped")
end

AutoTab:CreateToggle({
	Name = "Enable Auto Potions",
	CurrentValue = false,
	Flag = "Auto_Potions_Enable",
	Callback = function(v)
		autoPotions.enabled = v and true or false
		if autoPotions.enabled then
			setPotionStatus("Starting auto potions...")
			task.spawn(autoPotionLoop)
		else
			setPotionStatus("Stopped")
		end
	end,
})

AutoTab:CreateButton({
	Name = "Reset Potion Timers",
	Callback = function()
		table.clear(autoPotions.usedAt)
		table.clear(autoPotions.retryAt)
		boostCache.at = 0
	end,
})

-- AUTO PLAYER MOVEMENT

local autoMovement = {
	alwaysRun = false,
	autoDodge = false,
}

local AutoMoveSection = AutoTab:CreateSection("auto player movement")

local function runCharacter()
	pcall(function()
		local CharacterService = Knit.GetService("CharacterService")
		CharacterService:Run()
	end)
end

local function stopRunCharacter()
	pcall(function()
		local CharacterService = Knit.GetService("CharacterService")
		CharacterService:StopRun()
	end)
end

local function dashAwayFromTarget(humanoid, hrp, targetPart)
	if not (humanoid and hrp and targetPart) then return end
	pcall(function()
		local CharacterService = Knit.GetService("CharacterService")
		local toEnemy = (targetPart.Position - hrp.Position)
		local flat = Vector3.new(toEnemy.X, 0, toEnemy.Z)
		if flat.Magnitude < 0.1 then return end
		local away = -flat.Unit
		local rootCF = hrp.CFrame
		local look = rootCF.LookVector
		local right = rootCF.RightVector
		look = Vector3.new(look.X, 0, look.Z).Unit
		right = Vector3.new(right.X, 0, right.Z).Unit
		local dotL = look:Dot(away)
		local dotR = right:Dot(away)
		local dir, sign
		if math.abs(dotL) >= math.abs(dotR) then
			if dotL >= 0 then
				dir, sign = "LookVector", "+"
			else
				dir, sign = "LookVector", "-"
			end
		else
			if dotR >= 0 then
				dir, sign = "RightVector", "+"
			else
				dir, sign = "RightVector", "-"
			end
		end
		CharacterService:Dash(dir, sign)
	end)
end

local autoMovementRunning = false

local function autoMovementLoop()
	if autoMovementRunning then return end
	autoMovementRunning = true
	local lastHealth
	local lastDodgeTime = 0
	while autoMovement.alwaysRun or autoMovement.autoDodge do
		local char = LocalPlayer and LocalPlayer.Character or nil
		local humanoid = char and char:FindFirstChildOfClass("Humanoid") or nil
		local hrp = char and char:FindFirstChild("HumanoidRootPart") or nil
		if humanoid and hrp then
			local health = humanoid.Health
			if autoMovement.alwaysRun and humanoid.MoveDirection.Magnitude > 0.1 then
				runCharacter()
			end
			if autoMovement.autoDodge and lastHealth and health < lastHealth - 0.5 and health > 0 then
				if time() - lastDodgeTime > 1 then
					local nearestPart
					local nearestDist = math.huge
					for _, model in ipairs(workspace.Living:GetChildren()) do
						if model:IsA("Model") and model ~= char then
							local part = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
							if part then
								local d = (part.Position - hrp.Position).Magnitude
								if d < nearestDist then
									nearestDist = d
									nearestPart = part
								end
							end
						end
					end
					if nearestPart and nearestDist < 60 then
						dashAwayFromTarget(humanoid, hrp, nearestPart)
						lastDodgeTime = time()
					end
				end
			end
			lastHealth = health
		else
			lastHealth = nil
		end
		wait(0.1)
	end
	autoMovementRunning = false
end

AutoTab:CreateToggle({
	Name = "Always Run",
	CurrentValue = false,
	Flag = "Auto_Move_AlwaysRun",
	Callback = function(v)
		autoMovement.alwaysRun = v
		if not v then
			stopRunCharacter()
		end
		if autoMovement.alwaysRun or autoMovement.autoDodge then
			spawn(autoMovementLoop)
		end
	end,
})

AutoTab:CreateToggle({
	Name = "Auto Dodge (dash on hit)",
	CurrentValue = false,
	Flag = "Auto_Move_AutoDodge",
	Callback = function(v)
		autoMovement.autoDodge = v
		if autoMovement.alwaysRun or autoMovement.autoDodge then
			spawn(autoMovementLoop)
		end
	end,
})

-- Full ore list from game data (used by Auto Sell)
local oreOptions = {}
do
	local ok, arr = pcall(function()
		return Utils.FormArrayFromNames(Ore)
	end)
	if ok and type(arr) == "table" then
		for _, name in ipairs(arr) do
			if type(name) == "string" then
				table.insert(oreOptions, name)
			end
		end
	else
		for name in pairs(Ore) do
			if type(name) == "string" then
				table.insert(oreOptions, name)
			end
		end
	end
	table.sort(oreOptions)
end

local AutoSellTab = Window:CreateTab("Auto Sell", 4483362458)

local autoSell = {
	enabled = false,
	selectedOres = {},      -- From the static ore list
	selectedInvItems = {},  -- From the dynamic inventory list
	interval = 10,
	sellAmount = 100,
}

-- Initial options for dynamic list
local currentInvOptions = {"Click Refresh Inventory"}

local function getInventoryFromUI()
	local inv = {}
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then return inv end
	
	-- Specific path provided by user:
	-- Menu.Frame.Frame.Menus.Stash.Background.[ItemName].Main.Quantity / .ItemName
	local menu = pg:FindFirstChild("Menu")
	local frame1 = menu and menu:FindFirstChild("Frame")
	local frame2 = frame1 and frame1:FindFirstChild("Frame")
	local menus = frame2 and frame2:FindFirstChild("Menus")
	local stash = menus and menus:FindFirstChild("Stash")
	local container = stash and stash:FindFirstChild("Background")
	
	if not container then 
		container = stash 
	end
	
	if not container then
		if autoSell.enabled then
			print("[Forge] Debug: Could not find Stash UI at PlayerGui.Menu.Frame.Frame.Menus.Stash.Background")
		end
		return inv 
	end
	
	for _, itemFrame in ipairs(container:GetChildren()) do
		local main = itemFrame:FindFirstChild("Main")
		if main then
			local nameLbl = main:FindFirstChild("ItemName")
			local qtyLbl = main:FindFirstChild("Quantity")
			
			if nameLbl and qtyLbl and nameLbl:IsA("TextLabel") and qtyLbl:IsA("TextLabel") then
				local name = nameLbl.Text
				local qtyStr = qtyLbl.Text -- e.g. "x32"
				local qty = tonumber(qtyStr:match("%d+")) or 0
				
				if name and name ~= "" and qty > 0 then
					inv[name] = qty
				end
			end
		end
	end
	
	return inv
end

local InvDropdown -- Forward declaration

local function RefreshInventoryList()
	local inv = getInventoryFromUI()
	local options = {}
	for name, _ in pairs(inv) do
		table.insert(options, name)
	end
	table.sort(options)
	
	if #options == 0 then
		options = {"No items found (Open Stash)"}
	end
	
	currentInvOptions = options
	
	if InvDropdown then
		-- Use Refresh to update the list of options
		InvDropdown:Refresh(currentInvOptions, {})
	end
	print("[Forge] Refreshed inventory list. Found " .. #options .. " items.")
end

local function performAutoSell()
	local inv = getInventoryFromUI()
	local basket = {}
	local hasItems = false
	
	-- Combine selections from both dropdowns
	local selectedSet = listToSet(autoSell.selectedOres)
	local invSet = listToSet(autoSell.selectedInvItems)
	
	-- Helper to check if item is selected in either list
	local function isSelected(name)
		if selectedSet[name] then return true end
		if invSet[name] then return true end
		-- Handle "Any" from ore list
		if selectedSet["Any"] then
			for _, v in ipairs(oreOptions) do
				if v == name then return true end
			end
		end
		return false
	end
	
	local batchSize = tonumber(autoSell.sellAmount) or 100
	
	for itemName, amount in pairs(inv) do
		if isSelected(itemName) and amount > 0 then
			local sellQty = math.min(amount, batchSize)
			if sellQty > 0 then
				basket[itemName] = sellQty
				hasItems = true
			end
		end
	end
	
	if hasItems then
		local args = {
			"SellConfirm",
			{
				Basket = basket
			}
		}
		
		print("[Forge] Attempting to sell:", HttpService:JSONEncode(basket))
		
		local rs = game:GetService("ReplicatedStorage")
		local shared = rs:WaitForChild("Shared", 2)
		local packages = shared and shared:WaitForChild("Packages", 2)
		local knit = packages and packages:WaitForChild("Knit", 2)
		local services = knit and knit:WaitForChild("Services", 2)
		local dialogue = services and services:WaitForChild("DialogueService", 2)
		local rf = dialogue and dialogue:WaitForChild("RF", 2)
		local runCmd = rf and rf:WaitForChild("RunCommand", 2)
			
		if runCmd then
			pcall(function()
				runCmd:InvokeServer(unpack(args))
				print("[Forge] Sell command sent!")
			end)
		else
			warn("[Forge] Failed to find DialogueService RunCommand remote!")
		end
	end
end

AutoSellTab:CreateToggle({
	Name = "Enable Auto Sell",
	CurrentValue = false,
	Flag = "Forge_AutoSellEnabled",
	Callback = function(v)
		autoSell.enabled = v
		if v then
			task.spawn(function()
				while autoSell.enabled do
					performAutoSell()
					task.wait(autoSell.interval or 10)
				end
			end)
		end
	end,
})

-- Dropdown 1: Pre-defined Ores
AutoSellTab:CreateDropdown({
	Name = "Ores to Auto Sell (Pre-select)",
	Options = oreOptions,
	MultipleOptions = true,
	CurrentOption = autoSell.selectedOres,
	Flag = "Forge_AutoSellOres",
	Callback = function(opts)
		if type(opts) == "table" then
			autoSell.selectedOres = opts
		end
	end,
})

-- Dropdown 2: Dynamic Inventory
AutoSellTab:CreateButton({
	Name = "Refresh Inventory List",
	Callback = function()
		RefreshInventoryList()
	end,
})

InvDropdown = AutoSellTab:CreateDropdown({
	Name = "Inventory Items to Sell",
	Options = currentInvOptions,
	MultipleOptions = true,
	CurrentOption = {},
	Flag = "Forge_AutoSellInvItems",
	Callback = function(opts)
		if type(opts) == "table" then
			autoSell.selectedInvItems = opts
		end
	end,
})

AutoSellTab:CreateSlider({
	Name = "Sell Amount (Batch Size)",
	Range = { 1, 1000 },
	Increment = 1,
	CurrentValue = 100,
	Flag = "Forge_AutoSellAmount",
	Callback = function(v)
		autoSell.sellAmount = v
	end,
})

AutoSellTab:CreateSlider({
	Name = "Sell Interval (s)",
	Range = { 5, 120 },
	Increment = 5,
	CurrentValue = 10,
	Flag = "Forge_AutoSellInterval",
	Callback = function(v)
		autoSell.interval = v
	end,
})

local SettingsTab = Window:CreateTab("Settings", 4483362458)

-- Anti-AFK (non-mouse) - default enabled
do
    local VirtualInputManager = game:GetService("VirtualInputManager")
    local ContextActionService = game:GetService("ContextActionService")

    local antiAfk = {
        enabled = true,
        running = false,
        interval = 60,
        key = Enum.KeyCode.ButtonR3,
        bindName = "PVB_AntiAFK_Sink",
    }

    local function AA_BindSink()
        pcall(function() ContextActionService:UnbindAction(antiAfk.bindName) end)
        pcall(function()
            ContextActionService:BindAction(antiAfk.bindName, function()
                return Enum.ContextActionResult.Sink
            end, false, antiAfk.key)
        end)
    end

    local function AA_UnbindSink()
        pcall(function() ContextActionService:UnbindAction(antiAfk.bindName) end)
    end

    local function AA_Tap()
        pcall(function() VirtualInputManager:SendKeyEvent(true, antiAfk.key, false, game) end)
        task.wait(0.06)
        pcall(function() VirtualInputManager:SendKeyEvent(false, antiAfk.key, false, game) end)
    end

    local function AA_Start()
        if antiAfk.running then return end
        antiAfk.running = true
        AA_BindSink()
        task.spawn(function()
            while antiAfk.enabled do
                AA_Tap()
                local waitFor = (antiAfk.interval or 60) + math.random(-2, 2)
                if waitFor < 10 then waitFor = 10 end
                for _ = 1, waitFor * 10 do
                    if not antiAfk.enabled then break end
                    task.wait(0.1)
                end
            end
            antiAfk.running = false
            AA_UnbindSink()
        end)
    end

    local AntiAFKSection = SettingsTab:CreateSection("Anti-AFK")
    local AntiAfkToggle = SettingsTab:CreateToggle({
        Name = "Enable Anti-AFK",
        CurrentValue = true,
        Flag = "EnableAntiAFK",
        Callback = function(v)
            antiAfk.enabled = v and true or false
            if v then AA_Start() end
        end,
    })
    SettingsTab:CreateSlider({
        Name = "AFK Tap Interval (sec)",
        Range = {30, 180},
        Increment = 5,
        CurrentValue = 60,
        Flag = "AntiAFK_Interval",
        Callback = function(v)
            local n = tonumber(v)
            if n and n >= 10 then antiAfk.interval = n end
        end,
    })

    onUnload(function() antiAfk.enabled = false end)

    -- Ensure default-enabled behavior on first load
    if antiAfk.enabled then AA_Start() end
end


-- AUTO EXECUTE
-- Always on, no menu: after every teleport to another server or place, the executor's queue_on_teleport
-- loads this script again from the link below, and your saved settings come back with it.
-- Rejoining from the Roblox menu doesn't count as a teleport; for that, put the script in your
-- executor's autoexec folder.
do
	local SCRIPT_URL = "https://raw.githubusercontent.com/Ambatron132/Proxy/refs/heads/main/aw.lua"

	local queueTeleport = (type(queue_on_teleport) == "function" and queue_on_teleport)
		or (type(syn) == "table" and type(syn.queue_on_teleport) == "function" and syn.queue_on_teleport)
		or (type(fluxus) == "table" and type(fluxus.queue_on_teleport) == "function" and fluxus.queue_on_teleport)
		or nil

	local loader = string.format([[
		if not game:IsLoaded() then game.Loaded:Wait() end
		task.wait(2)
		loadstring(game:HttpGet(%q))()
	]], SCRIPT_URL)

	if queueTeleport then
		local queued = false
		local teleportConn = LocalPlayer.OnTeleport:Connect(function(state)
			if unloadState.unloaded then return end
			if state == Enum.TeleportState.Failed then
				queued = false
				return
			end
			-- the state fires several times per teleport: queue once, or the script would run twice
			if queued then return end
			queued = true
			pcall(queueTeleport, loader)
		end)
		onUnload(function()
			teleportConn:Disconnect()
		end)
	else
		task.delay(6, function()
			if unloadState.unloaded then return end
			pcall(function()
				Rayfield:Notify({
					Title = "Auto Execute",
					Content = "This executor has no queue_on_teleport. Put the script in your executor's autoexec folder instead.",
					Duration = 6,
				})
			end)
		end)
	end
end

-- UNLOAD
-- Stops every feature, removes everything the script drew, releases held keys, puts the game's hooked
-- functions back, then closes the menu. Also runs automatically if the script is executed again.
do
	local function unloadScript()
		if unloadState.unloaded then return end
		unloadState.unloaded = true

		-- every loop re-checks these, so they wind down on their own
		oreFarm.enabled = false
		oreFarm.rocksESPEnabled = false
		mobFarm.enabled = false
		mobFarm.mobsESPEnabled = false
		killAura.enabled = false
		autoPotions.enabled = false
		autoSell.enabled = false
		for _, fn in ipairs(unloadHooks) do pcall(fn) end

		-- drawings, held keys, render bindings
		pcall(clearRocksESP)
		pcall(clearMobsESP)
		pcall(clearPathLine)
		pcall(sprintOff)
		pcall(function() RunService:UnbindFromRenderStep("ForgeSteer") end)

		-- cancel any walk in progress
		pcall(function()
			local char = LocalPlayer.Character
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			if hum and hrp then hum:MoveTo(hrp.Position) end
		end)

		if forgeEnv.ForgeFarmUnload == unloadScript then
			forgeEnv.ForgeFarmUnload = nil
		end

		-- let the loops and tweens notice, then close the menu
		task.delay(0.4, function()
			pcall(function() Rayfield:Destroy() end)
		end)
	end

	forgeEnv.ForgeFarmUnload = unloadScript

	SettingsTab:CreateSection("Script")
	SettingsTab:CreateButton({
		Name = "Unload Script",
		Callback = unloadScript,
	})
end

-- AUTO SAVE / LOAD CONFIG
-- Rayfield writes the config file by itself whenever a setting changes (every element has a Flag), but it only
-- loads one back when asked. This runs last, once every tab exists, so each saved value finds its control.
pcall(function() Rayfield:LoadConfiguration() end)

end)task.spawn(function()

-- Forge main script
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer or Players.PlayerAdded:Wait()
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Knit = require(Shared:WaitForChild("Packages").Knit)
local Utils = require(Shared:WaitForChild("Utils"))
local Ore = require(Shared:WaitForChild("Data"):WaitForChild("Ore"))

local function getCharacter()
	return LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
end

local function getHumanoidRootPart()
	local char = getCharacter()
	return char:WaitForChild("HumanoidRootPart")
end

local function getHumanoid()
	local char = getCharacter()
	return char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid")
end

-- Unload support: long-running loops check unloadState.unloaded, and every feature that holds state
-- registers its own cleanup with onUnload. Running the script again unloads the previous copy first.
local unloadState = { unloaded = false }
local unloadHooks = {}

-- true while Auto Potions has a potion in hand and is drinking it; the farms wait so they can't swap tools mid-drink
local potionState = { drinking = false }
local function onUnload(fn)
	table.insert(unloadHooks, fn)
end

local forgeEnv = (type(getgenv) == "function" and getgenv()) or _G
if type(forgeEnv.ForgeFarmUnload) == "function" then
	pcall(forgeEnv.ForgeFarmUnload)
	task.wait(0.6)
end

local Rayfield = loadstring(game:HttpGet("https://sirius.menu/rayfield"))()

local Window = Rayfield:CreateWindow({
	Name = "The Forge Farm Menu",
	LoadingTitle = "The Forge BOT Farm",
	LoadingSubtitle = "By Feylim",
	ShowText = "The Forge",
	ToggleUIKeybind = "K",
    Discord = {
      Enabled = true,
      Invite = "wN85KUq6nD",
      RememberJoins = true 
    },
	ConfigurationSaving = {
		Enabled = true,
		FolderName = "TheForgeBotFarm",
		FileName = "TheForgeConfig_V2"
	}
})

local MainFarmTab = Window:CreateTab("Main Farm", 4483362458)

local oreFarm = {
	enabled = false,
	tweenSpeed = 40,
	selectedRockTypes = {},
	selectedOreTypes = {},
	rocksESPEnabled = false,
	pickaxeName = "?",
	pickaxeDamage = 0,
	maxRockTime = 4,
	mineInterval = 0.1,
	scanDistance = 300,
	showPath = true,
	skipOccupied = true,
	skipUnselectedOre = true, -- skip a rock whose showing ores include none of the selected ones
	occupiedWindow = 3, -- seconds a rock stays "taken" after another player last damaged it
}

local killAura = {
	enabled = false,
	running = false,
	engaged = false, -- true while the aura has the weapon out and is hitting something
	lastEngaged = 0, -- tick() of the last aura swing
	ignore = {},     -- [model] = tick() until which a stuck/unkillable target is skipped
	range = 15,
}

local MovementSection = MainFarmTab:CreateSection("Movement Settings")

MainFarmTab:CreateSlider({
	Name = "Scan Distance",
	Range = { 100, 500 },
	Increment = 100,
	CurrentValue = oreFarm.scanDistance,
	Flag = "Forge_ScanDistance",
	Callback = function(value)
		oreFarm.scanDistance = value
	end,
})

--[[MainFarmTab:CreateSlider({
	Name = "Tween Speed",
	Range = { 30, 100 },
	Increment = 10,
	CurrentValue = oreFarm.tweenSpeed,
	Flag = "Forge_TweenSpeed",
	Callback = function(value)
		oreFarm.tweenSpeed = value
	end,
})]]---

MainFarmTab:CreateToggle({
	Name = "Show Path Line",
	CurrentValue = true,
	Flag = "Forge_ShowPath",
	Callback = function(v)
		oreFarm.showPath = v and true or false
	end,
})

MainFarmTab:CreateToggle({
	Name = "Skip Rocks Others Are Mining",
	CurrentValue = true,
	Flag = "Forge_SkipOccupied",
	Callback = function(v)
		oreFarm.skipOccupied = v and true or false
	end,
})

MainFarmTab:CreateSlider({
	Name = "Mined-By-Others Memory (s)",
	Range = { 1, 10 },
	Increment = 1,
	Suffix = "s",
	CurrentValue = oreFarm.occupiedWindow,
	Flag = "Forge_OccupiedWindow",
	Callback = function(value)
		oreFarm.occupiedWindow = value
	end,
})

local AutoFarmSection = MainFarmTab:CreateSection("Auto Farm Ores")

local PickaxeDebugParagraph 

-- Build dropdown options from ReplicatedStorage.Assets.Rocks (master list)
local function buildRockOptions()
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local rocksFolder = assets and assets:FindFirstChild("Rocks")
	local options = {}
	if rocksFolder then
		for _, rock in ipairs(rocksFolder:GetChildren()) do
			if rock.Name and rock.Name ~= "" then
				table.insert(options, rock.Name)
			end
		end
	end
	table.sort(options)
	if #options == 0 then
		warn("[Forge] No rock templates found in ReplicatedStorage.Assets.Rocks")
	end
	return options
end

local function buildOreOptions()
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local oresFolder = assets and assets:FindFirstChild("Ores")
	local options = {}
	if oresFolder then
		for _, ore in ipairs(oresFolder:GetChildren()) do
			if ore.Name and ore.Name ~= "" then
				table.insert(options, ore.Name)
			end
		end
	end
	table.sort(options)
	return options
end

local rockOptions = buildRockOptions()
local oreOptions = buildOreOptions()

if #rockOptions == 0 then
	table.insert(rockOptions, "Boulder")
end

if #oreOptions == 0 then
	table.insert(oreOptions, "Any")
end

oreFarm.selectedRockTypes = { rockOptions[1] }
oreFarm.selectedOreTypes = { oreOptions[1] }

local function listToSet(list)
	local set = {}
	for _, v in ipairs(list) do
		set[tostring(v)] = true
	end
	return set
end

local RockTypeDropdown

local function RefreshRockOptions()
	rockOptions = buildRockOptions()
	if #rockOptions == 0 then
		rockOptions = { "Boulder" }
	end
	if not oreFarm.selectedRockTypes or #oreFarm.selectedRockTypes == 0 then
		oreFarm.selectedRockTypes = { rockOptions[1] }
	end
	if RockTypeDropdown then
		RockTypeDropdown:Set({
			Options = rockOptions,
			CurrentOption = oreFarm.selectedRockTypes,
		})
	end
end

RockTypeDropdown = MainFarmTab:CreateDropdown({
	Name = "Rock Types to Farm",
	Options = rockOptions,
	MultipleOptions = true,
	CurrentOption = oreFarm.selectedRockTypes,
	Flag = "Forge_RockTypes",
	Callback = function(opts)
		if type(opts) == "table" and #opts > 0 then
			oreFarm.selectedRockTypes = opts
		end
	end,
})

MainFarmTab:CreateButton({
	Name = "Refresh Rock Types",
	Callback = function()
		RefreshRockOptions()
	end,
})

MainFarmTab:CreateDropdown({
	Name = "Ore Types to Farm",
	Options = oreOptions,
	MultipleOptions = true,
	CurrentOption = oreFarm.selectedOreTypes,
	Flag = "Forge_OreTypes",
	Callback = function(opts)
		if type(opts) == "table" and #opts > 0 then
			oreFarm.selectedOreTypes = opts
		end
	end,
})

MainFarmTab:CreateToggle({
	Name = "Skip Rocks Showing Unselected Ore",
	CurrentValue = true,
	Flag = "Forge_SkipUnselectedOre",
	Callback = function(v)
		oreFarm.skipUnselectedOre = v and true or false
	end,
})

MainFarmTab:CreateSlider({
	Name = "Max Time Per Rock (s)",
	Range = { 1, 20 },
	Increment = 1,
	CurrentValue = oreFarm.maxRockTime,
	Flag = "Forge_MaxRockTime",
	Callback = function(value)
		oreFarm.maxRockTime = value
	end,
})

MainFarmTab:CreateSlider({
	Name = "Mine Interval (s)",
	Range = { 0.02, 0.5 },
	Increment = 0.02,
	CurrentValue = oreFarm.mineInterval,
	Flag = "Forge_MineInterval",
	Callback = function(value)
		oreFarm.mineInterval = value
	end,
})

-- Pickaxe detection based on ReplicatedStorage assets
local pickaxeTemplateNames

local function buildPickaxeTemplateNames()
	local result = {}
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local equipFolder = assets and assets:FindFirstChild("Equipments")
	local pickaxesFolder = equipFolder and equipFolder:FindFirstChild("Pickaxes")
	if pickaxesFolder then
		for _, tool in ipairs(pickaxesFolder:GetChildren()) do
			local name = tool.Name
			if name and name ~= "" then
				result[string.lower(name)] = true
			end
		end
	end
	return result
end

local function initPickaxeTemplates()
	if not pickaxeTemplateNames then
		pickaxeTemplateNames = buildPickaxeTemplateNames()
	end
end

local function isPickaxe(tool)
	if not (tool and tool:IsA("Tool")) then return false end
	initPickaxeTemplates()
	local name = string.lower(tool.Name or "")
	local itemNameAttr = tool:GetAttribute("ItemName")
	local itemNameLower = itemNameAttr and string.lower(tostring(itemNameAttr)) or ""
	-- Exact template match first
	if pickaxeTemplateNames[name] or (itemNameLower ~= "" and pickaxeTemplateNames[itemNameLower]) then
		return true
	end
	-- Fallback: substring match on "pickaxe" in name or ItemName so we don't miss valid tools
	if name:find("pickaxe", 1, true) or itemNameLower:find("pickaxe", 1, true) then
		return true
	end
	return false
end

local function ensurePickaxeEquipped()
	while potionState.drinking and not unloadState.unloaded do
		task.wait(0.05)
	end
	local char = getCharacter()

	local hum = getHumanoid()
	-- Already equipped
	for _, t in ipairs(char:GetChildren()) do
		if isPickaxe(t) then
			return t
		end
	end
	-- Find in Backpack
	local backpack = LocalPlayer:FindFirstChild("Backpack")
	if not backpack then return nil end

	for _, t in ipairs(backpack:GetChildren()) do
		if isPickaxe(t) then
			pcall(function()
				if hum then
					hum:EquipTool(t)
				else
					t.Parent = char
				end
			end)
			task.wait(0.1)
			return t
		end
	end
	warn("[Forge] No pickaxe found in character or backpack")
	return nil
end

-- Helpers to read equipped pickaxe name & damage from UI
local function updatePickaxeInfoFromGui()
	local char = getCharacter()
	local pickaxeTool = nil
	
	-- Check character for equipped tool with ItemJSON
	for _, tool in ipairs(char:GetChildren()) do
		if tool:IsA("Tool") and tool:GetAttribute("ItemJSON") then
			pickaxeTool = tool
			break
		end
	end
	
	-- Fallback to backpack
	if not pickaxeTool then
		local backpack = LocalPlayer:FindFirstChild("Backpack")
		if backpack then
			for _, tool in ipairs(backpack:GetChildren()) do
				if tool:IsA("Tool") and tool:GetAttribute("ItemJSON") then
					pickaxeTool = tool
					break
				end
			end
		end
	end
	
	if not pickaxeTool then 
		return 
	end

	local itemJson = pickaxeTool:GetAttribute("ItemJSON")
	if type(itemJson) ~= "string" or itemJson == "" then 
		return 
	end

	local decoded
	local ok = pcall(function()
		decoded = HttpService:JSONDecode(itemJson)
	end)
	
	if not ok or type(decoded) ~= "table" then
		return
	end

	local pickName = tostring(decoded.Name or "?")
	oreFarm.pickaxeName = pickName

	-- Try to get damage from GUI
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then return end
	
	local menu = pg:FindFirstChild("Menu")
	if not menu then return end
	
	local frame1 = menu:FindFirstChild("Frame")
	if not frame1 then return end
	
	local frame2 = frame1:FindFirstChild("Frame")
	if not frame2 then return end
	
	local menus = frame2:FindFirstChild("Menus")
	if not menus then return end
	
	local toolsFolder = menus:FindFirstChild("Tools")
	if not toolsFolder then return end
	
	local toolsFrame = toolsFolder:FindFirstChild("Frame")
	if not toolsFrame then return end
	
	local toolGui = toolsFrame:FindFirstChild(pickName)
	if not toolGui then return end
	
	local statsFrame = toolGui:FindFirstChild("Stats")
	if not statsFrame then return end
	
	local dmgLabel = statsFrame:FindFirstChild("DMG")
	if not dmgLabel then return end
	
	if dmgLabel:IsA("TextLabel") then
		local text = tostring(dmgLabel.Text or "")
		local dmg = tonumber(text:match("^(%d+)%s*DMG")) or tonumber(text:match("^(%d+)%D")) or 0
		oreFarm.pickaxeDamage = dmg or 0
	end

	if PickaxeDebugParagraph then
		PickaxeDebugParagraph:Set({
			Title = "Pickaxe Info",
			Content = string.format("Name: %s\nDamage: %s", oreFarm.pickaxeName or "?", tostring(oreFarm.pickaxeDamage or 0)),
		})
	end
end

-- Rock discovery helpers (workspace.Rocks, ignore folder names)
local function getRocksRoot()
	return workspace:FindFirstChild("Rocks")
end

local function getRockHealthValue(rockModel)
	if not rockModel then
		return nil
	end
	local healthAttr = rockModel:GetAttribute("Health")
	if healthAttr == nil then
		local rockChild = rockModel:FindFirstChild("Rock") or rockModel:FindFirstChild("Boulder")
		if rockChild then
			healthAttr = rockChild:GetAttribute("Health")
		end
	end
	if healthAttr == nil then
		for _, child in ipairs(rockModel:GetChildren()) do
			local attr = child:GetAttribute("Health")
			if attr ~= nil then
				healthAttr = attr
				break
			end
		end
	end
	local numeric = tonumber(healthAttr)
	return numeric
end

local function isRockDestroyed(rockModel)
	if not rockModel or not rockModel.Parent then
		return true
	end
	local numeric = getRockHealthValue(rockModel)
	if numeric ~= nil then
		return numeric <= 0
	end
	return false
end

local function collectAllRocks(maxDist, origin)
	local rocksRoot = getRocksRoot()
	local result = {}
	if not rocksRoot then return result end
	
	-- Pre-calculate scan constraints
	local scanDistSq = maxDist and (maxDist * maxDist)
	
	for _, folder in ipairs(rocksRoot:GetChildren()) do
		for _, container in ipairs(folder:GetChildren()) do
			-- 1. Fast existence check
			if not container or not container.Parent then continue end

			-- 2. Find Core Part (Position) - Attempt fastest methods first
			local core = container:IsA("BasePart") and container 
				or container.PrimaryPart 
				or container:FindFirstChild("HumanoidRootPart")
				or container:FindFirstChildWhichIsA("BasePart")
			
			if not core then continue end

			-- 3. DISTANCE CHECK (Early Exit)
			-- Using Squared Distance to avoid square root calculation for slightly better performance
			if scanDistSq and origin then
				local pos = core.Position
				local distSq = (pos.X - origin.X)^2 + (pos.Y - origin.Y)^2 + (pos.Z - origin.Z)^2
				if distSq > scanDistSq then
					continue
				end
			end

			-- 4. Health/Destroyed Check (Potentially expensive attribute lookups)
			if isRockDestroyed(container) then
				continue
			end

			-- 5. Visual/Attribute gathering
			local visual = container:FindFirstChild("Boulder")
			if not visual then
				visual = container:FindFirstChild("Rock")
			end
			if not visual then
				for _, child in ipairs(container:GetChildren()) do
					if child:IsA("Model") or child:IsA("BasePart") then
						visual = child
						break
					end
				end
			end

			if visual then
				local rockTypeName = container:GetAttribute("RockType") or visual:GetAttribute("RockType") or visual.Name or container.Name
				local requiredDamage = tonumber(container:GetAttribute("RequiredDamage"))
				if not requiredDamage then
					requiredDamage = tonumber(visual:GetAttribute("RequiredDamage"))
				end
				table.insert(result, {
					model = container,
					core = core,
					rockType = rockTypeName,
					requiredDamage = requiredDamage,
					visual = visual,
				})
			end
		end
	end
	return result
end

-- A rock counts as taken only when another player is actually mining it - standing close is not enough.
-- Two signals:
--   1. its Health dropped recently and the drop wasn't ours (our own swings are marked in ourHitAt)
--   2. a player holding a tool is swinging at it right now (swing animation, facing it, within reach)
local OCCUPIED_REACH = 12   -- studs beyond the rock's edge a miner can stand
local OUR_HIT_GRACE = 0.8   -- seconds after our own swing in which a health drop is treated as ours
local SWING_MEMORY = 1.5    -- seconds a player counts as "swinging" after their last swing animation

local ourHitAt = setmetatable({}, { __mode = "k" })         -- [rockModel] = clock of our last pickaxe swing
local rockHealthTrack = setmetatable({}, { __mode = "k" })  -- [rockModel] = { value, otherDropAt }
local swingAt = setmetatable({}, { __mode = "k" })          -- [player] = clock of their last swing animation
local playingPrev = setmetatable({}, { __mode = "k" })      -- [player] = { [track] = true }

local SWING_SKIP = { "idle", "walk", "run", "jump", "fall", "climb", "swim", "sit", "emote", "dance", "wave", "land", "sprint" }
local SWING_WORDS = { "mine", "mining", "pick", "swing", "hit", "attack", "slash", "tool", "strike", "chop" }
local SWING_PRIORITY = {
	[Enum.AnimationPriority.Action] = true,
	[Enum.AnimationPriority.Action2] = true,
	[Enum.AnimationPriority.Action3] = true,
	[Enum.AnimationPriority.Action4] = true,
}

local function nameHasAny(name, words)
	for _, w in ipairs(words) do
		if name:find(w, 1, true) then return true end
	end
	return false
end

local function isSwingTrack(track)
	local anim = track.Animation
	local name = string.lower(track.Name .. " " .. (anim and anim.Name or ""))
	if nameHasAny(name, SWING_SKIP) then return false end
	if nameHasAny(name, SWING_WORDS) then return true end
	return not track.Looped and SWING_PRIORITY[track.Priority] == true
end

-- horizontal radius of the rock's footprint
local function rockRadius(rockInfo)
	local v = rockInfo.visual or rockInfo.model
	local ok, size = pcall(function()
		return v:IsA("Model") and v:GetExtentsSize() or v.Size
	end)
	if not ok or not size then return 6 end
	return math.max(size.X, size.Z) / 2
end

-- Called a few times a second: records rock health drops and other players' swing animations
local function sampleOccupancy()
	local now = os.clock()
	local hrp = getHumanoidRootPart()

	if hrp then
		for _, info in ipairs(collectAllRocks(200, hrp.Position)) do
			local h = getRockHealthValue(info.model)
			if h then
				local t = rockHealthTrack[info.model]
				if not t then
					rockHealthTrack[info.model] = { value = h }
				else
					if h < t.value then
						local ours = ourHitAt[info.model]
						if not (ours and now - ours < OUR_HIT_GRACE) then
							t.otherDropAt = now
						end
					end
					t.value = h
				end
			end
		end
	end

	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and plr.Character then
			local animator = plr.Character:FindFirstChildWhichIsA("Animator", true)
			if animator then
				local previous = playingPrev[plr] or {}
				local current = {}
				for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
					current[track] = true
					if not previous[track] and isSwingTrack(track) then
						swingAt[plr] = now
					end
				end
				playingPrev[plr] = current
			end
		end
	end
end

task.spawn(function()
	while not unloadState.unloaded do
		task.wait(0.25)
		if oreFarm.skipOccupied and oreFarm.enabled then
			pcall(sampleOccupancy)
		end
	end
end)

local function isRockOccupied(rockInfo)
	if not oreFarm.skipOccupied then return false end
	local core = rockInfo.core
	if not (core and core.Parent) then return false end
	local now = os.clock()

	-- 1. someone else damaged it recently
	local t = rockHealthTrack[rockInfo.model]
	local window = tonumber(oreFarm.occupiedWindow) or 3
	if t and t.otherDropAt and now - t.otherDropAt <= window then
		return true
	end

	-- 2. someone is swinging at it right now
	local radius
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr ~= LocalPlayer and swingAt[plr] and now - swingAt[plr] <= SWING_MEMORY then
			local char = plr.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			if hrp and char:FindFirstChildOfClass("Tool") then
				radius = radius or rockRadius(rockInfo)
				local dx = core.Position.X - hrp.Position.X
				local dz = core.Position.Z - hrp.Position.Z
				local flat = math.sqrt(dx * dx + dz * dz)
				local dy = math.abs(hrp.Position.Y - core.Position.Y)
				if flat <= radius + OCCUPIED_REACH and dy <= 15 then
					local look = Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
					local to = Vector3.new(dx, 0, dz)
					-- standing on top of the rock counts as facing it
					if flat < 3 or (look.Magnitude > 0.01 and to.Magnitude > 0.01 and look.Unit:Dot(to.Unit) >= 0.7) then
						return true
					end
				end
			end
		end
	end
	return false
end

-- Set further down, once the ore helpers exist: true when a rock already shows ore and none of it is selected
local rockShowsOnlyUnselectedOre

-- Get nearest rock, excluding blacklisted ones
local function getNearestRock(filteredRockTypes, blacklist)
	local hrp = getHumanoidRootPart()
	if not hrp then return nil end
	
	local scanDist = tonumber(oreFarm.scanDistance) or 500
	local allRocks = collectAllRocks(scanDist, hrp.Position)
	
	if #allRocks == 0 then return nil end

	local best
	local bestDist = math.huge
	local currentDmg = tonumber(oreFarm.pickaxeDamage) or 0
	blacklist = blacklist or {}
	
	for _, info in ipairs(allRocks) do
		-- Skip blacklisted rocks
		if not blacklist[info.model] then
			if filteredRockTypes[info.rockType] then
				local req = tonumber(info.requiredDamage)
				if (not req or currentDmg >= req) and not isRockOccupied(info)
					and not (rockShowsOnlyUnselectedOre and rockShowsOnlyUnselectedOre(info.model)) then
					local dist = (info.core.Position - hrp.Position).Magnitude
					if dist < bestDist then
						bestDist = dist
						best = info
					end
				end
			end
		end
	end
	return best
end

local movementBusy = false

local function tweenToPosition(targetPos, speed)
	local hrp = getHumanoidRootPart()
	if not hrp then return end
	-- Prevent ores and mobs farms from fighting over movement
	while movementBusy do
		RunService.Heartbeat:Wait()
	end
	movementBusy = true
	speed = speed or oreFarm.tweenSpeed
	local distance = (targetPos - hrp.Position).Magnitude
	local time = math.max(0.1, distance / math.max(10, speed))
	local tween = TweenService:Create(hrp, TweenInfo.new(time, Enum.EasingStyle.Linear, Enum.EasingDirection.Out), {
		CFrame = CFrame.new(targetPos + Vector3.new(0, 3, 0)),
	})
	tween.Completed:Connect(function()
		movementBusy = false
	end)
	tween:Play()
	tween.Completed:Wait()
	movementBusy = false
end

-- Walk-to-rock movement: PathfindingService + Humanoid:MoveTo with game sprint (shift+w feel)
local PathfindingService = game:GetService("PathfindingService")

-- Real input: hold LeftShift and press WASD relative to the camera's current facing so the
-- character heads for the current waypoint. The camera itself is never touched.
local VirtualInputManager = game:GetService("VirtualInputManager")
local steerTarget = nil
local lastSector = nil
local heldKeys = {}
local MOVE_KEYS = { Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D }
local SECTOR_KEYS = {
	[0] = { Enum.KeyCode.W },
	[1] = { Enum.KeyCode.W, Enum.KeyCode.D },
	[2] = { Enum.KeyCode.D },
	[3] = { Enum.KeyCode.S, Enum.KeyCode.D },
	[4] = { Enum.KeyCode.S },
	[5] = { Enum.KeyCode.S, Enum.KeyCode.A },
	[6] = { Enum.KeyCode.A },
	[7] = { Enum.KeyCode.W, Enum.KeyCode.A },
}

local function setKey(key, down)
	if (heldKeys[key] or false) == down then return end
	heldKeys[key] = down or nil
	pcall(function()
		VirtualInputManager:SendKeyEvent(down, key, false, game)
	end)
end

local function steerStep()
	if killAura.engaged then
		-- fighting: stand still (no WASD, no sprint) until the aura hands back
		for _, k in ipairs(MOVE_KEYS) do
			setKey(k, false)
		end
		setKey(Enum.KeyCode.LeftShift, false)
		return
	end
	setKey(Enum.KeyCode.LeftShift, true)
	local cam = workspace.CurrentCamera
	local char = LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not (cam and hrp and steerTarget) then return end
	local flat = Vector3.new(steerTarget.X - hrp.Position.X, 0, steerTarget.Z - hrp.Position.Z)
	local look = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
	local right = Vector3.new(cam.CFrame.RightVector.X, 0, cam.CFrame.RightVector.Z)
	if flat.Magnitude < 0.1 or look.Magnitude < 0.05 or right.Magnitude < 0.05 then return end
	flat, look, right = flat.Unit, look.Unit, right.Unit
	local angle = math.deg(math.atan2(flat:Dot(right), flat:Dot(look)))
	local sector = lastSector
	if sector then
		-- keep the current key combo until the heading drifts well past its edge (no key chatter)
		local diff = ((angle - sector * 45 + 180) % 360) - 180
		if math.abs(diff) > 30 then sector = nil end
	end
	if not sector then
		sector = math.floor(angle / 45 + 0.5) % 8
		lastSector = sector
	end
	local want = {}
	for _, k in ipairs(SECTOR_KEYS[sector]) do
		want[k] = true
	end
	for _, k in ipairs(MOVE_KEYS) do
		setKey(k, want[k] == true)
	end
end

local function sprintOn()
	pcall(function() RunService:UnbindFromRenderStep("ForgeSteer") end)
	RunService:BindToRenderStep("ForgeSteer", Enum.RenderPriority.Input.Value, steerStep)
	setKey(Enum.KeyCode.LeftShift, true)
end

local function sprintOff()
	steerTarget = nil
	lastSector = nil
	pcall(function() RunService:UnbindFromRenderStep("ForgeSteer") end)
	local down = {}
	for k in pairs(heldKeys) do
		table.insert(down, k)
	end
	for _, k in ipairs(down) do
		setKey(k, false)
	end
end

-- Ground points on a ring around the rock (the rock itself is solid, so path to its edge)
local function getApproachPoints(rockInfo, fromPos)
	local core = rockInfo.core
	local size = rockInfo.model:IsA("Model") and rockInfo.model:GetExtentsSize() or core.Size
	local radius = math.max(size.X, size.Z) / 2 + 4
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { getCharacter(), getRocksRoot() }
	local points = {}
	for i = 0, 7 do
		local a = math.rad(i * 45)
		local probe = core.Position + Vector3.new(math.cos(a) * radius, 4, math.sin(a) * radius)
		local hit = workspace:Raycast(probe, Vector3.new(0, -30, 0), params)
		if hit then
			table.insert(points, hit.Position)
		end
	end
	table.sort(points, function(a, b)
		return (a - fromPos).Magnitude < (b - fromPos).Magnitude
	end)
	return points
end

local function computePath(fromPos, toPos)
	local path = PathfindingService:CreatePath({
		AgentRadius = 2,
		AgentHeight = 5,
		AgentCanJump = true,
		WaypointSpacing = math.huge, -- corners and jumps only, so the run is one smooth line
	})
	local ok = pcall(function()
		path:ComputeAsync(fromPos, toPos)
	end)
	if ok and path.Status == Enum.PathStatus.Success then
		return path
	end
	return nil
end

-- Path line: client-only neon segments (parented to the camera) from the player along the
-- remaining waypoints, drawn on top of the world so it's visible through terrain
local pathFolder = nil
local PATH_COLOR = Color3.fromRGB(255, 255, 0)

local function clearPathLine()
	if pathFolder then
		pcall(function() pathFolder:Destroy() end)
		pathFolder = nil
	end
end

local function addPathSegment(a, b)
	local len = (b - a).Magnitude
	if len < 0.05 then return end
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.new(0.35, 0.35, len)
	part.CFrame = CFrame.lookAt((a + b) / 2, b)
	part.Parent = pathFolder
	local adorn = Instance.new("BoxHandleAdornment")
	adorn.Adornee = part
	adorn.Size = part.Size
	adorn.AlwaysOnTop = true
	adorn.ZIndex = 5
	adorn.Transparency = 0.15
	adorn.Color3 = PATH_COLOR
	adorn.Parent = part
end

local function drawPathLine(wps, fromIndex, startPos)
	clearPathLine()
	if not oreFarm.showPath then return end
	local cam = workspace.CurrentCamera
	if not cam then return end
	pathFolder = Instance.new("Folder")
	pathFolder.Name = "ForgePathLine"
	pathFolder.Parent = cam
	local lift = Vector3.new(0, 0.5, 0)
	local prev = startPos - Vector3.new(0, 2, 0) -- root part is ~3 studs above the ground
	for i = fromIndex, #wps do
		local cur = wps[i].Position + lift
		addPathSegment(prev, cur)
		prev = cur
	end
	-- end marker
	local marker = Instance.new("Part")
	marker.Anchored = true
	marker.CanCollide = false
	marker.CanQuery = false
	marker.CanTouch = false
	marker.Transparency = 1
	marker.Size = Vector3.new(1, 1, 1)
	marker.CFrame = CFrame.new(prev)
	marker.Parent = pathFolder
	local ball = Instance.new("SphereHandleAdornment")
	ball.Adornee = marker
	ball.Radius = 1.2
	ball.AlwaysOnTop = true
	ball.ZIndex = 5
	ball.Transparency = 0.1
	ball.Color3 = PATH_COLOR
	ball.Parent = marker
end

-- Runs the whole path without stopping between waypoints.
-- true = reached the end of the path, false = stuck / interrupted
-- opts (optional) lets the mob farm reuse this: isActive() keeps the walk going, shouldAbort() ends it early
-- (the ore farm's default is "someone else is mining the rock"), pauseOnAura = false means a Kill Aura fight
-- doesn't freeze the walk.
local function followPath(path, deadline, rockInfo, opts)
	opts = opts or {}
	local isActive = opts.isActive or function() return oreFarm.enabled end
	local shouldAbort = opts.shouldAbort or function() return isRockOccupied(rockInfo) end
	local pauseOnAura = opts.pauseOnAura ~= false
	local hum = getHumanoid()
	local wps = path:GetWaypoints()
	local lastPos = getHumanoidRootPart().Position
	local lastCheck = tick()
	local lastDraw = 0
	local lastOccCheck = 0
	for i = 2, #wps do
		local wp = wps[i]
		if wp.Action == Enum.PathWaypointAction.Jump then
			hum.Jump = true
		end
		steerTarget = wp.Position
		-- turn early on corners, only tighten up at the final point
		local arriveRadius = (i == #wps) and 3 or 5
		while isActive() do
			if pauseOnAura and killAura.engaged then
				-- fight in progress: pause the walk, keep the stuck/timeout timers from running
				deadline = deadline + RunService.Heartbeat:Wait()
				lastCheck = tick()
				lastPos = getHumanoidRootPart().Position
				continue
			end
			local hrp = getHumanoidRootPart()
			local flat = Vector3.new(wp.Position.X - hrp.Position.X, 0, wp.Position.Z - hrp.Position.Z).Magnitude
			if flat < arriveRadius then break end
			local now = tick()
			if now - lastOccCheck > 0.3 then
				lastOccCheck = now
				if shouldAbort() then return false end
			end
			if now - lastDraw > 0.1 then
				lastDraw = now
				drawPathLine(wps, i, hrp.Position)
			end
			if now > deadline then return false end
			if now - lastCheck > 0.75 then
				if (hrp.Position - lastPos).Magnitude < 1.5 then return false end -- not making progress
				lastPos = hrp.Position
				lastCheck = now
			end
			RunService.Heartbeat:Wait()
		end
		if not isActive() then return false end
	end
	return true
end

local function walkToRock(rockInfo)
	-- Same lock tweenToPosition uses, so ore/mob farms don't fight over movement
	while movementBusy do
		RunService.Heartbeat:Wait()
	end
	movementBusy = true
	local reached = false
	local ok = pcall(function()
		local deadline = tick() + 30
		sprintOn()
		for _ = 1, 4 do
			if not oreFarm.enabled or not rockInfo.model.Parent or tick() > deadline then break end
			local fromPos = getHumanoidRootPart().Position
			local path
			for _, point in ipairs(getApproachPoints(rockInfo, fromPos)) do
				path = computePath(fromPos, point)
				if path then break end
			end
			if not path then
				path = computePath(fromPos, rockInfo.core.Position)
			end
			if not path then break end
			if followPath(path, deadline, rockInfo) then
				reached = true
				break
			end
			if isRockOccupied(rockInfo) then break end -- someone got there first, don't retry this rock
		end
	end)
	sprintOff()
	clearPathLine()
	movementBusy = false
	return ok and reached
end

-- Ore detection inside a rock model
-- An ore counts as showing when its part (or any part inside it) isn't hidden. Ore that exists in the rock but
-- hasn't been revealed yet (fully transparent or zero-sized) doesn't count, so it can't make the farm keep
-- mining a rock whose visible ore is the wrong one.
local function isOreShowing(inst)
	local function partShows(part)
		return part.Transparency < 0.95 and part.Size.Magnitude > 0.05
	end
	if inst:IsA("BasePart") then
		return partShows(inst)
	end
	local sawPart = false
	for _, d in ipairs(inst:GetDescendants()) do
		if d:IsA("BasePart") then
			sawPart = true
			if partShows(d) then return true end
		end
	end
	return not sawPart -- not a visual object at all (a plain tagged instance): take it at its word
end

local function getOreNamesForRock(rockModel, onlyShowing)
	local names = {}
	local rockFolder = rockModel:FindFirstChild("Rock")
	if not rockFolder then return names end
	for _, inst in ipairs(rockFolder:GetDescendants()) do
		local oreNameAttr = inst:GetAttribute("Ore")
		if oreNameAttr then
			local oreName = tostring(oreNameAttr)
			if oreName ~= "" and (not onlyShowing or isOreShowing(inst)) then
				names[oreName] = true
			end
		end
	end
	return names
end

local function hasDesiredOre(oreNames, desiredSet)
	if desiredSet["Any"] then return true end
	for name, _ in pairs(oreNames) do
		if desiredSet[name] then
			return true
		end
	end
	return false
end

local function rockHasAnyOre(oreNames)
	for _, _ in pairs(oreNames) do
		return true
	end
	return false
end

-- Used by getNearestRock: a rock already showing ore that isn't selected isn't worth walking to
rockShowsOnlyUnselectedOre = function(rockModel)
	if not oreFarm.skipUnselectedOre then return false end
	local shown = getOreNamesForRock(rockModel, true)
	if not rockHasAnyOre(shown) then return false end
	return not hasDesiredOre(shown, listToSet(oreFarm.selectedOreTypes))
end

-- Weak point (Critical Mining): a glowing spot that shows up on a rock while it's being mined.
-- FILL: if auto-aim never triggers, put the real instance name of the weak point in this list
-- (check with Dex while one is showing). Matching is a case-insensitive substring of the name.
local WEAK_POINT_NAMES = { "weak", "crit", "hitpoint", "hit_point", "hitspot", "bullseye" }

local function instancePosition(inst)
	if inst:IsA("BasePart") then return inst.Position end
	if inst:IsA("Attachment") then return inst.WorldPosition end
	if inst:IsA("BillboardGui") then
		local adornee = inst.Adornee or inst.Parent
		if adornee then return instancePosition(adornee) end
	end
	local par = inst.Parent
	if par then
		if par:IsA("BasePart") then return par.Position end
		if par:IsA("Attachment") then return par.WorldPosition end
	end
	return nil
end

local function isInstanceActive(inst)
	local ok, enabled = pcall(function() return inst.Enabled end)
	if ok and enabled == false then return false end
	local okv, visible = pcall(function() return inst.Visible end)
	if okv and visible == false then return false end
	return true
end

-- World position of the weak point currently showing on this rock, or nil
local function getWeakPointPosition(rockModel)
	for _, inst in ipairs(rockModel:GetDescendants()) do
		local lname = string.lower(inst.Name)
		for _, key in ipairs(WEAK_POINT_NAMES) do
			if lname:find(key, 1, true) then
				if isInstanceActive(inst) then
					local pos = instancePosition(inst)
					if pos then return pos end
				end
				break
			end
		end
	end
	return nil
end

-- Turn the character to look at the weak point (if one is showing) or the rock center.
-- Only turns when noticeably off, so it doesn't jitter.
local function faceRock(rockInfo, aimPos)
	local hrp = getHumanoidRootPart()
	local core = rockInfo.core
	if not (hrp and core and core.Parent) then return end
	local aim = aimPos or core.Position
	local to = Vector3.new(aim.X - hrp.Position.X, 0, aim.Z - hrp.Position.Z)
	if to.Magnitude < 0.1 then return end
	local look = Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
	local limit = aimPos and 0.998 or 0.985 -- ~4 degrees for the weak point, ~10 for the rock
	if look.Magnitude > 0.01 and look.Unit:Dot(to.Unit) > limit then return end
	hrp.CFrame = CFrame.lookAt(hrp.Position, hrp.Position + to)
end

-- Mining logic - returns status: "switch" (wrong ore), "destroyed" (rock gone), "timeout"
local function mineRock(rockInfo, desiredOres)
	local rockModel = rockInfo.model
	local startTick = tick()

	local toolServiceRF = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Packages"):WaitForChild("Knit"):WaitForChild("Services"):WaitForChild("ToolService"):WaitForChild("RF")
	local toolActivated = toolServiceRF:WaitForChild("ToolActivated")
	local args = { "Pickaxe" }
	local desiredSet = listToSet(desiredOres)
	local maxTime = tonumber(oreFarm.maxRockTime) or 4
	local pausedByAura = false
	
	while oreFarm.enabled and rockModel.Parent and tick() - startTick < maxTime do
		if potionState.drinking then
			-- a potion is being drunk: hold still, and don't let the wait count against the rock's time
			startTick = startTick + 0.05
			task.wait(0.05)
			continue
		end
		if killAura.engaged then
			pausedByAura = true
			startTick = startTick + 0.1
			task.wait(0.1)
			continue
		end
		if pausedByAura then
			-- A fight happened: don't keep swinging wherever we ended up, go back to the ore first
			return "resume"
		end
		if isRockOccupied(rockInfo) then
			return "occupied" -- another player is on this rock, go find a different one
		end
		if isRockDestroyed(rockModel) then
			return "destroyed"
		end
		local core = rockInfo.core
		local hrp = getHumanoidRootPart()
		if core and hrp then
			local dist = (core.Position - hrp.Position).Magnitude
			if dist > 18 then
				if tick() - killAura.lastEngaged < 5 then
					return "far" -- knocked/pulled away by a fight: walk back, don't blacklist
				end
				return "switch" -- Too far, find another
			end
		end

		faceRock(rockInfo, getWeakPointPosition(rockModel))

		local oreNames = getOreNamesForRock(rockModel, true)
		if rockHasAnyOre(oreNames) then
			if hasDesiredOre(oreNames, desiredSet) or not oreFarm.skipUnselectedOre then
				-- Good ore (or skipping is switched off), keep mining
				ourHitAt[rockModel] = os.clock()
				pcall(function()
					toolActivated:InvokeServer(unpack(args))
				end)
				if not rockModel.Parent or isRockDestroyed(rockModel) then
					return "destroyed"
				end
			else
				-- Ore is showing and none of it is selected: stop mining this rock
				local shown = {}
				for name in pairs(oreNames) do table.insert(shown, name) end
				print("[Forge] Skipping rock, showing: " .. table.concat(shown, ", "))
				return "switch"
			end
		else
			-- No ores visible yet, keep mining
			ourHitAt[rockModel] = os.clock()
			pcall(function()
				toolActivated:InvokeServer(unpack(args))
			end)
		end
		
		local interval = tonumber(oreFarm.mineInterval) or 0.1
		if interval < 0.02 then interval = 0.02 end
		task.wait(interval)
	end
	
	return "timeout"
end

-- Rocks ESP
local espObjects = {}

local function clearRocksESP()
	for _, data in pairs(espObjects) do
		if data.highlight then pcall(function() data.highlight:Destroy() end) end
		if data.billboard then pcall(function() data.billboard:Destroy() end) end
		if data.beam then pcall(function() data.beam:Destroy() end) end
		if data.attachment then pcall(function() data.attachment:Destroy() end) end
	end
	table.clear(espObjects)
end

local function ensureESPForRock(rockInfo)
	local model = rockInfo.model
	if not model or not model.Parent then return end
	if espObjects[model] then return end
	local core = rockInfo.core
	if not (core and core:IsA("BasePart")) then return end
	
	-- Colorful highlight with glow effect
	local highlight = Instance.new("Highlight")
	highlight.FillColor = Color3.fromRGB(0, 255, 200)
	highlight.OutlineColor = Color3.fromRGB(255, 255, 0)
	highlight.FillTransparency = 0.2
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Enabled = true
	
	-- Parent to the actual visible parts, not just the container
	local visual = rockInfo.visual
	if not visual or not visual.Parent then
		visual = model:FindFirstChild("Boulder") or model:FindFirstChild("Rock") or model
	end
	highlight.Adornee = visual
	
	highlight.Parent = workspace 
    
    
	-- Animated beam from rock to sky
	local attachment0 = Instance.new("Attachment")
	attachment0.Parent = core
	attachment0.Position = Vector3.new(0, 2, 0)
	
	local attachment1 = Instance.new("Attachment")
	attachment1.Parent = core
	attachment1.Position = Vector3.new(0, 20, 0)
	
	local beam = Instance.new("Beam")
	beam.Attachment0 = attachment0
	beam.Attachment1 = attachment1
	beam.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(0, 255, 200)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(100, 200, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 100, 255))
	})
	beam.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(0.5, 0.1),
		NumberSequenceKeypoint.new(1, 0.8)
	})
	beam.Width0 = 0.5
	beam.Width1 = 2
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	beam.TextureMode = Enum.TextureMode.Wrap
	beam.TextureSpeed = 1
	beam.Parent = core
	
	-- Enhanced billboard with gradient background
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.new(0, 150, 0, 50)
	billboard.Adornee = core
	billboard.AlwaysOnTop = true
	billboard.MaxDistance = 1000
	billboard.StudsOffset = Vector3.new(0, 5, 0)
	billboard.Parent = model
	
	-- Background frame with rounded corners
	local bg = Instance.new("Frame")
	bg.Size = UDim2.new(1, 0, 1, 0)
	bg.BackgroundColor3 = Color3.fromRGB(20, 20, 30)
	bg.BackgroundTransparency = 0.3
	bg.BorderSizePixel = 0
	bg.Parent = billboard
	
	local bgCorner = Instance.new("UICorner")
	bgCorner.CornerRadius = UDim.new(0, 8)
	bgCorner.Parent = bg
	
	local bgGradient = Instance.new("UIGradient")
	bgGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(50, 50, 80)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(20, 20, 40))
	})
	bgGradient.Rotation = 90
	bgGradient.Parent = bg
	
	-- Glowing border
	local border = Instance.new("UIStroke")
	border.Color = Color3.fromRGB(0, 255, 200)
	border.Thickness = 2
	border.Transparency = 0
	border.Parent = bg
	
	-- Rock type label with better styling
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -10, 0.6, 0)
	label.Position = UDim2.new(0, 5, 0.1, 0)
	label.BackgroundTransparency = 1
	label.Text = "⛏️ " .. tostring(rockInfo.rockType)
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.TextStrokeTransparency = 0.5
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.Parent = bg
	
	-- Distance label
	local distLabel = Instance.new("TextLabel")
	distLabel.Size = UDim2.new(1, -10, 0.3, 0)
	distLabel.Position = UDim2.new(0, 5, 0.65, 0)
	distLabel.BackgroundTransparency = 1
	distLabel.Text = "..."
	distLabel.TextColor3 = Color3.fromRGB(100, 255, 200)
	distLabel.TextStrokeTransparency = 0.5
	distLabel.TextScaled = true
	distLabel.Font = Enum.Font.Gotham
	distLabel.Parent = bg
	
	espObjects[model] = {
		highlight = highlight,
		billboard = billboard,
		beam = beam,
		attachment = attachment0,
		distLabel = distLabel,
		core = core,
	}
end

local function updateRocksESP()
	if not oreFarm.rocksESPEnabled then
		clearRocksESP()
		return
	end
	
	local hrp = getHumanoidRootPart()
	local origin = hrp and hrp.Position
	local scanDist = tonumber(oreFarm.scanDistance) or 500
	
	-- Pass scanDist and origin to filter rocks during collection
	local rocks = collectAllRocks(scanDist, origin)
	
	-- SORT rocks by distance to prioritize closest ones
	if origin then
		table.sort(rocks, function(a, b)
			local da = (a.core.Position - origin).Magnitude
			local db = (b.core.Position - origin).Magnitude
			return da < db
		end)
	end

	-- LIMIT to closest 40 rocks to prevent crash/freeze and respect Highlight limit (31)
	-- We use 40 as a buffer, but typically only 31 highlights render at once
	local limit = 40
	local activeModels = {}
	
	for i = 1, math.min(#rocks, limit) do
		local info = rocks[i]
		ensureESPForRock(info)
		activeModels[info.model] = true
	end
	
	-- Update distances for existing ESP objects AND remove excess
	if hrp then
		for model, data in pairs(espObjects) do
			if not activeModels[model] then
				-- Remove ESP if not in the closest list
				if data.highlight then pcall(function() data.highlight:Destroy() end) end
				if data.billboard then pcall(function() data.billboard:Destroy() end) end
				if data.beam then pcall(function() data.beam:Destroy() end) end
				if data.attachment then pcall(function() data.attachment:Destroy() end) end
				espObjects[model] = nil
			elseif data.distLabel and data.core and data.core.Parent then
				local dist = (data.core.Position - hrp.Position).Magnitude
				data.distLabel.Text = string.format("%.0f studs", dist)
			end
		end
	end
end

MainFarmTab:CreateToggle({
	Name = "Rocks ESP",
	CurrentValue = false,
	Flag = "Forge_RocksESP",
	Callback = function(v)
		oreFarm.rocksESPEnabled = v and true or false
		if not oreFarm.rocksESPEnabled then
			clearRocksESP()
		else
			updateRocksESP()
		end
	end,
})

PickaxeDebugParagraph = MainFarmTab:CreateParagraph({
	Title = "Pickaxe Info",
	Content = "Name: ?\nDamage: ?",
})

-- Main auto farm loop
MainFarmTab:CreateToggle({
	Name = "Auto Farm Ores",
	CurrentValue = false,
	Flag = "Forge_AutoFarmOres",
	Callback = function(v)
		oreFarm.enabled = v and true or false
		if not oreFarm.enabled then return end
		task.spawn(function()
			local rockBlacklist = {} -- Tracks rocks we don't want to mine again
			local blacklistCleanupTimer = 0
			
			while oreFarm.enabled do
				-- Clean blacklist every 30 seconds (in case rocks respawn)
				if tick() - blacklistCleanupTimer > 30 then
					table.clear(rockBlacklist)
					blacklistCleanupTimer = tick()
				end
				
				-- Ensure pickaxe is equipped
				local pick = ensurePickaxeEquipped()
				if not pick then
					task.wait(0.1)
					updatePickaxeInfoFromGui()
					continue
				end
				
				-- Update pickaxe info
				updatePickaxeInfoFromGui()
				
				-- Get target rock (excluding blacklisted ones)
				local rockSet = listToSet(oreFarm.selectedRockTypes)
				local targetRock = getNearestRock(rockSet, rockBlacklist)
				if not targetRock then
					-- No valid rocks found, clear blacklist and try again
					table.clear(rockBlacklist)
					task.wait(0.5)
					continue
				end
				
				-- Walk to rock (pathfind + sprint); unreachable rocks get skipped
				if not walkToRock(targetRock) then
					rockBlacklist[targetRock.model] = true
					task.wait(0.1)
					continue
				end
				
				-- Check if still enabled and rock still exists
				if not oreFarm.enabled then break end
				if not targetRock.model or not targetRock.model.Parent then
					continue
				end
				
				-- Mine the rock
				local result = mineRock(targetRock, oreFarm.selectedOreTypes)
				
				-- If we switched because of wrong ore, blacklist this rock
				if result == "switch" then
					rockBlacklist[targetRock.model] = true
					print("[Forge] Blacklisted rock with unwanted ore, finding new target...")
				elseif result == "occupied" then
					rockBlacklist[targetRock.model] = true
				end
				
				-- Immediately loop to find next rock (no wait)
			end
		end)
	end,
})

-- Auto Farm Mobs state
local mobFarm = {
	enabled = false,
	selectedMobs = {},
	attackInterval = 0.1,
	safeHealthPercent = 30,
	mobsESPEnabled = false,
	attackFrom = "Same Level", -- "Same Level", "Above" or "Below" the mob
	attackDistance = 6,        -- studs above/below the mob
}

-- Build mob dropdown options from ReplicatedStorage.Assets.Mobs
local function buildMobOptions()
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local mobsFolder = assets and assets:FindFirstChild("Mobs")
	local options = {}
	if mobsFolder then
		for _, mob in ipairs(mobsFolder:GetChildren()) do
			if mob.Name and mob.Name ~= "" then
				table.insert(options, mob.Name)
			end
		end
	end
	table.sort(options)
	return options
end

local function normalizeMobName(name)
	-- Strip trailing digits: "Brute Zombie16" -> "Brute Zombie"
	return (tostring(name):gsub("%d+$", ""))
end

local mobOptions = buildMobOptions()
if #mobOptions == 0 then
	table.insert(mobOptions, "Zombie")
end
if not mobFarm.selectedMobs or #mobFarm.selectedMobs == 0 then
	mobFarm.selectedMobs = { mobOptions[1] }
end

local MobFarmSection = MainFarmTab:CreateSection("Auto Farm Mobs")

MainFarmTab:CreateDropdown({
	Name = "Mobs to Farm",
	Options = mobOptions,
	MultipleOptions = true,
	CurrentOption = mobFarm.selectedMobs,
	Flag = "Forge_MobTypes",
	Callback = function(opts)
		if type(opts) == "table" and #opts > 0 then
			mobFarm.selectedMobs = opts
		end
	end,
})

MainFarmTab:CreateSlider({
	Name = "Safe HP % (Mobs)",
	Range = { 0, 100 },
	Increment = 5,
	CurrentValue = mobFarm.safeHealthPercent,
	Flag = "Forge_MobSafeHP",
	Callback = function(value)
		mobFarm.safeHealthPercent = value
	end,
})



-- Ensure Weapon is equipped (uses Backpack.Weapon as specified)
local function ensureWeaponEquipped()
	while potionState.drinking and not unloadState.unloaded do
		task.wait(0.05)
	end
	local char = getCharacter()
	local hum = getHumanoid()

	for _, t in ipairs(char:GetChildren()) do
		if t:IsA("Tool") and t.Name == "Weapon" then
			return t
		end
	end

	local backpack = LocalPlayer:FindFirstChild("Backpack")
	if not backpack then return nil end
	local weapon = backpack:FindFirstChild("Weapon")
	if not (weapon and weapon:IsA("Tool")) then return nil end
	pcall(function()
		if hum then
			hum:EquipTool(weapon)
		else
			weapon.Parent = char
		end
	end)
	task.wait(0.1)
	return weapon
end

-- Helper function to check if a mob is dead
local function isMobDead(model)
	if not model then return false end
	local deadFlag = model:FindFirstChild("Dead", true)
	if deadFlag and deadFlag:IsA("BoolValue") then
		return deadFlag.Value == true
	end
	return false
end

-- Collect mobs in workspace.Living matching selected types (ignoring numeric suffix)
local function collectMobs(selectedSet)
	local living = workspace:FindFirstChild("Living")
	local result = {}
	if not living then return result end
	for _, inst in ipairs(living:GetChildren()) do
		local model = inst
		if model:IsA("Model") then
			-- Skip already-dead mobs
			if isMobDead(model) then
				continue
			end
			local baseName = normalizeMobName(model.Name)
			if selectedSet[baseName] then
				local hrp = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("HRP")
				if hrp and hrp:IsA("BasePart") then
					table.insert(result, {
						model = model,
						hrp = hrp,
						mobType = baseName,
					})
				end
			end
		end
	end
	return result
end

local function getNearestMob(selectedSet, blacklist, maxDist)
	local mobs = collectMobs(selectedSet)
	if #mobs == 0 then return nil end
	local hrp = getHumanoidRootPart()
	if not hrp then return nil end
	local best
	local bestDist = math.huge
	for _, info in ipairs(mobs) do
		local dist = (info.hrp.Position - hrp.Position).Magnitude
		if blacklist and blacklist[info.model] then
			continue
		end
		if maxDist and dist > maxDist then
			continue
		end
		if dist < bestDist then
			bestDist = dist
			best = info
		end
	end
	return best
end

local function attackMob(mobInfo)
	local mobModel = mobInfo.model
	local hrp = getHumanoidRootPart()
	if not (mobModel and mobModel.Parent and hrp) then return end

	local toolServiceRF = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Packages"):WaitForChild("Knit"):WaitForChild("Services"):WaitForChild("ToolService"):WaitForChild("RF")
	local toolActivated = toolServiceRF:WaitForChild("ToolActivated")
	local args = { "Weapon" }

	pcall(function()
		toolActivated:InvokeServer(unpack(args))
	end)
end

local function isLowHealthForMobs()
	local hum = getHumanoid()
	if not hum or hum.MaxHealth <= 0 then return false end
	local hpPercent = (hum.Health / hum.MaxHealth) * 100
	local threshold = tonumber(mobFarm.safeHealthPercent) or 0
	return hpPercent <= threshold
end

local function retreatToSafety()
	local hum = getHumanoid()
	local hrp = getHumanoidRootPart()
	if not hum or not hrp then return end

	local startPos = hrp.Position
	local safeHeight = 60
	local safePos = startPos + Vector3.new(0, safeHeight, 0)

	local previousAnchored = hrp.Anchored
	local previousPlatformStand = hum.PlatformStand

	pcall(function()
		tweenToPosition(safePos, oreFarm.tweenSpeed)
		hrp.Anchored = true
		hum.PlatformStand = true
		hrp.CFrame = CFrame.new(safePos)
	end)

	local targetPercent = (tonumber(mobFarm.safeHealthPercent) or 0) + 10
	if targetPercent > 100 then targetPercent = 100 end

	while mobFarm.enabled and hum.Health > 0 and hum.MaxHealth > 0 do
		local hpPercent = (hum.Health / hum.MaxHealth) * 100
		if hpPercent >= targetPercent then
			break
		end
		-- Keep player hovering at the safe position
		if (hrp.Position - safePos).Magnitude > 3 then
			hrp.CFrame = CFrame.new(safePos)
			hrp.AssemblyLinearVelocity = Vector3.new()
		end
		wait(0.1)
	end

	if not mobFarm.enabled or hum.Health <= 0 or hum.MaxHealth <= 0 then
		hrp.Anchored = previousAnchored
		hum.PlatformStand = previousPlatformStand
		return
	end

	hrp.Anchored = previousAnchored
	hum.PlatformStand = previousPlatformStand

	local returnPos = startPos + Vector3.new(0, 5, 0)
	pcall(function()
		tweenToPosition(returnPos, oreFarm.tweenSpeed)
	end)
end

-- Weapon skills, used by both Kill Aura and Auto Farm Mobs: Z has a 6s cooldown, X has 7.5s. Swinging blocks
-- a skill from coming out, so when one is ready the farm stops swinging, lets the current swing finish, presses the key, confirms the skill's
-- animation actually started (re-pressing if it didn't), holds still until the skill is done, then goes
-- back to swinging. Each skill is timed from its own last use, with a small margin so a press never lands early.
local SKILL_MARGIN = 0.15
local auraSkills = {
	{ name = "Z", key = Enum.KeyCode.Z, cooldown = 6, enabled = false, last = 0 },
	{ name = "X", key = Enum.KeyCode.X, cooldown = 7.5, enabled = false, last = 0 },
}

local function tapSkillKey(key)
	pcall(function() VirtualInputManager:SendKeyEvent(true, key, false, game) end)
	task.wait(0.05)
	pcall(function() VirtualInputManager:SendKeyEvent(false, key, false, game) end)
end

local ACTION_SKIP_WORDS = { "idle", "walk", "run", "jump", "fall", "climb", "swim", "sit", "land" }

-- a one-shot animation on our own character that isn't plain movement: a swing, a skill, a dash
local function isActionTrack(track)
	if track.Looped then return false end
	local priority = track.Priority
	if priority == Enum.AnimationPriority.Idle or priority == Enum.AnimationPriority.Movement then return false end
	local name = string.lower(track.Name)
	for _, word in ipairs(ACTION_SKIP_WORDS) do
		if name:find(word, 1, true) then return false end
	end
	return true
end

local function playingActionTracks()
	local list = {}
	local char = LocalPlayer.Character
	local animator = char and char:FindFirstChildWhichIsA("Animator", true)
	if animator then
		for _, track in ipairs(animator:GetPlayingAnimationTracks()) do
			if isActionTrack(track) then list[track] = true end
		end
	end
	return list
end

-- true once no action animation has played for `quiet` seconds, false if `maxTime` runs out first
local function waitActionIdle(maxTime, quiet, isActive)
	isActive = isActive or function() return killAura.enabled end
	local started, idleSince = tick(), nil
	while isActive() and tick() - started < maxTime do
		if next(playingActionTracks()) then
			idleSince = nil
		else
			idleSince = idleSince or tick()
			if tick() - idleSince >= quiet then return true end
		end
		task.wait(0.03)
	end
	return false
end

local function nextReadySkill()
	local now = tick()
	for _, skill in ipairs(auraSkills) do
		if skill.enabled and now - skill.last >= skill.cooldown + SKILL_MARGIN then
			return skill
		end
	end
	return nil
end

local function faceTarget(target)
	pcall(function()
		local hrp = getHumanoidRootPart()
		local tp = target.hrp.Position
		hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(tp.X, hrp.Position.Y, tp.Z))
	end)
end

-- Runs in place of a swing: no attackMob calls happen while this is going
local function castAuraSkill(skill, target, isActive)
	isActive = isActive or function() return killAura.enabled end
	-- 1. no new swings; let the one in flight finish so it can't swallow the key press
	waitActionIdle(0.6, 0.05, isActive)
	skill.last = tick()

	-- 2. press, and check that a new action animation really started
	for _ = 1, 3 do
		if not isActive() then return end
		faceTarget(target)
		local before = playingActionTracks()
		tapSkillKey(skill.key)

		local started = false
		local deadline = tick() + 0.35
		while not started and tick() < deadline do
			for track in pairs(playingActionTracks()) do
				if not before[track] then started = true end
			end
			if not started then task.wait(0.03) end
		end

		if started then
			-- 3. stay still until the skill has played out, so a swing can't cancel it
			task.wait(0.1)
			waitActionIdle(2.5, 0.2, isActive)
			return
		end
		task.wait(0.1)
	end
end

-- Where to attack from: on the mob (the original), above it, or below it. Above/Below hold the character at
-- an offset from the mob every frame (so gravity can't drop it and it follows a moving mob), face it, and turn
-- collisions off so the character can sit inside the ground below a mob. Everything is put back afterwards.
local mobHold = { target = nil, conn = nil, collided = {}, lastPos = nil }

local function stopMobHold()
	mobHold.target = nil
	if mobHold.conn then
		mobHold.conn:Disconnect()
		mobHold.conn = nil
	end
	for part in pairs(mobHold.collided) do
		if part.Parent then part.CanCollide = true end
	end
	table.clear(mobHold.collided)

	-- never leave the character under the ground with collisions back on: put it on top of where the mob was
	local last = mobHold.lastPos
	mobHold.lastPos = nil
	if last then
		pcall(function()
			local char = LocalPlayer.Character
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			if hrp then
				hrp.CFrame = CFrame.new(last + Vector3.new(0, 4, 0))
				hrp.AssemblyLinearVelocity = Vector3.zero
			end
		end)
	end
end
onUnload(stopMobHold)

local function startMobHold(mobInfo)
	mobHold.target = mobInfo
	if mobHold.conn then return end
	mobHold.conn = RunService.Heartbeat:Connect(function()
		local info = mobHold.target
		local char = LocalPlayer.Character
		local hrp = char and char:FindFirstChild("HumanoidRootPart")
		if not (info and hrp and info.hrp and info.hrp.Parent) then return end

		local mobPos = info.hrp.Position
		local distance = tonumber(mobFarm.attackDistance) or 6
		local offset = mobFarm.attackFrom == "Below" and Vector3.new(0, -distance, 0) or Vector3.new(0, distance, 0)
		local pos = mobPos + offset
		mobHold.lastPos = mobPos

		-- look straight at the mob, so a swing aimed forward points at it
		hrp.CFrame = CFrame.lookAt(pos, mobPos)
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.AssemblyAngularVelocity = Vector3.zero

		for _, part in ipairs(char:GetDescendants()) do
			if part:IsA("BasePart") and part.CanCollide then
				mobHold.collided[part] = true
				part.CanCollide = false
			end
		end
	end)
end

MainFarmTab:CreateDropdown({
	Name = "Mob Attack Position",
	Options = { "Same Level", "Above", "Below" },
	CurrentOption = { "Same Level" },
	MultipleOptions = false,
	Flag = "Forge_MobAttackFrom",
	Callback = function(opts)
		local choice = type(opts) == "table" and opts[1] or opts
		if choice == "Above" or choice == "Below" or choice == "Same Level" then
			mobFarm.attackFrom = choice
		end
	end,
})

MainFarmTab:CreateSlider({
	Name = "Attack Distance Above/Below",
	Range = { 2, 20 },
	Increment = 1,
	Suffix = " studs",
	CurrentValue = mobFarm.attackDistance,
	Flag = "Forge_MobAttackDistance",
	Callback = function(value)
		mobFarm.attackDistance = value
	end,
})

MainFarmTab:CreateToggle({
	Name = "Auto Farm Mobs",
	CurrentValue = false,
	Flag = "Forge_AutoFarmMobs",
	Callback = function(v)
		mobFarm.enabled = v and true or false
		if not mobFarm.enabled then return end
		task.spawn(function()
			while mobFarm.enabled do
				if isLowHealthForMobs() then
					stopMobHold()
					retreatToSafety()
					continue
				end
				local weapon = ensureWeaponEquipped()
				if not weapon then
					wait(0.1)
					continue
				end

				local selectedSet = listToSet(mobFarm.selectedMobs)
				local target = getNearestMob(selectedSet)
				if not target then
					stopMobHold()
					wait(0.2)
					continue
				end
				
				local holding = mobFarm.attackFrom == "Above" or mobFarm.attackFrom == "Below"
				if holding and mobHold.target and mobHold.target.model == target.model then
					-- already in position above/below this mob: the hold keeps following it
					mobHold.target = target
				else
					stopMobHold()
					local mobHrp = target.hrp
					if mobHrp and mobHrp:IsA("BasePart") then
						pcall(function()
							tweenToPosition(mobHrp.Position, oreFarm.tweenSpeed)
						end)
					end
					if holding and mobFarm.enabled and not isMobDead(target.model) then
						startMobHold(target)
					end
				end
				
				-- Mob might have died while moving; if so, skip attacking and retarget
				if isMobDead(target.model) then
					continue
				end
				
				if not mobFarm.enabled then break end
				if not target.model or not target.model.Parent then
					continue
				end

				-- A ready skill (Z / X toggles) takes the place of this swing: swinging blocks a skill from coming
				-- out, so castAuraSkill stops swinging, presses the key, and waits for the skill to play out.
				local skill = nextReadySkill()
				if skill then
					castAuraSkill(skill, target, function() return mobFarm.enabled end)
				else
					attackMob(target)
					local interval = tonumber(mobFarm.attackInterval) or 0.1
					if interval < 0.02 then interval = 0.02 end
					wait(interval)
				end
			end
			stopMobHold()
		end)
	end,
})

-- Kill Aura: hits any living mob inside the range around the player (no pathing, no teleport)
MainFarmTab:CreateSection("Kill Aura")

-- Broader than isMobDead: Dead flag, humanoid health, health/dead attributes, or model removed
local function isAuraTargetDead(model)
	if not model or not model.Parent then return true end
	if isMobDead(model) then return true end
	if model:GetAttribute("Dead") == true then return true end
	local attrHealth = tonumber(model:GetAttribute("Health"))
	if attrHealth and attrHealth <= 0 then return true end
	local hum = model:FindFirstChildOfClass("Humanoid")
	if hum and (hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead) then return true end
	return false
end

local function getAuraTarget()
	local living = workspace:FindFirstChild("Living")
	local hrp = getHumanoidRootPart()
	if not (living and hrp) then return nil end
	local myChar = LocalPlayer.Character
	local best
	local bestDist = tonumber(killAura.range) or 15
	for _, model in ipairs(living:GetChildren()) do
		local ignoredUntil = killAura.ignore[model]
		if ignoredUntil and tick() >= ignoredUntil then
			killAura.ignore[model] = nil
			ignoredUntil = nil
		end
		if not ignoredUntil and model:IsA("Model") and model ~= myChar and not Players:GetPlayerFromCharacter(model) and not isAuraTargetDead(model) then
			local mhrp = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("HRP")
			local mhum = model:FindFirstChildOfClass("Humanoid")
			if mhrp and mhrp:IsA("BasePart") and not (mhum and mhum.Health <= 0) then
				local d = (mhrp.Position - hrp.Position).Magnitude
				if d <= bestDist then
					bestDist = d
					best = { model = model, hrp = mhrp }
				end
			end
		end
	end
	return best
end

local function runKillAura()
	if killAura.running then return end
	killAura.running = true
	local switched = false
	local lastSeen = 0
	local focus, focusSince = nil, 0
	while killAura.enabled do
		if mobFarm.enabled then
			-- Auto Farm Mobs already attacks; don't double up
			killAura.engaged = false
			task.wait(0.2)
			continue
		end
		local target = getAuraTarget()
		if target then
			-- Same target for too long = corpse / unhittable thing: ignore it so mining can resume
			if target.model ~= focus then
				focus = target.model
				focusSince = tick()
--			elseif tick() - focusSince >  then
--				killAura.ignore[target.model] = tick() + 20
--				focus = nil
--				target = nil
			end
		end
		if target then
			local weapon = ensureWeaponEquipped()
			if weapon then
				lastSeen = tick()
				killAura.lastEngaged = lastSeen
				killAura.engaged = true
				switched = true
				local hrp = getHumanoidRootPart()
				local tp = target.hrp.Position
				pcall(function()
					hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(tp.X, hrp.Position.Y, tp.Z))
				end)
				local skill = nextReadySkill()
				if skill then
					castAuraSkill(skill, target)
				else
					attackMob(target)
				end
				if isAuraTargetDead(target.model) then
					-- Kill confirmed: stop right away and hand back to mining
					killAura.ignore[target.model] = tick() + 3
					killAura.engaged = false
					focus = nil
					switched = false
					if oreFarm.enabled then
						ensurePickaxeEquipped()
					end
				end
			end
		elseif killAura.engaged and tick() - lastSeen > 0.15 then
			killAura.engaged = false
			focus = nil
			if switched and oreFarm.enabled then
				ensurePickaxeEquipped()
			end
			switched = false
		end
		local interval = tonumber(mobFarm.attackInterval) or 0.1
		if interval < 0.02 then interval = 0.02 end
		task.wait(interval)
	end
	killAura.engaged = false
	killAura.running = false
end

MainFarmTab:CreateToggle({
	Name = "Kill Aura",
	CurrentValue = false,
	Flag = "Forge_KillAura",
	Callback = function(v)
		killAura.enabled = v and true or false
		if killAura.enabled then
			task.spawn(runKillAura)
		end
	end,
})

MainFarmTab:CreateSlider({
	Name = "Kill Aura Range",
	Range = { 5, 50 },
	Increment = 1,
	CurrentValue = killAura.range,
	Flag = "Forge_KillAuraRange",
	Callback = function(value)
		killAura.range = value
	end,
})

MainFarmTab:CreateSection("Skills (Kill Aura + Auto Farm Mobs)")

MainFarmTab:CreateToggle({
	Name = "Skill Z (6s cooldown)",
	CurrentValue = false,
	Flag = "Forge_KillAuraSkillZ",
	Callback = function(v)
		auraSkills[1].enabled = v and true or false
	end,
})

MainFarmTab:CreateToggle({
	Name = "Skill X (7.5s cooldown)",
	CurrentValue = false,
	Flag = "Forge_KillAuraSkillX",
	Callback = function(v)
		auraSkills[2].enabled = v and true or false
	end,
})

-- Mobs ESP
local mobEspObjects = {}

local function clearMobsESP()
	for _, data in pairs(mobEspObjects) do
		if data.highlight then pcall(function() data.highlight:Destroy() end) end
		if data.billboard then pcall(function() data.billboard:Destroy() end) end
		if data.beam then pcall(function() data.beam:Destroy() end) end
		if data.attachment then pcall(function() data.attachment:Destroy() end) end
	end
	table.clear(mobEspObjects)
end

local function ensureESPForMob(mobInfo)
	local model = mobInfo.model
	if not model or not model.Parent then return end
	if mobEspObjects[model] then return end
	local hrp = mobInfo.hrp
	if not (hrp and hrp:IsA("BasePart")) then return end
	
	-- Colorful highlight with glow effect
	local highlight = Instance.new("Highlight")
	highlight.FillColor = Color3.fromRGB(255, 0, 0)
	highlight.OutlineColor = Color3.fromRGB(255, 255, 0)
	highlight.FillTransparency = 0.2
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Enabled = true
	
	-- Parent to the actual visible parts, not just the container
	highlight.Adornee = model
	
	highlight.Parent = workspace 
    
	-- Animated beam from mob to sky
	local attachment0 = Instance.new("Attachment")
	attachment0.Parent = hrp
	attachment0.Position = Vector3.new(0, 2, 0)
	
	local attachment1 = Instance.new("Attachment")
	attachment1.Parent = hrp
	attachment1.Position = Vector3.new(0, 20, 0)
	
	local beam = Instance.new("Beam")
	beam.Attachment0 = attachment0
	beam.Attachment1 = attachment1
	beam.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 0, 0)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(200, 100, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 100, 255))
	})
	beam.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(0.5, 0.1),
		NumberSequenceKeypoint.new(1, 0.8)
	})
	beam.Width0 = 0.5
	beam.Width1 = 2
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	beam.TextureMode = Enum.TextureMode.Wrap
	beam.TextureSpeed = 1
	beam.Parent = hrp
	
	-- Enhanced billboard with gradient background
	local billboard = Instance.new("BillboardGui")
	billboard.Size = UDim2.new(0, 150, 0, 50)
	billboard.Adornee = hrp
	billboard.AlwaysOnTop = true
	billboard.MaxDistance = 1000
	billboard.StudsOffset = Vector3.new(0, 5, 0)
	billboard.Parent = model
	
	-- Background frame with rounded corners
	local bg = Instance.new("Frame")
	bg.Size = UDim2.new(1, 0, 1, 0)
	bg.BackgroundColor3 = Color3.fromRGB(20, 20, 30)
	bg.BackgroundTransparency = 0.3
	bg.BorderSizePixel = 0
	bg.Parent = billboard
	
	local bgCorner = Instance.new("UICorner")
	bgCorner.CornerRadius = UDim.new(0, 8)
	bgCorner.Parent = bg
	
	local bgGradient = Instance.new("UIGradient")
	bgGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(50, 50, 80)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(20, 20, 40))
	})
	bgGradient.Rotation = 90
	bgGradient.Parent = bg
	
	-- Glowing border
	local border = Instance.new("UIStroke")
	border.Color = Color3.fromRGB(255, 0, 0)
	border.Thickness = 2
	border.Transparency = 0
	border.Parent = bg
	
	-- Mob type label with better styling
	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -10, 0.6, 0)
	label.Position = UDim2.new(0, 5, 0.1, 0)
	label.BackgroundTransparency = 1
	label.Text = tostring(mobInfo.mobType)
	label.TextColor3 = Color3.fromRGB(255, 255, 255)
	label.TextStrokeTransparency = 0.5
	label.TextStrokeColor3 = Color3.fromRGB(0, 0, 0)
	label.TextScaled = true
	label.Font = Enum.Font.GothamBold
	label.Parent = bg
	
	-- Distance label
	local distLabel = Instance.new("TextLabel")
	distLabel.Size = UDim2.new(1, -10, 0.3, 0)
	distLabel.Position = UDim2.new(0, 5, 0.65, 0)
	distLabel.BackgroundTransparency = 1
	distLabel.Text = "..."
	distLabel.TextColor3 = Color3.fromRGB(100, 255, 200)
	distLabel.TextStrokeTransparency = 0.5
	distLabel.TextScaled = true
	distLabel.Font = Enum.Font.Gotham
	distLabel.Parent = bg
	
	mobEspObjects[model] = {
		highlight = highlight,
		billboard = billboard,
		beam = beam,
		attachment = attachment0,
		distLabel = distLabel,
		hrp = hrp,
	}
end

local function updateMobsESP()
	if not mobFarm.mobsESPEnabled then
		clearMobsESP()
		return
	end
	local mobs = collectMobs(listToSet(mobFarm.selectedMobs))
	for _, info in ipairs(mobs) do
		ensureESPForMob(info)
	end
	
	-- Update distances
	local hrp = getHumanoidRootPart()
	if hrp then
		for model, data in pairs(mobEspObjects) do
			if data.distLabel and data.hrp and data.hrp.Parent then
				local dist = (data.hrp.Position - hrp.Position).Magnitude
				data.distLabel.Text = string.format("%.0f studs", dist)
			end
		end
	end
end

MainFarmTab:CreateToggle({
	Name = "Mobs ESP",
	CurrentValue = false,
	Flag = "Forge_MobsESP",
	Callback = function(v)
		mobFarm.mobsESPEnabled = v and true or false
		if not mobFarm.mobsESPEnabled then
			clearMobsESP()
		else
			updateMobsESP()
		end
	end,
})

-- Periodic ESP refresh
task.spawn(function()
	while not unloadState.unloaded do
		if oreFarm.rocksESPEnabled then
			updateRocksESP()
		end
		if mobFarm.mobsESPEnabled then
			updateMobsESP()
		end
		updatePickaxeInfoFromGui()
		wait(0.5)
	end
end)

local ForgeTab = Window:CreateTab("Auto Forge", 4483362458)


-- Minigames only: start a forge yourself, this plays Melt, Pour, mould breaking and Hammer.
-- Uses real mouse input, so hide the Rayfield window (K) while forging.
do
	local VirtualInputManager = game:GetService("VirtualInputManager")
	local GuiService = game:GetService("GuiService")

	local forge = {
		enabled = false,
		running = false,
		noteLead = 0.03, -- seconds to click ahead of the ring meeting the border
		pumpRate = 9,    -- full bellows pumps per second while melting (capped by frame rate, see playMelt)
	}

	local PUMP_MIN_FRAMES = 6 -- every pump is drawn over at least this many frames, so it stays smooth

	ForgeTab:CreateSection("Minigames")

	local StatusParagraph = ForgeTab:CreateParagraph({
		Title = "Status",
		Content = "Idle",
	})

	local lastStatus
	local function setStatus(text)
		if text == lastStatus then return end
		lastStatus = text
		pcall(function()
			StatusParagraph:Set({ Title = "Status", Content = text })
		end)
	end

	-- Real mouse input; tracks the button so it is pressed/released exactly once
	local mouse = { x = 0, y = 0, down = false }

	function mouse.move(x, y)
		mouse.x, mouse.y = x, y
		VirtualInputManager:SendMouseMoveEvent(x, y, game)
	end

	function mouse.press()
		if mouse.down then return end
		mouse.down = true
		VirtualInputManager:SendMouseButtonEvent(mouse.x, mouse.y, 0, true, game, 0)
	end

	function mouse.release()
		if not mouse.down then return end
		mouse.down = false
		VirtualInputManager:SendMouseButtonEvent(mouse.x, mouse.y, 0, false, game, 0)
	end

	function mouse.click(x, y)
		mouse.release()
		mouse.move(x, y)
		mouse.press()
		RunService.RenderStepped:Wait()
		mouse.release()
	end

	-- Screen position of a GUI element's center (input coordinates include the top bar inset)
	local function centerOf(gui)
		local inset = GuiService:GetGuiInset()
		local pos, size = gui.AbsolutePosition, gui.AbsoluteSize
		return pos.X + size.X / 2 + inset.X, pos.Y + size.Y / 2 + inset.Y
	end

	local function isShown(gui)
		local node = gui
		while node and not node:IsA("PlayerGui") do
			if node:IsA("GuiObject") and not node.Visible then return false end
			if node:IsA("LayerCollector") and not node.Enabled then return false end
			node = node.Parent
		end
		return node ~= nil
	end

	local function findMinigame(name)
		local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local forgeGui = playerGui and playerGui:FindFirstChild("Forge")
		local gui = forgeGui and forgeGui:FindFirstChild(name, true)
		if gui and gui:IsA("GuiObject") and isShown(gui) then
			return gui
		end
		return nil
	end

	local function active(gui, started, limit)
		return forge.enabled and isShown(gui) and tick() - started < limit
	end

	-- MELT: grab the bellows and pump up and down until the minigame closes
	local function playMelt(gui)
		local heater = gui:FindFirstChild("Heater")
		local top = heater and heater:FindFirstChild("Top")
		local bar = gui:FindFirstChild("Bar")
		local area = bar and bar:FindFirstChild("Area")
		if not (top and area) then
			setStatus("Melt: Heater.Top or Bar.Area not found")
			return
		end

		local x, y
		local function grab()
			mouse.release()
			x, y = centerOf(top)
			mouse.move(x, y)
			RunService.RenderStepped:Wait()
			mouse.press()
		end
		grab()

		-- Same smooth, full top-to-bottom stroke as before, just quicker. The pump rate follows the slider
		-- but is capped so each pump still spans PUMP_MIN_FRAMES frames; pumping faster than the frame rate
		-- can draw turns into jitter and does not read as a pump. The phase is accumulated, so the handle
		-- never jumps when the rate changes, and the stroke ends are held flat for a moment so every pump
		-- reaches the very top and the very bottom.
		local travel = math.max(heater.AbsoluteSize.Y * 0.6, 120)
		local started = tick()
		local lastFrame = started
		local frameTime = 1 / 60
		local phase = 0
		local rate = forge.pumpRate
		local best, bestAt = area.Size.Y.Scale, tick()
		while active(gui, started, 90) do
			local now = tick()
			local dt = math.clamp(now - lastFrame, 0.001, 0.1)
			lastFrame = now
			frameTime = frameTime * 0.9 + dt * 0.1
			rate = math.min(forge.pumpRate, 1 / (frameTime * PUMP_MIN_FRAMES))
			phase = (phase + dt * rate) % 1
			local wave = phase < 0.5 and phase * 2 or 2 - phase * 2
			local offset = math.clamp(wave * 1.2 - 0.1, 0, 1)
			mouse.move(x, y + travel * offset)

			local progress = area.Size.Y.Scale
			setStatus(string.format("Melting... %d%% (%.1f pumps/s)", math.floor(progress * 100), rate))
			if progress > best + 0.002 then
				best, bestAt = progress, tick()
			elseif progress < 0.99 and tick() - bestAt > 3 then
				grab() -- bar stalled: the grab was lost, take hold again
				best, bestAt = progress, tick()
			end
			RunService.RenderStepped:Wait()
		end
		mouse.release()
	end

	-- POUR: hold = marker rises, release = marker drops. Steer it to the middle of the zone,
	-- looking slightly ahead so momentum doesn't carry it past
	local function playPour(gui)
		local frame = gui:FindFirstChild("Frame")
		local line = frame and frame:FindFirstChild("Line")
		local area = frame and frame:FindFirstChild("Area")
		if not (line and area) then
			setStatus("Pour: Frame.Line or Frame.Area not found")
			return
		end

		local function middle(o)
			return o.AbsolutePosition.Y + o.AbsoluteSize.Y / 2
		end

		setStatus("Pouring...")
		local started = tick()
		local lastY, lastTime = middle(line), tick()
		local velocity = 0
		while active(gui, started, 90) do
			RunService.RenderStepped:Wait()
			local now, lineY = tick(), middle(line)
			local dt = math.max(now - lastTime, 1 / 240)
			velocity = velocity * 0.6 + ((lineY - lastY) / dt) * 0.4
			lastY, lastTime = lineY, now

			-- screen Y grows downward: positive error = marker is below the target
			local err = (lineY + velocity * 0.12) - middle(area)
			local margin = area.AbsoluteSize.Y * 0.05

			mouse.move(centerOf(area)) -- cursor stays inside the zone
			if err > margin then
				mouse.press()
			elseif err < -margin then
				mouse.release()
			end
		end
		mouse.release()
	end

	-- MOULD: lives in workspace.Debris as something with a ClickDetector
	local function findMold()
		local debris = workspace:FindFirstChild("Debris")
		if not debris then return nil end
		for _, obj in ipairs(debris:GetChildren()) do
			if not obj:GetAttribute("IsDestroyed") then
				local detector = obj:FindFirstChildWhichIsA("ClickDetector", true)
				if detector and detector.Parent then
					return detector
				end
			end
		end
		return nil
	end

	local function hitMold(detector)
		if typeof(fireclickdetector) == "function" then
			pcall(fireclickdetector, detector)
			return
		end
		-- no fireclickdetector in this executor: click it on screen
		local part = detector.Parent
		local position
		if part:IsA("BasePart") then
			position = part.Position
		elseif part:IsA("Model") then
			position = part:GetPivot().Position
		end
		if not position then return end
		local point, onScreen = workspace.CurrentCamera:WorldToViewportPoint(position)
		if onScreen then
			mouse.click(point.X, point.Y)
		end
	end

	local function breakMold()
		local started = tick()
		local hits = 0
		local detector = findMold()
		while forge.enabled and detector and tick() - started < 20 do
			hitMold(detector)
			hits = hits + 1
			setStatus("Breaking mould... " .. hits .. " hits")
			task.wait(0.1)
			detector = findMold()
		end
	end

	-- HAMMER: click each note as its ring meets the border
	local function playHammer(gui)
		setStatus("Hammering...")
		local notes = {} -- [circle] = { gap, time, clicked }
		local hits = 0
		local lastMoldHit = 0
		local started = tick()
		while active(gui, started, 90) do
			local sawNote = false
			for _, circle in ipairs(gui:GetDescendants()) do
				if circle.Name == "Circle" and circle:IsA("GuiObject") then
					local border = circle.Parent:FindFirstChild("Border")
					if border and border:IsA("GuiObject") and border.AbsoluteSize.Y > 0 and isShown(circle) then
						sawNote = true
						local now = tick()
						-- 0 = ring and border are the same size
						local gap = (circle.AbsoluteSize.Y - border.AbsoluteSize.Y) / border.AbsoluteSize.Y
						local note = notes[circle]
						if not note then
							notes[circle] = { gap = gap, time = now, clicked = false }
						elseif now > note.time then
							local rate = (gap - note.gap) / (now - note.time)
							local predicted = gap + rate * forge.noteLead
							local closing = math.abs(gap) < math.abs(note.gap)
							local due = closing and (math.abs(predicted) <= 0.04 or predicted * note.gap < 0)
							-- a reused note shows up wide open again
							if note.clicked and math.abs(gap) > math.abs(note.gap) + 0.3 then
								note.clicked = false
							end
							note.gap, note.time = gap, now
							if due and not note.clicked then
								note.clicked = true
								hits = hits + 1
								mouse.click(centerOf(border))
								setStatus("Hammering... " .. hits .. " notes")
							end
						end
					elseif notes[circle] then
						notes[circle] = nil
					end
				end
			end
			-- minigame is up but the mould is still intact
			if not sawNote and hits == 0 and tick() - lastMoldHit > 0.1 then
				local detector = findMold()
				if detector then
					lastMoldHit = tick()
					setStatus("Breaking mould...")
					hitMold(detector)
				end
			end
			RunService.RenderStepped:Wait()
		end
		mouse.release()
	end

	local function runMinigames()
		if forge.running then return end
		forge.running = true
		local moldUntil = 0 -- the mould shows up for a short while after pouring
		while forge.enabled do
			local ok, err = pcall(function()
				local melt = findMinigame("MeltMinigame")
				local pour = findMinigame("PourMinigame")
				local hammer = findMinigame("HammerMinigame")
				if melt then
					playMelt(melt)
				elseif pour then
					playPour(pour)
					moldUntil = tick() + 30
				elseif hammer then
					moldUntil = 0
					playHammer(hammer)
				elseif tick() < moldUntil and findMold() then
					breakMold()
					moldUntil = 0
				else
					setStatus("Waiting for a minigame...")
				end
			end)
			if not ok then
				mouse.release()
				setStatus("Error: " .. tostring(err))
				warn("[Auto Forge] " .. tostring(err))
				task.wait(1)
			end
			task.wait(0.1)
		end
		mouse.release()
		forge.running = false
		setStatus("Stopped")
	end

	ForgeTab:CreateSlider({
		Name = "Hammer Click Lead (ms)",
		Range = { 0, 150 },
		Increment = 5,
		CurrentValue = forge.noteLead * 1000,
		Flag = "AutoForge_NoteLead",
		Callback = function(value)
			forge.noteLead = value / 1000
		end,
	})

	onUnload(function() forge.enabled = false end)

	ForgeTab:CreateToggle({
		Name = "Auto Complete Minigames",
		CurrentValue = false,
		Flag = "AutoForge_Minigames",
		Callback = function(v)
			forge.enabled = v and true or false
			if forge.enabled then
				task.spawn(runMinigames)
			end
		end,
	})

	ForgeTab:CreateSlider({
		Name = "Melt Pump Speed (pumps/s)",
		Range = { 4, 20 },
		Increment = 1,
		CurrentValue = forge.pumpRate,
		Flag = "AutoForge_PumpRate",
		Callback = function(v)
			forge.pumpRate = v
		end,
	})
end


-- Auto Forge 100%: skips Melt/Pour, zeroes hammer note lifetime, sends the Pour/Hammer sequence.
do
	local Players = game:GetService("Players")
	local RS = game:GetService("ReplicatedStorage")
	local SG = game:GetService("StarterGui")

	local lp = Players.LocalPlayer
	local enabled = false
	local loopRunning = false
	local hooked = {} -- [moduleName] = true once its function is wrapped
	local restorers = {}
	onUnload(function()
		enabled = false
		for _, restore in ipairs(restorers) do pcall(restore) end
	end)

	local function n(msg)
		pcall(function()
			SG:SetCore("SendNotification", {
				Title = "Masterwork Forge",
				Text = msg,
				Duration = 3
			})
		end)
		print("[Auto Forge] " .. msg)
	end

	local function forgeGui()
		local s, k = pcall(function()
			return require(RS.Shared.Packages.Knit)
		end)
		if s and k then
			local s2, ui = pcall(function()
				return k.GetController("UIController")
			end)
			if s2 and ui and ui.PlayerGui then
				local g = ui.PlayerGui:FindFirstChild("Forge")
				if g then return g end
			end
		end
		return lp.PlayerGui:FindFirstChild("Forge")
	end

	local function miniUi(name)
		local fg = forgeGui()
		return fg and fg:FindFirstChild(name, true)
	end

	local function hideUi(name)
		local ui = miniUi(name)
		if ui and ui:IsA("GuiObject") then
			pcall(function()
				ui.Visible = false
			end)
		end
	end

	local function controllerRoot()
		local ctrl = RS:FindFirstChild("Controllers")
		local fc = ctrl and ctrl:FindFirstChild("ForgeController")
		return fc or RS:FindFirstChild("ForgeController", true)
	end

	-- Wrap Start on every module; Melt/Pour resolve instantly while enabled
	local function hookStart()
		local fc = controllerRoot()
		if not fc then return end
		for _, mod in ipairs(fc:GetDescendants()) do
			if mod:IsA("ModuleScript") and not mod:GetAttribute("HS") then
				local s, t = pcall(require, mod)
				if s and type(t) == "table" and type(t.Start) == "function" then
					local o = t.Start
					t.Start = function(self, ...)
						if enabled and (mod.Name == "MeltMinigame" or mod.Name == "PourMinigame") then
							hideUi(mod.Name)
							return 0
						end
						return o(self, ...)
					end
					mod:SetAttribute("HS", true)
					hooked[mod.Name] = true
					table.insert(restorers, function()
						t.Start = o
						mod:SetAttribute("HS", nil)
					end)
				end
			end
		end
	end

	-- Separate attribute from hookStart: HammerMinigame has a Start too, and sharing one flag
	-- would make this hook bail out before CreateNote was ever wrapped
	local function hookNotes()
		local fc = controllerRoot()
		local hmod = fc and fc:FindFirstChild("HammerMinigame", true)
		if not hmod or hmod:GetAttribute("HC") then return end
		local s, t = pcall(require, hmod)
		if s and type(t) == "table" and type(t.CreateNote) == "function" then
			local o = t.CreateNote
			t.CreateNote = function(...)
				local a = {...}
				if enabled and type(a[2]) == "table" and a[2].Lifetime then
					a[2].Lifetime = 0
				end
				return o(table.unpack(a))
			end
			hmod:SetAttribute("HC", true)
			hooked["CreateNote"] = true
			table.insert(restorers, function()
				t.CreateNote = o
				hmod:SetAttribute("HC", nil)
			end)
		end
	end

	local function sendSequence()
		local hg = miniUi("HammerMinigame")
		if not (hg and hg:IsA("GuiObject") and hg.Visible) then return end

		local debris = workspace:FindFirstChild("Debris")
		local mold = debris and debris:FindFirstChild("Mold")
		local click = mold and mold:FindFirstChildOfClass("ClickDetector")
		if click and typeof(fireclickdetector) == "function" then
			for _ = 1, 3 do
				pcall(function()
					fireclickdetector(click)
				end)
				task.wait(0.08)
			end
		end

		local ok, rf = pcall(function()
			return RS.Shared.Packages.Knit.Services.ForgeService.RF.ChangeSequence
		end)
		if not ok or not rf then
			n("ChangeSequence remote not found")
			task.wait(2)
			return
		end

		local now = workspace:GetServerTimeNow()
		pcall(function()
			rf:InvokeServer("Pour", {
				ClientTime = now,
				InContact = true
			})
		end)
		task.wait(0.15)
		pcall(function()
			rf:InvokeServer("Hammer", {
				ClientTime = now + 4.02
			})
		end)
	end

	-- hooks keep installing in the background from load, so they exist before a forge begins
	task.spawn(function()
		while not unloadState.unloaded do
			pcall(hookStart)
			pcall(hookNotes)
			task.wait(1.5)
		end
	end)

	local function startLoop()
		if loopRunning then return end
		loopRunning = true
		task.spawn(function()
			while enabled do
				task.wait(0.35)
				pcall(sendSequence)
			end
			loopRunning = false
		end)
	end

	ForgeTab:CreateSection("Instant Forge")

	ForgeTab:CreateToggle({
		Name = "Auto Forge 100%",
		CurrentValue = false,
		Flag = "AutoForge_Instant",
		Callback = function(v)
			enabled = v and true or false
			if not enabled then return end

			pcall(hookStart)
			pcall(hookNotes)
			startLoop()

			if not controllerRoot() then
				n("ForgeController not found - hooks off, remote loop only")
			else
				n(string.format(
					"Auto Forge 100%% ON | Melt:%s Pour:%s Notes:%s",
					hooked["MeltMinigame"] and "ok" or "no",
					hooked["PourMinigame"] and "ok" or "no",
					hooked["CreateNote"] and "ok" or "no"
				))
			end
		end,
	})
end

-- AUTO POTIONS

local AutoTab = Window:CreateTab("Auto", 4483362458)
local AutoPotSection = AutoTab:CreateSection("auto use poitions")

local autoPotions = {
	enabled = false,
	running = false,
	selected = {},
	defaultDuration = 300, -- seconds a potion is assumed to last when the game doesn't say
	drinkWait = 1.5,       -- seconds to wait for the drink when no drink animation can be detected
	usedAt = {},           -- [potionName] = clock of the last successful drink
	retryAt = {},          -- [potionName] = clock before which a failed drink isn't retried
}

local AutoPotStatus = AutoTab:CreateParagraph({
	Title = "Potions Status",
	Content = "Idle",
})

local lastPotionStatus
local function setPotionStatus(text)
	if text == lastPotionStatus then return end
	lastPotionStatus = text
	if AutoPotStatus then
		pcall(function()
			AutoPotStatus:Set({
				Title = "Potions Status",
				Content = text,
			})
		end)
	end
end

local function potionFolder()
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local extras = assets and assets:FindFirstChild("Extras")
	return extras and extras:FindFirstChild("Potion")
end

local function buildPotionOptions()
	local names = {}
	local folder = potionFolder()
	if folder then
		for _, inst in ipairs(folder:GetChildren()) do
			if inst.Name and typeof(inst.Name) == "string" then
				table.insert(names, inst.Name)
			end
		end
	end
	table.sort(names)
	return names
end

local potionOptions = buildPotionOptions()

AutoTab:CreateDropdown({
	Name = "Potions to Auto-Use",
	Options = potionOptions,
	MultipleOptions = true,
	CurrentOption = autoPotions.selected,
	Flag = "Auto_Potions_List",
	Callback = function(opts)
		if type(opts) == "table" and #opts > 0 then
			autoPotions.selected = opts
		else
			autoPotions.selected = {}
		end
	end,
})

AutoTab:CreateSlider({
	Name = "Default Potion Duration (s)",
	Range = { 30, 3600 },
	Increment = 30,
	Suffix = "s",
	CurrentValue = autoPotions.defaultDuration,
	Flag = "Auto_Potions_Duration",
	Callback = function(v)
		autoPotions.defaultDuration = v
	end,
})

AutoTab:CreateSlider({
	Name = "Drink Wait if No Animation (s)",
	Range = { 0, 5 },
	Increment = 0.5,
	Suffix = "s",
	CurrentValue = autoPotions.drinkWait,
	Flag = "Auto_Potions_DrinkWait",
	Callback = function(v)
		autoPotions.drinkWait = v
	end,
})

-- How long a drink lasts: read from the potion's own data when it has any, otherwise the slider value
local POTION_DURATION_KEYS = { "Duration", "BuffDuration", "Time", "Length", "Lifetime" }
local function potionDuration(name)
	local folder = potionFolder()
	local template = folder and folder:FindFirstChild(name)
	if template then
		for _, key in ipairs(POTION_DURATION_KEYS) do
			local v = tonumber(template:GetAttribute(key))
			if not v then
				local child = template:FindFirstChild(key, true)
				if child and child:IsA("ValueBase") then
					v = tonumber(child.Value)
				end
			end
			if v and v > 0 and v < 86400 then return v end
		end
	end
	return autoPotions.defaultDuration
end

-- Text of any "Active Boosts" style label on screen, lower-cased, refreshed every few seconds. If a potion's
-- full name shows up in it, that potion is already running and gets left alone.
local boostCache = { text = "", at = 0 }
local function boostsText()
	local now = tick()
	if now - boostCache.at < 3 then return boostCache.text end
	boostCache.at = now
	local found = {}
	local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if pg then
		for _, d in ipairs(pg:GetDescendants()) do
			if d:IsA("TextLabel") and d.Visible then
				local t = d.Text
				if t ~= "" and (t:find("Boost", 1, true) or t:find("Buff", 1, true)) then
					table.insert(found, string.lower(t))
				end
			end
		end
	end
	boostCache.text = table.concat(found, " | ")
	return boostCache.text
end

local function potionTimeLeft(name)
	local usedAt = autoPotions.usedAt[name]
	if not usedAt then return nil end
	local left = potionDuration(name) - (tick() - usedAt)
	return left > 0 and left or nil
end

local function isPotionActive(name)
	if potionTimeLeft(name) then return true end
	return boostsText():find(string.lower(name), 1, true) ~= nil
end

local function formatSeconds(seconds)
	seconds = math.max(0, math.floor(seconds))
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- Equips the potion, uses it and waits for the drink animation to play out before touching anything else,
-- then puts back whatever was in hand. The farms hold still meanwhile (potionState.drinking), so nothing
-- swaps the tool and cuts the drink short. Returns true on success, false plus a reason otherwise
-- ("missing" means it isn't in the backpack, which is not an error).
local function drinkPotion(name)
	local char = LocalPlayer.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local backpack = LocalPlayer:FindFirstChild("Backpack")
	local tool = (backpack and backpack:FindFirstChild(name)) or (char and char:FindFirstChild(name))
	if not (hum and tool and tool:IsA("Tool")) then return false, "missing" end

	local rfOk, rf = pcall(function()
		return ReplicatedStorage.Shared.Packages.Knit.Services.ToolService.RF.ToolActivated
	end)
	if not (rfOk and rf) then return false, "remote" end

	local stillOn = function() return autoPotions.enabled and not unloadState.unloaded end
	local success, reason = false, "failed"

	potionState.drinking = true
	local ran = pcall(function()
		local previous = char:FindFirstChildOfClass("Tool")

		-- 1. get the potion into your hand
		if previous ~= tool then
			pcall(function() hum:EquipTool(tool) end)
			local t0 = tick()
			while tool.Parent ~= char and tick() - t0 < 1 do
				task.wait(0.03)
			end
		end

		-- 2. let the equip animation finish, so it isn't mistaken for the drink
		waitActionIdle(1, 0.08, stillOn)

		-- 3. drink
		local before = playingActionTracks()
		local invoked, result = pcall(function()
			return rf:InvokeServer(name)
		end)

		if invoked and result ~= false then
			success = true

			-- 4. wait for the drink animation to start, then for it to end
			local started = false
			local deadline = tick() + 0.8
			while not started and tick() < deadline and stillOn() do
				for track in pairs(playingActionTracks()) do
					if not before[track] then started = true end
				end
				if not started then task.wait(0.03) end
			end
			if started then
				waitActionIdle(8, 0.2, stillOn)
			elseif (tonumber(autoPotions.drinkWait) or 0) > 0 then
				-- no animation detected: wait out a fixed time instead
				local t0 = tick()
				while tick() - t0 < autoPotions.drinkWait and stillOn() do
					task.wait(0.05)
				end
			end
		end

		-- 5. back to what you were holding (the weapon / pickaxe), or empty-handed if nothing was
		if previous and previous ~= tool and previous.Parent then
			pcall(function() hum:EquipTool(previous) end)
		elseif not previous and tool.Parent == char then
			pcall(function() hum:UnequipTools() end)
		end
	end)
	potionState.drinking = false

	if ran and success then return true end
	return false, reason
end

local function autoPotionLoop()
	if autoPotions.running then return end
	autoPotions.running = true
	setPotionStatus("Auto potions running...")

	while autoPotions.enabled do
		if #autoPotions.selected == 0 then
			setPotionStatus("No potions selected")
		else
			local lines = {}
			for _, potionName in ipairs(autoPotions.selected) do
				if not autoPotions.enabled then break end
				local now = tick()
				if isPotionActive(potionName) then
					local left = potionTimeLeft(potionName)
					table.insert(lines, potionName .. ": active" .. (left and (" (" .. formatSeconds(left) .. " left)") or ""))
				elseif (autoPotions.retryAt[potionName] or 0) > now then
					table.insert(lines, potionName .. ": failed, retrying soon")
				else
					setPotionStatus("Drinking " .. potionName .. "...")
					local used, reason = drinkPotion(potionName)
					if used then
						autoPotions.usedAt[potionName] = tick()
						autoPotions.retryAt[potionName] = nil
						table.insert(lines, potionName .. ": used")
						task.wait(0.3)
					elseif reason == "missing" then
						table.insert(lines, potionName .. ": none in backpack")
					else
						autoPotions.retryAt[potionName] = tick() + 10
						table.insert(lines, potionName .. ": failed (" .. tostring(reason) .. ")")
					end
				end
			end
			setPotionStatus(#lines > 0 and table.concat(lines, "\n") or "Idle")
		end
		task.wait(1)
	end

	autoPotions.running = false
	setPotionStatus("Auto potions stopped")
end

AutoTab:CreateToggle({
	Name = "Enable Auto Potions",
	CurrentValue = false,
	Flag = "Auto_Potions_Enable",
	Callback = function(v)
		autoPotions.enabled = v and true or false
		if autoPotions.enabled then
			setPotionStatus("Starting auto potions...")
			task.spawn(autoPotionLoop)
		else
			setPotionStatus("Stopped")
		end
	end,
})

AutoTab:CreateButton({
	Name = "Reset Potion Timers",
	Callback = function()
		table.clear(autoPotions.usedAt)
		table.clear(autoPotions.retryAt)
		boostCache.at = 0
	end,
})

-- AUTO PLAYER MOVEMENT

local autoMovement = {
	alwaysRun = false,
	autoDodge = false,
}

local AutoMoveSection = AutoTab:CreateSection("auto player movement")

local function runCharacter()
	pcall(function()
		local CharacterService = Knit.GetService("CharacterService")
		CharacterService:Run()
	end)
end

local function stopRunCharacter()
	pcall(function()
		local CharacterService = Knit.GetService("CharacterService")
		CharacterService:StopRun()
	end)
end

local function dashAwayFromTarget(humanoid, hrp, targetPart)
	if not (humanoid and hrp and targetPart) then return end
	pcall(function()
		local CharacterService = Knit.GetService("CharacterService")
		local toEnemy = (targetPart.Position - hrp.Position)
		local flat = Vector3.new(toEnemy.X, 0, toEnemy.Z)
		if flat.Magnitude < 0.1 then return end
		local away = -flat.Unit
		local rootCF = hrp.CFrame
		local look = rootCF.LookVector
		local right = rootCF.RightVector
		look = Vector3.new(look.X, 0, look.Z).Unit
		right = Vector3.new(right.X, 0, right.Z).Unit
		local dotL = look:Dot(away)
		local dotR = right:Dot(away)
		local dir, sign
		if math.abs(dotL) >= math.abs(dotR) then
			if dotL >= 0 then
				dir, sign = "LookVector", "+"
			else
				dir, sign = "LookVector", "-"
			end
		else
			if dotR >= 0 then
				dir, sign = "RightVector", "+"
			else
				dir, sign = "RightVector", "-"
			end
		end
		CharacterService:Dash(dir, sign)
	end)
end

local autoMovementRunning = false

local function autoMovementLoop()
	if autoMovementRunning then return end
	autoMovementRunning = true
	local lastHealth
	local lastDodgeTime = 0
	while autoMovement.alwaysRun or autoMovement.autoDodge do
		local char = LocalPlayer and LocalPlayer.Character or nil
		local humanoid = char and char:FindFirstChildOfClass("Humanoid") or nil
		local hrp = char and char:FindFirstChild("HumanoidRootPart") or nil
		if humanoid and hrp then
			local health = humanoid.Health
			if autoMovement.alwaysRun and humanoid.MoveDirection.Magnitude > 0.1 then
				runCharacter()
			end
			if autoMovement.autoDodge and lastHealth and health < lastHealth - 0.5 and health > 0 then
				if time() - lastDodgeTime > 1 then
					local nearestPart
					local nearestDist = math.huge
					for _, model in ipairs(workspace.Living:GetChildren()) do
						if model:IsA("Model") and model ~= char then
							local part = model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
							if part then
								local d = (part.Position - hrp.Position).Magnitude
								if d < nearestDist then
									nearestDist = d
									nearestPart = part
								end
							end
						end
					end
					if nearestPart and nearestDist < 60 then
						dashAwayFromTarget(humanoid, hrp, nearestPart)
						lastDodgeTime = time()
					end
				end
			end
			lastHealth = health
		else
			lastHealth = nil
		end
		wait(0.1)
	end
	autoMovementRunning = false
end

AutoTab:CreateToggle({
	Name = "Always Run",
	CurrentValue = false,
	Flag = "Auto_Move_AlwaysRun",
	Callback = function(v)
		autoMovement.alwaysRun = v
		if not v then
			stopRunCharacter()
		end
		if autoMovement.alwaysRun or autoMovement.autoDodge then
			spawn(autoMovementLoop)
		end
	end,
})

AutoTab:CreateToggle({
	Name = "Auto Dodge (dash on hit)",
	CurrentValue = false,
	Flag = "Auto_Move_AutoDodge",
	Callback = function(v)
		autoMovement.autoDodge = v
		if autoMovement.alwaysRun or autoMovement.autoDodge then
			spawn(autoMovementLoop)
		end
	end,
})

-- Full ore list from game data (used by Auto Sell)
local oreOptions = {}
do
	local ok, arr = pcall(function()
		return Utils.FormArrayFromNames(Ore)
	end)
	if ok and type(arr) == "table" then
		for _, name in ipairs(arr) do
			if type(name) == "string" then
				table.insert(oreOptions, name)
			end
		end
	else
		for name in pairs(Ore) do
			if type(name) == "string" then
				table.insert(oreOptions, name)
			end
		end
	end
	table.sort(oreOptions)
end

local AutoSellTab = Window:CreateTab("Auto Sell", 4483362458)

local autoSell = {
	enabled = false,
	selectedOres = {},      -- From the static ore list
	selectedInvItems = {},  -- From the dynamic inventory list
	interval = 10,
	sellAmount = 100,
}

-- Initial options for dynamic list
local currentInvOptions = {"Click Refresh Inventory"}

local function getInventoryFromUI()
	local inv = {}
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then return inv end
	
	-- Specific path provided by user:
	-- Menu.Frame.Frame.Menus.Stash.Background.[ItemName].Main.Quantity / .ItemName
	local menu = pg:FindFirstChild("Menu")
	local frame1 = menu and menu:FindFirstChild("Frame")
	local frame2 = frame1 and frame1:FindFirstChild("Frame")
	local menus = frame2 and frame2:FindFirstChild("Menus")
	local stash = menus and menus:FindFirstChild("Stash")
	local container = stash and stash:FindFirstChild("Background")
	
	if not container then 
		container = stash 
	end
	
	if not container then
		if autoSell.enabled then
			print("[Forge] Debug: Could not find Stash UI at PlayerGui.Menu.Frame.Frame.Menus.Stash.Background")
		end
		return inv 
	end
	
	for _, itemFrame in ipairs(container:GetChildren()) do
		local main = itemFrame:FindFirstChild("Main")
		if main then
			local nameLbl = main:FindFirstChild("ItemName")
			local qtyLbl = main:FindFirstChild("Quantity")
			
			if nameLbl and qtyLbl and nameLbl:IsA("TextLabel") and qtyLbl:IsA("TextLabel") then
				local name = nameLbl.Text
				local qtyStr = qtyLbl.Text -- e.g. "x32"
				local qty = tonumber(qtyStr:match("%d+")) or 0
				
				if name and name ~= "" and qty > 0 then
					inv[name] = qty
				end
			end
		end
	end
	
	return inv
end

local InvDropdown -- Forward declaration

local function RefreshInventoryList()
	local inv = getInventoryFromUI()
	local options = {}
	for name, _ in pairs(inv) do
		table.insert(options, name)
	end
	table.sort(options)
	
	if #options == 0 then
		options = {"No items found (Open Stash)"}
	end
	
	currentInvOptions = options
	
	if InvDropdown then
		-- Use Refresh to update the list of options
		InvDropdown:Refresh(currentInvOptions, {})
	end
	print("[Forge] Refreshed inventory list. Found " .. #options .. " items.")
end

local function performAutoSell()
	local inv = getInventoryFromUI()
	local basket = {}
	local hasItems = false
	
	-- Combine selections from both dropdowns
	local selectedSet = listToSet(autoSell.selectedOres)
	local invSet = listToSet(autoSell.selectedInvItems)
	
	-- Helper to check if item is selected in either list
	local function isSelected(name)
		if selectedSet[name] then return true end
		if invSet[name] then return true end
		-- Handle "Any" from ore list
		if selectedSet["Any"] then
			for _, v in ipairs(oreOptions) do
				if v == name then return true end
			end
		end
		return false
	end
	
	local batchSize = tonumber(autoSell.sellAmount) or 100
	
	for itemName, amount in pairs(inv) do
		if isSelected(itemName) and amount > 0 then
			local sellQty = math.min(amount, batchSize)
			if sellQty > 0 then
				basket[itemName] = sellQty
				hasItems = true
			end
		end
	end
	
	if hasItems then
		local args = {
			"SellConfirm",
			{
				Basket = basket
			}
		}
		
		print("[Forge] Attempting to sell:", HttpService:JSONEncode(basket))
		
		local rs = game:GetService("ReplicatedStorage")
		local shared = rs:WaitForChild("Shared", 2)
		local packages = shared and shared:WaitForChild("Packages", 2)
		local knit = packages and packages:WaitForChild("Knit", 2)
		local services = knit and knit:WaitForChild("Services", 2)
		local dialogue = services and services:WaitForChild("DialogueService", 2)
		local rf = dialogue and dialogue:WaitForChild("RF", 2)
		local runCmd = rf and rf:WaitForChild("RunCommand", 2)
			
		if runCmd then
			pcall(function()
				runCmd:InvokeServer(unpack(args))
				print("[Forge] Sell command sent!")
			end)
		else
			warn("[Forge] Failed to find DialogueService RunCommand remote!")
		end
	end
end

AutoSellTab:CreateToggle({
	Name = "Enable Auto Sell",
	CurrentValue = false,
	Flag = "Forge_AutoSellEnabled",
	Callback = function(v)
		autoSell.enabled = v
		if v then
			task.spawn(function()
				while autoSell.enabled do
					performAutoSell()
					task.wait(autoSell.interval or 10)
				end
			end)
		end
	end,
})

-- Dropdown 1: Pre-defined Ores
AutoSellTab:CreateDropdown({
	Name = "Ores to Auto Sell (Pre-select)",
	Options = oreOptions,
	MultipleOptions = true,
	CurrentOption = autoSell.selectedOres,
	Flag = "Forge_AutoSellOres",
	Callback = function(opts)
		if type(opts) == "table" then
			autoSell.selectedOres = opts
		end
	end,
})

-- Dropdown 2: Dynamic Inventory
AutoSellTab:CreateButton({
	Name = "Refresh Inventory List",
	Callback = function()
		RefreshInventoryList()
	end,
})

InvDropdown = AutoSellTab:CreateDropdown({
	Name = "Inventory Items to Sell",
	Options = currentInvOptions,
	MultipleOptions = true,
	CurrentOption = {},
	Flag = "Forge_AutoSellInvItems",
	Callback = function(opts)
		if type(opts) == "table" then
			autoSell.selectedInvItems = opts
		end
	end,
})

AutoSellTab:CreateSlider({
	Name = "Sell Amount (Batch Size)",
	Range = { 1, 1000 },
	Increment = 1,
	CurrentValue = 100,
	Flag = "Forge_AutoSellAmount",
	Callback = function(v)
		autoSell.sellAmount = v
	end,
})

AutoSellTab:CreateSlider({
	Name = "Sell Interval (s)",
	Range = { 5, 120 },
	Increment = 5,
	CurrentValue = 10,
	Flag = "Forge_AutoSellInterval",
	Callback = function(v)
		autoSell.interval = v
	end,
})

-- OPEN EQUIPMENT SELLER
-- Weapons and armor are bought by Marbles (Stonewake's Cross, south of the Forge) and by Wo (Forgotten Kingdom
-- and Frostspire Expanse). That is a different NPC from the ore buyer Greedy Cey that Auto Sell above talks
-- to, and it needs its dialogue/shop window open so you can pick the gear to sell.
-- This opens that window from wherever you are, without moving you: it finds the NPC's ProximityPrompt, lifts
-- its range limits on your side only, fires it, and puts the prompt's settings back. Walking to the NPC is
-- only done if "Walk To NPC If Needed" is on and opening from here didn't work.
do
	local SAVE_FOLDER = "TheForgeBotFarm"
	local SAVE_PATH = SAVE_FOLDER .. "/equipment_sellers.json"

	local seller = {
		choice = "Any (nearest)",
		walkFallback = false,
		busy = false,
		pos = {}, -- [npcName] = where its prompt was last seen, so the area can be streamed in from far away
	}

	local NPC_NAMES = { "Marbles", "Wo" }

	-- remembered positions, kept between sessions
	pcall(function()
		if type(isfile) == "function" and type(readfile) == "function" and isfile(SAVE_PATH) then
			local data = HttpService:JSONDecode(readfile(SAVE_PATH))
			if type(data) == "table" then
				for _, name in ipairs(NPC_NAMES) do
					local v = data[name]
					if type(v) == "table" and tonumber(v.x) and tonumber(v.y) and tonumber(v.z) then
						seller.pos[name] = Vector3.new(v.x, v.y, v.z)
					end
				end
			end
		end
	end)

	local function savePositions()
		pcall(function()
			if type(writefile) ~= "function" then return end
			if type(isfolder) == "function" and type(makefolder) == "function" and not isfolder(SAVE_FOLDER) then
				makefolder(SAVE_FOLDER)
			end
			local data = {}
			for name, pos in pairs(seller.pos) do
				data[name] = { x = pos.X, y = pos.Y, z = pos.Z }
			end
			writefile(SAVE_PATH, HttpService:JSONEncode(data))
		end)
	end

	local SellerStatus = AutoSellTab:CreateParagraph({ Title = "Equipment Seller", Content = "Idle" })
	local lastSellerStatus
	local function setSellerStatus(text)
		if text == lastSellerStatus then return end
		lastSellerStatus = text
		pcall(function()
			SellerStatus:Set({ Title = "Equipment Seller", Content = text })
		end)
	end

	local function guiShown(inst)
		local node = inst
		while node and node ~= game do
			if node:IsA("GuiObject") and not node.Visible then return false end
			if node:IsA("ScreenGui") and not node.Enabled then return false end
			node = node.Parent
		end
		return true
	end

	-- how much text is on screen: opening a dialogue or shop window adds a lot of it at once
	local function shownTextCount()
		local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		if not pg then return 0 end
		local count = 0
		for _, d in ipairs(pg:GetDescendants()) do
			if (d:IsA("TextLabel") or d:IsA("TextButton")) and d.Text ~= "" and guiShown(d) then
				count = count + 1
			end
		end
		return count
	end

	local function promptPosition(prompt)
		local parent = prompt.Parent
		if not parent then return nil end
		if parent:IsA("BasePart") then return parent.Position end
		if parent:IsA("Attachment") then return parent.WorldPosition end
		if parent:IsA("Model") then return parent:GetPivot().Position end
		local part = parent:FindFirstAncestorWhichIsA("BasePart")
		return part and part.Position or nil
	end

	-- lower-case text describing a prompt: its own texts plus the names of what it sits on
	local function describePrompt(prompt)
		local parts = { prompt.ObjectText, prompt.ActionText, prompt.Name }
		local node = prompt.Parent
		for _ = 1, 4 do
			if not node or node == workspace then break end
			table.insert(parts, node.Name)
			node = node.Parent
		end
		return string.lower(table.concat(parts, " "))
	end

	-- which seller NPC a prompt belongs to ("Wo" is short, so it must be a word of its own)
	local function npcOf(text)
		if text:find("marbles", 1, true) then return "Marbles" end
		if text:find("%f[%a]wo%f[%A]") or text:find("woshop", 1, true) or text:find("wo's", 1, true) then
			return "Wo"
		end
		return nil
	end

	local function wantedNames()
		if seller.choice == "Marbles" or seller.choice == "Wo" then return { seller.choice } end
		return NPC_NAMES
	end

	-- nearest matching prompt, with the NPC it belongs to
	local function findSellerPrompt()
		local wanted = {}
		for _, name in ipairs(wantedNames()) do wanted[name] = true end
		local hrp = getHumanoidRootPart()
		local best, bestName, bestDist
		for _, d in ipairs(workspace:GetDescendants()) do
			if d:IsA("ProximityPrompt") then
				local name = npcOf(describePrompt(d))
				if name and wanted[name] then
					local pos = promptPosition(d)
					local dist = (hrp and pos) and (hrp.Position - pos).Magnitude or math.huge
					if not best or dist < bestDist then
						best, bestName, bestDist = d, name, dist
					end
				end
			end
		end
		return best, bestName
	end

	local function locatePrompt()
		local prompt, name = findSellerPrompt()
		if not prompt then
			-- not loaded where you are: stream in the area around a remembered NPC and look again
			for _, npc in ipairs(wantedNames()) do
				local pos = seller.pos[npc]
				if pos then
					setSellerStatus("Loading the area around " .. npc .. "...")
					pcall(function() LocalPlayer:RequestStreamAroundAsync(pos, 5) end)
					prompt, name = findSellerPrompt()
					if prompt then break end
				end
			end
		end
		if prompt then
			local pos = promptPosition(prompt)
			if pos and (not seller.pos[name] or (seller.pos[name] - pos).Magnitude > 5) then
				seller.pos[name] = pos
				savePositions()
			end
		end
		return prompt, name
	end

	local function triggerPrompt(prompt)
		if type(fireproximityprompt) == "function" then
			if pcall(fireproximityprompt, prompt) then return true end
		end
		-- no executor helper: hold the prompt the way a player would
		return pcall(function()
			prompt:InputHoldBegin()
			task.wait((prompt.HoldDuration or 0) + 0.1)
			prompt:InputHoldEnd()
		end)
	end

	-- fire from where you stand: lift the prompt's range / line-of-sight / hold limits on this client only,
	-- fire it, then put every setting back
	local function fireFromHere(prompt)
		local lifted = { MaxActivationDistance = 100000, RequiresLineOfSight = false, HoldDuration = 0, Enabled = true }
		local original = {}
		for key, value in pairs(lifted) do
			pcall(function()
				original[key] = prompt[key]
				prompt[key] = value
			end)
		end
		local fired = triggerPrompt(prompt)
		task.wait(1.2)
		for key, value in pairs(original) do
			pcall(function() prompt[key] = value end)
		end
		return fired
	end

	local function openEquipmentSeller()
		if seller.busy then return end
		seller.busy = true
		pcall(function()
			setSellerStatus("Looking for the equipment seller...")
			local prompt, name = locatePrompt()
			if not prompt then
				setSellerStatus("Can't find Marbles or Wo from here. Stand near one of them once and it will be remembered.")
				return
			end

			-- 1. from where you stand
			local before = shownTextCount()
			setSellerStatus("Opening " .. name .. "...")
			fireFromHere(prompt)
			if shownTextCount() - before >= 3 then
				setSellerStatus(name .. " opened")
				return
			end

			-- 2. walking up to it, only if allowed
			if seller.walkFallback then
				local pos = promptPosition(prompt)
				local hrp = getHumanoidRootPart()
				if pos and hrp then
					setSellerStatus("Opening from here didn't work, walking to " .. name .. "...")
					local reach = tonumber(prompt.MaxActivationDistance) or 10
					local away = Vector3.new(hrp.Position.X - pos.X, 0, hrp.Position.Z - pos.Z)
					if away.Magnitude < 0.1 then away = Vector3.new(1, 0, 0) end
					local stand = pos + away.Unit * math.min(4, reach * 0.5) + Vector3.new(0, 2, 0)
					pcall(function()
						tweenToPosition(stand, oreFarm.tweenSpeed)
					end)
					before = shownTextCount()
					triggerPrompt(prompt)
					task.wait(1.2)
					if shownTextCount() - before >= 3 then
						setSellerStatus(name .. " opened")
						return
					end
				end
			end

			setSellerStatus(seller.walkFallback and ("Couldn't open " .. name .. "'s window")
				or ("Couldn't open " .. name .. " from here (turn on Walk To NPC If Needed to allow a walk)"))
		end)
		seller.busy = false
	end

	AutoSellTab:CreateSection("Equipment Seller (Marbles / Wo)")

	AutoSellTab:CreateDropdown({
		Name = "Equipment Seller NPC",
		Options = { "Any (nearest)", "Marbles", "Wo" },
		CurrentOption = { "Any (nearest)" },
		MultipleOptions = false,
		Flag = "AutoSell_SellerNPC",
		Callback = function(opts)
			local choice = type(opts) == "table" and opts[1] or opts
			if choice == "Any (nearest)" or choice == "Marbles" or choice == "Wo" then
				seller.choice = choice
			end
		end,
	})

	AutoSellTab:CreateButton({
		Name = "Open Equipment Seller",
		Callback = function()
			task.spawn(openEquipmentSeller)
		end,
	})

	AutoSellTab:CreateKeybind({
		Name = "Open Equipment Seller Key",
		CurrentKeybind = "J",
		HoldToInteract = false,
		Flag = "AutoSell_SellerKey",
		Callback = function()
			task.spawn(openEquipmentSeller)
		end,
	})

	AutoSellTab:CreateToggle({
		Name = "Walk To NPC If Needed",
		CurrentValue = false,
		Flag = "AutoSell_SellerWalk",
		Callback = function(v)
			seller.walkFallback = v and true or false
		end,
	})
end

local SettingsTab = Window:CreateTab("Settings", 4483362458)

-- Anti-AFK (non-mouse) - default enabled
do
    local VirtualInputManager = game:GetService("VirtualInputManager")
    local ContextActionService = game:GetService("ContextActionService")

    local antiAfk = {
        enabled = true,
        running = false,
        interval = 60,
        key = Enum.KeyCode.ButtonR3,
        bindName = "PVB_AntiAFK_Sink",
    }

    local function AA_BindSink()
        pcall(function() ContextActionService:UnbindAction(antiAfk.bindName) end)
        pcall(function()
            ContextActionService:BindAction(antiAfk.bindName, function()
                return Enum.ContextActionResult.Sink
            end, false, antiAfk.key)
        end)
    end

    local function AA_UnbindSink()
        pcall(function() ContextActionService:UnbindAction(antiAfk.bindName) end)
    end

    local function AA_Tap()
        pcall(function() VirtualInputManager:SendKeyEvent(true, antiAfk.key, false, game) end)
        task.wait(0.06)
        pcall(function() VirtualInputManager:SendKeyEvent(false, antiAfk.key, false, game) end)
    end

    local function AA_Start()
        if antiAfk.running then return end
        antiAfk.running = true
        AA_BindSink()
        task.spawn(function()
            while antiAfk.enabled do
                AA_Tap()
                local waitFor = (antiAfk.interval or 60) + math.random(-2, 2)
                if waitFor < 10 then waitFor = 10 end
                for _ = 1, waitFor * 10 do
                    if not antiAfk.enabled then break end
                    task.wait(0.1)
                end
            end
            antiAfk.running = false
            AA_UnbindSink()
        end)
    end

    local AntiAFKSection = SettingsTab:CreateSection("Anti-AFK")
    local AntiAfkToggle = SettingsTab:CreateToggle({
        Name = "Enable Anti-AFK",
        CurrentValue = true,
        Flag = "EnableAntiAFK",
        Callback = function(v)
            antiAfk.enabled = v and true or false
            if v then AA_Start() end
        end,
    })
    SettingsTab:CreateSlider({
        Name = "AFK Tap Interval (sec)",
        Range = {30, 180},
        Increment = 5,
        CurrentValue = 60,
        Flag = "AntiAFK_Interval",
        Callback = function(v)
            local n = tonumber(v)
            if n and n >= 10 then antiAfk.interval = n end
        end,
    })

    onUnload(function() antiAfk.enabled = false end)

    -- Ensure default-enabled behavior on first load
    if antiAfk.enabled then AA_Start() end
end


-- AUTO EXECUTE
-- Always on, no menu: after every teleport to another server or place, the executor's queue_on_teleport
-- loads this script again from the link below, and your saved settings come back with it.
-- Rejoining from the Roblox menu doesn't count as a teleport; for that, put the script in your
-- executor's autoexec folder.
do
	local SCRIPT_URL = "https://raw.githubusercontent.com/Ambatron132/Proxy/refs/heads/main/aw.lua"

	local queueTeleport = (type(queue_on_teleport) == "function" and queue_on_teleport)
		or (type(syn) == "table" and type(syn.queue_on_teleport) == "function" and syn.queue_on_teleport)
		or (type(fluxus) == "table" and type(fluxus.queue_on_teleport) == "function" and fluxus.queue_on_teleport)
		or nil

	local loader = string.format([[
		if not game:IsLoaded() then game.Loaded:Wait() end
		task.wait(2)
		loadstring(game:HttpGet(%q))()
	]], SCRIPT_URL)

	if queueTeleport then
		local queued = false
		local teleportConn = LocalPlayer.OnTeleport:Connect(function(state)
			if unloadState.unloaded then return end
			if state == Enum.TeleportState.Failed then
				queued = false
				return
			end
			-- the state fires several times per teleport: queue once, or the script would run twice
			if queued then return end
			queued = true
			pcall(queueTeleport, loader)
		end)
		onUnload(function()
			teleportConn:Disconnect()
		end)
	else
		task.delay(6, function()
			if unloadState.unloaded then return end
			pcall(function()
				Rayfield:Notify({
					Title = "Auto Execute",
					Content = "This executor has no queue_on_teleport. Put the script in your executor's autoexec folder instead.",
					Duration = 6,
				})
			end)
		end)
	end
end

-- UNLOAD
-- Stops every feature, removes everything the script drew, releases held keys, puts the game's hooked
-- functions back, then closes the menu. Also runs automatically if the script is executed again.
do
	local function unloadScript()
		if unloadState.unloaded then return end
		unloadState.unloaded = true

		-- every loop re-checks these, so they wind down on their own
		oreFarm.enabled = false
		oreFarm.rocksESPEnabled = false
		mobFarm.enabled = false
		mobFarm.mobsESPEnabled = false
		killAura.enabled = false
		autoPotions.enabled = false
		autoSell.enabled = false
		for _, fn in ipairs(unloadHooks) do pcall(fn) end

		-- drawings, held keys, render bindings
		pcall(clearRocksESP)
		pcall(clearMobsESP)
		pcall(clearPathLine)
		pcall(sprintOff)
		pcall(function() RunService:UnbindFromRenderStep("ForgeSteer") end)

		-- cancel any walk in progress
		pcall(function()
			local char = LocalPlayer.Character
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			local hrp = char and char:FindFirstChild("HumanoidRootPart")
			if hum and hrp then hum:MoveTo(hrp.Position) end
		end)

		if forgeEnv.ForgeFarmUnload == unloadScript then
			forgeEnv.ForgeFarmUnload = nil
		end

		-- let the loops and tweens notice, then close the menu
		task.delay(0.4, function()
			pcall(function() Rayfield:Destroy() end)
		end)
	end

	forgeEnv.ForgeFarmUnload = unloadScript

	SettingsTab:CreateSection("Script")
	SettingsTab:CreateButton({
		Name = "Unload Script",
		Callback = unloadScript,
	})
end

-- AUTO SAVE / LOAD CONFIG
-- Rayfield writes the config file by itself whenever a setting changes (every element has a Flag), but it only
-- loads one back when asked. This runs last, once every tab exists, so each saved value finds its control.
pcall(function() Rayfield:LoadConfiguration() end)

end)
