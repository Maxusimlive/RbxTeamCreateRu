local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")

local Serializer = {}

Serializer.SYNC_ATTR = "RbxTC_Id"

local SYNC_SERVICES = {
	Workspace = true,
	ReplicatedStorage = true,
	ServerScriptService = true,
	ServerStorage = true,
	StarterGui = true,
	StarterPack = true,
	StarterPlayer = true,
	Lighting = true,
}

local CLASS_PROPERTIES = {
	BasePart = { "Name", "CFrame", "Size", "Color", "Material", "Transparency", "Anchored", "CanCollide", "CastShadow" },
	Part = { "Shape" },
	MeshPart = {},
	Model = { "Name" },
	Folder = { "Name" },
	Script = { "Name", "Source", "Enabled" },
	LocalScript = { "Name", "Source", "Enabled" },
	ModuleScript = { "Name", "Source" },
	RemoteEvent = { "Name" },
	RemoteFunction = { "Name" },
	StringValue = { "Name", "Value" },
	NumberValue = { "Name", "Value" },
	IntValue = { "Name", "Value" },
	BoolValue = { "Name", "Value" },
	GuiObject = { "Name", "Position", "Size", "AnchorPoint", "BackgroundColor3", "BackgroundTransparency", "Visible" },
	TextLabel = { "Text", "TextColor3", "TextScaled" },
	TextButton = { "Text", "TextColor3", "TextScaled" },
	Frame = {},
	ScreenGui = { "Name", "Enabled", "ResetOnSpawn" },
}

local function round4(n)
	return math.floor(n * 10000 + 0.5) / 10000
end

function Serializer.isSyncRoot(instance)
	return instance.Parent == game and SYNC_SERVICES[instance.Name] == true
end

function Serializer.getOrCreateSyncId(instance)
	if Serializer.isSyncRoot(instance) then
		return "ROOT:" .. instance.Name
	end
	local id = instance:GetAttribute(Serializer.SYNC_ATTR)
	if type(id) ~= "string" or id == "" then
		id = HttpService:GenerateGUID(false)
		instance:SetAttribute(Serializer.SYNC_ATTR, id)
	end
	return id
end

function Serializer.getSyncId(instance)
	if Serializer.isSyncRoot(instance) then
		return "ROOT:" .. instance.Name
	end
	return instance:GetAttribute(Serializer.SYNC_ATTR)
end

function Serializer.getPath(instance)
	local path = {}
	local current = instance
	while current and current ~= game do
		table.insert(path, 1, current.Name)
		current = current.Parent
	end
	if #path == 0 or not SYNC_SERVICES[path[1]] then
		return nil
	end
	return path
end

function Serializer.resolvePath(path)
	if type(path) ~= "table" or #path == 0 then
		return nil
	end
	local current = game:FindFirstChild(path[1])
	for i = 2, #path do
		if not current then
			return nil
		end
		current = current:FindFirstChild(path[i])
	end
	return current
end

function Serializer.encodeValue(val)
	local t = typeof(val)
	if t == "string" or t == "boolean" then
		return { __type = t, v = val }
	elseif t == "number" then
		return { __type = t, v = round4(val) }
	elseif t == "Vector3" then
		return { __type = "Vector3", v = { round4(val.X), round4(val.Y), round4(val.Z) } }
	elseif t == "CFrame" then
		local comps = { val:GetComponents() }
		for i = 1, #comps do
			comps[i] = round4(comps[i])
		end
		return { __type = "CFrame", v = comps }
	elseif t == "Color3" then
		return { __type = "Color3", v = { round4(val.R), round4(val.G), round4(val.B) } }
	elseif t == "BrickColor" then
		return { __type = "BrickColor", v = val.Name }
	elseif t == "UDim2" then
		return {
			__type = "UDim2",
			v = { round4(val.X.Scale), val.X.Offset, round4(val.Y.Scale), val.Y.Offset },
		}
	elseif t == "Vector2" then
		return { __type = "Vector2", v = { round4(val.X), round4(val.Y) } }
	elseif t == "EnumItem" then
		return { __type = "EnumItem", enumType = tostring(val.EnumType), name = val.Name }
	end
	return nil
end

function Serializer.decodeValue(encoded)
	if type(encoded) ~= "table" then
		return encoded
	end
	local t = encoded.__type
	local v = encoded.v
	if t == "string" or t == "number" or t == "boolean" then
		return v
	elseif t == "Vector3" then
		return Vector3.new(v[1], v[2], v[3])
	elseif t == "CFrame" then
		return CFrame.new(table.unpack(v))
	elseif t == "Color3" then
		return Color3.new(v[1], v[2], v[3])
	elseif t == "BrickColor" then
		return BrickColor.new(v)
	elseif t == "UDim2" then
		return UDim2.new(v[1], v[2], v[3], v[4])
	elseif t == "Vector2" then
		return Vector2.new(v[1], v[2])
	elseif t == "EnumItem" then
		local enumObj = Enum[encoded.enumType]
		if enumObj then
			return enumObj[encoded.name]
		end
	end
	return nil
end

function Serializer.getTrackedProperties(instance)
	local props = { Name = true }
	for className, list in pairs(CLASS_PROPERTIES) do
		if instance:IsA(className) then
			for _, propName in ipairs(list) do
				props[propName] = true
			end
		end
	end
	return props
end

function Serializer.serializeSingle(instance)
	if not instance.Parent then
		return nil
	end
	local syncId = Serializer.getOrCreateSyncId(instance)
	local parentId = Serializer.getOrCreateSyncId(instance.Parent)

	local props = {}
	for propName in pairs(Serializer.getTrackedProperties(instance)) do
		local ok, val = pcall(function()
			return instance[propName]
		end)
		if ok then
			local encoded = Serializer.encodeValue(val)
			if encoded ~= nil then
				props[propName] = encoded
			end
		end
	end

	return {
		syncId = syncId,
		parentId = parentId,
		className = instance.ClassName,
		properties = props,
		tags = CollectionService:GetTags(instance),
	}
end

function Serializer.deserializeSingle(data, parent)
	local ok, instance = pcall(function()
		return Instance.new(data.className)
	end)
	if not ok or not instance then
		return nil
	end

	if data.syncId then
		instance:SetAttribute(Serializer.SYNC_ATTR, data.syncId)
	end

	if data.properties then
		for propName, encoded in pairs(data.properties) do
			local decoded = Serializer.decodeValue(encoded)
			if decoded ~= nil then
				pcall(function()
					instance[propName] = decoded
				end)
			end
		end
	end

	if data.tags then
		for _, tag in ipairs(data.tags) do
			pcall(function()
				CollectionService:AddTag(instance, tag)
			end)
		end
	end

	instance.Parent = parent
	return instance
end

return Serializer
