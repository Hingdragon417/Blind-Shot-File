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
	WalkAnimationId = 78374179224946,
})

function AIService:KnitInit()
	self._walkAnimTrack = nil
	self._activeConnections = {}
	self._isChasing = false
	self._lastChaseTime = 0
	self._chaseTimeout = 2
	self._lastWaypointIndex = 1 
end

function AIService:KnitStart()
	task.spawn(function()
		self:RunAI()
	end)
end

function AIService:ApplyWalkAnimation(character)
	if not character or not character:FindFirstChild("Humanoid") then return end

	local humanoid = character.Humanoid

	if not self._walkAnimTrack then
		local walkAnim = Instance.new("Animation")
		walkAnim.AnimationId = "rbxassetid://" .. self.WalkAnimationId

		self._walkAnimTrack = humanoid:LoadAnimation(walkAnim)
		self._walkAnimTrack.Looped = true
		self._walkAnimTrack.Priority = Enum.AnimationPriority.Action
		self._walkAnimTrack:AdjustSpeed(1.5)

		self._walkAnimTrack.Stopped:Connect(function()
			if self._walkAnimTrack then
				self._walkAnimTrack:AdjustSpeed(1.5)
				self._walkAnimTrack:Play(0.15)
			end
		end)
	end

	if not self._walkAnimTrack.IsPlaying then
		self._walkAnimTrack:Play(0.3)
	end

	return self._walkAnimTrack
end

function AIService:FindMyersModel()
	local myers

	repeat
		myers = workspace:FindFirstChild("Myers")
		if not myers then
			task.wait(1)
		end
	until myers

	if myers and myers:FindFirstChild("HumanoidRootPart") and myers.HumanoidRootPart:CanSetNetworkOwnership() then
		myers.HumanoidRootPart:SetNetworkOwnershipAuto(false)
		myers.HumanoidRootPart:SetNetworkOwner(nil)

		if myers:FindFirstChild("Humanoid") then
			self:ApplyWalkAnimation(myers)
		end
	end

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

function AIService:GetClosestPlayer(myersRootPart)
	local closestPlayer = nil
	local closestDistance = nil

	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character and player.Character:FindFirstChild("HumanoidRootPart") then
			local distance = (player.Character.HumanoidRootPart.Position - myersRootPart.Position).Magnitude

			if not closestDistance or distance < closestDistance then
				closestDistance = distance
				closestPlayer = player
			end
		end
	end

	return closestPlayer, closestDistance
end

function AIService:DisconnectAllConnections()
	for _, connection in pairs(self._activeConnections) do
		if typeof(connection) == "RBXScriptConnection" and connection.Connected then
			connection:Disconnect()
		end
	end

	self._activeConnections = {}
end

function AIService:MoveToPosition(humanoid, position)
	humanoid:MoveTo(position)
	return humanoid.MoveToFinished:Wait()
end

function AIService:HandleStuck(myers, humanoid)
	local connection = RunService.Heartbeat:Connect(function()
		if not myers or not myers:IsDescendantOf(workspace) then return end

		local hasPath = humanoid:GetAttribute("HasPath")
		if hasPath and humanoid.MoveToFinished:Wait() == false then
			humanoid.Jump = true

			local rootPart = myers:FindFirstChild("HumanoidRootPart")
			if rootPart then
				local randomAngle = math.rad(math.random(0, 360))
				local newPosition = rootPart.Position + Vector3.new(math.cos(randomAngle), 0, math.sin(randomAngle)) * 5
				humanoid:MoveTo(newPosition)
			end
		end
	end)

	table.insert(self._activeConnections, connection)
end

function AIService:GetPathParams(isChasing)
	return {
		AgentRadius = 2,
		AgentHeight = 5,
		AgentCanJump = true,
		WaypointSpacing = isChasing and 2 or 4 
	}
end

function AIService:PerformRaycast(fromPosition, toPosition, ignoreList)
	local raycastParams = RaycastParams.new()
	raycastParams.FilterType = Enum.RaycastFilterType.Blacklist
	raycastParams.FilterDescendantsInstances = ignoreList or {}
	
	local direction = (toPosition - fromPosition).Unit
	local distance = (toPosition - fromPosition).Magnitude
	
	return workspace:Raycast(fromPosition, direction * math.min(distance, 50), raycastParams)
end

function AIService:ChasePlayer(myers, humanoid, rootPart, player)
	self:ApplyWalkAnimation(myers)
	self._isChasing = true
	self._lastChaseTime = tick()

	if not player.Character or not player.Character:FindFirstChild("HumanoidRootPart") then return end

	while self._isChasing and myers:IsDescendantOf(workspace) and humanoid.Health > 0 do

		if not player or not player.Character or not player.Character:FindFirstChild("HumanoidRootPart") then
			if tick() - self._lastChaseTime > self._chaseTimeout then
				self._isChasing = false
				break
			else
				task.wait(0.5)
				continue
			end
		end

		self._lastChaseTime = tick()
		
		local targetPosition = player.Character.HumanoidRootPart.Position
		local path = PathfindingService:CreatePath(self:GetPathParams(true))
		
		local success = pcall(function()
			path:ComputeAsync(rootPart.Position, targetPosition)
		end)
		
		if success and path.Status == Enum.PathStatus.Success then
			humanoid:SetAttribute("HasPath", true)
			
			for i = 2, #path:GetWaypoints() do
				if not myers:IsDescendantOf(workspace) or humanoid.Health <= 0 then
					self._isChasing = false
					return
				end
				
				if player.Character and player.Character:FindFirstChild("HumanoidRootPart") then
					local newTargetPos = player.Character.HumanoidRootPart.Position
					local distance = (newTargetPos - rootPart.Position).Magnitude
					
					if distance < self.DetectionDistance then
						self._lastChaseTime = tick()
					elseif distance > self.DetectionDistance * 1.5 or tick() - self._lastChaseTime > self._chaseTimeout then
						self._isChasing = false
						break
					end
					
					humanoid:MoveTo(path:GetWaypoints()[i].Position)
					
					if (newTargetPos - targetPosition).Magnitude > 5 then
						break
					end
				end
				
				task.wait(0.1)
			end
		else
			if player.Character and player.Character:FindFirstChild("HumanoidRootPart") then
				humanoid:MoveTo(player.Character.HumanoidRootPart.Position)
			end
			task.wait(0.5)
		end
		
		task.wait(0.1)
	end

	humanoid:SetAttribute("HasPath", false)
	self._isChasing = false
end

function AIService:PatrolWaypoints(myers, humanoid, rootPart, waypoints)
	local waypointIndex = self._lastWaypointIndex or 1

	while true do
		if not myers or not myers:IsDescendantOf(workspace) then return end

		if not self._isChasing then
			local player, distance = self:GetClosestPlayer(rootPart)
			if player and distance <= self.DetectionDistance then
				local raycastResult = self:PerformRaycast(
					rootPart.Position, 
					player.Character.HumanoidRootPart.Position,
					{ myers }
				)
				
				if (raycastResult and raycastResult.Instance:IsDescendantOf(player.Character)) or distance <= self.DetectionDistance * 0.5 then
					humanoid:SetAttribute("HasPath", false)
					self:ChasePlayer(myers, humanoid, rootPart, player)
					task.wait(0.5)
					continue
				end
			end
		elseif self._isChasing then
			task.wait(0.5)
			continue
		end

		local currentWaypoint = waypoints[waypointIndex]

		if currentWaypoint then
			local path = PathfindingService:CreatePath(self:GetPathParams(false))

			local success = pcall(function()
				path:ComputeAsync(rootPart.Position, currentWaypoint.WorldPosition)
			end)

			if success and path.Status == Enum.PathStatus.Success then
				local pathWaypoints = path:GetWaypoints()

				for i = 2, #pathWaypoints do
					if not myers or not myers:IsDescendantOf(workspace) then return end

					humanoid:SetAttribute("HasPath", true)
					local reached = self:MoveToPosition(humanoid, pathWaypoints[i].Position)

					if not reached then
						humanoid.Jump = true
						local randomAngle = math.rad(math.random(0, 360))
						local unstuckPos = rootPart.Position + Vector3.new(math.cos(randomAngle), 0, math.sin(randomAngle)) * 3
						humanoid:MoveTo(unstuckPos)
						task.wait(0.5)
					end

					local player, distance = self:GetClosestPlayer(rootPart)
					if player and distance <= self.DetectionDistance then
						local raycastResult = self:PerformRaycast(
							rootPart.Position, 
							player.Character.HumanoidRootPart.Position,
							{ myers }
						)
						
						local shouldChase = (raycastResult and raycastResult.Instance:IsDescendantOf(player.Character)) or distance <= self.DetectionDistance * 0.5

						if shouldChase then
							humanoid:SetAttribute("HasPath", false)
							humanoid:MoveTo(rootPart.Position)
							task.wait(0.1)
							self:ChasePlayer(myers, humanoid, rootPart, player)

							if not self._isChasing then
								task.wait(1)
							end

							break
						end
					end
				end
			end

			humanoid:SetAttribute("HasPath", false)

			waypointIndex += 1
			if waypointIndex > #waypoints then
				waypointIndex = 1
			end
			
			self._lastWaypointIndex = waypointIndex
		end

		task.wait(0.1)
	end
end

function AIService:RunAI()
	local myers = self:FindMyersModel()
	if not myers then return end

	local humanoid = myers:FindFirstChild("Humanoid")
	local rootPart = myers:FindFirstChild("HumanoidRootPart")

	if not humanoid or not rootPart then return end

	self:ApplyWalkAnimation(myers)
	humanoid:SetAttribute("HasPath", false)
	self:HandleStuck(myers, humanoid)

	local waypoints = self:GetWaypoints()
	if #waypoints == 0 then
		warn("No waypoints found!")
		return
	end

	self:PatrolWaypoints(myers, humanoid, rootPart, waypoints)
end

return AIService