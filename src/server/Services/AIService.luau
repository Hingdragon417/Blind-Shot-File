local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")

local Packages = ReplicatedStorage.Packages
local Knit = require(Packages.Knit)

local AIService = Knit.CreateService({
	Name = "AIService",
	Client = {},
	DetectionDistance = 50,
	PlayerTrail = {},
})

-- add status logger
local function LogStatus(msg)
	print(("[AIService] %s"):format(msg))
end

function AIService:KnitStart()
	task.spawn(function()
		self:PatrolWaypoints()
	end)
end

function AIService:KnitInit() end

function AIService:FindMyersModel()
	local myers

	repeat
		myers = workspace:FindFirstChild("Myers")
		if not myers then
			task.wait(1)
		end
	until myers

	return myers
end

function AIService:GetWaypoints()
	local waypoints = {}

	for _, waypoint in ipairs(workspace:WaitForChild("Waypoints"):GetChildren()) do
		if waypoint:IsA("Attachment") then
			table.insert(waypoints, waypoint)
		end
	end

	return waypoints
end

function AIService:GetPath()
	local path = PathfindingService:CreatePath({
		AgentRadius = 2,
		AgentHeight = 5,
		AgentCanJump = true,
		AgentMaxSlope = 45,
	})
	return path
end

function AIService:GetClosestPlayer()
	local closestPlayer = nil
	local closestDistance = nil
	local myers = self:FindMyersModel()

	if not myers or not myers:FindFirstChild("HumanoidRootPart") then
		return nil
	end

	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character and player.Character:FindFirstChild("HumanoidRootPart") then
			local distance = (player.Character.HumanoidRootPart.Position - myers.HumanoidRootPart.Position).Magnitude

			if not closestDistance or distance < closestDistance then
				closestDistance = distance
				closestPlayer = player
			end
		end
	end

	return closestPlayer
end

-- instrument MoveToPlayer
function AIService:MoveToPlayer()
	local myers = self:FindMyersModel()
	if not myers or not myers:FindFirstChild("Humanoid") then
		return
	end

	local humanoid = myers.Humanoid
	local rootPart = myers.HumanoidRootPart

	local chaseStarted = false
	local chaseReason = "unknown"

	while task.wait(0.1) do
		local closestPlayer = self:GetClosestPlayer()
		if not closestPlayer or not closestPlayer.Character or not closestPlayer.Character:FindFirstChild("HumanoidRootPart") then
			chaseReason = "lost player"
			break
		end

		if not chaseStarted then
			chaseStarted = true
			LogStatus(("Chasing player %s"):format(closestPlayer.Name))
		end

		local playerRootPart = closestPlayer.Character.HumanoidRootPart
		local distance = (playerRootPart.Position - rootPart.Position).Magnitude
		if distance > self.DetectionDistance then
			chaseReason = "player out of range"
			break
		end

		local raycastParams = RaycastParams.new()
		raycastParams.FilterType = Enum.RaycastFilterType.Blacklist
		raycastParams.FilterDescendantsInstances = { myers }
		local direction = playerRootPart.Position - rootPart.Position
		local raycastResult = workspace:Raycast(rootPart.Position, direction, raycastParams)

		if not raycastResult or not raycastResult.Instance:IsDescendantOf(closestPlayer.Character) then
			chaseReason = "line of sight lost"
			break
		end

		local path = self:GetPath()
		local success, result = pcall(function()
			path:ComputeAsync(rootPart.Position, playerRootPart.Position)
		end)

		if success and path.Status == Enum.PathStatus.Success then
			local pathWaypoints = path:GetWaypoints()
			if #pathWaypoints > 1 then
				humanoid:MoveTo(pathWaypoints[2].Position)
			elseif #pathWaypoints > 0 then
				humanoid:MoveTo(pathWaypoints[1].Position)
			end
		else
			humanoid:MoveTo(playerRootPart.Position)
		end
	end

	if chaseStarted then
		LogStatus(("Chase ended (%s)"):format(chaseReason))
	end
end

function AIService:FindClosestWaypoint(position, waypoints)
	local closestWaypoint = nil
	local closestIndex = -1
	local minDistance = math.huge

	for i, waypoint in ipairs(waypoints) do
		local distance = (waypoint.WorldPosition - position).Magnitude
		if distance < minDistance then
			minDistance = distance
			closestWaypoint = waypoint
			closestIndex = i
		end
	end

	return closestIndex
end

-- instrument PatrolWaypoints
function AIService:PatrolWaypoints()
	local myers = self:FindMyersModel()

	for _, part in ipairs(myers:GetDescendants()) do
		if part:IsA("BasePart") then
			part:SetNetworkOwner(nil)
		end
	end

	local waypoints = self:GetWaypoints()
	local waypointIndex = 1
	local targetPosition = nil

	LogStatus("Starting patrol")

	while true do
		task.wait(0.1)

		if myers and myers:FindFirstChild("Humanoid") and myers:FindFirstChild("HumanoidRootPart") then
			local humanoid = myers.Humanoid
			local rootPart = myers.HumanoidRootPart
			local closestPlayer = self:GetClosestPlayer()

			if closestPlayer and closestPlayer.Character and closestPlayer.Character:FindFirstChild("HumanoidRootPart") then
				local distance = (closestPlayer.Character.HumanoidRootPart.Position - rootPart.Position).Magnitude

				if distance <= self.DetectionDistance then
					local raycastParams = RaycastParams.new()
					raycastParams.FilterType = Enum.RaycastFilterType.Blacklist
					raycastParams.FilterDescendantsInstances = { myers }

					local direction = (closestPlayer.Character.HumanoidRootPart.Position - rootPart.Position)
					local raycastResult = workspace:Raycast(rootPart.Position, direction, raycastParams)

					if raycastResult and raycastResult.Instance:IsDescendantOf(closestPlayer.Character) then
						LogStatus(("Player %s detected, switching to chase"):format(closestPlayer.Name))
						self:MoveToPlayer()
						-- resume patrol
						waypointIndex = self:FindClosestWaypoint(rootPart.Position, waypoints)
						if waypoints[waypointIndex] then
							targetPosition = waypoints[waypointIndex].WorldPosition
							LogStatus(("Resuming patrol at waypoint %d"):format(waypointIndex))
							humanoid:MoveTo(targetPosition)
						else
							targetPosition = nil
							LogStatus("Unable to find waypoint on resume")
						end
						continue
					end
				end
			end

			-- waypoint movement
			local hasReached = targetPosition and (rootPart.Position - targetPosition).Magnitude < 4
			if not targetPosition or hasReached then
				local currentWaypoint = waypoints[waypointIndex]
				if currentWaypoint then
					targetPosition = currentWaypoint.WorldPosition
					LogStatus(("Heading to waypoint %d"):format(waypointIndex))
					humanoid:MoveTo(targetPosition)

					waypointIndex += 1
					if waypointIndex > #waypoints then
						waypointIndex = 1
						LogStatus("Looping back to first waypoint")
					end
				end
			end
		end
	end
end

return AIService