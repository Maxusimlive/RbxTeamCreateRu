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
	300,
	460,
	260,
	360
)

local widget = plugin:CreateDockWidgetPluginGui("RbxTeamCreateRu_Widget", widgetInfo)
widget.Title = "RbxTeamCreateRu"

local THEME = {
	bg = Color3.fromRGB(28, 28, 34),
	card = Color3.fromRGB(38, 38, 46),
	input = Color3.fromRGB(48, 48, 58),
	border = Color3.fromRGB(68, 68, 82),
	text = Color3.fromRGB(240, 240, 245),
	muted = Color3.fromRGB(160, 165, 180),
	accent = Color3.fromRGB(0, 132, 255),
	danger = Color3.fromRGB(210, 60, 70),
	success = Color3.fromRGB(80, 220, 120),
	warn = Color3.fromRGB(255, 190, 60),
}

local root = Instance.new("Frame")
root.Size = UDim2.fromScale(1, 1)
root.BackgroundColor3 = THEME.bg
root.BorderSizePixel = 0
root.Parent = widget

local rootPadding = Instance.new("UIPadding")
rootPadding.PaddingTop = UDim.new(0, 12)
rootPadding.PaddingBottom = UDim.new(0, 12)
rootPadding.PaddingLeft = UDim.new(0, 12)
rootPadding.PaddingRight = UDim.new(0, 12)
rootPadding.Parent = root

local rootLayout = Instance.new("UIListLayout")
rootLayout.Padding = UDim.new(0, 10)
rootLayout.SortOrder = Enum.SortOrder.LayoutOrder
rootLayout.Parent = root

-- Header
local header = Instance.new("Frame")
header.Size = UDim2.new(1, 0, 0, 38)
header.LayoutOrder = 1
header.BackgroundColor3 = THEME.card
header.BorderSizePixel = 0
header.Parent = root

local headerCorner = Instance.new("UICorner")
headerCorner.CornerRadius = UDim.new(0, 8)
headerCorner.Parent = header

local headerStroke = Instance.new("UIStroke")
headerStroke.Color = THEME.border
headerStroke.Thickness = 1
headerStroke.Parent = header

local statusDot = Instance.new("Frame")
statusDot.Size = UDim2.fromOffset(10, 10)
statusDot.Position = UDim2.new(0, 12, 0.5, -5)
statusDot.BackgroundColor3 = THEME.danger
statusDot.BorderSizePixel = 0
statusDot.Parent = header

local dotCorner = Instance.new("UICorner")
dotCorner.CornerRadius = UDim.new(1, 0)
dotCorner.Parent = statusDot

local headerTitle = Instance.new("TextLabel")
headerTitle.Size = UDim2.new(1, -34, 1, 0)
headerTitle.Position = UDim2.new(0, 30, 0, 0)
headerTitle.BackgroundTransparency = 1
headerTitle.Text = "Отключено"
headerTitle.TextColor3 = THEME.text
headerTitle.Font = Enum.Font.GothamMedium
headerTitle.TextSize = 13
headerTitle.TextXAlignment = Enum.TextXAlignment.Left
headerTitle.Parent = header

local function createField(labelText, placeholder, defaultText, order)
	local wrapper = Instance.new("Frame")
	wrapper.Size = UDim2.new(1, 0, 0, 48)
	wrapper.LayoutOrder = order
	wrapper.BackgroundTransparency = 1
	wrapper.Parent = root

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.new(1, 0, 0, 16)
	lbl.BackgroundTransparency = 1
	lbl.Text = labelText
	lbl.TextColor3 = THEME.muted
	lbl.Font = Enum.Font.Gotham
	lbl.TextSize = 11
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Parent = wrapper

	local box = Instance.new("TextBox")
	box.Size = UDim2.new(1, 0, 0, 28)
	box.Position = UDim2.new(0, 0, 0, 18)
	box.BackgroundColor3 = THEME.input
	box.TextColor3 = THEME.text
	box.PlaceholderColor3 = THEME.muted
	box.PlaceholderText = placeholder
	box.Text = defaultText or ""
	box.ClearTextOnFocus = false
	box.Font = Enum.Font.Gotham
	box.TextSize = 13
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.Parent = wrapper

	local boxPad = Instance.new("UIPadding")
	boxPad.PaddingLeft = UDim.new(0, 8)
	boxPad.PaddingRight = UDim.new(0, 8)
	boxPad.Parent = box

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = box

	local stroke = Instance.new("UIStroke")
	stroke.Color = THEME.border
	stroke.Thickness = 1
	stroke.Parent = box

	return box
end

local urlInput = createField("Адрес сервера (WebSocket)", "ws://127.0.0.1:8080", "ws://127.0.0.1:8080", 2)
local roomInput = createField("ID комнаты", "my-place", "my-place", 3)
local passInput = createField("Пароль (необязательно)", "••••••", "", 4)
local nameInput = createField("Ваш ник", "Dev", "Dev", 5)

local function createButton(text, color, order)
	local btn = Instance.new("TextButton")
	btn.Size = UDim2.new(1, 0, 0, 34)
	btn.LayoutOrder = order
	btn.BackgroundColor3 = color
	btn.TextColor3 = Color3.fromRGB(255, 255, 255)
	btn.Font = Enum.Font.GothamBold
	btn.TextSize = 13
	btn.Text = text
	btn.AutoButtonColor = true
	btn.Parent = root

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = btn
	return btn
end

local connectBtn = createButton("Подключиться", THEME.accent, 6)
local syncBtn = createButton("Скачать сцену", THEME.card, 7)

-- Progress bar
local progressBg = Instance.new("Frame")
progressBg.Size = UDim2.new(1, 0, 0, 6)
progressBg.LayoutOrder = 8
progressBg.BackgroundColor3 = THEME.input
progressBg.BorderSizePixel = 0
progressBg.Visible = false
progressBg.Parent = root

local progressBgCorner = Instance.new("UICorner")
progressBgCorner.CornerRadius = UDim.new(1, 0)
progressBgCorner.Parent = progressBg

local progressFill = Instance.new("Frame")
progressFill.Size = UDim2.fromScale(0, 1)
progressFill.BackgroundColor3 = THEME.success
progressFill.BorderSizePixel = 0
progressFill.Parent = progressBg

local progressFillCorner = Instance.new("UICorner")
progressFillCorner.CornerRadius = UDim.new(1, 0)
progressFillCorner.Parent = progressFill

-- Users list
local usersCard = Instance.new("Frame")
usersCard.Size = UDim2.new(1, 0, 0, 110)
usersCard.LayoutOrder = 9
usersCard.BackgroundColor3 = THEME.card
usersCard.BorderSizePixel = 0
usersCard.Parent = root

local usersCorner = Instance.new("UICorner")
usersCorner.CornerRadius = UDim.new(0, 8)
usersCorner.Parent = usersCard

local usersStroke = Instance.new("UIStroke")
usersStroke.Color = THEME.border
usersStroke.Thickness = 1
usersStroke.Parent = usersCard

local usersTitle = Instance.new("TextLabel")
usersTitle.Size = UDim2.new(1, -16, 0, 24)
usersTitle.Position = UDim2.new(0, 10, 0, 4)
usersTitle.BackgroundTransparency = 1
usersTitle.Text = "Участники (0)"
usersTitle.TextColor3 = THEME.muted
usersTitle.Font = Enum.Font.GothamMedium
usersTitle.TextSize = 12
usersTitle.TextXAlignment = Enum.TextXAlignment.Left
usersTitle.Parent = usersCard

local usersScroll = Instance.new("ScrollingFrame")
usersScroll.Size = UDim2.new(1, -12, 1, -30)
usersScroll.Position = UDim2.new(0, 6, 0, 26)
usersScroll.BackgroundTransparency = 1
usersScroll.BorderSizePixel = 0
usersScroll.ScrollBarThickness = 4
usersScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
usersScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
usersScroll.Parent = usersCard

local usersLayout = Instance.new("UIListLayout")
usersLayout.Padding = UDim.new(0, 4)
usersLayout.Parent = usersScroll

local network = Network.new()
local syncEngine = SyncEngine.new(network)

local function setStatus(text, dotColor)
	headerTitle.Text = text
	if dotColor then
		statusDot.BackgroundColor3 = dotColor
	end
end

local function updateUsersList(users)
	syncEngine:setUserColors(users)
	for _, child in ipairs(usersScroll:GetChildren()) do
		if child:IsA("Frame") then
			child:Destroy()
		end
	end

	local list = users or {}
	usersTitle.Text = string.format("Участники (%d)", #list)

	for _, u in ipairs(list) do
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, 0, 0, 22)
		row.BackgroundTransparency = 1
		row.Parent = usersScroll

		local dot = Instance.new("Frame")
		dot.Size = UDim2.fromOffset(8, 8)
		dot.Position = UDim2.new(0, 6, 0.5, -4)
		dot.BorderSizePixel = 0
		local ok, col = pcall(function()
			return Color3.fromHex(u.color)
		end)
		dot.BackgroundColor3 = ok and col or THEME.accent
		dot.Parent = row

		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(1, 0)
		c.Parent = dot

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Size = UDim2.new(1, -22, 1, 0)
		nameLbl.Position = UDim2.new(0, 20, 0, 0)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Text = tostring(u.name)
		nameLbl.TextColor3 = THEME.text
		nameLbl.Font = Enum.Font.Gotham
		nameLbl.TextSize = 12
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.Parent = row
	end
end

syncEngine.onDownloadProgress = function(done, total)
	progressBg.Visible = true
	if total <= 0 then
		setStatus("Загрузка сцены...", THEME.warn)
		progressFill.Size = UDim2.fromScale(0, 1)
		return
	end
	local ratio = math.clamp(done / total, 0, 1)
	progressFill.Size = UDim2.fromScale(ratio, 1)
	local pct = math.floor(ratio * 100)
	if done >= total then
		setStatus("Сцена загружена (100%)", THEME.success)
		task.delay(1.5, function()
			progressBg.Visible = false
		end)
	else
		setStatus(string.format("Загрузка %d%% (%d/%d)", pct, done, total), THEME.warn)
	end
end

syncBtn.MouseButton1Click:Connect(function()
	if network.connected then
		syncEngine:requestSnapshot()
	else
		setStatus("Сначала подключитесь", THEME.danger)
	end
end)

network.onStatus = function(text)
	if text == "Отключено" then
		setStatus("Отключено", THEME.danger)
		connectBtn.Text = "Подключиться"
		connectBtn.BackgroundColor3 = THEME.accent
		syncEngine:stop()
		updateUsersList({})
	elseif text == "Подключение..." then
		setStatus("Подключение...", THEME.warn)
	elseif text == "Подключено" then
		setStatus("Подключено", THEME.success)
	else
		setStatus(text, THEME.danger)
	end
end

network.onMessage = function(msg)
	if msg.type == "joined" then
		setStatus("В комнате: " .. tostring(msg.roomId), THEME.success)
		connectBtn.Text = "Отключиться"
		connectBtn.BackgroundColor3 = THEME.danger
		updateUsersList(msg.users)
		syncEngine:start()
	elseif msg.type == "presence" then
		updateUsersList(msg.users)
	elseif msg.type == "error" then
		setStatus("Ошибка: " .. tostring(msg.message), THEME.danger)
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
