-- ============================================================
--   KURAYAMI HUB - V6.5 (TỐI ƯU ĐA TAB, FIX HOP/CACHE, WEBHOOK & AUTO UPDATE)
-- ============================================================

local TARGET_PLACE_ID = 17541114784
local SCRIPT_VERSION = "6.5"
local SCRIPT_RAW_URL = "https://gist.githubusercontent.com/Kurayami125/bd87324f116f0aa0b900bc7586b4d382/raw/kurayami.lua"

-- Thu hồi trạng thái Hot-Reload (nếu có) và dọn sạch phiên bản cũ NGAY TỪ ĐẦU (chống chạy chồng nhiều bản)
local hotReloadState = nil
if getgenv then
    if type(getgenv().KurayamiHotReloadState) == "table" then
        hotReloadState = getgenv().KurayamiHotReloadState
        getgenv().KurayamiHotReloadState = nil
    end
    getgenv().KurayamiBootstrapping = nil
    if type(getgenv().KurayamiCleanup) == "function" then
        pcall(getgenv().KurayamiCleanup)
    end
end

local connections = {}
local isScriptActive = true
local earlyWatcherActive = true
local earlyBlockedBy273 = false
local activeOverlayGui = nil
local overlayHideDepth = 0

local function connectSignal(signal, callback)
    if not signal then return nil end
    local conn = signal:Connect(callback)
    table.insert(connections, conn)
    return conn
end

-- Đăng ký Cleanup sơ bộ ngay từ giai đoạn tải game để nếu chạy lại lần nữa sẽ không rò rỉ luồng
if getgenv then
    getgenv().KurayamiCleanup = function()
        earlyWatcherActive = false
        isScriptActive = false
        for i = #connections, 1, -1 do
            local conn = connections[i]
            connections[i] = nil
            pcall(function() conn:Disconnect() end)
        end
        if activeOverlayGui and activeOverlayGui.Parent then
            pcall(function() activeOverlayGui:Destroy() end)
        end
        activeOverlayGui = nil
    end
end

-- Services sớm để bắt lỗi 2 / 277 ngay cả khi game chưa tải xong (trước game:IsLoaded)
local CoreGui = game:GetService("CoreGui")
local GuiService = game:GetService("GuiService")
local TeleportService = game:GetService("TeleportService")
local VirtualUser = game:GetService("VirtualUser")
local VirtualInputManager = nil
pcall(function()
    VirtualInputManager = game:GetService("VirtualInputManager")
end)

local NetworkClient = nil
pcall(function()
    NetworkClient = game:GetService("NetworkClient")
end)

-- ============================================================
--   TIỆN ÍCH XỬ LÝ TIẾNG VIỆT & BẢNG LỖI DÙNG CHUNG (SỚM + CHÍNH)
-- ============================================================
local VI_UPPER_TO_LOWER = {
    ["À"]="à",["Á"]="á",["Ả"]="ả",["Ã"]="ã",["Ạ"]="ạ",
    ["Ă"]="ă",["Ằ"]="ằ",["Ắ"]="ắ",["Ẳ"]="ẳ",["Ẵ"]="ẵ",["Ặ"]="ặ",
    ["Â"]="â",["Ầ"]="ầ",["Ấ"]="ấ",["Ẩ"]="ẩ",["Ẫ"]="ẫ",["Ậ"]="ậ",
    ["Đ"]="đ",
    ["È"]="è",["É"]="é",["Ẻ"]="ẻ",["Ẽ"]="ẽ",["Ẹ"]="ẹ",
    ["Ê"]="ê",["Ề"]="ề",["Ế"]="ế",["Ể"]="ể",["Ễ"]="ễ",["Ệ"]="ệ",
    ["Ì"]="ì",["Í"]="í",["Ỉ"]="ỉ",["Ĩ"]="ĩ",["Ị"]="ị",
    ["Ò"]="ò",["Ó"]="ó",["Ỏ"]="ỏ",["Õ"]="õ",["Ọ"]="ọ",
    ["Ô"]="ô",["Ồ"]="ồ",["Ố"]="ố",["Ổ"]="ổ",["Ỗ"]="ỗ",["Ộ"]="ộ",
    ["Ơ"]="ơ",["Ờ"]="ờ",["Ớ"]="ớ",["Ở"]="ở",["Ỡ"]="ỡ",["Ợ"]="ợ",
    ["Ù"]="ù",["Ú"]="ú",["Ủ"]="ủ",["Ũ"]="ũ",["Ụ"]="ụ",
    ["Ư"]="ư",["Ừ"]="ừ",["Ứ"]="ứ",["Ử"]="ử",["Ữ"]="ữ",["Ự"]="ự",
    ["Ỳ"]="ỳ",["Ý"]="ý",["Ỷ"]="ỷ",["Ỹ"]="ỹ",["Ỵ"]="ỵ",
}

local function normalizeViText(str)
    if type(str) ~= "string" or str == "" then return "" end
    local s = string.lower(str)
    -- Fast-path: bỏ qua vòng lặp 67 ký tự dấu nếu chuỗi thuần ASCII
    if not s:find("[\128-\255]") then
        return s
    end
    for up, low in pairs(VI_UPPER_TO_LOWER) do
        if s:find(up, 1, true) then
            s = s:gsub(up, low)
        end
    end
    return s
end

local function setTextIfChanged(guiObj, newText)
    if guiObj and guiObj.Text ~= newText then
        guiObj.Text = newText
    end
end

local function withOverlayTemporarilyHidden(actionFn)
    local gui = activeOverlayGui
    local shouldManage = (gui ~= nil and gui.Parent ~= nil and (gui.Enabled or overlayHideDepth > 0))
    if shouldManage then
        overlayHideDepth = overlayHideDepth + 1
        if overlayHideDepth == 1 then
            pcall(function() gui.Enabled = false end)
            task.wait(0.03)
        end
    end

    pcall(actionFn)

    if shouldManage then
        overlayHideDepth = math.max(0, overlayHideDepth - 1)
        if overlayHideDepth == 0 and isScriptActive and gui and gui.Parent then
            pcall(function() gui.Enabled = true end)
        end
    end
end

local function getQueueFunction()
    local env = (getgenv and getgenv()) or _G
    return env.queue_on_teleport
        or env.queueonteleport
        or queue_on_teleport
        or queueonteleport
        or (syn and syn.queue_on_teleport)
        or (fluxus and fluxus.queue_on_teleport)
        or (delta and delta.queue_on_teleport)
end

local function getRequestFunction()
    local env = (getgenv and getgenv()) or _G
    return env.request
        or env.http_request
        or (syn and syn.request)
        or (http and http.request)
        or (fluxus and fluxus.request)
        or http_request
        or request
end

local hasQueuedTeleport = false

-- Xếp hàng auto-execute ĐÚNG 1 LẦN mỗi phiên server (kể cả sau khi Hot-Reload nhiều lần)
local function setupAutoExecuteOnTeleport(forceQueue)
    local sessionQueueKey = "queued_" .. tostring(game.JobId ~= "" and game.JobId or "loading")
    if not forceQueue then
        if hasQueuedTeleport then return end
        if getgenv and getgenv().KurayamiQueuedSession == sessionQueueKey then
            hasQueuedTeleport = true
            return
        end
    end

    local queueFunc = getQueueFunction()
    if queueFunc then
        local bootstrapCode = "if getgenv and getgenv().KurayamiBootstrapping then return end; "
            .. "if getgenv then getgenv().KurayamiBootstrapping=true end; "
            .. "local _t=tick(); while not game:IsLoaded() and (tick()-_t)<10 do task.wait(0.2) end; "
            .. "local _p=tick(); while game.PlaceId==0 and (tick()-_p)<10 do task.wait(0.2) end; "
            .. "if game.PlaceId~=0 and game.PlaceId~=" .. tostring(TARGET_PLACE_ID) .. " then "
            .. "if getgenv then getgenv().KurayamiBootstrapping=nil end; return end; "
            .. "task.wait(1.0); "
            .. "local fn=nil; "
            .. "for attempt=1,6 do "
            .. "local ok,res=pcall(function() return game:HttpGet('" .. SCRIPT_RAW_URL .. "?t='..tostring(os.time()),true) end); "
            .. "if ok and type(res)=='string' and #res>500 then fn=loadstring(res); if type(fn)=='function' then break end end; "
            .. "task.wait(2); "
            .. "end; "
            .. "if getgenv then getgenv().KurayamiBootstrapping=nil end; "
            .. "if type(fn)=='function' then pcall(fn) end"

        local success = pcall(function()
            queueFunc(bootstrapCode)
        end)
        if success then
            hasQueuedTeleport = true
            if getgenv then
                getgenv().KurayamiQueuedSession = sessionQueueKey
            end
        end
    end
end

local function findActiveErrorPromptContainer()
    local promptFrame = nil
    pcall(function()
        local promptGui = CoreGui:FindFirstChild("RobloxPromptGui")
        local overlay = promptGui and promptGui:FindFirstChild("promptOverlay")
        if not overlay then return end

        local direct = overlay:FindFirstChild("ErrorPrompt")
        if direct and direct:IsA("GuiObject") and direct.Visible then
            promptFrame = direct
            return
        end

        for _, child in ipairs(overlay:GetChildren()) do
            if child:IsA("GuiObject") and child.Visible then
                if child.Name == "ErrorPrompt" or child:FindFirstChild("MessageArea") or child:FindFirstChild("TitleFrame") then
                    promptFrame = child
                    return
                end
            end
        end
    end)
    return promptFrame
end

local function isNetworkClientDisconnected()
    if not NetworkClient then return false end
    local ok, hasRep = pcall(function()
        return NetworkClient:FindFirstChildOfClass("ClientReplicator") ~= nil
    end)
    if ok then
        return not hasRep
    end
    return false
end

local function readCurrentErrorPromptInfo()
    local errCode = nil
    local errMsg = ""

    pcall(function()
        errCode = GuiService:GetErrorCode()
    end)

    pcall(function()
        local msg = GuiService:GetErrorMessage()
        if type(msg) == "string" then
            errMsg = msg
        end
    end)

    local promptFrame = findActiveErrorPromptContainer()
    local promptVisible = (promptFrame ~= nil)
    local uiTexts = {}

    if promptFrame then
        pcall(function()
            for _, desc in ipairs(promptFrame:GetDescendants()) do
                if (desc:IsA("TextLabel") or desc:IsA("TextButton")) and type(desc.Text) == "string" and desc.Text ~= "" then
                    table.insert(uiTexts, desc.Text)
                end
            end
        end)
    end

    local combinedText = errMsg
    if #uiTexts > 0 then
        combinedText = combinedText .. " " .. table.concat(uiTexts, " ")
    end

    return errCode, combinedText, promptVisible, promptFrame
end

-- Nhận diện chính xác Lỗi 273 (máy/thiết bị khác đăng nhập vào cùng tài khoản)
local function isOtherDeviceLoginError(errCode, combinedText)
    if errCode ~= nil then
        local okDup1, dupPlayer = pcall(function() return Enum.ConnectionError.DisconnectDuplicatePlayer end)
        local okDup2, dupTicket = pcall(function() return Enum.ConnectionError.DisconnectDuplicateTicket end)
        if (okDup1 and errCode == dupPlayer) or (okDup2 and errCode == dupTicket) then
            return true
        end

        local okVal, codeNum = pcall(function() return errCode.Value end)
        if okVal and codeNum == 273 then
            return true
        end

        local codeStr = string.lower(tostring(errCode))
        if codeStr:find("duplicateplayer") or codeStr:find("duplicateticket") then
            return true
        end
    end

    local lowerText = normalizeViText(combinedText or "")
    if lowerText == "" then
        return false
    end

    if lowerText:find("%f[%d]273%f[%D]")
       or lowerText:find("different device")
       or lowerText:find("same account launched")
       or lowerText:find("launched experience from different")
       or lowerText:find("launched game from different")
       or lowerText:find("prefer to use this device")
       or lowerText:find("thiết bị khác")
       or lowerText:find("thiet bi khac")
       or lowerText:find("đăng nhập ở nơi khác")
       or lowerText:find("đăng nhập từ nơi khác")
       or lowerText:find("ưu tiên sử dụng thiết bị này")
       or lowerText:find("uu tien su dung thiet bi nay")
       or lowerText:find("cùng một tài khoản")
       or lowerText:find("cung mot tai khoan")
       or lowerText:find("cùng tài khoản")
       or lowerText:find("cung tai khoan") then
        return true
    end

    return false
end

local function isServerShutdownError(errCode, combinedText)
    if errCode ~= nil then
        local okVal, codeNum = pcall(function() return errCode.Value end)
        if okVal and (codeNum == 274 or codeNum == 275) then
            return true
        end
    end

    local lowerText = normalizeViText(combinedText or "")
    if lowerText:find("%f[%d]274%f[%D]")
       or lowerText:find("%f[%d]275%f[%D]")
       or lowerText:find("shut down")
       or lowerText:find("shutdown")
       or lowerText:find("server has closed")
       or lowerText:find("máy chủ đã đóng")
       or lowerText:find("máy chủ đã tắt")
       or lowerText:find("tắt máy chủ")
       or lowerText:find("đóng máy chủ")
       or lowerText:find("bảo trì")
       or lowerText:find("maintenance") then
        return true
    end

    return false
end

local function isTeleportInitOnlyErrorCode(errCode)
    if errCode == nil then return false end
    local okVal, codeNum = pcall(function() return errCode.Value end)
    if okVal and (codeNum == 769 or codeNum == 770 or codeNum == 771 or codeNum == 772 or codeNum == 773 or codeNum == 774) then
        return true
    end
    local codeStr = string.lower(tostring(errCode))
    if codeStr:find("teleport") then
        return true
    end
    return false
end

local function isConnectionOrTeleportFailedError(errCode, combinedText)
    if errCode ~= nil then
        local okVal, codeNum = pcall(function() return errCode.Value end)
        if okVal and (codeNum == 2 or (codeNum >= 769 and codeNum <= 774)) then
            return true
        end
    end

    local lowerText = normalizeViText(combinedText or "")
    if lowerText:find("mã lỗi:%s*2%f[%D]")
       or lowerText:find("ma loi:%s*2%f[%D]")
       or lowerText:find("error code:%s*2%f[%D]")
       or lowerText:find("kết nối không thành công")
       or lowerText:find("ket noi khong thanh cong")
       or lowerText:find("không thể kết nối với trải nghiệm")
       or lowerText:find("khong the ket noi voi trai nghiem")
       or lowerText:find("failed to connect")
       or lowerText:find("teleport failed")
       or lowerText:find("unable to join")
       or lowerText:find("%f[%d]769%f[%D]")
       or lowerText:find("%f[%d]771%f[%D]")
       or lowerText:find("%f[%d]772%f[%D]")
       or lowerText:find("%f[%d]773%f[%D]")
       or lowerText:find("%f[%d]774%f[%D]") then
        return true
    end

    return false
end

local function getButtonCombinedLabel(btn)
    local parts = {}
    if btn:IsA("TextButton") and type(btn.Text) == "string" and btn.Text ~= "" then
        table.insert(parts, btn.Text)
    end
    for _, child in ipairs(btn:GetDescendants()) do
        if child:IsA("TextLabel") and type(child.Text) == "string" and child.Text ~= "" then
            table.insert(parts, child.Text)
        end
    end
    return normalizeViText(table.concat(parts, " "))
end

-- mode = "RETRY" (Thử Lại / Kết Nối Lại) hoặc "CANCEL" (Hủy bỏ)
-- TUYỆT ĐỐI không bao giờ bấm nút "Rời Khỏi" / "Leave"
local function findModalButton(promptFrame, mode)
    if not promptFrame then return nil end
    local foundBtn = nil

    pcall(function()
        local buttons = {}
        for _, desc in ipairs(promptFrame:GetDescendants()) do
            if desc:IsA("GuiButton") and desc.Visible then
                table.insert(buttons, desc)
            end
        end

        for _, btn in ipairs(buttons) do
            local lowerTxt = getButtonCombinedLabel(btn)
            local lowerName = string.lower(btn.Name)

            local isLeave = lowerTxt:find("rời khỏi") or lowerTxt:find("roi khoi") or lowerTxt:find("leave") or lowerName:find("leave")
            local isCancel = lowerTxt:find("hủy bỏ") or lowerTxt:find("huy bo") or lowerTxt:find("hủy") or lowerTxt:find("cancel") or lowerName:find("cancel")

            if mode == "CANCEL" then
                if isCancel and not isLeave then
                    foundBtn = btn
                    return
                end
            else
                if not isLeave and not isCancel then
                    if lowerTxt:find("kết nối lại") or lowerTxt:find("ket noi lai")
                       or lowerTxt:find("thử lại") or lowerTxt:find("thu lai")
                       or lowerTxt:find("reconnect") or lowerTxt:find("retry")
                       or lowerName:find("reconnect") or lowerName:find("confirm") or lowerName:find("retry") then
                        foundBtn = btn
                        return
                    end
                end
            end
        end

        if not foundBtn and mode ~= "CANCEL" and #buttons == 2 then
            local b1, b2 = buttons[1], buttons[2]
            local candidate = (b1.AbsolutePosition.X >= b2.AbsolutePosition.X) and b1 or b2
            local cTxt = getButtonCombinedLabel(candidate)
            local cName = string.lower(candidate.Name)
            if not cTxt:find("rời khỏi") and not cTxt:find("leave") and not cTxt:find("hủy") and not cTxt:find("cancel") and not cName:find("leave") then
                foundBtn = candidate
            end
        end
    end)

    return foundBtn
end

-- Sửa chuẩn tọa độ: AbsolutePosition trong Roblox luôn tính từ dưới Topbar Inset (kể cả khi IgnoreGuiInset = true),
-- nên khi chuyển sang tọa độ cửa sổ cho VirtualInputManager luôn phải cộng GuiService:GetGuiInset()
local function clickModalButton(btn)
    if not btn or not btn.Parent then return false end

    if firesignal then
        pcall(function() firesignal(btn.Activated) end)
        pcall(function() firesignal(btn.MouseButton1Down) end)
        pcall(function() firesignal(btn.MouseButton1Up) end)
        pcall(function() firesignal(btn.MouseButton1Click) end)
    end

    if getconnections then
        for _, sigName in ipairs({"Activated", "MouseButton1Click"}) do
            pcall(function()
                local sig = btn[sigName]
                if sig then
                    for _, conn in ipairs(getconnections(sig)) do
                        pcall(function() conn:Fire() end)
                    end
                end
            end)
        end
    end

    withOverlayTemporarilyHidden(function()
        local insetTopLeft = Vector2.zero
        pcall(function()
            local inset = GuiService:GetGuiInset()
            if typeof(inset) == "Vector2" then
                insetTopLeft = inset
            end
        end)

        local pos = btn.AbsolutePosition
        local size = btn.AbsoluteSize
        local cx = math.floor(pos.X + size.X * 0.5 + insetTopLeft.X)
        local cy = math.floor(pos.Y + size.Y * 0.5 + insetTopLeft.Y)

        if VirtualInputManager then
            VirtualInputManager:SendMouseButtonEvent(cx, cy, 0, true, game, 0)
            task.wait(0.05)
            VirtualInputManager:SendMouseButtonEvent(cx, cy, 0, false, game, 0)

            pcall(function()
                VirtualInputManager:SendTouchEvent(99, 0, cx, cy)
                task.wait(0.05)
                VirtualInputManager:SendTouchEvent(99, 2, cx, cy)
            end)
        end

        pcall(function()
            VirtualUser:CaptureController()
            VirtualUser:ClickButton1(Vector2.new(cx, cy))
        end)
    end)

    pcall(function()
        GuiService.SelectedObject = btn
        if VirtualInputManager then
            VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.Return, false, game)
            task.wait(0.04)
            VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.Return, false, game)
        end
        GuiService.SelectedObject = nil
    end)

    return true
end

-- ============================================================
--  BỘ CANH LỖI SỚM TRONG LÚC ĐANG TẢI GAME (FIX KẸT LỖI 2 KHI VÀO)
-- ============================================================
task.spawn(function()
    while earlyWatcherActive and isScriptActive and not earlyBlockedBy273 do
        task.wait(1.0)
        if not earlyWatcherActive or not isScriptActive then break end

        if game.PlaceId == 0 or game.PlaceId == TARGET_PLACE_ID then
            local errCode, combinedText, promptVisible, promptFrame = readCurrentErrorPromptInfo()
            if promptVisible then
                task.wait(0.5)
                errCode, combinedText, promptVisible, promptFrame = readCurrentErrorPromptInfo()
                if promptVisible then
                    if isOtherDeviceLoginError(errCode, combinedText) then
                        earlyBlockedBy273 = true
                        return
                    end

                    setupAutoExecuteOnTeleport(false)

                    local retryBtn = findModalButton(promptFrame, "RETRY")
                    if retryBtn then
                        clickModalButton(retryBtn)
                        task.wait(3.5)
                    end

                    local checkCode, checkText, stillVisible = readCurrentErrorPromptInfo()
                    if stillVisible and not isOtherDeviceLoginError(checkCode, checkText) then
                        pcall(function() GuiService:ClearError() end)
                        local plrs = game:GetService("Players")
                        local lp = plrs and plrs.LocalPlayer
                        pcall(function()
                            if lp then
                                TeleportService:Teleport(TARGET_PLACE_ID, lp)
                            else
                                TeleportService:Teleport(TARGET_PLACE_ID)
                            end
                        end)
                        task.wait(4.5)
                    end
                end
            end
        end
    end
end)

repeat task.wait(0.1) until game:IsLoaded() or not isScriptActive
if not isScriptActive then return end

do
    local waitPlaceStart = tick()
    while game.PlaceId == 0 and (tick() - waitPlaceStart) < 15 and isScriptActive do
        task.wait(0.2)
    end
end

if not isScriptActive or game.PlaceId ~= TARGET_PLACE_ID then
    earlyWatcherActive = false
    return
end

repeat task.wait(0.1) until game:GetService("Players").LocalPlayer or not isScriptActive
if not isScriptActive then return end

-- Services chính
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer

-- Đợi UserId tải xong (tối đa 10s) để định danh tuyệt đối tách biệt từng acc
do
    local waitUidStart = tick()
    while (not LocalPlayer.UserId or LocalPlayer.UserId == 0) and (tick() - waitUidStart) < 10 and isScriptActive do
        task.wait(0.1)
    end
end

earlyWatcherActive = false
if not isScriptActive then return end

local function getSafeUiParent()
    if gethui then
        local ok, res = pcall(gethui)
        if ok and res then return res end
    end
    local okCore, _ = pcall(function() return CoreGui.Name end)
    if okCore then return CoreGui end
    return LocalPlayer:WaitForChild("PlayerGui")
end

-- ============================================================
--  LƯU TRỮ TÁCH BIỆT TỪNG ACC + FILE MODE RIÊNG (KHÔNG BỊ VỀ TIỀN)
-- ============================================================
local DATA_FOLDER = "KurayamiHub_Accounts"
local VISITED_EXPIRE_TIME = 300      -- 5 phút blacklist server
local SESSION_IDLE_RESET_TIME = 7200 -- Tự reset bộ đếm phiên mới nếu acc nghỉ treo > 2 tiếng (KHÔNG reset chế độ đang chọn)
local OTHER_TAB_ACTIVE_WINDOW = 180  -- Nhận diện server mà tab acc khác đang treo trong 3 phút gần nhất

local ACCOUNT_KEY = (LocalPlayer.UserId and LocalPlayer.UserId ~= 0)
    and ("uid_" .. tostring(LocalPlayer.UserId))
    or ("name_" .. tostring(LocalPlayer.Name):gsub("[^%w_%-]", "_"))

local LEGACY_KEY = (LocalPlayer.UserId and LocalPlayer.UserId ~= 0)
    and tostring(LocalPlayer.UserId)
    or tostring(LocalPlayer.Name):gsub("[^%w_%-]", "_")

local function isValidFarmMode(m)
    return m == "MONEY" or m == "EXP" or m == "SNOW"
end

-- Tự kiểm tra xem Executor có ghi được vào thư mục con không; nếu không tự chuyển sang file phẳng gốc (fix lỗi Android)
local function resolveAccountStoragePaths()
    local folderStats = DATA_FOLDER .. "/kh_stats_" .. ACCOUNT_KEY .. ".json"
    local folderMode = DATA_FOLDER .. "/kh_mode_" .. ACCOUNT_KEY .. ".txt"
    local flatStats = "kh_stats_" .. ACCOUNT_KEY .. ".json"
    local flatMode = "kh_mode_" .. ACCOUNT_KEY .. ".txt"

    if isfolder and makefolder and writefile and readfile then
        pcall(function()
            if not isfolder(DATA_FOLDER) then
                makefolder(DATA_FOLDER)
            end
        end)

        local okFolder, exists = pcall(isfolder, DATA_FOLDER)
        if okFolder and exists then
            local probePath = DATA_FOLDER .. "/.probe_" .. ACCOUNT_KEY .. ".tmp"
            local okW = pcall(writefile, probePath, "ok")
            local okR, content = pcall(readfile, probePath)
            if delfile then pcall(delfile, probePath) end
            if okW and okR and content == "ok" then
                return folderStats, folderMode, true
            end
        end
    end

    return flatStats, flatMode, false
end

local STATS_FILE, MODE_FILE, USE_DATA_FOLDER = resolveAccountStoragePaths()

local function listStorageJsonFiles()
    local results = {}
    if not listfiles then return results end

    local seen = {}
    local function collectFromDir(dirArg)
        local ok, files = pcall(listfiles, dirArg)
        if ok and type(files) == "table" then
            for _, fp in ipairs(files) do
                if type(fp) == "string" and fp:sub(-5):lower() == ".json" and not seen[fp] then
                    seen[fp] = true
                    table.insert(results, fp)
                end
            end
            return true
        end
        return false
    end

    if isfolder then
        local okF, hasF = pcall(isfolder, DATA_FOLDER)
        if okF and hasF then
            collectFromDir(DATA_FOLDER)
        end
    end

    if not USE_DATA_FOLDER then
        if not collectFromDir("") then
            collectFromDir(".")
        end
    end

    return results
end

-- ============================================================
--   CẤU HÌNH DISCORD WEBHOOK & ĐỒNG BỘ MỐC 1 GIỜ THEO GIỜ VN (UTC+7)
-- ============================================================
local DEFAULT_DISCORD_WEBHOOK = "https://discord.com/api/webhooks/1422670763562893383/vyVwtWoicpI6cgto7G4S4uGF35s0QlqxwzplIQS1XIvtQ_tS5ImC2iUWtysl69HPBhbn"
local VN_UTC_OFFSET = 7 * 3600

local WEBHOOK_CONFIG_FILE = USE_DATA_FOLDER
    and (DATA_FOLDER .. "/kh_webhook_config.json")
    or "kh_webhook_config.json"

local function getVietnamClockInfo(utcEpoch)
    local nowUtc = utcEpoch or os.time()
    local vnUnix = nowUtc + VN_UTC_OFFSET
    local vnDate = os.date("!*t", vnUnix)
    local hourSlot = math.floor(vnUnix / 3600)
    local secsIntoHour = vnUnix % 3600
    local secsToNextHour = 3600 - secsIntoHour
    local nextVnDate = os.date("!*t", (hourSlot + 1) * 3600)

    return {
        nowUtc = nowUtc,
        vnUnix = vnUnix,
        date = vnDate,
        hourSlot = hourSlot,
        secsIntoHour = secsIntoHour,
        secsToNextHour = secsToNextHour,
        nextHourLabel = string.format("%02d:00", nextVnDate.hour),
        milestoneLabel = string.format("%02d:00 • %02d/%02d/%04d (Giờ VN)", vnDate.hour, vnDate.day, vnDate.month, vnDate.year),
        exactTimeLabel = string.format("%02d:%02d:%02d • %02d/%02d/%04d (Giờ VN)", vnDate.hour, vnDate.min, vnDate.sec, vnDate.day, vnDate.month, vnDate.year),
    }
end

local webhookConfig = {
    enabled = true,
    combine = true, -- Mặc định BẬT gộp chung tất cả acc dùng chung 1 link Webhook
    url = DEFAULT_DISCORD_WEBHOOK
}

local function normalizeWebhookUrl(url)
    if type(url) ~= "string" then return "" end
    local trimmed = url:gsub("^%s+", ""):gsub("%s+$", ""):gsub("/+$", "")
    trimmed = trimmed:gsub("^https://[%w%.%-]*discordapp%.com/", "https://discord.com/")
    return trimmed
end

local function isValidWebhookUrl(url)
    local trimmed = normalizeWebhookUrl(url)
    return trimmed:match("^https://[%w%.%-]*discord[app]*%.com/api/webhooks/%d+/[%w%-%_]+") ~= nil
end

local function getWebhookHashKey(url)
    local norm = normalizeWebhookUrl(url)
    local whId = norm:match("/webhooks/(%d+)/") or "0"
    local hash = 5381
    for i = 1, #norm do
        hash = (hash * 33 + string.byte(norm, i)) % 9999991
    end
    return "wh_" .. whId .. "_" .. tostring(hash)
end

local function getWebhookLockPath(url)
    local key = getWebhookHashKey(url)
    if USE_DATA_FOLDER then
        return DATA_FOLDER .. "/kh_whlock_" .. key .. ".json"
    end
    return "kh_whlock_" .. key .. ".json"
end

local function readWebhookHourLock(url)
    if not (isfile and readfile) then return nil end
    local key = getWebhookHashKey(url)
    local candidates = {
        getWebhookLockPath(url),
        DATA_FOLDER .. "/kh_whlock_" .. key .. ".json",
        "kh_whlock_" .. key .. ".json",
    }
    for _, path in ipairs(candidates) do
        local okEx, exists = pcall(isfile, path)
        if okEx and exists then
            local result = nil
            pcall(function()
                local raw = readfile(path)
                if type(raw) == "string" and #raw > 2 then
                    local dec = HttpService:JSONDecode(raw)
                    if type(dec) == "table" then
                        result = dec
                    end
                end
            end)
            if result then return result end
        end
    end
    return nil
end

local function writeWebhookHourLock(url, lockData)
    if not writefile then return end
    pcall(function()
        local payload = HttpService:JSONEncode(lockData)
        local okW = pcall(writefile, getWebhookLockPath(url), payload)
        if not okW then
            pcall(writefile, "kh_whlock_" .. getWebhookHashKey(url) .. ".json", payload)
        end
    end)
end

local function loadWebhookConfig()
    if not (isfile and readfile) then return end
    local candidates = {
        WEBHOOK_CONFIG_FILE,
        DATA_FOLDER .. "/kh_webhook_config.json",
        "kh_webhook_config.json",
    }
    for _, path in ipairs(candidates) do
        local okEx, exists = pcall(isfile, path)
        if okEx and exists then
            local loaded = false
            pcall(function()
                local raw = readfile(path)
                if type(raw) ~= "string" or #raw < 2 then return end
                local dec = HttpService:JSONDecode(raw)
                if type(dec) == "table" then
                    if type(dec.enabled) == "boolean" then
                        webhookConfig.enabled = dec.enabled
                    end
                    if type(dec.combine) == "boolean" then
                        webhookConfig.combine = dec.combine
                    end
                    if type(dec.url) == "string" and isValidWebhookUrl(dec.url) then
                        webhookConfig.url = normalizeWebhookUrl(dec.url)
                    end
                    loaded = true
                end
            end)
            if loaded then break end
        end
    end
end

local function saveWebhookConfig()
    if not writefile then return end
    pcall(function()
        local payload = HttpService:JSONEncode({
            enabled = webhookConfig.enabled,
            combine = webhookConfig.combine,
            url = normalizeWebhookUrl(webhookConfig.url)
        })
        local okW = pcall(writefile, WEBHOOK_CONFIG_FILE, payload)
        if not okW then
            pcall(writefile, "kh_webhook_config.json", payload)
        end
    end)
end

loadWebhookConfig()

local lastPersistedMode = nil

local function saveAccountModeOnly(mode, forceWrite)
    if not writefile or not isValidFarmMode(mode) then return end
    if not forceWrite and lastPersistedMode == mode then return end
    local ok = pcall(writefile, MODE_FILE, mode)
    if not ok then
        ok = pcall(writefile, "kh_mode_" .. ACCOUNT_KEY .. ".txt", mode)
    end
    if ok then
        lastPersistedMode = mode
    end
end

local function loadSavedAccountMode()
    if not (isfile and readfile) then return nil end
    local candidates = {
        MODE_FILE,
        DATA_FOLDER .. "/kh_mode_" .. ACCOUNT_KEY .. ".txt",
        "kh_mode_" .. ACCOUNT_KEY .. ".txt",
    }
    for _, path in ipairs(candidates) do
        local okEx, exists = pcall(isfile, path)
        if okEx and exists then
            local okR, content = pcall(readfile, path)
            if okR and type(content) == "string" then
                local clean = content:gsub("%s+", "")
                if isValidFarmMode(clean) then
                    lastPersistedMode = clean
                    return clean
                end
            end
        end
    end
    return nil
end

local sessionData = {
    userId = LocalPlayer.UserId,
    username = LocalPlayer.Name,
    startTime = os.time(),
    lastSavedTime = os.time(),
    farmMode = "MONEY", -- "MONEY", "EXP", hoặc "SNOW"
    accumulatedEarned = 0,
    accumulatedExp = 0,
    accumulatedLevels = 0,
    accumulatedSnow = 0,
    lastSentWebhookHour = 0,
    visitedServers = {}
}

-- Nạp file thống kê của RIÊNG acc này (kiểm tra cả đường dẫn mới và cũ)
do
    local savedModeFromFile = loadSavedAccountMode()
    local statsCandidates = {
        STATS_FILE,
        DATA_FOLDER .. "/kh_stats_" .. ACCOUNT_KEY .. ".json",
        "kh_stats_" .. ACCOUNT_KEY .. ".json",
        DATA_FOLDER .. "/cdvn_" .. LEGACY_KEY .. ".json",
        "cdvn_stats_" .. LEGACY_KEY .. ".json",
    }

    if isfile and readfile then
        for _, path in ipairs(statsCandidates) do
            local okEx, exists = pcall(isfile, path)
            if okEx and exists then
                local loaded = false
                pcall(function()
                    local raw = readfile(path)
                    if type(raw) ~= "string" or #raw < 2 then return end
                    local decoded = HttpService:JSONDecode(raw)
                    if decoded and type(decoded) == "table" then
                        local savedUid = decoded.userId
                        if savedUid == nil or tostring(savedUid) == tostring(LocalPlayer.UserId) then
                            if isValidFarmMode(decoded.farmMode) then
                                sessionData.farmMode = decoded.farmMode
                            end

                            local now = os.time()
                            local lastSaved = tonumber(decoded.lastSavedTime) or tonumber(decoded.startTime) or now

                            if (now - lastSaved) <= SESSION_IDLE_RESET_TIME then
                                sessionData.startTime = tonumber(decoded.startTime) or now
                                sessionData.accumulatedEarned = tonumber(decoded.accumulatedEarned) or 0
                                sessionData.accumulatedExp = tonumber(decoded.accumulatedExp) or 0
                                sessionData.accumulatedLevels = tonumber(decoded.accumulatedLevels) or 0
                                sessionData.accumulatedSnow = tonumber(decoded.accumulatedSnow) or 0
                                sessionData.lastSentWebhookHour = tonumber(decoded.lastSentWebhookHour) or 0
                            else
                                sessionData.startTime = now
                                sessionData.accumulatedEarned = 0
                                sessionData.accumulatedExp = 0
                                sessionData.accumulatedLevels = 0
                                sessionData.accumulatedSnow = 0
                                sessionData.lastSentWebhookHour = 0
                            end

                            if type(decoded.visitedServers) == "table" then
                                for jobId, timestamp in pairs(decoded.visitedServers) do
                                    if type(timestamp) == "number" and (now - timestamp) < VISITED_EXPIRE_TIME then
                                        sessionData.visitedServers[jobId] = timestamp
                                    end
                                end
                            end
                            loaded = true
                        end
                    end
                end)
                if loaded then break end
            end
        end
    end

    -- Ưu tiên cao nhất: File mode riêng (không bao giờ hỏng JSON, không bị acc khác ghi đè)
    if savedModeFromFile then
        sessionData.farmMode = savedModeFromFile
    else
        saveAccountModeOnly(sessionData.farmMode, true)
    end

    -- Đồng bộ mốc giờ VN cố định: chỉ gửi bù nếu acc vừa hop xuyên qua mốc :00 trong vòng 5 phút đầu giờ
    local initVn = getVietnamClockInfo()
    local savedHour = tonumber(sessionData.lastSentWebhookHour) or 0
    if savedHour == (initVn.hourSlot - 1) and initVn.date.min <= 5 then
        sessionData.lastSentWebhookHour = savedHour
    else
        sessionData.lastSentWebhookHour = initVn.hourSlot
    end
end

if game.JobId and game.JobId ~= "" then
    sessionData.visitedServers[game.JobId] = os.time()
end

local earnedMoneyInServer = 0
local earnedExpInServer = 0
local earnedLevelsInServer = 0
local earnedSnowInServer = 0

local liveSnapshotProvider = nil

local function saveSessionStats(nextServerId)
    if not writefile then return end
    saveAccountModeOnly(sessionData.farmMode, false)
    pcall(function()
        local now = os.time()
        sessionData.lastSavedTime = now

        if game.JobId and game.JobId ~= "" then
            sessionData.visitedServers[game.JobId] = now
        end
        if nextServerId and nextServerId ~= "" then
            sessionData.visitedServers[nextServerId] = now
        end

        for jobId, timestamp in pairs(sessionData.visitedServers) do
            if type(timestamp) ~= "number" or (now - timestamp) >= VISITED_EXPIRE_TIME then
                sessionData.visitedServers[jobId] = nil
            end
        end

        local live = nil
        if liveSnapshotProvider then
            local okSnap, snap = pcall(liveSnapshotProvider)
            if okSnap and type(snap) == "table" then
                live = snap
            end
        end

        local payload = HttpService:JSONEncode({
            userId = LocalPlayer.UserId,
            username = LocalPlayer.Name,
            currentJobId = (nextServerId and nextServerId ~= "") and nextServerId or game.JobId,
            startTime = sessionData.startTime,
            lastSavedTime = now,
            farmMode = sessionData.farmMode,
            accumulatedEarned = sessionData.accumulatedEarned + math.max(0, earnedMoneyInServer),
            accumulatedExp = sessionData.accumulatedExp + math.max(0, earnedExpInServer),
            accumulatedLevels = sessionData.accumulatedLevels + math.max(0, earnedLevelsInServer),
            accumulatedSnow = sessionData.accumulatedSnow + math.max(0, earnedSnowInServer),
            lastSentWebhookHour = sessionData.lastSentWebhookHour,
            currentMoney = live and live.currentMoney or 0,
            currentSnow = live and live.currentSnow or nil,
            currentExp = live and live.currentExp or nil,
            currentLevel = live and live.currentLevel or nil,
            currentMaxExp = live and live.currentMaxExp or nil,
            statusText = live and live.statusText or "Đang treo...",
            playerCount = live and live.playerCount or #Players:GetPlayers(),
            maxPlayers = live and live.maxPlayers or (Players.MaxPlayers or 0),
            webhookUrl = normalizeWebhookUrl(webhookConfig.url),
            webhookEnabled = webhookConfig.enabled,
            webhookCombine = webhookConfig.combine,
            visitedServers = sessionData.visitedServers
        })

        if payload and #payload > 2 then
            local okW = pcall(writefile, STATS_FILE, payload)
            if not okW then
                pcall(writefile, "kh_stats_" .. ACCOUNT_KEY .. ".json", payload)
            end
        end
    end)
end

-- Chỉ ĐỌC file của các tab acc khác trên cùng máy để né hop trùng server (tuyệt đối không ghi vào file acc khác)
local function getOtherTabsActiveServers()
    local occupiedByAlts = {}
    if not readfile then
        return occupiedByAlts
    end

    local now = os.time()
    local myUid = tostring(LocalPlayer.UserId)

    for _, filePath in ipairs(listStorageJsonFiles()) do
        local lowerPath = string.lower(filePath)
        if lowerPath:find("kh_stats_") or lowerPath:find("cdvn_") then
            local okRead, content = pcall(readfile, filePath)
            if okRead and type(content) == "string" and #content > 2 then
                local okDec, decoded = pcall(function()
                    return HttpService:JSONDecode(content)
                end)
                if okDec and type(decoded) == "table" then
                    local otherUid = tostring(decoded.userId or "")
                    local lastSaved = tonumber(decoded.lastSavedTime) or 0
                    local activeJob = decoded.currentJobId
                    if otherUid ~= "" and otherUid ~= myUid
                       and type(activeJob) == "string" and activeJob ~= ""
                       and (now - lastSaved) < OTHER_TAB_ACTIVE_WINDOW then
                        occupiedByAlts[activeJob] = true
                    end
                end
            end
        end
    end

    return occupiedByAlts
end

saveSessionStats()

-- ============================================================
--  CACHE SERVER CHUNG & BLACKLIST CHUNG 5 PHÚT CHO MULTI-ACC
-- ============================================================
local SharedHop = (function()
    local SHARED_BL_EXPIRE = 300   -- 5 phút: 1 acc check/vào rồi thì các acc khác bỏ qua 5p
    local SERVER_ENTRY_TTL = 150   -- Mỗi server trong cache tự hết hạn sau 2.5p (< 5p blacklist) để không bao giờ kẹt server chết
    local CACHE_FRESH_TTL = 75     -- Cache danh sách server dùng chung 75 giây (giảm 90% gọi API -> chống 429)
    local CACHE_STALE_TTL = 180    -- Nếu dính 429 vẫn dùng tiếp server còn hạn trong cache tối đa 3 phút
    local FETCH_LOCK_TTL = 5       -- Chỉ 1 tab gọi API tại 1 thời điểm

    local function pathFor(name)
        if USE_DATA_FOLDER then
            return DATA_FOLDER .. "/" .. name
        end
        return name
    end

    local BL_FILE = pathFor("kh_shared_blacklist.json")
    local CACHE_FILE = pathFor("kh_server_cache.json")
    local LOCK_FILE = pathFor("kh_server_fetch_lock.json")

    local function readJsonFile(primaryPath, fallbackName)
        if not (isfile and readfile) then return nil end
        local paths = { primaryPath, DATA_FOLDER .. "/" .. fallbackName, fallbackName }
        for _, p in ipairs(paths) do
            local okEx, exists = pcall(isfile, p)
            if okEx and exists then
                local out = nil
                pcall(function()
                    local raw = readfile(p)
                    if type(raw) == "string" and #raw >= 2 then
                        local dec = HttpService:JSONDecode(raw)
                        if type(dec) == "table" then
                            out = dec
                        end
                    end
                end)
                if out then return out end
            end
        end
        return nil
    end

    local function writeJsonFile(primaryPath, fallbackName, tbl)
        if not writefile then return end
        pcall(function()
            local enc = HttpService:JSONEncode(tbl)
            if type(enc) == "string" and #enc >= 2 then
                local okW = pcall(writefile, primaryPath, enc)
                if not okW then
                    pcall(writefile, fallbackName, enc)
                end
            end
        end)
    end

    local function readSharedBlacklist()
        local now = os.time()
        local clean = {}
        local raw = readJsonFile(BL_FILE, "kh_shared_blacklist.json")
        if type(raw) == "table" then
            for jobId, ts in pairs(raw) do
                if type(jobId) == "string" and type(ts) == "number" and (now - ts) < SHARED_BL_EXPIRE then
                    clean[jobId] = ts
                end
            end
        end
        return clean
    end

    local function markBlacklisted(jobId)
        if type(jobId) ~= "string" or jobId == "" then return end
        local now = os.time()
        sessionData.visitedServers[jobId] = now
        local bl = readSharedBlacklist()
        bl[jobId] = now
        writeJsonFile(BL_FILE, "kh_shared_blacklist.json", bl)
    end

    local function readCache()
        local raw = readJsonFile(CACHE_FILE, "kh_server_cache.json")
        if type(raw) == "table" and type(raw.servers) == "table" then
            return raw
        end
        return { updatedAt = 0, cursor = "", sortOrder = "Asc", servers = {} }
    end

    local function writeCache(cacheTbl)
        writeJsonFile(CACHE_FILE, "kh_server_cache.json", cacheTbl)
    end

    local function readLock()
        local raw = readJsonFile(LOCK_FILE, "kh_server_fetch_lock.json")
        if type(raw) == "table" then return raw end
        return { fetchingAt = 0, ownerUid = "", rateLimitedUntil = 0 }
    end

    local function writeLock(lockTbl)
        writeJsonFile(LOCK_FILE, "kh_server_fetch_lock.json", lockTbl)
    end

    local function filterCandidates(servers, excludeJobId, sharedBl, otherTabs, fallbackUpdatedAt)
        local now = os.time()
        local preferred = {}
        local fallback = {}
        for _, srv in ipairs(servers) do
            if type(srv) == "table" then
                local sid = srv.id
                local playing = tonumber(srv.playing or srv.p) or 0
                local maxP = tonumber(srv.maxPlayers or srv.m) or 0
                local entryTs = tonumber(srv.t) or tonumber(fallbackUpdatedAt) or 0
                if type(sid) == "string" and sid ~= "" and sid ~= excludeJobId then
                    if (now - entryTs) <= SERVER_ENTRY_TTL and playing > 0 and playing < (maxP - 1) then
                        if not sharedBl[sid] and not sessionData.visitedServers[sid] then
                            local entry = { id = sid, playing = playing, maxPlayers = maxP }
                            if otherTabs[sid] then
                                table.insert(fallback, entry)
                            else
                                table.insert(preferred, entry)
                            end
                        end
                    end
                end
            end
        end
        return (#preferred > 0) and preferred or fallback
    end

    local function fetchPageFromApi(cursor, sortOrder)
        local httpReq = getRequestFunction()
        local orderStr = (sortOrder == "Desc") and "Desc" or "Asc"
        local apiUrl = string.format(
            "https://games.roblox.com/v1/games/%s/servers/Public?sortOrder=%s&excludeFullGames=true&limit=100%s",
            tostring(TARGET_PLACE_ID),
            orderStr,
            (cursor and cursor ~= "") and ("&cursor=" .. cursor) or ""
        )

        if httpReq then
            local ok, response = pcall(function()
                return httpReq({ Url = apiUrl, Method = "GET" })
            end)
            if not ok or type(response) ~= "table" then
                return "OFFLINE", nil, nil
            end
            local statusCode = tonumber(response.StatusCode) or 0
            if statusCode == 429 then
                return "RATELIMIT", nil, nil
            elseif statusCode >= 200 and statusCode < 300 and type(response.Body) == "string" and #response.Body > 2 then
                local okDec, data = pcall(function() return HttpService:JSONDecode(response.Body) end)
                if okDec and type(data) == "table" and type(data.data) == "table" then
                    return "OK", data.data, data.nextPageCursor
                end
                return "ONLINE_NO_DATA", nil, nil
            elseif statusCode > 0 then
                return "ONLINE_NO_DATA", nil, nil
            end
            return "OFFLINE", nil, nil
        else
            local ok, res = pcall(function()
                return game:HttpGet(apiUrl)
            end)
            if not ok then
                local errStr = string.lower(tostring(res or ""))
                if errStr:find("429") or errStr:find("toomanyrequests") or errStr:find("too many") then
                    return "RATELIMIT", nil, nil
                end
                return "OFFLINE", nil, nil
            end
            if type(res) ~= "string" then
                return "OFFLINE", nil, nil
            end
            local okDec, data = pcall(function() return HttpService:JSONDecode(res) end)
            if okDec and type(data) == "table" and type(data.data) == "table" then
                return "OK", data.data, data.nextPageCursor
            end
            return "ONLINE_NO_DATA", nil, nil
        end
    end

    local function mergeIntoCache(cacheTbl, apiServers, nextCursor, sortOrder)
        local byId = {}
        local now = os.time()
        local fallbackTs = tonumber(cacheTbl.updatedAt) or 0

        -- Chỉ giữ lại các server cũ có dấu thời gian riêng còn hạn (< SERVER_ENTRY_TTL) để loại bỏ hoàn toàn server ma/đã đóng
        if type(cacheTbl.servers) == "table" then
            for _, s in ipairs(cacheTbl.servers) do
                if type(s) == "table" and type(s.id) == "string" then
                    local entryTs = tonumber(s.t) or fallbackTs
                    if (now - entryTs) < SERVER_ENTRY_TTL then
                        byId[s.id] = { id = s.id, p = tonumber(s.p) or 0, m = tonumber(s.m) or 0, t = entryTs }
                    end
                end
            end
        end

        if type(apiServers) == "table" then
            for _, s in ipairs(apiServers) do
                if type(s) == "table" and type(s.id) == "string" then
                    local p = tonumber(s.playing) or 0
                    local m = tonumber(s.maxPlayers) or 0
                    if p > 0 and p < (m - 1) then
                        byId[s.id] = { id = s.id, p = p, m = m, t = now }
                    end
                end
            end
        end

        local merged = {}
        for _, v in pairs(byId) do
            table.insert(merged, v)
        end
        table.sort(merged, function(a, b)
            local pa = tonumber(a.p) or 0
            local pb = tonumber(b.p) or 0
            if pa ~= pb then
                return pa < pb
            end
            return (tonumber(a.t) or 0) > (tonumber(b.t) or 0)
        end)

        while #merged > 220 do
            table.remove(merged)
        end

        local nextOrder = sortOrder
        local savedCursor = nextCursor or ""
        if savedCursor == "" then
            nextOrder = (sortOrder == "Asc") and "Desc" or "Asc"
        end

        local updated = {
            updatedAt = now,
            cursor = savedCursor,
            sortOrder = nextOrder,
            servers = merged
        }
        writeCache(updated)
        return updated
    end

    local function getCandidatesFast(excludeJobId)
        local now = os.time()
        local sharedBl = readSharedBlacklist()
        local otherTabs = getOtherTabsActiveServers()
        local cacheTbl = readCache()
        local cacheUpdatedAt = tonumber(cacheTbl.updatedAt) or 0
        local cacheAge = now - cacheUpdatedAt

        if cacheAge <= CACHE_FRESH_TTL and #cacheTbl.servers > 0 then
            local cands = filterCandidates(cacheTbl.servers, excludeJobId, sharedBl, otherTabs, cacheUpdatedAt)
            if #cands > 0 then
                return "CACHE_OK", cands
            end
        end

        local lockTbl = readLock()
        local rlUntil = tonumber(lockTbl.rateLimitedUntil) or 0
        if now < rlUntil then
            if cacheAge <= CACHE_STALE_TTL and #cacheTbl.servers > 0 then
                local staleCands = filterCandidates(cacheTbl.servers, excludeJobId, sharedBl, otherTabs, cacheUpdatedAt)
                if #staleCands > 0 then
                    return "STALE_OK", staleCands
                end
            end
            return "RATELIMIT_COOLDOWN", {}, (rlUntil - now)
        end

        local myUid = tostring(LocalPlayer.UserId or LocalPlayer.Name)
        local fetchAge = now - (tonumber(lockTbl.fetchingAt) or 0)
        if fetchAge >= 0 and fetchAge < FETCH_LOCK_TTL and tostring(lockTbl.ownerUid or "") ~= myUid then
            local waitStart = tick()
            while (tick() - waitStart) < 3.2 and isScriptActive do
                task.wait(0.35)
                local refreshed = readCache()
                local refUpd = tonumber(refreshed.updatedAt) or 0
                if refUpd > cacheUpdatedAt then
                    sharedBl = readSharedBlacklist()
                    otherTabs = getOtherTabsActiveServers()
                    local freshCands = filterCandidates(refreshed.servers, excludeJobId, sharedBl, otherTabs, refUpd)
                    if #freshCands > 0 then
                        return "CACHE_OK", freshCands
                    end
                    cacheTbl = refreshed
                    cacheUpdatedAt = refUpd
                    break
                end
                local curLock = readLock()
                if (os.time() - (tonumber(curLock.fetchingAt) or 0)) >= FETCH_LOCK_TTL then
                    break
                end
            end
        end

        writeLock({
            fetchingAt = os.time(),
            ownerUid = myUid,
            rateLimitedUntil = 0
        })

        local useCursor = (cacheAge <= CACHE_STALE_TTL) and tostring(cacheTbl.cursor or "") or ""
        local useOrder = (cacheTbl.sortOrder == "Desc") and "Desc" or "Asc"
        local status, apiServers, nextCursor = fetchPageFromApi(useCursor, useOrder)

        if status == "RATELIMIT" then
            local cooldownSec = math.random(10, 15)
            writeLock({
                fetchingAt = 0,
                ownerUid = myUid,
                rateLimitedUntil = os.time() + cooldownSec
            })
            if cacheAge <= CACHE_STALE_TTL and #cacheTbl.servers > 0 then
                local staleCands = filterCandidates(cacheTbl.servers, excludeJobId, sharedBl, otherTabs, cacheUpdatedAt)
                if #staleCands > 0 then
                    return "STALE_OK", staleCands
                end
            end
            return "RATELIMIT", {}, cooldownSec
        elseif status == "OFFLINE" then
            writeLock({ fetchingAt = 0, ownerUid = myUid, rateLimitedUntil = 0 })
            return "OFFLINE", {}
        end

        local newCache = mergeIntoCache(cacheTbl, apiServers, nextCursor, useOrder)
        writeLock({ fetchingAt = 0, ownerUid = myUid, rateLimitedUntil = 0 })

        sharedBl = readSharedBlacklist()
        otherTabs = getOtherTabsActiveServers()
        local finalCands = filterCandidates(newCache.servers, excludeJobId, sharedBl, otherTabs, newCache.updatedAt)
        if #finalCands > 0 then
            return "API_OK", finalCands
        end

        return "EMPTY", {}
    end

    return {
        markBlacklisted = markBlacklisted,
        readSharedBlacklist = readSharedBlacklist,
        getCandidatesFast = getCandidatesFast,
        fetchPageFromApi = fetchPageFromApi,
    }
end)()

if game.JobId and game.JobId ~= "" then
    SharedHop.markBlacklisted(game.JobId)
end

-- ============================================================
--                 CẤU HÌNH GAMEPASS & TỌA ĐỘ GHẾ
-- ============================================================
local GAMEPASS_IDS = {
    1929145832,
    1928557816,
}

local SPECIAL_SEAT_LOCATIONS = {
    Vector3.new(733.5055, 21.6528, -812.1293),
}

local NORMAL_SEAT_LOCATIONS = {
    Vector3.new(531.4904, 20.7545, -448.3085),
    Vector3.new(552.5948, 21.3995, -413.0795),
    Vector3.new(562.0396, 20.9463, -386.7075),
    Vector3.new(572.0064, 21.1916, -357.3997),
    Vector3.new(789.2175, 22.1756, -403.6690),
    Vector3.new(790.6416, 22.1793, -413.7560),
    Vector3.new(1681.2629, 19.5505, -455.6648),
    Vector3.new(1723.6882, 19.1163, -389.4413),
}

local EXP_SEAT_LOCATIONS = {
    Vector3.new(1546.1399, 133.3822, -244.6700),
    Vector3.new(1561.1866, 133.3832, -244.3404),
}

-- 3 vị trí treo Bông Tuyết (Snowflake)
local SNOWFLAKE_SEAT_LOCATIONS = {
    Vector3.new(574.1534, 19.5709, -526.6310),
    Vector3.new(626.6930, 19.8943, -520.5519),
    Vector3.new(627.7075, 19.3948, -413.8668),
}

local ALL_KNOWN_SEAT_LOCATIONS = {}
do
    for _, list in ipairs({ SPECIAL_SEAT_LOCATIONS, NORMAL_SEAT_LOCATIONS, EXP_SEAT_LOCATIONS, SNOWFLAKE_SEAT_LOCATIONS }) do
        for _, pos in ipairs(list) do
            table.insert(ALL_KNOWN_SEAT_LOCATIONS, pos)
        end
    end
end

local CONFIG = {
    WAIT_BEFORE_CLICK = 5,          -- Chờ 5s tải map
    WAIT_AFTER_CLICK = 2,           -- Nhấn xong chờ thêm 2s
    MAX_WAIT_PER_SEAT = 1.65,       -- Thời gian tiêu chuẩn để bấm nút và Server phản hồi
    STREAM_EXTRA_WAIT = 1.15,       -- Bù thêm thời gian nếu ghế đang tải StreamingEnabled
    HEIGHT_OFFSET = 0.85,           -- Hạ thấp trọng tâm sát mặt ghế để nhạy Prompt
    PROMPT_SCAN_RADIUS = 18,        -- Bán kính quét nút bấm quanh ghế
    AUTO_HOP_WHEN_FULL = true,
    HOP_WAIT_PER_SERVER = 6.0,      -- Đủ thời gian bắt tay server (thoát ngay 0.15s nếu TeleportInitFailed) để không tự ngắt kết nối gây Lỗi 2
    AUTO_REJOIN_ENABLED = true,     -- Bật sẵn Auto Rejoin khi Lỗi 2 / 277 / Server Shutdown
    AUTO_REJOIN_DELAY = 3.5,        -- Chờ 3.5s (+ giãn cách từng tab) trước khi rejoin
    AUTO_REJOIN_RETRY_INTERVAL = 5, -- Thử lại mỗi 5s nếu chưa vào lại được
    DEFAULT_BLACK_SCREEN = true,    -- Mặc định mở sẵn màn hình đen khi chạy script
    LIVE_AUTO_UPDATE = true,        -- Tự động cập nhật nóng từ Gist không cần Rejoin
    LIVE_UPDATE_CHECK_SEC = 30,     -- Chu kỳ kiểm tra bản mới chung cho cả máy (giây)
}

-- ============================================================
--     GIAO DIỆN BẢNG ĐEN (TỰ CO GIÃN VỪA CỬA SỔ CHIA MÀN HÌNH)
-- ============================================================
local function buildHubUI()
    local uiContainer = getSafeUiParent()
    for _, oldParent in ipairs({uiContainer, LocalPlayer:FindFirstChild("PlayerGui")}) do
        if oldParent and oldParent:FindFirstChild("KurayamiHub_Overlay") then
            pcall(function() oldParent:FindFirstChild("KurayamiHub_Overlay"):Destroy() end)
        end
    end

    local screenGui = Instance.new("ScreenGui")
    screenGui.Name = "KurayamiHub_Overlay"
    screenGui.ResetOnSpawn = false
    screenGui.IgnoreGuiInset = true
    screenGui.DisplayOrder = 999999
    screenGui.Enabled = true
    screenGui.Parent = uiContainer
    activeOverlayGui = screenGui

    local bgImage = Instance.new("ImageLabel")
    bgImage.Name = "FullScreenBackground"
    bgImage.Size = UDim2.new(1, 0, 1, 0)
    bgImage.BackgroundColor3 = Color3.fromRGB(8, 6, 8)
    bgImage.BackgroundTransparency = 0
    bgImage.BorderSizePixel = 0
    bgImage.ScaleType = Enum.ScaleType.Crop
    bgImage.ZIndex = 1
    bgImage.Active = false
    bgImage.Visible = true
    bgImage.Parent = screenGui

    local DECAL_ASSET_ID = "102525023865295"
    local BACKUP_IMAGE_ID = "87080220607047"

    bgImage.Image = string.format("rbxthumb://type=Asset&id=%s&w=768&h=432", DECAL_ASSET_ID)
    task.spawn(function()
        local resolvedTexture = nil
        pcall(function()
            if game.GetObjects then
                local objects = game:GetObjects("rbxassetid://" .. DECAL_ASSET_ID)
                if type(objects) == "table" then
                    if objects[1] and objects[1]:IsA("Decal") and objects[1].Texture ~= "" then
                        resolvedTexture = objects[1].Texture
                    end
                    for _, obj in ipairs(objects) do
                        pcall(function() obj:Destroy() end)
                    end
                end
            end
        end)
        if resolvedTexture and bgImage.Parent then
            bgImage.Image = resolvedTexture
            return
        end
        task.wait(1.5)
        if isScriptActive and bgImage.Parent and not bgImage.IsLoaded then
            bgImage.Image = "rbxassetid://" .. BACKUP_IMAGE_ID
        end
    end)

    local darkOverlay = Instance.new("Frame")
    darkOverlay.Name = "DarkRedOverlay"
    darkOverlay.Size = UDim2.new(1, 0, 1, 0)
    darkOverlay.BackgroundColor3 = Color3.fromRGB(10, 4, 6)
    darkOverlay.BackgroundTransparency = 0.35
    darkOverlay.BorderSizePixel = 0
    darkOverlay.ZIndex = 2
    darkOverlay.Active = false
    darkOverlay.Visible = true
    darkOverlay.Parent = screenGui

    local centerCard = Instance.new("Frame")
    centerCard.Name = "CenterCard"
    centerCard.Size = UDim2.new(0, 365, 0, 505)
    centerCard.AnchorPoint = Vector2.new(0.5, 0.5)
    centerCard.Position = UDim2.new(0.5, 0, 0.5, 0)
    centerCard.BackgroundColor3 = Color3.fromRGB(18, 14, 16)
    centerCard.BackgroundTransparency = 0.12
    centerCard.BorderSizePixel = 0
    centerCard.ZIndex = 3
    centerCard.Active = false
    centerCard.Visible = true
    centerCard.Parent = screenGui

    local cardScale = Instance.new("UIScale")
    cardScale.Scale = 1
    cardScale.Parent = centerCard

    local cardCorner = Instance.new("UICorner")
    cardCorner.CornerRadius = UDim.new(0, 16)
    cardCorner.Parent = centerCard

    local cardStroke = Instance.new("UIStroke")
    cardStroke.Thickness = 2
    cardStroke.Color = Color3.fromRGB(220, 20, 60)
    cardStroke.Parent = centerCard

    local titleLabel = Instance.new("TextLabel")
    titleLabel.Size = UDim2.new(1, 0, 0, 26)
    titleLabel.Position = UDim2.new(0, 0, 0, 12)
    titleLabel.BackgroundTransparency = 1
    titleLabel.Text = "KURAYAMI HUB"
    titleLabel.TextColor3 = Color3.fromRGB(255, 45, 45)
    titleLabel.TextSize = 21
    titleLabel.Font = Enum.Font.GothamBold
    titleLabel.ZIndex = 4
    titleLabel.Parent = centerCard

    local updateNowBtn = Instance.new("TextButton")
    updateNowBtn.Name = "UpdateNowButton"
    updateNowBtn.Size = UDim2.new(0, 56, 0, 22)
    updateNowBtn.Position = UDim2.new(0, 16, 0, 14)
    updateNowBtn.BackgroundColor3 = Color3.fromRGB(24, 34, 48)
    updateNowBtn.Text = "UPD"
    updateNowBtn.TextColor3 = Color3.fromRGB(130, 225, 255)
    updateNowBtn.TextSize = 10
    updateNowBtn.Font = Enum.Font.GothamBold
    updateNowBtn.ZIndex = 8
    updateNowBtn.Parent = centerCard

    local unbCorner = Instance.new("UICorner")
    unbCorner.CornerRadius = UDim.new(0, 7)
    unbCorner.Parent = updateNowBtn

    local unbStroke = Instance.new("UIStroke")
    unbStroke.Thickness = 1.1
    unbStroke.Color = Color3.fromRGB(85, 175, 235)
    unbStroke.Parent = updateNowBtn

    local webhookOpenBtn = Instance.new("TextButton")
    webhookOpenBtn.Name = "WebhookButton"
    webhookOpenBtn.Size = UDim2.new(0, 66, 0, 22)
    webhookOpenBtn.Position = UDim2.new(1, -82, 0, 14)
    webhookOpenBtn.BackgroundColor3 = Color3.fromRGB(32, 22, 48)
    webhookOpenBtn.Text = webhookConfig.enabled and "WH: BẬT" or "WH: TẮT"
    webhookOpenBtn.TextColor3 = webhookConfig.enabled and Color3.fromRGB(130, 235, 165) or Color3.fromRGB(220, 150, 155)
    webhookOpenBtn.TextSize = 10
    webhookOpenBtn.Font = Enum.Font.GothamBold
    webhookOpenBtn.ZIndex = 8
    webhookOpenBtn.Parent = centerCard

    local whoCorner = Instance.new("UICorner")
    whoCorner.CornerRadius = UDim.new(0, 7)
    whoCorner.Parent = webhookOpenBtn

    local whoStroke = Instance.new("UIStroke")
    whoStroke.Thickness = 1.1
    whoStroke.Color = webhookConfig.enabled and Color3.fromRGB(95, 185, 130) or Color3.fromRGB(150, 50, 65)
    whoStroke.Parent = webhookOpenBtn

    local subTitle = Instance.new("TextLabel")
    subTitle.Size = UDim2.new(1, -24, 0, 16)
    subTitle.Position = UDim2.new(0, 12, 0, 38)
    subTitle.BackgroundTransparency = 1
    subTitle.Text = "CDVN • Acc: " .. tostring(LocalPlayer.Name)
    subTitle.TextColor3 = Color3.fromRGB(180, 150, 155)
    subTitle.TextSize = 11
    subTitle.Font = Enum.Font.Gotham
    subTitle.TextTruncate = Enum.TextTruncate.AtEnd
    subTitle.ZIndex = 4
    subTitle.Parent = centerCard

    -- Bảng cài đặt Discord Webhook tích hợp gọn trong CenterCard
    local webhookPanel = Instance.new("Frame")
    webhookPanel.Name = "WebhookPanel"
    webhookPanel.Size = UDim2.new(1, -28, 0, 386)
    webhookPanel.Position = UDim2.new(0, 14, 0, 58)
    webhookPanel.BackgroundColor3 = Color3.fromRGB(16, 12, 16)
    webhookPanel.BackgroundTransparency = 0.03
    webhookPanel.BorderSizePixel = 0
    webhookPanel.Visible = false
    webhookPanel.ZIndex = 12
    webhookPanel.Active = true
    webhookPanel.Parent = centerCard

    local whpCorner = Instance.new("UICorner")
    whpCorner.CornerRadius = UDim.new(0, 12)
    whpCorner.Parent = webhookPanel

    local whpStroke = Instance.new("UIStroke")
    whpStroke.Thickness = 1.5
    whpStroke.Color = Color3.fromRGB(220, 20, 60)
    whpStroke.Parent = webhookPanel

    local whTitle = Instance.new("TextLabel")
    whTitle.Size = UDim2.new(1, -20, 0, 24)
    whTitle.Position = UDim2.new(0, 10, 0, 10)
    whTitle.BackgroundTransparency = 1
    whTitle.Text = "CÀI ĐẶT DISCORD WEBHOOK (1H • GIỜ VN)"
    whTitle.TextColor3 = Color3.fromRGB(255, 75, 95)
    whTitle.TextSize = 12
    whTitle.Font = Enum.Font.GothamBold
    whTitle.TextXAlignment = Enum.TextXAlignment.Left
    whTitle.ZIndex = 13
    whTitle.Parent = webhookPanel

    local whNextLabel = Instance.new("TextLabel")
    whNextLabel.Size = UDim2.new(1, -20, 0, 18)
    whNextLabel.Position = UDim2.new(0, 10, 0, 36)
    whNextLabel.BackgroundTransparency = 1
    whNextLabel.Text = "Mốc gửi tiếp theo: Đang đồng bộ giờ VN..."
    whNextLabel.TextColor3 = Color3.fromRGB(130, 225, 255)
    whNextLabel.TextSize = 11
    whNextLabel.Font = Enum.Font.GothamMedium
    whNextLabel.TextXAlignment = Enum.TextXAlignment.Left
    whNextLabel.ZIndex = 13
    whNextLabel.Parent = webhookPanel

    local whDescLabel = Instance.new("TextLabel")
    whDescLabel.Size = UDim2.new(1, -20, 0, 26)
    whDescLabel.Position = UDim2.new(0, 10, 0, 56)
    whDescLabel.BackgroundTransparency = 1
    whDescLabel.Text = "Mọi tab/acc gửi chung mốc :00 giờ VN (UTC+7). Bật Gộp Chung để gom tất cả acc vào 1 tin nhắn:"
    whDescLabel.TextColor3 = Color3.fromRGB(190, 165, 170)
    whDescLabel.TextSize = 10
    whDescLabel.Font = Enum.Font.Gotham
    whDescLabel.TextWrapped = true
    whDescLabel.TextXAlignment = Enum.TextXAlignment.Left
    whDescLabel.TextYAlignment = Enum.TextYAlignment.Top
    whDescLabel.ZIndex = 13
    whDescLabel.Parent = webhookPanel

    local whUrlBox = Instance.new("TextBox")
    whUrlBox.Name = "WebhookUrlInput"
    whUrlBox.Size = UDim2.new(1, -20, 0, 72)
    whUrlBox.Position = UDim2.new(0, 10, 0, 88)
    whUrlBox.BackgroundColor3 = Color3.fromRGB(10, 8, 12)
    whUrlBox.BorderSizePixel = 0
    whUrlBox.Text = webhookConfig.url
    whUrlBox.PlaceholderText = "https://discord.com/api/webhooks/..."
    whUrlBox.PlaceholderColor3 = Color3.fromRGB(120, 100, 105)
    whUrlBox.TextColor3 = Color3.fromRGB(240, 235, 240)
    whUrlBox.TextSize = 10
    whUrlBox.Font = Enum.Font.Code
    whUrlBox.TextWrapped = true
    whUrlBox.MultiLine = true
    whUrlBox.ClearTextOnFocus = false
    whUrlBox.TextXAlignment = Enum.TextXAlignment.Left
    whUrlBox.TextYAlignment = Enum.TextYAlignment.Top
    whUrlBox.ZIndex = 13
    whUrlBox.Parent = webhookPanel

    local whBoxCorner = Instance.new("UICorner")
    whBoxCorner.CornerRadius = UDim.new(0, 8)
    whBoxCorner.Parent = whUrlBox

    local whBoxStroke = Instance.new("UIStroke")
    whBoxStroke.Thickness = 1
    whBoxStroke.Color = Color3.fromRGB(120, 35, 55)
    whBoxStroke.Parent = whUrlBox

    local whBoxPad = Instance.new("UIPadding")
    whBoxPad.PaddingTop = UDim.new(0, 6)
    whBoxPad.PaddingBottom = UDim.new(0, 6)
    whBoxPad.PaddingLeft = UDim.new(0, 8)
    whBoxPad.PaddingRight = UDim.new(0, 8)
    whBoxPad.Parent = whUrlBox

    local whFeedbackLabel = Instance.new("TextLabel")
    whFeedbackLabel.Size = UDim2.new(1, -20, 0, 20)
    whFeedbackLabel.Position = UDim2.new(0, 10, 0, 166)
    whFeedbackLabel.BackgroundTransparency = 1
    whFeedbackLabel.Text = "Trạng thái: Sẵn sàng gửi theo mốc giờ VN"
    whFeedbackLabel.TextColor3 = Color3.fromRGB(185, 215, 195)
    whFeedbackLabel.TextSize = 10
    whFeedbackLabel.Font = Enum.Font.GothamMedium
    whFeedbackLabel.TextXAlignment = Enum.TextXAlignment.Left
    whFeedbackLabel.TextTruncate = Enum.TextTruncate.AtEnd
    whFeedbackLabel.ZIndex = 13
    whFeedbackLabel.Parent = webhookPanel

    local function createWebhookBtn(text, size, pos, bgColor, textColor, strokeColor)
        local b = Instance.new("TextButton")
        b.Size = size
        b.Position = pos
        b.BackgroundColor3 = bgColor
        b.Text = text
        b.TextColor3 = textColor
        b.TextSize = 11
        b.Font = Enum.Font.GothamBold
        b.ZIndex = 13
        b.Parent = webhookPanel

        local c = Instance.new("UICorner")
        c.CornerRadius = UDim.new(0, 8)
        c.Parent = b

        local s = Instance.new("UIStroke")
        s.Thickness = 1.1
        s.Color = strokeColor or Color3.fromRGB(200, 30, 60)
        s.Parent = b

        return b, s
    end

    local whSaveBtn = createWebhookBtn(
        "Lưu Link Webhook",
        UDim2.new(0.5, -14, 0, 32),
        UDim2.new(0, 10, 0, 192),
        Color3.fromRGB(145, 22, 48),
        Color3.fromRGB(255, 255, 255),
        Color3.fromRGB(235, 50, 80)
    )

    local whDefaultBtn = createWebhookBtn(
        "Khôi Phục Mặc Định",
        UDim2.new(0.5, -14, 0, 32),
        UDim2.new(0.5, 4, 0, 192),
        Color3.fromRGB(36, 22, 28),
        Color3.fromRGB(235, 200, 205),
        Color3.fromRGB(140, 40, 60)
    )

    local whToggleBtn, whToggleStroke = createWebhookBtn(
        webhookConfig.enabled and "Tự Gửi 1H: BẬT" or "Tự Gửi 1H: TẮT",
        UDim2.new(0.5, -14, 0, 34),
        UDim2.new(0, 10, 0, 232),
        webhookConfig.enabled and Color3.fromRGB(22, 72, 46) or Color3.fromRGB(58, 22, 28),
        Color3.fromRGB(255, 255, 255),
        webhookConfig.enabled and Color3.fromRGB(80, 210, 130) or Color3.fromRGB(190, 50, 65)
    )

    local whCombineBtn, whCombineStroke = createWebhookBtn(
        webhookConfig.combine and "Gộp Chung: BẬT" or "Gộp Chung: TẮT",
        UDim2.new(0.5, -14, 0, 34),
        UDim2.new(0.5, 4, 0, 232),
        webhookConfig.combine and Color3.fromRGB(24, 62, 92) or Color3.fromRGB(48, 26, 36),
        Color3.fromRGB(255, 255, 255),
        webhookConfig.combine and Color3.fromRGB(95, 200, 255) or Color3.fromRGB(175, 70, 95)
    )

    local whTestBtn = createWebhookBtn(
        "Gửi Thử Ngay",
        UDim2.new(1, -20, 0, 34),
        UDim2.new(0, 10, 0, 274),
        Color3.fromRGB(32, 52, 92),
        Color3.fromRGB(220, 240, 255),
        Color3.fromRGB(95, 165, 255)
    )

    local whCloseBtn = createWebhookBtn(
        "Đóng Cài Đặt Webhook",
        UDim2.new(1, -20, 0, 34),
        UDim2.new(0, 10, 0, 340),
        Color3.fromRGB(32, 18, 22),
        Color3.fromRGB(245, 215, 220),
        Color3.fromRGB(180, 30, 55)
    )

    local statsContainer = Instance.new("Frame")
    statsContainer.Size = UDim2.new(1, -36, 0, 244)
    statsContainer.Position = UDim2.new(0, 18, 0, 60)
    statsContainer.BackgroundColor3 = Color3.fromRGB(12, 10, 12)
    statsContainer.BackgroundTransparency = 0.3
    statsContainer.BorderSizePixel = 0
    statsContainer.ZIndex = 4
    statsContainer.Active = false
    statsContainer.Parent = centerCard

    local statsCorner = Instance.new("UICorner")
    statsCorner.CornerRadius = UDim.new(0, 12)
    statsCorner.Parent = statsContainer

    local statsStroke = Instance.new("UIStroke")
    statsStroke.Thickness = 1
    statsStroke.Color = Color3.fromRGB(80, 25, 35)
    statsStroke.Parent = statsContainer

    local uiList = Instance.new("UIListLayout")
    uiList.Padding = UDim.new(0, 6)
    uiList.HorizontalAlignment = Enum.HorizontalAlignment.Center
    uiList.VerticalAlignment = Enum.VerticalAlignment.Center
    uiList.Parent = statsContainer

    local function createStatRow(titleText, initialValue, valueColor)
        local row = Instance.new("Frame")
        row.Size = UDim2.new(1, -16, 0, 52)
        row.BackgroundColor3 = Color3.fromRGB(25, 18, 20)
        row.BorderSizePixel = 0
        row.ZIndex = 5
        row.Active = false
        row.Parent = statsContainer

        local rowCorner = Instance.new("UICorner")
        rowCorner.CornerRadius = UDim.new(0, 8)
        rowCorner.Parent = row

        local rowStroke = Instance.new("UIStroke")
        rowStroke.Thickness = 1
        rowStroke.Color = Color3.fromRGB(65, 20, 25)
        rowStroke.Parent = row

        local tLabel = Instance.new("TextLabel")
        tLabel.Size = UDim2.new(1, -20, 0, 15)
        tLabel.Position = UDim2.new(0, 10, 0, 6)
        tLabel.BackgroundTransparency = 1
        tLabel.Text = titleText
        tLabel.TextColor3 = Color3.fromRGB(180, 150, 155)
        tLabel.TextSize = 10
        tLabel.Font = Enum.Font.GothamMedium
        tLabel.TextXAlignment = Enum.TextXAlignment.Left
        tLabel.ZIndex = 6
        tLabel.Parent = row

        local vLabel = Instance.new("TextLabel")
        vLabel.Size = UDim2.new(1, -20, 0, 20)
        vLabel.Position = UDim2.new(0, 10, 0, 24)
        vLabel.BackgroundTransparency = 1
        vLabel.Text = initialValue
        vLabel.TextColor3 = valueColor or Color3.fromRGB(255, 255, 255)
        vLabel.TextSize = 13
        vLabel.Font = Enum.Font.GothamBold
        vLabel.TextXAlignment = Enum.TextXAlignment.Left
        vLabel.ZIndex = 6
        vLabel.Parent = row

        return vLabel, tLabel
    end

    local timeValueLabel = createStatRow("THỜI GIAN ĐÃ TREO", "00:00:00", Color3.fromRGB(255, 255, 255))
    local gainedValueLabel, gainedTitleLabel = createStatRow("TIỀN ĐÃ KIẾM ĐƯỢC", "+0 VNĐ", Color3.fromRGB(255, 60, 60))
    local currentTotalValueLabel, currentTotalTitleLabel = createStatRow("TỔNG TIỀN HIỆN CÓ", "Đang nạp...", Color3.fromRGB(255, 215, 0))
    local statusValueLabel = createStatRow("TRẠNG THÁI HIỆN TẠI", "Khởi động...", Color3.fromRGB(230, 190, 195))

    local updateLogContainer = Instance.new("Frame")
    updateLogContainer.Name = "UpdateLogContainer"
    updateLogContainer.Size = UDim2.new(1, -36, 0, 128)
    updateLogContainer.Position = UDim2.new(0, 18, 0, 314)
    updateLogContainer.BackgroundColor3 = Color3.fromRGB(14, 10, 12)
    updateLogContainer.BackgroundTransparency = 0.2
    updateLogContainer.BorderSizePixel = 0
    updateLogContainer.ZIndex = 4
    updateLogContainer.Parent = centerCard

    local ulCorner = Instance.new("UICorner")
    ulCorner.CornerRadius = UDim.new(0, 10)
    ulCorner.Parent = updateLogContainer

    local ulStroke = Instance.new("UIStroke")
    ulStroke.Thickness = 1
    ulStroke.Color = Color3.fromRGB(140, 25, 45)
    ulStroke.Parent = updateLogContainer

    local ulHeader = Instance.new("TextLabel")
    ulHeader.Size = UDim2.new(1, -16, 0, 20)
    ulHeader.Position = UDim2.new(0, 10, 0, 5)
    ulHeader.BackgroundTransparency = 1
    ulHeader.Text = "CẬP NHẬT MỚI (v" .. SCRIPT_VERSION .. ")"
    ulHeader.TextColor3 = Color3.fromRGB(255, 70, 90)
    ulHeader.TextSize = 11
    ulHeader.Font = Enum.Font.GothamBold
    ulHeader.TextXAlignment = Enum.TextXAlignment.Left
    ulHeader.ZIndex = 5
    ulHeader.Parent = updateLogContainer

    local ulScroll = Instance.new("ScrollingFrame")
    ulScroll.Size = UDim2.new(1, -16, 1, -30)
    ulScroll.Position = UDim2.new(0, 8, 0, 26)
    ulScroll.BackgroundTransparency = 1
    ulScroll.BorderSizePixel = 0
    ulScroll.ScrollBarThickness = 3
    ulScroll.ScrollBarImageColor3 = Color3.fromRGB(220, 20, 60)
    ulScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
    ulScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
    ulScroll.ZIndex = 5
    ulScroll.Parent = updateLogContainer

    local ulList = Instance.new("UIListLayout")
    ulList.Padding = UDim.new(0, 4)
    ulList.SortOrder = Enum.SortOrder.LayoutOrder
    ulList.Parent = ulScroll

    local UPDATE_ITEMS = {
        "- Fix Cache Server chết sau 5p, chống ngắt Teleport gây Lỗi 2",
        "- Tối ưu 90% CPU quét ghế/HUD & chống nhảy số ảo khi nạp Data",
        "- Fix lệch tọa độ bấm Reconnect, chống lặp queue_on_teleport",
        "- Đồng bộ Gộp Chung Webhook tức thì & Hot-Reload thông minh"
    }

    for idx, logText in ipairs(UPDATE_ITEMS) do
        local itemLabel = Instance.new("TextLabel")
        itemLabel.LayoutOrder = idx
        itemLabel.Size = UDim2.new(1, -8, 0, 20)
        itemLabel.BackgroundTransparency = 1
        itemLabel.Text = logText
        itemLabel.TextColor3 = Color3.fromRGB(215, 195, 200)
        itemLabel.TextSize = 10
        itemLabel.Font = Enum.Font.Gotham
        itemLabel.TextXAlignment = Enum.TextXAlignment.Left
        itemLabel.TextTruncate = Enum.TextTruncate.AtEnd
        itemLabel.ZIndex = 6
        itemLabel.Parent = ulScroll
    end

    -- HÀNG 4 NÚT BẤM NẰM GỌN TRONG KHUNG 505PX (CHẾ ĐỘ | BÔNG TUYẾT | RESET | ẨN)
    local modeButton = Instance.new("TextButton")
    modeButton.Size = UDim2.new(0, 112, 0, 34)
    modeButton.Position = UDim2.new(0, 18, 0, 454)
    modeButton.BackgroundColor3 = Color3.fromRGB(45, 18, 25)
    modeButton.Text = "Chế độ: Tiền"
    modeButton.TextColor3 = Color3.fromRGB(255, 215, 0)
    modeButton.TextSize = 11
    modeButton.Font = Enum.Font.GothamBold
    modeButton.ZIndex = 5
    modeButton.Parent = centerCard

    local mbCorner = Instance.new("UICorner")
    mbCorner.CornerRadius = UDim.new(0, 8)
    mbCorner.Parent = modeButton

    local mbStroke = Instance.new("UIStroke")
    mbStroke.Thickness = 1.2
    mbStroke.Color = Color3.fromRGB(220, 20, 60)
    mbStroke.Parent = modeButton

    local snowButton = Instance.new("TextButton")
    snowButton.Size = UDim2.new(0, 88, 0, 34)
    snowButton.Position = UDim2.new(0, 136, 0, 454)
    snowButton.BackgroundColor3 = Color3.fromRGB(22, 34, 48)
    snowButton.Text = "Tuyết: TẮT"
    snowButton.TextColor3 = Color3.fromRGB(145, 225, 255)
    snowButton.TextSize = 11
    snowButton.Font = Enum.Font.GothamBold
    snowButton.ZIndex = 5
    snowButton.Parent = centerCard

    local sbCorner = Instance.new("UICorner")
    sbCorner.CornerRadius = UDim.new(0, 8)
    sbCorner.Parent = snowButton

    local sbStroke = Instance.new("UIStroke")
    sbStroke.Thickness = 1.2
    sbStroke.Color = Color3.fromRGB(90, 195, 255)
    sbStroke.Parent = snowButton

    local resetStatsButton = Instance.new("TextButton")
    resetStatsButton.Size = UDim2.new(0, 56, 0, 34)
    resetStatsButton.Position = UDim2.new(0, 230, 0, 454)
    resetStatsButton.BackgroundColor3 = Color3.fromRGB(38, 20, 26)
    resetStatsButton.Text = "Reset"
    resetStatsButton.TextColor3 = Color3.fromRGB(255, 150, 150)
    resetStatsButton.TextSize = 11
    resetStatsButton.Font = Enum.Font.GothamBold
    resetStatsButton.ZIndex = 5
    resetStatsButton.Parent = centerCard

    local rsCorner = Instance.new("UICorner")
    rsCorner.CornerRadius = UDim.new(0, 8)
    rsCorner.Parent = resetStatsButton

    local rsStroke = Instance.new("UIStroke")
    rsStroke.Thickness = 1.2
    rsStroke.Color = Color3.fromRGB(160, 40, 60)
    rsStroke.Parent = resetStatsButton

    local toggleButton = Instance.new("TextButton")
    toggleButton.Size = UDim2.new(0, 55, 0, 34)
    toggleButton.Position = UDim2.new(0, 292, 0, 454)
    toggleButton.BackgroundColor3 = Color3.fromRGB(35, 18, 22)
    toggleButton.Text = "Ẩn"
    toggleButton.TextColor3 = Color3.fromRGB(240, 200, 205)
    toggleButton.TextSize = 11
    toggleButton.Font = Enum.Font.GothamBold
    toggleButton.ZIndex = 5
    toggleButton.Parent = centerCard

    local tbCorner = Instance.new("UICorner")
    tbCorner.CornerRadius = UDim.new(0, 8)
    tbCorner.Parent = toggleButton

    local tbStroke = Instance.new("UIStroke")
    tbStroke.Thickness = 1.2
    tbStroke.Color = Color3.fromRGB(220, 20, 60)
    tbStroke.Parent = toggleButton

    local function clampKButtonPos(px, py)
        local maxX, maxY = 1200, 700
        pcall(function()
            local cam = Workspace.CurrentCamera
            if cam and cam.ViewportSize.X > 60 and cam.ViewportSize.Y > 60 then
                maxX = cam.ViewportSize.X - 44
                maxY = cam.ViewportSize.Y - 44
            end
        end)
        return math.floor(math.clamp(px, 4, math.max(4, maxX))), math.floor(math.clamp(py, 4, math.max(4, maxY)))
    end

    local initKX, initKY = clampKButtonPos(12, 95)

    local reopenButton = Instance.new("TextButton")
    reopenButton.Name = "ReopenButtonK"
    reopenButton.Size = UDim2.new(0, 40, 0, 40)
    reopenButton.Position = UDim2.new(0, initKX, 0, initKY)
    reopenButton.BackgroundColor3 = Color3.fromRGB(18, 14, 16)
    reopenButton.Text = "K"
    reopenButton.TextColor3 = Color3.fromRGB(255, 45, 45)
    reopenButton.TextSize = 18
    reopenButton.Font = Enum.Font.GothamBold
    reopenButton.Active = true
    reopenButton.Visible = false
    reopenButton.ZIndex = 20
    reopenButton.Parent = screenGui

    local rbCorner = Instance.new("UICorner")
    rbCorner.CornerRadius = UDim.new(0, 10)
    rbCorner.Parent = reopenButton

    local rbStroke = Instance.new("UIStroke")
    rbStroke.Thickness = 1.5
    rbStroke.Color = Color3.fromRGB(220, 20, 60)
    rbStroke.Parent = reopenButton

    -- Gộp quản lý tỷ lệ khung hình & vị trí nút K, tự động bind lại nếu game đổi CurrentCamera sau Intro
    local camViewportConn = nil
    local function updateViewportLayout()
        pcall(function()
            local cam = Workspace.CurrentCamera
            if not cam then return end
            local vp = cam.ViewportSize
            if vp.X > 0 and vp.Y > 0 then
                local scaleX = (vp.X - 24) / 365
                local scaleY = (vp.Y - 24) / 505
                cardScale.Scale = math.clamp(math.min(1, scaleX, scaleY), 0.45, 1)
            end
            local cx, cy = clampKButtonPos(reopenButton.Position.X.Offset, reopenButton.Position.Y.Offset)
            reopenButton.Position = UDim2.new(0, cx, 0, cy)
        end)
    end

    local function bindCurrentCamera()
        if camViewportConn then
            pcall(function() camViewportConn:Disconnect() end)
            camViewportConn = nil
        end
        local cam = Workspace.CurrentCamera
        if cam then
            camViewportConn = connectSignal(cam:GetPropertyChangedSignal("ViewportSize"), updateViewportLayout)
            updateViewportLayout()
        end
    end

    bindCurrentCamera()
    connectSignal(Workspace:GetPropertyChangedSignal("CurrentCamera"), bindCurrentCamera)

    -- Kéo thả nút K mượt trên cả PC & Android/Noka, không rò rỉ kết nối input.Changed
    local kDragging = false
    local kDidDrag = false
    local kDragStartInput = nil
    local kDragStartPos = nil
    local kActiveDragInput = nil
    local kLastDragEndTick = 0

    connectSignal(reopenButton.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            kDragging = true
            kDidDrag = false
            kDragStartInput = input.Position
            kDragStartPos = reopenButton.Position
            kActiveDragInput = input
        end
    end)

    connectSignal(reopenButton.InputChanged, function(input)
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            kActiveDragInput = input
        end
    end)

    connectSignal(UserInputService.InputChanged, function(input)
        if not kDragging then return end
        local isValidMove = (input == kActiveDragInput)
            or (input.UserInputType == Enum.UserInputType.MouseMovement)
            or (input.UserInputType == Enum.UserInputType.Touch)
        if isValidMove and kDragStartInput and kDragStartPos then
            local delta = input.Position - kDragStartInput
            if delta.Magnitude >= 8 then
                kDidDrag = true
            end
            if kDidDrag then
                local nx, ny = clampKButtonPos(kDragStartPos.X.Offset + delta.X, kDragStartPos.Y.Offset + delta.Y)
                reopenButton.Position = UDim2.new(0, nx, 0, ny)
            end
        end
    end)

    connectSignal(UserInputService.InputEnded, function(input)
        if not kDragging then return end
        if input == kActiveDragInput
            or input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            kDragging = false
            kActiveDragInput = nil
            if kDidDrag then
                kLastDragEndTick = tick()
            end
        end
    end)

    local isBoardOpen = (CONFIG.DEFAULT_BLACK_SCREEN ~= false)
    if hotReloadState and type(hotReloadState.boardOpen) == "boolean" then
        isBoardOpen = hotReloadState.boardOpen
    end

    local function setBoardVisibility(state)
        isBoardOpen = state
        bgImage.Visible = state
        darkOverlay.Visible = state
        centerCard.Visible = state
        if not state and webhookPanel then
            webhookPanel.Visible = false
        end
        reopenButton.Visible = not state
    end

    setBoardVisibility(isBoardOpen)

    connectSignal(toggleButton.MouseButton1Click, function()
        setBoardVisibility(false)
    end)

    connectSignal(reopenButton.MouseButton1Click, function()
        if kDidDrag or (tick() - kLastDragEndTick) < 0.25 then
            kDidDrag = false
            return
        end
        setBoardVisibility(true)
    end)

    connectSignal(UserInputService.InputBegan, function(input, gameProcessed)
        if not gameProcessed and input.KeyCode == Enum.KeyCode.K then
            setBoardVisibility(not isBoardOpen)
        end
    end)

    return {
        screenGui = screenGui,
        updateNowBtn = updateNowBtn,
        getBoardOpen = function() return isBoardOpen end,
        webhookOpenBtn = webhookOpenBtn,
        whoStroke = whoStroke,
        subTitle = subTitle,
        webhookPanel = webhookPanel,
        whNextLabel = whNextLabel,
        whUrlBox = whUrlBox,
        whFeedbackLabel = whFeedbackLabel,
        whSaveBtn = whSaveBtn,
        whDefaultBtn = whDefaultBtn,
        whToggleBtn = whToggleBtn,
        whToggleStroke = whToggleStroke,
        whCombineBtn = whCombineBtn,
        whCombineStroke = whCombineStroke,
        whTestBtn = whTestBtn,
        whCloseBtn = whCloseBtn,
        timeValueLabel = timeValueLabel,
        gainedValueLabel = gainedValueLabel,
        gainedTitleLabel = gainedTitleLabel,
        currentTotalValueLabel = currentTotalValueLabel,
        currentTotalTitleLabel = currentTotalTitleLabel,
        statusValueLabel = statusValueLabel,
        modeButton = modeButton,
        snowButton = snowButton,
        sbStroke = sbStroke,
        resetStatsButton = resetStatsButton
    }
end

local UI = buildHubUI()

local function updateStatus(text)
    if UI.statusValueLabel then
        setTextIfChanged(UI.statusValueLabel, text)
    end
end

-- ============================================================
--  ĐỌC GIÁ TRỊ VND, SNOWFLAKE (BÔNG TUYẾT) & EXP TỐI ƯU NHẸ CPU
-- ============================================================
local function formatTime(seconds)
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60)
    local s = seconds % 60
    return string.format("%02d:%02d:%02d", h, m, s)
end

local function formatNumber(n)
    local num = math.max(0, math.floor(tonumber(n) or 0))
    local str = string.format("%.0f", num)
    local formatted = str:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    if formatted:sub(1, 1) == "," then
        formatted = formatted:sub(2)
    end
    return formatted
end

-- Xử lý chính xác hậu tố K/M/B/T (kể cả "1,5M", "1,250.5K") mà không bắt nhầm chữ trong tên như "Snowflake"/"Tiền"
local function parseNumericValue(val)
    if type(val) == "number" then
        return val
    elseif type(val) == "string" then
        local trimmed = val:gsub("^%s+", ""):gsub("%s+$", "")
        if trimmed == "" then return nil end

        local sign = trimmed:match("^%-") and -1 or 1
        local upper = string.upper(trimmed)
        local numStr, suffix = upper:match("(%d[%d,%.]*)%s*([KMBT])%f[^%a]")
        if numStr and suffix then
            local mult = 1
            if suffix == "T" then mult = 1e12
            elseif suffix == "B" then mult = 1e9
            elseif suffix == "M" then mult = 1e6
            elseif suffix == "K" then mult = 1e3
            end
            -- Nếu có đúng 1 dấu phẩy và không có dấu chấm (vd: "1,5M"), đổi phẩy thành chấm thập phân
            local _, commaCount = numStr:gsub(",", "")
            local _, dotCount = numStr:gsub("%.", "")
            if commaCount == 1 and dotCount == 0 then
                numStr = numStr:gsub(",", ".")
            else
                numStr = numStr:gsub(",", "")
            end
            local parsed = tonumber(numStr)
            if parsed then
                return sign * math.floor(parsed * mult)
            end
        end

        -- Số nguyên hoặc số có dấu phân cách hàng nghìn (vd: "12,500,000" hoặc "12.500.000")
        local directNum = tonumber(trimmed)
        if directNum then
            return math.floor(directNum)
        end

        local digitsOnly = trimmed:gsub("[^%d]", "")
        if digitsOnly ~= "" then
            local n = tonumber(digitsOnly)
            if n then return sign * n end
        end
    end
    return nil
end

local cachedVndObject = nil
local lastVndDeepScan = 0

-- Trả về nil nếu dữ liệu VND chưa nạp xong, trả về >= 0 nếu đã có ValueBase/Attribute
local function getRawPlayerMoney()
    if cachedVndObject and cachedVndObject.Parent then
        local parsed = parseNumericValue(cachedVndObject.Value)
        if parsed ~= nil and parsed >= 0 then return parsed end
    end

    local searchFolders = {
        LocalPlayer:FindFirstChild("leaderstats"),
        LocalPlayer:FindFirstChild("leaderboard"),
        LocalPlayer:FindFirstChild("Data"),
        LocalPlayer:FindFirstChild("PlayerData")
    }

    for _, folder in ipairs(searchFolders) do
        if folder then
            local vndItem = folder:FindFirstChild("VND") or folder:FindFirstChild("vnd") or folder:FindFirstChild("Vnd")
            if vndItem and vndItem:IsA("ValueBase") then
                cachedVndObject = vndItem
                local parsed = parseNumericValue(vndItem.Value)
                if parsed ~= nil then return parsed end
            end
        end
    end

    if (tick() - lastVndDeepScan) >= 5 then
        lastVndDeepScan = tick()
        for _, obj in ipairs(LocalPlayer:GetDescendants()) do
            if obj:IsA("ValueBase") and string.upper(obj.Name) == "VND" then
                cachedVndObject = obj
                local parsed = parseNumericValue(obj.Value)
                if parsed ~= nil then return parsed end
            end
        end
    end

    local attr = LocalPlayer:GetAttribute("VND") or LocalPlayer:GetAttribute("vnd")
    if attr ~= nil then
        local parsed = parseNumericValue(attr)
        if parsed ~= nil then return parsed end
    end

    return nil
end

local cachedSnowflakeObject = nil
local lastSnowDeepScan = 0

local function getRawPlayerSnowflake()
    if cachedSnowflakeObject and cachedSnowflakeObject.Parent then
        local parsed = parseNumericValue(cachedSnowflakeObject.Value)
        if parsed ~= nil and parsed >= 0 then return parsed end
    end

    local searchFolders = {
        LocalPlayer:FindFirstChild("leaderstats"),
        LocalPlayer:FindFirstChild("leaderboard"),
        LocalPlayer:FindFirstChild("Data"),
        LocalPlayer:FindFirstChild("PlayerData")
    }

    for _, folder in ipairs(searchFolders) do
        if folder then
            local snowItem = folder:FindFirstChild("Snowflake")
                or folder:FindFirstChild("snowflake")
                or folder:FindFirstChild("Snowflakes")
            if snowItem and snowItem:IsA("ValueBase") then
                cachedSnowflakeObject = snowItem
                local parsed = parseNumericValue(snowItem.Value)
                if parsed ~= nil then return parsed end
            end
        end
    end

    if (tick() - lastSnowDeepScan) >= 5 then
        lastSnowDeepScan = tick()
        for _, obj in ipairs(LocalPlayer:GetDescendants()) do
            if obj:IsA("ValueBase") then
                local n = string.lower(obj.Name)
                if n == "snowflake" or n == "snowflakes" then
                    cachedSnowflakeObject = obj
                    local parsed = parseNumericValue(obj.Value)
                    if parsed ~= nil then return parsed end
                end
            end
        end
    end

    local attr = LocalPlayer:GetAttribute("Snowflake") or LocalPlayer:GetAttribute("snowflake")
    if attr ~= nil then
        local parsed = parseNumericValue(attr)
        if parsed ~= nil then return parsed end
    end

    return nil
end

local cachedExpObj = nil
local cachedLevelObj = nil
local cachedHudLevelLabel = nil
local lastExpDeepScan = 0
local lastHudDeepScan = 0

local function getPlayerExpAndLevel()
    if not cachedExpObj or not cachedExpObj.Parent or not cachedLevelObj or not cachedLevelObj.Parent then
        local statsFolder = LocalPlayer:FindFirstChild("stats") or LocalPlayer:FindFirstChild("Stats")
        if statsFolder then
            for _, child in ipairs(statsFolder:GetChildren()) do
                if child:IsA("ValueBase") then
                    local n = string.lower(child.Name)
                    if n == "exp" or n == "experience" then
                        cachedExpObj = child
                    elseif n == "level" or n == "lv" or n == "lvl" then
                        cachedLevelObj = child
                    end
                end
            end
        end

        if (not cachedExpObj or not cachedLevelObj) and (tick() - lastExpDeepScan) >= 5 then
            lastExpDeepScan = tick()
            for _, desc in ipairs(LocalPlayer:GetDescendants()) do
                if desc:IsA("ValueBase") then
                    local n = string.lower(desc.Name)
                    if (n == "exp" or n == "experience") and not cachedExpObj then
                        cachedExpObj = desc
                    elseif (n == "level" or n == "lv" or n == "lvl") and not cachedLevelObj then
                        cachedLevelObj = desc
                    end
                end
            end
        end
    end

    local expVal = cachedExpObj and parseNumericValue(cachedExpObj.Value) or nil
    local lvlVal = cachedLevelObj and parseNumericValue(cachedLevelObj.Value) or nil
    local maxExpVal = nil

    local function parseHudString(str)
        if not str or str == "" then return nil, nil, nil end
        local lv, curE, maxE = str:match("[Ll][Vv]%.?%s*(%d+)%s*%(([%d,%._%sKMBTkmbt]+)%s*/%s*([%d,%._%sKMBTkmbt]+)%)")
        if lv and curE and maxE then
            local nLv = tonumber(lv)
            local nCur = parseNumericValue(curE)
            local nMax = parseNumericValue(maxE)
            if nLv and nCur and nMax then
                return nLv, nCur, nMax
            end
        end
        return nil, nil, nil
    end

    if cachedHudLevelLabel and cachedHudLevelLabel.Parent then
        local hLv, hCur, hMax = parseHudString(cachedHudLevelLabel.Text)
        if hLv then
            lvlVal = lvlVal or hLv
            expVal = expVal or hCur
            maxExpVal = hMax
        end
    elseif (tick() - lastHudDeepScan) >= 5 then
        lastHudDeepScan = tick()
        local pGui = LocalPlayer:FindFirstChild("PlayerGui")
        if pGui then
            for _, lbl in ipairs(pGui:GetDescendants()) do
                if lbl:IsA("TextLabel") and not lbl:IsDescendantOf(UI.screenGui) then
                    local hLv, hCur, hMax = parseHudString(lbl.Text)
                    if hLv then
                        cachedHudLevelLabel = lbl
                        lvlVal = lvlVal or hLv
                        expVal = expVal or hCur
                        maxExpVal = hMax
                        break
                    end
                end
            end
        end
    end

    return expVal, lvlVal, maxExpVal
end

-- Cache giá trị mới nhất để UI & Webhook đọc O(1) không phải quét lại Instance lần 2 mỗi giây
local latestMoney = getRawPlayerMoney()
local latestSnow = getRawPlayerSnowflake()
local latestExp, latestLevel, latestMaxExp = getPlayerExpAndLevel()

local lastObservedMoney = nil
local lastObservedSnow = nil
local lastObservedExp = nil
local lastObservedLevel = nil
local lastObservedMaxExp = nil
local canTrackProgress = false
local hasSatOnTargetSeat = false -- Chống cộng nhầm số dư DataStore lúc mới vào server chưa ngồi ghế

local function syncProgressBaselineNow()
    local curMoney = getRawPlayerMoney()
    local curSnow = getRawPlayerSnowflake()
    local expVal, lvlVal, maxExpVal = getPlayerExpAndLevel()

    latestMoney = curMoney
    latestSnow = curSnow
    latestExp, latestLevel, latestMaxExp = expVal, lvlVal, maxExpVal

    if curMoney ~= nil then
        -- Nếu VND vẫn = 0 nhưng chưa ngồi ghế thì chỉ gán khi đã ngồi để tránh nhảy số dư DataStore muộn
        if curMoney > 0 or hasSatOnTargetSeat then
            lastObservedMoney = curMoney
        end
    end
    if curSnow ~= nil and (curSnow > 0 or hasSatOnTargetSeat) then
        lastObservedSnow = curSnow
    end
    if expVal ~= nil and (expVal > 0 or (lvlVal and lvlVal > 1) or hasSatOnTargetSeat) then
        lastObservedExp = expVal
    end
    if lvlVal ~= nil and (lvlVal > 1 or (expVal and expVal > 0) or hasSatOnTargetSeat) then
        lastObservedLevel = lvlVal
    end
    if maxExpVal and maxExpVal > 0 then
        lastObservedMaxExp = maxExpVal
    end
end

local function refreshModeUI()
    if sessionData.farmMode == "SNOW" then
        setTextIfChanged(UI.modeButton, "Chế độ: Tuyết")
        UI.modeButton.TextColor3 = Color3.fromRGB(135, 225, 255)

        setTextIfChanged(UI.snowButton, "Tuyết: BẬT")
        UI.snowButton.BackgroundColor3 = Color3.fromRGB(22, 85, 120)
        UI.snowButton.TextColor3 = Color3.fromRGB(255, 255, 255)
        UI.sbStroke.Color = Color3.fromRGB(130, 230, 255)

        setTextIfChanged(UI.gainedTitleLabel, "BÔNG TUYẾT ĐÃ KIẾM ĐƯỢC")
        setTextIfChanged(UI.currentTotalTitleLabel, "TỔNG BÔNG TUYẾT HIỆN CÓ")
        UI.gainedValueLabel.TextColor3 = Color3.fromRGB(130, 225, 255)

        local totalEarnedSnow = sessionData.accumulatedSnow + earnedSnowInServer
        setTextIfChanged(UI.gainedValueLabel, "+" .. formatNumber(totalEarnedSnow) .. " Bông Tuyết")

        if latestSnow ~= nil then
            setTextIfChanged(UI.currentTotalValueLabel, formatNumber(latestSnow) .. " Bông Tuyết")
        else
            setTextIfChanged(UI.currentTotalValueLabel, "Đang nạp...")
        end

    elseif sessionData.farmMode == "EXP" then
        setTextIfChanged(UI.modeButton, "Chế độ: EXP")
        UI.modeButton.TextColor3 = Color3.fromRGB(80, 220, 255)

        setTextIfChanged(UI.snowButton, "Tuyết: TẮT")
        UI.snowButton.BackgroundColor3 = Color3.fromRGB(22, 34, 48)
        UI.snowButton.TextColor3 = Color3.fromRGB(145, 225, 255)
        UI.sbStroke.Color = Color3.fromRGB(70, 145, 195)

        setTextIfChanged(UI.gainedTitleLabel, "EXP & CẤP ĐỘ ĐÃ TĂNG")
        setTextIfChanged(UI.currentTotalTitleLabel, "CẤP ĐỘ & EXP HIỆN TẠI")

        local totalExp = sessionData.accumulatedExp + earnedExpInServer
        local totalLv = sessionData.accumulatedLevels + earnedLevelsInServer

        setTextIfChanged(UI.gainedValueLabel, string.format("+%s EXP (+%d Lv)", formatNumber(totalExp), totalLv))
        UI.gainedValueLabel.TextColor3 = Color3.fromRGB(80, 220, 255)

        if latestLevel ~= nil and latestExp ~= nil then
            if latestMaxExp and latestMaxExp > 0 then
                setTextIfChanged(UI.currentTotalValueLabel, string.format("Lv. %d (%s / %s EXP)", latestLevel, formatNumber(latestExp), formatNumber(latestMaxExp)))
            else
                setTextIfChanged(UI.currentTotalValueLabel, string.format("Lv. %d (%s EXP)", latestLevel, formatNumber(latestExp)))
            end
        elseif latestExp ~= nil then
            setTextIfChanged(UI.currentTotalValueLabel, string.format("EXP hiện có: %s", formatNumber(latestExp)))
        else
            setTextIfChanged(UI.currentTotalValueLabel, "Đang đồng bộ...")
        end

    else
        setTextIfChanged(UI.modeButton, "Chế độ: Tiền")
        UI.modeButton.TextColor3 = Color3.fromRGB(255, 215, 0)

        setTextIfChanged(UI.snowButton, "Tuyết: TẮT")
        UI.snowButton.BackgroundColor3 = Color3.fromRGB(22, 34, 48)
        UI.snowButton.TextColor3 = Color3.fromRGB(145, 225, 255)
        UI.sbStroke.Color = Color3.fromRGB(70, 145, 195)

        setTextIfChanged(UI.gainedTitleLabel, "TIỀN ĐÃ KIẾM ĐƯỢC")
        setTextIfChanged(UI.currentTotalTitleLabel, "TỔNG TIỀN HIỆN CÓ")
        UI.gainedValueLabel.TextColor3 = Color3.fromRGB(255, 60, 60)

        local totalEarned = sessionData.accumulatedEarned + earnedMoneyInServer
        setTextIfChanged(UI.gainedValueLabel, "+" .. formatNumber(totalEarned) .. " VNĐ")

        if latestMoney ~= nil then
            setTextIfChanged(UI.currentTotalValueLabel, formatNumber(latestMoney) .. " VNĐ")
        else
            setTextIfChanged(UI.currentTotalValueLabel, "Đang nạp...")
        end
    end
end

connectSignal(UI.resetStatsButton.MouseButton1Click, function()
    sessionData.startTime = os.time()
    sessionData.accumulatedEarned = 0
    sessionData.accumulatedExp = 0
    sessionData.accumulatedLevels = 0
    sessionData.accumulatedSnow = 0
    earnedMoneyInServer = 0
    earnedExpInServer = 0
    earnedLevelsInServer = 0
    earnedSnowInServer = 0

    syncProgressBaselineNow()
    saveSessionStats()
    refreshModeUI()
    updateStatus("Đã reset thống kê riêng cho acc này!")
end)

refreshModeUI()

task.spawn(function()
    while isScriptActive do
        local elapsed = math.max(0, os.time() - sessionData.startTime)
        setTextIfChanged(UI.timeValueLabel, formatTime(elapsed))

        local currentMoney = getRawPlayerMoney()
        local currentSnow = getRawPlayerSnowflake()
        local expVal, lvlVal, maxExpVal = getPlayerExpAndLevel()

        latestMoney = currentMoney
        latestSnow = currentSnow
        latestExp, latestLevel, latestMaxExp = expVal, lvlVal, maxExpVal

        if maxExpVal and maxExpVal > 0 then
            lastObservedMaxExp = maxExpVal
        end

        if canTrackProgress then
            if not hasSatOnTargetSeat then
                -- Khi chưa ngồi vào ghế AFK thì chỉ đồng bộ mốc gốc (tránh cộng ảo số dư DataStore lúc mới tải nhân vật)
                if currentMoney ~= nil and currentMoney > 0 then
                    lastObservedMoney = currentMoney
                end
                if currentSnow ~= nil and currentSnow > 0 then
                    lastObservedSnow = currentSnow
                end
                if lvlVal ~= nil and (lvlVal > 1 or (expVal and expVal > 0)) then
                    lastObservedLevel = lvlVal
                end
                if expVal ~= nil and (expVal > 0 or (lvlVal and lvlVal > 1)) then
                    lastObservedExp = expVal
                end
            else
                if currentMoney ~= nil then
                    if lastObservedMoney == nil then
                        lastObservedMoney = currentMoney
                    else
                        if currentMoney > lastObservedMoney then
                            earnedMoneyInServer = earnedMoneyInServer + (currentMoney - lastObservedMoney)
                        end
                        lastObservedMoney = currentMoney
                    end
                end

                if currentSnow ~= nil then
                    if lastObservedSnow == nil then
                        lastObservedSnow = currentSnow
                    else
                        if currentSnow > lastObservedSnow then
                            earnedSnowInServer = earnedSnowInServer + (currentSnow - lastObservedSnow)
                        end
                        lastObservedSnow = currentSnow
                    end
                end

                local handledExpInLevelUp = false
                if lvlVal ~= nil then
                    if lastObservedLevel == nil then
                        lastObservedLevel = lvlVal
                    elseif lvlVal > lastObservedLevel then
                        local levelDiff = lvlVal - lastObservedLevel
                        earnedLevelsInServer = earnedLevelsInServer + levelDiff
                        if expVal ~= nil and lastObservedExp ~= nil then
                            local cap = lastObservedMaxExp
                            if cap and cap > 0 then
                                local rolloverGain = math.max(0, cap - lastObservedExp) + expVal + math.max(0, levelDiff - 1) * cap
                                earnedExpInServer = earnedExpInServer + rolloverGain
                                lastObservedExp = expVal
                                handledExpInLevelUp = true
                            elseif expVal < lastObservedExp then
                                earnedExpInServer = earnedExpInServer + expVal
                                lastObservedExp = expVal
                                handledExpInLevelUp = true
                            end
                        end
                        lastObservedLevel = lvlVal
                    end
                end

                if expVal ~= nil and not handledExpInLevelUp then
                    if lastObservedExp == nil then
                        lastObservedExp = expVal
                    else
                        if expVal > lastObservedExp then
                            earnedExpInServer = earnedExpInServer + (expVal - lastObservedExp)
                        end
                        lastObservedExp = expVal
                    end
                end
            end
        end

        refreshModeUI()
        task.wait(1)
    end
end)

task.spawn(function()
    while isScriptActive do
        task.wait(25)
        saveSessionStats()
    end
end)

-- ============================================================
--   LUỒNG GỬI DISCORD WEBHOOK ĐỒNG BỘ MỖI 1 GIỜ (HỖ TRỢ GỘP CHUNG)
-- ============================================================
local function initWebhookModule()
    local WEBHOOK_AVATAR_URL = "https://i.postimg.cc/dt3F7JbK/d0fdc74f1dfef11d6d48ef798cb5d062.jpg"
    local isSendingWebhook = false

    local function getModeNameByCode(modeCode)
        if modeCode == "SNOW" then
            return "❄️ Bông Tuyết"
        elseif modeCode == "EXP" then
            return "⚡ EXP"
        else
            return "💰 Tiền"
        end
    end

    local function getWebhookEmbedColor(modeCode)
        if modeCode == "SNOW" then
            return 5626111   -- Xanh băng (#55D8FF)
        elseif modeCode == "EXP" then
            return 3716863   -- Xanh dương (#38B6FF)
        else
            return 14423100  -- Đỏ Kurayami (#DC143C)
        end
    end

    local function buildLocalLiveSnapshot()
        return {
            userId = LocalPlayer.UserId,
            username = LocalPlayer.Name,
            currentJobId = game.JobId,
            startTime = sessionData.startTime,
            lastSavedTime = os.time(),
            farmMode = sessionData.farmMode,
            accumulatedEarned = sessionData.accumulatedEarned + math.max(0, earnedMoneyInServer),
            accumulatedExp = sessionData.accumulatedExp + math.max(0, earnedExpInServer),
            accumulatedLevels = sessionData.accumulatedLevels + math.max(0, earnedLevelsInServer),
            accumulatedSnow = sessionData.accumulatedSnow + math.max(0, earnedSnowInServer),
            currentMoney = latestMoney or 0,
            hasLoadedMoney = (latestMoney ~= nil),
            currentSnow = latestSnow,
            currentExp = latestExp,
            currentLevel = latestLevel,
            currentMaxExp = latestMaxExp,
            statusText = (UI.statusValueLabel and UI.statusValueLabel.Text) or "Đang treo...",
            playerCount = #Players:GetPlayers(),
            maxPlayers = Players.MaxPlayers or 0,
            webhookUrl = normalizeWebhookUrl(webhookConfig.url),
            webhookEnabled = webhookConfig.enabled,
            webhookCombine = webhookConfig.combine,
        }
    end

    liveSnapshotProvider = buildLocalLiveSnapshot

    local function refreshWebhookButtonsUI()
        if webhookConfig.enabled then
            setTextIfChanged(UI.webhookOpenBtn, webhookConfig.combine and "WH: GỘP" or "WH: BẬT")
            UI.webhookOpenBtn.TextColor3 = Color3.fromRGB(130, 235, 165)
            UI.whoStroke.Color = Color3.fromRGB(95, 185, 130)

            setTextIfChanged(UI.whToggleBtn, "Tự Gửi 1H: BẬT")
            UI.whToggleBtn.BackgroundColor3 = Color3.fromRGB(22, 72, 46)
            UI.whToggleStroke.Color = Color3.fromRGB(80, 210, 130)
        else
            setTextIfChanged(UI.webhookOpenBtn, "WH: TẮT")
            UI.webhookOpenBtn.TextColor3 = Color3.fromRGB(220, 150, 155)
            UI.whoStroke.Color = Color3.fromRGB(150, 50, 65)

            setTextIfChanged(UI.whToggleBtn, "Tự Gửi 1H: TẮT")
            UI.whToggleBtn.BackgroundColor3 = Color3.fromRGB(58, 22, 28)
            UI.whToggleStroke.Color = Color3.fromRGB(190, 50, 65)
        end

        if webhookConfig.combine then
            setTextIfChanged(UI.whCombineBtn, "Gộp Chung: BẬT")
            UI.whCombineBtn.BackgroundColor3 = Color3.fromRGB(24, 62, 92)
            UI.whCombineStroke.Color = Color3.fromRGB(95, 200, 255)
        else
            setTextIfChanged(UI.whCombineBtn, "Gộp Chung: TẮT")
            UI.whCombineBtn.BackgroundColor3 = Color3.fromRGB(48, 26, 36)
            UI.whCombineStroke.Color = Color3.fromRGB(175, 70, 95)
        end
    end

    local function setWebhookFeedback(msg, color)
        if UI.whFeedbackLabel then
            setTextIfChanged(UI.whFeedbackLabel, msg)
            UI.whFeedbackLabel.TextColor3 = color or Color3.fromRGB(185, 215, 195)
        end
    end

    -- Gom danh sách toàn bộ các acc đang treo trên cùng máy (khắc phục lỗi lệch URL cũ khi vừa đổi link Webhook)
    local function collectSameWebhookSnapshots(targetUrl)
        local normTarget = normalizeWebhookUrl(targetUrl)
        local sharedGlobalUrl = normalizeWebhookUrl(webhookConfig.url)
        local isUsingSharedConfig = (normTarget == sharedGlobalUrl)
        local now = os.time()
        local byUid = {}

        local mySnap = buildLocalLiveSnapshot()
        local myUidKey = tostring(mySnap.userId or LocalPlayer.Name)
        byUid[myUidKey] = mySnap

        if readfile then
            for _, filePath in ipairs(listStorageJsonFiles()) do
                local lowerPath = string.lower(filePath)
                if lowerPath:find("kh_stats_") or lowerPath:find("cdvn_") then
                    local okR, content = pcall(readfile, filePath)
                    if okR and type(content) == "string" and #content > 2 then
                        local okDec, dec = pcall(function()
                            return HttpService:JSONDecode(content)
                        end)
                        if okDec and type(dec) == "table" then
                            local uidStr = tostring(dec.userId or "")
                            local lastSaved = tonumber(dec.lastSavedTime) or 0
                            local accUrl = normalizeWebhookUrl(dec.webhookUrl or "")
                            local accEnabled = (dec.webhookEnabled ~= false)
                            local accCombine = (dec.webhookCombine ~= false)

                            if uidStr ~= "" and uidStr ~= myUidKey
                               and (now - lastSaved) <= OTHER_TAB_ACTIVE_WINDOW
                               and accEnabled and accCombine
                               and (isUsingSharedConfig or accUrl == normTarget or accUrl == "") then
                                local prev = byUid[uidStr]
                                if not prev or lastSaved > (tonumber(prev.lastSavedTime) or 0) then
                                    byUid[uidStr] = {
                                        userId = dec.userId,
                                        username = tostring(dec.username or ("User_" .. uidStr)),
                                        currentJobId = tostring(dec.currentJobId or ""),
                                        startTime = tonumber(dec.startTime) or now,
                                        lastSavedTime = lastSaved,
                                        farmMode = isValidFarmMode(dec.farmMode) and dec.farmMode or "MONEY",
                                        accumulatedEarned = tonumber(dec.accumulatedEarned) or 0,
                                        accumulatedExp = tonumber(dec.accumulatedExp) or 0,
                                        accumulatedLevels = tonumber(dec.accumulatedLevels) or 0,
                                        accumulatedSnow = tonumber(dec.accumulatedSnow) or 0,
                                        currentMoney = tonumber(dec.currentMoney) or 0,
                                        currentSnow = tonumber(dec.currentSnow),
                                        currentExp = tonumber(dec.currentExp),
                                        currentLevel = tonumber(dec.currentLevel),
                                        currentMaxExp = tonumber(dec.currentMaxExp),
                                        statusText = tostring(dec.statusText or "Đang treo..."),
                                        playerCount = tonumber(dec.playerCount) or 0,
                                        maxPlayers = tonumber(dec.maxPlayers) or 0,
                                    }
                                end
                            end
                        end
                    end
                end
            end
        end

        local list = {}
        for _, snap in pairs(byUid) do
            table.insert(list, snap)
        end

        table.sort(list, function(a, b)
            local ua = tonumber(a.userId) or 0
            local ub = tonumber(b.userId) or 0
            if ua ~= ub then
                return ua < ub
            end
            return tostring(a.username) < tostring(b.username)
        end)

        return list
    end

    local function buildSingleDiscordWebhookPayload(isManualTest, vnClock)
        local clock = vnClock or getVietnamClockInfo()
        local snap = buildLocalLiveSnapshot()
        local elapsed = math.max(0, os.time() - (snap.startTime or os.time()))

        local moneyTotalText = (snap.hasLoadedMoney or (snap.currentMoney and snap.currentMoney > 0))
            and (formatNumber(snap.currentMoney) .. " VNĐ")
            or "Chưa đọc được"
        local snowTotalText = (snap.currentSnow ~= nil)
            and (formatNumber(snap.currentSnow) .. " Bông Tuyết")
            or "Chưa đọc được"

        local levelText = "Chưa đồng bộ"
        if snap.currentLevel ~= nil and snap.currentExp ~= nil then
            if snap.currentMaxExp and snap.currentMaxExp > 0 then
                levelText = string.format("Lv.%d (%s/%s)", snap.currentLevel, formatNumber(snap.currentExp), formatNumber(snap.currentMaxExp))
            else
                levelText = string.format("Lv.%d (%s EXP)", snap.currentLevel, formatNumber(snap.currentExp))
            end
        elseif snap.currentExp ~= nil then
            levelText = formatNumber(snap.currentExp) .. " EXP"
        end

        local shortJobId = (type(snap.currentJobId) == "string" and #snap.currentJobId >= 8)
            and snap.currentJobId:sub(1, 8)
            or tostring(snap.currentJobId)

        local titlePrefix = isManualTest and "🧪 GỬI THỬ WEBHOOK" or "📊 BÁO CÁO TREO ACC (1H)"
        local milestoneLine = isManualTest
            and ("**Thời gian gửi thử:** `" .. clock.exactTimeLabel .. "`")
            or ("**Mốc giờ chung (VN):** `" .. clock.milestoneLabel .. "`")

        return {
            username = "Kurayami Hub • Báo Cáo AFK",
            avatar_url = WEBHOOK_AVATAR_URL,
            embeds = {
                {
                    title = titlePrefix .. " • " .. tostring(snap.username),
                    description = milestoneLine .. "\n**Trạng thái:** " .. tostring(snap.statusText),
                    color = getWebhookEmbedColor(snap.farmMode),
                    fields = {
                        {
                            name = "👤 Tài khoản",
                            value = string.format("**%s**\nID: `%s`", tostring(snap.username), tostring(snap.userId)),
                            inline = true
                        },
                        {
                            name = "⚙️ Chế độ đang treo",
                            value = "**" .. getModeNameByCode(snap.farmMode) .. "**",
                            inline = true
                        },
                        {
                            name = "⏱️ Thời gian đã treo",
                            value = "`" .. formatTime(elapsed) .. "`",
                            inline = true
                        },
                        {
                            name = "💰 Tiền đã kiếm được",
                            value = "**+" .. formatNumber(snap.accumulatedEarned) .. " VNĐ**",
                            inline = true
                        },
                        {
                            name = "🏦 Tổng tiền hiện có",
                            value = "**" .. moneyTotalText .. "**",
                            inline = true
                        },
                        {
                            name = "❄️ Bông Tuyết",
                            value = string.format("Kiếm: **+%s**\nHiện có: **%s**", formatNumber(snap.accumulatedSnow), snowTotalText),
                            inline = true
                        },
                        {
                            name = "📈 EXP & Cấp độ",
                            value = string.format("%s\nTăng: **+%s EXP (+%d Lv)**", levelText, formatNumber(snap.accumulatedExp), snap.accumulatedLevels),
                            inline = true
                        },
                        {
                            name = "🌐 Máy chủ",
                            value = string.format("%d/%d người\nServer: `%s`", snap.playerCount, snap.maxPlayers, shortJobId),
                            inline = true
                        }
                    },
                    footer = {
                        text = "Kurayami Hub v" .. SCRIPT_VERSION .. " • " .. clock.exactTimeLabel
                    }
                }
            }
        }
    end

    local function buildCombinedDiscordWebhookPayloads(accounts, isManualTest, vnClock)
        local clock = vnClock or getVietnamClockInfo()
        local now = os.time()

        local sumEarnedMoney = 0
        local sumCurrentMoney = 0
        local sumEarnedSnow = 0
        local sumCurrentSnow = 0
        local blocks = {}

        for idx, acc in ipairs(accounts) do
            local elapsed = math.max(0, now - (tonumber(acc.startTime) or now))
            local earnedMoney = math.max(0, tonumber(acc.accumulatedEarned) or 0)
            local curMoney = math.max(0, tonumber(acc.currentMoney) or 0)
            local earnedSnow = math.max(0, tonumber(acc.accumulatedSnow) or 0)
            local curSnow = tonumber(acc.currentSnow)
            local earnedExp = math.max(0, tonumber(acc.accumulatedExp) or 0)
            local earnedLv = math.max(0, tonumber(acc.accumulatedLevels) or 0)

            sumEarnedMoney = sumEarnedMoney + earnedMoney
            sumCurrentMoney = sumCurrentMoney + curMoney
            sumEarnedSnow = sumEarnedSnow + earnedSnow
            if curSnow and curSnow > 0 then
                sumCurrentSnow = sumCurrentSnow + curSnow
            end

            local curMoneyTxt = (curMoney > 0 or acc.hasLoadedMoney) and (formatNumber(curMoney) .. " VNĐ") or "Đang nạp"
            local curSnowTxt = (curSnow ~= nil) and formatNumber(curSnow) or "?"

            local lvPart = ""
            if acc.currentLevel ~= nil then
                lvPart = string.format("Lv.%d (+%s EXP/+%d Lv)", acc.currentLevel, formatNumber(earnedExp), earnedLv)
            elseif earnedExp > 0 then
                lvPart = string.format("+%s EXP", formatNumber(earnedExp))
            end

            local detailLine1, detailLine2
            if acc.farmMode == "SNOW" then
                detailLine1 = string.format("❄️ Tuyết: **+%s** | Hiện có: **%s**", formatNumber(earnedSnow), curSnowTxt)
                detailLine2 = string.format("💰 Tiền: **+%s** | Có: **%s**", formatNumber(earnedMoney), curMoneyTxt)
            elseif acc.farmMode == "EXP" then
                detailLine1 = "📈 " .. (lvPart ~= "" and lvPart or "Đang cày EXP")
                detailLine2 = string.format("💰 Tiền: **+%s** (Có: **%s**) • ❄️ Tuyết: **+%s**", formatNumber(earnedMoney), curMoneyTxt, formatNumber(earnedSnow))
            else
                detailLine1 = string.format("💰 Tiền: **+%s VNĐ** | Hiện có: **%s**", formatNumber(earnedMoney), curMoneyTxt)
                detailLine2 = string.format("❄️ Tuyết: **+%s** (Có: **%s**)%s", formatNumber(earnedSnow), curSnowTxt, lvPart ~= "" and (" • " .. lvPart) or "")
            end

            local entry = string.format(
                "**%d. %s** (`%s` • ⏱️ `%s`)\n> %s\n> %s",
                idx,
                tostring(acc.username),
                getModeNameByCode(acc.farmMode),
                formatTime(elapsed),
                detailLine1,
                detailLine2
            )
            table.insert(blocks, entry)
        end

        local milestoneLine = isManualTest
            and ("**Thời gian gửi thử:** `" .. clock.exactTimeLabel .. "`")
            or ("**Mốc giờ chung (VN):** `" .. clock.milestoneLabel .. "`")

        local summaryHeader = table.concat({
            milestoneLine,
            string.format("👥 **Tổng số acc:** `%d acc`", #accounts),
            string.format("💰 **Tổng tiền kiếm:** **+%s VNĐ** | **Tổng hiện có:** **%s VNĐ**", formatNumber(sumEarnedMoney), formatNumber(sumCurrentMoney)),
            string.format("❄️ **Tổng Tuyết kiếm:** **+%s** | **Tổng hiện có:** **%s Bông Tuyết**", formatNumber(sumEarnedSnow), formatNumber(sumCurrentSnow)),
            "━━━━━━━━━━━━━━━━━━"
        }, "\n")

        local pages = {}
        local currentDesc = summaryHeader
        for _, block in ipairs(blocks) do
            if (#currentDesc + #block + 4) > 3600 then
                table.insert(pages, currentDesc)
                currentDesc = block
            else
                currentDesc = currentDesc .. "\n\n" .. block
            end
        end
        if #currentDesc > 0 then
            table.insert(pages, currentDesc)
        end

        local payloads = {}
        local totalPages = #pages
        local titlePrefix = isManualTest and "🧪 GỬI THỬ GỘP CHUNG" or "📊 BÁO CÁO TỔNG HỢP (1H)"

        for pageIdx, pageDesc in ipairs(pages) do
            local pageSuffix = (totalPages > 1) and string.format(" [Trang %d/%d]", pageIdx, totalPages) or ""
            table.insert(payloads, {
                username = "Kurayami Hub • Tổng Hợp AFK",
                avatar_url = WEBHOOK_AVATAR_URL,
                embeds = {
                    {
                        title = string.format("%s • %d ACC%s", titlePrefix, #accounts, pageSuffix),
                        description = pageDesc,
                        color = 14423100,
                        footer = {
                            text = string.format("Kurayami Hub v%s • %s", SCRIPT_VERSION, clock.exactTimeLabel)
                        }
                    }
                }
            })
        end

        return payloads
    end

    local function postSingleJsonToDiscord(targetUrl, jsonBody)
        local httpReq = getRequestFunction()
        if not httpReq then
            return false, "Executor không hỗ trợ hàm HTTP request!"
        end

        local errDetail = "Không rõ lỗi"
        for attempt = 1, 3 do
            local okReq, response = pcall(function()
                return httpReq({
                    Url = targetUrl,
                    Method = "POST",
                    Headers = {
                        ["Content-Type"] = "application/json"
                    },
                    Body = jsonBody
                })
            end)

            if okReq and type(response) == "table" then
                local status = tonumber(response.StatusCode) or 0
                if status >= 200 and status < 300 then
                    return true, "Thành công"
                elseif status == 429 then
                    local waitSec = 2.0
                    if type(response.Body) == "string" then
                        pcall(function()
                            local dec = HttpService:JSONDecode(response.Body)
                            if type(dec) == "table" and tonumber(dec.retry_after) then
                                waitSec = tonumber(dec.retry_after)
                                if waitSec > 60 then
                                    waitSec = waitSec / 1000
                                end
                            end
                        end)
                    end
                    errDetail = "Discord 429 (giới hạn tốc độ)"
                    task.wait(math.clamp(waitSec, 1.0, 15.0) + 0.5)
                else
                    errDetail = "HTTP " .. tostring(status)
                    task.wait(1.5)
                end
            else
                errDetail = "Lỗi mạng / HTTP Executor"
                task.wait(2.0)
            end
        end

        return false, errDetail
    end

    local function sendDiscordWebhookReport(isManualTest, vnClock, forceCombineMode)
        if isSendingWebhook then
            return false, "Đang gửi, vui lòng đợi..."
        end

        local targetUrl = normalizeWebhookUrl(webhookConfig.url or "")
        if not isValidWebhookUrl(targetUrl) then
            return false, "Link Webhook không hợp lệ!"
        end

        isSendingWebhook = true
        saveSessionStats()

        local useCombine = (forceCombineMode ~= nil) and forceCombineMode or webhookConfig.combine
        local payloadsToSend = {}

        if useCombine then
            local accounts = collectSameWebhookSnapshots(targetUrl)
            payloadsToSend = buildCombinedDiscordWebhookPayloads(accounts, isManualTest, vnClock)
        else
            payloadsToSend = { buildSingleDiscordWebhookPayload(isManualTest, vnClock) }
        end

        local allOk = true
        local lastInfo = "Thành công"

        for idx, payloadTable in ipairs(payloadsToSend) do
            local okEnc, jsonBody = pcall(function()
                return HttpService:JSONEncode(payloadTable)
            end)
            if not okEnc or type(jsonBody) ~= "string" then
                allOk = false
                lastInfo = "Lỗi đóng gói JSON!"
                break
            end

            local okPost, info = postSingleJsonToDiscord(targetUrl, jsonBody)
            if not okPost then
                allOk = false
                lastInfo = info
                break
            end
            if idx < #payloadsToSend then
                task.wait(1.1)
            end
        end

        isSendingWebhook = false
        return allOk, lastInfo
    end

    connectSignal(UI.webhookOpenBtn.MouseButton1Click, function()
        loadWebhookConfig()
        UI.whUrlBox.Text = webhookConfig.url
        refreshWebhookButtonsUI()
        UI.webhookPanel.Visible = not UI.webhookPanel.Visible
    end)

    connectSignal(UI.whCloseBtn.MouseButton1Click, function()
        UI.webhookPanel.Visible = false
    end)

    connectSignal(UI.whSaveBtn.MouseButton1Click, function()
        local entered = normalizeWebhookUrl(UI.whUrlBox.Text or "")
        if not isValidWebhookUrl(entered) then
            setWebhookFeedback("Link không hợp lệ (phải là discord.com/api/webhooks/...)", Color3.fromRGB(255, 95, 95))
            return
        end
        webhookConfig.url = entered
        UI.whUrlBox.Text = entered
        saveWebhookConfig()
        saveSessionStats()
        setWebhookFeedback("Đã lưu link Discord Webhook thành công!", Color3.fromRGB(115, 245, 150))
    end)

    connectSignal(UI.whDefaultBtn.MouseButton1Click, function()
        webhookConfig.url = DEFAULT_DISCORD_WEBHOOK
        UI.whUrlBox.Text = DEFAULT_DISCORD_WEBHOOK
        saveWebhookConfig()
        saveSessionStats()
        setWebhookFeedback("Đã khôi phục link Webhook mặc định!", Color3.fromRGB(130, 225, 255))
    end)

    connectSignal(UI.whToggleBtn.MouseButton1Click, function()
        webhookConfig.enabled = not webhookConfig.enabled
        saveWebhookConfig()
        saveSessionStats()
        refreshWebhookButtonsUI()
        if webhookConfig.enabled then
            sessionData.lastSentWebhookHour = getVietnamClockInfo().hourSlot
            saveSessionStats()
            setWebhookFeedback("Đã BẬT tự gửi Webhook mỗi 1 giờ (giờ VN)!", Color3.fromRGB(115, 245, 150))
        else
            setWebhookFeedback("Đã TẮT tự gửi Webhook định kỳ.", Color3.fromRGB(255, 175, 130))
        end
    end)

    connectSignal(UI.whCombineBtn.MouseButton1Click, function()
        webhookConfig.combine = not webhookConfig.combine
        saveWebhookConfig()
        saveSessionStats()
        refreshWebhookButtonsUI()
        if webhookConfig.combine then
            setWebhookFeedback("Đã BẬT Gộp Chung: các acc chung link gom vào 1 tin nhắn!", Color3.fromRGB(130, 225, 255))
        else
            setWebhookFeedback("Đã TẮT Gộp Chung: mỗi acc sẽ gửi 1 tin nhắn riêng.", Color3.fromRGB(255, 195, 130))
        end
    end)

    connectSignal(UI.whTestBtn.MouseButton1Click, function()
        local entered = normalizeWebhookUrl(UI.whUrlBox.Text or "")
        if isValidWebhookUrl(entered) and entered ~= webhookConfig.url then
            webhookConfig.url = entered
            saveWebhookConfig()
        end

        local modeDesc = webhookConfig.combine and "gộp chung" or "riêng acc này"
        setWebhookFeedback("Đang gửi báo cáo thử (" .. modeDesc .. ") tới Discord...", Color3.fromRGB(255, 220, 110))
        task.spawn(function()
            local ok, info = sendDiscordWebhookReport(true, getVietnamClockInfo(), webhookConfig.combine)
            if ok then
                setWebhookFeedback("Đã gửi thử (" .. modeDesc .. ") thành công!", Color3.fromRGB(115, 245, 150))
            else
                setWebhookFeedback("Gửi thất bại: " .. tostring(info), Color3.fromRGB(255, 95, 95))
            end
        end)
    end)

    refreshWebhookButtonsUI()

    -- Vòng lặp đồng bộ mốc 1 giờ cố định theo giờ Việt Nam (00:00, 01:00, ..., 23:00)
    local isProcessingHourlySlot = false
    task.spawn(function()
        local lastConfigReload = 0
        while isScriptActive do
            local vnNow = getVietnamClockInfo()
            local remMin = math.floor(vnNow.secsToNextHour / 60)
            local remSec = vnNow.secsToNextHour % 60

            if UI.whNextLabel then
                local modeShort = webhookConfig.combine and "Gộp chung" or "Gửi riêng"
                setTextIfChanged(UI.whNextLabel, string.format(
                    "Mốc %s (VN) • Còn %02d:%02d • %s",
                    vnNow.nextHourLabel,
                    remMin,
                    remSec,
                    modeShort
                ))
            end

            if UI.subTitle then
                local whTag = "WH TẮT"
                if webhookConfig.enabled then
                    whTag = (webhookConfig.combine and "GỘP " or "WH ") .. vnNow.nextHourLabel
                end
                setTextIfChanged(UI.subTitle, string.format("CDVN • %s • %s", tostring(LocalPlayer.Name), whTag))
            end

            if (tick() - lastConfigReload) >= 30 then
                lastConfigReload = tick()
                loadWebhookConfig()
                refreshWebhookButtonsUI()
            end

            if webhookConfig.enabled and not isProcessingHourlySlot and vnNow.hourSlot > (sessionData.lastSentWebhookHour or 0) then
                isProcessingHourlySlot = true
                local targetSlot = vnNow.hourSlot
                local milestoneClock = getVietnamClockInfo(targetSlot * 3600 - VN_UTC_OFFSET)

                loadWebhookConfig()
                refreshWebhookButtonsUI()

                task.spawn(function()
                    local waitReady = tick()
                    while not canTrackProgress and isScriptActive and (tick() - waitReady) < 10 do
                        task.wait(0.5)
                    end

                    if not isScriptActive or not webhookConfig.enabled then
                        isProcessingHourlySlot = false
                        return
                    end

                    local targetUrl = normalizeWebhookUrl(webhookConfig.url or "")
                    if not isValidWebhookUrl(targetUrl) then
                        sessionData.lastSentWebhookHour = targetSlot
                        saveSessionStats()
                        isProcessingHourlySlot = false
                        return
                    end

                    if webhookConfig.combine then
                        saveSessionStats()
                        task.wait(3.5)
                        if not isScriptActive or not webhookConfig.enabled then
                            isProcessingHourlySlot = false
                            return
                        end

                        local activeAccounts = collectSameWebhookSnapshots(targetUrl)
                        local myUidStr = tostring(LocalPlayer.UserId or LocalPlayer.Name)
                        local myRank = 1
                        for idx, acc in ipairs(activeAccounts) do
                            if tostring(acc.userId or acc.username) == myUidStr then
                                myRank = idx
                                break
                            end
                        end

                        local rankWait = math.min(20, 0.2 + (myRank - 1) * 2.8)
                        task.wait(rankWait)
                        if not isScriptActive or not webhookConfig.enabled then
                            isProcessingHourlySlot = false
                            return
                        end

                        -- Nếu tab ưu tiên hơn đang CLAIMING, đợi cho tới khi tab đó SENT hoặc FAILED (để tab dự phòng tự động tiếp quản nếu tab 1 lỗi mạng)
                        local waitClaimStart = tick()
                        while isScriptActive and (tick() - waitClaimStart) < 16 do
                            local existingLock = readWebhookHourLock(targetUrl)
                            if type(existingLock) == "table" and tonumber(existingLock.hourSlot) == targetSlot then
                                local st = existingLock.status
                                local claimedAt = tonumber(existingLock.claimedAt) or 0
                                if st == "SENT" then
                                    sessionData.lastSentWebhookHour = targetSlot
                                    saveSessionStats()
                                    setWebhookFeedback("Đã gộp chung vào mốc " .. milestoneClock.milestoneLabel, Color3.fromRGB(130, 225, 255))
                                    isProcessingHourlySlot = false
                                    return
                                elseif st == "CLAIMING" and (os.time() - claimedAt) < 18 then
                                    task.wait(1.0)
                                else
                                    break
                                end
                            else
                                break
                            end
                        end

                        writeWebhookHourLock(targetUrl, {
                            hourSlot = targetSlot,
                            ownerUid = myUidStr,
                            status = "CLAIMING",
                            claimedAt = os.time()
                        })
                        task.wait(0.35)

                        local verifyLock = readWebhookHourLock(targetUrl)
                        if type(verifyLock) == "table"
                           and tonumber(verifyLock.hourSlot) == targetSlot
                           and tostring(verifyLock.ownerUid) ~= myUidStr then
                            if verifyLock.status == "SENT" then
                                sessionData.lastSentWebhookHour = targetSlot
                                saveSessionStats()
                                setWebhookFeedback("Đã gộp chung vào mốc " .. milestoneClock.milestoneLabel, Color3.fromRGB(130, 225, 255))
                            end
                            isProcessingHourlySlot = false
                            return
                        end

                        local ok, info = sendDiscordWebhookReport(false, milestoneClock, true)
                        if ok then
                            sessionData.lastSentWebhookHour = targetSlot
                            saveSessionStats()
                            writeWebhookHourLock(targetUrl, {
                                hourSlot = targetSlot,
                                ownerUid = myUidStr,
                                status = "SENT",
                                claimedAt = os.time()
                            })
                            setWebhookFeedback("Đã gửi Gộp Chung mốc " .. milestoneClock.milestoneLabel, Color3.fromRGB(115, 245, 150))
                        else
                            writeWebhookHourLock(targetUrl, {
                                hourSlot = targetSlot,
                                ownerUid = myUidStr,
                                status = "FAILED",
                                claimedAt = 0
                            })
                            setWebhookFeedback("Lỗi gửi Gộp Chung: " .. tostring(info), Color3.fromRGB(255, 110, 110))
                            -- Nếu quá 5 phút đầu giờ vẫn mất mạng thì bỏ qua mốc này để tránh kẹt vòng lặp
                            if getVietnamClockInfo().date.min >= 5 then
                                sessionData.lastSentWebhookHour = targetSlot
                                saveSessionStats()
                            else
                                task.wait(15)
                            end
                        end
                    else
                        local staggerSec = ((LocalPlayer.UserId or 0) % 8) * 0.95 + (math.random(1, 6) / 10)
                        task.wait(staggerSec)
                        if not isScriptActive or not webhookConfig.enabled then
                            isProcessingHourlySlot = false
                            return
                        end

                        local ok, info = sendDiscordWebhookReport(false, milestoneClock, false)
                        if ok or getVietnamClockInfo().date.min >= 5 then
                            sessionData.lastSentWebhookHour = targetSlot
                            saveSessionStats()
                        end
                        if ok then
                            setWebhookFeedback("Đã gửi riêng mốc " .. milestoneClock.milestoneLabel, Color3.fromRGB(115, 245, 150))
                        else
                            setWebhookFeedback("Lỗi gửi mốc " .. milestoneClock.milestoneLabel .. ": " .. tostring(info), Color3.fromRGB(255, 110, 110))
                            task.wait(15)
                        end
                    end

                    isProcessingHourlySlot = false
                end)
            end

            task.wait(1)
        end
    end)
end

initWebhookModule()

-- ============================================================
--      KIỂM TRA GAMEPASS NHANH (TỐI ĐA 1.2 GIÂY)
-- ============================================================
local cachedGamePassOwnership = nil

local function checkUserOwnsGamePassFast()
    if cachedGamePassOwnership ~= nil then
        return cachedGamePassOwnership
    end

    local result = false
    local finishedCount = 0
    local totalPasses = #GAMEPASS_IDS

    for _, passId in ipairs(GAMEPASS_IDS) do
        task.spawn(function()
            local ok, owns = pcall(function()
                return MarketplaceService:UserOwnsGamePassAsync(LocalPlayer.UserId, passId)
            end)
            if ok and owns == true then
                result = true
            end
            finishedCount = finishedCount + 1
        end)
    end

    local waitStart = tick()
    while finishedCount < totalPasses and not result and (tick() - waitStart) < 1.2 do
        task.wait(0.05)
    end

    cachedGamePassOwnership = result
    return result
end

task.spawn(checkUserOwnsGamePassFast)

-- ============================================================
--   PHẦN BẤM NÚT GHẾ ĐA TẦNG & CACHE QUÉT GHẾ SIÊU NHẸ CPU
-- ============================================================
local isLeavingSeat = false
local isScanningSeats = false
local lastFallbackWorkspaceScan = 0
local seatCacheByKey = {}

local function getSeatCoordKey(pos)
    return string.format("%d_%d_%d", math.floor(pos.X + 0.5), math.floor(pos.Y + 0.5), math.floor(pos.Z + 0.5))
end

local function getPromptWorldPosition(prompt)
    if not prompt or not prompt.Parent then return nil end
    local parent = prompt.Parent

    if parent:IsA("BasePart") then
        return parent.Position
    elseif parent:IsA("Attachment") then
        return parent.WorldPosition
    elseif parent:IsA("Model") then
        local ok, cf = pcall(function() return parent:GetPivot() end)
        if ok and cf then return cf.Position end
    end

    local ancPart = prompt:FindFirstAncestorWhichIsA("BasePart")
    if ancPart then return ancPart.Position end

    local ancModel = prompt:FindFirstAncestorWhichIsA("Model")
    if ancModel then
        local ok, cf = pcall(function() return ancModel:GetPivot() end)
        if ok and cf then return cf.Position end
    end

    return nil
end

local function isLocalCharacterSeated()
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    return hum ~= nil and (hum.Sit or hum.SeatPart ~= nil)
end

-- Ngăn kích hoạt kép làm nhân vật vừa ngồi xuống đã bị bấm đứng dậy
local function safeFirePrompt(prompt)
    if isLeavingSeat or isLocalCharacterSeated() then return end
    if not prompt or not prompt:IsA("ProximityPrompt") or not prompt.Enabled then return end

    pcall(function()
        prompt.HoldDuration = 0
        prompt.RequiresLineOfSight = false
        prompt.MaxActivationDistance = 30
    end)

    if fireproximityprompt then
        pcall(function() fireproximityprompt(prompt) end)
    end

    task.spawn(function()
        task.wait(0.03)
        if isLeavingSeat or isLocalCharacterSeated() or not prompt.Parent then return end
        pcall(function()
            prompt:InputHoldBegin()
            task.wait(0.04)
            if not isLeavingSeat and not isLocalCharacterSeated() and prompt.Parent then
                prompt:InputHoldEnd()
            end
        end)
    end)

    if VirtualInputManager then
        task.spawn(function()
            task.wait(0.05)
            if isLeavingSeat or isLocalCharacterSeated() or not prompt.Parent then return end
            pcall(function()
                local key = prompt.KeyboardKeyCode
                if not key or key == Enum.KeyCode.Unknown then
                    key = Enum.KeyCode.E
                end
                VirtualInputManager:SendKeyEvent(true, key, false, game)
                task.wait(0.03)
                VirtualInputManager:SendKeyEvent(false, key, false, game)
            end)
        end)
    end
end

connectSignal(LocalPlayer.Idled, function()
    pcall(function()
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.zero)
    end)
end)

local function isOtherPlayerAtSeat(centerPos)
    for _, plr in ipairs(Players:GetPlayers()) do
        if plr ~= LocalPlayer and plr.Character then
            local hrp = plr.Character:FindFirstChild("HumanoidRootPart")
            local hum = plr.Character:FindFirstChildOfClass("Humanoid")
            if hrp and hum and hum.Health > 0 then
                local dist = (hrp.Position - centerPos).Magnitude
                if (hum.Sit or hum.SeatPart ~= nil) and dist <= 6.5 then
                    return true
                elseif dist <= 4.2 then
                    return true
                end
            end
        end
    end
    return false
end

local function isTrulySeatedAtPosition(targetPos)
    local char = LocalPlayer.Character
    if not char then return false end
    local humanoid = char:FindFirstChildOfClass("Humanoid")
    local rootPart = char:FindFirstChild("HumanoidRootPart")
    if not humanoid or not rootPart or humanoid.Health <= 0 then return false end

    local seatPart = humanoid.SeatPart
    if seatPart and (seatPart:IsA("Seat") or seatPart:IsA("VehicleSeat")) then
        if seatPart.Occupant == humanoid then
            if not targetPos or (seatPart.Position - targetPos).Magnitude <= 10.5 then
                return true
            end
        end
    end

    if targetPos and humanoid.Sit and not isOtherPlayerAtSeat(targetPos) then
        local cached = seatCacheByKey[getSeatCoordKey(targetPos)]
        if cached and type(cached.seats) == "table" then
            for _, part in ipairs(cached.seats) do
                if part and part.Parent and part.Occupant == humanoid then
                    return true
                end
            end
        end

        local okBounds, parts = pcall(function()
            return Workspace:GetPartBoundsInRadius(targetPos, 10.5)
        end)
        if okBounds and type(parts) == "table" then
            for _, part in ipairs(parts) do
                if (part:IsA("Seat") or part:IsA("VehicleSeat")) and part.Occupant == humanoid then
                    return true
                end
            end
        end
    end

    return false
end

local function isSeatedAtTargetList(seatList)
    for idx, pos in ipairs(seatList) do
        if isTrulySeatedAtPosition(pos) then
            return true, idx
        end
    end
    return false, nil
end

local function forceLeaveCurrentSeat()
    isLeavingSeat = true
    local character = LocalPlayer.Character
    if not character then
        isLeavingSeat = false
        return
    end
    local humanoid = character:FindFirstChildOfClass("Humanoid")
    local rootPart = character:FindFirstChild("HumanoidRootPart")

    for attempt = 1, 12 do
        if not humanoid or not humanoid.Parent then break end

        pcall(function()
            humanoid.Jump = true
            humanoid:ChangeState(Enum.HumanoidStateType.Jumping)
            if VirtualInputManager then
                VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
                task.wait(0.03)
                VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.Space, false, game)
            end

            -- Chỉ hủy đúng SeatWeld gắn với nhân vật, tuyệt đối không hủy Weld cấu trúc của mô hình ghế trên map
            local seatPart = humanoid.SeatPart
            if seatPart then
                for _, child in ipairs(seatPart:GetChildren()) do
                    if child.Name == "SeatWeld" then
                        child:Destroy()
                    elseif child:IsA("JointInstance") or child:IsA("WeldConstraint") then
                        local p0, p1 = child.Part0, child.Part1
                        if (p0 and p0:IsDescendantOf(character)) or (p1 and p1:IsDescendantOf(character)) then
                            child:Destroy()
                        end
                    end
                end
            end
            for _, desc in ipairs(character:GetDescendants()) do
                if desc.Name == "SeatWeld" then desc:Destroy() end
            end
            humanoid.Sit = false
        end)

        if rootPart then
            pcall(function()
                rootPart.Anchored = false
                rootPart.AssemblyLinearVelocity = Vector3.zero
                local safePos = rootPart.Position + Vector3.new(0, 18, 0)
                character:PivotTo(CFrame.new(safePos))
                rootPart.CFrame = CFrame.new(safePos)
            end)
        end

        task.wait(0.06)
        if humanoid.SeatPart == nil and not humanoid.Sit then
            break
        end
    end

    task.wait(0.2)
    isLeavingSeat = false
end

local function indexAllKnownSeatsFromWorkspace()
    local buckets = {}
    for _, pos in ipairs(ALL_KNOWN_SEAT_LOCATIONS) do
        local key = getSeatCoordKey(pos)
        buckets[key] = { pos = pos, seats = {}, promptsWithDist = {}, seenSeats = {}, seenPrompts = {} }
    end

    for _, desc in ipairs(Workspace:GetDescendants()) do
        if desc:IsA("Seat") or desc:IsA("VehicleSeat") then
            local sPos = desc.Position
            for _, b in pairs(buckets) do
                if not b.seenSeats[desc] and (sPos - b.pos).Magnitude <= 10.0 then
                    b.seenSeats[desc] = true
                    table.insert(b.seats, desc)
                end
            end
        elseif desc:IsA("ProximityPrompt") and desc.Enabled then
            local pPos = getPromptWorldPosition(desc)
            if pPos then
                for _, b in pairs(buckets) do
                    if not b.seenPrompts[desc] then
                        local d = (pPos - b.pos).Magnitude
                        if d <= CONFIG.PROMPT_SCAN_RADIUS then
                            b.seenPrompts[desc] = true
                            table.insert(b.promptsWithDist, { prompt = desc, dist = d })
                        end
                    end
                end
            end
        end
    end

    local nowTick = tick()
    for key, b in pairs(buckets) do
        if #b.seats > 0 or #b.promptsWithDist > 0 then
            table.sort(b.promptsWithDist, function(a, c) return a.dist < c.dist end)
            local prompts = {}
            for _, item in ipairs(b.promptsWithDist) do
                table.insert(prompts, item.prompt)
            end
            seatCacheByKey[key] = {
                seats = b.seats,
                prompts = prompts,
                lastScan = nowTick
            }
        end
    end
end

local function scanSeatsAndPromptsNear(centerPos, humanoid)
    local key = getSeatCoordKey(centerPos)
    local cached = seatCacheByKey[key]
    local nowTick = tick()

    if cached and (nowTick - cached.lastScan) < 1.5 then
        local validSeats = {}
        local validPrompts = {}
        for _, s in ipairs(cached.seats) do
            if s and s.Parent then
                if s.Occupant ~= nil and s.Occupant ~= humanoid then
                    return "OCCUPIED", {}, {}
                end
                table.insert(validSeats, s)
            end
        end
        for _, p in ipairs(cached.prompts) do
            if p and p.Parent and p.Enabled then
                table.insert(validPrompts, p)
            end
        end
        if #validSeats > 0 or #validPrompts > 0 then
            return "OK", validSeats, validPrompts
        end
    end

    local nearbySeats = {}
    local promptsWithDist = {}
    local seenSeats = {}
    local seenPrompts = {}
    local seenModels = {}

    local function collectPromptObj(pr)
        if pr:IsA("ProximityPrompt") and pr.Enabled and not seenPrompts[pr] then
            local pPos = getPromptWorldPosition(pr)
            if pPos then
                local d = (pPos - centerPos).Magnitude
                if d <= CONFIG.PROMPT_SCAN_RADIUS then
                    seenPrompts[pr] = true
                    table.insert(promptsWithDist, { prompt = pr, dist = d })
                end
            end
        end
    end

    local okBounds, parts = pcall(function()
        return Workspace:GetPartBoundsInRadius(centerPos, CONFIG.PROMPT_SCAN_RADIUS)
    end)

    if okBounds and type(parts) == "table" and #parts > 0 then
        for _, part in ipairs(parts) do
            if (part:IsA("Seat") or part:IsA("VehicleSeat")) and not seenSeats[part] then
                if (part.Position - centerPos).Magnitude <= 10.0 then
                    if part.Occupant ~= nil and part.Occupant ~= humanoid then
                        return "OCCUPIED", nearbySeats, {}
                    end
                    seenSeats[part] = true
                    table.insert(nearbySeats, part)
                end
            end

            for _, child in ipairs(part:GetChildren()) do
                collectPromptObj(child)
                if child:IsA("Attachment") then
                    for _, grand in ipairs(child:GetChildren()) do
                        collectPromptObj(grand)
                    end
                end
            end

            local parentModel = part:FindFirstAncestorOfClass("Model")
            if parentModel and parentModel ~= Workspace and not seenModels[parentModel] then
                seenModels[parentModel] = true
                for _, desc in ipairs(parentModel:GetDescendants()) do
                    if (desc:IsA("Seat") or desc:IsA("VehicleSeat")) and not seenSeats[desc] then
                        if (desc.Position - centerPos).Magnitude <= 10.0 then
                            if desc.Occupant ~= nil and desc.Occupant ~= humanoid then
                                return "OCCUPIED", nearbySeats, {}
                            end
                            seenSeats[desc] = true
                            table.insert(nearbySeats, desc)
                        end
                    else
                        collectPromptObj(desc)
                    end
                end
            end
        end
    end

    -- Quét dự phòng cho ghế CanQuery = false tối đa 1 lần / 8 giây và đánh chỉ mục cho cả 14 tọa độ cùng lúc
    if #nearbySeats == 0 and #promptsWithDist == 0 and (nowTick - lastFallbackWorkspaceScan) >= 8.0 then
        lastFallbackWorkspaceScan = nowTick
        indexAllKnownSeatsFromWorkspace()
        local indexed = seatCacheByKey[key]
        if indexed then
            for _, s in ipairs(indexed.seats) do
                if s.Occupant ~= nil and s.Occupant ~= humanoid then
                    return "OCCUPIED", {}, {}
                end
            end
            return "OK", indexed.seats, indexed.prompts
        end
    end

    table.sort(promptsWithDist, function(a, b)
        return a.dist < b.dist
    end)

    local promptsToFire = {}
    for _, item in ipairs(promptsWithDist) do
        table.insert(promptsToFire, item.prompt)
    end

    if #nearbySeats > 0 or #promptsToFire > 0 then
        seatCacheByKey[key] = {
            seats = nearbySeats,
            prompts = promptsToFire,
            lastScan = nowTick
        }
    end

    return "OK", nearbySeats, promptsToFire
end

local function checkAndFireSeatPrompt(centerPos)
    local char = LocalPlayer.Character
    if not char then return "STREAMING" end
    local rootPart = char:FindFirstChild("HumanoidRootPart")
    local humanoid = char:FindFirstChildOfClass("Humanoid")
    if not rootPart or not humanoid or humanoid.Health <= 0 then return "STREAMING" end

    if isOtherPlayerAtSeat(centerPos) then
        return "OCCUPIED"
    end

    local scanStatus, nearbySeats, promptsToFire = scanSeatsAndPromptsNear(centerPos, humanoid)
    if scanStatus == "OCCUPIED" then
        return "OCCUPIED"
    end

    if #nearbySeats > 0 then
        local targetSeat = nearbySeats[1]
        pcall(function()
            rootPart.Anchored = false
            rootPart.AssemblyLinearVelocity = Vector3.zero
            rootPart.CFrame = targetSeat.CFrame * CFrame.new(0, 0.8, 0)
            if firetouchinterest then
                firetouchinterest(rootPart, targetSeat, 0)
                firetouchinterest(rootPart, targetSeat, 1)
            end
        end)
    end

    if #promptsToFire > 0 then
        safeFirePrompt(promptsToFire[1])
        return "FREE"
    end

    if #nearbySeats > 0 then
        return "FREE"
    end

    return "STREAMING"
end

local function teleportSafelyToSeat(targetPosition)
    local char = LocalPlayer.Character
    if not char then return false end
    local rootPart = char:FindFirstChild("HumanoidRootPart")
    local humanoid = char:FindFirstChildOfClass("Humanoid")
    if not rootPart or not humanoid or humanoid.Health <= 0 then return false end

    humanoid.PlatformStand = false
    rootPart.AssemblyLinearVelocity = Vector3.zero
    rootPart.AssemblyAngularVelocity = Vector3.zero

    local targetCFrame = CFrame.new(targetPosition + Vector3.new(0, CONFIG.HEIGHT_OFFSET, 0))
    -- Giữ Anchored tạm thời trong lúc chờ tải map để không bị rơi xuyên sàn ở ghế trên cao (Y = 133)
    rootPart.Anchored = true
    char:PivotTo(targetCFrame)
    rootPart.CFrame = targetCFrame

    pcall(function()
        LocalPlayer:RequestStreamAroundAsync(targetPosition, 1.2)
    end)

    if rootPart and rootPart.Parent then
        rootPart.Anchored = false
        rootPart.AssemblyLinearVelocity = Vector3.zero
        rootPart.AssemblyAngularVelocity = Vector3.zero
        char:PivotTo(targetCFrame)
        rootPart.CFrame = targetCFrame
    end
    task.wait(0.1)
    return true
end

local currentRoutineId = 0
local hopSessionId = 0
local isTeleporting = false
local teleportFailedSignal = false
local isAutoRejoining = false
local isBlockedByOtherDevice = earlyBlockedBy273

local function attemptSeatAtLocation(seatPos, routineId, waitMultiplier)
    if isTrulySeatedAtPosition(seatPos) then
        return "SEATED"
    end

    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    if not hum or hum.Health <= 0 then
        return "ABORT"
    end
    if hum.SeatPart ~= nil or hum.Sit then
        forceLeaveCurrentSeat()
    end

    isLeavingSeat = false
    local mult = waitMultiplier or 1.0

    if not teleportSafelyToSeat(seatPos) then
        return "ABORT"
    end
    task.wait(0.08)

    if isOtherPlayerAtSeat(seatPos) then
        return "OCCUPIED"
    end

    local startTime = tick()
    local baseMaxWait = CONFIG.MAX_WAIT_PER_SEAT * mult
    local streamMaxWait = baseMaxWait + (CONFIG.STREAM_EXTRA_WAIT or 1.15)
    local lastState = "STREAMING"

    while true do
        local elapsed = tick() - startTime
        local limit = (lastState == "STREAMING") and streamMaxWait or baseMaxWait
        if elapsed >= limit then break end

        if routineId ~= currentRoutineId or not isScriptActive or isAutoRejoining or isBlockedByOtherDevice then
            return "ABORT"
        end

        local curChar = LocalPlayer.Character
        local curHum = curChar and curChar:FindFirstChildOfClass("Humanoid")
        if not curHum or curHum.Health <= 0 then
            return "ABORT"
        end

        if isTrulySeatedAtPosition(seatPos) then
            return "SEATED"
        end

        local hrp = curChar:FindFirstChild("HumanoidRootPart")
        if hrp and (hrp.Position - seatPos).Magnitude > 5.0 then
            hrp.Anchored = false
            hrp.AssemblyLinearVelocity = Vector3.zero
            hrp.CFrame = CFrame.new(seatPos + Vector3.new(0, CONFIG.HEIGHT_OFFSET, 0))
        end

        local seatState = checkAndFireSeatPrompt(seatPos)
        lastState = seatState

        if seatState == "OCCUPIED" then
            if isTrulySeatedAtPosition(seatPos) then
                return "SEATED"
            end
            return "OCCUPIED"
        end

        task.wait(0.14)

        if isTrulySeatedAtPosition(seatPos) then
            return "SEATED"
        end
    end

    if isTrulySeatedAtPosition(seatPos) then
        return "SEATED"
    end
    return lastState
end

-- ============================================================
--  SERVER HOPPING TỐI ƯU MULTI-TAB (CHỐNG NGẮT KẾT NỐI GÂY LỖI 2)
-- ============================================================
local hopToLowestServer

local function dismissTeleportErrorModalIfConnected()
    if isNetworkClientDisconnected() then return end
    local errCode, combinedText, promptVisible, promptFrame = readCurrentErrorPromptInfo()
    if isOtherDeviceLoginError(errCode, combinedText) then return end

    pcall(function() GuiService:ClearError() end)
    if promptVisible and promptFrame then
        task.wait(0.04)
        local _, _, stillVis, stillFrame = readCurrentErrorPromptInfo()
        if stillVis and stillFrame then
            local cancelBtn = findModalButton(stillFrame, "CANCEL")
            if cancelBtn then
                clickModalButton(cancelBtn)
            end
        end
    end
end

connectSignal(LocalPlayer.OnTeleport, function(tpState)
    saveSessionStats()
    setupAutoExecuteOnTeleport(false)
    if tpState == Enum.TeleportState.Failed then
        teleportFailedSignal = true
    end
end)

connectSignal(TeleportService.TeleportInitFailed, function(player)
    if player ~= LocalPlayer then return end
    teleportFailedSignal = true
    task.spawn(function()
        task.wait(0.2)
        dismissTeleportErrorModalIfConnected()
    end)
end)

local function shuffleTopRange(list, topCount)
    local limit = math.min(#list, topCount)
    for i = limit, 2, -1 do
        local j = math.random(1, i)
        list[i], list[j] = list[j], list[i]
    end
end

local function fetchPublicServersOnce(cursor)
    return SharedHop.fetchPageFromApi(cursor, "Asc")
end

hopToLowestServer = function()
    if isTeleporting or isAutoRejoining or isBlockedByOtherDevice then return end
    isTeleporting = true
    hopSessionId = hopSessionId + 1
    local myHopId = hopSessionId

    local placeId = TARGET_PLACE_ID
    local currentJobId = game.JobId

    if currentJobId and currentJobId ~= "" then
        SharedHop.markBlacklisted(currentJobId)
    end

    updateStatus("Đang lấy server từ Cache chung & Hop nhanh...")
    saveSessionStats()
    setupAutoExecuteOnTeleport(false)

    task.spawn(function()
        task.wait(math.random(15, 45) / 100)

        local emptyRetries = 0

        while isScriptActive and myHopId == hopSessionId and not isBlockedByOtherDevice and not isAutoRejoining do
            local fetchStatus, candidateServers, waitHint = SharedHop.getCandidatesFast(currentJobId)

            if myHopId ~= hopSessionId then break end

            if fetchStatus == "OFFLINE" then
                updateStatus("Đang chờ kết nối mạng ổn định (2.5s)...")
                task.wait(2.5)
            elseif fetchStatus == "RATELIMIT" or fetchStatus == "RATELIMIT_COOLDOWN" then
                local cd = math.max(4, tonumber(waitHint) or 6)
                updateStatus(string.format("API 429 (chờ %ds) • Hop nhanh qua Roblox...", cd))
                dismissTeleportErrorModalIfConnected()
                teleportFailedSignal = false
                pcall(function()
                    TeleportService:Teleport(placeId, LocalPlayer)
                end)
                local w0 = tick()
                while (tick() - w0) < math.min(6.0, cd)
                    and not teleportFailedSignal
                    and isScriptActive
                    and myHopId == hopSessionId
                    and not isBlockedByOtherDevice
                    and not isAutoRejoining do
                    task.wait(0.2)
                end
                if teleportFailedSignal then
                    dismissTeleportErrorModalIfConnected()
                    task.wait(1.2)
                end
            elseif type(candidateServers) == "table" and #candidateServers > 0 then
                emptyRetries = 0
                table.sort(candidateServers, function(a, b)
                    return (tonumber(a.playing) or 0) < (tonumber(b.playing) or 0)
                end)

                shuffleTopRange(candidateServers, 10)

                local triedInBatch = 0
                for _, chosenServer in ipairs(candidateServers) do
                    if not isScriptActive or myHopId ~= hopSessionId or isBlockedByOtherDevice or isAutoRejoining then return end

                    local latestBl = SharedHop.readSharedBlacklist()
                    if not latestBl[chosenServer.id] then
                        SharedHop.markBlacklisted(chosenServer.id)
                        dismissTeleportErrorModalIfConnected()

                        triedInBatch = triedInBatch + 1
                        teleportFailedSignal = false
                        saveSessionStats(chosenServer.id)
                        updateStatus(string.format(
                            "Hop nhanh #%d (%d/%d người • %s)...",
                            triedInBatch,
                            tonumber(chosenServer.playing) or 0,
                            tonumber(chosenServer.maxPlayers) or 0,
                            (fetchStatus == "CACHE_OK" or fetchStatus == "STALE_OK") and "Cache" or "API"
                        ))

                        local okTp = pcall(function()
                            TeleportService:TeleportToPlaceInstance(placeId, chosenServer.id, LocalPlayer)
                        end)

                        if okTp then
                            local waitStart = tick()
                            local maxTpWait = CONFIG.HOP_WAIT_PER_SERVER or 6.0
                            while (tick() - waitStart) < maxTpWait
                                and not teleportFailedSignal
                                and isScriptActive
                                and myHopId == hopSessionId
                                and not isBlockedByOtherDevice
                                and not isAutoRejoining do
                                task.wait(0.15)
                            end
                        end

                        if myHopId ~= hopSessionId then return end

                        if teleportFailedSignal then
                            dismissTeleportErrorModalIfConnected()
                            task.wait(0.55)
                        else
                            task.wait(0.45)
                        end

                        if triedInBatch >= 6 then
                            break
                        end
                    end
                end
            else
                emptyRetries = emptyRetries + 1
                if emptyRetries >= 2 then
                    emptyRetries = 0
                    dismissTeleportErrorModalIfConnected()
                    updateStatus("Hết server mới trong 5p • Hop ngẫu nhiên...")
                    teleportFailedSignal = false
                    pcall(function()
                        TeleportService:Teleport(placeId, LocalPlayer)
                    end)
                    local w0 = tick()
                    while (tick() - w0) < 5.5
                        and not teleportFailedSignal
                        and isScriptActive
                        and myHopId == hopSessionId
                        and not isBlockedByOtherDevice
                        and not isAutoRejoining do
                        task.wait(0.2)
                    end
                else
                    task.wait(0.6)
                end
            end
        end

        if myHopId == hopSessionId and not isAutoRejoining and not isBlockedByOtherDevice then
            isTeleporting = false
        end
    end)
end

-- ============================================================
--  AUTO REJOIN ĐA TẦNG (FIX LỖI 2 + LỖI 277 + SHUTDOWN, CHẶN 273)
-- ============================================================
local function initAutoRejoinModule()
    local isEvaluatingDisconnect = false

    local function isDisconnectOrErrorActive(errCode, combinedText, promptVisible)
        if isNetworkClientDisconnected() then
            return true
        end
        if promptVisible then
            return true
        end
        -- Nếu vẫn còn kết nối tới Server và KHÔNG có bảng lỗi nào hiển thị:
        -- bỏ qua mã TeleportFailure cũ còn lưu trong GuiService để không tự kích hoạt Rejoin nhầm!
        if errCode ~= nil then
            local okEnum, okCode = pcall(function() return Enum.ConnectionError.OK end)
            if okEnum and errCode ~= okCode then
                if isTeleportInitOnlyErrorCode(errCode) then
                    return false
                end
                return true
            end
        end
        if type(combinedText) == "string" and combinedText:gsub("%s+", "") ~= "" then
            if isConnectionOrTeleportFailedError(errCode, combinedText) and not promptVisible then
                return false
            end
            return true
        end
        return false
    end

    local function tryCheckInternetAndPickServer()
        local fetchStatus, serverList = fetchPublicServersOnce("")
        if fetchStatus == "OFFLINE" then
            local httpReq = getRequestFunction()
            if httpReq then
                local ok, resp = pcall(function()
                    return httpReq({ Url = "https://www.roblox.com/favicon.ico", Method = "GET" })
                end)
                if ok and type(resp) == "table" and (tonumber(resp.StatusCode) or 0) > 0 then
                    return true, nil
                end
            end
            return false, nil
        end

        if fetchStatus == "OK" and type(serverList) == "table" then
            local otherTabs = getOtherTabsActiveServers()
            local sharedBl = SharedHop.readSharedBlacklist()
            local preferred = {}
            local fallback = {}

            for _, srv in ipairs(serverList) do
                if type(srv) == "table" and srv.id and srv.id ~= game.JobId then
                    local playing = tonumber(srv.playing) or 0
                    local maxP = tonumber(srv.maxPlayers) or 0
                    if playing > 0 and playing < (maxP - 1) then
                        if otherTabs[srv.id] or sharedBl[srv.id] then
                            table.insert(fallback, srv)
                        else
                            table.insert(preferred, srv)
                        end
                    end
                end
            end

            local pool = (#preferred > 0) and preferred or fallback
            if #pool > 0 then
                table.sort(pool, function(a, b)
                    return (tonumber(a.playing) or 0) < (tonumber(b.playing) or 0)
                end)
                local pickMax = math.min(#pool, 8)
                local picked = pool[math.random(1, pickMax)]
                return true, picked and picked.id or nil
            end
        end

        return true, nil
    end

    local function abortIfOtherDeviceLogin()
        local errCode, combinedText = readCurrentErrorPromptInfo()
        if isOtherDeviceLoginError(errCode, combinedText) then
            isBlockedByOtherDevice = true
            isAutoRejoining = false
            isTeleporting = true
            hopSessionId = hopSessionId + 1
            saveSessionStats()
            updateStatus("Máy khác đang vào acc (Lỗi 273) - Dừng Rejoin!")
            return true
        end
        return false
    end

    local function handleDisconnectEvent()
        if not CONFIG.AUTO_REJOIN_ENABLED or not isScriptActive or isBlockedByOtherDevice or isAutoRejoining or isEvaluatingDisconnect then
            return
        end

        isEvaluatingDisconnect = true
        task.spawn(function()
            task.wait(0.55)
            local errCode, combinedText, promptVisible, promptFrame = readCurrentErrorPromptInfo()

            if combinedText:gsub("%s+", "") == "" and (promptVisible or isNetworkClientDisconnected()) then
                task.wait(0.55)
                errCode, combinedText, promptVisible, promptFrame = readCurrentErrorPromptInfo()
            end

            if not isDisconnectOrErrorActive(errCode, combinedText, promptVisible) then
                isEvaluatingDisconnect = false
                return
            end

            if isOtherDeviceLoginError(errCode, combinedText) then
                isBlockedByOtherDevice = true
                isAutoRejoining = false
                isEvaluatingDisconnect = false
                isTeleporting = true
                hopSessionId = hopSessionId + 1
                saveSessionStats()
                updateStatus("Máy khác đang vào acc (Lỗi 273) - Dừng Rejoin!")
                return
            end

            -- Nếu vẫn đang kết nối tới server hiện tại mà chỉ gặp bảng lỗi không nhảy được sang server khác -> đóng bảng lỗi, KHÔNG Rejoin
            if not isNetworkClientDisconnected() and isConnectionOrTeleportFailedError(errCode, combinedText) then
                teleportFailedSignal = true
                dismissTeleportErrorModalIfConnected()
                isEvaluatingDisconnect = false
                return
            end

            if isAutoRejoining then
                isEvaluatingDisconnect = false
                return
            end

            isAutoRejoining = true
            isEvaluatingDisconnect = false
            isTeleporting = true
            hopSessionId = hopSessionId + 1
            currentRoutineId = currentRoutineId + 1
            isScanningSeats = false

            local isShutdown = isServerShutdownError(errCode, combinedText)
            local isConnFail2 = isConnectionOrTeleportFailedError(errCode, combinedText)
            local reasonLabel = isShutdown and "Server Shutdown"
                or (isConnFail2 and "Lỗi kết nối (2)")
                or "Mất kết nối (277)"

            saveSessionStats()
            setupAutoExecuteOnTeleport(false)

            local tabStagger = ((LocalPlayer.UserId or 0) % 5) * 0.45
            local initialDelay = (CONFIG.AUTO_REJOIN_DELAY or 3.5) + tabStagger + (math.random(5, 15) / 10)
            updateStatus(string.format("%s! Chuẩn bị Rejoin sau %.1fs...", reasonLabel, initialDelay))

            local waitEnd = tick() + initialDelay
            while tick() < waitEnd and isScriptActive and not isBlockedByOtherDevice do
                if abortIfOtherDeviceLogin() then return end
                task.wait(0.35)
            end

            local attempt = 0
            local consecutiveOfflineChecks = 0

            while isScriptActive and not isBlockedByOtherDevice do
                if abortIfOtherDeviceLogin() then return end

                local isOnline, freshServerId = tryCheckInternetAndPickServer()

                if not isOnline and consecutiveOfflineChecks < 2 then
                    consecutiveOfflineChecks = consecutiveOfflineChecks + 1
                    updateStatus(reasonLabel .. " - Chờ mạng ổn định (" .. tostring(consecutiveOfflineChecks) .. "/2)...")
                    local offlineEnd = tick() + 3.0
                    while tick() < offlineEnd and isScriptActive and not isBlockedByOtherDevice do
                        if abortIfOtherDeviceLogin() then return end
                        task.wait(0.5)
                    end
                else
                    consecutiveOfflineChecks = 0
                    attempt = attempt + 1
                    saveSessionStats(freshServerId)
                    setupAutoExecuteOnTeleport(false)

                    local curCode, curText, curVisible, latestPrompt = readCurrentErrorPromptInfo()
                    if isOtherDeviceLoginError(curCode, curText) then
                        abortIfOtherDeviceLogin()
                        return
                    end

                    updateStatus(string.format("%s! Đang tự Rejoin (lần %d)...", reasonLabel, attempt))

                    if isShutdown then
                        pcall(function() GuiService:ClearError() end)
                        if freshServerId then
                            pcall(function()
                                TeleportService:TeleportToPlaceInstance(TARGET_PLACE_ID, freshServerId, LocalPlayer)
                            end)
                            task.wait(3.5)
                        end
                        if not isScriptActive or abortIfOtherDeviceLogin() then return end
                        pcall(function()
                            TeleportService:Teleport(TARGET_PLACE_ID, LocalPlayer)
                        end)
                        task.wait(2.5)
                        local _, _, stillVis, stillPrompt = readCurrentErrorPromptInfo()
                        if stillVis and stillPrompt then
                            local rBtn = findModalButton(stillPrompt, "RETRY")
                            if rBtn then clickModalButton(rBtn) end
                        end

                    elseif isConnFail2 then
                        if attempt == 1 and curVisible and latestPrompt then
                            local retryBtn = findModalButton(latestPrompt, "RETRY")
                            if retryBtn then
                                clickModalButton(retryBtn)
                                task.wait(3.5)
                            end
                        end

                        if not isScriptActive or abortIfOtherDeviceLogin() then return end

                        pcall(function() GuiService:ClearError() end)
                        if not isNetworkClientDisconnected() then
                            local _, _, stillVis, stillPrompt = readCurrentErrorPromptInfo()
                            if stillVis and stillPrompt then
                                local cancelBtn = findModalButton(stillPrompt, "CANCEL")
                                if cancelBtn then
                                    clickModalButton(cancelBtn)
                                    task.wait(0.6)
                                end
                            end
                        end

                        if freshServerId then
                            pcall(function()
                                TeleportService:TeleportToPlaceInstance(TARGET_PLACE_ID, freshServerId, LocalPlayer)
                            end)
                            task.wait(3.5)
                        end

                        if not isScriptActive or abortIfOtherDeviceLogin() then return end

                        pcall(function()
                            TeleportService:Teleport(TARGET_PLACE_ID, LocalPlayer)
                        end)

                        if attempt >= 2 then
                            task.wait(1.5)
                            local _, _, stillVis2, stillPrompt2 = readCurrentErrorPromptInfo()
                            if stillVis2 and stillPrompt2 then
                                local rBtn = findModalButton(stillPrompt2, "RETRY")
                                if rBtn then clickModalButton(rBtn) end
                            end
                        end

                    else
                        if curVisible and latestPrompt then
                            local retryBtn = findModalButton(latestPrompt, "RETRY")
                            if retryBtn then
                                clickModalButton(retryBtn)
                                task.wait(3.5)
                            end
                        end

                        if not isScriptActive or abortIfOtherDeviceLogin() then return end

                        pcall(function() GuiService:ClearError() end)
                        if freshServerId then
                            pcall(function()
                                TeleportService:TeleportToPlaceInstance(TARGET_PLACE_ID, freshServerId, LocalPlayer)
                            end)
                            task.wait(3.5)
                        end

                        if not isScriptActive or abortIfOtherDeviceLogin() then return end

                        pcall(function()
                            TeleportService:Teleport(TARGET_PLACE_ID, LocalPlayer)
                        end)
                    end

                    local retryWait = (CONFIG.AUTO_REJOIN_RETRY_INTERVAL or 5) + (math.random(5, 20) / 10)
                    local retryEnd = tick() + retryWait
                    while tick() < retryEnd and isScriptActive and not isBlockedByOtherDevice do
                        if abortIfOtherDeviceLogin() then return end
                        task.wait(0.5)
                    end
                end
            end
        end)
    end

    pcall(function()
        connectSignal(GuiService.ErrorMessageChanged, function()
            handleDisconnectEvent()
        end)
    end)

    if NetworkClient then
        pcall(function()
            connectSignal(NetworkClient.ChildRemoved, function(child)
                if child and child:IsA("ClientReplicator") then
                    handleDisconnectEvent()
                end
            end)
        end)
    end

    task.spawn(function()
        pcall(function()
            local promptGui = CoreGui:WaitForChild("RobloxPromptGui", 15)
            local overlay = promptGui and promptGui:WaitForChild("promptOverlay", 15)
            if not overlay or not isScriptActive then return end

            local function bindPrompt(child)
                if child and child:IsA("GuiObject") and (child.Name == "ErrorPrompt" or child:FindFirstChild("MessageArea")) then
                    if child.Visible then
                        handleDisconnectEvent()
                    end
                    connectSignal(child:GetPropertyChangedSignal("Visible"), function()
                        if child.Visible then
                            handleDisconnectEvent()
                        end
                    end)
                end
            end

            for _, existingChild in ipairs(overlay:GetChildren()) do
                bindPrompt(existingChild)
            end

            connectSignal(overlay.ChildAdded, function(child)
                bindPrompt(child)
            end)
        end)
    end)

    task.spawn(function()
        task.wait(2.5)
        while isScriptActive and not isBlockedByOtherDevice do
            task.wait(1.5)
            if CONFIG.AUTO_REJOIN_ENABLED and not isAutoRejoining and not isEvaluatingDisconnect then
                local errCode, combinedText, promptVisible = readCurrentErrorPromptInfo()
                if isDisconnectOrErrorActive(errCode, combinedText, promptVisible) then
                    handleDisconnectEvent()
                end
            end
        end
    end)
end

initAutoRejoinModule()

-- ============================================================
--   CLICK MÀN HÌNH CHỜ (GỘP 1 LƯỢT QUÉT & CHỐNG NHẤP NHÁY CHỒNG LUỒNG)
-- ============================================================
local isClickingIntro = false

local function clickChatIconNonBlocking()
    if isClickingIntro then return end
    isClickingIntro = true

    task.spawn(function()
        pcall(function()
            local pGui = LocalPlayer:FindFirstChild("PlayerGui")
            if pGui then
                -- Gộp tìm nút Chơi & đóng menu xe vào ĐÚNG 1 vòng quét duy nhất để giảm 50% tải CPU
                for _, obj in ipairs(pGui:GetDescendants()) do
                    if not obj:IsDescendantOf(UI.screenGui) then
                        if obj:IsA("GuiButton") and obj.Visible then
                            local pos = obj.AbsolutePosition
                            if pos.Y > 120 then
                                local txt = normalizeViText(obj:IsA("TextButton") and obj.Text or "")
                                local name = string.lower(obj.Name)
                                if txt:find("chơi") or txt:find("choi") or txt:find("play") or txt:find("vào")
                                   or txt:find("bắt đầu") or txt:find("bat dau") or txt:find("skip") or txt:find("đóng")
                                   or name:find("play") or name:find("start") then
                                    if firesignal then
                                        pcall(function() firesignal(obj.Activated) end)
                                        pcall(function() firesignal(obj.MouseButton1Click) end)
                                    end
                                end
                            end
                        elseif obj:IsA("Frame") and obj.Visible then
                            local n = string.lower(obj.Name)
                            if n:find("spawncar") or n:find("carmenu") or n:find("garage") or n:find("vehicleshop") or n:find("intro") then
                                obj.Visible = false
                            end
                        end
                    end
                end
            end

            local clickX = 148
            local clickY = 38

            withOverlayTemporarilyHidden(function()
                if VirtualInputManager then
                    VirtualInputManager:SendMouseButtonEvent(clickX, clickY, 0, true, game, 0)
                    task.wait(0.04)
                    VirtualInputManager:SendMouseButtonEvent(clickX, clickY, 0, false, game, 0)
                end

                pcall(function()
                    VirtualUser:CaptureController()
                    VirtualUser:ClickButton1(Vector2.new(clickX, clickY))
                end)
            end)
        end)

        task.wait(0.15)
        isClickingIntro = false
    end)
end

-- ============================================================
--   LUỒNG CHÍNH: KIỂM TRA GHẾ TUẦN TỰ 1 -> HẾT KHÔNG NHẢY LẠI 1
-- ============================================================
local hasDoneInitialWait = (hotReloadState ~= nil and hotReloadState.skipInitialWait == true)
local isSwitchingMode = false

local function getTargetSeatListForCurrentMode()
    local targetSeats = {}
    if sessionData.farmMode == "SNOW" then
        for _, pos in ipairs(SNOWFLAKE_SEAT_LOCATIONS) do
            table.insert(targetSeats, pos)
        end
    elseif sessionData.farmMode == "EXP" then
        for _, pos in ipairs(EXP_SEAT_LOCATIONS) do
            table.insert(targetSeats, pos)
        end
    else
        local hasPass = checkUserOwnsGamePassFast()
        local sourceList = hasPass and SPECIAL_SEAT_LOCATIONS or NORMAL_SEAT_LOCATIONS
        for _, pos in ipairs(sourceList) do
            table.insert(targetSeats, pos)
        end
    end
    return targetSeats
end

local function getModeDisplayName()
    if sessionData.farmMode == "SNOW" then
        return "Bông Tuyết"
    elseif sessionData.farmMode == "EXP" then
        return "EXP"
    else
        return "Tiền"
    end
end

local function markSuccessfullySeatedOnTarget()
    if not hasSatOnTargetSeat then
        hasSatOnTargetSeat = true
        syncProgressBaselineNow()
    end
end

local function runFullFarmRoutine(skipInitialWait)
    if not isScriptActive or isBlockedByOtherDevice or isAutoRejoining or isTeleporting then return end
    currentRoutineId = currentRoutineId + 1
    local routineId = currentRoutineId
    isScanningSeats = true

    if overlayHideDepth == 0 then
        UI.screenGui.Enabled = true
    end

    if not skipInitialWait and not hasDoneInitialWait then
        for sec = CONFIG.WAIT_BEFORE_CLICK, 1, -1 do
            if routineId ~= currentRoutineId or not isScriptActive or isAutoRejoining or isBlockedByOtherDevice then
                isScanningSeats = false
                return
            end
            updateStatus(string.format("Đang chờ tải map (%s)... (%ds)", getModeDisplayName(), sec))
            task.wait(1.0)
        end

        if routineId ~= currentRoutineId or not isScriptActive or isAutoRejoining or isBlockedByOtherDevice then
            isScanningSeats = false
            return
        end

        updateStatus("Đang nhấn mở game...")
        clickChatIconNonBlocking()
        task.wait(0.35)
        clickChatIconNonBlocking()

        for sec = CONFIG.WAIT_AFTER_CLICK, 1, -1 do
            if routineId ~= currentRoutineId or not isScriptActive or isAutoRejoining or isBlockedByOtherDevice then
                isScanningSeats = false
                return
            end
            updateStatus(string.format("Chuẩn bị treo %s... (%ds)", getModeDisplayName(), sec))
            task.wait(1.0)
        end

        hasDoneInitialWait = true
    end

    if routineId ~= currentRoutineId or not isScriptActive or isAutoRejoining or isBlockedByOtherDevice or isTeleporting then
        isScanningSeats = false
        return
    end

    updateStatus("Đang kiểm tra nhân vật...")
    local char = LocalPlayer.Character
    local root = char and char:FindFirstChild("HumanoidRootPart")
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")

    -- Phải đảm bảo humanoid.Health > 0 để không đem xác chết đi thử ghế rồi báo "Hết ghế" oan
    local waitCharStart = tick()
    while (not char or not root or not humanoid or humanoid.Health <= 0)
        and isScriptActive and not isAutoRejoining and not isBlockedByOtherDevice and not isTeleporting do
        if routineId ~= currentRoutineId then
            isScanningSeats = false
            return
        end
        if tick() - waitCharStart > 14 then
            isScanningSeats = false
            hopToLowestServer()
            return
        end
        if not char then
            clickChatIconNonBlocking()
        end
        task.wait(0.5)
        char = LocalPlayer.Character
        root = char and char:FindFirstChild("HumanoidRootPart")
        humanoid = char and char:FindFirstChildOfClass("Humanoid")
    end

    if routineId ~= currentRoutineId or not isScriptActive or isAutoRejoining or isBlockedByOtherDevice or isTeleporting
        or not char or not root or not humanoid or humanoid.Health <= 0 then
        isScanningSeats = false
        return
    end

    humanoid.Died:Once(function()
        if routineId == currentRoutineId then
            updateStatus("Nhân vật chết! Chờ hồi sinh...")
        end
    end)

    pcall(function()
        root.Anchored = false
        humanoid.PlatformStand = false
        local cam = Workspace.CurrentCamera
        if cam then
            cam.CameraType = Enum.CameraType.Custom
            cam.CameraSubject = humanoid
        end
    end)
    task.wait(0.15)

    syncProgressBaselineNow()
    canTrackProgress = true

    local modeLabel = getModeDisplayName()
    updateStatus("Đang lấy danh sách ghế " .. modeLabel .. "...")
    local targetSeats = getTargetSeatListForCurrentMode()

    local validSeatNow, validIdxNow = isSeatedAtTargetList(targetSeats)
    if validSeatNow then
        markSuccessfullySeatedOnTarget()
        updateStatus(string.format("Đã ngồi ghế %s %d! Đang treo...", modeLabel, validIdxNow))
        isScanningSeats = false
        return
    elseif humanoid.SeatPart ~= nil or humanoid.Sit then
        updateStatus("Đang thoát hoàn toàn khỏi ghế cũ...")
        forceLeaveCurrentSeat()
    end

    for index = 1, #targetSeats do
        if routineId ~= currentRoutineId or not isScriptActive or isAutoRejoining or isBlockedByOtherDevice or isTeleporting then
            isScanningSeats = false
            return
        end

        local curChar = LocalPlayer.Character
        local curHum = curChar and curChar:FindFirstChildOfClass("Humanoid")
        if not curHum or curHum.Health <= 0 then
            -- Nếu nhân vật vừa chết giữa chừng thì dừng quét để chờ CharacterAdded hồi sinh, KHÔNG kết luận hết ghế!
            updateStatus("Nhân vật chết khi tìm ghế! Chờ hồi sinh...")
            isScanningSeats = false
            return
        end

        local seatPos = targetSeats[index]
        local validSeat, validIdx = isSeatedAtTargetList(targetSeats)
        if validSeat then
            markSuccessfullySeatedOnTarget()
            updateStatus(string.format("Đã ngồi ghế %s %d! Đang treo...", modeLabel, validIdx))
            isScanningSeats = false
            return
        end

        updateStatus(string.format("Kiểm tra ghế %s %d/%d...", modeLabel, index, #targetSeats))
        local result = attemptSeatAtLocation(seatPos, routineId, 1.0)

        if result == "ABORT" then
            isScanningSeats = false
            return
        elseif result == "SEATED" or isTrulySeatedAtPosition(seatPos) then
            markSuccessfullySeatedOnTarget()
            updateStatus(string.format("Đã ngồi ghế %s %d! Đang treo...", modeLabel, index))
            isScanningSeats = false
            return
        elseif result == "OCCUPIED" then
            updateStatus(string.format("Ghế %s %d đã có người, sang ghế tiếp...", modeLabel, index))
        end
    end

    task.wait(0.2)
    local finalCheck, finalIdx = isSeatedAtTargetList(targetSeats)
    if finalCheck then
        markSuccessfullySeatedOnTarget()
        updateStatus(string.format("Đã ngồi ghế %s %d! Đang treo...", modeLabel, finalIdx))
        isScanningSeats = false
        return
    end

    -- Kiểm tra lại lần cuối xem nhân vật có còn sống không trước khi báo hết ghế
    local endChar = LocalPlayer.Character
    local endHum = endChar and endChar:FindFirstChildOfClass("Humanoid")
    if not endHum or endHum.Health <= 0 then
        isScanningSeats = false
        return
    end

    isScanningSeats = false
    if game.JobId and game.JobId ~= "" then
        SharedHop.markBlacklisted(game.JobId)
    end
    updateStatus(string.format("Hết ghế %s (Blacklist 5p)! Đổi server...", modeLabel))
    if CONFIG.AUTO_HOP_WHEN_FULL then
        hopToLowestServer()
    end
end

-- Luồng canh giữ: Chỉ kích hoạt khi nhân vật CÒN SỐNG mà bị văng khỏi ghế
task.spawn(function()
    local unseatedSeconds = 0
    while isScriptActive do
        task.wait(1)
        if hasDoneInitialWait and canTrackProgress and not isScanningSeats and not isTeleporting and not isAutoRejoining and not isBlockedByOtherDevice and not isSwitchingMode and not isLeavingSeat then
            local char = LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if hum and hum.Health > 0 then
                local targetSeats = getTargetSeatListForCurrentMode()
                local isProperlySeated = isSeatedAtTargetList(targetSeats)
                if not isProperlySeated then
                    unseatedSeconds = unseatedSeconds + 1
                    if unseatedSeconds >= 4 then
                        unseatedSeconds = 0
                        task.spawn(function()
                            runFullFarmRoutine(true)
                        end)
                    end
                else
                    markSuccessfullySeatedOnTarget()
                    unseatedSeconds = 0
                end
            else
                unseatedSeconds = 0
            end
        else
            unseatedSeconds = 0
        end
    end
end)

local function switchToFarmMode(newMode)
    if not isValidFarmMode(newMode) or isSwitchingMode or isAutoRejoining or isBlockedByOtherDevice then
        return
    end

    sessionData.farmMode = newMode
    saveAccountModeOnly(newMode, true)
    saveSessionStats()
    refreshModeUI()

    if not hasDoneInitialWait then
        updateStatus("Đã chuyển sang Treo " .. getModeDisplayName() .. " (chờ tải map)...")
        return
    end

    isSwitchingMode = true
    hopSessionId = hopSessionId + 1
    isTeleporting = false
    currentRoutineId = currentRoutineId + 1
    isScanningSeats = false

    local newModeText = "Treo " .. getModeDisplayName()
    updateStatus("Đang thoát ghế cũ để sang " .. newModeText .. "...")

    task.spawn(function()
        forceLeaveCurrentSeat()
        isSwitchingMode = false
        runFullFarmRoutine(true)
    end)
end

connectSignal(UI.modeButton.MouseButton1Click, function()
    if sessionData.farmMode == "MONEY" then
        switchToFarmMode("EXP")
    elseif sessionData.farmMode == "EXP" then
        switchToFarmMode("SNOW")
    else
        switchToFarmMode("MONEY")
    end
end)

connectSignal(UI.snowButton.MouseButton1Click, function()
    if sessionData.farmMode == "SNOW" then
        switchToFarmMode("MONEY")
    else
        switchToFarmMode("SNOW")
    end
end)

-- ============================================================
--  LIVE AUTO-UPDATE (HOT-RELOAD THÔNG MINH, CHỐNG HẠ CẤP NHẦM)
-- ============================================================
local function initLiveUpdaterModule()
    local GIST_ID = SCRIPT_RAW_URL:match("gist%.githubusercontent%.com/[^/]+/([%x]+)") or "bd87324f116f0aa0b900bc7586b4d382"
    local GIST_FILENAME = SCRIPT_RAW_URL:match("/raw/([^/?#]+)$") or "kurayami.lua"
    local GIST_API_URL = "https://api.github.com/gists/" .. GIST_ID

    local function pathFor(name)
        if USE_DATA_FOLDER then
            return DATA_FOLDER .. "/" .. name
        end
        return name
    end

    local META_FILE = pathFor("kh_live_update_meta.json")
    local CODE_FILE = pathFor("kh_live_update_code.lua")
    local CHECK_LOCK_TTL = 8
    local MIN_RELOAD_COOLDOWN = 8

    local runningRev = (hotReloadState and type(hotReloadState.rev) == "string" and hotReloadState.rev ~= "")
        and hotReloadState.rev
        or nil
    local isHotReloading = false
    local isCheckingUpdate = false

    -- Băm FNV-1a toàn bộ nội dung (đã chuẩn hóa xuống dòng) để phát hiện 100% thay đổi dù chỉ sửa 1 ký tự
    local function computeContentSignature(str)
        if type(str) ~= "string" then return "" end
        local norm = str:gsub("\r\n", "\n")
        local h = 2166136261
        for i = 1, #norm do
            h = bit32.bxor(h, string.byte(norm, i))
            h = (h * 16777619) % 4294967296
        end
        return tostring(#norm) .. "_" .. tostring(h)
    end

    -- So sánh phiên bản ngữ nghĩa: 1 nếu v1 > v2, -1 nếu v1 < v2, 0 nếu bằng nhau (chống tự hạ cấp khi đang test bản mới)
    local function compareVersions(v1, v2)
        if type(v1) ~= "string" or type(v2) ~= "string" then return 0 end
        if v1 == v2 then return 0 end
        local p1, p2 = {}, {}
        for num in v1:gmatch("%d+") do table.insert(p1, tonumber(num) or 0) end
        for num in v2:gmatch("%d+") do table.insert(p2, tonumber(num) or 0) end
        local maxLen = math.max(#p1, #p2)
        for i = 1, maxLen do
            local a = p1[i] or 0
            local b = p2[i] or 0
            if a > b then return 1 end
            if a < b then return -1 end
        end
        return 0
    end

    local function getHeaderCaseInsensitive(headers, targetLower)
        if type(headers) ~= "table" then return nil end
        for k, v in pairs(headers) do
            if type(k) == "string" and string.lower(k) == targetLower then
                return tostring(v)
            end
        end
        return nil
    end

    local function readMeta()
        if not (isfile and readfile) then return nil end
        for _, p in ipairs({ META_FILE, DATA_FOLDER .. "/kh_live_update_meta.json", "kh_live_update_meta.json" }) do
            local okEx, exists = pcall(isfile, p)
            if okEx and exists then
                local out = nil
                pcall(function()
                    local raw = readfile(p)
                    if type(raw) == "string" and #raw >= 2 then
                        local dec = HttpService:JSONDecode(raw)
                        if type(dec) == "table" then
                            out = dec
                        end
                    end
                end)
                if out then return out end
            end
        end
        return nil
    end

    local function writeMeta(tbl)
        if not writefile then return end
        pcall(function()
            local enc = HttpService:JSONEncode(tbl)
            if type(enc) == "string" and #enc >= 2 then
                local okW = pcall(writefile, META_FILE, enc)
                if not okW then
                    pcall(writefile, "kh_live_update_meta.json", enc)
                end
            end
        end)
    end

    local function readCachedCode()
        if not (isfile and readfile) then return nil end
        for _, p in ipairs({ CODE_FILE, DATA_FOLDER .. "/kh_live_update_code.lua", "kh_live_update_code.lua" }) do
            local okEx, exists = pcall(isfile, p)
            if okEx and exists then
                local okR, content = pcall(readfile, p)
                if okR and type(content) == "string" and #content > 500 then
                    return content
                end
            end
        end
        return nil
    end

    local function writeCachedCode(codeStr)
        if not writefile or type(codeStr) ~= "string" or #codeStr < 500 then return false end
        local okW = pcall(writefile, CODE_FILE, codeStr)
        if not okW then
            okW = pcall(writefile, "kh_live_update_code.lua", codeStr)
        end
        return okW
    end

    local function extractVersionFromCode(codeStr)
        if type(codeStr) ~= "string" then return nil end
        return codeStr:match('local%s+SCRIPT_VERSION%s*=%s*"([^"]+)"')
            or codeStr:match("local%s+SCRIPT_VERSION%s*=%s*'([^']+)'")
    end

    local function executeHotReload(newCode, newRev, newVersion)
        if isHotReloading or not isScriptActive then return false end
        if isTeleporting or isAutoRejoining or isBlockedByOtherDevice then
            return false
        end

        if getgenv and type(getgenv().KurayamiLastReloadTick) == "number" then
            if (tick() - getgenv().KurayamiLastReloadTick) < MIN_RELOAD_COOLDOWN then
                return false
            end
        end

        local compiledFn, compileErr = loadstring(newCode)
        if type(compiledFn) ~= "function" then
            updateStatus("Bản Gist mới lỗi cú pháp, giữ bản cũ!")
            warn("[Kurayami AutoUpdate] Compile error:", tostring(compileErr))
            return false
        end

        isHotReloading = true
        if getgenv then
            getgenv().KurayamiLastReloadTick = tick()
            getgenv().KurayamiHotReloadState = {
                skipInitialWait = hasDoneInitialWait,
                rev = newRev,
                boardOpen = UI.getBoardOpen and UI.getBoardOpen() or true
            }
        end

        saveSessionStats()
        updateStatus("Đang cập nhật nóng lên bản v" .. tostring(newVersion or "mới") .. "...")
        task.wait(0.15)

        task.spawn(function()
            local okRun, runErr = pcall(compiledFn)
            if not okRun then
                isHotReloading = false
                warn("[Kurayami AutoUpdate] Runtime error:", tostring(runErr))
            end
        end)

        return true
    end

    local function fetchLatestFromGist(existingMeta)
        local httpReq = getRequestFunction()
        local prevEtag = (type(existingMeta) == "table" and type(existingMeta.etag) == "string") and existingMeta.etag or ""

        if httpReq then
            local reqHeaders = {
                ["User-Agent"] = "KurayamiHub-AutoUpdater",
                ["Accept"] = "application/vnd.github+json"
            }
            if prevEtag ~= "" then
                reqHeaders["If-None-Match"] = prevEtag
            end

            local okApi, resp = pcall(function()
                return httpReq({
                    Url = GIST_API_URL,
                    Method = "GET",
                    Headers = reqHeaders
                })
            end)

            if okApi and type(resp) == "table" then
                local status = tonumber(resp.StatusCode) or 0
                if status == 304 then
                    return "NOT_MODIFIED", nil, nil, prevEtag, nil
                elseif status >= 200 and status < 300 and type(resp.Body) == "string" and #resp.Body > 10 then
                    local newEtag = getHeaderCaseInsensitive(resp.Headers, "etag") or prevEtag
                    local okDec, gistData = pcall(function() return HttpService:JSONDecode(resp.Body) end)
                    if okDec and type(gistData) == "table" and type(gistData.files) == "table" then
                        local fileObj = gistData.files[GIST_FILENAME]
                        if not fileObj then
                            for fname, fdata in pairs(gistData.files) do
                                if type(fname) == "string" and fname:sub(-4) == ".lua" then
                                    fileObj = fdata
                                    break
                                end
                            end
                        end

                        if type(fileObj) == "table" then
                            local commitRev = (type(fileObj.raw_url) == "string" and fileObj.raw_url:match("/raw/([%x]+)/"))
                                or tostring(gistData.updated_at or "")
                            local codeStr = nil

                            if type(fileObj.content) == "string" and fileObj.truncated ~= true and #fileObj.content > 500 then
                                codeStr = fileObj.content
                            elseif type(fileObj.raw_url) == "string" and fileObj.raw_url ~= "" then
                                local okRaw, rawResp = pcall(function()
                                    return httpReq({ Url = fileObj.raw_url, Method = "GET" })
                                end)
                                if okRaw and type(rawResp) == "table" and tonumber(rawResp.StatusCode) == 200 and type(rawResp.Body) == "string" then
                                    codeStr = rawResp.Body
                                end
                            end

                            if type(codeStr) == "string" and #codeStr > 500 then
                                local rev = (commitRev ~= "") and commitRev or computeContentSignature(codeStr)
                                local ver = extractVersionFromCode(codeStr)
                                return "FETCHED", codeStr, rev, newEtag, ver
                            end
                        end
                    end
                end
            end
        end

        local rawUrl = SCRIPT_RAW_URL .. "?cb=" .. tostring(os.time()) .. "_" .. tostring(math.random(1000, 9999))
        local rawCode = nil
        if httpReq then
            local okR, rResp = pcall(function()
                return httpReq({
                    Url = rawUrl,
                    Method = "GET",
                    Headers = { ["Cache-Control"] = "no-cache" }
                })
            end)
            if okR and type(rResp) == "table" and tonumber(rResp.StatusCode) == 200 and type(rResp.Body) == "string" then
                rawCode = rResp.Body
            end
        else
            local okG, res = pcall(function()
                return game:HttpGet(rawUrl, true)
            end)
            if okG and type(res) == "string" then
                rawCode = res
            end
        end

        if type(rawCode) == "string" and #rawCode > 500 then
            local sig = computeContentSignature(rawCode)
            local ver = extractVersionFromCode(rawCode)
            return "FETCHED", rawCode, sig, prevEtag, ver
        end

        return "ERROR", nil, nil, prevEtag, nil
    end

    local function checkForUpdate(isManual)
        if isCheckingUpdate or isHotReloading or not isScriptActive then return end
        if isTeleporting or isAutoRejoining or isBlockedByOtherDevice then return end

        isCheckingUpdate = true
        local myUid = tostring(LocalPlayer.UserId or LocalPlayer.Name)
        local now = os.time()
        local meta = readMeta() or {}

        -- 1. Đọc từ file meta/code chung mà tab khác trên cùng máy đã tải sẵn (0 request mạng)
        if not isManual and type(meta.rev) == "string" and meta.rev ~= "" then
            local cachedVer = type(meta.version) == "string" and meta.version or SCRIPT_VERSION
            local cmp = compareVersions(cachedVer, SCRIPT_VERSION)

            if cmp > 0 or (cmp == 0 and runningRev ~= nil and meta.rev ~= runningRev) then
                if meta.codeRev == meta.rev then
                    local localNewCode = readCachedCode()
                    if localNewCode then
                        isCheckingUpdate = false
                        executeHotReload(localNewCode, meta.rev, cachedVer)
                        return
                    end
                end
            elseif cmp == 0 and runningRev == nil and (now - (tonumber(meta.lastCheckAt) or 0)) <= 90 then
                runningRev = meta.rev
            end
        end

        -- 2. Giãn cách chu kỳ check GitHub chung cho toàn máy
        local checkInterval = math.max(15, tonumber(CONFIG.LIVE_UPDATE_CHECK_SEC) or 30)
        if not isManual then
            if (now - (tonumber(meta.lastCheckAt) or 0)) < checkInterval then
                isCheckingUpdate = false
                return
            end
            if (now - (tonumber(meta.checkingAt) or 0)) < CHECK_LOCK_TTL and tostring(meta.ownerUid or "") ~= myUid then
                isCheckingUpdate = false
                return
            end
        end

        meta.checkingAt = now
        meta.ownerUid = myUid
        writeMeta(meta)

        if isManual and UI.updateNowBtn then
            setTextIfChanged(UI.updateNowBtn, "...")
        end

        local status, newCode, remoteRev, newEtag, remoteVer = fetchLatestFromGist(isManual and {} or meta)

        meta = readMeta() or meta
        meta.checkingAt = 0
        meta.lastCheckAt = os.time()
        if type(newEtag) == "string" and newEtag ~= "" then
            meta.etag = newEtag
        end

        if status == "NOT_MODIFIED" then
            if runningRev == nil and type(meta.rev) == "string" and meta.rev ~= "" then
                local cmp = compareVersions(meta.version or SCRIPT_VERSION, SCRIPT_VERSION)
                if cmp == 0 then
                    runningRev = meta.rev
                end
            end
            writeMeta(meta)
            if isManual then
                updateStatus("Đang chạy bản mới nhất (v" .. SCRIPT_VERSION .. ")!")
            end
        elseif status == "FETCHED" and type(newCode) == "string" then
            local effectiveRemoteVer = (type(remoteVer) == "string" and remoteVer ~= "") and remoteVer or SCRIPT_VERSION
            local cmp = compareVersions(effectiveRemoteVer, SCRIPT_VERSION)

            if cmp < 0 then
                -- Bản đang chạy mới hơn bản trên Gist (ví dụ đang test bản mới trước khi up Gist) -> KHÔNG tự hạ cấp!
                writeMeta(meta)
                if isManual then
                    updateStatus(string.format("Bản hiện tại (v%s) mới hơn Gist (v%s)!", SCRIPT_VERSION, effectiveRemoteVer))
                end
            else
                local isNewerVersion = (cmp > 0)
                local isSameVersionModified = (cmp == 0 and runningRev ~= nil and remoteRev ~= runningRev)

                meta.rev = remoteRev
                meta.version = effectiveRemoteVer
                meta.updatedAt = os.time()

                if isNewerVersion or isSameVersionModified then
                    if writeCachedCode(newCode) then
                        meta.codeRev = remoteRev
                    end
                    writeMeta(meta)
                    if UI.updateNowBtn then setTextIfChanged(UI.updateNowBtn, "UPD") end
                    isCheckingUpdate = false
                    executeHotReload(newCode, remoteRev, effectiveRemoteVer)
                    return
                else
                    runningRev = remoteRev
                    if writeCachedCode(newCode) then
                        meta.codeRev = remoteRev
                    end
                    writeMeta(meta)
                    if isManual then
                        updateStatus("Đang chạy bản mới nhất (v" .. SCRIPT_VERSION .. ")!")
                    end
                end
            end
        else
            writeMeta(meta)
            if isManual then
                updateStatus("Không kiểm tra được Gist lúc này!")
            end
        end

        if UI.updateNowBtn then
            setTextIfChanged(UI.updateNowBtn, "UPD")
        end
        isCheckingUpdate = false
    end

    if UI.updateNowBtn then
        connectSignal(UI.updateNowBtn.MouseButton1Click, function()
            if isCheckingUpdate or isHotReloading then return end
            updateStatus("Đang kiểm tra bản cập nhật Gist...")
            task.spawn(function()
                checkForUpdate(true)
            end)
        end)
    end

    task.spawn(function()
        task.wait(4)
        while isScriptActive do
            if CONFIG.LIVE_AUTO_UPDATE then
                pcall(function()
                    checkForUpdate(false)
                end)
            end
            task.wait(4)
        end
    end)
end

initLiveUpdaterModule()

if getgenv then
    getgenv().KurayamiCleanup = function()
        earlyWatcherActive = false
        hopSessionId = hopSessionId + 1
        currentRoutineId = currentRoutineId + 1
        saveSessionStats()
        isScriptActive = false
        for i = #connections, 1, -1 do
            local conn = connections[i]
            connections[i] = nil
            pcall(function() conn:Disconnect() end)
        end
        activeOverlayGui = nil
        if UI.screenGui and UI.screenGui.Parent then
            pcall(function() UI.screenGui:Destroy() end)
        end
    end
end

math.randomseed(os.time() + (LocalPlayer.UserId or 0) + math.floor(tick() * 1000))
setupAutoExecuteOnTeleport(false)
task.spawn(function()
    runFullFarmRoutine(hasDoneInitialWait)
end)

connectSignal(LocalPlayer.CharacterAdded, function()
    if not hasDoneInitialWait or isTeleporting or isSwitchingMode or isBlockedByOtherDevice or isAutoRejoining then
        return
    end
    task.wait(0.6)
    if not isScriptActive or isTeleporting or isSwitchingMode or isBlockedByOtherDevice or isAutoRejoining then
        return
    end
    task.spawn(function()
        runFullFarmRoutine(true)
    end)
end)
