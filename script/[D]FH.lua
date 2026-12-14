script_name("[D]FH")
script_author("DominateHub")
script_version("0.3")

local imgui = require("mimgui")
local encoding = require("encoding")
local ffi = require("ffi")

local okReq, requests = pcall(require, "requests")

encoding.default = "CP1251"
local u8 = encoding.UTF8

-- ================= НАСТРОЙКИ GIT (ОТКРЫТЫЙ РЕПО) =================
local CURRENT_VERSION = "0.2"
local GITHUB_VERSION_URL = "https://raw.githubusercontent.com/Cr4ckX0/DominateHub/refs/heads/main/update/update.json"
local FALLBACK_SCRIPT_URL = "https://raw.githubusercontent.com/Cr4ckX0/DominateHub/refs/heads/main/script/%5BD%5DFH.lua"

-- ================= БЕЗОПАСНЫЕ ХЕЛПЕРЫ =================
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

-- ================= ТЕМЫ И СОСТОЯНИЕ UI =================
local THEMES = {
    { name = "Crimson",      accent = { 0.882, 0.114, 0.282, 1.00 }, soft = { 0.882, 0.114, 0.282, 0.18 } },
    { name = "Cyber Cyan",   accent = { 0.024, 0.714, 0.831, 1.00 }, soft = { 0.024, 0.714, 0.831, 0.18 } },
    { name = "Royal Gold",   accent = { 0.961, 0.620, 0.043, 1.00 }, soft = { 0.961, 0.620, 0.043, 0.18 } },
    { name = "Toxic Purple", accent = { 0.659, 0.333, 0.969, 1.00 }, soft = { 0.659, 0.333, 0.969, 0.18 } },
}

local state = {
    winOpen = imgui.new.bool(true),
    showMiniHud = imgui.new.bool(true),
    activeTab = 1, -- 1: Главная, 2: Инвайты, 3: Управление, 4: Капты, 5: Авто-пиар, 6: Система
    themeIdx = 1,
    scale = imgui.new.float(1.0),
    opacity = imgui.new.float(0.96),

    -- Апдейтер
    isUpdating = false,
    latestVersion = CURRENT_VERSION,
    statusText = "Ожидание проверки",
    changelog = "",

    -- Инвайт-центр
    minLvl = 3,
    autoRecruit = imgui.new.bool(false),
    inviteRp = imgui.new.bool(true),
    inviteWelcome = imgui.new.bool(true),
    manualId = imgui.new.char[32](""),
    welcomeTpl = imgui.new.char[256](toUtf8("/fam Добро пожаловать в семью Dominate, {nick}[{id}]! Склад и автопарк в /fammenu.")),

    -- Главная / Быстрые действия
    quickFam = imgui.new.char[256](""),

    -- Капты
    zoneId = imgui.new.int(74),
    captureDelayMs = imgui.new.int(350),
    captureSpam = false,
    captureAttempts = 0,
    onlyCaptRank = imgui.new.bool(true),
    notify5Min = imgui.new.bool(true),

    -- Авто-пиар
    piarText = imgui.new.char[512](toUtf8("Семья Dominate ведет набор! Фулл улучшения, ЖК Аксиома, автопарк, премии за капты и МП!")),
    piarIntervalSec = 60,
    autoPiar = false,
    piarElapsed = 0,

    -- Безопасность
    antiLeak = imgui.new.bool(true),
    logDeputies = imgui.new.bool(true),
    antiFlood = imgui.new.bool(true),

    -- Модалка действий (inline sheet)
    sheetOpen = false,
    sheetMode = "invite", -- "invite" | "punish"
    punishSub = "warn",   -- "warn" | "mute" | "kick"
    sheetTarget = imgui.new.char[64](""),
    sheetReason = imgui.new.char[128](toUtf8("Н.У. Dominate")),
    sheetMinutes = imgui.new.int(30),
    sheetBlacklist = imgui.new.bool(false),

    -- Таймеры МП (сек)
    secCapt = 1425,
    secZd = 5025,
    secCamp = 8625,
}

local membersData = {
    { id = 142, nick = "Roman_Kovalenok", rank = 9, role = "Зам. Лидера", warns = 0, online = true,  deputy = true  },
    { id = 101, nick = "Vito_Dominate",   rank = 10, role = "Лидер семьи", warns = 0, online = true,  deputy = true  },
    { id = 88,  nick = "Shadow_Dominate", rank = 6, role = "Капт-состав",  warns = 0, online = true,  deputy = false },
    { id = 194, nick = "Kenzo_Dominate",  rank = 6, role = "Капт-состав",  warns = 1, online = true,  deputy = false },
    { id = 271, nick = "Lil_Morton",      rank = 3, role = "Боец",         warns = 2, online = true,  deputy = false },
    { id = 412, nick = "Dima_Brawler",    rank = 2, role = "Участник",     warns = 1, online = false, deputy = false },
}

local nearbyPlayers = {
    { id = 215, nick = "Maks_Gromov",   lvl = 14, law = 98,  fam = "Без семьи", invited = false },
    { id = 334, nick = "Sanya_Bober",   lvl = 7,  law = 85,  fam = "Без семьи", invited = false },
    { id = 118, nick = "Kirill_Lipton", lvl = 2,  law = 64,  fam = "Без семьи", invited = false },
    { id = 405, nick = "Egor_Shelby",   lvl = 21, law = 100, fam = "Shelby Fam", invited = false },
}

local memberSearch = imgui.new.char[64]("")
local memberFilter = "all" -- all | online | deputies | warns
local mgmtSubTab = "roster" -- roster | permissions

-- ================= АВТООБНОВЛЕНИЕ (ОТКРЫТЫЙ GIT) =================
function checkAndUpdateScript(silent)
    if state.isUpdating then return end
    if not okReq or not requests then
        state.statusText = "Модуль requests недоступен"
        if not silent then chatMsg("{e74c3c}Библиотека requests не найдена.") end
        return
    end

    lua_thread.create(function()
        state.isUpdating = true
        state.statusText = "Проверка update.json..."
        if not silent then chatMsg("{f1c40f}Поиск обновлений...") end

        local ok, res = pcall(requests.get, GITHUB_VERSION_URL)
        if not ok or not res or res.status_code ~= 200 or not res.text then
            state.isUpdating = false
            state.statusText = "Ошибка подключения (" .. tostring(res and res.status_code or "net") .. ")"
            if not silent then chatMsg("{e74c3c}Ошибка подключения к серверу обновлений!") end
            return
        end

        local okJson, data = pcall(decodeJson, res.text)
        if not okJson or type(data) ~= "table" or not data.version then
            state.isUpdating = false
            state.statusText = "Ошибка JSON в update.json"
            if not silent then chatMsg("{e74c3c}Некорректный JSON в update.json!") end
            return
        end

        state.latestVersion = tostring(data.version)
        state.changelog = tostring(data.changelog or "")

        if state.latestVersion == CURRENT_VERSION then
            state.isUpdating = false
            state.statusText = "Актуальная версия: " .. CURRENT_VERSION
            if not silent then chatMsg("{2ecc71}Установлена актуальная версия: " .. CURRENT_VERSION) end
            return
        end

        local dlUrl = (data.url and data.url ~= "") and tostring(data.url) or FALLBACK_SCRIPT_URL
        state.statusText = "Скачивание v" .. state.latestVersion .. "..."
        chatMsg("{f1c40f}Найдено обновление v" .. state.latestVersion .. "...")

        local okDl, resScript = pcall(requests.get, dlUrl)
        if not okDl or not resScript or resScript.status_code ~= 200 or not resScript.text or #resScript.text < 50 then
            state.isUpdating = false
            state.statusText = "Ошибка скачивания скрипта"
            chatMsg("{e74c3c}Не удалось загрузить файл обновления!")
            return
        end

        local content = resScript.text
        if content:match("^%s*<!DOCTYPE") or content:match("^%s*<html") then
            state.isUpdating = false
            state.statusText = "Сервер вернул HTML"
            chatMsg("{e74c3c}Ошибка: получен HTML вместо Lua-кода.")
            return
        end

        local scriptPath = thisScript().path
        local bak = io.open(scriptPath .. ".bak", "wb")
        local cur = io.open(scriptPath, "rb")
        if cur and bak then
            bak:write(cur:read("*a"))
            bak:close()
            cur:close()
        end

        local out = io.open(scriptPath, "wb")
        if not out then
            state.isUpdating = false
            state.statusText = "Нет прав записи"
            chatMsg("{e74c3c}Не удалось записать обновление.")
            return
        end
        out:write(content)
        out:close()

        state.statusText = "Обновлено до v" .. state.latestVersion
        chatMsg("{2ecc71}Обновлено до v" .. state.latestVersion .. "! Перезапуск...")
        wait(1000)
        state.isUpdating = false
        thisScript():reload()
    end)
end

-- ================= ЛОГИКА ДЕЙСТВИЙ =================
local function performInvite(idStr, nick)
    if state.inviteRp[0] then
        sendCmd("/me достал фирменный перстень Dominate и передал человеку напротив")
        sendCmd('/do На перстне гравировка: "Dominate Family".')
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
    local h = math.floor(s / 3600)
    local m = math.floor((s % 3600) / 60)
    local sec = s % 60
    return string.format("%02d:%02d:%02d", h, m, sec)
end

-- ================= СТИЛИ MIMGUI (AMOLED) =================
local function applyAmoldedStyle()
    local style = imgui.GetStyle()
    local theme = THEMES[state.themeIdx] or THEMES[1]

    style.WindowRounding = 12.0
    style.ChildRounding = 10.0
    style.FrameRounding = 8.0
    style.GrabRounding = 8.0
    style.WindowPadding = imgui.ImVec2(10, 10)
    style.FramePadding = imgui.ImVec2(8, 5)
    style.ItemSpacing = imgui.ImVec2(7, 6)

    local c = style.Colors
    local op = state.opacity[0]
    c[imgui.Col.WindowBg]         = imgui.ImVec4(0.016, 0.016, 0.024, op)
    c[imgui.Col.ChildBg]          = imgui.ImVec4(0.031, 0.031, 0.039, 0.96)
    c[imgui.Col.PopupBg]          = imgui.ImVec4(0.04, 0.04, 0.055, 0.98)
    c[imgui.Col.Border]           = imgui.ImVec4(1.0, 1.0, 1.0, 0.09)
    c[imgui.Col.FrameBg]          = imgui.ImVec4(0.06, 0.06, 0.08, 1.0)
    c[imgui.Col.FrameBgHovered]   = imgui.ImVec4(0.11, 0.11, 0.14, 1.0)
    c[imgui.Col.Button]           = imgui.ImVec4(theme.soft[1], theme.soft[2], theme.soft[3], 0.55)
    c[imgui.Col.ButtonHovered]    = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 0.85)
    c[imgui.Col.ButtonActive]     = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.00)
    c[imgui.Col.SliderGrab]       = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.00)
    c[imgui.Col.CheckMark]        = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.00)
    c[imgui.Col.Header]           = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 0.85)
    c[imgui.Col.HeaderHovered]    = imgui.ImVec4(theme.accent[1], theme.accent[2], theme.accent[3], 1.00)
end

imgui.OnInitialize(function()
    imgui.GetIO().IniFilename = nil
    local fontPath = "C:\\Windows\\Fonts\\arialbd.ttf"
    local f = io.open(fontPath, "rb")
    if f then
        f:close()
        imgui.GetIO().Fonts:AddFontFromFileTTF(fontPath, 16.0, nil, imgui.GetIO().Fonts:GetGlyphRangesCyrillic())
    end
    applyAmoldedStyle()
end)

-- Верхний Mini-HUD
imgui.OnFrame(
    function() return state.showMiniHud[0] end,
    function()
        local io = imgui.GetIO()
        imgui.SetNextWindowPos(imgui.ImVec2(io.DisplaySize.x * 0.5, 10), imgui.Cond.Always, imgui.ImVec2(0.5, 0.0))
        imgui.SetNextWindowBgAlpha(0.92)
        local flags = imgui.WindowFlags.NoTitleBar + imgui.WindowFlags.NoResize + imgui.WindowFlags.AlwaysAutoResize + imgui.WindowFlags.NoMove
        if imgui.Begin("##DominateMiniHud", nil, flags) then
            if imgui.Button(toUtf8("Инвайт")) then openSheet("invite", "") end
            imgui.SameLine()
            if imgui.Button(toUtf8("Наказать")) then openSheet("punish", "", "warn") end
            imgui.SameLine()
            if imgui.Button(toUtf8("Капт-сбор")) then sendCmd("/fam [CAPT] Общий сбор у ЖК Аксиома!") end
            imgui.SameLine()
            if imgui.Button(toUtf8("Метка")) then sendCmd("/fam [GPS] Метка сбора состава Dominate!") end
            imgui.SameLine()
            if imgui.Button(toUtf8("/dom")) then state.winOpen[0] = not state.winOpen[0] end
            imgui.End()
        end
    end
)

-- Главное окно Dominate Fam Helper
imgui.OnFrame(
    function() return state.winOpen[0] end,
    function()
        applyAmoldedStyle()
        local io = imgui.GetIO()
        local w = math.min(io.DisplaySize.x * 0.94, 830) * state.scale[0]
        local h = math.min(io.DisplaySize.y * 0.80, 440) * state.scale[0]

        imgui.SetNextWindowPos(imgui.ImVec2(io.DisplaySize.x * 0.5, io.DisplaySize.y * 0.5), imgui.Cond.FirstUseEver, imgui.ImVec2(0.5, 0.5))
        imgui.SetNextWindowSize(imgui.ImVec2(w, h), imgui.Cond.Always)

        local flags = imgui.WindowFlags.NoCollapse
        if imgui.Begin(toUtf8("Dominate Fam Helper — mimgui v" .. CURRENT_VERSION), state.winOpen, flags) then
            -- Левая панель навигации
            imgui.BeginChild("##Sidebar", imgui.ImVec2(165, -1), true)
                imgui.TextColored(imgui.ImVec4(0.95, 0.95, 0.98, 1), toUtf8("Roman_Kovalenok"))
                imgui.TextDisabled(toUtf8("[9] Зам. Лидера"))
                imgui.Separator()

                local tabs = {
                    { 1, "Главная" },
                    { 2, "Инвайт-центр" },
                    { 3, "Управление" },
                    { 4, "Капты / МП" },
                    { 5, "Авто-пиар" },
                    { 6, "Система" },
                }
                for _, t in ipairs(tabs) do
                    local active = (state.activeTab == t[1])
                    if active then imgui.PushStyleColor(imgui.Col.Button, imgui.GetStyle().Colors[imgui.Col.ButtonActive]) end
                    if imgui.Button(toUtf8(t[2]), imgui.ImVec2(-1, 30)) then
                        state.activeTab = t[1]
                        state.sheetOpen = false
                    end
                    if active then imgui.PopStyleColor() end
                end

                imgui.Separator()
                imgui.TextDisabled(toUtf8(state.statusText))
            imgui.EndChild()

            imgui.SameLine()

            -- Правая рабочая область
            imgui.BeginChild("##Content", imgui.ImVec2(-1, -1), true)
                if state.sheetOpen then
                    imgui.TextColored(imgui.ImVec4(1, 0.35, 0.45, 1), toUtf8(state.sheetMode == "invite" and "Быстрый инвайт" or "Дисциплинарное взыскание"))
                    imgui.Separator()
                    if state.sheetMode == "punish" then
                        if imgui.Button(toUtf8("Выговор")) then state.punishSub = "warn" end
                        imgui.SameLine()
                        if imgui.Button(toUtf8("Мут")) then state.punishSub = "mute" end
                        imgui.SameLine()
                        if imgui.Button(toUtf8("Кик")) then state.punishSub = "kick" end
                    end
                    imgui.InputText(toUtf8("ID / Ник"), state.sheetTarget, ffi.sizeof(state.sheetTarget))
                    if state.sheetMode == "punish" and state.punishSub == "mute" then
                        imgui.SliderInt(toUtf8("Минуты"), state.sheetMinutes, 5, 300)
                    end
                    if state.sheetMode == "punish" then
                        imgui.InputText(toUtf8("Причина"), state.sheetReason, ffi.sizeof(state.sheetReason))
                    end
                    if state.sheetMode == "punish" and state.punishSub == "kick" then
                        imgui.Checkbox(toUtf8("Занести в ЧС семьи"), state.sheetBlacklist)
                    end
                    if imgui.Button(toUtf8("Выполнить"), imgui.ImVec2(140, 32)) then
                        local target = ffi.string(state.sheetTarget)
                        local reason = ffi.string(state.sheetReason)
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
                        state.sheetOpen = false
                    end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Отмена"), imgui.ImVec2(120, 32)) then
                        state.sheetOpen = false
                    end

                elseif state.activeTab == 1 then
                    imgui.Text(toUtf8("Онлайн: 38/150   |   Капт-состав [6+]: 16   |   Общак: $186,450,000"))
                    imgui.Separator()
                    if imgui.Button(toUtf8("Сбор на капт"), imgui.ImVec2(150, 32)) then sendCmd("/fam [CAPT] Сбор у ЖК Аксиома!") end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Премия онлайн"), imgui.ImVec2(150, 32)) then sendCmd("/fammenu -> Массовая премия $250,000") end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Пиар в /vr"), imgui.ImVec2(150, 32)) then sendCmd("/vr " .. ffi.string(state.piarText)) end

                    imgui.InputText(toUtf8("/fam"), state.quickFam, ffi.sizeof(state.quickFam))
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Отправить")) then
                        local msg = ffi.string(state.quickFam)
                        if msg ~= "" then sendCmd("/fam " .. msg); imgui.StrCopy(state.quickFam, "") end
                    end

                    imgui.Separator()
                    imgui.Text(toUtf8(string.format("Таймеры МП — Капт ЛВ: %s | Злов. дворец: %s | Лагерь: %s",
                        formatHMS(state.secCapt), formatHMS(state.secZd), formatHMS(state.secCamp))))

                elseif state.activeTab == 2 then
                    imgui.InputText(toUtf8("ID игрока"), state.manualId, ffi.sizeof(state.manualId))
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Принять + РП")) then
                        local idv = ffi.string(state.manualId)
                        if idv ~= "" then performInvite(idv, "Player_" .. idv); imgui.StrCopy(state.manualId, "") end
                    end
                    imgui.Checkbox(toUtf8("РП (/me /do)"), state.inviteRp)
                    imgui.SameLine()
                    imgui.Checkbox(toUtf8("Приветствие в /fam"), state.inviteWelcome)
                    imgui.InputText(toUtf8("Шаблон"), state.welcomeTpl, ffi.sizeof(state.welcomeTpl))
                    imgui.Separator()
                    for _, p in ipairs(nearbyPlayers) do
                        imgui.Text(toUtf8(string.format("[%d] %s (%d LVL, %s)", p.id, p.nick, p.lvl, p.fam)))
                        imgui.SameLine()
                        if not p.invited and p.fam == "Без семьи" and p.lvl >= state.minLvl then
                            if imgui.Button(toUtf8("Инвайт##" .. p.id)) then
                                p.invited = true
                                performInvite(p.id, p.nick)
                            end
                        end
                    end

                elseif state.activeTab == 3 then
                    if imgui.Button(toUtf8("Состав")) then mgmtSubTab = "roster" end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Права рангов и Масс-действия")) then mgmtSubTab = "permissions" end
                    imgui.Separator()
                    if mgmtSubTab == "roster" then
                        imgui.InputText(toUtf8("Поиск"), memberSearch, ffi.sizeof(memberSearch))
                        local q = ffi.string(memberSearch):lower()
                        for _, m in ipairs(membersData) do
                            if q == "" or m.nick:lower():find(q, 1, true) or tostring(m.id):find(q, 1, true) then
                                imgui.Text(toUtf8(string.format("[%d] %s | [%d] %s | Варны: %d/3", m.id, m.nick, m.rank, m.role, m.warns)))
                                imgui.SameLine()
                                if imgui.Button(toUtf8("Варн##" .. m.id)) then openSheet("punish", m.id, "warn") end
                                imgui.SameLine()
                                if imgui.Button(toUtf8("Мут##" .. m.id)) then openSheet("punish", m.id, "mute") end
                                imgui.SameLine()
                                if imgui.Button(toUtf8("Кик##" .. m.id)) then openSheet("punish", m.id, "kick") end
                            end
                        end
                    else
                        if imgui.Button(toUtf8("Премия всем онлайн")) then sendCmd("/fammenu -> Премия $250k всем онлайн") end
                        imgui.SameLine()
                        if imgui.Button(toUtf8("Снять все муты")) then sendCmd("/unfammute all") end
                    end

                elseif state.activeTab == 4 then
                    imgui.InputInt(toUtf8("Терра №"), state.zoneId)
                    imgui.SliderInt(toUtf8("Задержка (мс)"), state.captureDelayMs, 150, 1000)
                    if imgui.Button(toUtf8(state.captureSpam and "СТОП /famcapture" or "СТАРТ /famcapture")) then
                        state.captureSpam = not state.captureSpam
                        if state.captureSpam then
                            state.captureAttempts = state.captureAttempts + 1
                            sendCmd("/famcapture " .. state.zoneId[0])
                        end
                    end
                    imgui.SameLine()
                    imgui.Text(toUtf8("Попыток: " .. state.captureAttempts))
                    imgui.Checkbox(toUtf8("Только Капт-состав [6+]"), state.onlyCaptRank)
                    imgui.Checkbox(toUtf8("Авто-оповещение за 5 мин"), state.notify5Min)

                elseif state.activeTab == 5 then
                    imgui.InputTextMultiline(toUtf8("Текст набора"), state.piarText, ffi.sizeof(state.piarText), imgui.ImVec2(-1, 70))
                    if imgui.Button(toUtf8("Отправить в /vr")) then sendCmd("/vr " .. ffi.string(state.piarText)) end
                    imgui.SameLine()
                    if imgui.Button(toUtf8(state.autoPiar and "Остановить авто-пиар" or "Запустить авто-пиар")) then
                        state.autoPiar = not state.autoPiar
                        state.piarElapsed = 0
                        if state.autoPiar then sendCmd("/vr " .. ffi.string(state.piarText)) end
                    end

                elseif state.activeTab == 6 then
                    for i, th in ipairs(THEMES) do
                        if imgui.Button(toUtf8(th.name)) then state.themeIdx = i end
                        if i < #THEMES then imgui.SameLine() end
                    end
                    imgui.SliderFloat(toUtf8("Масштаб UI"), state.scale, 0.85, 1.15)
                    imgui.SliderFloat(toUtf8("Прозрачность"), state.opacity, 0.75, 1.00)
                    imgui.Checkbox(toUtf8("Anti-Leak"), state.antiLeak)
                    imgui.Checkbox(toUtf8("Логирование замов"), state.logDeputies)
                    imgui.Checkbox(toUtf8("Верхний Mini-HUD"), state.showMiniHud)
                    imgui.Separator()
                    if imgui.Button(toUtf8("Проверить обновления (Git)")) then checkAndUpdateScript(false) end
                    imgui.SameLine()
                    if imgui.Button(toUtf8("Перезагрузить")) then thisScript():reload() end
                end
            imgui.EndChild()
            imgui.End()
        end
    end
)

function main()
    while not isSampAvailable() do wait(100) end
    sampRegisterChatCommand("dom", function() state.winOpen[0] = not state.winOpen[0] end)
    chatMsg("Загружен. Меню: {f1c40f}/dom")
    checkAndUpdateScript(true)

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
