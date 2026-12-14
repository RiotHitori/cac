local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer

local function loadRayfield()
	local urls = {
		"https://sirius.menu/rayfield",
		"https://raw.githubusercontent.com/SiriusSoftwareLtd/Rayfield/main/source.lua",
	}
	local compiler = loadstring or load
	for _, url in ipairs(urls) do
		local ok, lib = pcall(function()
			local body = game:HttpGet(url)
			if type(body) ~= "string" or body == "" then
				error("empty response")
			end
			local chunk = compiler(body)
			if type(chunk) ~= "function" then
				error("invalid chunk")
			end
			return chunk()
		end)
		if ok and lib and type(lib.CreateWindow) == "function" then
			return lib
		end
		warn("[Auto Bid] Rayfield failed:", url, lib)
	end
	return nil
end

local Rayfield = loadRayfield()
if not Rayfield then
	warn("[Auto Bid] Could not load Rayfield. Enable HttpGet and try again.")
	return
end

local Remotes = game:GetService("ReplicatedStorage"):WaitForChild("Remotes")
local Auction = Remotes:WaitForChild("Auction")

local eggCount = 1
local autoListEgg = false
local eggRunning = false
local eggToggle
local listItemName = "Egg"
local listDurationLabel = "2 tiếng"

local LIST_ITEMS = {
	["Egg"] = { id = "egg", k = "stack", useCount = true },
	["Beast Egg"] = { id = "beast", k = "stack", useCount = true },
	["Elemental Key"] = { id = "ekey", k = "stack", useCount = true },
	["Guild Loot Bag"] = { id = "lootbag", k = "stack", useCount = true },
	["Frostbite Katana"] = { id = "g192", k = "gear", useCount = false },
}

local LIST_DURATION = {
	["15 phút"] = 0.25,
	["30 phút"] = 0.5,
	["1 tiếng"] = 1,
	["2 tiếng"] = 2,
}

local currentItemId = nil
local raisePercent = "+30%"
local autoBidItem = false
local itemBidRunning = false
local itemBidToggle

-- Chỉ gán id + print. KHÔNG Notify/GUI từ hook → tránh "lacking capability Plugin"
local function setCurrentItemId(id)
	if type(id) ~= "string" then
		return
	end
	id = string.match(id, "^%s*(.-)%s*$") or id
	if id == "" or #id < 8 then
		return
	end
	if currentItemId == id then
		return
	end
	currentItemId = id
	print("[Auto Bid] look id:", id)
end

local function isAuctionId(str)
	-- ví dụ: 8373702060-73945b9c5fec41db
	return type(str) == "string" and string.match(str, "^%d+%-%w+$") ~= nil
end

-- So khớp Auction remote mà không đụng global Instance
local function isAuctionRemote(remote)
	if remote == nil then
		return false
	end
	if rawequal(remote, Auction) then
		return true
	end
	local ok, name = pcall(function()
		return remote.Name
	end)
	return ok and name == "Auction"
end

local function captureAuctionArgs(...)
	local n = select("#", ...)
	for i = 1, n do
		local v = select(i, ...)
		if type(v) == "string" and isAuctionId(v) then
			setCurrentItemId(v)
			return
		end
	end
end

local function safeClosure(fn)
	if type(newcclosure) == "function" then
		local ok, wrapped = pcall(newcclosure, fn)
		if ok and type(wrapped) == "function" then
			return wrapped
		end
	end
	return fn
end

-- Hook look id — không Instance.new, không Notify trong hook
do
	local hooked = false

	pcall(function()
		if not (hookmetamethod and getnamecallmethod) then
			return
		end
		local old
		old = hookmetamethod(
			game,
			"__namecall",
			safeClosure(function(self, ...)
				local method = getnamecallmethod()
				if method == "InvokeServer" or method == "invokeServer" then
					if isAuctionRemote(self) then
						pcall(captureAuctionArgs, ...)
					end
				end
				return old(self, ...)
			end)
		)
		hooked = true
		print("[Auto Bid] hook __namecall OK")
	end)

	pcall(function()
		if not hookfunction then
			return
		end
		local old
		old = hookfunction(
			Auction.InvokeServer,
			safeClosure(function(self, ...)
				pcall(captureAuctionArgs, ...)
				return old(self, ...)
			end)
		)
		hooked = true
		print("[Auto Bid] hook Auction.InvokeServer OK")
	end)

	if not hooked then
		pcall(function()
			local mt = getrawmetatable(game)
			local old = mt.__namecall
			setreadonly(mt, false)
			mt.__namecall = safeClosure(function(self, ...)
				local method = getnamecallmethod and getnamecallmethod() or ""
				if (method == "InvokeServer" or method == "invokeServer") and isAuctionRemote(self) then
					pcall(captureAuctionArgs, ...)
				end
				return old(self, ...)
			end)
			setreadonly(mt, true)
			print("[Auto Bid] raw __namecall OK")
		end)
	end
end

local function getAuctionPanel()
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then
		return nil
	end
	-- thử vài path phổ biến
	local candidates = {
		pg:FindFirstChild("Hub") and pg.Hub:FindFirstChild("AuctionBid"),
		pg:FindFirstChild("AuctionBid"),
		pg:FindFirstChild("Auction"),
	}
	for _, bid in ipairs(candidates) do
		if bid then
			local panel = bid:FindFirstChild("Panel") or bid:FindFirstChild("Main") or bid
			if panel then
				return panel
			end
		end
	end
	-- fallback: tìm frame tên AuctionBid trong PlayerGui
	local found
	pcall(function()
		for _, inst in ipairs(pg:GetDescendants()) do
			if inst.Name == "AuctionBid" or inst.Name == "AuctionPanel" then
				found = inst:FindFirstChild("Panel") or inst
				break
			end
		end
	end)
	return found
end

local function readTextFrom(inst)
	if not inst then
		return ""
	end
	local ok, text = pcall(function()
		if inst:IsA("TextLabel") or inst:IsA("TextButton") or inst:IsA("TextBox") then
			return inst.Text or ""
		end
		return ""
	end)
	if ok and type(text) == "string" and text ~= "" then
		return text
	end
	-- Top đôi khi là Frame chứa label
	local best = ""
	pcall(function()
		for _, d in ipairs(inst:GetDescendants()) do
			if d:IsA("TextLabel") or d:IsA("TextButton") then
				local t = d.Text or ""
				if #t > #best then
					best = t
				end
			end
		end
	end)
	return best
end

local function parseNumberFromText(text)
	if type(text) ~= "string" or text == "" then
		return nil
	end
	-- "1,126,105 GEMS - BY IDK" / "21970" / "21,970"
	local digits = string.gsub(text, "[^%d]", "")
	if digits == "" then
		return nil
	end
	return tonumber(digits)
end

-- Game text thật: "TOP BID: 674,771 GEMS - THAT'S YOU!" / "... - BY Name"
local function findTopBidLabel()
	local panel = getAuctionPanel()
	if not panel then
		return nil, ""
	end
	local named = panel:FindFirstChild("Top", true)
		or panel:FindFirstChild("TopBid", true)
		or panel:FindFirstChild("Highest", true)
	if named then
		local t = readTextFrom(named)
		if t ~= "" and (string.find(t, "[Tt][Oo][Pp]") or string.find(t, "[Gg][Ee][Mm]")) then
			return named, t
		end
	end
	local bestInst, bestText = nil, ""
	pcall(function()
		for _, inst in ipairs(panel:GetDescendants()) do
			if inst:IsA("TextLabel") or inst:IsA("TextButton") then
				local t = inst.Text or ""
				if string.find(t, "[Tt][Oo][Pp]%s*[Bb][Ii][Dd]") or string.find(t, "THAT'?S YOU") then
					bestInst, bestText = inst, t
					break
				end
				if string.find(t, "[Gg][Ee][Mm]") and #t > #bestText then
					bestInst, bestText = inst, t
				end
			end
		end
	end)
	return bestInst, bestText
end

local function getTopText()
	local _, text = findTopBidLabel()
	return text or ""
end

local function getTopBidAmount()
	local text = getTopText()
	if text ~= "" then
		-- "TOP BID: 674,771 GEMS"
		local afterTop = string.match(text, "[Tt][Oo][Pp]%s*[Bb][Ii][Dd]%s*:?%s*([%d,%s]+)")
		local beforeGems = string.match(text, "([%d,%s]+)[Gg][Ee][Mm]")
		local n = parseNumberFromText(afterTop or beforeGems or text)
		if n then
			return n
		end
	end
	local panel = getAuctionPanel()
	local best = nil
	if panel then
		pcall(function()
			for _, inst in ipairs(panel:GetDescendants()) do
				if inst:IsA("TextLabel") or inst:IsA("TextButton") then
					local t = inst.Text or ""
					if string.find(t, "[Gg][Ee][Mm]") then
						local n = parseNumberFromText(string.match(t, "([%d,%s]+)[Gg][Ee][Mm]") or "")
						if n and n > 0 and (not best or n > best) then
							best = n
						end
					end
				end
			end
		end)
	end
	return best
end

local function topTextSaysYou(text)
	if type(text) ~= "string" then
		return false
	end
	local u = string.upper(text)
	return string.find(u, "THAT'S YOU", 1, true) ~= nil
		or string.find(u, "THATS YOU", 1, true) ~= nil
		or string.find(u, "THAT’S YOU", 1, true) ~= nil -- curly apostrophe
end

local function getTopBidderName()
	local text = getTopText()
	if topTextSaysYou(text) then
		return LocalPlayer.Name
	end
	-- format: "... GEMS - BY IDK"
	local name = string.match(text, "[Bb][Yy]%s+(.+)$")
	if not name then
		return nil
	end
	name = string.match(name, "^%s*(.-)%s*$") or name
	name = string.gsub(name, "!+$", "")
	return name
end

local ourStandingBid = nil -- amount mình đang hold; chỉ bid lại khi bị outbid

local function syncStandingFromUi()
	local top = getTopBidAmount()
	if top then
		ourStandingBid = top
	end
end

local function isLocalPlayerTop()
	local text = getTopText()
	if topTextSaysYou(text) then
		syncStandingFromUi()
		return true
	end
	local bidder = getTopBidderName()
	if bidder and bidder ~= "" then
		local lower = string.lower(bidder)
		if lower == string.lower(LocalPlayer.Name)
			or lower == string.lower(LocalPlayer.DisplayName)
		then
			syncStandingFromUi()
			return true
		end
		return false
	end
	if type(ourStandingBid) == "number" then
		local top = getTopBidAmount()
		if top and top <= ourStandingBid then
			return true
		end
	end
	return false
end

-- true = được phép bid (chưa hold / bị outbid). false = đang THAT'S YOU → đứng im
local function wasOutbid()
	if isLocalPlayerTop() then
		return false
	end
	if type(ourStandingBid) ~= "number" then
		return true
	end
	local top = getTopBidAmount()
	if not top then
		return false
	end
	return top > ourStandingBid
end

local RAISE_MULT = {
	["+10%"] = 1.10,
	["+20%"] = 1.20,
	["+30%"] = 1.30,
}

local function calcRaiseAmount(base)
	if type(base) ~= "number" or base < 1 then
		return nil
	end
	local mult = RAISE_MULT[raisePercent] or 1.30
	-- làm tròn lên cho đủ % raise
	return math.max(base + 1, math.ceil(base * mult))
end

local function isAuctionEnded()
	local panel = getAuctionPanel()
	if not panel then
		return false
	end
	local clock = panel:FindFirstChild("Clock")
	if clock and (clock:IsA("TextLabel") or clock:IsA("TextButton")) then
		local t = string.upper(clock.Text or "")
		if string.find(t, "ENDED", 1, true) then
			return true
		end
	end
	return false
end

local function scanInstanceForAuctionId(root)
	if not root then
		return nil
	end
	local list = { root }
	pcall(function()
		for _, inst in ipairs(root:GetDescendants()) do
			table.insert(list, inst)
		end
	end)
	for _, inst in ipairs(list) do
		local okAttrs, attrs = pcall(function()
			return inst:GetAttributes()
		end)
		if okAttrs and attrs then
			for _, val in pairs(attrs) do
				if isAuctionId(val) then
					return val
				end
			end
		end
		if inst:IsA("StringValue") and isAuctionId(inst.Value) then
			return inst.Value
		end
		if (inst:IsA("TextLabel") or inst:IsA("TextBox") or inst:IsA("TextButton")) and isAuctionId(inst.Text) then
			return inst.Text
		end
	end
	return nil
end

local function findItemIdInGui()
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then
		return nil
	end
	local hub = pg:FindFirstChild("Hub")
	local fromHub = scanInstanceForAuctionId(hub)
	if fromHub then
		return fromHub
	end
	-- fallback: cả PlayerGui
	return scanInstanceForAuctionId(pg)
end

local function resolveItemId()
	if isAuctionId(currentItemId) then
		return currentItemId
	end
	local fromGui = findItemIdInGui()
	if fromGui then
		setCurrentItemId(fromGui)
		return fromGui
	end
	return nil
end

-- luôn scan GUI khi đang mở auction (fallback nếu hook miss)
task.spawn(function()
	while true do
		task.wait(0.4)
		if getAuctionPanel() then
			local id = findItemIdInGui()
			if id then
				setCurrentItemId(id)
			end
		end
	end
end)

local Window = Rayfield:CreateWindow({
	Name = "Auto Bid | Egg",
	ToggleUIKeybind = "K",
	ConfigurationSaving = {
		Enabled = false,
	},
	Discord = {
		Enabled = false,
	},
	KeySystem = true,
	KeySettings = {
		Title = "Auto Bid",
		Subtitle = "Key System",
		Note = "Enter key to continue",
		FileName = "AutoBidKey",
		SaveKey = true,
		GrabKeyFromSite = false,
		Key = {"anhmupdeptraikhoaito"},
	},
})

local MainTab = Window:CreateTab("Main", 4483362458)

--------------------------------------------------
-- List auction (Egg / Frostbite Katana)
--------------------------------------------------
MainTab:CreateSection("List Auction")

MainTab:CreateDropdown({
	Name = "List item",
	Options = { "Egg", "Beast Egg", "Elemental Key", "Guild Loot Bag", "Frostbite Katana" },
	CurrentOption = { "Egg" },
	MultipleOptions = false,
	Flag = "ListItem",
	Callback = function(options)
		local picked = options
		if type(options) == "table" then
			picked = options[1]
		end
		if type(picked) == "string" and LIST_ITEMS[picked] then
			listItemName = picked
		end
	end,
})

MainTab:CreateDropdown({
	Name = "Thời gian bán",
	Options = { "15 phút", "30 phút", "1 tiếng", "2 tiếng" },
	CurrentOption = { "2 tiếng" },
	MultipleOptions = false,
	Flag = "ListDuration",
	Callback = function(options)
		local picked = options
		if type(options) == "table" then
			picked = options[1]
		end
		if type(picked) == "string" and LIST_DURATION[picked] then
			listDurationLabel = picked
		end
	end,
})

MainTab:CreateInput({
	Name = "Stack amount",
	CurrentValue = "1",
	PlaceholderText = "Egg / Beast / Key",
	RemoveTextAfterFocusLost = false,
	Flag = "EggCount",
	Callback = function(text)
		local n = tonumber(text)
		if n and n >= 1 then
			eggCount = math.floor(n)
		end
	end,
})

-- Slot auction (thường 0/1). Spam list khi slot đầy → CAME BACK.
local function getAuctionSlotState()
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then
		return nil, nil, nil
	end
	local used, maxSlots, freeHint = nil, nil, false
	pcall(function()
		for _, inst in ipairs(pg:GetDescendants()) do
			if inst:IsA("TextLabel") or inst:IsA("TextButton") then
				local t = inst.Text or ""
				local u, m = string.match(t, "[Aa][Uu][Cc][Tt][Ii][Oo][Nn][Ss]?%s*:?%s*(%d+)%s*/%s*(%d+)")
				if u and m then
					used, maxSlots = tonumber(u), tonumber(m)
				end
				local up = string.upper(t)
				if string.find(up, "FREE SLOT", 1, true) then
					freeHint = true
				end
			end
		end
	end)
	return used, maxSlots, freeHint
end

local function hasFreeAuctionSlot()
	local used, maxSlots, freeHint = getAuctionSlotState()
	if freeHint then
		return true
	end
	if type(used) == "number" and type(maxSlots) == "number" then
		return used < maxSlots
	end
	-- chưa đọc được UI → coi như có thể thử (chậm)
	return true
end

local function listAuctionItem()
	local item = LIST_ITEMS[listItemName] or LIST_ITEMS["Egg"]
	local hours = LIST_DURATION[listDurationLabel] or 2
	local amount = item.useCount and eggCount or 1

	local args = {
		"list",
		{
			id = item.id,
			k = item.k,
			n = amount,
		},
		{
			h = hours,
			p = 1,
		},
	}

	local ok, result = pcall(function()
		return Auction:InvokeServer(unpack(args))
	end)

	if not ok then
		return false, result
	end
	if result == false then
		return false, "rejected"
	end
	return true, result
end

local function stopEggList()
	autoListEgg = false
	if eggToggle then
		pcall(function()
			eggToggle:Set(false)
		end)
	end
end

-- Sau khi list OK: chờ slot trống lại (bán hết / CAME BACK) rồi mới list tiếp
local function waitForFreeSlot(timeout)
	local deadline = tick() + (timeout or 900)

	-- 1) đợi UI báo đang dùng slot (1/1)
	local busyDeadline = tick() + 10
	local sawBusy = false
	while autoListEgg and tick() < busyDeadline do
		local used = getAuctionSlotState()
		if type(used) == "number" and used > 0 then
			sawBusy = true
			break
		end
		if not hasFreeAuctionSlot() then
			sawBusy = true
			break
		end
		task.wait(0.5)
	end

	-- không đọc được UI → chờ tối thiểu rồi cho list lại (chậm, tránh spam CAME BACK)
	if not sawBusy then
		task.wait(15)
		return true
	end

	-- 2) đợi về FREE SLOT / 0/1
	while autoListEgg and tick() < deadline do
		if hasFreeAuctionSlot() then
			task.wait(1)
			if hasFreeAuctionSlot() then
				return true
			end
		end
		task.wait(1.25)
	end
	return hasFreeAuctionSlot()
end

local function runEggList()
	if eggRunning then
		return
	end
	eggRunning = true

	task.spawn(function()
		local listed = 0
		local rejectStreak = 0
		local lastNotify = 0

		local function listNotify(msg, dur)
			local now = tick()
			if now - lastNotify < 1.5 then
				return
			end
			lastNotify = now
			Rayfield:Notify({
				Title = "Auto List",
				Content = msg,
				Duration = dur or 1.5,
			})
		end

		while autoListEgg do
			-- chỉ 1 slot: đầy thì đứng chờ, KHÔNG spam list (gây CAME BACK)
			if not hasFreeAuctionSlot() then
				listNotify("Slot đầy — chờ bán/trả về...", 1.5)
				waitForFreeSlot(1200)
				if not autoListEgg then
					break
				end
			end

			local ok, err = listAuctionItem()
			if ok then
				listed += 1
				rejectStreak = 0
				local item = LIST_ITEMS[listItemName]
				local qty = (item and item.useCount) and eggCount or 1
				listNotify(
					string.format("Listed #%s %s x%s — chờ slot trống", tostring(listed), tostring(listItemName), tostring(qty)),
					2
				)
				-- quan trọng: đợi slot free trước khi list tiếp
				waitForFreeSlot(1200)
				task.wait(1.5)
			else
				local errText = string.lower(tostring(err or ""))
				local slotFull = string.find(errText, "slot", 1, true)
					or string.find(errText, "limit", 1, true)
					or string.find(errText, "already", 1, true)
				local outOfStock = err == "rejected"
					or string.find(errText, "not enough", 1, true)
					or string.find(errText, "insufficient", 1, true)
					or string.find(errText, "no item", 1, true)
					or string.find(errText, "don't have", 1, true)
					or string.find(errText, "dont have", 1, true)

				if slotFull or not hasFreeAuctionSlot() then
					listNotify("Slot đầy — chờ...", 1.5)
					waitForFreeSlot(1200)
					rejectStreak = 0
				elseif outOfStock then
					rejectStreak += 1
					if rejectStreak >= 3 then
						Rayfield:Notify({
							Title = "Auto List",
							Content = string.format("Hết %s — listed %s", tostring(listItemName), tostring(listed)),
							Duration = 3,
						})
						stopEggList()
						break
					end
					listNotify("Retry: " .. tostring(err), 1.2)
					task.wait(2)
				else
					rejectStreak = 0
					listNotify("Retry: " .. tostring(err), 1.2)
					task.wait(2)
				end
			end
		end
		eggRunning = false
	end)
end

eggToggle = MainTab:CreateToggle({
	Name = "Auto List",
	CurrentValue = false,
	Flag = "AutoListEgg",
	Callback = function(value)
		autoListEgg = value
		if value then
			local item = LIST_ITEMS[listItemName]
			local qty = (item and item.useCount) and eggCount or 1
			Rayfield:Notify({
				Title = "Auto List",
				Content = string.format(
					"%s x%s — chờ 1 slot trống rồi list (tắt = stop)",
					tostring(listItemName),
					tostring(qty)
				),
				Duration = 3,
			})
			runEggList()
		end
	end,
})

--------------------------------------------------
-- Auto bid item (đang xem)
--------------------------------------------------
MainTab:CreateSection("Item Bid")

MainTab:CreateDropdown({
	Name = "Raise %",
	Options = {"+10%", "+20%", "+30%"},
	CurrentOption = {"+30%"},
	MultipleOptions = false,
	Flag = "RaisePercent",
	Callback = function(options)
		local picked = options
		if type(options) == "table" then
			picked = options[1]
		end
		if type(picked) == "string" and picked ~= "" then
			raisePercent = picked
		end
	end,
})

-- UI Raise1/2/3 chỉ để đọc số gem game tính; remote cần NUMBER không phải "+30%"
local RAISE_UI = {
	["+10%"] = { "Raise1", "raise1", "+10%", "10%" },
	["+20%"] = { "Raise2", "raise2", "+20%", "20%" },
	["+30%"] = { "Raise3", "raise3", "+30%", "30%" },
}

local BID_INTERVAL = 0.5
local lastBidAt = 0
local lastNotifyAt = 0
local lastNotifyMsg = ""
local lastBidAmount = nil

local function notifyBid(content, duration)
	local now = tick()
	if content == lastNotifyMsg and (now - lastNotifyAt) < 2.5 then
		return
	end
	lastNotifyMsg = content
	lastNotifyAt = now
	Rayfield:Notify({
		Title = "Auto Bid Item",
		Content = content,
		Duration = duration or 2,
	})
end

local function nameMatches(instName, names)
	local lower = string.lower(instName or "")
	for _, n in ipairs(names) do
		if lower == string.lower(n) then
			return true
		end
	end
	return false
end

local function findGuiButton(root, names)
	if not root then
		return nil
	end
	local exact = root:FindFirstChild(names[1], true)
	if exact and exact:IsA("GuiButton") then
		return exact
	end
	local list = { root }
	pcall(function()
		for _, d in ipairs(root:GetDescendants()) do
			table.insert(list, d)
		end
	end)
	for _, inst in ipairs(list) do
		if inst:IsA("GuiButton") and nameMatches(inst.Name, names) then
			return inst
		end
	end
	for _, inst in ipairs(list) do
		if inst:IsA("GuiButton") then
			local t = inst.Text
			if type(t) == "string" and nameMatches(t, names) then
				return inst
			end
		end
	end
	return nil
end

local function fireGuiClick(btn)
	if not btn or not btn:IsA("GuiButton") then
		return false
	end
	local fired = false

	-- VirtualInput trước (giống tay bấm — ổn định hơn firesignal cho Raise/Bid)
	pcall(function()
		local vim = game:GetService("VirtualInputManager")
		local abs = btn.AbsolutePosition
		local size = btn.AbsoluteSize
		if size.X < 1 or size.Y < 1 then
			return
		end
		local x = abs.X + size.X / 2
		local y = abs.Y + size.Y / 2
		vim:SendMouseButtonEvent(x, y, 0, true, game, 1)
		task.wait()
		vim:SendMouseButtonEvent(x, y, 0, false, game, 1)
		fired = true
	end)

	if typeof(firesignal) == "function" then
		pcall(function()
			firesignal(btn.MouseButton1Click)
			fired = true
		end)
		pcall(function()
			firesignal(btn.Activated)
			fired = true
		end)
	end

	if typeof(getconnections) == "function" then
		for _, signal in ipairs({ btn.MouseButton1Click, btn.Activated }) do
			pcall(function()
				for _, conn in ipairs(getconnections(signal)) do
					pcall(function()
						if conn.Fire then
							conn:Fire()
							fired = true
						elseif conn.Function then
							conn.Function()
							fired = true
						end
					end)
				end
			end)
		end
	end

	return fired
end

local function readBidAmountFromPanel()
	local panel = getAuctionPanel()
	if not panel then
		return nil
	end

	local preferNames = {
		"Amount", "Bid", "BidAmount", "Price", "Value", "Gems", "Gem", "Input", "TextBox", "Offer",
	}
	for _, name in ipairs(preferNames) do
		local inst = panel:FindFirstChild(name, true)
		if inst then
			local n = nil
			if inst:IsA("TextBox") or inst:IsA("TextLabel") or inst:IsA("TextButton") then
				n = parseNumberFromText(inst.Text)
			elseif inst:IsA("IntValue") or inst:IsA("NumberValue") then
				n = tonumber(inst.Value)
			end
			if n and n > 0 then
				return n
			end
		end
	end

	-- Text trên nút Raise thường là số gem sau khi tính %
	local raiseNames = RAISE_UI[raisePercent] or RAISE_UI["+30%"]
	local raiseBtn = findGuiButton(panel, raiseNames)
	if raiseBtn then
		local n = parseNumberFromText(raiseBtn.Text)
		if n and n > 0 then
			return n
		end
		-- số nằm ở label con của nút
		local nested = readTextFrom(raiseBtn)
		n = parseNumberFromText(nested)
		if n and n > 0 then
			return n
		end
	end

	-- fallback: TextBox / label số lớn (không lấy clock mm:ss nhỏ)
	local best = nil
	pcall(function()
		for _, inst in ipairs(panel:GetDescendants()) do
			if inst:IsA("TextBox") or inst:IsA("TextLabel") or inst:IsA("TextButton") then
				local t = inst.Text or ""
				if string.find(t, "[Gg][Ee][Mm]") or inst:IsA("TextBox") then
					local n = parseNumberFromText(t)
					if n and n >= 10 and (not best or n > best) then
						best = n
					end
				end
			elseif inst:IsA("IntValue") or inst:IsA("NumberValue") then
				local n = tonumber(inst.Value)
				if n and n >= 10 and (not best or n > best) then
					best = n
				end
			end
		end
	end)
	return best
end

local function findRaiseButton()
	local panel = getAuctionPanel()
	if not panel then
		return nil
	end
	local names = RAISE_UI[raisePercent] or RAISE_UI["+30%"]
	local btn = findGuiButton(panel, names)
	if btn then
		return btn
	end
	-- fallback: text đúng +10% / +20% / +30%
	local want = string.lower(raisePercent)
	local found
	pcall(function()
		for _, inst in ipairs(panel:GetDescendants()) do
			if inst:IsA("GuiButton") then
				local t = string.lower(string.gsub(inst.Text or "", "%s+", ""))
				if t == want or t == string.gsub(want, "%%", "") .. "%" then
					found = inst
					break
				end
			end
		end
	end)
	return found
end

-- Nút xanh "BID 2,864"
local function findBidButton()
	local panel = getAuctionPanel()
	if not panel then
		return nil
	end
	local best
	pcall(function()
		for _, inst in ipairs(panel:GetDescendants()) do
			if inst:IsA("GuiButton") then
				local t = string.upper(inst.Text or "")
				if string.match(t, "^%s*BID") then
					best = inst
					break
				end
			end
		end
	end)
	if best then
		return best
	end
	return findGuiButton(panel, { "Confirm", "confirm", "Submit", "PlaceBid", "BidButton" })
end

-- Đọc số gem trên nút BID sau khi bấm Raise
local function readAmountFromBidButton()
	local btn = findBidButton()
	if not btn then
		return nil
	end
	return parseNumberFromText(readTextFrom(btn))
end

-- FULL UI: Raise% → BID mỗi BID_INTERVAL. Không InvokeServer.
local function placeBid(_itemId)
	local panel = getAuctionPanel()
	if not panel then
		return false, "no panel"
	end

	local raiseBtn = findRaiseButton()
	if not raiseBtn then
		return false, "no Raise " .. tostring(raisePercent)
	end
	if not fireGuiClick(raiseBtn) then
		return false, "Raise click fail"
	end
	task.wait(0.08)

	local amount = readAmountFromBidButton() or readBidAmountFromPanel()
	if not amount then
		amount = calcRaiseAmount(getTopBidAmount())
	end
	lastBidAmount = amount

	local bidBtn = findBidButton()
	if not bidBtn then
		return false, "no Bid button"
	end
	if not fireGuiClick(bidBtn) then
		return false, "Bid click fail"
	end

	print("[Auto Bid] ui", raisePercent, "gem", amount, "→ BID")
	return true, amount or "ui"
end

local function stopItemBid()
	autoBidItem = false
	ourStandingBid = nil
	if itemBidToggle then
		pcall(function()
			itemBidToggle:Set(false)
		end)
	end
end

local function runItemBid()
	if itemBidRunning then
		return
	end
	itemBidRunning = true

	task.spawn(function()
		while autoBidItem do
			local started = tick()

			if isAuctionEnded() then
				notifyBid(isLocalPlayerTop() and "WIN — top bidder" or "Auction ended", 3)
				stopItemBid()
				break
			end

			-- đang THAT'S YOU → chờ 0.5s rồi check lại (không tự raise)
			if isLocalPlayerTop() then
				syncStandingFromUi()
			else
				local itemId = resolveItemId()
				lastBidAt = tick()
				local ok, via = placeBid(itemId)
				print("[Auto Bid] bid", itemId, raisePercent, lastBidAmount, ok, via)
				if not ok then
					notifyBid("Bid fail: " .. tostring(via), 1.5)
				end
			end

			local left = BID_INTERVAL - (tick() - started)
			if left > 0 then
				task.wait(left)
			end
		end
		itemBidRunning = false
	end)
end

itemBidToggle = MainTab:CreateToggle({
	Name = "Auto Bid Item",
	CurrentValue = false,
	Flag = "AutoBidItem",
	Callback = function(value)
		autoBidItem = value
		if not value then
			ourStandingBid = nil
			return
		end

		ourStandingBid = nil
		Rayfield:Notify({
			Title = "Auto Bid Item",
			Content = "UI " .. raisePercent .. " → BID mỗi 0.5s",
			Duration = 3,
		})
		runItemBid()
	end,
})

MainTab:CreateButton({
	Name = "STOP Auto Bid (nhanh)",
	Callback = function()
		stopItemBid()
		Rayfield:Notify({
			Title = "Auto Bid",
			Content = "Đã tắt Auto Bid",
			Duration = 2,
		})
	end,
})

-- Phím X: tắt auto bid nhanh
pcall(function()
	local UIS = game:GetService("UserInputService")
	UIS.InputBegan:Connect(function(input, gp)
		if gp then
			return
		end
		if input.KeyCode == Enum.KeyCode.X and autoBidItem then
			stopItemBid()
			Rayfield:Notify({
				Title = "Auto Bid",
				Content = "Tắt bằng phím X",
				Duration = 2,
			})
		end
	end)
end)

Rayfield:Notify({
	Title = "Auto Bid",
	Content = "UI: K | Stop bid: X",
	Duration = 4,
})
