local ChangeHistoryService = game:GetService("ChangeHistoryService")
local RunService = game:GetService("RunService")
local Selection = game:GetService("Selection")

local Serializer = require(script.Parent.Serializer)

local SyncEngine = {}
SyncEngine.__index = SyncEngine

local WATCHED_ROOTS = {
	"Workspace",
	"ReplicatedStorage",
	"ServerScriptService",
	"ServerStorage",
	"StarterGui",
	"StarterPack",
	"StarterPlayer",
	"Lighting",
}

local BATCH_INTERVAL = 0.05 -- 50ms
local FRAME_BUDGET = 0.004 -- 4ms per frame
local CHUNK_SIZE = 60
local WAYPOINT_DEBOUNCE = 0.4

function SyncEngine.new(network)
	local self = setmetatable({}, SyncEngine)
	self.network = network
	self.isApplyingRemote = false
	self.connections = {}
	self.instanceConnections = {}
	self.idToInstance = {}
	self.remoteHighlights = {}
	self.userColors = {}

	-- Outgoing batching & deduplication
	self.pendingProps = {} -- [syncId .. ":" .. prop] = { syncId, property, value }
	self.pendingOps = {} -- list of non-deduped ops (add/remove)
	self.lastBatchFlush = 0

	-- Incoming time-budgeted queue
	self.incomingQueue = {}
	self.lastWaypointTime = 0
	self.needsWaypoint = false

	-- Snapshot progress callback
	self.onDownloadProgress = nil
	self.receivedChunks = 0
	self.totalChunks = 0

	return self
end

function SyncEngine:setUserColors(users)
	self.userColors = {}
	for _, u in ipairs(users or {}) do
		local ok, color = pcall(function()
			return Color3.fromHex(u.color)
		end)
		if ok then
			self.userColors[u.id] = color
		end
	end
end

function SyncEngine:registerInstance(instance)
	local syncId = Serializer.getOrCreateSyncId(instance)
	self.idToInstance[syncId] = instance
	return syncId
end

function SyncEngine:unregisterInstance(instance)
	local syncId = Serializer.getSyncId(instance)
	if syncId and self.idToInstance[syncId] == instance then
		self.idToInstance[syncId] = nil
	end
end

function SyncEngine:watchInstance(instance)
	if self.instanceConnections[instance] then
		return
	end
	local syncId = self:registerInstance(instance)
	local tracked = Serializer.getTrackedProperties(instance)
	local conns = {}

	local changedConn = instance.Changed:Connect(function(propName)
		if self.isApplyingRemote or not tracked[propName] then
			return
		end
		local ok, val = pcall(function()
			return instance[propName]
		end)
		if not ok then
			return
		end
		local encoded = Serializer.encodeValue(val)
		if encoded == nil then
			return
		end
		-- Deduplicate rapid property changes (e.g. dragging a part)
		self.pendingProps[syncId .. ":" .. propName] = {
			type = "property_changed",
			syncId = syncId,
			property = propName,
			value = encoded,
		}
	end)
	table.insert(conns, changedConn)

	self.instanceConnections[instance] = conns
end

function SyncEngine:unwatchInstance(instance)
	self:unregisterInstance(instance)
	local conns = self.instanceConnections[instance]
	if conns then
		for _, c in ipairs(conns) do
			c:Disconnect()
		end
		self.instanceConnections[instance] = nil
	end
end

function SyncEngine:flushOutgoing()
	if not self.network.connected then
		return
	end
	local ops = {}
	for _, op in ipairs(self.pendingOps) do
		table.insert(ops, op)
	end
	self.pendingOps = {}

	for _, op in pairs(self.pendingProps) do
		table.insert(ops, op)
	end
	self.pendingProps = {}

	if #ops > 0 then
		self.network:send({
			type = "batch",
			ops = ops,
		})
	end
end

function SyncEngine:applySingleOp(op)
	if op.type == "instance_added" then
		local data = op.data
		if not data or not data.parentId then
			return
		end
		-- Skip if already exists
		if data.syncId and self.idToInstance[data.syncId] then
			return
		end
		local parent = self.idToInstance[data.parentId]
		if not parent then
			return
		end
		self.isApplyingRemote = true
		local created = Serializer.deserializeSingle(data, parent)
		if created then
			self:watchInstance(created)
			self.needsWaypoint = true
		end
		self.isApplyingRemote = false
	elseif op.type == "instance_removed" then
		local target = op.syncId and self.idToInstance[op.syncId]
		if target then
			self.isApplyingRemote = true
			self:unwatchInstance(target)
			pcall(function()
				target:Destroy()
			end)
			self.needsWaypoint = true
			self.isApplyingRemote = false
		end
	elseif op.type == "property_changed" then
		local target = op.syncId and self.idToInstance[op.syncId]
		if not target then
			return
		end
		local decoded = Serializer.decodeValue(op.value)
		if decoded == nil then
			return
		end
		self.isApplyingRemote = true
		pcall(function()
			target[op.property] = decoded
		end)
		self.needsWaypoint = true
		self.isApplyingRemote = false
	end
end

function SyncEngine:start()
	self:stop()

	-- Register roots
	for _, rootName in ipairs(WATCHED_ROOTS) do
		local root = game:FindFirstChild(rootName)
		if root then
			self:registerInstance(root)
			-- Chunked initial indexing to avoid freezing on large places
			task.spawn(function()
				local count = 0
				for _, desc in ipairs(root:GetDescendants()) do
					if not self.network.connected then
						return
					end
					self:watchInstance(desc)
					count += 1
					if count % 250 == 0 then
						task.wait()
					end
				end
			end)

			table.insert(
				self.connections,
				root.DescendantAdded:Connect(function(desc)
					self:watchInstance(desc)
					if self.isApplyingRemote then
						return
					end
					local serialized = Serializer.serializeSingle(desc)
					if serialized then
						table.insert(self.pendingOps, {
							type = "instance_added",
							data = serialized,
						})
					end
				end)
			)

			table.insert(
				self.connections,
				root.DescendantRemoving:Connect(function(desc)
					local syncId = Serializer.getSyncId(desc)
					self:unwatchInstance(desc)
					if self.isApplyingRemote then
						return
					end
					if syncId then
						table.insert(self.pendingOps, {
							type = "instance_removed",
							syncId = syncId,
						})
					end
				end)
			)
		end
	end

	table.insert(
		self.connections,
		Selection.SelectionChanged:Connect(function()
			local ids = {}
			for _, item in ipairs(Selection:Get()) do
				local syncId = Serializer.getSyncId(item)
				if syncId then
					table.insert(ids, syncId)
				end
			end
			self.network:send({
				type = "selection_changed",
				syncIds = ids,
			})
		end)
	)

	-- Heartbeat loop: flush outgoing batches + time-budgeted incoming queue
	table.insert(
		self.connections,
		RunService.Heartbeat:Connect(function()
			local now = os.clock()
			if now - self.lastBatchFlush >= BATCH_INTERVAL then
				self.lastBatchFlush = now
				self:flushOutgoing()
			end

			local start = os.clock()
			while #self.incomingQueue > 0 and (os.clock() - start) < FRAME_BUDGET do
				local op = table.remove(self.incomingQueue, 1)
				self:applySingleOp(op)
			end

			if self.needsWaypoint and #self.incomingQueue == 0 and (now - self.lastWaypointTime) >= WAYPOINT_DEBOUNCE then
				self.needsWaypoint = false
				self.lastWaypointTime = now
				ChangeHistoryService:SetWaypoint("RbxTeamCreateRu: Remote Edit")
			end
		end)
	)
end

function SyncEngine:sendSnapshot(targetId)
	task.spawn(function()
		local items = {}
		for _, rootName in ipairs(WATCHED_ROOTS) do
			local root = game:FindFirstChild(rootName)
			if root then
				for _, desc in ipairs(root:GetDescendants()) do
					local s = Serializer.serializeSingle(desc)
					if s then
						table.insert(items, s)
					end
					if #items % 200 == 0 then
						task.wait()
					end
				end
			end
		end

		local totalChunks = math.max(1, math.ceil(#items / CHUNK_SIZE))
		for i = 1, totalChunks do
			local chunkItems = {}
			local startIdx = (i - 1) * CHUNK_SIZE + 1
			local endIdx = math.min(i * CHUNK_SIZE, #items)
			for idx = startIdx, endIdx do
				table.insert(chunkItems, items[idx])
			end
			self.network:send({
				type = "snapshot_chunk",
				targetId = targetId,
				chunkIndex = i,
				totalChunks = totalChunks,
				items = chunkItems,
			})
			task.wait(0.02)
		end
	end)
end

function SyncEngine:requestSnapshot()
	self.receivedChunks = 0
	self.totalChunks = 0
	if self.onDownloadProgress then
		self.onDownloadProgress(0, 1)
	end
	self.network:send({
		type = "snapshot_request",
	})
end

function SyncEngine:clearRemoteSelection(senderId)
	local list = self.remoteHighlights[senderId]
	if list then
		for _, h in ipairs(list) do
			pcall(function()
				h:Destroy()
			end)
		end
		self.remoteHighlights[senderId] = nil
	end
end

function SyncEngine:handleRemoteMessage(msg)
	if msg.type == "batch" then
		for _, op in ipairs(msg.ops or {}) do
			table.insert(self.incomingQueue, op)
		end
	elseif msg.type == "instance_added" or msg.type == "instance_removed" or msg.type == "property_changed" then
		table.insert(self.incomingQueue, msg)
	elseif msg.type == "snapshot_request" then
		if msg.senderId then
			self:sendSnapshot(msg.senderId)
		end
	elseif msg.type == "snapshot_chunk" then
		self.receivedChunks += 1
		self.totalChunks = msg.totalChunks or self.receivedChunks
		for _, item in ipairs(msg.items or {}) do
			table.insert(self.incomingQueue, {
				type = "instance_added",
				data = item,
			})
		end
		if self.onDownloadProgress then
			self.onDownloadProgress(self.receivedChunks, self.totalChunks)
		end
	elseif msg.type == "selection_changed" then
		local senderId = msg.senderId
		if not senderId then
			return
		end
		self:clearRemoteSelection(senderId)
		local color = self.userColors[senderId] or Color3.fromRGB(255, 180, 0)
		local created = {}
		for _, syncId in ipairs(msg.syncIds or {}) do
			local target = self.idToInstance[syncId]
			if target and (target:IsA("BasePart") or target:IsA("Model")) then
				local h = Instance.new("Highlight")
				h.Name = "RbxTeamCreateRu_RemoteHighlight"
				h.FillTransparency = 0.85
				h.OutlineColor = color
				h.FillColor = color
				h.Adornee = target
				h.Parent = target
				table.insert(created, h)
			end
		end
		self.remoteHighlights[senderId] = created
	end
end

function SyncEngine:stop()
	for _, c in ipairs(self.connections) do
		c:Disconnect()
	end
	self.connections = {}

	for inst, conns in pairs(self.instanceConnections) do
		for _, c in ipairs(conns) do
			c:Disconnect()
		end
		self.instanceConnections[inst] = nil
	end

	self.idToInstance = {}
	self.pendingProps = {}
	self.pendingOps = {}
	self.incomingQueue = {}

	for senderId in pairs(self.remoteHighlights) do
		self:clearRemoteSelection(senderId)
	end
end

return SyncEngine
