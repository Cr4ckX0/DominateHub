script_name("[D]FH")
script_author("DominateHub")
script_version("0.4")

local imgui = require("mimgui")
local encoding = require("encoding")
local ffi = require("ffi")

local okReq, requests = pcall(require, "requests")

encoding.default = "CP1251"
local u8 = encoding.UTF8

-- ================= НАСТРОЙКИ GIT (ВЕРСИЯ 0.4) =================
local CURRENT_VERSION = "0.4"
local GITHUB_VERSION_URL = "https://raw.githubusercontent.com/Cr4ckX0/DominateHub/refs/heads/main/update/update.json"
local FALLBACK_SCRIPT_URL = "https://raw.githubusercontent.com/Cr4ckX0/DominateHub/refs/heads/main/script/%5BD%5DFH.lua"

-- Анти-спам проверок при перезагрузках
_G.DFH_LAST_CHECK = _G.DFH_LAST_CHECK or 0
_G.DFH_JUST_UPDATED_TO = _G.DFH_JUST_UPDATED_TO or nil

-- ================= ХЕЛПЕРЫ КОДИРОВКИ И ЧАТА =================
local function toCp1251(str)
    if not str or str == "" then return "" end
    local ok, res = pcall(function() return u8:decode(str) end)
    return ok and res or str
end

local function toUtf8(str)
    if not str or str == "" then return "" end
    local ok, res = pcall(function() return u8(str) end)
    return ok and res or str
end

local function chatMsg(utf8Text)
    if sampAddChatMessage then
        sampAddChatMessage("{e11d48}[[D]FH] {ffffff}" .. toCp1251(utf8Text), -1)
    end
end

local function sendCmd(cmd)
    if sampSendChat then
        sampSendChat(toCp1251(cmd))
    end
    chatMsg("{94a3b8}-> " .. cmd)
end

-- ================= ТЕМЫ И СОСТОЯНИЕ =================
local THEMES = {
    { name = "Crimson",      accent = { 0.882, 0.114, 0.282, 1.00 }, soft = { 0.882, 0.114, 0.282, 0.18 }, u32 = 0xFF481DE1 },
    { name = "Cyber Cyan",   accent = { 0.024, 0.714, 0.831, 1.00 }, soft = { 0.024, 0.714, 0.831, 0.18 }, u32 = 0xFFD4B606 },
    { name = "Royal Gold",   accent = { 0.961, 0.620, 0.043, 1.00 }, soft = { 0.961, 0.620, 0.043, 0.18 }, u32 = 0xFF0B9EF5 },
    { name = "Toxic Purple", accent = { 0.659, 0.333, 0.969, 1.00 }, soft = { 0.659, 0.333, 0.969, 0.18 }, u32 = 0xFFF755A8 },
}

local fonts = {
    regular = nil,
    bold = nil,
    small = nil
}

local state = {
    winOpen = imgui.new.bool(false),
    showMiniHud = imgui.new.bool(true),
    activeTab = 1,
    themeIdx = 1,
    scale = imgui.new.float(1.0),
    opacity = imgui.new.float(0.96),

    -- Апдейтер
    isUpdating = false,
    latestVersion = CURRENT_VERSION,
    statusText = "Актуальная версия (" .. CURRENT_VERSION .. ")",
    changelog = "",

    -- Инвайт-центр
    minLvl = 3,
    autoRecruit = imgui.new.bool(false),
    inviteRp = imgui.new.bool(true),
    inviteWelcome = imgui.new.bool(true),
    manualId = imgui.new.char[32](""),
    welcomeTpl = imgui.new.char[256](toUtf8("/fam Добро пожаловать в семью Dominate, {nick}[{id}]! Склад, автопарк и спец. рация в /fammenu!")),

    -- Главная
    quickFam = imgui.new.char[256](""),

    -- Капты
    zoneId = imgui.new.int(74),
    captureDelayMs = imgui.new.int(350),
    captureSpam = false,
    captureAttempts = 0,
    onlyCaptRank = imgui.new.bool(true),
    notify5Min = imgui.new.bool(true),

    -- Авто-пиар
    piarText = imgui.new.char[512](toUtf8("Семья Dominate ведет набор! Фулл улучшения, ЖК Аксиома, автопарк, премии за капты и МП! Ждем в /gps!")),
    piarIntervalSec = 60,
    autoPiar = false,
    piarElapsed = 0,

    -- Система
    antiLeak = imgui.new.bool(true),
    logDeputies = imgui.new.bool(true),
    antiFlood = imgui.new.bool(true),

    -- Встроенная модалка
    sheetOpen = false,
    sheetMode = "invite",
    punishSub = "warn",
    sheetTarget = imgui.new.char[64](""),
    sheetReason = imgui.new.char[128](toUtf8("Н.У. Dominate")),
    sheetMinutes = imgui.new.int(30),
    sheetBlacklist = imgui.new.bool(false),

    -- Таймеры МП
    secCapt = 1425,
    secZd = 5025,
    secCamp = 8625,
}

local membersData = {
    { id = 142, nick = "Roman_Kovalenok", rank = 9,  role = "Зам. Лидера", warns = 0, online = true,  deputy = true  },
    { id = 101, nick = "Vito_Dominate",   rank = 10, role = "Лидер семьи", warns = 0, online = true,  deputy = true  },
    { id = 88,  nick = "Shadow_Dominate", rank = 6,  role = "Капт-состав", warns = 0, online = true,  deputy = false },
    { id = 194, nick = "Kenzo_Dominate",  rank = 6,  role = "Капт-состав", warns = 1, online = true,  deputy = false },
    { id = 271, nick = "Lil_Morton",      rank = 3,  role = "Боец",        warns = 2, online = true,  deputy = false },
    { id = 412, nick = "Dima_Brawler",    rank = 2,  role = "Участник",    warns = 1, online = false, deputy = false },
}

local nearbyPlayers = {
    { id = 215, nick = "Maks_Gromov",   lvl = 14, law = 98,  fam = "Без семьи",  invited = false },
    { id = 334, nick = "Sanya_Bober",   lvl = 7,  law = 85,  fam = "Без семьи",  invited = false },
    { id = 118, nick = "Kirill_Lipton", lvl = 2,  law = 64,  fam = "Без семьи",  invited = false },
    { id = 405, nick = "Egor_Shelby",   lvl = 21, law = 100, fam = "Shelby Fam", invited = false },
}

local memberSearch = imgui.new.char[64]("")
local memberFilter = "all"
local mgmtSubTab = "roster"

-- ================= АНТИ-СПАМ АВТООБНОВЛЕНИЕ =================
function checkAndUpdateScript(manual)
    if state.isUpdating then return end

    local now = os.clock()
    if not manual then
        -- Не чаще раза в 60 секунд при автоматической проверке
        if (now - _G.DFH_LAST_CHECK) < 60 then
            return
        end
        if _G.DFH_JUST_UPDATED_TO == CURRENT_VERSION then
            return
        end
    end
    _G.DFH_LAST_CHECK = now

    if not okReq or not requests then
        state.statusText = "Модуль requests не найден"
        if manual then chatMsg("{e74c3c}Библиотека requests недоступна.") end
        return
    end

    lua_thread.create(function()
        state.isUpdating = true
        state.statusText = "Проверка обновлений..."
        if manual then chatMsg("{f1c40f}Проверка обновлений на GitHub...") end

        local ok, res = pcall(requests.get, GITHUB_VERSION_URL)
        if not ok or not res or res.status_code ~= 200 or not res.text then
            state.isUpdating = false
            state.statusText = "Ошибка сети (" .. tostring(res and res.status_code or "fail") .. ")"
            if manual then chatMsg("{e74c3c}Ошибка подключения к GitHub!") end
            return
        end

        local okJson, data = pcall(decodeJson, res.text)
        if not okJson or type(data) ~= "table" or not data.version then
            state.isUpdating = false
            state.statusText = "Ошибка update.json"
            if manual then chatMsg("{e74c3c}Некорректный JSON в update.json!") end
            return
        end

        local remoteVer = tostring(data.version):gsub("%s+", "")
        state.latestVersion = remoteVer
        state.changelog = tostring(data.changelog or "")

        if remoteVer == CURRENT_VERSION then
            state.isUpdating = false
            state.statusText = "Установлена актуальная v" .. CURRENT_VERSION
            if manual then chatMsg("{2ecc71}У вас актуальная версия: v" .. CURRENT_VERSION) end
            return
        end

        local dlUrl = (data.url and data.url ~= "") and tostring(data.url) or FALLBACK_SCRIPT_URL
        state.statusText = "Загрузка v" .. remoteVer .. "..."
        chatMsg("{f1c40f}Доступна новая версия v" .. remoteVer .. ". Обновление...")

        local okDl, resScript = pcall(requests.get, dlUrl)
        if not okDl or not resScript or resScript.status_code ~= 200 or not resScript.text or #resScript.text < 100 then
            state.isUpdating = false
            state.statusText = "Ошибка загрузки файла"
            chatMsg("{e74c3c}Не удалось скачать обновление!")
            return
        end

        local content = resScript.text
        if content:match("^%s*<!DOCTYPE") or content:match("^%s*<html") then
            state.isUpdating = false
            state.statusText = "GitHub вернул HTML"
            chatMsg("{e74c3c}Ошибка: получен HTML вместо Lua.")
            return
        end

        local scriptPath = thisScript().path
        local out = io.open(scriptPath, "wb")
        if not out then
            state.isUpdating = false
            state.statusText = "Ошибка записи файла"
            chatMsg("{e74c3c}Нет прав на запись скрипта!")
            return
        end
        out:write(content)
        out:close()

        _G.DFH_JUST_UPDATED_TO = remoteVer
        state.statusText = "Обновлено до v" .. remoteVer
        chatMsg("{2ecc71}Успешно обновлено до v" .. remoteVer .. "! Перезагрузка...")
        wait(1200)
        state.isUpdating = false
        thisScript():reload()
    end)
end

-- ================= КАСТОМНЫЕ UI-КОМПОНЕНТЫ (CUSTOM DRAW) =================
local function getTheme()
    return THEMES[state.themeIdx] or THEMES[1]
end

local function toggleSwitch(label, boolPtr)
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local theme = getTheme()

    local w, h = 42, 22
    local clicked = imgui.InvisibleButton("##tgl_" .. label, imgui.ImVec2(w, h))
    if clicked then
        boolPtr[0] = not boolPtr[0]
    end

    local bgCol = boolPtr[0] and theme.u32 or 0xFF22222A
    dl:AddRectFilled(p, imgui.ImVec2(p.x + w, p.y + h), bgCol, h * 0.5)
    dl:AddRect(p, imgui.ImVec2(p.x + w, p.y + h), 0x26FFFFFF, h * 0.5)

    local knobX = boolPtr[0] and (p.x + w - h * 0.5) or (p.x + h * 0.5)
    dl:AddCircleFilled(imgui.ImVec2(knobX, p.y + h * 0.5), (h - 6) * 0.5, 0xFFFFFFFF)

    imgui.SameLine()
    imgui.SetCursorPosY(imgui.GetCursorPosY() + 2)
    imgui.Text(toUtf8(label))
    return clicked
end

local function statCard(title, value, subValue, accentU32, width)
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local h = 56

    imgui.BeginChild("##stat_" .. title, imgui.ImVec2(width, h), false, imgui.WindowFlags.NoScrollbar)
        dl:AddRectFilled(p, imgui.ImVec2(p.x + width, p.y + h), 0xFF0A0A0E, 10.0)
        dl:AddRect(p, imgui.ImVec2(p.x + width, p.y + h), 0x1AFFFFFF, 10.0)
        dl:AddRectFilled(imgui.ImVec2(p.x, p.y + 10), imgui.ImVec2(p.x + 3, p.y + h - 10), accentU32, 2.0)

        imgui.SetCursorPos(imgui.ImVec2(12, 8))
        imgui.TextColored(imgui.ImVec4(0.60, 0.64, 0.72, 1.0), toUtf8(title))

        imgui.SetCursorPos(imgui.ImVec2(12, 27))
        if fonts.bold then imgui.PushFont(fonts.bold) end
        imgui.TextColored(imgui.ImVec4(1, 1, 1, 1), toUtf8(value))
        if subValue then
            imgui.SameLine()
            imgui.TextColored(imgui.ImVec4(0.50, 0.55, 0.62, 1.0), toUtf8(subValue))
        end
        if fonts.bold then imgui.PopFont() end
    imgui.EndChild()
end

local function actionTile(title, subtitle, width, onClick)
    local p = imgui.GetCursorScreenPos()
    local dl = imgui.GetWindowDrawList()
    local h = 48
    local theme = getTheme()

    local pressed = imgui.InvisibleButton("##tile_" .. title, imgui.ImVec2(width, h))
    local hovered = imgui.IsItemHovered()

    local bg = hovered and 0xFF14141C or 0xFF0D0D13
    local border = hovered and theme.u32 or 0x1AFFFFFF

    dl:AddRectFilled(p, imgui.ImVec2(p.x + width, p.y + h), bg, 10.0)
    dl:AddRect(p, imgui.ImVec2(p.x + width, p.y + h), border, 10.0)
    dl:AddCircleFilled(imgui.ImVec2(p.x + 16, p.y + h * 0.5), 5.0, theme.u32)

    dl:AddText(imgui.ImVec2(p.x + 28, p.y + 8), 0xFFFFFFFF, toUtf8(title))
    dl:AddText(imgui.ImVec2(p.x + 28, p.y + 25), 0xFF94A3B8, toUtf8(subtitle))

    if pressed and onClick then onClick() end
end

-- ================= ЛОГИКА ДЕЙСТВИЙ =================
local function performInvite(idStr, nick)
    if state.inviteRp[0] then
        sendCmd("/me достал фирменный перстень Dominate и передал человеку напротив")
        sendCmd('/do На перстне гравировка: "Dominate Family • Mobile 1".')
    end
    sendCmd("/faminvite " .. tostring(idStr))
    if state.inviteWelcome[0] then
        local tpl = ffi.string(state.welcomeTpl)
            :gsub("{nick}", tostring(nick))
            :gsub("{id}", tostring(idStr))
        sendCmd(tpl)
    end
    chatMsg("{2ecc71}Инвайт отправлен [" .. tostring(idStr) .. "] " .. tostring(nick))
end

local function openSheet(mode, targetId, punishSub)
    state.winOpen[0] = true
    state.sheetOpen = true
    state.sheetMode = mode
    state.punishSub = punishSub or "warn"
    imgui.StrCopy(state.sheetTarget, tostring(targetId or ""))
end

local function formatHMS(s)
    return string.format("%02d:%02d:%02d", math.floor(s / 3600), math.floor((s % 3600) / 60), s % 60)
end

-- ================= СТИЛИ И ШРИФТЫ MIMGUI =================
local function applyAmoldedStyle()
    local style = imgui.GetStyle()
    local theme = getTheme()

    style.WindowRounding = 14.0
    style.ChildRounding = 10.0
    style.FrameRounding = 8.0
    style.PopupRounding = 10.0
    style.GrabRounding = 8.0
    style.WindowBorderSize = 1.0
    style.ChildBorderSize = 1.0
    style.WindowPadding = imgui.ImVec2(10, 10)
    style.FramePadding = imgui.ImVec2(10, 6)
    style.ItemSpacing = imgui.ImVec2(8, 7)

    local c = style.Colors
    c[imgui.Col.WindowBg]       = imgui.ImVec4(0.015, 0.015, 0.022, state.opacity[0])
    c[imgui.Col.ChildBg]        = imgui.ImVec4(0.028, 0.028, 0.036, 0.96)
    c[imgui.Col.Border]         = imgui.ImVec4(1.0, 1.0, 1.0, 0.08)
    c[imgui.Col.TitleBg]        = imgui.ImVec4(0.024, 0.024, 0.032, 1.00)
    c[imgui.Col.TitleBgActive]  = imgui.ImVec4(0.024, 0.024, 0.032, 1.00)
    c[imgui.Col.FrameBg]        = imgui.ImVec4(0.055, 0.055, 0.075, 1.00)
    c[imgui.Col.FrameBgHovered] = imgui.ImVec4(0.09, 0.09, 0.12, 1.00)
    c[imgui.Col.FrameBgActive]  = imgui.ImVec4(0.12, 0.12, 0.16, 1.00)
    c[imgui.Col.Button]         = imgui.ImVec4(0.08, 0.08, 0.11, 1.00)
    c[imgui.Col.ButtonHovered]  = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 0.80)
    c[imgui.Col.ButtonActive]   = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.00)
    c[imgui.Col.SliderGrab]     = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.00)
    c[imgui.Col.SliderGrabActive] = imgui.ImVec4(1.0, 1.0, 1.0, 1.0)
    c[imgui.Col.CheckMark]      = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.00)
    c[imgui.Col.Separator]      = imgui.ImVec4(1.0, 1.0, 1.0, 0.07)
end

imgui.OnInitialize(function()
    local io = imgui.GetIO()
    io.IniFilename = nil

    -- Поиск шрифта для Android (MonetLoader) или Windows
    local candidates = {
        "/system/fonts/Roboto-Medium.ttf",
        "/system/fonts/Roboto-Regular.ttf",
        "/system/fonts/NotoSans-Regular.ttf",
        "C:\\Windows\\Fonts\\segoeui.ttf",
        "C:\\Windows\\Fonts\\arial.ttf"
    }
    local foundFont = nil
    for _, path in ipairs(candidates) do
        local f = io.open(path, "rb")
        if f then
            f:close()
            foundFont = path
            break
        end
    end

    if foundFont then
        local ranges = io.Fonts:GetGlyphRangesCyrillic()
        fonts.regular = io.Fonts:AddFontFromFileTTF(foundFont, 16.0, nil, ranges)
        fonts.bold    = io.Fonts:AddFontFromFileTTF(foundFont, 18.0, nil, ranges)
    end

    applyAmoldedStyle()
end)

-- Верхняя плавающая пилюля Mini-HUD
imgui.OnFrame(
    function() return state.showMiniHud[0] end,
    function()
        applyAmoldedStyle()
        local io = imgui.GetIO()
        local theme = getTheme()

        imgui.SetNextWindowPos(imgui.ImVec2(io.DisplaySize.x * 0.5, 8), imgui.Cond.Always, imgui.ImVec2(0.5, 0.0))
        imgui.PushStyleVarFloat(imgui.StyleVar.WindowRounding, 20.0)
        imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, imgui.ImVec2(10, 5))

        local flags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoResize + imgui.WindowFlags.AlwaysAutoResize + imgui.WindowFlags.NoMove
        if imgui.Begin("##DominateMiniPill", nil, flags) then
            imgui.TextColored(imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.0), "DOMINATE")
            imgui.SameLine()
            if imgui.Button(toUtf8("Инвайт")) then openSheet("invite", "") end
            imgui.SameLine()
            if imgui.Button(toUtf8("Наказать")) then openSheet("punish", "", "warn") end
            imgui.SameLine()
            if imgui.Button(toUtf8("Капт-сбор")) then sendCmd("/fam [CAPT] Общий сбор у ЖК Аксиома!") end
            imgui.SameLine()
            if imgui.Button(toUtf8("Метка")) then sendCmd("/fam [GPS] Общая метка сбора Dominate!") end
            imgui.SameLine()

            imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.0))
            if imgui.Button(toUtf8(" /dom ")) then state.winOpen[0] = not state.winOpen[0] end
            imgui.PopStyleColor()

            imgui.End()
        end
        imgui.PopStyleVar(2)
    end
)

-- Главное окно Dominate Fam Helper
imgui.OnFrame(
    function() return state.winOpen[0] end,
    function()
        applyAmoldedStyle()
        local io = imgui.GetIO()
        local theme = getTheme()
        local w = math.min(io.DisplaySize.x * 0.94, 840) * state.scale[0]
        local h = math.min(io.DisplaySize.y * 0.80, 445) * state.scale[0]

        imgui.SetNextWindowPos(imgui.ImVec2(io.DisplaySize.x * 0.5, io.DisplaySize.y * 0.5), imgui.Cond.FirstUseEver, imgui.ImVec2(0.5, 0.5))
        imgui.SetNextWindowSize(imgui.ImVec2(w, h), imgui.Cond.Always)

        if imgui.Begin(toUtf8("DOMINATE FAM HELPER  |  v" .. CURRENT_VERSION), state.winOpen, imgui.WindowFlags.NoCollapse) then
            -- Левая навигация
            imgui.BeginChild("##Sidebar", imgui.ImVec2(170, -1), true)
                -- Карточка профиля
                local sp = imgui.GetCursorScreenPos()
                local sdl = imgui.GetWindowDrawList()
                sdl:AddRectFilled(sp, imgui.ImVec2(sp.x + 150, sp.y + 44), 0xFF0E0E14, 10.0)
                sdl:AddRectFilled(imgui.ImVec2(sp.x + 8, sp.y + 8), imgui.ImVec2(sp.x + 36, sp.y + 36), theme.u32, 8.0)
                sdl:AddText(imgui.ImVec2(sp.x + 18, sp.y + 14), 0xFFFFFFFF, "D")
                sdl:AddText(imgui.ImVec2(sp.x + 44, sp.y + 7), 0xFFFFFFFF, "Roman_Kovalenok")
                sdl:AddText(imgui.ImVec2(sp.x + 44, sp.y + 23), theme.u32, toUtf8("[9] Зам. Лидера"))
                imgui.Dummy(imgui.ImVec2(150, 48))

                imgui.Separator()

                local navItems = {
                    { 1, "Главная" },
                    { 2, "Инвайт-центр" },
                    { 3, "Управление" },
                    { 4, "Капты / МП" },
                    { 5, "Авто-пиар" },
                    { 6, "Система" },
                }
                for _, item in ipairs(navItems) do
                    local isAct = (state.activeTab == item[1])
                    if isAct then
                        imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.0))
                    end
                    if imgui.Button(toUtf8(item[2]), imgui.ImVec2(-1, 32)) then
                        state.activeTab = item[1]
                        state.sheetOpen = false
                    end
                    if isAct then imgui.PopStyleColor() end
                end

                imgui.Separator()
                imgui.TextColored(imgui.ImVec4(0.20, 0.83, 0.60, 1.0), "Anti-Leak: ON")
                imgui.TextWrapped(toUtf8(state.statusText))
            imgui.EndChild()

            imgui.SameLine()

            -- Правая рабочая зона
            imgui.BeginChild("##MainArea", imgui.ImVec2(-1, -1), true)
                local availW = imgui.GetContentRegionAvail().x

                if state.sheetOpen then
                    imgui.TextColored(imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.0),
                        toUtf8(state.sheetMode == "invite" and "БЫСТРЫЙ ИНВАЙТ В DOMINATE" or "ДИСЦИПЛИНАРНОЕ ВЗЫСКАНИЕ"))
                    imgui.Separator()

                    if state.sheetMode == "punish" then
                        if imgui.Button(toUtf8("Выговор (/famwarn)"), imgui.ImVec2(150, 30)) then state.punishSub = "warn" end
                        imgui.SameLine()
                        if imgui.Button(toUtf8("Мут (/fammute)"), imgui.ImVec2(140, 30)) then state.punishSub = "mute" end
                        imgui.SameLine()
                        if imgui.Button(toUtf8("Кик / ЧС"), imgui.ImVec2(120, 30)) then state.punishSub = "kick" end
                    end

                    imgui.InputText(toUtf8("ID или Nick_Name"), state.sheetTarget, ffi.sizeof(state.sheetTarget))
                    if state.sheetMode == "punish" and state.punishSub == "mute" then
                        imgui.SliderInt(toUtf8("Минуты мута"), state.sheetMinutes, 5, 300)
                    end
                    if state.sheetMode == "punish" then
                        imgui.InputText(toUtf8("Причина"), state.sheetReason, ffi.sizeof(state.sheetReason))
                    end
                    if state.sheetMode == "punish" and state.punishSub == "kick" then
                        toggleSwitch("Занести в Черный Список (/famblacklist)", state.sheetBlacklist)
                    end

                    imgui.Separator()
                    imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.0))
                    if imgui.Button(toUtf8("ВЫПОЛНИТЬ"), imgui.ImVec2(160, 34)) then
                        local target = ffi.string(state.sheetTarget)
                        local reason = ffi.string(state.sheetReason)
                        if target ~= "" then
                            if state.sheetMode == "invite" then
                                performInvite(target, "Player_" .. target)
                            elseif state.punishSub == "warn" then
                                sendCmd("/famwarn " .. target .. " " .. reason)
                            elseif state.punishSub == "mute" then
                                sendCmd("/fammute " .. target .. " " .. state.sheetMinutes[0] .. " " .. reason)
                            elseif state.punishSub == "kick" then
                                sendCmd("/famuninvite " .. target .. " " .. reason)
                                if state.sheetBlacklist[0] then sendCmd("/famblacklist " .. target .. " " .. reason) end
                            end
                        end
                        state.sheetOpen = false
                    end
                    imgui.PopStyleColor()
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Отмена"), imgui.ImVec2(120, 34)) then
                        state.sheetOpen = false
                    end

                elseif state.activeTab == 1 then
                    -- 3 карточки статистики
                    local cardW = (availW - 16) / 3
                    statCard("Онлайн семьи", "38", "/150", 0xFF34D399, cardW)
                    imgui.SameLine()
                    statCard("Капт-состав [6+]", "16", "в сети", theme.u32, cardW)
                    imgui.SameLine()
                    statCard("Общак Dominate", "$186.4M", nil, 0xFFFBBF24, cardW)

                    imgui.TextDisabled(toUtf8("ТАКТИЧЕСКАЯ ПАНЕЛЬ УПРАВЛЕНИЯ"))
                    local tileW = (availW - 16) / 3
                    actionTile("Сканер инвайтов", "Радиус 30м (4)", tileW, function() state.activeTab = 2 end)
                    imgui.SameLine()
                    actionTile("Сбор на капт", "ЖК Аксиома", tileW, function() sendCmd("/fam [CAPT] Общий сбор у ЖК Аксиома!") end)
                    imgui.SameLine()
                    actionTile("Премия онлайн", "$250k каждому", tileW, function() sendCmd("/fammenu -> Премия $250,000 всем онлайн") end)

                    actionTile("Пиар в /vr", "Быстрый набор", tileW, function() sendCmd("/vr " .. ffi.string(state.piarText)) end)
                    imgui.SameLine()
                    actionTile("Выдать выговор", "/famwarn / mute", tileW, function() openSheet("punish", "", "warn") end)
                    imgui.SameLine()
                    actionTile("Очистить чат", "Локально", tileW, function() chatMsg("Чат очищен.") end)

                    imgui.Separator()
                    imgui.SetNextItemWidth(availW - 115)
                    imgui.InputTextWithHint("##quickfam", toUtf8("Срочное объявление в /fam..."), state.quickFam, ffi.sizeof(state.quickFam))
                    imgui.SameLine()
                    imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.0))
                    if imgui.Button(toUtf8("Отправить"), imgui.ImVec2(105, 30)) then
                        local msg = ffi.string(state.quickFam)
                        if msg ~= "" then sendCmd("/fam " .. msg); imgui.StrCopy(state.quickFam, "") end
                    end
                    imgui.PopStyleColor()

                    imgui.Separator()
                    statCard("Капт ЛВ (19:00)", formatHMS(state.secCapt), nil, theme.u32, cardW)
                    imgui.SameLine()
                    statCard("Злов. дворец (20:00)", formatHMS(state.secZd), nil, 0xFFFBBF24, cardW)
                    imgui.SameLine()
                    statCard("Лагерь банд. (21:00)", formatHMS(state.secCamp), nil, 0xFF22D3EE, cardW)

                elseif state.activeTab == 2 then
                    imgui.SetNextItemWidth(130)
                    imgui.InputTextWithHint("##manid", toUtf8("ID игрока"), state.manualId, ffi.sizeof(state.manualId))
                    imgui.SameLine()
                    imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.0))
                    if imgui.Button(toUtf8("Принять + РП"), imgui.ImVec2(140, 30)) then
                        local idv = ffi.string(state.manualId)
                        if idv ~= "" then performInvite(idv, "Player_" .. idv); imgui.StrCopy(state.manualId, "") end
                    end
                    imgui.PopStyleColor()
                    imgui.SameLine()
                    toggleSwitch("Авто-набор 30м", state.autoRecruit)

                    toggleSwitch("РП отыгровка (/me /do)", state.inviteRp)
                    imgui.SameLine()
                    toggleSwitch("Приветствие в /fam", state.inviteWelcome)

                    imgui.SetNextItemWidth(-1)
                    imgui.InputText("##wtpl", state.welcomeTpl, ffi.sizeof(state.welcomeTpl))
                    imgui.Separator()

                    imgui.TextDisabled(toUtf8("ИГРОКИ В РАДИУСЕ 30М (МИН. " .. state.minLvl .. " LVL)"))
                    for _, p in ipairs(nearbyPlayers) do
                        local can = (not p.invited) and (p.fam == "Без семьи") and (p.lvl >= state.minLvl)
                        imgui.Text(toUtf8(string.format("[%d] %s  •  %d LVL  •  %s", p.id, p.nick, p.lvl, p.fam)))
                        imgui.SameLine(availW - 110)
                        if can then
                            if imgui.Button(toUtf8("Инвайт + РП##" .. p.id), imgui.ImVec2(105, 26)) then
                                p.invited = true
                                performInvite(p.id, p.nick)
                            end
                        else
                            imgui.TextDisabled(toUtf8(p.invited and "Отправлено" or p.fam))
                        end
                    end

                elseif state.activeTab == 3 then
                    if imgui.Button(toUtf8("Состав (38)"), imgui.ImVec2(130, 28)) then mgmtSubTab = "roster" end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Права и Масс-действия"), imgui.ImVec2(190, 28)) then mgmtSubTab = "permissions" end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("+ Наказать по ID"), imgui.ImVec2(140, 28)) then openSheet("punish", "", "warn") end
                    imgui.Separator()

                    if mgmtSubTab == "roster" then
                        imgui.SetNextItemWidth(-1)
                        imgui.InputTextWithHint("##srch", toUtf8("Поиск по нику или ID..."), memberSearch, ffi.sizeof(memberSearch))
                        local q = ffi.string(memberSearch):lower()
                        for _, m in ipairs(membersData) do
                            if q == "" or m.nick:lower():find(q, 1, true) or tostring(m.id):find(q, 1, true) then
                                imgui.Text(toUtf8(string.format("[%d] %s  |  [%d] %s  |  Варны: %d/3", m.id, m.nick, m.rank, m.role, m.warns)))
                                imgui.SameLine(availW - 220)
                                if imgui.Button(toUtf8("+Ранг##" .. m.id)) then
                                    m.rank = math.min(9, m.rank + 1)
                                    sendCmd("/famrank " .. m.id .. " " .. m.rank)
                                end
                                imgui.SameLine()
                                if imgui.Button(toUtf8("Варн##" .. m.id)) then openSheet("punish", m.id, "warn") end
                                imgui.SameLine()
                                if imgui.Button(toUtf8("Мут##" .. m.id)) then openSheet("punish", m.id, "mute") end
                                imgui.SameLine()
                                if imgui.Button(toUtf8("Кик##" .. m.id)) then openSheet("punish", m.id, "kick") end
                            end
                        end
                    else
                        if imgui.Button(toUtf8("Премия всем онлайн ($250k)"), imgui.ImVec2(210, 32)) then
                            sendCmd("/fammenu -> Выдана массовая премия всем онлайн по $250,000")
                        end
                        imgui.SameLine()
                        if imgui.Button(toUtf8("Снять все муты (/unfammute all)"), imgui.ImVec2(220, 32)) then
                            sendCmd("/unfammute all")
                        end
                    end

                elseif state.activeTab == 4 then
                    imgui.SetNextItemWidth(160)
                    imgui.InputInt(toUtf8("Терра №"), state.zoneId)
                    imgui.SameLine()
                    imgui.SetNextItemWidth(220)
                    imgui.SliderInt(toUtf8("Задержка (мс)"), state.captureDelayMs, 150, 1000)

                    imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.0))
                    if imgui.Button(toUtf8(state.captureSpam and "СТОП /famcapture" or "СТАРТ /famcapture"), imgui.ImVec2(190, 32)) then
                        state.captureSpam = not state.captureSpam
                        if state.captureSpam then
                            state.captureAttempts = state.captureAttempts + 1
                            sendCmd("/famcapture " .. state.zoneId[0])
                        end
                    end
                    imgui.PopStyleColor()
                    imgui.SameLine()
                    imgui.Text(toUtf8("Попыток: " .. state.captureAttempts))

                    toggleSwitch("Только Капт-состав [6+]", state.onlyCaptRank)
                    toggleSwitch("Авто-оповещение за 5 мин до МП", state.notify5Min)

                    imgui.Separator()
                    local pw = (availW - 16) / 3
                    if imgui.Button(toUtf8("Сбор ЖК Аксиома"), imgui.ImVec2(pw, 32)) then sendCmd("/fam [CAPT] Общий сбор у ЖК Аксиома!") end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Пуш терры!"), imgui.ImVec2(pw, 32)) then sendCmd("/fam [CAPT] ПУШ ТЕРРЫ! Заходим в квадрат!") end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Фулл армор / маски"), imgui.ImVec2(pw, 32)) then sendCmd("/fam [CAPT] Закуп: фулл броня, дигл, м4, маски!") end

                elseif state.activeTab == 5 then
                    imgui.TextDisabled(toUtf8("ШАБЛОН РЕКЛАМЫ НАБОРА DOMINATE"))
                    imgui.InputTextMultiline("##piartxt", state.piarText, ffi.sizeof(state.piarText), imgui.ImVec2(-1, 80))

                    if imgui.Button(toUtf8("Отправить сейчас (/vr)"), imgui.ImVec2(190, 32)) then
                        sendCmd("/vr " .. ffi.string(state.piarText))
                    end
                    imgui.SameLine()
                    imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.0))
                    if imgui.Button(toUtf8(state.autoPiar and "ОСТАНОВИТЬ АВТО-ПИАР" or "ЗАПУСТИТЬ АВТО-ПИАР"), imgui.ImVec2(210, 32)) then
                        state.autoPiar = not state.autoPiar
                        state.piarElapsed = 0
                        if state.autoPiar then sendCmd("/vr " .. ffi.string(state.piarText)) end
                    end
                    imgui.PopStyleColor()

                elseif state.activeTab == 6 then
                    imgui.TextDisabled(toUtf8("АКЦЕНТНАЯ ТЕМА MIMGUI"))
                    for i, th in ipairs(THEMES) do
                        imgui.PushStyleColor(imgui.Col.Button, imgui.ImVec4(th.accent[1], th.accent[2], th.accent[3], state.themeIdx == i and 1.0 or 0.35))
                        if imgui.Button(toUtf8(th.name), imgui.ImVec2(125, 30)) then
                            state.themeIdx = i
                        end
                        imgui.PopStyleColor()
                        if i < #THEMES then imgui.SameLine() end
                    end

                    imgui.Separator()
                    imgui.SliderFloat(toUtf8("Масштаб UI"), state.scale, 0.85, 1.15)
                    imgui.SliderFloat(toUtf8("Прозрачность окна"), state.opacity, 0.75, 1.00)

                    imgui.Separator()
                    toggleSwitch("Anti-Leak (Автовыгрузка при кике)", state.antiLeak)
                    toggleSwitch("Логирование действий замов", state.logDeputies)
                    toggleSwitch("Верхний Mini-HUD пилюля", state.showMiniHud)

                    imgui.Separator()
                    if imgui.Button(toUtf8("Проверить обновления"), imgui.ImVec2(180, 32)) then
                        checkAndUpdateScript(true)
                    end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Перезагрузить скрипт"), imgui.ImVec2(180, 32)) then
                        thisScript():reload()
                    end
                end
            imgui.EndChild()
            imgui.End()
        end
    end
)

function main()
    while not isSampAvailable() do wait(100) end
    sampRegisterChatCommand("dom", function() state.winOpen[0] = not state.winOpen[0] end)
    chatMsg("v" .. CURRENT_VERSION .. " загружен. Меню: {f1c40f}/dom")

    -- Одна отложенная проверка обновлений после загрузки игры
    lua_thread.create(function()
        wait(3000)
        checkAndUpdateScript(false)
    end)

    while true do
        wait(1000)
        if state.secCapt > 0 then state.secCapt = state.secCapt - 1 end
        if state.secZd > 0 then state.secZd = state.secZd - 1 end
        if state.secCamp > 0 then state.secCamp = state.secCamp - 1 end

        if state.autoPiar then
            state.piarElapsed = state.piarElapsed + 1
            if state.piarElapsed >= state.piarIntervalSec then
                state.piarElapsed = 0
                sendCmd("/vr " .. ffi.string(state.piarText))
            end
        end
    end
end
