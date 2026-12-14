script_name("[D]FH")
script_author("DominateHub")
script_version("0.2")

local imgui = require("mimgui")
local encoding = require("encoding")
local requests = require("requests")
local ffi = require("ffi")

encoding.default = "CP1251"
local u8 = encoding.UTF8

-- Безопасный перевод UTF-8 -> CP1251 для SA-MP чата и mimgui
local function toCp1251(str)
    if not str or str == "" then return "" end
    local ok, res = pcall(function()
        return u8:decode(str)
    end)
    return ok and res or str
end

local function toUtf8(str)
    if not str or str == "" then return "" end
    local ok, res = pcall(function()
        return u8(str)
    end)
    return ok and res or str
end

-- ================= НАСТРОЙКИ GIT =================
local CURRENT_VERSION = "0.2"
local GITHUB_VERSION_URL = "https://raw.githubusercontent.com/Cr4ckX0/DominateHub/refs/heads/main/script/Update.json"
local FALLBACK_SCRIPT_URL = "https://raw.githubusercontent.com/Cr4ckX0/DominateHub/refs/heads/main/script/%5BD%5DFH.lua"

-- ================= СОСТОЯНИЕ UI =================
local renderWindow = imgui.new.bool(false)
local updateStatusText = "Ожидание проверки"
local isUpdating = false
local latestVersion = CURRENT_VERSION
local changelogText = ""

local function setStatus(utf8Text)
    updateStatusText = utf8Text
end

local function chatMsg(utf8Text)
    sampAddChatMessage("{9b59b6}[[D]FH] {ffffff}" .. toCp1251(utf8Text), -1)
end

-- ================= АВТООБНОВЛЕНИЕ =================
function checkAndUpdateScript(silent)
    if isUpdating then
        if not silent then
            chatMsg("{f1c40f}Проверка обновления уже выполняется...")
        end
        return
    end

    lua_thread.create(function()
        isUpdating = true
        setStatus("Проверка Update.json...")

        if not silent then
            chatMsg("{f1c40f}Поиск обновлений...")
        end

        local ok, res = pcall(requests.get, GITHUB_VERSION_URL)
        if not ok or not res or res.status_code ~= 200 or not res.text then
            isUpdating = false
            setStatus("Ошибка подключения к GitHub")
            chatMsg("{e74c3c}Ошибка подключения к серверу обновлений!")
            return
        end

        local okJson, data = pcall(decodeJson, res.text)
        if not okJson or type(data) ~= "table" or not data.version then
            isUpdating = false
            setStatus("Ошибка формата Update.json")
            chatMsg("{e74c3c}Некорректный JSON в Update.json!")
            return
        end

        latestVersion = tostring(data.version)
        changelogText = tostring(data.changelog or "")

        if latestVersion == CURRENT_VERSION then
            isUpdating = false
            setStatus("Актуальная версия: " .. CURRENT_VERSION)
            if not silent then
                chatMsg("{2ecc71}Установлена актуальная версия: " .. CURRENT_VERSION)
            end
            return
        end

        local downloadUrl = (data.url and data.url ~= "") and tostring(data.url) or FALLBACK_SCRIPT_URL
        setStatus("Скачивание v" .. latestVersion .. "...")
        chatMsg("{f1c40f}Найдено обновление v" .. latestVersion .. ". Загрузка...")

        local okDl, resScript = pcall(requests.get, downloadUrl)
        if not okDl or not resScript or resScript.status_code ~= 200 or not resScript.text or #resScript.text < 50 then
            isUpdating = false
            setStatus("Ошибка скачивания скрипта")
            chatMsg("{e74c3c}Не удалось загрузить файл обновления!")
            return
        end

        local content = resScript.text
        if content:match("^%s*<!DOCTYPE") or content:match("^%s*<html") then
            isUpdating = false
            setStatus("Сервер вернул HTML вместо Lua")
            chatMsg("{e74c3c}Ошибка: получен HTML вместо кода скрипта.")
            return
        end

        local scriptPath = thisScript().path
        local backupPath = scriptPath .. ".bak"

        local oldFile = io.open(scriptPath, "rb")
        if oldFile then
            local oldData = oldFile:read("*a")
            oldFile:close()
            local bakFile = io.open(backupPath, "wb")
            if bakFile then
                bakFile:write(oldData)
                bakFile:close()
            end
        end

        local outFile = io.open(scriptPath, "wb")
        if not outFile then
            isUpdating = false
            setStatus("Нет прав на запись файла")
            chatMsg("{e74c3c}Не удалось записать обновление в " .. scriptPath)
            return
        end

        outFile:write(content)
        outFile:close()

        setStatus("Обновлено до v" .. latestVersion .. ", перезапуск...")
        chatMsg("{2ecc71}Обновлено до v" .. latestVersion .. "! Перезапуск через 1 сек...")
        wait(1000)
        isUpdating = false
        thisScript():reload()
    end)
end

-- ================= ИНТЕРФЕЙС MIMGUI =================
imgui.OnInitialize(function()
    imgui.GetIO().IniFilename = nil
    local style = imgui.GetStyle()
    style.WindowRounding = 8.0
    style.FrameRounding = 6.0
    style.ChildRounding = 6.0
    style.WindowPadding = imgui.ImVec2(14, 14)

    local colors = style.Colors
    colors[imgui.Col.WindowBg] = imgui.ImVec4(0.09, 0.09, 0.12, 0.96)
    colors[imgui.Col.TitleBgActive] = imgui.ImVec4(0.32, 0.16, 0.52, 1.00)
    colors[imgui.Col.Button] = imgui.ImVec4(0.36, 0.19, 0.58, 1.00)
    colors[imgui.Col.ButtonHovered] = imgui.ImVec4(0.48, 0.27, 0.74, 1.00)
    colors[imgui.Col.ButtonActive] = imgui.ImVec4(0.25, 0.12, 0.40, 1.00)
end)

imgui.OnFrame(
    function() return renderWindow[0] end,
    function()
        local io = imgui.GetIO()
        imgui.SetNextWindowPos(imgui.ImVec2(io.DisplaySize.x * 0.5, io.DisplaySize.y * 0.5), imgui.Cond.FirstUseEver, imgui.ImVec2(0.5, 0.5))
        imgui.SetNextWindowSize(imgui.ImVec2(460, 290), imgui.Cond.FirstUseEver)

        if imgui.Begin(toUtf8("[D]FH — DominateHub"), renderWindow, imgui.WindowFlags.NoCollapse) then
            imgui.Text(toUtf8("Текущая версия: " .. CURRENT_VERSION))
            imgui.SameLine()
            imgui.TextDisabled(toUtf8(" | Последняя: " .. latestVersion))
            imgui.Separator()

            imgui.Text(toUtf8("Статус: " .. updateStatusText))

            if imgui.Button(toUtf8("Проверить обновления"), imgui.ImVec2(180, 30)) then
                checkAndUpdateScript(false)
            end

            imgui.SameLine()
            if imgui.Button(toUtf8("Перезагрузить скрипт"), imgui.ImVec2(180, 30)) then
                thisScript():reload()
            end

            if changelogText ~= "" then
                imgui.Spacing()
                imgui.BeginChild("ChangelogBox", imgui.ImVec2(-1, 110), true)
                imgui.TextWrapped(toUtf8(changelogText))
                imgui.EndChild()
            end

            imgui.End()
        end
    end
)

-- ================= ТОЧКА ВХОДА =================
function main()
    while not isSampAvailable() do wait(100) end

    sampRegisterChatCommand("dfh", function()
        renderWindow[0] = not renderWindow[0]
    end)

    chatMsg("Скрипт загружен. Меню: {f1c40f}/dfh")
    checkAndUpdateScript(true)

    while true do
        wait(0)
    end
end
