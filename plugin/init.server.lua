local Players = game:GetService("Players")

local Network = require(script.Network)
local SyncEngine = require(script.SyncEngine)

local toolbar = plugin:CreateToolbar("RbxTeamCreateRu")
local toggleButton = toolbar:CreateButton(
	"RbxTeamCreateRu_Toggle",
	"Открыть панель совместной разработки",
	"rbxassetid://4458901886"
)

local widgetInfo = DockWidgetPluginGuiInfo.new(
	Enum.InitialDockState.Right,
	false,
	false,
	280,
	360,
	240,
	280
)

local widget = plugin:CreateDockWidgetPluginGui("RbxTeamCreateRu_Widget", widgetInfo)
widget.Title = "RbxTeamCreateRu"

local function createInput(parent, placeholder, defaultText, order)
	local box = Instance.new("TextBox")
	box.Size = UDim2.new(1, -16, 0, 28)
	box.LayoutOrder = order
	box.BackgroundColor3 = Color3.fromRGB(45, 45, 48)
	box.TextColor3 = Color3.fromRGB(240, 240, 240)
	box.PlaceholderColor3 = Color3.fromRGB(150, 150, 150)
	box.PlaceholderText = placeholder
	box.Text = defaultText or ""
	box.ClearTextOnFocus = false
	box.Font = Enum.Font.SourceSans
	box.TextSize = 14
	box.Parent = parent

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 4)
	corner.Parent = box
	return box
end

local container = Instance.new("Frame")
container.Size = UDim2.fromScale(1, 1)
container.BackgroundColor3 = Color3.fromRGB(30, 30, 32)
container.Parent = widget

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 8)
layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Parent = container

local padding = Instance.new("UIPadding")
padding.PaddingTop = UDim.new(0, 10)
padding.Parent = container

local urlInput = createInput(container, "ws://127.0.0.1:8080", "ws://127.0.0.1:8080", 1)
local roomInput = createInput(container, "ID комнаты", "my-place", 2)
local passInput = createInput(container, "Пароль (необязательно)", "", 3)
local nameInput = createInput(container, "Ваш ник", "Dev", 4)

local connectBtn = Instance.new("TextButton")
connectBtn.Size = UDim2.new(1, -16, 0, 32)
connectBtn.LayoutOrder = 5
connectBtn.BackgroundColor3 = Color3.fromRGB(0, 122, 204)
connectBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
connectBtn.Font = Enum.Font.SourceSansBold
connectBtn.TextSize = 15
connectBtn.Text = "Подключиться"
connectBtn.Parent = container

local btnCorner = Instance.new("UICorner")
btnCorner.CornerRadius = UDim.new(0, 4)
btnCorner.Parent = connectBtn

local syncBtn = Instance.new("TextButton")
syncBtn.Size = UDim2.new(1, -16, 0, 28)
syncBtn.LayoutOrder = 6
syncBtn.BackgroundColor3 = Color3.fromRGB(60, 60, 68)
syncBtn.TextColor3 = Color3.fromRGB(240, 240, 240)
syncBtn.Font = Enum.Font.SourceSans
syncBtn.TextSize = 14
syncBtn.Text = "Скачать сцену"
syncBtn.Parent = container

local syncCorner = Instance.new("UICorner")
syncCorner.CornerRadius = UDim.new(0, 4)
syncCorner.Parent = syncBtn

local statusLabel = Instance.new("TextLabel")
statusLabel.Size = UDim2.new(1, -16, 0, 24)
statusLabel.LayoutOrder = 7
statusLabel.BackgroundTransparency = 1
statusLabel.TextColor3 = Color3.fromRGB(200, 200, 200)
statusLabel.Font = Enum.Font.SourceSans
statusLabel.TextSize = 14
statusLabel.Text = "Статус: Отключено"
statusLabel.TextXAlignment = Enum.TextXAlignment.Left
statusLabel.Parent = container

local usersLabel = Instance.new("TextLabel")
usersLabel.Size = UDim2.new(1, -16, 0, 110)
usersLabel.LayoutOrder = 8
usersLabel.BackgroundColor3 = Color3.fromRGB(38, 38, 42)
usersLabel.TextColor3 = Color3.fromRGB(220, 220, 220)
usersLabel.Font = Enum.Font.SourceSans
usersLabel.TextSize = 14
usersLabel.Text = "Участники:\n(нет)"
usersLabel.TextYAlignment = Enum.TextYAlignment.Top
usersLabel.TextXAlignment = Enum.TextXAlignment.Left
usersLabel.Parent = container

local usersCorner = Instance.new("UICorner")
usersCorner.CornerRadius = UDim.new(0, 4)
usersCorner.Parent = usersLabel

local network = Network.new()
local syncEngine = SyncEngine.new(network)

syncEngine.onDownloadProgress = function(done, total)
	if total <= 0 then
		statusLabel.Text = "Статус: Загрузка..."
		return
	end
	local pct = math.floor((done / total) * 100)
	if done >= total then
		statusLabel.Text = "Статус: Сцена загружена (100%)"
	else
		statusLabel.Text = string.format("Статус: Загрузка %d%% (%d/%d)", pct, done, total)
	end
end

syncBtn.MouseButton1Click:Connect(function()
	if network.connected then
		syncEngine:requestSnapshot()
	else
		statusLabel.Text = "Статус: Сначала подключитесь"
	end
end)

local function updateUsersList(users)
	syncEngine:setUserColors(users)
	if not users or #users == 0 then
		usersLabel.Text = "Участники:\n(нет)"
		return
	end
	local lines = { "Участники (" .. #users .. "):" }
	for _, u in ipairs(users) do
		table.insert(lines, " • " .. tostring(u.name))
	end
	usersLabel.Text = table.concat(lines, "\n")
end

network.onStatus = function(text)
	statusLabel.Text = "Статус: " .. text
	if text == "Отключено" then
		connectBtn.Text = "Подключиться"
		connectBtn.BackgroundColor3 = Color3.fromRGB(0, 122, 204)
		syncEngine:stop()
		updateUsersList({})
	end
end

network.onMessage = function(msg)
	if msg.type == "joined" then
		connectBtn.Text = "Отключиться"
		connectBtn.BackgroundColor3 = Color3.fromRGB(190, 50, 50)
		updateUsersList(msg.users)
		syncEngine:start()
	elseif msg.type == "presence" then
		updateUsersList(msg.users)
	elseif msg.type == "error" then
		statusLabel.Text = "Ошибка: " .. tostring(msg.message)
	else
		syncEngine:handleRemoteMessage(msg)
	end
end

connectBtn.MouseButton1Click:Connect(function()
	if network.connected then
		network:disconnect()
		syncEngine:stop()
		return
	end

	network:connect(urlInput.Text, {
		type = "join",
		roomId = roomInput.Text,
		password = passInput.Text,
		name = nameInput.Text,
	})
end)

toggleButton.Click:Connect(function()
	widget.Enabled = not widget.Enabled
end)

plugin.Unloading:Connect(function()
	syncEngine:stop()
	network:disconnect()
end)
