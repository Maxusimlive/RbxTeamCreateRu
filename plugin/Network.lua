local HttpService = game:GetService("HttpService")

local Network = {}
Network.__index = Network

function Network.new()
	local self = setmetatable({}, Network)
	self.client = nil
	self.connected = false
	self.onMessage = nil
	self.onStatus = nil
	return self
end

function Network:setStatus(text)
	if self.onStatus then
		self.onStatus(text)
	end
end

function Network:connect(url, joinPayload)
	self:disconnect()
	self:setStatus("Подключение...")

	local ok, client = pcall(function()
		return HttpService:CreateWebStreamClient(Enum.WebStreamClientType.WebSocket, {
			Url = url,
		})
	end)

	if not ok or not client then
		self:setStatus("Ошибка: " .. tostring(client))
		return false
	end

	self.client = client

	client.Opened:Connect(function()
		self.connected = true
		self:setStatus("Подключено")
		if joinPayload then
			self:send(joinPayload)
		end
	end)

	client.MessageReceived:Connect(function(rawMessage)
		local decodeOk, data = pcall(function()
			return HttpService:JSONDecode(rawMessage)
		end)
		if decodeOk and self.onMessage then
			self.onMessage(data)
		end
	end)

	client.Closed:Connect(function()
		self.connected = false
		self:setStatus("Отключено")
	end)

	client.Error:Connect(function(statusCode, errMsg)
		self.connected = false
		self:setStatus(string.format("Ошибка (%s): %s", tostring(statusCode), tostring(errMsg)))
	end)

	return true
end

function Network:send(payload)
	if not self.client or not self.connected then
		return false
	end
	local ok, encoded = pcall(function()
		return HttpService:JSONEncode(payload)
	end)
	if not ok then
		return false
	end
	local sendOk = pcall(function()
		self.client:Send(encoded)
	end)
	return sendOk
end

function Network:disconnect()
	if self.client then
		pcall(function()
			self.client:Close()
		end)
		self.client = nil
	end
	self.connected = false
end

return Network
